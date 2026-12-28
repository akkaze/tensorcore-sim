#!/usr/bin/env python3.10
"""CacheLineInterleave：连续地址按 K 切片，切片轮流进通道。

用 drawsvg-figures 技能的 drawsvg_layout 手排（两条 16 格地址条 + 括号标注），
深浅两版同一份坐标：

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/interleave-strip.py docs/assets/interleave-strip.svg
  ... --dark docs/assets/interleave-strip-dark.svg

一格是一条 64 B 的 line（一次 DRAM 事务），格内数字是它落的通道号，颜色也是。
通道号按 src/sim/memory/dram_config.rs 的 ChannelMap：
  ch = (a >> (log2 B_tx + i)) & (N_ch - 1) = ⌊a/K⌋ mod N_ch，K = B_tx·2^i。
上面 i = 0（一段 = 一条 line），下面 i = 2（一段 = 4 条 line）：同样 16 条 line，
前者的通道号逐格轮转，后者成块轮转，所以连续访存摊到的通道数完全不同。
"""
from __future__ import annotations

import sys

import drawsvg as dw

from drawsvg_layout import Sheet
from svg_math import MathKit

W = 604
CELL_W = 32
CELL_H = 30
GAP = 3
X0 = 22            # 地址条左沿
NL = 16            # 一条地址条上的 line 数
NCH = 4            # 通道数

# 一档底色 = 一个通道
CH = {
    "light": ["#dbeafe", "#d8f3e4", "#fdecc8", "#f1dcf6"],
    "dark": ["#1e3450", "#17392f", "#3a3218", "#33243c"],
}


def strip_w() -> float:
    return NL * CELL_W + (NL - 1) * GAP


def bracket(s: Sheet, x0: float, x1: float, y: float, label: str):
    """横括号 + 居中注解，括号画在 `y`，两端各上挑 5 px。"""
    s.d.append(dw.Path(f"M {x0},{y - 5} L {x0},{y} L {x1},{y} L {x1},{y - 5}",
                       fill="none", stroke=s.t.line, stroke_width=1.1))
    s.label((x0 + x1) / 2, y + 4, label, 9.6, s.t.muted)


def strip(s: Sheet, x: float, y: float, chans: list[int], cols: list[str]):
    """一排 line：格内写通道号，底色按通道区分。`chans[k]` 是第 k 条 line 的通道。"""
    for k, ch in enumerate(chans):
        cx = x + k * (CELL_W + GAP)
        s.d.append(dw.Rectangle(cx, y, CELL_W, CELL_H, fill=cols[ch],
                                stroke=s.t.line, stroke_width=0.9, rx=4))
        s.label(cx + CELL_W / 2, y + CELL_H / 2 - 5, str(ch), 10.5, s.t.muted)
        s.label(cx + CELL_W / 2, y + CELL_H + 8, str(k), 9.5, s.t.muted)


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(
        W, 430, theme=theme, math=kit,
        title="CacheLineInterleave：地址按 K 切片，切片轮流进通道",
        subtitle=r"$N_{ch} = 4$，一条 line = 64 B = 一次 DRAM 事务；$K = B_{tx}2^{i}$ 是一段，"
                 r"$ch = \lfloor a/K\rfloor \bmod N_{ch}$。一格的数字与底色都是它落进的通道",
    )
    cols = CH[theme]
    sw = strip_w()

    # ---- (a) i = 0：一段一条 line ----
    ya = s.y0
    s.label(X0, ya, r"(a) $i = 0$ ⇒ $K = 64$ B：一条 line 一段，逐条换通道",
            11.5, s.t.ink, anchor="start", weight="bold")
    s.label(X0 + sw, ya + 1, r"$ch = \lfloor a/64\rfloor \bmod 4$",
            10, s.t.muted, anchor="end")
    ya += 20
    strip(s, X0, ya, [k % NCH for k in range(NL)], cols)
    yb = ya + CELL_H + 22
    bracket(s, X0, X0 + CELL_W, yb, r"$K$ = 1 条")
    bracket(s, X0, X0 + 4 * CELL_W + 3 * GAP, yb + 24, r"一圈 = $K\cdot N_{ch}$ = 256 B")

    # ---- (b) i = 2：一段四条 line ----
    ya2 = yb + 52
    s.label(X0, ya2, r"(b) $i = 2$ ⇒ $K = 256$ B：4 条 line 一段，成块换通道",
            11.5, s.t.ink, anchor="start", weight="bold")
    s.label(X0 + sw, ya2 + 1, r"$ch = \lfloor a/256\rfloor \bmod 4$",
            10, s.t.muted, anchor="end")
    ya2 += 20
    strip(s, X0, ya2, [(k // 4) % NCH for k in range(NL)], cols)
    yb2 = ya2 + CELL_H + 22
    bracket(s, X0, X0 + 4 * CELL_W + 3 * GAP, yb2, r"$K$ = 4 条")
    bracket(s, X0, X0 + sw, yb2 + 24, r"一圈 = $K\cdot N_{ch}$ = 1 KiB")

    # ---- 结论 ----
    yc = yb2 + 52
    s.label(X0, yc,
            "一拍读连续 4 条 line：(a) 里正好散到 4 个通道，(b) 里全压 ch 0。",
            10.5, s.t.ink, anchor="start")
    s.label(X0, yc + 18,
            r"$K$ 越大，一段越长、同通道步长 $K N_{ch}$ 越大，一拍越摊不开（第 6 节实测）。",
            10.5, s.t.muted, anchor="start")
    s.fit(yc + 36)
    return s


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dark = "--dark" in sys.argv
    out = args[0] if args else "interleave-strip.svg"
    theme = "dark" if dark else "light"
    kit = MathKit()
    draw(theme, kit)
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)


if __name__ == "__main__":
    main()
