# 张量布局与实现

> 本页讲三种分块地址生成（contiguous / channel / token / skewed）与它们的实现落点。
> 为什么需要多通道、通道数的收益见[多通道并行](memory-parallelism.md)与
> [通道数的收益与实测](memory-channels.md)。

## 张量布局：三种分块地址生成

布局不是图级的统一标准，而是**某个脉动实现的地址生成器**：列组广播、行组广播、对角波前
需要的连续向量不同，所以 `--layout` 直接选一种，而不是追求全图统一。

记元素在线性行主序里的编号 $e=rN+c$（$r$ 为 token 行，$c$ 为通道/列），元素宽度 $b$ 字节，
分块宽度 $\tau$ 由 SRAM bank 字宽派生（$\tau b=W_b$）。四种地址函数是：

**`contiguous`（默认）**：不做重排，通道完全由[交错粒度](memory-interleave.md)决定。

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

**通道仍然由地址低位决定**，与[元素到通道](memory-parallelism.md)完全一致：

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
还是按对角波前读；再看 $\tau b$ 是否等于 bank 字宽 $W_b$（粒度条件见[交错粒度](memory-interleave.md)）。

分块布局的代价是**入口一次重排**：从 `contiguous` 换到任何分块布局都要读一遍、写一遍，
即 $2\times$ 张量字节数，单独记在 `layout_conversion_bytes` / `layout_conversion_cycles`；
相邻算子若接受同一布局，中间张量保持不动，否则每个不兼容边界再付一次。实测数值见
[片上并行与张量布局](onchip-parallelism.md) 里同一配置下 `channel` / `token` / `skewed`
的冲突周期对比。

## 布局的实现

布局在语义上只有四档：`contiguous`（不重排）与 `channel` / `token` / `skewed` 三种分块。
$\tau$ 有三种来源：

- `contiguous` 的 $\tau$ 恒为 1，地址就是元素在线性序里的编号；
- 裸写 `channel` / `token` / `skewed` 时 $\tau$ 按操作数位宽派生
  $\tau_x = W_b / b_x$（$W_b$ 为 `--sram-bank-width`），保证 tile 填满一个 bank 字；
  混合精度下各操作数 $\tau$ 不同：16 B 字宽下 fp16 是 8、int4 是 32、fp32 是 4；
- `:<tau>` 显式固定，用于对照实验；`:0` 会被 CLI 直接拒绝。

重排是**逐元素一次算定**的：同一个元素永远得到同一地址，所以跨 burst 的行局部性不会失真，
也就没有「同一次读被拆成两段」的额外代价；代价集中在上面说的那一次入口重排上。


