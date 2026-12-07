# Open-Verilog-IP-Skills

**English** | [简体中文](README_CN.md)

> **Pure Verilog-2001 FPGA RTL Engineering Skills, 60 Manifested Reusable Primitives (`manifest.json`), Authoritative Verilog-2001 & IC Timing-Strict Coding Standard, FSM Graph/Guard Tooling, and Verilator/ModelSim/Vivado CLI Gates (`result.json`) for LLMs.**

[![Version](https://img.shields.io/badge/Version-1.1.0-blue.svg)](CHANGELOG.md)
[![Verilog Standard](https://img.shields.io/badge/RTL-Pure%20Verilog--2001-blue.svg)](#)
[![Primitives](https://img.shields.io/badge/Common%20Primitives-60%20Modules-blueviolet.svg)](docs/ARCHITECTURE.md)
[![Lint](https://img.shields.io/badge/Lint-Verilator%20%2B%20Icarus%20Matrix-brightgreen.svg)](#)
[![Cross-Platform](https://img.shields.io/badge/CLI-Linux%20%7C%20macOS%20%7C%20Windows%20WSL-informational.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 1. Overview

**Open-Verilog-IP-Skills 1.1.0** is an open-source FPGA front-end engineering toolkit designed to be mounted directly by LLMs (Claude Code, Codex, Cursor, Gemini, etc.) or run standalone from the command line. It combines **8 modular FPGA engineering skills** orchestrated as a strict 7-step SOP, an **agent-first Verilog-2001 & IC timing-strict coding standard (`docs/CODING_STANDARD.md`)**, **60 pure Verilog-2001 reusable RTL primitives** (indexed by `rtl/common/manifest.json`), and **9 cross-platform Python CLI scripts**:

* **Automated Verification & Build Check Scripts (Unified `result.json`)**:
  * `run_ooc_synth.py`: Drives Vivado out-of-context synthesis, post-route implementation (`--impl`), and CDC/Methodology/Power sign-off (`--signoff`). Resolves `vivado.bat` from `PATH` or `VIVADO_BIN`. Exits non-zero on missing reports (`2`), `WNS < 0` or `WHS < 0` (`3`, unless `--allow-timing-fail` is passed for Fmax sweeps), inferred latches (`4`), or CDC Critical/Unsafe paths (`5`), and writes a structured `result.json`.
  * `run_verilator_cpp.py`: Gate 2A fast 2-state Verilator C++ regression with line/branch coverage. Exits non-zero on `Errors=N`/`FAIL`/`MISMATCH` (`4`), missing `coverage.dat` (`5`), or coverage below thresholds (`6`), and writes `result.json`.
  * `run_modelsim.py`: Gate 2B headless ModelSim/Questa 4-state `X/Z` gate (`vlog -vlog01compat -lint`), detecting `X_VIOLATION`/`MISMATCH`/`** Error`, generating `open_wave.do`, and writing `result.json` with source `SHA-256` provenance.
  * `fsm_lint_gen.py`: Verifies FSM JSON specs for BFS graph reachability, structural return to idle, and Boolean guard satisfiability, generates pure Verilog-2001 3-segment FSM skeletons, and runs static RTL audits (`audit-rtl`).
  * `parse_xci.py`: Extracts plaintext parameters from `.xci` files and ports from ANSI/non-ANSI `_stub.v` files, validating module name and non-zero port count.
  * `manifest_tool.py` & `check_release_hygiene.py`: Validates `rtl/common/manifest.json`, generates topologically sorted `filelist.f` files, runs dual-tool parameter-matrix lint sweeps, and scans repositories for secrets, host paths, vendor reports, and SPDX headers before release.

* **60 Pure Verilog-2001 FPGA Primitives (`rtl/common/`, 6 Domains)**:
  1. **CDC, Reset & Board I/O (5)**: `open_cdc_sync`, `open_rst_sync`, `open_cdc_pulse`, `open_cdc_handshake`, `open_edge_debounce`.
  2. **Memory, FIFO, CAM & Reorder Buffer (11)**: `open_sdp_ram`, `open_tdp_ram`, `open_sync_fifo`, `open_async_fifo` (configurable `RAM_STYLE`), `open_axis_fifo` (cut-through single-clock AXI4-Stream FIFO), `open_axis_async_fifo` (dual-clock cut-through AXI4-Stream CDC FIFO), `open_axis_pkt_fifo`, `open_line_buffer`, `open_pingpong_ctrl`, `open_reorder_buf`, `open_cam`.
  3. **Stream, Bus & Protocol Algebra (20)**: `open_skid_buffer`, `open_axis_join2`, `open_axis_fork`, `open_axis_mux`, `open_axis_demux`, `open_axis_switch` (M×N full-sideband crossbar with optional `IN_REG`/`OUT_REG` skid slices), `open_axis_dwidth_conv`, `open_axis_keep_pack`, `open_gearbox`, `open_axis_checker`, `open_axi_checker`, `open_rr_arbiter`, `open_axil_csr`, `open_axil_demux`, `open_axil_mux` (N-to-1 multi-master AXI4-Lite arbiter), `open_axil_reg_slice` (5-channel AXI4-Lite timing slice), `open_axi_burst_gen`, `open_axi_wr_engine`, `open_axi_rd_engine`, `open_axi_bram_ctrl`.
  4. **Pipeline, Timing & System Control (5)**: `open_pipe_delay`, `open_credit_ctrl`, `open_timeout_guard`, `open_rate_gen`, `open_irq_ctrl`.
  5. **Compute, DSP, AI/LLM & Video Acceleration (17)**: `open_lzc`, `open_fixed_round_sat`, `open_pipelined_div`, `open_cordic`, `open_fir_transposed`, `open_addr_gen_nd`, `open_mac_pe`, `open_complex_rot`, `open_bf16_fma`, `open_fp32_to_bf16`, `open_subbyte_unpack`, `open_tile_transpose`, `open_reduce_tree`, `open_stream_accum`, `open_pwl_lut`, `open_topk_select`, `open_prng_xoshiro`.
  6. **Integrity & Coding (2)**: `open_crc`, `open_ecc_secded`.

---

## 2. Repository Layout

```text
open-verilog-ip-skills/
├── README.md                        # English Documentation
├── README_CN.md                     # Chinese Documentation (简体中文)
├── LICENSE                          # MIT License
├── CHANGELOG.md                     # Release notes
├── .gitignore                       # Generic FPGA/Vivado/Verilator ignore rules
├── docs/
│   ├── ARCHITECTURE.md              # 8-Skill 7-stage flowchart & 60-module inventory
│   └── CODING_STANDARD.md           # Authoritative Verilog-2001 & IC timing-strict standard
├── skills/                          # 8 modular FPGA RTL Skills for LLMs
│   ├── ic-workflow-router/          # 7-step strict SOP router (dual-engine sim + Fmax sweep)
│   ├── ic-verilog-style/            # Verilog-2001 rules + lint_v2001.py + manifest_tool.py + check_release_hygiene.py
│   ├── ic-fsm-design/               # Program-assisted FSM loop + fsm_lint_gen.py (BFS + guard SAT)
│   ├── ic-timing-cdc/               # Pre-integration budget + wide switch + WNS/WHS + CDC/Bus-Skew
│   ├── ic-sim-debug/                # Dual-engine debug loop + run_verilator_cpp.py + run_modelsim.py
│   ├── ic-xilinx-vivado/            # Day-0 pre-flight + Batch Tcl + parse_xci.py + parse_ppa.py + run_ooc_synth.py
│   ├── ic-ip-gen/                   # Spec/negative-case freeze, 3 equivalence targets & cleanroom IP gen
│   └── ic-ip-optimize/              # Fixed-condition PPA optimization loop (E2E throughput + 3-round stop)
└── rtl/
    └── common/                      # 60 pure Verilog-2001 primitives + manifest.json
```

---

## 3. Quick Start

### 1. Prerequisites
* **Simulation & Lint** (Linux / macOS, or Windows with WSL): install `verilator`, `iverilog`, `g++`, `make`, `python3` (optionally `yosys` and ModelSim/Questa via `PATH` or `MODELSIM_BIN`). On Windows with multiple WSL distros, set `WSL_DISTRO` (e.g., `$env:WSL_DISTRO="Ubuntu-22.04"`).
* **Synthesis & Implementation (Optional)**: install Xilinx/AMD Vivado and add its `bin` directory to `PATH`, or set `VIVADO_BIN`.

### 2. One-Click Install (Recommended for AI Agents)

**Cross-Agent CLI (`skills.sh` — works with Claude Code, Codex, Cursor, Antigravity, Windsurf, etc.)**:
```bash
# List all 8 bundled skills
npx skills add lihhf666-rgb/open-verilog-ip-skills --list

# One-click install all 8 skills into your AI agent
npx skills add lihhf666-rgb/open-verilog-ip-skills
```

**Claude Code Plugin Marketplace**:
```bash
/plugin marketplace add lihhf666-rgb/open-verilog-ip-skills
/plugin install open-verilog-ip-skills@open-verilog-ip-skills
```

**GitHub CLI (`gh skill`)**:
```bash
gh skill install lihhf666-rgb/open-verilog-ip-skills
```

### 3. Manual Install Into Your Repository (Preserving MIT `LICENSE`)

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

# 2) Gate 1: Pure Verilog-2001 dual-tool lint (Verilator + Icarus Verilog)
python .agents/skills/ic-verilog-style/scripts/lint_v2001.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v [--params DATA_W=64] [--yosys]

# 3) Gate 2A: Verilator C++ 2-state simulation + coverage thresholds + result.json
python .agents/skills/ic-sim-debug/scripts/run_verilator_cpp.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>.cpp --build-dir build/obj_sim --coverage --min-line-cov 80 --min-branch-cov 80

# 4) Gate 2B: ModelSim/Questa 4-state X/Z verification + mid-flight reset + result.json
python .agents/skills/ic-sim-debug/scripts/run_modelsim.py \
  --top tb_<ip>_4state --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>_4state.v --work-dir build/modelsim_work

# 5) Gate 3: Vivado OOC synthesis + post-route implementation + CDC/Methodology/Power + result.json
python .agents/skills/ic-xilinx-vivado/scripts/run_ooc_synth.py \
  --top <TOP_MODULE> --part <TARGET_PART> \
  --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --out-dir build/reports/r0 --name <ip>_r0 --clk aclk --period 5.0 --impl
```

---

## 4. Compliance, Scope & Security Notes

1. **No Third-Party Proprietary Content**: This repository contains only original Agent Skills documentation, generic automation scripts, and 60 standalone Verilog-2001 primitives with `manifest.json`. It contains **no** vendor-encrypted IP, **no** vendor copyright reports (`.rpt`), and **no** proprietary commercial IP sources.
2. **Third-Party IP Compliance**: When designing open-source modules compatible with plaintext vendor parameter configurations, **never** reverse-engineer, decompile, or decrypt protected/encrypted IP (IEEE 1735), and ensure compliance with applicable EDA/IP license terms.
3. **Applicable Scope**: Targets synthesizable FPGA digital logic (memory/FIFOs/ROB/CAM, AXI/AXI-Stream infrastructure, DSP/CORDIC/FIR, AI/video datapaths, ECC/CRC, FSMs, and CDC). Device-specific analog or hard-macro PHYs (MMCM/PLL, high-speed SerDes transceivers, DDR PHYs, XADC, hard processor subsystems) still require vendor primitives on silicon.
4. **Local Command Execution Notice**: Scripts under `skills/*/scripts/` invoke locally installed `verilator`, `iverilog`, `vsim`, `g++`, `yosys`, or `vivado`. Run them in controlled development workspaces and review AI-generated commands before execution.

---

## 5. License

Released under the [MIT License](LICENSE). When redistributing or reusing files from this repository, please retain the copyright and permission notice in [LICENSE](LICENSE).
