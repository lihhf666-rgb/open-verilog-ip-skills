// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_ecc_secded
// Category    : Integrity & Coding
// Description : Extended Hamming (39, 32) SECDED (Single-Error Correction,
//               Double-Error Detection) Encoder & Decoder for 32-bit SRAM/BRAM.
//               Codeword layout: {p_overall[38], p[5:0] (Hamming), d[31:0]}
//               - Corrects 100% of all 39 single-bit errors (sbe_o=1, dbe_o=0)
//               - Detects  100% of all 741 double-bit pairs (sbe_o=0, dbe_o=1)
// Timing      : Pure combinational (register I/O externally for >350 MHz)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_ecc_secded (
    // Encoder ports
    input  wire [31:0] enc_data_i,
    output wire [38:0] enc_code_o,

    // Decoder ports
    input  wire [38:0] dec_code_i,
    output wire [31:0] dec_data_o,
    output wire        sbe_o,       // Single-bit error detected & corrected
    output wire        dbe_o        // Double-bit uncorrectable error detected
);

    // 1-based Hamming position mapping for 32 data bits (skipping powers of 2: 1,2,4,8,16,32):
    // d[0]=3, d[1..3]=5..7, d[4..10]=9..15, d[11..25]=17..31, d[26..31]=33..38
    function [5:0] calc_hamming_par(input [31:0] d);
        reg [38:1] cw;
        reg [5:0]  p;
        integer idx;
        begin
            cw = 38'd0;
            cw[3]     = d[0];
            cw[7:5]   = d[3:1];
            cw[15:9]  = d[10:4];
            cw[31:17] = d[25:11];
            cw[38:33] = d[31:26];

            p = 6'd0;
            for (idx = 1; idx <= 38; idx = idx + 1) begin
                if (idx[0]) p[0] = p[0] ^ cw[idx];
                if (idx[1]) p[1] = p[1] ^ cw[idx];
                if (idx[2]) p[2] = p[2] ^ cw[idx];
                if (idx[3]) p[3] = p[3] ^ cw[idx];
                if (idx[4]) p[4] = p[4] ^ cw[idx];
                if (idx[5]) p[5] = p[5] ^ cw[idx];
            end
            calc_hamming_par = p;
        end
    endfunction

    // Encoder
    wire [5:0] enc_p   = calc_hamming_par(enc_data_i);
    wire       enc_all = (^enc_data_i) ^ (^enc_p);
    assign enc_code_o  = {enc_all, enc_p, enc_data_i};

    // Decoder
    wire [31:0] dec_d_in   = dec_code_i[31:0];
    wire [5:0]  dec_p_in   = dec_code_i[37:32];
    wire        dec_all_in = dec_code_i[38];

    wire [5:0]  syndrome   = calc_hamming_par(dec_d_in) ^ dec_p_in;
    wire        overall_p  = (^dec_d_in) ^ (^dec_p_in) ^ dec_all_in;

    wire        syn_nz     = |syndrome;
    assign sbe_o           = overall_p;
    assign dbe_o           = (~overall_p) & syn_nz;

    // Flip the exact erroneous bit in 1-based codeword positions 1..38 when SBE & syn_nz
    reg [38:1] dec_cw_c;
    always @(*) begin
        dec_cw_c = 38'd0;
        dec_cw_c[3]     = dec_d_in[0];
        dec_cw_c[7:5]   = dec_d_in[3:1];
        dec_cw_c[15:9]  = dec_d_in[10:4];
        dec_cw_c[31:17] = dec_d_in[25:11];
        dec_cw_c[38:33] = dec_d_in[31:26];

        if (overall_p && syn_nz && (syndrome <= 6'd38)) begin
            dec_cw_c[syndrome] = ~dec_cw_c[syndrome];
        end
    end

    assign dec_data_o = {dec_cw_c[38:33], dec_cw_c[31:17], dec_cw_c[15:9], dec_cw_c[7:5], dec_cw_c[3]};

endmodule
`default_nettype wire
