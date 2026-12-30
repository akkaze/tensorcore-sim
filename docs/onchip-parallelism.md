# 片上并行与张量布局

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

## 4 片上 SRAM：逻辑多通道与带宽账

片上的并行和片外是同一个抽象：把一块 SRAM 按地址切成 $N_b$ 个**逻辑通道**（bank），每个通道
有自己的译码与行缓冲，**通道之间可以同周期并行，通道内部串行**。物理多端口不是拿到带宽的必要
条件，它只是把「每通道每周期 1 次」放大成 $P$ 次，代价是面积。

| 维度 | 片外（DRAM 控制器） | 片上（SRAM 逻辑通道） |
|------|---------------------|------------------------|
| 通道数 | $N_{ch}$ 个控制器 | $N_b$ 个 bank |
| 通道粒度 | 事务 $B_{tx}=64$ B | bank 宽 $W_b$ |
| 通道内地址 | $\lfloor a/(KN_{ch})\rfloor K+(a\bmod K)$ | $\lfloor a/(N_bW_b)\rfloor W_b+(a\bmod W_b)$ |
| 并行方式 | 各控制器独立排队调度 | 各 bank 同周期各取一行 |
| 聚合带宽 | $B_{agg}=N_{ch}B_{ch}$ | $B_{sram}=N_bW_b$ |
| 冲突表现 | 队列满 → 反压 | 同 bank 多请求 → 串行 $\gamma$ 拍 |

映射函数与片外的按行轮转交错完全同构，只是把 $K$ 换成 $W_b$、把 $N_{ch}$ 换成 $N_b$：

$$
C = N_b R_b W_b,
\qquad
\mathrm{bank}(a) = \left\lfloor \frac{a}{W_b} \right\rfloor \bmod N_b,
\qquad
\mathrm{row}(a) = \left\lfloor \frac{a}{N_b W_b} \right\rfloor
$$

单周期可并行访问的字节数（无冲突时）：

$$
B_{sram} = N_b W_b,
\qquad
B_{sram}^{P} = P\,N_b W_b \quad(\text{每 bank } P \text{ 端口})
$$

**冲突判据**。一组 $P$ 个地址 $a_k=a_0+k\sigma$ 落在多少个不同逻辑通道上，取决于步长与通道数的
最大公约数：

$$
N_{touched} = \frac{N_b}{\gcd(m,\ N_b)},
\qquad m = \frac{\sigma}{W_b}
$$

所以一条 $P$ 路的并行访问需要的拍数是

$$
\gamma = \max\left(1,\ \left\lceil \frac{P}{N_{touched}} \right\rceil\right),
\qquad
T_{access} = \gamma\ \text{cycles}
$$

两个直接结论：

- **步长与通道数互质**（$\gcd=1$）时任意长度都无冲突；
- 步长恰好是通道宽度的整数倍且与 $N_b$ 有公因子时，冲突最重（例如 32 通道、步长 512 B 时
  $\gcd(32,32)=32$，$P$ 路全部落到同一批通道）。

同一条 bank 条，三种步长下的落位：

<figure class="fig">
  <img class="fig-light" src="../assets/sram-bank-layout.svg" alt="一拍 8 个等步长地址在 8 个 bank 上的落位：步长 16 B 时每个 bank 一个点、γ=1；32 B 时每个 bank 两个点、γ=2；512 B 时 8 个点全挤在 b0、γ=8">
  <img class="fig-dark" src="../assets/sram-bank-layout-dark.svg" alt="一拍 8 个等步长地址在 8 个 bank 上的落位：步长 16 B 时每个 bank 一个点、γ=1；32 B 时每个 bank 两个点、γ=2；512 B 时 8 个点全挤在 b0、γ=8">
</figure>

- 一行是一条 bank 条，格是 `b0…b7`，格内一个点是一次访问，一行共 8 个点；
- 第 $k$ 个地址落在 $(k\,m)\bmod N_b$：$m=1$ 铺满八个 bank，$m=2$ 只碰到偶数号，
  $m=32$ 的 $32 \bmod 8 = 0$ 让八个点全落在 `b0`；
- 同一格堆了几个点，就要几拍串行读完，这个拍数就是 γ；右侧数字标红表示这一拍撞了；
- $N_{touched}=N_b/\gcd(m,N_b)$ 是这一拍实际碰到的 bank 数，γ 再按 $P/N_{touched}$
  向上取整。

**阵列对 SRAM 的需求**。$H\times W$ 的阵列每周期需要 $H$ 个激活 + $W$ 个权重（行列广播），
按「不同字」计：

$$
R_{sram} = (H + W)\,b
$$

$32\times32$、fp16 时 $R_{sram}=128$ B/cycle，取 $W_b=16$ B 只需 $N_b=8$ 个 bank；若按 PE 级
访问计数（$2HW$ 次读）则是 $2\times32\times32\times2=4$ KiB/cycle，只能靠广播/寄存器复用实现
——这也是为什么 bank 模型必须区分「广播字」和「PE 级读」。

**两级串联：片内不能比片外先饱和**。既然片内片外都是逻辑多通道，两级的带宽账可以直接串起来：

$$
B_{sram} = N_b W_b \;\ge\; B_{agg} = N_{ch} B_{ch} = 8 \times 13.6 = 108.8\ \text{B/cycle}
$$

取 $W_b=16$ B 时要求 $N_b\ge7$，向上取 8——这是「片外能喂进来多少」这一侧的上限；阵列侧的需求
在 4.1 节给出，两者汇合到同一个 $8\times16$ B 配置，片内再少就会先饱和，片内再多只是留余量。

**端口什么时候值得**：只有当 $P$ 路访问**必须落在同一个逻辑通道**时（例如同一个 bank 里的一行
要给两个 PE 组），加端口才有效；其余情况加通道更便宜（面积 ∝ $N_b$，而双端口面积约 ×2 且
功耗上升）。

### 4.1 多通道布局怎么变成阵列的并行度

到这里通道数还只是「带宽参数」。它真正的价值在于：**逻辑通道的划分可以直接对应阵列的空间维度，
让片上的通道并行变成同一拍的 MAC 并行**。

脉动阵列每个周期消耗 $H$ 个激活 + $W$ 个权重，它们分属不同的行和列。如果这些字散布在不同的
逻辑通道上，一拍就能全部取到，阵列满吞吐；如果挤在少数通道上，就要 $\gamma$ 拍，阵列空转。所以
通道数有一个来自阵列的硬下限：

$$
N_{b,req} = \left\lceil \frac{(H+W)\,b}{W_b} \right\rceil
= \left\lceil \frac{(32+32)\times2}{16} \right\rceil = 8
$$

把列方向的元素按地址切给通道，通道号就是列号对 $\tau$ 的商：

$$
\mathrm{ch}_{col}(j) = \left\lfloor \frac{j\,b}{W_b} \right\rfloor \bmod N_b
$$

当 $\tau b = W_b$ 时，每 $\tau$ 列共享一个通道字（一次读、扇出给 $\tau$ 个 PE），$W$ 列正好分成
$W/\tau$ 个列组；32 列、fp16、$W_b=16$ B 时 $\tau=8$，得到 4 个权重通道字 + 4 个激活通道字 =
8 个通道，与上面的下限一致。

**对角波前为什么不冲突**。脉动阵列在第 $t$ 拍让第 $j$ 列处理第 $(t-j)$ 个 token，同一拍内相邻列
的元素地址相差一个 token 步长 $s_{\ell}=\tau b$。把本节开头的判据用在波前上：

$$
m = \frac{s_{\ell}}{W_b} = \frac{\tau b}{W_b} = 1
\;\Longrightarrow\;
\gcd(1, N_b) = 1
\;\Longrightarrow\;
N_{touched} = N_b,
$$

即**同一拍的 $W/\tau$ 个列组恰好落在不同通道，无需 skew、无需 padding**。通道化布局在这里第二次
起作用：$\tau b = W_b$ 同时保证了「每拍取满」和「波前不打架」。

<figure class="fig">
  <img class="fig-light" src="../assets/wave-bank-map.svg" alt="对角波前落 bank：第 t 拍四列分别读 token t 到 t-3，各取 1 字落进四个不同 bank">
  <img class="fig-dark" src="../assets/wave-bank-map-dark.svg" alt="对角波前落 bank：第 t 拍四列分别读 token t 到 t-3，各取 1 字落进四个不同 bank">
</figure>

- 上一行是同一拍的四个列组，$g$ 越大读的 token 越旧（$t-g$），这就是对角波前的错相；
- 下一行是逻辑通道，四个列组各落一个 bank，每条箭头上的「1 字」就是 $W_b$ 个字节；
- 图上标不出的是这件事成立的条件：$\tau b=W_b$ 时列组正好占满一个字，$\gcd(s_\ell/W_b,N_b)=1$
  时四个列组必然落在四个不同通道；
- 不成立时两列会撞进同一通道，$\gamma=N_b/\gcd(m,N_b)>1$，冲突拍数按最忙的 bank 计。

**当对齐不成立时**。若 $\tau b$ 不是 $W_b$ 的整数倍（或 $\gcd(s_{\ell}/W_b,N_b)>1$，例如通道数
取了非 2 的幂的因子），同一拍的列组会撞进同一通道，$\gamma>1$。两种修法：

- **skew 布局**：把第 $j$ 列的数据整体偏移 $j$ 个 token，$a_{skew}(i,j)=a_0+\big((i+j)\bmod
  \ell\big)\tau b+(\text{列内偏移})$，用相位差换无冲突，代价是每列尾部多一段 padding，容量增加
  $W\tau b$ 字节；
- **只有地址算术的 skew**：如果通道是按地址译码的（本节开头的 $\mathrm{bank}(a)$），偏移量可以直接
  加在地址上，数据不动、容量不变——这正是「布局被阵列利用」而不是「布局需要被重排」的含义。

所以 bank 数要同时覆盖阵列需求和片外供给，但这个条件只约束带宽，**不要求 $N_b$、$N_{ch}$
和集群数彼此相等**：

$$
N_b \ge \max\left(\left\lceil \frac{(H+W)b}{W_b} \right\rceil,\
\left\lceil \frac{N_{ch}B_{ch}}{W_b} \right\rceil\right),
$$

上式右边分别是「阵列一拍的需求」和「片外能喂进来的上限」——前者不够则阵列空转，后者不够则
SRAM 先饱和。

### 4.2 对齐粒度与带宽，而不是对齐数量

连续串行布局（`[token, CH]`、NCHW 之类，读写都沿连续地址顺序进行）把通道维夹在中间，
一个 tile 的连续 span 会被切成碎片：burst 不满、bank 边界和 tile 边界错位、列组拿不到整字。
对采用列组 / 行组广播的脉动实现，可以把张量转换成 $[c/\tau,\ \ell,\ \tau]$，得到一个「通道化」
视图——每个逻辑块内部连续，块之间可以由各级地址译码独立调度：

| 层级 | 资源 | 每拍每个通道搬 | 索引 |
|------|------|----------------|------|
| 片外 | DRAM 通道（控制器） | 1 个 burst = $B_{tx}$ | $\mathrm{ch}(a)=\lfloor a/K\rfloor \bmod N_{ch}$ |
| 片上 | SRAM 逻辑通道（bank） | 1 个 bank 字 = $W_b$ | $\mathrm{bank}(a)=\lfloor a/W_b\rfloor \bmod N_b$ |
| 计算 | PE 列组 / 行组 | $\tau$ 个元素 | 列组 $\lfloor jb/W_b\rfloor$，行组 $\lfloor ib/W_b\rfloor$ |

这里要满足的是**粒度匹配与带宽匹配**：

$$
\tau\,b = W_b,
\qquad
W_b \mid B_{tx},
\qquad
N_{ch}B_{ch} \le N_bW_bP_p.
$$

前两条让 tile、bank 字和 DRAM 事务按整数块衔接；最后一条保证片上聚合带宽能承接片外供给。
$u_{col}=W/\tau$ 与 $u_{row}=H/\tau$ 分别是列组和行组数，它们描述计算需求，**不是对 $N_{ch}$
或 $N_b$ 的数量等式**。

32×32 阵列、$\tau=8$、fp16 时 $u_{col}=u_{row}=4$。一种方便的实现是取
$N_b=u_{col}+u_{row}=8$ 且 $N_{ch}=8$，把逻辑块 $p$ 硬连线到对应 bank 和 PE 组；这是一个
设计点，不是必要条件。更一般地，地址交错允许 DRAM 通道数与 bank 数不同，集群也可以按自己的
数据流采用另一组分块参数。

```d2
direction: down

orig: "连续串行布局\n[token, CH] / NCHW\n通道维夹在中间" {
  style.fill: transparent
  style.stroke: "#f472b6"
}
conv: "一次转换\n（或纯地址译码）" {
  style.fill: transparent
  style.stroke: "#f59e0b"
}
uni: 通道化布局 [c/τ, ℓ, τ] {
  style.fill: transparent
  style.stroke: "#0d9488"
  p: "逻辑块 p\nτ 个元素 = τb 字节\n块内连续"
}
targets: 三级映射（数量可不同） {
  grid-rows: 3
  grid-columns: 1
  grid-gap: 12
  style.fill: transparent
  style.stroke: "#94a3b8"
  dram: "DRAM 地址交错\nNch 个通道"
  bank: "SRAM 地址交错\nNb 个 bank"
  pe: "PE 列组 / 行组\n按数据流消费"
}

orig -> conv -> uni -> targets
```

**转换次数由布局兼容性决定**。入口处把连续串行布局重排成通道化布局，$Q_{conv}=2x$（第 7 节）；
如果后续算子的脉动实现都接受这套布局，中间就无需搬动，否则应在每个不兼容边界显式转换。如果通道
本来就是按地址译码的，转换还可以退化成地址位拼接，数据一次都不用搬。

总时间近似由片外传输和集群计算中较慢的一侧决定：

$$
T \approx \max\left(T_{mem},\ \frac{T_{cmp}}{P}\right),
\qquad
T_{mem} \approx \frac{Q_{agg}}{N_{ch}B_{ch}}.
$$

这里 $P$ 是集群数。只要粒度与带宽匹配，$N_{ch}$、$N_b$、$u_{col}+u_{row}$ 和 $P$ 就不必
彼此相等；多出的通道提供带宽余量，多出的集群提供算力余量。

### 4.3 通道化张量格式：减少不必要的转置

不存在脱离脉动实现的全局最优布局。每种阵列、每种数据流都可以选择自己的分块与地址生成方式；
工程上要做的是让相邻算子尽量**布局兼容**，这样中间张量就能保持不动。若强行让不兼容的算子共用
一套布局，损失的阵列效率可能比省下的转置更高。下面以 $[c/\tau,\ \ell,\ \tau]$ 为例，先固定一套
记号，后面全页通用：

| 记号 | 含义 | 记号 | 含义 |
|------|------|------|------|
| $c$ | 通道数（channels） | $b$ | 元素字节数 |
| $\tau$ | 一个 token 内并排的通道数（内层分块宽度，元素计） | $g=c/\tau$ | 通道组数 |
| $\ell$ | token 数（序列长度） | $h,w$ | 图像高、宽 |

把文本激活统一成

$$
[\,\underbrace{c/\tau}_{\text{组}},\ \underbrace{\ell}_{\text{token}},\ \underbrace{\tau}_{\text{连续}}\,]
\qquad\text{图像：}[\,c/\tau,\ h,\ w,\ \tau\,]
$$

行主序下三个步长：

$$
s_{\tau} = b,
\qquad
s_{\ell} = \tau\,b,
\qquad
s_{c} = \ell\,\tau\,b
$$

关键点是**最内层 $\tau$ 连续**：一个 token 的 $\tau$ 个通道是一条连续 span，长度

$$
x_{tok} = \tau\,b,
$$

一个通道组（$c/\tau$）的连续 span 是 $\ell\,\tau\,b$——这正好是一个 AXI 突发序列可以
整段搬的形状。

```d2
direction: down

t: "张量 [c/τ, ℓ, τ]" {
  grid-rows: 1
  grid-columns: 4
  style.fill: transparent
  style.stroke: "#0d9488"
  g0: "组 0\nℓ×τ\n连续"
  g1: "组 1\nℓ×τ\n连续"
  g2: "组 2\nℓ×τ\n连续"
  g3: "组 3\nℓ×τ\n连续"
}
b: "AXI 突发\nbeat = τ·b\n≤256 beats" {
  style.fill: transparent
  style.stroke: "#38bdf8"
}
s: "多 bank SRAM\nWb = τ·b\n跨 token 步长=1 bank" {
  style.fill: transparent
  style.stroke: "#f472b6"
}
a: "阵列\n按 token 流式喂入" {
  style.fill: transparent
  style.stroke: "#0d9488"
}

t.g0 -> b: "整段搬"
b -> s: "按 bank 落位"
s -> a: "H 行 + W 列广播"
```

**为什么它能解决 Q·Kᵀ 与 V 的「非连续」**。设 head dim 为 $d$、切分 $\tau$ 后共 $d/\tau$ 组：

- $Q[i,:]$、$K[j,:]$ 都是一条条 $d/\tau$ 个连续块，**读行是连续的**；
- Q·Kᵀ 需要的是 $K$ 的「列」，即固定通道、遍历 token——步长 $s_{\ell}=\tau b$，是**等步长规则
  访问**，不是随机访问；按本节开头的判据，$m=s_{\ell}/W_b=1$，$\gcd(1,N_b)=1$，**任意长度无
  bank 冲突**；
- $V$ 的取用方向与 $K$ 相同（沿 token），所以 $K$ 和 $V$ 可以共用同一个地址生成器，attention
  的两次矩阵乘之间不需要任何重排。

也就是说，「转置」从**数据移动**退化成了**地址算术**：阵列的对角线广播本来就要求在时间上错开
行列，只要步长是规则的，控制器就能自己走完，不需要真的把矩阵在 SRAM 里翻一遍。

**粒度对齐的一个 64 B 特例**。取 $\tau=32$ 且 $b=2$ B（fp16）时：

$$
x_{tok} = \tau b = 64\ \text{B}
= B_{tx}\ (\text{片外事务})
= W_b\ (\text{bank 宽}).
$$

此时 $W_b=B_{tx}$ 是 $W_b\mid B_{tx}$ 的特例，于是

$$
\mathrm{ch}(a) = \left\lfloor \frac{a}{64} \right\rfloor \bmod N_{ch},
\qquad
\mathrm{bank}(a) = \left\lfloor \frac{a}{64} \right\rfloor \bmod N_b.
$$

片内片外使用相同的 64 B 粒度，但模数 $N_{ch}$ 与 $N_b$ 仍可不同。int4 权重同样可以做到
64 B 对齐：$\tau=128$、$b=0.5$ B 时 $\tau b=64$ B。

**AXI 效率**。一段 $x$ 字节的连续 span，按最大 beat 数 $L_{max}$、beat 宽 $W_{beat}$ 切分：

$$
\eta_{axi} = \frac{x}{\left\lceil x/(L_{max}W_{beat})\right\rceil L_{max}W_{beat}},
$$

只有 $x$ 不是 $L_{max}W_{beat}$ 的整数倍时才有尾部浪费；这种通道化布局让 $x=\ell\tau b$
随 $\ell$ 线性增长且起点按 $\tau b$ 对齐，浪费只出现在最后一个 burst。

### 4.4 冲突有三种来源：组内、跨操作数与数量

「布局安排得当就不会冲突」只在一条通道上讲得通。把冲突周期拆开看，一拍撞在哪个 bank 上
有三个来源，各对应一个旋钮：

| 来源 | 长什么样 | 靠什么解 |
|---|---|---|
| 组内 | 同一个操作数一拍里的 $g$ 个字挤在同一 bank，$\gamma=g$ | 布局：让组步长与 $N_b$ 互质（`skewed` / 改 $\tau$） |
| 跨操作数 | ifmap、filter、ofmap 的窗口从同一个 bank 字起步，互相抢 | 基址相位差 `--sram-phase` |
| 数量 | 一拍不同字的总数超过 $N_bP_p$ | 加 bank 或加端口，排法再好在抽屉原理前也没用 |

`--sram-phase` 就是给第二条用的：它把第 $k$ 个操作数的基址整体后移 $k$ 个相位（单位是
bank 字），只挪 bank 打分地址，不动容量、命中率和 DRAM 流量。默认 `0`，与前几版数字一致。

四个面板各是上面一类：组内 4 个字挤一个 bank、跨操作数同相位叠成 2、错相位后各 1、
数量不够时怎么排都得 2 拍。

<figure class="fig">
  <img class="fig-light" src="../assets/sram-phase.svg" alt="四个面板各画一拍 8 个 bank 的落位：组内 4 个 ifmap 字全在 b0（γ=4）；跨操作数同相位时 ifmap 与 filter 各 4 字叠在 b0..b3（γ=2）；开 --sram-phase 4 后 filter 移到 b4..b7，各 1 字（γ=1）；数量面板 16 个字挂 8 个 bank，每列 2 字（γ=2）">
  <img class="fig-dark" src="../assets/sram-phase-dark.svg" alt="四个面板各画一拍 8 个 bank 的落位：组内 4 个 ifmap 字全在 b0（γ=4）；跨操作数同相位时 ifmap 与 filter 各 4 字叠在 b0..b3（γ=2）；开 --sram-phase 4 后 filter 移到 b4..b7，各 1 字（γ=1）；数量面板 16 个字挂 8 个 bank，每列 2 字（γ=2）">
</figure>

- 每格是一次 bank 字访问，一列是一个 bank；同一列叠了几格，这一拍就要几拍才读完，右上角的
  $\gamma$ 是最忙那一列的格数。
- 前两块是同一个「布局已经没问题」的前提：每个操作数内部都只占连续 4 个字，撞的是别的东西。
- 第三块只把 filter 整体右移 4 个字，就把 $\gamma$ 从 2 压到 1——这是 `--sram-phase` 能做的
  全部；第四块相位怎么挪都没用，因为总量超过了 bank 数。

同一配置（$M=128$、$N=K=512$、$32\times32$、fp16、8 通道、`channel` 布局、32 bank×16 B）
只改相位，三种数据流的冲突周期：

| 打分中的操作数 | `phase=0` | `phase=4` | `phase=8` |
|---|---|---|---|
| `ws`：ifmap + filter + ofmap | 40 960 | 40 960 | 40 960 |
| `os`：ifmap + filter | 34 752 | 34 496 | 34 240 |
| `ws-is`：filter | 0 | 0 | 0 |

- **`ws` 全平**：`channel` 布局的组步长是 $M$ 个字，$128 \bmod 32 = 0$，于是每个操作数自己
  就把 4 个字堆在同一个 bank 上（峰值 4/bank）。把 filter 挪到下一个 bank 只是换个地方堆，
  $\gamma$ 还是 4，相位帮不上忙——这是组内碰撞。
- **`os` 每档 −256**：这里撞的是跨操作数——ifmap 与 filter 的 4 字窗口同基址，挪开一个就
  少一轮排队。量级小，是因为剩下的冲突仍在组内。
- **`ws-is` 全 0**：两个操作数被钉在阵列里不参与打分，只剩 filter 的 4 个字分落 4 个 bank，
  没有对手可撞，相位也就无从发挥。
- 所以归零要三件事同时成立：组步长与 $N_b$ 互质、窗口不同相位、每拍字数不超过 $N_bP_p$。
  缺哪一条，就留下与它对应的那一份冲突——上表的三行正好各缺一条不同的。

复现命令（把 `--sram-phase` 换成 0 / 4 / 8，`--dataflow` 换成 `ws` / `os` / `ws-is`）：

```bash
tensorcore gemm --m 128 --n 512 --k 512 --height 32 --width 32 --datapath fp16 \
  --dataflow os --dram-channels 8 --sram-banks 32 --sram-bank-width 16 \
  --sram-phase 4 --layout channel
```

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

## 7 算子图：把转换压到边界

给每个算子一个「输入/输出布局」属性，边上的重排代价就是一次转置 pass 的花费：

$$
Q_{conv} = 2x,
\qquad
T_{conv} = \frac{2x}{B_{sram}}\,\gamma_{conv},
$$

$x$ 是被重排的张量字节数，因子 2 是「读出 + 写回」，$\gamma_{conv}$ 是第 4 节的冲突系数
（转置的典型情况：读行无冲突、写列步长 $m=C_{\ell}b/W_b$，$\gamma_{conv}=N_b/\gcd(m,N_b)$，
$C_{\ell}$ 是每行元素数）。

```d2
direction: down

raw: 布局不兼容：每个算子边界都要转一遍 {
  direction: right
  style.fill: transparent
  style.stroke: "#f472b6"

  q: "QKV 投影\n[A]→[B]" { width: 132 }
  s: "Attention\nscore" { width: 132 }
  p: "PV\n[A]→[B]" { width: 132 }
  o: "输出投影" { width: 132 }

  q -> s: "转置 2x" {
    style.stroke: "#f472b6"
    style.font-color: "#f472b6"
  }
  s -> p: "转置 2x" {
    style.stroke: "#f472b6"
    style.font-color: "#f472b6"
  }
  p -> o: "转置 2x" {
    style.stroke: "#f472b6"
    style.font-color: "#f472b6"
  }
}

uni: 布局兼容：转换压在图的两端 {
  direction: right
  style.fill: transparent
  style.stroke: "#0d9488"

  enter: "" {
    shape: circle
    width: 10
    height: 10
    style.fill: "#0d9488"
    style.stroke: "#0d9488"
  }
  q: "QKV 投影" { width: 132 }
  s: "Attention" { width: 132 }
  p: "PV" { width: 132 }
  o: "输出投影" { width: 132 }
  exit: "" {
    shape: circle
    width: 10
    height: 10
    style.fill: "#0d9488"
    style.stroke: "#0d9488"
  }

  enter -> q: "入口转置 2x"
  q -> s
  s -> p
  p -> o
  o -> exit: "出口转置 2x"
}

raw -> uni: "中间三次转置压成两端各一次"
```

图优化的形式化很简单：设算子 $v$ 的布局为 $l_v$、边 $e=(u,v)$ 的转换代价
$T_{conv}(l_u,l_v)$，则

$$
\min_{\{l_v\}} \sum_{v} T_{op}(v, l_v) + \sum_{e} T_{conv}(l_u, l_v)
$$

让所有算子使用同一格式相当于加一条硬约束 $l_v=L^\*$；只有当这套格式确实适合所有脉动实现时，
第二项才会整体消掉，只剩入口和出口两个转换点。一般情况下应保留不同 $l_v$ 的选择，由目标函数在
阵列效率 $T_{op}$ 与转换代价 $T_{conv}$ 之间权衡。对一层 MHA（$\ell$ 个 token、$d$ 维、$b$ 字节），
如果 QKV、Attention、PV 和输出投影的布局都兼容，省下的是

$$
3 \times 2x = 6\,\ell\,d\,b \ \text{字节}.
$$

按 $\ell=2048$、$d=2048$、$b=2$ B 算，$x=\ell d b=8.4$ MB，一层就要来回搬 50 MB——比这一层的
权重总量（$4d^2b\approx33.5$ MB）还多。真正值钱的是**兼容链路中的布局复用**，而不是全图统一本身。

**布局兼容性**不要求全图统一：转换不占一个独立步骤，它压在两个算子之间的边界上，每条边上
的代价按本节公式计费。优化目标是阵列效率与**转换次数**的加权和——当一条算子链路布局兼容时，
中间的边全部消掉，只剩入口和出口两次转换。

## 8 局限

- 已经**可实测**的是：片上 bank/端口冲突（逐拍打分）、布局重排的一次性搬运、集群复制
  与 split-K 归约流量。仍是**设计 + 公式**的是：PE 列组与 bank 的物理解码绑定、4.2 节的
  $\tau b=W_b$ 与 $W_b\mid B_{tx}$ 粒度对齐，以及 AXI 的读写切换与仲裁（4.3 节）。
- bank 打分只按「不同 bank 字」计数，不含 SRAM 行激活/预充电与刷新；三个操作数的**窗口
  大小与对齐**仍不建模——`--sram-phase` 只给基址一个相位差（4.4 节），窗口内部怎么摆、
  窗口之间会不会重叠都不在账上。ofmap 计入打分后冲突被放大：fp16 + `channel:8` +
  8 bank×16 B 从只计读时的 1.95 M 升到 4.04 M，这笔数现在可以按 4.4 节的三类来源分开归因。
- $T_{conv}$ 只计 SRAM 带宽，不计转换 pass 与计算的流水重叠；实际实现里转换通常是和上一层的
  写回重叠掉的，所以 $T_{conv}$ 更接近上界。
- 阵列侧的红利（广播、权重驻留）与逻辑通道数是耦合的：$H\times W$ 越大，$(H+W)b$ 需求越高，
  逻辑通道数要跟着涨，否则 SRAM 会先饱和——这一层反馈尚未建模。
