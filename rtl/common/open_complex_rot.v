// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_complex_rot
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : 2-Stage DSP48-Friendly Complex Multiplier & 2D RoPE Rotator.
//               Computes:
//                 conj_i == 0 (Forward RoPE / FFT / Mixer):
//                   y_re = (x_re * cos - x_im * sin) >>> FRAC_BITS
//                   y_im = (x_re * sin + x_im * cos) >>> FRAC_BITS
//                 conj_i == 1 (Backward dRoPE Gradient / IFFT Conjugate):
//                   y_re = (x_re * cos + x_im * sin) >>> FRAC_BITS
//                   y_im = (x_im * cos - x_re * sin) >>> FRAC_BITS
//               Wait: notice for Backward dRoPE (rotating by -theta, cos(-t)=cos,
//               sin(-t)=-sin):
//                   y_re =  x_re * cos + x_im * sin
//                   y_im = -x_re * sin + x_im * cos  (exact transpose of R(theta)!)
// Timing      : Latency = 2 cycles (MREG + PREG) | Throughput = II=1 | >300 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_complex_rot #(
    parameter integer DATA_W    = 16,   // Signed input/output component width
    parameter integer COEF_W    = 16,   // Signed cos/sin twiddle width (e.g. Q1.14)
    parameter integer FRAC_BITS = 14    // Right-shift applied after multiply-add
) (
    input  wire                     clk,
    input  wire                     rst,
    input  wire                     ce_i,

    input  wire                     in_valid_i,
    input  wire                     conj_i,     // 0 = +theta (Fwd), 1 = -theta (Bwd/Conj)
    input  wire signed [DATA_W-1:0] x_re_i,
    input  wire signed [DATA_W-1:0] x_im_i,
    input  wire signed [COEF_W-1:0] cos_i,
    input  wire signed [COEF_W-1:0] sin_i,

    output wire                     out_valid_o,
    output reg  signed [DATA_W-1:0] y_re_o,
    output reg  signed [DATA_W-1:0] y_im_o
);

    localparam integer PROD_W = DATA_W + COEF_W;
    localparam integer SUM_W  = PROD_W + 1;
    localparam integer SHF_W  = SUM_W - FRAC_BITS;
    localparam signed [DATA_W-1:0] MAX_O = {1'b0, {(DATA_W-1){1'b1}}};
    localparam signed [DATA_W-1:0] MIN_O = {1'b1, {(DATA_W-1){1'b0}}};

    // Stage 1: Four parallel DSP MREG products
    reg signed [PROD_W-1:0] p_rc_r, p_is_r, p_rs_r, p_ic_r;
    reg                     s1_conj_r;
    reg [1:0]               vld_pipe_r;

    always @(posedge clk) begin
        if (rst) begin
            vld_pipe_r <= 2'b00;
        end else if (ce_i) begin
            vld_pipe_r <= {vld_pipe_r[0], in_valid_i};
        end
    end

    always @(posedge clk) begin
        if (ce_i) begin
            p_rc_r    <= x_re_i * cos_i;
            p_is_r    <= x_im_i * sin_i;
            p_rs_r    <= x_re_i * sin_i;
            p_ic_r    <= x_im_i * cos_i;
            s1_conj_r <= conj_i;
        end
    end

    // Stage 2: Add/Sub + Round-Half-Up + Signed Saturation
    wire signed [SUM_W-1:0] rc_ext = {p_rc_r[PROD_W-1], p_rc_r};
    wire signed [SUM_W-1:0] is_ext = {p_is_r[PROD_W-1], p_is_r};
    wire signed [SUM_W-1:0] rs_ext = {p_rs_r[PROD_W-1], p_rs_r};
    wire signed [SUM_W-1:0] ic_ext = {p_ic_r[PROD_W-1], p_ic_r};

    localparam signed [SUM_W-1:0] RND_HALF = (FRAC_BITS > 0)
        ? ({{(SUM_W-1){1'b0}}, 1'b1} << (FRAC_BITS - 1))
        : {SUM_W{1'b0}};

    wire signed [SUM_W-1:0] sum_re = (s1_conj_r ? (rc_ext + is_ext) : (rc_ext - is_ext)) + RND_HALF;
    wire signed [SUM_W-1:0] sum_im = (s1_conj_r ? (ic_ext - rs_ext) : (ic_ext + rs_ext)) + RND_HALF;

    wire signed [SHF_W-1:0] shf_re = sum_re[SUM_W-1 : FRAC_BITS];
    wire signed [SHF_W-1:0] shf_im = sum_im[SUM_W-1 : FRAC_BITS];

    wire signed [DATA_W-1:0] sat_re, sat_im;
    generate
        if (SHF_W <= DATA_W) begin : gen_nosat
            assign sat_re = {{(DATA_W-SHF_W){shf_re[SHF_W-1]}}, shf_re};
            assign sat_im = {{(DATA_W-SHF_W){shf_im[SHF_W-1]}}, shf_im};
        end else begin : gen_sat
            wire ovp_r = (~shf_re[SHF_W-1]) & (|shf_re[SHF_W-2 : DATA_W-1]);
            wire ovn_r =   shf_re[SHF_W-1]  & (~(&shf_re[SHF_W-2 : DATA_W-1]));
            wire ovp_i = (~shf_im[SHF_W-1]) & (|shf_im[SHF_W-2 : DATA_W-1]);
            wire ovn_i =   shf_im[SHF_W-1]  & (~(&shf_im[SHF_W-2 : DATA_W-1]));
            assign sat_re = ovp_r ? MAX_O : (ovn_r ? MIN_O : shf_re[DATA_W-1:0]);
            assign sat_im = ovp_i ? MAX_O : (ovn_i ? MIN_O : shf_im[DATA_W-1:0]);
        end
        if (FRAC_BITS > 0) begin : gen_unused_lsb
            /* verilator lint_off UNUSED */
            wire unused_lsb = (|sum_re[FRAC_BITS-1:0]) ^ (|sum_im[FRAC_BITS-1:0]);
            /* verilator lint_on UNUSED */
        end
    endgenerate

    always @(posedge clk) begin
        if (ce_i) begin
            y_re_o <= sat_re;
            y_im_o <= sat_im;
        end
    end

    assign out_valid_o = vld_pipe_r[1];

endmodule
`default_nettype wire
