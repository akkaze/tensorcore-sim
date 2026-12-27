// PE 乘加单元：三个操作数、三种位宽 —— datapath 页。
//
// 用 circuiteria（cetz 之上的块电路 DSL）画：端口自动落在块边上，总线加粗，
// 位宽标在线旁。三个操作数的颜色各自独立，用来对照 `Datapath` 的 Custom(a,w,c)。
//
//   typst compile docs/figures/pe-datapath.typ docs/assets/pe-datapath.svg -f svg
//   typst compile --input dark=1 docs/figures/pe-datapath.typ docs/assets/pe-datapath-dark.svg -f svg
//   typst compile docs/figures/pe-datapath.typ /tmp/pe-datapath.png -f png --ppi 200
//
// 依赖 @preview/circuiteria:0.2.1；包内的 cetz 版本是 0.3.4，自己 import 时别写 0.4.x。

#import "@preview/circuiteria:0.2.1"
#import "@preview/cetz:0.3.4": draw

#let dark = sys.inputs.at("dark", default: "0") == "1"
#let fg = if dark { rgb("#dfe6ee") } else { rgb("#1a1a1a") }
#let ink = rgb("#0f172a") // 块底是浅色，两种模式下块内文字都用深色
#let c-act = rgb("#bae6fd")
#let c-wgt = rgb("#fde68a")
#let c-op = rgb("#e2e8f0")
#let c-acc = rgb("#ddd6fe")

#set page(
  width: auto,
  height: auto,
  margin: 10pt,
  fill: if dark { none } else { rgb("#ffffff") },
)
#set text(size: 9pt, fill: fg, font: ("Noto Sans CJK SC", "Noto Sans CJK JP"))

#circuiteria.circuit({
  import circuiteria: *
  let st = fg + 1pt
  let tag(body) = text(fill: ink, size: 8.5pt, body)
  let wtag(body) = text(fill: fg, size: 7.5pt, body)

  element.block(
    x: 0, y: 4.5, w: 3.4, h: 1.4, id: "A", fill: c-act, stroke: st,
    ports: (east: ((id: "out"),)),
  )
  element.block(
    x: 0, y: 2.9, w: 3.4, h: 1.4, id: "B", fill: c-wgt, stroke: st,
    ports: (east: ((id: "out"),)),
  )
  element.block(
    x: 5.2, y: 2.0, w: 1.2, h: 4.8, id: "mul", fill: c-op, stroke: st,
    ports: (west: ((id: "a"), (id: "b")), east: ((id: "p"),)),
  )
  element.alu(
    x: 8.2, y: 3.95, w: 1.8, h: 2.0, id: "add", fill: c-acc, stroke: st,
  )
  element.block(
    x: 12.0, y: 4.25, w: 3.4, h: 1.4, id: "C", fill: c-acc, stroke: st,
    ports: (west: ((id: "in"),)),
  )

  // 三条操作数总线 + 一条结果总线，全部水平：端口由 x/y 对齐保证
  wire.wire("wA", ("A.east", "mul-port-a"), bus: true, color: fg)
  wire.wire("wB", ("B.east", "mul-port-b"), bus: true, color: fg)
  wire.wire("wP", ("mul-port-p", "add-port-in2"), bus: true, color: fg)
  wire.wire("wS", ("add-port-out", "C.west"), bus: true, color: fg)

  // 块内文字：`name` 会被包加粗，多行与字号自己控制更稳
  draw.content("mul.center", tag(text(size: 13pt)[×]))
  draw.content("add.name", tag(text(size: 13pt)[+]))
  draw.content("A.center", tag[激活 A \ fp16])
  draw.content("B.center", tag[权重 B \ int4])
  draw.content("C.center", tag[输出 C \ fp32])

  // 位宽标在线上方（`slice` 只能打 `[127:0]` 形式，这里要带元素数，改用 content）
  draw.content((("A.east"), 50%, ("mul-port-a")), anchor: "south", padding: 2pt, wtag[H × 16b])
  draw.content((("B.east"), 50%, ("mul-port-b")), anchor: "south", padding: 2pt, wtag[H × 4b])
  draw.content((("add-port-out"), 50%, ("C.west")), anchor: "south", padding: 2pt, wtag[H × 32b])
})
