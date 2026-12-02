// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_bf16_fma
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : 6-Stage High-Fmax Pipelined Mixed-Precision BF16 x BF16 + FP32
//               -> FP32 Fused Multiply-Accumulate (FMA) Core for LLM Training
//               (Forward/Backward GEMM, AdamW master weights) and Inference
//               (FlashAttention FP32 accumulation). Uses flush-to-zero (FTZ)
//               on subnormals, Guard/Round/Sticky RNE rounding, reset-free
//               datapath registers, and open_lzc.v for full normalization.
// Timing      : Latency = 6 cycles | Throughput = 1 FMA/cycle (II=1) | >235 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_bf16_fma (
    input  wire        clk,
    input  wire        rst,
    input  wire        ce_i,

    input  wire        in_valid_i,
    input  wire [15:0] a_bf16_i,
    input  wire [15:0] b_bf16_i,
    input  wire [31:0] c_fp32_i,

    output wire        out_valid_o,
    output reg  [31:0] y_fp32_o
);

    // Unified 6-stage valid pipeline (only 6 control FFs reset!)
    reg [5:0] vld_pipe_r;
    always @(posedge clk) begin
        if (rst) begin
            vld_pipe_r <= 6'b00_0000;
        end else if (ce_i) begin
            vld_pipe_r <= {vld_pipe_r[4:0], in_valid_i};
        end
    end
    assign out_valid_o = vld_pipe_r[5];

    // -------------------------------------------------------------------------
    // Stage 1: Unpack BF16*BF16 product & normalize 16-bit product + unpack C
    //          plus IEEE-754 special-value (NaN / Inf / Inf*0 / Inf-Inf) track
    // -------------------------------------------------------------------------
    wire a_is_zero = (a_bf16_i[14:7] == 8'd0);
    wire b_is_zero = (b_bf16_i[14:7] == 8'd0);
    wire a_is_nan  = (a_bf16_i[14:7] == 8'hFF) && (|a_bf16_i[6:0]);
    wire b_is_nan  = (b_bf16_i[14:7] == 8'hFF) && (|b_bf16_i[6:0]);
    wire c_is_nan  = (c_fp32_i[30:23] == 8'hFF) && (|c_fp32_i[22:0]);
    wire a_is_inf  = (a_bf16_i[14:7] == 8'hFF) && !(|a_bf16_i[6:0]);
    wire b_is_inf  = (b_bf16_i[14:7] == 8'hFF) && !(|b_bf16_i[6:0]);
    wire c_is_inf  = (c_fp32_i[30:23] == 8'hFF) && !(|c_fp32_i[22:0]);
    wire p_sign_in = a_bf16_i[15] ^ b_bf16_i[15];
    wire p_is_inf  = (a_is_inf && !b_is_zero && !b_is_nan) || (b_is_inf && !a_is_zero && !a_is_nan);
    wire sp_nan_w  = a_is_nan || b_is_nan || c_is_nan ||
                     (a_is_inf && b_is_zero) || (b_is_inf && a_is_zero) ||
                     (p_is_inf && c_is_inf && (p_sign_in != c_fp32_i[31]));
    wire sp_inf_w  = (!sp_nan_w) && (p_is_inf || c_is_inf);
    wire sp_isgn_w = p_is_inf ? p_sign_in : c_fp32_i[31];

    // 5-stage special-value sideband pipeline (no reset fanout, zero crit-path cost)
    reg [4:0] sp_nan_pipe_r;
    reg [4:0] sp_inf_pipe_r;
    reg [4:0] sp_isgn_pipe_r;
    always @(posedge clk) begin
        if (ce_i) begin
            sp_nan_pipe_r  <= {sp_nan_pipe_r[3:0],  sp_nan_w};
            sp_inf_pipe_r  <= {sp_inf_pipe_r[3:0],  sp_inf_w};
            sp_isgn_pipe_r <= {sp_isgn_pipe_r[3:0], sp_isgn_w};
        end
    end

    wire        p_zero_w  = a_is_zero || b_is_zero;
    wire        c_zero_w  = (c_fp32_i[30:23] == 8'd0);
    wire [15:0] p_mul16   = {1'b1, a_bf16_i[6:0]} * {1'b1, b_bf16_i[6:0]};

    wire signed [9:0] p_exp_raw = $signed({2'b00, a_bf16_i[14:7]}) +
                                  $signed({2'b00, b_bf16_i[14:7]}) - 10'sd127;
    wire signed [9:0] p_exp_nrm = p_mul16[15] ? (p_exp_raw + 10'sd1) : p_exp_raw;
    wire [23:0]       p_m24_nrm = p_mul16[15] ? {p_mul16, 8'd0} : {p_mul16[14:0], 9'd0};
    wire              p_uf_w    = p_zero_w || (p_exp_nrm <= 10'sd0);

    reg               s1_p_sign_r, s1_p_zero_r, s1_c_sign_r, s1_c_zero_r;
    reg signed [9:0]  s1_p_exp_r,  s1_c_exp_r;
    reg [23:0]        s1_p_m24_r,  s1_c_m24_r;

    always @(posedge clk) begin
        if (ce_i) begin
            s1_p_sign_r <= a_bf16_i[15] ^ b_bf16_i[15];
            s1_p_zero_r <= p_uf_w;
            s1_p_exp_r  <= p_uf_w ? 10'sd0 : p_exp_nrm;
            s1_p_m24_r  <= p_uf_w ? 24'd0  : p_m24_nrm;

            s1_c_sign_r <= c_fp32_i[31];
            s1_c_zero_r <= c_zero_w;
            s1_c_exp_r  <= c_zero_w ? 10'sd0 : $signed({2'b00, c_fp32_i[30:23]});
            s1_c_m24_r  <= c_zero_w ? 24'd0  : {1'b1, c_fp32_i[22:0]};
        end
    end

    // -------------------------------------------------------------------------
    // Stage 2: Order operands (big >= sml) and compute shift amount
    // -------------------------------------------------------------------------
    wire p_ge_c = s1_c_zero_r ||
                  ((!s1_p_zero_r) &&
                   ((s1_p_exp_r > s1_c_exp_r) ||
                    ((s1_p_exp_r == s1_c_exp_r) && (s1_p_m24_r >= s1_c_m24_r))));

    wire signed [9:0] big_exp  = p_ge_c ? s1_p_exp_r : s1_c_exp_r;
    wire signed [9:0] sml_exp  = p_ge_c ? s1_c_exp_r : s1_p_exp_r;
    wire [9:0]        exp_diff = big_exp - sml_exp;
    wire              sh_ge27  = (exp_diff >= 10'd27);

    reg              s2a_sign_r, s2a_sub_r, s2a_zero_r, s2a_sml_zero_r, s2a_sh_ge27_r;
    reg signed [9:0] s2a_exp_r;
    reg [4:0]        s2a_sh_amt_r;
    reg [23:0]       s2a_big_m24_r, s2a_sml_m24_r;

    always @(posedge clk) begin
        if (ce_i) begin
            s2a_sign_r     <= p_ge_c ? s1_p_sign_r : s1_c_sign_r;
            s2a_sub_r      <= (s1_p_sign_r ^ s1_c_sign_r) & (~s1_p_zero_r) & (~s1_c_zero_r);
            s2a_zero_r     <= p_ge_c ? s1_p_zero_r : s1_c_zero_r;
            s2a_sml_zero_r <= p_ge_c ? s1_c_zero_r : s1_p_zero_r;
            s2a_sh_ge27_r  <= sh_ge27;
            s2a_exp_r      <= big_exp;
            s2a_sh_amt_r   <= sh_ge27 ? 5'd27 : exp_diff[4:0];
            s2a_big_m24_r  <= p_ge_c ? s1_p_m24_r : s1_c_m24_r;
            s2a_sml_m24_r  <= p_ge_c ? s1_c_m24_r : s1_p_m24_r;
        end
    end

    // -------------------------------------------------------------------------
    // Stage 3: Align smaller mantissa with exact Guard / Round / Sticky bits
    // -------------------------------------------------------------------------
    wire [50:0] sml_wide   = {s2a_sml_m24_r, 27'd0};
    wire [50:0] sml_sh     = s2a_sml_zero_r ? 51'd0 : (sml_wide >> s2a_sh_amt_r);
    wire        sml_sticky = (|sml_sh[24:0]) || (s2a_sh_ge27_r && (!s2a_sml_zero_r));

    reg              s3_sign_r, s3_sub_r, s3_zero_r;
    reg signed [9:0] s3_exp_r;
    reg [26:0]       s3_big_m27_r, s3_sml_m27_r;

    always @(posedge clk) begin
        if (ce_i) begin
            s3_sign_r    <= s2a_sign_r;
            s3_sub_r     <= s2a_sub_r;
            s3_zero_r    <= s2a_zero_r;
            s3_exp_r     <= s2a_exp_r;
            s3_big_m27_r <= {s2a_big_m24_r, 3'b000};
            s3_sml_m27_r <= {sml_sh[50:25], sml_sticky};
        end
    end

    // -------------------------------------------------------------------------
    // Stage 4: 28-bit Mantissa Add / Subtract
    // -------------------------------------------------------------------------
    wire [27:0] sum28_w = s3_sub_r ? ({1'b0, s3_big_m27_r} - {1'b0, s3_sml_m27_r})
                                   : ({1'b0, s3_big_m27_r} + {1'b0, s3_sml_m27_r});

    reg              s4_sign_r, s4_zero_r;
    reg signed [9:0] s4_exp_r;
    reg [27:0]       s4_sum28_r;

    always @(posedge clk) begin
        if (ce_i) begin
            s4_sign_r  <= s3_sign_r;
            s4_zero_r  <= s3_zero_r;
            s4_exp_r   <= s3_exp_r;
            s4_sum28_r <= sum28_w;
        end
    end

    // -------------------------------------------------------------------------
    // Stage 5: Normalize (open_lzc + barrel shift)
    // -------------------------------------------------------------------------
    wire [4:0] lzc_cnt;
    wire       lzc_zero;

    open_lzc #(.WIDTH(32), .COUNT_W(5)) u_lzc (
        .in_i       ({s4_sum28_r, 4'd0}),
        .cnt_o      (lzc_cnt),
        .all_zero_o (lzc_zero)
    );

    wire              is_ovf_m = s4_sum28_r[27];
    wire [4:0]        lshift   = is_ovf_m ? 5'd0 : (lzc_cnt - 5'd1);
    wire [27:0]       norm_m28 = is_ovf_m ? {1'b0, s4_sum28_r[27:2], (s4_sum28_r[1] | s4_sum28_r[0])}
                                          : (s4_sum28_r << lshift);
    wire signed [9:0] norm_exp = is_ovf_m ? (s4_exp_r + 10'sd1)
                                          : (s4_exp_r - $signed({5'd0, lshift}));

    reg              s5_sign_r, s5_zero_r;
    reg signed [9:0] s5_exp_r;
    reg [25:0]       s5_mant26_r;

    always @(posedge clk) begin
        if (ce_i) begin
            s5_sign_r   <= s4_sign_r;
            s5_zero_r   <= s4_zero_r | lzc_zero;
            s5_exp_r    <= norm_exp;
            s5_mant26_r <= norm_m28[25:0];
        end
    end

    // -------------------------------------------------------------------------
    // Stage 6: RNE Round + Pack IEEE-754 FP32
    // -------------------------------------------------------------------------
    wire [22:0]       frac_pre = s5_mant26_r[25:3];
    wire              rnd_inc  = s5_mant26_r[2] & (s5_mant26_r[1] | s5_mant26_r[0] | frac_pre[0]);
    wire [23:0]       frac_rnd = {1'b0, frac_pre} + {23'd0, rnd_inc};
    wire signed [9:0] fin_exp  = s5_exp_r + (frac_rnd[23] ? 10'sd1 : 10'sd0);
    wire [22:0]       fin_frac = frac_rnd[23] ? 23'd0 : frac_rnd[22:0];

    always @(posedge clk) begin
        if (ce_i) begin
            if (sp_nan_pipe_r[4]) begin
                y_fp32_o <= 32'h7FC0_0000;
            end else if (sp_inf_pipe_r[4]) begin
                y_fp32_o <= {sp_isgn_pipe_r[4], 8'hFF, 23'd0};
            end else if (s5_zero_r || (fin_exp <= 10'sd0)) begin
                y_fp32_o <= 32'd0;
            end else if (fin_exp >= 10'sd255) begin
                y_fp32_o <= {s5_sign_r, 8'hFF, 23'd0};
            end else begin
                y_fp32_o <= {s5_sign_r, fin_exp[7:0], fin_frac};
            end
        end
    end

    /* verilator lint_off UNUSED */
    wire unused_m28_msb = norm_m28[27] ^ norm_m28[26];
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
