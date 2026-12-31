# skew：对角波前

> 阵列边上每拍只灌得进一个元素，把注入时刻沿行列错开就形成对角波前。
> fold 见[数据流](dataflows.md)，逐拍的那张表见[demand](dataflows-demand.md)。

阵列边上每拍只灌得进一个元素，可 $H$ 行 $W$ 列个 PE 最终都要吃到数据，所以把注入
时刻沿行列错开：第 $r$ 行晚 $r$ 拍、第 $c$ 列晚 $c$ 拍，$r+c$ 相同的 PE 就落在同一
拍上工作。这就是 skew——把「同时到达」换成「沿对角线依次到达」，每一拍仍有一整条
对角线在干活。所以 $(r,c)$ 单元的输入时刻是

$$
t_{\text{in}}(r,c)=r+c
$$

下图把 $4\times4$ 阵列每格的首拍号写出来，同一条反对角线是一拍：

<figure class="fig">
  <img class="fig-light" src="../assets/df-skew.svg" alt="skew：4×4 阵列每格的首拍号 t = r + c，同一条反对角线同色、同拍启动">
  <img class="fig-dark" src="../assets/df-skew-dark.svg" alt="skew：4×4 阵列每格的首拍号 t = r + c，同一条反对角线同色、同拍启动">
</figure>

- 同一条反对角线 `r + c` 恒定，所以这些格同拍工作；
- 左上角 `t = 0` 先启动，右下角 `t = 6` 最后启动，两端相差 `H + W - 2`；
- 格内数字只是首拍号，同一格在后面还会继续收数据，直到这个 fold 排空。

这条式子与阵列是否正方形无关：$H\neq W$ 时波前照样斜，只是剖面从等边菱形变成梯形，
平台段只有 $|H-W|+1$ 拍、峰值并行度是 $\min(H,W)$。$6\times4$ 的阵列是这样：

<figure class="fig">
  <img class="fig-light" src="../assets/skew-rect.svg" alt="矩形阵列上的波前：6 列 × 4 行，格内是首拍号 r + c，中间三拍每拍 4 个 PE，两端按 1、2、3 递增再递减，共 9 拍">
  <img class="fig-dark" src="../assets/skew-rect-dark.svg" alt="矩形阵列上的波前：6 列 × 4 行，格内是首拍号 r + c，中间三拍每拍 4 个 PE，两端按 1、2、3 递增再递减，共 9 拍">
</figure>

- 波前长度依次是 $1,2,3,4,4,4,3,2,1$：平台段长 $|H-W|+1=3$ 拍，总拍数 $H+W-1=9$；
- 峰值并行度是 $\min(H,W)=4$，平均每拍干活的 PE 数是 $HW/(H+W-1)$——$6\times4$ 为
  $24/9\approx2.7$，$32\times8$ 为 6.6（占峰值 83%），$32\times32$ 只有 16.3（51%）；
- 所以「细长」在波前占空比上占便宜，代价落在 fold 数与端口对称性上：output tile 是
  $H\times W$，两个方向的 fold 与补零会一边倒。
