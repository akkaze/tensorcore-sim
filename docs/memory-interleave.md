# 交错粒度：一个 row 要装得下 K × 通道数

> 交错粒度是通道数之后第二重要的旋钮：块一大，一个 row 就摊不到几个通道。
> 收益的带宽账见[通道数的收益](memory-channels.md)，实测汇总与模型局限见
> [实测、复现与局限](memory-interleave-tests.md)。

同一个 8 通道配置，只改 `interleave_bits`：

<figure class="fig">
  <img class="fig-light" src="../assets/interleave-bits.svg" alt="交错粒度扫描：横轴 interleave_bits 0..12、纵轴周期取对数；stall 从 50.6 k 平到 3 处的 54.2 k，6 处跳到 3.58 M，9 之后停在 6.1～6.2 M；总周期从 960 k 涨到 7.14 M；红色虚线标在 i=4，也就是 K·N_ch 等于一个 8 KiB row 的位置">
  <img class="fig-dark" src="../assets/interleave-bits-dark.svg" alt="交错粒度扫描：横轴 interleave_bits 0..12、纵轴周期取对数；stall 从 50.6 k 平到 3 处的 54.2 k，6 处跳到 3.58 M，9 之后停在 6.1～6.2 M；总周期从 960 k 涨到 7.14 M；红色虚线标在 i=4，也就是 K·N_ch 等于一个 8 KiB row 的位置">
</figure>

- 横轴是 `interleave_bits`，纵轴是周期（对数刻度），两条线分别是 stall 与总周期；
  这几个点上总周期正好等于计算 909 311 拍加 stall，所以两条线的形状完全平行。
- $i=0\to3$ 只涨 7%（50.6 k → 54.2 k）：这两种配置下一个 row 能摊到 8 个通道，
  同通道步长 512 B / 4 KiB 也还在行内。
- $i=6$ 一步跳到 3.58 M（总周期 4.49 M）：一个 row 只落 2 段，有效通道数从 8 掉到 2，
  同时每次访问都开新行——stall 因此涨 70×，总周期 4.7×。
- $i=9$、$i=12$ 停在 6.09 M / 6.23 M：32 KiB 以上的块把整个 row 包住，多通道退回单通道，
  再加粗粒度几乎不涨了——已经贴着 1 通道基线的 6.24 M。
- 红色虚线画的是 $K N_{ch}=R_{row}$ 的位置（$i=4$）：它不落在任何实测点上，但两条曲线
  的跳变就发生在它两侧——右边看着平缓是对数刻度的错觉，线性下是从 54 k 到 3.6 M 的墙。

拐点出现在 4 KiB～32 KiB 之间，正好是这个配置的 **row 大小**：

$$
R_{row} = N_{col} \times W_{ch}/8 = 1024 \times 8\ \text{B} = 8\ \text{KiB}
$$

条件是「同一通道的两次访问还落在同一个 row 里」：

$$
K\,N_{ch} \le R_{row}
\;\Longrightarrow\;
i \le \log_2\frac{R_{row}}{B_{tx}N_{ch}} = \log_2\frac{8192}{512} = 4
$$

这条式子有两半，画出来就是下面这张图：**一个 row 能摊到几个通道**看的是 $K$ 与 $R_{row}$
的比值，**会不会跨行**看的是步长 $K N_{ch}$ 与 $R_{row}$ 的比值。

<figure class="fig">
  <img class="fig-light" src="../assets/interleave-row.svg" alt="一个 DRAM row（8 KiB）在四档交错粒度下的切分：i=0、K=64 B 时 row 被切成 128 段细纹，8 个通道都轮得到、步长 512 B 仍在行内；i=3、K=512 B 时 16 段，仍是 8 个通道、步长 4 KiB 在行内；i=6、K=4 KiB 时整条只有 2 段，只碰得到 2 个通道且步长 32 KiB 跨 4 个 row；i=9、K=32 KiB 时一段包住整个 row，只剩 1 个通道、步长 256 KiB">
  <img class="fig-dark" src="../assets/interleave-row-dark.svg" alt="一个 DRAM row（8 KiB）在四档交错粒度下的切分：i=0、K=64 B 时 row 被切成 128 段细纹，8 个通道都轮得到、步长 512 B 仍在行内；i=3、K=512 B 时 16 段，仍是 8 个通道、步长 4 KiB 在行内；i=6、K=4 KiB 时整条只有 2 段，只碰得到 2 个通道且步长 32 KiB 跨 4 个 row；i=9、K=32 KiB 时一段包住整个 row，只剩 1 个通道、步长 256 KiB">
</figure>

- 一条带是一个 row 的 8 KiB 连续地址，颜色是这一段落进的通道；段宽就是 $K$，所以带上的
  段数是 $R_{row}/K$，也就是这个 row 最多能碰到的通道数
  $N_{eff}=\min(N_{ch},\ R_{row}/K)$。
- $i=0$ 与 $i=3$ 的段数分别是 128 与 16，都超过 8，8 个通道全轮得到；步长 512 B / 4 KiB
  也还在行内，所以这两种配置的 stall 只差 7%（50 580 → 54 237）。
- $i=6$ 一步跨到 32 KiB：一个 row 只落 2 段，**有效通道数从 8 掉到 2**，同时每次访问都
  开新行——两个损失叠加，stall 涨到 358 万（退化 4.7×）。
- $i=9$ 的 32 KiB 段把整个 row 包住，一个 row 只碰 1 个通道、步长 256 KiB：多通道退回
  单通道，实测 6.09 M 周期。

> 这条约束是布局设计的硬边界：**任何「把张量按通道切块」的布局，块大小都不能超过
> $R_{row}$，否则通道并行度拿到的收益会被行缺失全部吃掉。**

# 1 通道基线
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
  --dram configs/ddr4_2400.yaml

# 8 通道：--dram-channels 自动复制 controllers 列表，其余不变
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
  --dram configs/ddr4_2400.yaml --dram-channels 8

# 交错粒度扫描：0 / 3 / 6 / 9 / 12
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
  --dram-channels 8 --dram-interleave-bits 6

# 地址生成器对比：contiguous / channel / token / skewed（裸写时 τ 逐操作数派生）
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
  --dram-channels 16 --sram-banks 8 --sram-bank-width 16 --layout skewed
```

`controllers` 数量必须是 2 的幂（交错按地址位取模，CLI 会直接拒绝非 2 的幂），
且每个控制器的 `dram.count` 里第一维就是通道数，复制列表即等价于复制通道。
