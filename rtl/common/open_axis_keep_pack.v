// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_keep_pack
// Category    : Stream, Bus & Protocol Algebra
// Description : AXI4-Stream TKEEP Byte-Compactor & Unaligned Byte-Aligner.
//               Compacts arbitrary sparse/non-contiguous TKEEP bytes, applies
//               per-packet start_offset_i (for unaligned DMA S2MM destination
//               alignment), carries residual bytes across beat boundaries, and
//               emits dense beats + exact final TKEEP mask on TLAST.
// Timing      : 1-cycle registered outputs | II=1 throughput | Full backpressure
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_keep_pack #(
    parameter integer DATA_W = 32   // Multiple of 8 (e.g. 32, 64, 128)
) (
    input  wire                   aclk,
    input  wire                   aresetn,

    // Per-packet destination byte offset (sampled on first beat of packet; 0 = aligned)
    input  wire [7:0]             start_offset_i,

    // Slave AXI4-Stream (arbitrary sparse TKEEP)
    input  wire [DATA_W-1:0]      s_axis_tdata,
    input  wire [DATA_W/8-1:0]    s_axis_tkeep,
    input  wire                   s_axis_tvalid,
    output wire                   s_axis_tready,
    input  wire                   s_axis_tlast,

    // Master AXI4-Stream (compacted & byte-aligned TKEEP)
    output wire [DATA_W-1:0]      m_axis_tdata,
    output wire [DATA_W/8-1:0]    m_axis_tkeep,
    output wire                   m_axis_tvalid,
    input  wire                   m_axis_tready,
    output wire                   m_axis_tlast
);

    localparam integer KEEP_W = DATA_W / 8;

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

    localparam integer     OFF_W  = (KEEP_W <= 1) ? 1 : clog2(KEEP_W);
    localparam integer     CNT_W  = clog2(2 * KEEP_W + 1);
    localparam [CNT_W-1:0] KW_C   = KEEP_W[CNT_W-1:0];
    localparam [CNT_W-1:0] ZERO_C = {CNT_W{1'b0}};
    localparam [CNT_W-1:0] ONE_C  = {{(CNT_W-1){1'b0}}, 1'b1};

    // -------------------------------------------------------------------------
    // Step 1: Compact kept bytes of incoming beat into contiguous LSB lanes
    // -------------------------------------------------------------------------
    reg [DATA_W-1:0] pack_data_c;
    reg [KEEP_W-1:0] pack_keep_c;
    reg [CNT_W-1:0]  pack_cnt_c;
    integer b;
    always @(*) begin
        pack_data_c = {DATA_W{1'b0}};
        pack_keep_c = {KEEP_W{1'b0}};
        pack_cnt_c  = ZERO_C;
        for (b = 0; b < KEEP_W; b = b + 1) begin
            if (s_axis_tkeep[b]) begin
                pack_data_c[pack_cnt_c[OFF_W-1:0]*8 +: 8] = s_axis_tdata[b*8 +: 8];
                pack_keep_c[pack_cnt_c[OFF_W-1:0]]        = 1'b1;
                pack_cnt_c                                = pack_cnt_c + ONE_C;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Step 2: Residual Carry Buffer + Registered Output Stage
    // -------------------------------------------------------------------------
    reg              first_r;
    reg              flush_r;       // 1 = emitting final carried-over tail beat
    reg [DATA_W-1:0] res_data_r;
    reg [KEEP_W-1:0] res_keep_r;
    reg [CNT_W-1:0]  res_cnt_r;

    reg              m_vld_r;
    reg [DATA_W-1:0] m_data_r;
    reg [KEEP_W-1:0] m_keep_r;
    reg              m_last_r;

    wire out_accept = (~m_vld_r) | m_axis_tready;
    assign s_axis_tready = (~flush_r) & out_accept;
    wire in_fire    = s_axis_tvalid & s_axis_tready;

    // Effective starting residue on beat 0 uses start_offset_i lead zero-keep bytes
    wire [CNT_W-1:0]  init_off  = (KEEP_W <= 1) ? ZERO_C : {{(CNT_W-OFF_W){1'b0}}, start_offset_i[OFF_W-1:0]};
    wire [DATA_W-1:0] base_data = first_r ? {DATA_W{1'b0}} : res_data_r;
    wire [KEEP_W-1:0] base_keep = first_r ? {KEEP_W{1'b0}} : res_keep_r;
    wire [CNT_W-1:0]  base_cnt  = first_r ? init_off       : res_cnt_r;

    // Combine base residue + compacted incoming bytes into 2*DATA_W shift window
    wire [2*DATA_W-1:0] comb_data = {{DATA_W{1'b0}}, base_data} |
                                    ({{DATA_W{1'b0}}, pack_data_c} << (base_cnt * 8));
    wire [2*KEEP_W-1:0] comb_keep = {{KEEP_W{1'b0}}, base_keep} |
                                    ({{KEEP_W{1'b0}}, pack_keep_c} << base_cnt);
    wire [CNT_W-1:0]    tot_cnt   = base_cnt + pack_cnt_c;
    wire                has_full  = (tot_cnt >= KW_C);
    wire [CNT_W-1:0]    rem_cnt   = tot_cnt - KW_C;

    always @(posedge aclk) begin
        if (!aresetn) begin
            first_r    <= 1'b1;
            flush_r    <= 1'b0;
            res_cnt_r  <= ZERO_C;
            m_vld_r    <= 1'b0;
            m_last_r   <= 1'b0;
        end else begin
            if (out_accept) begin
                m_vld_r <= 1'b0;
            end

            if (flush_r && out_accept) begin
                m_vld_r   <= 1'b1;
                m_data_r  <= res_data_r;
                m_keep_r  <= res_keep_r;
                m_last_r  <= 1'b1;
                flush_r   <= 1'b0;
                first_r   <= 1'b1;
                res_cnt_r <= ZERO_C;
            end else if (in_fire) begin
                if (has_full) begin
                    m_vld_r  <= 1'b1;
                    m_data_r <= comb_data[DATA_W-1:0];
                    m_keep_r <= comb_keep[KEEP_W-1:0];

                    res_data_r <= comb_data[2*DATA_W-1 : DATA_W];
                    res_keep_r <= comb_keep[2*KEEP_W-1 : KEEP_W];
                    res_cnt_r  <= rem_cnt;

                    if (s_axis_tlast) begin
                        if (rem_cnt == ZERO_C) begin
                            m_last_r <= 1'b1;
                            first_r  <= 1'b1;
                            flush_r  <= 1'b0;
                        end else begin
                            m_last_r <= 1'b0;
                            first_r  <= 1'b0;
                            flush_r  <= 1'b1;
                        end
                    end else begin
                        m_last_r <= 1'b0;
                        first_r  <= 1'b0;
                    end
                end else begin
                    if (s_axis_tlast) begin
                        m_vld_r   <= 1'b1;
                        m_data_r  <= comb_data[DATA_W-1:0];
                        m_keep_r  <= comb_keep[KEEP_W-1:0];
                        m_last_r  <= 1'b1;
                        first_r   <= 1'b1;
                        res_cnt_r <= ZERO_C;
                    end else begin
                        res_data_r <= comb_data[DATA_W-1:0];
                        res_keep_r <= comb_keep[KEEP_W-1:0];
                        res_cnt_r  <= tot_cnt;
                        first_r    <= 1'b0;
                    end
                end
            end
        end
    end

    assign m_axis_tdata  = m_data_r;
    assign m_axis_tkeep  = m_keep_r;
    assign m_axis_tvalid = m_vld_r;
    assign m_axis_tlast  = m_last_r;

    generate
        if (OFF_W < 8) begin : gen_unused_off
            /* verilator lint_off UNUSED */
            wire unused_off_hi = |start_offset_i[7:OFF_W];
            /* verilator lint_on UNUSED */
        end
    endgenerate

endmodule
`default_nettype wire
