# Open-Verilog-IP-Skills

**English** | [简体中文](README_CN.md)

> **Pure Verilog-2001 FPGA RTL Engineering Skills, 56 Manifested Reusable Primitives (`manifest.json`), FSM Graph/Guard Verification Tooling, and Verilator/Vivado CLI Checks (`result.json`) for LLMs.**

[![Version](https://img.shields.io/badge/Version-1.0-blue.svg)](CHANGELOG.md)
[![Verilog Standard](https://img.shields.io/badge/RTL-Pure%20Verilog--2001-blue.svg)](#)
[![Primitives](https://img.shields.io/badge/Common%20Primitives-56%20Modules-blueviolet.svg)](docs/ARCHITECTURE.md)
[![Lint](https://img.shields.io/badge/Lint-Verilator%20%2B%20Icarus%20Matrix-brightgreen.svg)](#)
[![Cross-Platform](https://img.shields.io/badge/CLI-Linux%20%7C%20macOS%20%7C%20Windows%20WSL-informational.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 1. Overview

**Open-Verilog-IP-Skills 1.0** is an open-source FPGA front-end engineering toolkit designed to be mounted directly by LLMs (Claude Code, Codex, Cursor, Gemini, etc.) or run standalone from the command line. It combines **8 modular FPGA engineering skills**, **56 pure Verilog-2001 reusable RTL primitives** (indexed by `rtl/common/manifest.json`), and **7 cross-platform Python CLI scripts**:

* **Automated Verification & Build Check Scripts (Unified `result.json`)**:
  * `run_ooc_synth.py`: Drives Vivado out-of-context synthesis, post-route implementation (`--impl`), and CDC/Methodology/Power sign-off (`--signoff`). On Windows, automatically resolves `vivado.bat` from `PATH` (or uses `VIVADO_BIN`). Exits non-zero on missing reports (`2`), `WNS < 0` or `WHS < 0` (`3`, unless `--allow-timing-fail` is passed for Fmax sweeps), inferred latches (`4`), or CDC Critical/Unsafe paths (`5`), and writes a structured `result.json`.
  * `run_verilator_cpp.py`: Compiles and runs Verilator C++ testbenches with optional line/branch coverage. Even if the testbench binary returns `0`, exits non-zero when logs contain `Errors=N`/`FAIL`/`MISMATCH` (`4`), when `--coverage` produces no `coverage.dat` (`5`), or when coverage falls below `--min-line-cov`/`--min-branch-cov` (`6`), and writes `result.json`.
  * `fsm_lint_gen.py`: Verifies FSM JSON specs for BFS graph reachability, structural return to idle, and Boolean guard satisfiability (catching unsatisfiable exits such as `1'b0` or `a && !a`), generates pure Verilog-2001 3-segment FSM skeletons, and runs static RTL audits (`audit-rtl`).
  * `parse_xci.py`: Extracts plaintext parameters from `.xci` files and ports from ANSI/non-ANSI `_stub.v` files, validating module name and non-zero port count.
  * `manifest_tool.py`: Validates `rtl/common/manifest.json`, generates topologically sorted `filelist.f` files, and runs dual-tool (Verilator + Icarus Verilog) parameter-matrix lint sweeps across min, typical, non-power-of-2, and upper-bound configurations.

* **56 Pure Verilog-2001 FPGA Primitives (`rtl/common/`, 6 Domains)**:
  1. **CDC, Reset & Board I/O (5)**: `open_cdc_sync`, `open_rst_sync`, `open_cdc_pulse`, `open_cdc_handshake` (symmetric single-sided reset flush/rejoin + coordinated reset), `open_edge_debounce`.
  2. **Memory, FIFO, CAM & Reorder Buffer (9)**: `open_sdp_ram`, `open_tdp_ram`, `open_sync_fifo`, `open_async_fifo`, `open_axis_pkt_fifo` (BRAM store-and-forward frame FIFO with atomic error/overflow rollback), `open_line_buffer`, `open_pingpong_ctrl`, `open_reorder_buf`, `open_cam`.
  3. **Stream, Bus & Protocol Algebra (18)**: `open_skid_buffer`, `open_axis_join2`, `open_axis_fork`, `open_axis_mux`, `open_axis_demux` (configurable `INVALID_POLICY`), `open_axis_switch` (parameterized M×N full-sideband crossbar with packet RR and optional skid slices), `open_axis_dwidth_conv`, `open_axis_keep_pack` (sparse `TKEEP` compactor and unaligned byte aligner), `open_gearbox`, `open_axis_checker`, `open_axi_checker`, `open_rr_arbiter` (`PORTS >= 1`), `open_axil_csr`, `open_axil_demux` (1-to-N AXI4-Lite decoder with `DECERR`), `open_axi_burst_gen` (carry-safe 4 KiB burst splitter), `open_axi_wr_engine`, `open_axi_rd_engine`, `open_axi_bram_ctrl` (simultaneous R/W TDP BRAM burst controller supporting FIXED/INCR/WRAP).
  4. **Pipeline, Timing & System Control (5)**: `open_pipe_delay`, `open_credit_ctrl`, `open_timeout_guard`, `open_rate_gen`, `open_irq_ctrl`.
  5. **Compute, DSP, AI/LLM & Video Acceleration (17)**: `open_lzc`, `open_fixed_round_sat`, `open_pipelined_div`, `open_cordic` (0-DSP full-quadrant rotation & vectoring), `open_fir_transposed` (DSP48-cascade-friendly transposed FIR), `open_addr_gen_nd`, `open_mac_pe`, `open_complex_rot`, `open_bf16_fma`, `open_fp32_to_bf16`, `open_subbyte_unpack`, `open_tile_transpose`, `open_reduce_tree`, `open_stream_accum`, `open_pwl_lut`, `open_topk_select`, `open_prng_xoshiro`.
  6. **Integrity & Coding (2)**: `open_crc`, `open_ecc_secded`.

---

## 2. Repository Structure

```text
open-verilog-ip-skills/
├── README.md                        # English documentation (this file)
├── README_CN.md                     # Chinese documentation (简体中文说明)
├── LICENSE                          # MIT License
├── CHANGELOG.md                     # Release 1.0 notes
├── .gitignore                       # FPGA / Vivado / Verilator ignore rules
├── docs/
│   └── ARCHITECTURE.md              # 8-Skill workflow diagram & full 56-primitive catalog
├── skills/                          # 8 FPGA RTL Skills for LLMs
│   ├── ic-workflow-router/          # End-to-end orchestrator (3-tier verification & Fmax sweep guide)
│   ├── ic-verilog-style/            # Pure Verilog-2001 rules + lint_v2001.py + manifest_tool.py
│   ├── ic-fsm-design/               # FSM design + fsm_lint_gen.py (graph reachability & guard SAT)
│   ├── ic-timing-cdc/               # WNS/WHS timing closure, CDC, RDC, BRAM/DSP48 inference
│   ├── ic-sim-debug/                # Simulation debugging + run_verilator_cpp.py (coverage & result.json)
│   ├── ic-xilinx-vivado/            # Batch Tcl + parse_xci.py + parse_ppa.py + run_ooc_synth.py
│   ├── ic-ip-gen/                   # Spec freeze & C1-C12 FPGA IP taxonomy
│   └── ic-ip-optimize/              # Iterative PPA optimization loop (area/Fmax/throughput/power)
└── rtl/
    └── common/                      # 56 pure Verilog-2001 primitives + manifest.json
```

---

## 3. Quick Start

### 1. Prerequisites
* **Simulation & Lint** (Linux / macOS, or Windows with WSL): install `verilator`, `iverilog`, `g++`, `make`, `python3` (and optionally `yosys`). On Windows with multiple WSL distros, optionally set `WSL_DISTRO` (e.g., `$env:WSL_DISTRO="Ubuntu-22.04"`).
* **Synthesis & Implementation (Optional)**: install Xilinx/AMD Vivado and add its `bin` directory to `PATH` (Windows auto-detects `vivado.bat`), or set `VIVADO_BIN`.

### 2. Install Into Your Repository (Preserving MIT `LICENSE`)

**Linux / macOS (bash)**:
```bash
mkdir -p <your_repo>/.agents/skills <your_repo>/rtl/common <your_repo>/third_party/open-verilog-ip-skills
cp -r skills/*     <your_repo>/.agents/skills/
cp -r rtl/common/* <your_repo>/rtl/common/
cp    LICENSE      <your_repo>/third_party/open-verilog-ip-skills/LICENSE
```

**Windows (PowerShell)**:
```powershell
New-Item -ItemType Directory -Force "<your_repo>\.agents\skills", "<your_repo>\rtl\common", "<your_repo>\third_party\open-verilog-ip-skills" | Out-Null
Copy-Item -Recurse -Force skills\*     "<your_repo>\.agents\skills\"
Copy-Item -Recurse -Force rtl\common\* "<your_repo>\rtl\common\"
Copy-Item -Force          LICENSE      "<your_repo>\third_party\open-verilog-ip-skills\LICENSE"
```

### 3. CLI Workflow Commands (Run from Target Repo Root)

> When running directly inside the `open-verilog-ip-skills` repository itself, replace `.agents/skills` with `skills`.

```bash
# 0) Validate primitive manifest and generate a topologically sorted filelist.f
python .agents/skills/ic-verilog-style/scripts/manifest_tool.py validate --manifest rtl/common/manifest.json
python .agents/skills/ic-verilog-style/scripts/manifest_tool.py filelist --manifest rtl/common/manifest.json \
  --modules open_axi_wr_engine open_axis_switch --out build/filelist.f

# 1) Check FSM graph reachability + guard SAT, generate safe Verilog-2001 FSM, and audit RTL
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py check docs/<fsm>_spec.json
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py gen   docs/<fsm>_spec.json --out rtl/<fsm>.v --mermaid docs/<fsm>.mmd
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py audit-rtl rtl/<fsm>.v

# 2) Pure Verilog-2001 dual-tool lint (Verilator + Icarus Verilog, optional --params and --yosys)
python .agents/skills/ic-verilog-style/scripts/lint_v2001.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v [--params DATA_W=64] [--yosys]

# 3) Verilator C++ simulation with log error check, coverage thresholds, and result.json
python .agents/skills/ic-sim-debug/scripts/run_verilator_cpp.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>.cpp --build-dir build/obj_sim --coverage --min-line-cov 80 --min-branch-cov 80

# 4) Vivado OOC synthesis + post-route implementation + CDC/Methodology/Power check + result.json
python .agents/skills/ic-xilinx-vivado/scripts/run_ooc_synth.py \
  --top <TOP_MODULE> --part <TARGET_PART> \
  --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --out-dir build/reports/r0 --name <ip>_r0 --clk aclk --period 5.0 --impl
```

---

## 4. Compliance, Scope & Security Notes

1. **No Third-Party Proprietary Content**: This repository contains only original Agent Skills documentation, generic automation scripts, and 56 standalone Verilog-2001 primitives with `manifest.json`. It contains **no** vendor-encrypted IP, **no** vendor copyright reports (`.rpt`), and **no** proprietary commercial IP sources.
2. **Third-Party IP Compliance**: When designing open-source modules compatible with plaintext vendor parameter configurations, **never** reverse-engineer, decompile, or decrypt protected/encrypted IP (IEEE 1735), and ensure compliance with applicable EDA/IP license terms.
3. **Applicable Scope**: Targets synthesizable FPGA digital logic (memory/FIFOs/ROB/CAM, AXI/AXI-Stream infrastructure, DSP/CORDIC/FIR, AI/video datapaths, ECC/CRC, FSMs, and CDC). Device-specific analog or hard-macro PHYs (MMCM/PLL, high-speed SerDes transceivers, DDR PHYs, XADC, hard processor subsystems) still require vendor primitives on silicon.
4. **Local Command Execution Notice**: Scripts under `skills/*/scripts/` invoke locally installed `verilator`, `iverilog`, `g++`, `yosys`, or `vivado`. Run them in controlled development workspaces and review AI-generated commands before execution.

---

## 5. License

Released under the [MIT License](LICENSE). When redistributing or reusing files from this repository, please retain the copyright and permission notice in [LICENSE](LICENSE).
