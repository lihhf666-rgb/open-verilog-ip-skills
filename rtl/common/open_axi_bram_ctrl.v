// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_axi_bram_ctrl
// Category    : Memory, FIFO & Buffering / Bus & DMA
// Description : AXI4-Full Burst Controller for Synchronous BRAM.
//               Composes open_tdp_ram (Port A = AXI Write, Port B = AXI Read)
//               for simultaneous independent read & write bursts at II=1.
//               Supports FIXED (2'b00), INCR (2'b01), and WRAP (2'b10) bursts,
//               per-byte WSTRB write enables, exact RLAST, and SLVERR on
//               reserved burst encoding (2'b11).
// Timing      : Simultaneous II=1 write & read streaming | True BRAM inference
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_axi_bram_ctrl #(
    parameter integer ADDR_W    = 14,       // Byte address width (e.g. 14 = 16 KiB)
    parameter integer DATA_W    = 32,       // 32, 64, 128
    parameter integer ID_W      = 4,
    parameter         RAM_STYLE = "block"
) (
    input  wire                aclk,
    input  wire                aresetn,

    // AXI4 Write Address
    input  wire [ID_W-1:0]     s_axi_awid,
    input  wire [ADDR_W-1:0]   s_axi_awaddr,
    input  wire [7:0]          s_axi_awlen,
    input  wire [2:0]          s_axi_awsize,
    input  wire [1:0]          s_axi_awburst,
    input  wire                s_axi_awvalid,
    output wire                s_axi_awready,

    // AXI4 Write Data
    input  wire [DATA_W-1:0]   s_axi_wdata,
    input  wire [DATA_W/8-1:0] s_axi_wstrb,
    input  wire                s_axi_wlast,
    input  wire                s_axi_wvalid,
    output wire                s_axi_wready,

    // AXI4 Write Response
    output wire [ID_W-1:0]     s_axi_bid,
    output wire [1:0]          s_axi_bresp,
    output wire                s_axi_bvalid,
    input  wire                s_axi_bready,

    // AXI4 Read Address
    input  wire [ID_W-1:0]     s_axi_arid,
    input  wire [ADDR_W-1:0]   s_axi_araddr,
    input  wire [7:0]          s_axi_arlen,
    input  wire [2:0]          s_axi_arsize,
    input  wire [1:0]          s_axi_arburst,
    input  wire                s_axi_arvalid,
    output wire                s_axi_arready,

    // AXI4 Read Data
    output wire [ID_W-1:0]     s_axi_rid,
    output wire [DATA_W-1:0]   s_axi_rdata,
    output wire [1:0]          s_axi_rresp,
    output wire                s_axi_rlast,
    output wire                s_axi_rvalid,
    input  wire                s_axi_rready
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

    localparam integer STRB_W   = DATA_W / 8;
    localparam integer BYTE_LSB = (STRB_W <= 1) ? 0 : clog2(STRB_W);
    localparam integer MEM_AW   = ADDR_W - BYTE_LSB;

    // Next word-address calculator supporting FIXED (00), INCR (01), WRAP (10)
    function [MEM_AW-1:0] calc_next_waddr;
        input [MEM_AW-1:0] cur_addr;
        input [1:0]        burst_type;
        input [7:0]        wrap_mask;
        reg   [MEM_AW-1:0] inc_addr;
        reg   [MEM_AW-1:0] mask_ext;
        integer            mb;
        begin
            inc_addr = cur_addr + {{(MEM_AW-1){1'b0}}, 1'b1};
            mask_ext = {MEM_AW{1'b0}};
            for (mb = 0; mb < MEM_AW; mb = mb + 1) begin
                if (mb < 8) begin
                    mask_ext[mb] = wrap_mask[mb];
                end
            end
            if (burst_type == 2'b00) begin
                calc_next_waddr = cur_addr;
            end else if (burst_type == 2'b10) begin
                calc_next_waddr = (cur_addr & (~mask_ext)) | (inc_addr & mask_ext);
            end else begin
                calc_next_waddr = inc_addr;
            end
        end
    endfunction

    // -------------------------------------------------------------------------
    // 1. Write Path FSM (Port A of open_tdp_ram)
    // -------------------------------------------------------------------------
    localparam [1:0] W_IDLE = 2'd0;
    localparam [1:0] W_DATA = 2'd1;
    localparam [1:0] W_RESP = 2'd2;

    reg [1:0]        w_state_r;
    reg [ID_W-1:0]   w_id_r;
    reg [MEM_AW-1:0] w_addr_r;
    reg [7:0]        w_rem_r;
    reg [7:0]        w_wrap_r;
    reg [1:0]        w_burst_r;
    reg [1:0]        w_resp_r;

    assign s_axi_awready = (w_state_r == W_IDLE);
    assign s_axi_wready  = (w_state_r == W_DATA);
    assign s_axi_bvalid  = (w_state_r == W_RESP);
    assign s_axi_bid     = w_id_r;
    assign s_axi_bresp   = w_resp_r;

    wire aw_fire = s_axi_awvalid & s_axi_awready;
    wire w_fire  = s_axi_wvalid  & s_axi_wready;
    wire b_fire  = s_axi_bvalid  & s_axi_bready;

    always @(posedge aclk) begin
        if (!aresetn) begin
            w_state_r <= W_IDLE;
        end else begin
            case (w_state_r)
                W_IDLE: begin
                    if (aw_fire) begin
                        w_state_r <= W_DATA;
                    end
                end
                W_DATA: begin
                    if (w_fire && ((w_rem_r == 8'd0) || s_axi_wlast)) begin
                        w_state_r <= W_RESP;
                    end
                end
                W_RESP: begin
                    if (b_fire) begin
                        w_state_r <= W_IDLE;
                    end
                end
                default: begin
                    w_state_r <= W_IDLE;
                end
            endcase
        end
    end

    // Datapath registers (no reset fanout)
    always @(posedge aclk) begin
        if (aw_fire) begin
            w_id_r    <= s_axi_awid;
            w_addr_r  <= s_axi_awaddr[ADDR_W-1 : BYTE_LSB];
            w_rem_r   <= s_axi_awlen;
            w_wrap_r  <= s_axi_awlen;
            w_burst_r <= s_axi_awburst;
            w_resp_r  <= (s_axi_awburst == 2'b11) ? 2'b10 : 2'b00; // SLVERR on reserved burst
        end else if (w_fire) begin
            w_addr_r <= calc_next_waddr(w_addr_r, w_burst_r, w_wrap_r);
            if (w_rem_r != 8'd0) begin
                w_rem_r <= w_rem_r - 8'd1;
            end
        end
    end

    wire [STRB_W-1:0] ram_wea = (w_fire && (w_resp_r == 2'b00)) ? s_axi_wstrb : {STRB_W{1'b0}};

    // -------------------------------------------------------------------------
    // 2. Read Path FSM (Port B of open_tdp_ram, 0-bubble II=1 with skid hold)
    // -------------------------------------------------------------------------
    reg              r_act_r;
    reg [ID_W-1:0]   r_id_r;
    reg [MEM_AW-1:0] r_addr_r;
    reg [7:0]        r_rem_r;
    reg [7:0]        r_wrap_r;
    reg [1:0]        r_burst_r;
    reg [1:0]        r_resp_r;

    // Output pipeline stage + 1-entry stall hold for synchronous BRAM read
    reg              r_out_vld_r;
    reg              r_out_last_r;
    reg [ID_W-1:0]   r_out_id_r;
    reg [1:0]        r_out_resp_r;
    reg              r_hold_vld_r;
    reg [DATA_W-1:0] r_hold_data_r;

    wire r_out_accept = (~r_out_vld_r) | s_axi_rready;
    assign s_axi_arready = (~r_act_r) & r_out_accept;
    wire ar_fire = s_axi_arvalid & s_axi_arready;

    // Issue BRAM read whenever advancing into a new beat (ar_fire or continuing burst)
    wire ram_enb_w = ar_fire | (r_act_r & r_out_accept);
    wire [MEM_AW-1:0] ram_addrb_w = ar_fire ? s_axi_araddr[ADDR_W-1 : BYTE_LSB] : r_addr_r;

    wire [DATA_W-1:0] ram_doutb;

    always @(posedge aclk) begin
        if (!aresetn) begin
            r_act_r      <= 1'b0;
            r_out_vld_r  <= 1'b0;
            r_out_last_r <= 1'b0;
            r_hold_vld_r <= 1'b0;
        end else begin
            // Capture BRAM output if downstream stalls while r_out_vld_r is already active
            if (r_out_vld_r && !s_axi_rready && !r_hold_vld_r) begin
                r_hold_vld_r  <= 1'b1;
                r_hold_data_r <= ram_doutb;
            end else if (s_axi_rready) begin
                r_hold_vld_r <= 1'b0;
            end

            if (r_out_accept) begin
                if (ar_fire) begin
                    r_out_vld_r  <= 1'b1;
                    r_out_last_r <= (s_axi_arlen == 8'd0);
                    r_out_id_r   <= s_axi_arid;
                    r_out_resp_r <= (s_axi_arburst == 2'b11) ? 2'b10 : 2'b00;
                    r_act_r      <= (s_axi_arlen != 8'd0);
                end else if (r_act_r) begin
                    r_out_vld_r  <= 1'b1;
                    r_out_last_r <= (r_rem_r == 8'd0);
                    r_out_id_r   <= r_id_r;
                    r_out_resp_r <= r_resp_r;
                    r_act_r      <= (r_rem_r != 8'd0);
                end else begin
                    r_out_vld_r  <= 1'b0;
                    r_out_last_r <= 1'b0;
                end
            end
        end
    end

    always @(posedge aclk) begin
        if (ar_fire) begin
            r_id_r    <= s_axi_arid;
            r_addr_r  <= calc_next_waddr(s_axi_araddr[ADDR_W-1 : BYTE_LSB], s_axi_arburst, s_axi_arlen);
            r_rem_r   <= (s_axi_arlen != 8'd0) ? (s_axi_arlen - 8'd1) : 8'd0;
            r_wrap_r  <= s_axi_arlen;
            r_burst_r <= s_axi_arburst;
            r_resp_r  <= (s_axi_arburst == 2'b11) ? 2'b10 : 2'b00;
        end else if (r_act_r && r_out_accept) begin
            r_addr_r <= calc_next_waddr(r_addr_r, r_burst_r, r_wrap_r);
            if (r_rem_r != 8'd0) begin
                r_rem_r <= r_rem_r - 8'd1;
            end
        end
    end

    assign s_axi_rvalid = r_out_vld_r;
    assign s_axi_rlast  = r_out_last_r;
    assign s_axi_rid    = r_out_id_r;
    assign s_axi_rresp  = r_out_resp_r;
    assign s_axi_rdata  = r_hold_vld_r ? r_hold_data_r : ram_doutb;

    // -------------------------------------------------------------------------
    // 3. True Dual-Port Synchronous BRAM Instance (open_tdp_ram)
    // -------------------------------------------------------------------------
    /* verilator lint_off UNUSED */
    wire [DATA_W-1:0] ram_douta_unused;
    /* verilator lint_on UNUSED */

    open_tdp_ram #(
        .NUM_COL   (STRB_W),
        .COL_W     (8),
        .ADDR_W    (MEM_AW),
        .RAM_STYLE (RAM_STYLE),
        .OUT_REG   (0)
    ) u_bram (
        .clka    (aclk),
        .ena_i   (w_fire),
        .wea_i   (ram_wea),
        .addra_i (w_addr_r),
        .dina_i  (s_axi_wdata),
        .douta_o (ram_douta_unused),
        .clkb    (aclk),
        .enb_i   (ram_enb_w),
        .web_i   ({STRB_W{1'b0}}),
        .addrb_i (ram_addrb_w),
        .dinb_i  ({DATA_W{1'b0}}),
        .doutb_o (ram_doutb)
    );

    /* verilator lint_off UNUSED */
    wire unused_misc = (|s_axi_awsize) ^ (|s_axi_arsize) ^
                       (|s_axi_awaddr[BYTE_LSB-1:0]) ^ (|s_axi_araddr[BYTE_LSB-1:0]);
    /* verilator lint_on UNUSED */

endmodule
`default_nettype wire
