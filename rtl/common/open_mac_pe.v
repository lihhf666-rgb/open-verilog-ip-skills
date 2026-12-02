// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_mac_pe
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : DSP48-Friendly Pipelined Systolic / Tensor MAC Processing Element.
//                 - WEIGHT_STAT == 0 (Output-Stationary / Streaming MAC):
//                   acc <= (clr_acc ? psum_i : acc) + a_i * b_i
//                 - WEIGHT_STAT == 1 (Weight-Stationary Systolic PE):
//                   w_r latched on load_w_i; acc <= psum_i + a_i * w_r
//               Reset-free MREG/forwarding datapath + configurable USE_DSP
//               attribute for clean >400 MHz DSP48E1/E2 MREG+PREG packing.
// Timing      : MAC latency = 2 cycles (MREG + PREG) | Pass-through = 1 cycle | II=1
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_mac_pe #(
    parameter integer A_W         = 8,
    parameter integer B_W         = 8,
    parameter integer ACC_W       = 32,
    parameter integer WEIGHT_STAT = 0,
    parameter         USE_DSP     = "auto"   // "auto", "yes", or "no"
) (
    input  wire                    clk,
    input  wire                    rst,
    input  wire                    ce_i,

    input  wire                    clr_acc_i,
    input  wire                    load_w_i,

    input  wire signed [A_W-1:0]   a_i,
    input  wire signed [B_W-1:0]   b_i,
    input  wire signed [ACC_W-1:0] psum_i,

    output reg  signed [A_W-1:0]   a_o,
    output reg  signed [B_W-1:0]   b_o,
    output reg  signed [ACC_W-1:0] acc_o
);

    localparam integer PROD_W = A_W + B_W;

    reg signed [B_W-1:0]    w_r;
    (* use_dsp = USE_DSP *)
    reg signed [PROD_W-1:0] prod_r;
    reg                     clr_d1_r;
    reg signed [ACC_W-1:0]  psum_d1_r;

    wire signed [B_W-1:0]   b_eff    = (WEIGHT_STAT != 0) ? w_r : b_i;
    wire signed [ACC_W-1:0] prod_ext = {{(ACC_W-PROD_W){prod_r[PROD_W-1]}}, prod_r};

    // Control alignment register
    always @(posedge clk) begin
        if (rst) begin
            clr_d1_r <= 1'b0;
        end else if (ce_i) begin
            clr_d1_r <= clr_acc_i;
        end
    end

    // Stage 1: Reset-free DSP MREG + systolic forwarding
    always @(posedge clk) begin
        if (ce_i) begin
            a_o       <= a_i;
            b_o       <= b_i;
            if (load_w_i) begin
                w_r <= b_i;
            end
            prod_r    <= a_i * b_eff;
            psum_d1_r <= psum_i;
        end
    end

    // Stage 2: DSP PREG accumulate / partial-sum cascade
    always @(posedge clk) begin
        if (rst) begin
            acc_o <= {ACC_W{1'b0}};
        end else if (ce_i) begin
            if (WEIGHT_STAT != 0) begin
                acc_o <= psum_d1_r + prod_ext;
            end else begin
                acc_o <= (clr_d1_r ? psum_d1_r : acc_o) + prod_ext;
            end
        end
    end

endmodule
`default_nettype wire
