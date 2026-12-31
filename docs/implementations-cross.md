# 三族横向对比：同一道 GEMM

> 固定等面积条件，把三族放在同一道 GEMM 上看周期构成与吞吐。启动代价见
> [启动代价](implementations-startup.md)，形状适配见[换形状](implementations-shapes.md)，
> 场景选择见[场景与约束](implementations-scenarios.md)；三族各自的模型见
> [脉动阵列](systolic.md)、[MX tensor core](mxcore.md)、[广播外积](outer.md)。
## 同一 GEMM 上的横向对比

先固定可比条件：三族都取 **256 MAC/cycle** 的等面积配置，同一块 512 KiB 片上缓冲、
128 B/cycle、单通道 DDR4-2400。

- 脉动 $16\times16$，fp16；
- 外积 $16\times16$，fp16，同拍结果（`pipe=0`）；
- MX $32\times8$，fp8——它没有 fp16 模式，8 个并行点积单元只是把输出 tile 调窄，
  好让每拍 MAC 数与另两族对齐。

$1024\times1024\times1024$ 上的周期构成：

<figure class="fig">
  <img class="fig-light" src="../assets/arch-cycles.svg" alt="1024 立方 GEMM 上三族的 compute 与 stall：算力段几乎等长，外积被面板兜住、stall 为零，另两族的差距在等 DRAM 的 stall">
  <img class="fig-dark" src="../assets/arch-cycles-dark.svg" alt="1024 立方 GEMM 上三族的 compute 与 stall：算力段几乎等长，外积被面板兜住、stall 为零，另两族的差距在等 DRAM 的 stall">
</figure>

- **蓝色段几乎等长**：三族算出的 compute 周期相差不到 5%，说明「每拍 256 个 MAC」
  这一层是等价的，差距不来自算力。
- **外积这一段是零**：512 KiB 下它把 7 个行块的面板（ping-pong 各留两份）钉在片上，
  $B$ 只重读 10 次、共 22 MB，单通道喂得动，stall 归零——缓存够了，外积没有注水排空，
  就能跑满 100%。
- **另两族的橙色段是结构性的**：MX 每个 tile 重读 $B$，stall 是 compute 的 3 倍；脉动
  `ws` 的权重 tile 在 $M$ 循环里被 LRU 反复淘汰，2 倍；`ws-is` 两个算子都驻留，只读
  唯一数据（4 MB），压到 11%。
- **外积的零 stall 是买来的**：把 `--sram-kb` 降到 128 KiB 以下，面板装不下，同一条 GEMM
  退回每 tile 重读（256 MB），stall 反超 compute 4.4 倍、吞吐掉到 113 GOPS。它的复用不
  由阵列结构白送，全靠容量换。

同一组配置换三个形状，按同形状下脉动最优变体的吞吐归一化：

<figure class="fig">
  <img class="fig-light" src="../assets/arch-throughput.svg" alt="三种形状下三族的相对吞吐：方阵上外积与脉动 ws-is 打平并略高，decode 三族都远离峰值">
  <img class="fig-dark" src="../assets/arch-throughput-dark.svg" alt="三种形状下三族的相对吞吐：方阵上外积与脉动 ws-is 打平并略高，decode 三族都远离峰值">
</figure>

- **方阵上外积与脉动最优打平**：$1024^3$ 时外积 615 GOPS（stall 0）、脉动 `ws-is`
  529、`os` 215、`ws` 187，MX 149。外积赢在没有注水排空、而且面板把流量压到 22 MB；
  `ws-is` 赢在只读唯一数据（4 MB）。流量差 5 倍，但单通道都还喂得动，于是排序由算力
  利用率决定——这正是「缓冲够大时，外积的复用并不比驻留差」的那一面。
- **decode 形状三族一起掉下来**：$1\times2048\times2048$ 下外积 14.0 GOPS、`os` 12.2、
  MX 2.3。外积的 compute 利用率只有 6.25%（$M=1$ 只用到 16 行的 1 行）、`os` 是 2%：
  GEMV 没有足够的输出行去摊薄权重读取，阵列再宽也填不满。
- **加宽是 MX 的解法，不是复用的解法**：把 MX 拉到 $32\times32$（1024 MAC/cycle）并换
  fp4（字节再减半），吞吐升到 918 GOPS 与 14.5 GOPS，压过等面积的两族（615 / 14.0），
  但整体利用率仍只有 19% 与 0.3%——它是用 4～8 倍的阵列面积换回了吞吐。
