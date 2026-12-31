# 片上对齐粒度与带宽

> 本页只讲一件事：为什么决定供数的是对齐**粒度**（每拍多少字）而不是对齐**数量**
> （每拍多少路）。多通道布局怎么变成并行度见[片上 SRAM：bank 与相位](onchip-banks.md)，
> 通道化张量格式见[通道化张量格式](onchip-layout-formats.md)。
## 对齐粒度与带宽，而不是对齐数量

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

**转换次数由布局兼容性决定**。入口处把连续串行布局重排成通道化布局，$Q_{conv}=2x$（[算子图与局限](onchip-epilogue.md)）；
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


