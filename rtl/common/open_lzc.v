// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_lzc
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Parameterized Balanced Binary-Tree Leading-Zero Counter for
//               power-of-2 widths (4, 8, 16, 32, 64, 128). Uses 4-bit nibble
//               leaves + strictly logarithmic O(log2(W)) binary merge tree on
//               flat packed vectors (zero UNOPTFLAT, zero lint pragmas).
// Timing      : Pure combinational | Strictly O(log2(W)) LUT depth
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_lzc #(
    parameter integer WIDTH   = 32,  // Power of 2 (>= 4)
    parameter integer COUNT_W = 5    // ceil(log2(WIDTH))
) (
    input  wire [WIDTH-1:0]   in_i,
    output wire [COUNT_W-1:0] cnt_o,
    output wire               all_zero_o
);

    localparam integer N_NIB  = WIDTH / 4;
    localparam integer LEVELS = COUNT_W - 2;

    // Leaf layer: encode each 4-bit nibble (index 0 = MSB nibble)
    wire [N_NIB-1:0]   nib_nz;
    wire [N_NIB*2-1:0] nib_cnt;

    genvar g;
    generate
        for (g = 0; g < N_NIB; g = g + 1) begin : gen_nib
            wire [3:0] n = in_i[WIDTH - 1 - g*4 -: 4];
            assign nib_nz[g] = |n;
            assign nib_cnt[g*2 +: 2] = n[3] ? 2'd0 :
                                       n[2] ? 2'd1 :
                                       n[1] ? 2'd2 : 2'd3;
        end

        if (LEVELS == 0) begin : gen_w4
            assign all_zero_o = ~nib_nz[0];
            assign cnt_o      = nib_nz[0] ? nib_cnt[1:0] : 2'd0;
        end else begin : gen_tree
            // Balanced binary-tree reduction in flat packed registers (zero UNOPTFLAT)
            reg [N_NIB-1:0]         cur_nz_c;
            reg [N_NIB-1:0]         nxt_nz_c;
            reg [N_NIB*COUNT_W-1:0] cur_cnt_c;
            reg [N_NIB*COUNT_W-1:0] nxt_cnt_c;
            integer lv, k;

            always @(*) begin
                cur_nz_c  = nib_nz;
                cur_cnt_c = {N_NIB*COUNT_W{1'b0}};
                for (k = 0; k < N_NIB; k = k + 1) begin
                    cur_cnt_c[k*COUNT_W +: 2] = nib_cnt[k*2 +: 2];
                end

                for (lv = 0; lv < LEVELS; lv = lv + 1) begin
                    nxt_nz_c  = {N_NIB{1'b0}};
                    nxt_cnt_c = {N_NIB*COUNT_W{1'b0}};
                    for (k = 0; k < N_NIB; k = k + 1) begin
                        if (k < (N_NIB >> (lv + 1))) begin
                            nxt_nz_c[k] = cur_nz_c[2*k] | cur_nz_c[2*k + 1];
                            if (cur_nz_c[2*k]) begin
                                nxt_cnt_c[k*COUNT_W +: COUNT_W] = cur_cnt_c[(2*k)*COUNT_W +: COUNT_W];
                            end else begin
                                nxt_cnt_c[k*COUNT_W +: COUNT_W] =
                                    cur_cnt_c[(2*k + 1)*COUNT_W +: COUNT_W] |
                                    ({{(COUNT_W-1){1'b0}}, 1'b1} << (lv + 2));
                            end
                        end
                    end
                    cur_nz_c  = nxt_nz_c;
                    cur_cnt_c = nxt_cnt_c;
                end
            end

            assign all_zero_o = ~cur_nz_c[0];
            assign cnt_o      = cur_nz_c[0] ? cur_cnt_c[COUNT_W-1:0] : {COUNT_W{1'b0}};
        end
    endgenerate

endmodule
`default_nettype wire
