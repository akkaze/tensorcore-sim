# 数据流：把算子折进阵列

> 本页讲脉动阵列怎么把算子折进 $H\times W$ 的阵列：三张 demand 矩阵与 fold。
> 对角波前见 [skew](dataflows-skew.md)，逐拍那份发货单见 [demand](dataflows-demand.md)，
> 七种变体见[数据流变体](dataflows-variants.md)，驻留换来的 DRAM 字节见
> [驻留与访问量](dataflows-reuse.md)。

> **适用范围**：这七种数据流都是**脉动阵列**的映射，`--dataflow` 也只属于
> `--impl systolic`。MX 与广播外积没有 fold：MX 的驻留由 `reuse` / `npe` 决定、
> $K$ 在输出 tile 内串行累加；广播外积每拍一次秩 1 更新，驻留不由数据流选，而由
> `--sram-kb` 的容量算出来（见[访存侧](outer.md)）。两者的每拍行为见
> [MX tensor core](mxcore.md) 与 [广播外积](outer.md)。

内置七种数据流。每种架构都是**参数化模板**：阵列尺寸、SRAM、元素位宽、带宽、
数据流都可以单独覆盖。

后面的阵列图都是矩阵：一个格子一个 PE，行 / 列就是阵列的 `m` / `n`，格内文字是
该单元驻留的数据；顶上那根箭头是每拍的流入方向，底部箭头是流出方向。

> 模板与变体分几页：本页讲 fold，波前与 demand 各占一页，各变体见
> [数据流变体](dataflows-variants.md)。

## 三个概念：fold、skew 与 demand

仿真不逐 PE 建模，而是按 SCALE-Sim 的方式为每种数据流生成三张 **demand 矩阵**
（ifmap / filter / ofmap）。看懂后面七个模板只需要三个概念：

- **fold**：阵列只有 $H\times W$，装不下整个算子，所以先按阵列尺寸把它切成块，尾块
  补零——切出来的每一块叫一个 fold，fold 之间串行。
- **skew**：$H$ 行 $W$ 列个 PE 不可能同拍拿到同一份数据（阵列边上每拍只灌得进一个
  元素），所以把注入时刻沿行列错开，让它们排成一条对角波前。
- **demand**：错开之后，「第 $t$ 拍、每个端口、送哪个元素」就成了一张表，一行一拍。
  这张表就是 demand 矩阵；模拟器照着它推进，每行查一次片上缓冲，缺了才发访存请求。

这一页只展开 fold；skew 与 demand 各自成页，链接在上面三行里。

### fold：把算子切成阵列大小的块

阵列只有 $H\times W$，整个算子装不下，先按阵列尺寸把「铺在阵列上的两维」切成
fold，尾块补零：

$$
F=\left\lceil\frac{M}{H}\right\rceil\left\lceil\frac{N}{W}\right\rceil,
\qquad
M'=H\left\lceil\frac{M}{H}\right\rceil,\qquad
N'=W\left\lceil\frac{N}{W}\right\rceil
$$

`os` 铺在阵列上的是 $M\times N$，上式就是它的 fold 数；`ws` 铺 $K\times N$、
`is` 铺 $K\times M$，把 $(M,N)$ 换成对应的两维即可。下图是 `os` 骨架：$3\times3$
的输出块按 $2\times2$ 阵列切成 4 个 fold，行、列各补到 4。

<figure class="fig">
  <img class="fig-light" src="../assets/df-fold.svg" alt="os 的 fold：3×3 输出块按 2×2 阵列切成 4 块，同一 fold 的格子同色，右列与末行是补零格">
  <img class="fig-dark" src="../assets/df-fold-dark.svg" alt="os 的 fold：3×3 输出块按 2×2 阵列切成 4 块，同一 fold 的格子同色，右列与末行是补零格">
</figure>

- 4 个 fold 按 `f{行}{列}` 编号，与阵列的 `(r, c)` 不是一回事：`f01` 是「第 0 行
  fold、第 1 列 fold」；
- 2×2 阵列一次只装 4 个输出，所以 3×3 的算子要补到 4×4；
- 最右一列、最下一行是补零格，占拍数、不产生 MAC；
- 补零比例 `M'N'/(MN) = 16/9`，fold 越多尾块浪费越明显，这就是映射效率的来源。
