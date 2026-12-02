// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axi_rd_engine
// Category    : Stream, Bus & Protocol Algebra
// Description : Reusable AXI4 Read Transaction Engine composing:
//                 - open_axi_burst_gen (4KB-safe burst planning)
//                 - open_sync_fifo     (outstanding burst last-flag queue)
//                 - open_credit_ctrl   (outstanding AR/R credit & drain)
//               Drives decoupled AR and R channels, streams read beats onto
//               AXI4-Stream with exact m_axis_tlast on the final beat of the
//               transfer, tracks RRESP errors, and signals busy_o drain.
// Timing      : Decoupled AR/R pipelined execution | II=1 R beat streaming
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axi_rd_engine #(
    parameter integer ADDR_W          = 32,
    parameter integer LEN_W           = 24,
    parameter integer DATA_W          = 64,
    parameter integer ID_W            = 4,
    parameter integer MAX_BURST_BEATS = 16,
    parameter integer OUTST_LOG2      = 3    // Max outstanding bursts = 2**OUTST_LOG2
) (
    input  wire                aclk,
    input  wire                aresetn,

    // High-level read transfer command
    input  wire                cmd_valid_i,
    output wire                cmd_ready_o,
    input  wire [ADDR_W-1:0]   cmd_addr_i,
    input  wire [LEN_W-1:0]    cmd_bytes_i,
    input  wire [ID_W-1:0]     cmd_id_i,

    // AXI4 Master Read Interface (AR / R)
    output wire [ID_W-1:0]     m_axi_arid,
    output wire [ADDR_W-1:0]   m_axi_araddr,
    output wire [7:0]          m_axi_arlen,
    output wire [2:0]          m_axi_arsize,
    output wire [1:0]          m_axi_arburst,
    output wire                m_axi_arvalid,
    input  wire                m_axi_arready,

    input  wire [ID_W-1:0]     m_axi_rid,
    input  wire [DATA_W-1:0]   m_axi_rdata,
    input  wire [1:0]          m_axi_rresp,
    input  wire                m_axi_rlast,
    input  wire                m_axi_rvalid,
    output wire                m_axi_rready,

    // Read data stream (AXI4-Stream)
    output wire [DATA_W-1:0]   m_axis_tdata,
    output wire [DATA_W/8-1:0] m_axis_tkeep,
    output wire                m_axis_tvalid,
    input  wire                m_axis_tready,
    output wire                m_axis_tlast,

    // Status
    output wire                busy_o,
    output reg                 rd_err_o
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
    localparam integer ARSIZE_I   = (BEAT_BYTES <= 1) ? 0 : clog2(BEAT_BYTES);
    localparam integer MAX_OUTST  = (1 << OUTST_LOG2);

    // -------------------------------------------------------------------------
    // 1. Burst Planner (4KB-boundary safe)
    // -------------------------------------------------------------------------
    wire              bgen_cmd_ready;
    wire              bgen_valid;
    wire              bgen_ready;
    wire [ADDR_W-1:0] bgen_addr;
    wire [7:0]        bgen_len;
    /* verilator lint_off UNUSED */
    wire [8:0]        bgen_beats_unused;
    /* verilator lint_on UNUSED */
    wire              bgen_last;

    // Gate new command until prior command's last burst has left burst_gen
    // so cmd_id_r stays coherent across all bursts of a command.
    assign cmd_ready_o = bgen_cmd_ready & (~bgen_valid);
    wire cmd_fire      = cmd_valid_i & cmd_ready_o;

    reg [ID_W-1:0] cmd_id_r;
    always @(posedge aclk) begin
        if (cmd_fire) begin
            cmd_id_r <= cmd_id_i;
        end
    end

    open_axi_burst_gen #(
        .ADDR_W          (ADDR_W),
        .LEN_W           (LEN_W),
        .DATA_W          (DATA_W),
        .MAX_BURST_BEATS (MAX_BURST_BEATS)
    ) u_bgen (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .cmd_valid_i   (cmd_fire),
        .cmd_ready_o   (bgen_cmd_ready),
        .cmd_addr_i    (cmd_addr_i),
        .cmd_bytes_i   (cmd_bytes_i),
        .burst_valid_o (bgen_valid),
        .burst_ready_i (bgen_ready),
        .burst_addr_o  (bgen_addr),
        .burst_len_o   (bgen_len),
        .burst_beats_o (bgen_beats_unused),
        .burst_last_o  (bgen_last)
    );

    // -------------------------------------------------------------------------
    // 2. Outstanding Credit Tracker + Per-Burst Final-Burst Flag Queue
    // -------------------------------------------------------------------------
    wire cred_has;
    wire cred_all_ret;
    wire lq_full;
    wire lq_empty;
    wire lq_is_last;
    /* verilator lint_off UNUSED */
    wire [OUTST_LOG2:0] cred_cnt_unused;
    wire                cred_uf_unused;
    wire                cred_of_unused;
    wire                lq_af_unused;
    wire                lq_ae_unused;
    wire [OUTST_LOG2:0] lq_cnt_unused;
    /* verilator lint_on UNUSED */

    wire ar_can_issue = bgen_valid & cred_has & (~lq_full);
    assign m_axi_arvalid = ar_can_issue;
    assign m_axi_arid    = cmd_id_r;
    assign m_axi_araddr  = bgen_addr;
    assign m_axi_arlen   = bgen_len;
    assign m_axi_arsize  = ARSIZE_I[2:0];
    assign m_axi_arburst = 2'b01; // INCR

    wire ar_fire    = ar_can_issue & m_axi_arready;
    assign bgen_ready = ar_fire;

    wire r_can_pass = m_axi_rvalid & (~lq_empty);
    wire r_fire     = r_can_pass & m_axis_tready;
    wire r_last_fin = r_fire & m_axi_rlast;

    open_credit_ctrl #(
        .MAX_CREDITS (MAX_OUTST),
        .CNT_W       (OUTST_LOG2 + 1)
    ) u_cred (
        .clk             (aclk),
        .rst             (~aresetn),
        .alloc_i         (ar_fire),
        .free_i          (r_last_fin),
        .has_credit_o    (cred_has),
        .all_returned_o  (cred_all_ret),
        .credit_cnt_o    (cred_cnt_unused),
        .err_underflow_o (cred_uf_unused),
        .err_overflow_o  (cred_of_unused)
    );

    open_sync_fifo #(
        .DATA_W    (1),
        .ADDR_W    (OUTST_LOG2),
        .FWFT      (1),
        .AF_THRESH (MAX_OUTST - 1),
        .AE_THRESH (1),
        .RAM_STYLE ("distributed")
    ) u_last_q (
        .clk            (aclk),
        .rst            (~aresetn),
        .wr_en_i        (ar_fire),
        .wr_data_i      (bgen_last),
        .full_o         (lq_full),
        .almost_full_o  (lq_af_unused),
        .rd_en_i        (r_last_fin),
        .rd_data_o      (lq_is_last),
        .empty_o        (lq_empty),
        .almost_empty_o (lq_ae_unused),
        .count_o        (lq_cnt_unused)
    );

    // -------------------------------------------------------------------------
    // 3. R-Channel to AXI4-Stream Pass-Through & RRESP Error Latch
    // -------------------------------------------------------------------------
    assign m_axis_tdata  = m_axi_rdata;
    assign m_axis_tkeep  = {BEAT_BYTES{1'b1}};
    assign m_axis_tvalid = r_can_pass;
    assign m_axis_tlast  = m_axi_rlast & lq_is_last;
    assign m_axi_rready  = m_axis_tready & (~lq_empty);

    always @(posedge aclk) begin
        if (!aresetn) begin
            rd_err_o <= 1'b0;
        end else begin
            if (cmd_fire) begin
                rd_err_o <= 1'b0;
            end else if (r_fire && (m_axi_rresp != 2'b00)) begin
                rd_err_o <= 1'b1;
            end
        end
    end

    assign busy_o = (~bgen_cmd_ready) | bgen_valid | (~cred_all_ret);

    /* verilator lint_off UNUSED */
    wire unused_rid = |m_axi_rid;
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
