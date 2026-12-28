#!/usr/bin/env python3.10
"""dataflows 的阵列图：一个格子一个 PE，格内是该单元驻留的数据。

原先这些图是 ```d2 的 grid-rows 网格：每个格子是一个节点，尺寸由标签长度决定，
格子之间没有区分（驻留、补零、bubble 全长得一样），也没有任何流箭头。改成
drawsvg 之后每格可以单独配色 / 虚线 / 两行字，流方向与分组标题也能画出来。

  PYTHONPATH=~/.trae-cn/skills/drawsvg-figures/scripts python3.10 \
    docs/figures/dataflows-arrays.py docs/assets
"""
from __future__ import annotations

import re
import sys

import drawsvg as dw

from drawsvg_grid import text_w
from drawsvg_layout import Sheet, grid_size

PAD = 22

# 对角波前的 7 档色阶（t = r + c），深浅两套
SKEW = {
    "light": ["#EFF6FF", "#DBEAFE", "#BFDBFE", "#93C5FD", "#60A5FA", "#3B82F6", "#2563EB"],
    "dark": ["#17212b", "#1b2a38", "#1f3345", "#244057", "#2a4e6b", "#316080", "#3a7396"],
}


def wrap_cn(text: str, size: float, max_w: float) -> list[str]:
    """按中文标点断行：脚注、说明这类整句放不下时用，不靠手写换行。"""
    if text_w(text, size) <= max_w:
        return [text]
    parts = [p for p in re.split(r"(?<=[，。；：、])", text) if p]
    lines, cur = [], ""
    for p in parts:
        if not cur or text_w(cur + p, size) <= max_w:
            cur += p
        else:
            lines.append(cur)
            cur = p
    if cur:
        lines.append(cur)
    return lines


def render(spec: dict, theme: str) -> Sheet:
    cells = spec["cells"]
    gap = spec.get("gap", 8)
    text_size = spec.get("text_size", 15)
    _, cw, ch = grid_size(cells, gap=gap, cell_h=spec.get("cell_h"),
                          text_size=text_size)
    rows, cols = len(cells), len(cells[0])
    grid_w = cols * cw + (cols - 1) * gap
    lab_w = max([text_w(s, 12) for s in spec.get("rows", [])] or [0]) + 14

    w = max(340, PAD * 2 + lab_w + grid_w)
    s = Sheet(w, 1200, theme=theme, title=spec["title"], subtitle=spec["subtitle"])
    t = s.t
    x0 = PAD + lab_w

    y = s.y0
    if spec.get("row_flow"):
        s.label(x0 + grid_w / 2, y, spec["row_flow"], 11, t.bus)
        ax0, ax1 = (x0, x0 + grid_w) if spec.get("row_dir", "right") == "right" \
            else (x0 + grid_w, x0)
        s.bus([(ax0, y + 22), (ax1, y + 22)], label="", width=2.2)
        y += 34
    y += 52 if spec.get("col_spans") else 26

    g = s.grid(cells, x0, y, gap=gap, row_labels=spec.get("rows"),
               col_labels=spec.get("cols"), col_spans=spec.get("col_spans"),
               text_size=text_size)

    # fold 边界：只画在格子范围内，避免压到行标签
    for k in spec.get("partitions", []):
        ox = k * (cw + gap) - gap / 2
        oy = k * (ch + gap) - gap / 2
        s.d.append(dw.Line(x0 + ox, y - 6, x0 + ox, g.bottom + 6,
                           stroke=t.muted, stroke_width=2))
        s.d.append(dw.Line(x0 - 6, y + oy, x0 + grid_w + 6, y + oy,
                           stroke=t.muted, stroke_width=2))
    for cx in spec.get("v_arrows", []):
        for i in range(rows - 1):
            s.bus([(g.cx(cx), g.cy(i) + ch / 2 + 1), (g.cx(cx), g.cy(i + 1) - ch / 2 - 1)],
                  label="", width=1.6)

    fy = g.bottom + 8
    if spec.get("foot_arrow"):
        lines = wrap_cn(spec["foot_arrow"], 11, w - x0 - 40 - PAD)
        if spec.get("foot_dir", "down") == "down":
            s.bus([(x0 + 5, fy + 2), (x0 + 5, fy + 24)], label="", width=2.2)
            for k, ln in enumerate(lines):
                s.label(x0 + 17, fy + 8 + k * 15, ln, 11, t.muted, anchor="start")
        else:
            s.bus([(x0, fy + 10), (x0 + 26, fy + 10)], label="", width=2.2)
            for k, ln in enumerate(lines):
                s.label(x0 + 38, fy + 3 + k * 15, ln, 11, t.muted, anchor="start")
        fy += 34 + (len(lines) - 1) * 15
    for note in spec.get("notes", []):
        for ln in wrap_cn(note, 11, w - x0 - PAD):
            s.label(x0, fy + 8, ln, 11, t.muted, anchor="start")
            fy += 16
        fy += 3
    s.fit(fy + 4)
    return s


def fill_pair(theme: str) -> tuple[str, str]:
    """两档强调色；深色版要拉开明度与色相，否则三组格子在深底上分不开。"""
    return ("#dbeafe", "#ede9fe") if theme == "light" else ("#1e3a5f", "#3a2447")


def fold_cells(theme: str) -> list[list[dict]]:
    """4×4：3×3 输出块 + 补零；同一 fold 同色，补零格虚线。"""
    pair = fill_pair(theme)
    cells = []
    for i in range(4):
        row = []
        for j in range(4):
            tag = f"f{i // 2}{j // 2}"
            fill = pair[(i // 2 + j // 2) % 2]
            if i < 3 and j < 3:
                row.append(dict(text=f"C[{i},{j}]", sub=tag, fill=fill))
            else:
                row.append(dict(text="补零", sub=tag, dash=True))
        cells.append(row)
    return cells


def fold_spec(theme: str) -> dict:
    return dict(
        cells=fold_cells(theme), rows=[f"m={i}" for i in range(4)],
        cols=[f"n={j}" for j in range(4)], partitions=[2],
        title="os 的 fold：3×3 输出块切成 4 块",
        subtitle="按 2×2 阵列切分，行、列各补到 4；同色格属于同一 fold",
        notes=["补零格只占拍数、不产生 MAC，16/9 的浪费就来自这里",
               "4 个 fold 各自走完 K 拍，拼起来才是完整的 4×4 输出"],
    )


def skew_spec(theme: str) -> dict:
    def fg(tv: int) -> str:
        return "#ffffff" if tv >= 4 else "#1f2937"

    cells = [[dict(text=str(i + j), fill=SKEW[theme][i + j], fg=fg(i + j))
              for j in range(4)] for i in range(4)]
    return dict(
        cells=cells, text_size=15.5,
        rows=[f"r={i}" for i in range(4)], cols=[f"c={j}" for j in range(4)],
        row_flow="行端口、列端口各延迟一拍注入",
        foot_arrow="同一条反对角线同色：r + c 相同就同拍工作",
        title="skew：4×4 阵列的首拍号 t = r + c",
        subtitle="左上角先启动，右下角晚 H + W - 2 = 6 拍",
        notes=["格内是首拍号，不是工作量：同一格后面还会继续收数据"],
    )


def demand_spec(theme: str) -> dict:
    a, b, c = ("#dbeafe", "#ede9fe", "#f1f5f9") if theme == "light" \
        else ("#1e3a5f", "#3a2447", "#26303c")
    raw = [
        ["A[0,0]", None, "B[0,0]", None, None, None],
        ["A[1,0]", "A[0,1]", "B[1,0]", "B[0,1]", None, None],
        ["A[2,0]", "A[1,1]", "B[2,0]", "B[1,1]", "C[0,0]", None],
        [None, "A[2,1]", None, "B[2,1]", "C[1,0]", "C[0,1]"],
        [None, None, None, None, None, "C[1,1]"],
    ]
    cells = []
    for row in raw:
        out = []
        for j, v in enumerate(row):
            fill = (a, b, c)[j // 2]
            out.append(v if v else dict(text="-1", fill="none", dash=True))
        cells.append(out)
    return dict(
        cells=cells, text_size=13.5,
        rows=[f"t={i}" for i in range(5)],
        cols=["A0", "A1", "B0", "B1", "C0", "C1"],
        col_spans=[(0, 1, "ifmap 端口（沿 m）"), (2, 3, "filter 端口（沿 n）"),
                   (4, 5, "ofmap 端口")],
        title="os 的 demand 矩阵：一行是一拍",
        subtitle="H = W = 2、K = 3：行数正好是 K + H + W - 2 = 5",
        notes=["-1 是 bubble：该拍该端口不要数据，也就不发访存",
               "每个操作数从 t = 行号 + 列号 开始，斜着往下走"],
    )


DF = {
    "ws": dict(
        text="w[{i},{j}]", sub="", axis=("k", "n"),
        row_flow="激活沿行向右流，M 逐拍流过",
        foot=("down", "部分和沿列向下累积，fold 结束写出 W 列"),
        title="WS：格子 (k, n) 驻留一份权重",
        subtitle="整块权重驻留、激活逐拍流过，权重只按 fold 读一次",
    ),
    "os": dict(
        text="acc[{i},{j}]", sub="", axis=("m", "n"),
        row_flow="A 的一列、B 的一行每拍流入",
        foot=("down", "acc 在格内原地累加，K 累完才写出"),
        title="OS：格子 (m, n) 驻留一个累加器",
        subtitle="部分和不出阵列，K 逐拍流过",
    ),
    "is": dict(
        text="a[{i},{j}]", sub="", axis=("k", "m"),
        row_flow="权重自右向左流过阵列",
        foot=("right", "部分和沿行向右传出"),
        title="IS：格子 (k, m) 驻留一份激活",
        subtitle="激活在 n 循环里复用，权重逐拍流过",
    ),
    "asos": dict(
        text="a[{i},{j}]", sub="acc", axis=("k", "m"),
        row_flow="权重自右向左流过阵列",
        foot=("right", "acc 跨 k0 存活，K 累完写一次"),
        title="AS-OS：激活与部分和同时驻留",
        subtitle="骨架同 IS，每格多一个原地累加的 acc",
    ),
    "wsos": dict(
        text="w[{i},{j}]", sub="acc", axis=("k", "n"),
        row_flow="激活沿行广播，M 逐拍流过",
        foot=("down", "w 与 acc 都驻留，m 循环内不动"),
        title="WS-OS：权重与累加器都驻留",
        subtitle="两个驻留叠加：fold 之间既不重读 w，也不往返 partial sum",
    ),
}


def df_spec(theme: str, key: str) -> dict:
    d = DF[key]
    cells = [[dict(text=d["text"].format(i=i, j=j), sub=d["sub"],
                   fill=fill_pair(theme)[0] if key in ("ws", "wsos") else None)
              for j in range(3)] for i in range(3)]
    return dict(
        cells=cells,
        rows=[f"{d['axis'][0]}={i}" for i in range(3)],
        cols=[f"{d['axis'][1]}={j}" for j in range(3)],
        row_flow=d["row_flow"],
        row_dir="left" if "自右向左" in d["row_flow"] else "right",
        foot_arrow=d["foot"][1], foot_dir=d["foot"][0],
        title=d["title"], subtitle=d["subtitle"],
    )


def lanes_spec(theme: str) -> dict:
    cells = [[dict(text="lane 0", sub="acc[0]"), dict(text="lane 1", sub="acc[1]"),
              dict(text="…", sub="…"), dict(text="lane B_M-1", sub="acc[B_M-1]")]]
    return dict(
        cells=cells, gap=10,
        cols=["j=0", "j=1", "…", "j=B_M-1"],
        row_flow="x[kk] 是标量，同一份广播给全部 lane",
        foot_arrow="lane 之间不交换数据，B_M 条通道完全并行",
        foot_dir="right",
        title="广播：1 份标量喂 B_M 条 MAC 通道",
        subtitle="每条 lane 每拍一次乘加，acc[j] 只在本 lane 内累加",
        notes=["… 只是占位：展开后每一条 lane 都单独占一列"],
    )


def fan_spec(theme: str) -> dict:
    fills = ("#f1f5f9", "#dbeafe", "#ede9fe") if theme == "light" \
        else ("#26303c", "#1e3a5f", "#3a2447")
    rows = [["p0", "p1", "…", "p{B_M-1}"],
            ["lane 0", "lane 1", "…", "lane B_M-1"],
            ["acc[0]", "acc[1]", "…", "acc[B_M-1]"]]
    cells = [[dict(text=v, fill=fills[i]) for v in row] for i, row in enumerate(rows)]
    return dict(
        cells=cells, gap=22,
        rows=["总线端口", "MAC lane", "累加器"],
        cols=["列 0", "列 1", "…", "列 B_M-1"],
        v_arrows=[0, 1, 2, 3],
        row_flow="总线只有 1 份 x[kk]，扇出到 B_M 个端口",
        title="广播的端口展开：三行按列对齐",
        subtitle="第 j 列就是「端口 → lane → 累加器」这一条通道",
        notes=["累加器那一行是跨 kk 的循环依赖，上面两行每拍换新值",
               "写带宽不随 B_M 增长：总线上始终只有一份数据"],
    )


SPECS = {
    "fold": fold_spec,
    "skew": skew_spec,
    "demand": demand_spec,
    "ws": lambda th: df_spec(th, "ws"),
    "os": lambda th: df_spec(th, "os"),
    "is": lambda th: df_spec(th, "is"),
    "asos": lambda th: df_spec(th, "asos"),
    "wsos": lambda th: df_spec(th, "wsos"),
    "lanes": lanes_spec,
    "fan": fan_spec,
}


if __name__ == "__main__":
    outdir = sys.argv[1] if len(sys.argv) > 1 else "docs/assets"
    for name, build in SPECS.items():
        for theme, suffix in (("light", ""), ("dark", "-dark")):
            path = f"{outdir}/df-{name}{suffix}.svg"
            render(build(theme), theme).save(path)
            print("ok", path)
