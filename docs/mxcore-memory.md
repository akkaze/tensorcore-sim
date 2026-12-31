# 访存与缓冲：一个 tile 搬多少

> 本页讲 MX 的访存模型：一个 tile 搬多少字节、TCDM 怎么折算成流周期、片外读多少、
> 双缓冲改了哪一段、时间怎么写。计算部分见[MX tensor core](mxcore.md)，实测与判据见
> [实测与判据](mxcore-results.md)。

## 访存侧

MXCore 是 HWPE：软件写几个寄存器描述 GEMM，引擎从 TCDM **逐拍流式**取 tile，算完
写回。于是访存有两层——片上的 TCDM 供数与片外的 DRAM，前者按 `--tcdm-bits` 折算成
流周期，后者每个 tile 一次读、整段一次写，走与脉动阵列相同的 Ramulator 后端。
两层都不改每拍的计算量，只决定阵列饿不饿。

与外积不同，这里**没有「容量留住哪一档」的问题**：A 的行块驻留、权重逐拍流过，都是
tile 循环写死的行为，`--sram-kb` 不参与决策，片上只有带宽一条账。

### 一个 tile 搬多少

tile 是 $R_{\text{reuse}}\times N_{PE}$ 的输出块。它的输入是 $R_{\text{reuse}}\times K$
的 A、$K\times N_{PE}$ 的 B，外加两边按行、每 32 个元素一个字节的 `E8M0` 缩放；输出按
累加器写回，默认量化回操作数格式（带缩放），`--no-quantize` 时是每元素 4 B 的 FP32：

$$
D^{\text{tile}}_{\text{in}}
= R_{\text{reuse}}K\,b_a+\frac{R_{\text{reuse}}K}{32}
+ K N_{PE}\,b_w+\frac{K N_{PE}}{32}
$$

$$
D^{\text{tile}}_{\text{out}}=
\begin{cases}
R_{\text{reuse}}N_{PE}\,b_w+\dfrac{R_{\text{reuse}}N_{PE}}{32} & \text{量化写回}\\
4\,R_{\text{reuse}}N_{PE} & \text{FP32 写回}
\end{cases}
$$

$128^3$、fp8、$R_{\text{reuse}}=64$、$N_{PE}=32$ 时前者是 $8\,192+256+4\,096+128=
12\,672$ B，后者是 $2\,112$ B（`--no-quantize` 时是 $4\times64\times32=8\,192$ B）。
缩放约占输入的 3%，但它把「每 32 个元素」变成一个字节，block 改小（`--block-size 16`）
就直接翻倍。

### 整个 GEMM 读多少

tile 数是 $\lceil M/R_{\text{reuse}}\rceil\lceil N/N_{PE}\rceil$，乘上去就是读量：

$$
D_{\text{read}}=
\left\lceil\frac{N}{N_{PE}}\right\rceil S_A+
\left\lceil\frac{M}{R_{\text{reuse}}}\right\rceil S_B,
\qquad
S_A=MK\,b_a,\quad S_B=KN\,b_w
$$

**A 的重读次数就是列 tile 数，B 的重读次数就是行 tile 数**：$N_{PE}$ 管 A，
$R_{\text{reuse}}$ 管 B，两者是「多花面积」与「多花缓冲」的兑换率。行列都只读一次是下界

$$
D^{\min}_{\text{read}}=S_A+S_B
$$

这个式子只随 tile 的形状变，与 $M,N,K$ 的绝对大小无关——同样的 tile 面积，规模越大
读量占比越低，这也是大 GEMM 更容易喂饱的原因（实测见[实测与判据](mxcore-results.md)）。

### 片上：TCDM 把 tile 搬进来

TCDM 每拍给出 `--tcdm-bits / 8` 字节，一个 tile 的搬运占

$$
T^{\text{tile}}_{\text{stream}}
=\left\lceil\frac{D^{\text{tile}}_{\text{in}}+D^{\text{tile}}_{\text{out}}}{B_{\text{tcdm}}}\right\rceil,
\qquad
B_{\text{tcdm}}=\frac{W_{\text{tcdm}}}{8}
$$

其中 $W_{\text{tcdm}}$ 就是 `--tcdm-bits`（512 bit 即 64 B/拍）。一个 tile 的搬运占上面
这么多拍，而它的计算是 $I+R_{\text{pipe}}$ 拍（$I$ 见[计算与时间](mxcore.md)）。于是
「喂得动」的条件是一行不等式：

$$
B_{\text{tcdm}}\ \ge\ \frac{D^{\text{tile}}_{\text{in}}+D^{\text{tile}}_{\text{out}}}
{I+R_{\text{pipe}}}
$$

代进上面那组数：每个 tile 要 $14\,784$ B、算 $260$ 拍，**每拍至少 $56.9$ B**。
`--tcdm-bits 512`（64 B/拍）刚好越过，流 stall 为 0；256（32 B/拍）每个 tile 要多等
$462-260=202$ 拍，8 个 tile 共 $1\,616$ 拍。这条判据只跟 tile 形状、格式和 TCDM 宽度
有关，跟矩阵多大无关——所以它可以拿来反推硬件：给定阵列与格式，TCDM 至少要这么宽。

### 片外：每个 tile 一次读

每个 tile 的输入作为一次 DRAM 读，整段结果作为一次写：

$$
D^{\text{out}}_{\text{read}}=\left\lceil\frac{M}{R_{\text{reuse}}}\right\rceil
\left\lceil\frac{N}{N_{PE}}\right\rceil D^{\text{tile}}_{\text{in}},
\qquad
D_{\text{write}}=\left\lceil\frac{M}{R_{\text{reuse}}}\right\rceil
\left\lceil\frac{N}{N_{PE}}\right\rceil D^{\text{tile}}_{\text{out}}
$$

`--double-buffer` 只做一件事：下一块的读提前发出去，于是这一次的**等待**不算在阵列
头上——**流量一个字节都不变**。MX 的一个 tile 只有一次读、重叠窗口本来就窄，所以它
只值千分之几（实测 $128^3$ 是 12 026 对 12 277，见[实测与判据](mxcore-results.md)），
与外积那种「面板换重叠」的量级完全不同。

### 时间怎么写

$$
T_{\text{total}}=T_{\text{compute}}
+\sum_{\text{tiles}}\max\!\left(0,\ T^{\text{tile}}_{\text{stream}}-\left(I+R_{\text{pipe}}\right)\right)
+T_{\text{stall,dram}}
$$

$T_{\text{stall,dram}}$ 是 DRAM 的排队 stall（单缓冲再加每次填充的等待）。模型把
TCDM 与 DRAM 两笔 stall **相加**而不是取 $\max$：两者都被记成「阵列在等」的同一条
时间线，这是偏保守的写法。谁占主导由形状决定——$128^3$ 上 DRAM 记 9 947 拍、TCDM
已经是 0 拍；把 TCDM 缩到 256 bit 后两笔才同时出现（9 947 + 1 616）。
