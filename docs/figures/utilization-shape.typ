// 阵列形状 × GEMM 形状 → 有效利用率 —— dataflows 页 skew 段之后。
// 等面积 256 MAC（H·W = 256），GEMM 512×512×512 与 128×512×512，ws、fp32、16 通道，
// 7 个形状各重跑一次（compute utilization 取报告值）。
//
//   typst compile docs/figures/utilization-shape.typ docs/assets/utilization-shape.svg -f svg
//   typst compile --input dark=1 docs/figures/utilization-shape.typ docs/assets/utilization-shape-dark.svg -f svg
//   typst compile docs/figures/utilization-shape.typ /tmp/utilization-shape.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

// (H, W, compute utilization：M=512, M=128)  —— W = 256 / H
#let pts = (
  (2, 128, 66.6, 49.6),
  (4, 64, 79.4, 64.7),
  (8, 32, 86.9, 73.6),
  (16, 16, 89.4, 73.6),
  (32, 8, 86.9, 64.7),
  (64, 4, 79.4, 49.6),
  (128, 2, 66.6, 33.3),
)

#let W = 8.6
#let H = 4.6
#let x0 = 1.30
#let x1 = W - 0.30
#let y0 = 1.05
#let y1 = H - 0.62

// 横轴：log2(H)，H = 2 .. 128 等距；纵轴：0 .. 100 %
#let X(h) = x0 + (calc.log(h, base: 2) - 1) / 6 * (x1 - x0)
#let Y(u) = y0 + u / 100 * (y1 - y0)

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  for u in (0, 25, 50, 75, 100) {
    let y = Y(u)
    draw.line((x0, y), (x1, y), stroke: 0.4pt + c-grid)
    draw.content((x0 - 0.12, y), tick([#u%]), anchor: "east")
  }
  draw.line((x0, y0), (x0, y1), stroke: 0.6pt + c-frame)

  for (h, w, ..) in pts {
    draw.content((X(h), y0 - 0.20), tick([#h]), anchor: "north")
  }
  draw.content(
    ((x0 + x1) / 2, y0 - 0.52),
    note([阵列行数 $H$（面积固定，$W = 256\/H$）]),
    anchor: "north",
  )
  draw.content(
    (0.20, (y0 + y1) / 2),
    std.rotate(-90deg, reflow: true)[
      #text(size: 7pt, fill: c-muted)[compute utilization]
    ],
    anchor: "center",
  )

  // 两条曲线
  let sq = pts.map(((h, w, a, _)) => (X(h), Y(a)))
  let tall = pts.map(((h, w, _, b)) => (X(h), Y(b)))
  draw.line(..sq, stroke: 1.6pt + series.at(0))
  draw.line(..tall, stroke: 1.6pt + series.at(2))
  for (p, c) in ((sq, series.at(0)), (tall, series.at(2))) {
    for pt in p {
      draw.circle(pt, radius: 0.058, fill: c, stroke: none)
    }
  }

  // 关键数值：峰值放点上方，两端放点上方／下方
  draw.content((X(16), Y(89.4) + 0.12), tick([89.4%]), anchor: "south")
  draw.content((X(128), Y(66.6) + 0.16), tick([66.6%]), anchor: "south")
  draw.content((X(128), Y(33.3) - 0.16), tick([33.3%]), anchor: "north")

  // 图例：左下空白区（曲线最低点之上留出两行）
  let lx = x0 + 0.15
  let ly = Y(18)
  draw.line((lx, ly), (lx + 0.40, ly), stroke: 1.6pt + series.at(0))
  draw.content((lx + 0.50, ly), note([$512^3$（M=512）]), anchor: "west")
  draw.line((lx, ly - 0.26), (lx + 0.40, ly - 0.26), stroke: 1.6pt + series.at(2))
  draw.content((lx + 0.50, ly - 0.26), note([$128 times 512^2$（M=128）]), anchor: "west")
}))
