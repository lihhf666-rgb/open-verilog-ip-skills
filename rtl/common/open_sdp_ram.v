// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_sdp_ram
// Category    : Memory & Buffering
// Description : Parameterized Dual-Clock Simple Dual-Port Synchronous RAM
//               with configurable RAM_STYLE and optional output register.
// Timing      : USE_OUT_REG==0 -> 1-cycle read | USE_OUT_REG==1 -> 2-cycle read
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_sdp_ram #(
    parameter integer DATA_W      = 32,
    parameter integer ADDR_W      = 9,
    parameter integer USE_OUT_REG = 0,
    parameter         RAM_STYLE   = "block"  // "block", "distributed", or "auto"
) (
    input  wire              wr_clk,
    input  wire              wr_en_i,
    input  wire [ADDR_W-1:0] wr_addr_i,
    input  wire [DATA_W-1:0] wr_data_i,

    input  wire              rd_clk,
    input  wire              rd_en_i,
    input  wire [ADDR_W-1:0] rd_addr_i,
    output wire [DATA_W-1:0] rd_data_o
);

    localparam integer DEPTH = (1 << ADDR_W);

    (* ram_style = RAM_STYLE *)
    reg [DATA_W-1:0] mem [0:DEPTH-1];
    reg [DATA_W-1:0] ram_dout_r;

    always @(posedge wr_clk) begin
        if (wr_en_i) begin
            mem[wr_addr_i] <= wr_data_i;
        end
    end

    always @(posedge rd_clk) begin
        if (rd_en_i) begin
            ram_dout_r <= mem[rd_addr_i];
        end
    end

    generate
        if (USE_OUT_REG != 0) begin : gen_out_reg
            reg [DATA_W-1:0] out_reg_r;
            always @(posedge rd_clk) begin
                if (rd_en_i) begin
                    out_reg_r <= ram_dout_r;
                end
            end
            assign rd_data_o = out_reg_r;
        end else begin : gen_no_out_reg
            assign rd_data_o = ram_dout_r;
        end
    endgenerate

endmodule
`default_nettype wire
