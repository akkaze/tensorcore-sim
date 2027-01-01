# 脉动阵列（`systolic`）

> 本页讲 systolic family：算什么、一拍做什么、算多少拍、性能怎么算。往下依次是
> 数据流的阵列映射（[数据流](dataflows.md)）、位宽与格式（[数据通路与混合精度](datapath.md)）、
> 片上 bank 与集群（[片上并行](onchip-parallelism.md)）、片外通道（[元素到通道](memory-parallelism.md)）；
> 三族对比见[三种架构总览](implementations.md)。

## 计算全景

一个 $H\times W$ 的 MAC 阵列负责 `C` 的一个 $H\times W$ 分块，每个 PE 只累加
自己那一个输出元素的一段归约：

$$
C_{ij}\mathrel{+}=\sum_{p=p_0}^{p_1-1}A_{ip}B_{pj},
\qquad (i,j)\in\text{一个 }H\times W\text{ tile}
$$

数据流决定“哪一维铺在拍上”：`ws` 把 $K$ 铺在行、$N$ 铺在列、让 $M$ 流过；
`os` 把 $M,N$ 铺在阵列、让 $K$ 流过；`is` 把 $K,M$ 铺在阵列、让 $N$ 流过。
七种数据流在底层复用这三套骨架，另外四种只是驻留策略不同（被驻留的操作数只从
DRAM 读一次），周期公式与对应骨架相同。

| dataflow | 阵列覆盖 | 流过 | fold 数 |
|---|---|---|---|
| `ws` | $K\times N$ | $M$ | $\lceil K/H\rceil\lceil N/W\rceil$ |
| `os` | $M\times N$ | $K$ | $\lceil M/H\rceil\lceil N/W\rceil$ |
| `is` | $K\times M$ | $N$ | $\lceil K/H\rceil\lceil M/W\rceil$ |

一个 PE 只有两个寄存器加一个乘加；阵列里行与列各延迟一拍注入，所以 $i+j$ 相同的
PE 同拍工作，波前斜着扫过整个阵列：

<figure class="fig">
  <img class="fig-light" src="../assets/systolic-pe.svg" alt="脉动阵列：一个 PE 的乘加与两个寄存器，以及 4×4 阵列的波前（格内数字是每个 PE 第一个有效乘加的拍号）">
  <img class="fig-dark" src="../assets/systolic-pe-dark.svg" alt="脉动阵列：一个 PE 的乘加与两个寄存器，以及 4×4 阵列的波前（格内数字是每个 PE 第一个有效乘加的拍号）">
</figure>

## 组织方式：每拍做什么、做多少拍

一拍就是 demand 矩阵的一行：$H$ 个激活从行端口进入、$W$ 个权重从列端口进入、
$W$ 个部分和离开。补零与 skew 之后三张矩阵等长，**每行恰好一拍**，所以一个满
fold 的拍数就是它的 demand 行数：

$$
R_{\text{ws}}=M+2H+W-2,\qquad
R_{\text{os}}=K+H+W-2,\qquad
R_{\text{is}}=N+2H+W-2
$$

其中 $H+W-2$ 是波前的注水与排空：`ws` / `is` 先把固定操作数装满阵列再流入另一
维，多付一份 $H$；`os` 两个操作数同拍流入。把各 fold 拼起来就是计算周期（0 基
下标，与 SCALE-Sim 报告一致）：

$$
T_{\text{compute}}=\sum_{f=1}^{F}R_f-1
$$

## 性能分析

峰值是每拍 $H\cdot W\cdot P_c$ 次 MAC（$P_c$ 为集群数）。因为尾 fold 有补零，
映射效率按 fold 取平均：

$$
\eta_{\text{map}}=\frac{1}{F}\sum_{f}\frac{\text{MAC}_f}{HW},\qquad
U_{\text{compute}}=\frac{1}{F}\sum_f\frac{\text{MAC}_f}{R_f HW},\qquad
U_{\text{overall}}=\frac{\text{MACs}}{T_{\text{total}}\cdot HW P_c}
$$

报告的总周期把阵列之外的四项一并记入：

$$
T_{\text{total}}=T_{\text{compute}}+T_{\text{stall}}+T_{\text{sram}}
+T_{\text{reduce}}+T_{\text{layout}}
$$

$T_{\text{stall}}$ 是片外等待，$T_{\text{sram}}$ 是 bank 冲突拉长的拍数，
$T_{\text{reduce}}$ 是 split-K 归约，$T_{\text{layout}}$ 是布局重排的一次性搬运。
访存侧没有 tile 级字节预算：每个 demand 元素映射成地址，按 $L$ 字节的行查片上
缓冲，命中不计，未命中才发一条 DRAM 读；被数据流 pin 住的算子只取一次，其余按
行列块重复。这些项的记账细节见[设计](design.md)。

### 阵列形状怎么影响计算利用率

$U_{\text{compute}}$ 的分母里同时有 $R_f$ 和 $HW$。面积固定时 $HW$ 是常数，形状只通过
$R_f$ 起作用，而 $R_{\text{ws}}=M+2H+W-2$ 把 $H$ 的代价算了两遍、$W$ 只算一遍——所以最优点
不在方阵。固定 256 MAC（$H\cdot W=256$）扫七个形状，同一份算力跑 $512^3$ 与 $128\times512^2$：

<figure class="fig">
  <img class="fig-light" src="../assets/utilization-shape.svg" alt="等面积 256 MAC 下 compute utilization 随阵列行数 H 变化的两条 U 形曲线：512³ 从 128×2 的 66.6% 升到 16×16 的 89.4%，128×512² 从 33.3% 升到 73.6%，谷底都在 H=8～16">
  <img class="fig-dark" src="../assets/utilization-shape-dark.svg" alt="等面积 256 MAC 下 compute utilization 随阵列行数 H 变化的两条 U 形曲线：512³ 从 128×2 的 66.6% 升到 16×16 的 89.4%，128×512² 从 33.3% 升到 73.6%，谷底都在 H=8～16">
</figure>

- 两条曲线都是 U 形，谷底落在 $H=8\sim16$：那里 $2H+W$ 都是 48，$8\times32$ 与 $16\times16$
  并列；理论最优在 $H\approx\sqrt{HW/2}\approx11$、$W\approx23$，所以 $W$ 取 $H$ 到 $2H$ 之间都行。
- $512^3$ 上利用率从 66.6%（$128\times2$）到 89.4%（$16\times16$），同一个面积差 1.34 倍；
  $M=128$ 的瘦 GEMM 是 33.3% → 73.6%，差 2.2 倍，整条线低 13～33 个百分点，但谷底位置不变。
- 端点的代价是注水：$128\times2$ 每个 fold 要 $2H+W-2=256$ 拍波前，可一个 fold 只有 $M$ 行
  有效工作，$M$ 越小这笔钱越显眼（$M=1$ 时 $16\times16$ 1.6%、$128\times2$ 只有 0.4%）。
- 反过来说，$H$ 也不是越小越好：$2H+W$ 在 $H$ 小于 $\sqrt{HW/2}$ 后会重新上升，$2\times128$
  就退回到与 $64\times4$ 相同的水平。
