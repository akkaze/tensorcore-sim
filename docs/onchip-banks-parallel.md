# 多通道如何变成阵列的并行度

> 通道数不只是带宽参数：逻辑通道可以直接对应阵列列组，让通道并行变成同一拍的 MAC 并行，
> 对角波前不冲突也靠它。bank 的带宽账见[片上 SRAM](onchip-banks.md)。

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
的元素地址相差一个 token 步长 $s_{\ell}=\tau b$。把[SRAM bank](onchip-banks.md)那个判据用在波前上：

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
- **只有地址算术的 skew**：如果通道是按地址译码的（[SRAM bank](onchip-banks.md)里的 $\mathrm{bank}(a)$），偏移量可以直接
  加在地址上，数据不动、容量不变——这正是「布局被阵列利用」而不是「布局需要被重排」的含义。

所以 bank 数要同时覆盖阵列需求和片外供给，但这个条件只约束带宽，**不要求 $N_b$、$N_{ch}$
和集群数彼此相等**：

$$
N_b \ge \max\left(\left\lceil \frac{(H+W)b}{W_b} \right\rceil,\
\left\lceil \frac{N_{ch}B_{ch}}{W_b} \right\rceil\right),
$$

上式右边分别是「阵列一拍的需求」和「片外能喂进来的上限」——前者不够则阵列空转，后者不够则
SRAM 先饱和。
