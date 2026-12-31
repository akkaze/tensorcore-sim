# demand：一拍一行

> 把 skew 之后的元素落成一张「第几拍、哪个端口、送哪个元素」的表，模拟器照着它推进。
> fold 见[数据流](dataflows.md)，波前见[skew](dataflows-skew.md)，
> 七种数据流的驻留差异见[数据流变体](dataflows-variants.md)。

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

## 七种数据流的骨架与驻留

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
