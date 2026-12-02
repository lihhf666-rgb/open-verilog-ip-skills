// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_stream_accum
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Temporal Streaming Sequence Reducer (SUM / MAX+ARGMAX / MIN+ARGMIN)
//               across arbitrary packet lengths delimited by s_last_i.
//               Control FFs reset; wide accumulator/output registers reset-free.
// Timing      : Latency = 1 cycle after s_last_i | Throughput = II=1 | >350 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_stream_accum #(
    parameter integer DATA_W    = 16,
    parameter integer ACC_W     = 32,
    parameter integer IDX_W     = 16,
    parameter integer OP        = 0,    // 0 = SUM, 1 = MAX (ARGMAX), 2 = MIN (ARGMIN)
    parameter integer IS_SIGNED = 1
) (
    input  wire              clk,
    input  wire              rst,

    input  wire              s_valid_i,
    output wire              s_ready_o,
    input  wire [DATA_W-1:0] s_data_i,
    input  wire              s_last_i,

    output wire              m_valid_o,
    input  wire              m_ready_i,
    output wire [ACC_W-1:0]  m_data_o,
    output wire [IDX_W-1:0]  m_idx_o,
    output wire [IDX_W-1:0]  m_len_o
);

    localparam [IDX_W-1:0] ZERO_I = {IDX_W{1'b0}};
    localparam [IDX_W-1:0] ONE_I  = {{(IDX_W-1){1'b0}}, 1'b1};

    wire [ACC_W-1:0] din_ext;
    generate
        if (ACC_W > DATA_W) begin : gen_ext
            assign din_ext = (IS_SIGNED != 0)
                             ? {{(ACC_W-DATA_W){s_data_i[DATA_W-1]}}, s_data_i}
                             : {{(ACC_W-DATA_W){1'b0}}, s_data_i};
        end else begin : gen_same
            assign din_ext = s_data_i[ACC_W-1:0];
        end
    endgenerate

    reg              first_r, out_vld_r;
    reg [IDX_W-1:0]  cnt_r;
    reg [ACC_W-1:0]  acc_r, out_data_r;
    reg [IDX_W-1:0]  best_idx_r, out_idx_r, out_len_r;

    wire out_can  = (~out_vld_r) | m_ready_i;
    wire can_take = (~s_last_i) | out_can;
    wire s_fire   = s_valid_i & can_take;

    wire din_gt = (IS_SIGNED != 0) ? ($signed(din_ext) > $signed(acc_r)) : (din_ext > acc_r);
    wire din_lt = (IS_SIGNED != 0) ? ($signed(din_ext) < $signed(acc_r)) : (din_ext < acc_r);

    reg [ACC_W-1:0] nxt_acc_c;
    reg [IDX_W-1:0] nxt_idx_c;
    always @(*) begin
        if (first_r) begin
            nxt_acc_c = din_ext;
            nxt_idx_c = ZERO_I;
        end else if (OP == 0) begin
            nxt_acc_c = acc_r + din_ext;
            nxt_idx_c = ZERO_I;
        end else if (OP == 1) begin
            nxt_acc_c = din_gt ? din_ext : acc_r;
            nxt_idx_c = din_gt ? cnt_r   : best_idx_r;
        end else begin
            nxt_acc_c = din_lt ? din_ext : acc_r;
            nxt_idx_c = din_lt ? cnt_r   : best_idx_r;
        end
    end

    // Control path (minimal reset fanout)
    always @(posedge clk) begin
        if (rst) begin
            first_r   <= 1'b1;
            cnt_r     <= ZERO_I;
            out_vld_r <= 1'b0;
        end else begin
            if (out_vld_r && m_ready_i) begin
                out_vld_r <= 1'b0;
            end
            if (s_fire) begin
                if (s_last_i) begin
                    out_vld_r <= 1'b1;
                    first_r   <= 1'b1;
                    cnt_r     <= ZERO_I;
                end else begin
                    first_r   <= 1'b0;
                    cnt_r     <= cnt_r + ONE_I;
                end
            end
        end
    end

    // Reset-free datapath
    always @(posedge clk) begin
        if (s_fire) begin
            if (s_last_i) begin
                out_data_r <= nxt_acc_c;
                out_idx_r  <= nxt_idx_c;
                out_len_r  <= cnt_r + ONE_I;
            end else begin
                acc_r      <= nxt_acc_c;
                best_idx_r <= nxt_idx_c;
            end
        end
    end

    assign s_ready_o = can_take;
    assign m_valid_o = out_vld_r;
    assign m_data_o  = out_data_r;
    assign m_idx_o   = out_idx_r;
    assign m_len_o   = out_len_r;

endmodule
`default_nettype wire
