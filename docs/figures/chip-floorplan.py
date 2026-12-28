#!/usr/bin/env python3.10
"""一颗芯片的版图：集群（阵列 + bank 条）、片上互连、前端 / 控制器 / PHY、片外通道。

画法用的是 drawsvg-figures 技能的 drawsvg_layout 模块（嵌套矩形 + 总线 + 分区
虚框），坐标手写，深浅两版同一份坐标：

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/chip-floorplan.py docs/assets/chip-floorplan.svg
  ... --dark docs/assets/chip-floorplan-dark.svg

图只表达「哪一层有什么、跨出哪一层要付什么代价」，具体数字在正文里；版图上的
容量用 N_b / N_ch 这类符号，避免和某个 preset 绑死。
"""
from __future__ import annotations

import sys

from drawsvg_layout import Sheet, banks
from svg_math import MathKit

W = 720
CLU_W, CLU_H = 180, 132
DIE = (22, 700)          # 芯片左右边界


def draw(theme: str, kit: MathKit) -> Sheet:
    s = Sheet(W, 650, theme=theme, math=kit,
              title="一颗芯片的版图：旋钮落在哪一层",
              subtitle="四个集群各带阵列与 bank 条，共享片上互连和 DDR 控制器，跨出焊盘才是 DRAM")
    t = s.t
    y = s.y0

    # ---- 芯片内部 ----
    s.frame(DIE[0], y, DIE[1] - DIE[0], 392, "芯片内部（die）")

    for i in range(4):
        cx = 38 + (i % 2) * 194
        cy = y + 30 + (i // 2) * 150
        s.block(cx, cy, CLU_W, CLU_H, "", fill=t.panel)
        s.label(cx + 9, cy + 7, f"集群 {i}", 11, t.muted, anchor="start")
        s.block(cx + 9, cy + 24, CLU_W - 18, 52, "阵列", r"每拍 $H \cdot W$ 次 MAC",
                fill=t.array, size=12)
        banks(s, cx + 9, cy + 84, CLU_W - 18, 15, 6)
        s.label(cx + 9, cy + 104, r"SRAM bank $\times N_b$", 10, t.muted, anchor="start")

    # 片上互连：横条，把各集群的 bank 条接起来
    s.block(DIE[0] + 16, y + 330, 374, 36, "片上互连：bank ↔ 阵列，每拍一个 64 B 行",
            fill=t.mem, size=11.5)

    # ---- 接口 ----
    s.block(430, y + 30, 244, 58, "External 前端", "未命中判断、请求排队")
    s.block(430, y + 108, 244, 58, r"GenericDDR 控制器 $\times N_{ch}$", "通道绑定 / 交错")
    s.block(430, y + 186, 244, 44, "PHY 与焊盘", "", fill=t.mem)

    # 集群 → 互连（画一条，其余用省略说明）
    s.bus([(232 + 90, y + 180 + CLU_H), (232 + 90, y + 330)], width=2.2)
    s.label(232 + 96, y + 300, "逐拍取数", 10, t.muted, anchor="start")

    # 互连 → 控制器
    s.bus([(412, y + 348), (421, y + 348), (421, y + 137), (428, y + 137)])
    # 前端 → 控制器 → PHY
    s.bus([(552, y + 88), (552, y + 106)], width=2.2)
    s.bus([(552, y + 166), (552, y + 184)], width=2.2)

    # ---- 片外 ----
    s.frame(DIE[0], y + 414, DIE[1] - DIE[0], 106, "片外")
    for i in range(4):
        s.block(40 + i * 166, y + 440, 150, 62, f"DRAM 通道 {i}", "DDR4 / DDR5 / HBM",
                fill=t.panel, size=11.5, sub_size=9.5)
    s.bus([(552, y + 230), (552, y + 380), (612, y + 380), (612, y + 440)],
          label=r"$B_{ch}$ B/拍", size=10.5, label_at=(584, y + 405))

    s.label(22, y + 534, "旋钮：--clusters 定集群数，--sram-banks / --sram-bank-width 定每条 bank 条，", 11,
            t.muted, anchor="start")
    s.label(22, y + 552, r"--dram-channels 定 $N_{ch}$，--datapath 定每个元素占几条线。", 11,
            t.muted, anchor="start")
    return s


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "chip-floorplan.svg"
    theme = "dark" if "--dark" in sys.argv else "light"
    kit = MathKit()
    draw(theme, kit)
    kit.build()
    draw(theme, kit).save(out)
    print("ok", out)
