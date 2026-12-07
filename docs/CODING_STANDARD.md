# Pure Verilog-2001 FPGA RTL Coding Standard (Agent-First Edition)

> **定位**：面向不同能力等级的 LLM Agent 与硬件工程师，提供**简洁、无歧义、可执行**的纯 **IEEE 1364-2001** 代码规范。目标是让 Agent 在**最少迭代轮次（1–2 轮）**内一次写出 **Lint 0 警告、ModelSim 4 态 0 `X`、Vivado 高主频收敛、低资源占用** 的可综合 RTL。

## 权威参考基准
本规范严格综合以下行业公认标准与经典著作的核心结论：
1. **IEEE Std 1364-2001**：纯 Verilog-2001 语法、ANSI 端口、有符号算术与索引切片 `[base +: W]`。
2. **Clifford E. Cummings（Sunburst Design / SNUG 系列经典论文）**：阻塞/非阻塞铁律、三段式无毛刺 FSM、禁止 `full_case/parallel_case`、格雷码异步 FIFO 与 CDC 设计规范。
3. **AMD/Xilinx UG901（Vivado Synthesis）& UG949（UltraFast Design Methodology）**：同步复位与 Control Sets 最小化、BRAM `DOA_REG`/`DOB_REG` 输出寄存、DSP48E1 流水推断、`ASYNC_REG` 与高扇出控制。
4. **Stuart Sutherland — *Verilog and SystemVerilog Gotchas***：无位宽 32-bit 整数陷阱、有符号/无符号混算晋升规则、补码最小值 `-2^(W-1)` 取反溢出与声明先于引用。
5. **Keating & Bricaud — *Reuse Methodology Manual (RMM)* & lowRISC Style Guide**：模块边界寄存化、确定性命名与可复用接口契约。
6. **ARM AMBA AXI4 / AXI4-Stream 协议规范（IHI 0022 / IHI 0051）**：Valid-Ready 防死锁、反压稳态保持、4 KiB 突发边界与 AW/W 独立到达。
7. **Synopsys Design Compiler / Fusion Compiler RTL Coding Guidelines & Himanshu Bhatnagar — *Advanced ASIC Chip Synthesis***：晚到信号后置、树形平衡加法、控制/数据通路分离、ICG 友好使能与零跨界组合穿通。

---

## 一、硬性语法与编译兼容红线（`S01`–`S06`：消除首轮编译与 Lint 报错）

| 编号 | 强制规则（PASS） | 严禁写法（FAIL） | 根因 |
| :---: | :--- | :--- | :--- |
| **S01** | 文件头 2 行固定 `` `timescale 1ns / 1ps `` + `` `default_nettype none ``，末行恢复 `` `default_nettype wire `` | 省略 `default_nettype` | 拼错信号名会隐式生成 1-bit 悬空 wire |
| **S02** | 纯 Verilog-2001 ANSI 端口，显式写 `input wire` / `output wire` / `output reg` | `logic`、`always_ff`、`always_comb`、`enum`、`struct`、`++`、`+=`、`.*`、`for (int i=...)` | 破坏纯 `.v` 跨工具与 Vivado BD 兼容性 |
| **S03** | **先声明、后引用**：所有 `localparam`/`wire`/`reg` 必须在使用行之前声明 | 先 `assign a = b;` 后声明 `wire b;` | Verilator 放过但 **ModelSim `-vlog01compat` 直接报错** |
| **S04** | 时序块 `always @(posedge clk)` 只用 `<=`；组合块 `always @(*)` 只用 `=` | 混用 `=` 与 `<=`、同一信号多 `always` 驱动、RTL 中写 `#delay` | 引发前后仿竞争与多驱动错误 |
| **S05** | `always @(*)` 块首给**全部**被赋值 `reg` 赋默认值；所有 `case` 必须写 `default:` | 漏赋分支、使用 `// synopsys full_case parallel_case` | 产生意外 Latch 与前后仿语义不一致 |
| **S06** | 例化一律命名端口（`.clk(clk)`）；`generate` 块必命名（`begin : gen_x`）；组合块读取一维扁平向量 `[i*W +: W]` | 位置例化、未命名 `generate`、在 `always @(*)` 中读二维未打包数组 | `iverilog` 灵敏度表漏触发、可读性差 |

---

## 二、位宽、有符号算术与四态防毒规则（`W01`–`W05`：消除隐蔽功能与 `X` 态 Bug）

| 编号 | 强制规则（PASS） | 严禁写法（FAIL） |
| :---: | :--- | :--- |
| **W01** | **禁止无位宽整数运算**：所有常量显式标位宽或参数化构造 `localparam [W-1:0] ONE = {{(W-1){1'b0}}, 1'b1};` | `cnt <= cnt + 1;`、`if (x == 0)`（默认 32-bit 触发 `WIDTHEXPAND`/`WIDTHTRUNC`） |
| **W02** | **有符号隔离**：涉及有符号运算时全部操作数显式 `$signed(...)`；无符号数先补 `1'b0` 再 `$signed({1'b0, u})`；算术右移用 `>>>` | `signed_a * unsigned_b`（混入任一无符号数会导致整个表达式按无符号计算！） |
| **W03** | **补码极值 `-2^(W-1)` 与饱和安全**：有符号取反须特判最小负数饱和至 `2^(W-1)-1`；加减溢出用 **1-bit 符号扩展位**（`sum[W] != sum[W-1]`）判饱和 | 直接 `-x`（`-(-128)` 在 8-bit 下回绕为 `-128`）或截断后再判符号 |
| **W04** | **控制复位、数据不复位 + 空闲读门控**：FSM/`valid`/指针/计数器必须复位；**`IDLE` 与复位期必须门控关闭 ROM/RAM 读使能 `en`** | 未复位控制标志、空闲拍任由 RAM 读未初始化地址导致 ModelSim 四态泄露 `X` |
| **W05** | **未用信号显式归约**：协议保留的未用输入统一 `wire unused_ok = &{1'b0, sig};` | 留满屏 `UNUSED` 告警或滥用 `verilator lint_off` |

```verilog
// ✅ W03 标准范式：W-bit 有符号加法饱和（1-bit 符号扩展，无回绕、1 级逻辑）
wire signed [W:0]   sum_ext = {a[W-1], a} + {b[W-1], b};
wire                ovf_pos = (~sum_ext[W]) &  sum_ext[W-1];
wire                ovf_neg =   sum_ext[W]  & (~sum_ext[W-1]);
wire signed [W-1:0] sum_sat = ovf_pos ? {1'b0, {(W-1){1'b1}}} :
                              ovf_neg ? {1'b1, {(W-1){1'b0}}} : sum_ext[W-1:0];
```

---

## 三、首轮即高主频的时序与微架构规则（`T01`–`T06`：减少 80% 时序返工）

| 编号 | 强制规则（PASS） | 典型反例（导致 WNS 暴跌） | 实测收益 / 目的 |
| :---: | :--- | :--- | :--- |
| **T01** | **组合深度预算**：200–300 MHz 设计，寄存器间组合逻辑 **≤ 4–5 级 LUT**；宽加法树每 2 级打 1 拍；跨模块胶水逻辑（宽 MUX/地址偏置+比较/向多通道广播）≤ 3 级且广播前打 1 拍 | 跨模块串联 `MUX -> 多级 CARRY4 -> 扇出到 16 路通道`（单拍 13 级逻辑） | 首轮即具备 250–350 MHz 收敛基础 |
| **T02** | **BRAM/ROM 默认开启输出寄存（≥200 MHz）**：同步读后再加 1 级无复位寄存器吸收进 `DOA_REG`/`DOB_REG`；严禁将 BRAM 读口经宽比较器直连 `FDRE/R` | 直接用未打拍 `RAMB18E1` 读出（`CLK→Q ≈ 1.8~2.5 ns`）驱动比较器与同步复位脚 | BRAM 输出延迟从 `~2.2 ns` 降至 `~0.8 ns` |
| **T03** | **DSP48E1 标准三级流水**：输入寄存 → 乘积 `MREG` → 累加 `PREG` 均采用无复位或同步复位；严禁在后加法器出口同拍串接组合比较器 | 乘法器带异步复位、或未加流水线寄存 | 0 LUT 映射单颗 DSP48E1，轻松 >300 MHz |
| **T04** | **数据通路去复位 + 规避 `/R` 与 `SRL16E` 陷阱**：宽数据寄存器/RAM 严禁接复位；关键路径条件清零若被抽到 `FDRE/R` 加 `(* extract_reset = "no" *)`；高频深度流水防误抽慢速 SRL 加 `(* srl_style = "register" *)` | 对 512-bit 数据寄存器写 `if (rst) data <= 0;` | 大幅降低复位扇出与 Control Sets，消除 `/R` 脚 `~0.3 ns` 惩罚 |
| **T05** | **Look-Ahead 预判控制标志**：驱动 BRAM 使能、FIFO 空满或 FSM 跳转的宽比较器，改为用下一拍值预先寄存 `full_r` / `empty_r` / `last_r` | 用组合 `assign full = (cnt >= DEPTH);` 直接驱动外部反压 | 消除计数比较器在接口上的关键路径 |
| **T06** | **模块边界寄存化与反压切分**：外部输出尽量寄存；长 `ready` 反压链插入 `open_skid_buffer`；多端口交叉开关开启输入/输出双向寄存切片（`IN_REG=1, OUT_REG=1`） | 多级模块串联组合 `ready` 链或交叉开关输入直连仲裁器 | 彻底消除跨模块组合环与往返长路径 |

---

## 四、复位与跨时钟域（CDC）红线（`C01`–`C04`）

* **C01（同步复位优先）**：FPGA 内部推荐同步复位（UG949）；如需兼容外部异步复位，在模块顶层用 `open_rst_sync` 转为“异步断言、同步释放”，杜绝复位域交叉（RDC）。
* **C02（单比特 CDC）**：源域必须先寄存去毛刺，目的域例化 `open_cdc_sync`（自带 `(* ASYNC_REG = "TRUE" *)` 与 `(* SHREG_EXTRACT = "NO" *)`）；快到慢脉冲用 `open_cdc_pulse`。
* **C03（多比特 CDC）**：严禁对多比特总线直接打两拍！流数据一律复用 `open_axis_async_fifo` / `open_async_fifo`，低频配置用 `open_cdc_handshake`。
* **C04（合法 XDC 约束）**：严禁对未同步路径粗暴加 `set_false_path`；格雷码异步 FIFO 必须成对配置 `set_max_delay -datapath_only` + `set_bus_skew` 并通过 `report_bus_skew` 签核。

---

## 五、状态机与 Valid-Ready 握手铁律（`H01`–`H04`）

* **H01（防死锁第一铁律）**：Master 的 `valid` **绝对禁止**组合依赖 Slave 的 `ready`；仅用 `fire = valid & ready` 推进状态与数据。
* **H02（反压不变原则）**：`valid == 1'b1 && ready == 1'b0` 期间，`valid` 与所有载荷/侧带信号必须严格保持不变。
* **H03（三段式无毛刺 Safe FSM）**：
  1. 第 1 段：`always @(posedge clk)` 同步更新 `state_r <= state_next`（带复位到 `ST_IDLE`）；
  2. 第 2 段：`always @(*)` 块首 `state_next = state_r;`，`case (state_r)` 必带 `default: state_next = ST_IDLE;`；
  3. 第 3 段：`always @(posedge clk)` 基于 `state_next` 寄存输出（零毛刺且无额外延迟）；One-Hot 状态机附加 `(* fsm_safe_state = "default_state" *)`。
* **H04（AXI4 多通道安全）**：写通道必须支持 `AW` 与 `W` 任意先后到达；单次突发严禁跨 4 KiB 边界（优先复用 `open_axi_burst_gen` / `open_axil_csr` / `open_axil_mux`）。

---

## 六、统一命名与文件结构规范（提升可读性与跨 Agent 协作）

| 类别 | 约定 | 示例 |
| :--- | :--- | :--- |
| 常量 / 参数 / 状态 | 全大写蛇形 + 显式位宽 | `DATA_W`, `localparam [1:0] ST_IDLE = 2'd0;` |
| 模块端口 | 统一后缀 `_i` / `_o` 或标准 AXI 前缀 | `cfg_valid_i`, `s_axis_tdata`, `m_axil_awaddr` |
| 内部信号 | 寄存器 `_r`，组合 reg `_c`，线网 `_w`，次态 `_next` | `state_r`, `state_next`, `mux_out_c`, `fire_w` |
| 极性清晰 | 低有效必带 `_n`，不与次态混用 | `aresetn`, `rst_n` |

### 标准模块骨架（所有 Agent 写新模块直接套用）
```verilog
// SPDX-License-Identifier: MIT
`timescale 1ns / 1ps
`default_nettype none

module open_example #(
    parameter integer DATA_W = 32
) (
    input  wire              clk,
    input  wire              rst,
    input  wire              s_valid_i,
    output wire              s_ready_o,
    input  wire [DATA_W-1:0] s_data_i,
    output reg               m_valid_o,
    input  wire              m_ready_i,
    output reg  [DATA_W-1:0] m_data_o
);
    // 1. Localparams & explicit-width constants
    // 2. Internal regs & wires (declared BEFORE first use)
    // 3. Combinational logic (always @(*), defaults at top, blocking =)
    // 4. Control sequential logic (always @(posedge clk), reset control only, <=)
    // 5. Datapath sequential logic (always @(posedge clk), NO reset, <=)
endmodule

`default_nettype wire
```

---

## 七、严格时序 IC / ASIC 前端进阶语法规范（`A01`–`A08`）

面向 **高频 FPGA（≥ 300–500 MHz）与 ASIC 标准单元综合（GHz 级）** 的严格时序收敛要求，在基础规范之上补充以下 8 条结构级编码规则，直接决定综合网表的拓扑深度与布线拥塞：

| 编号 | 强制规则（PASS） | 反例（破坏时序收敛） | 硬件拓扑收益 |
| :---: | :--- | :--- | :--- |
| **A01** | **晚到信号后置（Late-Arriving Signal Restructuring）**：将最晚到达的控制/比较/仲裁结果放在紧贴寄存器 `/D` 口的**最后一级 2:1 MUX**，两条数据支路提前并行预计算 | 把晚到的 `sel` 或进位信号塞进加法器/多层 `if-else` 最内层 | 关键路径直接缩短 2–4 级门延迟 |
| **A02** | **消灭长优先级链，显式平衡树形结构**：互斥条件用扁平 `case` 或 One-Hot 并行与或树；多操作数相加显式加括号写成平衡二叉树 `(a + b) + (c + d)` | 超过 4 层的串行 `if / else if / else if`、左结合连加 `a + b + c + d` | 逻辑深度从 $O(N)$ 降至 $O(\log_2 N)$ |
| **A03** | **比较器与算术重排**：能用相等比较 `==`（XNOR 树）就不用大小比较 `>=`/`<`（长进位链）；避免同拍串联 `加/减法 → 宽比较`；关键路径禁用非常数 2 次幂的 `/` 与 `%` | `if ((a + b) >= LIMIT)` 同拍驱动跳转或反压 | 消除进位链叠加比较器进位链的双重延迟 |
| **A04** | **严格边界寄存与零跨界穿通（RMM 铁律）**：子模块所有对外输出一律寄存，禁止输入经组合逻辑直通到输出（Zero Feedthrough），保证层次化预算清晰 | 多层子模块间组合直穿导致后端 P&R 无法独立切分时序预算 | 跨模块边界延迟可控，利于大芯片分层物理实现 |
| **A05** | **ICG 友好使能与纯净时钟/复位**：**严禁手写组合门控时钟**（`clk & en`）或组合生成复位；一律写标准 `if (en)` 供 ASIC 自动插无毛刺 ICG 单元、FPGA 映射 `CE` | `assign gclk = clk & en;` 或组合逻辑驱动异步复位端 | 消除时钟偏斜、毛刺与 Recovery/Removal 违例 |
| **A06** | **关键路径克制资源共享（宁复制小算术，不前置大 MUX）**：关键路径上若为复用一个加法器而在输入端加宽 MUX，反而增加逻辑级数与布线绕远；应复制小算术单元、在输出端二选一 | 关键路径先 `mux(a,b)` 再进加法器 | 算术与选择并行，压缩关键路径数据延迟 |
| **A07** | **高扇出控制寄存器显式按片复制**：驱动宽数据通路（≥ 32 负载）的使能/选通/移位量寄存器，在 RTL 中按 Slice/Bank 手动复制寄存器（必要时加 `(* max_fanout = 32 *)`） | 单颗控制触发器跨大片区域扇出驱动上百个数据位 | 大幅压低 ASIC 线网 RC 延迟与 FPGA 布线占比 |
| **A08** | **控制/数据通路分离与操作数隔离**：宽数据通路与复杂控制逻辑分块编写；模块空闲时用 `if (en)` 保持输入寄存器不翻转，防止无关控制锥混入宽数据 MUX | 控制状态变量直接参与宽数据算术的每一级选择 | 同时改善建立时间余量与动态翻转功耗 |

### 典型严格时序改写范式（直接对照套用）

```verilog
// ❌ 差：晚到信号 late_sel 放进算术前级 + 串行左结合加法 + 大小比较
wire [W-1:0] bad_sum  = a + b + c + d;                         // 3 级串行加法
wire [W-1:0] bad_res  = late_sel ? (bad_sum + x) : (bad_sum + y);
wire         bad_done = (cnt_r >= MAX_VAL);                    // 长进位链比较

// ✅ 优（A01 + A02 + A03 + A06）：平衡二叉树 + 两条支路并行预算 + 晚到信号置末级 MUX + 相等比较
wire [W-1:0] sum_ab   = a + b;
wire [W-1:0] sum_cd   = c + d;
wire [W-1:0] sum_tot  = sum_ab + sum_cd;                       // 2 级平衡树
wire [W-1:0] cand_x   = sum_tot + x;                           // 并行预算支路 1
wire [W-1:0] cand_y   = sum_tot + y;                           // 并行预算支路 2
wire [W-1:0] opt_res  = late_sel ? cand_x : cand_y;            // 晚到信号仅过 1 级 MUX
wire         opt_done = (cnt_r == MAX_VAL);                    // 相等比较（XNOR 树）
```

---

## 八、提交 Lint 前 10 秒机械自检表（所有 Agent 必跑）
- [ ] **S01–S03**：头尾 `default_nettype` 完整、0 SystemVerilog 语法、所有 `wire` 声明在引用之前
- [ ] **S04–S05**：时序全 `<=`、组合全 `=`、所有 `always @(*)` 块首有默认赋值、`case` 有 `default:`
- [ ] **W01–W04**：无裸整数 `1`/`0` 运算、有符号全 `$signed`、`-2^(W-1)` 与溢出安全、空闲拍 RAM/ROM 读使能已门控
- [ ] **T01–T04**：数据通路无复位、≥200 MHz BRAM 有输出寄存、寄存器间组合级数 ≤ 4–5 级、无跨模块组合 `ready` 环
- [ ] **A01–A05**：晚到信号置末级 MUX、多操作数显式平衡括号、无长优先级链、无跨模块组合穿通、无手写门控时钟
- [ ] **H01–H03**：`valid` 不依赖 `ready`、反压稳态不变、外发控制信号已寄存
