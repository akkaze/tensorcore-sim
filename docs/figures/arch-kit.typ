// 微结构示意图（PE 数据通路、阵列、归约树）的共用记号。
//
// 每张图都出深浅两版，命令与 chart-kit 相同：
//   typst compile docs/figures/<name>.typ docs/assets/<name>.svg -f svg
//   typst compile --input dark=1 docs/figures/<name>.typ docs/assets/<name>-dark.svg -f svg
//   typst compile docs/figures/<name>.typ /tmp/<name>.png -f png --ppi 200
//
// 坐标单位是 cm（cetz 默认）。这些图按自然尺寸进正文列，1 cm ≈ 28 pt，
// 所以 6.4–7.4 pt 的字在 1:1 的图里和正文相当。

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": draw

#let c-wire = c-frame
#let c-fill = c-band
// 三族配色与 arch-diff 的分栏一致：脉动蓝、外积橙、MX 紫；归约/边界用青。
#let c-sys = series.at(0)
#let c-out = series.at(2)
#let c-mx = series.at(3)
#let c-merge = series.at(5)

/// 圆角框 + 居中文字。`fill: auto` 用淡底（`c-band`）。
#let blk(a, b, body, color: c-wire, fill: auto, size: 7.2pt, weight: "regular", radius: 0.07) = {
  draw.group({
    draw.rect(
      a,
      b,
      radius: radius,
      fill: if fill == auto { c-fill } else { fill },
      stroke: 0.75pt + color,
    )
    draw.content(
      ((a.at(0) + b.at(0)) / 2, (a.at(1) + b.at(1)) / 2),
      align(center, text(size: size, weight: weight, fill: c-fg, body)),
    )
  })
}

/// 带箭头的折线：`wire((0, 0), (2, 0), (2, 1))`。`end: none` 去掉箭头。
#let wire(..pts, color: c-wire, width: 0.75pt, dash: none, end: "stealth", start: none) = {
  draw.group({
    let stroke = if dash == none {
      (paint: color, thickness: width)
    } else {
      (paint: color, thickness: width, dash: dash)
    }
    draw.line(
      ..pts.pos(),
      stroke: stroke,
      mark: (start: start, end: end, fill: color, scale: 0.8),
    )
  })
}

/// 圆节点：加法器 / 累加器。
#let node(pos, body, color: c-wire, r: 0.26, size: 8pt) = {
  draw.group({
    draw.circle(pos, radius: r, stroke: 0.75pt + color, fill: c-fill)
    draw.content(pos, text(size: size, fill: color, weight: "bold", body))
  })
}

/// 说明文字。锚点常用 `"west"` / `"east"` / `"north"` / `"south"`。
#let lbl(pos, body, anchor: "west", size: 6.4pt, color: c-muted, weight: "regular", fill: none) = {
  draw.content(
    pos,
    box(inset: 0.6pt, fill: fill, text(size: size, fill: color, weight: weight, body)),
    anchor: anchor,
  )
}

/// 把整张图（含线宽与字号）等比放大到正文里读得清的尺寸，坐标不用改。
///
/// 这些图的坐标是按「框装得下 6–7 pt 的字」画的；直接按 1 cm = 28 pt 输出，
/// 字号只有正文的 2/3。放大 1.35 倍后整张图约 13 cm 宽，与正文列（~19 cm）
/// 留出余量，图上最小的字也接近正文。
#let enlarge(body, factor: 1.35) = scale(factor * 100%, reflow: true, origin: top + left, body)

/// 两两合并的加法/归约树。
///
/// `xs` 是叶子横坐标（个数必须是 2 的幂），叶子落在 `y`，每层高 `dy`（取负就是
/// 向下生长）。根节点落在叶子横坐标的中点。`node-r: 0` 表示只画线不画节点。
#let add-tree(xs, y, dy, color: c-mx, node-r: 0.17, size: 6.2pt, leaves: false) = {
  assert(xs.len() > 1 and calc.pow(2, calc.log(xs.len(), base: 2)) == xs.len(),
    message: "add-tree 的叶子数必须是 2 的幂")
  draw.group({
    if leaves {
      for x in xs {
        draw.circle((x, y), radius: 0.055, stroke: none, fill: color)
      }
    }
    let level = xs
    let row = y
    while level.len() > 1 {
      let next = ()
      for i in range(0, level.len(), step: 2) {
        let (a, b) = (level.at(i), level.at(i + 1))
        let mid = (a + b) / 2
        draw.line(
          (a, row),
          (a, row + dy / 2),
          (mid, row + dy / 2),
          (mid, row + dy),
          stroke: 0.7pt + color,
        )
        if node-r > 0 {
          draw.circle((mid, row + dy), radius: node-r, stroke: 0.7pt + color, fill: c-fill)
          draw.content((mid, row + dy), text(size: size, fill: color, weight: "bold", [+]))
        }
        next.push(mid)
      }
      level = next
      row += dy
    }
  })
}

/// 总线分叉：一条横线，每列向下引一箭到 PE 顶部。
#let fan-out(xs, y, y-to, color: c-wire) = {
  draw.group({
    draw.line((xs.first(), y), (xs.last(), y), stroke: 0.75pt + color)
    for x in xs {
      draw.line((x, y), (x, y-to), stroke: 0.75pt + color,
        mark: (end: "stealth", fill: color, scale: 0.8))
    }
  })
}

/// 汇流：每列从 PE 底部引一箭到横线。
#let fan-in(xs, y, y-from, color: c-wire) = {
  draw.group({
    for x in xs {
      draw.line((x, y-from), (x, y), stroke: 0.75pt + color,
        mark: (end: "stealth", fill: color, scale: 0.8))
    }
    draw.line((xs.first(), y), (xs.last(), y), stroke: 0.75pt + color)
  })
}
