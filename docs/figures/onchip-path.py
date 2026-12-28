#!/usr/bin/env python3.10
"""片上 / 片外的一条数据通路：DRAM 通道 → 事务搬入 → SRAM bank → 阵列 → 回写 → 写出。

替代原先的 d2 版本：那条 d2 图的六个节点标签都带完整参数串，画出来宽 2182 px，
进正文只能缩到 0.35 倍，字全糊了。手写坐标可以把每条标签压到一行、把参数挪进
副标题与页尾，宽度固定 720 px。

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/onchip-path.py docs/assets/onchip-path.svg
  ... --dark docs/assets/onchip-path-dark.svg
"""
from __future__ import annotations

import sys

from drawsvg_grid import text_w
from drawsvg_layout import Sheet, banks

W = 720
X0, X1 = 60, 520          # 主链路左右边界
CX = (X0 + X1) / 2
NOTE_X = 545              # 右侧「集群数 P」注记框
NOTE_W = 155


def draw(theme: str) -> Sheet:
    s = Sheet(W, 716, theme=theme,
              title="一条数据通路上的六级并行单元",
              subtitle="片外 N_ch 个控制器并行搬入，片上 N_b 个 bank 各取一个字喂阵列；"
                       "算完按多 bank 写回、再并行写出到各通道")
    t = s.t
    y = s.y0

    def arrow(y_from: float, gap: float, text: str = "", size: float = 11):
        """竖直箭头；标签放在杆的右侧，避免压线（halo 与基线对不齐时更好读）。"""
        s.bus([(CX, y_from), (CX, y_from + gap)], label="", width=2.4)
        if text:
            s.label(CX + 9, y_from + gap / 2 - size * 0.62, text, size, t.muted, anchor="start")

    # ---- 片外 ----
    s.frame(X0, y, X1 - X0, 88, "片外")
    cw = (X1 - X0 - 24 - 3 * 8) / 4
    for i, name in enumerate(("ch 0", "ch 1", "…", "ch N_ch-1")):
        s.block(X0 + 12 + i * (cw + 8), y + 30, cw, 40, name, fill=t.panel, size=11.5)
    arrow(y + 88, 36, "N_ch 路独立调度")
    y += 124

    # ---- 搬入 ----
    s.block(X0, y, X1 - X0, 50, "并行搬入",
            "事务 B_tx、交错粒度 K = B_tx·2^i（--dram-interleave-bits）", fill=t.mem)
    arrow(y + 50, 36, "按地址落 bank")
    y += 86

    # ---- SRAM ----
    s.block(X0, y, X1 - X0, 86, "片上 SRAM：N_b 个 bank × W_b 字节", "", fill=t.mem, size=12.5)
    banks(s, X0 + 12, y + 28, X1 - X0 - 24, 17, 8)
    s.label(X0 + 12, y + 51, "bank 0", 9.5, t.muted, anchor="start")
    s.label(X1 - 12, y + 51, "bank N_b-1", 9.5, t.muted, anchor="end")
    s.label(X0 + 12, y + 67, "--sram-banks / --sram-bank-width / --sram-ports", 9.5,
            t.muted, anchor="start")
    sram_y = y
    arrow(y + 86, 36, "一拍取 H 行 + W 列")
    y += 122

    # ---- 阵列与回写 ----
    s.block(X0, y, X1 - X0, 46, "脉动阵列 H × W", "", fill=t.array, size=12.5)
    array_y = y
    arrow(y + 46, 32)
    y += 78
    s.block(X0, y, X1 - X0, 46, "多 bank 写回", "", fill=t.mem, size=12)
    arrow(y + 46, 32, "按 line 回写")
    y += 78
    s.block(X0, y, X1 - X0, 46, "并行写出：各回 N_ch 个通道", "", fill=t.panel, size=12)

    # ---- 侧注：集群数 P ----
    ny = sram_y + 4
    nh = array_y + 46 - ny
    s.frame(NOTE_X, ny, NOTE_W, nh, "", dash="5 4")
    s.label(NOTE_X + 10, ny + 8, "集群数 P", 10.5, t.ink, anchor="start", weight="bold")
    for i, line in enumerate(("--clusters 在每个集群", "内部再复制一套", "「SRAM + 阵列」；", "P 不新增带宽层级")):
        s.label(NOTE_X + 10, ny + 28 + i * 15, line, 9.5, t.muted, anchor="start")
    s.bus([(NOTE_X - 2, array_y + 23), (X1 + 2, array_y + 23)], label="", width=1.8,
          dash="5 4")
    s.label(NOTE_X - 4, array_y + 8, "复制", 9.5, t.muted, anchor="end")

    # ---- 页尾两条粒度约束 ----
    s.label(X0, y + 66, "上下两级之间只有粒度对齐的问题：W_b 要整除 B_tx，", 10.5, t.muted, anchor="start")
    s.label(X0, y + 82, "N_ch·B_ch 不超过 N_b·W_b·P_p——通道数、bank 数、集群数三者不必相等。", 10.5,
            t.muted, anchor="start")
    return s


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "onchip-path.svg"
    theme = "dark" if "--dark" in sys.argv else "light"
    draw(theme).save(out)
    print("ok", out)
