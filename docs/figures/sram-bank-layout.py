#!/usr/bin/env python3.10
"""一拍 8 个地址在 8 个逻辑 bank 上的落位：步长 σ 决定冲突拍数 γ。

用 drawsvg-figures 技能的 drawsvg_layout 模块手排（bank 条 + 圆点 + 注解），
深浅两版同一份坐标：

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/sram-bank-layout.py docs/assets/sram-bank-layout.svg
  ... --dark docs/assets/sram-bank-layout-dark.svg

图只表达「同一拍的 P 个等步长地址怎么散到 bank 上」，数值按 onchip-parallelism
第 4 节的公式：bank(a) = floor(a/W_b) mod N_b，m = σ/W_b，
N_touched = N_b/gcd(m, N_b)，γ = max(1, ceil(P/N_touched))。
"""
from __future__ import annotations

import sys

import drawsvg as dw

from drawsvg_layout import Sheet, banks
from svg_math import MathKit

W = 720
H = 320
NB = 8           # 逻辑通道数
P = 8            # 一拍的访问数
BANK_W = 54      # 每个 bank 方块宽
BANK_H = 26


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(W, H, theme=theme, math=kit,
              title=r"一拍 8 个地址在 8 个 bank 上的落位：步长决定 $\gamma$",
              subtitle=r"$N_b = 8$、$W_b = 16\ \mathrm{B}$；访问是等步长地址 "
                       r"$a_k = a_0 + k\sigma$，$m = \sigma/W_b$；"
                       r"同格里多个点表示这些访问要在同一 bank 上串行")
    t = s.t
    x_banks = 176
    w_banks = NB * BANK_W + (NB - 1) * 2

    cases = [
        (r"$\sigma = 16\ \mathrm{B}$", r"$m = 1$，8 个 bank 各一个", 1, r"$\gamma = 1$"),
        (r"$\sigma = 32\ \mathrm{B}$", r"$m = 2$，每个 bank 两个", 2, r"$\gamma = 2$"),
        (r"$\sigma = 512\ \mathrm{B}$", r"$m = 32$，全挤在 b0", 32, rf"$\gamma = {P}$"),
    ]

    for i, (sig, sub, m, gamma) in enumerate(cases):
        y = s.y0 + i * 78
        s.label(s.pad, y + 3, sig, 12.5, t.ink, anchor="start", weight="bold")
        s.label(s.pad, y + 20, sub, 10.5, t.muted, anchor="start")
        banks(s, x_banks, y, w_banks, BANK_H, NB)

        # 第 k 个访问落在 bank (k·m) mod N_b
        landing: dict[int, list[int]] = {}
        for k in range(P):
            landing.setdefault((k * m) % NB, []).append(k)
        conflict = len(landing) < P
        dot = t.warn if conflict else t.bus
        for b, ks in landing.items():
            cx0 = x_banks + b * (BANK_W + 2) + BANK_W / 2
            for j in range(len(ks)):
                dx = (j % 4 - (min(len(ks), 4) - 1) / 2) * 11
                dy = (j // 4) * 10
                s.d.append(dw.Circle(cx0 + dx, y + BANK_H / 2 - 4 + dy, 3.4,
                                     fill=dot, stroke="none"))

        s.label(x_banks + w_banks + 20, y + 4, gamma, 13,
                t.warn if conflict else t.ink, anchor="start", weight="bold")

        if i == 0:
            for b in range(NB):
                cx = x_banks + b * (BANK_W + 2) + BANK_W / 2
                s.label(cx, y + BANK_H + 6, f"b{b}", 9.5, t.muted)

    s.label(s.pad, H - 34,
            r"$\mathrm{bank}(a) = \lfloor a/W_b\rfloor \bmod N_b$；$m = \sigma/W_b$；"
            r"$N_{\mathrm{touched}} = N_b/\gcd(m, N_b)$；"
            r"$\gamma = \max(1, \lceil P/N_{\mathrm{touched}}\rceil)$",
            10.5, t.muted, anchor="start")
    return s


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dark = "--dark" in sys.argv
    out = args[0] if args else "sram-bank-layout.svg"
    theme = "dark" if dark else "light"
    kit = MathKit()
    draw(theme, kit)
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)


if __name__ == "__main__":
    main()
