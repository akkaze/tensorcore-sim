# 片上 Roofline：通道定斜率，集群定上限

> 片上并行能到多少：DRAM 通道数决定斜线，集群数决定水平屋顶。实测见
> [地址生成器](onchip-measure-layout.md)、[集群切分轴](onchip-measure-cluster.md)与
> [写出重叠](onchip-writeback.md)，结论收在[五条结论](onchip-summary.md)。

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
