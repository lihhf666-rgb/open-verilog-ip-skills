// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_mux
// Category    : Stream, Bus & Protocol Algebra
// Description : N-to-1 Packet-Atomic AXI4-Stream Arbiter & Multiplexer.
//               Composes open_rr_arbiter from rtl/common/ for starvation-free
//               round-robin scheduling; optionally locks the granted channel
//               until TLAST handshake so packets never interleave.
// Timing      : 1-cycle grant setup, then II=1 streaming per packet
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_mux #(
    parameter integer N_IN        = 4,
    parameter integer DATA_W      = 32,
    parameter integer KEEP_W      = 4,
    parameter integer LOCK_PACKET = 1   // 1 = hold grant until TLAST, 0 = per-beat RR
) (
    input  wire                    aclk,
    input  wire                    aresetn,

    // Flattened N_IN slave AXI4-Stream inputs
    input  wire [N_IN*DATA_W-1:0]  s_axis_tdata,
    input  wire [N_IN*KEEP_W-1:0]  s_axis_tkeep,
    input  wire [N_IN-1:0]         s_axis_tvalid,
    output wire [N_IN-1:0]         s_axis_tready,
    input  wire [N_IN-1:0]         s_axis_tlast,

    // Single arbitrated master AXI4-Stream output
    output wire [DATA_W-1:0]       m_axis_tdata,
    output wire [KEEP_W-1:0]       m_axis_tkeep,
    output wire                    m_axis_tvalid,
    input  wire                    m_axis_tready,
    output wire                    m_axis_tlast,
    output wire [N_IN-1:0]         m_sel_oh_o
);

    wire [N_IN-1:0] gnt_oh;
    wire            gnt_valid;

    // One-hot mux for selected slave channel
    reg [DATA_W-1:0] sel_data_c;
    reg [KEEP_W-1:0] sel_keep_c;
    reg              sel_valid_c;
    reg              sel_last_c;
    integer i;
    always @(*) begin
        sel_data_c  = {DATA_W{1'b0}};
        sel_keep_c  = {KEEP_W{1'b0}};
        sel_valid_c = 1'b0;
        sel_last_c  = 1'b0;
        for (i = 0; i < N_IN; i = i + 1) begin
            if (gnt_oh[i]) begin
                sel_data_c  = s_axis_tdata[i*DATA_W +: DATA_W];
                sel_keep_c  = s_axis_tkeep[i*KEEP_W +: KEEP_W];
                sel_valid_c = s_axis_tvalid[i];
                sel_last_c  = s_axis_tlast[i];
            end
        end
    end

    wire m_vld_w  = gnt_valid & sel_valid_c;
    wire m_fire_w = m_vld_w & m_axis_tready;

    // Track mid-packet lock so stale/orphaned grants between packets release cleanly
    reg pkt_locked_r;
    always @(posedge aclk) begin
        if (!aresetn) begin
            pkt_locked_r <= 1'b0;
        end else if (LOCK_PACKET != 0) begin
            if (m_fire_w) begin
                pkt_locked_r <= ~sel_last_c;
            end
        end
    end

    // Release grant on TLAST (packet-atomic), every beat (beat-level), or idle stale grant
    wire stale_gnt = gnt_valid & (~sel_valid_c) & ((LOCK_PACKET != 0) ? (~pkt_locked_r) : 1'b1);
    wire arb_ack   = ((LOCK_PACKET != 0) ? (m_fire_w & sel_last_c) : m_fire_w) | stale_gnt;

    open_rr_arbiter #(
        .PORTS (N_IN)
    ) u_arb (
        .clk         (aclk),
        .rst         (~aresetn),
        .req_i       (s_axis_tvalid),
        .ack_i       (arb_ack),
        .gnt_o       (gnt_oh),
        .gnt_valid_o (gnt_valid)
    );

    assign m_axis_tdata  = sel_data_c;
    assign m_axis_tkeep  = sel_keep_c;
    assign m_axis_tvalid = m_vld_w;
    assign m_axis_tlast  = sel_last_c;
    assign s_axis_tready = gnt_oh & {N_IN{gnt_valid & m_axis_tready}};
    assign m_sel_oh_o    = gnt_oh;

endmodule
`default_nettype wire
