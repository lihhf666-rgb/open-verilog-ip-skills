# Open-Verilog-IP-Skills Architecture

## 1. 8-Skill Closed-Loop FPGA Orchestration

```mermaid
flowchart TD
    U["User FPGA / Accelerator IP Task"] --> R["ic-workflow-router (7-Stage Orchestrator)"]
    R --> S0["Gate 0: Device/IP Pre-Flight + Spec Freeze + Negative Cases + FSM Graph Check"]
    S0 --> S1["Step 1: Area/Logic-Level Budget + Pure Verilog-2001 RTL (60 rtl/common Primitives)"]
    S1 --> G1{"Gate 1: lint_v2001.py + manifest_tool.py + fsm_lint_gen.py audit-rtl"}
    G1 -- "FAIL" --> V["ic-verilog-style / ic-fsm-design (On-Demand)"] --> S1
    G1 -- "PASS" --> G2A{"Gate 2A (2-State): run_verilator_cpp.py (Coverage >= 80% + E2E Throughput)"}
    G2A -- "Errors > 0" --> D["ic-sim-debug (On-Demand)"] --> S1
    G2A -- "PASS" --> G2B{"Gate 2B (4-State): run_modelsim.py (Active X-Inject + Idle RAM Gate + Mid-Reset)"}
    G2B -- "X / Mismatch" --> D
    G2B -- "PASS" --> G3["Gate 3: run_ooc_synth.py (--impl + --signoff + CDC + Bus-Skew)"]
    G3 --> O{"PPA Optimization Needed?"}
    O -- "Yes (Max 3 Local / Refactor)" --> OPT["ic-ip-optimize / ic-timing-cdc (1 Atomic Edit)"] --> G1
    O -- "Target Met" --> DONE["Deliver build/<ip>/signoff/ (RTL + filelist.f + SHA-256 + Sweep PPA Table)"]
```

---

## 2. Composable FPGA Primitive Library (`rtl/common/` — 60 Modules + `manifest.json`, 6 Domains)

All 60 primitives carry unified `SPDX-License-Identifier: MIT` headers, machine-readable metadata (`rtl/common/manifest.json` with dependencies, reset contract, latency, throughput, and parameter sweep matrix), and pass Verilator + Icarus Verilog dual lint across the parameter matrix.

### Domain 1 — CDC, Reset & Board I/O (5)
| Module | Function | Key Characteristics |
| :--- | :--- | :--- |
| `open_cdc_sync.v` | Single-bit CDC synchronizer | `ASYNC_REG` + `SHREG_EXTRACT="NO"`, width-agnostic `INIT_VAL` |
| `open_rst_sync.v` | Reset synchronizer bridge | Async-assert, sync-deassert glitch-free release |
| `open_cdc_pulse.v` | Toggle pulse synchronizer | Safe fast↔slow single-cycle pulse CDC |
| `open_cdc_handshake.v` | 4-phase Req/Ack multi-bit bus CDC | Zero BRAM, symmetric single-sided reset flush/rejoin, full Valid-Ready |
| `open_edge_debounce.v` | Sync glitch debouncer & edge detect | Composes `open_cdc_sync`, configurable `DB_CYCLES` (`0` = bypass) |

### Domain 2 — Memory, FIFO, Associative Cache & Reorder (11)
| Module | Function | Key Characteristics |
| :--- | :--- | :--- |
| `open_sdp_ram.v` | Simple dual-port synchronous RAM | Configurable `RAM_STYLE`, optional `USE_OUT_REG` |
| `open_tdp_ram.v` | True dual-port byte-enable RAM | Per-column write enables, `RAM_STYLE`, optional `OUT_REG` |
| `open_sync_fifo.v` | Single-clock synchronous FIFO | Lookahead registered full/empty, Standard/FWFT, auto `AF_THRESH` |
| `open_async_fifo.v` | Gray-code asynchronous CDC FIFO | Composes `open_cdc_sync` + `open_sdp_ram`, configurable `RAM_STYLE` |
| `open_axis_fifo.v` | Single-clock cut-through AXI4-Stream FIFO | Full sideband (`TDATA/TKEEP/TLAST/TUSER`), FWFT II=1 (`open_sync_fifo`) |
| `open_axis_async_fifo.v` | Dual-clock cut-through AXI4-Stream CDC FIFO | Full sideband, 2-stage FWFT output prefetch, II=1 (`open_async_fifo`) |
| `open_axis_pkt_fifo.v` | Store-and-forward AXI-Stream frame FIFO | Composes `open_sdp_ram` (BRAM), atomic error/overflow rollback |
| `open_line_buffer.v` | UG934 video 3x3 line buffer | 2 BRAM line stores + top/left border replication + backpressure |
| `open_pingpong_ctrl.v` | Dual-bank ping-pong controller | Zero-bubble atomic bank handoff for DMA/compute overlap |
| `open_reorder_buf.v` | Out-of-order completion ROB | Sequential tag alloc, OoO completion write, in-order II=1 drain |
| `open_cam.v` | Parallel associative CAM | Single-cycle parallel key match, lowest-index & bitmap output |

### Domain 3 — Stream, Bus & Protocol Algebra (20)
| Module | Function | Key Characteristics |
| :--- | :--- | :--- |
| `open_skid_buffer.v` | 2-entry AXI-Stream register slice | Zero comb paths on both valid/data and ready, II=1 |
| `open_axis_join2.v` | 2-channel blocking AXI-Stream join | 1-cycle registered outputs, II=1 |
| `open_axis_fork.v` | 1-to-N AXI-Stream broadcast/fork | Per-branch acceptance mask, zero duplicates, zero deadlock |
| `open_axis_mux.v` | N-to-1 packet-atomic AXI-Stream mux | Composes `open_rr_arbiter`, packet lock + stale-grant release |
| `open_axis_demux.v` | 1-to-N packet-atomic AXI-Stream demux | Unicast routing + `INVALID_POLICY` (`DROP`/`ROUTE_0`/`STALL`) |
| `open_axis_switch.v` | Parameterized M×N AXI-Stream switch | Full sideband, packet RR + stale-grant release, `INVALID_POLICY`, `IN_REG`/`OUT_REG` skid |
| `open_axis_dwidth_conv.v` | Integer-ratio AXI-Stream width conv | Reset-free datapath, zero-mux shift downsizer + `clog2` upsizer |
| `open_axis_keep_pack.v` | AXI-Stream `TKEEP` compactor & aligner | Sparse `TKEEP` packing, start byte offset, cross-beat tail flush |
| `open_gearbox.v` | Arbitrary non-integer bit gearbox | Registered lookahead `s_ready`/`m_valid` (e.g. 10/12↔32, 6↔32, 64↔66) |
| `open_axis_checker.v` | Online AXI-Stream protocol checker | Down-counter watchdog + reset-free shadow payload |
| `open_axi_checker.v` | Online AXI4 full-bus protocol checker | 4 KiB crossing, `WLAST` vs `AWLEN`, unexpected `B`/`R`, `VALID` drop |
| `open_rr_arbiter.v` | Parameterized round-robin arbiter | O(N) mask-based isolate-LSB, supports `PORTS >= 1` |
| `open_axil_csr.v` | AXI4-Lite slave CSR bridge | Handles AW-first, W-first, or simultaneous writes |
| `open_axil_demux.v` | 1-to-N AXI4-Lite address decoder | Independent R/W FSMs, any AW/W order, clean `DECERR` on unmapped |
| `open_axil_mux.v` | N-to-1 AXI4-Lite multi-master arbiter | Independent R/W RR arbitration (`open_rr_arbiter`), any AW/W order |
| `open_axil_reg_slice.v` | 5-channel AXI4-Lite register slice | Composes 5× `open_skid_buffer` (`AW/W/B/AR/R`) with per-channel bypass |
| `open_axi_burst_gen.v` | AXI4 4KB burst splitter | Carry-safe `REM_W` (`0xFFFFFF` safe) + parallel `lim_cfg` (7 lvls) |
| `open_axi_wr_engine.v` | AXI4 Write Transaction Engine | Decoupled `AW`/`W`/`B`, exact `WLAST`, credit drain (`burst_gen`+`fifo`+`credit`) |
| `open_axi_rd_engine.v` | AXI4 Read Transaction Engine | Decoupled `AR`/`R`, exact final `TLAST`, `RRESP` error latch |
| `open_axi_bram_ctrl.v` | AXI4-Full BRAM Burst Controller | Composes `open_tdp_ram` (simultaneous R/W II=1, FIXED/INCR/WRAP, `WSTRB`) |

### Domain 4 — Pipeline, Timing & System Control (5)
| Module | Function | Key Characteristics |
| :--- | :--- | :--- |
| `open_pipe_delay.v` | Stallable pipeline alignment delay | `DELAY=0` wire bypass, `USE_RST=0` SRL-friendly, `USE_RST=1` control |
| `open_credit_ctrl.v` | Credit flow-control / scoreboard | Simultaneous `alloc`/`free`, registered credit & barrier flags |
| `open_timeout_guard.v` | FSM dwell timer & bus watchdog | Zero-comparator down-counter, registered level & edge pulse |
| `open_rate_gen.v` | Fractional clock-enable strobe gen | Phase accumulator single-cycle `tick_o` (replaces divided clocks) |
| `open_irq_ctrl.v` | Parameterized interrupt controller | Level/edge per channel, W1C set-beats-ack, enable mask, priority ID |

### Domain 5 — Compute, DSP, AI/LLM & Video Acceleration (17)
| Module | Function | Key Characteristics |
| :--- | :--- | :--- |
| `open_lzc.v` | Balanced binary-tree LZC | Power-of-2 widths `4..128`, `O(log2 W)` depth, 0 `UNOPTFLAT` |
| `open_fixed_round_sat.v` | Fixed-point round & saturate | Trunc / Half-Up / RNE + signed/unsigned saturation |
| `open_pipelined_div.v` | II=1 pipelined restoring divider | Signed/unsigned + div-by-zero flag, 1 subtractor/stage |
| `open_cordic.v` | 0-DSP II=1 pipelined CORDIC | Rotation (`sin/cos`) & Vectoring (`atan2`/`hypot`), full $[-\pi,+\pi]$ |
| `open_fir_transposed.v` | DSP48-cascade transposed FIR filter | Constant 1-DSP critical path, 2-phase valid-gated (zero bubble distortion) |
| `open_addr_gen_nd.v` | 1D/2D/3D strided tensor addr gen | Lookahead 0-LUT boundary flags, 1-FF reset, 0 DSP |
| `open_mac_pe.v` | DSP48 systolic / tensor MAC PE | OS/WS modes, reset-free MREG datapath, configurable `USE_DSP` |
| `open_complex_rot.v` | 2-stage DSP48 complex / RoPE rotator | Forward $+\theta$ & Backward conjugate $-\theta$ (4 DSP48s, II=1) |
| `open_bf16_fma.v` | 6-stage BF16×BF16+FP32 FMA | Unified 6-bit valid chain, reset-free datapath, `open_lzc` + RNE |
| `open_fp32_to_bf16.v` | 1-cycle FP32 → BF16 converter | Unified 31-bit adder for exact RNE & unbiased Stochastic Rounding |
| `open_subbyte_unpack.v` | Sub-byte weight/KV-cache unpacker | Shift unpack + `(q - zp) * scale`, reset-free datapath |
| `open_tile_transpose.v` | Double-buffered N×N tile transposer | Unified synchronous RAM (BRAM/LUTRAM) + registered output |
| `open_reduce_tree.v` | Spatial pipelined binary reduce tree | `SUM` / `MAX+ARGMAX` / `MIN+ARGMIN`, signed/unsigned, `log2(N)` cyc |
| `open_stream_accum.v` | Temporal streaming sequence reducer | Arbitrary length `SUM`/`MAX`/`MIN`, reset-free accumulator |
| `open_pwl_lut.v` | Pipelined PWL special function unit | 3-cycle CSR-loadable `slope*frac+bias` + sat |
| `open_topk_select.v` | II=1 streaming Top-K selector | Parallel sorted insertion, reset-free index/output datapath |
| `open_prng_xoshiro.v` | Xoshiro128+ parallel PRNG | 0 DSP, zero-seed guard, 32-bit uniform random/cycle |

### Domain 6 — Integrity & Coding (2)
| Module | Function | Key Characteristics |
| :--- | :--- | :--- |
| `open_crc.v` | Parallel reflected CRC | Defaults to IEEE 802.3 Ethernet CRC-32, `DATA_W` bits/cycle |
| `open_ecc_secded.v` | Hamming (39, 32) SECDED | 100% 39-bit SBE correction + 741-pair DBE detection |
