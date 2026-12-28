# 数据流与架构模板

> 本页讲每种数据流的阵列映射与驻留策略；总周期公式见[脉动阵列](systolic.md)，
> 骨架对应的周期表见[设计](design.md)。

> **适用范围**：这七种数据流都是**脉动阵列**的映射，`--dataflow` 也只属于
> `--impl systolic`。MX 与广播外积没有 fold，也没有可切的驻留对象——MX 的驻留由
> `reuse` / `npe` 决定、$K$ 在输出 tile 内串行累加；广播外积每拍一次秩 1 更新、
> 操作数不驻留。两者的每拍行为见 [MX tensor core](mxcore.md) 与
> [广播外积](outer.md)。

内置七种数据流。每种架构都是**参数化模板**：阵列尺寸、SRAM、元素位宽、带宽、
数据流都可以单独覆盖。

后面的阵列图都是矩阵：一个格子一个 PE，行 / 列就是阵列的 `m` / `n`，格内文字是
该单元驻留的数据。

## 时序模型：fold、skew 与 demand

仿真不逐 PE 建模，而是按 SCALE-Sim 的方式为每种数据流生成三张 **demand 矩阵**
（ifmap / filter / ofmap）。看懂后面七个模板只需要三个概念：**fold**（按阵列切
块）、**skew**（对角波前）、**demand**（一拍一行）。这一节一次讲完，后面各节只标
驻留差异。

### fold：把算子切成阵列大小的块

阵列只有 $H\times W$，整个算子装不下，先按阵列尺寸把「铺在阵列上的两维」切成
fold，尾块补零：

$$
F=\left\lceil\frac{M}{H}\right\rceil\left\lceil\frac{N}{W}\right\rceil,
\qquad
M'=H\left\lceil\frac{M}{H}\right\rceil,\qquad
N'=W\left\lceil\frac{N}{W}\right\rceil
$$

`os` 铺在阵列上的是 $M\times N$，上式就是它的 fold 数；`ws` 铺 $K\times N$、
`is` 铺 $K\times M$，把 $(M,N)$ 换成对应的两维即可。下图是 `os` 骨架：$3\times3$
的输出块按 $2\times2$ 阵列切成 4 个 fold，行、列各补到 4。

```d2
os: "os：3×3 输出块 → 4 个 2×2 fold，补零到 4×4" {
  grid-rows: 4
  grid-columns: 4
  c00: "C[0,0]\nf00"
  c01: "C[0,1]\nf00"
  c02: "C[0,2]\nf01"
  c03: "补零\nf01"
  c10: "C[1,0]\nf00"
  c11: "C[1,1]\nf00"
  c12: "C[1,2]\nf01"
  c13: "补零\nf01"
  c20: "C[2,0]\nf10"
  c21: "C[2,1]\nf10"
  c22: "C[2,2]\nf11"
  c23: "补零\nf11"
  c30: "补零\nf10"
  c31: "补零\nf10"
  c32: "补零\nf11"
  c33: "补零\nf11"
}
```

- 4 个 fold 按 `f{行}{列}` 编号，与阵列的 `(r, c)` 不是一回事：`f01` 是「第 0 行
  fold、第 1 列 fold」；
- 2×2 阵列一次只装 4 个输出，所以 3×3 的算子要补到 4×4；
- 最右一列、最下一行是补零格，占拍数、不产生 MAC；
- 补零比例 `M'N'/(MN) = 16/9`，fold 越多尾块浪费越明显，这就是映射效率的来源。

### skew：对角波前

行端口与列端口各延迟一拍注入，$i+j$ 相同的 PE 同拍工作，所以 $(r,c)$ 单元的输入
时刻是

$$
t_{\text{in}}(r,c)=r+c
$$

下图把 $4\times4$ 阵列每格的首拍号写出来，同一条反对角线是一拍：

```d2
pe: "4×4 阵列：格内是 PE 的首拍号 t = r + c" {
  grid-rows: 4
  grid-columns: 4
  a00: "0"
  a01: "1"
  a02: "2"
  a03: "3"
  a10: "1"
  a11: "2"
  a12: "3"
  a13: "4"
  a20: "2"
  a21: "3"
  a22: "4"
  a23: "5"
  a30: "3"
  a31: "4"
  a32: "5"
  a33: "6"
}
```

- 同一条反对角线 `r + c` 恒定，所以这些格同拍工作；
- 左上角 `t = 0` 先启动，右下角 `t = 6` 最后启动，两端相差 `H + W - 2`；
- 格内数字只是首拍号，同一格在后面还会继续收数据，直到这个 fold 排空。

### demand：一拍一行

三张矩阵的行是周期 $t$、列是阵列的行 / 列端口，`-1` 表示该拍这个端口不需要数据
（bubble）。一个 fold 的拍数就是矩阵行数：

$$
R_{\text{os}}=K+H+W-2,\qquad
R_{\text{ws}}=M+2H+W-2,\qquad
R_{\text{is}}=N+2H+W-2
$$

$$
T_{\text{compute}}=\sum_{f=1}^{F}R_f-1
$$

$H+W-2$ 是波前的注水与排空；`ws` / `is` 先把驻留的那个操作数装满阵列再流入另一
维，比 `os` 多付一份 $H$。以 `os`、$H=W=2$、$K=3$ 为例，行是周期、列是 A / B / C
各 2 个端口：

```d2
dm: "os demand：行 = 周期，列 = A 2 | B 2 | C 2，-1 = bubble" {
  grid-rows: 5
  grid-columns: 6
  r0c0: "A[0,0]"
  r0c1: "-1"
  r0c2: "B[0,0]"
  r0c3: "-1"
  r0c4: "-1"
  r0c5: "-1"
  r1c0: "A[1,0]"
  r1c1: "A[0,1]"
  r1c2: "B[1,0]"
  r1c3: "B[0,1]"
  r1c4: "-1"
  r1c5: "-1"
  r2c0: "A[2,0]"
  r2c1: "A[1,1]"
  r2c2: "B[2,0]"
  r2c3: "B[1,1]"
  r2c4: "C[0,0]"
  r2c5: "-1"
  r3c0: "-1"
  r3c1: "A[2,1]"
  r3c2: "-1"
  r3c3: "B[2,1]"
  r3c4: "C[1,0]"
  r3c5: "C[0,1]"
  r4c0: "-1"
  r4c1: "-1"
  r4c2: "-1"
  r4c3: "-1"
  r4c4: "-1"
  r4c5: "C[1,1]"
}
```

- 5 行就是 `R_{\text{os}} = K + H + W - 2 = 5`，末行下标 4 即 `compute_cycles`；
- 前 2 列是 ifmap 端口（对应阵列的行 `m`），中间 2 列是 filter 端口（列 `n`），
  后 2 列是 ofmap 端口；
- `-1` 是 bubble：该拍该端口不需要数据，也就不发访存；
- 每个操作数从 `t = 行号 + 列号` 开始，斜着往下走，所以三张矩阵都是对角带状；
- 三张矩阵行数相同，把各 fold 拼起来就是 `T_{\text{compute}} = \sum_f R_f - 1`。

与 SCALE-Sim 报告同口径：`-1` 的格子不计访存，每行未命中的 cache line 才合成一次
DRAM 请求，真正的时序由 Ramulator 逐拍给出。

七个数据流由「骨架 + 驻留」两部分组合而成：

| 数据流 | 骨架（折叠方式） | 驻留在阵列 | 说明 |
|--------|------------------|------------|------|
| `ws`   | 权重驻留：行沿 `K`、列沿 `N`，`M` 逐拍流过 | 无 | SCALE-Sim `ws` |
| `os`   | 输出驻留：行沿 `M`、列沿 `N`，`K` 逐拍流过 | 无 | SCALE-Sim `os` |
| `is`   | 输入驻留：行沿 `K`、列沿 `M`，`N` 逐拍流过 | 激活 | SCALE-Sim `is` |
| `ws-os`| 同 `ws` | filter | 权重不再逐 fold 重读 |
| `ws-is`| 同 `ws` | 激活 + filter | 两个算子各只读一次 |
| `as-os`| 同 `is` | 激活 + 部分和 | decode 映射 |
| `rs`   | 同 `os` | filter | Eyeriss 行驻留 |

`ws`/`os`/`is` 的周期数、SRAM 访问次数、映射效率与计算利用率与 SCALE-Sim 报告
逐项一致；其余四个是同一套骨架加上不同的驻留策略（被驻留的行只从 DRAM 读一次、
且不占片上缓冲容量），因此在工作集超过 SRAM 时 DRAM 流量明显更低。

## WS：权重驻留

每个 PE 在 `m` 内循环中固定一份权重，激活沿行向右流动，部分和沿列向下累积。
阵列行方向沿 `K`、列方向沿 `N`：

```d2
ws: "WS 阵列 3×3：每格驻留 w[k,n]" {
  grid-rows: 3
  grid-columns: 3
  p00: "w[0,0]"
  p01: "w[0,1]"
  p02: "w[0,2]"
  p10: "w[1,0]"
  p11: "w[1,1]"
  p12: "w[1,2]"
  p20: "w[2,0]"
  p21: "w[2,1]"
  p22: "w[2,2]"
}
```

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

```d2
os: "OS 阵列 3×3：每格驻留 acc[m,n]" {
  grid-rows: 3
  grid-columns: 3
  p00: "acc[0,0]"
  p01: "acc[0,1]"
  p02: "acc[0,2]"
  p10: "acc[1,0]"
  p11: "acc[1,1]"
  p12: "acc[1,2]"
  p20: "acc[2,0]"
  p21: "acc[2,1]"
  p22: "acc[2,2]"
}
```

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

```d2
is: "IS 阵列 3×3：每格驻留 a[k,m]" {
  grid-rows: 3
  grid-columns: 3
  p00: "a[0,0]"
  p01: "a[0,1]"
  p02: "a[0,2]"
  p10: "a[1,0]"
  p11: "a[1,1]"
  p12: "a[1,2]"
  p20: "a[2,0]"
  p21: "a[2,1]"
  p22: "a[2,2]"
}
```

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

## AS-OS：面向 LLM decode 的混合架构

沿用 `is` 骨架：行沿 `K`、列沿 `M`，每格驻留一份激活，并就地累加自己的部分和：

```d2
asos: "AS-OS 阵列 3×3：每格驻留 a[k,m] + acc" {
  grid-rows: 3
  grid-columns: 3
  p00: "a[0,0]·acc"
  p01: "a[0,1]·acc"
  p02: "a[0,2]·acc"
  p10: "a[1,0]·acc"
  p11: "a[1,1]·acc"
  p12: "a[1,2]·acc"
  p20: "a[2,0]·acc"
  p21: "a[2,1]·acc"
  p22: "a[2,2]·acc"
}
```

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

### 分块循环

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

### 广播

广播发生在 `broadcast` 那一行：`x_tile[kk]` 是一个标量，要同时进入 `B_M`
条乘加通道，信号流是「1 → `B_M`」的扇出，硬件上是一条广播总线或组播 NoC。

```d2
lanes: "MAC 通道 1×B_M：每 lane 驻留一个 acc" {
  grid-rows: 1
  grid-columns: 4
  l0: "lane 0\nacc[0] += w[0][kk]·x"
  l1: "lane 1\nacc[1] += w[1][kk]·x"
  l2: "…\n…"
  l3: "lane B_M-1\nacc[B_M-1] += w[B_M-1][kk]·x"
}
```

- 一条 lane 就是一个 MAC 通道，每拍只做一次乘加；
- `x_tile[kk]` 是标量，`w[j][kk]` 每 lane 各一份，`acc[j]` 在本 lane 内累加；
- lane 之间没有数据交换，`B_M` 条通道完全并行。

$$
\text{acc}[j]\mathrel{+}=w[j][kk]\cdot x[kk],\qquad j=0,\ldots,B_M-1
$$

口径展开到端口后，广播总线是一个 `1 → B_M` 的组播：一行是总线端口，一行是
MAC 通道，一行是累加器，三者按列对齐。

```d2
fan: "广播 3×B_M：总线端口 / MAC lane / acc，按列对齐" {
  grid-rows: 3
  grid-columns: 4
  b0: "总线端口 p0"
  b1: "总线端口 p1"
  b2: "…"
  b3: "总线端口 p{B_M-1}"
  l0: "MAC lane 0"
  l1: "MAC lane 1"
  l2: "…"
  l3: "MAC lane B_M-1"
  a0: "acc[0]"
  a1: "acc[1]"
  a2: "…"
  a3: "acc[B_M-1]"
}
```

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

```d2
wsos: "WS-OS 阵列 3×3：每格驻留 w[k,n] + acc" {
  grid-rows: 3
  grid-columns: 3
  p00: "w[0,0]·acc"
  p01: "w[0,1]·acc"
  p02: "w[0,2]·acc"
  p10: "w[1,0]·acc"
  p11: "w[1,1]·acc"
  p12: "w[1,2]·acc"
  p20: "w[2,0]·acc"
  p21: "w[2,1]·acc"
  p22: "w[2,2]·acc"
}
```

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

## 模板一览

| preset        | 数据流 | 阵列   | SRAM   | 数据通路 | B/cycle |
|---------------|--------|--------|--------|----------|---------|
| `scale-ws`    | ws     | 16x16  | 256KiB | fp32     | 64      |
| `scale-os`    | os     | 16x16  | 256KiB | fp32     | 64      |
| `scale-is`    | is     | 16x16  | 256KiB | fp32     | 64      |
| `llm-decode`  | as-os  | 32x16  | 512KiB | fp16     | 128     |
| `llm-mtp-decode` | as-os | 32x32 | 1MiB  | fp16     | 256     |
| `llm-prefill` | ws     | 32x32  | 1MiB   | fp16     | 256     |
| `eyeriss-rs`  | rs     | 12x14  | 108KiB | fp16     | 64      |
| `dual-stationary` | ws-is | 16x16 | 256KiB | fp16     | 128     |

```bash
# 模板 + 任意覆盖
tensorcore gemm --preset llm-decode --width 32 --sram-kb 1024 \
    --m 1 --n 4096 --k 4096

# MTP decode：token 数就是 M，省略 --m 时取模板默认值（4）
tensorcore gemm --preset llm-mtp-decode --n 4096 --k 4096
tensorcore gemm --preset llm-mtp-decode --m 8 --n 4096 --k 4096
```

自定义数据流名也接受：`ws`、`os`、`is`、`ws-os`（别名 `hybrid`、`wsos`）、
`as-os`（别名 `asos`、`is-os`）、`rs`（别名 `row`、`row-stationary`）、
`ws-is`（别名 `wsis`、`dual`）。
