// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_edge_debounce
// Category    : CDC, Reset & Board I/O
// Description : Parameterized Synchronized Glitch Debouncer & Edge Detector.
//               Composes open_cdc_sync to synchronize asynchronous GPIO/trigger
//               inputs, filters glitches shorter than DB_CYCLES clock cycles,
//               and outputs clean registered level plus single-cycle rising,
//               falling, and change pulses.
//               Setting DB_CYCLES = 0 bypasses debouncer (pure sync + edge).
// Timing      : Latency = STAGES + DB_CYCLES + 1 cycles | Zero combinational glitches
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_edge_debounce #(
    parameter integer WIDTH     = 1,   // Number of independent input channels (>= 1)
    parameter integer STAGES    = 2,   // CDC synchronizer stages (>= 2)
    parameter integer DB_CYCLES = 16,  // Stable cycles required to accept change (0 = bypass)
    parameter         INIT_VAL  = 0    // Initial reset state (0 or 1)
) (
    input  wire             clk,
    input  wire             rst,
    input  wire [WIDTH-1:0] async_in_i,

    output wire [WIDTH-1:0] level_o,
    output reg  [WIDTH-1:0] rise_o,
    output reg  [WIDTH-1:0] fall_o,
    output wire [WIDTH-1:0] change_o
);

    function integer clog2;
        input integer val;
        integer v;
        begin
            v = val - 1;
            for (clog2 = 0; v > 0; clog2 = clog2 + 1) begin
                v = v >> 1;
            end
        end
    endfunction

    localparam [WIDTH-1:0] INIT_VEC = {WIDTH{(INIT_VAL != 0) ? 1'b1 : 1'b0}};
    localparam integer     CNT_W    = (DB_CYCLES <= 1) ? 1 : clog2(DB_CYCLES + 1);

    wire [WIDTH-1:0] sync_sig;

    open_cdc_sync #(
        .STAGES   (STAGES),
        .WIDTH    (WIDTH),
        .INIT_VAL (INIT_VAL)
    ) u_sync (
        .dst_clk   (clk),
        .dst_rst   (rst),
        .src_sig_i (async_in_i),
        .dst_sig_o (sync_sig)
    );

    reg [WIDTH-1:0] stable_r;

    genvar ch;
    generate
        if (DB_CYCLES <= 0) begin : gen_bypass
            always @(posedge clk) begin
                if (rst) begin
                    stable_r <= INIT_VEC;
                    rise_o   <= {WIDTH{1'b0}};
                    fall_o   <= {WIDTH{1'b0}};
                end else begin
                    stable_r <= sync_sig;
                    rise_o   <= sync_sig & (~stable_r);
                    fall_o   <= (~sync_sig) & stable_r;
                end
            end
        end else begin : gen_debounce
            localparam [CNT_W-1:0] CNT_ZERO = {CNT_W{1'b0}};
            localparam [CNT_W-1:0] CNT_ONE  = {{(CNT_W-1){1'b0}}, 1'b1};
            localparam [CNT_W-1:0] CNT_MAX  = DB_CYCLES[CNT_W-1:0] - CNT_ONE;

            for (ch = 0; ch < WIDTH; ch = ch + 1) begin : gen_ch
                reg [CNT_W-1:0] cnt_r;

                always @(posedge clk) begin
                    if (rst) begin
                        stable_r[ch] <= INIT_VEC[ch];
                        cnt_r        <= CNT_ZERO;
                        rise_o[ch]   <= 1'b0;
                        fall_o[ch]   <= 1'b0;
                    end else begin
                        rise_o[ch] <= 1'b0;
                        fall_o[ch] <= 1'b0;
                        if (sync_sig[ch] == stable_r[ch]) begin
                            cnt_r <= CNT_ZERO;
                        end else if (cnt_r == CNT_MAX) begin
                            stable_r[ch] <= sync_sig[ch];
                            cnt_r        <= CNT_ZERO;
                            rise_o[ch]   <= sync_sig[ch];
                            fall_o[ch]   <= ~sync_sig[ch];
                        end else begin
                            cnt_r <= cnt_r + CNT_ONE;
                        end
                    end
                end
            end
        end
    endgenerate

    assign level_o  = stable_r;
    assign change_o = rise_o | fall_o;

endmodule
`default_nettype wire
