# 延迟公式：从计算、停顿到时间

> 总周期的三项来源、layout 与集群的记法，以及换算成纳秒的那一步。
> 五层账本的视角见[设计](design.md)。

阵列尺寸 $H \times W$，GEMM 为 $M \times N \times K$。总周期拆成计算与停顿两部分：

```
total_cycles = compute_cycles + stall_cycles
```

## 计算周期（demand 矩阵行数）

三张 demand 矩阵行数相同，每一行对应一拍。`compute_cycles = rows - 1`
（SCALE-Sim 用 0-based 末周期下标）。七种数据流在底层复用三套骨架（ws / os / is），
驻留策略不同但周期数公式相同，只影响 DRAM 流量：

| 数据流  | 骨架 | 折叠方向（行/列） | 单 fold 周期     | fold 数                              |
|---------|------|-------------------|------------------|--------------------------------------|
| `ws`    | ws   | K / N             | 2H + M + W - 2   | ceil(K/H) · ceil(N/W)                |
| `ws-os` | ws   | K / N             | 2H + M + W - 2   | ceil(K/H) · ceil(N/W)                |
| `ws-is` | ws   | K / N             | 2H + M + W - 2   | ceil(K/H) · ceil(N/W)                |
| `os`    | os   | M / N             | K + H + W - 2    | ceil(M/H) · ceil(N/W)                |
| `rs`    | os   | M / N             | K + H + W - 2    | ceil(M/H) · ceil(N/W)                |
| `is`    | is   | K / M             | 2H + N + W - 2   | ceil(K/H) · ceil(M/W)                |
| `as-os` | is   | K / M             | 2H + N + W - 2   | ceil(K/H) · ceil(M/W)                |

总计算周期：

```
compute_cycles = folds * cycles_per_fold - 1
```

## 停顿周期（DRAM）

逐行统计未命中的 cache line，行末批量发 DRAM 读，把队列注入与完成等待的
DRAM 周期按 `mem_clock_ratio` $R$ 折算回阵列周期：

```
stall_cycles = (1/R) * sum_row[ queue(r_row * L) + wait(r_row) ]
             + flush / R
             + writeback / R
```

- $r_{\text{row}}$：该行未命中的 cache line 数；$L$：单 line 字节数；
- `queue()`：Ramulator 注入队列的 stall；`wait()`：等待该行请求完成；
- 末尾排空所有在途请求，ofmap 整体写回一次；`--stream-writeback`
  则改为每条输出 cache line 在最后一次更新后立即写回，与后续计算重叠。

## 片上 SRAM

SRAM 访问只回答 hit/miss，**命中不占周期**，未命中才触发上面的
DRAM stall。因此默认（`--sram-banks 0`，容量模型）下：

```
SRAM hit latency  = 0
SRAM miss latency -> DRAM latency (Ramulator)
```

打开 `--sram-banks N --sram-bank-width Wb --sram-ports Pp` 后，模型变成
**逻辑多通道**：地址先折算到 bank（`addr / Wb % N`），同一拍同一 bank 的多个
字按 `ceil(load / Pp)` 折算周期，一拍取最忙的 bank：

```
row_cycles      = max_b ceil(load_b / Pp)          // 至少 1
sram_cycles    += row_cycles - 1                   // 冲突多出来的拍
conflicted_rows += (row_cycles > 1)
```

同一拍里落在**同一个 16 B 字**上的多个元素只算一次访问（阵列广播），因此
冲突判据是「不同 bank 字的个数」，不是元素个数。外积族把同一套打分用在两块
缓冲上：每拍各取一个广播向量、各自按自己那套 bank 算 `row_cycles`，一拍取两者的
较大者，向量落在哪几个字由 `--buffer-layout` 决定（见[广播外积](outer.md)）。

<figure class="fig">
  <img class="fig-light" src="../assets/sram-banks.svg" alt="一拍里 8 个元素落到 5 个 16 B 字上，字映射到 4 个 bank：bank 0 摊到字 0 与字 4 两个字，所以 row_cycles = 2，多出的一拍记冲突">
  <img class="fig-dark" src="../assets/sram-banks-dark.svg" alt="一拍里 8 个元素落到 5 个 16 B 字上，字映射到 4 个 bank：bank 0 摊到字 0 与字 4 两个字，所以 row_cycles = 2，多出的一拍记冲突">
</figure>

## 布局与转换

布局与阵列的地址生成器一一对应，不再使用统一布局抽象。令 `r = id / cols`、
`c = id % cols`，`g = c / τ`，目前实现三种并行形式：

| 参数 | 地址生成 | 对应硬件并行方式 |
|------|----------|------------------|
| `channel[:tau]` | `[c/τ, ℓ, τ]` | 连续通道向量喂 PE 列组 |
| `token[:tau]` | `[ℓ/τ, c, τ]` | 连续 token 向量喂 PE 行组 |
| `skewed[:tau]` | 通道分块 + token 相位旋转 | 对角波前按通道组错相 |

```
channel: pid = (g * rows + r) * τ + c % τ
token:   pid = (r / τ * cols + c) * τ + r % τ
skewed:  pid = (g * rows + (r + g) % rows) * τ + c % τ
```

`--layout contiguous` 仍是连续串行地址。三种分块形式的不带 `tau` 写法都按操作数位宽自动
派生 $\tau=W_b/b$；显式 `:<tau>` 则固定分块宽度。重排不是免费的：入口算一次
`2 × 张量字节数` 的搬运，计入 `layout_conversion_bytes / layout_conversion_cycles`。

## 集群

`--clusters P --split {m,n,k}` 把 GEMM 切给 $P$ 个集群，每个集群跑
`div_ceil` 后的子 GEMM，再按复制因子注入 DRAM 流量：

| `split` | 权重复制 | 激活复制 | 额外流量 |
|---------|----------|----------|----------|
| `m` | $P$ 份 | 1 份 | 权重按集群各读一遍 |
| `n` | 1 份 | $P$ 份 | 激活按集群各读一遍 |
| `k` | 1 份 | 1 份 | 每集群写一份 partial，再读回归约 |

所有集群共享同一条 DRAM 带宽，所以 `split m` 在 $P$ 大时会因为聚合流量
超过 $B_{agg}$ 而变慢（见[集群](onchip-cluster.md)）。

## 时间换算

```
total_time_ns = total_cycles * tck_ns / mem_clock_ratio
```
