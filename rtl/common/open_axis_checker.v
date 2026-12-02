// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_checker
// Category    : Stream, Bus & Protocol Algebra
// Description : Synthesizable & Simulation AXI4-Stream Protocol Checker and
//               Traffic Monitor (set STALL_LIMIT=0 to disable watchdog check).
//               Uses a zero-comparator down-counter for stall timeout and
//               reset-free payload shadow registers for >380 MHz operation.
// Timing      : Passive zero-intrusion monitor | Registered error & counters
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_checker #(
    parameter integer DATA_W      = 32,
    parameter integer KEEP_W      = 4,
    parameter integer STALL_LIMIT = 1024
) (
    input  wire              aclk,
    input  wire              aresetn,
    input  wire              clr_err_i,

    input  wire [DATA_W-1:0] mon_tdata,
    input  wire [KEEP_W-1:0] mon_tkeep,
    input  wire              mon_tvalid,
    input  wire              mon_tready,
    input  wire              mon_tlast,

    output reg               err_valid_drop_o,
    output reg               err_payload_chg_o,
    output reg               err_timeout_o,
    output reg  [31:0]       beat_cnt_o,
    output reg  [31:0]       pkt_cnt_o
);

    reg              prev_stall_r;
    reg [DATA_W-1:0] prev_data_r;
    reg [KEEP_W-1:0] prev_keep_r;
    reg              prev_last_r;

    wire fire  = mon_tvalid & mon_tready;
    wire stall = mon_tvalid & (~mon_tready);

    // Optional stall watchdog using zero-comparator down-counter
    generate
        if (STALL_LIMIT > 0) begin : gen_wdog
            localparam [31:0] RELOAD_C = (STALL_LIMIT > 1) ? (STALL_LIMIT - 1) : 0;
            reg [31:0] stall_rem_r;
            always @(posedge aclk) begin
                if (!aresetn) begin
                    stall_rem_r   <= RELOAD_C;
                    err_timeout_o <= 1'b0;
                end else begin
                    if (clr_err_i) begin
                        err_timeout_o <= 1'b0;
                    end
                    if (stall) begin
                        if (stall_rem_r == 32'd0) begin
                            err_timeout_o <= 1'b1;
`ifndef SYNTHESIS
                            if (!err_timeout_o) $display("[AXIS_CHK ERROR] Backpressure stall exceeded %0d cycles!", STALL_LIMIT);
`endif
                        end else begin
                            stall_rem_r <= stall_rem_r - 32'd1;
                        end
                    end else begin
                        stall_rem_r <= RELOAD_C;
                    end
                end
            end
        end else begin : gen_no_wdog
            always @(posedge aclk) begin
                if (!aresetn) err_timeout_o <= 1'b0;
                else          err_timeout_o <= 1'b0;
            end
        end
    endgenerate

    // Reset-free shadow payload capture
    always @(posedge aclk) begin
        if (stall) begin
            prev_data_r <= mon_tdata;
            prev_keep_r <= mon_tkeep;
            prev_last_r <= mon_tlast;
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            prev_stall_r      <= 1'b0;
            err_valid_drop_o  <= 1'b0;
            err_payload_chg_o <= 1'b0;
            beat_cnt_o        <= 32'd0;
            pkt_cnt_o         <= 32'd0;
        end else begin
            if (clr_err_i) begin
                err_valid_drop_o  <= 1'b0;
                err_payload_chg_o <= 1'b0;
            end

            if (prev_stall_r) begin
                if (!mon_tvalid) begin
                    err_valid_drop_o <= 1'b1;
`ifndef SYNTHESIS
                    if (!err_valid_drop_o) $display("[AXIS_CHK ERROR] TVALID dropped before TREADY!");
`endif
                end else if ((mon_tdata != prev_data_r) || (mon_tkeep != prev_keep_r) || (mon_tlast != prev_last_r)) begin
                    err_payload_chg_o <= 1'b1;
`ifndef SYNTHESIS
                    if (!err_payload_chg_o) $display("[AXIS_CHK ERROR] TDATA/TKEEP/TLAST changed while stalled!");
`endif
                end
            end

            prev_stall_r <= stall;

            if (fire) begin
                beat_cnt_o <= beat_cnt_o + 32'd1;
                if (mon_tlast) pkt_cnt_o <= pkt_cnt_o + 32'd1;
            end
        end
    end

endmodule
`default_nettype wire
