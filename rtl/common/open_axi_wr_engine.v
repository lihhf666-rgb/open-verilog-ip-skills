// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axi_wr_engine
// Category    : Stream, Bus & Protocol Algebra
// Description : Reusable AXI4 Write Transaction Engine composing:
//                 - open_axi_burst_gen (4KB-safe burst planning)
//                 - open_sync_fifo     (decoupled AW->W burst-length queue)
//                 - open_credit_ctrl   (outstanding B-response credit & drain)
//               Drives independent AW and W handshakes with exact per-burst
//               WLAST generation, WSTRB mapping, BRESP error latching, and
//               clean all-outstanding drain signaling (busy_o / cmd_done_o).
// Timing      : Decoupled AW/W/B pipelined execution | II=1 W beat streaming
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axi_wr_engine #(
    parameter integer ADDR_W          = 32,
    parameter integer LEN_W           = 24,
    parameter integer DATA_W          = 64,
    parameter integer ID_W            = 4,
    parameter integer MAX_BURST_BEATS = 16,
    parameter integer OUTST_LOG2      = 3    // Max outstanding bursts = 2**OUTST_LOG2 (default 8)
) (
    input  wire                aclk,
    input  wire                aresetn,

    // High-level write transfer command
    input  wire                cmd_valid_i,
    output wire                cmd_ready_o,
    input  wire [ADDR_W-1:0]   cmd_addr_i,
    input  wire [LEN_W-1:0]    cmd_bytes_i,
    input  wire [ID_W-1:0]     cmd_id_i,

    // Write data stream (AXI4-Stream)
    input  wire [DATA_W-1:0]   s_axis_tdata,
    input  wire [DATA_W/8-1:0] s_axis_tkeep,
    input  wire                s_axis_tvalid,
    output wire                s_axis_tready,

    // AXI4 Master Write Interface (AW / W / B)
    output wire [ID_W-1:0]     m_axi_awid,
    output wire [ADDR_W-1:0]   m_axi_awaddr,
    output wire [7:0]          m_axi_awlen,
    output wire [2:0]          m_axi_awsize,
    output wire [1:0]          m_axi_awburst,
    output wire                m_axi_awvalid,
    input  wire                m_axi_awready,

    output wire [DATA_W-1:0]   m_axi_wdata,
    output wire [DATA_W/8-1:0] m_axi_wstrb,
    output wire                m_axi_wlast,
    output wire                m_axi_wvalid,
    input  wire                m_axi_wready,

    input  wire [ID_W-1:0]     m_axi_bid,
    input  wire [1:0]          m_axi_bresp,
    input  wire                m_axi_bvalid,
    output wire                m_axi_bready,

    // Status
    output wire                busy_o,
    output reg                 wr_err_o
);

    function integer clog2;
        input integer val;
        integer v;
        begin
            v = val - 1;
            for (clog2 = 0; v > 0; clog2 = clog2 + 1) begin
                v = v >> 1;
            end
        end
    endfunction

    localparam integer BEAT_BYTES = DATA_W / 8;
    localparam integer AWSIZE_I   = (BEAT_BYTES <= 1) ? 0 : clog2(BEAT_BYTES);
    localparam integer MAX_OUTST  = (1 << OUTST_LOG2);

    wire rst = ~aresetn;

    // -------------------------------------------------------------------------
    // 1) Burst Planner (open_axi_burst_gen)
    // -------------------------------------------------------------------------
    wire              bgen_cmd_rdy;
    wire              bgen_vld;
    wire [ADDR_W-1:0] bgen_addr;
    wire [7:0]        bgen_len;
    wire [8:0]        bgen_beats_unused;
    wire              bgen_last_unused;

    reg [ID_W-1:0]    cur_id_r;
    wire              cmd_accept = bgen_cmd_rdy & all_b_drained;
    assign            cmd_ready_o = cmd_accept;

    always @(posedge aclk) begin
        if (cmd_valid_i && cmd_accept) begin
            cur_id_r <= cmd_id_i;
        end
    end

    wire aw_can_issue;
    wire aw_fire = m_axi_awvalid & m_axi_awready;

    open_axi_burst_gen #(
        .ADDR_W          (ADDR_W),
        .LEN_W           (LEN_W),
        .DATA_W          (DATA_W),
        .MAX_BURST_BEATS (MAX_BURST_BEATS)
    ) u_bgen (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .cmd_valid_i   (cmd_valid_i & cmd_accept),
        .cmd_ready_o   (bgen_cmd_rdy),
        .cmd_addr_i    (cmd_addr_i),
        .cmd_bytes_i   (cmd_bytes_i),
        .burst_valid_o (bgen_vld),
        .burst_ready_i (aw_can_issue & m_axi_awready),
        .burst_addr_o  (bgen_addr),
        .burst_len_o   (bgen_len),
        .burst_beats_o (bgen_beats_unused),
        .burst_last_o  (bgen_last_unused)
    );

    // -------------------------------------------------------------------------
    // 2) Outstanding B-Response Credit Tracker (open_credit_ctrl)
    // -------------------------------------------------------------------------
    wire                  has_b_credit;
    wire                  all_b_drained;
    wire [OUTST_LOG2:0]   b_cnt_unused;
    wire                  b_uf_unused, b_of_unused;
    wire                  b_fire = m_axi_bvalid & m_axi_bready;

    open_credit_ctrl #(
        .MAX_CREDITS (MAX_OUTST),
        .CNT_W       (OUTST_LOG2 + 1)
    ) u_b_credits (
        .clk             (aclk),
        .rst             (rst),
        .alloc_i         (aw_fire),
        .free_i          (b_fire),
        .has_credit_o    (has_b_credit),
        .all_returned_o  (all_b_drained),
        .credit_cnt_o    (b_cnt_unused),
        .err_underflow_o (b_uf_unused),
        .err_overflow_o  (b_of_unused)
    );

    // -------------------------------------------------------------------------
    // 3) Decoupled AW -> W Burst-Length FIFO (open_sync_fifo, FWFT)
    // -------------------------------------------------------------------------
    wire                  wq_full, wq_empty;
    wire                  wq_af_unused, wq_ae_unused;
    wire [OUTST_LOG2:0]   wq_cnt_unused;
    wire [7:0]            wq_len;
    wire                  wq_rd_en;

    open_sync_fifo #(
        .DATA_W    (8),
        .ADDR_W    (OUTST_LOG2),
        .FWFT      (1),
        .RAM_STYLE ("distributed")
    ) u_wlen_fifo (
        .clk            (aclk),
        .rst            (rst),
        .wr_en_i        (aw_fire),
        .wr_data_i      (bgen_len),
        .full_o         (wq_full),
        .almost_full_o  (wq_af_unused),
        .rd_en_i        (wq_rd_en),
        .rd_data_o      (wq_len),
        .empty_o        (wq_empty),
        .almost_empty_o (wq_ae_unused),
        .count_o        (wq_cnt_unused)
    );

    // Issue AW whenever burst planner has a burst, W-len queue has room, and B credit exists
    assign aw_can_issue  = (~wq_full) & has_b_credit;
    assign m_axi_awvalid = bgen_vld & aw_can_issue;
    assign m_axi_awid    = cur_id_r;
    assign m_axi_awaddr  = bgen_addr;
    assign m_axi_awlen   = bgen_len;
    assign m_axi_awsize  = AWSIZE_I[2:0];
    assign m_axi_awburst = 2'b01; // INCR

    // -------------------------------------------------------------------------
    // 4) Independent W Channel Beat Counter & Exact WLAST Generation
    // -------------------------------------------------------------------------
    reg       w_active_r;
    reg [7:0] w_rem_r; // Remaining beats - 1 (0 means current beat is WLAST)

    wire w_fire = m_axi_wvalid & m_axi_wready;
    assign wq_rd_en = (~wq_empty) & ((~w_active_r) | (w_fire & (w_rem_r == 8'd0)));

    always @(posedge aclk) begin
        if (rst) begin
            w_active_r <= 1'b0;
            w_rem_r    <= 8'd0;
        end else if (wq_rd_en) begin
            w_active_r <= 1'b1;
            w_rem_r    <= wq_len;
        end else if (w_fire) begin
            if (w_rem_r == 8'd0) begin
                w_active_r <= 1'b0;
            end else begin
                w_rem_r <= w_rem_r - 8'd1;
            end
        end
    end

    assign m_axi_wvalid  = w_active_r & s_axis_tvalid;
    assign s_axis_tready = w_active_r & m_axi_wready;
    assign m_axi_wdata   = s_axis_tdata;
    assign m_axi_wstrb   = s_axis_tkeep;
    assign m_axi_wlast   = (w_rem_r == 8'd0);

    // -------------------------------------------------------------------------
    // 5) B Response Channel & Error Latch
    // -------------------------------------------------------------------------
    assign m_axi_bready = 1'b1;
    assign busy_o       = (~bgen_cmd_rdy) | bgen_vld | (~all_b_drained) | w_active_r | (~wq_empty);

    always @(posedge aclk) begin
        if (rst) begin
            wr_err_o <= 1'b0;
        end else if (cmd_valid_i && cmd_accept) begin
            wr_err_o <= 1'b0;
        end else if (b_fire && (m_axi_bresp != 2'b00)) begin
            wr_err_o <= 1'b1;
        end
    end

    /* verilator lint_off UNUSED */
    wire unused_ok = (|bgen_beats_unused) ^ bgen_last_unused ^ (|b_cnt_unused) ^
                     b_uf_unused ^ b_of_unused ^ wq_af_unused ^ wq_ae_unused ^
                     (|wq_cnt_unused) ^ (|m_axi_bid);
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
