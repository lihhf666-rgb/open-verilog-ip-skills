// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_pipe_delay
// Category    : Pipeline, Timing & FSM Control
// Description : Parameterized stallable (ce_i) pipeline alignment delay line.
//               - DELAY == 0 : zero-cost combinational wire bypass
//               - USE_RST==0 : reset-free shift register (FPGA SRL16E/SRLC32E inferable)
//               - USE_RST==1 : synchronous-reset flip-flop chain (safe for valid/control)
// Timing      : Latency = DELAY cycles | Throughput = 1 beat/cycle (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_pipe_delay #(
    parameter integer DATA_W  = 32,
    parameter integer DELAY   = 2,    // Pipeline stages (>= 0)
    parameter integer USE_RST = 0,    // 0 = SRL-friendly data path, 1 = resettable control path
    parameter [DATA_W-1:0] RST_VAL = {DATA_W{1'b0}}
) (
    input  wire              clk,
    input  wire              rst,
    input  wire              ce_i,
    input  wire [DATA_W-1:0] d_i,
    output wire [DATA_W-1:0] q_o
);

    generate
        if (DELAY == 0) begin : gen_bypass
            /* verilator lint_off UNUSED */
            wire unused_ctrl = clk ^ rst ^ ce_i;
            /* verilator lint_on UNUSED */
            assign q_o = d_i;
        end else if (USE_RST != 0) begin : gen_rst_chain
            reg [DATA_W-1:0] pipe_r [0:DELAY-1];
            integer i;
            always @(posedge clk) begin
                if (rst) begin
                    for (i = 0; i < DELAY; i = i + 1) begin
                        pipe_r[i] <= RST_VAL;
                    end
                end else if (ce_i) begin
                    pipe_r[0] <= d_i;
                    for (i = 1; i < DELAY; i = i + 1) begin
                        pipe_r[i] <= pipe_r[i-1];
                    end
                end
            end
            assign q_o = pipe_r[DELAY-1];
        end else begin : gen_srl_chain
            /* verilator lint_off UNUSED */
            wire unused_rst = rst;
            /* verilator lint_on UNUSED */
            reg [DATA_W-1:0] pipe_r [0:DELAY-1];
            integer i;
            always @(posedge clk) begin
                if (ce_i) begin
                    pipe_r[0] <= d_i;
                    for (i = 1; i < DELAY; i = i + 1) begin
                        pipe_r[i] <= pipe_r[i-1];
                    end
                end
            end
            assign q_o = pipe_r[DELAY-1];
        end
    endgenerate

endmodule
`default_nettype wire
