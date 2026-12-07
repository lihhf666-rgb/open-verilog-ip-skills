// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_async_fifo
// Category    : Memory & Buffering (CDC)
// Description : Parameterized Dual-Clock Cut-Through AXI4-Stream Asynchronous
//               CDC FIFO with Full Sideband (TDATA, TKEEP, TLAST, TUSER).
//               Composes open_async_fifo with a 2-stage FWFT output prefetch
//               pipeline in m_aclk domain for zero-bubble II=1 streaming.
// Timing      : II=1 full throughput | 2-stage Gray CDC + FWFT output register
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_async_fifo #(
    parameter integer DATA_W    = 32,
    parameter integer KEEP_W    = (DATA_W / 8),
    parameter integer USER_W    = 1,
    parameter integer ADDR_W    = 9,          // Depth = 2**ADDR_W (ADDR_W >= 2)
    parameter         RAM_STYLE = "auto"      // "auto", "block", or "distributed"
) (
    // Slave (Write) clock domain
    input  wire              s_aclk,
    input  wire              s_aresetn,
    input  wire [DATA_W-1:0] s_axis_tdata,
    input  wire [KEEP_W-1:0] s_axis_tkeep,
    input  wire              s_axis_tlast,
    input  wire [USER_W-1:0] s_axis_tuser,
    input  wire              s_axis_tvalid,
    output wire              s_axis_tready,

    // Master (Read) clock domain
    input  wire              m_aclk,
    input  wire              m_aresetn,
    output wire [DATA_W-1:0] m_axis_tdata,
    output wire [KEEP_W-1:0] m_axis_tkeep,
    output wire              m_axis_tlast,
    output wire [USER_W-1:0] m_axis_tuser,
    output wire              m_axis_tvalid,
    input  wire              m_axis_tready
);

    localparam integer PAYLOAD_W = DATA_W + KEEP_W + 1 + USER_W;

    wire                 wr_rst_hi    = ~s_aresetn;
    wire                 rd_rst_hi    = ~m_aresetn;
    wire                 fifo_full_w;
    wire                 fifo_empty_w;
    wire [PAYLOAD_W-1:0] wr_payload_w = {s_axis_tuser, s_axis_tlast, s_axis_tkeep, s_axis_tdata};
    wire [PAYLOAD_W-1:0] core_rd_data_w;

    assign s_axis_tready = ~fifo_full_w;

    // -------------------------------------------------------------------------
    // 2-Stage FWFT Output Prefetch Pipeline in m_aclk Domain
    // Stage 1 = core_rd_data_w (1-cycle synchronous RAM output inside async FIFO)
    // Stage 2 = out_data_r     (registered AXI-Stream output)
    // -------------------------------------------------------------------------
    reg                 s1_vld_r;
    reg                 out_vld_r;
    reg [PAYLOAD_W-1:0] out_data_r;

    wire out_fire_w   = out_vld_r & m_axis_tready;
    wire out_accept_w = (~out_vld_r) | out_fire_w;
    wire s1_move_w    = s1_vld_r & out_accept_w;
    wire s1_accept_w  = (~s1_vld_r) | s1_move_w;
    wire core_rd_en_w = (~fifo_empty_w) & s1_accept_w;

    always @(posedge m_aclk) begin
        if (rd_rst_hi) begin
            s1_vld_r  <= 1'b0;
            out_vld_r <= 1'b0;
        end else begin
            if (s1_accept_w) begin
                s1_vld_r <= ~fifo_empty_w;
            end
            if (out_accept_w) begin
                out_vld_r <= s1_vld_r;
            end
        end
    end

    // Non-reset datapath register for clean control sets and higher Fmax
    always @(posedge m_aclk) begin
        if (s1_move_w) begin
            out_data_r <= core_rd_data_w;
        end
    end

    assign m_axis_tvalid = out_vld_r;
    assign m_axis_tdata  = out_data_r[0 +: DATA_W];
    assign m_axis_tkeep  = out_data_r[DATA_W +: KEEP_W];
    assign m_axis_tlast  = out_data_r[DATA_W + KEEP_W];
    assign m_axis_tuser  = out_data_r[DATA_W + KEEP_W + 1 +: USER_W];

    // -------------------------------------------------------------------------
    // Underlying Gray-Code Async FIFO (reusing open_async_fifo)
    // -------------------------------------------------------------------------
    open_async_fifo #(
        .DATA_W    (PAYLOAD_W),
        .ADDR_W    (ADDR_W),
        .RAM_STYLE (RAM_STYLE)
    ) u_async_fifo (
        .wr_clk     (s_aclk),
        .wr_rst     (wr_rst_hi),
        .wr_en_i    (s_axis_tvalid & s_axis_tready),
        .wr_data_i  (wr_payload_w),
        .wr_full_o  (fifo_full_w),
        .rd_clk     (m_aclk),
        .rd_rst     (rd_rst_hi),
        .rd_en_i    (core_rd_en_w),
        .rd_data_o  (core_rd_data_w),
        .rd_empty_o (fifo_empty_w)
    );

endmodule
`default_nettype wire
