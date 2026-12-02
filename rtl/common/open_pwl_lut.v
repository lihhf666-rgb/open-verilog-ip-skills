// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_pwl_lut
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Pipelined Piece-Wise Linear (PWL) Special Function Unit (SFU).
//               Evaluates y = bias[seg] + ((slope[seg] * frac) >>> SLOPE_SHIFT)
//               with runtime-programmable table (connects directly to CSR).
//               Unified hardware engine for LLM exp(x) (Softmax), 1/sqrt(x)
//               (RMSNorm/LayerNorm), SiLU/GELU, RoPE sin/cos, Sigmoid/Tanh,
//               and Video Gamma / Tone-Mapping LUTs.
// Timing      : Latency = 3 cycles (LUT + DSP MREG + DSP PREG) | Throughput = II=1
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_pwl_lut #(
    parameter integer IN_W        = 16,  // Input width: [IN_W-1 : FRAC_W] = seg, [FRAC_W-1:0] = frac
    parameter integer SEG_BITS    = 5,   // Number of segments = 2**SEG_BITS (e.g. 32)
    parameter integer SLOPE_W     = 16,  // Signed segment slope width
    parameter integer BIAS_W      = 16,  // Signed segment intercept width
    parameter integer SLOPE_SHIFT = 11,  // Arithmetic right-shift applied to (slope * frac)
    parameter integer OUT_W       = 16   // Signed output width
) (
    input  wire                     clk,
    input  wire                     rst,
    input  wire                     ce_i,

    // Runtime LUT Programming Port
    input  wire                     cfg_wr_en_i,
    input  wire [SEG_BITS-1:0]      cfg_wr_addr_i,
    input  wire signed [SLOPE_W-1:0] cfg_slope_i,
    input  wire signed [BIAS_W-1:0]  cfg_bias_i,

    // Streaming Datapath
    input  wire                     in_valid_i,
    input  wire [IN_W-1:0]          in_x_i,
    output wire                     out_valid_o,
    output reg  signed [OUT_W-1:0]  out_y_o
);

    localparam integer NUM_SEGS = (1 << SEG_BITS);
    localparam integer FRAC_W   = IN_W - SEG_BITS;
    localparam integer PROD_W   = SLOPE_W + FRAC_W + 1; // +1 for unsigned frac sign bit

    reg signed [SLOPE_W-1:0] slope_mem [0:NUM_SEGS-1];
    reg signed [BIAS_W-1:0]  bias_mem  [0:NUM_SEGS-1];

    always @(posedge clk) begin
        if (cfg_wr_en_i) begin
            slope_mem[cfg_wr_addr_i] <= cfg_slope_i;
            bias_mem[cfg_wr_addr_i]  <= cfg_bias_i;
        end
    end

    // Stage 1: Segment lookup + fraction capture
    wire [SEG_BITS-1:0] seg_idx = in_x_i[IN_W-1 : FRAC_W];
    wire [FRAC_W-1:0]   frac_in = in_x_i[FRAC_W-1 : 0];

    reg signed [SLOPE_W-1:0] s1_slope_r;
    reg signed [BIAS_W-1:0]  s1_bias_r;
    reg        [FRAC_W-1:0]  s1_frac_r;
    reg                      s1_vld_r;

    always @(posedge clk) begin
        if (rst) begin
            s1_vld_r <= 1'b0;
        end else if (ce_i) begin
            s1_vld_r <= in_valid_i;
        end
    end

    always @(posedge clk) begin
        if (ce_i) begin
            s1_slope_r <= slope_mem[seg_idx];
            s1_bias_r  <= bias_mem[seg_idx];
            s1_frac_r  <= frac_in;
        end
    end

    // Stage 2: DSP MREG multiply (signed slope * unsigned fraction)
    reg signed [PROD_W-1:0] s2_prod_r;
    reg signed [BIAS_W-1:0] s2_bias_r;
    reg                     s2_vld_r;

    wire signed [FRAC_W:0] frac_signed = {1'b0, s1_frac_r};

    always @(posedge clk) begin
        if (rst) begin
            s2_vld_r <= 1'b0;
        end else if (ce_i) begin
            s2_vld_r <= s1_vld_r;
        end
    end

    always @(posedge clk) begin
        if (ce_i) begin
            s2_prod_r <= s1_slope_r * frac_signed;
            s2_bias_r <= s1_bias_r;
        end
    end

    // Stage 3: Arithmetic right-shift + intercept add + signed saturation (DSP PREG)
    localparam integer SHIFT_W = PROD_W - SLOPE_SHIFT;
    localparam integer SUM_W   = ((SHIFT_W > BIAS_W) ? SHIFT_W : BIAS_W) + 1;
    localparam signed [OUT_W-1:0] MAX_OUT = {1'b0, {(OUT_W-1){1'b1}}};
    localparam signed [OUT_W-1:0] MIN_OUT = {1'b1, {(OUT_W-1){1'b0}}};

    wire signed [SHIFT_W-1:0] delta_s  = s2_prod_r[PROD_W-1 : SLOPE_SHIFT];
    wire signed [SUM_W-1:0]   delta_ex = {{(SUM_W-SHIFT_W){delta_s[SHIFT_W-1]}}, delta_s};
    wire signed [SUM_W-1:0]   bias_ex  = {{(SUM_W-BIAS_W){s2_bias_r[BIAS_W-1]}}, s2_bias_r};
    wire signed [SUM_W-1:0]   sum_full = bias_ex + delta_ex;

    wire signed [OUT_W-1:0]   sum_sat_w;
    generate
        if (SUM_W <= OUT_W) begin : gen_no_sat
            assign sum_sat_w = {{(OUT_W-SUM_W){sum_full[SUM_W-1]}}, sum_full};
        end else begin : gen_sat
            wire ovf_pos = (~sum_full[SUM_W-1]) & (|sum_full[SUM_W-2 : OUT_W-1]);
            wire ovf_neg =   sum_full[SUM_W-1]  & (~(&sum_full[SUM_W-2 : OUT_W-1]));
            assign sum_sat_w = ovf_pos ? MAX_OUT :
                               ovf_neg ? MIN_OUT : sum_full[OUT_W-1:0];
        end
    endgenerate

    /* verilator lint_off UNUSED */
    wire unused_frac_lsb = |s2_prod_r[SLOPE_SHIFT-1:0];
    /* verilator lint_on UNUSED */

    reg s3_vld_r;
    always @(posedge clk) begin
        if (rst) begin
            s3_vld_r <= 1'b0;
            out_y_o  <= {OUT_W{1'b0}};
        end else if (ce_i) begin
            s3_vld_r <= s2_vld_r;
            out_y_o  <= sum_sat_w;
        end
    end

    assign out_valid_o = s3_vld_r;

endmodule
`default_nettype wire
