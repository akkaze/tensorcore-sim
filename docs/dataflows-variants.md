# 数据流变体：WS、OS 与 IS

> 本页是三套基本骨架：权重驻留、输出驻留与输入驻留。在它们之上叠驻留的两种混合见
> [混合数据流](dataflows-hybrid.md)，时序模型见[数据流](dataflows.md)。

## WS：权重驻留

每个 PE 在 `m` 内循环中固定一份权重，激活沿行向右流动，部分和沿列向下累积。
阵列行方向沿 `K`、列方向沿 `N`：

<figure class="fig">
  <img class="fig-light" src="../assets/df-ws.svg" alt="WS 的 3×3 阵列：行沿 K、列沿 N，每格驻留一份权重 w[k,n]，激活沿行向右流、部分和沿列向下">
  <img class="fig-dark" src="../assets/df-ws-dark.svg" alt="WS 的 3×3 阵列：行沿 K、列沿 N，每格驻留一份权重 w[k,n]，激活沿行向右流、部分和沿列向下">
</figure>

- 行方向是 `K`、列方向是 `N`，格子 `(k, n)` 驻留 `w[k, n]`；
- `M` 逐拍流过，同一份权重在 `m` 内循环里复用，权重因此只按 fold 读一次；
- 部分和沿列向下流，一个 fold 结束时从列端口写出 `W` 个结果。

$$
F=\left\lceil\frac{K}{H}\right\rceil\left\lceil\frac{N}{W}\right\rceil,
\qquad
R_{\text{ws}}=M+2H+W-2
$$

权重 tile 在 `m` 内循环中保持驻留，激活流式读取。适合 `M` 较大的 prefill。

```c
for (k0 = 0; k0 < K; k0 += H)               // fold 的行
  for (n0 = 0; n0 < N; n0 += W) {           // fold 的列
    load w_tile[H][W];                      // 驻留：整个 m 循环内不动
    for (m = 0; m < M; ++m) {               // 激活逐拍流过
        load a_col[H] from DRAM;           // 每拍 H 个激活
        psum[W] += w_tile[k][n] * a_col[k]; // 部分和沿列向下累积
    }
    store C[m][n0 : n0+W];
  }
```

## OS：输出驻留

每个 PE 的累加器在 `k` 循环中原地累加，激活沿行、权重沿列广播进来。阵列行方向
沿 `M`、列方向沿 `N`：

<figure class="fig">
  <img class="fig-light" src="../assets/df-os.svg" alt="OS 的 3×3 阵列：行沿 M、列沿 N，每格驻留一个累加器 acc[m,n]，A 的列与 B 的行每拍流入">
  <img class="fig-dark" src="../assets/df-os-dark.svg" alt="OS 的 3×3 阵列：行沿 M、列沿 N，每格驻留一个累加器 acc[m,n]，A 的列与 B 的行每拍流入">
</figure>

- 行方向是 `M`、列方向是 `N`，格子 `(m, n)` 驻留 `acc[m, n]`；
- `K` 逐拍流过，每个 PE 在自己那一格上原地累加，部分和不出阵列；
- 一个 fold 结束时才把整块 `acc` 写出，所以中间没有 partial-sum 往返。

$$
F=\left\lceil\frac{M}{H}\right\rceil\left\lceil\frac{N}{W}\right\rceil,
\qquad
R_{\text{os}}=K+H+W-2
$$

部分和在阵列中跨 K 分块累加，A/B 均流式读取。

```c
for (m0 = 0; m0 < M; m0 += H)               // fold 的行
  for (n0 = 0; n0 < N; n0 += W) {           // fold 的列
    float acc[H][W] = {0};                  // 驻留：跨 k 循环的累加器
    for (k = 0; k < K; ++k) {               // 两个操作数都流过
        load a_col[H], b_row[W];
        acc[i][j] += a_col[i] * b_row[j];   // 原地累加，不出阵列
    }
    store C[m0 : m0+H][n0 : n0+W];
  }
```

## IS：输入驻留

每个 PE 固定一份激活，权重自右向左流过阵列。阵列行方向沿 `K`、列方向沿 `M`：

<figure class="fig">
  <img class="fig-light" src="../assets/df-is.svg" alt="IS 的 3×3 阵列：行沿 K、列沿 M，每格驻留一份激活 a[k,m]，权重自右向左流过，部分和沿行向右传出">
  <img class="fig-dark" src="../assets/df-is-dark.svg" alt="IS 的 3×3 阵列：行沿 K、列沿 M，每格驻留一份激活 a[k,m]，权重自右向左流过，部分和沿行向右传出">
</figure>

- 行方向是 `K`、列方向是 `M`，格子 `(k, m)` 驻留 `a[k, m]`；
- `N` 逐拍流过，激活在 `n` 内循环中复用，权重沿行自右向左流；
- 每个 PE 固定一份激活，权重的读次数按 `N` 摊薄。

$$
F=\left\lceil\frac{K}{H}\right\rceil\left\lceil\frac{M}{W}\right\rceil,
\qquad
R_{\text{is}}=N+2H+W-2
$$

激活 tile 在 `n` 内循环中复用，权重流式读取。

```c
for (k0 = 0; k0 < K; k0 += H)               // fold 的行
  for (m0 = 0; m0 < M; m0 += W) {           // fold 的列
    load a_tile[H][W];                      // 驻留：整个 n 循环内不动
    for (n = 0; n < N; ++n) {               // 权重逐拍流过
        load b_col[H];
        psum[m] += a_tile[k][m] * b_col[k]; // 沿行向右传
    }
    store C[m0 : m0+W][n];
  }
```
