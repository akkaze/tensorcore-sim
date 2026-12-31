# 启动代价：小 K 与多段 GEMM

> 固定 256 MAC/cycle、只扫 $K$ 时三族的启动开销，以及「换 tile 的那几拍」长什么样。
> 稳态对比见[横向对比](implementations-cross.md)，形状适配见[换形状](implementations-shapes.md)。

方阵看的是稳态，逐层连发的 prefill、卷积或 decode 看的是启动。固定 $M=N=256$、
只扫 $K$，纵轴换成「实际 compute 周期 / 理想周期」，$1.0$ 即零开销：

<figure class="fig">
  <img class="fig-light" src="../assets/arch-smallk.svg" alt="小 K 下三族的启动开销：外积贴住理想下界，脉动的波前开销是常数项，MX 居中">
  <img class="fig-dark" src="../assets/arch-smallk-dark.svg" alt="小 K 下三族的启动开销：外积贴住理想下界，脉动的波前开销是常数项，MX 居中">
</figure>

- **外积贴着下界**：它没有填充与排空，$K$ 从 1 到 256 都正好
  $\lceil M/R\rceil\lceil N/C\rceil K$ 拍，compute 利用率恒为 100%。
- **脉动的开销是常数项**：$K \le H$ 时 fold 数由 $M$ 决定、不随 $K$ 变，但每个 fold
  仍要付 $2H+W-2$ 拍的波前，于是 $K=1$ 时是理想值的 19 倍；$K$ 涨到 64 以上才摊薄到
  1.2 倍。
- **MX 居中**：每个 tile 付一次流水填充 $R_{\text{pipe}}+O_{\text{tile}}$，$K=1$ 时
  3 倍，$K \ge 64$ 基本抹平。
- **买的是启动延迟，不是结果延迟**：累加链在两类阵列里都是 $K$ 次串行加法；外积省的是
  每次换 tile / 换层时重新注水排空的钱，层数越多、$K$ 越小，这笔钱累计得越多。反过来，
  单次大 GEMM 里它不值钱——$1024^3$ 上波前只占 77 k 拍里的 12 k。

把「换 tile 的那几拍」摊到周期轴上看，三族的差别就是实心段的占比：

<figure class="fig">
  <img class="fig-light" src="../assets/startup-pipeline.svg" alt="三族换 tile 时的流水线占用：外积四个 tile 背靠背全是有效工作；MX 每个 tile 前有填充、后有固定开销；脉动每个 fold 前注水、后排空，同样长度里有效段最短">
  <img class="fig-dark" src="../assets/startup-pipeline-dark.svg" alt="三族换 tile 时的流水线占用：外积四个 tile 背靠背全是有效工作；MX 每个 tile 前有填充、后有固定开销；脉动每个 fold 前注水、后排空，同样长度里有效段最短">
</figure>

- 三行共用一套拍刻度，格子宽度只表示比例，不绑某个 preset 的实际拍数；
- `outer` 的四个 tile 背靠背，整段时间都是有效工作，这就是它贴着下界的原因；
- `mxcore` 每个 tile 前有一段 `R_pipe` 级填充、后有一段固定开销，两段都不出结果；
- `ws` 每个 fold 前要注水、后要排空，合计 $2H+W-2$ 拍，同样长度里有效段最短；
- 空泡按「换 tile 的次数」线性累加，所以层数多、$K$ 小的负载才把这项放大。
