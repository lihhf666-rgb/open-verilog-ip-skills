// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_switch
// Category    : Stream, Bus & Protocol Algebra
// Description : Parameterized M x N Full-Crossbar AXI4-Stream Switch with Full
//               Sideband (TDATA, TKEEP, TLAST, TID, TDEST, TUSER), Packet-Level
//               Round-Robin Arbitration per Output (composes open_rr_arbiter),
//               Configurable Invalid-Destination Policy (DROP / ROUTE_0 / STALL),
//               and Optional Output Register Slice (composes open_skid_buffer).
// Timing      : Non-blocking M x N full throughput | OUT_REG=1 -> >350 MHz
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_switch #(
    parameter integer N_IN           = 4,
    parameter integer N_OUT          = 4,
    parameter integer DATA_W         = 32,
    parameter integer KEEP_W         = 4,
    parameter integer ID_W           = 2,
    parameter integer DEST_W         = 2,
    parameter integer USER_W         = 1,
    parameter integer LOCK_PACKET    = 1,   // 1 = hold grant & route until TLAST
    parameter integer INVALID_POLICY = 0,   // 0 = DROP, 1 = ROUTE_0, 2 = STALL
    parameter integer OUT_REG        = 1,   // 1 = open_skid_buffer per output port
    parameter integer IN_REG         = 0    // 1 = open_skid_buffer per input port (cuts arbiter timing)
) (
    input  wire                     aclk,
    input  wire                     aresetn,

    // Flattened N_IN Slave AXI4-Stream Ports
    input  wire [N_IN*DATA_W-1:0]   s_axis_tdata,
    input  wire [N_IN*KEEP_W-1:0]   s_axis_tkeep,
    input  wire [N_IN*ID_W-1:0]     s_axis_tid,
    input  wire [N_IN*DEST_W-1:0]   s_axis_tdest,
    input  wire [N_IN*USER_W-1:0]   s_axis_tuser,
    input  wire [N_IN-1:0]          s_axis_tvalid,
    output wire [N_IN-1:0]          s_axis_tready,
    input  wire [N_IN-1:0]          s_axis_tlast,

    // Flattened N_OUT Master AXI4-Stream Ports
    output wire [N_OUT*DATA_W-1:0]  m_axis_tdata,
    output wire [N_OUT*KEEP_W-1:0]  m_axis_tkeep,
    output wire [N_OUT*ID_W-1:0]    m_axis_tid,
    output wire [N_OUT*DEST_W-1:0]  m_axis_tdest,
    output wire [N_OUT*USER_W-1:0]  m_axis_tuser,
    output wire [N_OUT-1:0]         m_axis_tvalid,
    input  wire [N_OUT-1:0]         m_axis_tready,
    output wire [N_OUT-1:0]         m_axis_tlast
);

    localparam integer PAYLOAD_W = DATA_W + KEEP_W + ID_W + DEST_W + USER_W + 1;

    // Crossbar matrix wires: req_mat[n*N_IN + m], rdy_mat[n*N_IN + m]
    wire [N_OUT*N_IN-1:0]   req_mat;
    wire [N_OUT*N_IN-1:0]   rdy_mat;

    // Optional input skid stage wires (breaks s_axis -> arbiter -> s_axis_tready round-trip)
    wire [N_IN*DATA_W-1:0]  in_tdata;
    wire [N_IN*KEEP_W-1:0]  in_tkeep;
    wire [N_IN*ID_W-1:0]    in_tid;
    wire [N_IN*DEST_W-1:0]  in_tdest;
    wire [N_IN*USER_W-1:0]  in_tuser;
    wire [N_IN-1:0]         in_tvalid;
    wire [N_IN-1:0]         in_tready;
    wire [N_IN-1:0]         in_tlast;

    // -------------------------------------------------------------------------
    // Input Stage: Optional Input Skid Slice + Per-Input Packet-Locked Decode
    // -------------------------------------------------------------------------
    genvar mi, ni;
    generate
        for (mi = 0; mi < N_IN; mi = mi + 1) begin : gen_in
            if (IN_REG != 0) begin : gen_in_skid
                wire [PAYLOAD_W-1:0] s_pay = {
                    s_axis_tlast[mi],
                    s_axis_tuser[mi*USER_W +: USER_W],
                    s_axis_tdest[mi*DEST_W +: DEST_W],
                    s_axis_tid[mi*ID_W     +: ID_W],
                    s_axis_tkeep[mi*KEEP_W +: KEEP_W],
                    s_axis_tdata[mi*DATA_W +: DATA_W]
                };
                wire [PAYLOAD_W-1:0] i_pay;
                open_skid_buffer #(.DATA_W(PAYLOAD_W)) u_in_skid (
                    .clk       (aclk),
                    .rst       (~aresetn),
                    .s_valid_i (s_axis_tvalid[mi]),
                    .s_ready_o (s_axis_tready[mi]),
                    .s_data_i  (s_pay),
                    .m_valid_o (in_tvalid[mi]),
                    .m_ready_i (in_tready[mi]),
                    .m_data_o  (i_pay)
                );
                assign in_tdata[mi*DATA_W +: DATA_W] = i_pay[0 +: DATA_W];
                assign in_tkeep[mi*KEEP_W +: KEEP_W] = i_pay[DATA_W +: KEEP_W];
                assign in_tid[mi*ID_W     +: ID_W]   = i_pay[DATA_W+KEEP_W +: ID_W];
                assign in_tdest[mi*DEST_W +: DEST_W] = i_pay[DATA_W+KEEP_W+ID_W +: DEST_W];
                assign in_tuser[mi*USER_W +: USER_W] = i_pay[DATA_W+KEEP_W+ID_W+DEST_W +: USER_W];
                assign in_tlast[mi]                  = i_pay[PAYLOAD_W-1];
            end else begin : gen_in_direct
                assign in_tdata[mi*DATA_W +: DATA_W] = s_axis_tdata[mi*DATA_W +: DATA_W];
                assign in_tkeep[mi*KEEP_W +: KEEP_W] = s_axis_tkeep[mi*KEEP_W +: KEEP_W];
                assign in_tid[mi*ID_W     +: ID_W]   = s_axis_tid[mi*ID_W     +: ID_W];
                assign in_tdest[mi*DEST_W +: DEST_W] = s_axis_tdest[mi*DEST_W +: DEST_W];
                assign in_tuser[mi*USER_W +: USER_W] = s_axis_tuser[mi*USER_W +: USER_W];
                assign in_tvalid[mi]                 = s_axis_tvalid[mi];
                assign s_axis_tready[mi]             = in_tready[mi];
                assign in_tlast[mi]                  = s_axis_tlast[mi];
            end

            reg              in_pkt_r;
            reg [DEST_W-1:0] lock_dest_r;

            wire [DEST_W-1:0] raw_dest = in_tdest[mi*DEST_W +: DEST_W];
            wire [DEST_W-1:0] eff_dest = ((LOCK_PACKET != 0) && in_pkt_r) ? lock_dest_r : raw_dest;

            reg [N_OUT-1:0] dec_oh_c;
            reg             dest_ok_c;
            reg             in_rdy_c;
            integer k;
            always @(*) begin
                dec_oh_c  = {N_OUT{1'b0}};
                dest_ok_c = 1'b0;
                in_rdy_c  = 1'b0;
                for (k = 0; k < N_OUT; k = k + 1) begin
                    if (eff_dest == k[DEST_W-1:0]) begin
                        dec_oh_c[k] = 1'b1;
                        dest_ok_c   = 1'b1;
                        in_rdy_c    = rdy_mat[k*N_IN + mi];
                    end
                end
                if (!dest_ok_c) begin
                    if (INVALID_POLICY == 0) begin
                        dec_oh_c = {N_OUT{1'b0}};
                        in_rdy_c = 1'b1; // Non-blocking drop
                    end else if (INVALID_POLICY == 1) begin
                        dec_oh_c[0] = 1'b1;
                        in_rdy_c    = rdy_mat[0*N_IN + mi];
                    end else begin
                        dec_oh_c = {N_OUT{1'b0}};
                        in_rdy_c = 1'b0; // Explicit stall
                    end
                end
            end

            assign in_tready[mi] = in_rdy_c;
            wire in_fire = in_tvalid[mi] & in_rdy_c;

            for (ni = 0; ni < N_OUT; ni = ni + 1) begin : gen_req
                assign req_mat[ni*N_IN + mi] = in_tvalid[mi] & dec_oh_c[ni];
            end

            always @(posedge aclk) begin
                if (!aresetn) begin
                    in_pkt_r    <= 1'b0;
                    lock_dest_r <= {DEST_W{1'b0}};
                end else if (LOCK_PACKET != 0) begin
                    if (in_fire) begin
                        if (in_tlast[mi]) begin
                            in_pkt_r <= 1'b0;
                        end else if (!in_pkt_r) begin
                            in_pkt_r    <= 1'b1;
                            lock_dest_r <= raw_dest;
                        end
                    end
                end
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Output Stage: Per-Output Round-Robin Arbiter + Mux + Optional Skid Slice
    // -------------------------------------------------------------------------
    generate
        for (ni = 0; ni < N_OUT; ni = ni + 1) begin : gen_out
            wire [N_IN-1:0] out_req = req_mat[ni*N_IN +: N_IN];
            wire [N_IN-1:0] gnt_oh;
            wire            gnt_vld;

            wire out_int_rdy;

            reg [DATA_W-1:0] sel_data_c;
            reg [KEEP_W-1:0] sel_keep_c;
            reg [ID_W-1:0]   sel_id_c;
            reg [DEST_W-1:0] sel_dest_c;
            reg [USER_W-1:0] sel_user_c;
            reg              sel_last_c;
            reg              sel_vld_c;
            integer j;
            always @(*) begin
                sel_data_c = {DATA_W{1'b0}};
                sel_keep_c = {KEEP_W{1'b0}};
                sel_id_c   = {ID_W{1'b0}};
                sel_dest_c = {DEST_W{1'b0}};
                sel_user_c = {USER_W{1'b0}};
                sel_last_c = 1'b0;
                sel_vld_c  = 1'b0;
                for (j = 0; j < N_IN; j = j + 1) begin
                    if (gnt_oh[j]) begin
                        sel_data_c = in_tdata[j*DATA_W +: DATA_W];
                        sel_keep_c = in_tkeep[j*KEEP_W +: KEEP_W];
                        sel_id_c   = in_tid[j*ID_W     +: ID_W];
                        sel_dest_c = in_tdest[j*DEST_W +: DEST_W];
                        sel_user_c = in_tuser[j*USER_W +: USER_W];
                        sel_last_c = in_tlast[j];
                        sel_vld_c  = out_req[j];
                    end
                end
            end

            wire out_int_vld  = gnt_vld & sel_vld_c;
            wire out_int_fire = out_int_vld & out_int_rdy;

            // Track mid-packet lock so stale/orphaned grants between packets release immediately
            reg out_pkt_locked_r;
            always @(posedge aclk) begin
                if (!aresetn) begin
                    out_pkt_locked_r <= 1'b0;
                end else if (LOCK_PACKET != 0) begin
                    if (out_int_fire) begin
                        out_pkt_locked_r <= ~sel_last_c;
                    end
                end
            end

            wire stale_gnt = gnt_vld & (~sel_vld_c) & ((LOCK_PACKET != 0) ? (~out_pkt_locked_r) : 1'b1);
            wire arb_ack   = ((LOCK_PACKET != 0) ? (out_int_fire & sel_last_c) : out_int_fire) | stale_gnt;

            open_rr_arbiter #(.PORTS(N_IN)) u_arb (
                .clk         (aclk),
                .rst         (~aresetn),
                .req_i       (out_req),
                .ack_i       (arb_ack),
                .gnt_o       (gnt_oh),
                .gnt_valid_o (gnt_vld)
            );

            assign rdy_mat[ni*N_IN +: N_IN] = gnt_oh & {N_IN{gnt_vld & out_int_rdy}};

            if (OUT_REG != 0) begin : gen_skid
                wire [PAYLOAD_W-1:0] int_pay = {sel_last_c, sel_user_c, sel_dest_c, sel_id_c, sel_keep_c, sel_data_c};
                wire [PAYLOAD_W-1:0] sk_pay;
                open_skid_buffer #(.DATA_W(PAYLOAD_W)) u_skid (
                    .clk       (aclk),
                    .rst       (~aresetn),
                    .s_valid_i (out_int_vld),
                    .s_ready_o (out_int_rdy),
                    .s_data_i  (int_pay),
                    .m_valid_o (m_axis_tvalid[ni]),
                    .m_ready_i (m_axis_tready[ni]),
                    .m_data_o  (sk_pay)
                );
                assign m_axis_tdata[ni*DATA_W +: DATA_W] = sk_pay[0 +: DATA_W];
                assign m_axis_tkeep[ni*KEEP_W +: KEEP_W] = sk_pay[DATA_W +: KEEP_W];
                assign m_axis_tid[ni*ID_W     +: ID_W]   = sk_pay[DATA_W+KEEP_W +: ID_W];
                assign m_axis_tdest[ni*DEST_W +: DEST_W] = sk_pay[DATA_W+KEEP_W+ID_W +: DEST_W];
                assign m_axis_tuser[ni*USER_W +: USER_W] = sk_pay[DATA_W+KEEP_W+ID_W+DEST_W +: USER_W];
                assign m_axis_tlast[ni]                  = sk_pay[PAYLOAD_W-1];
            end else begin : gen_direct
                assign out_int_rdy                       = m_axis_tready[ni];
                assign m_axis_tvalid[ni]                 = out_int_vld;
                assign m_axis_tdata[ni*DATA_W +: DATA_W] = sel_data_c;
                assign m_axis_tkeep[ni*KEEP_W +: KEEP_W] = sel_keep_c;
                assign m_axis_tid[ni*ID_W     +: ID_W]   = sel_id_c;
                assign m_axis_tdest[ni*DEST_W +: DEST_W] = sel_dest_c;
                assign m_axis_tuser[ni*USER_W +: USER_W] = sel_user_c;
                assign m_axis_tlast[ni]                  = sel_last_c;
            end
        end
    endgenerate

endmodule
`default_nettype wire
