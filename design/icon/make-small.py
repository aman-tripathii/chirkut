#!/usr/bin/env python3
"""Draws app-icon-small.svg, used for the app icon at 32 px and below, where the fur would blur. The character: a dark, scruffy head, two uneven
eyes looking up and to the side, and a scribbled coil of hair."""
import math, random

def fur(cx, cy, rx, ry, tufts=44, depth=17, seed=9):
    """A round head whose edge is short tufts of hair, all leaning the same way."""
    r = random.Random(seed); out = []
    def p(a, k): # slightly squarer than an ellipse
        c, s = math.cos(a), math.sin(a); e = 2 / 2.3
        return cx + math.copysign(abs(c) ** e, c) * (rx + k), cy + math.copysign(abs(s) ** e, s) * (ry + k)
    for i in range(tufts):
        a, n = 2 * math.pi * i / tufts, 2 * math.pi * (i + 1) / tufts
        tip = p(n + 0.015, depth * r.uniform(0.35, 1.25)); mid = p((a + n) / 2, depth * 0.25); base = p(n, 0)
        if i == 0: out.append("M%.1f %.1f" % p(a, 0))
        out.append("Q%.1f %.1f %.1f %.1f Q%.1f %.1f %.1f %.1f" % (*mid, *tip, *p(n - 0.02, depth * 0.2), *base))
    return " ".join(out) + "Z"

def coil(x, y):
    """The scribble: a kinked stem, then two big loose loops, drawn in one go."""
    p = [("M", -6, 44), ("L", 62, -22), ("C", -20, -30, -66, -84, -18, -124), ("C", 40, -172, 208, -176, 218, -110),
         ("C", 226, -52, 96, -34, 14, -58), ("C", -92, -90, -128, -148, -66, -192), ("C", -6, -232, 130, -240, 142, -198),
         ("C", 150, -166, 84, -146, 26, -150)]
    return " ".join(c + " ".join("%d" % (v + (y if i % 2 else x)) for i, v in enumerate(q)) for c, *q in p)

def eye(cx, cy, r, px, py, pr, white, dark):
    return (f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="{white}"/><circle cx="{cx+px}" cy="{cy+py}" r="{pr}" fill="{dark}"/>'
            f'<circle cx="{cx+px+pr*.34:.0f}" cy="{cy+py-pr*.36:.0f}" r="{pr*.26:.0f}" fill="{white}"/>')

def icon(name, defs, bg, body):
    open(name + ".svg", "w").write(f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs><clipPath id="s"><rect x="100" y="100" width="824" height="824" rx="186"/></clipPath>{defs}</defs>
<g clip-path="url(#s)"><rect x="100" y="100" width="824" height="824" fill="{bg}"/>{body}</g></svg>''')

def grad(i, a, b, d="0 0 0 1"):
    x1, y1, x2, y2 = d.split()
    return f'<linearGradient id="{i}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}"><stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient>'

INK, PAPER = "#15110E", "#FFF8EC"
eyes = lambda dark: eye(392, 676, 136, 48, -36, 58, PAPER, dark) + eye(660, 656, 120, 44, -34, 52, PAPER, dark)
head = fur(512, 704, 356, 246)
tufts = ('<path d="M282 512 C250 470 204 462 190 424 C186 404 204 394 220 404 M700 474 C730 452 762 448 800 456"'
         ' fill="none" stroke="%s" stroke-width="16" stroke-linecap="round"/>')
line = '<path d="%s" fill="none" stroke="%s" stroke-width="%d" stroke-linecap="round" stroke-linejoin="round"/>'

icon("app-icon-small", grad("g", "#FFF1D9", "#F3D9B1"), "url(#g)",
     line % (coil(486, 444), INK, 18) + tufts % INK + f'<path d="{head}" fill="{INK}"/>' + eyes(INK))
