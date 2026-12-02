// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_tdp_ram
// Category    : Memory & Buffering
// Description : Parameterized True Dual-Port Synchronous RAM with per-column
//               byte-write enables, configurable RAM_STYLE, and optional output
//               pipeline registers (BRAM inferable / ASIC SRAM wrapper ready).
// Timing      : OUT_REG==0 -> 1-cycle read | OUT_REG==1 -> 2-cycle read
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_tdp_ram #(
    parameter integer NUM_COL   = 4,        // Number of byte lanes (default 4 -> 32-bit)
    parameter integer COL_W     = 8,        // Bits per lane
    parameter integer ADDR_W    = 9,        // Depth = 2**ADDR_W
    parameter integer OUT_REG   = 0,        // 0 = 1-cycle read, 1 = 2-cycle registered output
    parameter         RAM_STYLE = "block"   // "block", "distributed", or "auto"
) (
    input  wire                        clka,
    input  wire                        ena_i,
    input  wire [NUM_COL-1:0]          wea_i,
    input  wire [ADDR_W-1:0]           addra_i,
    input  wire [NUM_COL*COL_W-1:0]    dina_i,
    output wire [NUM_COL*COL_W-1:0]    douta_o,

    input  wire                        clkb,
    input  wire                        enb_i,
    input  wire [NUM_COL-1:0]          web_i,
    input  wire [ADDR_W-1:0]           addrb_i,
    input  wire [NUM_COL*COL_W-1:0]    dinb_i,
    output wire [NUM_COL*COL_W-1:0]    doutb_o
);

    localparam integer DATA_W = NUM_COL * COL_W;
    localparam integer DEPTH  = (1 << ADDR_W);

    // True Dual-Port RAM intentionally writes from both clka and clkb
    /* verilator lint_off MULTIDRIVEN */
    (* ram_style = RAM_STYLE *)
    reg [DATA_W-1:0] mem [0:DEPTH-1];
    /* verilator lint_on MULTIDRIVEN */
    reg [DATA_W-1:0] rdata_a_r;
    reg [DATA_W-1:0] rdata_b_r;

    integer c_a;
    always @(posedge clka) begin
        if (ena_i) begin
            rdata_a_r <= mem[addra_i];
            for (c_a = 0; c_a < NUM_COL; c_a = c_a + 1) begin
                if (wea_i[c_a]) begin
                    mem[addra_i][c_a*COL_W +: COL_W] <= dina_i[c_a*COL_W +: COL_W];
                end
            end
        end
    end

    integer c_b;
    always @(posedge clkb) begin
        if (enb_i) begin
            rdata_b_r <= mem[addrb_i];
            for (c_b = 0; c_b < NUM_COL; c_b = c_b + 1) begin
                if (web_i[c_b]) begin
                    mem[addrb_i][c_b*COL_W +: COL_W] <= dinb_i[c_b*COL_W +: COL_W];
                end
            end
        end
    end

    generate
        if (OUT_REG == 0) begin : gen_no_oreg
            assign douta_o = rdata_a_r;
            assign doutb_o = rdata_b_r;
        end else begin : gen_oreg
            reg [DATA_W-1:0] oreg_a_r;
            reg [DATA_W-1:0] oreg_b_r;
            always @(posedge clka) begin
                if (ena_i) oreg_a_r <= rdata_a_r;
            end
            always @(posedge clkb) begin
                if (enb_i) oreg_b_r <= rdata_b_r;
            end
            assign douta_o = oreg_a_r;
            assign doutb_o = oreg_b_r;
        end
    endgenerate

endmodule
`default_nettype wire
