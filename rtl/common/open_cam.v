// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_cam
// Category    : Memory & Buffering (Associative Lookup / CAM)
// Description : Parameterized Single-Cycle Parallel Content-Addressable Memory.
//               Supports entry write, single-entry invalidate, bulk clear, and
//               parallel associative key search returning hit flag, lowest-index
//               matching slot, and full match bitmap.
//               Covers Network MAC/Flow tables, TLB/Page-Table caches, AXI ID
//               hazard trackers, and PagedAttention KV-Cache block tables.
// Timing      : Write = 1 cycle | Search = combinational (or register externally)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_cam #(
    parameter integer KEY_W  = 32,
    parameter integer ADDR_W = 4     // Entries = 2**ADDR_W (e.g. 16)
) (
    input  wire                  clk,
    input  wire                  rst,
    input  wire                  clr_all_i,

    // Table update interface
    input  wire                  wr_en_i,
    input  wire                  wr_valid_bit_i, // 1 = write valid key, 0 = invalidate slot
    input  wire [ADDR_W-1:0]     wr_idx_i,
    input  wire [KEY_W-1:0]      wr_key_i,

    // Associative search interface
    input  wire [KEY_W-1:0]      search_key_i,
    output wire                  hit_o,
    output wire [ADDR_W-1:0]     hit_idx_o,
    output wire [(1<<ADDR_W)-1:0] hit_bmap_o
);

    localparam integer DEPTH = (1 << ADDR_W);

    reg [KEY_W-1:0] key_mem   [0:DEPTH-1];
    reg [DEPTH-1:0] vld_bmap_r;

    always @(posedge clk) begin
        if (rst || clr_all_i) begin
            vld_bmap_r <= {DEPTH{1'b0}};
        end else if (wr_en_i) begin
            vld_bmap_r[wr_idx_i] <= wr_valid_bit_i;
        end
    end

    always @(posedge clk) begin
        if (wr_en_i && wr_valid_bit_i) begin
            key_mem[wr_idx_i] <= wr_key_i;
        end
    end

    wire [DEPTH-1:0] match_w;
    genvar g;
    generate
        for (g = 0; g < DEPTH; g = g + 1) begin : gen_cmp
            assign match_w[g] = vld_bmap_r[g] & (key_mem[g] == search_key_i);
        end
    endgenerate

    reg [ADDR_W-1:0] first_idx_c;
    reg              found_c;
    integer i;

    always @(*) begin
        first_idx_c = {ADDR_W{1'b0}};
        found_c     = 1'b0;
        for (i = 0; i < DEPTH; i = i + 1) begin
            if (!found_c && match_w[i]) begin
                found_c     = 1'b1;
                first_idx_c = i[ADDR_W-1:0];
            end
        end
    end

    assign hit_o      = found_c;
    assign hit_idx_o  = first_idx_c;
    assign hit_bmap_o = match_w;

endmodule
`default_nettype wire
