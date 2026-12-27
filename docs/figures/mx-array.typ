// MX 阵列层：NPE 个 PE 并排，同一份 A/B 每拍广播一次，各自出 dot_out。
//
//   typst compile docs/figures/mx-array.typ docs/assets/mx-array.svg -f svg
//   typst compile --input dark=1 docs/figures/mx-array.typ docs/assets/mx-array-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let cx = (1.75, 3.6, 5.45, 7.3, 9.7)
#let names = ("PE0", "PE1", "PE2", "PE3", "PE31")

#enlarge(canvas({
  import draw: *

  lbl((0.1, 6.85), [#strong[阵列层：$N_"PE"$ 个 PE 并排，同一份操作数每拍广播一次]], size: 8.8pt, color: c-fg)
  lbl((0.1, 6.45), [每个 PE 就是上图画的那套数据通路，一拍退休一个 $V$ 元素点积；$N_"PE"$ 个结果同时落到各自的累加器],
    size: 6.6pt)

  // 顶部广播总线
  lbl((0.85, 5.95), [A 行（$V$ 元素）], anchor: "east", size: 6.2pt)
  fan-out(cx, 5.95, 5.52, color: c-mx)
  lbl((4.6, 6.16), [B 列：每拍 $N_"PE"$ 条，一条进一个 PE], size: 6.2pt)

  // 每个 PE：小加法树 + 累加器
  for (i, x) in cx.enumerate() {
    blk((x - 0.8, 2.9), (x + 0.8, 5.5), [], color: c-mx, fill: c-mx.transparentize(94%))
    add-tree((x - 0.45, x - 0.15, x + 0.15, x + 0.45), 5.05, -0.4, color: c-mx,
      node-r: 0.115, size: 5pt, leaves: true)
    wire((x, 4.13), (x, 3.95), color: c-mx)
    circle((x, 3.83), radius: 0.11, stroke: none, fill: c-mx)
    content((x, 3.3), text(size: 6.6pt, weight: "bold", fill: c-mx, names.at(i)))
  }
  content((8.5, 4.2), text(size: 9pt, fill: c-muted, […]))

  // 底部汇流
  fan-in(cx, 2.55, 2.9, color: c-mx)
  lbl((4.5, 2.35), [$N_"PE"$ 个 `dot_out`：一拍同时写出], anchor: "north", size: 6.2pt)

  lbl((0.1, 1.6), [峰值 = $V dot N_"PE" dot p$ 次 MAC/拍（$p$ 是打包因子，FP4 为 2）；每个 PE 自带 FP32 累加器，$K$ 方向各走各的],
    size: 6.4pt)
  lbl((0.1, 1.15), [一个输出 tile = $R_"reuse" times N_"PE"$ 个元素；A 行驻留在 $R_"reuse"$ 个槽里，B 列逐拍流过],
    size: 6.4pt)
  lbl((10.4, 0.65), [`mx_dotp_array`], anchor: "east", size: 5.8pt)
}))
