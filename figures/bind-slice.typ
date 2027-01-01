// 地址位切分对比：同一条 line 的通道位，在两种 DRAM 绑定下是「逐行加一」还是「整组相同」。
//
// (a) interleave：地址先按「一次 miss 一段连续地址」分配，ch 位由地址算出来，相邻 line 依次加一；
// (b) layout（--dram-bind layout）：layout 先定每个组属于哪个通道，再把组放进该通道的 slab，
//     组内所有 line 的 c 位相同，地址反而可以不连续。
// slab 宽 = B_tx·2^interleave_bits = K，所以两者的通道位落在同一位段，差别只在谁决定它。
// 对应 memory-parallelism 页「地址 → 通道」一节与 src/sim/memory/dram.rs 的 Slabs / issue_grouped。
//
//   typst compile docs/figures/bind-slice.typ docs/assets/bind-slice.svg -f svg
//   typst compile --input dark=1 docs/figures/bind-slice.typ docs/assets/bind-slice-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let c-ch = series.at(2)
#let c-off = series.at(0)
#let c-tag = c-frame

#let H = 5.7
#let Y(y) = H - y
#let u = 0.34
#let h = 0.42
#let x0 = 2.05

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

/// 一整条地址：7 bit 高位 + 3 bit 通道 + 6 bit line 内字节，每格一位。
#let strip(y, s) = {
  cells(x0, y, 7, c-tag)
  cells(x0 + 7 * u, y, 3, c-ch)
  cells(x0 + 10 * u, y, 6, c-off)
  for k in range(s.len()) {
    let col = if k >= 7 and k < 10 { c-ch } else { c-muted }
    lbl((x0 + (k + 0.5) * u, Y(y + h / 2)), s.at(k),
      anchor: "center", size: 4.6pt, color: col)
  }
}

#enlarge(canvas({
  import draw: *

  lbl((0.05, Y(0.28)), [同一条 line 的通道位：interleave 逐行加一，layout 整组相同],
    size: 8pt, color: c-fg, weight: "bold")
  lbl((0.05, Y(0.64)), [示例：N#sub[ch] = 8（通道位 3 bit）、interleave_bits = 0 ⇒ slab = K = B#sub[tx] = 64 B，
    低 6 bit 是 line 内字节],
    size: 5.8pt)

  // ---------- (a) interleave ----------
  lbl((0.15, Y(1.00)), [(a) interleave：地址先分配，通道号由地址算],
    size: 6.8pt, color: c-fg, weight: "bold")

  lbl((x0 + 3.5 * u, Y(1.18)), [通道内 row / col（高位）], anchor: "north", size: 5.6pt)
  lbl((x0 + 8.5 * u, Y(1.18)), [ch], anchor: "north", size: 5.6pt, color: c-ch)
  lbl((x0 + 13 * u, Y(1.18)), [line 内字节], anchor: "north", size: 5.6pt)

  lbl((0.15, Y(1.65)), [第 k 条], size: 5.8pt)
  strip(1.44, "0000000000000000")
  lbl((7.62, Y(1.65)), [ch = 0], size: 5.8pt, color: c-ch)

  lbl((0.15, Y(2.15)), [第 k+1 条], size: 5.8pt)
  strip(1.94, "0000000001000000")
  lbl((7.62, Y(2.15)), [ch = 1], size: 5.8pt, color: c-ch)

  lbl((0.15, Y(2.60)),
    [一次 miss 的 8 条 line 是连续地址 ⇒ ch 位 0→7 依次加一，刚好散到 8 个控制器],
    size: 5.6pt)

  // ---------- (b) layout ----------
  lbl((0.15, Y(2.92)), [(b) layout：layout 先定组属于哪个通道，再把组放进它的 slab],
    size: 6.8pt, color: c-fg, weight: "bold")

  lbl((x0 + 3.5 * u, Y(3.10)), [期号（slab 轮次）], anchor: "north", size: 5.6pt)
  lbl((x0 + 8.5 * u, Y(3.10)), [c], anchor: "north", size: 5.6pt, color: c-ch)
  lbl((x0 + 13 * u, Y(3.10)), [line 内字节], anchor: "north", size: 5.6pt)

  lbl((0.15, Y(3.59)), [第 k 条], size: 5.8pt)
  strip(3.38, "0000000000000000")
  lbl((7.62, Y(3.59)), [c = g mod 8], size: 5.8pt, color: c-ch)

  lbl((0.15, Y(4.09)), [第 k+1 条], size: 5.8pt)
  strip(3.88, "0000001000000000")
  lbl((7.62, Y(4.09)), [c 不变，期号 +1], size: 5.8pt, color: c-ch)

  lbl((0.15, Y(4.54)),
    [同组的 8 条 line 各占自己通道的一个 slab ⇒ c 位恒等于组号，地址并不连续],
    size: 5.6pt)

  // ---------- 结论 ----------
  draw.line((0.15, Y(4.86)), (10.8, Y(4.86)), stroke: 0.5pt + c-frame)
  lbl((0.15, Y(5.04)),
    [两条路其实是同一个解码函数（slab 宽 = K，通道位永远落在这三位），差别只在谁决定它：],
    size: 5.8pt)
  lbl((0.15, Y(5.32)),
    [interleave 由地址算出来，layout 先定通道、再挑一个落得进去的地址。],
    size: 5.8pt)
}))
