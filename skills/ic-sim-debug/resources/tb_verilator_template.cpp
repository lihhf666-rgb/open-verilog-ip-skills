// =============================================================================
// Universal Verilator C++ Testbench Template for Dual-Input Blocking AXI-Stream IP
// Usage: Copy to sim/tb_<ip>.cpp, adapt port names & golden format,
//        then run via:
//        python skills/ic-sim-debug/scripts/run_verilator_cpp.py
// =============================================================================
#include <verilated.h>
#include <verilated_cov.h>
#include "V<TOP_MODULE>.h"

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

struct GoldenEntry {
    uint32_t idx;
    uint32_t a;
    uint32_t b;
    uint32_t tuser;
    uint32_t tdata;
};

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    // 1. Load stimulus, flow-control, and reference golden log (relative to project root or CLI args)
    const std::string vec_path    = (argc > 1) ? argv[1] : "stim/vecs.hex";
    const std::string ctrl_path   = (argc > 2) ? argv[2] : "stim/ctrl.hex";
    const std::string golden_path = (argc > 3) ? argv[3] : "golden/ref.log";

    std::vector<uint32_t> vecs;
    std::vector<uint32_t> ctrls;
    std::vector<GoldenEntry> golden;

    {
        std::ifstream fv(vec_path);
        if (!fv) { std::cerr << "Cannot open " << vec_path << "\n"; return 2; }
        std::string line;
        while (std::getline(fv, line)) {
            if (!line.empty()) vecs.push_back(std::stoul(line, nullptr, 16));
        }
    }
    {
        std::ifstream fc(ctrl_path);
        if (!fc) { std::cerr << "Cannot open " << ctrl_path << "\n"; return 2; }
        std::string line;
        while (std::getline(fc, line)) {
            if (!line.empty()) ctrls.push_back(std::stoul(line, nullptr, 16));
        }
    }
    {
        std::ifstream fg(golden_path);
        if (!fg) { std::cerr << "Cannot open " << golden_path << "\n"; return 2; }
        std::string line;
        while (std::getline(fg, line)) {
            if (line.empty()) continue;
            GoldenEntry g{};
            if (std::sscanf(line.c_str(), "%u %x %x %x %x", &g.idx, &g.a, &g.b, &g.tuser, &g.tdata) == 5) {
                golden.push_back(g);
            }
        }
    }

    const size_t N_VECS = golden.size();
    auto* dut = new V<TOP_MODULE>();

    // Helper: 1 falling-edge settle -> pre-posedge handshake capture -> rising-edge tick
    dut->aclk             = 0;
    dut->aresetn          = 0;
    dut->s_axis_a_tvalid  = 0;
    dut->s_axis_a_tdata   = 0;
    dut->s_axis_b_tvalid  = 0;
    dut->s_axis_b_tdata   = 0;
    dut->m_axis_out_tready = 0;
    dut->eval();

    auto step_clk = [&]() {
        dut->eval();
        dut->aclk = 1; dut->eval();
        dut->aclk = 0; dut->eval();
    };

    // Reset for 6 cycles
    for (int i = 0; i < 6; ++i) step_clk();
    dut->aresetn = 1;
    for (int i = 0; i < 4; ++i) step_clk();

    size_t idx_a = 0, idx_b = 0, out_cnt = 0;
    int first_in_cyc = -1, first_out_cyc = -1;
    size_t errors = 0;
    const size_t MAX_CYC = 80000;

    auto t0 = std::chrono::high_resolution_clock::now();
    size_t cyc = 0;
    for (; cyc < MAX_CYC && out_cnt < N_VECS; ++cyc) {
        uint32_t cb = (cyc < ctrls.size()) ? ctrls[cyc] : 0x7u;

        // AXI-Stream valid-stable driving (only assert new beat when not currently holding valid)
        if (idx_a < N_VECS) {
            if (!dut->s_axis_a_tvalid && (cb & 1u)) {
                dut->s_axis_a_tvalid = 1;
                dut->s_axis_a_tdata  = (vecs[idx_a] >> 16) & 0xFFFFu;
            }
        } else {
            dut->s_axis_a_tvalid = 0;
        }

        if (idx_b < N_VECS) {
            if (!dut->s_axis_b_tvalid && ((cb >> 1) & 1u)) {
                dut->s_axis_b_tvalid = 1;
                dut->s_axis_b_tdata  = vecs[idx_b] & 0xFFFFu;
            }
        } else {
            dut->s_axis_b_tvalid = 0;
        }

        dut->m_axis_out_tready = (cb >> 2) & 1u;

        // Settle combinational tready/tvalid BEFORE posedge!
        dut->eval();
        bool a_fire   = dut->s_axis_a_tvalid  && dut->s_axis_a_tready;
        bool b_fire   = dut->s_axis_b_tvalid  && dut->s_axis_b_tready;
        bool out_fire = dut->m_axis_out_tvalid && dut->m_axis_out_tready;
        uint32_t got_tuser = dut->m_axis_out_tuser & 0x1u;
        uint32_t got_tdata = dut->m_axis_out_tdata;

        // Rising edge + falling edge
        step_clk();

        if (a_fire && b_fire && first_in_cyc < 0) first_in_cyc = static_cast<int>(cyc);
        if (a_fire) { ++idx_a; dut->s_axis_a_tvalid = 0; }
        if (b_fire) { ++idx_b; dut->s_axis_b_tvalid = 0; }

        if (out_fire) {
            if (first_out_cyc < 0) first_out_cyc = static_cast<int>(cyc);
            const auto& g = golden[out_cnt];
            if (got_tuser != g.tuser || got_tdata != g.tdata) {
                if (errors < 10) {
                    std::printf("[MISMATCH] idx=%zu a=%04x b=%04x | exp=(u=%x d=%08x) got=(u=%x d=%08x)\n",
                                out_cnt, g.a, g.b, g.tuser, g.tdata, got_tuser, got_tdata);
                }
                ++errors;
            }
            ++out_cnt;
        }
    }
    auto t1 = std::chrono::high_resolution_clock::now();
    double sec = std::chrono::duration<double>(t1 - t0).count();
    int latency = (first_in_cyc >= 0 && first_out_cyc >= 0) ? (first_out_cyc - first_in_cyc) : -1;

    std::printf("[VERILATOR] Checked=%zu/%zu Latency=%d Errors=%zu Cycles=%zu Time=%.6fs (%.2f Mcyc/s)\n",
                out_cnt, N_VECS, latency, errors, cyc, sec, (cyc / 1e6) / (sec > 0 ? sec : 1e-9));

#ifdef VM_COVERAGE_ENABLED
    VerilatedCov::write("coverage.dat");
#endif
    delete dut;
    return (out_cnt == N_VECS && errors == 0) ? 0 : 1;
}
