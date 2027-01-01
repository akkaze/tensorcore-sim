#!/usr/bin/env python3.10
"""三种地址生成器把哪些元素挪到了相邻地址：4×4 矩阵、τ=2 的 permuted id。

用 drawsvg-figures 技能的 drawsvg_layout 手排（四张 4×4 格子 + 图例 + 注记），
深浅两版同一份坐标：

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/layout-permute.py docs/assets/layout-permute.svg
  ... --dark docs/assets/layout-permute-dark.svg

格子里的数字按 onchip-parallelism 第 2 节与 memory-parallelism 第 3 节的公式：

  contiguous  e = 4r + c
  channel     (⌊c/τ⌋·4 + r)·τ + c%τ
  token       (⌊r/τ⌋·4 + c)·τ + r%τ
  skewed      (⌊c/τ⌋·4 + (r+g)%4)·τ + c%τ，g = ⌊c/τ⌋

颜色按 ⌊id/4⌋ 分组：同色的 4 个元素在地址上连续，所以「哪些元素被挤到一起」
一眼可见。skewed 的组 g 里相位会绕回组顶，同色带因此在第一/最后一列断开。
"""
from __future__ import annotations

import sys

from drawsvg_layout import Sheet
from svg_math import MathKit

W = 762
CELL_W = 36
CELL_H = 30
GAP = 4
PANEL_GAP = 22
X0 = 48            # 第一张格子阵的左沿，左边留给 r0..r3

# 同一段相邻地址（⌊id/4⌋）的四档底色
BANDS = {
    "light": ["#dbeafe", "#d8f3e4", "#fdecc8", "#f1dcf6"],
    "dark": ["#1e3450", "#17392f", "#3a3218", "#33243c"],
}


def ids(layout: str, n: int = 4, tau: int = 2) -> list[list[int]]:
    """4×4 矩阵上每个 (r, c) 的 permuted id，行是 token、列是通道。"""
    out = []
    for r in range(n):
        row = []
        for c in range(n):
            if layout == "contiguous":
                e = r * n + c
            elif layout == "channel":
                e = ((c // tau) * n + r) * tau + c % tau
            elif layout == "token":
                e = ((r // tau) * n + c) * tau + r % tau
            elif layout == "skewed":
                g = c // tau
                e = ((g * n) + (r + g) % n) * tau + c % tau
            else:  # pragma: no cover - 拼错名字时直接炸，别出静默的错图
                raise ValueError(layout)
            row.append(e)
        out.append(row)
    return out


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(
        W, 360, theme=theme, math=kit,
        title="三种地址生成器把哪些元素挪到了相邻地址",
        subtitle=r"4×4 矩阵、$\tau = 2$：行 = token 下标 $r$、列 = 通道 $c$，格内数字是重排后的"
                 r"线性地址 $\mathrm{permuted\ id}$；同色的 4 个元素在地址上连续",
    )
    t = s.t
    bands = BANDS[theme]

    # ---- 图例：四档 id 段 ----
    lx = s.pad
    ly = s.y0
    for i, (lo, hi) in enumerate([(0, 3), (4, 7), (8, 11), (12, 15)]):
        x = lx + i * 96
        s.d.append(_swatch(x, ly + 1, bands[i], t.line))
        s.label(x + 18, ly - 1, f"id {lo}–{hi}", 10.5, t.muted, anchor="start")

    grid_y = ly + 54
    grid_w = 4 * CELL_W + 3 * GAP

    panels = [
        ("contiguous", "不重排", r"$e = 4r + c$", "相邻 = 左右（同一行）"),
        ("channel", "按通道分块", r"$(\lfloor c/\tau\rfloor\cdot 4 + r)\,\tau + c\%\tau$",
         r"相邻 = 上下（同一 $c$ 组）"),
        ("token", "按 token 分块", r"$(\lfloor r/\tau\rfloor\cdot 4 + c)\,\tau + r\%\tau$",
         r"相邻 = 左右（同一 $r$ 组）"),
        ("skewed", "分块 + 相位", r"$(\lfloor c/\tau\rfloor\cdot 4 + (r{+}g)\%4)\,\tau + c\%\tau$",
         r"同 channel，但每组起点错开 $g$ 行"),
    ]

    bottoms = []
    for i, (name, sub, formula, meaning) in enumerate(panels):
        x = X0 + i * (grid_w + PANEL_GAP)
        cell = [[dict(text=str(v), fill=bands[v // 4], fg=t.ink) for v in row]
                for row in ids(name)]
        s.grid(cell, x, grid_y, gap=GAP, cell_w=CELL_W, cell_h=CELL_H,
               row_labels=[f"r{k}" for k in range(4)] if i == 0 else None,
               col_labels=[f"c{k}" for k in range(4)] if i == 0 else None,
               label_size=11, text_size=12.5)
        cx = x + grid_w / 2
        s.label(cx, grid_y + 4 * CELL_H + 3 * GAP + 14, name, 12, t.ink, weight="bold")
        s.label(cx, grid_y + 4 * CELL_H + 3 * GAP + 32, sub, 10.5, t.muted)
        s.label(cx, grid_y + 4 * CELL_H + 3 * GAP + 49, formula, 9.6, t.muted)
        s.label(cx, grid_y + 4 * CELL_H + 3 * GAP + 66, meaning, 9.6, t.muted)
        bottoms.append(grid_y + 4 * CELL_H + 3 * GAP + 66)

    bottom = max(bottoms) + 26
    s.label(s.pad, bottom,
            "格子里是地址顺序，格子的位置是元素在矩阵里的位置：两者对不上，就是布局把元素挪了。",
            10.5, t.muted, anchor="start")
    s.fit(bottom + 18)
    return s


def _swatch(x: float, y: float, fill: str, line: str):
    import drawsvg as dw
    return dw.Rectangle(x, y, 14, 11, fill=fill, stroke=line, stroke_width=0.9, rx=2)


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dark = "--dark" in sys.argv
    out = args[0] if args else "layout-permute.svg"
    theme = "dark" if dark else "light"
    kit = MathKit()
    draw(theme, kit)
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)


if __name__ == "__main__":
    main()
