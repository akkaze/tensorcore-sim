"""Replace every formula with inline SVG while the site is built.

MathJax used to run in the browser: 2.1 MB of JavaScript (0.68 MB gzipped) on
every page, a fresh typeset of each formula after load, and the raw `\\(x\\)`
source visible until it finished. On a phone that is the dominant cost of a
page whose actual content is a few kilobytes of text.

`hooks/math_svg.js` runs the same MathJax under Node instead and returns the
finished `<svg>`; this hook only shuttles HTML to it. The renderer is started
once and kept alive for the whole build (startup costs ~0.5 s, MathJax parses
~100 formulas in ~0.1 s), and it speaks newline-delimited JSON: one page per
line, one reply per line.

The renderer needs `mathjax-full`, installed from `package.json`:

    npm install

Without it the hook fails the build instead of shipping pages whose formulas
are unrendered `\\(…\\)` text, because nothing on the client can fix them now.
"""

from __future__ import annotations

import atexit
import json
import shutil
import subprocess
from pathlib import Path

_SCRIPT = Path(__file__).with_name("math_svg.js")
_npm_hint = "run `npm install` in the repository root (needs node)"

_node: subprocess.Popen[str] | None = None


def _start() -> subprocess.Popen[str]:
    if shutil.which("node") is None:
        raise RuntimeError(f"math_svg: node is not installed — {_npm_hint}")
    if not (_SCRIPT.parent.parent / "node_modules" / "mathjax-full").is_dir():
        raise RuntimeError(f"math_svg: mathjax-full is missing — {_npm_hint}")
    proc = subprocess.Popen(
        ["node", str(_SCRIPT)],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        cwd=str(_SCRIPT.parent.parent),
    )
    atexit.register(_stop)
    return proc


def _stop() -> None:
    global _node
    if _node is not None and _node.poll() is None:
        _node.stdin.close()
        _node.wait(timeout=10)
    _node = None


def _render(html: str) -> str:
    global _node
    if _node is None or _node.poll() is not None:
        _node = _start()
    assert _node.stdin and _node.stdout
    _node.stdin.write(json.dumps({"html": html}, ensure_ascii=False) + "\n")
    _node.stdin.flush()
    reply = _node.stdout.readline()
    if not reply:
        raise RuntimeError("math_svg: renderer exited without a reply")
    result = json.loads(reply)
    if "error" in result:
        raise RuntimeError(f"math_svg: {result['error']}")
    return result["html"]


def on_page_content(html: str, page: object = None, config: object = None, files: object = None) -> str:
    if "arithmatex" not in html:
        return html
    return _render(html)


def on_shutdown() -> None:
    _stop()
