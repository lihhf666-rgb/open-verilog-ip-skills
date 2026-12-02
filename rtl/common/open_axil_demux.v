// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axil_demux
// Category    : Stream, Bus & Protocol Algebra / Peripherals
// Description : Parameterized 1-to-N AXI4-Lite Address Decoder & Interconnect.
//               Maps one AXI4-Lite master to N_SLV peripheral slaves with
//               uniform 2**SLV_ADDR_W byte apertures starting at address 0.
//               - Independent Write (AW/W/B) and Read (AR/R) state machines.
//               - Supports AW and W arriving in any order (AW-first, W-first,
//                 or simultaneous).
//               - Returns clean DECERR (2'b11) on unmapped addresses (>= N_SLV)
//                 without ever hanging the master bus.
// Timing      : Zero combinational loops | Supports N_SLV >= 1
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axil_demux #(
    parameter integer N_SLV      = 4,    // Number of downstream AXI4-Lite slaves (>= 1)
    parameter integer ADDR_W     = 16,   // Master byte address width
    parameter integer SLV_ADDR_W = 12,   // Per-slave aperture bits (2**SLV_ADDR_W bytes each)
    parameter integer DATA_W     = 32
) (
    input  wire                         aclk,
    input  wire                         aresetn,

    // Upstream AXI4-Lite Slave Port (from Master)
    input  wire [ADDR_W-1:0]            s_axil_awaddr,
    input  wire                         s_axil_awvalid,
    output wire                         s_axil_awready,
    input  wire [DATA_W-1:0]            s_axil_wdata,
    input  wire [DATA_W/8-1:0]          s_axil_wstrb,
    input  wire                         s_axil_wvalid,
    output wire                         s_axil_wready,
    output wire [1:0]                   s_axil_bresp,
    output wire                         s_axil_bvalid,
    input  wire                         s_axil_bready,

    input  wire [ADDR_W-1:0]            s_axil_araddr,
    input  wire                         s_axil_arvalid,
    output wire                         s_axil_arready,
    output wire [DATA_W-1:0]            s_axil_rdata,
    output wire [1:0]                   s_axil_rresp,
    output wire                         s_axil_rvalid,
    input  wire                         s_axil_rready,

    // Downstream Flattened N_SLV AXI4-Lite Master Ports (to Slaves)
    output wire [N_SLV*SLV_ADDR_W-1:0]  m_axil_awaddr,
    output wire [N_SLV-1:0]             m_axil_awvalid,
    input  wire [N_SLV-1:0]             m_axil_awready,
    output wire [N_SLV*DATA_W-1:0]      m_axil_wdata,
    output wire [N_SLV*(DATA_W/8)-1:0]  m_axil_wstrb,
    output wire [N_SLV-1:0]             m_axil_wvalid,
    input  wire [N_SLV-1:0]             m_axil_wready,
    input  wire [N_SLV*2-1:0]           m_axil_bresp,
    input  wire [N_SLV-1:0]             m_axil_bvalid,
    output wire [N_SLV-1:0]             m_axil_bready,

    output wire [N_SLV*SLV_ADDR_W-1:0]  m_axil_araddr,
    output wire [N_SLV-1:0]             m_axil_arvalid,
    input  wire [N_SLV-1:0]             m_axil_arready,
    input  wire [N_SLV*DATA_W-1:0]      m_axil_rdata,
    input  wire [N_SLV*2-1:0]           m_axil_rresp,
    input  wire [N_SLV-1:0]             m_axil_rvalid,
    output wire [N_SLV-1:0]             m_axil_rready
);

    localparam integer STRB_W = DATA_W / 8;
    localparam integer HI_W   = (ADDR_W > SLV_ADDR_W) ? (ADDR_W - SLV_ADDR_W) : 1;

    // -------------------------------------------------------------------------
    // 1. Write Transaction Router (AW/W independent accept -> Forward -> B)
    // -------------------------------------------------------------------------
    localparam [1:0] WS_CAP  = 2'd0;
    localparam [1:0] WS_FWD  = 2'd1;
    localparam [1:0] WS_WAIT = 2'd2;
    localparam [1:0] WS_ERR  = 2'd3;

    reg [1:0]            w_state_r;
    reg                  aw_got_r;
    reg                  w_got_r;
    reg [ADDR_W-1:0]     aw_addr_r;
    reg [DATA_W-1:0]     w_data_r;
    reg [STRB_W-1:0]     w_strb_r;
    reg [N_SLV-1:0]      w_sel_oh_r;
    reg                  w_aw_sent_r;
    reg                  w_w_sent_r;
    reg [1:0]            w_bresp_r;

    assign s_axil_awready = (w_state_r == WS_CAP) & (~aw_got_r);
    assign s_axil_wready  = (w_state_r == WS_CAP) & (~w_got_r);

    wire s_aw_fire = s_axil_awvalid & s_axil_awready;
    wire s_w_fire  = s_axil_wvalid  & s_axil_wready;

    wire [HI_W-1:0] w_hi_idx;
    wire [HI_W-1:0] r_hi_idx;
    generate
        if (ADDR_W > SLV_ADDR_W) begin : gen_hi_idx
            assign w_hi_idx = s_aw_fire ? s_axil_awaddr[ADDR_W-1 : SLV_ADDR_W] : aw_addr_r[ADDR_W-1 : SLV_ADDR_W];
            assign r_hi_idx = s_axil_araddr[ADDR_W-1 : SLV_ADDR_W];
        end else begin : gen_no_hi
            assign w_hi_idx = {HI_W{1'b0}};
            assign r_hi_idx = {HI_W{1'b0}};
        end
    endgenerate

    reg [N_SLV-1:0] w_dec_oh_c;
    reg             w_dec_ok_c;
    integer wi;
    always @(*) begin
        w_dec_oh_c = {N_SLV{1'b0}};
        w_dec_ok_c = 1'b0;
        for (wi = 0; wi < N_SLV; wi = wi + 1) begin
            if (w_hi_idx == wi[HI_W-1:0]) begin
                w_dec_oh_c[wi] = 1'b1;
                w_dec_ok_c     = 1'b1;
            end
        end
    end

    wire w_m_aw_done = w_aw_sent_r | (|(m_axil_awvalid & m_axil_awready));
    wire w_m_w_done  = w_w_sent_r  | (|(m_axil_wvalid  & m_axil_wready));

    reg       w_slv_bvalid_c;
    reg [1:0] w_slv_bresp_c;
    integer bi;
    always @(*) begin
        w_slv_bvalid_c = 1'b0;
        w_slv_bresp_c  = 2'b00;
        for (bi = 0; bi < N_SLV; bi = bi + 1) begin
            if (w_sel_oh_r[bi]) begin
                w_slv_bvalid_c = m_axil_bvalid[bi];
                w_slv_bresp_c  = m_axil_bresp[bi*2 +: 2];
            end
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            w_state_r   <= WS_CAP;
            aw_got_r    <= 1'b0;
            w_got_r     <= 1'b0;
            w_sel_oh_r  <= {N_SLV{1'b0}};
            w_aw_sent_r <= 1'b0;
            w_w_sent_r  <= 1'b0;
        end else begin
            case (w_state_r)
                WS_CAP: begin
                    if (s_aw_fire) begin
                        aw_addr_r <= s_axil_awaddr;
                    end
                    if (s_w_fire) begin
                        w_data_r <= s_axil_wdata;
                        w_strb_r <= s_axil_wstrb;
                    end
                    if ((aw_got_r || s_aw_fire) && (w_got_r || s_w_fire)) begin
                        aw_got_r    <= 1'b0;
                        w_got_r     <= 1'b0;
                        w_sel_oh_r  <= w_dec_oh_c;
                        w_aw_sent_r <= 1'b0;
                        w_w_sent_r  <= 1'b0;
                        if (w_dec_ok_c) begin
                            w_state_r <= WS_FWD;
                        end else begin
                            w_bresp_r <= 2'b11; // DECERR
                            w_state_r <= WS_ERR;
                        end
                    end else begin
                        if (s_aw_fire) aw_got_r <= 1'b1;
                        if (s_w_fire)  w_got_r  <= 1'b1;
                    end
                end
                WS_FWD: begin
                    if (|(m_axil_awvalid & m_axil_awready)) w_aw_sent_r <= 1'b1;
                    if (|(m_axil_wvalid  & m_axil_wready))  w_w_sent_r  <= 1'b1;
                    if (w_m_aw_done && w_m_w_done) begin
                        w_state_r <= WS_WAIT;
                    end
                end
                WS_WAIT: begin
                    if (w_slv_bvalid_c && s_axil_bready) begin
                        w_state_r <= WS_CAP;
                    end
                end
                WS_ERR: begin
                    if (s_axil_bready) begin
                        w_state_r <= WS_CAP;
                    end
                end
                default: begin
                    w_state_r <= WS_CAP;
                end
            endcase
        end
    end

    assign s_axil_bvalid = ((w_state_r == WS_WAIT) & w_slv_bvalid_c) | (w_state_r == WS_ERR);
    assign s_axil_bresp  = (w_state_r == WS_ERR) ? w_bresp_r : w_slv_bresp_c;

    // -------------------------------------------------------------------------
    // 2. Read Transaction Router (AR -> Forward -> R / DECERR)
    // -------------------------------------------------------------------------
    localparam [1:0] RS_IDLE = 2'd0;
    localparam [1:0] RS_FWD  = 2'd1;
    localparam [1:0] RS_WAIT = 2'd2;
    localparam [1:0] RS_ERR  = 2'd3;

    reg [1:0]        r_state_r;
    reg [ADDR_W-1:0] ar_addr_r;
    reg [N_SLV-1:0]  r_sel_oh_r;

    assign s_axil_arready = (r_state_r == RS_IDLE);
    wire s_ar_fire        = s_axil_arvalid & s_axil_arready;

    reg [N_SLV-1:0] r_dec_oh_c;
    reg             r_dec_ok_c;
    integer ri;
    always @(*) begin
        r_dec_oh_c = {N_SLV{1'b0}};
        r_dec_ok_c = 1'b0;
        for (ri = 0; ri < N_SLV; ri = ri + 1) begin
            if (r_hi_idx == ri[HI_W-1:0]) begin
                r_dec_oh_c[ri] = 1'b1;
                r_dec_ok_c     = 1'b1;
            end
        end
    end

    reg              r_slv_rvalid_c;
    reg [DATA_W-1:0] r_slv_rdata_c;
    reg [1:0]        r_slv_rresp_c;
    integer rj;
    always @(*) begin
        r_slv_rvalid_c = 1'b0;
        r_slv_rdata_c  = {DATA_W{1'b0}};
        r_slv_rresp_c  = 2'b00;
        for (rj = 0; rj < N_SLV; rj = rj + 1) begin
            if (r_sel_oh_r[rj]) begin
                r_slv_rvalid_c = m_axil_rvalid[rj];
                r_slv_rdata_c  = m_axil_rdata[rj*DATA_W +: DATA_W];
                r_slv_rresp_c  = m_axil_rresp[rj*2 +: 2];
            end
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            r_state_r  <= RS_IDLE;
            r_sel_oh_r <= {N_SLV{1'b0}};
        end else begin
            case (r_state_r)
                RS_IDLE: begin
                    if (s_ar_fire) begin
                        ar_addr_r  <= s_axil_araddr;
                        r_sel_oh_r <= r_dec_oh_c;
                        r_state_r  <= r_dec_ok_c ? RS_FWD : RS_ERR;
                    end
                end
                RS_FWD: begin
                    if (|(m_axil_arvalid & m_axil_arready)) begin
                        r_state_r <= RS_WAIT;
                    end
                end
                RS_WAIT: begin
                    if (r_slv_rvalid_c && s_axil_rready) begin
                        r_state_r <= RS_IDLE;
                    end
                end
                RS_ERR: begin
                    if (s_axil_rready) begin
                        r_state_r <= RS_IDLE;
                    end
                end
                default: begin
                    r_state_r <= RS_IDLE;
                end
            endcase
        end
    end

    assign s_axil_rvalid = ((r_state_r == RS_WAIT) & r_slv_rvalid_c) | (r_state_r == RS_ERR);
    assign s_axil_rdata  = (r_state_r == RS_ERR) ? {DATA_W{1'b0}} : r_slv_rdata_c;
    assign s_axil_rresp  = (r_state_r == RS_ERR) ? 2'b11 : r_slv_rresp_c;

    // -------------------------------------------------------------------------
    // 3. Downstream Slave Port Fanout
    // -------------------------------------------------------------------------
    genvar si;
    generate
        for (si = 0; si < N_SLV; si = si + 1) begin : gen_slv
            assign m_axil_awaddr[si*SLV_ADDR_W +: SLV_ADDR_W] = aw_addr_r[SLV_ADDR_W-1:0];
            assign m_axil_awvalid[si]                         = (w_state_r == WS_FWD) & w_sel_oh_r[si] & (~w_aw_sent_r);
            assign m_axil_wdata[si*DATA_W +: DATA_W]          = w_data_r;
            assign m_axil_wstrb[si*STRB_W +: STRB_W]          = w_strb_r;
            assign m_axil_wvalid[si]                          = (w_state_r == WS_FWD) & w_sel_oh_r[si] & (~w_w_sent_r);
            assign m_axil_bready[si]                          = (w_state_r == WS_WAIT) & w_sel_oh_r[si] & s_axil_bready;

            assign m_axil_araddr[si*SLV_ADDR_W +: SLV_ADDR_W] = ar_addr_r[SLV_ADDR_W-1:0];
            assign m_axil_arvalid[si]                         = (r_state_r == RS_FWD) & r_sel_oh_r[si];
            assign m_axil_rready[si]                          = (r_state_r == RS_WAIT) & r_sel_oh_r[si] & s_axil_rready;
        end
    endgenerate

    generate
        if (ADDR_W > SLV_ADDR_W) begin : gen_unused_hi
            /* verilator lint_off UNUSED */
            wire unused_hi_r = (|aw_addr_r[ADDR_W-1:SLV_ADDR_W]) ^ (|ar_addr_r[ADDR_W-1:SLV_ADDR_W]);
            /* verilator lint_on UNUSED */
        end
    endgenerate

endmodule
`default_nettype wire
