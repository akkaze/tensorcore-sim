# 集群：切哪个维度

> M / N / K 三种切法的复制因子、聚合流量与墙钟账。实测见[集群实测](onchip-measure-cluster.md)。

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
  复制因子进 $Q_{agg}$，共享带宽进分母，M 切在 $P=8$ 时变慢正是这个分式的结果（[集群实测](onchip-measure-cluster.md)）。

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
所有集群共享同一条片外带宽，因此聚合流量直接体现为访存停顿（[集群实测](onchip-measure-cluster.md)）。

**DRAM 通道数与集群数完全独立**：模型里没有要求 $P=N_{ch}$、$P=N_b$ 或 $N_{ch}=N_b$；
16 通道既可以服务 1 个集群，也可以服务 2 个或 4 个（实测见[集群实测](onchip-measure-cluster.md)，Roofline 上就是
「通道定斜率、集群定上限」两件事，见[片上 Roofline](onchip-roofline.md)）。
