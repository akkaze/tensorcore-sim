// 一个控制器带 16 通道 vs 16 个控制器各带一条：结构示意见 memory-parallelism 第 5 节。
//
// 两栏共用同一张「16 条通道」的网格：左边只有一个发射口，右边每条通道各挂一套队列。
// 通道画成竖条，被喂满的涂族色，空转的涂灰。
//
//   typst compile docs/figures/channels-ctrls.typ docs/assets/channels-ctrls.svg -f svg
//   typst compile --input dark=1 docs/figures/channels-ctrls.typ docs/assets/channels-ctrls-dark.svg -f svg
//   typst compile docs/figures/channels-ctrls.typ /tmp/channels-ctrls.png -f png --ppi 200
#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let W = 12.2
#let H = 6.30
#let Y(y) = H - y

#let c-on = series.at(0)   // 被喂满的通道
#let c-off = if dark { rgb("#4a5563") } else { rgb("#c7ced6") }

// 8 列 × 2 行共 16 条通道各自的左上角；gx 是网格左边界
#let ch-grid(gx) = {
  range(16).map(i => (
    x: gx + calc.rem(i, 8) * 0.34,
    y: 1.10 + calc.floor(i / 8) * 1.12,
    i: i,
  ))
}

#let grid-w = 7 * 0.34 + 0.20   // 网格总宽

/// 一块面板：标题 + 16 条通道（前 lit 条涂色）+ 底部两行注解。
#let panel(x0, x1, gx, title, lit, note1, note2) = {
  draw.rect((x0, Y(6.02)), (x1, Y(0.28)), fill: c-panel, stroke: 0.6pt + c-frame, radius: 0.08)
  draw.content(((x0 + x1) / 2, Y(0.52)), text(size: 8.6pt, weight: "bold", fill: c-fg)[#title], anchor: "north")

  for b in ch-grid(gx) {
    draw.rect(
      (b.x, Y(b.y + 0.92)),
      (b.x + 0.20, Y(b.y)),
      fill: if b.i < lit { c-on } else { c-off },
      stroke: none,
      radius: 0.015,
    )
  }
  draw.content((gx + grid-w / 2, Y(3.34)), text(size: 6.4pt, fill: c-muted)[16 条通道], anchor: "north")
  draw.content((x0 + 0.18, Y(3.78)), block(width: (x1 - x0 - 0.36) * 1cm, text(size: 7.0pt, fill: c-fg)[#note1]), anchor: "north-west")
  draw.content((x0 + 0.18, Y(4.60)), block(width: (x1 - x0 - 0.36) * 1cm, text(size: 6.6pt, fill: c-muted)[#note2]), anchor: "north-west")
}

#publish(canvas({
  import draw: *

  // ── 左：1 个控制器带 16 条通道 ──────────────────────────────
  let lx0 = 0.10
  let lx1 = 5.90
  let lgx = 2.15
  panel(lx0, lx1, lgx, [1 个控制器 + 16 通道], 4,
    [一个队列、一个发射口，1 命令/拍。16 条通道背靠背读要 4 条 RD/拍，行未命中还要 ACT、PRE，],
    [命令率只够喂满 2～4 条，其余通道的引脚带宽是纸面上的。])

  // 控制器框：占左半边，文字在框内居中
  draw.rect((0.30, Y(2.62)), (1.90, Y(1.62)), fill: c-band, stroke: 0.7pt + c-frame, radius: 0.06)
  draw.content((1.10, Y(2.12)), block(align(center, [
    #text(size: 7.4pt, weight: "bold")[控制器 ×1]
    #linebreak()
    #text(size: 6.4pt, fill: c-muted)[队列 + 调度]
  ])), anchor: "center")

  // 一个发射口扇出到两行通道：总线在网格左侧，只在每行中点伸一小段
  draw.line((1.90, Y(2.12)), (2.02, Y(2.12)), stroke: 0.7pt + c-frame)
  draw.line((2.02, Y(1.56)), (2.02, Y(2.68)), stroke: 0.7pt + c-frame)
  for yb in (1.56, 2.68) {
    draw.line((2.02, Y(yb)), (lgx - 0.02, Y(yb)), stroke: 0.7pt + c-frame)
  }

  // ── 右：每通道一个控制器 ──────────────────────────────────
  let rx0 = 6.30
  let rx1 = 12.10
  let rgx = (rx0 + rx1) / 2 - grid-w / 2
  panel(rx0, rx1, rgx, [16 个控制器（每通道一个）], 16,
    [每条通道自己一套队列、调度与刷新定时器：16 条都能跑满，刷新也各错各的峰。],
    [代价是 16 份面积与功耗，外加一张把请求路由到对应控制器的互连。])

  for b in ch-grid(rgx) {
    draw.rect((b.x, Y(b.y - 0.04)), (b.x + 0.20, Y(b.y - 0.14)), fill: c-band, stroke: 0.5pt + c-frame, radius: 0.02)
  }
  draw.content((rgx - 0.12, Y(1.55)), text(size: 6.2pt, fill: c-muted)[每格一套队列], anchor: "east")
}))
