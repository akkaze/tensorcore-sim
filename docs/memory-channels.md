# 通道数的收益：从实测到饱和点

> 本页是通道数的带宽账：单通道能兑现多少、加通道到几个饱和、以及阵列利用率为什么
> 反过来决定要几个通道。控制器那层的前提见[控制器与通道](memory-controllers.md)，
> 交错粒度与实测见[交错粒度](memory-interleave.md)。

## 从单通道实测到饱和通道数

单通道的可持续带宽可以实测反推：把 1 通道的 stall 全算作访存时间，

$$
B_{ch} = \frac{Q}{T_{stall}(1)} = \frac{84.93\ \text{MB}}{6.243\times10^{6}} = 13.6\ \text{B/tCK}
\;\approx\; 16.3\ \text{GB/s}
$$

（$t_{CK}\approx0.833$ ns；DDR4-2400 x64 的引脚上限是 19.2 GB/s，模型里剩下的是
行激活/命令间隔开销。）

于是总时间有一个 roofline 下界：

$$
T_{total} \;\ge\; \max\left(T_{cmp},\ \frac{Q}{N_{ch}B_{ch}}\right),
\qquad Q = Q_{read} + Q_{write}
$$

这里的 $Q$ 不是估出来的：它由[数据流那页](dataflows.md)的驻留公式给出——操作数字节
乘重读倍数，再加一份输出写回。通道数要覆盖的是 $Q$，不是理想下界 $D_{\min}$，这也是
「驻留策略会改所需通道数」的来源。

令 $\mu=T_{stall}(1)/T_{cmp}=6.87$，速度上限与所需通道数分别是

$$
S(N_{ch}) \;\le\; 1+\mu = 7.87,
\qquad
N^{*} = \left\lceil \frac{Q}{B_{ch}\,T_{cmp}} \right\rceil = \left\lceil 6.87 \right\rceil = 7 \;\rightarrow\; 8
$$

实测 8 通道 7.45×（上界 7.87×），16 通道 7.75×，与「$N^{*}$ 取 2 的幂」完全吻合。
$N^{*}$ 还有个更直观的形式——用它和算术强度挂钩：

$$
I = \frac{2MNK}{Q} = 12.6\ \text{FLOP/B},
\qquad
\beta = \frac{1}{I} = 0.079\ \text{B/FLOP}
$$

$$
N^{*} = \left\lceil \frac{P_{eff}\,\beta}{B_{ch}} \right\rceil
$$

- 峰值阵列 $P=1024$ MAC/cycle（2048 FLOP/cycle）需要 $2048\times0.079=162$ B/cycle，
  即 **12 个通道**；
- 但该工作负载的计算利用率只有 50.6%，实际只有 590 MAC/cycle $\Rightarrow$ 94 B/cycle
  $\Rightarrow$ **7 个通道**，取 8。

这解释了一个反直觉的现象：**阵列利用率越低，需要的通道越少**。想同时吃满阵列和带宽，
必须先把 tiling 做满（提高 compute utilization），再按上面的公式加通道，否则只会把
通道堆在一条已经饱和不到一半的计算流水线后面。

如果你更习惯用「访存时间 / 计算时间」这个比值，它等价于 $\mu$ 被通道数摊薄：

$$
\Pi = \frac{Q/(N_{ch}B_{ch})}{T_{cmp}} = \frac{\mu}{N_{ch}}
\begin{cases}
\Pi > 1 & \text{访存受限（加通道有收益）}\\
\Pi < 1 & \text{计算受限（加通道无收益）}
\end{cases}
$$

8 通道时 $\Pi = 6.87/8 = 0.86$，16 通道时 0.43——后者已经明显计算受限，实测也确实
只剩 4% 收益。
