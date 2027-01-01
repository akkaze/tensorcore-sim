// 元素 → 地址 → 通道：两个环节各是一次函数 —— memory-parallelism 页第 2 节。
//
// 五级从上往下：元素 → 行号 → 一次 burst → 通道 → 通道内地址。前两跳把「第几个
// 元素」换成「哪一条 line、拿到哪一段地址」，后两跳把地址换成通道。
//
//   typst compile docs/figures/elem-addr-channel.typ docs/assets/elem-addr-channel.svg -f svg
//   typst compile --input dark=1 docs/figures/elem-addr-channel.typ docs/assets/elem-addr-channel-dark.svg -f svg
//   typst compile docs/figures/elem-addr-channel.typ /tmp/elem-addr-channel.png -f png --ppi 200

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#let c-line = series.at(2)   // 行 / 地址：橙
#let c-ch = series.at(0)     // 通道：蓝

#let H = 6.78
#let Y(y) = H - y

#let xb = 0.05      // 框左沿
#let wb = 9.3       // 框宽
#let hb = 1.10      // 框高
#let gap = 0.30     // 框间留给箭头的空隙
#let step = hb + gap

#let ytop(i) = 0.02 + i * step

/// 一级：阶段名 + 公式 + 一行注解，箭头从上一级的框底指到这一级的框顶。
#let stage(i, title, formula, note, color: c-wire) = {
  draw.group({
    let cx = xb + wb / 2
    if i > 0 {
      wire((cx, Y(ytop(i) - gap)), (cx, Y(ytop(i))), color: c-wire)
    }
    blk(
      (xb, Y(ytop(i))),
      (xb + wb, Y(ytop(i) + hb)),
      align(center, [
        #text(size: 7.4pt, weight: "bold", fill: c-fg)[#title]
        \
        #text(size: 7.2pt)[#formula]
        \
        #text(size: 5.4pt, fill: c-muted)[#note]
      ]),
      color: color,
      size: 5.4pt,
    )
  })
}

#enlarge(canvas({
  import draw: *

  stage(0, [元素], [$e = 0, 1, 2, dots$], [按操作数稠密编号，$b_e$ 是元素字节宽])
  stage(1, [行号], [$L(e) = floor((e dot b_e) \/ B_"tx")$],
    [一条 line 就是一次 DRAM 事务], color: c-line)
  stage(2, [一次 burst], [$L times B_"tx" " 字节"$],
    [连续 $L$ 条 line，每次 miss 按顺序分配], color: c-line)
  stage(3, [通道], [$op("ch") = floor(a \/ K) mod N_"ch"$],
    [$K = B_"tx" dot 2^i$，走满 $N_"ch"$ 段回到起点], color: c-ch)
  stage(4, [通道内地址], [$a' = floor(a \/ (K N_"ch")) dot K + (a mod K)$],
    [通道位被挖掉，高位移下来], color: c-ch)
}))
