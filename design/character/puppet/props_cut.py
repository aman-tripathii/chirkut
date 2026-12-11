"""Cuts the props and marks drawn by tools/props.py out of their green.   blender -b -P props_cut.py -- <props folder> <parts folder>
Blender is used only for its Python with numpy, as in parts.py."""
import bpy, sys, os, numpy as np
src, out = sys.argv[sys.argv.index("--") + 1:][:2]
NAMES = {"popcorn": "prop_popcorn", "kernel": "prop_kernel", "mug": "prop_mug", "pillow": "prop_pillow", "heart": "prop_heart",
         "headphones": "wear_headphones", "sunglasses": "wear_sunglasses", "crown": "wear_crown", "beanbag": "seat_beanbag",
         "notes": "mark_notes", "question": "mark_question", "exclaim": "mark_exclaim", "scribble": "mark_scribble",
         "sparkle": "mark_sparkle", "hearts": "mark_hearts", "bulb": "mark_bulb"}
def load(path):
    im = bpy.data.images.load(path); im.colorspace_settings.name = "Non-Color"; w, h = im.size
    return np.array(im.pixels[:], dtype=np.float32).reshape(h, w, 4)[::-1].copy()
def save(a, name):
    a = np.clip(a, 0, 1); h, w = a.shape[:2]; im = bpy.data.images.new(name, w, h, alpha=True); im.colorspace_settings.name = "Non-Color"; im.alpha_mode = "STRAIGHT"
    im.pixels = a[::-1].astype(np.float32).ravel(); im.filepath_raw = f"{out}/{name}.png"; im.file_format = "PNG"; im.save(); print("PART", name, w, h)
def key(a):                                                # extra green is background; edges keep their own colour, without the spill
    g = np.median(a[:40, :40, :3].reshape(-1, 3), axis=0); full = g[1] - max(g[0], g[2])
    al = np.clip(1 - (a[..., 1] - np.maximum(a[..., 0], a[..., 2])) / (full * 0.97), 0, 1); al = np.clip((al - 0.12) / 0.80, 0, 1)
    c = (a[..., :3] - (1 - al[..., None]) * g) / np.maximum(al[..., None], 0.05); c[..., 1] = np.minimum(c[..., 1], c[..., 0] * 0.6 + c[..., 2] * 0.4 + 0.02)
    return np.dstack([np.clip(c, 0, 1), al])
def half(a):                                               # 2 x 2 average, weighted by alpha
    h, w = a.shape[0] // 2 * 2, a.shape[1] // 2 * 2; a = a[:h, :w]; al = a[..., 3:]; c = a[..., :3] * al
    s = lambda x: x[0::2, 0::2] + x[1::2, 0::2] + x[0::2, 1::2] + x[1::2, 1::2]
    al2 = s(al) / 4; return np.dstack([s(c) / np.maximum(s(al), 1e-4), al2[..., 0]])
for n, name in NAMES.items():
    path = f"{src}/{n}.png"
    if not os.path.exists(path): print("MISSING", n); continue
    a = key(load(path)); ys, xs = np.nonzero(a[..., 3] > 0.05)
    a = a[max(ys.min() - 3, 0):ys.max() + 4, max(xs.min() - 3, 0):xs.max() + 4]
    while max(a.shape[:2]) > 560: a = half(a)              # drawn small on the character
    save(a, name)
