# 三种架构总览

> 本页是三种架构的入口与对比：分层、共同数学对象、参数归属、三族差异对照，以及
> 同一 GEMM 上的实测横向对比。每族的细节各占一页：[脉动阵列](systolic.md) ·
> [MX tensor core](mxcore.md) · [广播外积](outer.md)。

模拟器描述的是**一族矩阵乘法实现**，不是某一块阵列。实现由两层决定：外层是
**family（大实现）**，内层是这个 family 自己的**variant（小实现）**。把两层
分开，`as` / `ws` / `os` 才不会被拉平成和另一个引擎并列的名字。

<figure class="fig">
  <img class="fig-light" src="../assets/family-layers.svg" alt="树形分层：根是「一次仿真调用」，分出 systolic / mxcore / outer 三条族枝；每条枝左半是 family 的阵列参数，右半是这一族自己的 variant——脉动一枝挂 ws、os、is、ws-os、ws-is、as-os、rs，MX 一枝挂 v×npe 与 reuse 深度，外积一枝挂 rows×cols 与 pipe=0 同拍">
  <img class="fig-dark" src="../assets/family-layers-dark.svg" alt="树形分层：根是「一次仿真调用」，分出 systolic / mxcore / outer 三条族枝；每条枝左半是 family 的阵列参数，右半是这一族自己的 variant——脉动一枝挂 ws、os、is、ws-os、ws-is、as-os、rs，MX 一枝挂 v×npe 与 reuse 深度，外积一枝挂 rows×cols 与 pipe=0 同拍">
</figure>

- **根只选一次 family**：一次仿真调用先在 `systolic` / `mxcore` / `outer` 里挑一族，这一步定的是阵列结构。
- **variant 挂在族的枝上，不跟族并列**：`ws` / `as-os` 只出现在脉动这一枝里，它们是这一族内部的调度，不是第四、第五种架构。
- **每条枝左半是 family 参数，右半是 variant**：虚线左边那些旋钮换族就变（`--height × --width` 归脉动与外积、`--vector-size × --npe` 只归 MX），虚线右边只是族内换调度与流水。
- **MX 与外积没有命名变体**：取什么参数就是什么变体——MX 是点积深度 × 并行单元数 × 复用深度的组合，外积是 tile 行列与固定延迟。
- 三族的强调色与后三页一致：脉动青色、MX 粉色、广播外积琥珀色，同一颜色在别处出现即指同一族。

`--dataflow` / `--clusters` 只对 `systolic` 生效，`--vector-size` 等只对
`mxcore` 生效；`--height` / `--width` 由 systolic 与 outer 共用，`--pipe-regs`
由 mxcore 与 outer 共用。用错 family 会直接报错，而不是被悄悄忽略。

**元素格式不在这个分层里**：`--mx-format` / `--block-size` / `--no-quantize`
描述的是操作数的元素格式与共享缩放，属于 datapath 与 memory，三族通用。MX 格式
不是第三族，脉动阵列和广播外积一样能跑 fp4；三族只是按配置里的内存线宽去算 cache
line 占用与 DRAM 流量。细节见 [数据通路与混合精度](datapath.md)。

```bash
tensorcore gemm --m 128 --n 128 --k 128 --mx-format fp4 --impl mxcore
tensorcore gemm --preset mxcore-32x32 --m 256 --n 256 --k 256
tensorcore gemm --preset outer-32x32 --m 128 --n 128 --k 128
tensorcore presets        # 三个 family 的模板都会列出
```

> 同一 GEMM 上的横向对比、启动代价与形状适配见[三族横向对比与场景](implementations-cross.md)。

## 三族共同的数学对象

三族算的是同一个矩阵乘法

$$
C[M,N]=A[M,K]\cdot B[K,N],\qquad
C_{ij}=\sum_{p=0}^{K-1}A_{ip}B_{pj}
$$

差别只在**怎么切分这个求和**：每个实现都把手上的 MAC 阵列铺到 `C` 的一个 tile
上，再把三个维度中的一个铺到时间（拍）上，剩下的维度送进阵列当数据流。三页细节
都用同一顺序展开：先写它真正计算的式子，再写每拍算什么、算多少拍，最后才是性能
与代价分析。

记号在三页里通用。脉动的 $H \times W$ 是阵列的行 × 列，外积的 $R \times C$ 是它的
`--height` / `--width`，MX 则用 $V$（点积深度）、$N_{PE}$（并行点积单元数）和
$R_{\text{reuse}}$（A 行复用深度）。$P_c$ 是脉动阵列的集群数，$b_A,b_W,b_C$ 是
激活、权重、累加器的位宽，$p$ 是 MX 的打包因子（同一通道装几个元素），$L$ 是一条
DRAM 事务的字节数（默认 64 B）。

## 三种架构

- [脉动阵列](systolic.md)：$H\times W$ 阵列，demand 矩阵逐拍驱动，`ws` / `os` /
  `is` 三套骨架加四种驻留变体。
- [MX tensor core](mxcore.md)：$V\times N_{PE}$ 点积阵列，tile 循环 + 每 32 元素
  共享一个 `E8M0` 指数。
- [广播外积](outer.md)：$R\times C$ 阵列，每拍一次秩 1 更新，累加器全在本地。

三条带自上而下就是这三族，同一列的三张卡问的是同一件事：

<figure class="fig">
  <img class="fig-light" src="../assets/family-bands.svg" alt="三条族带并列：脉动（H×W 阵列 / demand 逐拍驱动、K 切成几段轮流算且每段都要重填阵列、复用定生死）、MX（V×N_PE 阵列、点积深度进流水、每 tile 重读 B）、外积（R×C 阵列秩 1 更新、K 整段发出去只留固定延迟、缓冲按容量切面板）；左侧竖排族名与族色条">
  <img class="fig-dark" src="../assets/family-bands-dark.svg" alt="三条族带并列：脉动（H×W 阵列 / demand 逐拍驱动、K 切成几段轮流算且每段都要重填阵列、复用定生死）、MX（V×N_PE 阵列、点积深度进流水、每 tile 重读 B）、外积（R×C 阵列秩 1 更新、K 整段发出去只留固定延迟、缓冲按容量切面板）；左侧竖排族名与族色条">
</figure>

- 第一列是**阵列与一拍**：脉动要一张 demand 矩阵逐拍喂，MX 是点积阵列按 tile 走流水，外积每拍只做一次秩 1 更新——这一列决定「一拍退休多少」，也就是计算周期的下限。
- 第二列是**归约维落在哪**：脉动把 $K$ 切成几段（即 fold）轮流算，每换一段，阵列都得先填满、算完再排空，段数越多这种空转越多；MX 把点积深度 $V$ 放进流水，付的是灌满流水的那几拍；外积把整个 $K$ 塞进发射槽、只留一个固定延迟。小 $K$ 与大 $K$ 谁吃亏，差别就在这一列（见下文「小 K 与多段 GEMM」）。
- 第三列是**瓶颈在哪**：脉动看权重/激活能不能同时驻留（`ws` 淘汰到 2×，`ws-is` 只读唯一数据、11%），MX 每个 tile 重读 $B$，外积的复用则全由缓冲容量买——面板装得下就只读唯一数据、stall 归零，装不下才每 tile 重读 $A$、$B$。同一块 $1024^3$ 上三者的 compute 相差不到 5%，差距全在这一列。
- 三条带左侧的族色只用来区分，不含语义。

## 三族共性与差异

三族在**记账口径**上是同一件事，区别只在**怎么切这个求和**。先把共性钉住，剩下的
才是选型时要看的差异。

### 共性

- **同一个数学对象**：三族算的都是 $C=AB$，$K$ 是归约维；输出都按 tile 写回，写回宽度
  恒为累加器位宽。
- **同一套时间账**：$T=T_{\text{compute}}+T_{\text{stall}}$。compute 由「每拍退休多少 ×
  多少拍」算出，stall 全部来自缺失请求在 Ramulator 里的真实等待；外积在
  `--double-buffer` 下把预取与计算重叠，两段取 $\max$ 而不是相加。
- **同一套访存口径**：元素按位宽折成 cache line、按 $L$ 字节事务发请求；命中不占周期，
  未命中才计 stall；带宽、通道数、交错粒度三族共用同一组旋钮。
- **同一组外围参数**：SRAM 容量与 bank、数据通路位宽、DRAM 配置都与族无关，换族只换
  阵列与调度那一层。
- **等面积下算力等价**：同为 256 MAC/cycle 时，$1024^3$ 上三族的 compute 相差不到 5%。
  所以「哪族更快」不是算力的差别，而是下面几行的差别。

### 差异

| 维度 | [脉动阵列](systolic.md) | [MX tensor core](mxcore.md) | [广播外积](outer.md) |
|---|---|---|---|
| 阵列 | $H\times W$，demand 矩阵逐拍驱动 | $V\times N_{\text{PE}}$，每 32 元素共享一个指数 | $R\times C$，每拍一次秩 1 更新 |
| 计算对象 | tile 内 $H\times W$ 个 $C$ 元素 | tile 内 $R_{\text{reuse}}\times N_{\text{PE}}$ 个 $C$ 元素 | tile 内 $R\times C$ 个 $C$ 元素 |
| 一拍退休 | 一行 demand，每端口 1 个元素 | 一个 beat：$V\cdot N_{\text{PE}}\cdot p$ MAC | 一次外积：$R\cdot C$ MAC |
| 归约维去哪 | `ws` / `is` 进阵列，`os` 在 fold 内流过 | 折成 $I$ 个 beat | 摊进发射槽，共 $K$ 拍 |
| 换 tile 的代价 | $H+W-2$ 拍波前（注水 + 排空） | $R_{\text{pipe}}+O_{\text{tile}}$ 拍 | 无，只在结尾付一次 $R_{\text{pipe}}$ |
| 片上访存粒度 | 逐元素 → $L$ 字节行 | 整 tile 字节 ÷ TCDM 带宽 | 整 tile 字节 ÷ DRAM；容量切面板，bank 按一拍的两个向量打分 |
| 复用瓶颈 | 驻留操作数能否覆盖另一维：`ws` 权重被淘汰，stall 2×；`ws-is` 只读唯一数据，11% | 每个 tile 重读 $B$，stall 3× | 复用全由缓冲容量买：512 KiB 时 $B$ 只重读 10 次、stall 归零；装不下面板就每 tile 重读 $A$、$B$，stall 4× |
| 额外代价 | bank 冲突、split-$K$ 归约、布局转换 | tile 流超过计算周期时挨饿 | 缓冲 bank 冲突（`--buffer-layout` 不配对时向量跨步取字）、面板装不下时的重读 |
| $K=1$ 的启动代价 | 理想值的 19 倍 | 3 倍 | 1 倍，贴住下界 |
| 等面积 $1024^3$ | 529 GOPS | 149 GOPS | 615 GOPS |

前三行说的是「算什么」，中间三行说的是「换 tile 要付多少」，最后两行是实测——条件与
曲线都在下一节。

三种模型的周期不能互相套用：脉动的 $T_{\text{compute}}$ 随 fold 数线性增长，而且每换一段
$K$ 都要先把阵列填满、算完再排空，这段空转按段数叠加；MX 的每 tile 代价是灌满流水的那
几拍，而不是重填阵列；外积把整个 $K$ 摊进发射槽后只留一个固定延迟。同一 GEMM 下三者的
比值，本质上就是「每拍 MAC 数 × 填充占空比」的比值。

> 三族在同一道 GEMM 上的对比、启动代价与场景选择见[三族横向对比与场景](implementations-cross.md)。
