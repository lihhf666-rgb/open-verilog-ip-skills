// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_join2
// Category    : Stream, Bus & Protocol Algebra
// Description : 2-Channel Blocking AXI4-Stream Rendezvous / Join.
//               Pairs two independent streams with staggered bubbles strictly
//               in-order without combinational valid-to-ready dependencies.
// Timing      : Latency = 1 cycle (registered outputs) | Throughput = II=1
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none
module open_axis_join2 #(
    parameter integer A_W = 16,
    parameter integer B_W = 16
) (
    input  wire           aclk,
    input  wire           aresetn,

    input  wire           s_a_tvalid,
    output wire           s_a_tready,
    input  wire [A_W-1:0] s_a_tdata,

    input  wire           s_b_tvalid,
    output wire           s_b_tready,
    input  wire [B_W-1:0] s_b_tdata,

    output wire           m_tvalid,
    input  wire           m_tready,
    output wire [A_W-1:0] m_a_tdata,
    output wire [B_W-1:0] m_b_tdata
);

    reg           a_vld_r;
    reg [A_W-1:0] a_data_r;
    reg           b_vld_r;
    reg [B_W-1:0] b_data_r;

    wire m_fire = a_vld_r & b_vld_r & m_tready;

    assign m_tvalid   = a_vld_r & b_vld_r;
    assign m_a_tdata  = a_data_r;
    assign m_b_tdata  = b_data_r;

    assign s_a_tready = (~a_vld_r) | (b_vld_r & m_tready);
    assign s_b_tready = (~b_vld_r) | (a_vld_r & m_tready);

    wire a_fire = s_a_tvalid & s_a_tready;
    wire b_fire = s_b_tvalid & s_b_tready;

    always @(posedge aclk) begin
        if (!aresetn) begin
            a_vld_r <= 1'b0;
            b_vld_r <= 1'b0;
        end else begin
            if (a_fire) begin
                a_vld_r <= 1'b1;
            end else if (m_fire) begin
                a_vld_r <= 1'b0;
            end

            if (b_fire) begin
                b_vld_r <= 1'b1;
            end else if (m_fire) begin
                b_vld_r <= 1'b0;
            end
        end
    end

    always @(posedge aclk) begin
        if (a_fire) a_data_r <= s_a_tdata;
        if (b_fire) b_data_r <= s_b_tdata;
    end

endmodule
`default_nettype wire
