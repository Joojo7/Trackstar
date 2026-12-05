#!/usr/bin/env python3
"""Draw the feature illustrations using Trackstar's three-lane visual language.

Uses only the Python standard library. Run from any directory to regenerate
docs/assets/features/*.svg. All marks share a canvas, stroke and palette.
"""
from html import escape
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "docs/assets/features"
COLORS = ("#FF743E", "#FFAACE", "#C9A4FA")


def path(d, color):
    return f'<path d="{d}" stroke="{color}"/>'


def rect(x, y, w, h, radius, color):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{radius}" stroke="{color}"/>'


def circle(x, y, r, color):
    return f'<circle cx="{x}" cy="{y}" r="{r}" stroke="{color}"/>'


def contours(d):
    return "".join(f'<g transform="translate(48 48) scale({scale}) translate(-48 -48)">{path(d, color)}</g>'
                   for scale, color in zip((1, .73, .46), COLORS))


marks = {}
marks['fresh-vm'] = ('A fresh VM', '<g transform="rotate(-20 48 48)">' + ''.join(
    rect(12+i*10, 15+i*10, 72-i*20, 66-i*20, 18-i*4, c) for i,c in enumerate(COLORS)) + '</g>')
marks['host'] = ('Your Mac stays yours', contours('M18 43 Q14 40 18 35 L41 15 Q48 9 55 15 L78 35 Q82 40 78 43 L78 72 Q78 82 68 82 H28 Q18 82 18 72 Z'))
marks['rootless'] = ('No privileges', contours('M48 12 L78 24 V45 Q78 68 48 84 Q18 68 18 45 V24 Z'))
marks['network'] = ('Network guard', ''.join(path(f'M{12+i*11} 74 V43 A{36-i*11} {31-i*9} 0 0 1 {84-i*11} 43 V74',c) for i,c in enumerate(COLORS)) + path('M12 82 H84',COLORS[0]))
marks['registration'] = ('One-job registration', contours('M25 16 H71 Q80 16 80 25 V36 Q66 48 80 60 V71 Q80 80 71 80 H25 Q16 80 16 71 V60 Q30 48 16 36 V25 Q16 16 25 16 Z'))
marks['keychain'] = ('The token stays home', '<g transform="rotate(-25 48 48)">' + contours('M44 27 A23 23 0 1 0 44 57 H63 V67 H75 V57 H84 V41 H44 Z') + '</g>')
marks['timeout'] = ('A time limit', ''.join(circle(48,48,r,c) for r,c in zip((35,25,15),COLORS)) + path('M48 38 V48 L54 53',COLORS[2]))
marks['public-repos'] = ('Public repos need a yes', path('M27 42 V31 A21 21 0 0 1 69 31 V42',COLORS[0]) + rect(14,42,68,40,18,COLORS[0]) + rect(24,51,48,22,11,COLORS[1]) + rect(35,59,26,6,3,COLORS[2]))
marks['setup'] = ('Setup in one command', rect(12,18,72,60,17,COLORS[0]) + rect(22,28,52,40,12,COLORS[1]) + path('M34 39 L43 48 L34 57 M52 57 H61',COLORS[2]))
marks['organization'] = ('One repo or a whole org', path('M48 31 V48 M20 64 V57 Q20 48 29 48 H67 Q76 48 76 57 V64',COLORS[1]) + circle(48,20,11,COLORS[0]) + circle(20,75,11,COLORS[2]) + circle(76,75,11,COLORS[2]) + circle(48,75,11,COLORS[1]) + path('M48 48 V64',COLORS[1]))
marks['status'] = ('Plain-language status', contours('M30 17 H66 Q82 17 82 33 V52 Q82 68 66 68 H48 L29 82 V68 Q14 68 14 52 V33 Q14 17 30 17 Z'))
marks['jobs'] = ('See your jobs', ''.join(rect(12+i*10,17+i*22,72-i*10,14,7,c) + path(f'M{22+i*10} {24+i*22} H{30+i*10}',c) for i,c in enumerate(COLORS)))
marks['doctor'] = ('Prove it works', contours('M48 80 C34 69 12 52 12 32 C12 12 37 8 48 28 C59 8 84 12 84 32 C84 52 62 69 48 80 Z'))
marks['config'] = ('Change settings safely', ''.join(path(f'M14 {24+i*24} H82',c) + rect(x,15+i*24,12,18,6,c) for i,(x,c) in enumerate(zip((26,58,36),COLORS))))
marks['containers'] = ('Bring your containers', ''.join(rect(14+i*6,14+i*23,68-i*12,17,8,c) for i,c in enumerate(COLORS)))
marks['service'] = ('Stays up on its own', ''.join(path(f'M{77-i*9} {35+i*3} A{32-i*9} {32-i*9} 0 1 0 {78-i*9} {60-i*3} M{77-i*9} {23+i*3} V{35+i*3} H{65-i*9}',c) for i,c in enumerate(COLORS)))
marks['load-guard'] = ('Load guard', ''.join(path(f'M{12+i*11} 66 A{36-i*11} {36-i*11} 0 0 1 {84-i*11} 66',c) for i,c in enumerate(COLORS)) + path('M48 67 L63 47',COLORS[2]) + path('M25 79 H71',COLORS[0]))
marks['auto-size'] = ('Auto size', rect(12,12,72,72,18,COLORS[0])+rect(23,34,50,50,14,COLORS[1])+rect(34,56,28,28,10,COLORS[2]))
marks['warm-spare'] = ('Warm spare', contours('M51 10 C54 29 73 35 78 51 C86 74 68 85 48 85 C26 85 12 71 18 51 C22 39 35 29 35 20 C44 27 43 35 45 40 C53 29 48 22 51 10 Z'))
marks['alerts'] = ('Alerts', ''.join(path(f'M{15+i*11} 71 Q{23+i*8} 61 {23+i*8} 42 A{25-i*8} {25-i*8} 0 0 1 {73-i*8} 42 Q{73-i*8} 61 {81-i*11} 71 Z',c) for i,c in enumerate(COLORS)) + path('M39 82 Q48 91 57 82',COLORS[1]))
marks['auto-repos'] = ('Auto repos', ''.join(path(f'M{12+i*10} {72-i*7} V{24+i*10} Q{12+i*10} {18+i*10} {18+i*10} {18+i*10} H{34+i*5} L{42+i*4} {28+i*10} H{78-i*10} Q{84-i*10} {28+i*10} {84-i*10} {34+i*10} V{72-i*7} Q{84-i*10} {78-i*7} {78-i*10} {78-i*7} H{18+i*10} Q{12+i*10} {78-i*7} {12+i*10} {72-i*7} Z',c) for i,c in enumerate(COLORS)))
marks['mirror'] = ('Registry mirror', ''.join(path(f'M{39-i*9} {18+i*9} H{30-i*4} Q{12+i*9} {18+i*9} {12+i*9} 48 Q{12+i*9} {78-i*9} {30-i*4} {78-i*9} H{39-i*9} M{57+i*9} {18+i*9} H{66+i*4} Q{84-i*9} {18+i*9} {84-i*9} 48 Q{84-i*9} {78-i*9} {66+i*4} {78-i*9} H{57+i*9}',c) for i,c in enumerate(COLORS)))
marks['rosetta'] = ('Rosetta translation', '<g transform="rotate(-30 48 48)">' + rect(8,20,56,39,19.5,COLORS[0]) + rect(20,29,56,39,19.5,COLORS[1]) + rect(32,38,56,39,19.5,COLORS[2]) + '</g>')

OUT.mkdir(parents=True, exist_ok=True)
for name,(title,drawing) in marks.items():
    (OUT/f'{name}.svg').write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96" fill="none" role="img" aria-labelledby="title">\n'
        f'<title id="title">{escape(title)}</title>\n'
        f'<g stroke-width="5" stroke-linecap="round" stroke-linejoin="round">{drawing}</g>\n</svg>\n')
print(f'Generated {len(marks)} Trackstar feature marks.')
