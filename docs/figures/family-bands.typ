// 三族并列：每族一条色带 —— implementations 页「## 三种架构」下的结构总览。
//
// 三条带同构：左边竖排族名 + 一条族色，带内三张卡分别是「阵列与一拍」「归约维落在哪」
// 「瓶颈在哪」。和 implementations 页那张逐维差异表错开：那张是逐条对照，这张是一族一摞。
//
//   typst compile docs/figures/family-bands.typ docs/assets/family-bands.svg -f svg
//   typst compile --input dark=1 docs/figures/family-bands.typ docs/assets/family-bands-dark.svg -f svg
//   typst compile docs/figures/family-bands.typ /tmp/family-bands.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

// 卡片底色：浅色主题用白，深色主题比色带更暗一档，否则卡片会融进带子里
#let c-card = if dark { rgb("#1c232c") } else { rgb("#ffffff") }

#let W = 10.4
#let H = 5.58
#let Y(y) = H - y

#let xl = 0.05        // 色带左沿
#let xr = W - 0.10    // 色带右沿
#let xt = 1.72        // 卡片区左沿（左侧留给竖排族名与族色条）
#let hb = 1.62        // 色带高
#let gap = 0.20       // 带间空隙
#let step = hb + gap
#let ytop(i) = 0.10 + i * step

/// 一条族带：左边族色条 + 竖排族名，右边一排等宽卡片。
#let band(i, name, cards) = {
  draw.rect(
    (xl, Y(ytop(i) + hb)),
    (xr, Y(ytop(i))),
    fill: c-band,
    stroke: none,
    radius: 0.08,
  )
  // 族色竖条：三条带一眼分得开
  draw.rect(
    (xl + 0.06, Y(ytop(i) + hb - 0.10)),
    (xl + 0.13, Y(ytop(i) + 0.10)),
    fill: series.at(i),
    stroke: none,
    radius: 0.02,
  )
  draw.content(
    (0.66, Y(ytop(i) + hb / 2)),
    rotate(-90deg, reflow: true)[#text(size: 7.4pt, weight: "bold", fill: c-fg)[#name]],
    anchor: "center",
  )

  let n = cards.len()
  let wsum = cards.map(((f, _)) => f).sum()
  let cw = (xr - xt - 0.14 * (n - 1) - 0.10) / wsum
  let x = xt + 0.02
  for (f, body) in cards {
    let w = cw * f
    draw.rect(
      (x, Y(ytop(i) + hb - 0.24)),
      (x + w, Y(ytop(i) + 0.24)),
      fill: c-card,
      stroke: 0.6pt + c-frame,
      radius: 0.06,
    )
    draw.content(
      ((x + x + w) / 2, Y(ytop(i) + hb / 2)),
      block(width: (w - 0.24) * 1cm, align(center, body)),
      anchor: "center",
    )
    x += w + 0.14
  }
}

/// 卡片内容：标题（加粗）+ 一行注解。
#let c(title, line) = [
  #text(size: 7.0pt, weight: "bold", fill: c-fg)[#title]
  \
  #text(size: 5.6pt, fill: c-muted)[#line]
]

#publish(canvas({
  import draw: *

  band(0, [脉动], (
    (1.0, c([$H times W$ 阵列], [demand 矩阵逐拍驱动])),
    (1.0, c([$K$ 切成几段算], [填满再排空，每段一次])),
    (1.25, c([复用定生死], [`ws` 淘汰 $\to$ 2×；`ws-is` $\to$ 11%])),
  ))

  band(1, [MX], (
    (1.0, c([$V times N_"PE"$ 阵列], [每 32 元素一个 E8M0 指数])),
    (1.0, c([点积深度进流水], [灌满那几拍不出结果])),
    (1.25, c([每 tile 重读 $B$], [stall 3×；加宽 + fp4 是解])),
  ))

  band(2, [外积], (
    (1.0, c([$R times C$ 阵列], [每拍一次秩 1 更新])),
    (1.0, c([$K$ 整段发出去], [只留一个固定延迟])),
    (1.25, c([每 tile 重读 $A$、$B$], [stall 5×，tile 越多越贵])),
  ))
}))
