---
name: ic-sim-debug
description: >-
  基于 Verilator (C++) / Cocotb (Python) / iverilog 的纯 Verilog-2001 多语言高速仿真与系统化故障排查闭环 Skill。
  当需要搭建仿真测试台、运行回归测试、进行与官方 .xci 的逐拍等价性校验、或仿真出现 FAIL/死锁/数据错位/超时/X态需要精准定位根因时使用本 skill。
---

# 多语言高速仿真与故障排查闭环（`ic-sim-debug`）

## 一、定位与边界
* **只负责**：选择最优仿真引擎运行测试，并在测试失败时**严格按“抓首个出错拍 → 打印局部窗口 → 查根因表 → 单点修改”闭环定位 Bug**。
* **绝对禁止**：仿真报错后**禁止凭感觉乱改多处 RTL 碰运气！** 必须先定位到“出错的第一拍（First Mismatch Cycle）”，证明根因后再改 1 处！
* **一键 Verilator C++ 编译仿真工具（支持参数覆盖 `--params` 与行/翻转覆盖率 `--coverage`）**：
  ```bash
  python skills/ic-sim-debug/scripts/run_verilator_cpp.py --top <TOP_MODULE> --rtl rtl/<ip>.v rtl/common/open_skid_buffer.v --tb sim/tb_<ip>.cpp --build-dir build/obj_sim [--params DATA_W=64] [--coverage]
  ```
* **进阶验证签核（推荐用于高可靠与参数化 IP 交付）**：
  1. **代码与翻转覆盖率**：开启 `--coverage` 并在测试台退出前调用 `VerilatedCov::write("coverage.dat")`，确保核心状态机与异常分支行覆盖率达标（建议 ≥ 95%）；
  2. **在线协议检查器**：在测试台或顶层挂载 `rtl/common/open_axis_checker.v`，自动监控 `TVALID` 掉电、反压篡改 `TDATA/TKEEP/TLAST` 与死锁超时；
  3. **参数矩阵回归（Parameter Sweep）**：对参数化模块用 `--params` 扫测多组典型配置（如位宽 8/16/32/64、不同深度/模式），防止非默认参数出现位宽或逻辑 Bug；
  4. **轻量形式验证（可选）**：对核心 FIFO / Skid Buffer / Arbiter / 握手桥，可配合开源 `SymbiYosys (sby)` 做 BMC + Induction 永不死锁/永不丢包证明。
* 详细环境配置与参数见 [simulation-stack-guide.md](./references/simulation-stack-guide.md)，C++ 极速测试台直接拷贝改写 [tb_verilator_template.cpp](./resources/tb_verilator_template.cpp)。

---

## 二、仿真引擎选型矩阵（禁止盲选）

| 任务类型 | 唯一指定引擎 | 运行位置 |
| :--- | :--- | :--- |
| 常规模块回归 / 百万拍压力 / 带宽压测 / `.xci` 等价对拍 | **Verilator + C++ (`.cpp`)**（`-O3 --trace-fst`） | WSL `Ubuntu-22.04` |
| 零依赖 Python 极速对拍 / 算法模型验证（未装 Cocotb 首选） | **Verilator `.so` + Python `ctypes`**（实测 ~500 kcyc/s，比 xsim 快 >200×） | WSL `Ubuntu-22.04` |
| 复杂 AXI4 协议测试（已装 `cocotb` / `cocotbext-axi` 时） | **Verilator + Cocotb (Python)** | WSL `Ubuntu-22.04` |
| 复位后 `X/Z` 传播 / 未初始化抽检 | **Icarus Verilog (`iverilog -g2001 -Wall`)** | WSL `Ubuntu-22.04` |
| 采集官方 `.xci` 黄金参考波形 | **Vivado `xsim`**（调用 `ic-xilinx-vivado`） | Windows |

> **Windows → WSL 调用铁律（防踩坑）**：
> 1. 严禁从 PowerShell 内联传递含引号的多行 Bash 到 `wsl -- bash -c '...'`（PowerShell 会吞引号导致语法错）；**必须先写成 `.sh` 脚本并执行 `sed -i 's/\r$//' script.sh` 清除 CRLF 再运行**！
> 2. **并行编译参数必须写 `-j "$(nproc)"`**，严禁写 `-j 0`（Ubuntu 22.04 默认 Verilator 4.038 不支持 `-j 0` 会直接报错）！
> 3. 编译共享库供 Python `ctypes` 调用时，使用跨 Verilator 4.x/5.x 通用的 `make -C "$BDIR" -f V<top>.mk V<top>__ALL.a` 静态库链接法（不要硬编码 `V<top>__ALL.cpp`）。

---

## 三、标准仿真与排错闭环（Max Debug Loops = 5）

```text
[STEP 1] 确认待测 RTL 已通过 `ic-verilog-style` Lint（0 告警）
   │
[STEP 2] 编译并运行测试台（务必开启随机初值防 2 态盲区，兼容 Verilator 4.x/5.x）：
         verilator --cc --exe --build -j "$(nproc)" --default-language 1364-2001 \
           -Wall -Wno-DECLFILENAME --trace-fst --x-initial unique --x-assign unique -CFLAGS "-O3" \
           --Mdir /tmp/build_<mod> rtl/<mod>.v sim/tb_<mod>.cpp --top-module <mod>
         /tmp/build_<mod>/V<mod>
   │
[STEP 3] 判断运行结果：
         ├── Exit Code == 0 且打印 Errors: 0 ──▶ 抽跑 1 次 iverilog -g2001 4态检查 ──▶ [PASS 结束]
         └── Exit Code != 0 或超时（Timeout） ──▶ 进入 [STEP 4 精准定位]
   │
[STEP 4] 精准定位（严禁跳过直接改代码！）：
         4.1 锁定「首个出错周期 T_err」（忽略 T_err 之后所有级联报错！）
         4.2 在测试台（或临时 `ifndef SYNTHESIS 打印块）仅输出 [T_err - 5, T_err + 2] 窗口内：
             输入口(valid/ready/data)、状态机(state_r/state_next)、指针/计数器、输出口
         4.3 对照下方「仿真症状 → 根因确定性排查表」锁定唯一根因
   │
[STEP 5] 仅修复该 1 处根因（若发现是测试台采样时机错，只改测试台；若 RTL 错，改 RTL 后必须补跑 `ic-verilog-style` Lint）
         ──▶ 轮次 +1（超过 5 轮未解决则停止，输出 [T_err-5, T_err+2] 信号表向用户求助）
         ──▶ 回到 [STEP 2]
```

---

## 四、仿真故障确定性排查表（按现象对号入座）

| 报错现象（锁定在 `T_err`） | 第一怀疑根因（按概率排序） | 固定核查与修复动作 |
| :--- | :--- | :--- |
| **仿真超时 / 死锁（卡住永远不结束）** | ① 状态机卡死在某状态无法跳出；② `valid`/`ready` 双向互等；③ 复位极性写反（高有效/低有效搞混） | 打印死锁瞬间 `state_r`、`rst`、所有接口 `valid/ready`；检查 `ic-fsm-design` R1/R3/R5 规则 |
| **输出数据完全正确，但早了或晚了 1 拍** | ① 测试台在 `clk` 上升沿之后才读输出（采成了下一拍）；② BRAM/FIFO 标准模式 vs FWFT 模式延迟差 1 拍 | 在 C++ TB 中务必在 `clk=0; eval();` 后、`clk=1` 之前采样检查输出；核对 spec 延迟拍数 |
| **首笔数据正常，后续随机丢 1 拍或重复 1 拍** | 反压期间（`valid=1, ready=0`）输入数据被覆盖，或 `fire = valid & ready` 漏判了一侧 | 检查是否在 `s_valid && !s_ready` 时误更新了数据寄存器；检查是否漏写 Skid Buffer |
| **数值出现极大正数（如 `0xFFFFxxxx`）或符号反转** | 有符号/无符号混算，或算术右移用了 `>>` 而非 `>>>` | 全链路核查 `$signed(...)`，有符号右移改 `>>>` 并确认操作数声明为 `signed` |
| **加了 `--x-initial unique` 就挂，去掉就过** | 未复位的控制寄存器/标志位在复位后被提前读取 | 把该控制信号加入同步复位，或确保下游在 `valid=0` 时不依赖未初始化数据 |
| **Verilator 通过，但 `iverilog` 4 态输出全 `X`** | `mem` 数组未写入就先读、或复位未覆盖某些控制寄存器、或组合环初态为 `X` | 在 iverilog 中追踪第一个产生 `X` 的模块边界信号，补齐复位或读使能门控 |
| **与 Vivado `xsim` 官方 `.xci` 逐拍比对不一致** | ① 边界标志（`almost_full`/`prog_full`/`wr_data_count`）阈值差 1；② 异步复位释放延迟拍数不同 | 仅对照 `T_err` 这一拍的输入和标志值，翻官方 Product Guide 校准精确阈值与流水延迟 |

---

## 五、强制退出自检清单
- [ ] 已开启 `--x-initial unique --x-assign unique` 且回归 `Errors: 0`
- [ ] 测试台覆盖：**背靠背满载流**、**随机反压（`ready` 随机拉低）**、**空/满/零长度等边界条件**、**中途复位恢复**
- [ ] 已保留可复现的固定随机种子（`seed`）并输出吞吐率（`cycles/s`）
- [ ] 新模块已通过至少 1 次 `iverilog -g2001` 4 态无 `X` 态泄漏抽检
