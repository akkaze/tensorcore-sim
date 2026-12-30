# 多通道并行与张量布局

> 本页只讲**片外**：DRAM 通道数、交错粒度与张量在 DRAM 里的落位。片上的 bank、
> 集群与布局见[片上并行与张量布局](onchip-parallelism.md)。

> **适用范围**：DRAM 通道数与交错粒度对三族都生效——三族共用同一个 DRAM 后端与同一组
> `--dram-*` 旋钮。张量布局（`--layout`）只属于脉动实现；片上 bank 也用于广播外积
> （`--sram-banks` 是行缓冲、列缓冲各自的 bank 数，`--buffer-layout` 决定一拍的两个
> 向量是否连续存放），MX 核仍只按容量记账。布局的三个算子名沿用脉动
> （ifmap / filter / ofmap），换成 MX 是 A / B / C，换成广播外积是 a / b / C。

这一页讲片外这一侧的两个旋钮：**DRAM 通道数（本模型里每通道一个控制器）** 与
**地址生成器（张量布局）**。前面是旋钮、命令和该看哪几个指标，带宽账、交错粒度与实测
分析集中在页尾。

## 1 怎么用：旋钮与报告指标

| 旋钮 | 取值 | 打开后模型会多算什么 |
|------|------|----------------------|
| `--dram-channels` | 正整数，必须是 2 的幂；`0`（默认）沿用 YAML 里的 `controllers` 列表 | 复制 `controllers` 列表，即 $N_{ch}$ 个通道；它决定 `ch = ⌊a/K⌋ mod N_ch` 里的模数，聚合带宽变成 $B_{agg}=N_{ch}B_{ch}$ |
| `--dram-interleave-bits` | 整数（YAML 里是 `channel_mapper.interleave_bits`，默认 0） | 交错粒度 $i$：每通道连续块 $K=B_{tx}2^{i}$ 字节，同一通道的访问步长随之变成 $K N_{ch}$ |
| `--layout` | `contiguous`（别名 `seq` / `serial` / `row-major`）、`channel[:tau]`、`token[:tau]`、`skewed[:tau]`，默认 `contiguous` | 换地址生成器 $a(r,c)$，也就是决定同一拍的元素落在哪些 SRAM 行和哪些 DRAM 通道上；非 `contiguous` 另计一次入口重排 |

裸写分块名（`--layout channel`）时 $\tau$ 逐操作数派生 $\tau_x=W_b/b_x$（$W_b$ 为 `--sram-bank-width`），
保证 tile 填满一个 bank 字；写 `channel:8` 这样显式固定用于对照实验，`:0` 会被 CLI 直接拒绝。
`--dram-channels` / `--dram-interleave-bits` 与 `--layout` 是两件事：前者决定 `ch = ⌊a/K⌋ mod N_ch`
里的 $K$ 与 $N_{ch}$，后者决定 $a$。

一条可以直接复制的命令：

```bash
tensorcore gemm --m 128 --n 2048 --k 2048 --height 32 --width 32 \
  --dram-channels 16 --sram-banks 8 --sram-bank-width 16 --layout skewed
```

报告里只盯四个数：

| 指标 | 它验证什么 |
|------|------------|
| `stall_cycles` | 访存反压。加通道、缩小交错粒度后它应当显著下降；所有共享同一条片外带宽的集群也都会体现在这一列 |
| `channel read spread` | 各通道读字节数的最小..最大值（`… .. … B over N channels`）。**总量均匀 ≠ 时间并行**：即使显示每个通道读得一样多，也可能因为同一拍全压在一个通道上而变慢 |
| `layout_conversion_bytes` / `layout_conversion_cycles` | 布局的入口重排有没有被计费：应等于 $2\times$ 各操作数字节数，`contiguous` 时为 0 |
| `sram_bank_conflict_cycles` | 布局是否真的改变了逐拍访问：换 `--layout` 时它应当随访问模式变化（报告里打印为 `SRAM bank cycles` 那一行的 conflicted cycles） |

判断依据始终是冲突周期和总周期，而不是单看 spread。

## 2 模型：元素 → 地址 → 通道

两个环节决定了元素落在哪个通道：先由元素编号折出它所在的 line，再看这条 line 的地址落在
哪个通道上。五级串成一条链，每一级都只是一次函数运算：

<figure class="fig">
  <img class="fig-light" src="../assets/elem-addr-channel.svg" alt="元素到通道地址的五级链：元素 id e → 行号 L(e)=⌊e·b_e/B_tx⌋ → 一次 burst 连续 L 条 line、L×B_tx 字节 → 通道号 ch=⌊a/K⌋ mod N_ch → 通道内地址 a′ 把通道位挖掉；橙色两级与行/地址有关，蓝色两级与通道有关">
  <img class="fig-dark" src="../assets/elem-addr-channel-dark.svg" alt="元素到通道地址的五级链：元素 id e → 行号 L(e)=⌊e·b_e/B_tx⌋ → 一次 burst 连续 L 条 line、L×B_tx 字节 → 通道号 ch=⌊a/K⌋ mod N_ch → 通道内地址 a′ 把通道位挖掉；橙色两级与行/地址有关，蓝色两级与通道有关">
</figure>

- **元素 → 行**：每个操作数按稠密 id 编号，命中判断用
  $L(e)=\lfloor e\,b_e/B_{tx}\rfloor$ 折算成行号，$b_e$ 是该操作数的元素位宽（由
  datapath 决定），一条行就是一个 DRAM 事务。
- **行 → 物理地址**：片外地址按顺序分配，每次 miss 拿到一段**连续**的地址区间，
  长度正好是缺失行数 × $B_{tx}$。
- **地址 → 通道**：按 $K$ 字节切片在通道间轮转，$K=B_{tx}2^{i}$，
  $i$ 就是 YAML 里的 `interleave_bits`；通道内地址把通道位从中间挖掉再拼回去。

一次事务的字节数由 DRAM 标准决定：

$$
B_{tx} = \frac{S_{pf}\, W_{ch}}{8} = \frac{8 \times 64}{8} = 64\ \text{B}
$$

DDR4 的预取长度 $S_{pf}=8$、通道位宽 $W_{ch}=64$ bit，所以一个事务正好 64 B——和
缓存行对齐，一个事务不会跨通道，这让「行」和「通道」的关系非常干净。

把 $a$ 的位摊开就是这样：通道位夹在高位与 $K$ 字节窗口之间，进通道时把它们挖掉。

<figure class="fig">
  <img class="fig-light" src="../assets/addr-slice.svg" alt="地址低位的切分：高 7 bit 是通道内的行/列，中间 3 bit 由 ch = floor(a/K) mod N 选出通道，低 6 bit 是 K 字节窗口；通道内地址 a′ 把中间 3 bit 挖掉，高位移下来 3 位">
  <img class="fig-dark" src="../assets/addr-slice-dark.svg" alt="地址低位的切分：高 7 bit 是通道内的行/列，中间 3 bit 由 ch = floor(a/K) mod N 选出通道，低 6 bit 是 K 字节窗口；通道内地址 a′ 把中间 3 bit 挖掉，高位移下来 3 位">
</figure>

把这条映射摊开来看：连续的 $K$ 字节整段留在同一个通道里，下一段 $K$ 字节换到下一个通道，
走满 $N_{ch}$ 段后回到第一个通道。所以每个通道拿到的是「每 $K N_{ch}$ 字节出现一段 $K$ 字节」
的规则图案，$K$ 既是块长也是轮转周期。

<figure class="fig">
  <img class="fig-light" src="../assets/interleave-strip.svg" alt="按行轮转的交错：16 条 64 B 的 line 排成一条地址带，格内数字与底色都是它落进的通道。i=0、K=64 B 时通道号逐格 0,1,2,3 轮转，一圈 = K·N_ch = 256 B；i=2、K=256 B 时 4 条 line 一段、成块换通道，一圈 = 1 KiB">
  <img class="fig-dark" src="../assets/interleave-strip-dark.svg" alt="按行轮转的交错：16 条 64 B 的 line 排成一条地址带，格内数字与底色都是它落进的通道。i=0、K=64 B 时通道号逐格 0,1,2,3 轮转，一圈 = K·N_ch = 256 B；i=2、K=256 B 时 4 条 line 一段、成块换通道，一圈 = 1 KiB">
</figure>

$K$ 小（$i=0$，$K=B_{tx}$）时同通道的连续块短，很快轮转到下一个通道，一拍更容易摊到多个
通道上；$K$ 大（$i$ 增大，$K=B_{tx}2^{i}$）时同通道的连续块变长、同通道步长 $KN_{ch}$ 随之
变大，一旦超过一个 DRAM row 就退化成第 6 节那组实测。

### 另一种绑定：让 layout 直接定通道

上面那套是默认的 `--dram-bind interleave`：通道号是**地址的函数**，一次 miss 的连续
$N_{ch}$ 条 line 依次落进 $N_{ch}$ 个控制器。所以它不是单控制器时的权宜之计——只要通道多于
一个，它就是多通道下的地址解码方式。

`--dram-bind layout` 把因果反过来：**layout 先决定通道，地址再去适配**。每个 layout 组
（一次 issue 的那一段，例如 `channel` / `token` / `skewed` 切出来的一片）固定属于控制器
`group % N_ch`，并在这台控制器里拿到一段独占的地址，组内所有 line 的通道位因此完全相同。

<figure class="fig">
  <img class="fig-light" src="../assets/bind-slice.svg" alt="两种绑定的地址位切分对比：同样的 7 bit 高位、3 bit 通道位、6 bit line 内字节。interleave 下第 k 条和第 k+1 条 line 只有通道位从 000 变成 001；layout 下通道位两行都是 000，变的是高位（slab 期号从 0000000 变成 0000001）">
  <img class="fig-dark" src="../assets/bind-slice-dark.svg" alt="两种绑定的地址位切分对比：同样的 7 bit 高位、3 bit 通道位、6 bit line 内字节。interleave 下第 k 条和第 k+1 条 line 只有通道位从 000 变成 001；layout 下通道位两行都是 000，变的是高位（slab 期号从 0000000 变成 0000001）">
</figure>

两行对照着看：位段位置一样，变的那三位不一样。这不是巧合——slab 宽就是
$K=B_{tx}2^{i}$，所以 $c=\lfloor a/slab\rfloor \bmod N_{ch}$ 和按行轮转交错的
$ch$ 是同一位段上的同一次运算，**两条路共用一个解码函数**，差别只在谁决定这三位：
interleave 是地址先分配、通道号被算出来；layout 是通道先定、地址必须落进那个通道的 slab，
所以同一组的 line 在地址上可以不连续。

slab 宽由 $i$ 派生：脉动实现按阵列最长边把它抬到「一组正好落进一个 slab」（组内 line
连号，图上的 `期号` 就是 slab 轮次）；$i=0$ 时一条 line 一个 slab，也就是上图画的这种。

这条路的门槛写在配置校验里：必须是 blocked 布局（`channel` / `token` / `skewed`）、至少两个
通道，且不能再给 `--dram-interleave-bits`（slab 宽由它派生）。代价是布局变成形状专用的——
换一个不 block 的布局，「一组」就没法整段钉在一个通道上了。片上那层是同一套逻辑，只是把
$K$ 换成 bank 字宽 $W_b$。

## 3 张量布局：三种分块地址生成

布局不是图级的统一标准，而是**某个脉动实现的地址生成器**：列组广播、行组广播、对角波前
需要的连续向量不同，所以 `--layout` 直接选一种，而不是追求全图统一。

记元素在线性行主序里的编号 $e=rN+c$（$r$ 为 token 行，$c$ 为通道/列），元素宽度 $b$ 字节，
分块宽度 $\tau$ 由 SRAM bank 字宽派生（$\tau b=W_b$）。四种地址函数是：

**`contiguous`（默认）**：不做重排，通道完全由第 2 节的交错决定。

$$
a(r,c)=a_0+(rN+c)\,b
$$

**`channel`**：$[c/\tau,\ \ell,\ \tau]$。同一 token 的 $\tau$ 个相邻通道连续存放，
一个连续向量正好喂一个 PE 列组。

$$
a(r,c)=a_0+\big(\lfloor c/\tau\rfloor M+r\big)\,\tau b+(c\bmod\tau)\,b
$$

**`token`**：$[\ell/\tau,\ c,\ \tau]$。同一通道的 $\tau$ 个相邻 token 连续存放，
对应按行组广播的实现。

$$
a(r,c)=a_0+\big(\lfloor r/\tau\rfloor N+c\big)\,\tau b+(r\bmod\tau)\,b
$$

**`skewed`**：在 `channel` 基础上，把第 $g=\lfloor c/\tau\rfloor$ 个通道组整体的 token
相位旋转 $g$，让对角波前在每一拍读到不同组的同一相位，且不额外增加容量。

$$
a(r,c)=a_0+\Big(gM+\big((r+g)\bmod M\big)\Big)\,\tau b+(c\bmod\tau)\,b,
\qquad g=\lfloor c/\tau\rfloor
$$

三种分块都把被分的那一维补齐到 $\tau$ 的倍数（padding 计入容量、不参与计算），
所以元素到地址是**一一映射**，不会有两个元素抢同一地址。

**通道仍然由地址低位决定**，与第 2 节完全一致：

$$
\mathrm{ch}=\left\lfloor \frac{a}{K}\right\rfloor \bmod N_{ch}
$$

也就是说，布局并没有换掉「地址 → 通道」的规则，它换的是**哪些元素在同一拍被访问、因而
同时压在哪些通道上**。这就是为什么布局的收益必须体现在冲突周期和 DRAM 调度上，而不是
体现在总流量上。

以一个 4×4 矩阵、$\tau=2$ 为例（行 = token $r$、列 = 通道 $c$），格内数字是重排后的线性
地址下标 $\mathrm{permuted\ id}$，可以直接看出三种分块把哪些元素挤到了相邻地址：

<figure class="fig">
  <img class="fig-light" src="../assets/layout-permute.svg" alt="4×4 矩阵、τ=2 的 permuted id：contiguous 相邻 = 左右（同一行）；channel 相邻 = 上下（同一 c 组）；token 相邻 = 左右（同一 r 组）；skewed 同 channel，但每组起点错开 g 行；同色 4 个元素的地址连续">
  <img class="fig-dark" src="../assets/layout-permute-dark.svg" alt="4×4 矩阵、τ=2 的 permuted id：contiguous 相邻 = 左右（同一行）；channel 相邻 = 上下（同一 c 组）；token 相邻 = 左右（同一 r 组）；skewed 同 channel，但每组起点错开 g 行；同色 4 个元素的地址连续">
</figure>

三种分块与 `contiguous` 的差别不在通道公式（都还是 $\lfloor a/K\rfloor \bmod N_{ch}$），
而在**同一拍落到哪些地址**。要判断某个实现该用哪种，先看它的 PE 是按列组读、按行组读，
还是按对角波前读；再看 $\tau b$ 是否等于 bank 字宽 $W_b$（粒度条件见第 6 节）。

分块布局的代价是**入口一次重排**：从 `contiguous` 换到任何分块布局都要读一遍、写一遍，
即 $2\times$ 张量字节数，单独记在 `layout_conversion_bytes` / `layout_conversion_cycles`；
相邻算子若接受同一布局，中间张量保持不动，否则每个不兼容边界再付一次。实测数值见
[片上并行与张量布局](onchip-parallelism.md) 里同一配置下 `channel` / `token` / `skewed`
的冲突周期对比。

## 4 布局的实现

布局在语义上只有四档：`contiguous`（不重排）与 `channel` / `token` / `skewed` 三种分块。
$\tau$ 有三种来源：

- `contiguous` 的 $\tau$ 恒为 1，地址就是元素在线性序里的编号；
- 裸写 `channel` / `token` / `skewed` 时 $\tau$ 按操作数位宽派生
  $\tau_x = W_b / b_x$（$W_b$ 为 `--sram-bank-width`），保证 tile 填满一个 bank 字；
  混合精度下各操作数 $\tau$ 不同：16 B 字宽下 fp16 是 8、int4 是 32、fp32 是 4；
- `:<tau>` 显式固定，用于对照实验；`:0` 会被 CLI 直接拒绝。

重排是**逐元素一次算定**的：同一个元素永远得到同一地址，所以跨 burst 的行局部性不会失真，
也就没有「同一次读被拆成两段」的额外代价；代价集中在上面说的那一次入口重排上。

## 5 通道数的收益：带宽账与饱和点

### 5.1 从单通道实测到饱和通道数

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

### 5.2 通道多不等于调度能力多

上面的账把 $N_{ch}B_{ch}$ 当成能直接拿到的聚合带宽，这个前提值得单独说一句：**通道数
说的是引脚组数，控制器数说的是调度能力**，两者可以一对一，也可以十六对一。同样 16 组
引脚，配 1 个控制器和配 16 个控制器，能跑出来的带宽差一个数量级。

<figure class="fig">
  <img class="fig-light" src="../assets/channels-ctrls.svg" alt="左右两栏对比：左栏「1 个控制器 + 16 通道」，一个队列与一个发射口经一条总线扇出到 16 条通道，只有前 4 条涂色、其余 12 条灰掉；右栏「16 个控制器（每通道一个）」，16 条通道全部涂色且每条顶上挂一个队列小框，注解是 16 份面积功耗加一张路由互连">
  <img class="fig-dark" src="../assets/channels-ctrls-dark.svg" alt="左右两栏对比：左栏「1 个控制器 + 16 通道」，一个队列与一个发射口经一条总线扇出到 16 条通道，只有前 4 条涂色、其余 12 条灰掉；右栏「16 个控制器（每通道一个）」，16 条通道全部涂色且每条顶上挂一个队列小框，注解是 16 份面积功耗加一张路由互连">
</figure>

| | 16 通道 + 1 个控制器（左） | 16 通道 + 16 个控制器（右） |
|---|---|---|
| 请求队列 | 一条，所有通道的请求排在一起 | 每通道一条，互不排队 |
| 发射率 | 1 命令/拍，16 条通道分 | 每通道 1 命令/拍，合计 16 命令/拍 |
| 行状态 | 一套行缓冲，同时只开得了几行 | 16 套，各通道独立开行、独立命中 |
| 刷新 | 一刷新整段停 | 16 个定时器错峰，任一时刻只损失 1/16 |
| 队头阻塞 | 头一个请求不 ready，同队列后面的全等 | 只在单通道内部排队 |
| 按通道限流 | 做不到 | 可以给不同通道不同优先级 |
| 面积功耗 | 1 份 | 16 份，外加一张把请求路由到对应控制器的互连 |

差距可以用命令率估出来。一条 RD 搬 $B_{tx}=64$ B，1 命令/拍的发射口上限是

$$
B_{1ctl} = 1\ \text{命令/tCK}\times 64\ \text{B} = 64\ \text{B/tCK} \approx 77\ \text{GB/s}
$$

而单通道吃满要 13.6 B/tCK（前文实测值），$64/13.6 \approx 4.7$——**只算 RD 命令，一个
发射口也就喂满 4～5 条通道**；再把行未命中的 ACT、PRE 算进同样的命令槽，落到 2～4 条。
16 条通道挂在它后面，聚合带宽只有 1/8～1/4，加通道基本白加。

通道不是一条更宽的总线，而是 16 条彼此独立的总线。要让它们同时开动，队列、行状态、
刷新定时器都得各有一套，这正是右边那种配置贵的地方；左边省下的面积，代价是十几条通道
的引脚带宽停在纸面上。

本模型只有右边这一种结构：`--dram-channels N` 复制的是 YAML 里的 `controllers` 列表，
复制出来的每一条都自带队列与调度，也就是「一通道一控制器」。左边那种「一个控制器共享
多条通道」没有建模——`--dram-channels 1` 是把通道数降到 1，引脚带宽与调度结构一起变，
不能拿来模拟 16 通道挂在单控制器后面。所以本站所有通道数实测都是右图的收益；真实芯片
若采用左图，同样的引脚数只能兑现其中 1/8～1/4。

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
