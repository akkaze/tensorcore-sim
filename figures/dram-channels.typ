// 通道数对 stall 与总周期的影响 —— memory-parallelism 页第 7 节。
// 8 通道、GEMM 128×2048×2048、32×32 ws fp32、双缓冲；每个点都重跑确认过。
//
//   typst compile docs/figures/dram-channels.typ docs/assets/dram-channels.svg -f svg
//   typst compile --input dark=1 docs/figures/dram-channels.typ docs/assets/dram-channels-dark.svg -f svg
//   typst compile docs/figures/dram-channels.typ /tmp/dram-channels.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

// (通道数, stall 周期, 总周期)
#let pts = (
  (1, 6243038, 7152349),
  (2, 2666771, 3576082),
  (4, 881577, 1790888),
  (8, 50580, 959891),
  (16, 14271, 923582),
)

#let c-cmp = 909311

#let W = 8.6
#let H = 4.4
#let x0 = 1.05
#let x1 = W - 0.25
#let y0 = 0.78
#let y1 = H - 0.55

// 横轴：log2(通道数) = 0..4；纵轴：10^4..10^7 对数
#let X(n) = x0 + calc.log(n, base: 2) / 4 * (x1 - x0)
#let Y(c) = y0 + (calc.log(c, base: 10) - 4) / 3 * (y1 - y0)

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  for (e, s) in ((4, [$10^4$]), (5, [$10^5$]), (6, [$10^6$]), (7, [$10^7$])) {
    let y = Y(calc.pow(10, e))
    line((x0, y), (x1, y), stroke: 0.4pt + c-grid)
    content((x0 - 0.12, y), tick(s), anchor: "east")
  }
  for n in (1, 2, 4, 8, 16) {
    line((X(n), y0), (X(n), y1), stroke: 0.4pt + c-grid)
    content((X(n), y0 - 0.20), tick(str(n)), anchor: "north")
  }

  content(((x0 + x1) / 2, y0 - 0.62), note([通道数 $N_"ch"$（对数刻度）]), anchor: "north")
  content((0.28, (y0 + y1) / 2), std.rotate(-90deg)[周期（对数刻度）], anchor: "center")

  // 计算墙：与通道数无关
  line((x0, Y(c-cmp)), (x1, Y(c-cmp)),
    stroke: (paint: series.at(6), thickness: 0.9pt, dash: "dashed"))
  content((X(2) + 0.06, Y(c-cmp) - 0.14),
    text(size: 7.6pt, fill: series.at(6))[计算周期 909 k], anchor: "north-west")

  // 两条曲线
  let total = pts.map(((n, s, t)) => (X(n), Y(t)))
  let stall = pts.map(((n, s, t)) => (X(n), Y(s)))
  line(..total, stroke: 1.6pt + series.at(0))
  line(..stall, stroke: 1.6pt + series.at(2))
  for (x, y) in total { circle((x, y), radius: 0.058, fill: series.at(0), stroke: none) }
  for (x, y) in stall { circle((x, y), radius: 0.058, fill: series.at(2), stroke: none) }

  // 端点数值与加速比
  content((X(1) + 0.10, Y(7152349) + 0.12), tick([7.15 M · 1.00×]), anchor: "west")
  content((X(1) + 0.10, Y(6243038) - 0.20), tick([6.24 M]), anchor: "west")
  content((X(8) - 0.06, Y(50580) - 0.16), tick([50.6 k]), anchor: "north-east")
  content((X(16) - 0.05, Y(923582) + 0.12), tick([924 k · 7.75×]), anchor: "south-east")
  content((X(16) - 0.05, Y(14271) - 0.16), tick([14.3 k]), anchor: "north-east")

  // 图例：右上角空白区
  let lx = x1 - 1.72
  let ly = y1 - 0.12
  line((lx, ly), (lx + 0.42, ly), stroke: 1.6pt + series.at(0))
  content((lx + 0.52, ly), note([总周期]), anchor: "west")
  line((lx, ly - 0.28), (lx + 0.42, ly - 0.28), stroke: 1.6pt + series.at(2))
  content((lx + 0.52, ly - 0.28), note([stall 周期]), anchor: "west")
}))
