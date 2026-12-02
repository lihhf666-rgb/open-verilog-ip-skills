// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axi_checker
// Category    : Stream, Bus & Protocol Algebra (Verification & Protocol Check)
// Description : Synthesizable & Simulation AXI4 Full-Bus Protocol Checker.
//               Passively monitors AW, W, B, AR, and R channels and detects:
//                 1. err_4k_o         : 4 KiB page boundary crossing on AW or AR
//                 2. err_wlast_o      : WLAST beat-count mismatch vs AWLEN
//                 3. err_resp_unexp_o : B or RLAST response exceeding outstanding
//                 4. err_valid_drop_o : AWVALID / WVALID / ARVALID dropped pre-READY
//                 5. err_timeout_o    : Optional bus stall watchdog (STALL_LIMIT=0 off)
// Timing      : Passive zero-intrusion monitor | Registered sticky error flags
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axi_checker #(
    parameter integer ADDR_W      = 32,
    parameter integer STALL_LIMIT = 1024, // 0 disables stall watchdog
    parameter integer VERBOSE     = 1     // 1 prints simulation [AXI_CHK ERROR] logs
) (
    input  wire              aclk,
    input  wire              aresetn,
    input  wire              clr_err_i,

    // AW channel monitor
    input  wire [ADDR_W-1:0] mon_awaddr,
    input  wire [7:0]        mon_awlen,
    input  wire [2:0]        mon_awsize,
    input  wire              mon_awvalid,
    input  wire              mon_awready,

    // W channel monitor
    input  wire              mon_wlast,
    input  wire              mon_wvalid,
    input  wire              mon_wready,

    // B channel monitor
    input  wire              mon_bvalid,
    input  wire              mon_bready,

    // AR channel monitor
    input  wire [ADDR_W-1:0] mon_araddr,
    input  wire [7:0]        mon_arlen,
    input  wire [2:0]        mon_arsize,
    input  wire              mon_arvalid,
    input  wire              mon_arready,

    // R channel monitor
    input  wire              mon_rlast,
    input  wire              mon_rvalid,
    input  wire              mon_rready,

    // Sticky error outputs
    output reg               err_4k_o,
    output reg               err_wlast_o,
    output reg               err_resp_unexp_o,
    output reg               err_valid_drop_o,
    output reg               err_timeout_o,
    output wire              err_any_o
);

    wire aw_fire = mon_awvalid & mon_awready;
    wire w_fire  = mon_wvalid  & mon_wready;
    wire b_fire  = mon_bvalid  & mon_bready;
    wire ar_fire = mon_arvalid & mon_arready;
    wire r_last_fire = mon_rvalid & mon_rready & mon_rlast;

    // 4KB boundary check: (addr[11:0] + ((len + 1) << size)) > 4096
    wire [13:0] aw_bytes  = ({6'd0, mon_awlen} + 14'd1) << mon_awsize;
    wire [13:0] aw_end    = {2'd0, mon_awaddr[11:0]} + aw_bytes;
    wire        aw_4k_err = aw_fire & (aw_end > 14'd4096);

    wire [13:0] ar_bytes  = ({6'd0, mon_arlen} + 14'd1) << mon_arsize;
    wire [13:0] ar_end    = {2'd0, mon_araddr[11:0]} + ar_bytes;
    wire        ar_4k_err = ar_fire & (ar_end > 14'd4096);

    // Lightweight 16-entry circular queue tracking expected AWLEN for WLAST verification
    reg [7:0] aw_len_q [0:15];
    reg [3:0] aw_q_wr_r, aw_q_rd_r;
    reg [4:0] aw_q_cnt_r;
    reg [7:0] w_beat_cnt_r;

    // Outstanding B and R burst counters
    reg [15:0] wr_outst_r;
    reg [15:0] rd_outst_r;

    // Previous stalled-valid flags (Rule: VALID must not drop before READY)
    reg prev_aw_stall_r, prev_w_stall_r, prev_ar_stall_r;

    wire wlast_fire = w_fire & mon_wlast;
    wire [7:0] exp_wlen = aw_len_q[aw_q_rd_r];

    always @(posedge aclk) begin
        if (aw_fire) begin
            aw_len_q[aw_q_wr_r] <= mon_awlen;
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            aw_q_wr_r        <= 4'd0;
            aw_q_rd_r        <= 4'd0;
            aw_q_cnt_r       <= 5'd0;
            w_beat_cnt_r     <= 8'd0;
            wr_outst_r       <= 16'd0;
            rd_outst_r       <= 16'd0;
            prev_aw_stall_r  <= 1'b0;
            prev_w_stall_r   <= 1'b0;
            prev_ar_stall_r  <= 1'b0;
            err_4k_o         <= 1'b0;
            err_wlast_o      <= 1'b0;
            err_resp_unexp_o <= 1'b0;
            err_valid_drop_o <= 1'b0;
        end else begin
            if (clr_err_i) begin
                err_4k_o         <= 1'b0;
                err_wlast_o      <= 1'b0;
                err_resp_unexp_o <= 1'b0;
                err_valid_drop_o <= 1'b0;
            end

            // 1) 4KB crossing check
            if (aw_4k_err || ar_4k_err) begin
                err_4k_o <= 1'b1;
`ifndef SYNTHESIS
                if ((VERBOSE != 0) && !err_4k_o) $display("[AXI_CHK ERROR] 4KB boundary violation detected!");
`endif
            end

            // 2) VALID stability check
            if ((prev_aw_stall_r && !mon_awvalid) ||
                (prev_w_stall_r  && !mon_wvalid)  ||
                (prev_ar_stall_r && !mon_arvalid)) begin
                err_valid_drop_o <= 1'b1;
`ifndef SYNTHESIS
                if ((VERBOSE != 0) && !err_valid_drop_o) $display("[AXI_CHK ERROR] AW/W/AR VALID dropped before READY!");
`endif
            end
            prev_aw_stall_r <= mon_awvalid & (~mon_awready);
            prev_w_stall_r  <= mon_wvalid  & (~mon_wready);
            prev_ar_stall_r <= mon_arvalid & (~mon_arready);

            // 3) AWLEN queue & WLAST exact beat-count check (supports AW-before-W or same-cycle)
            if (aw_fire)    aw_q_wr_r <= aw_q_wr_r + 4'd1;
            if (wlast_fire) aw_q_rd_r <= aw_q_rd_r + 4'd1;
            case ({aw_fire, wlast_fire})
                2'b10:   aw_q_cnt_r <= aw_q_cnt_r + 5'd1;
                2'b01:   aw_q_cnt_r <= aw_q_cnt_r - 5'd1;
                default: aw_q_cnt_r <= aw_q_cnt_r;
            endcase

            if (w_fire) begin
                if (mon_wlast) begin
                    // Match against queued AWLEN (or current-cycle AWLEN if queue was empty)
                    if (aw_q_cnt_r != 5'd0) begin
                        if (w_beat_cnt_r != exp_wlen) begin
                            err_wlast_o <= 1'b1;
`ifndef SYNTHESIS
                            if ((VERBOSE != 0) && !err_wlast_o) $display("[AXI_CHK ERROR] WLAST at beat %0d != AWLEN %0d!", w_beat_cnt_r, exp_wlen);
`endif
                        end
                    end else if (aw_fire) begin
                        if (w_beat_cnt_r != mon_awlen) begin
                            err_wlast_o <= 1'b1;
                        end
                    end
                    w_beat_cnt_r <= 8'd0;
                end else begin
                    w_beat_cnt_r <= w_beat_cnt_r + 8'd1;
                end
            end

            // 4) Outstanding B & R checks
            if (b_fire && (wr_outst_r == 16'd0) && !aw_fire) begin
                err_resp_unexp_o <= 1'b1;
            end
            case ({aw_fire, b_fire})
                2'b10:   wr_outst_r <= wr_outst_r + 16'd1;
                2'b01:   wr_outst_r <= (wr_outst_r != 16'd0) ? (wr_outst_r - 16'd1) : 16'd0;
                default: wr_outst_r <= wr_outst_r;
            endcase

            if (r_last_fire && (rd_outst_r == 16'd0) && !ar_fire) begin
                err_resp_unexp_o <= 1'b1;
            end
            case ({ar_fire, r_last_fire})
                2'b10:   rd_outst_r <= rd_outst_r + 16'd1;
                2'b01:   rd_outst_r <= (rd_outst_r != 16'd0) ? (rd_outst_r - 16'd1) : 16'd0;
                default: rd_outst_r <= rd_outst_r;
            endcase
        end
    end

    // 5) Optional bus stall watchdog
    generate
        if (STALL_LIMIT > 0) begin : gen_wdog
            wire any_stall = (mon_awvalid & (~mon_awready)) |
                             (mon_wvalid  & (~mon_wready))  |
                             (mon_arvalid & (~mon_arready));
            localparam [31:0] RELOAD_C = (STALL_LIMIT > 1) ? (STALL_LIMIT - 1) : 0;
            reg [31:0] rem_r;
            always @(posedge aclk) begin
                if (!aresetn) begin
                    rem_r         <= RELOAD_C;
                    err_timeout_o <= 1'b0;
                end else begin
                    if (clr_err_i) err_timeout_o <= 1'b0;
                    if (any_stall) begin
                        if (rem_r == 32'd0) err_timeout_o <= 1'b1;
                        else                rem_r <= rem_r - 32'd1;
                    end else begin
                        rem_r <= RELOAD_C;
                    end
                end
            end
        end else begin : gen_nowdog
            always @(posedge aclk) begin
                if (!aresetn) err_timeout_o <= 1'b0;
                else          err_timeout_o <= 1'b0;
            end
        end
    endgenerate

    assign err_any_o = err_4k_o | err_wlast_o | err_resp_unexp_o | err_valid_drop_o | err_timeout_o;

    /* verilator lint_off UNUSED */
    wire unused_hi = (|mon_awaddr[ADDR_W-1:12]) ^ (|mon_araddr[ADDR_W-1:12]);
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
