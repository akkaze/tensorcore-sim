# MX tensor core（`mxcore`）

> 本页讲 mxcore family：算什么、一拍做什么、算多少拍、性能怎么算。
> MX 格式与元素类型见[数据通路与混合精度](datapath.md)，三族对比见
> [三种架构总览](implementations.md)；访存模型见[访存与缓冲](mxcore-memory.md)，
> 实测与判据见[实测与判据](mxcore-results.md)。

## 计算全景

一次点积 = 一个 MX block 的 $V$ 个元素相乘相加，块内元素共享一个 `E8M0` 指数：

$$
y_j=\sum_{e=0}^{V-1}s_A\,a_e\cdot s_B\,b_{j,e},
\qquad
C[R,N_{PE}]\mathrel{+}=A[R,K]\cdot B[K,N_{PE}]
$$

也就是说 `C` 被切成 $M/R_{\text{reuse}}\times N/N_{PE}$ 个输出 tile，每个 tile
内部再沿 $K$ 累加，累加器是 FP32。

| 参数 | 含义 |
|------|------|
| `vector_size` | 一次点积的元素个数，等于一个 MX block |
| `npe` | 并行点积单元数，等于输出 tile 列宽 |
| `reuse` | A 行复用因子，等于输出缓冲槽位数 |
| `pipe_regs` | 弹性流水线输入级数，构成每个 tile 的填充代价 |

一个 PE 就是一拍的完整数据通路：$V$ 路乘法之后是加法树，结果进 FP32 累加器，
没到最后一个 inner tile 就经输出缓冲回灌，到了才舍入写出。

<figure class="fig">
  <img class="fig-light" src="../assets/mx-pe.svg" alt="MX PE 数据通路：乘法器 → 对齐移位 → 加法树 → FP32 累加器（operand_d 回灌）→ 归一化与舍入">
  <img class="fig-dark" src="../assets/mx-pe-dark.svg" alt="MX PE 数据通路：乘法器 → 对齐移位 → 加法树 → FP32 累加器（operand_d 回灌）→ 归一化与舍入">
</figure>

$N_{PE}$ 个这样的 PE 并排，共用一份 A、各吃一列 B，一拍的 $V\cdot N_{PE}\cdot p$
次 MAC 就同时退休：

<figure class="fig">
  <img class="fig-light" src="../assets/mx-array.svg" alt="MX 阵列层：NPE 个 PE 共用一条操作数总线，每拍各出一个 dot_out">
  <img class="fig-dark" src="../assets/mx-array-dark.svg" alt="MX 阵列层：NPE 个 PE 共用一条操作数总线，每拍各出一个 dot_out">
</figure>

元素格式与 block 大小不在这里：它们是 datapath 与 memory 的参数
（`--mx-format` / `--block-size` / `--no-quantize`），三族共用。MX 核只是按内存配置
的线宽决定一拍搬几个元素——这正是「格式与架构正交」：
同一份 fp4 数据，mxcore、脉动阵列与广播外积算出来的都是 4 bit + 每 block 一个缩放
字节。

## 组织方式：每拍做什么、做多少拍

一拍 = 一个 transport beat：$V$ 个激活和 $V\times N_{PE}$ 个权重流过，退休
$V\cdot N_{PE}\cdot p$ 次 MAC（$p$ 是打包因子，FP4 两个元素挤一条 8 bit 通道，
所以 $p=2$；FP6 按 1 元素 1 字节，$p=1$）。每个 tile 需要

$$
A_{\text{row}}=\left\lceil\frac{M}{R_{\text{reuse}}}\right\rceil,\quad
B_{\text{col}}=\left\lceil\frac{N}{N_{PE}}\right\rceil,\quad
I=\left\lceil\frac{K\cdot R_{\text{reuse}}}{V\cdot p}\right\rceil
$$

个 beat，外加弹性流水线的填充与每 tile 固定开销：

$$
T_{\text{compute}}=A_{\text{row}}B_{\text{col}}
\left(I+R_{\text{pipe}}+O_{\text{tile}}\right)-1
$$

`tile_overhead` 默认 0，需要吸收不建模的每 tile 代价时才设成正数；
`pipe_regs` 是每个 tile 都要重付一次的填充，这一点和脉动阵列的波前不同。

这套「行块驻留 + 权重逐拍流过」的骨架展开就是：

```c
for (m0 = 0; m0 < M; m0 += R_reuse) {           // 输出 tile 的行块
    load a_rows[R_reuse][K];                    // 驻留：整个 n 循环内只读一次
    for (n0 = 0; n0 < N; n0 += N_PE) {          // 输出 tile 的列块
        float acc[R_reuse][N_PE] = {0};
        for (i = 0; i < R_pipe; ++i) skip();    // 填充：每个 tile 重付一次
        int k0 = 0;
        for (i = 0; i < I; ++i) {               // 有效拍：I = ⌈K·R_reuse / (V·p)⌉
            load w_beat[V][N_PE] stream;        // 权重逐拍流过，不驻留
            load sA[V/32], sB[V/32][N_PE];      // E8M0：每 32 元素共享一个缩放
            for (kk = 0; kk < V; ++kk)          // 一拍覆盖 V·p 个 K 位置
                for (r = 0; r < R_reuse; ++r)
                    for (j = 0; j < N_PE; ++j)
                        acc[r][j] += deq(a_rows[r][k0 + kk], sA)
                                   * deq(w_beat[kk][j], sB);
            k0 += V * p;                        // FP4 时 p = 2，一拍吃两个
        }
        for (i = 0; i < O_tile; ++i) skip();    // 每 tile 固定开销（默认 0）
        store C[m0 : m0+R_reuse][n0 : n0+N_PE];
    }
}
```

行块一旦驻留就跨整个 `n` 循环复用，所以 A 的读取量只随 $\lceil M/R_{\text{reuse}}\rceil$ 增长；
权重每拍重读一遍，这是 MX 与脉动 `ws` 唯一的复用差别。

## 性能分析

峰值是 $V\cdot N_{PE}\cdot p$：一个 beat 吃进 $p$ 个打包点积，所以同尺寸下 FP4
的峰值是 FP8 的两倍。整除时 $\text{MACs}=A_{\text{row}}B_{\text{col}}I\cdot
V N_{PE}p$，利用率损失只来自尾 tile 与流水填充：

$$
\eta_{\text{map}}=\frac{\text{MACs}}{A_{\text{row}}B_{\text{col}}I\cdot V N_{PE}p}
$$

尾 tile 的浪费进 $\eta_{\text{map}}$，每 tile 重付一次的填充进计算利用率：

$$
U_{\text{compute}}=\frac{\text{MACs}}{(T_{\text{compute}}+1)\,V N_{PE}p}
$$

模型边界：`mxcore` 是这一族结构的解析模型——阵列宽度、$K$ 迭代数与填充都按寄存器
算出，不复刻指令级调度、TCDM 端口仲裁与 RAW 冒险；`pipe_regs` 每 tile 重付一次
（这一点与脉动阵列的波前不同），`tile_overhead` 默认 0，需要吸收不建模的每 tile
代价时才设成正数。

计算之外还有两笔账：TCDM 把 tile 搬进来、DRAM 把 tile 送上来。两者都不改每拍的
计算量，只改 stall——折算方式、判据与时间式见[访存与缓冲](mxcore-memory.md)，
实测见[实测与判据](mxcore-results.md)。

## 约束

`--vector-size` 必须是 `--block-size` 的整数倍（一个点积至少一个 MX block），
`npe` 与 block 大小必须互相整除（量化器按整块处理），TCDM 宽度与数据通路通道
宽必须是 8 的倍数。不整除的形状按上取整收取整 tile 的代价，浪费体现在
`mapping efficiency` 里。

block 大小来自 memory 配置，因此这三条约束里前两条在分派到 mxcore 时就会校验：
把 `--block-size` 改小（例如 `16`）可以让 `vector-size 16` 的模板通过校验，代价是
缩放字节翻倍。

> 访存模型见[访存与缓冲](mxcore-memory.md)，实测、判据与形状见[实测与判据](mxcore-results.md)。
