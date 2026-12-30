# 片上并行：旋钮、布局与集群

> 本页只讲**片上**：SRAM bank、集群切分与片上布局；片外的通道与交错见
> [多通道并行与张量布局](memory-parallelism.md)。

> **适用范围**：这一页以**脉动实现**为参照。bank 打分在这一族里按一拍的行访问集实例化；
> 广播外积用的是同一套打分，但对象换成两块缓冲各自的一个广播向量（见
> [广播外积](outer.md)）；MX 走 TCDM 的流带宽，没有这一层。`--clusters` / `--split` /
> `--reduction` 只在 `--impl systolic` 下存在，MX 与广播外积按单核建模。布局的三个算子
> 沿用脉动的 ifmap / filter / ofmap，换成 MX 就是 A / B / C，换成广播外积就是 a / b / C——
> 行、列、归约维的对应关系不变。模型落在哪些文件见[源码导览](code-map.md)。

[多通道与张量布局](memory-parallelism.md) 讨论的是片外：控制器数量、交错粒度、张量在 DRAM
里的落位。这一页把同样的思路推到片上——**SRAM 也是逻辑多通道（$N_b$ 个 bank），计算也可以
多集群并行，张量布局是脉动实现的一部分**——这三个旋钮各有各的代价：bank 越多聚合带宽越高，
但每拍都要为冲突付周期；布局决定同一拍读到哪些 bank 字，代价是入口一次重排；集群越多算力越高，
代价可能是权重或激活的复制流量。前面是旋钮与接口，带宽账、Roofline 与实测放在页尾。

> 本页讲片上旋钮、张量布局与 $\tau$、集群切分。bank 与相位见
> [片上 SRAM](onchip-banks.md)，通道化格式见[通道化张量格式](onchip-layout-formats.md)，
> Roofline 与实测见[片上 Roofline](onchip-roofline.md)，算子图见[算子图与局限](onchip-epilogue.md)。

## 1 怎么用：片上旋钮

这些维度都已经进了模型，但**默认全关**，所以已发布的数据仍可原样复现：

| 旋钮 | 默认 | 打开后模型会多算什么 |
|------|------|----------------------|
| `--sram-banks` | `0` | 逻辑通道数 $N_b$。`0` 时 SRAM 只回答命中与否、命中不占周期；非 0 后每拍对同一行的访问地址打分，把最忙 bank 的 `ceil(load / P_p)` 折算成额外周期，并统计冲突拍数与峰值负载 |
| `--sram-bank-width` | `16` | 通道宽 $W_b$（字节）：bank 的译码粒度，也是 $\tau$ 的派生基准（$\tau b=W_b$） |
| `--sram-ports` | `1` | 每 bank 每拍服务的字数 $P_p$：把「每通道每周期 1 次」放大成 $P_p$ 次，只对同一个 bank 内的并行有效 |
| `--sram-phase` | `0` | 三个操作数基址之间相隔多少 bank 字：`0` 时 ifmap / filter / ofmap 从同一个 bank 字开始，非 0 时第 $k$ 个操作数整体后移 $k$ 个字，只改 bank 打分地址（4.4 节） |
| `--layout` | `contiguous` | 地址生成器：`channel[:tau]` / `token[:tau]` / `skewed[:tau]` 分别选择通道向量、token 向量和错相波前的实现，非 `contiguous` 另计一次转换搬运 |
| `--clusters` | `1` | 集群数 $P$：按切分轴把 GEMM 切成 $P$ 个子 GEMM，各自把读请求注入 DRAM |
| `--split` | `n` | 切分轴 $M$ / $N$ / $K$：决定子 GEMM 形状与复制因子，K 切还要写 partial 再读回归约 |

<figure class="fig">
  <img class="fig-light" src="../assets/chip-floorplan.svg" alt="芯片版图：四个集群各带阵列与 SRAM bank 条，共享片上互连与 DDR 控制器，跨出焊盘才是 DRAM 通道">
  <img class="fig-dark" src="../assets/chip-floorplan-dark.svg" alt="芯片版图：四个集群各带阵列与 SRAM bank 条，共享片上互连与 DDR 控制器，跨出焊盘才是 DRAM 通道">
</figure>

上面这些旋钮各管一层，改一个只动一条链路。默认 `--sram-banks 0` 时 SRAM 只回答命中与否，命中不占周期；
打开 bank 后，每拍还要对同一行的访问地址打分，把最忙 bank 的
`ceil(load / P_p)` 折算成额外周期，并统计冲突拍数与峰值负载。下面第 4 节的
$B_{sram}$、$\gamma$ 因此可以直接扫参数验证。

一条可以直接复制的命令（16 通道、8 bank×16 B、`skewed` 布局、4 集群按 N 切）：

```bash
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
  --dram-channels 16 --sram-banks 8 --sram-bank-width 16 --layout skewed \
  --clusters 4 --split n
```

打开后，bank 打分落在报告的 `SRAM bank cycles` 一行（conflicted cycles / peak k/bank，
即上面的 `sram_bank_conflict_cycles`），布局重排落在 `layout_conversion_bytes/cycles`，
集群复制与 split-K 归约落在 `stall_cycles` 和聚合读写流量上。

这些旋钮其实落在同一条数据通路的三个不同位置上：片外 $N_{ch}$ 个控制器并行搬入，片上
$N_b$ 个 bank 各取一个字并行喂阵列，算完再按多 bank 写回、并行写出到各通道——每一级都是
一排可以同周期工作的单元，上下两级之间的粒度必须对得上。

<figure class="fig">
  <img class="fig-light" src="../assets/onchip-path.svg" alt="片上片外一条数据通路：DRAM 通道 → 并行搬入 → SRAM bank 条 → 脉动阵列 → 多 bank 写回 → 并行写出，右侧注明集群数 P 只复制 SRAM 与阵列">
  <img class="fig-dark" src="../assets/onchip-path-dark.svg" alt="片上片外一条数据通路：DRAM 通道 → 并行搬入 → SRAM bank 条 → 脉动阵列 → 多 bank 写回 → 并行写出，右侧注明集群数 P 只复制 SRAM 与阵列">
</figure>

- 六层从上到下是同一条通路上先后衔接的六级单元，箭头上的字是每一级交给下一级的东西：
  N_ch 路调度、按地址落 bank、一拍取 H 行 + W 列、按 line 回写。
- 片外一层画成四个通道格，片上 SRAM 一层画成一条 bank 条，两者都是「一排可以同周期工作
  的单元」，差别只在数量由 `--dram-channels` 还是 `--sram-banks` 决定。
- 右侧虚线框是集群数 $P$：它在每个集群内部再复制一套「SRAM + 阵列」，不在这条通路上
  新增带宽层级，所以 $P$ 抬高的是计算上限而不是通道数（第 3 节、第 5 节）。
- 图上标不出的量是两个粒度条件：$W_b$ 要整除事务 $B_{tx}$，$N_{ch}B_{ch}$ 不超过
  $N_bW_bP_p$；满足这两条，上下两级才能一拍对齐，不满足就只能多拍。

上一张是「先后衔接」的视角；把镜头拉远，这三层其实同拍同时在工——片外通道搬入、片上
bank 供数、阵列乘加互不等待，下图把它们放进同一颗芯片里，标出各自的并行单元数：

<figure class="fig">
  <img class="fig-light" src="../assets/mem-tiers.svg" alt="三层共存：片外 N_ch 个通道各带一个控制器，片上 N_b 个 bank 各 W_b 字节 × P_p 端口、每个 bank 各出一条读写通道并行接到 H×W 的 PE 阵列；通道与 bank 两级各自取模，数量不必相等">
  <img class="fig-dark" src="../assets/mem-tiers-dark.svg" alt="三层共存：片外 N_ch 个通道各带一个控制器，片上 N_b 个 bank 各 W_b 字节 × P_p 端口、每个 bank 各出一条读写通道并行接到 H×W 的 PE 阵列；通道与 bank 两级各自取模，数量不必相等">
</figure>

- 每一层的并行单元数来自不同旋钮：通道数 $N_{ch}$ 是 `--dram-channels`，bank 数 $N_b$、
  字宽 $W_b$、端口数 $P_p$ 是三个 `--sram-*`，阵列的 $H\times W$ 是阵列配置；图上画出的
  8 个 bank 与 4 个通道只是示意。
- 多个 bank 同周期并行：每个 bank 各出一条读写通道接到阵列（图示 8 条），一拍各取 1 字，
  写回走同一组通道；$B_{sram}$ 里的 $N_b$ 就是这排通道的条数，条数不够阵列就得摊成多拍。
- bank 与通道之间只有地址映射：$\mathrm{bank}(a)$ 对 $N_b$ 取模，$\mathrm{ch}(a)$ 对
  $N_{ch}$ 取模，两个数量之间没有等式（映射式见第 4 节）。
- 两级的粒度差一档：片外按 64 B 事务搬，片上按 $W_b$ 取；$W_b$ 整除 $B_{tx}$ 时一条 line
  正好落到 $B_{tx}/W_b$ 个 bank 上，再让 $N_bW_bP_p$ 不低于 $N_{ch}B_{ch}$，片内就不会比
  片外先饱和——这就是第 4 节 $B_{sram}$ 与 $B_{agg}$ 能直接比大小的前提。

## 2 布局与 τ：谁决定什么

**布局**：`--layout` 的四档直接选择当前脉动实现的地址生成器，不存在额外的「统一」变体：

| CLI | 地址结构 | 对应的并行实现 |
|-----|----------|----------------|
| `channel[:tau]` | $[c/\tau,\ \ell,\ \tau]$ | 连续通道向量喂 PE 列组 |
| `token[:tau]` | $[\ell/\tau,\ c,\ \tau]$ | 连续 token 向量喂 PE 行组 |
| `skewed[:tau]` | 通道分块后，组 $g$ 的 token 相位变为 $(r+g)\bmod rows$ | 对角波前按列组错相读取 |

分块尾部按 $\tau$ 补齐（padding 计入容量，不参与计算）。一次入口转换按 `2 × 张量字节数`
计费，落到 `layout_conversion_bytes/cycles`。

**布局与 $\tau$ 都随脉动实现而定**。裸写 `channel`、`token` 或 `skewed` 时逐操作数派生
$\tau_x=W_b/b_x$，使 tile 填满一个 bank 字；混合精度下各操作数 $b$ 不同，$\tau$ 就**应该**不同：
16 B bank 字下 fp16 激活 $\tau=8$、int4 权重 $\tau=32$、fp32 输出 $\tau=4$。显式
`channel:<tau>`、`token:<tau>`、`skewed:<tau>` 可固定宽度用于对照实验。换一套阵列可以重新
派生 $\tau$；若数据流或广播方式变了，就同时换地址生成器。跨算子边界只有布局兼容时中间张量
才保持不动（第 7 节），$\tau$ 或布局结构变化都需要显式重排。

三种地址生成器究竟把哪些元素挪到了相邻地址，用一个 4×4 矩阵、$\tau=2$ 就看得出来
（行 = token $r$、列 = 通道 $c$，格内数字 = 重排后的线性地址下标 $\mathrm{permuted\ id}$）：

<figure class="fig">
  <img class="fig-light" src="../assets/layout-permute.svg" alt="4×4 矩阵、τ=2 的 permuted id：contiguous 相邻 = 左右（同一行）；channel 相邻 = 上下（同一 c 组）；token 相邻 = 左右（同一 r 组）；skewed 同 channel，但每组起点错开 g 行；同色 4 个元素的地址连续">
  <img class="fig-dark" src="../assets/layout-permute-dark.svg" alt="4×4 矩阵、τ=2 的 permuted id：contiguous 相邻 = 左右（同一行）；channel 相邻 = 上下（同一 c 组）；token 相邻 = 左右（同一 r 组）；skewed 同 channel，但每组起点错开 g 行；同色 4 个元素的地址连续">
</figure>

四张格子是同一个矩阵的四种排法，读法是「先看颜色、再看数字」：

- 同色的 4 个格子是同一段相邻地址，颜色块从横条变成竖条，就说明相邻关系从行翻到了列。
- `skewed` 与 `channel` 同构，只是组 $g$ 的 token 起点错开 $g$ 行：所以第二组的同色带在组顶
  绕回——`8`、`9` 落在组底，`10`、`11` 落在组顶。
- 三种分块都没有改「地址落到哪个 bank / 通道」的规则，改的只是同一拍读的元素在地址上挨不
  挨着；所以收益体现在冲突周期上，不体现在总流量上。

## 3 集群：切哪个维度

把 $P$ 个集群放在一起，三种切法的复制代价完全不同（$\beta_o$ 是每个元素的字节数）：

| 切分轴 | 每集群持有 | 复制因子 | 说明 |
|--------|------------|----------|------|
| M（$\ell$，token / batch） | $A_{M/P\times K}$, 完整 $B_{K\times N}$ | $B$ 复制 $P$ 份 | decode 常见轴，但权重最贵 |
| N（隐藏维 / 输出列） | 完整 $A_{M\times K}$, $B_{K\times N/P}$ | $A$ 复制 $P$ 份 | 当 $M\ll N$ 时几乎免费 |
| K（归约维） | $A_{M\times K/P}$, $B_{K/P\times N}$ | 无复制 | 需要 partial-sum 归约 |

三种切法的展开结构一样，差别只在每个集群持有的是哪一份子 GEMM，而它们脚下始终是**同一条**
片外带宽；通道数 $N_{ch}$ 与集群数 $P$ 之间没有等式约束。

<figure class="fig">
  <img class="fig-light" src="../assets/cluster-split-layout.svg" alt="集群切分布局：P 个集群共享同一条片外带宽，右侧三张卡分别是按 N、M、K 切的复制因子">
  <img class="fig-dark" src="../assets/cluster-split-layout-dark.svg" alt="集群切分布局：P 个集群共享同一条片外带宽，右侧三张卡分别是按 N、M、K 切的复制因子">
</figure>

- 左边一列是数据通路：$N_{ch}$ 个通道聚合成 $B_{agg}$，再由 $P$ 个集群共享；箭头上的字是
  「所有集群共享同一条片外带宽」，也就是瓶颈所在。
- 右边三张卡是上表的复制因子，一张对一个切分轴：按 N 切只复制 $A$，按 M 切整份复制 $B$，
  按 K 切不复制但要写 / 读 $P$ 份 partial。
- 每张卡下面那行小字是这一种切法的后果：$M\ll N$ 时 N 切几乎免费；M 切让聚合读流量随 $P$
  线性涨；K 切流量最低，但归约把省下的复制又花回去。
- 底部虚线框说的是两件事互不约束：16 通道 DRAM 可以配 1 / 2 / 4 个集群，通道数改 Roofline
  的斜率，集群数改计算上限。
- 对回公式就是 $Q_{agg}=\sum_p (Q_A + Q_B^{(p)})$ 与 $T_{wall}=\max(T_{cmp}, Q_{agg}/B_{agg})$：
  复制因子进 $Q_{agg}$，共享带宽进分母，M 切在 $P=8$ 时变慢正是这个分式的结果（第 6 节实测）。

按 K 切省下的那份复制，正好换成归约：$P$ 份 partial 要在某个地方合拢，片上装不下
就退回 DRAM。

<figure class="fig">
  <img class="fig-light" src="../assets/cluster-split.svg" alt="集群切分：4 个 cluster 各算一段 K，两两合并成 C；切 M/N 只复制操作数，切 K 才需要归约">
  <img class="fig-dark" src="../assets/cluster-split-dark.svg" alt="集群切分：4 个 cluster 各算一段 K，两两合并成 C；切 M/N 只复制操作数，切 K 才需要归约">
</figure>

聚合流量与墙钟：

$$
Q_{agg} = \sum_{p=1}^{P} \left(Q_{A} + Q_{B}^{(p)}\right),
\qquad
T_{wall} \approx \max\left(T_{cmp}\big|_{cluster},\ \frac{Q_{agg}}{B_{agg}}\right)
$$

其中 $B_{agg}$ 是片外总带宽（8 通道、DDR4-2400 时为 $8\times13.6\approx108.8$ B/cycle，见
[多通道与张量布局](memory-parallelism.md)）。

切分与复制因子都挂在阵列参数上：一份阵列配置带集群数 $P$ 与切分轴 M / N / K，子 GEMM
按行数向上取整摊给各集群，复制因子按轴给出「激活复制 / 权重复制」两个数；引擎再按这
两个数把每个集群的读请求分别注入 DRAM，`split k` 还会写 $P$ 份 partial 再读回归约。
所有集群共享同一条片外带宽，因此聚合流量直接体现为访存停顿（第 6 节实测）。

**DRAM 通道数与集群数完全独立**：模型里没有要求 $P=N_{ch}$、$P=N_b$ 或 $N_{ch}=N_b$；
16 通道既可以服务 1 个集群，也可以服务 2 个或 4 个（实测见第 6 节，Roofline 上就是
「通道定斜率、集群定上限」两件事，见第 5 节）。

