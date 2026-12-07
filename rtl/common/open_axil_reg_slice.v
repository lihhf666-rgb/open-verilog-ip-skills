// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axil_reg_slice
// Category    : Stream, Bus & Protocol Algebra
// Description : 5-Channel AXI4-Lite Register Slice (Timing Isolator).
//               Composes 5 open_skid_buffer instances (AW, W, B, AR, R) with
//               per-channel bypass parameters. Cuts both forward (valid/payload)
//               and backward (ready) timing paths with II=1 throughput.
// Timing      : 1-cycle registered per enabled channel | 0 comb paths | II=1
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axil_reg_slice #(
    parameter integer ADDR_W = 16,
    parameter integer DATA_W = 32,
    parameter integer REG_AW = 1,
    parameter integer REG_W  = 1,
    parameter integer REG_B  = 1,
    parameter integer REG_AR = 1,
    parameter integer REG_R  = 1
) (
    input  wire                  aclk,
    input  wire                  aresetn,

    // Slave AXI4-Lite interface
    input  wire [ADDR_W-1:0]     s_axil_awaddr,
    input  wire [2:0]            s_axil_awprot,
    input  wire                  s_axil_awvalid,
    output wire                  s_axil_awready,

    input  wire [DATA_W-1:0]     s_axil_wdata,
    input  wire [DATA_W/8-1:0]   s_axil_wstrb,
    input  wire                  s_axil_wvalid,
    output wire                  s_axil_wready,

    output wire [1:0]            s_axil_bresp,
    output wire                  s_axil_bvalid,
    input  wire                  s_axil_bready,

    input  wire [ADDR_W-1:0]     s_axil_araddr,
    input  wire [2:0]            s_axil_arprot,
    input  wire                  s_axil_arvalid,
    output wire                  s_axil_arready,

    output wire [DATA_W-1:0]     s_axil_rdata,
    output wire [1:0]            s_axil_rresp,
    output wire                  s_axil_rvalid,
    input  wire                  s_axil_rready,

    // Master AXI4-Lite interface
    output wire [ADDR_W-1:0]     m_axil_awaddr,
    output wire [2:0]            m_axil_awprot,
    output wire                  m_axil_awvalid,
    input  wire                  m_axil_awready,

    output wire [DATA_W-1:0]     m_axil_wdata,
    output wire [DATA_W/8-1:0]   m_axil_wstrb,
    output wire                  m_axil_wvalid,
    input  wire                  m_axil_wready,

    input  wire [1:0]            m_axil_bresp,
    input  wire                  m_axil_bvalid,
    output wire                  m_axil_bready,

    output wire [ADDR_W-1:0]     m_axil_araddr,
    output wire [2:0]            m_axil_arprot,
    output wire                  m_axil_arvalid,
    input  wire                  m_axil_arready,

    input  wire [DATA_W-1:0]     m_axil_rdata,
    input  wire [1:0]            m_axil_rresp,
    input  wire                  m_axil_rvalid,
    output wire                  m_axil_rready
);

    localparam integer STRB_W = DATA_W / 8;
    wire rst_hi = ~aresetn;

    generate
        // AW Channel
        if (REG_AW != 0) begin : gen_reg_aw
            open_skid_buffer #(.DATA_W(ADDR_W + 3)) u_aw (
                .clk       (aclk),
                .rst       (rst_hi),
                .s_valid_i (s_axil_awvalid),
                .s_ready_o (s_axil_awready),
                .s_data_i  ({s_axil_awprot, s_axil_awaddr}),
                .m_valid_o (m_axil_awvalid),
                .m_ready_i (m_axil_awready),
                .m_data_o  ({m_axil_awprot, m_axil_awaddr})
            );
        end else begin : gen_byp_aw
            assign m_axil_awvalid = s_axil_awvalid;
            assign s_axil_awready = m_axil_awready;
            assign m_axil_awaddr  = s_axil_awaddr;
            assign m_axil_awprot  = s_axil_awprot;
        end

        // W Channel
        if (REG_W != 0) begin : gen_reg_w
            open_skid_buffer #(.DATA_W(DATA_W + STRB_W)) u_w (
                .clk       (aclk),
                .rst       (rst_hi),
                .s_valid_i (s_axil_wvalid),
                .s_ready_o (s_axil_wready),
                .s_data_i  ({s_axil_wstrb, s_axil_wdata}),
                .m_valid_o (m_axil_wvalid),
                .m_ready_i (m_axil_wready),
                .m_data_o  ({m_axil_wstrb, m_axil_wdata})
            );
        end else begin : gen_byp_w
            assign m_axil_wvalid = s_axil_wvalid;
            assign s_axil_wready = m_axil_wready;
            assign m_axil_wdata  = s_axil_wdata;
            assign m_axil_wstrb  = s_axil_wstrb;
        end

        // B Channel
        if (REG_B != 0) begin : gen_reg_b
            open_skid_buffer #(.DATA_W(2)) u_b (
                .clk       (aclk),
                .rst       (rst_hi),
                .s_valid_i (m_axil_bvalid),
                .s_ready_o (m_axil_bready),
                .s_data_i  (m_axil_bresp),
                .m_valid_o (s_axil_bvalid),
                .m_ready_i (s_axil_bready),
                .m_data_o  (s_axil_bresp)
            );
        end else begin : gen_byp_b
            assign s_axil_bvalid = m_axil_bvalid;
            assign m_axil_bready = s_axil_bready;
            assign s_axil_bresp  = m_axil_bresp;
        end

        // AR Channel
        if (REG_AR != 0) begin : gen_reg_ar
            open_skid_buffer #(.DATA_W(ADDR_W + 3)) u_ar (
                .clk       (aclk),
                .rst       (rst_hi),
                .s_valid_i (s_axil_arvalid),
                .s_ready_o (s_axil_arready),
                .s_data_i  ({s_axil_arprot, s_axil_araddr}),
                .m_valid_o (m_axil_arvalid),
                .m_ready_i (m_axil_arready),
                .m_data_o  ({m_axil_arprot, m_axil_araddr})
            );
        end else begin : gen_byp_ar
            assign m_axil_arvalid = s_axil_arvalid;
            assign s_axil_arready = m_axil_arready;
            assign m_axil_araddr  = s_axil_araddr;
            assign m_axil_arprot  = s_axil_arprot;
        end

        // R Channel
        if (REG_R != 0) begin : gen_reg_r
            open_skid_buffer #(.DATA_W(DATA_W + 2)) u_r (
                .clk       (aclk),
                .rst       (rst_hi),
                .s_valid_i (m_axil_rvalid),
                .s_ready_o (m_axil_rready),
                .s_data_i  ({m_axil_rresp, m_axil_rdata}),
                .m_valid_o (s_axil_rvalid),
                .m_ready_i (s_axil_rready),
                .m_data_o  ({s_axil_rresp, s_axil_rdata})
            );
        end else begin : gen_byp_r
            assign s_axil_rvalid = m_axil_rvalid;
            assign m_axil_rready = s_axil_rready;
            assign s_axil_rdata  = m_axil_rdata;
            assign s_axil_rresp  = m_axil_rresp;
        end
    endgenerate

endmodule
`default_nettype wire
