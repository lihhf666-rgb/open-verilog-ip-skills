// SPDX-License-Identifier: MIT
// =============================================================================
// Module      : open_cordic
// Category    : Compute, DSP & Signal Processing
// Description : 0-DSP II=1 Fully Pipelined CORDIC Engine (Rotation & Vectoring).
//               Supports full [-pi, +pi] range via Stage-0 quadrant pre-folding:
//                 - MODE=0 (Rotation) : rotates (x_i, y_i) by angle z_i
//                   -> (K*(x*cos(z) - y*sin(z)), K*(x*sin(z) + y*cos(z)), ~0)
//                   (Set x_i=1/K, y_i=0 for direct sin/cos / NCO / DDS!)
//                 - MODE=1 (Vectoring): drives y -> 0
//                   -> (K*sqrt(x^2 + y^2), ~0, z_i + atan2(y_i, x_i))
//               Angle format: signed ANGLE_W-bit binary angle where
//               -2^(ANGLE_W-1) = -pi, +2^(ANGLE_W-2) = +pi/2, 0 = 0.
//               CORDIC gain K = prod(sqrt(1 + 2^(-2i))) ~= 1.646760258.
// Timing      : Latency = ITER + 1 cycles | II=1 | 0 DSP48 | Stallable (ce_i)
// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module open_cordic #(
    parameter integer DATA_W  = 16,  // Signed X/Y width (8..24)
    parameter integer ANGLE_W = 16,  // Signed angle width (10..24)
    parameter integer ITER    = 14,  // Microrotation iterations (4..16)
    parameter integer MODE    = 0    // 0 = Rotation (sin/cos), 1 = Vectoring (atan2/hypot)
) (
    input  wire                      clk,
    input  wire                      rst,
    input  wire                      ce_i,
    input  wire                      valid_i,
    input  wire signed [DATA_W-1:0]  x_i,
    input  wire signed [DATA_W-1:0]  y_i,
    input  wire signed [ANGLE_W-1:0] z_i,

    output wire                      valid_o,
    output wire signed [DATA_W+1:0]  x_o,    // +2 guard bits absorb CORDIC gain K (~1.647)
    output wire signed [DATA_W+1:0]  y_o,
    output wire signed [ANGLE_W-1:0] z_o
);

    localparam integer INT_W = DATA_W + 3; // Guard bits for pre-fold & gain headroom

    // Precomputed atan(2^-idx) scaled to signed 32-bit binary angle (pi = 2^31)
    function [ANGLE_W-1:0] atan_lut;
        input integer idx;
        /* verilator lint_off UNUSED */
        reg [31:0] a32;
        /* verilator lint_on UNUSED */
        begin
            case (idx)
                0:  a32 = 32'h2000_0000; // atan(2^0)  = 45.000000 deg
                1:  a32 = 32'h12E4_051E; // atan(2^-1) = 26.565051 deg
                2:  a32 = 32'h09FB_385B; // atan(2^-2) = 14.036243 deg
                3:  a32 = 32'h0511_11D4; // atan(2^-3) =  7.125016 deg
                4:  a32 = 32'h028B_0D43; // atan(2^-4) =  3.576334 deg
                5:  a32 = 32'h0145_D7E1; // atan(2^-5) =  1.789911 deg
                6:  a32 = 32'h00A2_F61E; // atan(2^-6) =  0.895174 deg
                7:  a32 = 32'h0051_7C55; // atan(2^-7) =  0.447614 deg
                8:  a32 = 32'h0028_BE53; // atan(2^-8) =  0.223811 deg
                9:  a32 = 32'h0014_5F2F; // atan(2^-9) =  0.111906 deg
                10: a32 = 32'h000A_2F98; // atan(2^-10)=  0.055953 deg
                11: a32 = 32'h0005_17CC; // atan(2^-11)=  0.027976 deg
                12: a32 = 32'h0002_8BE6; // atan(2^-12)=  0.013988 deg
                13: a32 = 32'h0001_45F3; // atan(2^-13)=  0.006994 deg
                14: a32 = 32'h0000_A2FA; // atan(2^-14)=  0.003497 deg
                15: a32 = 32'h0000_517D; // atan(2^-15)=  0.001749 deg
                default: a32 = 32'h0000_0000;
            endcase
            atan_lut = a32[31 : 32-ANGLE_W];
        end
    endfunction

    localparam [ANGLE_W-1:0] HALF_PI = {2'b01, {(ANGLE_W-2){1'b0}}};

    // Pipeline arrays: index 0 = post quadrant pre-fold, index ITER = output
    reg signed [INT_W-1:0]   xp_r [0:ITER];
    reg signed [INT_W-1:0]   yp_r [0:ITER];
    reg signed [ANGLE_W-1:0] zp_r [0:ITER];
    reg [ITER:0]             vld_r;

    // Sign-extended inputs
    wire signed [INT_W-1:0] x_ext = {{3{x_i[DATA_W-1]}}, x_i};
    wire signed [INT_W-1:0] y_ext = {{3{y_i[DATA_W-1]}}, y_i};

    // Valid pipeline (only control registers reset)
    always @(posedge clk) begin
        if (rst) begin
            vld_r <= {(ITER+1){1'b0}};
        end else if (ce_i) begin
            vld_r <= {vld_r[ITER-1:0], valid_i};
        end
    end

    // Stage 0: Full [-pi, +pi] Quadrant Pre-Folding into [-pi/2, +pi/2]
    always @(posedge clk) begin
        if (ce_i) begin
            if (MODE == 0) begin
                // Rotation mode: fold z_i based on top 2 MSBs
                case (z_i[ANGLE_W-1 : ANGLE_W-2])
                    2'b01: begin // Q2: [+pi/2, +pi) -> rotate +pi/2, z -= pi/2
                        xp_r[0] <= -y_ext;
                        yp_r[0] <=  x_ext;
                        zp_r[0] <=  z_i - $signed(HALF_PI);
                    end
                    2'b10: begin // Q3: [-pi, -pi/2) -> rotate -pi/2, z += pi/2
                        xp_r[0] <=  y_ext;
                        yp_r[0] <= -x_ext;
                        zp_r[0] <=  z_i + $signed(HALF_PI);
                    end
                    default: begin // Q1 / Q4: already in [-pi/2, +pi/2)
                        xp_r[0] <= x_ext;
                        yp_r[0] <= y_ext;
                        zp_r[0] <= z_i;
                    end
                endcase
            end else begin
                // Vectoring mode: fold x_i < 0 into right half-plane
                if (x_i[DATA_W-1]) begin
                    if (!y_i[DATA_W-1]) begin
                        // Q2 (x < 0, y >= 0): rotate -pi/2, z += pi/2
                        xp_r[0] <=  y_ext;
                        yp_r[0] <= -x_ext;
                        zp_r[0] <=  z_i + $signed(HALF_PI);
                    end else begin
                        // Q3 (x < 0, y < 0): rotate +pi/2, z -= pi/2
                        xp_r[0] <= -y_ext;
                        yp_r[0] <=  x_ext;
                        zp_r[0] <=  z_i - $signed(HALF_PI);
                    end
                end else begin
                    xp_r[0] <= x_ext;
                    yp_r[0] <= y_ext;
                    zp_r[0] <= z_i;
                end
            end
        end
    end

    // Stages 1..ITER: Pure shift-add CORDIC microrotations (0 DSPs)
    genvar st;
    generate
        for (st = 0; st < ITER; st = st + 1) begin : gen_stage
            localparam [ANGLE_W-1:0] ATAN_C = atan_lut(st);
            wire signed [INT_W-1:0] x_sh = xp_r[st] >>> st;
            wire signed [INT_W-1:0] y_sh = yp_r[st] >>> st;
            // dir_pos = 1 means counter-clockwise (+theta):
            //   Rotation : dir_pos = (z >= 0) -> !z[MSB]
            //   Vectoring: dir_pos = (y <  0) ->  y[MSB]
            wire dir_pos = (MODE == 0) ? (~zp_r[st][ANGLE_W-1]) : yp_r[st][INT_W-1];

            always @(posedge clk) begin
                if (ce_i) begin
                    if (dir_pos) begin
                        xp_r[st+1] <= xp_r[st] - y_sh;
                        yp_r[st+1] <= yp_r[st] + x_sh;
                        zp_r[st+1] <= zp_r[st] - $signed(ATAN_C);
                    end else begin
                        xp_r[st+1] <= xp_r[st] + y_sh;
                        yp_r[st+1] <= yp_r[st] - x_sh;
                        zp_r[st+1] <= zp_r[st] + $signed(ATAN_C);
                    end
                end
            end
        end
    endgenerate

    assign valid_o = vld_r[ITER];
    assign x_o     = xp_r[ITER][DATA_W+1:0];
    assign y_o     = yp_r[ITER][DATA_W+1:0];
    assign z_o     = zp_r[ITER];

endmodule
`default_nettype wire
