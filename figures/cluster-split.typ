// 集群切分：切 M/N 只复制操作数，切 K 要付一棵归约树（或走 DRAM）。
//
//   typst compile docs/figures/cluster-split.typ docs/assets/cluster-split.svg -f svg
//   typst compile --input dark=1 docs/figures/cluster-split.typ docs/assets/cluster-split-dark.svg -f svg

#import "arch-kit.typ": *
#import "@preview/cetz:0.4.2": canvas, draw

#show: setup

#enlarge(canvas({
  import draw: *

  lbl((0.1, 7.15), [#strong[集群切分：切 $M$ / $N$ 只复制，切 $K$ 要归约]], size: 8.8pt, color: c-fg)
  lbl((0.1, 6.75), [四个 cluster 各算一段 $K$，每个输出要等所有 partial 到齐；层的数量和 fan-in 就是 `--reduction` 的旋钮],
    size: 6.6pt)

  // 左：每个 cluster 的 partial
  let py = (5.35, 4.45, 3.55, 2.65)
  for (i, y) in py.enumerate() {
    blk((0.35, y - 0.32), (2.15, y + 0.32), [cluster #i \ $C_#i = A dot B_#i$], color: c-sys, size: 6.2pt)
  }
  lbl((1.25, 6.0), [各算 $K\/4$ 段], anchor: "south", size: 6.0pt)

  // 第一层：两两合并
  let a1 = ((3.5, 4.9), (3.5, 3.1))
  for ((ax, ay), (i, j)) in a1.zip(((0, 1), (2, 3))) {
    for y in py.slice(i, j + 1) {
      wire((2.15, y), (2.8, y), (2.8, ay), (ax - 0.24, ay), color: c-merge)
    }
    node((ax, ay), [+], color: c-merge, r: 0.24, size: 8.5pt)
  }
  lbl((3.5, 5.3), [第 1 层], anchor: "south", size: 6.0pt)

  // 第二层：合并成 C
  wire((3.74, 4.9), (5.3, 4.9), (5.3, 4.14), color: c-merge)
  wire((3.74, 3.1), (4.8, 3.1), (4.8, 3.9), (5.06, 3.9), color: c-merge)
  node((5.3, 3.9), [+], color: c-merge, r: 0.24, size: 8.5pt)
  lbl((5.85, 4.42), [第 2 层], anchor: "west", size: 6.0pt)

  wire((5.54, 3.9), (6.45, 3.9), color: c-merge)
  blk((6.5, 3.55), (7.7, 4.25), [C], color: c-merge, size: 8pt)

  // 三种切法的代价
  lbl((0.1, 1.75), [切 $M$：每个 cluster 只读自己那几行 A，权重复制 $P$ 份；partial 直接拼成 C，没有归约], size: 6.4pt)
  lbl((0.1, 1.35), [切 $N$：反过来，激活复制 $P$ 份，partial 按列拼接，同样没有归约], size: 6.4pt)
  lbl((0.1, 0.95), [切 $K$：两个操作数都不复制，省下的带宽换成这棵树；片上装不下 $P+1$ 份 partial 就退回 DRAM（写 $P$ 份、读 $P$ 份）],
    size: 6.4pt)
  lbl((0.1, 0.55), [每层每个输出元素一次加法：$P-1$ 次操作、log₂ $P$ 层；`tree:<trees>x<fanin>` 就是这棵树的宽度], size: 6.4pt)
  lbl((7.9, 0.05), [`cluster_split`], anchor: "east", size: 5.8pt)
}))
