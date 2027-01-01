// 地址 → 通道 → 通道内地址：把 a 的位切开，通道位夹在中间，K 字节窗口在低位；
// 进了通道以后把通道位挖掉，就是 a′。对应 memory-parallelism 页第 2 节的
// ch = ⌊a/K⌋ mod N_ch 与 a′ = ⌊a/(K·N_ch)⌋·K + (a mod K)。
//
//   typst compile docs/figures/addr-slice.typ docs/assets/addr-slice.svg -f svg
//   typst compile --input dark=1 docs/figures/addr-slice.typ docs/assets/addr-slice-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let c-tag = c-frame
#let c-ch = series.at(2)
#let c-off = series.at(0)

#let H = 4.35
#let Y(y) = H - y
#let u = 0.34
#let h = 0.42
#let x0 = 1.55

/// 一排 bit 格，从 `x` 往右数 `nb` 格。
#let cells(x, y, nb, col) = {
  draw.group({
    for k in range(nb) {
      let a = x + k * u
      draw.rect((a, Y(y)), (a + u, Y(y + h)),
        fill: col.transparentize(88%), stroke: 0.5pt + col)
    }
  })
}

#enlarge(canvas({
  import draw: *

  lbl((0.05, Y(0.30)), [地址的低位：通道位夹在中间，K 字节窗口在低位],
    size: 8pt, color: c-fg, weight: "bold")
  lbl((0.05, Y(0.70)), [示例：B#sub[tx] = 64 B（DDR4）且 i = 0 ⇒ K = 64 B；N#sub[ch] = 8 ⇒ 通道位 3 bit],
    size: 5.8pt)

  // ---------- 物理地址 a ----------
  lbl((0.15, Y(1.16)), [物理地址 a], size: 6.8pt, color: c-fg)
  cells(x0, 0.95, 7, c-tag)
  cells(x0 + 7 * u, 0.95, 3, c-ch)
  cells(x0 + 10 * u, 0.95, 6, c-off)

  lbl((x0 + 3.5 * u, Y(1.56)), [通道内的 row / col（7 bit）], anchor: "north", size: 5.6pt)
  lbl((x0 + 13 * u, Y(1.56)), [a mod K（6 bit）], anchor: "north", size: 5.6pt)

  // 通道位 → 通道号
  wire((x0 + 8.5 * u, Y(1.37)), (x0 + 8.5 * u, Y(1.95)), (7.24, Y(1.95)), color: c-ch)
  blk((7.3, 1.66), (10.6, 2.26), [
    #text(size: 7.4pt)[ch = $floor(a \/ K)$ mod N#sub[ch]]
    \
    #text(size: 5.6pt, fill: c-muted)[选通道只看这 3 位]
  ], color: c-ch, size: 5.6pt)

  // ---------- 通道内地址 a′ ----------
  lbl((0.15, Y(2.72)), [通道内 a′], size: 6.8pt, color: c-fg)
  draw.rect((x0, Y(2.5)), (x0 + 3 * u, Y(2.5 + h)), radius: 0.02,
    stroke: (paint: c-ch, thickness: 0.5pt, dash: (0.6mm, 0.45mm)))
  cells(x0 + 3 * u, 2.5, 7, c-tag)
  cells(x0 + 10 * u, 2.5, 6, c-off)

  lbl((x0 + 1.5 * u, Y(3.12)), [通道位被挖掉 ⇒ 高位移下 b 位],
    anchor: "north", size: 5.6pt, color: c-ch)

  // 高位右移 b 位：从 a 的 tag 左沿走到 a′ 的 tag 左沿
  wire((x0 - 0.12, Y(1.37)), (x0 - 0.12, Y(2.28)), (x0 + 3 * u - 0.12, Y(2.28)),
    (x0 + 3 * u - 0.12, Y(2.46)), color: c-tag, width: 0.6pt)

  // ---------- 公式与结论 ----------
  lbl((0.15, Y(3.66)), [
    a′ = $floor(a \/ (K dot N_"ch"))$ · K + a mod K
  ], size: 6.8pt)
  lbl((0.05, Y(4.12)),
    [τ 分块布局不改这条规则：换的是同一拍压到哪些通道上，收益落在冲突周期与 DRAM 调度上],
    size: 5.8pt)
}))
