// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_cdc_pulse
// Category    : CDC & Reset
// Description : Toggle-based single-cycle pulse synchronizer across arbitrary
//               clock domains. Composes open_cdc_sync from rtl/common/.
//               Constraint: min spacing between input pulses >= 2 dst cycles.
// Timing      : Latency = 2..3 destination clock cycles
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================

`timescale 1ns / 1ps
`default_nettype none

module open_cdc_pulse (
    input  wire src_clk,
    input  wire src_rst,
    input  wire src_pulse_i,

    input  wire dst_clk,
    input  wire dst_rst,
    output wire dst_pulse_o
);

    reg src_tog_r;
    always @(posedge src_clk) begin
        if (src_rst) begin
            src_tog_r <= 1'b0;
        end else if (src_pulse_i) begin
            src_tog_r <= ~src_tog_r;
        end
    end

    wire dst_tog_sync;
    open_cdc_sync #(
        .STAGES   (2),
        .WIDTH    (1),
        .INIT_VAL (1'b0)
    ) u_tog_sync (
        .dst_clk   (dst_clk),
        .dst_rst   (dst_rst),
        .src_sig_i (src_tog_r),
        .dst_sig_o (dst_tog_sync)
    );

    reg dst_tog_d1_r;
    always @(posedge dst_clk) begin
        if (dst_rst) begin
            dst_tog_d1_r <= 1'b0;
        end else begin
            dst_tog_d1_r <= dst_tog_sync;
        end
    end

    assign dst_pulse_o = dst_tog_sync ^ dst_tog_d1_r;

endmodule

`default_nettype wire
