// 一个 MX PE 的数据通路：乘法器 → 对齐移位 → 加法树 → FP32 累加器（带
// operand_d 回灌）→ 归一化舍入。对应 RTL 里的 mx_dotp。
//
//   typst compile docs/figures/mx-pe.typ docs/assets/mx-pe.svg -f svg
//   typst compile --input dark=1 docs/figures/mx-pe.typ docs/assets/mx-pe-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#enlarge(canvas({
  import draw: *

  lbl((0.1, 10.45), [#strong[一个 MX PE：一拍做完一个 $V$ 元素点积]], size: 8.8pt, color: c-fg, weight: "bold")
  lbl((0.1, 10.02), [$V$ = `vector_size`，等于一个 MX block；累加器是 FP32，$p$ 个打包点积共用一套乘法器],
    size: 6.6pt)

  // 两个操作数向量
  blk((1.2, 8.55), (3.4, 9.25), [a`[V]`], color: c-mx, fill: c-mx.transparentize(90%))
  blk((6.5, 8.55), (8.7, 9.25), [b`[V]`], color: c-mx, fill: c-mx.transparentize(90%))
  wire((2.3, 8.55), (2.3, 8.27))
  wire((7.6, 8.55), (7.6, 8.27))

  // 乘法阵列与对齐
  blk((0.9, 7.55), (9.0, 8.25), [V 路并行乘法（元素 × 块内 E8M0 缩放）], color: c-mx)
  wire((4.95, 7.55), (4.95, 7.37))
  blk((2.5, 6.75), (7.4, 7.35), [乘积对齐 / 移位], color: c-mx)

  // 组合加法树
  add-tree((3.3, 4.4, 5.5, 6.6), 6.75, -0.52, color: c-mx)
  lbl((2.4, 6.0), [组合加法树（log₂ $V$ 级）], anchor: "east", size: 6.2pt)
  wire((4.95, 5.54), (4.95, 5.33))

  // FP32 累加器，operand_d 从右侧回灌
  node((4.95, 5.05), [+], color: c-mx, r: 0.27, size: 9pt)
  lbl((5.3, 5.24), [acc FP32], size: 6.0pt)
  wire((9.45, 5.05), (5.24, 5.05), color: c-merge)
  lbl((9.45, 5.25), [`operand_d`：上一轮部分和], anchor: "east", size: 6.2pt, color: c-merge)

  // 舍入与输出
  wire((4.95, 4.78), (4.95, 4.57))
  blk((2.55, 3.95), (7.35, 4.57), [归一化与舍入（FP32 → 输出格式）], color: c-mx)

  // dot_out → 输出缓冲 → 计数器 → 回灌选择
  wire((4.95, 3.95), (4.95, 3.0), (1.5, 3.0), (1.5, 2.78))
  lbl((5.08, 3.5), [`dot_out`], size: 6.2pt)
  blk((0.55, 2.14), (2.45, 2.78), [输出缓冲], color: c-mx)
  wire((2.45, 2.46), (2.83, 2.46))
  blk((2.85, 2.14), (5.75, 2.78), [`first_iter / last_iter`], color: c-mx, size: 6.8pt)
  wire((5.75, 2.46), (5.93, 2.46))
  line((5.95, 2.46), (6.75, 2.94), (7.55, 2.46), (6.75, 1.98), close: true,
    stroke: 0.75pt + c-mx, fill: c-fill)
  content((6.75, 2.46), text(size: 6.2pt, fill: c-mx, [回灌]))
  wire((7.55, 2.46), (7.83, 2.46))
  blk((7.85, 2.14), (9.2, 2.78), [写回 C], color: c-mx)
  lbl((8.5, 1.9), [仅 `last_iter`], anchor: "north", size: 5.9pt)

  // 回灌：绕左侧回到累加器输入
  wire((6.75, 1.98), (6.75, 1.45), (0.3, 1.45), (0.3, 5.05), (4.66, 5.05), color: c-merge)
  lbl((0.5, 1.68), [部分和回灌], size: 6.2pt, color: c-merge)

  lbl((0.1, 0.75), [一拍退休 $V p$ 次 MAC；一个输出 tile 沿 $K$ 累加 $I = \lceil K R_"reuse" / (V p) \rceil$ 拍后才写回],
    size: 6.4pt)
  lbl((9.5, 0.3), [mx_dotp], anchor: "east", size: 5.8pt)
}))
