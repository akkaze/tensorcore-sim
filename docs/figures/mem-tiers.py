#!/usr/bin/env python3.10
"""三层共存：片外 DRAM 通道、片上 SRAM bank 条、H×W 脉动阵列同处一颗芯片。

和 onchip-path 的分工：那张画的是「先后相接的六级单元」，这张画的是「同一拍同时在
工的三层并行单元」——通道与 bank 各取各的模，数量不必相等，粒度只差一档
（事务 $B_{tx}$ 对 bank 字宽 $W_b$）。

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts MATHJAX_ROOT=~/.local/share/svg-math \
    python3.10 docs/figures/mem-tiers.py docs/assets/mem-tiers.svg
  ... --dark docs/assets/mem-tiers-dark.svg
"""
from __future__ import annotations

import sys

import drawsvg as dw

from drawsvg_layout import Sheet, banks
from svg_math import MathKit

W = 720
X0, X1 = 22, 698          # 芯片左右边界
ON_H = 216                # 片上分区高度
NB = 8                    # 图上画出来的 bank 格数
CH_X, CH_W, CH_GAP = 34, 155, 10
CH_NAMES = ("ch 0", "ch 1", "…", r"ch $N_{ch}-1$")


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(W, 700, theme=theme, math=kit,
              title="三层共存：片外通道、片上 bank 条、脉动阵列",
              subtitle=r"三层同拍并行：$N_{ch}$ 个通道搬入、$N_b$ 个 bank 供数、"
                       r"$H\times W$ 个 PE 乘加；通道与 bank 各取各的模")
    t = s.t
    y = s.y0

    # ---- 片上分区 ----
    s.frame(X0, y, X1 - X0, ON_H, "片上（一个集群，$P$ 个集群复制 $P$ 份）")

    # 阵列（左）
    ax = X0 + 34
    s.label(ax, y + 30, r"脉动阵列 $H\times W$", 12, t.ink, anchor="start", weight="bold")
    g = s.grid([[{"text": "PE", "fill": t.array}] * 4 for _ in range(4)],
               ax, y + 52, gap=4, cell_w=26, cell_h=24, text_size=9.5)
    s.label(ax, g.bottom + 8, r"每拍取 $H$ 行 + $W$ 列", 10, t.muted, anchor="start")
    s.label(ax, g.bottom + 24, r"共 $H\cdot W$ 次 MAC", 10, t.muted, anchor="start")

    # bank 条（右）
    bx = 262
    bw = X1 - 14 - bx
    s.label(bx, y + 30, r"片上 SRAM：$N_b$ 个 bank", 12, t.ink, anchor="start",
            weight="bold")
    s.label(bx, y + 49,
            r"每 bank $W_b$ 字节 × $P_p$ 端口（图示 $N_b=8$、$W_b=16$ B）",
            10, t.muted, anchor="start")
    by = y + 70
    banks(s, bx, by, bw, 32, NB, gap=4)
    cell_w = (bw - 4 * (NB - 1)) / NB
    for i, name in ((0, "b0"), (1, "b1"), (NB - 1, r"$b_{N_b-1}$")):
        s.label(bx + i * (cell_w + 4) + cell_w / 2, by + 36, name, 9.5, t.muted)
    s.label(bx, by + 56, r"无冲突时 $B_{sram}=N_bW_bP_p$ 字节/拍", 10.5, t.ink,
            anchor="start")
    s.label(bx, by + 80, r"$\mathrm{bank}(a)=\lfloor a/W_b\rfloor \bmod N_b$", 11,
            t.ink, anchor="start")
    s.label(bx, by + 102,
            r"$\mathrm{ch}(a)=\lfloor a/K\rfloor \bmod N_{ch}$，$K=B_{tx}2^{i}$", 11,
            t.ink, anchor="start")
    s.label(bx, by + 124, r"两级各算各的模：$N_b$ 与 $N_{ch}$ 之间没有等式", 10,
            t.muted, anchor="start")

    # 阵列 ↔ bank：两条反向箭头，方向写在文字里
    gap_mid = (ax + 116 + bx) / 2
    s.bus([(bx - 2, y + 80), (ax + 118, y + 80)], width=2.2)
    s.bus([(ax + 118, y + 132), (bx - 2, y + 132)], width=2.2)
    s.label(gap_mid, y + 96, r"← 取 $H{+}W$ 字", 9.5, t.muted)
    s.label(gap_mid, y + 114, r"→ 写 $C$ 块", 9.5, t.muted)

    # ---- 地址映射总线：出片 ----
    bar_y = y + ON_H + 26
    ch_top = bar_y + 34
    centers = [CH_X + i * (CH_W + CH_GAP) + CH_W / 2 for i in range(4)]
    s.bus([(360, y + ON_H), (360, bar_y)], width=2.4)
    s.bus([(centers[0], bar_y), (centers[-1], bar_y)], width=3.2, arrow=False)
    for cx in centers:
        s.bus([(cx, bar_y), (cx, ch_top)], width=2.4)
        s.d.append(dw.Circle(cx, bar_y, 2.6, fill=t.bus, stroke="none"))
    s.label(352, bar_y - 14, "按地址落通道", 10, t.muted, anchor="end")

    # ---- 片外分区 ----
    fy = bar_y + 20
    s.frame(X0, fy, X1 - X0, 104, "片外")
    for i, name in enumerate(CH_NAMES):
        s.block(CH_X + i * (CH_W + CH_GAP), fy + 30, CH_W, 46, name,
                "" if i == 2 else "控制器 + 颗粒", fill=t.panel, size=12,
                sub_size=9.5, dash="4 3" if i == 2 else None)
    s.label(CH_X, fy + 82, r"片外 $N_{ch}$ 个通道各带一个控制器；每通道 $B_{ch}$ 字节/拍，"
                           r"聚合 $B_{agg}=N_{ch}B_{ch}$", 10.5, t.ink, anchor="start")

    # ---- 页尾：粒度与带宽 ----
    s.label(X0, fy + 120,
            r"粒度只差一档：片外按事务 $B_{tx}$（64 B）搬，片上按 bank 字 $W_b$（16 B）取；",
            10.5, t.muted, anchor="start")
    s.label(X0, fy + 138,
            r"$W_b$ 整除 $B_{tx}$ 时，一条 line 正好落到 $B_{tx}/W_b$ 个 bank 上。",
            10.5, t.muted, anchor="start")
    s.label(X0, fy + 156,
            r"$N_bW_bP_p$ 不低于 $N_{ch}B_{ch}$，片内就不会比片外先饱和；通道数与 bank "
            r"数本身不必相等。",
            10.5, t.muted, anchor="start")
    s.fit(fy + 168)
    return s


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "mem-tiers.svg"
    theme = "dark" if "--dark" in sys.argv else "light"
    kit = MathKit()
    draw(theme, kit)                 # 第一遍：收集用到的公式
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)
