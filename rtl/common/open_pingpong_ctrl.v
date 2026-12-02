// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_pingpong_ctrl
// Category    : Memory & Buffering
// Description : Zero-bubble Dual-Bank Ping-Pong (Double-Buffer) Controller.
//               Decouples producer (e.g. DMA/Loader) and consumer (e.g. GEMM/
//               Attention/Video ISP kernel) across two SRAM banks with atomic
//               bank handoff, independent rates, and zero-deadlock arbitration.
// Timing      : Fully registered bank pointers & status | Zero wasted swap cycles
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_pingpong_ctrl (
    input  wire clk,
    input  wire rst,

    // Producer side (fills active bank, pulses prod_done_i on completion)
    input  wire prod_done_i,
    output wire prod_rdy_o,     // 1 = active producer bank is free to write
    output wire prod_bank_o,    // Current bank index (0 or 1) owned by producer

    // Consumer side (reads active bank, pulses cons_done_i on completion)
    input  wire cons_done_i,
    output wire cons_vld_o,     // 1 = active consumer bank has valid data
    output wire cons_bank_o,    // Current bank index (0 or 1) owned by consumer

    // Status flags
    output wire both_full_o,
    output wire both_empty_o
);

    reg [1:0] bank_full_r;      // bank_full_r[b] == 1 means bank b is filled
    reg       prod_ptr_r;       // Next bank index for producer
    reg       cons_ptr_r;       // Next bank index for consumer

    wire prod_can = ~bank_full_r[prod_ptr_r];
    wire cons_can =  bank_full_r[cons_ptr_r];
    wire prod_fire = prod_done_i & prod_can;
    wire cons_fire = cons_done_i & cons_can;

    always @(posedge clk) begin
        if (rst) begin
            bank_full_r <= 2'b00;
            prod_ptr_r  <= 1'b0;
            cons_ptr_r  <= 1'b0;
        end else begin
            if (prod_fire) begin
                bank_full_r[prod_ptr_r] <= 1'b1;
                prod_ptr_r              <= ~prod_ptr_r;
            end
            if (cons_fire) begin
                bank_full_r[cons_ptr_r] <= 1'b0;
                cons_ptr_r              <= ~cons_ptr_r;
            end
        end
    end

    assign prod_rdy_o   = prod_can;
    assign prod_bank_o  = prod_ptr_r;
    assign cons_vld_o   = cons_can;
    assign cons_bank_o  = cons_ptr_r;
    assign both_full_o  = &bank_full_r;
    assign both_empty_o = ~(|bank_full_r);

endmodule
`default_nettype wire
