# 访存与缓冲：一个 tile 读多少

> 本页讲外积的访存模型：一个 tile 读多少、容量留住谁、bank 怎么喂、时间怎么写。
> 计算部分见[广播外积](outer.md)，实测与判据见[实测与判据](outer-results.md)。

## 访存侧

按输出 tile 记字节：一个 tile 读 $R\times K$ 的 A、$K\times C$ 的 B、写 $R\times C$ 的
结果，作为一次 DRAM 读和一次写交给与脉动阵列相同的 Ramulator 后端。片上缓冲的容量由
`--sram-kb` 给定，能留住什么由容量算出来；`--sram-banks` 与 `--buffer-layout` 决定
一拍喂不喂得动；`--double-buffer` 决定预取是否与计算重叠。三者都不改每拍的计算量，
只改 stall。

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

### 缓冲的另一维：bank 与 layout

容量决定「留得住什么」，bank 决定「一拍喂不喂得动」，layout 决定「一拍那几个字落在
哪几个 bank」。行缓冲与列缓冲是**两套独立的 bank 阵列**：各有 `--sram-banks` 个 bank、
每 bank `--sram-bank-width` 字节、`--sram-ports` 个端口，一拍从两块各读一个向量，等的是
较慢的那块。

向量在缓冲里连续时（`--buffer-layout packed`，默认），一次外积要

$$
w_A=\left\lceil\frac{R\,b_a}{\text{word}}\right\rceil,\qquad
w_B=\left\lceil\frac{C\,b_w}{\text{word}}\right\rceil
$$

个字；$N_b$ 个 bank 每拍各出一个字，于是

$$
f=\max\left(\left\lceil\frac{w_A}{N_b P_p}\right\rceil,\
\left\lceil\frac{w_B}{N_b P_p}\right\rceil\right)
$$

多出来的 $(f-1)T_{\text{issue}}$ 就是等缓冲的 stall，并与等 DRAM 的 stall 取 $\max$。

`packed` 是硬件要配的那一半：激活缓冲按归约轴存，一拍读的那一列是连续地址；权重缓冲
按行存，一拍读的那一行同样连续。换成 `--buffer-layout tensor`，两块缓冲保持 DRAM 的
行主序——权重那一行仍连续，激活那一列却变成每行取一个元素、相邻两个相隔 $K b_a$：
$R$ 个字落在同一个 bank 上（只要 $K b_a/\text{word}$ 是 bank 数的整数倍），bank 再多也
只能一个一个字排队。$128^3$、$8\times8$、fp32、16 B 字：

| `--sram-banks` | layout | 字数 A + B | $f$ | compute | stall | 总周期 |
|---|---|---|---|---|---|---|
| 0（默认，视为不限） | packed | 2 + 2 | 1 | 32 767 | 0 | 32 767 |
| 1 | packed | 2 + 2 | 2 | 32 767 | 32 768 | 65 535 |
| 2 | packed | 2 + 2 | 1 | 32 767 | 0 | 32 767 |
| 2 且 `--sram-ports 2` | packed | 2 + 2 | 1 | 32 767 | 0 | 32 767 |
| 3 | tensor | 8 + 2 | 3 | 32 767 | 65 536 | 98 303 |
| 8 | tensor | 8 + 2 | 8 | 32 767 | 229 376 | 262 143 |
| 16 | tensor | 8 + 2 | 8 | 32 767 | 229 376 | 262 143 |

三点读法：

1. **packed 下 2 个 bank 就够**：一拍每个向量只有 2 个字（$8\times4$ B），一个 bank
   出一个字，2 bank 正好；4 bank、2 bank × 2 port 都是同一拍。把两块缓冲当一块共享池、
   按 $R b_a+C b_w$ 对总带宽去算，才会得出「4 bank 才够」。
2. **tensor 下 bank 数与冲突无关**：8 个激活相隔 $512$ B，即 32 个字，32 是 8 和 16 的
   倍数，全落在同一个 bank，8 bank 与 16 bank 都是 8 拍；只有 3 这类与 32 互质的 bank
   数才会把 8 个字摊到 3 个 bank（3 拍）。bank 多不等于喂得动，先要把向量存对。
3. **port 只加宽同一个 bank**：tensor 的 8 个字叠在一个 bank，`--sram-ports 2` 把 8 拍
   压到 4 拍；packed 的 2 个字本来就分在两个 bank，加 port 没有可加的地方。

**多路访问与加 bank 等价，但只在同一块缓冲内成立**：一个 bank 有 $P_p$ 个端口就每拍
送出 $P_p$ 个字。$32\times32$ 的 fp32 一拍每块 8 字，8 bank × 1 port 与 4 bank × 2 port
都是 $f=1$，2 bank × 2 port 才退回 $f=2$；$1024^3$ 的 $16\times16$ fp16 每块只有 2 字，
1 bank × 2 port 就够（1 bank × 1 port 是 2 拍），614.6 GOPS 不变。两块缓冲的端口不互相
借用——行缓冲的字不能拿列缓冲的端口来送。

换大 GEMM 也一样：$1024^3$、$16\times16$、fp16、512 KiB 下别的不动、只开 bank，packed
的 1 bank 是 2 拍（4 194 303 → 8 388 607、615 → 307 GOPS），2 bank 就是一拍；tensor 的
16 bank 是 16 拍，只剩 38.4 GOPS——阵列在等自己的缓冲，DRAM 反而闲着。$32\times32$ 的
fp32 一拍每个向量 8 个字，packed 要 8 bank 才一拍；1 bank 时 $f=8$，但 $128^3$ 上它只把
总周期从 16 359 推到 16 383——等 DRAM 的那 14 312 拍更大，两者取 $\max$ 而不是相加。

### 累加器在寄存器里

每个 PE 的累加器是 lane 内的寄存器，$R\times C$ 个、每个 $b_{acc}$ 宽：不在 `--sram-kb`
里，也不产生逐拍 SRAM 流量。一拍外积就是「从缓冲读 $R+C$ 个操作数 → $RC$ 个寄存器各自
FMA」，写出只在 tile 收尾时发生一次（$RC\,b_{acc}$）。所以报告里的 accumulator 一栏是
寄存器预算，与 `--sram-kb` 无关；把累加器当 SRAM 记账，$32\times32$ 的 fp32 会凭空多占
4 KiB，还会把「每个 tile 一次写回」写成「逐拍读写缓冲」。

### 时间怎么写

$$
T_{\text{total}}=\max\left(f\,T_{\text{compute}},\ \frac{D_{\text{read}}+D_{\text{write}}}{B_{\text{dram}}}\right)
\qquad(\text{双缓冲})
$$

$f$ 是「bank 与 layout」那一节的供数倍数（bank 够宽、向量存对时恒为 1）。单缓冲把每次
填充串到吃它的那个 tile 前面，
两段相加：$T=f\,T_{\text{compute}}+D/B_{\text{dram}}$。双缓冲只让预取盖住计算，**不改流量**；
流量由档位决定，档位由容量决定，能不能按拍喂上则由 bank 带宽与 layout 决定——三件事
互相独立。

