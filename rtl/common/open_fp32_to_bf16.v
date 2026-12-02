// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_fp32_to_bf16
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Single-Cycle Registered FP32 -> BF16 Down-Converter supporting
//               both IEEE Round-to-Nearest-Even (RNE, sr_en_i=0) and Unbiased
//               Stochastic Rounding (SR, sr_en_i=1, fed by open_prng_xoshiro).
//               Properly canonicalizes NaNs (0x7FC0/0xFFC0), preserves Inf,
//               flushes subnormals to signed zero, and handles mantissa-carry
//               overflow into exponent/Inf cleanly via unified 31-bit addition.
// Timing      : Latency = 1 cycle | Throughput = 1 conversion/cycle (II=1) | >400 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_fp32_to_bf16 (
    input  wire        clk,
    input  wire        rst,
    input  wire        ce_i,

    input  wire        in_valid_i,
    input  wire        sr_en_i,      // 0 = RNE, 1 = Stochastic Rounding
    input  wire [15:0] rnd_bits_i,   // 16 uniform random bits (used when sr_en_i=1)
    input  wire [31:0] in_fp32_i,

    output reg         out_valid_o,
    output reg  [15:0] out_bf16_o
);

    wire        sign_w = in_fp32_i[31];
    wire [7:0]  exp_w  = in_fp32_i[30:23];
    wire [22:0] frac_w = in_fp32_i[22:0];

    wire is_exp_ff = (exp_w == 8'hFF);
    wire is_nan    = is_exp_ff & (|frac_w);
    wire is_inf    = is_exp_ff & (~(|frac_w));
    wire is_zero   = (exp_w == 8'h00);

    // Exact 1-adder RNE bias (0x7FFF + lsb_kept) vs unbiased Stochastic bias (rnd_bits_i)
    wire [15:0] rne_bias = 16'h7FFF + {15'd0, in_fp32_i[16]};
    wire [15:0] bias_sel = sr_en_i ? rnd_bits_i : rne_bias;
    wire [30:0] rounded  = in_fp32_i[30:0] + {15'd0, bias_sel};

    reg [15:0] bf16_next_c;
    always @(*) begin
        if (is_nan) begin
            bf16_next_c = {sign_w, 8'hFF, 7'h40}; // Canonical quiet NaN
        end else if (is_inf) begin
            bf16_next_c = {sign_w, 8'hFF, 7'h00};
        end else if (is_zero) begin
            bf16_next_c = {sign_w, 15'd0};        // Flush subnormal/zero
        end else begin
            bf16_next_c = {sign_w, rounded[30:16]};
        end
    end

    /* verilator lint_off UNUSED */
    wire unused_rnd_lsb = |rounded[15:0];
    /* verilator lint_on UNUSED */

    always @(posedge clk) begin
        if (rst) begin
            out_valid_o <= 1'b0;
        end else if (ce_i) begin
            out_valid_o <= in_valid_i;
        end
    end

    always @(posedge clk) begin
        if (ce_i) begin
            out_bf16_o <= bf16_next_c;
        end
    end

endmodule
`default_nettype wire
