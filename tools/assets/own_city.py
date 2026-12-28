"""Neon City's own models: five towers for the skyline round the menu, what stands on your rooftop or flies between
them, and the two islands the launcher's map stands on. own_models.py has the conventions; the one thing done differently here is the last step.

The city is drawn at night with no lamp in the scene, so these models bring their own light. Build them (and
own_props.py's) with finish() from this file instead of model_kit's. It takes the same arguments, does the same for
any model that uses none of this, and adds:
  - flat glowing paints of the city's own, "cyan", "magenta" and "warm" (materials NeonCyan, NeonMagenta, NeonWarm).
    Art.tint leaves them alone: the city's models are never tinted.
  - night: a shape with .night set has its walls lit once, in the bake (a cool moon, the street's magenta glow and
    whatever its own windows throw on them), and shows that by itself: the body's texture is its emission too.
    One that's also seen by day (.night a number) keeps its paint and wears the night as a faint glow over it.
"""
import bmesh
import bpy
import math
import os
import random
import tempfile
from contextlib import contextmanager

import model_kit
from model_kit import FRONT, GOLD, MM, PAINT, PAINTS, SIDE, Shape, facing, flat_material, select_only, window

# Glowing paints: material, linear colour, how strongly it glows; then, if it's also solid, its roughness and metal.
GLOW = {
    "cyan": ("NeonCyan", (0.08, 0.62, 0.90), 1.0),
    "magenta": ("NeonMagenta", (0.90, 0.09, 0.58), 1.0),
    "warm": ("NeonWarm", (1.0, 0.66, 0.30), 1.0),
}
# Baked paints: linear colour, how readily its edges wear bright.
CITY = {
    "wall": ((0.105, 0.120, 0.190), 0.55),    # slate blue
    "plum": ((0.150, 0.080, 0.175), 0.55),
    "teal": ((0.055, 0.140, 0.160), 0.55),
    "trim": ((0.260, 0.280, 0.360), 0.75),    # ledges, fins, crowns
    "deep": ((0.030, 0.034, 0.058), 0.25),    # recesses
    "pane": ((0.030, 0.050, 0.095), 0.0),     # a window with nobody home
}


def add_paints(baked, glowing):
    """Makes more paints known to model_kit. A glowing one is baked in its own colour by a plain model_kit.finish."""
    GLOW.update(glowing)
    for paint, look in (baked | {k: (v[1], 0.0) for k, v in glowing.items()}).items():
        if paint not in PAINT:
            PAINTS.append(paint)
        PAINT[paint] = look


add_paints(CITY, GLOW)


# MARK: Finishing

def glow_material(paint):
    """The flat material of a glowing paint. Unless it's solid, all its colour is in its glow: Art.recolor looks for
    accents in the base colour, so it never takes one of these for the side's."""
    title, rgb, strength, *solid = GLOW[paint]
    roughness, metallic = solid or (0.5, 0.0)
    m = flat_material(title, rgb, glow=strength, roughness=roughness, metallic=metallic)
    if not solid:
        shader(m).inputs["Base Color"].default_value = (0.02, 0.02, 0.02, 1)
    return m


def shader(m):
    return next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")


def finish(name, shape, **look):
    """model_kit.finish, plus the glowing paints and the night (see the top of this file)."""
    names = list(GLOW)
    layer = shape.bm.faces.layers.int.new("glow")
    for f in shape.bm.faces:
        paint = PAINTS[f[shape.paint]] if f[shape.paint] < len(PAINTS) else None
        if paint in GLOW:
            f[layer] = names.index(paint) + 1
            f[shape.paint] = GOLD  # which keeps it out of the unwrap
    home = model_kit.finish(name, shape, **look)
    for o in home.objects:
        me = o.data
        glow = [0] * len(me.polygons)
        me.attributes["glow"].data.foreach_get("value", glow)
        me.attributes.remove(me.attributes["glow"])
        old = list(me.materials)
        slots = [glow_material(names[g - 1]) if g else old[p.material_index] for g, p in zip(glow, me.polygons)]
        me.materials.clear()
        for m in sorted(set(slots), key=lambda m: (not m.name.startswith(name), m.name)):  # the body first
            me.materials.append(m)
        for p, m in zip(me.polygons, slots):
            p.material_index = me.materials.find(m.name)
    if getattr(shape, "night", False):
        light(next(o for o in home.objects if not o.parent), shape.night, **look)
    return home


def light(o, night, texture=512, **_):
    """Lights a finished model for the night and bakes that. night True: it's only ever seen at night, so that is its
    body now. A number: it's seen by day as well, so its paint stays and it only glows with the night, that strongly."""
    whole = night is True
    k = 1.0 if whole else night
    texture = texture if whole else texture // 2
    scene = bpy.context.scene
    me = o.data
    body = me.materials[0]
    tree = body.node_tree
    day = next(n for n in tree.nodes if n.type == "TEX_IMAGE").image
    dusk = bpy.data.images.new("night", texture, texture, alpha=False)

    # What it's lit by: a cool moon, a violet one behind it, and the street, magenta from below.
    rig = []
    for turn, up, colour, power in ((-32, 38, (0.50, 0.72, 1.0), 1.15), (148, 24, (0.62, 0.40, 1.0), 0.75), (62, 30, (0.25, 0.70, 0.95), 0.45)):
        lamp = bpy.data.lights.new("moon", "SUN")
        lamp.energy, lamp.color, lamp.angle = power * k, colour, math.radians(24)
        rig.append(bpy.data.objects.new("moon", lamp))
        rig[-1].rotation_euler = (math.radians(90 - up), 0, math.radians(turn))
    lamp = bpy.data.lights.new("street", "AREA")
    lamp.shape, lamp.size, lamp.energy, lamp.color = "DISK", 0.36, 0.28 * k, (1.0, 0.16, 0.62)
    rig.append(bpy.data.objects.new("street", lamp))
    rig[-1].location, rig[-1].rotation_euler = (0, 0, min(v.co.z for v in me.vertices) - 0.012), (math.pi, 0, 0)
    for lamp in rig:
        scene.collection.objects.link(lamp)
    sky, before = bpy.data.worlds.new("night"), scene.world
    sky.use_nodes = True
    ground = next(n for n in sky.node_tree.nodes if n.type == "BACKGROUND")
    ground.inputs[0].default_value, ground.inputs[1].default_value = (0.20, 0.16, 0.42, 1), 0.25 * k
    scene.world = sky

    matte = bpy.data.materials.new("matte")
    matte.use_nodes = True
    t = matte.node_tree
    t.nodes.clear()
    s = model_kit.Nodes(t)
    out = t.nodes.new("ShaderNodeOutputMaterial")
    t.links.new(s.add("BsdfDiffuse", {"Color": s.add("TexImage", image=day)}), out.inputs[0])
    lamps = list(me.materials)[1:]
    strength = {}
    for m in [matte] + lamps:
        aim = m.node_tree.nodes.new("ShaderNodeTexImage")
        aim.image, aim.name, aim.select = dusk, "aim", True
        m.node_tree.nodes.active = aim
    ours = {v[0] for v in GLOW.values()}
    for m in lamps:  # brighter than they look, so they reach the walls; a side's colours don't, they change
        strength[m] = shader(m).inputs["Emission Strength"].default_value
        shader(m).inputs["Emission Strength"].default_value = strength[m] * 5 * k if m.name in ours else 0
    me.materials[0] = matte
    hidden = [x for x in scene.objects if x.type in ("MESH", "LIGHT") and x is not o and x not in rig and not x.hide_render]
    for x in hidden:
        x.hide_render = True
    select_only([o])
    scene.render.engine = "CYCLES"
    scene.cycles.device, scene.cycles.samples, scene.cycles.seed = "CPU", 160, 7
    scene.cycles.max_bounces = 3
    with window():
        bpy.ops.object.bake(type="COMBINED", margin=6, use_clear=True)
    for x in hidden:
        x.hide_render = False
    me.materials[0] = body
    for m in lamps:
        shader(m).inputs["Emission Strength"].default_value = strength[m]
        m.node_tree.nodes.remove(m.node_tree.nodes["aim"])
    bpy.data.materials.remove(matte)
    for lamp in rig:
        bpy.data.lights.remove(lamp.data)
    scene.world = before
    bpy.data.worlds.remove(sky)

    title = f"{o.name}_{'body' if whole else 'glow'}"
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, title + ".jpg")
        dusk.file_format = "JPEG"
        dusk.save(filepath=path, quality=86)
        bpy.data.images.remove(dusk)
        if whole:
            bpy.data.images.remove(day)
        lit = bpy.data.images.load(path, check_existing=False)
        lit.name = title
        lit.pack()
    lit.filepath_raw = lit.packed_files[0].filepath = f"//{title}.jpg"
    tex = next(n for n in tree.nodes if n.type == "TEX_IMAGE") if whole else tree.nodes.new("ShaderNodeTexImage")
    tex.image = lit
    tree.links.new(tex.outputs["Color"], shader(body).inputs["Emission Color"])
    shader(body).inputs["Emission Strength"].default_value = 1.0


# MARK: Pieces

def square(w, cut=0.0, d=None):
    """The outline of a block w wide (and d deep), its corners cut off."""
    a, b = w / 2, (d or w) / 2
    if not cut:
        return [(-a, -b), (a, -b), (a, b), (-a, b)]
    return [(-a + cut, -b), (a - cut, -b), (a, -b + cut), (a, b - cut), (a - cut, b), (-a + cut, b), (-a, b - cut), (-a, -b + cut)]


def main_side(f):
    """The four broad sides of a block, for insets: not its cut corners, its top or its foot."""
    return max(abs(f.normal.x), abs(f.normal.y)) > 0.95


def add_faces(s, faces, paint, shade=None):
    """Open faces, [[(x, y, z)]], each counter-clockwise from the side you see: for what lies against a wall."""
    t = bmesh.new()
    paint_l = t.faces.layers.int.new("paint")
    wear_l = t.faces.layers.float.new("wear")
    for f in faces:
        t.faces.new([t.verts.new(v) for v in f])[paint_l] = model_kit.code(paint)
    s.take(t, paint_l, wear_l, shade=shade)


def decal(s, outlines, paint, z=0.12):
    """Flat shapes [(x, y)] just off a wall, facing you, in a FRONT frame."""
    flat = []
    for o in outlines:
        turn = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(o, o[1:] + o[:1]))
        flat.append([(x, y, z) for x, y in (o if turn > 0 else o[::-1])])
    add_faces(s, flat, paint, shade=1)


def panes(s, rects, paint, z=0.12):
    """Windows: rectangles (x0, y0, x1, y1), the way decal draws them."""
    decal(s, [[(a, b), (c, b), (c, d), (a, d)] for a, b, c, d in rects], paint, z)


def rails(s, rects, proud, paint):
    """Bars standing proud of a wall in a FRONT frame, over rectangles. Their ends meet something, so they have none."""
    faces = []
    for a, b, c, d in rects:
        faces.append([(a, b, proud), (c, b, proud), (c, d, proud), (a, d, proud)])
        if c - a > d - b:
            faces += [[(a, d, proud), (c, d, proud), (c, d, 0), (a, d, 0)], [(a, b, 0), (c, b, 0), (c, b, proud), (a, b, proud)]]
        else:
            faces += [[(c, b, proud), (c, b, 0), (c, d, 0), (c, d, proud)], [(a, b, 0), (a, b, proud), (a, d, proud), (a, d, 0)]]
    add_faces(s, faces, paint)


def bay(s, w, h, cols, rows, pick, post=1.6, sill=1.8, proud=1.2, stand=2.0, paint="wall", posts="trim"):
    """A window bay in a FRONT frame, its foot at the origin: a grid of sills and posts standing off the glass, and
    the panes behind it. pick(col, row) says how one is lit: None, a paint, or [(paint, from, to)] up its height."""
    cw, rh = w / cols, h / rows
    lit = {}
    for r in range(rows):
        for c in range(cols):
            got = pick(c, r) or []
            for colour, lo, hi in [(got, 0, 1)] if isinstance(got, str) else got:
                foot, tall = r * rh + sill * 0.45, rh - sill * 0.9
                lit.setdefault(colour, []).append((-w / 2 + c * cw + post * 0.45, foot + lo * tall, -w / 2 + (c + 1) * cw - post * 0.45, foot + hi * tall))
    for colour, rects in lit.items():
        panes(s, rects, colour)
    rails(s, [(-w / 2, r * rh - sill / 2, w / 2, r * rh + sill / 2) for r in range(1, rows)], proud, paint)
    rails(s, [(-w / 2 + c * cw - post / 2, 0, -w / 2 + c * cw + post / 2, h) for c in range(1, cols)], stand, posts)


def stroke(x0, y0, x1, y1, w=0.16):
    """A straight brush stroke, w wide, squared off at its ends."""
    d = math.hypot(x1 - x0, y1 - y0)
    nx, ny = -(y1 - y0) / d * w / 2, (x1 - x0) / d * w / 2
    return [(x0 - nx, y0 - ny), (x1 - nx, y1 - ny), (x1 + nx, y1 + ny), (x0 + nx, y0 + ny)]


def blob(x, y, r, n=6, turn=0.0):
    return [(x + r * math.cos(2 * math.pi * i / n + turn), y + r * math.sin(2 * math.pi * i / n + turn)) for i in range(n)]


# Who's home: silhouettes a unit tall, standing on a window's sill.
SITTERS = {
    "robot": [[(-0.44, 0), (0.44, 0), (0.36, 0.30), (-0.36, 0.30)], [(-0.10, 0.28), (0.10, 0.28), (0.10, 0.42), (-0.10, 0.42)],
              [(-0.24, 0.40), (0.24, 0.40), (0.33, 0.49), (0.33, 0.74), (0.24, 0.83), (-0.24, 0.83), (-0.33, 0.74), (-0.33, 0.49)],
              stroke(0.16, 0.82, 0.16, 0.98, 0.06)],
    "cat": [[(-0.24, 0), (0.24, 0), (0.17, 0.34), (-0.15, 0.36)], [(-0.27, 0.36), (-0.18, 0.28), (0.12, 0.28), (0.21, 0.36), (0.21, 0.66), (0.08, 0.53), (-0.14, 0.53), (-0.27, 0.66)],
            stroke(0.20, 0.05, 0.46, 0.12, 0.09), stroke(0.44, 0.08, 0.44, 0.40, 0.09)],
    "plant": [[(-0.17, 0), (0.17, 0), (0.23, 0.26), (-0.23, 0.26)], [(-0.02, 0.24), (0.08, 0.60), (0.0, 0.98), (-0.12, 0.60)],
              [(-0.06, 0.24), (-0.16, 0.60), (-0.44, 0.76), (-0.32, 0.44)], [(0.06, 0.24), (0.32, 0.40), (0.46, 0.68), (0.16, 0.54)]],
}


def sitter(s, who, size, x, y, z, eyes="cyan"):
    """Somebody at a lit window in a FRONT frame: a dark shape, a robot's eyes lit."""
    decal(s, [[(x + a * size, y + b * size) for a, b in o] for o in SITTERS[who]], "deep", z)
    if who == "robot":
        decal(s, [[(x + a * size, y + b * size) for a, b in stroke(k * 0.14, 0.55, k * 0.14, 0.69, 0.11)] for k in (-1, 1)], eyes, z + 0.1)


def dock(s, w, h, d, light="warm", car="trim"):
    """A garage for a hover car, hung on a wall in a FRONT frame: an armoured mouth, a lit back wall, someone's car."""
    s.box(w, h, d, "trim", bevel=0.7, inset=[(facing((0, 0, 1)), 1.3, -(d - 0.9), "deep")])
    panes(s, [(-w / 2 + 2.0, -h / 2 + 2.6, w / 2 - 2.0, h / 2 - 1.8)], light, 1.05)
    if car:
        with s.at(0, -h / 2 + 1.5, d * 0.55), s.frame((1, 0, 0), (0, 0, -1), (0, 1, 0)):
            parked(s, w * 0.46, car)


def parked(s, w, paint):
    """A hover car too far off to need more than a wedge, a canopy and tail lights. Its nose points to -Y."""
    s.box(w, w * 1.9, w * 0.36, paint, top=(0.86, 0.80, 0, w * 0.10), bevel=0)
    with s.at(0, w * 0.18, w * 0.34):
        s.box(w * 0.66, w * 0.95, w * 0.26, "pane", top=(0.7, 0.5, 0, w * 0.10), bevel=0)
    with s.at(0, w * 0.95, w * 0.12), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
        panes(s, [(-w * 0.44, 0, -w * 0.12, w * 0.14), (w * 0.12, 0, w * 0.44, w * 0.14)], "magenta", 0.05)


def tank(s, r, h, paint="plum"):
    """A water tank on four legs."""
    for _ in s.around(4, start=45):
        with s.at(r * 0.72):
            s.box(r * 0.22, r * 0.22, h * 0.34, "deep", bevel=0)
    with s.at(z=h * 0.3):
        s.lathe([(r, 0), (r, h * 0.16), (r * 1.06, h * 0.17), (r * 1.06, h * 0.26), (r, h * 0.27), (r, h * 0.48), (0, h * 0.70)], 8,
                [paint, "trim", "trim", "trim", paint, "trim"], turn=22.5, bevel=0, curved=False)


# MARK: The towers

def spire():
    """The tallest: three setbacks between flying buttresses, and a lit lantern held in four claws."""
    s = Shape(31)
    s.night = True
    rng = random.Random(7)

    def pick(c, r):
        k = rng.random()
        return "cyan" if k < 0.42 else "magenta" if k < 0.54 else [("cyan", 0.45, 1), ("magenta", 0, 0.38)] if k < 0.62 else None

    # The foot: a podium with a lit doorway on every side.
    s.extrude(square(44, 6), 5, "trim", bevel=1.0)
    with s.at(z=5):
        s.extrude(square(39.5, 6), 27, "wall", top=0.95, bevel=1.0)
    for _ in s.around(4):
        with s.at(0, -19.0, 5), s.frame(*FRONT):
            with s.at(0, 9):
                s.box(17, 18, 2.4, "trim", bevel=0)
            panes(s, [(-5.6, 0, -0.5, 14.5), (0.5, 0, 5.6, 14.5)], "warm", 2.55)
    with s.at(z=32):
        s.extrude(square(43, 7), 3.4, "trim", bevel=0.9, foot=True)

    # The shaft, a deep bay of windows in each side.
    with s.at(z=35):
        s.extrude(square(35, 5), 92, "wall", bevel=1.0, inset=[(main_side, 2.0, -1.6, "pane")])
    for _ in s.around(4):
        with s.at(0, -15.9, 37), s.frame(*FRONT):
            bay(s, 21, 88, 3, 11, pick, stand=3.2)
    for _ in s.around(4, start=45):  # buttresses up its corners
        with s.at(0, 2.6), s.frame(*FRONT):
            s.extrude([(17, 0), (30.2, 0), (30.4, 30), (27.2, 58), (24.4, 100), (24.4, 136), (21.6, 139), (17, 126)], 5.2, "trim", bevel=0.9, foot=True)
        s.bar((30.4, 0, 34), (27.5, 0, 57), 1.8, 1.0, "cyan", up=(1, 0, 0.1), sink=0.4, bevel=0)
    with s.at(z=127):
        s.extrude(square(37, 6), 3.0, "trim", bevel=0.8, foot=True)

    # Second stage: big panes, and a blade up the middle of each side with a line of light on it.
    with s.at(z=130):
        s.extrude(square(27.5, 4), 46, "wall", bevel=0.9, inset=[(main_side, 1.7, -1.4, "pane")])
    for _ in s.around(4):
        with s.at(0, -12.35, 132), s.frame(*FRONT):
            bay(s, 16, 42, 2, 6, pick, post=2.6)
        with s.at(0, -11.0, 120), s.frame(*FRONT):
            with s.at(0, 34):
                s.box(2.6, 68, 7.2, "trim", top=(1, 0.88, 0, -4), bevel=0.6)
            with s.at(0, 30, 7.0):
                s.box(1.0, 50, 0.6, "magenta", bevel=0)
    with s.at(z=176):
        s.extrude(square(28.5, 5), 2.8, "trim", bevel=0.7, foot=True)

    # The lantern, all lit, and four claws round it.
    with s.at(z=178.8):
        s.extrude(square(18, 3), 22, "deep", bevel=0.6)
    for _ in s.around(4):
        with s.at(0, -9.0, 180.4), s.frame(*FRONT):
            bay(s, 12.6, 18.6, 3, 2, lambda c, r: "cyan", post=1.2, sill=1.2, stand=1.2)
    with s.at(z=200.8):
        s.extrude(square(20.5, 4), 3.2, "trim", bevel=0.7, foot=True)
    with s.at(z=204):
        s.extrude(square(15, 3), 6, "wall", top=0.8, bevel=0.6)
    with s.at(z=210):
        s.extrude(square(9.5, 2), 5.5, "trim", top=0.7, bevel=0.5)
    for _ in s.around(4, start=45):
        with s.at(0, 1.7), s.frame(*FRONT):
            s.extrude([(15.4, 168), (19.4, 172), (20.0, 186), (17.8, 204), (13.4, 221), (14.0, 204), (15.4, 188)], 3.4, "trim", bevel=0.6, foot=True)
        s.bar((20.1, 0, 184), (18.0, 0, 203), 1.2, 0.8, "magenta", up=(1, 0, 0.1), sink=0.3, bevel=0)

    # The mast.
    with s.at(z=215):
        s.lathe([(2.6, 0), (2.2, 9), (1.3, 10), (1.1, 21), (0.6, 21.5), (0.35, 35)], 6, "trim", bevel=0, curved=False)
        for z, r in ((6.5, 3.4), (12.5, 2.3), (17.0, 1.9)):
            with s.at(z=z):
                s.prism(6, r, 1.3, "magenta" if z < 7 else "wall", bevel=0)
    return s, dict(texture=1024, ao=12.0, roughness=0.75, metallic=0.0)


def twins():
    """Two slabs leaning their roofs away from each other, a lift shaft in the gap between them, bridges across it,
    garages for hover cars in their ends and a tall sign front and back."""
    s = Shape(32)
    s.night = True
    rng = random.Random(12)
    s.extrude(square(47, 6), 5, "trim", bevel=1.0)
    with s.at(z=5):
        s.extrude(square(43, 5), 25, "plum", top=0.96, bevel=1.0)
    for _ in s.around(4):
        with s.at(0, -21.0, 5), s.frame(*FRONT):
            with s.at(0, 8):
                s.box(24, 16, 2.4, "trim", bevel=0.8)
            panes(s, [(-9.6, 1, -3.6, 12.5), (-3.0, 1, 3.0, 12.5), (3.6, 1, 9.6, 12.5)], "warm", 2.55)
    with s.at(z=30):
        s.extrude(square(46, 6), 3.4, "trim", bevel=0.9, foot=True)

    # The slabs. Their flanks are ribbons of glass between deep ledges.
    for side, inner, outer in ((-1, 212, 192), (1, 184, 164)):
        with s.at(scale=(side, 1, 1)):
            with s.at(0, 19.5), s.frame(*FRONT):
                s.extrude([(4.0, 32), (21.5, 32), (21.5, outer), (19.5, outer + 2.4), (4.0, inner)], 39, "plum", bevel=1.1,
                          inset=[(facing((1, 0, 0)), 2.6, -1.5, "pane"), (facing((0.72, 0.69, 0), 0.9), 2.4, -1.0, "pane")])
            rows = 13 if side < 0 else 11
            tall = (outer - 32 - 5.2) / rows
            with s.at(20.0, 0, 34.6), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                for r in range(rows):
                    x, end = -16.4, 16.4
                    while x < end - 3:
                        run = min(rng.choice((4.2, 8.0, 12.0, 16.0)), end - x)
                        paint = rng.choice(("magenta", "magenta", "cyan", None, None))
                        if paint:
                            panes(s, [(x, r * tall + 3.6, x + run - 0.9, (r + 1) * tall - 0.4)], paint)
                        x += run
                    with s.at(0, r * tall + 1.6):
                        s.box(34.4, 3.8, 2.6, "trim" if r % 4 == 0 else "plum", bevel=0)
                for x in (-8.2, 8.2):
                    with s.at(x, rows * tall / 2):
                        s.box(1.5, rows * tall, 1.9, "plum", bevel=0)
            # A skylight in the roof.
            slope = math.degrees(math.atan2(inner - outer - 2.4, 15.5))
            with s.at(11.75, 0, (inner + outer + 2.4) / 2 - 0.72, roll=slope):
                for y in (-10.6, 0, 10.6):
                    with s.at(0, y):
                        panes(s, [(-7.4, -4.6, 7.4, 4.6)], "cyan" if side < 0 else "magenta", 0.1)
            # The ends: garages, and windows in pairs.
            for face, docks in ((0, (56, 132) if side < 0 else (88, 148)), (180, (96, 172) if side < 0 else (60, 124))):
                with s.at(yaw=0), s.at(scale=(1, 1 if face == 0 else -1, 1)), s.at(12.7, -19.5, 0), s.frame(*FRONT):
                    for z in docks:
                        with s.at(0, z):
                            dock(s, 13.5, 10.5, 5.4, light="warm")
                    lit, dark = {}, []
                    for r in range(int((outer - 44) / 8.4)):
                        z = 40 + r * 8.4
                        if any(abs(z + 2.8 - q) < 9.6 for q in docks):
                            continue
                        for x in (-3.5, 3.5):
                            k = rng.random()
                            box = (x - 2.5, z, x + 2.5, z + 5.6)
                            (lit.setdefault("magenta" if k < 0.3 else "cyan", []) if k < 0.55 else dark).append(box)
                    for paint, boxes in lit.items():
                        panes(s, boxes, paint)
                    panes(s, dark, "pane")

    # The gap: a shaft with a lift in it, tied across by bridges.
    with s.at(z=30):
        s.box(9, 27, 176, "deep", bevel=0)
    for yaw in (0, 180):
        with s.at(yaw=yaw), s.at(0, -13.5), s.frame(*FRONT):
            with s.at(0, 118):
                s.box(1.6, 168, 0.8, "magenta", bevel=0)
            for r in range(9):
                with s.at(0, 44 + r * 19):
                    s.box(8.4, 1.8, 1.8, "trim", bevel=0)
            with s.at(0, 100 if yaw else 146, 0.4):
                s.box(6.0, 8.0, 3.6, "trim", bevel=0.5)
                panes(s, [(-2.0, -2.6, 2.0, 2.6)], "warm", 3.7)
    for z in (74, 118, 158):
        with s.at(0, 0, z):
            s.box(12, 34, 8.5, "trim", bevel=0.8, foot=True)
            for yaw in (0, 180):
                with s.at(yaw=yaw), s.at(0, -17), s.frame(*FRONT):
                    panes(s, [(-3.4, 2.6, 3.4, 6.2)], "cyan")
    # Over the shaft: the winding house and its aerials.
    with s.at(0, 0, 200):
        s.box(12, 24, 13, "trim", top=(0.8, 0.86, 0, 0), bevel=0.9, foot=True)
        for y, h in ((-6, 17), (5, 11)):
            with s.at(0, y, 12):
                s.lathe([(1.5, 0), (1.2, h * 0.5), (0.5, h * 0.52), (0.4, h)], 6, "trim", bevel=0, curved=False)
                with s.at(z=h * 0.5):
                    s.prism(6, 1.9, 1.3, "magenta", bevel=0)
    return s, dict(texture=1024, ao=12.0, roughness=0.75, metallic=0.0)


def globe():
    """A drum with landing decks round it, windows winding up it, and a ringed globe for a crown."""
    s = Shape(33)
    s.night = True
    rng = random.Random(5)
    s.extrude(square(43, 9), 4.5, "trim", bevel=1.0)
    with s.at(z=4.5):
        s.extrude(square(38, 9), 20, "teal", top=0.88, bevel=1.0)
    for _ in s.around(4):
        with s.at(0, -18.2, 4.5), s.frame(*FRONT):
            with s.at(0, 7):
                s.box(17, 14, 2.6, "trim", bevel=0.8)
            panes(s, [(-6.0, 0.5, 6.0, 10.5)], "warm", 2.7)
    n, r = 12, 15.2
    flat, wide = r * math.cos(math.pi / n), 2 * r * math.sin(math.pi / n)
    with s.at(z=22):
        s.prism(n, r, 128, "teal", bevel=0, curved=False, sharp=20)
    rows, foot, pitch = 13, 28.0, 9.2
    for i in s.around(n, start=180 / n):
        with s.at(flat, 0, 0), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
            groups = {}
            for k in range(rows):
                turn = (k + i) % n
                paint = "cyan" if turn < 4 else "warm" if turn == 4 and rng.random() < 0.7 else "magenta" if turn == 8 and rng.random() < 0.8 else "pane"
                groups.setdefault(paint, []).append((-wide / 2 + 1.5, foot + k * pitch, wide / 2 - 1.5, foot + k * pitch + 6.6))
            for paint, boxes in groups.items():
                panes(s, boxes, paint)
    for i in s.around(n):
        if i % 2 == 0:
            with s.at(r - 0.4, 0, 22):
                s.box(3.0, 2.6, 130, "trim", bevel=0)

    # Landing decks: a lit rim, brackets underneath, a car or two at rest.
    for z, start, cars in ((66, 20, (60, 170)), (112, 200, (250, 330))):
        with s.at(z=z):
            s.ring(14, 13.5, 21.6, 3.6, "trim", start=start, sweep=265, bevel=0.7, foot=True, curved=False, sharp=40)
            with s.at(z=1.1):
                s.ring(14, 21.0, 22.0, 1.4, "cyan", start=start + 2, sweep=261, bevel=0)
            for k in range(5):
                with s.at(yaw=start + 20 + 56 * k), s.at(0, 1.1), s.frame(*FRONT):
                    s.extrude([(13, 0.6), (20.4, 0.6), (13.4, -9)], 2.2, "teal", bevel=0)
            for a in cars:
                with s.at(yaw=a), s.at(17.8, 0, 3.7):
                    parked(s, 4.6, "trim")

    # The head: a flared gallery of windows, and the globe on it. The collar hides where it meets the shaft.
    with s.at(z=146.4):
        s.prism(12, 18.2, 3.2, "trim", turn=15, bevel=0.7, foot=True, curved=False, sharp=40)
    with s.at(z=148):
        s.lathe([(15.0, 0), (21.0, 8.0), (21.8, 9.4), (21.8, 11.0), (19.8, 11.4), (19.8, 23.0), (22.0, 23.4), (22.0, 26.0), (13.0, 31.0), (9.0, 31.4)], 12,
                ["trim", "trim", "trim", "trim", "pane", "trim", "trim", "teal", "teal"], turn=15, bevel=0, curved=False)
    for i in s.around(12):
        with s.at(19.8 * math.cos(math.pi / 12), 0, 159.4), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
            panes(s, [(-4.0, 1.2, 4.0, 10.6)], "warm" if i % 4 else "magenta", 0.2)
            with s.at(5.12, 5.9):
                s.box(1.7, 12, 1.6, "trim", bevel=0)
    with s.at(z=190):
        ball = [(11.0 * math.cos(math.radians(a)), 11.0 * math.sin(math.radians(a))) for a in (-75, -45, -18, -10, 10, 18, 45, 75)]
        s.lathe(ball, 12, ["plum", "plum", "trim", "magenta", "trim", "plum", "plum"], bevel=0)
        with s.at(pitch=18, roll=10), s.at(z=-0.8):
            s.ring(20, 14.6, 18.6, 1.6, "trim", bevel=0)
            with s.at(z=0.4):
                s.ring(20, 18.2, 19.2, 0.8, "cyan", bevel=0)
        with s.at(z=10):
            s.lathe([(2.4, 0), (1.6, 3), (0.5, 3.4), (0.35, 12)], 6, "trim", bevel=0, curved=False)
    return s, dict(texture=1024, ao=12.0, roughness=0.75, metallic=0.0)


def capsules():
    """Homes plugged into a mast, no two alike, under a penthouse shaped like a robot's head."""
    s = Shape(34)
    s.night = True
    rng = random.Random(21)
    s.extrude(square(40, 5), 4.5, "trim", bevel=1.0)
    with s.at(z=4.5):
        s.box(24, 24, 140, "deep", bevel=0)
    paints = ["wall", "plum", "teal", "trim", "wall", "plum"]
    level = 16.4
    for k in range(8):
        for q in s.around(4):
            # Each side of a floor is either two homes side by side or one wide one.
            plan = ((-9.2, 15.6), (8.4, 17.2)) if (k + q) % 3 else ((0, 26.0),)
            for j, (x, w) in enumerate(plan):
                if len(plan) == 2 and rng.random() < 0.12:
                    continue
                out, tall = rng.uniform(0, 2.4), level - 2.2
                with s.at(x, -11.0, 5.5 + k * level), s.frame(*FRONT):
                    with s.at(0, tall / 2):
                        s.box(w, tall, 7.4 + out, rng.choice(paints), bevel=1.3, segments=1)
                        paint = rng.choice(("cyan", "cyan", "magenta", "warm", "pane"))
                        z = 7.4 + out
                        hw, hh = w / 2 - 3.0, tall / 2 - 2.6
                        c = 1.6
                        window = [(-hw + c, -hh), (hw - c, -hh), (hw, -hh + c), (hw, hh - c), (hw - c, hh), (-hw + c, hh), (-hw, hh - c), (-hw, -hh + c)]
                        decal(s, [[(x * 1.14, y * 1.2) for x, y in window]], "trim", z + 0.15)
                        decal(s, [window], paint, z + 0.3)
    top = 5.5 + 8 * level
    with s.at(z=top):
        s.box(30, 30, 3, "trim", bevel=0.8, foot=True)

    # The head: black glass faces front and back, an ear each side.
    with s.at(z=top + 3):
        s.box(33, 27, 25, "wall", top=0.94, bevel=2.6, segments=2, foot=True)
        for yaw in (0, 180):
            with s.at(yaw=yaw), s.at(0, -13.0, 12.4, pitch=-2), s.frame(*FRONT):
                s.box(27, 17.4, 1.6, "pane", bevel=0.8)
                for x in (-6.2, 6.2):
                    decal(s, [blob(x, 1.4, 3.6, 8, math.pi / 8)], "cyan", 1.75)
                decal(s, [stroke(-4, -5.2, 4, -5.2, 1.3)], "magenta", 1.75)
        for side in (-1, 1):
            with s.at(side * 16, 0, 12.5), s.frame((0, side, 0), (0, 0, 1), (side, 0, 0)):
                s.prism(10, 7.0, 3.0, "trim", bevel=0.7)
                with s.at(z=3.0):
                    s.prism(10, 4.0, 0.6, "magenta", bevel=0)
        with s.at(-8, 3, 24.5):
            s.lathe([(1.8, 0), (1.4, 5), (0.6, 5.4), (0.5, 14), (1.7, 14.6), (1.7, 16.4), (0, 17)], 6, ["trim", "trim", "trim", "magenta", "magenta", "magenta"],
                    bevel=0, curved=False)
        with s.at(8, 2, 24):
            tank(s, 4.6, 13)
    return s, dict(texture=1024, ao=10.0, roughness=0.75, metallic=0.0)


def gate():
    """A tapering block in a harness of braces, with a square hole through its top, where the cars fly in."""
    s = Shape(35)
    s.night = True
    rng = random.Random(3)
    s.extrude(square(44, 5), 5, "trim", bevel=1.0)

    def half(z):
        """Half its width at a height."""
        return 20.0 - 7.0 * (z - 5) / 190

    def leg(z0, z1, x0, x1, paint="wall", **kw):
        """A piece of the block between two heights, from share x0 to x1 of its width."""
        a, b = half(z0), half(z1)
        s.solid([(x0 * a, -a, z0), (x1 * a, -a, z0), (x1 * a, a, z0), (x0 * a, a, z0), (x0 * b, -b, z1), (x1 * b, -b, z1), (x1 * b, b, z1), (x0 * b, b, z1)],
                [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)], paint, bevel=1.0, **kw)

    leg(4, 132, -1, 1)
    leg(130, 172, -1, -0.52)
    leg(130, 172, 0.52, 1)
    leg(170, 184, -1, 1)
    leg(182, 215, -1, -0.45)
    leg(182, 202, 0.45, 1)
    for q in s.around(4):
        # A grid of small square windows, thinning out toward the top.
        lean = math.degrees(math.atan2(7.0, 190))
        with s.at(0, -half(8), 8, pitch=-lean), s.frame(*FRONT):
            groups = {}
            for r in range(13):
                a = half(8 + r * 9.4) - 3.4
                for c in range(5):
                    x = (c - 2) / 2.5 * a
                    k = rng.random()
                    paint = "cyan" if k < 0.5 - r * 0.02 else "magenta" if k < 0.62 else "pane"
                    groups.setdefault(paint, []).append((x - 2.4, 4 + r * 9.4, x + 2.4, 4 + r * 9.4 + 6.4))
            for paint, boxes in groups.items():
                panes(s, boxes, paint)
            for z0, z1 in ((0, 41), (41, 82), (82, 122)):
                a, b = half(8 + z0) - 1.2, half(8 + z1) - 1.2
                for d in (-1, 1):
                    s.bar((-a * d, z0 + 0.5, 0.6), (b * d, z1 - 0.5, 0.6), 3.4, 2.6, "trim", up=(0, 0, 1), bevel=0)
                with s.at(0, z1):
                    s.box(2 * b + 4.4, 4.0, 3.2, "trim", bevel=0.6)

            # Over the braces: windows up its posts and across the lintel, and a line of light down each side of the way through.
            groups = {}
            top = 202 if q == 1 else 215

            def flat(x, z, w=4.6, h=6.0):
                k = rng.random()
                groups.setdefault("cyan" if k < 0.34 else "magenta" if k < 0.50 else "pane", []).append((x - w / 2, z - 8, x + w / 2, z - 8 + h))
            for z in (137.5, 146, 154.5, 163, 187, 195.4, 203.8):
                for x in (-0.68, -0.23, 0.23, 0.68) if q % 2 else (-0.76, 0.76):
                    if z + 6 < (top if q % 2 else 215 if (x < 0) == (q == 0) else 202) - 2:
                        flat(x * half(z), z)
            for x in (-0.76, -0.38, 0, 0.38, 0.76):
                flat(x * half(177), 174)
            for paint, boxes in groups.items():
                panes(s, boxes, paint)
            if q % 2 == 0:
                for d in (-1, 1):
                    a, b = 0.52 * half(134), 0.52 * half(169)
                    decal(s, [[(d * (a + 0.4), 126), (d * (a + 1.7), 126), (d * (b + 1.7), 161), (d * (b + 0.4), 161)]], "cyan", 0.2)
    for z, x0, x1 in ((169.4, -1, 1), (200, 0.45, 1), (213, -1, -0.45)):  # ledges
        a = half(z) + 0.9
        with s.at((x0 + x1) / 2 * a, 0, z):
            s.box((x1 - x0) * a + (0 if x0 == -1 and x1 == 1 else 0.9), 2 * a, 2.8, "trim", bevel=0.6, foot=True)
    for x, z in ((-9.6, 215.4), (9.8, 202.4)):  # beacons
        with s.at(x, 0, z):
            s.lathe([(1.7, 0), (1.3, 3.4), (0.6, 3.8), (0.6, 8.0), (1.7, 8.6), (1.7, 10.6), (0, 11.4)], 6, ["trim", "trim", "trim", "magenta", "magenta", "magenta"], bevel=0, curved=False)
    with s.at(0, -2.0, 146):  # a cab on its way through
        parked(s, 8.0, "cab")
    return s, dict(texture=1024, ao=12.0, roughness=0.75, metallic=0.0)


# MARK: On your roof

RIGHT = ((0, 1, 0), (0, 0, 1), (1, 0, 0))
BACK = ((-1, 0, 0), (0, 0, 1), (0, 1, 0))
add_paints({"cab": ((0.74, 0.35, 0.03), 0.6), "rust": ((0.42, 0.115, 0.055), 0.6)}, {})


def stripes(s, x0, x1, y0, y1, n, paint="deep", z=0.12):
    """Warning stripes: n slanted bars across a strip of a FRONT frame."""
    step = (x1 - x0) / n
    lean = (y1 - y0) * 0.8
    decal(s, [[(x0 + i * step, y0), (x0 + (i + 0.5) * step, y0), (min(x0 + (i + 0.5) * step + lean, x1), y1), (min(x0 + i * step + lean, x1), y1)]
              for i in range(n)], paint, z)


def fan(s, n=14, bevel=0.45):
    """A big fan in a wall, in a FRONT frame, 15 mm across: coils glowing behind the blades, a guard over them."""
    s.ring(n, 5.7, 7.4, 3.4, "trim", top0=6.0, top1=6.9, bevel=bevel)
    s.prism(n, 5.8, 0.3, "deep", bevel=0)
    panes(s, [(-math.sqrt(5.2 ** 2 - y * y), y - 0.5, math.sqrt(5.2 ** 2 - y * y), y + 0.5) for y in (-3.3, -1.1, 1.1, 3.3)], "warm", 0.45)
    for _ in s.around(5, start=20):
        with s.at(3.2, 0, 1.0, pitch=28):
            s.box(4.8, 3.0, 0.5, "deep", top=(1, 0.8, 0, 0), bevel=0)
    s.prism(8, 1.7, 2.6, "trim", top=0.7, bevel=min(bevel, 0.35))
    for yaw in (0, 90):
        with s.at(0, 0, 3.0, yaw=yaw + 45):
            s.box(12.6, 0.6, 0.6, "trim", bevel=0)


def air_con():
    """A cooling unit: a big fan turning in front of its hot coils, louvres, a cowl on top and hoses down to the roof."""
    s = Shape(41)
    s.night = True
    for x in (-11.5, 11.5):
        with s.at(x):
            s.box(4.4, 25, 2.6, "deep", bevel=0)
    with s.at(z=2.2):
        s.extrude(square(33, 2.6, 20), 14.2, "trim", bevel=1.0, foot=True)
    with s.at(z=15.4):
        s.extrude(square(35, 3.4, 22), 2.8, "wall", bevel=0.9, foot=True)
    with s.at(0, -10.2, 4.0), s.frame(*FRONT):  # a kick plate with stripes on it
        s.box(31, 3.0, 0.9, "hazard", bevel=0.3)
        stripes(s, -15.0, 14.6, -1.2, 1.2, 9, z=1.0)

    with s.at(-5.6, -9.9, 10.2), s.frame(*FRONT):
        fan(s)

    # The other half of its front: louvres over a panel of lamps.
    with s.at(9.4, -9.9, 11.6):
        s.vent(8.6, 4.8, 3, depth=1.2, frame="wall", blade="trim", rim=0.8)
    with s.at(9.4, -10.0, 7.0), s.frame(*FRONT):
        s.box(10.0, 2.5, 0.9, "deep", bevel=0.3)
        panes(s, [(-4.0, -0.5, 1.2, 0.5)], "cyan", 1.02)
        panes(s, [(2.0, -0.5, 3.0, 0.5)], "magenta", 1.02)

    # Louvres on one flank and behind; hoses out of the other.
    with s.at(yaw=-90), s.at(0, -16.4, 9.6):
        s.vent(12, 7.6, 3, depth=1.2, frame="wall", blade="trim", rim=0.9)
    with s.at(yaw=180), s.at(0, -9.9, 9.6):
        s.vent(20, 7.6, 3, depth=1.2, frame="wall", blade="trim", rim=0.9)
    with s.at(16.2, 0, 11.4), s.frame(*RIGHT):
        s.box(12.5, 5.2, 1.4, "wall", bevel=0.4)
    for y, r, paint in ((-3.2, 1.35, "copper"), (3.0, 1.7, "deep")):
        s.tube([(15.8, y, 11.4), (18.6, y, 11.2), (20.0, y * 1.1, 8.0), (20.2, y * 1.2, 3.6), (20.2, y * 1.2, 0)], r, paint, sides=7, smooth=2)
        with s.at(20.2, y * 1.2):
            s.prism(7, r + 1.2, 1.2, "trim", bevel=0.25)

    # The cowl on top.
    with s.at(6.6, 1.0, 18.0):
        s.lathe([(4.6, 0), (4.2, 1.3), (5.8, 1.5), (5.8, 2.4), (3.4, 4.0)], 12, ["trim", "cyan", "wall", "wall"], bevel=0)
    with s.at(-7.6, 1.0, 18.0):
        s.box(13.5, 12, 1.6, "trim", top=(0.92, 0.9, 0, 0), bevel=0.5)
        for x in (-3.6, 0, 3.6):
            with s.at(x, 0, 1.4):
                s.box(1.7, 8.4, 0.5, "deep", bevel=0)
    return s, dict(texture=512, ao=9.0, roughness=0.7, metallic=0.0)


def pipes():
    """A run of pipes across the roof: a fat main with a sight glass full of light, a feed beside it, and a manifold
    with two valve wheels where they meet."""
    s = Shape(42)
    s.night = True
    for x in (-19.5, -4.6):  # the saddles they lie in
        with s.at(x, -0.6):
            s.box(4.2, 18, 3.4, "trim", bevel=0.7)

    # The main: flanges, the lit glass in its cage, an elbow down into the roof (a little thinner, so that it slips inside).
    with s.at(-18.6, 3.6, 7.6), s.frame(*RIGHT):
        s.lathe([(4.3, 0), (4.3, 5.0), (5.2, 5.2), (5.2, 7.0), (3.3, 7.2), (3.3, 15.4), (5.2, 15.6), (5.2, 17.4), (4.3, 17.6), (4.3, 25)], 10,
                ["wall", "trim", "trim", "trim", "cyan", "trim", "trim", "trim", "wall"], bevel=0)
        for _ in s.around(4, start=45):
            with s.at(4.0, 0, 6.6):
                s.box(1.0, 1.0, 9.6, "trim", bevel=0)
    s.tube([(-17.8, 3.6, 7.6), (-20.4, 3.6, 7.6), (-22.0, 3.6, 6.0), (-22.0, 3.6, 0.4)], 4.0, "wall", sides=10, smooth=2)
    with s.at(-22.0, 3.6):
        s.prism(10, 5.4, 1.6, "trim", bevel=0.35)

    # The feed, banded.
    with s.at(-19.4, -5.4, 6.0), s.frame(*RIGHT):
        s.lathe([(2.75, 0), (2.75, 5.2), (2.9, 5.2), (2.9, 7.2), (2.75, 7.2), (2.75, 11.4), (3.6, 11.5), (3.6, 13.1), (2.75, 13.2), (2.75, 26)], 8,
                ["hazard", "deep", "deep", "deep", "hazard", "trim", "trim", "trim", "hazard"], bevel=0)
    s.tube([(-18.8, -5.4, 6.0), (-21.0, -5.4, 6.0), (-22.4, -5.4, 4.6), (-22.4, -5.4, 0.4)], 2.5, "hazard", sides=8, smooth=2)
    with s.at(-22.4, -5.4):
        s.prism(8, 3.7, 1.4, "trim", bevel=0.3)

    # The manifold: gauges on its face, two wheels on top, two legs down the far side.
    with s.at(11.2, -0.8):
        s.box(15.5, 18.4, 2.0, "deep", bevel=0.5)
        with s.at(z=1.6):
            s.extrude(square(14, 2.2, 17), 12.0, "trim", top=0.94, bevel=1.0)
        with s.at(0, -8.3, 8.0, pitch=-2), s.frame(*FRONT):
            s.box(10.8, 8.0, 0.9, "wall", bevel=0.35)
            s.prism(10, 2.9, 1.7, "deep", bevel=0)
            decal(s, [blob(0, 0, 2.2, 10)], "warm", 1.82)
            decal(s, [stroke(0, -0.3, 1.1, 1.3, 0.55)], "deep", 1.95)
            panes(s, [(-4.6, -3.2, -3.8, 3.2)], "cyan", 1.02)
            panes(s, [(3.8, 0.4, 4.6, 3.2)], "magenta", 1.02)
        for y, h in ((-3.9, 3.6), (4.1, 5.2)):
            with s.at(0, y, 13.2):
                s.prism(6, 1.5, h, "deep", bevel=0)
                with s.at(z=h - 0.4):
                    s.ring(9, 3.0, 4.3, 1.4, "rust", bevel=0, curved=True, sharp=50)
                    for _ in s.around(3, start=30):
                        with s.at(1.7, 0, 0.2):
                            s.box(3.2, 1.0, 0.9, "rust", bevel=0)
                    s.prism(6, 1.2, 1.9, "trim", bevel=0)
    for y, r, paint in ((3.8, 3.0, "wall"), (-5.0, 2.2, "hazard")):
        s.tube([(17.6, y, 7.0), (19.8, y, 7.0), (21.4, y, 5.4), (21.4, y, 0.4)], r, paint, sides=8, smooth=2)
        with s.at(21.4, y):
            s.prism(8, r + 1.3, 1.5, "trim", bevel=0)
    # A thin line taking the long way round over the top of them.
    s.tube([(5.0, 1.4, 11.0), (1.0, 0.6, 14.4), (-6.0, -1.0, 14.8), (-11.5, -1.0, 13.6), (-13.8, -1.0, 9.0), (-13.8, -1.0, 0.3)], 1.15, "copper", sides=5, smooth=2)
    return s, dict(texture=512, ao=8.0, roughness=0.7, metallic=0.0)


def street_lamp():
    """A lamp that looks where it shines: a hooded head on a bent neck, and a tube of neon up its pole."""
    s = Shape(43)
    s.night = True
    s.prism(8, 9.0, 3.2, "trim", turn=22.5, bevel=0.9)
    for _ in s.around(4):
        s.bolt(6.9, 0, 3.2, r=1.1, h=0.7, paint="deep")
    with s.at(z=3.0):
        s.prism(8, 5.6, 7.0, "wall", top=0.74, turn=22.5, bevel=0.7)
    with s.at(z=9.6):
        s.prism(8, 4.6, 2.2, "hazard", turn=22.5, bevel=0.4, foot=True)
    with s.at(z=11.4):
        s.prism(8, 2.5, 49, "trim", top=0.84, turn=22.5, bevel=0)
    with s.at(0, -2.2, 5.6), s.frame(*FRONT):  # a hatch in its foot
        s.box(4.2, 4.6, 3.2, "deep", bevel=0.4)
        panes(s, [(-1.2, -1.3, 1.2, -0.5)], "cyan", 3.32)

    # The tube, held off the pole by three clips.
    with s.at(0, -4.6, 14.4):
        s.prism(8, 1.15, 39.5, "magenta", bevel=0)
        for z in (3.0, 13.4, 31.6):
            with s.at(0, 1.3, z):
                s.box(3.6, 5.6, 2.4, "wall", bevel=0.5, foot=True)

    # The neck and the head.
    s.tube([(0, 0, 57.8), (0, 0, 64.8), (0, -1.8, 69.8), (0, -6.0, 72.0), (0, -10.5, 71.2)], 1.9, "trim", sides=8, smooth=2)
    with s.at(0, 0, 58.8):
        s.prism(8, 3.2, 3.2, "wall", turn=22.5, bevel=0.5, foot=True)
    with s.at(0, -13.6, 68.0, pitch=-42):
        s.pod(6.8, 6.8, 6.6, "wall", n=12, rings=3, square=0.2, low=0, bevel=0)
        with s.at(z=-2.0):
            s.ring(12, 5.4, 7.8, 2.4, "trim", top0=5.4, top1=7.2, bevel=0.5, foot=True)
        with s.at(z=-0.9):
            s.prism(12, 5.6, 0.5, "warm", bevel=0)
        with s.at(0, 0.6, 5.2):
            s.box(4.2, 5.4, 2.6, "trim", top=0.7, bevel=0.5)
        for x in (-1, 1):  # ears
            with s.at(x * 6.2, 0, 1.4), s.frame((0, x, 0), (0, 0, 1), (x, 0, 0)):
                s.prism(8, 2.2, 1.7, "trim", bevel=0.35)
    s.tube([(3.2, 3.2, 3.2), (4.6, 4.4, 9.0), (3.4, 3.4, 20.0), (2.6, 2.0, 30.0), (1.8, 1.2, 33.0)], 0.75, "deep", sides=5, smooth=3)
    return s, dict(texture=512, ao=8.0, roughness=0.7, metallic=0.0)


# MARK: In the air

def loft(s, stations, paints, **kw):
    """A hull drawn through cross-sections [(y, [(x, z)])]: each its right half from the keel up, all with as many
    points, mirrored. paints: the keel's, then one per strip on the way up, the top last."""
    m = len(stations[0][1])
    n = 2 * m
    verts, faces, colours = [], [], []
    for y, half in stations:
        verts += [(x, y, z) for x, z in half] + [(-x, y, z) for x, z in reversed(half)]
    for k in range(len(stations) - 1):
        for i in range(n):
            j = (i + 1) % n
            faces.append((k * n + i, k * n + j, (k + 1) * n + j, (k + 1) * n + i))
            colours.append(paints[i + 1 if i < m else (n - 1 - i)])
    faces += [tuple(range(n)), tuple(range(len(verts) - n, len(verts)))]
    s.solid(verts, faces, colours + [paints[1]] * 2, **({"curved": True, "sharp": 30, "foot": True, "bevel": 0.5} | kw))


@contextmanager
def repainted(s, test, paint):
    """What's added inside takes another paint wherever test(face) says so."""
    before = set(s.bm.faces)
    yield
    s.bm.normal_update()
    for f in s.bm.faces:
        if f not in before and test(f):
            f[s.paint] = model_kit.code(paint)


def hover_car():
    """A cab: a wedge of a nose with a face on it, a bubble canopy, fat wings over four lift pads."""
    s = Shape(44)
    s.night = 0.5
    loft(s, [(-25.0, [(6.4, 3.6), (8.4, 4.4), (8.2, 5.8), (6.6, 6.6)]),
             (-21.5, [(8.0, 2.9), (10.2, 4.0), (9.8, 6.8), (7.8, 8.0)]),
             (-12.0, [(8.6, 2.7), (10.8, 4.0), (10.2, 8.4), (8.0, 10.4)]),
             (0.0, [(8.6, 2.7), (10.4, 4.0), (10.0, 9.0), (8.0, 11.0)]),
             (12.0, [(8.8, 2.7), (11.2, 4.2), (10.8, 9.6), (8.4, 11.6)]),
             (21.0, [(8.6, 3.2), (11.0, 4.8), (10.6, 9.8), (8.4, 11.4)]),
             (24.6, [(7.4, 4.6), (9.4, 5.6), (9.0, 9.0), (7.4, 10.2)])], ["deep", "deep", "cab", "cab", "cab"], bevel=0.6, shade=1)

    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            for y, x, rx, ry, rz in ((-13.5, 10.4, 4.9, 7.4, 4.6), (14.5, 11.2, 5.5, 8.4, 5.6)):
                # A pad: a lit skirt you see from the side, a dark drum, the wing over it.
                with s.at(x, y):
                    s.lathe([(3.4, 0), (4.4, 0.3), (4.4, 1.6), (4.9, 1.8), (4.9, 4.2), (4.4, 5.4)], 9, ["cyan", "cyan", "deep", "dark", "dark"], bevel=0)
                    with s.at(z=4.6):
                        s.pod(rx, ry, rz, "cab", n=12, rings=3, square=0.35, low=0, bevel=0, shade=1)
            # Checks along the door.
            with s.at(10.0, 0.6, 6.4), s.frame(*RIGHT):
                s.box(13.0, 3.4, 1.0, "hull", bevel=0.3)
                panes(s, [(-6.2 + 1.55 * k, -1.5 + 1.5 * ((k + j) % 2), -4.65 + 1.55 * k, 1.5 * ((k + j) % 2)) for k in range(8) for j in (0,)], "deep", 1.08)
            # Nozzles and the tail lights over them.
            with s.at(5.2, 23.6, 6.6), s.frame(*BACK):
                s.lathe([(2.6, 0), (2.8, 2.4), (2.1, 2.6), (1.9, 1.6)], 8, ["dark", "dark", "steel"], bevel=0)
                with s.at(z=1.6):
                    s.prism(8, 2.0, 0.2, "cyan", bevel=0)
            # The struts of its tail wing.
            with s.at(7.4, 20.4, 10.6):
                s.box(1.3, 3.6, 5.0, "dark", top=(1, 0.8, 0, 1.2), bevel=0)
    with s.at(0, 24.2, 9.0), s.frame(*BACK):
        s.box(17.0, 2.4, 1.1, "deep", bevel=0.35)
        panes(s, [(-7.8, -0.65, 7.8, 0.65)], "magenta", 1.2)
    with s.at(0, 21.8, 15.2, pitch=-6):
        s.box(21.5, 5.0, 1.3, "cab", top=(0.96, 0.8, 0, 0), bevel=0.45, foot=True)

    # The canopy: a dome that is glass all round but for its pillars, its back and the crown its lamp stands on.
    def glass(f):
        c = f.calc_center_median()
        turn = math.degrees(math.atan2(abs(c.x) / 7.6, -(c.y - 0.4) / 13.6))  # 0 is dead ahead, 180 behind
        return c.z > 10.9 and (turn < 52 if c.z > 15.2 else turn < 58 or 72 < turn < 128)
    with repainted(s, glass, "glass"), s.at(0, 0.4, 9.0):
        s.pod(7.6, 13.6, 7.4, "cab", n=18, rings=5, square=0.22, low=0, turn=10, bevel=0, shade=1)
    with s.at(0, 3.0, 15.9):
        s.box(8.0, 3.6, 1.3, "dark", bevel=0.35)
        with s.at(z=1.0):
            s.box(6.2, 2.3, 1.7, "warm", top=(0.86, 0.7, 0, 0), bevel=0)

    # The face: black glass down the nose, two lit eyes, a lit lip under it.
    with s.at(0, -19.4, 7.75, pitch=14.5):
        s.extrude([(-7.0, -3.6), (7.0, -3.6), (8.0, -1.0), (6.4, 3.6), (-6.4, 3.6), (-8.0, -1.0)], 1.1, "glass", bevel=0.35)
        for side in (-1, 1):
            with s.at(scale=(side, 1, 1)):
                decal(s, [[(1.6, -1.9), (5.4, -2.3), (6.0, -0.6), (5.0, 1.3), (2.2, 0.3)]], "warm", 1.22)
    with s.at(0, -24.4, 4.9), s.frame(*FRONT):
        s.box(18.0, 2.8, 1.6, "dark", top=(0.86, 0.8, 0, 0), bevel=0.4)
        panes(s, [(-6.0, -0.5, 6.0, 0.5)], "warm", 1.72)
    return s, dict(texture=512, ao=8.0, roughness=0.36, metallic=0.2, floor=False)


# MARK: The launcher's islands

def windows(s, w, h, cols, rows, pick, post=2.4, sill=2.6):
    """A bay let into a wall in a FRONT frame, w by h, centred on the origin: dark glass in a trim frame, and pick's lit panes."""
    s.box(w + 5, h + 5, 1.6, "trim", bevel=0, inset=[(facing((0, 0, 1)), 2.5, -0.8, "pane")])
    with s.at(0, -h / 2, 0.8):
        bay(s, w, h, cols, rows, pick, post=post, sill=sill, proud=0.8, stand=1.2)


def cowl(s, r, h, lamp="cyan"):
    """A mushroom of a vent, a line of light under its cap."""
    s.lathe([(r * 0.8, 0), (r * 0.72, h * 0.5), (r, h * 0.56), (r, h * 0.76), (r * 0.6, h)], 8, ["trim", lamp, "wall", "wall"], bevel=0)


def lift_pad(s, r, h):
    """What keeps an island up, hung from the origin: a drum, its skirt and its underside lit."""
    with s.at(z=-h):
        s.lathe([(r * 0.72, 0), (r * 0.94, 1.0), (r * 0.94, h * 0.24), (r, h * 0.26), (r, h * 0.62), (r * 0.7, h)], 10, ["cyan", "cyan", "deep", "trim", "wall"], bevel=0)


def landing_pad():
    """IslandA: a landing pad that left its tower and took the engine along. The origin is the middle of its deck, which
    is clear to 85 mm out; the rest hangs under it, in the grip of four struts."""
    s = Shape(45)
    s.night = 0.4
    rng = random.Random(9)

    def pick(c, r):
        k = rng.random()
        return "cyan" if k < 0.40 else "magenta" if k < 0.58 else "warm" if k < 0.70 else None

    # The deck: a kerb round it, its plates' seams, hazard paint at the edges, a lit line under its lip.
    with s.at(z=-12):
        s.extrude(square(200, 36), 15, "trim", bevel=2.0, foot=True, inset=[(facing((0, 0, 1)), 7.0, -3.0, "wall")])
    panes(s, [(-90, y - 0.6, 90, y + 0.6) for y in (-32, 32)] + [(x - 0.6, -90, x + 0.6, 90) for x in (-32, 32)], "deep", 0.12)
    for _ in s.around(4):
        stripes(s, -24, 24, -90, -84.5, 7, "hazard", 0.14)
        with s.at(0, -99.4, -4.6), s.frame(*FRONT):
            s.box(64, 9.0, 2.0, "wall", bevel=0.8)
            stripes(s, -29, 29, -2.8, 2.8, 8, "hazard", 2.12)
        for x in (-44, 44):
            with s.at(x, -99.6, -4.6), s.frame(*FRONT):
                s.box(13, 6.0, 1.4, "deep", bevel=0)
                panes(s, [(-4.6, -1.3, 4.6, 1.3)], "magenta", 1.52)
        with s.at(0, -94, -15.6):
            s.box(116, 3.4, 3.8, "cyan", bevel=0)

    # The gap under it, posts across it, and a main running round two of its sides.
    with s.at(z=-28):
        s.extrude(square(164, 30), 17, "deep", bevel=0)
    for _ in s.around(4):
        for x in (-56, -19, 19, 56):
            with s.at(x, -83, -28):
                s.box(9, 9, 16.6, "trim", bevel=0)
    s.tube([(-74, -89, -30), (-74, -91, -23), (-66, -91.4, -21.5), (0, -91.4, -21.5), (34, -91.4, -21.5), (43, -90, -25), (44, -84, -36)], 3.6, "copper", sides=6, smooth=2)
    s.tube([(89, -60, -36), (91, -52, -23), (91.4, -40, -21.5), (91.4, 34, -21.5), (90, 44, -25), (84, 45, -38)], 3.0, "hazard", sides=6, smooth=1)

    # The machine room: walls that lean in to its foot, somebody's windows in each, a fan in front and one behind.
    foot, flare, tall = 62.0, 1.22, 39.0
    with s.at(z=-66):
        s.extrude(square(foot * 2, 24), tall, "wall", top=flare, bevel=1.8, foot=True)
    with s.at(z=-72):
        s.extrude(square(foot * 2 - 6, 22), 7, "trim", bevel=1.4, foot=True)
    lean = math.degrees(math.atan2(foot * (flare - 1), tall))
    for q in s.around(4):
        with s.at(0, -foot, -66, pitch=lean), s.frame(*FRONT):
            if q % 2 == 0:
                with s.at(-15, 20.5):
                    windows(s, 44, 26, 3, 2, pick)
                with s.at(27, 20.5, scale=(1.9, 1.9, 1.9)):
                    fan(s, 12, 0)
            else:
                with s.at(0, 20.5):
                    windows(s, 70, 26, 5, 2, pick)

    # Under it the gearing, pipes down its sides, and the engine: a lit collar and a bell you can see the fire in.
    with s.at(z=-102):
        s.lathe([(28, 0), (37, 5), (37, 13), (42, 14), (42, 19), (37, 20), (46, 32)], 12, ["deep", "plum", "trim", "trim", "trim", "plum"], bevel=0)
    for i in s.around(8, start=22.5):
        with s.at(43, 0, -99):
            s.prism(7, 4.8 if i % 2 else 3.6, 30, "copper" if i % 2 else "deep", bevel=0)
    with s.at(z=-140):
        s.lathe([(0, 22), (18, 22), (32.5, 1.4), (37, 0), (39.5, 3.6), (37.5, 7), (25, 26), (25, 29), (22, 29.6), (22, 34), (30, 34.6), (31, 40)], 12,
                ["cyan", "deep", "cyan", "trim", "trim", "wall", "trim", "trim", "cyan", "trim", "trim"], bevel=0)
    for _ in s.around(4, start=45):
        with s.at(0, 6.5), s.frame(*FRONT):
            s.extrude([(116, -9), (116, -21), (98, -47), (66, -98), (50, -113), (40, -107), (54, -86), (80, -44), (88, -9)], 13, "trim", bevel=1.7, foot=True)
        s.bar((95.0, 0, -51.7), (68.4, 0, -94.1), 4.4, 1.6, "magenta", up=(0.85, 0, -0.53), sink=0.6, bevel=0)

    # What it was torn off: pipes that end in mid-air.
    for a, r, drop, thick, paint in ((-66, 53, 26, 4.4, "copper"), (-104, 52, 40, 5.4, "deep"), (-8, 52, 34, 4.4, "rust"), (188, 53, 30, 5.0, "copper"), (84, 52, 44, 4.6, "deep")):
        with s.at(yaw=a), s.at(r, 0, -70 - drop):
            s.prism(8, thick, drop, paint, bevel=0)
            s.prism(8, thick + 1.6, 4.2, "trim", bevel=0)

    # On the roof, in its back corners: a cooling unit and two vents.
    with s.at(60, 70):
        s.box(28, 18, 10, "trim", top=0.95, bevel=1.4)
        for x in (-6.6, 6.6):
            with s.at(x, 0, 9.8):
                s.prism(8, 5.6, 0.6, "deep", bevel=0)
                for yaw in (20, 110):
                    with s.at(yaw=yaw):
                        s.box(10.6, 1.8, 1.0, "wall", bevel=0)
        with s.at(0, -8.9, 4.8), s.frame(*FRONT):
            s.box(20, 4.4, 0.9, "deep", bevel=0)
            panes(s, [(-8, -0.9, 3.6, 0.9)], "cyan", 1.02)
            panes(s, [(5.4, -0.9, 8, 0.9)], "magenta", 1.02)
    for x, y, r, h in ((-54, 76, 8.5, 11), (-76, 62, 6.5, 8)):
        with s.at(x, y):
            cowl(s, r, h)
    return s, dict(texture=1024, ao=14.0, roughness=0.6, metallic=0.1, floor=False)


def torn_roof():
    """IslandB: a corner torn off a tower, still lived in. Its storeys hang under the roof, each smaller than the last,
    three lift pads hold it up, and somebody's car is out in front of the garage. The deck is clear to 80 mm out."""
    s = Shape(46)
    s.night = 0.4
    rng = random.Random(17)

    def pick(c, r):
        k = rng.random()
        return "cyan" if k < 0.34 else "magenta" if k < 0.56 else "warm" if k < 0.72 else None

    # The roof: no two of its edges alike.
    rim = [(-94, -52), (-62, -86), (36, -94), (92, -60), (99, 22), (60, 86), (-30, 97), (-97, 48)]
    with s.at(z=-10):
        s.extrude(rim, 13, "trim", bevel=2.0, foot=True, inset=[(facing((0, 0, 1)), 6.5, -3.0, "teal")])
    with s.at(z=-18):
        s.extrude([(x * 0.93, y * 0.93) for x, y in rim], 9, "deep", bevel=0)
    panes(s, [(-88, y - 0.6, 88, y + 0.6) for y in (-22, 26)] + [(-34.6, -84, -33.4, 86), (27.4, -86, 28.6, 82)], "deep", 0.12)
    with s.at(-13, -89.6, -3.4, yaw=-4.67), s.frame(*FRONT):
        s.box(84, 7.4, 1.8, "teal", bevel=0.8)
        for x in (-31.5, -10.5, 10.5, 31.5):
            with s.at(x, 0, 1.6):
                s.box(12, 4.4, 1.6, "deep", bevel=0)
                panes(s, [(-4.6, -1.1, 4.6, 1.1)], "warm", 1.72)
    with s.at(-13, -84.6, -14.4, yaw=-4.67):
        s.box(88, 3.4, 3.6, "magenta", bevel=0)

    # First storey: a row of big windows, and who's home.
    with s.at(-2, 2, -52):
        s.extrude(square(150, 14, 128), 36, "plum", bevel=1.8, foot=True)
    with s.at(-2, 2, -58):
        s.extrude(square(158, 16, 136), 7, "trim", bevel=1.4, foot=True)
    with s.at(-2, -62, -33.5), s.frame(*FRONT):
        lit = ["warm", None, "cyan", "magenta", "warm"]
        windows(s, 120, 23, 5, 1, lambda c, r: lit[c], post=4.0)
        for c, who, size in ((0, "robot", 17), (2, "cat", 14), (4, "plant", 16)):
            sitter(s, who, size, (c - 2) * 24.0, -10.4, 1.1)
    with s.at(yaw=180), s.at(2, -66, -33.5), s.frame(*FRONT):
        windows(s, 112, 23, 5, 1, pick, post=4.0)
    for side, x in ((1, 73), (-1, 77)):
        with s.at(yaw=90 * side), s.at(2 * side, -x, -33.5), s.frame(*FRONT):
            windows(s, 84, 23, 4, 1, pick, post=4.0)

    # Second storey, set off to the left; on its right the garage, a ledge hung from the storey above, and the car.
    with s.at(-20, 4, -90):
        s.extrude(square(110, 12, 100), 34, "wall", bevel=1.6, foot=True)
    with s.at(-20, 4, -95):
        s.extrude(square(116, 14, 106), 6, "trim", bevel=1.2, foot=True)
    with s.at(-20, -46, -74), s.frame(*FRONT):
        windows(s, 80, 24, 5, 2, pick)
    with s.at(yaw=180), s.at(20, -54, -74), s.frame(*FRONT):
        windows(s, 80, 24, 5, 2, pick)
    with s.at(yaw=-90), s.at(-4, -75, -74), s.frame(*FRONT):
        windows(s, 72, 24, 4, 2, pick)
    with s.at(34, -26, -73.6), s.frame(*RIGHT):
        s.box(38, 29, 7, "trim", bevel=1.4, inset=[(facing((0, 0, 1)), 3.2, -6.0, "deep")])
        panes(s, [(-14.6, -8, 14.6, 10)], "warm", 1.15)
    with s.at(60, -26, -92):
        s.box(42, 38, 5, "trim", bevel=1.0, foot=True)
        with s.at(0, -19, 2.5), s.frame(*FRONT):
            panes(s, [(-17, -0.9, 17, 0.9)], "cyan", 0.12)
        with s.at(1.0, 0, 5):
            s.box(25, 11, 1.8, "cyan", bevel=0)
            with s.at(z=1.6, yaw=90):
                parked(s, 18, "cab")
    for y in (-42, -10):
        with s.at(76, y, -92):
            s.box(2.2, 2.2, 38, "deep", bevel=0)

    # Third, and the stump of the lift shaft.
    with s.at(-28, 4, -118):
        s.extrude(square(72, 10, 64), 25, "teal", bevel=1.5, foot=True)
    for yaw, x, d in ((0, -28, 28), (180, 28, 36)):
        with s.at(yaw=yaw), s.at(x, -d, -105), s.frame(*FRONT):
            windows(s, 46, 12, 3, 1, pick)
    with s.at(-28, 4, -126):
        s.extrude(square(56, 9, 50), 9, "trim", bevel=1.4, foot=True)

    # Lift pads under the overhang.
    for x, y in ((-86, -22), (88, -18), (8, 86)):
        with s.at(x, y, -16):
            lift_pad(s, 13, 26)

    # Pipes: down the front, from the ledge into the storey below it, and what's left of the mains.
    s.tube([(-62, -60, -54), (-64, -58, -66), (-64, -51, -78), (-63, -48, -92), (-56, -36, -106), (-44, -26, -112)], 4.4, "rust", sides=7, smooth=2)
    s.tube([(60, -32, -90), (60, -32, -101), (55, -30, -108.5), (45, -27, -110), (2, -16, -110)], 4.6, "copper", sides=7, smooth=2)
    for x, y, drop, thick, paint in ((-44, -6, 22, 4.6, "copper"), (-26, 12, 32, 6.0, "deep"), (-12, -8, 16, 4.0, "rust")):
        with s.at(x, y, -124 - drop):
            s.prism(8, thick, drop, paint, bevel=0)
            s.prism(8, thick + 1.6, 4.2, "trim", bevel=0)
            with s.at(z=6.0):
                s.prism(8, thick + 0.5, 2.6, "magenta", bevel=0)

    # On the roof, at its back edge: a skylight and a vent.
    with s.at(54, 56, yaw=-32):
        s.box(28, 18, 4.0, "trim", bevel=1.0, inset=[(facing((0, 0, 1)), 2.4, -0.8, "pane")])
        panes(s, [(-10.4, -5.4, -0.8, 5.4), (0.8, -5.4, 10.4, 5.4)], "cyan", 3.4)
    for x, y, r, h in ((-46, 76, 9, 12), (-68, 58, 6.5, 8)):
        with s.at(x, y):
            cowl(s, r, h, "magenta")
    return s, dict(texture=1024, ao=14.0, roughness=0.6, metallic=0.1, floor=False)


MODELS = {"Skyline1": spire, "Skyline2": twins, "Skyline3": globe, "Skyline4": capsules, "Skyline5": gate,
          "PropAirCon": air_con, "PropPipes": pipes, "PropStreetLamp": street_lamp, "PropHoverCar": hover_car,
          "IslandA": landing_pad, "IslandB": torn_roof}
