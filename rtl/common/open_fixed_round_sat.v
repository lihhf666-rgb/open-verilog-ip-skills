// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_fixed_round_sat
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Parameterized Fixed-Point Rounding & Saturation Unit.
//               Drops FRAC_DROP LSBs with configurable rounding (0=Truncate,
//               1=Round-Half-Up, 2=Round-to-Nearest-Even RNE), then saturates
//               to OUT_W bits (Signed two's complement or Unsigned).
// Timing      : Pure combinational (register output for pipelined DSP/AI paths)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_fixed_round_sat #(
    parameter integer IN_W       = 24,
    parameter integer OUT_W      = 16,
    parameter integer FRAC_DROP  = 4,   // Number of fractional LSBs to drop (>= 0)
    parameter integer IS_SIGNED  = 1,   // 0 = Unsigned, 1 = Signed two's complement
    parameter integer ROUND_MODE = 2    // 0 = Truncate, 1 = Half-Up, 2 = RNE (Convergent)
) (
    input  wire [IN_W-1:0]  in_i,
    output wire [OUT_W-1:0] out_o,
    output wire             sat_o
);

    // Width after shifting right by FRAC_DROP, plus 1 extra guard bit for rounding carry
    localparam integer SHIFT_W = (IN_W > FRAC_DROP) ? (IN_W - FRAC_DROP) : 1;
    localparam integer RND_W   = SHIFT_W + 1;

    wire [SHIFT_W-1:0] shifted_w = in_i[IN_W-1:FRAC_DROP];
    wire               rnd_inc_w;

    generate
        if (FRAC_DROP == 0 || ROUND_MODE == 0) begin : gen_trunc
            assign rnd_inc_w = 1'b0;
        end else if (ROUND_MODE == 1) begin : gen_half_up
            // Round half up: add 1 when MSB of dropped bits == 1
            assign rnd_inc_w = in_i[FRAC_DROP-1];
        end else begin : gen_rne
            // Round to nearest even (convergent)
            wire guard_b  = in_i[FRAC_DROP-1];
            wire lsb_kept = shifted_w[0];
            if (FRAC_DROP == 1) begin : gen_rne_1
                assign rnd_inc_w = guard_b & lsb_kept;
            end else begin : gen_rne_n
                wire sticky_b = |in_i[FRAC_DROP-2:0];
                assign rnd_inc_w = guard_b & (sticky_b | lsb_kept);
            end
        end
    endgenerate

    // Sign-extend or zero-extend by 1 bit before adding round increment
    wire [RND_W-1:0] ext_w = (IS_SIGNED != 0) ? {shifted_w[SHIFT_W-1], shifted_w}
                                              : {1'b0, shifted_w};
    wire [RND_W-1:0] rnd_w = ext_w + {{(RND_W-1){1'b0}}, rnd_inc_w};

    generate
        if (RND_W < OUT_W) begin : gen_no_sat_ext
            assign out_o = (IS_SIGNED != 0) ? {{(OUT_W-RND_W){rnd_w[RND_W-1]}}, rnd_w}
                                            : {{(OUT_W-RND_W){1'b0}}, rnd_w};
            assign sat_o = 1'b0;
        end else if (RND_W == OUT_W) begin : gen_no_sat_eq
            assign out_o = rnd_w;
            assign sat_o = 1'b0;
        end else if (IS_SIGNED != 0) begin : gen_signed_sat
            localparam [OUT_W-1:0] MAX_POS = {1'b0, {(OUT_W-1){1'b1}}};
            localparam [OUT_W-1:0] MIN_NEG = {1'b1, {(OUT_W-1){1'b0}}};

            wire sign_b   = rnd_w[RND_W-1];
            wire ovf_pos  = (~sign_b) & (|rnd_w[RND_W-2:OUT_W-1]);
            wire ovf_neg  = sign_b    & (~(&rnd_w[RND_W-2:OUT_W-1]));

            assign sat_o  = ovf_pos | ovf_neg;
            assign out_o  = ovf_pos ? MAX_POS :
                            ovf_neg ? MIN_NEG : rnd_w[OUT_W-1:0];
        end else begin : gen_unsigned_sat
            localparam [OUT_W-1:0] MAX_U = {OUT_W{1'b1}};
            wire ovf_u   = |rnd_w[RND_W-1:OUT_W];
            assign sat_o = ovf_u;
            assign out_o = ovf_u ? MAX_U : rnd_w[OUT_W-1:0];
        end
    endgenerate

endmodule
`default_nettype wire
