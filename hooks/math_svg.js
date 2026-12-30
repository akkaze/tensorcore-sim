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
 * Glyph outlines go into one page-level `<svg id="MJX-SVG-global-cache">` and
 * every formula references them with `<use>`; a page of ~120 formulas then
 * costs a few kilobytes gzipped instead of embedding the paths each time.
 *
 * Assistive MathML stays: the `<svg>` is `aria-hidden` and a hidden `<math>`
 * copy carries the structure for screen readers, exactly as MathJax does when
 * it runs in the browser.
 *
 * Protocol: newline-delimited JSON on stdin/stdout, one page per line, so the
 * (large) MathJax startup cost is paid once for the whole build.
 */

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

// `<span class="arithmatex">\(…\)</span>` for inline math and
// `<div class="arithmatex">\[…\]</div>` for display math (pymdownx.arithmatex
// with `generic: true`). TeX may span lines, but never contains `</span>`.
const FORMULA =
  /<(span|div) class="arithmatex">(\\\((?:[\s\S]*?)\\\)|\\\[([\s\S]*?)\\\])<\/\1>/g;

const ENTITIES = { "&lt;": "<", "&gt;": ">", "&amp;": "&", "&quot;": '"' };

function unescape(text) {
  return text.replace(/&(?:lt|gt|amp|quot);/g, (m) => ENTITIES[m]);
}

function renderPage(html) {
  svg.fontCache.clearCache();
  let count = 0;
  const body = html.replace(FORMULA, (_all, _tag, formula, display) => {
    const block = display !== undefined;
    const source = unescape(block ? display : formula.slice(2, -2));
    count++;
    return adaptor.outerHTML(doc.convert(source, { display: block }));
  });
  if (!count) {
    return { html, count };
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

const lines = readline.createInterface({ input: process.stdin });
lines.on("line", (line) => {
  if (!line.trim()) return;
  let reply;
  try {
    reply = renderPage(JSON.parse(line).html);
  } catch (error) {
    reply = { error: String((error && error.stack) || error) };
  }
  process.stdout.write(JSON.stringify(reply) + "\n");
});
