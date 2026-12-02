// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_prng_xoshiro
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : High-Quality 128-bit State Xoshiro128+ Pseudo-Random Number
//               Generator (period 2^128 - 1, pure XOR/shift/rotate, 0 DSPs).
//               Generates 32 uniform random bits per clock at >400 MHz.
//               Essential for LLM Training Dropout masks, FP8/BF16 Stochastic
//               Rounding, Multinomial/Top-P Sampling, and BIST verification.
// Timing      : Latency = 1 cycle | Throughput = 32 random bits/cycle (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_prng_xoshiro #(
    parameter [127:0] INIT_SEED = 128'h9E3779B9_7F4A7C15_F39CC060_5CEDC834
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         seed_load_i,    // Load non-zero runtime seed
    input  wire [127:0] seed_i,
    input  wire         en_i,           // Advance PRNG state

    output wire [31:0]  rand_o          // Uniform 32-bit pseudo-random output
);

    reg [31:0] s0_r, s1_r, s2_r, s3_r;

    // Xoshiro128+ state transition (Blackman & Vigna)
    wire [31:0] t_w   = s1_r << 9;
    wire [31:0] s2_t  = s2_r ^ s0_r;
    wire [31:0] s3_t  = s3_r ^ s1_r;
    wire [31:0] s1_n  = s1_r ^ s2_t;
    wire [31:0] s0_n  = s0_r ^ s3_t;
    wire [31:0] s2_n  = s2_t ^ t_w;
    wire [31:0] s3_n  = {s3_t[20:0], s3_t[31:21]}; // rotl(s3_t, 11)

    // Guard against all-zero lockup seed
    wire [127:0] safe_seed = (seed_i == 128'd0) ? INIT_SEED : seed_i;

    always @(posedge clk) begin
        if (rst) begin
            s0_r <= INIT_SEED[31:0];
            s1_r <= INIT_SEED[63:32];
            s2_r <= INIT_SEED[95:64];
            s3_r <= INIT_SEED[127:96];
        end else if (seed_load_i) begin
            s0_r <= safe_seed[31:0];
            s1_r <= safe_seed[63:32];
            s2_r <= safe_seed[95:64];
            s3_r <= safe_seed[127:96];
        end else if (en_i) begin
            s0_r <= s0_n;
            s1_r <= s1_n;
            s2_r <= s2_n;
            s3_r <= s3_n;
        end
    end

    assign rand_o = s0_r + s3_r;

endmodule
`default_nettype wire
