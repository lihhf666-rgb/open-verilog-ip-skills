// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axil_csr
// Category    : Stream, Bus & Protocol Algebra
// Description : Reusable AXI4-Lite Slave to Simple Synchronous Register Bridge.
//               Handles arbitrary AW/W arrival ordering (AW-first, W-first, or
//               simultaneous) with registered B/R responses and zero comb loops.
// Timing      : Write pulse on AW+W arrival | Read samples comb reg_rd_data_i on AR fire
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axil_csr #(
    parameter integer ADDR_W = 12,
    parameter integer DATA_W = 32
) (
    input  wire                  aclk,
    input  wire                  aresetn,

    // AXI4-Lite Slave Interface
    input  wire                  s_axil_awvalid,
    output wire                  s_axil_awready,
    input  wire [ADDR_W-1:0]     s_axil_awaddr,
    input  wire                  s_axil_wvalid,
    output wire                  s_axil_wready,
    input  wire [DATA_W-1:0]     s_axil_wdata,
    input  wire [DATA_W/8-1:0]   s_axil_wstrb,
    output wire                  s_axil_bvalid,
    input  wire                  s_axil_bready,
    output wire [1:0]            s_axil_bresp,

    input  wire                  s_axil_arvalid,
    output wire                  s_axil_arready,
    input  wire [ADDR_W-1:0]     s_axil_araddr,
    output wire                  s_axil_rvalid,
    input  wire                  s_axil_rready,
    output wire [DATA_W-1:0]     s_axil_rdata,
    output wire [1:0]            s_axil_rresp,

    // Simple Synchronous Register User Interface (1-cycle read latency or comb rdata)
    output wire                  reg_wr_en_o,
    output wire [ADDR_W-1:0]     reg_wr_addr_o,
    output wire [DATA_W-1:0]     reg_wr_data_o,
    output wire [DATA_W/8-1:0]   reg_wr_strb_o,
    output wire                  reg_rd_en_o,
    output wire [ADDR_W-1:0]     reg_rd_addr_o,
    input  wire [DATA_W-1:0]     reg_rd_data_i
);

    localparam integer STRB_W = DATA_W / 8;

    // Write channel decoupling
    reg              aw_hold_r;
    reg [ADDR_W-1:0] aw_addr_r;
    reg              w_hold_r;
    reg [DATA_W-1:0] w_data_r;
    reg [STRB_W-1:0] w_strb_r;
    reg              b_valid_r;

    assign s_axil_awready = (~aw_hold_r) & (~b_valid_r);
    assign s_axil_wready  = (~w_hold_r)  & (~b_valid_r);
    assign s_axil_bvalid  = b_valid_r;
    assign s_axil_bresp   = 2'b00;

    wire aw_fire = s_axil_awvalid & s_axil_awready;
    wire w_fire  = s_axil_wvalid  & s_axil_wready;

    assign reg_wr_en_o   = (aw_hold_r | aw_fire) & (w_hold_r | w_fire) & (~b_valid_r);
    assign reg_wr_addr_o = aw_hold_r ? aw_addr_r : s_axil_awaddr;
    assign reg_wr_data_o = w_hold_r  ? w_data_r  : s_axil_wdata;
    assign reg_wr_strb_o = w_hold_r  ? w_strb_r  : s_axil_wstrb;

    always @(posedge aclk) begin
        if (!aresetn) begin
            aw_hold_r <= 1'b0;
            w_hold_r  <= 1'b0;
            b_valid_r <= 1'b0;
        end else begin
            if (b_valid_r && s_axil_bready) begin
                b_valid_r <= 1'b0;
            end
            if (reg_wr_en_o) begin
                aw_hold_r <= 1'b0;
                w_hold_r  <= 1'b0;
                b_valid_r <= 1'b1;
            end else begin
                if (aw_fire) aw_hold_r <= 1'b1;
                if (w_fire)  w_hold_r  <= 1'b1;
            end
        end
    end

    always @(posedge aclk) begin
        if (aw_fire) aw_addr_r <= s_axil_awaddr;
        if (w_fire) begin
            w_data_r <= s_axil_wdata;
            w_strb_r <= s_axil_wstrb;
        end
    end

    // Read channel
    reg              r_valid_r;
    reg [DATA_W-1:0] r_data_r;

    assign s_axil_arready = ~r_valid_r;
    assign s_axil_rvalid  = r_valid_r;
    assign s_axil_rdata   = r_data_r;
    assign s_axil_rresp   = 2'b00;

    wire ar_fire = s_axil_arvalid & s_axil_arready;
    assign reg_rd_en_o   = ar_fire;
    assign reg_rd_addr_o = s_axil_araddr;

    always @(posedge aclk) begin
        if (!aresetn) begin
            r_valid_r <= 1'b0;
            r_data_r  <= {DATA_W{1'b0}};
        end else begin
            if (ar_fire) begin
                r_valid_r <= 1'b1;
                r_data_r  <= reg_rd_data_i;
            end else if (r_valid_r && s_axil_rready) begin
                r_valid_r <= 1'b0;
            end
        end
    end

endmodule
`default_nettype wire
