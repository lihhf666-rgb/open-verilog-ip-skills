// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_fir_transposed
// Category    : Compute, DSP & Signal Processing
// Description : DSP48-Cascade-Friendly II=1 Transposed-Form FIR Filter.
//               Broadcasts input sample x_i across all NUM_TAPS multipliers
//               with registered products (MREG) and registered accumulator
//               cascade (PREG), keeping critical path constant at 1 DSP48
//               stage regardless of NUM_TAPS.
//               Computes exact causal convolution:
//                 y[n] = sum_{k=0}^{NUM_TAPS-1} h[k] * x[n-k]
//               Coefficients coefs_i[k*COEF_W +: COEF_W] may be tied static
//               or driven dynamically from CSR registers.
// Timing      : Latency = 2 cycles | II=1 | Constant 1-DSP critical path
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_fir_transposed #(
    parameter integer NUM_TAPS = 8,     // >= 1
    parameter integer DATA_W   = 16,    // Signed input sample width
    parameter integer COEF_W   = 16,    // Signed coefficient width
    parameter integer ACC_W    = 40,    // Signed accumulator width (>= DATA_W + COEF_W)
    parameter         USE_DSP  = "yes"  // "yes" for DSP48 inference, "no" for LUT
) (
    input  wire                          clk,
    input  wire                          rst,
    input  wire                          ce_i,
    input  wire                          valid_i,
    input  wire signed [DATA_W-1:0]      x_i,
    input  wire [NUM_TAPS*COEF_W-1:0]    coefs_i,

    output wire                          valid_o,
    output wire signed [ACC_W-1:0]       y_o
);

    localparam integer PROD_W = DATA_W + COEF_W;

    // 2-stage valid pipeline: mreg advances on (ce_i & valid_i) and preg
    // advances on (ce_i & vld_m_r), so bubbled streams (valid_i=0) pause
    // cleanly without zero-stuffing AND map 100% into DSP48 MREG + PREG!
    reg vld_m_r;
    reg vld_p_r;
    always @(posedge clk) begin
        if (rst) begin
            vld_m_r <= 1'b0;
            vld_p_r <= 1'b0;
        end else if (ce_i) begin
            vld_m_r <= valid_i;
            vld_p_r <= vld_m_r;
        end
    end

    wire step_m = ce_i & valid_i;
    wire step_p = ce_i & vld_m_r;

    wire signed [ACC_W-1:0] acc_chain [0:NUM_TAPS];
    assign acc_chain[NUM_TAPS] = {ACC_W{1'b0}};

    genvar t;
    generate
        for (t = 0; t < NUM_TAPS; t = t + 1) begin : gen_tap
            wire signed [COEF_W-1:0] h_tap = $signed(coefs_i[t*COEF_W +: COEF_W]);

            (* use_dsp = USE_DSP *)
            reg signed [PROD_W-1:0] mreg_r;
            (* use_dsp = USE_DSP *)
            reg signed [ACC_W-1:0]  preg_r;

            wire signed [ACC_W-1:0] mreg_ext = {{(ACC_W-PROD_W){mreg_r[PROD_W-1]}}, mreg_r};

            always @(posedge clk) begin
                if (rst) begin
                    mreg_r <= {PROD_W{1'b0}};
                end else if (step_m) begin
                    mreg_r <= x_i * h_tap;
                end
            end

            always @(posedge clk) begin
                if (rst) begin
                    preg_r <= {ACC_W{1'b0}};
                end else if (step_p) begin
                    preg_r <= mreg_ext + acc_chain[t+1];
                end
            end

            assign acc_chain[t] = preg_r;
        end
    endgenerate

    assign valid_o = vld_p_r;
    assign y_o     = acc_chain[0];

endmodule
`default_nettype wire
