"""Load figures only when they scroll into view.

Every diagram is written twice (light + dark) and the palette picks one with
CSS. Without `loading="lazy"` a phone fetches and decodes both variants of every
figure on the page before the reader has scrolled past the first screen; the
hidden variant has no layout box and is therefore skipped entirely by a lazy
load. `decoding="async"` keeps the decode off the main thread as well.

The attributes go in a post-render hook so the Markdown stays a plain `<img>`
pair per figure and every page gets the same treatment.
"""

import re

# `<img` that does not already declare a loading policy.
_IMG = re.compile(r"<img\b(?![^>]*\bloading=)", re.I)


def on_page_content(html: str, page: object = None, config: object = None, files: object = None) -> str:
    return _IMG.sub('<img loading="lazy" decoding="async"', html)
