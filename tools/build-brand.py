#!/usr/bin/env python3
"""Rebuild the README banner from the bundled fonts.

Optional authoring dependency: pip install fonttools brotli
The site itself has no build or runtime dependencies.
"""

from pathlib import Path
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "docs" / "assets"


def lettering(text, filename, size, x, y, color, tracking=0):
    font = TTFont(ASSETS / "fonts" / filename)
    glyphs = font.getGlyphSet()
    cmap = font.getBestCmap()
    scale = size / font["head"].unitsPerEm
    paths = []
    for character in text:
        glyph = glyphs[cmap[ord(character)]]
        pen = SVGPathPen(glyphs)
        glyph.draw(pen)
        if pen.getCommands():
            paths.append(
                f'<path transform="translate({x:.3f} {y}) scale({scale:.6f} {-scale:.6f})" '
                f'd="{pen.getCommands()}"/>'
            )
        x += glyph.width * scale + tracking
    return f'<g fill="{color}">' + "".join(paths) + "</g>"


def mark(x, y, scale):
    return f'''<g transform="translate({x} {y}) scale({scale})">
      <g transform="rotate(-30 50 50)" fill="none" stroke-width="6.5">
        <rect x="3.25" y="18.25" width="93.5" height="63.5" rx="31.75" stroke="#FF743E"/>
        <rect x="13.75" y="28.75" width="72.5" height="42.5" rx="21.25" stroke="#FFAACE"/>
        <rect x="24.25" y="39.25" width="51.5" height="21.5" rx="10.75" stroke="#C9A4FA"/>
      </g>
    </g>'''


banner = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1200 340" role="img" aria-labelledby="title desc">
<title id="title">Trackstar — Give your Mac a day job.</title>
<desc id="desc">Trackstar's orange, pink and lilac track-ring logo with a geometric wordmark and italic tagline.</desc>
<defs><clipPath id="bounds"><rect width="1200" height="340" rx="12"/></clipPath></defs>
<g clip-path="url(#bounds)"><rect width="1200" height="340" fill="#FFCADA"/>
'''
banner += mark(44, 82, 0.88)
banner += lettering("trackstar", "syne-800.woff2", 84, 151, 151, "#401B34", -2.5)
banner += lettering("Give your Mac a day job.", "instrument-serif-400-italic.woff2", 48, 48, 237, "#401B34")
banner += mark(956, -5, 3.55)
banner += "</g></svg>\n"
(ASSETS / "readme-banner.svg").write_text(banner)
print("Generated docs/assets/readme-banner.svg with outlined lettering.")
