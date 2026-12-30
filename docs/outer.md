# 广播外积（`outer`）

> 本页讲 outer family：算什么、一拍做什么、算多少拍、性能怎么算。
> 三族对比见[三种架构总览](implementations.md)，与脉动阵列共用的访存后端见
> [设计](design.md)。

## 计算全景

每拍把一对列向量乘成一张 $R\times C$ 的秩 1 更新，直接累加进本地输出 tile：

$$
C[:, :]\mathrel{+}=\mathbf{a}\,\mathbf{b}^{\top},
\qquad C_{ij}\mathrel{+}=a_i\,b_j
$$

整个 $K$ 就是这张外积的发射序列，因此

$$
C_{ij}=\sum_{p=0}^{K-1}a_i^{(p)}b_j^{(p)}
$$

每个 PE 只和自己那一个累加器打交道，操作数不沿 PE 链传递。

<figure class="fig">
  <img class="fig-light" src="../assets/outer-array.svg" alt="广播外积阵列：A 的一列沿行广播、B 的一行沿列广播，R×C 个累加器同拍各做一次 FMA">
  <img class="fig-dark" src="../assets/outer-array-dark.svg" alt="广播外积阵列：A 的一列沿行广播、B 的一行沿列广播，R×C 个累加器同拍各做一次 FMA">
</figure>

| 参数 | 含义 |
|------|------|
| `rows = --height` | 输出 tile 行数；每个激活广播到 `cols` 个 PE |
| `cols = --width` | 输出 tile 列数；每个权重广播到 `rows` 个 PE |
| `pipe_regs = --pipe-regs` | 固定 MAC 结果延迟；0 是理想的同拍结果 |
| `--datapath` | 激活、权重、累加器位宽，同时决定源总线位宽和 DRAM 流量 |

## 组织方式：每拍做什么、做多少拍

一拍 = 一次外积：$R$ 个激活沿行广播（每个供该行 $C$ 个 MAC 使用），$C$ 个权重
沿列广播（每个供该列 $R$ 个 MAC 使用），$R\cdot C$ 个累加器同拍更新。这是
**行/列内的空间复用**：$R=C=32$ 时，1 份激活同拍供该行 32 个 MAC 使用、1 份
权重同拍供该列 32 个 MAC 使用；扇出等于另一维（激活 $C$、权重 $R$），不是跨拍
保留操作数的时间复用。

输出 tile 固定，$M,N$ 切成 $\lceil M/R\rceil\lceil N/C\rceil$ 个 tile，每个
tile 走完 $K$ 拍：

$$
T_{\text{issue}}=\left\lceil\frac{M}{R}\right\rceil
\left\lceil\frac{N}{C}\right\rceil K,\qquad
T_{\text{compute}}=T_{\text{issue}}-1+R_{\text{pipe}}
$$

所有 tile 可以背靠背发射，$R_{\text{pipe}}$ 只在最后一次发射之后支付一次，不乘
tile 数——这是它和脉动阵列最本质的区别：没有波前，也没有逐 tile 的注水/排空。

因此骨架里没有任何填充语句，只有两层 tile 循环套一个 $K$ 循环：

```c
for (m0 = 0; m0 < M; m0 += R)               // 输出 tile，M 方向
  for (n0 = 0; n0 < N; n0 += C) {           // 输出 tile，N 方向
    float acc[R][C] = {0};                  // 驻留：每个 PE 一个累加器
    for (k = 0; k < K; ++k) {               // 一拍一次外积，K 拍背靠背发射
        load a_col[R];                      // R 个激活，沿行广播给 C 个 PE
        load b_row[C];                      // C 个权重，沿列广播给 R 个 PE
        for (i = 0; i < R; ++i)
            for (j = 0; j < C; ++j)
                acc[i][j] += a_col[i] * b_row[j];   // 行内、列内的空间复用
    }
    store C[m0 : m0+R][n0 : n0+C];
  }
skip(R_pipe);                               // 固定延迟：整段只付一次，不乘 tile 数
```

两层 tile 循环的嵌套顺序随调度走，但都不影响周期：$K$ 循环的长度乘 tile 数就是
$T_{\text{issue}}$，剩下的只有最后那一笔固定延迟。

## 性能分析

峰值是每拍 $R\cdot C$ 次 MAC；尾 tile 的浪费进映射效率，固定延迟进计算利用率：

$$
\eta_{\text{map}}=\frac{\text{MACs}}{T_{\text{issue}}\cdot RC},\qquad
U_{\text{compute}}=\frac{\text{MACs}}{(T_{\text{compute}}+1)\cdot RC}
$$

源侧总线宽度由几何推出：激活 $R\,b_A$、权重 $C\,b_W$，扇出分别是 $C$ 与 $R$
（$R=C=32$ 时才恰好都是 32）。物理上行列总线可以走正交金属层、交叉点分层避让，
不需要级间重定时链；代价是长距离广播、时钟树和布线功耗。

模型边界：`outer` 是这一类结构的解析模型，假设发射 initiation interval 为 1、
每个在途上下文都有独立累加状态，不复刻具体指令、多线程端口和 RAW 冒险；
`pipe_regs=0` 是理想同拍结果，`pipe_regs=n` 才是流水线真实延迟。

## 访存侧

按输出 tile 记字节：一个 tile 读 $R\times K$ 的 A、$K\times C$ 的 B、写 $R\times C$ 的
结果，作为一次 DRAM 读和一次写交给与脉动阵列相同的 Ramulator 后端，
`--double-buffer` 决定读延迟是否与计算重叠。

这个口径有个直接后果：**片上缓冲不在模型里**。`--sram-kb` 从 1 KiB 改到 4 MiB，结果
一个字节都不变，所以下面的流量是「每个 tile 都重新从 DRAM 拉」的上界，不是加了行/
列缓冲之后的数。

### 一个 tile 读多少、一共读多少

$$
D^{\text{tile}}_{\text{read}}=R K\,b_a+K C\,b_w,
\qquad
D_{\text{write}}=M N\,b_{acc}
$$

tile 数是 $\lceil M/R\rceil\lceil N/C\rceil$，于是整个 GEMM 的读量

$$
D_{\text{read,total}}=
\left\lceil\frac{N}{C}\right\rceil MK\,b_a+
\left\lceil\frac{M}{R}\right\rceil KN\,b_w
$$

A 的行块被 $\lceil N/C\rceil$ 个 column tile 各读一遍，B 的列块被 $\lceil M/R\rceil$ 个
row tile 各读一遍。行列都驻留时下界只有

$$
D^{\min}_{\text{read}}=MK\,b_a+KN\,b_w
$$

$128^3$、$32\times32$、fp32 时前者 512 KiB、后者 128 KiB，正好差 4 倍。

### stall 为什么比 compute 长一个数量级

同一组参数（$128^3$、$32\times32$、fp32、默认单通道 DDR）：

| 配置 | 总周期 | compute | stall | 读 |
|------|--------|---------|-------|-----|
| 默认 | 51 509 | 2 047 | 49 462 | 512 KiB |
| `--sram-kb 1` / `4096` | 51 509 | 2 047 | 49 462 | 512 KiB |
| `--dram-channels 4` | 14 494 | 2 047 | 12 447 | 512 KiB |
| `--no-double-buffer` | 53 720 | 2 047 | 51 673 | 512 KiB |

三层原因叠起来：

1. **流量是下界的 4 倍**：上一节的公式，$4\times64+4\times64=512$ KiB；
2. **供需差 24 倍**：一拍一次外积要 $R+C=64$ 个元素，fp32 就是 256 B/拍，而这条 DDR
   实测只给 $524\,288/49\,462\approx 10.6$ B/拍，所以 stall/compute 恰好也是 24；
3. **单缓冲把延迟摊在每个 tile 上**：`--no-double-buffer` 多出 2 211 拍，约 16 个
   tile × 138 拍，这部分与带宽无关。

两条旁证：把通道开到 4，stall 掉到 12 447（≈1/4），说明瓶颈在带宽不在延迟；
$4\times4$ 阵列同尺寸读 4 MiB（tile 数 1024），印证流量随 tile 数线性涨。

### 补上行/列缓冲会怎样

A 的行块 $R\times K$ 与 B 的列块 $K\times C$ 各占一块 SRAM（$32\times128$ 的 fp32 共
32 KiB，默认 256 KiB 装得下），同一行块可服务所有 column tile、同一列块可服务所有
row tile，流量回到下界：

$$
D^{\text{buf}}_{\text{read}}=MK\,b_a+KN\,b_w
$$

stall 约为原来的 1/4（≈12 k 拍），但仍比 2 047 拍长 6 倍。因为算术强度只有
$RC/(R+C)=16$ MAC/元素 = 4 MAC/B，喂满 1024 MAC/拍需要 256 B/拍，单通道给不了；
补齐只能靠多通道或缩小阵列——这正是外积族「大阵列 + 高带宽」的定位。

### 形状怎么改 stall

把总读量和 compute 周期相除，$M$、$N$ 全部消掉：

$$
\frac{T_{\text{stall}}}{T_{\text{compute}}}
\approx\frac{(R+C)\,b}{B_{\text{dram}}}
$$

也就是说，**stall 与 compute 的比值只由 $R+C$ 和带宽决定，跟矩阵多大无关**：矩阵放大，
两边同倍增长，比值不动。$128^3$、fp32 实测的 2.7 / 11.3 / 24.2 对应 $R+C$ 为
8 / 32 / 64，按 10.6 B/拍折算正是 3.0 / 12.1 / 24.2。

推论有两半：阵列越大，算力按 $RC$ 涨、操作数需求只按 $R+C$ 涨，所以大阵列的 stall
**占比**更高；但绝对时间仍然是大阵列更快（4×4 486 773 拍、16×16 101 118 拍、
32×32 51 509 拍），因为 compute 掉得比 stall 快。想把比值压下来，只有加带宽或加缓冲，
加大阵列没有用。

一个边界：本节说的行/列缓冲是对模型的补法，不是现成旋钮。当前 family 只有
`--double-buffer` 一个访存选项，没有缓冲容量、没有 tile 复用；要量这一档收益，得按
上式手算，或者给引擎加一层 tile 级缓存。
