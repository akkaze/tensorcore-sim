# 布局与 τ：谁决定什么

> `--layout` 的四档怎么把「并行量」变成地址，$\tau$ 为什么随操作数位宽变。
> 旋钮总表见[片上并行](onchip-parallelism.md)，bank 侧见[SRAM bank](onchip-banks.md)。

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
才保持不动（[算子图与局限](onchip-epilogue.md)），$\tau$ 或布局结构变化都需要显式重排。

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
