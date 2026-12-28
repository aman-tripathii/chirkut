#!/usr/bin/env python3
"""Draws Chirkut's Settings icons in the pencil style of its art.

Each icon is plain geometry (lines, boxes, circles) on a 24-point grid. The geometry is resampled and
nudged by a smooth, seeded wobble, closed shapes overshoot where the pencil comes back round, and a
faint second pass follows the first, like the character's drawings. Output: one SVG per icon next to
this script, black on transparent, used by the app as template images (tinted in code).

Run: python3 design/icons/draw.py
"""
import math
import os

OUT = os.path.dirname(os.path.abspath(__file__))
STEP = 0.7


def wobble(t, seed, size=0.22):
    # A hand drifts slowly off the line; it does not ripple.
    return size * (math.sin(t * 0.42 + seed) + 0.35 * math.sin(t * 1.1 + seed * 1.7))


def resample(points, closed=False):
    pts = points + [points[0]] if closed else points
    out = [pts[0]]
    for a, b in zip(pts, pts[1:]):
        length = math.dist(a, b)
        n = max(1, int(length / STEP))
        for i in range(1, n + 1):
            out.append((a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n))
    return out


def sketch(points, seed, size=0.22):
    """Nudges each point across the line by a smooth wobble."""
    out, travelled = [], 0.0
    for i, p in enumerate(points):
        a = points[max(i - 1, 0)]
        b = points[min(i + 1, len(points) - 1)]
        dx, dy = b[0] - a[0], b[1] - a[1]
        norm = math.hypot(dx, dy) or 1
        if i:
            travelled += math.dist(points[i - 1], p)
        w = wobble(travelled, seed, size)
        out.append((p[0] - dy / norm * w, p[1] + dx / norm * w))
    return out


def smooth_path(points):
    """Catmull-Rom through the points, as cubic Beziers."""
    if len(points) < 3:
        return "M%.2f %.2f L%.2f %.2f" % (points[0] + points[-1])
    d = ["M%.2f %.2f" % points[0]]
    for i in range(len(points) - 1):
        p0 = points[max(i - 1, 0)]
        p1, p2 = points[i], points[i + 1]
        p3 = points[min(i + 2, len(points) - 1)]
        c1 = (p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6)
        c2 = (p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6)
        d.append("C%.2f %.2f %.2f %.2f %.2f %.2f" % (c1 + c2 + p2))
    return " ".join(d)


# ---- shapes: each returns (points, closed) -------------------------------------------------------

def line(*pts):
    return (list(pts), False)


def arc(cx, cy, r, start, end, ry=None):
    ry = ry or r
    n = max(8, int(abs(end - start) / 8))
    return ([(cx + r * math.cos(math.radians(start + (end - start) * i / n)),
              cy + ry * math.sin(math.radians(start + (end - start) * i / n))) for i in range(n + 1)], False)


def loop(cx, cy, r, ry=None, start=-100):
    """A circle drawn in one go: it starts at the top left and runs a little past where it began."""
    return arc(cx, cy, r, start, start + 380, ry)


def box(x0, y0, x1, y1, r=2.5):
    pts = []
    corners = [(x1 - r, y0 + r, -90), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180)]
    for cx, cy, a in corners:
        pts += [(cx + r * math.cos(math.radians(a + 90 * i / 4)), cy + r * math.sin(math.radians(a + 90 * i / 4))) for i in range(5)]
    # Start mid-top, end a touch past it: the pencil overlaps where it closes.
    start = (x0 + (x1 - x0) * 0.35, y0)
    return ([start] + pts + [(x0 + r, y0), (x0 + (x1 - x0) * 0.45, y0 - 0.15)], False)


# ---- the icons ---------------------------------------------------------------------------------

def gear():
    strokes = [loop(12, 12, 6.2), loop(12, 12, 2.3, start=40)]
    for k in range(8):
        a = math.radians(k * 45 + 8)
        strokes.append(line((12 + 6.4 * math.cos(a), 12 + 6.4 * math.sin(a)), (12 + 9.0 * math.cos(a), 12 + 9.0 * math.sin(a))))
    return strokes, []


def notch():
    return [box(3.5, 5, 20.5, 16.5, 2), line((1.8, 19.2), (22.2, 19.2)),
            line((10, 5.2), (10.4, 6.8), (13.6, 6.8), (14, 5.2))], []


def chirkut():
    """Its fuzzy black head with white eyes and the swirl on top, as in the art."""
    head = []
    for k in range(72):
        a = math.radians(k * 5)
        tuft = 1.15 if (k % 3 == 0 and math.sin(a) < 0.55) else 0
        r = 7.0 + tuft + 0.25 * math.sin(k * 2.3)
        head.append((12 + r * math.cos(a), 13.6 + r * 0.92 * math.sin(a)))
    eyes = [(9.3, 13.6, 2.55), (14.7, 13.1, 2.75)]
    pupils = [(9.9, 14.2, 1.05), (15.4, 13.7, 1.15)]
    fills = [("head", head, eyes), ("pupils", None, pupils)]
    strokes = [arc(12.6, 4.6, 2.6, 160, 520, 1.5), line((11.2, 6.2), (12.2, 7.4))]
    return strokes, fills


def mic():
    return [box(9, 2.8, 15, 13.8, 3), arc(12, 10.5, 5.6, 10, 170), line((12, 16.3), (12, 20)), line((8.6, 20.6), (15.4, 20.6))], []


def command():
    """⌘: the square's sides run on and curl into a loop at each corner."""
    lo, hi, r = 8.8, 15.2, 2.4
    s = [line((lo, lo - r), (lo, hi + r)), line((hi, lo - r), (hi, hi + r)),
         line((lo - r, lo), (hi + r, lo)), line((lo - r, hi), (hi + r, hi))]
    s += [arc(lo - r, lo - r, r, 90, 360), arc(hi + r, lo - r, r, 180, 450),
          arc(hi + r, hi + r, r, 270, 540), arc(lo - r, hi + r, r, 0, 270)]
    return s, []


def brain():
    """A thought cloud: what the assistant thinks with."""
    cloud = []
    bumps = [(7.2, 11, 3.4, 110, 280), (10.8, 7.4, 3.6, 190, 340), (15.6, 7.8, 3.4, 220, 380), (18, 12, 3, 280, 440),
             (14.6, 15.2, 3, 0, 150), (9.2, 15.2, 3, 20, 170)]
    for cx, cy, r, a0, a1 in bumps:
        cloud += arc(cx, cy, r, a0, a1)[0]
    cloud.append(cloud[0])
    return [(cloud, False), loop(6, 20.2, 1.1), loop(3.4, 22, 0.6)], []


def chip():
    s = [box(6.5, 6.5, 17.5, 17.5, 1.6), box(9.8, 9.8, 14.2, 14.2, 0.6)]
    for v in (9.5, 12, 14.5):
        s += [line((v, 6.2), (v, 3.6)), line((v, 17.8), (v, 20.4)), line((6.2, v), (3.6, v)), line((17.8, v), (20.4, v))]
    return s, []


def terminal():
    return [box(2.8, 4.8, 21.2, 19.2, 2.4), line((7, 9.6), (10.2, 12), (7, 14.4)), line((12.2, 14.6), (16.6, 14.6))], []


def calendar():
    s = [box(3.8, 5.6, 20.2, 20.2, 2), line((4, 9.8), (20, 9.8)), line((8.4, 3.4), (8.4, 7.4)), line((15.6, 3.4), (15.6, 7.4)),
         line((8, 13.8), (10, 15.8)), line((10, 13.8), (8, 15.8)), loop(15, 14.8, 1.4)]
    return s, []


def tools():
    """A wrench, its jaw open to the top right."""
    cx, cy, r = 15.6, 8.4, 4.4
    at = lambda a: (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
    a1, a2 = at(112), at(158)
    d = 9.6 / math.sqrt(2)
    t1, t2 = (a1[0] - d, a1[1] + d), (a2[0] - d, a2[1] + d)
    tail = ((t1[0] + t2[0]) / 2, (t1[1] + t2[1]) / 2)
    return [arc(cx, cy, r, 158, 292), arc(cx, cy, r, 338, 472), line(at(292), (cx + 1.2, cy - 1.2), at(338)),
            line(a1, t1), line(a2, t2), arc(tail[0], tail[1], math.dist(t1, t2) / 2, 45, 225), loop(tail[0] + 1.3, tail[1] - 1.3, 0.7)], []


def info():
    return [loop(12, 12, 8.6), line((12.2, 11), (11.9, 16.8))], [("dot", None, [(12.1, 7.6, 1.15)])]


def setup():
    """A clipboard with a tick: Set up's checklist."""
    s = [box(5.2, 4.8, 18.8, 21, 2), line((9.2, 3.2), (14.8, 3.2), (14.8, 6.2), (9.2, 6.2), (9.2, 3.2)),
         line((8.6, 13.4), (11.0, 15.8), (15.6, 10.4))]
    return s, []


def you():
    """A head and shoulders: what Chirkut knows about you."""
    return [loop(12, 8, 4.1), arc(12, 20.6, 7.6, 186, 354, 6.2)], []


def clock():
    """Jobs: the work Chirkut does at its own hours."""
    return [loop(12, 12, 8.3), line((12, 7.2), (12, 12.2), (15.4, 14.2))], []


ICONS = {"you": you, "jobs": clock, "welcome": setup, "general": gear, "notch": notch, "chirkut": chirkut, "listening": mic, "shortcuts": command,
         "assistant": brain, "models": chip, "agents": terminal, "calendar": calendar, "tools": tools, "about": info}


# ---- icons inside the pages ----------------------------------------------------------------------

def waveform():
    heights = [3.5, 8, 12.5, 6.5, 15, 9, 4.5]
    return [line((3.6 + i * 2.8, 12 - h / 2), (3.6 + i * 2.8, 12 + h / 2)) for i, h in enumerate(heights)], []


def voice():
    """A head speaking: the Mithi pack's tile."""
    return [loop(8.6, 8.8, 3.4), arc(8.6, 21.5, 6.6, 200, 340), arc(9.6, 8.8, 6.2, -38, 38), arc(9.6, 8.8, 9.4, -32, 32)], []


def forget():
    return [loop(12, 12, 8.6), line((8.8, 8.8), (15.2, 15.2)), line((15.2, 8.8), (8.8, 15.2))], []


def globe():
    return [loop(12, 12, 8.6), loop(12, 12, 3.9, ry=8.6), line((3.5, 12), (20.5, 12)), line((5.4, 7.6), (18.6, 7.6)), line((5.4, 16.4), (18.6, 16.4))], []


def cloud():
    pts = []
    for cx, cy, r, a0, a1 in [(7.4, 13.6, 3.6, 90, 260), (11.4, 9.6, 4.4, 190, 340), (16.4, 11.4, 3.6, 250, 400), (18, 15.4, 2.4, 300, 450)]:
        pts += arc(cx, cy, r, a0, a1)[0]
    pts += [(7.4, 17.8)]
    pts.append(pts[0])
    return [(pts, False)], []


def branch():
    """Requests going one of two ways: OpenRouter."""
    return [line((12, 21), (12, 12.5)), line((12, 12.5), (6.2, 5.2)), line((12, 12.5), (17.8, 5.2)),
            line((5.8, 9.4), (5.8, 4.8), (10.2, 4.8)), line((13.8, 4.8), (18.2, 4.8), (18.2, 9.4))], []


def sidebar():
    return [box(3, 5, 21, 19, 2.4), line((9.2, 5.4), (9.2, 18.6)), line((5.2, 9), (7.2, 9)), line((5.2, 12), (7.2, 12))], []


def plane():
    return [line((2.4, 11.2), (21.6, 3), (15.2, 20.6), (11, 13.4), (2.4, 11.2)), line((11, 13.4), (21.6, 3)),
            line((11, 13.4), (11.2, 19.2), (13.6, 16.4))], []


def lock():
    return [box(5.2, 10.4, 18.8, 20.6, 2), arc(12, 8.2, 4, 180, 360), line((8, 8.2), (8, 10.4)), line((16, 8.2), (16, 10.4))], \
        [("hole", None, [(12, 15.2, 1.4)])]


def bulb():
    top = arc(12, 9.6, 6.4, 128, 412)
    return [top, line(top[0][0], (9.6, 16.8)), line(top[0][-1], (14.4, 16.8)), line((9.2, 17.2), (14.8, 17.2)),
            line((9.8, 19.6), (14.2, 19.6)), line((11, 21.8), (13, 21.8)), line((10.2, 12.4), (12, 9.8), (13.8, 12.4))], []


def check():
    return [loop(12, 12, 8.6), line((7.8, 12.4), (10.8, 15.4), (16.4, 8.8))], []


def more():
    return [], [("dots", None, [(5.6, 12.2, 1.75), (12, 11.8, 1.75), (18.4, 12.1, 1.75)])]


def updown():
    return [line((7.6, 9.6), (12, 5.2), (16.4, 9.6)), line((7.6, 14.4), (12, 18.8), (16.4, 14.4))], []


def back():
    return [line((15.2, 4.4), (7.8, 12), (15.2, 19.6))], []


def prompter():
    return [line((3, 5.6), (15.4, 5.6)), line((3, 10.2), (18.6, 10.2)), line((3, 14.8), (11.6, 14.8)),
            line((15, 13.6), (21, 17.1), (15, 20.6), (15, 13.6))], []


def recap():
    return [box(3.8, 12.4, 8.2, 20, 0.8), box(9.8, 5.6, 14.2, 20, 0.8), box(15.8, 9.4, 20.2, 20, 0.8), line((2.2, 20.8), (21.8, 20.8))], []


ICONS.update({"waveform": waveform, "voice": voice, "forget": forget, "globe": globe, "cloud": cloud, "branch": branch,
              "sidebar": sidebar, "plane": plane, "lock": lock, "bulb": bulb, "check": check, "more": more,
              "updown": updown, "back": back, "prompter": prompter, "recap": recap})


# ---- the menu bar mark ----------------------------------------------------------------------------
# Chirkut's eyes, looking up to the side, under its spiral of hair (chosen 2026-12-10 from two rounds
# of variations), and the same with its "!!" while an agent waits for you. Bolder than the Settings
# icons and without the faint second pass: it is drawn at 18 points in the menu bar.

def spiral(cx, cy, r, base):
    """The scribble of hair: a loose spiral, one and a half turns, growing outwards, with a stalk."""
    pts = []
    for k in range(60):
        t = k / 59
        a = math.radians(200 + 540 * t)
        rr = r * (0.22 + 0.78 * t)
        pts.append((cx + rr * math.cos(a), cy + rr * 0.6 * math.sin(a)))
    pts.append(base)
    return pts


def mark_svg(name, strokes, dots):
    seed = sum(map(ord, name))
    body = ['<circle cx="%.2f" cy="%.2f" r="%.2f" fill="#000"/>' % dot for dot in dots]
    for i, (pts, width) in enumerate(strokes):
        body.append('<path d="%s" fill="none" stroke="#000" stroke-width="%s" stroke-linecap="round" stroke-linejoin="round"/>'
                    % (smooth_path(sketch(resample(pts), seed + i * 3.1, 0.15)), width))
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">%s</svg>\n' % "".join(body)


def mark(alert=False):
    """Two uneven eyes, pupils up and to the right, the spiral above; with "!!" for the alert."""
    shift = -2.4 if alert else 0
    left, right = (7.6 + shift, 14, 4.6 if not alert else 4.3), (16.8 + shift * 1.2, 13.2, 4.0 if not alert else 3.7)
    strokes = [(loop(*left)[0], 1.9), (loop(*right)[0], 1.9), (spiral(12.4 + shift, 4.6, 5.0, (12.4 + shift, 4.6)), 1.05)]
    dots = [(left[0] + left[2] * 0.26, left[1] - left[2] * 0.3, left[2] * 0.43), (right[0] + right[2] * 0.27, right[1] - right[2] * 0.33, right[2] * 0.45)]
    if alert:
        strokes += [([(20.4, 4.6), (20.1, 11.0)], 1.9), ([(23.0, 5.2), (22.4, 11.3)], 1.9)]
        dots += [(19.9, 14.4, 1.05), (22.2, 14.7, 1.05)]
    return strokes, dots


def mark_asleep():
    """Listening stopped by itself: the eyes closed, a small "z" where the "!!" goes."""
    left, right = (7.0, 14.2, 4.4), (15.8, 13.5, 3.9)
    strokes = [(arc(left[0] - 0.6, left[1], left[2] * 0.85, 30, 150, left[2] * 0.5)[0], 1.9),
               (arc(right[0] + 0.6, right[1], right[2] * 0.85, 30, 150, right[2] * 0.5)[0], 1.9),
               (spiral(10.4, 4.6, 5.0, (10.4, 4.6)), 1.05),
               ([(18.8, 4.2), (22.6, 4.0), (18.9, 8.8), (22.8, 8.6)], 1.6)]
    return strokes, []


def svg(name, fn):
    strokes, fills = fn()
    seed = sum(map(ord, name))
    body = []
    for kind, outline, holes in fills:
        if outline:
            d = smooth_path(sketch(resample(outline, True), seed, 0.12)) + " Z"
            for cx, cy, r in holes:
                d += " " + smooth_path(arc(cx, cy, r, 0, 360)[0]) + " Z"
            body.append('<path d="%s" fill="#000" fill-rule="evenodd"/>' % d)
        else:
            for cx, cy, r in holes:
                body.append('<circle cx="%.2f" cy="%.2f" r="%.2f" fill="#000"/>' % (cx, cy, r))
    for i, (pts, closed) in enumerate(strokes):
        dense = resample(pts, closed)
        body.append('<path d="%s" fill="none" stroke="#000" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round"/>'
                    % smooth_path(sketch(dense, seed + i * 3.1)))
        # The faint second pass, slightly off the first.
        ghost = [(x + 0.28, y + 0.22) for x, y in sketch(dense, seed + i * 3.1 + 9, 0.3)][1:-1] or dense
        body.append('<path d="%s" fill="none" stroke="#000" stroke-opacity="0.38" stroke-width="0.8" stroke-linecap="round"/>'
                    % smooth_path(ghost))
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">\n  %s\n</svg>\n'
            % "\n  ".join(body))


if __name__ == "__main__":
    for name, fn in ICONS.items():
        with open(os.path.join(OUT, name + ".svg"), "w") as f:
            f.write(svg(name, fn))
    for name, drawing in [("mark", mark()), ("mark-alert", mark(True)), ("mark-asleep", mark_asleep())]:
        with open(os.path.join(OUT, name + ".svg"), "w") as f:
            f.write(mark_svg(name, *drawing))
    print("drew", len(ICONS) + 3, "icons into", OUT)
