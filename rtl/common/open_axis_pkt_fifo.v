// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_pkt_fifo
// Category    : Memory, FIFO & Buffering / Stream & Network
// Description : Store-and-Forward AXI4-Stream Packet/Frame FIFO with Atomic
//               Error & Overflow Rollback (composes open_sdp_ram for BRAM).
//               - Exposes downstream beats ONLY after a complete, error-free
//                 TLAST-terminated packet is committed.
//               - If s_axis_tuser_err=1 on any beat (or FIFO overflows when
//                 DROP_ON_FULL=1), atomically rolls back the speculative write
//                 pointer to the last committed packet boundary without
//                 corrupting previously committed packets.
// Timing      : II=1 streaming | True BRAM inference | Zero bad-frame leakage
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_pkt_fifo #(
    parameter integer DATA_W       = 32,
    parameter integer KEEP_W       = 4,
    parameter integer ADDR_W       = 9,        // Depth = 2**ADDR_W (e.g. 512)
    parameter integer DROP_ON_FULL = 1,        // 1 = drop frame on overflow, 0 = backpressure
    parameter         RAM_STYLE    = "block"
) (
    input  wire              aclk,
    input  wire              aresetn,

    // Slave AXI4-Stream (with per-beat error flag)
    input  wire [DATA_W-1:0] s_axis_tdata,
    input  wire [KEEP_W-1:0] s_axis_tkeep,
    input  wire              s_axis_tvalid,
    output wire              s_axis_tready,
    input  wire              s_axis_tlast,
    input  wire              s_axis_tuser_err,

    // Master AXI4-Stream (complete good frames only)
    output wire [DATA_W-1:0] m_axis_tdata,
    output wire [KEEP_W-1:0] m_axis_tkeep,
    output wire              m_axis_tvalid,
    input  wire              m_axis_tready,
    output wire              m_axis_tlast,

    // Status
    output reg               pkt_dropped_o,
    output wire [ADDR_W:0]   committed_beats_o
);

    localparam integer PAY_W = DATA_W + KEEP_W + 1;
    localparam [ADDR_W:0] PTR_ZERO = {(ADDR_W+1){1'b0}};
    localparam [ADDR_W:0] PTR_ONE  = {{ADDR_W{1'b0}}, 1'b1};

    // -------------------------------------------------------------------------
    // 1. Write Side: Speculative vs Committed Pointer with Atomic Rollback
    // -------------------------------------------------------------------------
    reg [ADDR_W:0] wr_spec_r;
    reg [ADDR_W:0] wr_commit_r;
    reg [ADDR_W:0] rd_ptr_r;
    reg            pkt_bad_r;

    wire fifo_full_w = (wr_spec_r[ADDR_W] != rd_ptr_r[ADDR_W]) &&
                       (wr_spec_r[ADDR_W-1:0] == rd_ptr_r[ADDR_W-1:0]);

    assign s_axis_tready = (DROP_ON_FULL != 0) ? 1'b1 : (~fifo_full_w);
    wire s_fire          = s_axis_tvalid & s_axis_tready;

    wire beat_ovf_err = (DROP_ON_FULL != 0) & fifo_full_w;
    wire beat_bad     = pkt_bad_r | s_axis_tuser_err | beat_ovf_err;
    wire ram_wr_en    = s_fire & (~beat_bad);

    wire [PAY_W-1:0] ram_din = {s_axis_tlast, s_axis_tkeep, s_axis_tdata};

    always @(posedge aclk) begin
        if (!aresetn) begin
            wr_spec_r     <= PTR_ZERO;
            wr_commit_r   <= PTR_ZERO;
            pkt_bad_r     <= 1'b0;
            pkt_dropped_o <= 1'b0;
        end else begin
            pkt_dropped_o <= 1'b0;
            if (s_fire) begin
                if (s_axis_tlast) begin
                    if (beat_bad) begin
                        // Atomic rollback to last committed packet boundary
                        wr_spec_r     <= wr_commit_r;
                        pkt_bad_r     <= 1'b0;
                        pkt_dropped_o <= 1'b1;
                    end else begin
                        // Atomic commit of complete error-free packet
                        wr_spec_r   <= wr_spec_r + PTR_ONE;
                        wr_commit_r <= wr_spec_r + PTR_ONE;
                        pkt_bad_r   <= 1'b0;
                    end
                end else begin
                    if (beat_bad) begin
                        pkt_bad_r <= 1'b1;
                    end else begin
                        wr_spec_r <= wr_spec_r + PTR_ONE;
                    end
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 2. Read Side: Store-and-Forward FWFT Prefetch from open_sdp_ram
    // -------------------------------------------------------------------------
    // Because wr_commit_r ONLY advances at good TLAST boundaries,
    // (rd_ptr_r != wr_commit_r) guarantees >= 1 complete committed packet.
    reg              out_vld_r;
    reg              hold_vld_r;
    reg [PAY_W-1:0]  hold_pay_r;

    wire rd_avail   = (rd_ptr_r != wr_commit_r);
    wire out_accept = (~out_vld_r) | m_axis_tready;
    wire ram_rd_en  = rd_avail & out_accept;

    wire [PAY_W-1:0] ram_dout;

    always @(posedge aclk) begin
        if (!aresetn) begin
            rd_ptr_r   <= PTR_ZERO;
            out_vld_r  <= 1'b0;
            hold_vld_r <= 1'b0;
        end else begin
            if (out_vld_r && !m_axis_tready && !hold_vld_r) begin
                hold_vld_r <= 1'b1;
                hold_pay_r <= ram_dout;
            end else if (m_axis_tready) begin
                hold_vld_r <= 1'b0;
            end

            if (out_accept) begin
                if (rd_avail) begin
                    rd_ptr_r  <= rd_ptr_r + PTR_ONE;
                    out_vld_r <= 1'b1;
                end else begin
                    out_vld_r <= 1'b0;
                end
            end
        end
    end

    wire [PAY_W-1:0] out_pay = hold_vld_r ? hold_pay_r : ram_dout;

    assign m_axis_tdata  = out_pay[0 +: DATA_W];
    assign m_axis_tkeep  = out_pay[DATA_W +: KEEP_W];
    assign m_axis_tlast  = out_pay[PAY_W-1];
    assign m_axis_tvalid = out_vld_r;

    assign committed_beats_o = wr_commit_r - rd_ptr_r;

    // -------------------------------------------------------------------------
    // 3. Synchronous Simple Dual-Port RAM (BRAM-inferred)
    // -------------------------------------------------------------------------
    open_sdp_ram #(
        .DATA_W      (PAY_W),
        .ADDR_W      (ADDR_W),
        .RAM_STYLE   (RAM_STYLE),
        .USE_OUT_REG (0)
    ) u_ram (
        .wr_clk    (aclk),
        .wr_en_i   (ram_wr_en),
        .wr_addr_i (wr_spec_r[ADDR_W-1:0]),
        .wr_data_i (ram_din),
        .rd_clk    (aclk),
        .rd_en_i   (ram_rd_en),
        .rd_addr_i (rd_ptr_r[ADDR_W-1:0]),
        .rd_data_o (ram_dout)
    );

endmodule
`default_nettype wire
