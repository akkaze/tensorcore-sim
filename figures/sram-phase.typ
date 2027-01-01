// 一拍的字怎么落到 bank 上：组内碰撞 / 跨操作数同相位 / 错相位 / 数量不足。
// 配 onchip-parallelism 第 4.4 节；四个 panel 各是一种冲突来源，γ 标在右上是这一拍的代价。
//
//   typst compile docs/figures/sram-phase.typ docs/assets/sram-phase.svg -f svg
//   typst compile --input dark=1 docs/figures/sram-phase.typ docs/assets/sram-phase-dark.svg -f svg
//   typst compile docs/figures/sram-phase.typ /tmp/sram-phase.png -f png --ppi 200
#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let W = 9.60
#let H = 6.10
#let Y(y) = H - y

// 三个操作数各一色，与页内其余图同一套强调色
#let c-if = series.at(0)
#let c-fl = series.at(1)
#let c-of = series.at(2)

#let sq = 0.20          // 格边长
#let pitch = 0.42        // bank 列间距
#let slot-w = 0.26
#let levels = 4          // 一列最多堆 4 格

/// 一块面板：标题 + γ + 8 个 bank 槽 + bank 标号 + 一行注解。
/// `cells` 是 (bank, level, colour) 三元组，level 从 0 起自下往上叠。
#let panel(x0, y0, title, gamma, note, cells) = {
  let w = 4.45
  let h = 2.72
  let gx = x0 + 0.72
  let sb = y0 + 1.52

  draw.rect((x0, Y(y0 + h)), (x0 + w, Y(y0)), fill: c-panel, stroke: 0.6pt + c-frame, radius: 0.08)
  draw.content((x0 + 0.16, Y(y0 + 0.14)), text(size: 7.4pt, weight: "bold", fill: c-fg)[#title], anchor: "north-west")
  draw.content((x0 + w - 0.16, Y(y0 + 0.14)), text(size: 7.0pt, fill: c-muted)[#gamma], anchor: "north-east")

  for i in range(8) {
    let bx = gx + i * pitch
    draw.rect(
      (bx, Y(sb)),
      (bx + slot-w, Y(sb - 0.22 * levels)),
      fill: if dark { c-band } else { c-frame.transparentize(88%) },
      stroke: none,
      radius: 0.02,
    )
    draw.content((bx + slot-w / 2, Y(sb + 0.04)), text(size: 5.8pt, fill: c-muted)[#("b" + str(i))], anchor: "north")
  }

  for (bank, level, c) in cells {
    let bx = gx + bank * pitch + (slot-w - sq) / 2
    let bt = sb - 0.02 - 0.22 * level
    draw.rect((bx, Y(bt)), (bx + sq, Y(bt - sq)), fill: c, stroke: none, radius: 0.02)
  }

  draw.content((x0 + 0.16, Y(sb + 0.40)), block(width: (w - 0.32) * 1cm, text(size: 6.4pt, fill: c-muted)[#note]), anchor: "north-west")
}

#publish(canvas({
  import draw: *

  // 图例
  let ly = 0.13
  let labels = (("ifmap", c-if), ("filter", c-fl), ("ofmap", c-of))
  let lx = 0.16
  for (name, c) in labels {
    draw.rect((lx, Y(ly + 0.14)), (lx + 0.16, Y(ly - 0.02)), fill: c, stroke: none, radius: 0.02)
    draw.content((lx + 0.22, Y(ly + 0.06)), text(size: 6.6pt, fill: c-muted)[#name], anchor: "west")
    lx += 0.95
  }

  // ① 组内：同一操作数 4 个字全挤在 b0
  panel(0.10, 0.45, [组内：4 个字一个 bank], [γ=4],
    [同一操作数的组步长是 M 个字，M ≡ 0（mod 32）时各组全落一个 bank。],
    ((0, 0, c-if), (0, 1, c-if), (0, 2, c-if), (0, 3, c-if)))

  // ② 跨操作数 · 同相位：两个窗口都从 b0 起
  panel(4.95, 0.45, [跨操作数 · 同相位], [γ=2],
    [ifmap 与 filter 的窗口都从 b0 起，每 bank 叠成 2 个字。],
    ((0, 0, c-if), (0, 1, c-fl), (1, 0, c-if), (1, 1, c-fl), (2, 0, c-if), (2, 1, c-fl), (3, 0, c-if), (3, 1, c-fl)))

  // ③ 跨操作数 · 错相位：filter 整体后移 4 个字
  panel(0.10, 3.32, [跨操作数 · 错相位], [γ=1],
    [`--sram-phase 4`：filter 让出前 4 个 bank，8 个字分落 8 个 bank。],
    ((0, 0, c-if), (1, 0, c-if), (2, 0, c-if), (3, 0, c-if), (4, 0, c-fl), (5, 0, c-fl), (6, 0, c-fl), (7, 0, c-fl)))

  // ④ 数量：8 个 bank 收 16 个字
  panel(4.95, 3.32, [数量：每拍 16 个字], [γ=2],
    [16 个字挂 8 个 bank，只能靠加 bank 或加端口。],
    range(8).map(i => (i, 0, c-if)) + range(8).map(i => (i, 1, c-fl)))
}))
