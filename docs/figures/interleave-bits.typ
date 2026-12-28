// 交错粒度 $i$ 对 stall 与总周期的影响 —— memory-parallelism 页第 6 节。
// 数据由 8 通道、GEMM 128×2048×2048、32×32 ws fp32 实测（每个点都重跑确认过）。
//
//   typst compile docs/figures/interleave-bits.typ docs/assets/interleave-bits.svg -f svg
//   typst compile --input dark=1 docs/figures/interleave-bits.typ docs/assets/interleave-bits-dark.svg -f svg
//   typst compile docs/figures/interleave-bits.typ /tmp/interleave-bits.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

// (interleave_bits, stall 周期, 总周期)
#let pts = (
  (0, 50580, 959891),
  (3, 54237, 963548),
  (6, 3584836, 4494147),
  (9, 6085528, 6994839),
  (12, 6227157, 7136468),
)

#let W = 8.6
#let H = 4.4
#let x0 = 1.10
#let x1 = W - 0.25
#let y0 = 0.78
#let y1 = H - 0.55

// 横轴：i = 0..12 线性；纵轴：10^4..10^7 对数
#let X(i) = x0 + i / 12 * (x1 - x0)
#let Y(c) = y0 + (calc.log(c, base: 10) - 4) / 3 * (y1 - y0)

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  for (e, s) in ((4, [$10^4$]), (5, [$10^5$]), (6, [$10^6$]), (7, [$10^7$])) {
    let y = Y(calc.pow(10, e))
    line((x0, y), (x1, y), stroke: 0.4pt + c-grid)
    content((x0 - 0.12, y), tick(s), anchor: "east")
  }
  for i in (0, 3, 6, 9, 12) {
    line((X(i), y0), (X(i), y1), stroke: 0.4pt + c-grid)
    content((X(i), y0 - 0.20), tick(str(i)), anchor: "north")
  }

  content(((x0 + x1) / 2, y0 - 0.62), note([
    交错粒度 $i$（每通道连续块 $K = B_"tx" dot 2^i$）\
    64 B → 256 KiB
  ]), anchor: "north")
  content((0.28, (y0 + y1) / 2), std.rotate(-90deg)[周期（对数刻度）], anchor: "center")

  // 拐点：K·N_ch 超过一个 DRAM row
  line((X(4), y0), (X(4), y1), stroke: (paint: series.at(4), thickness: 1pt, dash: "dashed"))
  content((X(4) + 0.10, y1 - 0.06),
    text(size: 7.6pt, fill: series.at(4))[$K N_"ch" = R_"row"$（8 KiB）\
    之后每通道块跨行], anchor: "north-west")

  // 两条曲线
  let stall = pts.map(((i, s, t)) => (X(i), Y(s)))
  let total = pts.map(((i, s, t)) => (X(i), Y(t)))
  line(..total, stroke: 1.6pt + series.at(0))
  line(..stall, stroke: 1.6pt + series.at(2))
  for (x, y) in total { circle((x, y), radius: 0.058, fill: series.at(0), stroke: none) }
  for (x, y) in stall { circle((x, y), radius: 0.058, fill: series.at(2), stroke: none) }

  // 左端与右端的数值
  content((X(0) + 0.12, Y(959891) + 0.12), tick([960 k]), anchor: "west")
  content((X(0) + 0.12, Y(50580) - 0.12), tick([50.6 k]), anchor: "west")
  content((X(12) - 0.10, Y(7136468) + 0.16), tick([7.14 M]), anchor: "east")
  content((X(12) - 0.10, Y(6227157) - 0.16), tick([6.23 M]), anchor: "east")

  // 图例：放在右下角空白区
  let lx = x1 - 1.55
  let ly = y0 + 0.36
  line((lx, ly), (lx + 0.42, ly), stroke: 1.6pt + series.at(0))
  content((lx + 0.52, ly), note([总周期]), anchor: "west")
  line((lx, ly - 0.28), (lx + 0.42, ly - 0.28), stroke: 1.6pt + series.at(2))
  content((lx + 0.52, ly - 0.28), note([stall 周期]), anchor: "west")
}))
