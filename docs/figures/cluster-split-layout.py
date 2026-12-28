#!/usr/bin/env python3.10
"""集群切分：同一块片外带宽下，三种切分轴的复制因子。

替代原先的 d2 版本：那条 d2 图有 4 个集群节点 + 4 个注记节点 + 5 条边，自动布局
拉到 1869 px，进正文缩到 0.4 倍。这里把「共享带宽」画成主链路、把三种切法并排
成三张卡，宽度固定 720 px。

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/cluster-split-layout.py docs/assets/cluster-split-layout.svg
"""
from __future__ import annotations

import sys

from drawsvg_layout import Sheet, banks
from svg_math import MathKit

W = 720
LEFT = (40, 360)          # 左列：DRAM → 集群
RIGHT = (390, 700)        # 右列：三张切分卡


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(W, 486, theme=theme, math=kit,
              title="集群切分：一块片外带宽，三种复制因子",
              subtitle=r"每个集群是「阵列 + $N_b$ bank」；切 $M$ / $N$ 只复制操作数，"
                       r"切 $K$ 才需要 partial 归约")
    t = s.t
    y = s.y0
    lx, lw = LEFT[0], LEFT[1] - LEFT[0]
    rx, rw = RIGHT[0], RIGHT[1] - RIGHT[0]

    # ---- 左列：共享带宽 → P 个集群 ----
    s.block(lx, y, lw, 72, "", "", fill=t.panel)
    s.label(lx + lw / 2, y + 8, r"DRAM：$N_{ch}$ 个通道", 12.5, t.ink, anchor="middle",
            weight="bold")
    banks(s, lx + 12, y + 31, lw - 24, 14, 8)
    s.label(lx + 12, y + 49,
            r"聚合带宽 $B_{\mathrm{agg}} = N_{ch}\cdot B_{ch}$（--dram-channels）", 9.5,
            t.muted, anchor="start")

    s.bus([(lx + lw / 2, y + 72), (lx + lw / 2, y + 116)], label="", width=2.4)
    s.label(lx + lw / 2 + 9, y + 78, "所有集群共享同一条", 10, t.muted, anchor="start")
    s.label(lx + lw / 2 + 9, y + 92, "片外带宽（瓶颈所在）", 10, t.muted, anchor="start")

    cw, ch, gap = 154, 52, 12
    for i in range(4):
        cx = lx + (i % 2) * (cw + gap)
        cy = y + 118 + (i // 2) * (ch + gap)
        name = f"集群 {i}" if i < 3 else r"集群 $P-1$"
        s.block(cx, cy, cw, ch, name, r"阵列 + $N_b$ bank",
                fill=t.array, size=11.5, sub_size=9.5)
    s.label(lx + lw / 2, y + 250, r"$P$ 个集群（--clusters），各算一个子 GEMM", 10.5,
            t.muted, anchor="middle")

    # ---- 右列：三种切分轴 ----
    s.label(rx, y + 2, r"三种切分轴（--split $n$ / $m$ / $k$）", 11.5, t.ink, anchor="start",
            weight="bold")
    cards = (
        (r"按 $N$ 切：权重分片，激活复制", r"$B[K, N/P]$ 每个集群一片；$A$ 复制 $\times P$",
         r"$M \ll N$ 时几乎免费，decode 的默认选择"),
        (r"按 $M$ 切：权重整份复制", r"$B[K, N]$ 每个集群都要一份",
         "聚合读流量随 $P$ 线性涨，带宽先被打满"),
        (r"按 $K$ 切：不复制，付归约", r"$A$、$B$ 都按 $K$ 切片；每集群写 $M\times N$ 的 partial",
         r"流量最低，但要多付 $P$ 份 partial 的写回与读回"),
    )
    for i, (title, sub, note) in enumerate(cards):
        cy = y + 24 + i * 100
        s.block(rx, cy, rw, 64, title, sub, fill=t.mem, size=11.5, sub_size=9.5)
        s.label(rx + 2, cy + 70, note, 9.5, t.muted, anchor="start")

    # ---- 页尾：独立性 ----
    ny = y + 320
    s.frame(lx, ny, RIGHT[1] - lx, 56, "", dash="5 4")
    s.label(lx + 12, ny + 9,
            r"$N_{ch}$ 与 $P$ 独立：16 通道 DRAM 可配 1 / 2 / 4 个集群", 10.5,
            t.ink, anchor="start")
    s.label(lx + 12, ny + 28,
            r"通道数改 Roofline 的斜率，集群数改计算上限，代码里没有 $P = N_{ch}$ 这类约束", 10,
            t.muted, anchor="start")
    return s


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "cluster-split-layout.svg"
    theme = "dark" if "--dark" in sys.argv else "light"
    kit = MathKit()
    draw(theme, kit)
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)
