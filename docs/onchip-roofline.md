# 片上 Roofline 与实测

> §5–§6：通道定斜率、集群定上限，以及布局、bank 与集群的实测。旋钮见
> [片上并行：旋钮、布局与集群](onchip-parallelism.md)，bank 账见
> [片上 SRAM：bank 与相位](onchip-banks.md)。

## 5 Roofline：通道定斜率，集群定上限

设算术强度为 $I$（FLOP/B），单集群峰值为 $G_{cl}=2HWf$（每个 MAC 计 2 次操作），则可达到
性能的上界是

$$
G \le \min\left(I\,N_{ch}B_{ch},\ P\,G_{cl}\right).
$$

DRAM 通道数 $N_{ch}$ 决定斜线，集群数 $P$ 决定水平屋顶；二者是独立旋钮，而不是同一条
数量等式。16 通道既可以服务 1 个集群，也可以服务 2 个或 4 个集群。

<figure class="fig">
  <img class="fig-light" src="../assets/roofline.svg" alt="整体 Roofline：DRAM 通道决定斜率，集群数决定计算上限">
  <img class="fig-dark" src="../assets/roofline-dark.svg" alt="整体 Roofline：DRAM 通道决定斜率，集群数决定计算上限">
</figure>

为避免交点和标注重叠，下图单独展开 8 通道、单集群这一组配置：蓝色斜线是 136 GB/s 的片外带宽，
水平虚线是 2560 GOPS 的算力上限，**空心双圈就是两条屋顶相交的脊点**。红色虚线是当前 GEMM 的
算术强度，实心点是完整模拟的实测性能。

<figure class="fig">
  <img class="fig-light" src="../assets/roofline-ridge.svg" alt="8 通道单集群的脊点：I* = 18.8 FLOP/B，G = 2560 GOPS">
  <img class="fig-dark" src="../assets/roofline-ridge-dark.svg" alt="8 通道单集群的脊点：I* = 18.8 FLOP/B，G = 2560 GOPS">
</figure>

两幅图都使用 32×32、fp32、1.25 GHz 阵列，所以 $G_{cl}=2560$ GOPS；每个 DDR4 通道按 17 GB/s 计。
对 GEMM $128\times2048\times2048$，按基线 DRAM 流量估算 $I\approx12.6$ FLOP/B。8 通道单集群的
脊点是 $I^*=2560/136\approx18.8$；工作负载位于脊点左侧，属于带宽受限区。实测从 1 通道的
188 GOPS 提升到 8 通道的 1398 GOPS，继续加到 16 通道则只有 1453 GOPS。保持 8 通道、改成
4 集群按 N 切可达到 1787 GOPS，说明集群数无须追随通道数。

实测点低于理想屋顶的部分来自映射、bank 冲突和 DRAM 调度效率。这里的 $I$ 按基线流量估算；
集群会改变复用与聚合流量，定量比较不同集群配置时应重新计算有效强度。

## 6 实测：布局、bank 与集群

**布局**。同一 16 通道、单集群、8 bank×16 B、fp32、自动 $\tau$ 配置下，三种地址生成器的
实测差异为（$M=128$、$N=K=2048$）：

<figure class="fig">
  <img class="fig-light" src="../assets/layout-compare.svg" alt="三种地址生成器的实测折线：总周期 channel 5.78 M、token 5.26 M、skewed 5.03 M，bank 冲突周期 4.56 M、4.04 M、3.81 M，两条线间距恒为 1.22 M">
  <img class="fig-dark" src="../assets/layout-compare-dark.svg" alt="三种地址生成器的实测折线：总周期 channel 5.78 M、token 5.26 M、skewed 5.03 M，bank 冲突周期 4.56 M、4.04 M、3.81 M，两条线间距恒为 1.22 M">
</figure>

- 横轴是三档地址生成器（`channel` / `token` / `skewed`），三档之间没有先后顺序，连线只做
  同一指标的三档对比；纵轴是周期。
- 上面一条是总周期、下面一条是 bank 冲突周期：`channel` 4 562 944 → 5 781 606、
  `token` 4 038 656 → 5 257 318、`skewed` 3 809 280 → 5 027 420（bank 冲突 / 总周期）。
- 换成 `skewed` 把 bank 冲突周期降 16.5%、总周期降 13%；两条线之间的间距（约 1.22 M）
  三档几乎不变，说明差异全部来自 bank 冲突这一段，与计算、DRAM stall 无关。
- 这说明布局确实改变了逐拍访问与冲突，而不是只换名字；本例 `skewed` 较低并不代表它在
  所有数据流下都最优。这里的冲突绝对值也暴露了第 8 节的操作数基址限制。

**集群切分轴**。三种切法的实测如下（32×32 阵列、fp32、8 通道、256 KiB SRAM、$M=128$、
$N=K=2048$，**所有集群共享同一条 8 通道带宽**）：

```bash
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
    --dram-channels 8 --clusters P --split {m,n,k}
```

<figure class="fig">
  <img class="fig-light" src="../assets/cluster-split-cycles.svg" alt="三种切分轴的总周期随集群数变化：M 切在 P=4 后掉头向上，N 切几乎持平，K 切一路下降">
  <img class="fig-dark" src="../assets/cluster-split-cycles-dark.svg" alt="三种切分轴的总周期随集群数变化：M 切在 P=4 后掉头向上，N 切几乎持平，K 切一路下降">
</figure>

- 横轴是集群数 $P$（对数刻度），纵轴是总周期；三条曲线在 $P=1$ 处重合于 959 891 拍，这是同一份单集群结果。
- M 切先降后升，$P=8$ 达到 1 504 491 拍，比单集群慢 36%：权重被复制 $P$ 份后，聚合读流量超过了
  $B_{agg}T_{cmp}$。
- N 切基本持平，$P=4$ 是 751 221 拍、$P=8$ 是 725 904 拍（1.28× / 1.32×）；收益停在这里，因为要复制的
  只有 1 MB 的 $A$，带宽不是瓶颈。
- K 切下降最陡，$P=8$ 到 300 569 拍（3.19×）；它省掉复制的代价被放到下一张图的写流量里。
- 三条曲线的差距来自聚合流量的差距：同一块 8 通道带宽，谁的流量低谁就快，与阵列本身的算力无关。

各切法的聚合 DRAM 流量（左 panel 读、右 panel 写，同一颜色是同一种切法）：

<figure class="fig">
  <img class="fig-light" src="../assets/cluster-split-traffic.svg" alt="三种切分轴的聚合 DRAM 读写流量：M 切读随 P 线性涨到 142.6 MB，K 切读最低但写随 P 涨到 9.4 MB">
  <img class="fig-dark" src="../assets/cluster-split-traffic-dark.svg" alt="三种切分轴的聚合 DRAM 读写流量：M 切读随 P 线性涨到 142.6 MB，K 切读最低但写随 P 涨到 9.4 MB">
</figure>

- 两块面板各用一套 $y$ 刻度：读的最高到 150 MB，写的最高只到 10 MB，合在一根轴上会把写压成一条贴底的线。
- M 切读从 67.1 MB 涨到 142.6 MB，接近线性，斜率就是权重的 $P$ 份复制；写几乎为零。
- N 切读在 69～75 MB 之间略降，$P$ 越大每个集群的权重 tile 越小、越容易在 256 KiB SRAM 里复用。
- K 切读最低（44.0 → 10.6 MB），写却从 3.1 MB 涨到 9.4 MB，因为每个集群都要写一份 $M\times N$ 的 partial。
- 写流量绝对值比读小一个数量级，但 K 切的读已经压到底，写与归约读回就成了新的瓶颈，所以它的
  $P=8$ 加速比停在 3.19× 而不是 8×。

对照单集群的 83.9 MB 读，原因很清楚：

- **M 切**：每个集群都要完整权重 $B_{16.8\,\text{MB}}$，聚合流量随 $P$ 近似线性上升；
  $P=8$ 时读 142.6 MB，已经超过 $B_{agg}T_{cmp}$，`stall` 从 50 580 涨到 1 053 932，
  于是比单集群慢 36%。
- **N 切**：权重被切分而非复制，只有 $A$（$M K b$，本例 1 MB）复制 $P$ 份，流量反而
  随 $P$ 略降（每个集群的权重 tile 更小、更容易在 256 KiB SRAM 里复用）。这是
  decode（$M\ll N$）的默认选择。
- **K 切**：$A$、$B$ 都按 $K$ 切片，每集群工作集最小，所以流量最低、加速比最高；
  代价是每个集群要写一份 $M\times N$ 的 partial（$P=8$ 时写 9.4 MB）再读回归约，
  而且阵列的 $K$ 维被切短后 $T_{cmp}$ 里流水填充的比例上升。

两条改进方向：

- **换切分轴**：如上，N/K 都不复制权重；M 切只在单集群装不下权重、又没有 N/K 可切时
  才用（例如 $N$ 已经等于阵列宽度）。
- **加片上容量**：把 SRAM 提到 1 MiB 重跑，$P=4$ 的 M 切从 893 118 降到 769 997
  （1.25×），但 $P=8$ 仍是 1 509 594（0.64×）——**容量只能推迟权重复制，不能消除它**。

所以设计顺序是：先按 N 切集群，再按 $M_{cluster}K b + KN_{cluster}b \le C_{sram}$ 检查每集群
能不能装下一个 tile 集合，最后才用通道数兜底；只有当 $M$ 是唯一可切的轴时，才用 K 切 +
归约换吞吐。

**通道数与集群数**。下面的实测固定 16 通道、`channel` 自动布局、8 bank×16 B、fp32，只修改
`--clusters`（按 N 切）：

<figure class="fig">
  <img class="fig-light" src="../assets/cluster-scaling.svg" alt="16 通道下按 N 切的实测总周期与理想线性缩放：三个集群点都偏离 1/P 直线，P=4 时差 25%">
  <img class="fig-dark" src="../assets/cluster-scaling-dark.svg" alt="16 通道下按 N 切的实测总周期与理想线性缩放：三个集群点都偏离 1/P 直线，P=4 时差 25%">
</figure>

- 实线是实测总周期，虚线是理想线性缩放「$T(P)=T(1)/P$」；两条线之间的竖直距离就是没吃到的加速。
- $P=2$ 时 3 048 952 拍（1.90×），理想是 2 890 508 拍，差 5%；$P=4$ 时 1 801 724 拍（3.21×），
  理想是 1 445 254 拍，差 25%。
- 偏离随 $P$ 变大，因为所有集群共享同一条 16 通道带宽：算力按 $P$ 涨，带宽不涨，第三个集群起
  就开始排队。
- 这条曲线的形状就是 Roofline 上「通道定斜率、集群定上限」的下半段：$P$ 再往上加，实测点会
  逐渐贴着带宽屋顶走平。

命令形如 `--dram-channels 16 --clusters {1,2,4} --split n`；代码中没有要求 $P=N_{ch}$、
$P=N_b$ 或 $N_{ch}=N_b$。

**写出路径**。`--stream-writeback` 把「末尾一次性写回」改成「每条输出 cache line
算完最后一次更新就立刻写回」。预扫描 demand 矩阵得到每条 ofmap line 的最后更新行，
到期即按整行 64 B 注入 DRAM，与后续行的计算、读入重叠；ofmap 的 SRAM 行号与写回时机
都按 `permuted_id` 计算，与读共用同一套布局（DRAM 侧写回地址仍是连续分配的缓冲，
layout 对 DRAM 通道分布的影响要等地址层改动，见第 8 节）。实测（8 通道、其余同上）：读受限的 ws GEMM 只快 121 拍
（959 891 → 959 770），因为写回仅 1 MB；而写占比高的 split-K $P=8$（写 9.4 MB）
从 300 569 降到 289 178（+3.9%）。**写出重叠的收益正比于写流量占比**。

五条汇总：

1. **片上并行也是逻辑多通道**：$N_b$ 个 bank 各自译码、同周期并行，聚合带宽 $B_{sram}=N_bW_b$，
   与片外的 $B_{agg}=N_{ch}B_{ch}$ 同构；物理多端口只是常数放大，先堆逻辑通道，再谈端口。
   更进一步，**通道划分可以直接对应 PE 列组**，让通道并行变成同一拍的 MAC 并行（4.1 节）。
2. **计算集群优先按 N（输出列 / 隐藏维）切，K 切最快、M 切最差**：在集群共享同一条
   8 通道带宽的前提下实测（本节两张曲线），N 切 P=8 为 1.32×，K 切 P=8 为 3.19×（要付
   partial 归约流量），M 切 P=8 反而只有 0.64×——权重复制把带宽吃光了。
3. **布局随脉动实现而定**：$[c/\tau,\ \ell,\ \tau]$（图像 $[c/\tau,\ h,\ w,\ \tau]$）是一种
   高效的通道化布局，但不同阵列可以采用不同 $\tau$、不同布局。相邻算子兼容时可让中间布局保持
   不动，把转换压到图的入口和出口；不兼容时就应显式转换，而不是强追全图统一。
4. **先看粒度匹配，再看带宽匹配**：$\tau b=W_b$ 让一个 tile 填满 bank 字，$W_b\mid B_{tx}$
   让 bank 字整齐装入 DRAM 事务，$N_{ch}B_{ch}\le N_bW_bP_p$ 保证片上能承接片外供给。
5. **通道、bank、集群的数量不必对齐**：16 通道 DRAM 可以只配 1 个集群，也可以配 2 个或 4 个；
   通道数改变 Roofline 的斜率，集群数改变计算上限（见第 5 节）。

