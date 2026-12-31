# 多通道并行：元素到通道

> 本页只讲**片外**的一条链：元素怎么折成地址、地址怎么落到 DRAM 通道。张量布局见
> [张量布局与实现](memory-layouts.md)，另一种绑定见[layout 定通道](memory-bind.md)，
> 通道数的收益见[通道数的收益](memory-channels.md)，交错粒度见[交错粒度](memory-interleave.md)。
> 片上的 bank、集群与布局见[片上并行](onchip-parallelism.md)。

> **适用范围**：DRAM 通道数与交错粒度对三族都生效——三族共用同一个 DRAM 后端与同一组
> `--dram-*` 旋钮。张量布局（`--layout`）只属于脉动实现；片上 bank 也用于广播外积
> （`--sram-banks` 是行缓冲、列缓冲各自的 bank 数，`--buffer-layout` 决定一拍的两个
> 向量是否连续存放），MX 核仍只按容量记账。布局的三个算子名沿用脉动
> （ifmap / filter / ofmap），换成 MX 是 A / B / C，换成广播外积是 a / b / C。

这一页讲片外这一侧的两个旋钮：**DRAM 通道数（本模型里每通道一个控制器）** 与
**地址生成器（张量布局）**，以及它们串起来那条「元素 → 行 → 地址 → 通道」的链。

## 怎么用：旋钮与报告指标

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

## 模型：元素 → 地址 → 通道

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
变大，一旦超过一个 DRAM row 就退化成[交错粒度](memory-interleave.md)里那组实测。
