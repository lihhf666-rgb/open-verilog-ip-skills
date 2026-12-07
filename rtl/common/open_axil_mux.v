// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axil_mux
// Category    : Stream, Bus & Protocol Algebra
// Description : Parameterized N-to-1 AXI4-Lite Multi-Master Arbiter / Mux
//               (counterpart to open_axil_demux). Independent Write (AW+W->B)
//               and Read (AR->R) Round-Robin arbitration composing
//               open_rr_arbiter. Supports arbitrary AW/W arrival order without
//               deadlock and routes responses exclusively to the active master.
// Timing      : Single-outstanding per channel | Registered grant | Zero comb loops
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axil_mux #(
    parameter integer N_MASTERS = 2,
    parameter integer ADDR_W    = 16,
    parameter integer DATA_W    = 32
) (
    input  wire                            aclk,
    input  wire                            aresetn,

    // Flattened N_MASTERS Slave AXI4-Lite Ports
    input  wire [N_MASTERS*ADDR_W-1:0]     s_axil_awaddr,
    input  wire [N_MASTERS*3-1:0]          s_axil_awprot,
    input  wire [N_MASTERS-1:0]            s_axil_awvalid,
    output wire [N_MASTERS-1:0]            s_axil_awready,

    input  wire [N_MASTERS*DATA_W-1:0]     s_axil_wdata,
    input  wire [N_MASTERS*(DATA_W/8)-1:0] s_axil_wstrb,
    input  wire [N_MASTERS-1:0]            s_axil_wvalid,
    output wire [N_MASTERS-1:0]            s_axil_wready,

    output wire [N_MASTERS*2-1:0]          s_axil_bresp,
    output wire [N_MASTERS-1:0]            s_axil_bvalid,
    input  wire [N_MASTERS-1:0]            s_axil_bready,

    input  wire [N_MASTERS*ADDR_W-1:0]     s_axil_araddr,
    input  wire [N_MASTERS*3-1:0]          s_axil_arprot,
    input  wire [N_MASTERS-1:0]            s_axil_arvalid,
    output wire [N_MASTERS-1:0]            s_axil_arready,

    output wire [N_MASTERS*DATA_W-1:0]     s_axil_rdata,
    output wire [N_MASTERS*2-1:0]          s_axil_rresp,
    output wire [N_MASTERS-1:0]            s_axil_rvalid,
    input  wire [N_MASTERS-1:0]            s_axil_rready,

    // Single Downstream Master AXI4-Lite Port
    output wire [ADDR_W-1:0]               m_axil_awaddr,
    output wire [2:0]                      m_axil_awprot,
    output wire                            m_axil_awvalid,
    input  wire                            m_axil_awready,

    output wire [DATA_W-1:0]               m_axil_wdata,
    output wire [DATA_W/8-1:0]             m_axil_wstrb,
    output wire                            m_axil_wvalid,
    input  wire                            m_axil_wready,

    input  wire [1:0]                      m_axil_bresp,
    input  wire                            m_axil_bvalid,
    output wire                            m_axil_bready,

    output wire [ADDR_W-1:0]               m_axil_araddr,
    output wire [2:0]                      m_axil_arprot,
    output wire                            m_axil_arvalid,
    input  wire                            m_axil_arready,

    input  wire [DATA_W-1:0]               m_axil_rdata,
    input  wire [1:0]                      m_axil_rresp,
    input  wire                            m_axil_rvalid,
    output wire                            m_axil_rready
);

    localparam integer STRB_W = DATA_W / 8;
    wire rst_hi = ~aresetn;

    // -------------------------------------------------------------------------
    // Write Path (Independent Round-Robin Arbitration over AW | W requests)
    // -------------------------------------------------------------------------
    reg                  wr_active_r;
    reg [N_MASTERS-1:0]  wr_grant_r;
    reg                  wr_aw_done_r;
    reg                  wr_w_done_r;

    wire [N_MASTERS-1:0] wr_req_w = s_axil_awvalid | s_axil_wvalid;
    wire [N_MASTERS-1:0] wr_arb_gnt_w;
    wire                 wr_arb_vld_w;

    open_rr_arbiter #(.PORTS(N_MASTERS)) u_wr_arb (
        .clk         (aclk),
        .rst         (rst_hi),
        .req_i       (wr_req_w),
        .ack_i       ((~wr_active_r) & wr_arb_vld_w),
        .gnt_o       (wr_arb_gnt_w),
        .gnt_valid_o (wr_arb_vld_w)
    );

    reg [ADDR_W-1:0] sel_awaddr_c;
    reg [2:0]        sel_awprot_c;
    reg              sel_awvalid_c;
    reg [DATA_W-1:0] sel_wdata_c;
    reg [STRB_W-1:0] sel_wstrb_c;
    reg              sel_wvalid_c;
    reg              sel_bready_c;

    integer wi;
    always @(*) begin
        sel_awaddr_c  = {ADDR_W{1'b0}};
        sel_awprot_c  = 3'd0;
        sel_awvalid_c = 1'b0;
        sel_wdata_c   = {DATA_W{1'b0}};
        sel_wstrb_c   = {STRB_W{1'b0}};
        sel_wvalid_c  = 1'b0;
        sel_bready_c  = 1'b0;
        for (wi = 0; wi < N_MASTERS; wi = wi + 1) begin
            if (wr_grant_r[wi]) begin
                sel_awaddr_c  = s_axil_awaddr[wi*ADDR_W +: ADDR_W];
                sel_awprot_c  = s_axil_awprot[wi*3 +: 3];
                sel_awvalid_c = s_axil_awvalid[wi];
                sel_wdata_c   = s_axil_wdata[wi*DATA_W +: DATA_W];
                sel_wstrb_c   = s_axil_wstrb[wi*STRB_W +: STRB_W];
                sel_wvalid_c  = s_axil_wvalid[wi];
                sel_bready_c  = s_axil_bready[wi];
            end
        end
    end

    assign m_axil_awaddr  = sel_awaddr_c;
    assign m_axil_awprot  = sel_awprot_c;
    assign m_axil_awvalid = wr_active_r & (~wr_aw_done_r) & sel_awvalid_c;

    assign m_axil_wdata   = sel_wdata_c;
    assign m_axil_wstrb   = sel_wstrb_c;
    assign m_axil_wvalid  = wr_active_r & (~wr_w_done_r) & sel_wvalid_c;

    assign m_axil_bready  = wr_active_r & sel_bready_c;

    wire wr_aw_fire_w = m_axil_awvalid & m_axil_awready;
    wire wr_w_fire_w  = m_axil_wvalid  & m_axil_wready;
    wire wr_b_fire_w  = m_axil_bvalid  & m_axil_bready;

    genvar gw;
    generate
        for (gw = 0; gw < N_MASTERS; gw = gw + 1) begin : gen_wr_out
            assign s_axil_awready[gw]       = wr_active_r & (~wr_aw_done_r) & wr_grant_r[gw] & m_axil_awready;
            assign s_axil_wready[gw]        = wr_active_r & (~wr_w_done_r)  & wr_grant_r[gw] & m_axil_wready;
            assign s_axil_bvalid[gw]        = wr_active_r & wr_grant_r[gw]  & m_axil_bvalid;
            assign s_axil_bresp[gw*2 +: 2]  = m_axil_bresp;
        end
    endgenerate

    always @(posedge aclk) begin
        if (rst_hi) begin
            wr_active_r  <= 1'b0;
            wr_grant_r   <= {N_MASTERS{1'b0}};
            wr_aw_done_r <= 1'b0;
            wr_w_done_r  <= 1'b0;
        end else if (!wr_active_r) begin
            if (wr_arb_vld_w) begin
                wr_active_r  <= 1'b1;
                wr_grant_r   <= wr_arb_gnt_w;
                wr_aw_done_r <= 1'b0;
                wr_w_done_r  <= 1'b0;
            end
        end else begin
            if (wr_aw_fire_w) begin
                wr_aw_done_r <= 1'b1;
            end
            if (wr_w_fire_w) begin
                wr_w_done_r <= 1'b1;
            end
            if (wr_b_fire_w) begin
                wr_active_r  <= 1'b0;
                wr_aw_done_r <= 1'b0;
                wr_w_done_r  <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Read Path (Independent Round-Robin Arbitration over AR requests)
    // -------------------------------------------------------------------------
    reg                  rd_active_r;
    reg [N_MASTERS-1:0]  rd_grant_r;
    reg                  rd_ar_done_r;

    wire [N_MASTERS-1:0] rd_arb_gnt_w;
    wire                 rd_arb_vld_w;

    open_rr_arbiter #(.PORTS(N_MASTERS)) u_rd_arb (
        .clk         (aclk),
        .rst         (rst_hi),
        .req_i       (s_axil_arvalid),
        .ack_i       ((~rd_active_r) & rd_arb_vld_w),
        .gnt_o       (rd_arb_gnt_w),
        .gnt_valid_o (rd_arb_vld_w)
    );

    reg [ADDR_W-1:0] sel_araddr_c;
    reg [2:0]        sel_arprot_c;
    reg              sel_arvalid_c;
    reg              sel_rready_c;

    integer ri;
    always @(*) begin
        sel_araddr_c  = {ADDR_W{1'b0}};
        sel_arprot_c  = 3'd0;
        sel_arvalid_c = 1'b0;
        sel_rready_c  = 1'b0;
        for (ri = 0; ri < N_MASTERS; ri = ri + 1) begin
            if (rd_grant_r[ri]) begin
                sel_araddr_c  = s_axil_araddr[ri*ADDR_W +: ADDR_W];
                sel_arprot_c  = s_axil_arprot[ri*3 +: 3];
                sel_arvalid_c = s_axil_arvalid[ri];
                sel_rready_c  = s_axil_rready[ri];
            end
        end
    end

    assign m_axil_araddr  = sel_araddr_c;
    assign m_axil_arprot  = sel_arprot_c;
    assign m_axil_arvalid = rd_active_r & (~rd_ar_done_r) & sel_arvalid_c;
    assign m_axil_rready  = rd_active_r & sel_rready_c;

    wire rd_ar_fire_w = m_axil_arvalid & m_axil_arready;
    wire rd_r_fire_w  = m_axil_rvalid  & m_axil_rready;

    genvar gr;
    generate
        for (gr = 0; gr < N_MASTERS; gr = gr + 1) begin : gen_rd_out
            assign s_axil_arready[gr]            = rd_active_r & (~rd_ar_done_r) & rd_grant_r[gr] & m_axil_arready;
            assign s_axil_rvalid[gr]             = rd_active_r & rd_grant_r[gr]  & m_axil_rvalid;
            assign s_axil_rdata[gr*DATA_W +: DATA_W] = m_axil_rdata;
            assign s_axil_rresp[gr*2 +: 2]       = m_axil_rresp;
        end
    endgenerate

    always @(posedge aclk) begin
        if (rst_hi) begin
            rd_active_r  <= 1'b0;
            rd_grant_r   <= {N_MASTERS{1'b0}};
            rd_ar_done_r <= 1'b0;
        end else if (!rd_active_r) begin
            if (rd_arb_vld_w) begin
                rd_active_r  <= 1'b1;
                rd_grant_r   <= rd_arb_gnt_w;
                rd_ar_done_r <= 1'b0;
            end
        end else begin
            if (rd_ar_fire_w) begin
                rd_ar_done_r <= 1'b1;
            end
            if (rd_r_fire_w) begin
                rd_active_r  <= 1'b0;
                rd_ar_done_r <= 1'b0;
            end
        end
    end

endmodule
`default_nettype wire
