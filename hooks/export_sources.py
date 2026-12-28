"""Publish the source of every inline diagram as a downloadable asset.

The Typst sources (`docs/figures/*.typ`) and the drawsvg scripts
(`docs/figures/*.py`) already sit in `docs/`, so MkDocs copies them into the
site and they can be linked directly. Diagrams written inline in the Markdown
have no such file: their source only exists inside the page. This hook writes
those back out, one text file per page, so a reader can copy exactly what
produced the figure.

    site/figures/inline-<page>.txt

Blocks are separated by a header that repeats the fence language and the order,
because a page can hold ten diagrams and they are not independent `.d2` files
(node names repeat between them, so one merged `.d2` would not compile).
"""

from __future__ import annotations

import re
from pathlib import Path

# A fenced block whose info string is a diagram language.
_BLOCK = re.compile(r"^```(d2|mermaid)[ \t]*\n(.*?)^```[ \t]*$", re.S | re.M)


def _pages_with_diagrams(docs_dir: Path):
    for md in sorted(docs_dir.glob("*.md")):
        found = _BLOCK.findall(md.read_text(encoding="utf-8"))
        if found:
            yield md, found


def on_post_build(config, **kwargs) -> None:
    docs_dir = Path(config["docs_dir"])
    out_dir = Path(config["site_dir"]) / "figures"
    out_dir.mkdir(parents=True, exist_ok=True)

    written = 0
    for md, blocks in _pages_with_diagrams(docs_dir):
        parts = [
            f"# 内嵌图示源码：{md.name}\n"
            f"# 正文里的图由下面的块直接渲染，本文件是同一份源码的导出版本。\n"
        ]
        for i, (lang, body) in enumerate(blocks, 1):
            parts.append(
                f"\n# ===== 第 {i} 张（{lang}）=====\n\n{body.rstrip()}\n"
            )
        (out_dir / f"inline-{md.stem}.txt").write_text("".join(parts), encoding="utf-8")
        written += 1
    print(f"[export_sources] {written} 个页面的内嵌图示源码已写入 {out_dir}")
