// =============================================================================
// Module      : module_template
// Description : Pure Verilog-2001 industrial RTL template (ASIC/Vivado/Verilator clean)
// Standard    : IEEE 1364-2001 (No SystemVerilog constructs)
// Clock/Reset : Single clock domain, synchronous active-high reset (control path only)
// Protocol    : Standard AXI-Stream (Valid-Ready, zero combinational valid->ready loop)
// Latency     : 1 cycle (registered output)
// =============================================================================

`timescale 1ns / 1ps
`default_nettype none

module module_template #(
    parameter integer DATA_W = 32,
    parameter integer CNT_W  = 16
) (
    input  wire              clk,
    input  wire              rst,

    // Slave AXI-Stream input
    input  wire [DATA_W-1:0] s_axis_tdata,
    input  wire              s_axis_tvalid,
    output wire              s_axis_tready,

    // Master AXI-Stream output
    output reg  [DATA_W-1:0] m_axis_tdata,
    output reg               m_axis_tvalid,
    input  wire              m_axis_tready,

    // Status counter
    output wire [CNT_W-1:0]  beat_cnt_o
);

    // -------------------------------------------------------------------------
    // Local Parameters (explicit width to pass Verilator -Wall cleanly)
    // -------------------------------------------------------------------------
    localparam [CNT_W-1:0] CNT_ZERO = {CNT_W{1'b0}};
    localparam [CNT_W-1:0] CNT_ONE  = {{(CNT_W-1){1'b0}}, 1'b1};

    localparam [1:0] ST_IDLE = 2'd0;
    localparam [1:0] ST_BUSY = 2'd1;

    // -------------------------------------------------------------------------
    // Internal Registers & Wires
    // -------------------------------------------------------------------------
    reg [1:0]       state_r;
    reg [1:0]       state_next;
    reg [CNT_W-1:0] beat_cnt_r;

    wire            in_fire;
    wire            out_fire;

    // -------------------------------------------------------------------------
    // Handshake Logic
    // -------------------------------------------------------------------------
    // Ready when output register is empty or downstream accepts current beat
    assign s_axis_tready = (~m_axis_tvalid) | m_axis_tready;
    assign in_fire       = s_axis_tvalid & s_axis_tready;
    assign out_fire      = m_axis_tvalid & m_axis_tready;
    assign beat_cnt_o    = beat_cnt_r;

    // -------------------------------------------------------------------------
    // Combinational Next-State Logic (Default assignments prevent latches)
    // -------------------------------------------------------------------------
    always @(*) begin
        state_next = state_r;
        case (state_r)
            ST_IDLE: begin
                if (in_fire) begin
                    state_next = ST_BUSY;
                end
            end
            ST_BUSY: begin
                if (out_fire && !in_fire) begin
                    state_next = ST_IDLE;
                end
            end
            default: begin
                state_next = ST_IDLE;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // Sequential Control Path (Synchronous Reset)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            state_r       <= ST_IDLE;
            m_axis_tvalid <= 1'b0;
            beat_cnt_r    <= CNT_ZERO;
        end else begin
            state_r <= state_next;

            if (s_axis_tready) begin
                m_axis_tvalid <= s_axis_tvalid;
            end

            if (out_fire) begin
                beat_cnt_r <= beat_cnt_r + CNT_ONE;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Sequential Data Path (No Reset -> Lower Fanout & Higher Fmax on FPGA/ASIC)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (in_fire) begin
            m_axis_tdata <= s_axis_tdata;
        end
    end

endmodule

`default_nettype wire
