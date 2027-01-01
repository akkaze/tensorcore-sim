# 总览

`tensorcore-sim` 是一个矩阵乘法加速器模拟器，覆盖三族实现：SCALE-Sim 风格的
**脉动阵列**（`ws`/`os`/`is` 等 dataflow 是它的子变体）、MXCore 风格的
**微缩放（MX）tensor core**，以及无波前注水/排空的**广播式外积阵列**（见
[三种架构总览](implementations.md)）。脉动阵列的时序按 SCALE-Sim 的方式由
**demand 矩阵**驱动（每行一拍），片外内存由 **Ramulator 2.1** 做周期精确建模：
算子未命中片上缓存时，模拟器按拍推进内存系统，并在数据返回后继续计算。
**一次仿真调用即可得到完整性能。**

```d2
direction: down

host: 主机 / 框架 {
  style.fill: transparent
  style.stroke: "#2dd4bf"

  wl: 工作负载：GEMM / Conv2D → im2col
}

acc: tensorcore-sim {
  style.fill: transparent
  style.stroke: "#fbbf24"
  direction: right

  tiler: family 调度：切 tile、发 demand
  array: systolic / MX / outer {
    shape: hexagon
    style.fill: transparent
    style.stroke: "#2dd4bf"
  }
  sram: 片上缓冲 (LRU) {
    shape: cylinder
    style.fill: transparent
    style.stroke: "#94a3b8"
  }

  tiler -> array: 每拍 demand
  tiler -> sram: 命中 / 缺失
}

dram: Ramulator 2.1 {
  style.fill: transparent
  style.stroke: "#f472b6"
  direction: right

  fe: External 前端
  ctrl: GenericDDR 控制器
  dev: DDR4 / DDR5 / HBM
  fe -> ctrl -> dev
}

host.wl -> acc.tiler: 形状参数
acc.sram -> dram.fe: 未命中请求
dram.dev -> acc.sram: 完成回填
acc.array -> host: 统计结果
```

## 上图怎么读

一次仿真调用只经过三层，向下的箭头是请求的去向，右下角那条「统计结果」是结果的出口：

- **主机 / 框架**：给出形状——`M/N/K` 的 GEMM，或 Conv2D 经 im2col 转成的等效 GEMM；阵列尺寸、
  SRAM 容量、数据通路、带宽这些模板参数也在这一层定下。
- **family 调度**（图里的 `tiler`）：**family 就是「阵列结构」这一层的选择**。本仓库有三族——
  `systolic`（脉动阵列）、`mxcore`（MX 微缩放核）、`outer`（广播式外积），图里那个六边形即三选一；
  选定族之后，族内部的调度差异才叫 **variant**（脉动阵列的 `ws` / `os` / `is` / `ws-os` / `as-os` 都是
  variant，不是并列的第四、第五种架构）。调度器把 GEMM 沿 K 切 tile、沿 M/N 分 fold，再**逐拍**向
  阵列发 demand，所以它画在阵列外面——三族共用这一层。
- **片上缓冲（LRU）**：demand 先查 SRAM，命中只花片上拍数；缺失才把请求发出去，命中 / 缺失都记进统计。
- **Ramulator 2.1**：缺失请求从 External 前端进 GenericDDR 控制器，再按 DDR4 / DDR5 / HBM 的时序决定
  第几拍返回；数据回填 SRAM 之后计算继续推进。
- **Stats**：仿真结束一次性给出拍数、命中率、DRAM 流量、利用率与吞吐。「一次调用出结果」就是这么来的——
  内存时序不是事后估算，而是在仿真循环里按拍推进。

上图那个六边形展开，就是三族并列的样子——三条带各是一族，同一列的三张卡问的是同一件事：

<figure class="fig">
  <img class="fig-light" src="assets/family-bands.svg" alt="三条族带并列：脉动（H×W 阵列逐拍吃 demand、K 切成几段轮流算且每段都要重填阵列、复用定生死）、MX（V×N_PE 点积阵列、点积深度进流水、每 tile 重读 B）、外积（R×C 阵列每拍一次秩 1 更新、K 整段发出去、缓冲按容量切面板）">
  <img class="fig-dark" src="assets/family-bands-dark.svg" alt="三条族带并列：脉动（H×W 阵列逐拍吃 demand、K 切成几段轮流算且每段都要重填阵列、复用定生死）、MX（V×N_PE 点积阵列、点积深度进流水、每 tile 重读 B）、外积（R×C 阵列每拍一次秩 1 更新、K 整段发出去、缓冲按容量切面板）">
</figure>

- 第一列是**阵列与一拍**：脉动用 $H\times W$ 阵列逐拍吃 demand，MX 是 $V\times N_{\text{PE}}$ 点积阵列，
  外积 $R\times C$ 每拍只做一次秩 1 更新。这一列决定「一拍退休多少」，也就是计算周期的下限。
- 第二列是**归约维落在哪**：脉动把 $K$ 切成几段轮流算，每换一段阵列都得先填满、算完再
  排空；MX 把点积深度放进流水，付的是灌满流水的那几拍；外积把整个 $K$ 一次发出去、
  只留一个固定延迟。
- 第三列是**瓶颈在哪**：三族在等面积下算力相差不到 5%，差距全在复用与 stall——脉动的
  权重被淘汰、MX 每个 tile 重读 $B$、外积的复用则全由缓冲容量买：装得下面板就只读唯一
  数据，装不下才每 tile 重读 $A$ 与 $B$。

族的定义、参数归属（哪些旋钮只属于哪一族）与三族差异见[三种架构总览](implementations.md)。

## 阅读路径

- **使用**：先跑起来——命令与旋钮见[命令行](cli.md)，程序接口见 [Rust API](api.md)。
- **模型**：三种架构并列介绍——[脉动阵列](systolic.md)、[MX tensor core](mxcore.md)、
  [广播外积](outer.md)，跨族对比与公共记号见[三种架构总览](implementations.md)与
  [横向对比](implementations-cross.md)；脉动的数据流分三页讲：[fold](dataflows.md)、
  [skew](dataflows-skew.md)、[demand](dataflows-demand.md)，位宽与精度契约见
  [数据通路与混合精度](datapath.md)。
- **带宽**：片上 bank / 集群 / 布局见[片上并行](onchip-parallelism.md)，
  片外通道 / 交错粒度见[元素到通道](memory-parallelism.md)。这一章以
  **脉动阵列为参照实现**——`--dataflow` / `--clusters` / `--split` 只属于它，
  MX 与广播外积的对应关系写在各页页首的「适用范围」里。
- **曲线**：实测性能图见[结果](results.md)，源码结构与周期记账见[设计](design.md)。

## 关键特性

- **一次调用出结果**：直接在仿真循环里驱动内存系统，无外部步骤。
- **三种实现 family**：脉动阵列、MX 微缩放核与广播式外积；后者可参数化
  `rows × cols` 和固定结果延迟，并报告广播扇出。
- **七种脉动数据流**：`ws`、`os`、`is`，以及 `ws-os`、`as-os`（LLM decode）、
  `rs`（行驻留）、`ws-is`（双驻留）。
- **混合精度数据通路**：激活 / 权重 / 累加器三者位宽独立，支持
  `fp16xint4`（fp16 激活 × int4 权重 → f32 累加器）等量化路径，时序模型按位
  计算 cache line 占用。
- **模板化架构**：每种架构是一组可覆盖的参数（阵列尺寸、SRAM、数据通路、带宽）。
- **拓扑文件**：`topology --file layers.csv` 一次仿真多层工作负载。

## 快速开始

```bash
cargo build --release

# 一次仿真，立即得到性能
./target/release/tensorcore gemm --preset llm-decode --m 1 --n 1024 --k 1024

# 查看所有架构模板
./target/release/tensorcore presets
```

## 输出示例

```
GEMM 256x256x256  systolic ws (Tin 16, Tout 16)
  folds              : 256
  MACs               : 16777216
  compute cycles     : 77311
  stall cycles       : 317749
  layout             : ifmap contiguous / filter contiguous / ofmap contiguous
  total cycles       : 395060
  total time         : 329.085 us
  SRAM reads         : ifmap 1048576 / filter 65536 / ofmap writes 1048576
  SRAM hit / miss    : 2088960 / 73728
  DRAM read          : 4456448 B (69632 reqs)
  DRAM write         : 262144 B (4096 reqs)
  DRAM channels      : 1 (interleave binding, interleave bits 0)
  channel read spread: 4456448 .. 4456448 B over 1 channels
  mapping efficiency : 100.0%
  compute utilization: 80.8%
  overall utilization: 16.6%
  bandwidth util.    : 18.7%
  throughput         : 102.0 GOPS
```

## DRAM 配置（`configs/ddr4_2400.yaml`）

```d2
dram: configs/ddr4_2400.yaml {
  shape: sql_table
  frontend: string {constraint: External}
  clock_ratio: int
  dram: string {constraint: DDR4_8Gb_x8}
  timing: string {constraint: DDR4_2400R}
  channels: int
  tck_ns: float
}
```
