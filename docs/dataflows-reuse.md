# 驻留与访问量：怎么数 DRAM 字节

> 本页把每个数据流的 DRAM 字节数算出来：驻留省了哪一笔、形状怎么改重读次数、
> 模板一览在哪里选。时序（fold / skew / demand）见[数据流与架构模板](dataflows.md)，
> 实测曲线见[结果](results.md)。

## 驻留与 DRAM 访问量

七个数据流的 compute 周期只差几千拍（见[结果](results.md)），柱子长短几乎全由等 DRAM
的那一段决定，而这一段的长短由「谁驻留、谁流过」定死。把三个操作数的字节数记作

$$
S_A=M K\,b_a,\qquad S_B=K N\,b_w,\qquad S_C=M N\,b_{acc}
$$

$b_a$、$b_w$、$b_{acc}$ 由[数据通路](datapath.md)规定（fp32 全是 4 B）。每个元素至少
读一次、输出至少写一次，于是有下界

$$
D_{\min}=S_A+S_B+S_C
$$

**无驻留时的访问量 = 下界 × 重读倍数。** 倍数来自阵列装不下算子：一个 fold 只有
$H\times W$ 个 PE，被流过的那一维每一折都要重来一遍。`ws`、`os`、`rs` 共用铺
$K\times N$ 或 $M\times N$ 的骨架，激活的复用被 $N$ 方向的 fold 打断，filter 在流过的
那一维里被阵列固定：

$$
D^{\text{base}}_{\text{read}}=
\left\lceil\frac{N}{W}\right\rceil S_A+S_B,
\qquad
D^{\text{base}}_{\text{write}}=S_C
$$

`is` 与 `as-os` 把两维换过来（铺 $K\times M$，$N$ 流过），被放大的就换成 filter：

$$
D^{\text{base}}_{\text{read}}=
\left\lceil\frac{M}{W}\right\rceil S_B+S_A
$$

**驻留做的事就是把被放大那一项压回 1。** 两个操作数都钉住（`ws-is`）时公式塌成
$D_{\min}$，读量不再随规模以外的任何东西变化。下表是 $128\times128\times128$、
$4\times4$ 阵列、16 KiB 缓冲、fp32 的实测（工作集 192 KiB，是缓冲的十二倍，重读全部
兑现）：

| 数据流 | 驻留 | 读 / KiB | 写 / KiB | 相对同骨架无驻留 |
|--------|------|----------|----------|------------------|
| `ws`    | 无 | 8448 | 64 | 1×（本骨架的 baseline）|
| `ws-os` | filter | 2112 | 64 | 1/4 |
| `ws-is` | filter + 激活 | 128 | 64 | 1/66 |
| `os`    | 无 | 2112 | 64 | 1×（本骨架的 baseline）|
| `rs`    | filter | 2112 | 64 | 1× |
| `is`    | 无 | 2112 | 64 | 1× |
| `as-os` | 激活 + 部分和 | 2112 | 64 | 1× |

写回恒为 64 KiB：输出只有一个，$K$ 累完写一次，驻留与否都不改它。

- `ws` 的 8448 KiB 是元素级公式（2112 KiB）的 4 倍：一条 line 装
  $B_{tx}/b_a=16$ 个元素，一次 fold 只取其中 $H=4$ 个，line 在 fold 之间留不住就要
  重取，倍数上界正好 $B_{tx}/(H b_a)=4$；
- `os` / `is` 没有这个倍数：`os` 的激活按整行 $K$ 个元素读，line 用满，$\lambda=1$；
  `is` 虽然一次只取 $W$ 个，但那些 line 在 fold 之间留得住，也是 $\lambda=1$；
- `ws-os` 回落到 2112 KiB，靠的不是「filter 少读一遍」——filter 在 `ws` 里本来就只读
  一次——而是 filter 不再占缓冲之后，激活那侧的 line 留住了，$\lambda$ 从 4 回到 1；
- 只有 `ws-is` 同时钉住两个算子，读量落到下界 $S_A+S_B=128$ KiB，相对 `ws` 是 66 倍；
- 规模一换结论会翻：工作集装得进缓冲时（$S_A+S_B\le$ SRAM），七个数据流读到同一个数
  $S_A+S_B$，驻留只剩 compute 周期的差别，没有流量收益。

这条读量 $Q=D_{\text{read}}+D_{\text{write}}$ 就是[片外那页](memory-parallelism.md)
带宽账里的分子，通道数要按它来配。

### 形状怎么改重读次数

重读次数不是常数，它就是「被复用那一维切了几折」，也就是 tile 数：

$$
\rho_A=\left\lceil\frac{N}{W}\right\rceil,
\qquad
\rho_B=\left\lceil\frac{M}{H}\right\rceil
$$

`ws`/`os` 把激活沿 $N$ 切成 $\lceil N/W\rceil$ 折，所以读量随 $W$ 走双曲线；`is`/`as-os`
反过来，随 $\lceil M/W\rceil$ 走。$128^3$、16 KiB、fp32 扫一遍方形阵列：

| 阵列 | `ws` 读 | `os` 读 | `is` 读 |
|------|---------|---------|---------|
| 4×4 | 8448 KiB | 2112 KiB | 2112 KiB |
| 8×8 | 2176 KiB | 1088 KiB | 1088 KiB |
| 16×16 | 576 KiB | 1024 KiB | 576 KiB |

$W$ 从 4 到 8，三种骨架都按公式减半。到 16×16 就分叉了：`ws`、`is` 继续减半到 576 KiB，
`os` 却只到 1024 KiB——公式给的是 576，说明 filter 那侧被挤出去、多读了一遍。所以
「$\lceil N/W\rceil$ 随 $W$ 反比下降」只在另一侧留得住时成立，而留不留得住不只取决于
工作集大小（同尺寸的 `is` 就没出现），还和遍历顺序有关。工程上的读法：

- 阵列长边加到「一个 tile 的两份操作数刚好装满缓冲」之前，收益是线性的；
- 过了这道线再加尺寸，只买到算力，买不到流量，甚至会把另一侧挤成重读；
- 想把两个方向都压住，就得同时加缓冲和加长边，单加一头只省一半。

## 模板一览

| preset        | 数据流 | 阵列   | SRAM   | 数据通路 | B/cycle |
|---------------|--------|--------|--------|----------|---------|
| `scale-ws`    | ws     | 16x16  | 256KiB | fp32     | 64      |
| `scale-os`    | os     | 16x16  | 256KiB | fp32     | 64      |
| `scale-is`    | is     | 16x16  | 256KiB | fp32     | 64      |
| `llm-decode`  | as-os  | 32x16  | 512KiB | fp16     | 128     |
| `llm-mtp-decode` | as-os | 32x32 | 1MiB  | fp16     | 256     |
| `llm-prefill` | ws     | 32x32  | 1MiB   | fp16     | 256     |
| `eyeriss-rs`  | rs     | 12x14  | 108KiB | fp16     | 64      |
| `dual-stationary` | ws-is | 16x16 | 256KiB | fp16     | 128     |

```bash
# 模板 + 任意覆盖
tensorcore gemm --preset llm-decode --width 32 --sram-kb 1024 \
    --m 1 --n 4096 --k 4096

# MTP decode：token 数就是 M，省略 --m 时取模板默认值（4）
tensorcore gemm --preset llm-mtp-decode --n 4096 --k 4096
tensorcore gemm --preset llm-mtp-decode --m 8 --n 4096 --k 4096
```

自定义数据流名也接受：`ws`、`os`、`is`、`ws-os`（别名 `hybrid`、`wsos`）、
`as-os`（别名 `asos`、`is-os`）、`rs`（别名 `row`、`row-stationary`）、
`ws-is`（别名 `wsis`、`dual`）。

