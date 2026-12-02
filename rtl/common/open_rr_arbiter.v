// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_rr_arbiter
// Category    : Stream, Bus & Protocol Algebra
// Description : Parameterized N-Port Mask-Based Round-Robin Arbiter (PORTS >= 1).
//               Uses O(N) isolate-LSB priority logic (zero UNOPTFLAT loops),
//               holds registered grant until ack_i, and rotates priority fairly.
//               Cleanly handles PORTS == 1 via dedicated generate branch.
// Timing      : Latency = 1 cycle registered grant | Zero combinational loops
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_rr_arbiter #(
    parameter integer PORTS = 4
) (
    input  wire             clk,
    input  wire             rst,
    input  wire [PORTS-1:0] req_i,
    input  wire             ack_i,
    output wire [PORTS-1:0] gnt_o,
    output wire             gnt_valid_o
);

    generate
        if (PORTS == 1) begin : gen_p1
            reg gnt_r;
            always @(posedge clk) begin
                if (rst) begin
                    gnt_r <= 1'b0;
                end else if (!gnt_r || ack_i) begin
                    gnt_r <= req_i[0];
                end
            end
            assign gnt_o       = gnt_r;
            assign gnt_valid_o = gnt_r;
        end else begin : gen_pn
            localparam [PORTS-1:0] ZERO_VEC = {PORTS{1'b0}};
            localparam [PORTS-1:0] ALL_ONES = {PORTS{1'b1}};
            localparam [PORTS-1:0] LSB_ONE  = {{(PORTS-1){1'b0}}, 1'b1};

            reg  [PORTS-1:0] mask_r;
            reg  [PORTS-1:0] gnt_r;
            reg              gnt_valid_r;

            wire [PORTS-1:0] req_masked     = req_i & mask_r;
            wire [PORTS-1:0] gnt_masked     = req_masked & ((~req_masked) + LSB_ONE);
            wire [PORTS-1:0] gnt_raw        = req_i      & ((~req_i)      + LSB_ONE);
            wire [PORTS-1:0] gnt_next       = (req_masked != ZERO_VEC) ? gnt_masked : gnt_raw;
            wire             gnt_next_valid = (req_i != ZERO_VEC);

            wire [PORTS-1:0] gnt_shift_l1   = {gnt_next[PORTS-2:0], 1'b0};
            wire [PORTS-1:0] mask_next      = (gnt_shift_l1 == ZERO_VEC) ? ALL_ONES : ~(gnt_shift_l1 - LSB_ONE);

            always @(posedge clk) begin
                if (rst) begin
                    mask_r      <= ALL_ONES;
                    gnt_r       <= ZERO_VEC;
                    gnt_valid_r <= 1'b0;
                end else if (!gnt_valid_r || ack_i) begin
                    if (gnt_next_valid) begin
                        gnt_r       <= gnt_next;
                        gnt_valid_r <= 1'b1;
                        mask_r      <= mask_next;
                    end else begin
                        gnt_r       <= ZERO_VEC;
                        gnt_valid_r <= 1'b0;
                    end
                end
            end

            assign gnt_o       = gnt_r;
            assign gnt_valid_o = gnt_valid_r;
        end
    endgenerate

endmodule
`default_nettype wire
