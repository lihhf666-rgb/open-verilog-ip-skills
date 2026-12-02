// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_reduce_tree
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Parameterized Pipelined Binary Reduction Tree with Lane Index.
//               Supports OP = 0 (SUM), 1 (MAX + ARGMAX), 2 (MIN + ARGMIN),
//               signed or unsigned, for any power-of-2 N_LANES (>= 2).
//               Covers LLM Softmax (MAX & SUM), RMSNorm/LayerNorm (SUM of sq),
//               GEMM dot-product adder tree, Greedy/Top-K ArgMax, Video Min-SAD.
// Timing      : Latency = log2(N_LANES) cycles | Throughput = 1 vector/cycle (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_reduce_tree #(
    parameter integer N_LANES   = 8,   // Power of 2 (>= 2: 2, 4, 8, 16, 32)
    parameter integer DATA_W    = 16,  // Per-lane input bit width
    parameter integer OUT_W     = 20,  // Output width (>= DATA_W; for SUM use DATA_W+log2(N_LANES))
    parameter integer IDX_W     = 3,   // ceil(log2(N_LANES))
    parameter integer OP        = 0,   // 0 = SUM, 1 = MAX (ARGMAX), 2 = MIN (ARGMIN)
    parameter integer IS_SIGNED = 1    // 0 = Unsigned, 1 = Signed two's complement
) (
    input  wire                        clk,
    input  wire                        rst,
    input  wire                        ce_i,

    input  wire                        in_valid_i,
    input  wire [N_LANES*DATA_W-1:0]   in_flat_i,

    output wire                        out_valid_o,
    output wire [OUT_W-1:0]            out_data_o,
    output wire [IDX_W-1:0]            out_idx_o
);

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

    localparam integer STAGES = clog2(N_LANES);

    // Flat per-stage wires (avoids unpacked-array @(*) sensitivity issues)
    wire [N_LANES*OUT_W-1:0] stg_data [0:STAGES];
    wire [N_LANES*IDX_W-1:0] stg_idx  [0:STAGES];

    // Stage 0: Input sign/zero-extension and lane index tagging
    genvar j;
    generate
        for (j = 0; j < N_LANES; j = j + 1) begin : gen_in
            wire [DATA_W-1:0] lane_raw = in_flat_i[j*DATA_W +: DATA_W];
            if (OUT_W > DATA_W) begin : gen_ext
                assign stg_data[0][j*OUT_W +: OUT_W] =
                    (IS_SIGNED != 0) ? {{(OUT_W-DATA_W){lane_raw[DATA_W-1]}}, lane_raw}
                                     : {{(OUT_W-DATA_W){1'b0}}, lane_raw};
            end else begin : gen_same
                assign stg_data[0][j*OUT_W +: OUT_W] = lane_raw[OUT_W-1:0];
            end
            assign stg_idx[0][j*IDX_W +: IDX_W] = j[IDX_W-1:0];
        end
    endgenerate

    // Stages 1..STAGES: Registered binary reduction tree
    genvar s, k;
    generate
        for (s = 0; s < STAGES; s = s + 1) begin : gen_stg
            localparam integer PAIRS = N_LANES >> (s + 1);

            for (k = 0; k < PAIRS; k = k + 1) begin : gen_node
                wire [OUT_W-1:0] a_val = stg_data[s][(2*k)*OUT_W     +: OUT_W];
                wire [OUT_W-1:0] b_val = stg_data[s][(2*k + 1)*OUT_W +: OUT_W];
                wire [IDX_W-1:0] a_idx = stg_idx[s][(2*k)*IDX_W      +: IDX_W];
                wire [IDX_W-1:0] b_idx = stg_idx[s][(2*k + 1)*IDX_W  +: IDX_W];

                reg [OUT_W-1:0] node_val_r;
                reg [IDX_W-1:0] node_idx_r;

                wire b_gt_a = (IS_SIGNED != 0) ? ($signed(b_val) > $signed(a_val))
                                               : (b_val > a_val);
                wire b_lt_a = (IS_SIGNED != 0) ? ($signed(b_val) < $signed(a_val))
                                               : (b_val < a_val);

                always @(posedge clk) begin
                    if (ce_i) begin
                        if (OP == 0) begin
                            node_val_r <= a_val + b_val;
                            node_idx_r <= a_idx;
                        end else if (OP == 1) begin
                            node_val_r <= b_gt_a ? b_val : a_val;
                            node_idx_r <= b_gt_a ? b_idx : a_idx;
                        end else begin
                            node_val_r <= b_lt_a ? b_val : a_val;
                            node_idx_r <= b_lt_a ? b_idx : a_idx;
                        end
                    end
                end

                assign stg_data[s+1][k*OUT_W +: OUT_W] = node_val_r;
                assign stg_idx[s+1][k*IDX_W  +: IDX_W] = node_idx_r;
            end

            // Tie off unused upper slots cleanly for zero lint warnings
            if (PAIRS < N_LANES) begin : gen_pad
                assign stg_data[s+1][N_LANES*OUT_W-1 : PAIRS*OUT_W] = {(N_LANES-PAIRS)*OUT_W{1'b0}};
                assign stg_idx[s+1][N_LANES*IDX_W-1  : PAIRS*IDX_W] = {(N_LANES-PAIRS)*IDX_W{1'b0}};
            end
        end
    endgenerate

    // Valid pipeline alignment (generate avoids illegal [-1:0] slice when STAGES==1)
    generate
        if (STAGES == 1) begin : gen_vld_1
            reg vld_r;
            always @(posedge clk) begin
                if (rst)       vld_r <= 1'b0;
                else if (ce_i) vld_r <= in_valid_i;
            end
            assign out_valid_o = vld_r;
        end else begin : gen_vld_n
            reg [STAGES-1:0] vld_pipe_r;
            always @(posedge clk) begin
                if (rst)       vld_pipe_r <= {STAGES{1'b0}};
                else if (ce_i) vld_pipe_r <= {vld_pipe_r[STAGES-2:0], in_valid_i};
            end
            assign out_valid_o = vld_pipe_r[STAGES-1];
        end
    endgenerate

    assign out_data_o  = stg_data[STAGES][OUT_W-1:0];
    assign out_idx_o   = stg_idx[STAGES][IDX_W-1:0];

    /* verilator lint_off UNUSED */
    wire unused_tail = (|stg_data[STAGES][N_LANES*OUT_W-1 : OUT_W]) ^
                       (|stg_idx[STAGES][N_LANES*IDX_W-1  : IDX_W]);
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
