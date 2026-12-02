# OpenXIP-Skills

> **Pure Verilog-2001 FPGA RTL Engineering, 56 Manifested Common Primitives, FSM Graph/Guard Verification Tooling, and Verilator/Vivado CLI Gates (`result.json`) for LLMs**
>
> 面向 **FPGA 硬件开发、可移植开源 IP 与加速器设计**、可直接交由大模型（LLM）使用的**纯 Verilog-2001 工程规范、56 个附带机器可读清单（`manifest.json`）的 FPGA 基础原语库、状态机验证与生成工具、Verilator 仿真覆盖率与 Vivado 综合实现检查脚本（统一 `result.json`）** Skills 套件。

[![Version](https://img.shields.io/badge/Version-1.0-blue.svg)](CHANGELOG.md)
[![Verilog Standard](https://img.shields.io/badge/RTL-Pure%20Verilog--2001-blue.svg)](#)
[![Primitives](https://img.shields.io/badge/Common%20Primitives-56%20Modules-blueviolet.svg)](docs/ARCHITECTURE.md)
[![Lint](https://img.shields.io/badge/Lint-Verilator%20%2B%20Icarus%20Matrix-brightgreen.svg)](#)
[![Cross-Platform](https://img.shields.io/badge/CLI-Linux%20%7C%20macOS%20%7C%20Windows%20WSL-informational.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 一、项目简介

**OpenXIP-Skills 1.0** 聚焦 **FPGA（Xilinx/AMD Vivado 生态及通用可综合 FPGA RTL）**，提供一套**可直接挂载给任意 LLM 使用的 8 个原子 Skill + 56 个可组合纯 Verilog-2001 基础原语（配 `rtl/common/manifest.json`）+ 7 个跨平台自动化 CLI 脚本**：
* **自动化检查脚本与统一 `result.json`**：
  * `run_ooc_synth.py`：Windows 下自动从 `PATH` 解析 `vivado.bat`（也支持 `VIVADO_BIN`）；对缺失报告（exit `2`）、`WNS < 0` 或 `WHS < 0`（exit `3`，仅显式 `--allow-timing-fail` 放行扫频探测）、Latch（exit `4`）与 CDC 违例（exit `5`）返回非零退出码，并输出结构化 `result.json`。
  * `run_verilator_cpp.py`：即使测试台进程返回 `0`，若日志含非零 `Errors=N`/`FAIL`/`MISMATCH`（exit `4`）、开启 `--coverage` 却缺失 `coverage.dat`（exit `5`）或低于 `--min-line-cov`/`--min-branch-cov`（exit `6`）均返回非零退出码，并输出 `result.json`。
  * `fsm_lint_gen.py`：区分图可达性与布尔守卫可满足性（拦截 `1'b0`、`a && !a` 等恒假出口造成的隐性死锁），支持 `check`、`gen` 与 `audit-rtl`。
  * `parse_xci.py`：支持 ANSI（含 `input wire` / `output reg`）与非 ANSI `_stub.v` 解析，校验模块名与端口数，解析为空时非零退出。
  * `manifest_tool.py`：基于 `rtl/common/manifest.json` 校验依赖一致性、按拓扑序生成 `filelist.f`，并运行参数矩阵（最小值、典型值、非二次幂、上界）双工具 Lint。
* **56 个纯 Verilog-2001 FPGA 通用基础原语（`rtl/common/`，六大架构域）**：
  1. **CDC、复位与板级 I/O 域（5）**：`open_cdc_sync`、`open_rst_sync`、`open_cdc_pulse`、`open_cdc_handshake`（对称单侧复位冲刷重同步 + 协调复位安全）、`open_edge_debounce`（同步防抖与上升/下降沿检测）。
  2. **存储、FIFO、关联缓存与重排缓冲（9）**：`open_sdp_ram`、`open_tdp_ram`、`open_sync_fifo`、`open_async_fifo`、`open_axis_pkt_fifo`（BRAM 存储转发帧 FIFO，支持错包/满溢原子回滚）、`open_line_buffer`、`open_pingpong_ctrl`、`open_reorder_buf`、`open_cam`。
  3. **流、总线与协议代数（18）**：`open_skid_buffer`、`open_axis_join2`、`open_axis_fork`、`open_axis_mux`、`open_axis_demux`（支持 `INVALID_POLICY`）、`open_axis_switch`（参数化 M×N 全侧带包原子交换器 + 可选输出寄存切片）、`open_axis_dwidth_conv`、`open_axis_keep_pack`（`TKEEP` 压紧与非对齐字节对齐器）、`open_gearbox`、`open_axis_checker`、`open_axi_checker`（AXI4 全通道协议检查器）、`open_rr_arbiter`（支持 `PORTS>=1`）、`open_axil_csr`、`open_axil_demux`（1-to-N AXI4-Lite 地址译码与 `DECERR` 保护）、`open_axi_burst_gen`（保留进位位支持最大长度 `0xFFFFFF` 零溢出）、`open_axi_wr_engine`（独立 AW/W/B 写事务引擎）、`open_axi_rd_engine`（独立 AR/R 读事务引擎与精准 `TLAST`）、`open_axi_bram_ctrl`（AXI4 突发真双口 BRAM 控制器，支持 FIXED/INCR/WRAP）。
  4. **流水线、时序与系统控制（5）**：`open_pipe_delay`、`open_credit_ctrl`、`open_timeout_guard`、`open_rate_gen`、`open_irq_ctrl`（可配置电平/边沿中断控制器）。
  5. **计算、DSP、AI/LLM 与视频加速（17）**：`open_lzc`、`open_fixed_round_sat`、`open_pipelined_div`、`open_cordic`（0-DSP 全象限旋转/向量 CORDIC，支持 `sin/cos`/`atan2`/`hypot`）、`open_fir_transposed`（DSP48 级联友好转置 FIR 滤波器，支持带气泡输入）、`open_addr_gen_nd`、`open_mac_pe`、`open_complex_rot`、`open_bf16_fma`、`open_fp32_to_bf16`、`open_subbyte_unpack`、`open_tile_transpose`、`open_reduce_tree`、`open_stream_accum`、`open_pwl_lut`、`open_topk_select`、`open_prng_xoshiro`。
  6. **完整性与纠错编码（2）**：`open_crc`、`open_ecc_secded`。

---

## 二、仓库目录结构

```text
openxip-skills/
├── README.md                        # 本文件
├── LICENSE                          # MIT 开源许可与版权声明
├── CHANGELOG.md                     # 1.0 发布说明
├── .gitignore                       # 通用 FPGA/Vivado/Verilator 忽略规则
├── docs/
│   └── ARCHITECTURE.md              # 8-Skill 闭环架构图与 56 个通用原语完整目录
├── skills/                          # 8 大直接面向 LLM 使用的 FPGA RTL Skills
│   ├── ic-workflow-router/          # 总控路由（三层验收 + Fmax 扫频记录规范）
│   ├── ic-verilog-style/            # 纯 Verilog-2001 规范 + lint_v2001.py + manifest_tool.py
│   ├── ic-fsm-design/               # 程序辅助 FSM 闭环 + fsm_lint_gen.py (图可达 + 守卫 SAT)
│   ├── ic-timing-cdc/               # WNS/WHS + CDC + RDC + MCP + I/O + ASIC/FPGA 双轨规范
│   ├── ic-sim-debug/                # 排错闭环 + run_verilator_cpp.py (仿真/覆盖率检查 + result.json)
│   ├── ic-xilinx-vivado/            # Batch Tcl + parse_xci.py + parse_ppa.py + run_ooc_synth.py
│   ├── ic-ip-gen/                   # 规格冻结与 C1~C12 全类型 IP 架构分类
│   └── ic-ip-optimize/              # PPA 量化迭代优化闭环（面积/主频/带宽/功耗）
└── rtl/
    └── common/                      # 56 个纯 Verilog-2001 基础原语 + manifest.json
```

---

## 三、快速上手（Quick Start）

### 1. 环境准备
* **仿真与静态检查**（Linux / macOS，或 Windows 下的 WSL）：安装 `verilator`、`iverilog`、`g++`、`make`、`python3`（可选安装 `yosys`）。Windows 多 WSL 发行版环境建议设置 `WSL_DISTRO`（如 `$env:WSL_DISTRO="Ubuntu-22.04"`）。
* **综合与实现（可选）**：安装 Vivado 并将其 `bin` 目录加入 `PATH`（Windows 下会自动探测 `vivado.bat`），或显式设置 `VIVADO_BIN`。

### 2. 安装到你的工程中（遵循 MIT 许可要求保留 `LICENSE`）

**Linux / macOS (bash)**：
```bash
mkdir -p <your_repo>/.agents/skills <your_repo>/rtl/common <your_repo>/third_party/openxip-skills
cp -r skills/*     <your_repo>/.agents/skills/
cp -r rtl/common/* <your_repo>/rtl/common/
cp    LICENSE      <your_repo>/third_party/openxip-skills/LICENSE
```

**Windows (PowerShell)**：
```powershell
New-Item -ItemType Directory -Force "<your_repo>\.agents\skills", "<your_repo>\rtl\common", "<your_repo>\third_party\openxip-skills" | Out-Null
Copy-Item -Recurse -Force skills\*     "<your_repo>\.agents\skills\"
Copy-Item -Recurse -Force rtl\common\* "<your_repo>\rtl\common\"
Copy-Item -Force          LICENSE      "<your_repo>\third_party\openxip-skills\LICENSE"
```

### 3. 在目标工程根目录执行的一键门禁命令（全部统一从 `.agents/skills/` 调用）

> 若直接在 `openxip-skills` 仓库本身运行，将下述 `.agents/skills` 替换为 `skills` 即可。

```bash
# 0) 校验公共原语清单并按拓扑依赖自动生成 filelist.f
python .agents/skills/ic-verilog-style/scripts/manifest_tool.py validate --manifest rtl/common/manifest.json
python .agents/skills/ic-verilog-style/scripts/manifest_tool.py filelist --manifest rtl/common/manifest.json \
  --modules open_axi_wr_engine open_axis_switch --out build/filelist.f

# 1) 状态机图可达 + 守卫可满足性检验与安全 FSM 生成 / 静态审计
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py check docs/<fsm>_spec.json
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py gen   docs/<fsm>_spec.json --out rtl/<fsm>.v --mermaid docs/<fsm>.mmd
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py audit-rtl rtl/<fsm>.v

# 2) 纯 Verilog-2001 双工具 Lint（支持 --params 参数扫测与可选 --yosys）
python .agents/skills/ic-verilog-style/scripts/lint_v2001.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v [--params DATA_W=64] [--yosys]

# 3) Verilator C++ 仿真 + 错误/覆盖率检查 + result.json
python .agents/skills/ic-sim-debug/scripts/run_verilator_cpp.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>.cpp --build-dir build/obj_sim --coverage --min-line-cov 80 --min-branch-cov 80

# 4) Vivado OOC 综合 + Post-Route + CDC/Methodology/Power 检查 + result.json
python .agents/skills/ic-xilinx-vivado/scripts/run_ooc_synth.py \
  --top <TOP_MODULE> --part <TARGET_PART> \
  --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --out-dir build/reports/r0 --name <ip>_r0 --clk aclk --period 5.0 --impl
```

---

## 四、合规、安全与适用范围说明

1. **不含第三方专有内容**：本仓库仅包含原创的通用 Agent Skills 文档、通用自动化脚本及 56 个基础纯 Verilog-2001 原语与清单，**不包含**任何第三方专有/加密 IP、第三方厂商版权报告（`.rpt`）或具体商业 IP 的替代代码。
2. **第三方 IP 合规责任**：当开发者使用本套件中的方法论自行设计与第三方配置参数兼容的开源模块时，**严禁**逆向、反编译或解密任何受保护/加密 IP，且须自行评估并遵守相关 EDA 工具与 IP 厂商的许可协议。
3. **适用边界**：适用于纯数字逻辑、存储与重排缓存、算术与 GPU/LLM 训练推理加速流水线、视频处理、纠错校验、状态机与标准总线模块；芯片专用物理层/模拟硬核（如 MMCM/PLL、高速串行收发器、DDR PHY、XADC、硬核处理器）上板仍须使用芯片原厂硬核原语。
4. **本地命令执行安全提示**：`skills/*/scripts/` 中的脚本会调用本机安装的 `verilator`、`iverilog`、`g++`、`yosys` 或 `vivado`。建议仅在受控开发目录中运行，并在执行 AI 生成命令前进行常规代码审查。

---

## 五、License

本项目采用 [MIT License](LICENSE) 开源发布。分发或复用本仓库代码与文档时，请按协议要求保留 [LICENSE](LICENSE) 中的版权与许可声明。
