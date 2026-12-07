# Changelog

## 1.1.0

- **60 Reusable Verilog-2001 Primitives (`rtl/common/`)**:
  - Added `open_axis_fifo`, `open_axis_async_fifo`, `open_axil_mux`, and `open_axil_reg_slice` with updated `manifest.json` parameter matrices.
  - Added optional `IN_REG` input register slice to `open_axis_switch` and configurable `RAM_STYLE` parameter to `open_async_fifo`.
- **Dual-Engine Simulation Gates (Verilator 2-State + ModelSim/Questa 4-State)**:
  - Added headless `skills/ic-sim-debug/scripts/run_modelsim.py` (`-vlog01compat -lint`, `result.json` with source SHA-256) and `tb_modelsim_4state_template.v` for active `X` injection, idle RAM read-enable gating, and mid-flight reset verification.
- **Authoritative Agent-First Coding Standard & Stricter 7-Step SOP**:
  - Added `docs/CODING_STANDARD.md` covering pure Verilog-2001 syntax (`S01`–`S06`), width/signed/4-state safety (`W01`–`W05`), FPGA high-Fmax microarchitecture (`T01`–`T06`), CDC/reset (`C01`–`C04`), handshake/FSM (`H01`–`H04`), and IC/ASIC timing-strict rules (`A01`–`A08`).
  - Upgraded `ic-workflow-router` to 7 strict action/gate/troubleshooting cards with Day-0 device/IP pre-flight, Gray-code CDC `set_bus_skew` XDC templates, DRE boundary matrix, 3-round anti-thrashing escalation, and `skills/ic-verilog-style/scripts/check_release_hygiene.py`.

## 1.0.0

This release contains eight FPGA engineering skills, 56 reusable Verilog-2001
primitives, a machine-readable module manifest, and seven CLI tools.

- The primitive library covers clock-domain crossings, reset, memories and
  FIFOs, AXI and AXI-Stream, system control, DSP, video, and error detection
  and correction.
- The CLI tools validate dependencies, generate file lists, run parameterized
  lint and simulation, check FSM graphs and guards, extract XCI interfaces,
  and collect Vivado implementation results.
- See [Architecture](docs/ARCHITECTURE.md) for the module inventory and
  [README](README.md) for setup and usage.
