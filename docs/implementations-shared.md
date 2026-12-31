# 三族共性与差异

> 三族在记账口径上的共性，以及选型时才要看的差异表。三族各自怎么算见
> [脉动阵列](systolic.md)、[MX tensor core](mxcore.md)、[广播外积](outer.md)。

三族在**记账口径**上是同一件事，区别只在**怎么切这个求和**。先把共性钉住，剩下的
才是选型时要看的差异。

## 共性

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

## 差异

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
曲线都在[横向对比](implementations-cross.md)。

三种模型的周期不能互相套用：脉动的 $T_{\text{compute}}$ 随 fold 数线性增长，而且每换一段
$K$ 都要先把阵列填满、算完再排空，这段空转按段数叠加；MX 的每 tile 代价是灌满流水的那
几拍，而不是重填阵列；外积把整个 $K$ 摊进发射槽后只留一个固定延迟。同一 GEMM 下三者的
比值，本质上就是「每拍 MAC 数 × 填充占空比」的比值。
