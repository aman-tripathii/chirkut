"""Chirkut in 3D, built and posed in code. Run:
  blender -b -P chirkut3d.py -- still out.png      or      -- film <folder>
Units: 1 = 100 px of the resting drawing. X right, Z up, the camera looks along +Y."""
import bpy, math, random, sys
from mathutils import Vector, Matrix, noise
argv = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene; rnd = random.Random(5)

def material(name, color, rough=0.8, spec=0.2, emit=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True; b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1); b.inputs["Roughness"].default_value = rough
    b.inputs["Specular IOR Level"].default_value = spec
    if emit: b.inputs["Emission Color"].default_value = (*color, 1); b.inputs["Emission Strength"].default_value = emit
    return m
INK = material("ink", (0.006, 0.0045, 0.0035), 0.8, 0.15); SKIN = material("skin", (0.008, 0.006, 0.005), 0.9, 0.1)
HAIRA = material("hair a", (0.0045, 0.0032, 0.0026), 0.75, 0.16); HAIRB = material("hair b", (0.030, 0.021, 0.015), 0.8, 0.15)
PAPER = material("paper", (0.82, 0.64, 0.44), 0.7, 0.15, 0.10); PUPIL = material("pupil", (0.004, 0.003, 0.003), 0.25, 0.5); GLINT = material("glint", (1, 0.97, 0.9), 0.5, 0, 1.2)

def empty(name, loc=(0, 0, 0), parent=None):
    o = bpy.data.objects.new(name, None); scene.collection.objects.link(o); o.location = loc; o.parent = parent; return o
def ball(name, loc, radii, mat, parent):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=48, ring_count=32, radius=1); o = bpy.context.object
    o.name = name; o.location = loc; o.scale = radii; o.parent = parent; o.data.materials.append(mat); bpy.ops.object.shade_smooth(); return o
def curve(name, lines, width, mat, parent, taper=True, smooth=False):
    c = bpy.data.curves.new(name, "CURVE"); c.dimensions = "3D"; c.bevel_depth = width; c.bevel_resolution = 1 if len(lines) > 50 else 4; c.use_fill_caps = True
    for pts in lines:
        s = c.splines.new("NURBS" if smooth else "POLY"); s.points.add(len(pts) - 1)
        for i, p in enumerate(pts): s.points[i].co = (*p, 1); s.points[i].radius = (1 - 0.85 * i / (len(pts) - 1)) if taper else 1
        if smooth: s.use_endpoint_u = True; s.order_u = 4
    o = bpy.data.objects.new(name, c); scene.collection.objects.link(o); c.materials.append(mat); o.parent = parent; return o

root = empty("root"); hips = empty("hips", (0.1, 0, 2.15), root); head = empty("head", (-0.22, 0, 2.7), hips)   # head pivot: the neck is below its centre
HR = Vector((3.05, 2.35, 1.95))
EYES = [(Vector((-0.70, 0, 0.10)), 1.12), (Vector((1.56, 0, 0.51)), 1.00)]
ball("skull", (0, 0, 0), HR * 0.92, SKIN, head); ball("belly", (0, 0, 0), (0.92, 0.8, 0.80), SKIN, hips)

def coat(name, radii, count, length, parent, avoid=(), down=0.5):
    for k, mat in enumerate((HAIRA, HAIRA, HAIRB)):
        lines = []
        for _ in range(count // 3):
            z = rnd.uniform(-1, 1); a = rnd.uniform(0, 2 * math.pi); q = math.sqrt(1 - z * z); n = Vector((q * math.cos(a), q * math.sin(a), z))
            p = Vector((n.x * radii[0], n.y * radii[1], n.z * radii[2]))
            if any(p.y < 0 and (Vector((p.x, 0, p.z)) - e).length < r * 1.04 for e, r in avoid): continue
            side = Vector((n.x, n.y * 0.4, -down)).normalized(); w = noise.noise_vector(p * 0.9) * 0.55; L = length * rnd.uniform(0.6, 1.35)
            top = min(max((n.z - 0.25) / 0.6, 0), 1); top = top * top * (3 - 2 * top)
            side = side.lerp(Vector((n.x * 1.5 + 0.3, n.y * 0.3, 0.3)).normalized(), top).normalized()
            a0 = p * 0.97; a1 = p + (n * 0.55 + side * 0.6 + w).normalized() * L * 0.5; a2 = a1 + (n * 0.2 + side + w).normalized() * L * 0.5
            # No strand may hang across an eye: it is cut where it would.
            over = lambda v: any(v.y < 0.4 and (Vector((v.x, 0, v.z)) - e).length < r * 0.97 for e, r in avoid)
            if over(a1): continue
            if over(a2): a2 = a1 + (a2 - a1) * 0.25
            lines.append([a0, a1, a2])
        curve(f"{name}{k}", lines, 0.022 if mat is HAIRA else 0.014, mat, parent)
coat("head fur", HR * 0.94, 12000, 0.50, head, [(e, r) for e, r in EYES]); coat("body fur", (0.95, 0.83, 0.82), 2600, 0.28, hips)

eyes = []
for i, (e, r) in enumerate(EYES):
    y = -HR.y * math.sqrt(max(0.05, 1 - (e.x / HR.x) ** 2 - (e.z / HR.z) ** 2))
    socket = empty(f"eye{i}", (e.x, y + (0.40 if i == 0 else 0.10), e.z), head); ball(f"white{i}", (0, 0, 0), (r, 0.72, r), PAPER, socket)
    pupil = ball(f"pupil{i}", (0, -0.7, 0), (0.33, 0.1, 0.33), PUPIL, socket); glint = ball(f"glint{i}", (0.11, -0.82, 0.12), (0.1, 0.05, 0.1), GLINT, socket)
    lid = ball(f"lid{i}", (0, -0.03, 0), (r * 1.05, 0.80, r * 1.05), INK, socket); lid.hide_render = True
    eyes.append((socket, pupil, glint, lid, r))
ball("nose", (0.72, -HR.y - 0.12, -0.62), (0.24, 0.16, 0.10), INK, head)
hairroot = empty("scribble", (-0.2, 0, 1.75), head)
# The scribble, traced from the drawing: a kinked stem, then two big loose loops.
KEY = [(0.0, -0.35), (0.12, 0.15), (0.62, 0.55), (0.1, 0.62), (-0.55, 0.85), (-0.5, 1.25), (0.15, 1.6), (1.05, 1.68), (1.5, 1.3), (1.1, 0.92), (0.2, 0.78), (-0.8, 0.95), (-1.35, 1.35), (-1.0, 1.9), (0.0, 2.2), (1.1, 2.15), (1.65, 1.75), (1.35, 1.35), (0.7, 1.2)]
pts = [(x, 0.45 * math.sin(i * 1.05), z) for i, (x, z) in enumerate(KEY)]
curve("coil", [[Vector(p) for p in pts]], 0.058, INK, hairroot, taper=False, smooth=True)
curve("curl", [[Vector(p) for p in ((-2.2, 0, 0.9), (-2.9, -0.1, 1.2), (-3.25, 0, 1.7), (-3.1, 0, 2.05))]], 0.06, INK, head, smooth=True)

limbs = {n: curve(n, [[Vector((0, 0, 0)), Vector((0, 0, -1)), Vector((0, 0, -2))]], 0.105, INK, root, taper=False) for n in ("armL", "armR", "legL", "legR")}
feet = {n: ball("foot" + n, (0, 0, 0), (0.24, 0.46, 0.14), INK, root) for n in "LR"}; hands = {n: ball("hand" + n, (0, 0, 0), (0.18, 0.14, 0.22), INK, root) for n in "LR"}

def bend(a, b, l1, l2, toward):
    """The elbow or knee between a and b."""
    d = b - a; L = max(0.01, min(d.length, l1 + l2 - 0.01)); d.normalize(); x = (l1 * l1 - l2 * l2 + L * L) / (2 * L)
    up = toward - d * toward.dot(d); up.normalize(); return a + d * x + up * math.sqrt(max(0, l1 * l1 - x * x)), a + d * L
def limb(name, a, b, l1, l2, toward):
    k, e = bend(a, b, l1, l2, toward); s = limbs[name].data.splines[0]
    for i, p in enumerate((a, k, e)): s.points[i].co = (*p, 1)
    return e

def pose(turn=0.0, walk=None, look=(0, 0), blink=0.0, breathe=0.0, nod=0.0, roll=0.0):
    """turn: degrees, 0 faces the viewer, 80 walks to the right. walk: phase of the step cycle, 0...1."""
    root.rotation_euler = (0, 0, math.radians(turn)); w = 0 if walk is None else 2 * math.pi * walk; on = walk is not None
    hips.location = (0.1 * (not on), 0, 2.13 + 0.03 * breathe + (0.10 * math.cos(2 * w) if on else 0)); hips.rotation_euler = (0.05 * on, 0, 0.12 * math.sin(w) * on)
    head.rotation_euler = (math.radians(nod) + 0.035 * math.sin(2 * w - 0.6) * on, math.radians(roll), -0.07 * math.sin(w) * on)
    hairroot.rotation_euler = (0.16 * math.sin(2 * w - 1.6) * on, 0.05 * math.sin(breathe * 1.5) + 0.06 * math.sin(w - 1) * on, 0)
    for (socket, pupil, glint, lid, r) in eyes:
        m = r - 0.45; x, z = look[0] * m, look[1] * m; y = -0.72 * math.sqrt(max(0.02, 1 - (x * x + z * z) / (r * r))) + 0.02
        pupil.location = (x, y, z); glint.location = (x + 0.11, y - 0.1, z + 0.12); lid.hide_render = blink < 0.5; glint.hide_render = pupil.hide_render = blink >= 0.5
    bpy.context.view_layer.update(); H = root.matrix_world.inverted() @ hips.matrix_world
    for side, sx, ph in (("L", -1, 0.0), ("R", 1, math.pi)):
        hip = H @ Vector((0.36 * sx, 0, -0.55)); q = (w + ph) % (2 * math.pi)
        if on:   # half the cycle on the floor sliding back, half swinging forward
            u = q / math.pi; fy, fz = (-0.62 + 1.24 * u, 0) if u < 1 else (0.62 - 1.24 * (0.5 - 0.5 * math.cos((u - 1) * math.pi)), 0.42 * math.sin((u - 1) * math.pi))
            foot = Vector((0.26 * sx, fy, 0.14 + fz)); pitch = 0.5 * math.sin(q) if u >= 1 else 0
        else: foot = Vector((0.1 + 0.42 * sx, 0, 0.14)); pitch = 0
        e = limb("leg" + side, hip, foot, 0.82, 0.82, Vector((0, -1, 0))); feet[side].location = e + Vector((0.12 * sx * (not on), -0.26, -0.02)); feet[side].rotation_euler = (pitch, 0, 0.5 * sx * (not on))
        sh = H @ Vector((0.72 * sx, 0, 0.42)); sw = math.sin(w + ph) * on
        hand = sh + Vector((0.42 * sx, -0.75 * sw - 0.05, -1.45 + 0.18 * abs(sw))); e = limb("arm" + side, sh, hand, 0.82, 0.85, Vector((sx, 0.8, 0))); hands[side].location = e

cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); scene.collection.objects.link(cam); scene.camera = cam
cam.data.type = "ORTHO"; cam.data.ortho_scale = 10.8; cam.location = (0, -30, 4.35); cam.rotation_euler = (math.pi / 2, 0, 0)
def light(loc, power, size, color=(1, 1, 1)):
    l = bpy.data.lights.new("l", "AREA"); l.energy = power; l.size = size; l.color = color; o = bpy.data.objects.new("l", l); scene.collection.objects.link(o); o.location = loc
    o.rotation_euler = (Vector((0, 0, 4)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
light((-7, -10, 12), 2000, 6, (1, 0.95, 0.88)); light((9, -7, 6), 900, 7, (0.9, 0.95, 1)); light((2, 9, 11), 3400, 4)
world = bpy.data.worlds.new("w"); scene.world = world; world.use_nodes = True; world.node_tree.nodes["Background"].inputs[0].default_value = (0.5, 0.48, 0.45, 1); world.node_tree.nodes["Background"].inputs[1].default_value = 0.6
r = scene.render; engines = [e.identifier for e in r.bl_rna.properties["engine"].enum_items]; r.engine = next((e for e in engines if "EEVEE" in e), engines[0])
r.resolution_x, r.resolution_y, r.film_transparent = 720, 960, True; r.image_settings.file_format = "PNG"; r.image_settings.color_mode = "RGBA"; scene.view_settings.view_transform = "Standard"

def shoot(path): r.filepath = path; bpy.ops.render.render(write_still=True)
if argv[0] == "still":
    pose(look=(0.1, 0)); shoot(argv[1]); pose(turn=78, walk=0.02, look=(0.0, 0)); shoot(argv[1].replace(".png", "-walk.png"))
else:
    n = 0
    def ease(t): return t * t * (3 - 2 * t)
    for i in range(96):      # its eyes follow a moving pointer, the head a little behind
        a = 2 * math.pi * i / 96; px, pz = math.sin(a), 0.75 * math.sin(2 * a); lx, lz = math.sin(a - 0.35), 0.75 * math.sin(2 * a - 0.5)
        pose(turn=10 * lx, look=(px * 0.85, pz * 0.85), nod=-7 * lz, roll=5 * lx, breathe=math.sin(i / 9), blink=1 if i in (30, 31, 32, 70, 71, 72) else 0); shoot(f"{argv[1]}/{n:04d}.png"); n += 1
    for i in range(12): pose(turn=78 * ease(i / 12), look=(0.7 * (1 - i / 12), 0), walk=0.02 * i if i > 5 else None); shoot(f"{argv[1]}/{n:04d}.png"); n += 1
    for i in range(72): pose(turn=78, walk=(0.24 + i / 24) % 1, look=(0, 0), blink=1 if i in (40, 41, 42) else 0); shoot(f"{argv[1]}/{n:04d}.png"); n += 1
