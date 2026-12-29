// 换 GEMM 形状时三族还剩多少峰值 —— implementations 页「换形状：每族怎么变形」节。
//
// 每个形状下，每族把自己能调的几何旋钮都调过一遍，取最好的一组：
//   脉动   H×W ∈ {2×128 … 128×2} × dataflow ∈ {ws, os, is, ws-is}
//   MX     reuse ∈ {64, 16, 8, 4, 2, 1}
//   外积   R×C ∈ {2×128 … 128×2}
// 纵轴是 compute utilization（实测 / 峰值），不是吞吐：这一列只看阵列有没有被形状喂满，
// 内存侧的账在上一节的吞吐图里。
//
//   typst compile docs/figures/shape-flex.typ docs/assets/shape-flex.svg -f svg
//   typst compile --input dark=1 docs/figures/shape-flex.typ docs/assets/shape-flex-dark.svg -f svg
//   typst compile docs/figures/shape-flex.typ /tmp/shape-flex.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let W = 9.4
#let H = 6.70
#let Y(y) = H - y

#let x0 = 2.30          // 柱起点
#let x1 = W - 0.98      // 100% 处，右侧留给柱尾数字
#let X(v) = x0 + v / 100 * (x1 - x0)

#let row-h = 0.212
#let bar-h = 0.150
#let g-gap = 0.140
#let ybar0 = 0.66

// (形状名, 尺寸, 脉动, MX, 外积)
#let groups = (
  ("方阵", "256×256×256", 89.5, 99.2, 100),
  ("M 小 N 大", "64×1024×256", 94.4, 99.2, 100),
  ("M 大 N 小", "1024×64×256", 94.4, 99.2, 100),
  ("瘦而深 K", "32×32×4096", 99.3, 99.8, 100),
  ("浅 K", "512×512×16", 89.4, 88.9, 100),
  ("窄 N", "256×8×1024", 96.4, 99.8, 100),
  ("单行", "1×1024×1024", 44.4, 88.9, 50.0),
)

#let fam = ("脉动", "MX", "外积")
#let cols = (series.at(0), series.at(1), series.at(2))

#let pct(v) = if v >= 99.95 { "100" } else { str(calc.round(v, digits: 1)) }

#publish(canvas({
  import draw: *

  let yend = ybar0 + groups.len() * 3 * row-h + (groups.len() - 1) * g-gap

  // 图例：三族各一格，颜色与首页三族并列图一致
  let lx = 0.10
  for (i, name) in fam.enumerate() {
    rect((lx, Y(0.35)), (lx + 0.15, Y(0.25)), fill: cols.at(i), stroke: none)
    content((lx + 0.22, Y(0.30)), text(size: 7.6pt)[#name], anchor: "west")
    lx += 0.88
  }

  // 值轴：0 / 50 / 100 三条竖线，刻度写在柱下
  for v in (0, 50, 100) {
    let x = X(v)
    line((x, Y(0.52)), (x, Y(yend + 0.04)), stroke: 0.4pt + c-grid)
    content((x, Y(yend + 0.14)), tick([#v%]), anchor: "north")
  }

  let y = ybar0
  for (gi, (name, dims, a, b, c)) in groups.enumerate() {
    let vals = (a, b, c)
    let gh = vals.len() * row-h
    for (j, v) in vals.enumerate() {
      let yc = y + j * row-h + row-h / 2
      rect((X(0), Y(yc + bar-h / 2)), (X(v), Y(yc - bar-h / 2)), fill: cols.at(j), stroke: none)
      content((X(v) + 0.08, Y(yc)), text(size: 6.9pt, fill: c-muted)[#pct(v)], anchor: "west")
    }
    content(
      (0.10, Y(y + gh / 2 - 0.02)),
      block(text(size: 8.4pt)[#name] + linebreak() + text(size: 6.9pt, fill: c-muted)[#dims]),
      anchor: "west",
    )
    y += gh
    if gi + 1 < groups.len() {
      line((0.10, Y(y + g-gap / 2)), (W - 0.10, Y(y + g-gap / 2)), stroke: 0.35pt + c-grid)
      y += g-gap
    }
  }

  content(
    ((x0 + x1) / 2, Y(yend + 0.60)),
    note([compute utilization（每个形状下各族最好的一组几何）]),
    anchor: "north",
  )
}))
