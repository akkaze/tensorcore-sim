// 矩形阵列上的对角波前 —— dataflows 页「skew」节的补充图。
// 6 列 × 4 行，格内是首拍号 t = r + c；平台段用族色高亮，两端是逐渐变短的三角。
//
//   typst compile docs/figures/skew-rect.typ docs/assets/skew-rect.svg -f svg
//   typst compile --input dark=1 docs/figures/skew-rect.typ docs/assets/skew-rect-dark.svg -f svg
//   typst compile docs/figures/skew-rect.typ /tmp/skew-rect.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let W = 8.6
#let H = 3.8
#let Y(y) = H - y

#let x0 = 1.35
#let yt = 0.60
#let cw = 0.80
#let ch = 0.58
#let g = 0.07

#let cx(c) = x0 + c * (cw + g)
#let cy(r) = yt + r * (ch + g)

// 平台段：t 从 H-1 到 W-1，长度 |H-W|+1
#let platform = (3, 4, 5)

#publish(canvas({
  import draw: *

  rect((0, 0), (W, H), fill: c-panel, stroke: 0.6pt + c-frame)

  for c in range(6) {
    draw.content(
      (cx(c) + cw / 2, Y(yt - 0.22)),
      tick([$c=#c$]),
      anchor: "center",
    )
  }
  for r in range(4) {
    draw.content(
      (x0 - 0.12, Y(cy(r) + ch / 2)),
      tick([$r=#r$]),
      anchor: "east",
    )
  }

  for r in range(4) {
    for c in range(6) {
      let t = r + c
      let on = t in platform
      draw.rect(
        (cx(c), Y(cy(r) + ch)),
        (cx(c) + cw, Y(cy(r))),
        fill: if on { series.at(0).transparentize(82%) } else { c-band },
        stroke: if on { 0.9pt + series.at(0) } else { 0.5pt + c-grid },
        radius: 0.05,
      )
      draw.content(
        (cx(c) + cw / 2, Y(cy(r) + ch / 2)),
        text(size: 8pt, weight: "medium", fill: if on { series.at(0) } else { c-fg })[#t],
        anchor: "center",
      )
    }
  }

  draw.content(
    (6.66, Y(cy(0) + 0.10)),
    block(width: 1.78cm, [
      #text(size: 6.6pt, weight: "bold", fill: series.at(0))[平台段 3 拍]
      #text(size: 5.8pt, fill: c-muted)[\
      每拍 4 个 PE \
      $= min(H, W)$]
    ]),
    anchor: "north-west",
  )

  draw.content(
    (5.35, Y(3.42)),
    text(size: 5.9pt, fill: c-muted)[共 9 拍：两端按 $1, 2, 3$ 递增再递减，只有中间 3 拍是满的],
    anchor: "center",
  )
}))
