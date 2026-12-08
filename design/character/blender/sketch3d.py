"""Chirkut as a live pencil sketch: 3D underneath, flat unlit ink on top, and no recorded animation.
Commands set goals; springs move every part toward them, and slow noise keeps it breathing, so no two
performances are the same.   blender -b -P sketch3d.py -- still out.png | film <folder> [seed]"""
import bpy, math, random, sys, bmesh
from mathutils import Vector, noise
argv = sys.argv[sys.argv.index("--") + 1:]; SEED = int(argv[2]) if len(argv) > 2 else 1
bpy.ops.wm.read_factory_settings(use_empty=True); scene = bpy.context.scene

def flat(name, hexa):
    c = [int(hexa[i:i + 2], 16) / 255 for i in (0, 2, 4)]; c = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in c]
    m = bpy.data.materials.new(name); m.use_nodes = True; t = m.node_tree; t.nodes.clear(); e = t.nodes.new("ShaderNodeEmission"); o = t.nodes.new("ShaderNodeOutputMaterial")
    e.inputs[0].default_value = (*c, 1); t.links.new(e.outputs[0], o.inputs[0]); return m
INK, MID, GREY, PAPER, SHADE, DARK, GLINT = (flat(*x) for x in (("ink", "14100d"), ("mid", "2c231c"), ("grey", "6a594a"), ("paper", "fbead3"), ("shade", "dcc3a0"), ("dark", "0c0907"), ("glint", "fff8ec")))
def empty(name, loc=(0, 0, 0), parent=None): o = bpy.data.objects.new(name, None); scene.collection.objects.link(o); o.location = loc; o.parent = parent; return o
def ball(name, loc, radii, mat, parent, rough=0.0):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=40, ring_count=24, radius=1); o = bpy.context.object; o.location = loc; o.scale = radii; o.parent = parent; o.data.materials.append(mat)
    if rough:
        for v in o.data.vertices: v.co *= 1 + rough * noise.noise(v.co * 3.1 + Vector((len(name), 2, 1)))
    return o
def curve(name, lines, width, mat, parent, taper=True, smooth=False):
    c = bpy.data.curves.new(name, "CURVE"); c.dimensions = "3D"; c.bevel_depth = width; c.bevel_resolution = 0 if len(lines) > 50 else 3; c.use_fill_caps = True
    for k, pts in enumerate(lines):
        s = c.splines.new("NURBS" if smooth else "POLY"); s.points.add(len(pts) - 1)
        for i, p in enumerate(pts): s.points[i].co = (*p, 1); s.points[i].radius = (1 - 0.85 * i / (len(pts) - 1)) if taper else 1 + 0.35 * noise.noise(Vector((i * 0.9, k, 3)))
        if smooth: s.use_endpoint_u = True; s.order_u = 4
    o = bpy.data.objects.new(name, c); scene.collection.objects.link(o); c.materials.append(mat); o.parent = parent; return o

root = empty("root"); hips = empty("hips", parent=root); head = empty("head", (-0.1, 0, 2.55), hips)
HR = Vector((2.95, 2.2, 1.85)); EYES = [(Vector((-0.62, 0, 0.12)), 1.10), (Vector((1.60, 0, 0.46)), 0.98)]
def eye_y(i): e = EYES[i][0]; return -HR.y * math.sqrt(max(0.05, 1 - (e.x / HR.x) ** 2 - (e.z / HR.z) ** 2)) - (0.0 if i == 0 else 0.25)
ball("skull", (0, 0, 0), HR * 0.95, INK, head); ball("belly", (0, 0, 0), (0.9, 0.78, 0.82), INK, hips)
BOIL = [[], [], []]                                       # three drawings of the same fur, shown in turn
def coat(name, radii, count, length, parent, avoid=()):
    r = random.Random(11); sets = {m: ([], [], []) for m in (INK, MID, GREY)}
    for i in range(count):
        z = r.uniform(-1, 1); a = r.uniform(0, 2 * math.pi); q = math.sqrt(1 - z * z); n = Vector((q * math.cos(a), q * math.sin(a), z)); p = Vector((n.x * radii[0], n.y * radii[1], n.z * radii[2]))
        mat = r.choices((INK, MID, GREY), (0.70, 0.22, 0.08))[0]; L = length * r.uniform(0.55, 1.3) * (1.4 if r.random() < 0.012 else 1)
        top = min(max((n.z - 0.2) / 0.6, 0), 1); side = Vector((n.x, n.y * 0.4, -0.55)).lerp(Vector((n.x * 1.5 + 0.25, n.y * 0.3, 0.3)), top).normalized(); w = noise.noise_vector(p * 0.9) * 0.6
        a1 = p + (n * 0.5 + side * 0.7 + w).normalized() * L * 0.5; a2 = a1 + (n * 0.15 + side + w).normalized() * L * 0.5
        if avoid and p.y < -1.0: a1.y = max(a1.y, p.y - 0.08); a2.y = max(a2.y, p.y - 0.10)      # the face is combed flat, so no hair crosses an eye from the side
        if any(v.y < eye_y(k) + 0.2 and (Vector((v.x, 0, v.z)) - e).length < R * 0.98 for k, (e, R) in enumerate(avoid) for v in (p, a1, a2)): continue
        for b in range(3): j = Vector((r.gauss(0, 1), r.gauss(0, 1), r.gauss(0, 1))) * 0.035; sets[mat][b].append([p * 0.98, a1 + j * 0.5, a2 + j])
    for m, three in sets.items():
        for b in range(3): BOIL[b].append(curve(f"{name}{b}", three[b], {INK: 0.026, MID: 0.017, GREY: 0.010}[m], m, parent))
coat("head", HR * 0.97, 10500, 0.56, head, EYES); coat("body", (0.92, 0.8, 0.84), 2200, 0.30, hips)

eyes = []
for i, (e, R) in enumerate(EYES):
    s = empty(f"eye{i}", (e.x, eye_y(i), e.z), head); D = 0.45
    ball("shade", (0, 0.02, 0), (R, D, R), SHADE, s); ball("white", (0.045, -0.03, 0.05), (R * 0.955, D, R * 0.955), PAPER, s)
    pupil = ball("pupil", (0, 0, 0), (0.31, 0.07, 0.34), DARK, s, 0.02); glint = ball("glint", (0, 0, 0), (0.1, 0.04, 0.1), GLINT, s)
    shell = empty(f"shell{i}", (0, 0, 0), s); shell.scale = (R * 1.04, D * 1.5, R * 1.04); lid = ball("lid", (0, 0, 0), (1, 1, 1), INK, shell)
    bm = bmesh.new(); bm.from_mesh(lid.data); bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.y < -0.02], context="VERTS"); bm.to_mesh(lid.data); bm.free()   # the back half; it rolls over the top to close
    crease = curve(f"crease{i}", [[Vector((R * 0.72 * t, -D * 1.6, -0.10 - 0.16 * (1 - t * t))) for t in (-1, -0.6, -0.2, 0.2, 0.6, 1)]], 0.028, PAPER, s, taper=False, smooth=True)
    eyes.append((s, pupil, glint, lid, crease, R, D))
mouth = ball("mouth", (0.62, -HR.y - 0.18, -0.72), (0.2, 0.06, 0.04), DARK, head); smile = curve("smile", [[Vector((0.62 + 0.26 * t, -HR.y - 0.22, -0.74 + 0.09 * t * t)) for t in (-1, -0.5, 0, 0.5, 1)]], 0.022, GREY, head, smooth=True, taper=False)
tuft = empty("tuft", (-0.15, 0, 1.6), head)
KEY = [(0.0, -0.3), (-0.2, 0.25), (-0.65, 0.65), (-0.6, 1.15), (0.0, 1.5), (0.85, 1.65), (1.35, 1.35), (1.0, 1.0), (0.2, 0.8), (-0.75, 0.8), (-1.35, 1.1), (-1.2, 1.65), (-0.35, 2.1), (0.8, 2.3), (1.6, 2.1), (1.55, 1.6), (0.9, 1.15), (0.2, 0.75), (0.1, 0.3), (0.25, -0.2)]
for b in range(3): BOIL[b].append(curve(f"coil{b}", [[Vector((x + 0.05 * math.sin(i * 2.1 + b * 2), 0.5 * math.sin(i * 1.05), z + 0.05 * math.cos(i * 1.7 + b * 2))) for i, (x, z) in enumerate(KEY)]], 0.042, INK, tuft, taper=False, smooth=True))
curve("wisps", [[Vector(p) for p in l] for l in (((-2.0, 0, 1.0), (-2.7, 0, 1.2), (-3.2, 0, 1.6), (-3.15, 0, 2.1), (-2.95, 0, 2.15)), ((-1.2, 0, 1.4), (-1.6, 0, 1.75), (-1.75, 0, 2.15)), ((1.3, 0, 1.4), (1.9, 0, 1.75), (2.6, 0, 1.75)))], 0.045, INK, head, smooth=True)

limbs = {n: curve(n, [[Vector((0, 0, -i)) for i in range(7)]], 0.10, INK, root, taper=False) for n in ("armL", "armR", "legL", "legR")}
shoes = {n: ball("shoe" + n, (0, 0, 0), (0.21, 0.47, 0.15), INK, root, 0.25) for n in "LR"}
hands = {}
for n in "LR":
    h = empty("hand" + n, parent=root); ball("palm" + n, (0, 0, 0.10), (0.15, 0.11, 0.19), INK, h, 0.2); curve("fingers" + n, [[Vector((0, 0, 0.12)), Vector((0.15 * k, 0, 0.36)), Vector((0.21 * k, 0, 0.36 + L))] for k, L in ((-1, 0.10), (0.05, 0.20), (1, 0.10))], 0.062, INK, h, taper=False); hands[n] = h

def joint(a, b, l1, l2, toward):
    d = b - a; L = max(0.05, min(d.length, l1 + l2 - 0.01)); d.normalize(); x = (l1 * l1 - l2 * l2 + L * L) / (2 * L); up = toward - d * toward.dot(d); up.normalize(); return a + d * x + up * math.sqrt(max(0, l1 * l1 - x * x)), a + d * L
def limb(name, a, b, l1, l2, toward):
    k, e = joint(a, b, l1, l2, toward); s = limbs[name].data.splines[0]
    for i in range(7): t = i / 6; s.points[i].co = (*(a * (1 - t) ** 2 + (k * 1.6 - (a + e) * 0.3) * 2 * t * (1 - t) + e * t * t), 1)   # a soft bend, like a drawn line
    return e, (e - k).normalized()

# ---- The live part: goals, springs and noise. This is what the app would run. ----
REST = dict(x=0, turn=0, lookx=0.1, lookz=0, nod=0, roll=0, lean=0, hip=2.5, lid=0.0, talk=0, stride=0, sit=0, lx=-1.2, ly=-0.15, lz=-1.35, rx=1.2, ry=-0.15, rz=-1.35)
SPEED = dict(turn=8, lookx=20, lookz=20, lid=30, hip=9, sit=7, lx=11, ly=11, lz=11, rx=12, ry=12, rz=12, nod=10, roll=8, lean=8, stride=10)
class Live:
    def __init__(s): s.v = dict(REST); s.d = {k: 0.0 for k in REST}; s.goal = dict(REST); s.phase = 0; s.t = 0; s.r = random.Random(SEED); s.blink = 1.5; s.tuft = 0; s.td = 0; s.walk_to = None; s.pace = 1.0
    def want(s, **k): s.goal.update(k)
    def relax(s): s.goal.update({k: v for k, v in REST.items() if k not in ("x", "turn", "sit", "hip", "lookx", "lookz")})
    def step(s, dt):
        s.t += dt; n = lambda o, f=0.5: noise.noise(Vector((s.t * f, o * 7.7, SEED * 3.3)))
        if s.walk_to is not None:
            gap = s.walk_to - s.v["x"]
            if abs(gap) < 0.25: s.walk_to = None; s.want(turn=0, stride=0)
            else: s.want(turn=52 * (1 if gap > 0 else -1), stride=1, lookx=0.2, lookz=0)
        for k in s.v:
            if k == "x": continue
            w = SPEED.get(k, 10); a = w * w * (s.goal[k] - s.v[k]) - 2 * (0.72 if k not in ("lookx", "lookz", "lid") else 1) * w * s.d[k]; s.d[k] += a * dt; s.v[k] += s.d[k] * dt
        if s.walk_to is not None and abs(s.v["turn"]) > 28: s.phase += dt * 1.55 * s.pace; s.v["x"] += math.copysign(1.55 * 2.1 * s.pace * dt * s.v["stride"], s.walk_to - s.v["x"])
        s.blink -= dt
        if s.blink < -0.12: s.blink = s.r.uniform(1.4, 4.5)
        p = dict(s.v); p["lid"] = max(p["lid"], 1.0 if s.blink < 0 else 0); p["breathe"] = math.sin(s.t * 2.3); p["phase"] = s.phase
        p["roll"] += 3.5 * n(1); p["nod"] += 2.5 * n(2); p["turn"] += 5 * n(3); p["lean"] += 2 * n(4); p["lookx"] += 0.12 * n(5, 1.3); p["rz"] += 0.10 * n(6); p["lz"] += 0.10 * n(7)
        s.td += (-60 * s.tuft - 5 * s.td - 1.1 * s.d["turn"] / 12 - 2.2 * s.d["hip"] - 0.25 * s.d["nod"] + (4 * math.cos(2 * 2 * math.pi * s.phase) * s.v["stride"])) * dt; s.tuft += s.td * dt; p["tuft"] = s.tuft; return p

def draw(p, frame):
    on, w = max(0, min(1, p["stride"])), 2 * math.pi * p["phase"]; sit = max(0, min(1, p["sit"])); root.location = (p["x"], 0, 0); root.rotation_euler = (0, 0, math.radians(p["turn"]))
    hips.location = (0, 0, p["hip"] + 0.03 * p["breathe"] + 0.11 * on * math.cos(2 * w)); hips.rotation_euler = (math.radians(p["lean"]) + 0.06 * on, 0, 0.14 * math.sin(w) * on); hips.scale = (1 - 0.012 * p["breathe"],) * 2 + (1 + 0.012 * p["breathe"],)
    head.rotation_euler = (math.radians(p["nod"]) + 0.04 * math.sin(2 * w - 0.7) * on, math.radians(p["roll"]), -0.1 * math.sin(w) * on); tuft.rotation_euler = (p["tuft"] * 0.6, p["tuft"], 0)
    for s, pupil, glint, lid, crease, R, D in eyes:
        x, z = max(-1, min(1, p["lookx"])) * (R - 0.50), max(-1, min(1, p["lookz"])) * (R - 0.50); y = -D * math.sqrt(max(0.02, 1 - (max(0, math.hypot(x, z) - 0.32) / R) ** 2)) - 0.05; pupil.location = (x, y, z); glint.location = (x + 0.10, y - 0.07, z + 0.13)
        lid.rotation_euler = (math.pi * max(0, min(1, p["lid"])), 0, 0); shut = p["lid"] > 0.85; crease.hide_render = not shut; pupil.hide_render = glint.hide_render = shut
    o = p["talk"] * (0.5 + 0.5 * math.sin(p["breathe"] + frame * 1.9)); mouth.scale = (0.17, 0.06, 0.03 + 0.15 * o); smile.hide_render = o > 0.1; mouth.hide_render = o <= 0.1
    for b in range(3):
        for x in BOIL[b]: x.hide_render = (frame // 2) % 3 != b
    bpy.context.view_layer.update(); H = root.matrix_world.inverted() @ hips.matrix_world
    for n, sx, ph in (("L", -1, 0.0), ("R", 1, math.pi)):
        q = (w + ph) % (2 * math.pi); u = q / math.pi; fy, fz = (-0.72 + 1.44 * u, 0) if u < 1 else (0.72 - 1.44 * (0.5 - 0.5 * math.cos((u - 1) * math.pi)), 0.5 * math.sin((u - 1) * math.pi))
        stand = Vector((0.46 * sx, 0, 0.15)); step = Vector((0.24 * sx, fy, 0.15 + fz)); seat = Vector((1.75 * sx, -0.7, 0.3)); f = stand.lerp(step, on).lerp(seat, sit)
        e, d = limb("leg" + n, H @ Vector((0.36 * sx, 0, -0.6)), f, 1.08, 1.08, Vector((0.5 * sx * sit, -1, 0.6 * sit))); shoes[n].location = e + Vector((0.16 * sx * (1 - on), -0.24 * (1 - sit), 0.22 * sit)); shoes[n].rotation_euler = ((0.5 * math.sin(q) if u >= 1 else 0) * on - 1.15 * sit, 0, 0.75 * sx * (1 - on) * (1 - sit) + 0.3 * sx * sit)
        k = n.lower(); g = Vector((p[k + "x"], p[k + "y"] - 0.75 * math.sin(w + ph) * on, p[k + "z"] + 0.2 * abs(math.sin(w)) * on)); G = H @ g; G.z = max(G.z, 0.22); e, d = limb("arm" + n, H @ Vector((0.7 * sx, -0.1, 0.45)), G, 1.4, 1.45, Vector((sx, 0.5, -0.3)))
        hands[n].location = e; hands[n].rotation_euler = d.to_track_quat("Z", "Y").to_euler()

cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); scene.collection.objects.link(cam); scene.camera = cam; cam.data.type = "ORTHO"; cam.rotation_euler = (math.pi / 2, 0, 0)
r = scene.render; r.engine = next(e.identifier for e in r.bl_rna.properties["engine"].enum_items if "EEVEE" in e.identifier); r.film_transparent = True; r.image_settings.file_format = "PNG"; r.image_settings.color_mode = "RGBA"; scene.view_settings.view_transform = "Standard"
def shoot(path): r.filepath = path; bpy.ops.render.render(write_still=True)
if argv[0] == "still":
    r.resolution_x, r.resolution_y = 2000, 760; cam.data.ortho_scale = 26; cam.location = (0, -40, 4.75); L = Live()
    for i, (x, g) in enumerate(((-8.5, {}), (0, dict(turn=-52, stride=1)), (8.5, dict(sit=1, hip=0.95, rx=3.3, ry=-0.5, rz=0.75, lx=-1.5, ly=-0.6, lookx=0.8, lookz=0.35)))):
        p = dict(REST, breathe=0, phase=0.03, tuft=0, **{}); p.update(g); p["x"] = x; draw(p, 0); shoot(argv[1].replace(".png", f"{i}.png"))
else:
    r.resolution_x, r.resolution_y = 1280, 720; cam.data.ortho_scale = 21; cam.location = (0, -40, 5.2); L = Live(); pick = random.Random(SEED); L.v["x"] = pick.uniform(3.5, 6.5)
    said = {}
    for text in ("Hey Chirkut", "Go sit on the left", "What is that?"):
        c = bpy.data.curves.new(text, "FONT"); c.body = f"\u201c{text}\u201d"; c.size = 0.75; c.align_x = "CENTER"; c.materials.append(INK); o = bpy.data.objects.new(text, c); scene.collection.objects.link(o); o.location = (0, -10, 9.9); o.rotation_euler = (math.pi / 2, 0, 0); o.hide_render = True; said[text] = o
    def say(text=None):
        for k, o in said.items(): o.hide_render = k != text
    # How he carries out each command is his own pick; every yield is a wait in seconds, or "there" for the end of a walk.
    def cup(): L.want(roll=-10, nod=3, rx=3.05, rz=1.35, ry=-0.6); yield 1.1
    def wave():
        for k in range(pick.randint(2, 3)): L.want(lx=-3.3, ly=-0.5, lz=1.7, roll=7); yield 0.22; L.want(lx=-3.0, lz=0.9); yield 0.22
    def jump(): L.want(hip=2.1, lz=-0.9, rz=-0.9); yield 0.22; L.want(hip=2.85, lookz=0.4, lx=-2.9, rx=2.9, lz=0.6, rz=0.6); yield 0.3; L.want(hip=2.5); yield 0.6
    def nod():
        for a in (13, -3, 11, 0): L.want(nod=a); yield 0.25
    def shrug(): L.want(lx=-2.7, rx=2.7, lz=0.1, rz=0.1, ly=-0.7, ry=-0.7, roll=8, lid=0.35); yield 0.8; L.want(lid=0)
    def performance():
        first, yes = pick.choice((cup, wave, jump)), pick.choice((nod, shrug)); yield 0.8
        say("Hey Chirkut"); yield pick.uniform(0.2, 0.5); L.want(lookx=0, lookz=0.1); yield from first(); L.relax(); yield 0.4
        say("Go sit on the left"); yield 0.5; L.want(lookx=-0.9); yield from yes(); L.relax(); say(); L.pace = pick.uniform(0.85, 1.35); end = pick.uniform(-6.8, -4.2)
        if pick.random() < 0.5: L.walk_to = pick.uniform(-1.5, 1.5); yield "there"; L.want(lookx=pick.choice((-0.8, 0.8)), lookz=0.6, roll=pick.choice((-8, 8))); yield pick.uniform(0.7, 1.1); L.relax()      # something caught his eye
        L.walk_to = end; yield "there"; yield 0.3; L.want(hip=2.1, lean=10, lookz=-0.8, lookx=0); yield 0.4; L.want(sit=1, hip=0.95, lean=-4); yield 0.6; L.want(lean=0, lookz=0.1); yield pick.uniform(0.3, 0.7)
        say("What is that?"); yield 0.5; L.want(lookx=0.95, lookz=0.5); yield 0.3
        if pick.random() < 0.5: L.want(rx=3.3, ry=-0.5, rz=0.8, roll=6, talk=1, turn=14)
        else: L.want(lx=-2.6, ly=-0.8, lz=0.2, rx=2.6, ry=-0.8, rz=0.2, roll=-9, talk=1)
        yield 1.8; say(); L.want(talk=0); L.relax(); L.want(turn=0, lookx=0, lookz=0); yield 0.8
        while True: L.want(lookx=pick.uniform(-0.9, 0.9), lookz=pick.uniform(-0.3, 0.7), roll=pick.uniform(-7, 7)); yield pick.uniform(0.6, 1.6)
    act = performance(); wait = next(act); n = 0
    for i in range(17 * 48):
        if wait == "there": wait = 0 if L.walk_to is None else "there"
        else: wait -= 1 / 48
        while wait != "there" and wait <= 0: wait = next(act)
        p = L.step(1 / 48)
        if i % 4 == 0: draw(p, n * 2); shoot(f"{argv[1]}/{n:04d}.png"); n += 1      # drawn on twos, like hand animation
