// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_reorder_buf
// Category    : Memory & Buffering (Out-of-Order Completion ROB)
// Description : Tag-Allocating Scoreboard & In-Order Drain Reorder Buffer.
//               Issues sequential tags on alloc_valid/ready, accepts out-of-order
//               completions indexed by cpl_tag_i, and drains completed payloads
//               strictly in allocation order at full II=1 throughput.
//               Essential for Multi-ID AXI4 Masters, HBM/DDR Multi-Bank Reads,
//               NoC Split-Transaction Routers, and PCIe Completion Reordering.
// Timing      : Registered output stage | II=1 alloc, cpl, and in-order drain
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_reorder_buf #(
    parameter integer DATA_W = 32,
    parameter integer TAG_W  = 4     // Number of ROB slots = 2**TAG_W (e.g. 16)
) (
    input  wire              clk,
    input  wire              rst,

    // 1) In-Order Tag Allocation Interface (Request issue)
    input  wire              alloc_valid_i,
    output wire              alloc_ready_o,
    output wire [TAG_W-1:0]  alloc_tag_o,

    // 2) Out-of-Order Completion Write Interface (Response return)
    input  wire              cpl_valid_i,
    input  wire [TAG_W-1:0]  cpl_tag_i,
    input  wire [DATA_W-1:0] cpl_data_i,

    // 3) Strictly In-Order Drain Stream Master
    output wire              m_valid_o,
    input  wire              m_ready_i,
    output wire [DATA_W-1:0] m_data_o,

    // Status
    output wire              rob_empty_o
);

    localparam integer       DEPTH   = (1 << TAG_W);
    localparam [TAG_W:0]     DEPTH_C = DEPTH[TAG_W:0];
    localparam [TAG_W:0]     ZERO_C  = {(TAG_W+1){1'b0}};
    localparam [TAG_W:0]     ONE_CNT = {{TAG_W{1'b0}}, 1'b1};
    localparam [TAG_W-1:0]   ONE_PTR = {{(TAG_W-1){1'b0}}, 1'b1};

    reg [DATA_W-1:0] payload_mem [0:DEPTH-1];
    reg [DEPTH-1:0]  done_bmap_r;

    reg [TAG_W-1:0]  tail_ptr_r; // Next tag to allocate
    reg [TAG_W-1:0]  head_ptr_r; // Next tag to retire in-order
    reg [TAG_W:0]    inflight_r;

    // Registered output stage for zero RAM-to-output combinational delay
    reg              out_vld_r;
    reg [DATA_W-1:0] out_data_r;

    wire rob_full    = (inflight_r == DEPTH_C);
    wire alloc_fire  = alloc_valid_i & (~rob_full);

    wire out_accept  = (~out_vld_r) | m_ready_i;
    wire head_ready  = (inflight_r != ZERO_C) & done_bmap_r[head_ptr_r];
    wire retire_fire = head_ready & out_accept;

    assign alloc_ready_o = ~rob_full;
    assign alloc_tag_o   = tail_ptr_r;
    assign m_valid_o     = out_vld_r;
    assign m_data_o      = out_data_r;
    assign rob_empty_o   = (inflight_r == ZERO_C) & (~out_vld_r);

    always @(posedge clk) begin
        if (cpl_valid_i) begin
            payload_mem[cpl_tag_i] <= cpl_data_i;
        end
        if (retire_fire) begin
            out_data_r <= payload_mem[head_ptr_r];
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            done_bmap_r <= {DEPTH{1'b0}};
            tail_ptr_r  <= {TAG_W{1'b0}};
            head_ptr_r  <= {TAG_W{1'b0}};
            inflight_r  <= ZERO_C;
            out_vld_r   <= 1'b0;
        end else begin
            if (alloc_fire) begin
                tail_ptr_r              <= tail_ptr_r + ONE_PTR;
                done_bmap_r[tail_ptr_r] <= 1'b0;
            end
            if (cpl_valid_i) begin
                done_bmap_r[cpl_tag_i]  <= 1'b1;
            end
            if (retire_fire) begin
                head_ptr_r              <= head_ptr_r + ONE_PTR;
                done_bmap_r[head_ptr_r] <= 1'b0;
                out_vld_r               <= 1'b1;
            end else if (out_vld_r && m_ready_i) begin
                out_vld_r               <= 1'b0;
            end

            case ({alloc_fire, retire_fire})
                2'b10:   inflight_r <= inflight_r + ONE_CNT;
                2'b01:   inflight_r <= inflight_r - ONE_CNT;
                default: inflight_r <= inflight_r;
            endcase
        end
    end

endmodule
`default_nettype wire
