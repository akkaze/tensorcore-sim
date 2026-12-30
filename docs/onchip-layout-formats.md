# 通道化张量格式与冲突

> §4 的后半：通道化张量格式如何省掉转置，以及冲突的三种来源。前半见
> [片上 SRAM：bank 与相位](onchip-banks.md)。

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

