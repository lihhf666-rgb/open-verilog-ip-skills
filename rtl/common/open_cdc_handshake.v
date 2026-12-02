// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_cdc_handshake
// Category    : CDC & Reset
// Description : Closed-Loop 4-Phase Toggle/Ack Multi-Bit Coherent Bus CDC with
//               Symmetric Single-Sided Reset Flush/Rejoin Protocol.
//               - Supports BOTH coordinated reset (src_rst & dst_rst together)
//                 AND independent single-sided reset (dst_rst-only or src_rst-
//                 only during idle, in-flight, or backpressured states!).
//               - When either domain resets, a 2-phase reset-rejoin handshake
//                 resets the peer toggle to 0 and flushes the synchronizer
//                 pipeline for STAGES cycles before reopening src_ready_o,
//                 guaranteeing ZERO stale duplicate delivery and ZERO deadlock.
// Timing      : Round-trip = ~4 dst + ~4 src cycles | Zero BRAM overhead
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_cdc_handshake #(
    parameter integer DATA_W = 32,
    parameter integer STAGES = 2
) (
    // Source clock domain
    input  wire              src_clk,
    input  wire              src_rst,
    input  wire              src_valid_i,
    output wire              src_ready_o,
    input  wire [DATA_W-1:0] src_data_i,

    // Destination clock domain
    input  wire              dst_clk,
    input  wire              dst_rst,
    output wire              dst_valid_o,
    input  wire              dst_ready_i,
    output wire [DATA_W-1:0] dst_data_o
);

    localparam [3:0] FLUSH_CNT_C = STAGES[3:0];

    // -------------------------------------------------------------------------
    // Source Domain: Request Toggle + Symmetric Reset-Rejoin Handshake
    // -------------------------------------------------------------------------
    reg              src_req_tog_r;
    reg [DATA_W-1:0] src_hold_r;
    reg              src_rst_req_r;
    reg [3:0]        src_flush_r;
    reg              src_drst_ack_r;

    wire src_ack_sync;
    wire src_drst_req_sync;
    wire src_srst_ack_sync;

    // Source ready ONLY when neither domain is rejoining and last transfer is acked
    wire src_rejoin_busy = src_rst_req_r | src_drst_req_sync | src_drst_ack_r;
    assign src_ready_o   = (~src_rejoin_busy) & (src_req_tog_r == src_ack_sync);
    wire src_fire        = src_valid_i & src_ready_o;

    always @(posedge src_clk) begin
        if (src_rst) begin
            src_req_tog_r  <= 1'b0;
            src_rst_req_r  <= 1'b1;
            src_flush_r    <= FLUSH_CNT_C;
            src_drst_ack_r <= 1'b0;
        end else begin
            // Acknowledge peer dst reset-rejoin request unconditionally (no livelock)
            src_drst_ack_r <= src_drst_req_sync;
            if (src_drst_req_sync) begin
                src_req_tog_r <= 1'b0;
            end else if (src_fire) begin
                src_req_tog_r <= ~src_req_tog_r;
            end

            // Complete own src reset-rejoin once dst acknowledges and ack sync flushes
            if (src_rst_req_r && src_srst_ack_sync) begin
                if (src_flush_r == 4'd0) begin
                    src_rst_req_r <= 1'b0;
                end else begin
                    src_flush_r <= src_flush_r - 4'd1;
                end
            end
        end
    end

    always @(posedge src_clk) begin
        if (src_fire) begin
            src_hold_r <= src_data_i;
        end
    end

    // -------------------------------------------------------------------------
    // Destination Domain: Capture + Symmetric Reset-Rejoin Handshake
    // -------------------------------------------------------------------------
    reg              dst_ack_tog_r;
    reg              dst_vld_r;
    reg [DATA_W-1:0] dst_data_r;
    reg              dst_rst_req_r;
    reg [3:0]        dst_flush_r;
    reg              dst_srst_ack_r;

    wire dst_req_sync;
    wire dst_srst_req_sync;
    wire dst_drst_ack_sync;

    wire dst_rejoin_busy = dst_rst_req_r | dst_srst_req_sync | dst_srst_ack_r;
    wire dst_has_new     = (~dst_rejoin_busy) & (dst_req_sync != dst_ack_tog_r);
    wire dst_can_cap     = (~dst_vld_r) | dst_ready_i;
    wire dst_cap         = dst_has_new & dst_can_cap;

    always @(posedge dst_clk) begin
        if (dst_rst) begin
            dst_ack_tog_r  <= 1'b0;
            dst_vld_r      <= 1'b0;
            dst_rst_req_r  <= 1'b1;
            dst_flush_r    <= FLUSH_CNT_C;
            dst_srst_ack_r <= 1'b0;
        end else begin
            // Acknowledge peer src reset-rejoin request unconditionally
            dst_srst_ack_r <= dst_srst_req_sync;
            if (dst_srst_req_sync) begin
                dst_ack_tog_r <= 1'b0;
            end else if (dst_cap) begin
                dst_ack_tog_r <= dst_req_sync;
            end

            // Output valid lifecycle (preserved on src-only reset if already captured)
            if (dst_cap) begin
                dst_vld_r <= 1'b1;
            end else if (dst_vld_r && dst_ready_i) begin
                dst_vld_r <= 1'b0;
            end

            // Complete own dst reset-rejoin once src acknowledges and req sync flushes
            if (dst_rst_req_r && dst_drst_ack_sync) begin
                if (dst_flush_r == 4'd0) begin
                    dst_rst_req_r <= 1'b0;
                end else begin
                    dst_flush_r <= dst_flush_r - 4'd1;
                end
            end
        end
    end

    always @(posedge dst_clk) begin
        if (dst_cap) begin
            dst_data_r <= src_hold_r;
        end
    end

    assign dst_valid_o = dst_vld_r;
    assign dst_data_o  = dst_data_r;

    // -------------------------------------------------------------------------
    // CDC Synchronizers (all 1-bit signals via hardened open_cdc_sync)
    // -------------------------------------------------------------------------
    open_cdc_sync #(.STAGES(STAGES), .WIDTH(1), .INIT_VAL(1'b0)) u_req_sync (
        .dst_clk(dst_clk), .dst_rst(dst_rst), .src_sig_i(src_req_tog_r), .dst_sig_o(dst_req_sync)
    );
    open_cdc_sync #(.STAGES(STAGES), .WIDTH(1), .INIT_VAL(1'b0)) u_ack_sync (
        .dst_clk(src_clk), .dst_rst(src_rst), .src_sig_i(dst_ack_tog_r), .dst_sig_o(src_ack_sync)
    );
    open_cdc_sync #(.STAGES(STAGES), .WIDTH(1), .INIT_VAL(1'b0)) u_drst_req_sync (
        .dst_clk(src_clk), .dst_rst(src_rst), .src_sig_i(dst_rst_req_r), .dst_sig_o(src_drst_req_sync)
    );
    open_cdc_sync #(.STAGES(STAGES), .WIDTH(1), .INIT_VAL(1'b0)) u_drst_ack_sync (
        .dst_clk(dst_clk), .dst_rst(dst_rst), .src_sig_i(src_drst_ack_r), .dst_sig_o(dst_drst_ack_sync)
    );
    open_cdc_sync #(.STAGES(STAGES), .WIDTH(1), .INIT_VAL(1'b0)) u_srst_req_sync (
        .dst_clk(dst_clk), .dst_rst(dst_rst), .src_sig_i(src_rst_req_r), .dst_sig_o(dst_srst_req_sync)
    );
    open_cdc_sync #(.STAGES(STAGES), .WIDTH(1), .INIT_VAL(1'b0)) u_srst_ack_sync (
        .dst_clk(src_clk), .dst_rst(src_rst), .src_sig_i(dst_srst_ack_r), .dst_sig_o(src_srst_ack_sync)
    );

endmodule
`default_nettype wire
