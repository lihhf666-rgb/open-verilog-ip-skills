// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_rst_sync
// Category    : CDC & Reset
// Description : Asynchronous-assert, synchronous-deassert active-high reset
//               synchronizer with ASYNC_REG and SHREG_EXTRACT="NO" hardening.
// Timing      : Deassert latency = STAGES clock cycles
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_rst_sync #(
    parameter integer STAGES = 2
) (
    input  wire clk,
    input  wire async_rst_i,
    output wire sync_rst_o
);

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [STAGES-1:0] rst_pipe_r;

    always @(posedge clk or posedge async_rst_i) begin
        if (async_rst_i) begin
            rst_pipe_r <= {STAGES{1'b1}};
        end else begin
            rst_pipe_r <= {rst_pipe_r[STAGES-2:0], 1'b0};
        end
    end

    assign sync_rst_o = rst_pipe_r[STAGES-1];

endmodule
`default_nettype wire
