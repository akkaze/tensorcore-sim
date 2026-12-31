#!/usr/bin/env node
/*
 * Turn every `arithmatex` formula into an inline SVG at build time.
 *
 * The site used to ship the full MathJax bundle (2.1 MB, 0.68 MB gzipped) and
 * typeset formulas in the browser: on a phone that is a megabyte of JavaScript
 * to parse before the first formula appears, and the raw `\(x\)` source flashes
 * in the meantime. Here the same MathJax runs once per page during
 * `mkdocs build`, so the browser only receives the finished drawing.
 *
 * Glyphs: every formula is a set of `<use>` references into a table of glyph
 * outlines. By default that table is inlined once per page
 * (`<svg id="MJX-SVG-global-cache">`), which costs ~18 KB gzipped per page. A
 * page can instead ask for `shared`, in which case the table is collected into
 * one `assets/mathjax-glyphs.svg` for the whole site and the `<use>` elements
 * point at it (`<use xlink:href="../assets/mathjax-glyphs.svg#MJX-…">`).
 * The pilot is a single page; see `hooks/math_svg.py` for the switch.
 *
 * Assistive MathML stays: the `<svg>` is `aria-hidden` and a hidden `<math>`
 * copy carries the structure for screen readers, exactly as MathJax does when
 * it runs in the browser.
 *
 * Protocol: newline-delimited JSON on stdin/stdout, one page per line, so the
 * (large) MathJax startup cost is paid once for the whole build.
 *   -> {"html": "...", "shared": "../assets/mathjax-glyphs.svg"}  (shared optional)
 *   <- {"html": "...", "count": 12}
 *   -> {"flush": "/abs/site/assets/mathjax-glyphs.svg"}
 *   <- {"written": 123}
 */

const fs = require("fs");
const readline = require("readline");

require("mathjax-full/js/util/entities/all.js");
const { mathjax } = require("mathjax-full/js/mathjax.js");
const { TeX } = require("mathjax-full/js/input/tex.js");
const { SVG } = require("mathjax-full/js/output/svg.js");
const { liteAdaptor } = require("mathjax-full/js/adaptors/liteAdaptor.js");
const { RegisterHTMLHandler } = require("mathjax-full/js/handlers/html.js");
const { AssistiveMmlHandler } = require("mathjax-full/js/a11y/assistive-mml.js");
const { AllPackages } = require("mathjax-full/js/input/tex/AllPackages.js");

const adaptor = liteAdaptor();
AssistiveMmlHandler(RegisterHTMLHandler(adaptor));
const tex = new TeX({ packages: AllPackages });
const svg = new SVG({ fontCache: "global" });
const doc = mathjax.document("", { InputJax: tex, OutputJax: svg });

// Glyph outlines keyed by id, accumulated over the pages that share the file.
const glyphs = new Map();

// `<span class="arithmatex">\(…\)</span>` for inline math and
// `<div class="arithmatex">\[…\]</div>` for display math (pymdownx.arithmatex
// with `generic: true`). TeX may span lines, but never contains `</span>`.
const FORMULA =
  /<(span|div) class="arithmatex">(\\\((?:[\s\S]*?)\\\)|\\\[([\s\S]*?)\\\])<\/\1>/g;

const ENTITIES = { "&lt;": "<", "&gt;": ">", "&amp;": "&", "&quot;": '"' };

const unescape = (text) => text.replace(/&(?:lt|gt|amp|quot);/g, (m) => ENTITIES[m]);

function collectGlyphs() {
  for (const node of adaptor.childNodes(svg.fontCache.getCache())) {
    const id = adaptor.getAttribute(node, "id");
    if (id) glyphs.set(id, adaptor.outerHTML(node));
  }
}

function renderPage(html, shared) {
  svg.fontCache.clearCache();
  let count = 0;
  let body = html.replace(FORMULA, (_all, _tag, formula, display) => {
    const block = display !== undefined;
    const source = unescape(block ? display : formula.slice(2, -2));
    count++;
    return adaptor.outerHTML(doc.convert(source, { display: block }));
  });
  if (!count) {
    return { html, count };
  }
  if (shared) {
    collectGlyphs();
    body = body.replace(/xlink:href="#MJX-/g, `xlink:href="${shared}#MJX-`);
    return { html: body, count };
  }
  const cache = adaptor.outerHTML(
    svg.svg(
      "svg",
      { id: "MJX-SVG-global-cache", style: { display: "none" } },
      [svg.fontCache.getCache()]
    )
  );
  return { html: cache + body, count };
}

function flush(path) {
  const table = [...glyphs.values()].join("");
  // No `display:none` on the root: the file is only ever read for its ids, and
  // leaving the root rendered keeps every browser's `<use>` shadow tree happy.
  fs.writeFileSync(
    path,
    '<svg xmlns="http://www.w3.org/2000/svg" ' +
      'xmlns:xlink="http://www.w3.org/1999/xlink">' +
      `<defs>${table}</defs></svg>\n`
  );
  return { written: glyphs.size, path };
}

const lines = readline.createInterface({ input: process.stdin });
lines.on("line", (line) => {
  if (!line.trim()) return;
  let reply;
  try {
    const message = JSON.parse(line);
    reply = message.flush ? flush(message.flush) : renderPage(message.html, message.shared);
  } catch (error) {
    reply = { error: String((error && error.stack) || error) };
  }
  process.stdout.write(JSON.stringify(reply) + "\n");
});
