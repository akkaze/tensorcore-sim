# 交错粒度、实测与复现

> 本页讲交错粒度要多细（一个 row 装不装得下 $K\times$ 通道数）、通道数收益的实测汇总、
> 复现命令与模型的局限。收益的带宽账见[通道数的收益与实测](memory-channels.md)。

## 6 交错粒度：一个 row 要装得下 K × 通道数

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

## 7 实测汇总

固定工作负载（GEMM 128×2048×2048、32×32 阵列、`ws`、fp32、256 KiB SRAM、双缓冲），
只改 DRAM 配置里的控制器数量：

<figure class="fig">
  <img class="fig-light" src="../assets/dram-channels.svg" alt="通道数扫描：横轴通道数 1..16 取对数、纵轴周期取对数；总周期从 7.15 M 降到 8 通道的 960 k、16 通道 924 k，stall 从 6.24 M 降到 50.6 k 再到 14.3 k；灰色虚线是 909 k 的计算周期，右端两条线都贴上它">
  <img class="fig-dark" src="../assets/dram-channels-dark.svg" alt="通道数扫描：横轴通道数 1..16 取对数、纵轴周期取对数；总周期从 7.15 M 降到 8 通道的 960 k、16 通道 924 k，stall 从 6.24 M 降到 50.6 k 再到 14.3 k；灰色虚线是 909 k 的计算周期，右端两条线都贴上它">
</figure>

- 两条实线是总周期与 stall，灰色虚线是与通道数无关的计算周期 909 311 拍；总周期只能
  向这条线逼近，不能穿过它。
- $1\to8$ 通道把 stall 从 6.24 M 压到 50.6 k，总周期 7.15 M → 960 k，7.45×，
  1 342.9 GOPS——收益几乎全部来自这一段。
- $2\to4$、$4\to8$ 两段的斜率都接近折半（3.58 M → 1.79 M → 960 k），跟带宽翻倍同步；
  到 $8\to16$ 只剩 4%（924 k，7.75×，1 395.7 GOPS），因为总周期距计算墙只剩 1.6%。
- 右端压平说明瓶颈已经从片外换成片内的计算：再堆通道只会让 stall 更小，
  总周期省下的量级已经抵不过一次 tiling 优化。

三条可以直接用的结论：

1. **通道数是唯一近似线性的杠杆**：1 → 8 通道把 stall 从 6.24 M 压到 50.6 k，总周期
   缩短 7.45×，此后撞上计算墙（计算周期固定 909 311），16 通道只再多 4%。
2. **交错粒度必须细**：把 `interleave_bits` 从 0 提到 6（每通道 4 KiB 连续块）就会让
   8 通道退化到 4.49 M 周期，提到 9 就几乎退回单通道水平（6.99 M）。原因是每通道的
   访问步长超过了 DRAM 的一个 row。
3. **布局是脉动实现的一部分，不是全局旋钮**：`--layout` 选的是地址生成器
   （`contiguous` / `channel` / `token` / `skewed`），它决定同一拍的访问落在哪些
   SRAM 行与 DRAM 通道上，分块宽度由 bank 字宽派生（$\tau b=W_b$）。三种分块布局的
   差别远小于通道数和交错粒度（第 3 节）。

按上面的账，选型顺序是：

1. 先按第 5 节的 $N^{*}=\lceil P_{eff}\beta/B_{ch}\rceil$ 定通道数，取 2 的幂；
2. 再按第 6 节的 $K N_{ch}\le R_{row}$ 定交错粒度；
3. 最后才按第 3 节选地址生成器：它决定同一拍压哪些通道，量级差异小于前两步。

## 8 复现

```bash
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

## 9 局限

- **不建模数据总线占用**：Ramulator 只约束命令间隔（tCCD/tRRD/tFAW 等），不占用 data
  bus，所以单通道可持续带宽 13.6 B/tCK 反而低于 19.2 GB/s 的引脚上限；绝对 GOPS 偏
  乐观，但**通道之间的相对扩展性不受影响**。
- **`bandwidth util.` 是名义值**：报告里的分母是配置中的 `bytes_per_cycle`（默认 64
  B/cycle，对应 8 通道）。单通道配置该列需要除以 8 才是真实占用率，8 通道时 >100% 是
  因为分子按「事务字节数 / 总周期」算，而总周期里计算与访存是重叠的。
- **DRAM 侧仍是批量连续搬运**：布局重排的是元素在张量内的偏移，作用在 SRAM 行号和逐拍
  地址上；一次 tile 的片外读仍按 bump allocator 给的连续区间下发，所以布局改变的是
  `sram_bank_conflict_cycles`，不是每个 DRAM 事务落在哪个通道。跨 burst 的行命中率同样
  没有建模（bump allocator 不复用地址）。
- 以上数字都是 `release` 构建、单线程、`sram_kb=256`、`ws` 数据流、`double_buffer`
  开启的结果；关掉双缓冲后同一 8 通道配置的总周期是 17 055 664（180.6 GOPS），
  即双缓冲本身带来 17.8× 的差别，**它比通道数更重要，不能和通道实验混着谈**。

