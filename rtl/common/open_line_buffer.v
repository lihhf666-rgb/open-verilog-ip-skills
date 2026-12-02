// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_line_buffer
// Category    : Memory & Buffering (Video / ISP / Conv2D)
// Description : Parameterized 3x3 Sliding Window Line Buffer for AXI4-Stream
//               Video (UG934: TUSER = Start-of-Frame SOF, TLAST = End-of-Line EOL).
//               Uses 2 BRAM-inferable line memories + 3x3 register tap array,
//               full stall/backpressure support (II=1), and clean top/left border
//               pixel replication (prevents stale previous-frame leakage on rows 0..1).
//               Window layout (m_win_flat_o):
//                 row 0 (y-2): [0*W+:W]=p00, [1*W+:W]=p01, [2*W+:W]=p02
//                 row 1 (y-1): [3*W+:W]=p10, [4*W+:W]=p11, [5*W+:W]=p12
//                 row 2 (y  ): [6*W+:W]=p20, [7*W+:W]=p21, [8*W+:W]=p22
// Timing      : Latency = 2 cycles | Throughput = 1 pixel/cycle (II=1)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_line_buffer #(
    parameter integer DATA_W    = 8,
    parameter integer ADDR_W    = 10,     // Max line width = 2**ADDR_W
    parameter         RAM_STYLE = "block"
) (
    input  wire                  aclk,
    input  wire                  aresetn,

    // AXI4-Stream Video Slave (TUSER = SOF, TLAST = EOL)
    input  wire [DATA_W-1:0]     s_axis_tdata,
    input  wire                  s_axis_tvalid,
    output wire                  s_axis_tready,
    input  wire                  s_axis_tuser,
    input  wire                  s_axis_tlast,

    // Synchronized 3x3 Window Master Stream
    output wire [9*DATA_W-1:0]   m_win_flat_o,
    output wire [ADDR_W-1:0]     m_col_o,
    output wire [ADDR_W-1:0]     m_row_o,
    output wire                  m_axis_tvalid,
    input  wire                  m_axis_tready,
    output wire                  m_axis_tuser,
    output wire                  m_axis_tlast
);

    localparam integer      MAX_W = (1 << ADDR_W);
    localparam [ADDR_W-1:0] ZERO_A = {ADDR_W{1'b0}};
    localparam [ADDR_W-1:0] ONE_A  = {{(ADDR_W-1){1'b0}}, 1'b1};

    reg  m_vld_r;
    wire pipe_en       = (~m_vld_r) | m_axis_tready;
    wire in_fire       = s_axis_tvalid & pipe_en;
    assign s_axis_tready = pipe_en;

    // Input coordinates (auto-reset to 0,0 on SOF)
    reg  [ADDR_W-1:0] col_r;
    reg  [ADDR_W-1:0] row_r;
    wire [ADDR_W-1:0] cur_col_w = s_axis_tuser ? ZERO_A : col_r;
    wire [ADDR_W-1:0] cur_row_w = s_axis_tuser ? ZERO_A : row_r;

    (* ram_style = RAM_STYLE *)
    reg [DATA_W-1:0] lb0_mem [0:MAX_W-1]; // Holds row y-1
    (* ram_style = RAM_STYLE *)
    reg [DATA_W-1:0] lb1_mem [0:MAX_W-1]; // Holds row y-2

    reg [DATA_W-1:0] lb0_rd_r;
    reg [DATA_W-1:0] lb1_rd_r;
    reg [DATA_W-1:0] px_d1_r;
    reg              vld_d1_r;
    reg              sof_d1_r;
    reg              eol_d1_r;
    reg [ADDR_W-1:0] col_d1_r;
    reg [ADDR_W-1:0] row_d1_r;

    // Stage 1: Simultaneous BRAM read-before-write + pipeline metadata capture
    always @(posedge aclk) begin
        if (in_fire) begin
            lb0_rd_r           <= lb0_mem[cur_col_w];
            lb1_rd_r           <= lb1_mem[cur_col_w];
            lb0_mem[cur_col_w] <= s_axis_tdata;
            lb1_mem[cur_col_w] <= lb0_mem[cur_col_w];
            px_d1_r            <= s_axis_tdata;
            sof_d1_r           <= s_axis_tuser;
            eol_d1_r           <= s_axis_tlast;
            col_d1_r           <= cur_col_w;
            row_d1_r           <= cur_row_w;
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            col_r    <= ZERO_A;
            row_r    <= ZERO_A;
            vld_d1_r <= 1'b0;
        end else if (pipe_en) begin
            vld_d1_r <= s_axis_tvalid;
            if (s_axis_tvalid) begin
                if (s_axis_tlast) begin
                    col_r <= ZERO_A;
                    row_r <= cur_row_w + ONE_A;
                end else begin
                    col_r <= cur_col_w + ONE_A;
                    row_r <= cur_row_w;
                end
            end
        end
    end

    // Top-border replication (prevents stale previous-frame lines on row 0 and row 1)
    wire [DATA_W-1:0] col_y2_w = (row_d1_r == ZERO_A) ? px_d1_r  :
                                 (row_d1_r == ONE_A)  ? lb0_rd_r : lb1_rd_r;
    wire [DATA_W-1:0] col_y1_w = (row_d1_r == ZERO_A) ? px_d1_r  : lb0_rd_r;
    wire [DATA_W-1:0] col_y0_w = px_d1_r;

    // Stage 2: 3x3 horizontal shift registers with left-border replication on col==0
    reg [DATA_W-1:0] r0_0, r0_1, r0_2;
    reg [DATA_W-1:0] r1_0, r1_1, r1_2;
    reg [DATA_W-1:0] r2_0, r2_1, r2_2;
    reg              m_sof_r;
    reg              m_eol_r;
    reg [ADDR_W-1:0] m_col_r;
    reg [ADDR_W-1:0] m_row_r;

    always @(posedge aclk) begin
        if (!aresetn) begin
            m_vld_r <= 1'b0;
            m_sof_r <= 1'b0;
            m_eol_r <= 1'b0;
            m_col_r <= ZERO_A;
            m_row_r <= ZERO_A;
        end else if (pipe_en) begin
            m_vld_r <= vld_d1_r;
            if (vld_d1_r) begin
                m_sof_r <= sof_d1_r;
                m_eol_r <= eol_d1_r;
                m_col_r <= col_d1_r;
                m_row_r <= row_d1_r;
            end
        end
    end

    always @(posedge aclk) begin
        if (pipe_en && vld_d1_r) begin
            r0_2 <= col_y2_w;
            r1_2 <= col_y1_w;
            r2_2 <= col_y0_w;
            if (col_d1_r == ZERO_A) begin
                r0_1 <= col_y2_w; r0_0 <= col_y2_w;
                r1_1 <= col_y1_w; r1_0 <= col_y1_w;
                r2_1 <= col_y0_w; r2_0 <= col_y0_w;
            end else begin
                r0_1 <= r0_2; r0_0 <= r0_1;
                r1_1 <= r1_2; r1_0 <= r1_1;
                r2_1 <= r2_2; r2_0 <= r2_1;
            end
        end
    end

    assign m_axis_tvalid = m_vld_r;
    assign m_axis_tuser  = m_sof_r;
    assign m_axis_tlast  = m_eol_r;
    assign m_col_o       = m_col_r;
    assign m_row_o       = m_row_r;
    assign m_win_flat_o  = {r2_2, r2_1, r2_0,
                            r1_2, r1_1, r1_0,
                            r0_2, r0_1, r0_0};

endmodule
`default_nettype wire
