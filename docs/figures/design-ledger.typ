// 一次求值：五个层次各出什么数 —— design 页开头的分层总览。
//
// 每层一条色带：左侧竖排层名，带内是这一层负责的卡片，层与层之间的箭头写「交给下一层
// 什么」。五层加起来就是一条账：形状定 fold 与每 fold 拍数，计算出 compute，片上决定
// 哪些请求真的发出去，片外出 stall，最后相加并换算。
//
//   typst compile docs/figures/design-ledger.typ docs/assets/design-ledger.svg -f svg
//   typst compile --input dark=1 docs/figures/design-ledger.typ docs/assets/design-ledger-dark.svg -f svg
//   typst compile docs/figures/design-ledger.typ /tmp/design-ledger.png -f png --ppi 200

#import "chart-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let W = 10.4
#let H = 9.95
#let Y(y) = H - y

// 卡片底色：浅色主题用白，深色主题比色带更暗一档，否则卡片会融进带子里
#let c-card = if dark { rgb("#1c232c") } else { rgb("#ffffff") }

#let xl = 0.05        // 色带左沿
#let xr = W - 0.10    // 色带右沿
#let xt = 1.66        // 卡片区左沿（左侧留给竖排层名）
#let hb = 1.62        // 色带高
#let gap = 0.40       // 带间空隙：箭头 + 动作标签
#let step = hb + gap
#let ytop(i) = 0.10 + i * step

/// 一条色带：左边竖排层名，右边一排等宽卡片。
#let band(i, name, cards) = {
  draw.rect(
    (xl, Y(ytop(i) + hb)),
    (xr, Y(ytop(i))),
    fill: c-band,
    stroke: none,
    radius: 0.08,
  )
  draw.content(
    (0.62, Y(ytop(i) + hb / 2)),
    rotate(-90deg, reflow: true)[#text(size: 7.2pt, weight: "bold", fill: c-fg)[#name]],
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
    draw.content(((x + x + w) / 2, Y(ytop(i) + hb / 2)), body, anchor: "center")
    x += w + 0.14
  }
}

/// 层间箭头：从上一层带底指到下一层带顶，右侧写这一跳交出去的东西。
#let hop(i, label) = {
  let cx = (xt + xr) / 2
  draw.line(
    (cx, Y(ytop(i) + hb)),
    (cx, Y(ytop(i + 1))),
    stroke: 1pt + c-frame,
    mark: (end: "stealth", fill: c-frame),
  )
  draw.content(
    (cx + 0.09, Y((ytop(i) + hb + ytop(i + 1)) / 2)),
    text(size: 6.2pt, fill: c-muted)[#label],
    anchor: "west",
  )
}

/// 卡片内容：标题（加粗）+ 一行公式或注解。
#let c(title, line) = [
  #text(size: 7.0pt, weight: "bold", fill: c-fg)[#title]
  \
  #text(size: 5.6pt, fill: c-muted)[#line]
]

#publish(canvas({
  import draw: *

  band(0, [形状], (
    (1.0, c([GEMM], [$M times N times K$])),
    (1.0, c([阵列], [$H times W$ 个 PE])),
    (1.0, c([旋钮], [数据流 / SRAM / DRAM])),
  ))
  hop(0, [切成 fold、排成 skew])

  band(1, [计算], (
    (1.0, c([三张 demand 矩阵], [每行一拍，$-1$ 是 bubble])),
    (1.2, c([$"compute" = f times c_"fold" - 1$], [$f$ 与 $c_"fold"$ 按数据流取值])),
  ))
  hop(1, [逐拍向阵列发 demand])

  band(2, [片上], (
    (0.85, c([命中], [SRAM 命中不占周期])),
    (0.85, c([未命中], [才向片外发请求])),
    (1.15, c([bank 打分], [$ceil("load" \/ P_p)$ 记冲突拍])),
  ))
  hop(2, [缺失行按拍进队列])

  band(3, [片外], (
    (1.15, c([Ramulator 2.1], [queue + wait + flush + writeback])),
    (0.95, c([$"stall" = (q + w) \/ R$], [按 $R$ 折算回阵列时钟])),
  ))
  hop(3, [相加、换算])

  band(4, [汇总], (
    (1.2, c([$"total" = "compute" + "stall"$], [两项都按阵列拍计])),
    (0.95, c([$t = "total" times t_"CK" \/ R$], [ns、GOPS、带宽])),
  ))
}))
