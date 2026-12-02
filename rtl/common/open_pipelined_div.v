// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_pipelined_div
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Stallable II=1 Fully-Pipelined Radix-2 Restoring Divider
//               supporting both Unsigned (IS_SIGNED=0) and Signed C99/two's-
//               complement truncated division (IS_SIGNED=1) with divide-by-zero
//               detection (quotient={WIDTH{1'b1}}, remainder=numer when den==0).
//               Covers Softmax/RMSNorm normalization, dynamic quantization
//               scale computation, video bilinear scaling, and div_gen IPs.
// Timing      : Latency = WIDTH + (IS_SIGNED!=0 ? 2 : 0) cycles | II=1 | >350 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_pipelined_div #(
    parameter integer WIDTH     = 16,
    parameter integer IS_SIGNED = 1
) (
    input  wire             clk,
    input  wire             rst,
    input  wire             ce_i,

    input  wire             in_valid_i,
    input  wire [WIDTH-1:0] numer_i,
    input  wire [WIDTH-1:0] denom_i,

    output wire             out_valid_o,
    output wire [WIDTH-1:0] quot_o,
    output wire [WIDTH-1:0] rem_o,
    output wire             div_zero_o
);

    // Optional Stage 0: Signed magnitude extraction
    wire             s0_vld;
    wire [WIDTH-1:0] s0_num;
    wire [WIDTH-1:0] s0_den;
    wire [WIDTH-1:0] s0_orig_num;
    wire             s0_dz;
    wire             s0_neg_q;
    wire             s0_neg_r;

    generate
        if (IS_SIGNED != 0) begin : gen_s0_signed
            reg             vld_r, dz_r, neg_q_r, neg_r_r;
            reg [WIDTH-1:0] num_r, den_r, orig_num_r;
            wire n_neg = numer_i[WIDTH-1];
            wire d_neg = denom_i[WIDTH-1];
            wire dz_w  = (denom_i == {WIDTH{1'b0}});

            always @(posedge clk) begin
                if (rst) vld_r <= 1'b0;
                else if (ce_i) vld_r <= in_valid_i;
            end
            always @(posedge clk) begin
                if (ce_i) begin
                    num_r      <= n_neg ? ({WIDTH{1'b0}} - numer_i) : numer_i;
                    den_r      <= d_neg ? ({WIDTH{1'b0}} - denom_i) : denom_i;
                    orig_num_r <= numer_i;
                    dz_r       <= dz_w;
                    neg_q_r    <= (n_neg ^ d_neg) & (~dz_w);
                    neg_r_r    <= n_neg & (~dz_w);
                end
            end
            assign s0_vld      = vld_r;
            assign s0_num      = num_r;
            assign s0_den      = den_r;
            assign s0_orig_num = orig_num_r;
            assign s0_dz       = dz_r;
            assign s0_neg_q    = neg_q_r;
            assign s0_neg_r    = neg_r_r;
        end else begin : gen_s0_unsigned
            assign s0_vld      = in_valid_i;
            assign s0_num      = numer_i;
            assign s0_den      = denom_i;
            assign s0_orig_num = numer_i;
            assign s0_dz       = (denom_i == {WIDTH{1'b0}});
            assign s0_neg_q    = 1'b0;
            assign s0_neg_r    = 1'b0;
        end
    endgenerate

    // WIDTH Radix-2 Restoring Division Pipeline Stages (1 subtractor per stage)
    wire             stg_vld  [0:WIDTH];
    wire [WIDTH-1:0] stg_rem  [0:WIDTH];
    wire [WIDTH-1:0] stg_num  [0:WIDTH];
    wire [WIDTH-1:0] stg_quot [0:WIDTH];
    wire [WIDTH-1:0] stg_den  [0:WIDTH];
    wire [WIDTH-1:0] stg_onum [0:WIDTH];
    wire             stg_dz   [0:WIDTH];
    wire             stg_nq   [0:WIDTH];
    wire             stg_nr   [0:WIDTH];

    assign stg_vld[0]  = s0_vld;
    assign stg_rem[0]  = {WIDTH{1'b0}};
    assign stg_num[0]  = s0_num;
    assign stg_quot[0] = {WIDTH{1'b0}};
    assign stg_den[0]  = s0_den;
    assign stg_onum[0] = s0_orig_num;
    assign stg_dz[0]   = s0_dz;
    assign stg_nq[0]   = s0_neg_q;
    assign stg_nr[0]   = s0_neg_r;

    genvar s;
    generate
        for (s = 0; s < WIDTH; s = s + 1) begin : gen_div
            wire [WIDTH:0]   rem_sh = {stg_rem[s][WIDTH-1:0], stg_num[s][WIDTH-1]};
            wire [WIDTH:0]   sub_w  = rem_sh - {1'b0, stg_den[s]};
            wire             take   = ~sub_w[WIDTH];

            reg             vld_r, dz_r, nq_r, nr_r;
            reg [WIDTH-1:0] rem_r, num_r, quot_r, den_r, onum_r;

            always @(posedge clk) begin
                if (rst) vld_r <= 1'b0;
                else if (ce_i) vld_r <= stg_vld[s];
            end
            always @(posedge clk) begin
                if (ce_i) begin
                    rem_r  <= take ? sub_w[WIDTH-1:0] : rem_sh[WIDTH-1:0];
                    num_r  <= {stg_num[s][WIDTH-2:0], 1'b0};
                    quot_r <= {stg_quot[s][WIDTH-2:0], take};
                    den_r  <= stg_den[s];
                    onum_r <= stg_onum[s];
                    dz_r   <= stg_dz[s];
                    nq_r   <= stg_nq[s];
                    nr_r   <= stg_nr[s];
                end
            end

            assign stg_vld[s+1]  = vld_r;
            assign stg_rem[s+1]  = rem_r;
            assign stg_num[s+1]  = num_r;
            assign stg_quot[s+1] = quot_r;
            assign stg_den[s+1]  = den_r;
            assign stg_onum[s+1] = onum_r;
            assign stg_dz[s+1]   = dz_r;
            assign stg_nq[s+1]   = nq_r;
            assign stg_nr[s+1]   = nr_r;
        end
    endgenerate

    // Final stage: Divide-by-zero override & optional signed negation
    generate
        if (IS_SIGNED != 0) begin : gen_out_signed
            reg             out_vld_r, out_dz_r;
            reg [WIDTH-1:0] out_q_r, out_r_r;

            wire [WIDTH-1:0] q_signed = stg_nq[WIDTH] ? ({WIDTH{1'b0}} - stg_quot[WIDTH]) : stg_quot[WIDTH];
            wire [WIDTH-1:0] r_signed = stg_nr[WIDTH] ? ({WIDTH{1'b0}} - stg_rem[WIDTH])  : stg_rem[WIDTH];

            always @(posedge clk) begin
                if (rst) out_vld_r <= 1'b0;
                else if (ce_i) out_vld_r <= stg_vld[WIDTH];
            end
            always @(posedge clk) begin
                if (ce_i) begin
                    out_dz_r <= stg_dz[WIDTH];
                    out_q_r  <= stg_dz[WIDTH] ? {WIDTH{1'b1}}    : q_signed;
                    out_r_r  <= stg_dz[WIDTH] ? stg_onum[WIDTH]  : r_signed;
                end
            end
            assign out_valid_o = out_vld_r;
            assign quot_o      = out_q_r;
            assign rem_o       = out_r_r;
            assign div_zero_o  = out_dz_r;
        end else begin : gen_out_unsigned
            assign out_valid_o = stg_vld[WIDTH];
            assign quot_o      = stg_dz[WIDTH] ? {WIDTH{1'b1}}   : stg_quot[WIDTH];
            assign rem_o       = stg_dz[WIDTH] ? stg_onum[WIDTH] : stg_rem[WIDTH];
            assign div_zero_o  = stg_dz[WIDTH];
        end
    endgenerate

    /* verilator lint_off UNUSED */
    wire unused_end = (|stg_num[WIDTH]) ^ (|stg_den[WIDTH]) ^
                      stg_nq[WIDTH] ^ stg_nr[WIDTH];
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
