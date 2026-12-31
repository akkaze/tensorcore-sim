# 片上布局与集群

> 本页讲布局 τ 怎么把「并行量」变成「地址」，以及集群切哪个维度才不白忙。
> 旋钮与报告指标见[片上并行](onchip-parallelism.md)，SRAM 的 bank 与相位见
> [片上 SRAM：bank 与相位](onchip-banks.md)。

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


