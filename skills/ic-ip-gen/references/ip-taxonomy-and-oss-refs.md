# 全类型 FPGA IP 分类架构、56 个可组合基础原语库与公开开源参考标杆

本文档供所有 FPGA RTL Skill（特别是 `ic-ip-gen`、`ic-fsm-design`、`ic-timing-cdc`、`ic-verilog-style`）在设计新 IP 或重构开源兼容 IP 时强制查表使用。机器可读依赖清单与参数矩阵定义见 `rtl/common/manifest.json`，可使用 `.agents/skills/ic-verilog-style/scripts/manifest_tool.py` 自动生成拓扑排序 `filelist.f` 与执行参数矩阵 Lint。

> **核心原则（DRY — 模块化复用，禁止重复造轮子）**：任何复杂 FPGA IP（包括 DMA / 互联 / 视频 ISP / 高速网络 / DSP / AI 与 LLM 加速器）均可拆解为有限个高频公共原子模块（`rtl/common/open_*.v`）加业务数据通路的组合。**凡是 `rtl/common/` 中已验证的基础原语，必须直接例化复用，严禁手写易错的异步 FIFO、多比特握手 CDC、乱序重排缓冲 ROB、存储转发帧 FIFO、AXI4 读/写事务引擎、AXI4 BRAM 控制器、AXI4-Lite 地址译码器、CORDIC、转置 FIR、4KB 突发拆分器、AXI-Stream M×N 开关或 TKEEP 字节压紧对齐器！**

---

## 一、FPGA / 加速器全部 IP 的 12 大标准分类法（C1~C12）

| 分类编号 | IP 大类 | 代表性商业/开源/自研 IP | 核心架构难点 | 必复用的基础原语 (`rtl/common/`) |
| :---: | :--- | :--- | :--- | :--- |
| **C1** | **存储、缓存与重排缓冲类 (Memory / ROB / CAM)** | `blk_mem_gen`, `fifo_generator`, `axis_data_fifo` (Packet), `axi_bram_ctrl`, Tag CAM, 乱序返回重排 ROB | BRAM/LUTRAM 推断、FWFT 前瞻标志、帧原子回滚、格雷码 CDC、乒乓双缓冲、关联查找、乱序重排 | `open_sdp_ram`, `open_tdp_ram`, `open_sync_fifo`, `open_async_fifo`, `open_axis_pkt_fifo`, `open_axi_bram_ctrl`, `open_pingpong_ctrl`, `open_reorder_buf`, `open_cam` |
| **C2** | **总线互联与 DMA 类 (Bus / DMA)** | `axi_interconnect`, `axi_crossbar`, `axis_switch`, `axi_dma`, `axi_datamover`, 多 ID 乱序主控 | Valid-Ready 防死锁、**4KB 边界快速拆分**、AW/W/B 写引擎与 AR/R 读引擎、AXI4-Lite 1:N 地址译码、TKEEP 压紧对齐、M×N 全交叉开关、Outstanding 记分牌、乱序读重排 | `open_axi_burst_gen`, `open_axi_wr_engine`, `open_axi_rd_engine`, `open_axil_demux`, `open_axis_keep_pack`, `open_axis_switch`, `open_credit_ctrl`, `open_reorder_buf`, `open_skid_buffer`, `open_rr_arbiter`, `open_axis_mux`, `open_axis_demux`, `open_axis_fork` |
| **C3** | **算术与 DSP 信号处理类 (Math & DSP)** | `mult_gen`, `div_gen`, `cordic`, `fir_compiler`, `xfft`, `dds_compiler`, `duc_ddc_compiler` | DSP48 MREG+PREG 级联转置 FIR、0-DSP 全象限 CORDIC、复数蝶形/正交旋转、II=1 流水线有符号除法、定点舍入饱和、平衡树前导零 | `open_fir_transposed`, `open_cordic`, `open_mac_pe`, `open_complex_rot`, `open_pipelined_div`, `open_fixed_round_sat`, `open_lzc`, `open_pipe_delay` |
| **C4** | **时钟、复位、CDC 与板级 I/O 类 (Clock / CDC / IO)** | `clk_wiz`, `proc_sys_reset`, `xpm_cdc_*`, `axi_gpio` | 亚稳态 MTBF、`ASYNC_REG`+`SHREG_EXTRACT="NO"`、无 BRAM 多比特闭环握手 CDC（含单侧复位重同步）、同步防抖边沿检测、小数时钟使能分频 | `open_cdc_sync`, `open_rst_sync`, `open_cdc_pulse`, `open_cdc_handshake`, `open_edge_debounce`, `open_async_fifo`, `open_rate_gen` |
| **C5** | **低速外设、中断与状态控制类 (Peripherals / IRQ / FSM)** | `axi_uartlite`, `axi_quad_spi`, `axi_iic`, `axi_timer`, `axi_intc`, CSR 寄存器组 | 相位累加波特率/采样使能（禁逻辑分频时钟）、电平/边沿中断控制器、AXI4-Lite 外设译码、程序化校验三段式 FSM、超时看门狗 | `open_irq_ctrl`, `open_axil_demux`, `open_axil_csr`, `open_rate_gen`, `open_timeout_guard`, `open_sync_fifo`, `open_cdc_sync` |
| **C6** | **高速接口与协议卸载类 (High-Speed / Net)** | `tri_mode_ethernet_mac`, `ten_gig_eth_mac`, 64b/66b PCS, 包分类/流表 | 非整数位宽 Gearbox（64↔66）、CAM 流表查找、TKEEP 压紧对齐、M×N 包原子交换、并行 CRC | `open_gearbox`, `open_cam`, `open_axis_keep_pack`, `open_axis_switch`, `open_axis_mux`, `open_axis_demux`, `open_crc`, `open_async_fifo` |
| **C7** | **视频、ISP 与媒体加速类 (Video & ISP)** | `axi_vdma`, MIPI CSI-2 RAW10/RAW12 解包, `v_csc`, `v_scaler`, 2D DCT/运动估计 | UG934 视频帧界、RAW10/12↔32/64 非整数 Gearbox、3×3 行缓存四边复制、2D 块转置、双线性除法缩放 | `open_line_buffer`, `open_gearbox`, `open_tile_transpose`, `open_addr_gen_nd`, `open_pingpong_ctrl`, `open_pwl_lut`, `open_pipelined_div` |
| **C8** | **总线桥接、位宽转换与保护类 (Bridges / Firewall)** | `axi_dwidth_converter`, `axis_dwidth_converter`, `axi_clock_converter`, `axi_firewall` | 整数/非整数位宽变换、跨时钟域请求/响应桥、从机超时防挂死保护 | `open_axis_dwidth_conv`, `open_axis_keep_pack`, `open_gearbox`, `open_cdc_handshake`, `open_timeout_guard`, `open_skid_buffer`, `open_axil_csr` |
| **C9** | **纠错、校验与高可靠类 (ECC / FEC / TMR)** | `ecc`, `rs_encoder/decoder`, `ldpc`, `video_frame_crc`, `tmr_voter` | Hamming SECDED 单纠双检、并行 CRC/LFSR、Safe One-Hot FSM | `open_ecc_secded`, `open_crc`, `open_tdp_ram` |
| **C10** | **验证、协议监控与性能统计类 (Checkers / PerfMon)** | `axi_protocol_checker`, `axis_protocol_checker`, `axi_perf_mon` | 在线协议断言（4 KiB 越界、`WLAST` 与 `AWLEN` 匹配、意外 B/R、`VALID` 稳定、倒计数超时）、拍/包统计 | `open_axi_checker`, `open_axis_checker`, `open_axil_csr`, `open_timeout_guard` |
| **C11** | **安全与加解密类 (Security / Crypto)** | AES / SHA / SM4 / ChaCha / TRNG / HDCP | 恒定时间防旁路时序攻击、S-Box 存储映射、CTR/GCM 流水化 | `open_sdp_ram`, `open_skid_buffer`, `open_pipe_delay`, `open_axil_csr` |
| **C12** | **GPU / AI / LLM 训练与推理全栈加速类 (GPU / LLM Training & Inference)** | **前向/反向 GEMM 脉动阵列、BF16↔FP32 混合精度训练闭环、W4/FP6/INT3 量化解包、前向/反向 RoPE 旋转、FlashAttention/Softmax、RMSNorm/动态量化缩放、反向转置 `Wᵀ`/`Xᵀ`、PagedAttention 块表 CAM、MoE Top-K 路由与专家分发、乱序 HBM 读重排、微批次梯度累积与 Ring AllReduce** | 混合精度 FMA + 随机舍入下转闭环、前向/反向共轭 RoPE、亚字节与非整数位宽解包、空间+时间归约、无气泡块转置、流式 Top-K + M×N 专家路由开关、HBM 多通道乱序 ROB | `open_bf16_fma`, `open_fp32_to_bf16`, `open_complex_rot`, `open_mac_pe`, `open_subbyte_unpack`, `open_gearbox`, `open_tile_transpose`, `open_reduce_tree`, `open_stream_accum`, `open_pipelined_div`, `open_pwl_lut`, `open_topk_select`, `open_axis_switch`, `open_axis_demux`, `open_prng_xoshiro`, `open_reorder_buf`, `open_cam`, `open_addr_gen_nd`, `open_pingpong_ctrl`, `open_axis_fork`, `open_pipe_delay` |

### LLM 训练与推理全流程的公共原语拆解对照表

| 阶段 | 具体算子 / 硬件子步骤 | 直接复用的公共基础原语组合 |
| :--- | :--- | :--- |
| **HBM/DDR 分块访存 & PagedAttention** | 3D 张量寻址、4KB 拆包、写事务调度、PagedAttention 虚拟块表映射、多通道乱序返回重排 | `open_addr_gen_nd` + `open_cam` → `open_axi_burst_gen` / `open_axi_wr_engine` + `open_credit_ctrl` + `open_reorder_buf` + `open_pingpong_ctrl` |
| **推理低比特 / 非整数位宽解包** | W4A16/INT4/INT2 组反量化，以及 FP6/INT6/INT3 紧凑权重比特流解包 | `open_subbyte_unpack`（2/4/8b 仿射反量化）+ `open_gearbox`（任意非整数位宽如 6↔32） |
| **混合精度训练闭环 (BF16↔FP32)** | 前向/反向 BF16×BF16+FP32 累加 → RNE 或无偏随机舍入回写 BF16 | `open_bf16_fma`（6 级高主频）→ `open_fp32_to_bf16` + `open_prng_xoshiro`（Stochastic Rounding） |
| **前向 RoPE 与反向 `dRoPE` 梯度** | 主流 Transformer 每层 Q/K 旋转位置编码（前向 $+\theta$、反向共轭 $-\theta$） | `open_pwl_lut`（`sin/cos`）+ `open_complex_rot`（`conj_i=0` 前向 / `conj_i=1` 反向梯度，4 颗 DSP48） |
| **训练反向转置 & Attention Kᵀ** | `dX = dY·Wᵀ`、`dW = Xᵀ·dY`、Attention `Kᵀ`、视频 2D DCT | `open_tile_transpose`（统一双体同步 RAM + 寄存输出，支持大块 BRAM 推断，II=1） |
| **长序列 Softmax / RMSNorm / 动态量化** | 任意长度序列求 Max/Sum + 非线性 `exp`/`rsqrt` + 精确除法缩放（`max_abs / 127`） | `open_reduce_tree` → `open_stream_accum` + `open_pwl_lut` + `open_pipelined_div` + `open_pipe_delay` |
| **MoE 专家路由与 Token 分发/回收** | 计算专家门控 Top-K → 按获胜专家分发 Token → 各专家算完包原子合路 | `open_topk_select` → `open_axis_switch` / `open_axis_demux`（专家分发）→ 专家核 → `open_axis_mux`（N:1 回收） |
| **残差连接 & Ring AllReduce** | 主干与残差并发防死锁分叉、多卡梯度流式归约 | `open_axis_fork` + `open_pipe_delay` + `open_axis_join2` + `open_bf16_fma` |

---

## 二、56 个公共基础原语完整目录（`rtl/common/`，六大架构域）

所有 56 个模块均统一 `SPDX-License-Identifier: MIT`、控制路径最小化复位（数据通路无冗余复位）、寄存前瞻关键标志，均登记在 `rtl/common/manifest.json` 中，并通过 Verilator + Icarus Verilog 参数矩阵 Lint 与 `fsm_lint_gen.py audit-rtl` 静态审计：

### 1. CDC、复位与板级 I/O 域（5 个）
| 模块文件名 | 功能说明 | 关键特性 / 性能 |
| :--- | :--- | :--- |
| `open_cdc_sync.v` | 多级单比特 CDC 同步器 | `ASYNC_REG` + `SHREG_EXTRACT="NO"` 加固，位宽自适应 `INIT_VAL` |
| `open_rst_sync.v` | 异步复位、同步释放复位桥 | `ASYNC_REG` + `SHREG_EXTRACT="NO"`，无撤除毛刺 |
| `open_cdc_pulse.v` | 跨任意时钟域 Toggle 脉冲同步器 | 复用 `open_cdc_sync`，安全跨快/慢时钟域 |
| `open_cdc_handshake.v` | 闭环四相 Req/Ack 多比特总线 CDC | 零 BRAM 开销，内置对称单侧复位冲刷/重同步协议（无旧数据重复交付、无死锁） |
| `open_edge_debounce.v` | 同步防抖与上升/下降沿检测器 | 复用 `open_cdc_sync`，可配 `DB_CYCLES`（0 为直通边沿检测） |

### 2. 存储、FIFO、关联缓存与重排缓冲（9 个）
| 模块文件名 | 功能说明 | 关键特性 / 性能 |
| :--- | :--- | :--- |
| `open_sdp_ram.v` | 双时钟简单双口同步 RAM | 参数化 `RAM_STYLE`，可选 `USE_OUT_REG` |
| `open_tdp_ram.v` | 真双口同步 RAM（按列字节写使能） | 参数化 `NUM_COL`/`COL_W`/`RAM_STYLE`/`OUT_REG` |
| `open_sync_fifo.v` | 单时钟同步 FIFO（Standard / FWFT） | 寄存前瞻 `full`/`empty` 标志、自适应 `AF_THRESH` |
| `open_async_fifo.v` | 格雷码跨时钟域异步 FIFO | 复用 `open_cdc_sync` + `open_sdp_ram` |
| `open_axis_pkt_fifo.v` | 存储转发 AXI-Stream 帧/包 FIFO | 复用 `open_sdp_ram`（BRAM），支持错包与满溢原子回滚或反压模式 |
| `open_line_buffer.v` | UG934 视频 3×3 滑窗行缓存 | 2 行 BRAM + 上/左边界复制 + 完整反压 |
| `open_pingpong_ctrl.v` | 双缓冲乒乓控制器 | 生产/消费独立速率、原子换体 |
| `open_reorder_buf.v` | 乱序返回重排缓冲（ROB） | 顺序分配 Tag、乱序写回完成数据、严格保序 II=1 排出 |
| `open_cam.v` | 参数化并行关联查找表（CAM） | 支持写入/单条失效/全清，并行输出命中标志、最低索引与位图 |

### 3. 流、总线与协议代数（18 个）
| 模块文件名 | 功能说明 | 关键特性 / 性能 |
| :--- | :--- | :--- |
| `open_skid_buffer.v` | 2-Entry 全向时序切分缓冲器 | 正向与反向均纯寄存输出，II=1 |
| `open_axis_join2.v` | 2 路 Blocking AXI-Stream 汇合 | 1 拍寄存输出，无组合环 |
| `open_axis_fork.v` | 1-to-N AXI-Stream 分叉/广播 | 按分支掩码跟踪，零重复拍、零死锁 |
| `open_axis_mux.v` | N-to-1 包原子 AXI-Stream 合路 | 复用 `open_rr_arbiter`，`TLAST` 包锁定 + 包间残留授权释放 |
| `open_axis_demux.v` | 1-to-N 包原子 AXI-Stream 单播路由 | 支持 `LOCK_PACKET` 与显式 `INVALID_POLICY`（0=丢弃 / 1=路由至0 / 2=反压） |
| `open_axis_switch.v` | 参数化 M×N 全交叉 AXI-Stream 交换开关 | 全侧带透传、包原子轮询仲裁、非法目的策略、可选 `open_skid_buffer` 输出切片 |
| `open_axis_keep_pack.v` | AXI-Stream `TKEEP` 压紧与字节对齐器 | 稀疏 `TKEEP` 压缩、非对齐 `start_offset_i` 移位、跨拍余字节拼接与末拍冲刷 |
| `open_axis_dwidth_conv.v` | 整数倍比 AXI-Stream 位宽转换 | 无复位宽数据通路、零多路复用移位降宽 + `clog2` 任意倍比升宽 |
| `open_gearbox.v` | 任意非整数位宽比特流 Gearbox | 寄存前瞻 `s_ready`/`m_valid` 切断反向链，支持 10/12↔32、6↔32、64↔66 |
| `open_axis_checker.v` | 在线 AXI-Stream 协议检查监控器 | 零比较器倒计数看门狗 + 无复位影子数据寄存 |
| `open_axi_checker.v` | 在线 AXI4 全通道协议检查监控器 | 4 KiB 越界、`WLAST` 与 `AWLEN` 匹配、意外 B/R、`VALID` 掉拍、可选超时看门狗 |
| `open_rr_arbiter.v` | 参数化 N 路掩码轮询仲裁器 | 支持 `PORTS >= 1`（含 `PORTS=1` 直通分支），O(N) 孤立最低位无组合环 |
| `open_axil_csr.v` | AXI4-Lite 从机寄存器桥 | 支持 `AW`/`W` 任意先后或同拍到达 |
| `open_axil_demux.v` | 1-to-N AXI4-Lite 外设地址译码互联 | 独立 R/W 状态机、支持 `AW`/`W` 任意顺序、未映射地址返回 `DECERR` 防挂死 |
| `open_axi_burst_gen.v` | AXI4 4KB 安全突发拆分 | 进位安全拍数计算（`0xFFFFFF` 不溢出）+ 字地址域 `lim_cfg` 并行解耦加法链 |
| `open_axi_wr_engine.v` | 可复用 AXI4 写事务引擎 | 组合 `open_axi_burst_gen` + `open_sync_fifo` + `open_credit_ctrl`，`AW`/`W`/`B` 解耦、精准 `WLAST` |
| `open_axi_rd_engine.v` | 可复用 AXI4 读事务引擎 | 组合 `open_axi_burst_gen` + `open_sync_fifo` + `open_credit_ctrl`，`AR`/`R` 解耦、精准末拍 `TLAST` |
| `open_axi_bram_ctrl.v` | AXI4-Full 真双口 BRAM 突发控制器 | 复用 `open_tdp_ram`，同时读写 II=1、支持 FIXED/INCR/WRAP、`WSTRB` 与保留突发 `SLVERR` |

### 4. 流水线、时序与系统控制（5 个）
| 模块文件名 | 功能说明 | 关键特性 / 性能 |
| :--- | :--- | :--- |
| `open_pipe_delay.v` | 可暂停（`ce_i`）流水线延迟对齐链 | `DELAY=0` 直通，`USE_RST=0` 推断 SRL，`USE_RST=1` 控制复位 |
| `open_credit_ctrl.v` | 信用流控与在途记分牌 | 同拍 `alloc/free`，寄存 `has_credit_o` 与 `all_returned_o` |
| `open_timeout_guard.v` | 可编程驻留定时器 & 防死锁看门狗 | 倒计数零比较器架构，纯寄存输出 |
| `open_rate_gen.v` | 相位累加小数/整数时钟使能发生器 | 输出单拍同步 `tick_o` 使能脉冲，彻底替代危险逻辑分频时钟 |
| `open_irq_ctrl.v` | 参数化 FPGA 中断控制器（`axi_intc` 核心） | 逐通道电平/上升沿配置、W1C 置位优先、屏蔽使能与最低索引优先级编码 |

### 5. 计算、DSP、AI / LLM 与视频加速（17 个）
| 模块文件名 | 功能说明 | 关键特性 / 性能 |
| :--- | :--- | :--- |
| `open_lzc.v` | 平衡二叉树前导零检测器 | 支持 4..128 位，严格 `O(log2 W)` 深度，零 `UNOPTFLAT` |
| `open_fixed_round_sat.v` | 定点舍入（Trunc/Half-Up/RNE）+ 饱和 | 有符号/无符号通用 |
| `open_pipelined_div.v` | 可暂停 II=1 全流水线有/无符号除法器 | 逐位 1 级减法链 + 除零保护，支持 C99 有符号截断除法 |
| `open_cordic.v` | 0-DSP II=1 全流水线 CORDIC 引擎 | 支持旋转（`sin/cos`）与向量（`atan2`/`hypot`）双模式，全 $[-\pi,+\pi]$ 象限预折叠 |
| `open_fir_transposed.v` | DSP48 级联友好 II=1 转置 FIR 滤波器 | 恒定 1-DSP 关键路径（`PCOUT->PCIN` 硬连线），双相 valid 门控无气泡零填充失真 |
| `open_addr_gen_nd.v` | 0-DSP 1D/2D/3D 跨步张量地址生成器 | 寄存前瞻边界标志（输出 0 LUT）+ 仅 1 个控制触发器复位 |
| `open_mac_pe.v` | DSP48 脉动/张量 MAC 处理单元 | OS/WS 双模式 + 无复位 MREG 数据通路 + 参数化 `USE_DSP` |
| `open_complex_rot.v` | 2 级流水 DSP48 复数乘法 / RoPE 旋转器 | 支持前向 $+\theta$ 与反向共轭 $-\theta$（4 颗 DSP48 + 半上舍入饱和） |
| `open_bf16_fma.v` | 6 级高主频 BF16×BF16+FP32 FMA 核 | 统一 6 位有效移位链 + 无复位数据通路 + `open_lzc` + RNE |
| `open_fp32_to_bf16.v` | 单拍 FP32 → BF16 下转换器 | 统一 31 位加法同时支持精确 RNE 与无偏随机舍入（SR）+ NaN/Inf |
| `open_subbyte_unpack.v` | 亚字节权重/KV-Cache 解包反量化器 | 移位解包 + `(q - zp) * scale` + 无复位数据通路 |
| `open_tile_transpose.v` | 双缓冲 N×N 矩阵块转置器 | 统一双体同步 RAM（支持 BRAM/LUTRAM）+ 寄存输出 |
| `open_reduce_tree.v` | 空间流水线二元归约树 | `SUM` / `MAX+ARGMAX` / `MIN+ARGMIN`，`log2(N)` 拍 II=1 |
| `open_stream_accum.v` | 时间流式任意长度序列归约器 | 配合 `open_reduce_tree` 处理超长序列，无复位累加通路 |
| `open_pwl_lut.v` | 3 拍流水线分段线性特殊函数引擎 | CSR 可编程斜率/截距表 + DSP MREG/PREG + 饱和 |
| `open_topk_select.v` | II=1 流式并行 Top-K 选择器 | 1 拍并行比较插入，无复位索引通路降 65% 复位扇出 |
| `open_prng_xoshiro.v` | Xoshiro128+ 并行伪随机数生成器 | 0 DSP、全零种子保护，每拍 32-bit 均匀随机数 |

### 6. 完整性、纠错与可靠编码（2 个）
| 模块文件名 | 功能说明 | 关键特性 / 性能 |
| :--- | :--- | :--- |
| `open_crc.v` | 参数化并行反射型 CRC 生成/校验器 | 默认 IEEE 802.3 CRC-32 |
| `open_ecc_secded.v` | 扩展 Hamming (39, 32) SECDED 编解码器 | 100% 单比特纠错 + 100% 双比特检错 |

---

## 三、公开开源纯 Verilog-2001 标杆仓库参考表

* **总线、握手、Skid Buffer、仲裁与 4KB DMA 拆包（C2 / C6 / C8）**：`alexforencich/verilog-axis`、`alexforencich/verilog-axi`、`ZipCPU/wb2axip`。
* **CDC 与异步 FIFO（C1 / C4）**：`dpretet/async_fifo`、Cliff Cummings CDC/FIFO 方法论。
* **DSP、滤波、CORDIC 与 FFT（C3）**：`ZipCPU/dspfilters`、`ZipCPU/cordic`、`ZipCPU/dblclockfft`。
* **外设与扁平控制 FSM（C5）**：`ultraembedded`（`core_uart`、`core_spi`、`core_axi`）。
* **网络、CRC、加解密与形式验证（C6 / C9 / C10 / C11）**：`alexforencich/verilog-ethernet`、`secworks/aes`、`secworks/sha256`、`YosysHQ/sby`。
* **GPU / AI / 张量加速器公开架构范式（C12）**：NVIDIA `nvdla/hw`、UC Berkeley `ucb-bar/gemmini`、`adam-maj/tiny-gpu`、`vortexgpgpu/vortex`、Blackman & Vigna `xoshiro128+`。
