// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_async_fifo
// Category    : Memory & Buffering (CDC)
// Description : Parameterized Gray-Code Asynchronous CDC FIFO (Standard 1-cycle
//               read). Composes open_cdc_sync + open_sdp_ram from rtl/common/.
// Timing      : 1-cycle read | 2-stage Gray pointer CDC sync | Registered flags
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================

`timescale 1ns / 1ps
`default_nettype none

module open_async_fifo #(
    parameter integer DATA_W    = 32,
    parameter integer ADDR_W    = 9,        // Depth = 2**ADDR_W (ADDR_W >= 2)
    parameter         RAM_STYLE = "auto"    // "auto", "block", or "distributed"
) (
    // Write clock domain
    input  wire              wr_clk,
    input  wire              wr_rst,
    input  wire              wr_en_i,
    input  wire [DATA_W-1:0] wr_data_i,
    output wire              wr_full_o,

    // Read clock domain
    input  wire              rd_clk,
    input  wire              rd_rst,
    input  wire              rd_en_i,
    output wire [DATA_W-1:0] rd_data_o,
    output wire              rd_empty_o
);

    localparam [ADDR_W:0] PTR_ZERO = {(ADDR_W+1){1'b0}};
    localparam [ADDR_W:0] PTR_ONE  = {{ADDR_W{1'b0}}, 1'b1};

    // -------------------------------------------------------------------------
    // Write Clock Domain
    // -------------------------------------------------------------------------
    reg  [ADDR_W:0] wr_bin_r;
    reg  [ADDR_W:0] wr_gray_r;
    reg             wr_full_r;

    wire            wr_fire;
    wire [ADDR_W:0] wr_bin_next;
    wire [ADDR_W:0] wr_gray_next;
    wire [ADDR_W:0] rd_gray_sync_w;
    wire            wr_full_next;

    assign wr_fire      = wr_en_i & (~wr_full_r);
    assign wr_bin_next  = wr_bin_r + (wr_fire ? PTR_ONE : PTR_ZERO);
    assign wr_gray_next = wr_bin_next ^ (wr_bin_next >> 1);

    // Full when MSBs [ADDR_W:ADDR_W-1] are inverted and lower bits match synced rd_gray
    assign wr_full_next = (wr_gray_next == {~rd_gray_sync_w[ADDR_W:ADDR_W-1],
                                             rd_gray_sync_w[ADDR_W-2:0]});

    always @(posedge wr_clk) begin
        if (wr_rst) begin
            wr_bin_r  <= PTR_ZERO;
            wr_gray_r <= PTR_ZERO;
            wr_full_r <= 1'b0;
        end else begin
            wr_bin_r  <= wr_bin_next;
            wr_gray_r <= wr_gray_next;
            wr_full_r <= wr_full_next;
        end
    end

    assign wr_full_o = wr_full_r;

    // -------------------------------------------------------------------------
    // Read Clock Domain
    // -------------------------------------------------------------------------
    reg  [ADDR_W:0] rd_bin_r;
    reg  [ADDR_W:0] rd_gray_r;
    reg             rd_empty_r;

    wire            rd_fire;
    wire [ADDR_W:0] rd_bin_next;
    wire [ADDR_W:0] rd_gray_next;
    wire [ADDR_W:0] wr_gray_sync_r;
    wire            rd_empty_next;

    assign rd_fire       = rd_en_i & (~rd_empty_r);
    assign rd_bin_next   = rd_bin_r + (rd_fire ? PTR_ONE : PTR_ZERO);
    assign rd_gray_next  = rd_bin_next ^ (rd_bin_next >> 1);
    assign rd_empty_next = (rd_gray_next == wr_gray_sync_r);

    always @(posedge rd_clk) begin
        if (rd_rst) begin
            rd_bin_r   <= PTR_ZERO;
            rd_gray_r  <= PTR_ZERO;
            rd_empty_r <= 1'b1;
        end else begin
            rd_bin_r   <= rd_bin_next;
            rd_gray_r  <= rd_gray_next;
            rd_empty_r <= rd_empty_next;
        end
    end

    assign rd_empty_o = rd_empty_r;

    // -------------------------------------------------------------------------
    // Gray-Code Pointer CDC Synchronizers (reusing open_cdc_sync)
    // -------------------------------------------------------------------------
    open_cdc_sync #(
        .STAGES   (2),
        .WIDTH    (ADDR_W + 1),
        .INIT_VAL (1'b0)
    ) u_rd2wr_sync (
        .dst_clk   (wr_clk),
        .dst_rst   (wr_rst),
        .src_sig_i (rd_gray_r),
        .dst_sig_o (rd_gray_sync_w)
    );

    open_cdc_sync #(
        .STAGES   (2),
        .WIDTH    (ADDR_W + 1),
        .INIT_VAL (1'b0)
    ) u_wr2rd_sync (
        .dst_clk   (rd_clk),
        .dst_rst   (rd_rst),
        .src_sig_i (wr_gray_r),
        .dst_sig_o (wr_gray_sync_r)
    );

    // -------------------------------------------------------------------------
    // Dual-Clock Backing Storage (reusing open_sdp_ram)
    // -------------------------------------------------------------------------
    open_sdp_ram #(
        .DATA_W      (DATA_W),
        .ADDR_W      (ADDR_W),
        .USE_OUT_REG (0),
        .RAM_STYLE   (RAM_STYLE)
    ) u_mem (
        .wr_clk    (wr_clk),
        .wr_en_i   (wr_fire),
        .wr_addr_i (wr_bin_r[ADDR_W-1:0]),
        .wr_data_i (wr_data_i),
        .rd_clk    (rd_clk),
        .rd_en_i   (rd_fire),
        .rd_addr_i (rd_bin_r[ADDR_W-1:0]),
        .rd_data_o (rd_data_o)
    );

endmodule

`default_nettype wire
