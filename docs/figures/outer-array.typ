// 广播外积阵列：一拍一次秩 1 更新，没有波前。
//
//   typst compile docs/figures/outer-array.typ docs/assets/outer-array.svg -f svg
//   typst compile --input dark=1 docs/figures/outer-array.typ docs/assets/outer-array-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let col-x = (3.1, 4.5, 5.9, 7.3)
#let row-y = (5.15, 4.05, 2.95, 1.85)
#let half = 0.45

#enlarge(canvas({
  import draw: *

  lbl((0.1, 7.0), [#strong[广播外积阵列：一拍一次秩 1 更新]], size: 8.8pt, color: c-fg)
  lbl((0.1, 6.6), [第 $k$ 拍把 $a[:, k]$ 的一列与 $b[k, :]$ 的一行同时广播给所有 PE，$R times C$ 个 $d_"rc"$ 各做一次 FMA],
    size: 6.6pt)

  // B 的一行广播给各列
  draw.line((2.4, 5.95), (7.3, 5.95), stroke: 0.75pt + c-out)
  for x in col-x {
    draw.line((x, 5.95), (x, row-y.at(0) + half), stroke: 0.75pt + c-out,
      mark: (end: "stealth", fill: c-out, scale: 0.8))
  }
  lbl((2.45, 6.12), [b[k, :]], size: 6.2pt, color: c-out)

  // A 的一列广播给各行
  wire((1.6, row-y.at(0)), (1.6, row-y.at(3)), (2.58, row-y.at(3)), color: c-out)
  for y in row-y.slice(0, 3) {
    draw.line((1.6, y), (2.58, y), stroke: 0.75pt + c-out,
      mark: (end: "stealth", fill: c-out, scale: 0.8))
  }
  lbl((1.45, 3.5), [a[:, k]], anchor: "east", size: 6.2pt, color: c-out)

  // R × C 个累加器
  for y in row-y {
    for x in col-x {
      rect((x - half, y - half), (x + half, y + half),
        radius: 0.06, fill: c-fill, stroke: 0.7pt + c-out)
      content((x, y), text(size: 7pt, fill: c-out, [+]))
    }
  }

  // 结果留在阵列里，整块写回
  wire((7.75, 4.05), (8.05, 4.05), (8.05, 3.1), (8.28, 3.1), color: c-out)
  blk((8.3, 2.55), (9.6, 3.65), [输出缓冲 \ 写回 C], color: c-out)
  lbl((8.95, 2.35), [$K$ 拍后一次], anchor: "north", size: 5.9pt)

  lbl((0.1, 1.0), [$d_"rc" arrow.l.r d_"rc" + a_r dot b_c$：一个 PE 只要一次乘加，没有卷积式的数据流动], size: 6.4pt)
  lbl((0.1, 0.6), [所有 PE 同拍启动、同拍结束：填充只在每个 tile 结尾付一次 $R_"pipe"$ 拍，与 $K$ 无关], size: 6.4pt)
  lbl((0.1, 0.2), [峰值 = $R times C$ 次 MAC/拍；结果留在阵列的累加器里，$K$ 越长越接近峰值], size: 6.4pt)
  lbl((9.6, 0.95), [`outer_array`], anchor: "east", size: 5.8pt)
}))
