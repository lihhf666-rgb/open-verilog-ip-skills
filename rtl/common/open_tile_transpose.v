// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_tile_transpose
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Zero-Bubble Double-Buffered N x N Streaming Matrix Transposer.
//               Accepts row-major tiles (r=0..N-1, c=0..N-1) and emits column-
//               major transposed tiles (c=0..N-1, r=0..N-1) at full II=1 rate.
//               Key Optimizations:
//                 1. Unified dual-bank synchronous RAM mem[{bank, row, col}]
//                    eliminates 2:1 output bank mux and infers BRAM/LUTRAM cleanly
//                    even for large 16x16 / 32x32 tiles!
//                 2. Registered output stage cuts all RAM-to-output comb delay.
// Timing      : Tile latency = N*N + 1 cycles | Steady throughput = II=1 | >400 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_tile_transpose #(
    parameter integer DATA_W    = 16,
    parameter integer N_LOG2    = 2,       // Tile size N = 2**N_LOG2 (e.g. 2->4x4, 3->8x8)
    parameter         RAM_STYLE = "auto"   // "auto", "distributed", or "block"
) (
    input  wire              clk,
    input  wire              rst,

    // Row-major input tile stream
    input  wire              s_valid_i,
    output wire              s_ready_o,
    input  wire [DATA_W-1:0] s_data_i,

    // Column-major transposed output tile stream
    output wire              m_valid_o,
    input  wire              m_ready_i,
    output wire [DATA_W-1:0] m_data_o,
    output wire              m_last_o
);

    localparam integer      ADDR_W  = 2 * N_LOG2;
    localparam integer      TOTAL_D = (1 << (ADDR_W + 1)); // 2 ping-pong banks
    localparam [N_LOG2-1:0] MAX_I   = {N_LOG2{1'b1}};
    localparam [N_LOG2-1:0] ZERO_I  = {N_LOG2{1'b0}};
    localparam [N_LOG2-1:0] ONE_I   = {{(N_LOG2-1){1'b0}}, 1'b1};

    (* ram_style = RAM_STYLE *)
    reg [DATA_W-1:0] mem [0:TOTAL_D-1];

    wire prod_rdy, prod_bank;
    wire cons_vld, cons_bank;
    wire bf_unused, be_unused;

    // Producer (row-major write: col advances fastest)
    reg [N_LOG2-1:0] wr_row_r, wr_col_r;
    wire             wr_fire = s_valid_i & prod_rdy;
    wire             wr_last = (wr_row_r == MAX_I) & (wr_col_r == MAX_I);
    wire [ADDR_W:0]  wr_addr = {prod_bank, wr_row_r, wr_col_r};

    // Consumer (column-major synchronous read -> registered output)
    reg              out_vld_r;
    reg [DATA_W-1:0] out_data_r;
    reg              out_last_r;

    reg [N_LOG2-1:0] rd_row_r, rd_col_r;
    wire             out_accept = (~out_vld_r) | m_ready_i;
    wire             rd_fire    = cons_vld & out_accept;
    wire             rd_last    = (rd_row_r == MAX_I) & (rd_col_r == MAX_I);
    wire [ADDR_W:0]  rd_addr    = {cons_bank, rd_row_r, rd_col_r};

    open_pingpong_ctrl u_pp (
        .clk          (clk),
        .rst          (rst),
        .prod_done_i  (wr_fire & wr_last),
        .prod_rdy_o   (prod_rdy),
        .prod_bank_o  (prod_bank),
        .cons_done_i  (rd_fire & rd_last),
        .cons_vld_o   (cons_vld),
        .cons_bank_o  (cons_bank),
        .both_full_o  (bf_unused),
        .both_empty_o (be_unused)
    );

    // Synchronous SDP memory access (100% BRAM & LUTRAM inferable)
    always @(posedge clk) begin
        if (wr_fire) begin
            mem[wr_addr] <= s_data_i;
        end
        if (rd_fire) begin
            out_data_r <= mem[rd_addr];
            out_last_r <= rd_last;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            wr_row_r  <= ZERO_I;
            wr_col_r  <= ZERO_I;
            rd_row_r  <= ZERO_I;
            rd_col_r  <= ZERO_I;
            out_vld_r <= 1'b0;
        end else begin
            if (wr_fire) begin
                if (wr_col_r == MAX_I) begin
                    wr_col_r <= ZERO_I;
                    wr_row_r <= wr_row_r + ONE_I;
                end else begin
                    wr_col_r <= wr_col_r + ONE_I;
                end
            end

            if (rd_fire) begin
                out_vld_r <= 1'b1;
                if (rd_row_r == MAX_I) begin
                    rd_row_r <= ZERO_I;
                    rd_col_r <= rd_col_r + ONE_I;
                end else begin
                    rd_row_r <= rd_row_r + ONE_I;
                end
            end else if (out_vld_r && m_ready_i) begin
                out_vld_r <= 1'b0;
            end
        end
    end

    assign s_ready_o = prod_rdy;
    assign m_valid_o = out_vld_r;
    assign m_data_o  = out_data_r;
    assign m_last_o  = out_last_r;

    /* verilator lint_off UNUSED */
    wire unused_ok = bf_unused ^ be_unused;
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
