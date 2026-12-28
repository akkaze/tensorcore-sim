// 换 tile 时的那几拍：注水 / 填充 / 开销画在一条时间轴上 —— implementations 页。
//
// 三行用同一套周期刻度，格子宽度只是示意（符号化，不绑某个 preset）：
//   外积     [有效 6]×4                  —— 没有填充与排空
//   MX       [填充 1][有效 4][tile 开销 1] —— 每个 tile 一次
//   脉动 ws  [注水 2][有效 3][排空 1]      —— 每个 fold 一次
// 同样的 24 拍里，「有效」占的面积就是启动代价的直接读数。
//
//   typst compile docs/figures/startup-pipeline.typ docs/assets/startup-pipeline.svg -f svg
//   typst compile --input dark=1 docs/figures/startup-pipeline.typ docs/assets/startup-pipeline-dark.svg -f svg

#import "@preview/cetz:0.4.2": canvas, draw

#let dark = sys.inputs.at("dark", default: "0") == "1"
#let fg = if dark { rgb("#e2e8f0") } else { rgb("#1e293b") }
#let muted = if dark { rgb("#94a3b8") } else { rgb("#64748b") }
#let c-work = if dark { rgb("#134e4a") } else { rgb("#ccfbf1") }
#let s-work = if dark { rgb("#2dd4bf") } else { rgb("#0d9488") }
#let c-bub = if dark { rgb("#4a3418") } else { rgb("#fef3c7") }
#let s-bub = if dark { rgb("#f59e0b") } else { rgb("#d97706") }
#let c-ovh = if dark { rgb("#334155") } else { rgb("#e2e8f0") }
#let s-ovh = if dark { rgb("#94a3b8") } else { rgb("#64748b") }
#let ink = if dark { rgb("#e2e8f0") } else { rgb("#0f172a") }

#set page(width: auto, height: auto, margin: 8pt, fill: if dark { none } else { rgb("#ffffff") })
#set text(size: 8pt, fill: fg, font: ("Noto Sans CJK SC", "Noto Sans CJK JP"))

#let u = 0.52      // 一拍多少 cm
#let rh = 0.86     // 行高
#let gap = 0.34
#let x0 = 3.55     // 时间轴起点（左侧留行名）
#let Y(y) = -y     // cetz 的 y 向上，画的时候翻

// 一段：从 c0 到 c1 拍、行 y、颜色与线型
#let seg(c0, c1, y, fill, stroke, label: "", dash: none) = {
  draw.rect(
    (x0 + c0 * u, Y(y)),
    (x0 + c1 * u, Y(y + rh)),
    fill: fill,
    stroke: (paint: stroke, thickness: 0.6pt, dash: dash),
    radius: 0.05,
  )
  if label != "" {
    draw.content(
      (x0 + (c0 + c1) / 2 * u, Y(y + rh / 2)),
      text(size: 6.6pt, fill: ink, label),
    )
  }
}

#canvas({
  import draw: *

  // 行：从上到下 脉动 / MX / 外积
  let rows = (
    (
      name: "脉动 ws",
      note: "每 fold 付一次",
      segs: ((0, 2, "注水", c-bub, s-bub, "dashed"), (2, 5, "有效", c-work, s-work, none), (5, 6, "排空", c-bub, s-bub, "dashed")),
    ),
    (
      name: "mxcore",
      note: "每 tile 付一次",
      segs: ((0, 1, "填充", c-bub, s-bub, "dashed"), (1, 5, "有效", c-work, s-work, none), (5, 6, "开销", c-ovh, s-ovh, "dotted")),
    ),
    (
      name: "outer",
      note: "无填充",
      segs: ((0, 6, "有效", c-work, s-work, none),),
    ),
  )

  for (i, r) in rows.enumerate() {
    let y = i * (rh + gap)
    draw.content((x0 - 0.12, Y(y + rh / 2)), anchor: "east", text(size: 7.6pt, fill: fg, weight: "bold", r.name))
    draw.content((x0 - 0.12, Y(y + rh + 0.02)), anchor: "south-east", text(size: 6.2pt, fill: muted, r.note))

    // 4 个 tile / fold 平铺
    for t in range(4) {
      for (c0, c1, label, fill, stroke, dash) in r.segs {
        seg(c0 + t * 6, c1 + t * 6, y, fill, stroke, label: if t == 0 { label } else { "" }, dash: dash)
      }
    }
    // tile 分隔线
    for b in (6, 12, 18) {
      draw.line(
        (x0 + b * u, Y(y - 0.03)),
        (x0 + b * u, Y(y + rh + 0.03)),
        stroke: (paint: muted, thickness: 0.4pt, dash: "densely-dotted"),
      )
    }
  }

  // 时间轴
  let yb = 3 * (rh + gap) + 0.06
  draw.line((x0, Y(yb)), (x0 + 24 * u, Y(yb)), stroke: 0.6pt + muted)
  for i in range(7) {
    let c = i * 4
    draw.line((x0 + c * u, Y(yb)), (x0 + c * u, Y(yb + 0.09)), stroke: 0.5pt + muted)
    draw.content((x0 + c * u, Y(yb + 0.13)), anchor: "north", text(size: 6.4pt, fill: muted, str(c)))
  }

  // 图例
  let lx = x0
  let ly = yb + 0.62
  draw.rect((lx, Y(ly)), (lx + 0.42, Y(ly + 0.24)), fill: c-work, stroke: 0.6pt + s-work)
  draw.content((lx + 0.52, Y(ly + 0.12)), anchor: "west", text(size: 6.6pt, fill: muted)[有效工作])
  draw.rect((lx + 1.95, Y(ly)), (lx + 2.37, Y(ly + 0.24)), fill: c-bub, stroke: (paint: s-bub, thickness: 0.6pt, dash: "dashed"))
  draw.content((lx + 2.47, Y(ly + 0.12)), anchor: "west", text(size: 6.6pt, fill: muted)[空泡（注水 / 排空 / 填充）])
  draw.rect((lx + 6.6, Y(ly)), (lx + 7.02, Y(ly + 0.24)), fill: c-ovh, stroke: (paint: s-ovh, thickness: 0.6pt, dash: "dotted"))
  draw.content((lx + 7.12, Y(ly + 0.12)), anchor: "west", text(size: 6.6pt, fill: muted)[每 tile 固定开销])
})
