"""Keep d2 diagrams at the size they were drawn at.

The plugin wraps every diagram in an outer ``<svg>`` that carries only a
``viewBox`` — no ``width``/``height``. A replaced element that has an aspect
ratio but no intrinsic width takes the width of its containing block, so on a
desktop a diagram is stretched far past its drawing size (a 371 px diagram
becomes an ~800 px one and its labels outgrow the body text), while a phone
column shrinks it back to something sane.

d2 draws one user unit per CSS pixel, so the width in the outer ``viewBox`` is
the size the diagram was meant to be read at. This hook turns that into a
``max-width``; the stylesheet keeps ``width: 100%``, so a wide screen shows the
diagram at its natural size and a narrow one still shrinks it to fit.

A diagram can also be drawn taller than a window (the overview is 721x876, more
than one screen). Capping the height alone is not enough: a browser that honours
``max-height`` on an auto-sized replaced element still has to decide what the
width is, and the result differs between engines. So the box is capped by
*width* instead, using the drawing's own ratio: the width that would make it
``75vh`` tall. ``max-width`` always shrinks a replaced element proportionally, so
the drawing is guaranteed to fit one screen and stay centred.
"""

import re

# An opening <svg ...> tag. Only d2's outer element carries role="img"; the
# icons from the theme are 24-unit squares and must keep their own sizing.
_SVG_TAG = re.compile(r"<svg\b[^>]*>", re.S)
_VIEWBOX = re.compile(r'viewBox="[-\d.]+[\s,]+[-\d.]+[\s,]+([\d.]+)[\s,]+([\d.]+)"')

# Tallest a diagram may be drawn, as a fraction of the window height.
MAX_VH = 75


def _cap(match: "re.Match[str]") -> str:
    tag = match.group(0)
    if 'role="img"' not in tag:
        return tag
    # Centre the drawing in its box: the stylesheet caps the box so a tall
    # diagram has to shrink, and d2 anchors the result at the top-left.
    tag = tag.replace('preserveAspectRatio="xMinYMin meet"', 'preserveAspectRatio="xMidYMid meet"')
    if "max-width:" in tag:
        return tag
    box = _VIEWBOX.search(tag)
    if box is None:
        return tag
    width, height = float(box.group(1)), float(box.group(2))
    # The widest the diagram may be: its own drawing width, the column, or the
    # width that would make it MAX_VH tall.
    cap = (
        f"max-width:min({width:.0f}px, 100%, "
        f"calc({MAX_VH}vh * {width / height:.4f}));"
    )
    if 'style="' in tag:
        return tag.replace('style="', 'style="' + cap, 1)
    return tag.replace("<svg", f'<svg style="{cap}"', 1)



def on_page_content(html: str, page: object = None, config: object = None, files: object = None) -> str:
    return _SVG_TAG.sub(_cap, html)
