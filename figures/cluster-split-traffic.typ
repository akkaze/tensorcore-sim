// 集群切分轴的聚合 DRAM 流量：左 panel 读、右 panel 写（MB），P = 2 / 4 / 8。
// 同一组配置（32x32 阵列、fp32、8 通道、256 KiB SRAM、M=128、N=K=2048）。
// 读与写差一个数量级，拆成两块面板各用一套 y 刻度，比取对数好读。
#import "chart-kit.typ": *

#show: setup
#import "@preview/cetz:0.4.2": canvas, draw

// (P, 读 MB, 写 MB)
#let m = ((2, 67.1, 0.5), (4, 83.9, 0.3), (8, 142.6, 0.1))
#let n = ((2, 75.5, 0.5), (4, 71.3, 0.4), (8, 69.2, 0.2))
#let k = ((2, 44.0, 3.1), (4, 25.2, 5.2), (8, 10.6, 9.4))

#let W = 8.8
#let H = 4.15
#let y0 = 0.98
#let y1 = 3.15

// 两块面板的 x 区间；P 从 2 到 8 在对数轴上跨两个 2 倍
#let read-x0 = 1.15
#let read-x1 = 4.2
#let write-x0 = 5.1
#let write-x1 = 8.35
#let X(p, a, b) = a + calc.log(p / 2, base: 2) / 2 * (b - a)

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  // 左：读流量，0..150 MB
  let read-y = q => y0 + q / 150 * (y1 - y0)
  for q in (0, 50, 100, 150) {
    line((read-x0, read-y(q)), (read-x1, read-y(q)), stroke: 0.4pt + c-grid)
    content((read-x0 - 0.08, read-y(q)), tick(str(q)), anchor: "east")
  }
  for p in (2, 4, 8) {
    content((X(p, read-x0, read-x1), y0 - 0.2), tick(str(p)), anchor: "north")
  }
  content(((read-x0 + read-x1) / 2, y0 - 0.58), note([聚合读流量 / MB]), anchor: "north")

  // 右：写流量，0..10 MB
  let write-y = q => y0 + q / 10 * (y1 - y0)
  for q in (0, 5, 10) {
    line((write-x0, write-y(q)), (write-x1, write-y(q)), stroke: 0.4pt + c-grid)
    content((write-x0 - 0.08, write-y(q)), tick(str(q)), anchor: "east")
  }
  for p in (2, 4, 8) {
    content((X(p, write-x0, write-x1), y0 - 0.2), tick(str(p)), anchor: "north")
  }
  content(((write-x0 + write-x1) / 2, y0 - 0.58), note([聚合写流量 / MB]), anchor: "north")

  content(
    (0.18, (y0 + y1) / 2),
    std.rotate(-90deg)[DRAM 流量 / MB],
    anchor: "center",
  )

  // 左 panel 读、右 panel 写，同一条曲线在两块面板里用同一个颜色
  let panel(pts, color, a, b, yf, which: "r") = {
    let val = ((p, r, w)) => if which == "r" { r } else { w }
    line(
      ..pts.map(q => (X(q.at(0), a, b), yf(val(q)))),
      stroke: (paint: color, thickness: 1.6pt),
    )
    for q in pts {
      circle((X(q.at(0), a, b), yf(val(q))), radius: 0.06, fill: color, stroke: none)
    }
  }

  for (pts, color) in ((m, series.at(0)), (n, series.at(1)), (k, series.at(3))) {
    panel(pts, color, read-x0, read-x1, read-y, which: "r")
    panel(pts, color, write-x0, write-x1, write-y, which: "w")
  }

  // 图例横排在面板上方的空白处
  let legend = (
    ("M 切：复制权重", series.at(0)),
    ("N 切：复制激活", series.at(1)),
    ("K 切：付 partial 归约", series.at(3)),
  )
  let lx = 0.9
  let ly = 3.72
  for (name, color) in legend {
    line((lx, ly), (lx + 0.4, ly), stroke: (paint: color, thickness: 1.6pt))
    content((lx + 0.48, ly), text(size: 8pt)[#name], anchor: "west")
    lx += 2.6
  }
}))
