// 通道数与集群数：固定 16 通道、按 N 切，只改 --clusters 的总周期与理想线性缩放。
// 理想线是「总周期 / P」，实测离它越远，说明共享带宽或复制流量开始吃收益。
#import "chart-kit.typ": *

#show: setup
#import "@preview/cetz:0.4.2": canvas, draw

// (P, 总周期 / 10^6)
#let meas = ((1, 5.781), (2, 3.049), (4, 1.802))
#let base = 5.781
#let ideal = ((1, 5.781), (2, 2.891), (4, 1.445))

#let W = 8.2
#let H = 3.9
#let x0 = 1.05
#let x1 = W - 1.55
#let y0 = 0.85
#let y1 = 3.3
#let X = p => x0 + calc.log(p, base: 2) / 2 * (x1 - x0)
#let Y = t => y0 + t / 6 * (y1 - y0)

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  for t in (0, 2, 4, 6) {
    line((x0, Y(t)), (x1, Y(t)), stroke: 0.4pt + c-grid)
    content((x0 - 0.1, Y(t)), tick(if t == 0 { "0" } else { str(t) + " M" }), anchor: "east")
  }
  for p in (1, 2, 4) {
    content((X(p), y0 - 0.18), tick(str(p)), anchor: "north")
  }
  content(((x0 + x1) / 2, y0 - 0.55), note([集群数 $P$（对数刻度）]), anchor: "north")
  content((0.22, (y0 + y1) / 2), std.rotate(-90deg)[总周期（百万拍）], anchor: "center")

  line(
    ..ideal.map(((p, t)) => (X(p), Y(t))),
    stroke: (paint: c-muted, thickness: 0.9pt, dash: "dashed"),
  )
  for (p, t) in ideal {
    circle((X(p), Y(t)), radius: 0.05, fill: none, stroke: 0.9pt + c-muted)
  }
  content((X(4) - 0.12, Y(1.445) - 0.3), note([理想 $1\/P$]), anchor: "east")

  line(
    ..meas.map(((p, t)) => (X(p), Y(t))),
    stroke: (paint: series.at(0), thickness: 1.7pt),
  )
  for (p, t) in meas {
    circle((X(p), Y(t)), radius: 0.065, fill: series.at(0), stroke: none)
  }

  // 每个点标出相对 P=1 的加速比
  for (p, t, txt) in ((1, 5.781, "1.00×"), (2, 3.049, "1.90×"), (4, 1.802, "3.21×")) {
    content((X(p) + 0.12, Y(t)), text(size: 8.5pt, fill: series.at(0))[#txt], anchor: "west")
  }

  let legend = (
    ("实测（按 N 切）", series.at(0), none),
    ("理想线性缩放", c-muted, "dashed"),
  )
  for (i, (name, color, dash)) in legend.enumerate() {
    let lx = x0 + 0.1
    let ly = y0 + 0.3 + i * 0.28
    line((lx, ly), (lx + 0.42, ly), stroke: (paint: color, thickness: 1.5pt, dash: dash))
    content((lx + 0.52, ly), text(size: 8.5pt)[#name], anchor: "west")
  }
}))
