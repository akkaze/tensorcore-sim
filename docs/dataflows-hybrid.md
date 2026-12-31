# 混合数据流：AS-OS 与 WS-OS

> 在 `is` / `ws` 骨架上再叠驻留的两种混合：AS-OS 面向 decode，WS-OS 面向连续批处理。
> 三套基本骨架见[数据流变体](dataflows-variants.md)。

## AS-OS：面向 LLM decode 的混合架构

沿用 `is` 骨架：行沿 `K`、列沿 `M`，每格驻留一份激活，并就地累加自己的部分和：

<figure class="fig">
  <img class="fig-light" src="../assets/df-asos.svg" alt="AS-OS 的 3×3 阵列：行沿 K、列沿 M，每格驻留一份激活 a[k,m] 并在格内原地累加 acc">
  <img class="fig-dark" src="../assets/df-asos-dark.svg" alt="AS-OS 的 3×3 阵列：行沿 K、列沿 M，每格驻留一份激活 a[k,m] 并在格内原地累加 acc">
</figure>

- 骨架同 `is`：行是 `K`、列是 `M`，格子 `(k, m)` 同时驻留 `a[k, m]` 和它的累加器；
- 激活整个 `n` 循环不动，权重逐拍流过，每个 `(k, n)` 只读一次；
- `acc` 跨 `k0` 存活，输出在 K 累完之后才写一次。

$$
F=\left\lceil\frac{K}{H}\right\rceil\left\lceil\frac{M}{W}\right\rceil,
\qquad
R_{\text{as-os}}=N+2H+W-2
$$

调度顺序为 `(k, n, m)`：

1. 激活 tile 在阵列中固定，整个 `n` 循环内复用；
2. 权重从 DRAM 流过，每个 `(k, n)` 只读一次；
3. 部分和留在阵列的累加器里，K 方向全部累完才写出一次输出，不走 partial-sum
   读-改-写。

这正是 decode 场景的关键：`M = 1`（或很小）、`K` 与 `N` 很大，瓶颈是权重带宽，
激活值很小、应当常驻，输出必须原地累加。MTP（multi-token prediction）decode 就是
把 `M` 取成一步要预测的 token 数，对应 `llm-mtp-decode` 模板（默认 4 个 token）。

## 分块循环

设 `M` 按 `B_M` 分块（对应 `B_M` 个 PE 或 `B_M` 行累加器），`K` 按 `B_K` 分块：

```c
for (m0 = 0; m0 < M; m0 += BM) {            // 输出 tile
    float acc[BM] = {0};                    // OS：累加器驻留寄存器
    for (k0 = 0; k0 < K; k0 += BK) {
        load x_tile[BK]  from SRAM;         // AS：x 已在 SRAM，只读一次
        load w_tile[BM][BK] stream;         // 权重流式
        broadcast x_tile to BM lanes;       // ★ 广播
        for (kk = 0; kk < BK; ++kk)
            for (j = 0; j < BM; ++j)
                acc[j] += w_tile[j][kk] * x_tile[kk];
    }
    store y[m0 : m0+BM] = acc;
}
```

`acc[]` 跨 `k0` 循环存活，因此 K 分块不产生 partial-sum 往返。模拟器里的
`as-os` 采用输入驻留骨架：阵列行方向沿 `K` 折叠、列方向沿 `M` 折叠，`N` 个
filter 逐拍流过，因此 `B_K` 就是阵列高度，不需要按 SRAM 预算再切一次。

## 广播

广播发生在 `broadcast` 那一行：`x_tile[kk]` 是一个标量，要同时进入 `B_M`
条乘加通道，信号流是「1 → `B_M`」的扇出，硬件上是一条广播总线或组播 NoC。

<figure class="fig">
  <img class="fig-light" src="../assets/df-lanes.svg" alt="一条广播总线喂 B_M 条 MAC 通道：每条 lane 驻留一个 acc，lane 之间不交换数据">
  <img class="fig-dark" src="../assets/df-lanes-dark.svg" alt="一条广播总线喂 B_M 条 MAC 通道：每条 lane 驻留一个 acc，lane 之间不交换数据">
</figure>

- 一条 lane 就是一个 MAC 通道，每拍只做一次乘加；
- `x_tile[kk]` 是标量，`w[j][kk]` 每 lane 各一份，`acc[j]` 在本 lane 内累加；
- lane 之间没有数据交换，`B_M` 条通道完全并行。

$$
\text{acc}[j]\mathrel{+}=w[j][kk]\cdot x[kk],\qquad j=0,\ldots,B_M-1
$$

口径展开到端口后，广播总线是一个 `1 → B_M` 的组播：一行是总线端口，一行是
MAC 通道，一行是累加器，三者按列对齐。

<figure class="fig">
  <img class="fig-light" src="../assets/df-fan.svg" alt="广播的端口展开：总线端口、MAC lane、累加器三行按列对齐，1 份数据扇出到 B_M 个端口">
  <img class="fig-dark" src="../assets/df-fan-dark.svg" alt="广播的端口展开：总线端口、MAC lane、累加器三行按列对齐，1 份数据扇出到 B_M 个端口">
</figure>

- 三行按列对齐：第 j 列是「总线端口 → MAC lane → 累加器」这一条通道；
- 总线上只有 1 份数据，扇出到 `B_M` 个端口，写带宽不随 `B_M` 增长；
- 累加器那一行是跨 `kk` 的循环依赖，其余两行每拍换新值。

$$
b_j[kk]=x[kk]\qquad(j=0,\ldots,B_M-1),
\qquad
\text{acc}[j]\mathrel{+}=w[j][kk]\cdot b_j[kk]
$$

## WS-OS：权重驻留 + 输出驻留

权重在 `m` 循环开始时取一次并固定在每个 PE 内，激活沿行广播，累加器原地累加。
阵列行方向沿 `K`、列方向沿 `N`：

<figure class="fig">
  <img class="fig-light" src="../assets/df-wsos.svg" alt="WS-OS 的 3×3 阵列：行沿 K、列沿 N，每格同时驻留权重 w[k,n] 与累加器 acc，激活沿行广播">
  <img class="fig-dark" src="../assets/df-wsos-dark.svg" alt="WS-OS 的 3×3 阵列：行沿 K、列沿 N，每格同时驻留权重 w[k,n] 与累加器 acc，激活沿行广播">
</figure>

- 行方向是 `K`、列方向是 `N`，格子 `(k, n)` 同时驻留 `w[k, n]` 与累加器；
- 权重在 `m` 循环开始时取一次，`m` 内循环中不动，激活逐拍流入；
- 两个驻留叠加后，`w` 与 `acc` 都不再占用 fold 之间的重读。

$$
F=\left\lceil\frac{K}{H}\right\rceil\left\lceil\frac{N}{W}\right\rceil,
\qquad
R_{\text{ws-os}}=M+2H+W-2
$$

调度顺序为 `(n, k, m)`：权重 tile 在 `m` 循环开始时取一次，`m` 内循环中固定在 PE。
适合连续批处理（continuous batching）等 `M > 1` 的场景。

```c
for (n0 = 0; n0 < N; n0 += W)               // 调度顺序 (n, k, m)
  for (k0 = 0; k0 < K; k0 += H) {
    load w_tile[H][W];                      // 驻留：m 循环内固定
    for (m = 0; m < M; ++m) {
        broadcast a_col[H];                 // 激活沿行广播
        acc[n] += w_tile[k][n] * a_col[k];  // 累加器驻留，原地更新
    }
  }
store C;                                    // 循环外只写回一次
```

四段骨架的差别只在「谁驻留、谁在哪个循环里流过」，嵌套顺序随调度顺序走；
AS-OS 一节的分块循环是同一套写法的展开版，另外带了 `k0` 分块。
