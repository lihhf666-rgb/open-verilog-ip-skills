`timescale 1ns / 1ps
`default_nettype none

// =============================================================================
// Template : 4-State ModelSim / Icarus Verilog Testbench (Pure Verilog-2001)
// Checks   :
//   1. Active X injection on data & sideband ports during reset and valid==0
//   2. Strict 4-state (=== / ^sig === 1'bx) assertions on control & valid outputs
//   3. Mid-flight synchronous hard reset recovery while pipeline is busy
//   4. Machine-readable summary banner for scripts/run_modelsim.py
// =============================================================================
module tb_example_4state;

    localparam integer DATA_W = 32;

    reg               clk;
    reg               rst;
    reg               s_valid;
    wire              s_ready;
    reg  [DATA_W-1:0] s_data;
    wire              m_valid;
    reg               m_ready;
    wire [DATA_W-1:0] m_data;

    integer cyc_cnt;
    integer x_violations;
    integer mismatches;
    integer checked;

    open_skid_buffer #(
        .DATA_W (DATA_W)
    ) u_dut (
        .clk       (clk),
        .rst       (rst),
        .s_valid_i (s_valid),
        .s_ready_o (s_ready),
        .s_data_i  (s_data),
        .m_valid_o (m_valid),
        .m_ready_i (m_ready),
        .m_data_o  (m_data)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 4-state continuous monitor: never allow X/Z on control or valid payload
    always @(posedge clk) begin
        if (rst === 1'b0) begin
            cyc_cnt = cyc_cnt + 1;

            if ((s_ready === 1'bx) || (s_ready === 1'bz) ||
                (m_valid === 1'bx) || (m_valid === 1'bz)) begin
                x_violations = x_violations + 1;
                $display("[X_VIOLATION] cyc=%0d s_ready=%b m_valid=%b", cyc_cnt, s_ready, m_valid);
            end

            if (m_valid === 1'b1) begin
                if (^m_data === 1'bx) begin
                    x_violations = x_violations + 1;
                    $display("[X_VIOLATION] cyc=%0d m_data=%h", cyc_cnt, m_data);
                end
            end
        end
    end

    task drive_idle_x;
        begin
            s_valid = 1'b0;
            s_data  = {DATA_W{1'bx}}; // Active X injection on idle bubble cycles
        end
    endtask

    initial begin
        rst          = 1'b1;
        m_ready      = 1'b0;
        cyc_cnt      = 0;
        x_violations = 0;
        mismatches   = 0;
        checked      = 0;
        drive_idle_x;

        // 1. Hold reset with X on data ports
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst     = 1'b0;
        m_ready = 1'b0; // Downstream stalled initially

        // 2. Drive valid data while stalled, then release backpressure
        @(negedge clk);
        s_valid = 1'b1;
        s_data  = 32'hA5A5_0001;
        @(posedge clk);

        @(negedge clk);
        drive_idle_x;
        @(posedge clk); // m_valid should hold 0xA5A5_0001 while m_ready=0

        @(negedge clk);
        m_ready = 1'b1;
        #1;
        if ((m_valid !== 1'b1) || (m_data !== 32'hA5A5_0001)) begin
            mismatches = mismatches + 1;
            $display("[MISMATCH] got valid=%b data=%h exp=1/A5A50001", m_valid, m_data);
        end
        checked = checked + 1;
        @(posedge clk);

        // 3. Mid-flight hard reset while busy, followed by clean recovery
        @(negedge clk);
        s_valid = 1'b1;
        s_data  = 32'hDEAD_BEEF;
        m_ready = 1'b0;
        @(posedge clk);

        @(negedge clk);
        rst = 1'b1;
        drive_idle_x;
        repeat (3) @(posedge clk);

        @(negedge clk);
        rst     = 1'b0;
        m_ready = 1'b1;
        s_valid = 1'b1;
        s_data  = 32'h1234_5678;
        @(posedge clk);

        @(negedge clk);
        drive_idle_x;
        #1;
        if ((m_valid !== 1'b1) || (m_data !== 32'h1234_5678)) begin
            mismatches = mismatches + 1;
            $display("[MISMATCH] post-reset got valid=%b data=%h exp=1/12345678", m_valid, m_data);
        end
        checked = checked + 1;
        @(posedge clk);

        repeat (3) @(posedge clk);

        if ((x_violations == 0) && (mismatches == 0) && (checked == 2)) begin
            $display("[MODELSIM PASS] Checked=%0d PostReset=1 X_Violations=0 Mismatches=0", checked);
        end else begin
            $display("[MODELSIM FAIL] Checked=%0d X_Violations=%0d Mismatches=%0d",
                     checked, x_violations, mismatches);
        end
        $finish;
    end

endmodule

`default_nettype wire
