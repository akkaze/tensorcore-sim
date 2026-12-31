# 三族横向对比与场景

> 本页把三族放在同一道 GEMM 上比：周期构成、启动代价、形状适配，以及五个应用场景
> 各自该选哪一个 preset。三族共同的数学对象、共性与差异见[三种架构总览](implementations.md)，
> 每族的模型见[脉动阵列](systolic.md)、[MX tensor core](mxcore.md)、[广播外积](outer.md)。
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

### 小 K 与多段 GEMM：启动代价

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

### 换形状：每族怎么把 GEMM 装进阵列

三族的阵列面积相同，但把 $M$、$N$、$K$ 折进硬件的方式不同，能调的旋钮也不同：

| | 切 $M$ | 切 $N$ | 切 $K$ | 手里能调的 | 取整浪费落在 |
|---|---|---|---|---|---|
| 脉动 | $\lceil M/H\rceil$ 个行 fold | $\lceil N/W\rceil$ 个列 fold | 按缓冲容量切成几个 fold | $H$、$W$ 与 dataflow | 两条边的余数，加每个 fold 的注水排空 |
| MX | $\lceil M/R_{\text{reuse}}\rceil$ 个行 tile | $\lceil N/N_{\text{PE}}\rceil$ 个列 tile | 折成 beat，凑 $V$ 的倍数 | $N_{\text{PE}}$、$R_{\text{reuse}}$（$V$ 由格式定） | $M$ 不足 reuse、$N$ 不足 $N_{\text{PE}}$、$K$ 的尾部，加每 tile 填充 |
| 外积 | $\lceil M/R\rceil$ 个行 tile | $\lceil N/C\rceil$ 个列 tile | 不切，逐拍展开 | $R$、$C$（不必是方阵） | 只有 $M$、$N$ 的余数 |

取整的级数就是形状敏感度：外积只有 $M$、$N$ 两级，$K$ 完全免疫；MX 多一级 $K\to V$；
脉动两条边都要凑 tile，另外每切一段 $K$ 还要再付一次波前。同一族内部换 tile 形状的
取舍（等面积下 $H$ 与 $W$ 怎么分）见[脉动阵列](systolic.md)的阵列形状一节。这里固定
256 MAC 扫七种形状、每族在每个形状上把自己这组旋钮调到最好，纵轴只看阵列被喂满的程度：

<figure class="fig">
  <img class="fig-light" src="../assets/shape-flex.svg" alt="七种 GEMM 形状下三族的 compute utilization（每族取该形状下最好的一组几何）：方阵 89.5/99.2/100，M 小 N 大 94.4/99.2/100，M 大 N 小 94.4/99.2/100，32×32×4096 99.3/99.8/100，512×512×16 89.4/88.9/100，256×8×1024 96.4/99.8/100，1×1024×1024 44.4/88.9/50.0（脉动/MX/外积）">
  <img class="fig-dark" src="../assets/shape-flex-dark.svg" alt="七种 GEMM 形状下三族的 compute utilization（每族取该形状下最好的一组几何）：方阵 89.5/99.2/100，M 小 N 大 94.4/99.2/100，M 大 N 小 94.4/99.2/100，32×32×4096 99.3/99.8/100，512×512×16 89.4/88.9/100，256×8×1024 96.4/99.8/100，1×1024×1024 44.4/88.9/50.0（脉动/MX/外积）">
</figure>

- **常规形状三族都能吃掉**：方阵与两个矩形上外积 100%，MX 99.2%，脉动 89.5%～94.4%。
  差距来自取整级数，不是算力——外积只有两级余数，MX 多一级 $K\to V$，脉动还多一项波前。
- **浅 $K$ 是 MX 唯一垫底的常规形状**：一个 beat 要 $V=32$ 个元素，$K=16$ 的 tile 只装满
  半拍，而每 tile 的 4 拍填充又摊不薄，88.9% 落后于外积的 100%，也低于脉动的 89.4%。
- **窄 $N$ 看重的是「旋钮能调到形状上」**：$N=8$ 时 MX 的 $N_{\text{PE}}$ 正好是 8、外积把 $C$
  改到 4、脉动换 $32\times8$，三族都在 96%～100%；若锁死 $16\times16$，脉动只剩 40%～49%，
  外积也只有 50%。旋钮多不等于灵活，能调到形状的整除点上才算。
- **单行 $M=1$ 是分水岭**：脉动靠斜向注水，$H$ 至少要 2 行，上限就是 50%（实测 44.4%）；
  外积同理卡在 $1/R$（2×128 时 50%）；MX 的 $M$ 粒度能细到 1，88.9% 只输在流水填充。
- **但 MX 的细粒度是拿复用换的**：方阵上把 $R_{\text{reuse}}$ 从 64 调到 1，$U_{\text{compute}}$
  从 99.2% 掉到 66.7%，整体利用率从 23.8% 掉到 3.3%，吞吐 146.5 → 20.3 GOPS：$M$ 方向的
  细粒度是用 $A$ 行复用换来的。形状调到满不等于跑得更快——这一列只管填充与取整，内存侧
  的账在上一节。
- **脉动最贵的一档不是几何而是 dataflow**：同一个 $16\times16$ 阵列跑 $32\times32\times4096$，
  `ws` 34.4%、`os` 99.3%；$M=1$ 时把几何让到 $2\times128$，`ws` 0.4%、`os` 44.4%。
  换骨架比换形状更救急，这也是 decode 形状在 preset 里都落在 `os` 上的原因。

所以选型的判据不是「哪族更快」，而是五个问题：这个形状有多少可复用的数据、缓冲
装不装得下、面积预算允许把阵列铺多宽、单位时间里要切换多少次 GEMM、以及三条边的
余数能不能被 tile 边整除。

## 应用场景：五个问题落到 preset 上

把这五个问题对常见负载问一遍，起点就是下面这张表。第三列都能直接跑（`tensorcore presets`
里列得出），第四列的理由来自本页上面的实测。

| 负载 | 形状特征 | 起点 | 依据 |
|------|----------|------|------|
| prefill / 训练前向 | $M$ 大、$K$ 大，同一块权重被很多行复用 | `llm-prefill`（`ws` $32\times32$） | 权重在 $m$ 循环里驻留；缓冲装得下两个算子时 `ws-is` 把 stall 压到 compute 的 11% |
| 单 token decode | $M=1$、$N$ 与 $K$ 大 | `llm-decode`（`as-os` $32\times16$） | 没有行可以摊薄权重，只能靠激活与部分和驻留；阵列再宽也填不满 |
| 多 token / MTP decode | $M$ 小但大于 1 | `llm-mtp-decode`（`as-os` $32\times32$，4 token） | 用几个 token 换回一点行复用，同一步里摊薄权重读取 |
| 卷积 / 小 $K$ 多层连发 | $K$ 小、层多、换 tile 频繁 | `outer-32x32` | 没有填充与排空，$K$ 从 1 起 compute 利用率就是 100% |
| 低精度批量推理 | 精度可压，字节是瓶颈 | `mxcore-32x32`、`mxcore-8x128` + `--mx-format fp4` | 元素字节减半再减半，互连与 DRAM 一起省；吞吐靠加宽与 fp4 换回来 |
| 权重常驻的长序列 | 权重装得进片上缓冲 | `dual-stationary`（`ws-is` $16\times16$） | 激活与 filter 都驻留，流量只随唯一数据增长 |
| 行复用的卷积 | filter 在行内被反复用 | `eyeriss-rs`（`rs` $12\times14$） | Eyeriss 式行驻留：filter 驻留、行内复用，池化前不落下 DRAM |

三族在真实硬件里的位置也大致是这样：

- **脉动**：公开资料里的 TPU MXU、昇腾与寒武纪的矩阵单元都是这一类——大 tile、单位面积
  峰值算力最高。它吃的是「同一块权重被很多行复用」的负载，prefill 的 $M$ 就是 token 数。
  反过来，一次只生成一个 token 时没有行可复用：$1\times2048\times2048$ 上最快的 `os`
  骨架也只有 12.2 GOPS，峰值的 2%。
- **MX**：对应 OCP MX 那一路——每 32 个元素共享一个 `E8M0` 指数、元素取 fp8 / fp6 / fp4，
  Blackwell 一代的 FP4 / FP6 与各家 NPU 的低精度路径都属这类。它换的不是「更快的 GEMM」
  而是字节：等面积下它没有 fp16 模式，$32\times8$ fp8 在方阵上 149 GOPS，不到脉动三分
  之一；要追回吞吐得靠加宽到 $32\times32$ 再叠 fp4（918 GOPS），那是拿 4～8 倍面积换的。
- **外积**：GPU tensor core 每拍做的也是一次小规模秩 1 更新。这一族的强项不在峰值，而在
  没有填充排空——$K$ 从 1 到 256 compute 利用率恒为 100%，逐层连发的卷积与 decode 里
  「换 tile 的钱」是零。代价是复用全由缓冲容量买：512 KiB 时 $1024^3$ 只读 22 MB、stall
  归零、615 GOPS；`--sram-kb` 降到 128 KiB 以下就退回每 tile 重读 A、B（256 MB），
  stall 反超 compute 4.4 倍、只剩 113 GOPS。它的上线条件因此很直白——带宽要么够宽，
  要么缓冲够大。

```bash
tensorcore gemm --preset llm-prefill   --m 256 --n 256 --k 256
tensorcore gemm --preset llm-decode    --m 1   --n 512 --k 512
tensorcore gemm --preset mxcore-32x32  --m 256 --n 256 --k 256 --mx-format fp4
tensorcore gemm --preset outer-32x32   --m 256 --n 256 --k 16
```

这四行只是起点，不是结论：场景决定你该先看哪一列——prefill 看 `compute utilization`，
decode 看 `stall cycles` 与 `channel read spread`，MX 看字节与利用率，外积看换 tile 的
密度。三族的周期公式不能互套（上一节已经把条件固定成等面积），形状一换就要重跑。

## 通用约束

脉动的约束在[数据流与架构模板](dataflows.md)，MX 的约束（vector-size 与 block
的整除关系等）在 [MX tensor core](mxcore.md) 页末；外积只要求两个维度非零。

