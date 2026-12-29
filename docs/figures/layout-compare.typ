// 三种地址生成器（交错布局）的实测对比 —— onchip-parallelism 第 6 节。
// 16 通道、单集群、8 bank × 16 B、fp32、自动 τ、GEMM 128×2048×2048、32×32 ws；
// 三档都重跑核对过。
//
//   typst compile docs/figures/layout-compare.typ docs/assets/layout-compare.svg -f svg
//   typst compile --input dark=1 docs/figures/layout-compare.typ docs/assets/layout-compare-dark.svg -f svg
//   typst compile docs/figures/layout-compare.typ /tmp/layout-compare.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

// (地址生成器, bank 冲突周期, 总周期)
#let pts = (
  ("channel", 4562944, 5781606),
  ("token", 4038656, 5257318),
  ("skewed", 3809280, 5027420),
)

#let W = 8.6
#let H = 4.5
#let x0 = 1.18
#let x1 = W - 0.38
#let y0 = 1.05
#let y1 = H - 0.62

#let ymin = 3400000
#let ymax = 6500000

// 三档在横轴上等距（无先后顺序），点放在每格中间
#let X(i) = x0 + (i + 0.5) / 3 * (x1 - x0)
#let Y(c) = y0 + (c - ymin) / (ymax - ymin) * (y1 - y0)

#let mval(v) = str(calc.round(v / 1000000, digits: 2))

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  // 纵轴：3.5 M .. 6.0 M，每 0.5 M 一条
  for k in range(0, 6) {
    let v = 3500000 + k * 500000
    let y = Y(v)
    line((x0, y), (x1, y), stroke: 0.4pt + c-grid)
    content((x0 - 0.12, y), tick([#(v / 1000000) M]), anchor: "east")
  }
  line((x0, y0), (x0, y1), stroke: 0.6pt + c-frame)

  // 横轴标签与三档名字
  for (i, (name, ..)) in pts.enumerate() {
    content((X(i), y0 - 0.22), tick(name), anchor: "north")
  }
  content(((x0 + x1) / 2, y0 - 0.66), note([
    地址生成器：三种交错布局，其余配置完全相同
  ]), anchor: "north")
  content((0.22, (y0 + y1) / 2), std.rotate(-90deg, reflow: true)[
    #text(size: 7.4pt, fill: c-muted)[周期]
  ], anchor: "center")

  // 两条线之间的差：与布局无关的那部分
  let tot = pts.enumerate().map(((i, (_, _, t))) => (X(i), Y(t)))
  let bn = pts.enumerate().map(((i, (_, b, _))) => (X(i), Y(b)))
  line(
    ..tot,
    ..bn.rev(),
    close: true,
    fill: series.at(0).transparentize(90%),
    stroke: none,
  )
  // 两条折线
  line(..tot, stroke: 1.6pt + series.at(0))
  line(..bn, stroke: 1.6pt + series.at(2))
  for (i, (_, b, t)) in pts.enumerate() {
    circle((X(i), Y(t)), radius: 0.062, fill: series.at(0), stroke: none)
    circle((X(i), Y(b)), radius: 0.062, fill: series.at(2), stroke: none)
    content((X(i), Y(t) + 0.14), tick([#mval(t) M]), anchor: "south")
    content((X(i), Y(b) - 0.14), tick([#mval(b) M]), anchor: "north")
  }

  // 图例：右上角，避开三条曲线的数值标签
  let lx = x1 - 2.45
  let ly = y1 - 0.14
  line((lx, ly), (lx + 0.40, ly), stroke: 1.6pt + series.at(0))
  content((lx + 0.50, ly), note([总周期]), anchor: "west")
  line((lx, ly - 0.26), (lx + 0.40, ly - 0.26), stroke: 1.6pt + series.at(2))
  content((lx + 0.50, ly - 0.26), note([bank 冲突周期]), anchor: "west")
}))
