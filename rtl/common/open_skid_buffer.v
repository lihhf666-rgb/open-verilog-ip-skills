// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_skid_buffer
// Category    : Stream, Bus & Protocol Algebra
// Description : 2-Entry Full-Throughput Valid-Ready Skid Buffer (Register Slice).
//               Cuts BOTH forward (valid/data) and backward (ready) timing paths
//               with zero bubbles under continuous or random backpressure.
// Timing      : Latency = 1 cycle | Throughput = 100% (II=1) | 0 comb I/O paths
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================

`timescale 1ns / 1ps
`default_nettype none

module open_skid_buffer #(
    parameter integer DATA_W = 32
) (
    input  wire              clk,
    input  wire              rst,

    input  wire              s_valid_i,
    output wire              s_ready_o,
    input  wire [DATA_W-1:0] s_data_i,

    output wire              m_valid_o,
    input  wire              m_ready_i,
    output wire [DATA_W-1:0] m_data_o
);

    reg              m_valid_r;
    reg [DATA_W-1:0] m_data_r;

    reg              skid_valid_r;
    reg [DATA_W-1:0] skid_data_r;

    wire             s_ready_w;

    // Pure registered ready output -> completely cuts downstream-to-upstream combinational path
    assign s_ready_w = ~skid_valid_r;
    assign s_ready_o = s_ready_w;
    assign m_valid_o = m_valid_r;
    assign m_data_o  = m_data_r;

    // Control path (synchronous reset)
    always @(posedge clk) begin
        if (rst) begin
            m_valid_r    <= 1'b0;
            skid_valid_r <= 1'b0;
        end else begin
            if (m_valid_r && !m_ready_i) begin
                // Downstream stalled: capture incoming beat into skid slot if available
                if (s_valid_i && s_ready_w) begin
                    skid_valid_r <= 1'b1;
                end
            end else begin
                // Downstream ready (or output currently empty): advance skid or upstream
                if (skid_valid_r) begin
                    m_valid_r    <= 1'b1;
                    skid_valid_r <= 1'b0;
                end else begin
                    m_valid_r    <= s_valid_i;
                end
            end
        end
    end

    // Data path (no reset -> lower fanout & higher Fmax)
    always @(posedge clk) begin
        if (m_valid_r && !m_ready_i) begin
            if (s_valid_i && s_ready_w) begin
                skid_data_r <= s_data_i;
            end
        end else begin
            if (skid_valid_r) begin
                m_data_r <= skid_data_r;
            end else if (s_valid_i) begin
                m_data_r <= s_data_i;
            end
        end
    end

endmodule

`default_nettype wire
