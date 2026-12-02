// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_demux
// Category    : Stream, Bus & Protocol Algebra
// Description : 1-to-N Packet-Atomic AXI4-Stream Unicast Router / Demultiplexer.
//               Routes incoming stream to selected master port s_axis_tdest.
//               When LOCK_PACKET=1, latches route at start-of-packet and holds
//               until TLAST handshake so destination cannot switch mid-packet.
//               Explicit INVALID_POLICY handles unmapped destinations (tdest >= N_OUT):
//                 0 = DROP    : consume beat cleanly (s_axis_tready=1, no output valid)
//                 1 = ROUTE_0 : fallback route to output port 0
//                 2 = STALL   : hold s_axis_tready=0 (explicit backpressure)
// Timing      : Latency = 0 cycles | Throughput = 100% (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_demux #(
    parameter integer N_OUT          = 4,
    parameter integer DEST_W         = 2,   // ceil(log2(N_OUT))
    parameter integer DATA_W         = 32,
    parameter integer KEEP_W         = 4,
    parameter integer LOCK_PACKET    = 1,   // 1 = lock s_axis_tdest until TLAST
    parameter integer INVALID_POLICY = 0    // 0 = DROP, 1 = ROUTE_0, 2 = STALL
) (
    input  wire              aclk,
    input  wire              aresetn,

    input  wire [DATA_W-1:0] s_axis_tdata,
    input  wire [KEEP_W-1:0] s_axis_tkeep,
    input  wire [DEST_W-1:0] s_axis_tdest,
    input  wire              s_axis_tvalid,
    output wire              s_axis_tready,
    input  wire              s_axis_tlast,

    output wire [DATA_W-1:0] m_axis_tdata,
    output wire [KEEP_W-1:0] m_axis_tkeep,
    output wire [N_OUT-1:0]  m_axis_tvalid,
    input  wire [N_OUT-1:0]  m_axis_tready,
    output wire              m_axis_tlast
);

    reg              in_pkt_r;
    reg [DEST_W-1:0] locked_dest_r;

    wire [DEST_W-1:0] eff_dest = ((LOCK_PACKET != 0) && in_pkt_r) ? locked_dest_r : s_axis_tdest;

    reg [N_OUT-1:0] sel_oh_c;
    reg             sel_rdy_c;
    reg             dest_valid_c;
    integer i;
    always @(*) begin
        sel_oh_c     = {N_OUT{1'b0}};
        sel_rdy_c    = 1'b0;
        dest_valid_c = 1'b0;
        for (i = 0; i < N_OUT; i = i + 1) begin
            if (eff_dest == i[DEST_W-1:0]) begin
                sel_oh_c[i]  = 1'b1;
                sel_rdy_c    = m_axis_tready[i];
                dest_valid_c = 1'b1;
            end
        end
        if (!dest_valid_c) begin
            if (INVALID_POLICY == 0) begin
                // Non-blocking drop: prevent silent deadlock on unmapped destination
                sel_oh_c  = {N_OUT{1'b0}};
                sel_rdy_c = 1'b1;
            end else if (INVALID_POLICY == 1) begin
                sel_oh_c[0] = 1'b1;
                sel_rdy_c   = m_axis_tready[0];
            end else begin
                sel_oh_c  = {N_OUT{1'b0}};
                sel_rdy_c = 1'b0;
            end
        end
    end

    wire fire = s_axis_tvalid & sel_rdy_c;

    always @(posedge aclk) begin
        if (!aresetn) begin
            in_pkt_r      <= 1'b0;
            locked_dest_r <= {DEST_W{1'b0}};
        end else if (LOCK_PACKET != 0) begin
            if (fire) begin
                if (s_axis_tlast) begin
                    in_pkt_r <= 1'b0;
                end else if (!in_pkt_r) begin
                    in_pkt_r      <= 1'b1;
                    locked_dest_r <= s_axis_tdest;
                end
            end
        end
    end

    assign m_axis_tdata  = s_axis_tdata;
    assign m_axis_tkeep  = s_axis_tkeep;
    assign m_axis_tlast  = s_axis_tlast;
    assign m_axis_tvalid = s_axis_tvalid ? sel_oh_c : {N_OUT{1'b0}};
    assign s_axis_tready = sel_rdy_c;

endmodule
`default_nettype wire
