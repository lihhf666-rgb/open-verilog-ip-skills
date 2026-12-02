// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_sync_fifo
// Category    : Memory & Buffering
// Description : Parameterized Synchronous FIFO (Standard 1-cycle or FWFT mode)
//               with registered full/empty lookahead flags (zero comparator on
//               flag output critical path), auto-scaled almost_full/empty,
//               occupancy count, and configurable RAM_STYLE.
// Timing      : Standard = 1-cycle read | FWFT = 0-cycle read (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_sync_fifo #(
    parameter integer DATA_W    = 32,
    parameter integer ADDR_W    = 9,                   // Depth = 2**ADDR_W
    parameter integer FWFT      = 1,                   // 0 = Standard, 1 = FWFT
    parameter integer AF_THRESH = (1 << ADDR_W) - 2,   // almost_full when core_cnt >= AF_THRESH
    parameter integer AE_THRESH = 2,                   // almost_empty when count <= AE_THRESH
    parameter         RAM_STYLE = "auto"               // "auto", "block", or "distributed"
) (
    input  wire              clk,
    input  wire              rst,
    input  wire              wr_en_i,
    input  wire [DATA_W-1:0] wr_data_i,
    output wire              full_o,
    output wire              almost_full_o,
    input  wire              rd_en_i,
    output wire [DATA_W-1:0] rd_data_o,
    output wire              empty_o,
    output wire              almost_empty_o,
    output wire [ADDR_W:0]   count_o
);

    localparam integer      DEPTH   = (1 << ADDR_W);
    localparam [ADDR_W:0]   DEPTH_C = DEPTH[ADDR_W:0];
    localparam [ADDR_W:0]   ZERO_C  = {(ADDR_W+1){1'b0}};
    localparam [ADDR_W:0]   ONE_CNT = {{ADDR_W{1'b0}}, 1'b1};
    localparam [ADDR_W-1:0] ONE_PTR = {{(ADDR_W-1){1'b0}}, 1'b1};
    localparam [ADDR_W:0]   AF_C    = AF_THRESH[ADDR_W:0];
    localparam [ADDR_W:0]   AE_C    = AE_THRESH[ADDR_W:0];

    (* ram_style = RAM_STYLE *)
    reg [DATA_W-1:0] mem [0:DEPTH-1];

    reg [ADDR_W-1:0] wr_ptr_r;
    reg [ADDR_W-1:0] rd_ptr_r;
    reg [ADDR_W:0]   core_cnt_r;
    reg              core_full_r;
    reg              core_empty_r;

    wire do_wr = wr_en_i & (~core_full_r);
    wire do_core_rd;

    reg [ADDR_W:0] core_cnt_next_c;
    always @(*) begin
        case ({do_wr, do_core_rd})
            2'b10:   core_cnt_next_c = core_cnt_r + ONE_CNT;
            2'b01:   core_cnt_next_c = core_cnt_r - ONE_CNT;
            default: core_cnt_next_c = core_cnt_r;
        endcase
    end

    always @(posedge clk) begin
        if (do_wr) begin
            mem[wr_ptr_r] <= wr_data_i;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            wr_ptr_r     <= {ADDR_W{1'b0}};
            rd_ptr_r     <= {ADDR_W{1'b0}};
            core_cnt_r   <= ZERO_C;
            core_full_r  <= 1'b0;
            core_empty_r <= 1'b1;
        end else begin
            if (do_wr)      wr_ptr_r <= wr_ptr_r + ONE_PTR;
            if (do_core_rd) rd_ptr_r <= rd_ptr_r + ONE_PTR;
            core_cnt_r   <= core_cnt_next_c;
            core_full_r  <= (core_cnt_next_c == DEPTH_C);
            core_empty_r <= (core_cnt_next_c == ZERO_C);
        end
    end

    reg [DATA_W-1:0] ram_dout_r;
    always @(posedge clk) begin
        if (do_core_rd) begin
            ram_dout_r <= mem[rd_ptr_r];
        end
    end

    generate
        if (FWFT == 0) begin : gen_std
            assign do_core_rd     = rd_en_i & (~core_empty_r);
            assign full_o         = core_full_r;
            assign empty_o        = core_empty_r;
            assign rd_data_o      = ram_dout_r;
            assign count_o        = core_cnt_r;
            assign almost_full_o  = (core_cnt_r >= AF_C);
            assign almost_empty_o = (core_cnt_r <= AE_C);
        end else begin : gen_fwft
            // 2-stage output prefetch pipeline (stage1 = ram_dout_r, stage2 = s2_data_r)
            reg              s1_vld_r;
            reg              s2_vld_r;
            reg [DATA_W-1:0] s2_data_r;

            wire user_rd   = rd_en_i & s2_vld_r;
            wire s2_accept = (~s2_vld_r) | user_rd;
            wire s1_move   = s1_vld_r & s2_accept;
            wire s1_accept = (~s1_vld_r) | s1_move;

            assign do_core_rd = (~core_empty_r) & s1_accept;

            always @(posedge clk) begin
                if (rst) begin
                    s1_vld_r <= 1'b0;
                    s2_vld_r <= 1'b0;
                end else begin
                    if (do_core_rd)    s1_vld_r <= 1'b1;
                    else if (s1_move)  s1_vld_r <= 1'b0;

                    if (s1_move)       s2_vld_r <= 1'b1;
                    else if (user_rd)  s2_vld_r <= 1'b0;
                end
            end

            always @(posedge clk) begin
                if (s1_move) s2_data_r <= ram_dout_r;
            end

            wire [ADDR_W:0] extra_cnt = {{ADDR_W{1'b0}}, s1_vld_r} + {{ADDR_W{1'b0}}, s2_vld_r};
            wire [ADDR_W:0] total_cnt = core_cnt_r + extra_cnt;

            assign full_o         = core_full_r;
            assign empty_o        = ~s2_vld_r;
            assign rd_data_o      = s2_data_r;
            assign count_o        = total_cnt;
            assign almost_full_o  = (core_cnt_r >= AF_C);
            assign almost_empty_o = (total_cnt <= AE_C);
        end
    endgenerate

endmodule
`default_nettype wire
