# 命令行：片上并行与归约

> 片上并行（bank、布局、集群）与 split-K 归约的旋钮。通用参数见[命令行](cli.md)，
> 完整命令示例见[示例](cli-workflows.md)。

## 片上并行 `--sram-banks` / `--layout` / `--clusters` / `--split`

默认是「容量 + 单阵列」模型（与已发布的数据一致）；下面四个旋钮把模型扩展成
逻辑多通道 SRAM、通道化张量布局与多计算集群，含义见
[片上并行与张量布局](onchip-parallelism.md)。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--sram-banks` | `0`（关闭） | SRAM 逻辑通道（bank）数 $N_b$；`0` 表示只按容量建模。外积的行缓冲与列缓冲各有 $N_b$ 个 bank |
| `--sram-bank-width` | `16` | 每个 bank 的字宽 $W_b$（字节），建议取 $\tau\cdot b$ |
| `--sram-ports` | `1` | 每个 bank 每拍能服务的字数 $P_p$ |
| `--sram-phase` | `0` | 相邻操作数基址相差多少 bank 字：`0` 三者同基址（历史口径），非 0 时按 ifmap / filter / ofmap 依次后移；只对脉动阵列的三算子共享池有效 |
| `--layout` | `contiguous` | `contiguous`（连续串行）；`channel[:tau]`（通道分块，对应 PE 列组向量）；`token[:tau]`（token 分块，对应 PE 行组向量）；`skewed[:tau]`（通道分块并对 token 做相位旋转，对应对角波前）。裸写分块名时逐操作数自动 $\tau=W_b/b$，`:<tau>` 固定宽度 |
| `--buffer-layout` | `packed` | 外积两块缓冲的存放顺序：`packed` 让一拍读的激活列、权重行连续存放；`tensor` 保持块的行主序（激活列按 $K$ 跨步取字） |
| `--clusters` | `1` | 计算集群数 $P$，共享同一条片外带宽 |
| `--split` | `n` | 集群切分轴：`m`（权重按集群复制）/ `n`（激活复制）/ `k`（partial 归约） |

```bash

## 归约 `--reduction` / `--adder-trees` / `--adder-fanin`

`--split k` 之后每个集群手里都有一份同形状的 partial $C$，必须有人把它们加
起来。加法树只放在 partial 相遇的那个边界上，**不是每个集群各有一棵**：集群只
是把 partial 流进这个共享的合并单元，因此树的数量与集群数无关。

| 参数 | 默认值 | 说明 |
|------|--------|------|
| `--reduction` | `dram` | `dram`（每份 partial 写回再读一次）或 `tree`（片上归约） |
| `--adder-trees` | `1` | 边界上的加法树数量 $T_{trees}$ |
| `--adder-fanin` | `2` | 每棵树的输入端口数 $f$；也可写成 `tree:4x8` |

代价按级累加：第 $k$ 级要合并 $c_k$ 份 partial（$c_0=P$，
$c_{k+1}=\lceil c_k/f\rceil$），每级需要 $\lfloor c_k/f\rfloor$ 次树操作，
所以归约周期是

$t_{reduce}=\sum_k \left\lceil \frac{M N \lfloor c_k/f \rfloor}{T_{trees}} \right\rceil$

$P=8$ 的一棵两输入树是三级（4+2+1 次操作）；换成 4 输入树只要两级（2+1 次），
宽 fan-in 省操作但加宽端口。片上树只有在 $P+1$ 份 partial 同时放得下时才可用，
放不下会自动回退到 DRAM，并在报告的 `reduction note` 里说明原因。
