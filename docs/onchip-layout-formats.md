# 通道化张量格式与冲突

> §4 的后半：通道化张量格式如何省掉转置，以及冲突的三种来源。前半见
> [片上 SRAM：bank 与相位](onchip-banks.md)。

> 冲突的三种来源与对策边界见[冲突的三种来源](onchip-conflicts.md)。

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

> 通道化张量格式怎么减少不必要的转置见[通道化张量格式](onchip-layout-formats.md)。
