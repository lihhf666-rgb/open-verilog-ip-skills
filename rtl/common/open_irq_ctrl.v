// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_irq_ctrl
// Category    : Pipeline, Timing & Control / Peripherals
// Description : Parameterized FPGA Interrupt Controller (axi_intc core).
//               - Per-channel selectable trigger: level-high (0) or rising-edge (1).
//               - Sticky pending status with Write-1-to-Clear (ack_i) and atomic
//                 simultaneous set-priority (new trigger beats ack on same cycle).
//               - Per-channel enable mask, registered aggregate irq_o, and
//                 lowest-index priority-encoded irq_id_o.
// Timing      : 1-cycle registered irq_o / pending_o | Supports NUM_IRQ >= 1
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_irq_ctrl #(
    parameter integer NUM_IRQ = 8, // >= 1
    parameter integer ID_W    = 3  // >= ceil(log2(NUM_IRQ)), at least 1
) (
    input  wire               clk,
    input  wire               rst,
    input  wire [NUM_IRQ-1:0] irq_src_i,   // Synchronous interrupt sources
    input  wire [NUM_IRQ-1:0] trig_edge_i, // 0 = level-high, 1 = rising-edge
    input  wire [NUM_IRQ-1:0] en_i,        // Per-IRQ enable mask
    input  wire [NUM_IRQ-1:0] ack_i,       // Write-1-to-Clear pending bits

    output reg  [NUM_IRQ-1:0] pending_o,
    output wire [NUM_IRQ-1:0] active_o,
    output reg                irq_o,
    output reg  [ID_W-1:0]    irq_id_o
);

    reg [NUM_IRQ-1:0] prev_src_r;
    wire [NUM_IRQ-1:0] rise_det = irq_src_i & (~prev_src_r);
    wire [NUM_IRQ-1:0] trig_ev  = (trig_edge_i & rise_det) | ((~trig_edge_i) & irq_src_i);
    wire [NUM_IRQ-1:0] next_pend = (pending_o & (~ack_i)) | trig_ev;
    wire [NUM_IRQ-1:0] next_act  = next_pend & en_i;

    reg [ID_W-1:0] prio_id_c;
    integer k;
    always @(*) begin
        prio_id_c = {ID_W{1'b0}};
        for (k = NUM_IRQ - 1; k >= 0; k = k - 1) begin
            if (next_act[k]) begin
                prio_id_c = k[ID_W-1:0];
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            prev_src_r <= {NUM_IRQ{1'b0}};
            pending_o  <= {NUM_IRQ{1'b0}};
            irq_o      <= 1'b0;
            irq_id_o   <= {ID_W{1'b0}};
        end else begin
            prev_src_r <= irq_src_i;
            pending_o  <= next_pend;
            irq_o      <= |next_act;
            irq_id_o   <= prio_id_c;
        end
    end

    assign active_o = pending_o & en_i;

endmodule
`default_nettype wire
