// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_credit_ctrl
// Category    : Pipeline, Timing & FSM Control
// Description : Zero-bubble credit-based flow-control & in-flight scoreboard.
//               Tracks outstanding transactions (AXI outstanding bursts, GPU
//               warp/NoC credits, DMA descriptor slots) with simultaneous
//               alloc/free on the same cycle and registered barrier/credit flags.
// Timing      : Latency = 1 cycle flag update | Registered has_credit_o / all_returned_o
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_credit_ctrl #(
    parameter integer MAX_CREDITS = 16,
    parameter integer CNT_W       = 5   // Must satisfy (1 << CNT_W) > MAX_CREDITS
) (
    input  wire             clk,
    input  wire             rst,

    input  wire             alloc_i,        // Request to consume 1 credit
    input  wire             free_i,         // Return 1 completed credit

    output wire             has_credit_o,   // Registered: >= 1 credit available
    output wire             all_returned_o, // Registered: 0 transactions in flight (barrier)
    output wire [CNT_W-1:0] credit_cnt_o,
    output reg              err_underflow_o,
    output reg              err_overflow_o
);

    localparam [CNT_W-1:0] MAX_C  = MAX_CREDITS[CNT_W-1:0];
    localparam [CNT_W-1:0] ZERO_C = {CNT_W{1'b0}};
    localparam [CNT_W-1:0] ONE_C  = {{(CNT_W-1){1'b0}}, 1'b1};

    reg [CNT_W-1:0] cnt_r;
    reg             has_credit_r;
    reg             all_returned_r;

    wire alloc_ok = alloc_i & has_credit_r;
    wire free_ok  = free_i  & (~all_returned_r);

    reg [CNT_W-1:0] cnt_next_c;
    always @(*) begin
        case ({alloc_ok, free_ok})
            2'b10:   cnt_next_c = cnt_r - ONE_C;
            2'b01:   cnt_next_c = cnt_r + ONE_C;
            default: cnt_next_c = cnt_r;
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            cnt_r           <= MAX_C;
            has_credit_r    <= (MAX_CREDITS > 0) ? 1'b1 : 1'b0;
            all_returned_r  <= 1'b1;
            err_underflow_o <= 1'b0;
            err_overflow_o  <= 1'b0;
        end else begin
            cnt_r          <= cnt_next_c;
            has_credit_r   <= (cnt_next_c != ZERO_C);
            all_returned_r <= (cnt_next_c == MAX_C);

            if (alloc_i && !has_credit_r) begin
                err_underflow_o <= 1'b1;
            end
            if (free_i && all_returned_r && !alloc_ok) begin
                err_overflow_o <= 1'b1;
            end
        end
    end

    assign has_credit_o   = has_credit_r;
    assign all_returned_o = all_returned_r;
    assign credit_cnt_o   = cnt_r;

endmodule
`default_nettype wire
