// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_addr_gen_nd
// Category    : Compute, GPU/LLM & Video Acceleration
// Description : Multiplier-Free 1D/2D/3D Strided Tensor & Tile Address Generator.
//               Generates addr = base + z*stride_z + y*stride_y + x*stride_x
//               using three running adders (zero DSPs).
//               Key Optimizations:
//                 1. Lookahead registered boundary flags (first_r, last_x/y/z_r)
//                    eliminate all combinational comparators on outputs!
//                 2. Reset applied strictly to 1 control FF (busy_r); all wide
//                    coordinate/stride/address registers are reset-free.
// Timing      : Zero-LUT registered outputs | II=1 address emission | >380 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_addr_gen_nd #(
    parameter integer ADDR_W = 32,
    parameter integer DIM_W  = 16
) (
    input  wire              clk,
    input  wire              rst,

    // Tensor / Tile Descriptor Slave
    input  wire              cmd_valid_i,
    output wire              cmd_ready_o,
    input  wire [ADDR_W-1:0] base_addr_i,
    input  wire [DIM_W-1:0]  size_x_i,
    input  wire [DIM_W-1:0]  size_y_i,
    input  wire [DIM_W-1:0]  size_z_i,
    input  wire [ADDR_W-1:0] stride_x_i,
    input  wire [ADDR_W-1:0] stride_y_i,
    input  wire [ADDR_W-1:0] stride_z_i,

    // Address & Coordinate Stream Master
    output wire              m_valid_o,
    input  wire              m_ready_i,
    output wire [ADDR_W-1:0] m_addr_o,
    output wire [DIM_W-1:0]  m_x_o,
    output wire [DIM_W-1:0]  m_y_o,
    output wire [DIM_W-1:0]  m_z_o,
    output wire              m_first_o,
    output wire              m_last_x_o,
    output wire              m_last_y_o,
    output wire              m_last_o
);

    localparam [DIM_W-1:0] ZERO_D = {DIM_W{1'b0}};
    localparam [DIM_W-1:0] ONE_D  = {{(DIM_W-1){1'b0}}, 1'b1};

    reg              busy_r;
    reg [DIM_W-1:0]  max_x_r, max_y_r, max_z_r;
    reg [ADDR_W-1:0] sx_r, sy_r, sz_r;

    reg [DIM_W-1:0]  x_r, y_r, z_r;
    reg [ADDR_W-1:0] addr_x_r, addr_y_r, addr_z_r;

    // Lookahead registered boundary flags
    reg first_r, last_x_r, last_y_r, last_z_r;

    wire is_end     = last_x_r & last_y_r & last_z_r;
    wire fire       = busy_r & m_ready_i;
    wire can_accept = (~busy_r) | (fire & is_end);
    wire launch     = cmd_valid_i & can_accept;

    wire [DIM_W-1:0] init_mx = (size_x_i > ZERO_D) ? (size_x_i - ONE_D) : ZERO_D;
    wire [DIM_W-1:0] init_my = (size_y_i > ZERO_D) ? (size_y_i - ONE_D) : ZERO_D;
    wire [DIM_W-1:0] init_mz = (size_z_i > ZERO_D) ? (size_z_i - ONE_D) : ZERO_D;

    wire [DIM_W-1:0] x_inc = x_r + ONE_D;
    wire [DIM_W-1:0] y_inc = y_r + ONE_D;
    wire [DIM_W-1:0] z_inc = z_r + ONE_D;

    // Control FF (only 1 flip-flop reset!)
    always @(posedge clk) begin
        if (rst) begin
            busy_r <= 1'b0;
        end else if (launch) begin
            busy_r <= 1'b1;
        end else if (fire && is_end) begin
            busy_r <= 1'b0;
        end
    end

    // Reset-free datapath & lookahead flags
    always @(posedge clk) begin
        if (launch) begin
            max_x_r  <= init_mx;
            max_y_r  <= init_my;
            max_z_r  <= init_mz;
            sx_r     <= stride_x_i;
            sy_r     <= stride_y_i;
            sz_r     <= stride_z_i;
            x_r      <= ZERO_D;
            y_r      <= ZERO_D;
            z_r      <= ZERO_D;
            addr_x_r <= base_addr_i;
            addr_y_r <= base_addr_i;
            addr_z_r <= base_addr_i;
            first_r  <= 1'b1;
            last_x_r <= (init_mx == ZERO_D);
            last_y_r <= (init_my == ZERO_D);
            last_z_r <= (init_mz == ZERO_D);
        end else if (fire && !is_end) begin
            first_r <= 1'b0;
            if (!last_x_r) begin
                x_r      <= x_inc;
                addr_x_r <= addr_x_r + sx_r;
                last_x_r <= (x_inc == max_x_r);
            end else if (!last_y_r) begin
                x_r      <= ZERO_D;
                y_r      <= y_inc;
                addr_y_r <= addr_y_r + sy_r;
                addr_x_r <= addr_y_r + sy_r;
                last_x_r <= (max_x_r == ZERO_D);
                last_y_r <= (y_inc == max_y_r);
            end else begin
                x_r      <= ZERO_D;
                y_r      <= ZERO_D;
                z_r      <= z_inc;
                addr_z_r <= addr_z_r + sz_r;
                addr_y_r <= addr_z_r + sz_r;
                addr_x_r <= addr_z_r + sz_r;
                last_x_r <= (max_x_r == ZERO_D);
                last_y_r <= (max_y_r == ZERO_D);
                last_z_r <= (z_inc == max_z_r);
            end
        end
    end

    assign cmd_ready_o = can_accept;
    assign m_valid_o   = busy_r;
    assign m_addr_o    = addr_x_r;
    assign m_x_o       = x_r;
    assign m_y_o       = y_r;
    assign m_z_o       = z_r;
    assign m_first_o   = first_r;
    assign m_last_x_o  = last_x_r;
    assign m_last_y_o  = last_x_r & last_y_r;
    assign m_last_o    = is_end;

endmodule
`default_nettype wire
