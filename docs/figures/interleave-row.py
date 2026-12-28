#!/usr/bin/env python3.10
"""一个 DRAM row 里能摊开几个通道：K 变大，有效通道数掉、步长跨行。

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/interleave-row.py docs/assets/interleave-row.svg
  ... --dark docs/assets/interleave-row-dark.svg

一条带 = 一个 DRAM row（8 KiB）的连续地址，颜色 = 这段地址落进的通道。
段宽按 K 等比缩放，所以带上的段数就是 $R_{row}/K$，也是这个 row 能碰到的
最大通道数；右侧给出同通道步长 $K N_{ch}$ 与它是 row 的几倍。
实测数字取自 memory-parallelism 第 6 节的表。
"""
from __future__ import annotations

import sys

import drawsvg as dw

from drawsvg_layout import Sheet
from svg_math import MathKit

W = 720
BAND_X0, BAND_X1 = 136, 576
BAND_W = BAND_X1 - BAND_X0
BAND_H = 26
ROW = 8192            # 一个 DRAM row 的字节数
NCH = 8               # 通道数
ROW_STEP = 64         # 行距

# 8 个通道各一色
CH = {
    "light": ["#cfe0fb", "#c8ecd8", "#fbe3af", "#ecd0f4",
              "#f9d0c6", "#c6e9f4", "#dcdff2", "#dceac0"],
    "dark": ["#24405f", "#1b4538", "#463c1d", "#3d2a47",
             "#4a2c21", "#173e45", "#2d3253", "#344027"],
}

# (i, K 字节, K 的写法, 有效通道数, 同通道步长, 与 row 的倍数, 是否跨行)
CASES = [
    (0, 64, r"64\ \mathrm{B}", 8, "512 B", r"$0.06\times$", False),
    (3, 512, r"512\ \mathrm{B}", 8, "4 KiB", r"$0.5\times$", False),
    (6, 4096, r"4\ \mathrm{KiB}", 2, "32 KiB", r"$4\times$", True),
    (9, 32768, r"32\ \mathrm{KiB}", 1, "256 KiB", r"$32\times$", True),
]


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(W, 470, theme=theme, math=kit,
              title="交错粒度：一个 row 里能摊开几个通道",
              subtitle=r"$R_{row}=8$ KiB、$N_{ch}=8$、$B_{tx}=64$ B；一条带是一个 row 的连续"
                       r"地址，颜色 = 这段落进的通道，段宽 = $K$")
    t = s.t
    cols = CH[theme]
    y = s.y0

    for i, K, k_txt, neff, step, mult, over in CASES:
        # 左：档位
        s.label(BAND_X0 - 16, y + 9, rf"$i={i}$", 11.5, t.ink, anchor="end",
                weight="bold")
        s.label(BAND_X0 - 16, y + 23, rf"$K={k_txt}$", 9.5, t.muted, anchor="end")

        # 中：一个 row 的地址带，段宽按 K 等比
        n = max(1, ROW // K)
        seg = BAND_W * min(1.0, K / ROW)
        for k in range(n):
            s.d.append(dw.Rectangle(BAND_X0 + k * seg, y, seg, BAND_H,
                                    fill=cols[k % NCH], stroke="none"))
        s.d.append(dw.Rectangle(BAND_X0, y, BAND_W, BAND_H, fill="none",
                                stroke=t.line, stroke_width=1.1, rx=3))

        # 右：有效通道数与步长
        s.label(BAND_X1 + 14, y + 9, f"{neff} 通道", 10.5,
                t.warn if over else t.ink, anchor="start", weight="bold")
        s.label(BAND_X1 + 14, y + 21, rf"步长 {step}", 9, t.muted, anchor="start")
        s.label(BAND_X1 + 14, y + 33,
                (r"$" + mult.strip("$") + r"$ row，跨行" if over
                 else r"$" + mult.strip("$") + r"$ row，行内"),
                9, t.warn if over else t.muted, anchor="start")
        y += ROW_STEP

    # 标尺：一个 row = 8 KiB
    yr = y - ROW_STEP + BAND_H + 20
    ticks = ("0", "2 KiB", "4 KiB", "6 KiB", "8 KiB")
    for k, name in enumerate(ticks):
        x = BAND_X0 + k * BAND_W / 4
        s.d.append(dw.Line(x, yr - 4, x, yr, stroke=t.line, stroke_width=1))
        s.label(x, yr + 4, name, 9, t.muted,
                anchor="start" if k == 0 else ("end" if k == 4 else "middle"))

    # 结论
    yc = yr + 34
    s.label(BAND_X0 - 114, yc,
            r"$K\,N_{ch}\le R_{row}$ 时，同一通道的下一段还在这一行里；超过就每次开新行，"
            r"一个 row 也只碰得到 $R_{row}/K$ 个通道。", 10.5, t.ink, anchor="start")
    s.label(BAND_X0 - 114, yc + 18,
            r"实测 stall：$i=0$ 50 580、$i=3$ 54 237、$i=6$ 3 584 836、"
            r"$i=9$ 6 085 528 周期。", 10.5, t.muted, anchor="start")
    s.fit(yc + 36)
    return s


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dark = "--dark" in sys.argv
    out = args[0] if args else "interleave-row.svg"
    theme = "dark" if dark else "light"
    kit = MathKit()
    draw(theme, kit)
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)


if __name__ == "__main__":
    main()
