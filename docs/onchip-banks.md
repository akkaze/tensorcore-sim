# 片上 SRAM：逻辑多通道与带宽账

> 本页讲一片 SRAM 怎么按地址切成 $N_b$ 个逻辑通道：映射、冲突判据、阵列需求与两级串联。
> 通道怎么变成阵列并行度见[多通道与阵列并行度](onchip-banks-parallel.md)，
> 对齐粒度见[对齐粒度与带宽](onchip-alignment.md)，通道化格式见
> [通道化张量格式](onchip-layout-formats.md)，冲突来源见[冲突的三种来源](onchip-conflicts.md)。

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
在[多通道与阵列并行度](onchip-banks-parallel.md)里给出，两者汇合到同一个 $8\times16$ B 配置，
片内再少就会先饱和，片内再多只是留余量。

**端口什么时候值得**：只有当 $P$ 路访问**必须落在同一个逻辑通道**时（例如同一个 bank 里的一行
要给两个 PE 组），加端口才有效；其余情况加通道更便宜（面积 ∝ $N_b$，而双端口面积约 ×2 且
功耗上升）。

> 通道并行怎么变成同一拍的 MAC 并行、对角波前为什么天然不冲突，见
> [多通道与阵列并行度](onchip-banks-parallel.md)；冲突的三类来源见
> [冲突的三种来源](onchip-conflicts.md)。
