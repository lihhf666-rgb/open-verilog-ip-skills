# 纯 Verilog-2001（`.v`）FPGA 编写规范与避坑手册

本手册面向 **FPGA 可综合 RTL（Xilinx Vivado、BRAM/DSP48/SRL 友好） + Verilator `-Wall` + Icarus Verilog `-g2001`** 检查目标（同步保持通用可综合前端风格），所有规则严格限定在 **IEEE 1364-2001（纯 Verilog-2001）** 范围内。

---

## 1. 语法红线（纯 Verilog-2001 兼容性）

### 1.1 强制文件头尾宏保护
每个 `.v` 文件**必须**在顶部声明 `` `default_nettype none ``，在底部恢复 `` `default_nettype wire ``，杜绝因信号拼写错误隐式生成 1-bit wire。

```verilog
`timescale 1ns / 1ps
`default_nettype none

module my_ip #(
    parameter integer DATA_W = 32
) (
    input  wire              clk,
    input  wire              rst,
    input  wire [DATA_W-1:0] din,
    output reg  [DATA_W-1:0] dout
);
    // ...
endmodule

`default_nettype wire
```

### 1.2 严禁混入 SystemVerilog 特性
以下语法在纯 Verilog-2001（及 Vivado Block Design 直接引用 `.v`）中**一律禁止**：
* ❌ `logic`、`bit`、`byte`、`int`（一律使用 `wire` / `reg` / `integer`）
* ❌ `always_ff`、`always_comb`、`always_latch`（一律使用 `always @(posedge clk)` 与 `always @(*)`）
* ❌ `enum`、`typedef`、`struct`、`union`、`package`、`interface`
* ❌ `++`、`--`、`+=`、`.*`、`.name` 隐式端口连接
* ❌ `unique case` / `priority case`

### 1.3 禁止不可综合写法进入 RTL
* ❌ RTL 赋值中禁止加 `#1`、`#delay`（会破坏 Verilator 性能并引发前后仿不一致）。
* ❌ 禁止使用 `initial` 初始化普通触发器（仅允许在 ROM/LUT 查找表初始化且确认综合工具支持时使用）。
* ❌ 禁止在内部模块使用 `tri` / `inout`（三态仅允许在芯片最顶层 IO PAD 处例化）。
* ✅ 仿真专用的 `$display` / 断言检查必须包裹在 `` `ifndef SYNTHESIS ... `endif `` 中。

---

## 2. 组合逻辑与时序逻辑铁律

### 2.1 阻塞与非阻塞严格分离
* **时序逻辑（`always @(posedge clk)`）**：**100% 使用非阻塞赋值 `<=`**。
* **组合逻辑（`always @(*)`）**：**100% 使用阻塞赋值 `=`**。
* ❌ 严禁在同一个 `always` 块内混用 `=` 和 `<=`（仅允许块内纯临时变量，但仍建议拆开以保证可读性）。
* ❌ 严禁对同一个变量在多个 `always` 块中赋值（Multi-driven net）。

### 2.2 彻底消灭意外 Latch
在每个 `always @(*)` 块的**第一行**，为该块内所有被赋值的 `reg` 赋予明确默认值：

```verilog
// ✅ 正确：块首默认赋值，绝不产生 Latch
always @(*) begin
    next_state = state;
    wr_en_next = 1'b0;
    case (state)
        ST_IDLE: begin
            if (start_i) begin
                next_state = ST_RUN;
                wr_en_next = 1'b1;
            end
        end
        ST_RUN: begin
            if (done_i) begin
                next_state = ST_IDLE;
            end
        end
        default: begin
            next_state = ST_IDLE;
        end
    endcase
end
```

* ❌ 禁止依赖 `// synopsys full_case parallel_case` 综合指令，一律用完整的 `default:` 分支表达意图。

### 2.3 状态机（FSM）规范
* 推荐使用 **标准两段式（寄存次态 + 组合跳转）或三段式（独立寄存输出，消毛刺且利时序）**。
* 状态常量必须用 `localparam` 并**显式指定位宽**：

```verilog
localparam [2:0] ST_IDLE  = 3'd0;
localparam [2:0] ST_ADDR  = 3'd1;
localparam [2:0] ST_DATA  = 3'd2;
localparam [2:0] ST_RESP  = 3'd3;
```

---

## 3. Verilator `-Wall` 与位宽陷阱

Verilator 的静态检查接近商业 Lint（SpyGlass）水准，写出 **Verilator `--lint-only -Wall` 零 Warning** 的代码，在面试和流片中极其加分。

### 3.1 严格位宽对齐（消除 `WIDTHEXPAND` / `WIDTHTRUNC`）
Verilog 中不带位宽的整数（如 `1`、`0`）默认是 **32-bit 有符号数**，直接参与非 32-bit 运算会触发位宽扩展/截断告警！

```verilog
// ❌ 错误：1 是 32-bit，触发 WIDTHEXPAND / WIDTHTRUNC
cnt_r <= cnt_r + 1;

// ✅ 正确：显式构造等宽常量
localparam [CNT_W-1:0] CNT_ONE = {{(CNT_W-1){1'b0}}, 1'b1};
cnt_r <= cnt_r + CNT_ONE;
```

### 3.2 杜绝有符号/无符号混算陷阱
Verilog 规则：**只要一个表达式中混入任意一个无符号操作数，整个表达式都会被强制按无符号计算！**

```verilog
// ❌ 极其隐蔽的 Bug：shift_amt 无符号会导致整个乘法/比较变无符号
wire signed [15:0] a;
wire        [15:0] b;
wire signed [31:0] prod = a * b; // 错误！a 会被当成无符号数！

// ✅ 正确：显式把无符号数扩展 1 位零再转 $signed，或统一有符号
wire signed [32:0] prod_ok = $signed(a) * $signed({1'b0, b});
```

### 3.3 消除 `UNOPTFLAT`（隐式组合环）
在 `generate` 循环或向量拼接中，如果同一个向量的高位在组合逻辑里依赖低位（如行波进位链 `c[i+1] = f(c[i])`），Verilator 会报 `UNOPTFLAT` 导致仿真性能暴跌。
* ✅ 解法：拆分为独立中间信号，或改用清晰的分级流水线/树形结构。

### 3.4 避免 `UNUSED` / `UNDRIVEN`
* 所有输入端口和内部信号必须被有效使用；如因协议兼容性保留未用信号（例如 AXI 的 `awprot`），应使用明确的空读或 Verilator 局部注释标明，而非放任满屏告警。

### 3.5 防范 2 态仿真掩盖 `X` 态 Bug
Verilator 是 2 态仿真器（只有 `0` 和 `1`，无 `X`/`Z`）：
* 所有控制寄存器、Valid 标志、状态机必须明确复位；
* 仿真时必须加 `--x-initial unique --x-assign unique` 强制随机初始化未复位寄存器，暴露未初始化依赖。

---

## 4. 复位策略与跨时钟域（CDC）规范

### 4.1 复位策略（兼顾 Xilinx 7 系列 FPGA 与 ASIC）
* **Xilinx 7 系列等 FPGA 推荐同步复位**（符合 UG901，减少 Control Sets，利于推断 DSP48E1 和 BRAM 内部寄存器）；若目标兼顾 ASIC 异步低有效复位，统一在模块顶层用**“异步复位、同步释放”**桥接模块统一转换。
* **关键优化**：**只复位控制通路（状态机、`valid`、指针、计数器），不复位纯数据通路寄存器（如 64-bit/512-bit 流水线数据）**——可显著降低复位网络扇出、提升最高主频（Fmax）并减少 LUT 消耗。

### 4.2 CDC（跨时钟域）红线
1. **单比特控制信号跨时钟域**：
   * 源时钟域输出前**必须是纯寄存器输出**（禁止组合逻辑直接跨时钟域，防止毛刺被采到！）；
   * 目的时钟域必须使用 **至少两级触发器打拍同步**，并添加 Xilinx 属性约束：
   ```verilog
   (* ASYNC_REG = "TRUE" *) reg sync_ff1_r;
   (* ASYNC_REG = "TRUE" *) reg sync_ff2_r;
   ```
2. **多比特数据/总线跨时钟域**：
   * ❌ **绝对禁止**直接对多比特总线打两拍（各比特偏斜会导致采到撕裂的非法值）！
   * ✅ 必须使用 **格雷码异步 FIFO**（连续数据流）或 **双时钟域 Req-Ack 握手同步器**（低频配置/单次数据）。
3. **脉冲同步（快时钟域 → 慢时钟域）**：
   * 不能直接打两拍（脉冲可能漏采），必须用 **Toggle 翻转同步器** 或 **握手反馈脉冲展宽**。

---

## 5. AXI4 / AXI-Stream / Valid-Ready 握手规范

编写开源替代 IP（FIFO / DMA / Crossbar）或加速器时，必须严格遵守 AMBA 握手协议：

1. **防死锁第一铁律**：**Master 的 `valid` 绝对不能组合依赖 Slave 的 `ready`！**（Slave 的 `ready` 可以依赖 `valid`，但建议寄存输出以避免组合环）。
2. **保持不变原则**：一旦 `valid == 1'b1` 且 `ready == 1'b0`，下一拍 `valid` 必须保持 `1'b1`，且 `data`/`last`/`keep` 等所有载荷必须保持绝对不变，直到 `valid && ready` 握手成功。
3. **Skid Buffer（Register Slice）切分时序**：
   * 当 `ready` 反压链太长导致时序违例时，不要破坏握手协议，而是插入标准 **2-entry Skid Buffer**，同时打断 `valid`/`data` 正向路径与 `ready` 反向路径，且保持 **100% 满吞吐（无气泡）**！
4. **AXI4 Burst 硬规则**：
   * 单次突发传输**绝对不能跨越 4KB 地址边界**（`addr[11:0] + (len + 1) * bytes_per_beat <= 4096`）；
   * `AW`、`W`、`AR` 通道独立握手，切勿假设 `AW` 一定早于 `W` 到达。

---

## 6. Xilinx 7 系列 BRAM 与 DSP48E1 标准推断模板

为了保证手写的纯 Verilog 替代 IP 既能在 Verilator 高速仿真，又能在 Vivado 综合出高效硬件（不吃爆 LUT）：

### 6.1 同步双口 BRAM 推断（UG901 标准）
* 读地址必须在时钟沿寄存（同步读），**不要对整个 `mem` 数组写复位**！

```verilog
(* ram_style = "block" *) reg [DATA_W-1:0] mem [0:DEPTH-1];

// Port A: 同步写
always @(posedge wr_clk) begin
    if (wr_en) begin
        mem[wr_addr] <= wr_data;
    end
end

// Port B: 同步读（可选再加一级输出寄存器提升 Fmax）
always @(posedge rd_clk) begin
    if (rd_en) begin
        rd_data_r <= mem[rd_addr];
    end
end
```

### 6.2 DSP48E1 流水线乘加推断
* 输入（`a_r`, `b_r`）、乘法结果（`m_r`）、累加结果（`p_r`）三级寄存全部使用**同步复位或无复位**，Vivado 会自动打包进单个 DSP48E1 内部流水线（MREG + PREG），在 `-2` 器件上轻松跑上 250+ MHz。

---

## 7. 代码风格与命名约定

| 类别 | 推荐命名规范 | 示例 |
| :--- | :--- | :--- |
| 参数 / 局部常量 | 全大写蛇形 | `DATA_W`, `ADDR_W`, `ST_IDLE` |
| 端口信号 | 统一清晰方向或标准总线前缀 | `clk`, `rst`, `s_axis_tdata`, `m_axi_awaddr` |
| 寄存器变量 | 后缀 `_r`（或 `_q`） | `wr_ptr_r`, `state_r`, `valid_r` |
| 组合次态变量 | 后缀 `_n`（或 `_next`） | `state_n`, `wr_ptr_n` |
| 低有效信号 | 明确后缀 `_n` | `rst_n`, `cs_n`（避免与次态混用时，次态统一用 `_next`） |
| `generate` 块 | 必须给每个 `generate` 块命名 | `genvar i; generate for (...) begin : gen_lane ... end endgenerate` |
| 模块例化 | **必须使用命名端口连接**，禁止位置连接 | `.clk(clk), .rst(rst)` |
