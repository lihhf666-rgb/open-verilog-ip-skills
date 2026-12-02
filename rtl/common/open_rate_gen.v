// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_rate_gen
// Category    : Pipeline, Timing & FSM Control
// Description : Phase-Accumulator Fractional / Integer Clock-Enable Generator.
//               Generates jitter-bounded single-cycle tick_o strobes in the
//               system clock domain (f_tick = f_clk * step_i / 2^ACC_W) so
//               peripherals (UART baud, SPI/I2C SCL, I2S audio, traffic shapers)
//               never need hazardous logic-divided clocks.
// Timing      : 1-cycle registered tick_o & phase_o | >450 MHz Fmax
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_rate_gen #(
    parameter integer ACC_W = 24
) (
    input  wire             clk,
    input  wire             rst,
    input  wire             en_i,
    input  wire             clr_i,
    input  wire [ACC_W-1:0] step_i,     // Phase increment per clock

    output reg              tick_o,     // Single-cycle clock-enable strobe
    output wire [ACC_W-1:0] phase_o
);

    reg  [ACC_W-1:0] phase_r;
    wire [ACC_W:0]   sum_w = {1'b0, phase_r} + {1'b0, step_i};

    always @(posedge clk) begin
        if (rst || clr_i) begin
            phase_r <= {ACC_W{1'b0}};
            tick_o  <= 1'b0;
        end else if (en_i) begin
            phase_r <= sum_w[ACC_W-1:0];
            tick_o  <= sum_w[ACC_W];
        end else begin
            tick_o  <= 1'b0;
        end
    end

    assign phase_o = phase_r;

endmodule
`default_nettype wire
