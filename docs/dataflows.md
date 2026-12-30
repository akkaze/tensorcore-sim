# 数据流与架构模板

> 本页讲每种数据流的阵列映射与驻留策略；总周期公式见[脉动阵列](systolic.md)，
> 骨架对应的周期表见[设计](design.md)。

> **适用范围**：这七种数据流都是**脉动阵列**的映射，`--dataflow` 也只属于
> `--impl systolic`。MX 与广播外积没有 fold：MX 的驻留由 `reuse` / `npe` 决定、
> $K$ 在输出 tile 内串行累加；广播外积每拍一次秩 1 更新，驻留不由数据流选，而由
> `--sram-kb` 的容量算出来（见[访存侧](outer.md)）。两者的每拍行为见
> [MX tensor core](mxcore.md) 与 [广播外积](outer.md)。

内置七种数据流。每种架构都是**参数化模板**：阵列尺寸、SRAM、元素位宽、带宽、
数据流都可以单独覆盖。

后面的阵列图都是矩阵：一个格子一个 PE，行 / 列就是阵列的 `m` / `n`，格内文字是
该单元驻留的数据；顶上那根箭头是每拍的流入方向，底部箭头是流出方向。

## 时序模型：fold、skew 与 demand

仿真不逐 PE 建模，而是按 SCALE-Sim 的方式为每种数据流生成三张 **demand 矩阵**
（ifmap / filter / ofmap）。看懂后面七个模板只需要三个概念：

- **fold**：阵列只有 $H\times W$，装不下整个算子，所以先按阵列尺寸把它切成块，尾块
  补零——切出来的每一块叫一个 fold，fold 之间串行。
- **skew**：$H$ 行 $W$ 列个 PE 不可能同拍拿到同一份数据（阵列边上每拍只灌得进一个
  元素），所以把注入时刻沿行列错开，让它们排成一条对角波前。
- **demand**：错开之后，「第 $t$ 拍、每个端口、送哪个元素」就成了一张表，一行一拍。
  这张表就是 demand 矩阵；模拟器照着它推进，每行查一次片上缓冲，缺了才发访存请求。

这一节把三者一次讲完，后面各节只标驻留差异。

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

<figure class="fig">
  <img class="fig-light" src="../assets/df-fold.svg" alt="os 的 fold：3×3 输出块按 2×2 阵列切成 4 块，同一 fold 的格子同色，右列与末行是补零格">
  <img class="fig-dark" src="../assets/df-fold-dark.svg" alt="os 的 fold：3×3 输出块按 2×2 阵列切成 4 块，同一 fold 的格子同色，右列与末行是补零格">
</figure>

- 4 个 fold 按 `f{行}{列}` 编号，与阵列的 `(r, c)` 不是一回事：`f01` 是「第 0 行
  fold、第 1 列 fold」；
- 2×2 阵列一次只装 4 个输出，所以 3×3 的算子要补到 4×4；
- 最右一列、最下一行是补零格，占拍数、不产生 MAC；
- 补零比例 `M'N'/(MN) = 16/9`，fold 越多尾块浪费越明显，这就是映射效率的来源。

### skew：对角波前

阵列边上每拍只灌得进一个元素，可 $H$ 行 $W$ 列个 PE 最终都要吃到数据，所以把注入
时刻沿行列错开：第 $r$ 行晚 $r$ 拍、第 $c$ 列晚 $c$ 拍，$r+c$ 相同的 PE 就落在同一
拍上工作。这就是 skew——把「同时到达」换成「沿对角线依次到达」，每一拍仍有一整条
对角线在干活。所以 $(r,c)$ 单元的输入时刻是

$$
t_{\text{in}}(r,c)=r+c
$$

下图把 $4\times4$ 阵列每格的首拍号写出来，同一条反对角线是一拍：

<figure class="fig">
  <img class="fig-light" src="../assets/df-skew.svg" alt="skew：4×4 阵列每格的首拍号 t = r + c，同一条反对角线同色、同拍启动">
  <img class="fig-dark" src="../assets/df-skew-dark.svg" alt="skew：4×4 阵列每格的首拍号 t = r + c，同一条反对角线同色、同拍启动">
</figure>

- 同一条反对角线 `r + c` 恒定，所以这些格同拍工作；
- 左上角 `t = 0` 先启动，右下角 `t = 6` 最后启动，两端相差 `H + W - 2`；
- 格内数字只是首拍号，同一格在后面还会继续收数据，直到这个 fold 排空。

这条式子与阵列是否正方形无关：$H\neq W$ 时波前照样斜，只是剖面从等边菱形变成梯形，
平台段只有 $|H-W|+1$ 拍、峰值并行度是 $\min(H,W)$。$6\times4$ 的阵列是这样：

<figure class="fig">
  <img class="fig-light" src="../assets/skew-rect.svg" alt="矩形阵列上的波前：6 列 × 4 行，格内是首拍号 r + c，中间三拍每拍 4 个 PE，两端按 1、2、3 递增再递减，共 9 拍">
  <img class="fig-dark" src="../assets/skew-rect-dark.svg" alt="矩形阵列上的波前：6 列 × 4 行，格内是首拍号 r + c，中间三拍每拍 4 个 PE，两端按 1、2、3 递增再递减，共 9 拍">
</figure>

- 波前长度依次是 $1,2,3,4,4,4,3,2,1$：平台段长 $|H-W|+1=3$ 拍，总拍数 $H+W-1=9$；
- 峰值并行度是 $\min(H,W)=4$，平均每拍干活的 PE 数是 $HW/(H+W-1)$——$6\times4$ 为
  $24/9\approx2.7$，$32\times8$ 为 6.6（占峰值 83%），$32\times32$ 只有 16.3（51%）；
- 所以「细长」在波前占空比上占便宜，代价落在 fold 数与端口对称性上：output tile 是
  $H\times W$，两个方向的 fold 与补零会一边倒。

### demand：一拍一行

**demand 是调度器交给阵列的「发货单」**：把 skew 之后的每个元素落在哪一拍、哪个端口
列成表，模拟器照着它一拍一行地推进——每行查一次片上缓冲，命中就进下一行，缺失才向
片外要数据。表的行是周期 $t$、列是阵列的行 / 列端口，$-1$ 表示该拍这个端口不需要数据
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

<figure class="fig">
  <img class="fig-light" src="../assets/df-demand.svg" alt="os 的 demand 矩阵：行是周期 t、列是 A/B/C 三组端口各 2 个，-1 是虚线表示的 bubble">
  <img class="fig-dark" src="../assets/df-demand-dark.svg" alt="os 的 demand 矩阵：行是周期 t、列是 A/B/C 三组端口各 2 个，-1 是虚线表示的 bubble">
</figure>

- 5 行就是 $R_{\text{os}} = K + H + W - 2 = 5$，末行下标 4 即 `compute_cycles`；
- 前 2 列是 ifmap 端口（对应阵列的行 $m$），中间 2 列是 filter 端口（列 $n$），
  后 2 列是 ofmap 端口；
- $-1$ 是 bubble：该拍该端口不需要数据，也就不发访存；
- 每个操作数从 $t = r + c$ 开始（行号加列号），斜着往下走，所以三张矩阵都是对角带状；
- 三张矩阵行数相同，把各 fold 拼起来就是 $T_{\text{compute}} = \sum_{f} R_f - 1$。

与 SCALE-Sim 报告同口径：$-1$ 的格子不计访存，每行未命中的 cache line 才合成一次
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

## 驻留与 DRAM 访问量

七个数据流的 compute 周期只差几千拍（见[结果](results.md)），柱子长短几乎全由等 DRAM
的那一段决定，而这一段的长短由「谁驻留、谁流过」定死。把三个操作数的字节数记作

$$
S_A=M K\,b_a,\qquad S_B=K N\,b_w,\qquad S_C=M N\,b_{acc}
$$

$b_a$、$b_w$、$b_{acc}$ 由[数据通路](datapath.md)规定（fp32 全是 4 B）。每个元素至少
读一次、输出至少写一次，于是有下界

$$
D_{\min}=S_A+S_B+S_C
$$

**无驻留时的访问量 = 下界 × 重读倍数。** 倍数来自阵列装不下算子：一个 fold 只有
$H\times W$ 个 PE，被流过的那一维每一折都要重来一遍。`ws`、`os`、`rs` 共用铺
$K\times N$ 或 $M\times N$ 的骨架，激活的复用被 $N$ 方向的 fold 打断，filter 在流过的
那一维里被阵列固定：

$$
D^{\text{base}}_{\text{read}}=
\left\lceil\frac{N}{W}\right\rceil S_A+S_B,
\qquad
D^{\text{base}}_{\text{write}}=S_C
$$

`is` 与 `as-os` 把两维换过来（铺 $K\times M$，$N$ 流过），被放大的就换成 filter：

$$
D^{\text{base}}_{\text{read}}=
\left\lceil\frac{M}{W}\right\rceil S_B+S_A
$$

**驻留做的事就是把被放大那一项压回 1。** 两个操作数都钉住（`ws-is`）时公式塌成
$D_{\min}$，读量不再随规模以外的任何东西变化。下表是 $128\times128\times128$、
$4\times4$ 阵列、16 KiB 缓冲、fp32 的实测（工作集 192 KiB，是缓冲的十二倍，重读全部
兑现）：

| 数据流 | 驻留 | 读 / KiB | 写 / KiB | 相对同骨架无驻留 |
|--------|------|----------|----------|------------------|
| `ws`    | 无 | 8448 | 64 | 1×（本骨架的 baseline）|
| `ws-os` | filter | 2112 | 64 | 1/4 |
| `ws-is` | filter + 激活 | 128 | 64 | 1/66 |
| `os`    | 无 | 2112 | 64 | 1×（本骨架的 baseline）|
| `rs`    | filter | 2112 | 64 | 1× |
| `is`    | 无 | 2112 | 64 | 1× |
| `as-os` | 激活 + 部分和 | 2112 | 64 | 1× |

写回恒为 64 KiB：输出只有一个，$K$ 累完写一次，驻留与否都不改它。

- `ws` 的 8448 KiB 是元素级公式（2112 KiB）的 4 倍：一条 line 装
  $B_{tx}/b_a=16$ 个元素，一次 fold 只取其中 $H=4$ 个，line 在 fold 之间留不住就要
  重取，倍数上界正好 $B_{tx}/(H b_a)=4$；
- `os` / `is` 没有这个倍数：`os` 的激活按整行 $K$ 个元素读，line 用满，$\lambda=1$；
  `is` 虽然一次只取 $W$ 个，但那些 line 在 fold 之间留得住，也是 $\lambda=1$；
- `ws-os` 回落到 2112 KiB，靠的不是「filter 少读一遍」——filter 在 `ws` 里本来就只读
  一次——而是 filter 不再占缓冲之后，激活那侧的 line 留住了，$\lambda$ 从 4 回到 1；
- 只有 `ws-is` 同时钉住两个算子，读量落到下界 $S_A+S_B=128$ KiB，相对 `ws` 是 66 倍；
- 规模一换结论会翻：工作集装得进缓冲时（$S_A+S_B\le$ SRAM），七个数据流读到同一个数
  $S_A+S_B$，驻留只剩 compute 周期的差别，没有流量收益。

这条读量 $Q=D_{\text{read}}+D_{\text{write}}$ 就是[片外那页](memory-parallelism.md)
带宽账里的分子，通道数要按它来配。

### 形状怎么改重读次数

重读次数不是常数，它就是「被复用那一维切了几折」，也就是 tile 数：

$$
\rho_A=\left\lceil\frac{N}{W}\right\rceil,
\qquad
\rho_B=\left\lceil\frac{M}{H}\right\rceil
$$

`ws`/`os` 把激活沿 $N$ 切成 $\lceil N/W\rceil$ 折，所以读量随 $W$ 走双曲线；`is`/`as-os`
反过来，随 $\lceil M/W\rceil$ 走。$128^3$、16 KiB、fp32 扫一遍方形阵列：

| 阵列 | `ws` 读 | `os` 读 | `is` 读 |
|------|---------|---------|---------|
| 4×4 | 8448 KiB | 2112 KiB | 2112 KiB |
| 8×8 | 2176 KiB | 1088 KiB | 1088 KiB |
| 16×16 | 576 KiB | 1024 KiB | 576 KiB |

$W$ 从 4 到 8，三种骨架都按公式减半。到 16×16 就分叉了：`ws`、`is` 继续减半到 576 KiB，
`os` 却只到 1024 KiB——公式给的是 576，说明 filter 那侧被挤出去、多读了一遍。所以
「$\lceil N/W\rceil$ 随 $W$ 反比下降」只在另一侧留得住时成立，而留不留得住不只取决于
工作集大小（同尺寸的 `is` 就没出现），还和遍历顺序有关。工程上的读法：

- 阵列长边加到「一个 tile 的两份操作数刚好装满缓冲」之前，收益是线性的；
- 过了这道线再加尺寸，只买到算力，买不到流量，甚至会把另一侧挤成重读；
- 想把两个方向都压住，就得同时加缓冲和加长边，单加一头只省一半。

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
