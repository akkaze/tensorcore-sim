# 实测：地址生成器

> 三种布局在同一组配置下的 bank 冲突周期与总周期，以及它们为什么只差在冲突这一段。
> 布局本身的含义见[布局与 τ](onchip-layout.md)，屋顶线见[片上 Roofline](onchip-roofline.md)。

同一 16 通道、单集群、8 bank×16 B、fp32、自动 $\tau$ 配置下，三种地址生成器的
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
  所有数据流下都最优。这里的冲突绝对值也暴露了[算子图与局限](onchip-epilogue.md)里的操作数基址限制。
