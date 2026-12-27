// 元素格式的位域与一个 block 的线上布局 —— datapath 页。
//
// 左边把一个 MX 元素拆成 符号 / 指数 / 尾数（1 格 = 1 bit），右边是 32 个元素
// 加一个 E8M0 缩放字节在线上占多少 B。两边的差别就是「数据位宽」与「线上占用」：
// fp6 的 6 bit 按 1 B 占位，fp4 两个元素挤一字节。
//
//   typst compile docs/figures/elem-format.typ docs/assets/elem-format.svg -f svg
//   typst compile --input dark=1 docs/figures/elem-format.typ docs/assets/elem-format-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

// 符号 / 指数 / 尾数 / 整数 / 缩放字节：与 arch-kit 的 series 同族配色。
#let c-sign = series.at(0)
#let c-exp = series.at(3)
#let c-man = series.at(1)
#let c-int = series.at(6)
#let c-elem = series.at(1)
#let c-scale = series.at(2)

#let H = 4.9
#let Y(y) = H - y
#let u = 0.36

// 一个元素字节的宽度与缝：33 格（32 元素 + 1 缩放）刚好铺到 12.5 cm。
#let bw = 0.085
#let bg = 0.012

/// 位域条的总宽（cm）。**不要**在位域条函数里返回浮点：Typst 的代码块会把
/// 各语句的值相加，浮点与 `draw.group` 返回的数组相加会报 join 错。
#let barw(segs) = {
  let s = 0.0
  for (nb, ..) in segs { s += nb * u }
  s
}

/// 位域条：`segs` 是 (位宽, 颜色, 格内文字) 的数组。
#let bitbar(x, y, segs, h: 0.38) = {
  let xs = (0,)
  for (nb, ..) in segs { xs.push(xs.last() + nb * u) }
  draw.group({
    for (i, (nb, col, tag)) in segs.enumerate() {
      let (a, b) = (x + xs.at(i), x + xs.at(i + 1))
      draw.rect((a, Y(y)), (b, Y(y + h)),
        fill: col.transparentize(86%), stroke: 0.55pt + col)
      draw.content(((a + b) / 2, Y(y + h / 2)), text(size: 5.6pt, fill: c-fg)[#tag])
    }
  })
}

#canvas({
  import draw: *

  // ---------- 左：元素格式的位域 ----------
  lbl((0, Y(0.36)), [元素格式（1 格 = 1 bit）], size: 8pt, color: c-fg, weight: "bold")

  let chips = ((c-sign, "符号"), (c-exp, "指数"), (c-man, "尾数"))
  for (i, (col, lab)) in chips.enumerate() {
    let x = 0.02 + i * 1.05
    rect((x, Y(0.72)), (x + 0.24, Y(0.58)), fill: col.transparentize(70%), stroke: 0.5pt + col)
    content((x + 0.30, Y(0.65)), text(size: 5.8pt, fill: c-muted, lab), anchor: "west")
  }

  let fmts = (
    ("fp8-e5m2", ((1, c-sign, "1"), (5, c-exp, "5"), (2, c-man, "2")), "1 B"),
    ("fp8-e4m3", ((1, c-sign, "1"), (4, c-exp, "4"), (3, c-man, "3")), "1 B"),
    ("fp6-e3m2", ((1, c-sign, "1"), (3, c-exp, "3"), (2, c-man, "2")), "按 1 B 占位"),
    ("fp6-e2m3", ((1, c-sign, "1"), (2, c-exp, "2"), (3, c-man, "3")), "按 1 B 占位"),
    ("fp4-e2m1", ((1, c-sign, "1"), (2, c-exp, "2"), (1, c-man, "1")), "两元素挤 1 B"),
    ("int8", ((8, c-int, "8 bit 整数"),), "无指数，W4A8 用"),
  )

  for (i, (name, segs, note)) in fmts.enumerate() {
    let y = 1.02 + i * 0.56
    lbl((2.24, Y(y + 0.19)), [#name], anchor: "east", size: 6.6pt, color: c-fg)
    bitbar(2.38, y, segs)
    lbl((2.38 + barw(segs) + 0.12, Y(y + 0.19)), [#note], anchor: "west", size: 5.8pt)
  }

  // ---------- 右：一个 block 的线上布局 ----------
  lbl((7.95, Y(0.36)), [一个 block（32 元素）的线上布局], size: 8pt, color: c-fg, weight: "bold")

  let blocks = (("fp8", 32), ("fp6", 32), ("fp4", 16))
  for (i, (name, nb)) in blocks.enumerate() {
    let y = 1.02 + i * 0.58
    lbl((8.0, Y(y + 0.17)), [#name], size: 6.6pt, color: c-fg)
    for k in range(nb) {
      let x = 8.62 + k * (bw + bg)
      rect((x, Y(y)), (x + bw, Y(y + 0.34)),
        fill: c-elem.transparentize(82%), stroke: 0.4pt + c-elem)
    }
    let xs = 8.62 + nb * (bw + bg) + 0.05
    rect((xs, Y(y)), (xs + bw + 0.01, Y(y + 0.34)),
      fill: c-scale.transparentize(65%), stroke: 0.6pt + c-scale)
    lbl((xs + bw + 0.20, Y(y + 0.17)), [#(nb + 1) B], size: 5.8pt)
  }

  // 右图例：元素字节 / 缩放字节
  for (i, (col, lab)) in ((c-elem, "元素字节"), (c-scale, "E8M0 缩放")).enumerate() {
    let x = 8.0 + i * 1.5
    rect((x, Y(2.86)), (x + 0.24, Y(2.72)), fill: col.transparentize(80%), stroke: 0.5pt + col)
    content((x + 0.30, Y(2.79)), text(size: 5.6pt, fill: c-muted, lab), anchor: "west")
  }
  lbl((8.0, Y(3.26)), [缩放字节每 block 一个（`--block-size` 默认 32），元素与权重各一份],
    size: 5.6pt)
  lbl((8.0, Y(3.60)), [fp6 的 6 bit 也按 1 B/元素，所以元素部分和 fp8 一样是 32 B],
    size: 5.6pt)

  // ---------- 底部：两者不是一回事 ----------
  lbl((0, Y(4.52)),
    [线上占用 ≠ 数据位宽：`ElemWidth` 把格式折成线宽，cache line 占用与 DRAM 流量按占用算，不按位宽算],
    size: 5.8pt)
})
