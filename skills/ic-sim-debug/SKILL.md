---
name: ic-sim-debug
description: >-
  基于 Verilator (C++ 二态高速回归/覆盖率) + ModelSim/Questa (四态 X/Z 验毒/加密 IP/SDF) + Icarus Verilog 的纯 Verilog-2001 双引擎仿真与系统化故障排查闭环 Skill。
  当需要搭建仿真测试台、运行参数矩阵与覆盖率回归、执行四态 X 注入与中途复位验证、进行官方 .xci 逐拍等价校验、或定位 FAIL/死锁/错拍/超时/X态根因时使用本 skill。
---

# 双引擎高速仿真与四态验毒排错闭环（`ic-sim-debug`）

## 一、定位与双引擎分工原则
* **核心分工（互补而非替代）**：
  1. **Gate 2A — Verilator（二态高速引擎）**：负责主回归、百万拍压力、参数矩阵扫测（`--params`）、在线协议检查器（`open_axis_checker`/`open_axi_checker`）、行/分支覆盖率（`>= 80%`）以及端到端有效吞吐实测。
  2. **Gate 2B — ModelSim / Questa（四态严检引擎，无 ModelSim 时回退 `iverilog -g2001`）**：紧跟在 Verilator 通过后、Vivado 综合前执行，专门负责**主动 `X` 注入验毒**、**空闲/复位期 ROM/RAM 读使能门控审计**、**活动状态中途硬复位恢复**、**严格 Verilog-2001 编译检查（`-vlog01compat`）**，以及厂商加密 IP 联仿与门级 SDF 后仿。
* **绝对禁止**：仿真报错后严禁凭感觉乱改多处 RTL！必须锁定「首个出错周期 `T_err`」，打印局部窗口证明根因后再单点修改。

---

## 二、一键命令行工具

### 1. Gate 2A：Verilator C++ 编译仿真 + 覆盖率门禁
```bash
python skills/ic-sim-debug/scripts/run_verilator_cpp.py \
  --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>.cpp --build-dir build/<ip>/exp_sim/verilator \
  [--params DATA_W=64] --coverage --min-line-cov 80 --min-branch-cov 80 \
  --result-json build/<ip>/signoff/verilator_result.json
```
*(C++ 测试台模板见 [tb_verilator_template.cpp](./resources/tb_verilator_template.cpp))*

### 2. Gate 2B：ModelSim / Questa 无头四态 `X/Z` 验毒门禁
```bash
python skills/ic-sim-debug/scripts/run_modelsim.py \
  --top tb_<ip>_4state --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v \
  --tb sim/tb_<ip>_4state.v --work-dir build/<ip>/exp_sim/modelsim \
  [--modelsim-dir <MODELSIM_BIN_DIR>] [--generic DATA_W=32] [--log-waves] \
  --result-json build/<ip>/signoff/modelsim_result.json
```
*(纯 Verilog-2001 四态测试台模板见 [tb_modelsim_4state_template.v](./resources/tb_modelsim_4state_template.v)，支持环境变量 `MODELSIM_BIN` 自动解析路径；脚本自动生成 `open_wave.do` 供一键 GUI 查波形)*

---

## 三、仿真引擎选型矩阵（按场景对号入座）

| 验证任务 | 唯一指定引擎 | 运行位置 / 关键标志 |
| :--- | :--- | :--- |
| 常规功能回归 / 百万拍压力 / 参数矩阵 / 覆盖率 / 端到端吞吐 | **Verilator + C++ (`.cpp`)** | WSL / Linux（`-O3 --x-initial unique --x-assign unique --coverage`） |
| 零依赖 Python 算法模型高速对拍 | **Verilator `.so` + Python `ctypes`** | WSL / Linux（静态库 `V<top>__ALL.a` 链接法） |
| 复杂 AXI4 协议测试（已装 `cocotb` 时） | **Verilator + Cocotb (Python)** | WSL / Linux |
| 四态 `X/Z` 主动注毒 / 空闲 RAM 读检查 / 中途复位 / 厂商加密 IP / SDF 后仿 | **ModelSim / Questa**（回退：`iverilog -g2001`） | Windows / Linux（**必须用 `vlog -vlog01compat -lint`**，部分版本不接受 `-2001`） |
| 采集官方 `.xci` 黄金参考波形 | **Vivado `xsim`**（调用 `ic-xilinx-vivado`） | Windows（`-R` 批处理模式） |

> **跨平台防踩坑铁律**：
> 1. Windows 调 WSL 时严禁内联含引号的多行 Bash 到 `wsl -- bash -c '...'`，应使用跨平台 Python 脚本或先写 LF 行尾的 `.sh` 再执行。
> 2. Verilator 并行编译必须写 `-j "$(nproc)"`（禁用 `-j 0`，Verilator 4.038 不支持）。
> 3. ModelSim 对 Verilog-2001 **线网声明顺序**比 Verilator 更严格：所有 `wire` 必须在被引用前声明，严禁前向引用。

---

## 四、ModelSim 四态验毒 5 项硬门禁（Gate 2B 必过）

1. **严格编译零错误**：`vlog -vlog01compat -lint` 退出码为 `0`、`Errors: 0`。
2. **主动 `X` 注入**：测试台在复位期与全部 `valid == 0` 空闲气泡拍，必须主动向数据口及侧带配置口（`cfg_*`、`tuser`、`tkeep` 等）灌入 `'x`，暴露二态仿真看不见的控制/数据串扰。
3. **四值零泄露断言**：复位释放后，每个时钟上升沿用 `===` / `!==` / `^sig === 1'bx` 校验——所有控制输出（`valid`/`ready`/`error`/`done`）严禁出现 `X`/`Z`；每当 `valid === 1'b1` 时，全部载荷与侧带输出严禁含 `X`/`Z`。
4. **ROM / RAM 空闲读使能门控**：复位与 `IDLE` 期间，所有片上 ROM/RAM 读使能 `en` 必须门控关闭，防止读取未配置/未初始化地址把 `X` 注入下游流水线。
5. **活动态中途硬复位恢复**：在流水线满载、除法器/状态机/异步 FIFO 运行中途拉起复位若干拍后释放，验证无残留脏数据、无锁死，复位后新事务与参考模型 100% 匹配。

* **DRE / 非对齐地址边界矩阵（含 DMA / `TKEEP` 压紧类模块必测）**：
  * 对首拍稀疏 `TKEEP` × 目标地址低位偏移建立完整矩阵，额外必测：**单拍即 `TLAST`**、**背靠背连续短包**、**跨描述符边界拆分**与 **4 KiB 起始地址对齐边界**；
  * Scoreboard 须同步校验首个有效字节地址、完整数据、前后保护字节未被误改、总线 `AWADDR/AWLEN/AWSIZE/WSTRB`、描述符回写与中断，并保留原样稀疏输入 vs 等价紧致输入的双对照。

---

## 五、标准仿真与排错闭环（Max Debug Loops = 5）

```text
[STEP 1] 确认 RTL 已通过 `ic-verilog-style` 双工具 Lint（0 告警）与 `fsm_lint_gen.py audit-rtl`
   │
[STEP 2] Gate 2A：运行 Verilator C++（--x-initial unique --coverage --result-json）
         ├── FAIL / 覆盖率不达标 ──▶ 进入 [STEP 4 精准定位]
         └── PASS ──▶ 进入 [STEP 3]
   │
[STEP 3] Gate 2B：运行 ModelSim 四态验毒（run_modelsim.py，无 ModelSim 时跑 iverilog -g2001）
         ├── X_Violations > 0 或 Mismatches > 0 ──▶ 进入 [STEP 4 精准定位]
         └── PASS ──▶ [双引擎仿真全部通过，放行至 Vivado OOC]
   │
[STEP 4] 精准定位（严禁跳过直接改代码！）：
         4.1 锁定「首个出错周期 T_err」（忽略 T_err 之后所有级联报错）
         4.2 仅打印 [T_err - 5, T_err + 2] 窗口内：输入口、状态机、指针/计数器、输出口（ModelSim 可直接 `open_wave.do` 查首个红线 `X` 源头）
         4.3 对照下方排查表锁定唯一根因，单点修复（改 RTL 后必重跑 Lint）
         ──▶ 超过 5 轮未解决则停止，输出局部窗口表向用户汇报
```

---

## 六、仿真故障确定性排查表

| 报错现象（锁定在 `T_err`） | 第一怀疑根因（按概率排序） | 固定核查与修复动作 |
| :--- | :--- | :--- |
| **仿真超时 / 死锁** | ① FSM 卡死；② `valid`/`ready` 组合互等；③ 复位极性写反 | 打印死锁拍 `state_r`、`rst`、握手线；按 `ic-fsm-design` R1/R3/R8 排查 |
| **数据正确但早/晚 1 拍** | ① TB 在时钟上升沿后才采输出；② BRAM/FIFO 标准模式 vs FWFT 差 1 拍 | C++ TB 在 `eval()` 后、上升沿前采样 `valid && ready`；核对 spec 延迟 |
| **随机丢 1 拍或重复 1 拍** | 反压期间（`valid=1, ready=0`）输入被覆盖，或 `fire` 漏判一侧 | 检查 `s_valid && !s_ready` 是否误写数据寄存器；边界加 `open_skid_buffer` |
| **数值极大正数或符号反转** | 有符号/无符号混算；算术右移误用 `>>`；`-2^(W-1)` 取反未饱和 | 统一 `$signed(...)` 与 `>>>`；`-2^(W-1)` 取反/累加用符号扩展位判饱和 |
| **Verilator 过，ModelSim 报 `X_VIOLATION`** | ① 空闲/复位拍未门控 ROM/RAM 读使能；② 未复位控制寄存器被提前读；③ 侧带信号在 `valid=0` 时透传 `X` | 在 ModelSim 波形追溯首个标红 `X` 源头：补控制复位、门控 RAM `en`、隔离空闲侧带 |
| **ModelSim 编译报错而 Verilator 通过** | ① 线网前向引用；② 误传 `-2001` 标志；③ 隐含 SV 扩展语法 | 改用 `-vlog01compat -lint`；将所有 `wire` 声明移至引用前 |
| **与 Vivado `xsim` 官方 `.xci` 错拍** | ① 边界标志阈值差 1；② 未等 `glbl.GSR`（前 100 ns）释放 | TB 开头等 `#200; @(negedge clk);`；对照官方 PG 校准精确标志阈值 |

---

## 七、强制退出自检清单
- [ ] **Gate 2A（Verilator）**：`--x-initial unique --x-assign unique`、`Errors=0`、行/分支覆盖率 ≥ 80%、已测端到端有效吞吐
- [ ] **Gate 2B（ModelSim / 4-State）**：`-vlog01compat -lint` 零错、主动注 `X` 下 `X_Violations=0`、`Mismatches=0`、ROM/RAM 空闲读门控与中途硬复位恢复通过
- [ ] 测试台覆盖：背靠背满载、随机反压、负向与极值边界（零长度、`-2^(W-1)`、非法输入）
- [ ] 已归档机器可读 `verilator_result.json` 与 `modelsim_result.json`（含固定随机种子与源文件 `SHA-256`）
