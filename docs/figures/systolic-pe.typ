// 脉动阵列：左边一个 PE 的乘加与两个寄存器，右边 4×4 阵列的波前。
//
//   typst compile docs/figures/systolic-pe.typ docs/assets/systolic-pe.svg -f svg
//   typst compile --input dark=1 docs/figures/systolic-pe.typ docs/assets/systolic-pe-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let cell = 0.33
#let pitch = 0.92
#let cx(j) = 6.75 + j * pitch
#let cy(i) = 4.3 - i * pitch

#enlarge(canvas({
  import draw: *

  // ---- 左：一个 PE ----
  lbl((0.15, 6.62), [#strong[一个 PE：两个寄存器 + 一个乘加]], size: 7.6pt, color: c-fg)

  lbl((1.75, 6.2), [`filter`], size: 6.2pt)
  wire((1.6, 6.1), (1.6, 5.72), color: c-sys)
  blk((0.95, 5.1), (2.25, 5.7), [f 寄存器], color: c-sys)
  wire((1.6, 5.1), (1.6, 4.86), color: c-sys)

  node((1.6, 4.6), [$times$], color: c-sys, r: 0.22, size: 9pt)
  lbl((0.15, 4.78), [`ifmap`], size: 6.2pt)
  wire((0.15, 4.6), (1.37, 4.6), color: c-sys)
  wire((1.83, 4.6), (2.95, 4.6), color: c-sys)
  lbl((2.95, 4.78), [`ifmap_out`], anchor: "east", size: 6.2pt)

  // psum 从右侧绕进来，避免与 ifmap 的横向总线交叉
  node((1.6, 2.86), [+], color: c-sys, r: 0.22, size: 9pt)
  wire((1.6, 4.38), (1.6, 3.09), color: c-sys)
  lbl((3.55, 6.2), [`psum_in`], size: 6.2pt)
  wire((3.55, 6.1), (3.55, 2.86), (1.83, 2.86), color: c-sys)
  wire((1.6, 2.64), (1.6, 2.2), color: c-sys)
  lbl((1.75, 2.3), [`psum_out`], size: 6.2pt)

  lbl((0.15, 1.7), [`ws` 下 $T_"in" times T_"out"$ 个 PE 共用一条 ifmap 行总线；], size: 6.2pt)
  lbl((0.15, 1.32), [filter 先载入一次，此后每拍只推进 ifmap 与 psum。], size: 6.2pt)

  // ---- 右：4×4 阵列的波前 ----
  lbl((5.0, 6.62), [#strong[阵列：$i+j$ 相同的 PE 同拍计算]], size: 7.6pt, color: c-fg)

  for i in range(4) {
    for j in range(4) {
      let t = i + j
      let fill = if t == 3 { c-sys.transparentize(78%) } else { c-fill }
      rect((cx(j) - cell, cy(i) - cell), (cx(j) + cell, cy(i) + cell),
        radius: 0.05, fill: fill, stroke: 0.7pt + c-sys)
      content((cx(j), cy(i)), text(size: 6.4pt, fill: if t == 3 { c-sys } else { c-muted }, [$#t$]))
    }
  }

  // 输入方向：行从左边进、每行错开一拍，列从上边进
  wire((5.05, 4.3), (6.4, 4.3), color: c-sys)
  lbl((5.1, 4.48), [`ifmap`], size: 6.0pt)
  wire((6.75, 5.45), (6.75, 4.65), color: c-sys)
  lbl((6.9, 5.5), [`filter`], size: 6.0pt)

  // 同一拍的对角线
  draw.line((cx(0) - cell - 0.12, cy(3) - cell - 0.12), (cx(3) + cell, cy(0) + cell),
    stroke: (paint: c-sys, thickness: 0.6pt, dash: "dashed"))
  lbl((10.05, 3.5), [虚线 = 同一拍], size: 6.0pt, color: c-sys)

  lbl((5.0, 0.72), [格内数字是该 PE 第一个有效乘加的拍号：行与列各延迟一拍注入，所以波前一斜就是 $T_"in" + T_"out" - 2$ 拍],
    size: 6.2pt)
  lbl((5.0, 0.34), [这笔填充每个 fold 只付一次、与大 $K$ 无关，所以 $K$ 越长利用率越接近峰值], size: 6.2pt)
}))
