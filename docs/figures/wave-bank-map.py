#!/usr/bin/env python3.10
"""对角波前落 bank：第 t 拍的四列各读一个 token，各落一个逻辑通道。

替代原先的 d2 版本：两行各 4 格 + 4 条带标签的边，自动布局把它拉到 1508 px，
进正文缩到 0.5 倍。这里手写坐标，宽度固定 720 px。

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/wave-bank-map.py docs/assets/wave-bank-map.svg
"""
from __future__ import annotations

import sys

from drawsvg_layout import Sheet
from svg_math import MathKit

W = 720
X0, CW, GAP = 52, 148, 12
N = 4


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(W, 352, theme=theme, math=kit,
              title="对角波前落 bank：一拍四列，四个通道",
              subtitle=r"列 $g$ 读 token $t-g$；错相之后同一拍的四个字落在四个不同 bank，"
                       r"各取一行")
    t = s.t
    y = s.y0

    # ---- 第一行：第 t 拍的四列 ----
    s.frame(X0 - 12, y, CW * N + GAP * (N - 1) + 24, 78,
            "第 t 拍的对角波前（--layout skewed）", dash="5 4")
    for i in range(N):
        cx = X0 + i * (CW + GAP)
        token = r"$t$" if i == 0 else rf"$t-{i}$"
        s.block(cx, y + 30, CW, 36, f"列 {i}", f"读 token {token}", fill=t.array,
                size=11.5, sub_size=9.5)

    # ---- 列 → bank 的 1 字 ----
    for i in range(N):
        cx = X0 + i * (CW + GAP) + CW / 2
        s.bus([(cx, y + 78), (cx, y + 116)], label="", width=2.2)
        s.label(cx + 6, y + 86, "1 字", 9.5, t.muted, anchor="start")

    # ---- 第二行：逻辑通道 ----
    s.frame(X0 - 12, y + 118, CW * N + GAP * (N - 1) + 24, 78,
            r"逻辑通道：$N_b$ 个 bank，每拍各取一行", dash="5 4")
    for i in range(N):
        cx = X0 + i * (CW + GAP)
        s.block(cx, y + 148, CW, 36, f"bank {i}", "", fill=t.mem, size=11.5)

    # ---- 页尾：对齐条件 ----
    s.label(X0 - 12, y + 210,
            r"一条列组占一个字，所以 $\tau\cdot b = W_b$ 时同一拍的列组正好铺满四个 bank；",
            10.5, t.muted, anchor="start")
    s.label(X0 - 12, y + 226,
            r"$\tau\cdot b$ 不是 $W_b$ 的整数倍时两列会撞进同一通道，$\gamma > 1$，"
            r"冲突系数按 $\gcd$ 计算。", 10.5, t.muted, anchor="start")
    return s


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "wave-bank-map.svg"
    theme = "dark" if "--dark" in sys.argv else "light"
    kit = MathKit()
    draw(theme, kit)
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)
