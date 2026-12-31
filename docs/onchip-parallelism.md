# 片上并行：旋钮与数据通路

> 本页是片上并行的入口：六个旋钮各管哪一层，以及片上片外那条数据通路。布局见
> [布局与 τ](onchip-layout.md)，集群见[集群](onchip-cluster.md)，bank 账见
> [SRAM bank](onchip-banks.md)，Roofline 与实测见[片上 Roofline](onchip-roofline.md)。
> 片外的通道与交错见[多通道并行与张量布局](memory-parallelism.md)。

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
代价可能是权重或激活的复制流量。

> 本页只给旋钮与数据通路。布局 $\tau$ 见[布局与 τ](onchip-layout.md)，集群切分见
> [集群](onchip-cluster.md)，bank 与相位见[SRAM bank](onchip-banks.md)，
> 通道化格式见[通道化张量格式](onchip-layout-formats.md)，Roofline 与实测见
> [片上 Roofline](onchip-roofline.md)，算子图见[算子图与局限](onchip-epilogue.md)。

## 这八页怎么读

片上并行拆成了八页，顺序是一条依赖链：**地址长什么样 → 一拍要几拍才取够 → 通道怎么
变成并行度 → 粒度对不对得上 → 冲突归到哪一类**。集群是另一条支线（算力上限，不占带宽
层级），所以排在最后读。

| # | 页面 | 它回答的问题 |
|---|------|--------------|
| 1 | 旋钮与数据通路（本页） | 六个旋钮各管哪一层，片内片外怎么串成一条通路 |
| 2 | [布局与 τ](onchip-layout.md) | 同一拍的元素在地址上挨不挨着，$\tau$ 由谁派生 |
| 3 | [SRAM bank](onchip-banks.md) | 一拍要几拍才取够：$B_{sram}$、冲突系数 $\gamma$ 与判据 |
| 4 | [多通道与阵列并行度](onchip-banks-parallel.md) | 通道数怎么变成同一拍的 MAC 并行，波前为什么不冲突 |
| 5 | [对齐粒度与带宽](onchip-alignment.md) | 三级粒度是否对得上：$\tau b=W_b$、$W_b\mid B_{tx}$、$N_{ch}B_{ch}\le N_bW_bP_p$ |
| 6 | [通道化张量格式](onchip-layout-formats.md) | 布局怎么省掉转置，什么时候反而该显式转换 |
| 7 | [冲突的三种来源](onchip-conflicts.md) | 撞 bank 的三类原因与各自的对策边界 |
| 8 | [集群](onchip-cluster.md) | 算力上限怎么切：复制因子、聚合流量、墙钟 |

两条捷径：只想看数字，第 2–8 页的实测都在下一组「片上实测与判据」里，从
[Roofline](onchip-roofline.md) 进；只想调参数，本页的旋钮表加第 8 页的复制因子表就够。

## 怎么用：片上旋钮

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
`ceil(load / P_p)` 折算成额外周期，并统计冲突拍数与峰值负载。下面给出的
$B_{sram}$、$\gamma$ 因此可以直接扫参数验证（推导见[SRAM bank](onchip-banks.md)）。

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
  新增带宽层级，所以 $P$ 抬高的是计算上限而不是通道数（见[集群](onchip-cluster.md)与
  [Roofline](onchip-roofline.md)）。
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
  $N_{ch}$ 取模，两个数量之间没有等式（映射式见[SRAM bank](onchip-banks.md)）。
- 两级的粒度差一档：片外按 64 B 事务搬，片上按 $W_b$ 取；$W_b$ 整除 $B_{tx}$ 时一条 line
  正好落到 $B_{tx}/W_b$ 个 bank 上，再让 $N_bW_bP_p$ 不低于 $N_{ch}B_{ch}$，片内就不会比
  片外先饱和——这就是 $B_{sram}$ 与 $B_{agg}$ 能直接比大小的前提。
