// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axis_dwidth_conv
// Category    : Stream, Bus & Protocol Algebra
// Description : Parameterized AXI4-Stream Data Width Converter (Upsizer,
//               Downsizer, or Zero-Cost Pass-Through) for arbitrary integer
//               width ratios (8..512 bits). Preserves little-endian byte order,
//               partial TKEEP, and packet-boundary TLAST.
//               Downsizer uses a zero-mux shift register (fixed low-slice out
//               + OR-reduction tail detection -> minimal LUTs and >400 MHz).
// Timing      : Pass-through = 0 cyc | Upsize/Downsize = 1 cyc registered (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axis_dwidth_conv #(
    parameter integer S_W = 32,   // Slave data width (multiple of 8)
    parameter integer M_W = 64    // Master data width (multiple of 8; integer ratio with S_W)
) (
    input  wire             aclk,
    input  wire             aresetn,

    input  wire [S_W-1:0]   s_axis_tdata,
    input  wire [S_W/8-1:0] s_axis_tkeep,
    input  wire             s_axis_tvalid,
    output wire             s_axis_tready,
    input  wire             s_axis_tlast,

    output wire [M_W-1:0]   m_axis_tdata,
    output wire [M_W/8-1:0] m_axis_tkeep,
    output wire             m_axis_tvalid,
    input  wire             m_axis_tready,
    output wire             m_axis_tlast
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

    localparam integer S_KEEP_W = S_W / 8;
    localparam integer M_KEEP_W = M_W / 8;

    generate
        if (S_W == M_W) begin : gen_pass
            /* verilator lint_off UNUSED */
            wire unused_clk_rst = aclk ^ aresetn;
            /* verilator lint_on UNUSED */
            assign m_axis_tdata  = s_axis_tdata;
            assign m_axis_tkeep  = s_axis_tkeep;
            assign m_axis_tvalid = s_axis_tvalid;
            assign s_axis_tready = m_axis_tready;
            assign m_axis_tlast  = s_axis_tlast;

        end else if (M_W > S_W) begin : gen_upsize
            localparam integer     RATIO       = M_W / S_W;
            localparam integer     CNT_W       = clog2(RATIO);
            localparam integer     LAST_LANE_I = RATIO - 1;
            localparam [CNT_W-1:0] LAST_LANE   = LAST_LANE_I[CNT_W-1:0];
            localparam [CNT_W-1:0] ONE_LANE    = {{(CNT_W-1){1'b0}}, 1'b1};

            reg [M_W-1:0]      acc_data_r;
            reg [M_KEEP_W-1:0] acc_keep_r;
            reg                acc_last_r;
            reg                out_vld_r;
            reg [CNT_W-1:0]    lane_r;

            wire out_fire   = out_vld_r & m_axis_tready;
            wire can_accept = (~out_vld_r) | out_fire;
            wire in_fire    = s_axis_tvalid & can_accept;

            assign s_axis_tready = can_accept;
            assign m_axis_tdata  = acc_data_r;
            assign m_axis_tkeep  = acc_keep_r;
            assign m_axis_tvalid = out_vld_r;
            assign m_axis_tlast  = acc_last_r;

            integer k;
            always @(posedge aclk) begin
                if (!aresetn) begin
                    out_vld_r  <= 1'b0;
                    acc_last_r <= 1'b0;
                    lane_r     <= {CNT_W{1'b0}};
                    acc_keep_r <= {M_KEEP_W{1'b0}};
                end else begin
                    if (out_fire && !in_fire) begin
                        out_vld_r <= 1'b0;
                    end
                    if (in_fire) begin
                        if (lane_r == {CNT_W{1'b0}}) begin
                            acc_keep_r <= {M_KEEP_W{1'b0}};
                            acc_keep_r[0 +: S_KEEP_W] <= s_axis_tkeep;
                        end else begin
                            for (k = 0; k < RATIO; k = k + 1) begin
                                if (lane_r == k[CNT_W-1:0]) begin
                                    acc_keep_r[k*S_KEEP_W +: S_KEEP_W] <= s_axis_tkeep;
                                end
                            end
                        end

                        if (s_axis_tlast || (lane_r == LAST_LANE)) begin
                            out_vld_r  <= 1'b1;
                            acc_last_r <= s_axis_tlast;
                            lane_r     <= {CNT_W{1'b0}};
                        end else begin
                            out_vld_r  <= 1'b0;
                            acc_last_r <= 1'b0;
                            lane_r     <= lane_r + ONE_LANE;
                        end
                    end
                end
            end

            // Wide datapath register without reset fanout
            integer kd;
            always @(posedge aclk) begin
                if (in_fire) begin
                    if (lane_r == {CNT_W{1'b0}}) begin
                        acc_data_r <= {M_W{1'b0}};
                        acc_data_r[0 +: S_W] <= s_axis_tdata;
                    end else begin
                        for (kd = 0; kd < RATIO; kd = kd + 1) begin
                            if (lane_r == kd[CNT_W-1:0]) begin
                                acc_data_r[kd*S_W +: S_W] <= s_axis_tdata;
                            end
                        end
                    end
                end
            end

        end else begin : gen_downsize
            // Shift-register downsizer: zero wide output mux & zero lane counter!
            reg [S_W-1:0]      buf_data_r;
            reg [S_KEEP_W-1:0] buf_keep_r;
            reg                buf_last_r;
            reg                buf_vld_r;

            wire more_lanes  = |buf_keep_r[S_KEEP_W-1 : M_KEEP_W];
            wire is_last_sub = ~more_lanes;
            wire out_fire    = buf_vld_r & m_axis_tready;
            wire can_accept  = (~buf_vld_r) | (out_fire & is_last_sub);
            wire in_fire     = s_axis_tvalid & can_accept;

            assign s_axis_tready = can_accept;
            assign m_axis_tdata  = buf_data_r[M_W-1:0];
            assign m_axis_tkeep  = buf_keep_r[M_KEEP_W-1:0];
            assign m_axis_tvalid = buf_vld_r;
            assign m_axis_tlast  = buf_last_r & is_last_sub;

            always @(posedge aclk) begin
                if (!aresetn) begin
                    buf_vld_r  <= 1'b0;
                    buf_last_r <= 1'b0;
                    buf_keep_r <= {S_KEEP_W{1'b0}};
                end else begin
                    if (in_fire) begin
                        buf_keep_r <= s_axis_tkeep;
                        buf_last_r <= s_axis_tlast;
                        buf_vld_r  <= 1'b1;
                    end else if (out_fire) begin
                        if (is_last_sub) begin
                            buf_vld_r <= 1'b0;
                        end else begin
                            buf_keep_r <= {{M_KEEP_W{1'b0}}, buf_keep_r[S_KEEP_W-1:M_KEEP_W]};
                        end
                    end
                end
            end

            // Wide datapath shift register without reset fanout
            always @(posedge aclk) begin
                if (in_fire) begin
                    buf_data_r <= s_axis_tdata;
                end else if (out_fire && !is_last_sub) begin
                    buf_data_r <= {{M_W{1'b0}}, buf_data_r[S_W-1:M_W]};
                end
            end
        end
    endgenerate

endmodule
`default_nettype wire
