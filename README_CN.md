# Open-Verilog-IP-Skills

[English](README.md) | **简体中文**

> 面向 **FPGA 硬件开发、可移植开源 IP 与加速器设计**、可直接交由大模型（LLM）使用的**纯 Verilog-2001 与 IC 严格时序编码规范、60 个附带机器可读清单（`manifest.json`）的 FPGA 基础原语库、状态机验证与生成工具、Verilator 二态回归 + ModelSim 四态验毒与 Vivado 综合实现检查脚本（统一 `result.json`）** Skills 套件。

[![Version](https://img.shields.io/badge/Version-1.1.0-blue.svg)](CHANGELOG.md)
[![Verilog Standard](https://img.shields.io/badge/RTL-Pure%20Verilog--2001-blue.svg)](#)
[![Primitives](https://img.shields.io/badge/Common%20Primitives-60%20Modules-blueviolet.svg)](docs/ARCHITECTURE.md)
[![Lint](https://img.shields.io/badge/Lint-Verilator%20%2B%20Icarus%20Matrix-brightgreen.svg)](#)
[![Cross-Platform](https://img.shields.io/badge/CLI-Linux%20%7C%20macOS%20%7C%20Windows%20WSL-informational.svg)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

---

## 一、项目简介

**Open-Verilog-IP-Skills 1.1.0** 聚焦 **FPGA（Xilinx/AMD Vivado 生态及通用可综合 FPGA/ASIC 前端 RTL）**，提供一套**可直接挂载给任意 LLM 使用的 8 个原子 Skill（7 步刚性 SOP）+ 权威纯 Verilog-2001 / IC 严格时序规范（`docs/CODING_STANDARD.md`）+ 60 个可组合纯 Verilog-2001 基础原语（配 `rtl/common/manifest.json`）+ 9 个跨平台自动化 CLI 脚本**：
* **自动化检查脚本与统一 `result.json`**：
  * `run_ooc_synth.py`：驱动 Vivado OOC 综合、布线（`--impl`）与 CDC/Methodology/Power 签核；对缺失报告（exit `2`）、`WNS < 0` 或 `WHS < 0`（exit `3`，仅显式 `--allow-timing-fail` 放行扫频探测）、Latch（exit `4`）与 CDC 违例（exit `5`）返回非零退出码。
  * `run_verilator_cpp.py`：Gate 2A 二态高速仿真与行/分支覆盖率检查（exit `4/5/6`）。
  * `run_modelsim.py`：Gate 2B ModelSim/Questa 无头四态 `X/Z` 验毒（`-vlog01compat -lint`），自动拦截 `X_VIOLATION`/`MISMATCH`/`** Error`，生成 `open_wave.do` 与含源文件 `SHA-256` 的 `result.json`。
  * `fsm_lint_gen.py`：区分图可达性与布尔守卫可满足性，支持 `check`、`gen` 与 `audit-rtl`。
  * `parse_xci.py`：支持 ANSI 与非 ANSI `_stub.v` 解析，校验模块名与端口数。
  * `manifest_tool.py` + `check_release_hygiene.py`：校验 60 个原语依赖与参数矩阵双工具 Lint、按拓扑序生成 `filelist.f`，并在发布前扫描密钥、本机路径、IP 地址与厂商报告残留。
* **60 个纯 Verilog-2001 FPGA 通用基础原语（`rtl/common/`，六大架构域）**：
  1. **CDC、复位与板级 I/O 域（5）**：`open_cdc_sync`、`open_rst_sync`、`open_cdc_pulse`、`open_cdc_handshake`、`open_edge_debounce`。
  2. **存储、FIFO、关联缓存与重排缓冲（11）**：`open_sdp_ram`、`open_tdp_ram`、`open_sync_fifo`、`open_async_fifo`（支持 `RAM_STYLE`）、`open_axis_fifo`（单时钟直通 AXI4-Stream FIFO）、`open_axis_async_fifo`（双时钟异步 AXI4-Stream CDC FIFO）、`open_axis_pkt_fifo`、`open_line_buffer`、`open_pingpong_ctrl`、`open_reorder_buf`、`open_cam`。
  3. **流、总线与协议代数（20）**：`open_skid_buffer`、`open_axis_join2`、`open_axis_fork`、`open_axis_mux`、`open_axis_demux`、`open_axis_switch`（支持 `IN_REG`/`OUT_REG` 双向寄存切片）、`open_axis_dwidth_conv`、`open_axis_keep_pack`、`open_gearbox`、`open_axis_checker`、`open_axi_checker`、`open_rr_arbiter`、`open_axil_csr`、`open_axil_demux`、`open_axil_mux`（N-to-1 多主 AXI4-Lite 仲裁器）、`open_axil_reg_slice`（5 通道 AXI4-Lite 时序隔离切片）、`open_axi_burst_gen`、`open_axi_wr_engine`、`open_axi_rd_engine`、`open_axi_bram_ctrl`。
  4. **流水线、时序与系统控制（5）**：`open_pipe_delay`、`open_credit_ctrl`、`open_timeout_guard`、`open_rate_gen`、`open_irq_ctrl`。
  5. **计算、DSP、AI/LLM 与视频加速（17）**：`open_lzc`、`open_fixed_round_sat`、`open_pipelined_div`、`open_cordic`、`open_fir_transposed`、`open_addr_gen_nd`、`open_mac_pe`、`open_complex_rot`、`open_bf16_fma`、`open_fp32_to_bf16`、`open_subbyte_unpack`、`open_tile_transpose`、`open_reduce_tree`、`open_stream_accum`、`open_pwl_lut`、`open_topk_select`、`open_prng_xoshiro`。
  6. **完整性与纠错编码（2）**：`open_crc`、`open_ecc_secded`。

---

## 二、仓库目录结构

```text
open-verilog-ip-skills/
├── README.md                        # 英文说明（English Documentation）
├── README_CN.md                     # 本文件（简体中文说明）
├── LICENSE                          # MIT 开源许可与版权声明
├── CHANGELOG.md                     # 版本变更说明
├── .gitignore                       # 通用 FPGA/Vivado/Verilator 忽略规则
├── docs/
│   ├── ARCHITECTURE.md              # 8-Skill 7 阶段闭环架构图与 60 个通用原语完整目录
│   └── CODING_STANDARD.md           # 权威纯 Verilog-2001 与 IC 严格时序编码规范
├── skills/                          # 8 大直接面向 LLM 使用的 FPGA RTL Skills
│   ├── ic-workflow-router/          # 总控路由（7 步刚性执行卡 + 双引擎仿真 + 扫频规范）
│   ├── ic-verilog-style/            # 纯 Verilog-2001 规范 + lint_v2001.py + manifest_tool.py + check_release_hygiene.py
│   ├── ic-fsm-design/               # 程序辅助 FSM 闭环 + fsm_lint_gen.py (图可达 + 守卫 SAT)
│   ├── ic-timing-cdc/               # 集成前预算 + 宽开关模板 + WNS/WHS + CDC/Bus-Skew
│   ├── ic-sim-debug/                # 双引擎排错闭环 + run_verilator_cpp.py + run_modelsim.py
│   ├── ic-xilinx-vivado/            # Day-0 预检 + Batch Tcl + parse_xci.py + parse_ppa.py + run_ooc_synth.py
│   ├── ic-ip-gen/                   # 规格/负向用例冻结、三种等价目标与净室 IP 生成
│   └── ic-ip-optimize/              # 固定条件 PPA 迭代优化闭环（端到端吞吐 + 3 轮止损）
└── rtl/
    └── common/                      # 60 个纯 Verilog-2001 基础原语 + manifest.json
```

---

## 三、快速上手（Quick Start）

### 1. 环境准备
* **仿真与静态检查**（Linux / macOS，或 Windows 下的 WSL）：安装 `verilator`、`iverilog`、`g++`、`make`、`python3`（可选安装 `yosys` 及 ModelSim/Questa，加入 `PATH` 或设置 `MODELSIM_BIN`）。Windows 多 WSL 发行版环境建议设置 `WSL_DISTRO`（如 `$env:WSL_DISTRO="Ubuntu-22.04"`）。
* **综合与实现（可选）**：安装 Vivado 并将其 `bin` 目录加入 `PATH`，或显式设置 `VIVADO_BIN`。

### 2. 一键安装到 AI 编程助手（推荐）

**跨平台通用 CLI（`skills.sh` — 支持 Antigravity、Claude Code、Codex、Cursor、Windsurf 等）**：
```bash
# 预览全部 8 个 Skill
npx skills add lihhf666-rgb/open-verilog-ip-skills --list

# 一键安装全部 8 个 Skill
npx skills add lihhf666-rgb/open-verilog-ip-skills
```

**Claude Code 插件市场一键订阅**：
```bash
/plugin marketplace add lihhf666-rgb/open-verilog-ip-skills
/plugin install open-verilog-ip-skills@open-verilog-ip-skills
```

**GitHub CLI（`gh skill`）**：
```bash
gh skill install lihhf666-rgb/open-verilog-ip-skills
```

### 3. 手动安装到你的工程中（遵循 MIT 许可要求保留 `LICENSE`）

**Linux / macOS (bash)**：
```bash
mkdir -p <your_repo>/.agents/skills <your_repo>/rtl/common <your_repo>/third_party/open-verilog-ip-skills
cp -r skills/*     <your_repo>/.agents/skills/
cp -r rtl/common/* <your_repo>/rtl/common/
cp    LICENSE      <your_repo>/third_party/open-verilog-ip-skills/LICENSE
```

**Windows (PowerShell)**：
```powershell
New-Item -ItemType Directory -Force "<your_repo>\.agents\skills", "<your_repo>\rtl\common", "<your_repo>\third_party\open-verilog-ip-skills" | Out-Null
Copy-Item -Recurse -Force skills\*     "<your_repo>\.agents\skills\"
Copy-Item -Recurse -Force rtl\common\* "<your_repo>\rtl\common\"
Copy-Item -Force          LICENSE      "<your_repo>\third_party\open-verilog-ip-skills\LICENSE"
```

### 3. 在目标工程根目录执行的一键门禁命令（全部统一从 `.agents/skills/` 调用）

> 若直接在 `open-verilog-ip-skills` 仓库本身运行，将下述 `.agents/skills` 替换为 `skills` 即可。

```bash
# 0) 校验公共原语清单并按拓扑依赖自动生成 filelist.f
python .agents/skills/ic-verilog-style/scripts/manifest_tool.py validate --manifest rtl/common/manifest.json
python .agents/skills/ic-verilog-style/scripts/manifest_tool.py filelist --manifest rtl/common/manifest.json \
  --modules open_axi_wr_engine open_axis_switch --out build/filelist.f

# 1) 状态机图可达 + 守卫可满足性检验与安全 FSM 生成 / 静态审计
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py check docs/<fsm>_spec.json
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py gen   docs/<fsm>_spec.json --out rtl/<fsm>.v --mermaid docs/<fsm>.mmd
python .agents/skills/ic-fsm-design/scripts/fsm_lint_gen.py audit-rtl rtl/<fsm>.v

# 2) Gate 1：纯 Verilog-2001 双工具 Lint（Verilator + Icarus Verilog）
python .agents/skills/ic-verilog-style/scripts/lint_v2001.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v [--params DATA_W=64] [--yosys]

# 3) Gate 2A：Verilator C++ 二态仿真 + 覆盖率门禁 + result.json
python .agents/skills/ic-sim-debug/scripts/run_verilator_cpp.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>.cpp --build-dir build/obj_sim --coverage --min-line-cov 80 --min-branch-cov 80

# 4) Gate 2B：ModelSim/Questa 四态 X/Z 验毒 + 中途复位 + result.json
python .agents/skills/ic-sim-debug/scripts/run_modelsim.py \
  --top tb_<ip>_4state --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>_4state.v --work-dir build/modelsim_work

# 5) Gate 3：Vivado OOC 综合 + Post-Route + CDC/Methodology/Power 检查 + result.json
python .agents/skills/ic-xilinx-vivado/scripts/run_ooc_synth.py \
  --top <TOP_MODULE> --part <TARGET_PART> \
  --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --out-dir build/reports/r0 --name <ip>_r0 --clk aclk --period 5.0 --impl
```

---

## 四、合规、安全与适用范围说明

1. **不含第三方专有内容**：本仓库仅包含原创的通用 Agent Skills 文档、通用自动化脚本及 60 个基础纯 Verilog-2001 原语与清单，**不包含**任何第三方专有/加密 IP、第三方厂商版权报告（`.rpt`）或具体商业 IP 的替代代码。
2. **第三方 IP 合规责任**：当开发者使用本套件中的方法论自行设计与第三方配置参数兼容的开源模块时，**严禁**逆向、反编译或解密任何受保护/加密 IP，且须自行评估并遵守相关 EDA 工具与 IP 厂商的许可协议。
3. **适用边界**：适用于纯数字逻辑、存储与重排缓存、算术与 GPU/LLM 训练推理加速流水线、视频处理、纠错校验、状态机与标准总线模块；芯片专用物理层/模拟硬核（如 MMCM/PLL、高速串行收发器、DDR PHY、XADC、硬核处理器）上板仍须使用芯片原厂硬核原语。
4. **本地命令执行安全提示**：`skills/*/scripts/` 中的脚本会调用本机安装的 `verilator`、`iverilog`、`vsim`、`g++`、`yosys` 或 `vivado`。建议仅在受控开发目录中运行，并在执行 AI 生成命令前进行常规代码审查。

---

## 五、License

本项目采用 [MIT License](LICENSE) 开源发布。分发或复用本仓库代码与文档时，请按协议要求保留 [LICENSE](LICENSE) 中的版权与许可声明。
