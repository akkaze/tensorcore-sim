// 集群切分轴的总周期：M / N / K 三种切法在 P = 1 / 2 / 4 / 8 下的实测。
// 32x32 阵列、fp32、8 通道、256 KiB SRAM、M=128、N=K=2048，所有集群共享同一条
// 片外带宽，所以曲线可能随 P 变差。数据见 docs/onchip-parallelism.md 第 6 节。
#import "chart-kit.typ": *

#show: setup
#import "@preview/cetz:0.4.2": canvas, draw

// (P, 总周期 / 10^6)
#let m = ((1, 0.960), (2, 0.744), (4, 0.893), (8, 1.504))
#let n = ((1, 0.960), (2, 0.802), (4, 0.751), (8, 0.726))
#let k = ((1, 0.960), (2, 0.530), (4, 0.336), (8, 0.301))

#let W = 8.8
#let H = 3.9
#let x0 = 1.32
#let x1 = 6.55
#let y0 = 0.78
#let y1 = 3.3
#let X = p => x0 + calc.log(p, base: 2) / 3 * (x1 - x0)
#let Y = t => y0 + t / 1.6 * (y1 - y0)

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  for t in (0, 0.4, 0.8, 1.2, 1.6) {
    line((x0, Y(t)), (x1, Y(t)), stroke: 0.4pt + c-grid)
    content((x0 - 0.1, Y(t)), tick(if t == 0 { "0" } else { str(t) + " M" }), anchor: "east")
  }
  for p in (1, 2, 4, 8) {
    content((X(p), y0 - 0.18), tick(str(p)), anchor: "north")
  }
  content(((x0 + x1) / 2, y0 - 0.55), note([集群数 $P$（对数刻度）]), anchor: "north")
  content(
    (0.16, (y0 + y1) / 2),
    std.rotate(-90deg)[总周期（百万拍）],
    anchor: "center",
  )

  let series-line(pts, color, dash: none) = {
    line(
      ..pts.map(((p, t)) => (X(p), Y(t))),
      stroke: (paint: color, thickness: 1.6pt, dash: dash),
    )
    for (p, t) in pts {
      circle((X(p), Y(t)), radius: 0.06, fill: color, stroke: none)
    }
  }

  series-line(m, series.at(0))
  series-line(n, series.at(1))
  series-line(k, series.at(3))

  // 右端数值：三者在 P=8 处已经差了 5 倍，直接标在曲线末端
  for (pts, color, txt) in (
    (m, series.at(0), "1.50 M · 0.64×"),
    (n, series.at(1), "0.73 M · 1.32×"),
    (k, series.at(3), "0.30 M · 3.19×"),
  ) {
    let (p, t) = pts.last()
    content((X(p) + 0.12, Y(t)), text(size: 8pt, fill: color)[#txt], anchor: "west")
  }

  let legend = (
    ("M 切（复制权重）", series.at(0)),
    ("N 切（复制激活）", series.at(1)),
    ("K 切（付 partial 归约）", series.at(3)),
  )
  for (i, (name, color)) in legend.enumerate() {
    let lx = x0 + 0.15
    let ly = y1 - 0.25 - i * 0.28
    line((lx, ly), (lx + 0.42, ly), stroke: (paint: color, thickness: 1.6pt))
    content((lx + 0.52, ly), text(size: 8.5pt)[#name], anchor: "west")
  }
}))
