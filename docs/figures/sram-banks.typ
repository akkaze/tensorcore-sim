// 一拍里的访问怎么摊到 SRAM bank：元素 → 16 B 字 → bank → 这一拍要几拍。
// 对应 design 页「片上 SRAM」一节：同一字上的多个元素只算一次访问（阵列广播），
// 冲突判据是不同 bank 字的个数，不是元素个数。
//
//   typst compile docs/figures/sram-banks.typ docs/assets/sram-banks.svg -f svg
//   typst compile --input dark=1 docs/figures/sram-banks.typ docs/assets/sram-banks-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let H = 4.0
#let Y(y) = H - y

// (字号, 该字上的元素, bank, 起始字节)
#let words = (
  ("字 0", "e0 e1", 0, "0"),
  ("字 1", "e2", 1, "16"),
  ("字 2", "e3 e4", 2, "32"),
  ("字 3", "—", 3, "48"),
  ("字 4", "e5 e6 e7", 0, "64"),
)

#let cw = 1.55
#let cg = 0.10
#let x0 = 1.7

#enlarge(canvas({
  import draw: *

  lbl((0.05, Y(0.30)), [一拍里的访问怎么摊到 bank（W#sub[b] = 16 B，N = 4，P#sub[p] = 1）],
    size: 8pt, color: c-fg, weight: "bold")
  lbl((0.05, Y(0.70)),
    [元素按字节地址落到 16 B 字上；同一个字上的多个元素只算一次访问（阵列广播）],
    size: 5.8pt)

  for (i, (wname, elems, bank, addr)) in words.enumerate() {
    let x = x0 + i * (cw + cg)
    let col = series.at(bank)
    lbl((x, Y(1.05)), [#addr], anchor: "south-west", size: 4.8pt)
    draw.rect((x, Y(1.22)), (x + cw, Y(1.88)),
      radius: 0.04, fill: col.transparentize(90%), stroke: 0.6pt + col)
    draw.content((x + cw / 2, Y(1.55)), [
      #text(size: 6.2pt, weight: "bold", fill: c-fg)[#wname]
      \
      #text(size: 5.6pt, fill: c-muted)[#elems]
    ])
    draw.rect((x, Y(1.98)), (x + cw, Y(2.22)),
      radius: 0.03, fill: col.transparentize(72%), stroke: 0.5pt + col)
    draw.content((x + cw / 2, Y(2.10)), text(size: 5.4pt, fill: c-fg)[bank #bank])
  }

  lbl((0.05, Y(2.62)), [8 个元素只落到 4 个字上，bank 0 摊到「字 0」与「字 4」两个字],
    size: 5.8pt)
  lbl((0.05, Y(3.00)), [
    load = (2, 1, 1, 0)　　row_cycles = $max_b ceil("load"_b \/ P_p) = 2$
  ], size: 6.4pt)
  lbl((0.05, Y(3.34)), [sram_cycles += row_cycles − 1（多出来的那一拍记冲突）], size: 5.8pt)
  lbl((0.05, Y(3.72)),
    [冲突判据是「不同 bank 字的个数」，不是元素个数：P#sub[p] = 2 时这一拍 1 拍就够],
    size: 5.8pt)
}))
