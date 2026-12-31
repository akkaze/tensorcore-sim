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

Glyph tables
------------
Each formula is a set of `<use>` references into a table of glyph outlines. By
default the table is inlined per page (~18 KB gzipped each). Pages listed in
`SHARED_PAGES` instead point at one site-wide `assets/mathjax-glyphs.svg`, which
the renderer accumulates and writes when the build shuts down.

Cross-document `<use>` is the part browsers disagree on, so those pages also get
a small inline fallback: it probes whether an external `<use>` draws anything,
and if not it fetches the table once and rewrites the references to local ids.
The pilot is `onchip-banks/` only.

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

# Site-wide glyph table, relative to the site root.
GLYPHS = "assets/mathjax-glyphs.svg"

# Pages that reference the shared table instead of inlining it.
SHARED_PAGES = ("onchip-banks/",)

# Probe + fallback for browsers without cross-document `<use>`. The table is
# fetched once, injected into the page, and the references rewritten to local
# ids — the same markup the inlined pages carry from the start.
_FALLBACK = """
<script>
(function () {
  var FILE = "%s";
  var NS = "http://www.w3.org/2000/svg";
  var XLINK = "http://www.w3.org/1999/xlink";
  var uses = [].slice.call(document.querySelectorAll("use"));
  function ref(u) {
    return u.getAttributeNS(XLINK, "xlink:href") || u.getAttribute("href") || "";
  }
  var external = uses.filter(function (u) { return ref(u).indexOf(FILE + "#") >= 0; });
  if (!external.length) return;
  var holder = document.createElementNS(NS, "svg");
  holder.setAttribute("style", "position:absolute;left:-9999px;width:0;height:0");
  var probe = document.createElementNS(NS, "use");
  probe.setAttributeNS(XLINK, "xlink:href", ref(external[0]));
  holder.appendChild(probe);
  document.body.appendChild(holder);
  var drawn = false;
  try { drawn = probe.getBBox().width > 0; } catch (e) { drawn = false; }
  holder.parentNode.removeChild(holder);
  if (drawn) return;
  fetch(FILE).then(function (r) { return r.text(); }).then(function (text) {
    var table = new DOMParser().parseFromString(text, "image/svg+xml").querySelector("defs");
    if (!table) return;
    var host = document.createElementNS(NS, "svg");
    host.setAttribute("id", "MJX-SVG-global-cache");
    host.setAttribute("style", "display:none");
    host.appendChild(document.importNode(table, true));
    document.body.insertBefore(host, document.body.firstChild);
    external.forEach(function (u) {
      var href = ref(u), hash = href.indexOf("#");
      if (hash > 0) u.setAttributeNS(XLINK, "xlink:href", href.slice(hash));
    });
  });
})();
</script>
"""

_node: subprocess.Popen[str] | None = None
_site_dir: Path | None = None
_shared_used = False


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


def _call(message: dict) -> dict:
    global _node
    if _node is None or _node.poll() is not None:
        _node = _start()
    assert _node.stdin and _node.stdout
    _node.stdin.write(json.dumps(message, ensure_ascii=False) + "\n")
    _node.stdin.flush()
    reply = _node.stdout.readline()
    if not reply:
        raise RuntimeError("math_svg: renderer exited without a reply")
    result = json.loads(reply)
    if "error" in result:
        raise RuntimeError(f"math_svg: {result['error']}")
    return result


def _stop() -> None:
    global _node
    if _node is not None and _node.poll() is None:
        _node.stdin.close()
        _node.wait(timeout=10)
    _node = None


def _depth(url: str) -> int:
    """How many directories down the page sits, i.e. how many `../` it needs."""
    return (url.strip("/").count("/") + 1) if url.endswith("/") else url.count("/")


def on_page_content(html: str, page: object = None, config: object = None, files: object = None) -> str:
    global _site_dir, _shared_used
    if "arithmatex" not in html:
        return html
    if _site_dir is None and config is not None:
        _site_dir = Path(getattr(config, "site_dir", ""))
    url = str(getattr(getattr(page, "file", None), "url", "") or "")
    shared = url.startswith(SHARED_PAGES)
    href = "../" * _depth(url) + GLYPHS if shared else None
    message = {"html": html}
    if href:
        message["shared"] = href
        _shared_used = True
    out = _call(message)["html"]
    if href:
        # Write the table as soon as the first sharing page exists, so
        # `mkdocs serve` (which keeps rebuilding into a fresh temp directory)
        # never shows a page whose references have nothing to point at.
        _flush()
        out += _FALLBACK % href
    return out


def _flush() -> None:
    if _site_dir is None:
        return
    target = _site_dir / GLYPHS
    target.parent.mkdir(parents=True, exist_ok=True)
    _call({"flush": str(target)})


def on_shutdown() -> None:
    if _shared_used:
        _flush()
    _stop()
