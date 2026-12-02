// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_cdc_sync
// Category    : CDC & Reset
// Description : Parameterized single-bit (or independent multi-bit) CDC flip-flop
//               synchronizer with ASYNC_REG and SHREG_EXTRACT="NO" hardening.
//               NOTE: Never use for coherent multi-bit buses; use open_async_fifo.
// Timing      : Latency = STAGES destination clock cycles
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_cdc_sync #(
    parameter integer STAGES   = 2,
    parameter integer WIDTH    = 1,
    parameter         INIT_VAL = 0
) (
    input  wire             dst_clk,
    input  wire             dst_rst,
    input  wire [WIDTH-1:0] src_sig_i,
    output wire [WIDTH-1:0] dst_sig_o
);

    localparam [WIDTH-1:0] RESET_VEC = {WIDTH{(INIT_VAL != 0) ? 1'b1 : 1'b0}};

    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
    reg [WIDTH-1:0] sync_pipe_r [0:STAGES-1];

    integer idx;
    always @(posedge dst_clk) begin
        if (dst_rst) begin
            for (idx = 0; idx < STAGES; idx = idx + 1) begin
                sync_pipe_r[idx] <= RESET_VEC;
            end
        end else begin
            sync_pipe_r[0] <= src_sig_i;
            for (idx = 1; idx < STAGES; idx = idx + 1) begin
                sync_pipe_r[idx] <= sync_pipe_r[idx-1];
            end
        end
    end

    assign dst_sig_o = sync_pipe_r[STAGES-1];

endmodule
`default_nettype wire
