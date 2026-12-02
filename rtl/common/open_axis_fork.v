// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_fork
// Category    : Stream, Bus & Protocol Algebra
// Description : 1-to-N AXI4-Stream Broadcast / Fork with per-branch acceptance
//               tracking. Guarantees zero duplicate beats and zero deadlock when
//               downstream branches exert independent backpressure (ideal for
//               Transformer residual skip connections and Video split paths).
// Timing      : Latency = 0 cycles | Throughput = 1 beat/cycle (II=1)
//               (Insert open_skid_buffer on I/O if full timing cut is desired.)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_fork #(
    parameter integer DATA_W = 32,
    parameter integer N_OUT  = 2     // Number of downstream branches (>= 2)
) (
    input  wire              aclk,
    input  wire              aresetn,

    input  wire [DATA_W-1:0] s_axis_tdata,
    input  wire              s_axis_tvalid,
    output wire              s_axis_tready,
    input  wire              s_axis_tlast,

    output wire [DATA_W-1:0] m_axis_tdata,
    output wire [N_OUT-1:0]  m_axis_tvalid,
    input  wire [N_OUT-1:0]  m_axis_tready,
    output wire              m_axis_tlast
);

    localparam [N_OUT-1:0] ZERO_MASK = {N_OUT{1'b0}};
    localparam [N_OUT-1:0] ALL_MASK  = {N_OUT{1'b1}};

    // Tracks which branches have already accepted the current input beat
    reg  [N_OUT-1:0] done_mask_r;

    wire [N_OUT-1:0] branch_vld  = {N_OUT{s_axis_tvalid}} & (~done_mask_r);
    wire [N_OUT-1:0] branch_fire = branch_vld & m_axis_tready;
    wire [N_OUT-1:0] next_done   = done_mask_r | branch_fire;
    wire             all_done    = (next_done == ALL_MASK);

    assign m_axis_tdata  = s_axis_tdata;
    assign m_axis_tlast  = s_axis_tlast;
    assign m_axis_tvalid = branch_vld;
    // Upstream handshake completes on the exact cycle the last branch accepts
    assign s_axis_tready = s_axis_tvalid & all_done;

    always @(posedge aclk) begin
        if (!aresetn) begin
            done_mask_r <= ZERO_MASK;
        end else if (s_axis_tvalid) begin
            if (all_done) begin
                done_mask_r <= ZERO_MASK;
            end else begin
                done_mask_r <= next_done;
            end
        end
    end

endmodule
`default_nettype wire
