// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_subbyte_unpack
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Sub-Byte Packed Weight / KV-Cache Unpacker & Linear Dequantizer.
//               Unpacks packed N-bit elements (e.g. INT4/INT2/INT8) via a
//               zero-mux shift register and applies per-group affine scaling:
//                 y = (q - zero_point) * scale
//               Control FFs reset; wide shift/data registers reset-free.
// Timing      : 1-cycle unpack + 1-cycle dequantize (registered) | II=1 | >350 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_subbyte_unpack #(
    parameter integer IN_W      = 32,
    parameter integer ELEM_W    = 4,
    parameter integer IS_SIGNED = 0,
    parameter integer SCALE_W   = 8,
    parameter integer OUT_W     = 16
) (
    input  wire                      clk,
    input  wire                      rst,

    input  wire                      s_valid_i,
    output wire                      s_ready_o,
    input  wire [IN_W-1:0]           s_word_i,
    input  wire [ELEM_W-1:0]         s_zp_i,
    input  wire signed [SCALE_W-1:0] s_scale_i,
    input  wire                      s_last_i,

    output wire                      m_valid_o,
    input  wire                      m_ready_i,
    output wire signed [OUT_W-1:0]   m_data_o,
    output wire                      m_last_o
);

    localparam integer RATIO = IN_W / ELEM_W;

    function integer clog2;
        input integer val;
        integer v;
        begin
            v = val - 1;
            for (clog2 = 0; v > 0; clog2 = clog2 + 1) begin
                v = v >> 1;
            end
        end
    endfunction

    localparam integer     CNT_W  = (RATIO <= 1) ? 1 : clog2(RATIO);
    localparam integer     LAST_I = RATIO - 1;
    localparam [CNT_W-1:0] LAST_C = LAST_I[CNT_W-1:0];
    localparam [CNT_W-1:0] ONE_C  = {{(CNT_W-1){1'b0}}, 1'b1};
    localparam integer     DIFF_W = ELEM_W + 2;
    localparam integer     PROD_W = DIFF_W + SCALE_W;

    reg                      s1_vld_r,  s2_vld_r;
    reg [CNT_W-1:0]          s1_cnt_r;
    reg                      s1_last_r, s2_last_r;
    reg [IN_W-1:0]           s1_shift_r;
    reg [ELEM_W-1:0]         s1_zp_r;
    reg signed [SCALE_W-1:0] s1_scale_r;
    reg signed [OUT_W-1:0]   s2_data_r;

    wire s2_accept  = (~s2_vld_r) | m_ready_i;
    wire s1_is_last = (s1_cnt_r == LAST_C);
    wire s1_fire    = s1_vld_r & s2_accept;
    wire s_accept   = (~s1_vld_r) | (s1_fire & s1_is_last);
    wire s_fire     = s_valid_i & s_accept;

    wire [ELEM_W-1:0]        q_raw   = s1_shift_r[ELEM_W-1:0];
    wire signed [DIFF_W-1:0] q_ext   = (IS_SIGNED != 0) ? {{2{q_raw[ELEM_W-1]}}, q_raw}    : {2'b00, q_raw};
    wire signed [DIFF_W-1:0] zp_ext  = (IS_SIGNED != 0) ? {{2{s1_zp_r[ELEM_W-1]}}, s1_zp_r} : {2'b00, s1_zp_r};
    wire signed [DIFF_W-1:0] q_diff  = q_ext - zp_ext;
    wire signed [PROD_W-1:0] deq_raw = q_diff * s1_scale_r;

    wire signed [OUT_W-1:0] deq_out;
    generate
        if (OUT_W >= PROD_W) begin : gen_widen
            assign deq_out = {{(OUT_W-PROD_W){deq_raw[PROD_W-1]}}, deq_raw};
        end else begin : gen_sat
            localparam signed [OUT_W-1:0] MAX_O = {1'b0, {(OUT_W-1){1'b1}}};
            localparam signed [OUT_W-1:0] MIN_O = {1'b1, {(OUT_W-1){1'b0}}};
            wire ovf_p = (~deq_raw[PROD_W-1]) & (|deq_raw[PROD_W-2 : OUT_W-1]);
            wire ovf_n =   deq_raw[PROD_W-1]  & (~(&deq_raw[PROD_W-2 : OUT_W-1]));
            assign deq_out = ovf_p ? MAX_O : (ovf_n ? MIN_O : deq_raw[OUT_W-1:0]);
        end
    endgenerate

    // Control path (minimal reset fanout)
    always @(posedge clk) begin
        if (rst) begin
            s1_vld_r <= 1'b0;
            s1_cnt_r <= {CNT_W{1'b0}};
            s2_vld_r <= 1'b0;
        end else begin
            if (s2_accept) begin
                s2_vld_r <= s1_vld_r;
            end
            if (s_fire) begin
                s1_vld_r <= 1'b1;
                s1_cnt_r <= {CNT_W{1'b0}};
            end else if (s1_fire) begin
                if (s1_is_last) begin
                    s1_vld_r <= 1'b0;
                    s1_cnt_r <= {CNT_W{1'b0}};
                end else begin
                    s1_cnt_r <= s1_cnt_r + ONE_C;
                end
            end
        end
    end

    // Reset-free datapath
    always @(posedge clk) begin
        if (s2_accept && s1_vld_r) begin
            s2_data_r <= deq_out;
            s2_last_r <= s1_last_r & s1_is_last;
        end
        if (s_fire) begin
            s1_shift_r <= s_word_i;
            s1_zp_r    <= s_zp_i;
            s1_scale_r <= s_scale_i;
            s1_last_r  <= s_last_i;
        end else if (s1_fire && !s1_is_last) begin
            s1_shift_r <= {{ELEM_W{1'b0}}, s1_shift_r[IN_W-1:ELEM_W]};
        end
    end

    assign s_ready_o = s_accept;
    assign m_valid_o = s2_vld_r;
    assign m_data_o  = s2_data_r;
    assign m_last_o  = s2_last_r;

endmodule
`default_nettype wire
