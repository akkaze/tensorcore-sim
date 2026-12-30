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
| `--sram-kb` | 行/列缓冲的容量；决定留住 A 面板、B 面板还是什么都不留 |
| `--sram-banks` / `--sram-bank-width` / `--sram-ports` | 行缓冲、列缓冲各自的 bank 带宽；决定一拍喂不喂得动阵列 |
| `--buffer-layout` | 两块缓冲的存放顺序：`packed`（一拍向量连续）或 `tensor`（保持行主序） |
| `--double-buffer` | 预取是否与计算重叠；决定两段取 $\max$ 还是相加 |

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

### 实测：容量加在哪一段最值

$128^3$、$32\times32$、fp32、默认单通道 DDR4-2400，此时 $S_A=S_B=16$ KiB、A 与 B 各
64 KiB：

| `--sram-kb` | 档位 | 面板（A × B 块） | 行缓冲 / 列缓冲 | 换入 A / B | 读 | stall | 总周期 |
|---|---|---|---|---|---|---|---|
| 1 … 63 | `streaming` | — | 0 / 0 | 4 / 4 | 512 KiB | 47 415 | 49 462 |
| 64 | `act-panel` | 1×2 | 32 KiB / 32 KiB | 4 / 4 | 320 KiB | 30 875 | 32 922 |
| 96 | `act-panel` | 2×2 | 64 KiB / 32 KiB | 2 / 2 | 192 KiB | 20 003 | 22 050 |
| 128 | `resident` | 4×4 | 64 KiB / 64 KiB | 1 / 1 | 128 KiB | 14 312 | 16 359 |
| 256 及以上 | `resident` | 4×4 | 64 KiB / 64 KiB | 1 / 1 | 128 KiB | 14 312 | 16 359 |

三点读法：

1. **64 KiB 是分水岭，而且是 ping-pong 定的**：一个行块加一个列块各留两份，正好 64 KiB；
   容量不到它就退回每个 tile 重读（512 KiB、49 462 拍）。代价同样直接：同一块 64 KiB 在
   单缓冲下能放 3 个行块、只读 192 KiB、总 25 424——**容量紧张时容量比重叠值钱**；反过来
   容量够时重叠值钱（128 KiB：16 359 对 18 555）。单/双的完整对照见下一节。
2. **每多 32 KiB 多一个行块**：96 KiB 放得下 2 个行块，B 从读 4 次降到 2 次；112 KiB 还是
   2 个（不够 3 个），数字完全一样。
3. **128 KiB 摸到底**：两个算子都装下后是 `resident`，读量 128 KiB，再往上（256、4096）
   一个字节都不变。

两块缓冲的换入次数相同——64 KiB 各 4 次、96 KiB 各 2 次、128 KiB 起各 1 次；`streaming`
则是 A 每个 column tile 一次、B 每个 row tile 一次。以上是 A 大 B 小的方阵；换成瘦高
形状（$1024\times128\times128$、fp16、$16\times16$、40 KiB），规划器给 `weight-panel`：
列缓冲留 4 个列块加两份流过的行块共 32 KiB，行缓冲只留 2 份行块共 8 KiB，换入各 2 次，
于是 A 读 2 遍、B 读 1 遍，合计 544 KiB。

### 双缓冲：实现与实测

`--double-buffer`（默认开）只做一件事：阵列读这一份缓冲时，把下一份填进来。实现上，
规划器给每块**会被二次填充**的缓冲留两份（`copies=2`，见「缓冲：容量决定留住谁」），
装载循环于是先发下一组的填充、再让当前组算完——写读落在不同份上，谁也不等谁：

```c
for (group = 0; group < row_tiles; group += a) {   // 一组行块 + 流过的 B
    prefetch(group + 1);                            // 写另一份，不等待
    compute(group);                                 // 读这一份
    swap();                                         // 两份互换
}
```

`--no-double-buffer` 时只留一份，同一个循环里的 `prefetch` 必须等消费完才能覆盖，
每次填充的 DRAM 延迟都串在吃它的 tile 前面——这就是时间式从 $\max$ 变加法的原因：

$$
T_{\text{双}}=\max\left(fT_{\text{compute}},\ \frac{D}{B}\right),
\qquad
T_{\text{单}}=fT_{\text{compute}}+\frac{D}{B}
$$

`resident` 档没有第二次填充，也就不需要第二份，因此 128 KiB 以上两种模式的档位、读量
完全一样，差别只剩那笔固定的填充等待。

$128^3$、$32\times32$、fp32、单通道，同一组容量各跑两种模式：

| `--sram-kb` | 双缓冲：档位 / 读 / stall / 总 | 单缓冲：档位 / 读 / stall / 总 |
|---|---|---|
| 64 | 1×2 / 320 KiB / 30 875 / 32 922 | 3×1 / 192 KiB / 23 377 / 25 424 |
| 96 | 2×2 / 192 KiB / 20 003 / 22 050 | 4×1 / 128 KiB / 16 948 / 18 995 |
| 128 | `resident` / 128 KiB / 14 312 / 16 359 | `resident` / 128 KiB / 16 508 / 18 555 |
| 256 | `resident` / 128 KiB / 14 312 / 16 359 | `resident` / 128 KiB / 16 508 / 18 555 |

三点读法：

1. **容量不到分水岭时，单缓冲赢**：64 KiB 只够一个行块加一个列块时，双缓冲各留两份，
   面板只剩 1 个行块、B 要读 4 遍；单缓冲放得下 3 个行块、B 只读 2 遍，少掉的流量
   比省下的等待更值钱（25 424 对 32 922）。96 KiB 同理（18 995 对 22 050）。
2. **容量过了分水岭，双缓冲赢**：128 KiB 两个算子都装下后读量一样，差别只剩每次填充的
   固定延迟——单缓冲 16 508 拍 stall 对双缓冲 14 312，总周期 18 555 对 16 359。这
   2 196 拍与容量、通道都无关（见下一节 `--dram-channels 4` 行）。
3. **双缓冲不是免费的容量**：它把同一块容量折成一半的行块，所以 64 KiB 双缓冲才及
   96 KiB 单缓冲的档位（1 个行块对 4 个）；要大面板就得放弃重叠。

$1024^3$、fp16、$16\times16$、512 KiB 上排序反过来：双缓冲 7 个行块、B 读 10 次、22 MiB、
stall 0、614.6 GOPS；单缓冲 15 个行块、B 读 5 次、12 MiB，但每次填充都要等，
stall 1 453 286 拍，总周期 5 647 589、456.5 GOPS——大 GEMM 上面板折半多读的 10 MiB
远小于重叠省下的 145 万拍。

### 实测：换带宽

同一组参数，两档容量各换一次通道：

| 配置 | 读 | stall | 总周期 |
|------|-----|-------|--------|
| 默认（256 KiB、单通道、双缓冲） | 128 KiB | 14 312 | 16 359 |
| 上面加 `--no-double-buffer` | 128 KiB | 16 508 | 18 555 |
| `--dram-channels 4` | 128 KiB | 2 132 | 4 179 |
| `--dram-channels 4 --no-double-buffer` | 128 KiB | 4 330 | 6 377 |
| `--sram-kb 32`（`streaming`） | 512 KiB | 47 415 | 49 462 |
| `--sram-kb 32 --dram-channels 4` | 512 KiB | 10 400 | 12 447 |

读量随容量变、stall 随通道变，两条路可以叠加：缓冲省的是流量，通道省的是流量除得动的
速度。单缓冲多出来的那 2 196 拍是每次填充的固定延迟，加通道也压不掉。

### 判据：这笔账什么时候是带宽的

阵列每拍要 $R+C$ 个元素、产出 $RC$ 个 MAC，所以**无缓冲**时

$$
\frac{T_{\text{stall}}}{T_{\text{compute}}}\approx\frac{(R+C)\,b}{B_{\text{dram}}}
$$

只由 $R+C$ 与带宽决定，跟矩阵多大无关：$M$、$N$ 在分子分母里同倍消掉。$128^3$、fp32、
单通道实测的 1.7 / 4.5 / 10.3 / 23.2 对应 $R+C=8/16/32/64$，按 12 B/拍折算正是
2.7 / 5.3 / 10.7 / 21.3——方向与量级都对得上；偏差来自请求粒度：$4\times4$ 的 2 KiB 块
散得更开、行命中更好，实测有效带宽约 25 B/拍，所以小阵列的实测比值比公式更低。

缓冲把这条式子换掉：留住的算子不再按拍消费，DRAM 只负责把块填进缓冲，真正要喂的只有
流过的那一份（阵列每拍仍要读 $R+C$ 个操作数，但那落在缓冲的 bank 带宽上，见
「bank 与 layout」一节）。
判据于是从 $(R+C)b$ 变成唯一数据的算术强度

$$
I_{\min}=\frac{MN}{M+N}\ \text{MAC/元素}
$$

$128^3$ 是 64 MAC/元素（fp32 即 16 MAC/B），$1024^3$ 是 512 MAC/元素（fp16 即 256 MAC/B）。
单通道给 12 B/拍，而 $32\times32$ 的 fp32 阵列吃饱要 $RC/B\approx85$ MAC/B，所以 $128^3$
即使全部驻留也仍然是带宽的账，$1024^3$ 才翻得过去。

### 形状：谁先撞墙

$128^3$、fp32、单通道，同一组阵列在两档容量下各扫一遍：

| 阵列 | compute | `streaming`（1 KiB）读 / stall / 总 | `resident`（256 KiB）读 / stall / 总 |
|------|---------|--------------------------------------|--------------------------------------|
| $4\times4$ | 131 071 | 4 MiB / 224 631 / 355 702 | 128 KiB / 0 / 131 071 |
| $8\times8$ | 32 767 | 2 MiB / 148 076 / 180 843 | 128 KiB / 0 / 32 767 |
| $16\times16$ | 8 191 | 1 MiB / 84 736 / 92 927 | 128 KiB / 8 168 / 16 359 |
| $32\times32$ | 2 047 | 512 KiB / 47 415 / 49 462 | 128 KiB / 14 312 / 16 359 |

- **无缓冲**：stall/compute 随 $R+C$ 涨，大阵列的 stall **占比**更高；绝对时间仍是大阵列
  快（355 702 → 49 462），因为 compute 掉得更快。
- **有缓冲**：流量与阵列无关（`resident` 恒为 128 KiB），$16\times16$ 与 $32\times32$ 的
  总周期因此**一样**（16 359）——都被同一道带宽墙卡住，小阵列算不完、大阵列等数据。
- 所以加阵列只能缩短 compute，压不住这道墙。压墙只有三条路：加通道（见上表）、加缓冲
  （上到 `resident` 就到头）、或者把 $mn$ 做大让 $I_{\min}$ 涨上去。

### 大 GEMM：面板把 B 的重读从 64 次压到 10 次

$1024^3$、fp16、$16\times16$、512 KiB（下一页等面积对比的那组配置）：行块 32 KiB，
A、B 各 2 MiB，共 64 个行 tile、64 个列 tile。规划器给 `act-panel`：7 个行块的面板
（224 KiB）与流过的权重复制各两份，正好占满 512 KiB，于是 A 只读一次、B 读
$\lceil 64/7\rceil=10$ 次

$$
D_{\text{read}}=2\ \text{MiB}+10\times2\ \text{MiB}=22\ \text{MiB}
$$

（每 tile 重读要 256 MiB。）22 MiB 摊在 $T_{\text{compute}}=4\,194\,303$ 拍的窗口里只有
5.5 B/拍，单通道完全给得起，于是 stall 归零、总周期就是 compute，实测 614.6 GOPS。
把 `--sram-kb` 调到 128 KiB 以下，同一块 GEMM 退回 `streaming` 的 256 MiB，stall 反超
compute 4.4 倍、只剩 113 GOPS——容量在这里不是优化项，是这一族能不能跑满的分界线。

