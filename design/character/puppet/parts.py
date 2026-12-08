"""Cuts Aman's own artwork into the live puppet's parts.   blender -b -P parts.py -- <frames folder> <out folder>
Blender is used only for its Python with numpy. Sizes are in pixels of rest.png (768 x 1376)."""
import bpy, sys, os, numpy as np
src, out = sys.argv[sys.argv.index("--") + 1:][:2]; os.makedirs(out, exist_ok=True)
def load(name):
    im = bpy.data.images.load(f"{src}/{name}.png"); im.colorspace_settings.name = "Non-Color"; w, h = im.size
    return np.array(im.pixels[:], dtype=np.float32).reshape(h, w, 4)[::-1].copy()
def save(a, name):
    a = np.clip(a, 0, 1); h, w = a.shape[:2]; im = bpy.data.images.new(name, w, h, alpha=True); im.colorspace_settings.name = "Non-Color"; im.alpha_mode = "STRAIGHT"
    im.pixels = a[::-1].astype(np.float32).ravel(); im.filepath_raw = f"{out}/{name}.png"; im.file_format = "PNG"; im.save(); print("PART", name, w, h)
def key(a):                                                # the art has no green, so any extra green is background
    g = np.median(a[:40, :40, :3].reshape(-1, 3), axis=0); full = g[1] - max(g[0], g[2])
    al = np.clip(1 - (a[..., 1] - np.maximum(a[..., 0], a[..., 2])) / (full * 0.97), 0, 1); al = np.clip((al - 0.12) / 0.80, 0, 1)
    c = (a[..., :3] - (1 - al[..., None]) * g) / np.maximum(al[..., None], 0.05); c[..., 1] = np.minimum(c[..., 1], c[..., 0] * 0.6 + c[..., 2] * 0.4)
    k = np.clip(al * 2.2 - 0.6, 0, 1)[..., None]; c = np.clip(c, 0, 1) * k + np.array([0.11, 0.085, 0.07]) * (1 - k); return np.dstack([c, al])      # thin edges are ink, never spill
def grid(a): return np.mgrid[0:a.shape[0], 0:a.shape[1]].astype(np.float32)
def oval(a, cx, cy, rx, ry, soft, power=2):                # 1 inside, fading over `soft` pixels
    y, x = grid(a); d = (np.abs((x - cx) / rx) ** power + np.abs((y - cy) / ry) ** power) ** (1 / power); return np.clip((1 - d) * min(rx, ry) / soft + 0.5, 0, 1)
def ramp(v, a, b): return np.clip((v - a) / (b - a), 0, 1)
def cut(a, x0, y0, x1, y1): return a[y0:y1, x0:x1].copy()
rest, side = key(load("rest")), key(load("side")); Y, X = grid(rest)

# Fur without eyes: the side view, whose one eye is covered with the mirrored fur from the other half of the head.
hd = side.copy(); m = np.maximum(oval(hd, 539, 605, 112, 124, 14), oval(hd, 545, 610, 128, 150, 60))[..., None]; mirror = side[:, np.clip(780 - np.arange(768), 0, 767)]; hd = np.dstack([(hd * (1 - m) + mirror * m)[..., :3], np.maximum(side[..., 3], mirror[..., 3] * (m[..., 0] > 0.9))])
lift = oval(hd, 560, 600, 130, 150, 120) * 0.9; grain = np.roll(hd, (-70, 150), (0, 1))[..., :3] - np.median(side[560:700, 200:400, :3], axis=(0, 1)); hd[..., :3] += np.clip(grain, 0, 0.18) * (lift * (np.roll(side, (-70, 150), (0, 1))[..., 3] > 0.98))[..., None]
lum = hd[..., :3].mean(axis=2) * hd[..., 3]; soft = lum.copy(); cover = hd[..., 3].copy()      # even out the patch, or it shows as a dark socket when small
for ax in (0, 1):
    for _ in range(2): soft = sum(np.roll(soft, k, ax) for k in range(-12, 13)) / 25; cover = sum(np.roll(cover, k, ax) for k in range(-12, 13)) / 25
soft /= np.maximum(cover, 0.2); level = np.median(soft[500:760, 420:660]); hd[..., :3] *= (1 + (np.clip(level / np.maximum(soft, 0.02), 0.6, 1.9) - 1) * oval(hd, 550, 625, 190, 190, 60))[..., None]
coil = np.maximum.reduce([ramp(Y, 406, 400) * (X > 205), ramp(Y, 420, 413) * (X > 205) * (X < 380), ramp(Y, 413, 409) * (X > 375) * (X < 425), ramp(Y, 462, 450) * ramp(X, 274, 280) * ramp(X, 368, 360)]) * (X < 550)
tuft = hd.copy(); tuft[..., 3] *= coil; save(cut(tuft, 190, 210, 560, 470), "tuft")
h2 = hd.copy(); h2[..., 3] *= (1 - coil * ramp(Y, 432, 422)) * (ramp(Y, 864, 846) * (1 - (w := np.clip(1 - np.minimum(ramp(X, 270, 320), ramp(X, 555, 505)), 0, 1))) + ramp(Y, 880, 870) * w) * (Y > 370); save(cut(h2, 50, 370, 730, 890), "head")
save(cut(hd, 150, 540, 350, 740), "fur")

body = rest.copy(); body[..., 3] *= oval(body, 413, 925, 98, 92, 8, 2.6) * ramp(Y, 1006, 996)
b = cut(body, 300, 866, 526, 1010); save(np.vstack([b[60:0:-1], b]), "body")

for i, (cx, cy, px, py) in enumerate(((318, 645, 362, 636), (543, 605, 501, 614))):      # the white, its pupil painted out
    e = cut(rest, cx - 130, cy - 130, cx + 130, cy + 130); lum = e[..., :3].min(axis=2); white = (lum > 0.5) & (e[..., 3] > 0.9); white &= oval(e, 130, 130, 118, 122, 1) > 0.5
    f = white.astype(np.float32)
    for ax in (0, 1): f = sum(np.roll(f, k, ax) for k in range(-5, 6)) / 11
    white &= f > 0.4
    inside = np.zeros(white.shape, bool)
    for r in range(260):
        k = np.flatnonzero(white[r])
        if len(k) > 8: inside[r, k[0]:k[-1] + 1] = True
    print("EYE", i, np.flatnonzero(inside.any(0))[[0, -1]], np.flatnonzero(inside.any(1))[[0, -1]])
    paper = np.median(e[white][:, :3], axis=0); p = oval(e, px - cx + 130, py - cy + 130, 40, 42, 5)[..., None]; e[..., :3] = e[..., :3] * (1 - p) + paper * p
    f = inside.astype(np.float32)
    for _ in range(2): f = (f + np.roll(f, 1, 0) + np.roll(f, -1, 0) + np.roll(f, 1, 1) + np.roll(f, -1, 1)) / 5
    e[..., 3] = f; save(e, f"eye{i}")
p = cut(rest, 362 - 40, 636 - 40, 362 + 40, 636 + 40); p[..., 3] = oval(p, 40, 40, 33, 35, 2) * np.maximum(1 - ramp(p[..., :3].min(axis=2), 0.35, 0.8), oval(p, 52, 22, 13, 13, 4)); save(p, "pupil")

leg = cut(rest, 415, 1010, 475, 1100); strip = np.zeros((90, 40, 4), np.float32)          # straightened row by row
for r in range(90): c = int(round((leg[r, :, 3] * np.arange(60)).sum() / max(leg[r, :, 3].sum(), 1e-3))); strip[r] = np.roll(leg[r], 30 - c, axis=0)[10:50]
save(strip, "limb"); save(cut(rest, 425, 1095, 545, 1155), "shoe")
def part(frame, x0, y0, x1, y1, name, flip=False): a = cut(frame, x0, y0, x1, y1); save(a[:, ::-1] if flip else a, name)
part(rest, 240, 974, 314, 1064, "hand_rest", True)
wave, point, palm, fist = (key(load(n)) for n in ("wave", "point", "palm", "fist"))
part(key(load("wave2")), 538, 598, 602, 667, "hand_wave"); part(point, 488, 768, 556, 830, "hand_point"); part(palm, 508, 784, 578, 858, "hand_palm"); part(fist, 532, 282, 612, 358, "hand_fist")
for f, n, x0, y0, x1, y1 in ((wave, "grin", 336, 658, 412, 730), (palm, "teeth", 376, 676, 452, 728), (fist, "open", 358, 526, 434, 606), (rest, "smile", 420, 682, 490, 722)):
    a = cut(f, x0, y0, x1, y1); hh, ww = a.shape[:2]; a[..., 3] = oval(a, ww / 2, hh / 2, ww / 2 - 2, hh / 2 - 2, 9) * (1 if n == "smile" else ramp(grid(a)[1], 9, 17)); save(a, "mouth_" + n)

# Props and faces for his activities. Corners are measured on an enlarged crop: origin, then crop pixels per measured pixel.
def poly(a, pts, soft=1.2):
    y, x = grid(a); inside = np.zeros(x.shape, bool)
    for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
        if y0 != y1: inside ^= ((y0 > y) != (y1 > y)) & (x < (x1 - x0) * (y - y0) / (y1 - y0) + x0)
    f = inside.astype(np.float32)
    for _ in range(2): f = (f + np.roll(f, 1, 0) + np.roll(f, -1, 0) + np.roll(f, 1, 1) + np.roll(f, -1, 1)) / 5
    return f
def prop(frame, ox, oy, k, pts, name):
    a = key(load(frame)); pts = [(ox + x * k, oy + y * k) for x, y in pts]; a[..., 3] *= poly(a, pts); xs, ys = zip(*pts); save(cut(a, int(min(xs)) - 2, int(min(ys)) - 2, int(max(xs)) + 3, int(max(ys)) + 3), name)
prop("read", 330, 790, 280 / 658, [(95, 138), (118, 118), (145, 113), (240, 148), (330, 182), (388, 218), (440, 148), (555, 88), (620, 100), (588, 235), (596, 265), (575, 342), (542, 348), (522, 407), (372, 492), (347, 529), (295, 514), (170, 472), (48, 437), (60, 372), (62, 290), (80, 270)], "prop_book")
prop("work", 310, 760, 360 / 658, [(38, 338), (95, 322), (98, 288), (165, 260), (228, 298), (246, 303), (288, 130), (306, 104), (612, 64), (640, 85), (578, 335), (562, 362), (245, 423), (38, 367)], "prop_laptop")
b = key(load("balloon")); save(cut(b, 566, 202, 712, 482), "prop_balloon")
y = cut(key(load("yawn")), 312, 600, 478, 760); y[..., 3] = oval(y, 83, 80, 78, 75, 6); save(y, "mouth_yawn")
for f, n, cx, cy in (("fist", "squint0", 329, 490), ("fist", "squint1", 454, 463), ("happy", "happy0", 335, 646), ("happy", "happy1", 458, 625)):
    a = cut(load(f), cx - 42, cy - 42, cx + 42, cy + 42); a[..., 3] = (1 - ramp(a[..., :3].max(axis=2), 0.35, 0.8)) * oval(a, 42, 42, 41, 41, 3); a[..., :3] = [0.09, 0.07, 0.06]; save(a, "eyes_" + n)
