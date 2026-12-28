// 「一个实现 = family + variant」的三张卡片。
//
// 替代原先的 d2 版本：d2 把它画成三个嵌套容器、每层再套两个节点，画出来宽
// 1841 px，进正文只剩 0.4 倍。这里用 Typst 原生布局排成三行卡片，参数显式断行，
// 宽度固定 15 cm。
//
//   typst compile family-layers.typ ../../assets/family-layers.svg -f svg
//   typst compile --input dark=1 family-layers.typ ../../assets/family-layers-dark.svg -f svg
#let dark = sys.inputs.at("dark", default: "0") == "1"

#set page(width: 15cm, height: auto, margin: 8pt, fill: if dark { none } else { rgb("#ffffff") })
#set text(size: 9pt, fill: if dark { rgb("#e3e9f0") } else { rgb("#1f2937") },
  font: ("Noto Sans CJK SC", "Noto Sans CJK JP"))

#let muted = if dark { rgb("#9aa7b4") } else { rgb("#5b6674") }
#let ink = if dark { rgb("#e3e9f0") } else { rgb("#1f2937") }

// 三族的强调色，与 implementations 页其它图的配色同一套
#let accent = (
  if dark { rgb("#5eead4") } else { rgb("#0f766e") },
  if dark { rgb("#f9a8d4") } else { rgb("#be185d") },
  if dark { rgb("#fcd34d") } else { rgb("#b45309") },
)

#let fam(name, params, variant, c) = block(
  width: 100%,
  radius: 5pt,
  inset: (x: 9pt, y: 7pt),
  stroke: 0.8pt + c,
  fill: c.transparentize(93%),
  grid(
    columns: (5.2cm, 0.5cm, 1fr),
    align: (left, center + horizon, left),
    [
      #text(size: 10.5pt, weight: "bold", fill: c)[#name]
      #linebreak()
      #text(size: 7.7pt, fill: muted)[#params]
    ],
    text(size: 11pt, fill: c)[→],
    text(size: 8.4pt, fill: ink)[#variant],
  ),
)

#block(width: 100%)[
  #text(size: 10pt, weight: "bold")[一个实现 = family（外层）+ variant（内层）]
  #linebreak()
  #text(size: 8pt, fill: muted)[外层决定阵列几何与几个大旋钮，内层决定这一族内部的调度与流水]
]

#v(5pt)

#fam("Systolic · 脉动阵列",
  [--height × --width、--clusters #linebreak() --split],
  [variant：`--dataflow` = ws / os / is #linebreak() ws-os / ws-is / as-os / rs],
  accent.at(0))

#v(5pt)

#fam("MxCore · 微缩放 tensor core",
  [--vector-size × --npe、--reuse #linebreak() --pipe-regs、--tcdm-bits],
  [variant：v × npe 与 reuse 的任意组合],
  accent.at(1))

#v(5pt)

#fam("OuterProduct · 广播外积",
  [--height × --width、--pipe-regs #linebreak() --datapath],
  [variant：任意非零 rows × cols，`pipe = 0` 即同拍结果],
  accent.at(2))
