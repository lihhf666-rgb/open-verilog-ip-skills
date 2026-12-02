// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_crc
// Category    : Integrity & Coding
// Description : Parameterized Parallel Reflected CRC Generator / Checker.
//               Defaults to IEEE 802.3 Ethernet CRC-32 (POLY_REF = 32'hEDB88320,
//               INIT = 32'hFFFFFFFF, XOR_OUT = 32'hFFFFFFFF).
//               Self-check: feeding ASCII "123456789" yields 32'hCBF43926.
// Timing      : Latency = 1 cycle | Throughput = DATA_W bits/cycle (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_crc #(
    parameter integer DATA_W   = 8,
    parameter integer CRC_W    = 32,
    parameter [CRC_W-1:0] POLY_REF = 32'hEDB8_8320,
    parameter [CRC_W-1:0] INIT_VAL = 32'hFFFF_FFFF,
    parameter [CRC_W-1:0] XOR_OUT  = 32'hFFFF_FFFF
) (
    input  wire              clk,
    input  wire              rst,
    input  wire              clr_i,      // Synchronous reset to INIT_VAL (start of frame)
    input  wire              en_i,       // Process data_i on this cycle
    input  wire [DATA_W-1:0] data_i,
    output wire [CRC_W-1:0]  crc_o,      // Final XORed CRC output
    output wire [CRC_W-1:0]  crc_raw_o   // Raw internal shift-register state
);

    reg [CRC_W-1:0] crc_r;
    reg [CRC_W-1:0] crc_next_c;
    integer b;

    always @(*) begin
        crc_next_c = clr_i ? INIT_VAL : crc_r;
        for (b = 0; b < DATA_W; b = b + 1) begin
            if (crc_next_c[0] ^ data_i[b]) begin
                crc_next_c = {1'b0, crc_next_c[CRC_W-1:1]} ^ POLY_REF;
            end else begin
                crc_next_c = {1'b0, crc_next_c[CRC_W-1:1]};
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            crc_r <= INIT_VAL;
        end else if (en_i) begin
            crc_r <= crc_next_c;
        end else if (clr_i) begin
            crc_r <= INIT_VAL;
        end
    end

    assign crc_raw_o = crc_r;
    assign crc_o     = crc_r ^ XOR_OUT;

endmodule
`default_nettype wire
