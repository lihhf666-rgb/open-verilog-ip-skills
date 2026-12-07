// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_fifo
// Category    : Memory & Buffering
// Description : Parameterized Single-Clock Cut-Through AXI4-Stream FIFO with
//               Full Sideband (TDATA, TKEEP, TLAST, TUSER). Composes
//               open_sync_fifo (FWFT mode) from rtl/common/.
// Timing      : Cut-through FWFT | 0-cycle output handshake | II=1 throughput
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_fifo #(
    parameter integer DATA_W    = 32,
    parameter integer KEEP_W    = (DATA_W / 8),
    parameter integer USER_W    = 1,
    parameter integer ADDR_W    = 9,          // Depth = 2**ADDR_W (+2 FWFT prefetch)
    parameter         RAM_STYLE = "auto"      // "auto", "block", or "distributed"
) (
    input  wire              aclk,
    input  wire              aresetn,

    input  wire [DATA_W-1:0] s_axis_tdata,
    input  wire [KEEP_W-1:0] s_axis_tkeep,
    input  wire              s_axis_tlast,
    input  wire [USER_W-1:0] s_axis_tuser,
    input  wire              s_axis_tvalid,
    output wire              s_axis_tready,

    output wire [DATA_W-1:0] m_axis_tdata,
    output wire [KEEP_W-1:0] m_axis_tkeep,
    output wire              m_axis_tlast,
    output wire [USER_W-1:0] m_axis_tuser,
    output wire              m_axis_tvalid,
    input  wire              m_axis_tready,

    output wire [ADDR_W:0]   count_o
);

    localparam integer PAYLOAD_W = DATA_W + KEEP_W + 1 + USER_W;

    wire                 rst_hi = ~aresetn;
    wire                 fifo_full_w;
    wire                 fifo_empty_w;
    wire                 unused_af_w;
    wire                 unused_ae_w;
    wire [PAYLOAD_W-1:0] wr_payload_w = {s_axis_tuser, s_axis_tlast, s_axis_tkeep, s_axis_tdata};
    wire [PAYLOAD_W-1:0] rd_payload_w;

    assign s_axis_tready = ~fifo_full_w;
    assign m_axis_tvalid = ~fifo_empty_w;
    assign m_axis_tdata  = rd_payload_w[0 +: DATA_W];
    assign m_axis_tkeep  = rd_payload_w[DATA_W +: KEEP_W];
    assign m_axis_tlast  = rd_payload_w[DATA_W + KEEP_W];
    assign m_axis_tuser  = rd_payload_w[DATA_W + KEEP_W + 1 +: USER_W];

    wire unused_ok = &{1'b0, unused_af_w, unused_ae_w};

    open_sync_fifo #(
        .DATA_W    (PAYLOAD_W),
        .ADDR_W    (ADDR_W),
        .FWFT      (1),
        .RAM_STYLE (RAM_STYLE)
    ) u_fifo (
        .clk            (aclk),
        .rst            (rst_hi),
        .wr_en_i        (s_axis_tvalid & s_axis_tready),
        .wr_data_i      (wr_payload_w),
        .full_o         (fifo_full_w),
        .almost_full_o  (unused_af_w),
        .rd_en_i        (m_axis_tvalid & m_axis_tready),
        .rd_data_o      (rd_payload_w),
        .empty_o        (fifo_empty_w),
        .almost_empty_o (unused_ae_w),
        .count_o        (count_o)
    );

endmodule
`default_nettype wire
