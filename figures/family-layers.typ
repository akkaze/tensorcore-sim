// 「一个实现 = family + variant」的树：根在左，三条族枝在右，每条枝上挂自己的 variant。
//
// 画成树而不是三张并列卡片，是为了让两层分开：family 是「阵列结构」这一层，
// variant 只在这一族的枝上出现，`ws` / `as-os` 不会跟 `mxcore` 排在同一行。
//
//   typst compile docs/figures/family-layers.typ docs/assets/family-layers.svg -f svg
//   typst compile --input dark=1 docs/figures/family-layers.typ docs/assets/family-layers-dark.svg -f svg
//   typst compile docs/figures/family-layers.typ /tmp/family-layers.png -f png --ppi 200
#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let W = 13.2
#let H = 8.30
#let Y(y) = H - y

// 三族强调色，与 implementations 页其余图同一套
#let accent = (series.at(0), series.at(1), series.at(2))

#let mono = ("DejaVu Sans Mono",)

/// 一条族枝：左半是 family（名字 + 阵列参数），右半是这一族的 variant chips。
/// chips 按行排，每行最多 4 个。
#let branch(t, ci, tag, cn, params, chips) = {
  let b = t + 2.15
  let c = accent.at(ci)

  draw.rect(
    (2.70, Y(b)),
    (13.05, Y(t)),
    fill: c.transparentize(93%),
    stroke: 0.7pt + c,
    radius: 0.09,
  )
  // 虚线分隔：左边 family、右边 variant
  draw.line(
    (6.58, Y(t + 0.18)),
    (6.58, Y(b - 0.18)),
    stroke: (paint: c-muted, thickness: 0.5pt, dash: "dashed"),
  )

  draw.content((2.86, Y(t + 0.22)), text(size: 6.6pt, fill: c-muted)[family（阵列结构）], anchor: "west")
  draw.content((6.72, Y(t + 0.22)), text(size: 6.6pt, fill: c-muted)[variant（族内调度）], anchor: "west")

  draw.content(
    (2.86, Y(t + 0.62)),
    text(font: mono, size: 6.8pt, fill: c-muted)[#tag],
    anchor: "west",
  )
  draw.content(
    (2.86, Y(t + 0.97)),
    text(size: 9.6pt, weight: "bold", fill: c)[#cn],
    anchor: "west",
  )
  draw.content((2.86, Y(t + 1.26)), block(width: 3.5cm, text(size: 6.6pt, fill: c-muted)[#params]), anchor: "north-west")

  // chips：按宽度顺序排，放不下就换行（宽 chip 给宽一些，避免文字压到边框）
  let ch = 0.40
  let gapx = 0.09
  let xe = 12.95
  let x = 6.72
  let row = 0
  for (is-mono, label, cw) in chips {
    if x + cw > xe {
      x = 6.72
      row += 1
    }
    let yc = t + 1.00 + row * 0.50
    draw.rect(
      (x, Y(yc + ch / 2)),
      (x + cw, Y(yc - ch / 2)),
      // 深色主题下浅色半透明底会把浅字洗掉，改用比枝框更暗的一档
      fill: if dark { c-band } else { c.transparentize(86%) },
      stroke: 0.5pt + c.transparentize(40%),
      radius: 0.05,
    )
    draw.content(
      (x + cw / 2, Y(yc)),
      if is-mono { text(font: mono, size: 6.8pt, fill: c-fg)[#label] }
      else { text(size: 6.8pt, fill: c-fg)[#label] },
      anchor: "center",
    )
    x += cw + gapx
  }
}

#publish(canvas({
  import draw: *

  draw.content(
    (0.15, Y(0.30)),
    text(size: 10pt, weight: "bold", fill: c-fg)[一个实现 = family（外层）+ variant（内层）],
    anchor: "west",
  )
  draw.content(
    (0.15, Y(0.64)),
    text(size: 7.8pt, fill: c-muted)[外层选阵列结构，内层选这一族内部的调度与流水],
    anchor: "west",
  )

  // 根：一次仿真调用
  draw.rect((0.15, Y(5.39)), (2.32, Y(3.79)), fill: c-band, stroke: 0.6pt + c-frame, radius: 0.08)
  draw.content(
    (1.235, Y(4.42)),
    block(align(center, [
      #text(size: 8.6pt, weight: "bold")[一次仿真调用]
      #linebreak()
      #text(size: 6.9pt, fill: c-muted)[family + variant]
    ])),
    anchor: "center",
  )
  draw.line((2.32, Y(4.59)), (2.52, Y(4.59)), stroke: 0.6pt + c-frame, mark: (end: "stealth", fill: c-frame, scale: 0.8))

  // 三条族枝：每枝的纵向中心（树干横接头打在这里）
  let ys = (2.175, 4.585, 6.995)

  branch(1.10, 0, "systolic", "脉动阵列", [--height × --width #linebreak() --clusters、--split], (
    (true, "ws", 1.40), (true, "os", 1.40), (true, "is", 1.40), (true, "ws-os", 1.40),
    (true, "ws-is", 1.40), (true, "as-os", 1.40), (true, "rs", 1.40),
  ))
  branch(3.51, 1, "mxcore", "微缩放 tensor core", [--vector-size × --npe #linebreak() --reuse], (
    (true, "v × npe", 1.62), (false, "reuse 深度", 1.80),
  ))
  branch(5.92, 2, "outer", "广播外积", [--height × --width #linebreak() --pipe-regs、--datapath], (
    (true, "rows × cols", 2.10), (false, "pipe = 0 同拍", 2.45),
  ))

  // 树干：根 → 三条枝，横向短接头
  let xb = 2.52
  draw.line((xb, Y(ys.at(0))), (xb, Y(ys.at(2))), stroke: 0.8pt + c-frame)
  for y in ys {
    draw.line((xb, Y(y)), (2.70, Y(y)), stroke: 0.6pt + c-frame, mark: (end: "stealth", fill: c-frame, scale: 0.8))
  }
}))
