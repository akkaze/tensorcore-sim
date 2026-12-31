# 访存与缓冲：一个 tile 读多少

> 本页讲外积的访存模型：一个 tile 读多少、容量留住谁、bank 怎么喂、时间怎么写。
> 计算部分见[广播外积](outer.md)，实测与判据见[实测与判据](outer-results.md)。

## 访存侧

按输出 tile 记字节：一个 tile 读 $R\times K$ 的 A、$K\times C$ 的 B、写 $R\times C$ 的
结果，作为一次 DRAM 读和一次写交给与脉动阵列相同的 Ramulator 后端。片上缓冲的容量由
`--sram-kb` 给定，能留住什么由容量算出来；`--sram-banks` 与 `--buffer-layout` 决定
一拍喂不喂得动；`--double-buffer` 决定预取是否与计算重叠。三者都不改每拍的计算量，
只改 stall。

> bank 带宽、layout 与时间式见[bank、layout 与时间](outer-banks.md)。

### 一个 tile 读多少、一共读多少

$$
D^{\text{tile}}_{\text{read}}=R K\,b_a+K C\,b_w,
\qquad
D_{\text{write}}=M N\,b_{acc}
$$

什么都不留时，tile 数是 $\lceil M/R\rceil\lceil N/C\rceil$，整个 GEMM 的读量

$$
D^{\text{stream}}_{\text{read}}=
\left\lceil\frac{N}{C}\right\rceil MK\,b_a+
\left\lceil\frac{M}{R}\right\rceil KN\,b_w
$$

A 的行块被 $\lceil N/C\rceil$ 个 column tile 各读一遍，B 的列块被 $\lceil M/R\rceil$ 个
row tile 各读一遍。两个算子都留在片上时下界只有

$$
D^{\min}_{\text{read}}=MK\,b_a+KN\,b_w
$$

$128^3$、$32\times32$、fp32 时前者 512 KiB、后者 128 KiB，正好差 4 倍。

### 缓冲：容量决定留住谁

外积的 tile 循环是静态的——没有 fold、没有依赖数据流的调度——所以「能留住什么」是一个
纯容量问题，不必靠 LRU 去试。记行块 $S_A=RK\,b_a$、列块 $S_B=KC\,b_w$、容量 $S$，
规划器在下面四档里挑**重读最少且装得下**的那一档：

| 档位 | 容量条件 | A 读 | B 读 |
|------|----------|------|------|
| `resident` | $S\ge MK\,b_a+KN\,b_w$ | $MK\,b_a$ | $KN\,b_w$ |
| `act-panel` | $S\ge p\,(aS_A+S_B)$ | $MK\,b_a$ | $\left\lceil\frac{\lceil M/R\rceil}{a}\right\rceil KN\,b_w$ |
| `weight-panel` | $S\ge p\,(bS_B+S_A)$ | $\left\lceil\frac{\lceil N/C\rceil}{b}\right\rceil MK\,b_a$ | $KN\,b_w$ |
| `streaming` | 以上都不成立 | $\left\lceil\frac{N}{C}\right\rceil MK\,b_a$ | $\left\lceil\frac{M}{R}\right\rceil KN\,b_w$ |

面板大小 $a=\left\lfloor (S/p-S_B)/S_A\right\rfloor$（$b$ 对称）。**行缓冲与列缓冲就是
$a=1$、$b=1$ 的特例**——一行 A 钉住、B 逐个 column tile 流过去；面板把这条复用从一行
加宽到 $a$ 行，行数越多，B 重读的次数 $\lceil\lceil M/R\rceil/a\rceil$ 越少。

$p$ 是**双缓冲（ping-pong）的份数**：$p=2$ 时面板与流各留两份，一份给阵列读、一份正在
被 DRAM 填，填充与消费因此不抢 bank，代价是同一块容量只装得下一半的行块；$p=1$
（`--no-double-buffer`）只留一份，容量加倍但填充要等消费完。`resident` 档不受 $p$ 影响
——都在片上了，没有第二次填充，也就不需要第二份。

两块缓冲各装多少由此定下来：行缓冲装面板、列缓冲装流过的块，各自乘上 $p$。

$$
S_{\text{row}}=p\,a\,S_A,\qquad S_{\text{col}}=p\,S_B
\qquad(\text{act-panel})
$$

`weight-panel` 把两式对调，`resident` 是各装下整个算子且 $p=1$，`streaming` 两块都为 0
（每块只流过一次，不留）。换入次数也跟着走：`act-panel` 下两块都换
$\lceil\lceil M/R\rceil/a\rceil$ 次（`resident` 各 1 次，`streaming` 是 A 每个 column
tile 一次、B 每个 row tile 一次）。

取数顺序也跟着档位走：面板按行组装载一次，组内每个 column tile 只流一份 B 列块；
`streaming` 则是每个 tile 各拉一次 A 和 B。写回始终是结尾一次性 $MN\,b_{acc}$。

> bank 打分与时间式见[bank、layout 与时间](outer-banks.md)，实测见[实测与判据](outer-results.md)。
