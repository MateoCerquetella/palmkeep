"""Palmkeep's key art: the three districts that fill the menu's window (key-docks, key-heights, key-core), a layer close to the
lens for each (key-docks-front ...), the tyrant at home for the loading screen and the store (key-boss), the five mode posters
(poster-gauntlet, poster-daily, poster-siege, poster-lab, poster-ball, poster-rush), a feat's (feat-save) and the app icon's three layers (icon).

    blender -b --factory-startup -noaudio --python tools/assets/render_key.py -- <folder> <picture>[:<variant>][,...] [draft|half|stage|best|final]

draft and half are for looking at: <folder>/look. The finished files go to <folder>/out: stage for the districts, the tyrant and
the near layers, best for the posters, final for the icon. The robots, buildings and towers come from the scripts that build
them; posing, light, materials and developing are render_cards.py's, so these pictures and the cards are one set.

Units are render_cards.py's: a robot stands 1 tall, the camera looks along +Y, robots face it (-Y).
"""
import bmesh
import bpy
import math
import os
import random
import sys

import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import render_cards as rc  # noqa: E402
import model_kit  # noqa: E402
import own_props  # noqa: E402
import robots_squad  # noqa: E402
from model_kit import Shape, code  # noqa: E402
from render_cards import CYAN, ICE, K, RED, Actor, Lens, ball, eased, embers, glint, haze, hot, lamp, link, material, nudge, soft, sparks, wardrobe  # noqa: E402
from rig_kit import turned  # noqa: E402

VIOLET, MAGENTA, SODIUM = (0.42, 0.16, 1.0), (1.0, 0.10, 0.58), (1.0, 0.46, 0.12)


# MARK: The set

def mesh_of(shape, look, cuts=2, name="Set"):
    """A Shape made for a picture, as a mesh; put() sets it down as often as you like."""
    bm = shape.bm
    bm.faces.ensure_lookup_table()
    if hasattr(shape, "parts"):            # one of own_arena's floors: it keeps a part's number where its shade goes
        for f in bm.faces:
            f[shape.shade] = random.Random(round(f[shape.shade])).uniform(0.80, 1.16)
        for v in {v for f in bm.faces if rc.PAINTS[f[shape.paint]] == "bead" for v in f.verts}:
            v.co.z *= 0.3                  # so close to the lens a weld as high as the game's looks like a pipe
    points, normals, polys, source = rc.refine(shape, cuts)
    me = bpy.data.meshes.new(name)
    me.from_pydata(points.tolist(), [], polys)
    me.polygons.foreach_set("use_smooth", [True] * len(polys))
    rc.dressed(me, *zip(*[(bm.faces[f][shape.paint], bm.faces[f][shape.shade], bm.faces[f][shape.wear]) for f in source]))
    me.normals_split_custom_set_from_vertices(normals.tolist())
    for m in look:
        me.materials.append(m)
    bm.free()
    return me


def put(me, at=(0, 0, 0), yaw=0.0, pitch=0.0, roll=0.0, size=1.0):
    return link(me.name, me, Matrix.Translation(at) @ turned(pitch, roll, yaw) @ Matrix.Scale(K * size, 4))


def skyline(towers, dim=0.5, neon=1.0):
    """Our own city, far off: [(which 1-5, x, y, height, yaw, the height it stands at)]."""
    dress = wardrobe(dim=dim, neon=neon)
    for which, x, y, tall, yaw, z in towers:
        low, high = rc.load(f"Skyline{which}", 1)[3]
        Actor(f"Skyline{which}", (x, y, z), yaw=yaw, size=tall / ((high[2] - low[2]) * K), pivot=(0, 0, low[2]), cuts=1, look=dress)


def crowd(spots, look, cuts=1):
    """Many robots off a few light meshes: [(name, x, y, z, yaw, size, clip, t)]."""
    kept = dict(rc.MODELS)
    rc.MODELS.clear()
    for name, x, y, z, yaw, size, clip, t in spots:
        Actor(name, (x, y, z), yaw=yaw, size=size, clip=clip, t=t, cuts=cuts, look=look)
    rc.MODELS.clear()
    rc.MODELS.update(kept)


def also(module, clips, **poses):
    """Poses for one picture, made with a robot's own kit: name=fn(b, p), kept with its clips."""
    old = getattr(module, clips)

    def more(b):
        return old(b) | {k: (1.0, b.based(lambda p, t, fn=fn: fn(b, p))) for k, fn in poses.items()}
    setattr(module, clips, more)


def muzzle(robot, bone="Gun"):
    """Where its barrel ends: the middle of what is farthest from the grip."""
    p, grip = robot.points([bone]), np.array(robot.spot("Gun"))
    far = np.linalg.norm(p - grip, axis=1)
    return Vector(p[far > far.max() - 0.03].mean(0))


def only(name, *keep, cuts=4):
    """What to skip to see only these bones of a robot."""
    return [t for t in rc.load(name, cuts)[0] if t not in keep]


# MARK: Posters

def gauntlet(v):
    """One against a street of eyes."""
    rc.set_air(stops=((0.0, (0.003, 0.002, 0.007)), (0.38, (0.022, 0.004, 0.014)), (0.60, (0.050, 0.007, 0.022)), (1.0, (0.006, 0.003, 0.014))),
               glows=((0.60, 0.55, 0.15, 0.12, (1.9, 0.22, 0.12)), (0.60, 0.56, 0.60, 0.26, (0.26, 0.020, 0.055), 0.5)), density=0.040, start=5.5, seed=2.0)

    def showdown(b, p):
        b.foot(p, "L", x=2.6, y=-2.4, yaw=6)
        b.foot(p, "R", x=-2.8, y=2.6, yaw=-14)
        p.move("Hips", y=0.4, z=-1.9)
        p.turn("Hips", yaw=-10, roll=-3)
        p.turn("Chest", pitch=6, yaw=-6, roll=4)
        b.head(p, pitch=3, yaw=10, roll=-3)
        b.carry(p, (-15.0, -3.2, 17.6, 30, 0, -16))
        b.free(p, "L", (15.8, -1.0, 16.4), thumb=(-0.3, -1, 0.2), bend=(1, 0.8, 0.1))
    also(robots_squad, "trooper_clips", showdown=showdown)
    hero = Actor("Trooper", (0, 0, 0), yaw=184, clip="showdown", glow=1.15)

    rng = random.Random(11)
    spots = []
    rows = (2.7, 3.7, 4.8, 6.0, 7.3, 8.7, 10.3, 12.1, 14.2, 16.8, 20.0, 24.0, 29.0)
    for j, y in enumerate(rows):
        lane = 0.92 if j < 8 else 0.92 - 0.2 * (j - 7)
        for m in (-1, 1):
            x = lane + 0.10 * rng.random()
            while x < 2.95:
                name = rng.choices(("Scrapper", "Trooper", "Gunbot", "Hazmat", "Gunner"), (6, 4, 2, 1, 2))[0]
                size = {"Scrapper": 1.15}.get(name, 1.0)
                if x > 1.7 and j in (4, 7, 9):
                    name, size = ("Crusher", 1.5) if (j + (m > 0)) % 2 else ("Mech", 1.3)
                spots.append((name, m * (x + 0.12 * (size > 1.2)), y + rng.uniform(-0.25, 0.25), 0.0, -8 * m * rng.random() + rng.uniform(-8, 8), size, "idle", rng.random()))
                x += {1.5: 1.5, 1.3: 1.3}.get(size, 0.78) + 0.16 * rng.random()
    for i in range(7):
        spots.append(("Drone", rng.uniform(0.5, 2.4) * rng.choice((-1, 1)), rng.uniform(4.5, 17), rng.uniform(0.85, 1.7), rng.uniform(-14, 14), 1.0, "idle", rng.random()))
    spots.append(("Overlord", 0.0, 33.0, 0.0, 0, 3.4, "idle", 0.0))
    crowd(spots, wardrobe(side=RED, dim=0.32, glow=1.5))

    # A hall of ribs, all the way back.
    s = Shape(3)
    for m in (1, -1):
        with s.at(scale=(m, 1, 1)):
            s.bar((176, 0, 0), (166, 0, 190), 26, 34, "dark", up=(0, 1, 0), sink=17, bevel=2.4, foot=True)
            s.bar((168, 0, 176), (96, 0, 262), 24, 30, "dark", up=(0, 1, 0), sink=15, bevel=2.4, foot=True)
            s.bar((158, -18, 60), (152, -18, 150), 9, 5, "grey", up=(0, -1, 0), bevel=1.0, foot=True)
    s.bar((-104, 0, 258), (104, 0, 258), 26, 30, "dark", up=(0, 1, 0), sink=15, bevel=2.4, foot=True)
    rib = mesh_of(s, wardrobe(side=RED, dim=0.7), name="Rib")
    for y in range(14):
        put(rib, (0, 1.6 + 2.9 * y, 0))
    rc.deck(wet=0.85, seed=21, x=(-5, 5), y=(-5, 34))
    haze(0.016, colour=(1.0, 0.72, 0.72), forward=0.6, low=(-6, -4, -0.4), high=(6, 40, 7))
    lamp((0.0, 38, 3.0), (0.0, 0, 1.0), 5.0, 9000, (1.0, 0.10, 0.07), haze=True)              # what they come out of
    lamp((-1.9, 1.5, 2.3), (0, 0, 0.75), 0.5, 130, (0.10, 0.66, 1.0), tall=1.6)               # rims: ours, and theirs
    lamp((1.9, 1.9, 1.1), (0, 0, 0.6), 0.6, 70, (1.0, 0.10, 0.08), tall=1.4)
    lamp((-2.4, -3.2, 2.9), (0, 0, 0.6), 1.6, 62, (0.72, 0.84, 1.0))                          # so its back can be read
    lamp((0.4, -3.4, 0.3), (0, 0, 0.5), 1.4, 5, (0.40, 0.24, 0.95))
    embers((-2.2, -0.6, 0.1), (2.2, 6.0, 2.6), 60, seed=4, size=0.007)
    eye = Vector((0.275, -2.60, 0.42))
    Lens(eye, eye + Vector((-0.6, 10, -0.36)), 42).focus(hero.spot("Pack"), 0.75)


def daily(v):
    """A new day, and off they go."""
    rc.set_air(stops=((0.0, (0.010, 0.007, 0.026)), (0.30, (0.050, 0.018, 0.070)), (0.42, (0.46, 0.105, 0.115)), (0.56, (0.62, 0.21, 0.17)), (0.76, (0.18, 0.10, 0.26)), (1.0, (0.030, 0.050, 0.150))),
               glows=((0.50, 0.60, 0.34, 0.24, (1.10, 0.44, 0.16)),), density=0.020, start=9.0, fill=(0.30, 0.22, 0.46), light=0.30, seed=6.0)

    def leap(p, a):
        nudge(p, "Chest", pitch=-10, yaw=-10)
        nudge(p, "Jaw", pitch=20)
        nudge(p, "ArmR", pitch=-60, roll=34)
        nudge(p, "ForearmR", pitch=-20)
        nudge(p, "ArmL", pitch=26, roll=-24)
        nudge(p, "ThighL", pitch=-46)
        nudge(p, "ShinL", pitch=34)
        nudge(p, "ThighR", pitch=44)
        nudge(p, "ShinR", pitch=20)
    hero = Actor("Scrapper", (-0.10, 0.0, 1.06), yaw=38, pitch=6, roll=-14, size=1.15, clip="fly", t=0.1, push=leap, pivot=(0, 0, 24), glow=1.2)
    hero.spin("Blade", (1, 0, 0), 20)
    Actor("Drone", (0.70, 1.15, 1.92), yaw=26, pitch=14, roll=-16, size=1.0, clip="fly", t=0.2, pivot=(0, 0, 38), glow=1.2)

    sun = ball((0.0, 150, 0), 1.0, material("Sun", lambda s: s.add("Emission", {"Color": s.mix(s.span(s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=2), -0.9, 0.8),
               (1.0, 0.24, 0.10), (1.0, 0.66, 0.30)), "Strength": 5.0})), squash=(24, 24, 24))
    towers = [(1, -9.0, 26, 9.5, 20, -5.5), (3, -5.4, 34, 9.5, 40, -6.0), (4, -2.0, 44, 9.0, 0, -7.0), (2, 2.6, 40, 9.4, 10, -7.0), (5, 6.4, 32, 9.6, 30, -6.4), (1, 9.8, 28, 10.0, 0, -6.0),
              (2, -13.0, 40, 13.0, 60, -7.0), (3, 13.6, 44, 13.0, 0, -7.0), (5, -7.5, 60, 12.0, 0, -9.0), (4, 4.6, 64, 11.0, 0, -9.0), (1, 0.8, 72, 13.0, 0, -10.0)]
    skyline(towers, dim=0.22, neon=0.7)
    skyline([(which, x, y, tall, yaw, z - 0.97 * tall) for which, x, y, tall, yaw, z in towers], dim=0.15, neon=0.05)              # each on another's roof: no feet in sight
    lamp((0.5, 6.0, 1.5), (0, 0, 1.2), 2.6, 900, (1.0, 0.52, 0.20))                           # the sun, on them
    lamp((-2.6, 1.6, 2.4), (0, 0, 1.1), 0.7, 150, (1.0, 0.40, 0.26), tall=2.0)
    lamp((-1.8, -3.0, 2.6), (0, 0, 1.1), 1.8, 70, (0.80, 0.82, 1.0))
    lamp((1.6, -2.4, 0.2), (0, 0, 1.0), 1.6, 16, (0.62, 0.30, 0.95))
    saw = hero.spot("Blade")
    sparks(saw, (-0.5, -0.1, -0.6), 26, 40, 1.8, seed=3, age=(0.03, 0.5), trail=0.05, width=0.004)
    eye = Vector((0.0, -3.0, 0.70))
    aim = eye + Vector((0, 10, 1.05))
    Lens(eye, aim, 38, tilt=5.0).focus(hero.spot("Chest", (0, -10, 28)), 1.1)
    sun.location = eye + Vector((0.4, 150, 24.0))


def portal(at, r, look):
    """What fills the gate: light going round and down a drain."""
    bm = bmesh.new()
    bmesh.ops.create_circle(bm, cap_ends=True, radius=1.0, segments=64)
    me = bpy.data.meshes.new("Portal")
    bm.to_mesh(me)
    bm.free()
    me.materials.append(look)
    return link("Portal", me, Matrix.Translation(at) @ turned(90, 0, 0) @ Matrix.Scale(r, 4))


def swirl(s):
    """Fire going round: white where it comes from, embers at the rim."""
    x, y, _ = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
    r = s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", y, y)))
    turn = s.math("ADD", s.math("ARCTAN2", y, x), s.math("MULTIPLY", s.math("LOGARITHM", s.math("ADD", r, 0.10), 2.718), 1.5))
    at = s.add("CombineXYZ", {0: s.math("MULTIPLY", s.math("COSINE", turn), 1.5), 1: s.math("MULTIPLY", s.math("SINE", turn), 1.5), 2: s.math("MULTIPLY", r, 1.4)})
    arms = s.add("TexNoise", {"Vector": at, "Scale": 1.9, "Detail": 7.0, "Roughness": 0.62, "Distortion": 0.7}, noise_dimensions="3D")
    heat = s.math("SUBTRACT", s.math("ADD", s.math("MULTIPLY", s.span(arms, 0.28, 0.76), 0.62), s.math("MULTIPLY", s.math("POWER", s.span(r, 1.0, 0.0), 1.3), 0.78)), 0.14, clamp=True)
    col = s.mix(s.span(heat, 0.45, 0.80), s.mix(s.span(heat, 0.0, 0.45), (0.10, 0.001, 0.003), (0.90, 0.020, 0.014)), (1.0, 0.17, 0.035))
    col = s.mix(s.span(heat, 0.78, 1.0), col, (1.0, 0.62, 0.30))
    return s.add("Emission", {"Color": col, "Strength": s.math("ADD", 0.10, s.math("MULTIPLY", s.math("POWER", heat, 2.6), 9.0))})


def siege(v):
    """Ours is the only light left."""
    rc.set_air(stops=((0.0, (0.0016, 0.0009, 0.003)), (0.44, (0.030, 0.0022, 0.0040)), (0.62, (0.012, 0.0010, 0.0040)), (1.0, (0.0012, 0.0006, 0.0034))),
               glows=((0.50, 0.62, 0.34, 0.20, (0.18, 0.0074, 0.0066), 0.6),), density=0.034, start=10.0, seed=3.0, fill=(0.14, 0.10, 0.26), light=0.08)
    size, gate = 4.2, Vector((0, 13.0, -1.5))
    hub, r = gate + Vector((0, 11.0 * K * size, 58.0 * K * size)), 55.9 * K * size
    dress = wardrobe(side=RED, size=size, dim=0.50, glow=0.55)
    dress[1] = rc.glowing("Accent", rc.grown(RED, 0.16), RED, 0.0)
    iron = Actor("GateFrame", gate, size=size, cuts=2, look=dress)
    me = iron.objects["root"].data
    for f in me.polygons:                  # its lip stays dark: only its eyes are lit
        if f.material_index == 2 and math.hypot(f.center.x, f.center.z - 58.0) < 62:
            f.material_index = 0
    portal(hub + Vector((0, 0.1, 0)), r * 1.03, material("Portal", swirl))
    core = Actor("Core", (0, 0, 0), yaw=180, glow=2.4)

    rng = random.Random(5)
    spots, taken = [], []
    for name, x, y, clip, t in (("Crusher", -2.15, 1.7, "walk", 0.10), ("Mech", 2.30, 2.3, "walk", 0.60), ("Scrapper", 1.42, 2.5, "walk", 0.35), ("Scrapper", -1.30, 3.4, "walk", 0.80), ("Trooper", -2.95, 3.2, "attack", 0.10),
                                ("Gunner", 3.05, 3.7, "walk", 0.20), ("Trooper", 1.75, 3.9, "walk", 0.55), ("Hazmat", -2.10, 4.3, "walk", 0.30)):       # the ones you can count
        big = {"Scrapper": 1.15, "Crusher": 1.5, "Mech": 1.3}.get(name, 1.0)
        taken.append((x, y, {1.5: 0.8, 1.3: 0.7}.get(big, 0.45)))
        spots.append((name, x, y, 0.0, -7 * x + rng.uniform(-8, 8), big, clip, t))
    for _ in range(4000):                  # and the rest
        y = 4.2 + 9.2 * rng.random() ** 0.85
        x = rng.uniform(-4.6, 4.6)
        name = rng.choices(("Scrapper", "Trooper", "Gunbot", "Hazmat", "Gunner", "Crusher", "Mech"), (7, 6, 2, 2, 3, 1, 1))[0]
        big = {"Scrapper": 1.15, "Crusher": 1.5, "Mech": 1.3}.get(name, 1.0)
        need = {1.5: 0.75, 1.3: 0.65}.get(big, 0.42)
        if any(math.hypot(x - a, y - b) < need + c for a, b, c in taken):
            continue
        taken.append((x, y, need))
        spots.append((name, x, y, 0.0, -4 * x + rng.uniform(-14, 14), big, rng.choice(("walk", "walk", "walk", "attack")), rng.random()))
        if len(spots) == 84:
            break
    for x, y, z, yaw in ((-1.75, 5.0, 2.55, 14), (2.15, 6.5, 3.05, -16), (-3.1, 9.0, 4.3, 10), (1.0, 10.5, 4.6, -6), (3.6, 10.0, 2.6, -14)):
        spots.append(("Drone", x, y, z, yaw, 1.0, "fly", rng.random()))
    crowd(spots, wardrobe(side=RED, dim=0.30, glow=1.0))
    rc.deck(wet=0.85, seed=31, x=(-9, 9), y=(-9, 13))
    haze(0.0014, colour=(1.0, 0.70, 0.70), forward=0.55, low=(-9, -8, -0.4), high=(9, 15, 10))
    lamp(hub - Vector((0, 0.8, 0)), hub - Vector((0, 10, 2.6)), r * 1.7, 5200, (1.0, 0.13, 0.07), haze=True)
    glint(core.spot("CoreSpin", (0, 0, 45)), 420, (0.10, 0.68, 1.0), 0.16)
    glint((0.0, -1.35, 0.30), 9, (0.10, 0.62, 1.0), 0.25)
    lamp((-3.0, -4.6, 4.4), (0, 0, 0.6), 2.0, 70, (0.36, 0.56, 1.0), floor=False)
    for m in (-1, 1):                      # rims: the gate's light, round its edges
        lamp((3.4 * m, 4.4, 3.4), (0, 0, 1.0), 0.8, 190, (1.0, 0.14, 0.07), tall=2.0, floor=False)
    embers((-3.2, -2.6, 0.1), (3.2, 8.0, 4.6), 46, seed=9, size=0.008)
    eye = Vector((0.0, -7.4, 0.95))
    Lens(eye, eye + Vector((0, 10, 0.0)), 38).focus((0, 0, 0.9), 0.9)


def title(v):
    import the_palm
    the_palm.title(v)


def lab(v):
    """Hold on, this may tickle."""
    rc.set_air(stops=((0.0, (0.003, 0.003, 0.006)), (0.42, (0.005, 0.009, 0.018)), (0.72, (0.007, 0.013, 0.027)), (1.0, (0.003, 0.004, 0.011))),
               glows=((0.86, 0.88, 0.36, 0.26, (0.070, 0.032, 0.009), 0.5), (0.24, 0.60, 0.34, 0.20, (0.005, 0.030, 0.066), 0.5)), density=0.075, start=4.6, seed=8.0, fill=(0.10, 0.12, 0.22), light=0.10)

    def clinging(b, p):
        b.loose(p, arms=False)
        p.turn("Chest", pitch=2, roll=4, yaw=-4)
        b.head(p, pitch=15, yaw=-14, roll=-9)
        for side, m in (("L", 1), ("R", -1)):
            b.free(p, side, (21.6 * m, -5.4, 42.0), thumb=(0, 0.15, 1), bend=(1, -0.2, -0.5))
        b.eyes(p, 1.10)

    def waiting(b, p):
        b.foot(p, "L", x=1.6, y=-2.6, yaw=10)
        b.foot(p, "R", x=-1.0, y=0.6, yaw=-6)
        p.move("Hips", x=-1.0, z=-0.8)
        p.turn("Hips", yaw=-8, roll=-4)
    also(robots_squad, "trooper_clips", clinging=clinging, waiting=waiting)
    below = [t for t in rc.load("Trooper")[0] if t[:4] in ("Hips", "Thig", "Shin", "Foot")]
    gap = 0.34
    top = Actor("Trooper", (0.0, 0.0, gap), yaw=10, clip="clinging", skip=[*below, "Gun"], glow=1.15)
    legs = Actor("Trooper", (0.0, 0.0, 0.0), yaw=-4, clip="waiting", skip=only("Trooper", *below))
    upper, lower = top.matrix @ top.pose.world("Chest"), legs.matrix @ legs.pose.world("Hips")

    # Where it comes apart: a plug above, a socket below, what still runs between them.
    gear = wardrobe(side=(1.0, 0.42, 0.06), glow=0.6)
    s = Shape(1)
    s.lathe([(0, 24.6), (6.6, 24.6), (6.6, 23.0), (5.6, 22.2), (3.8, 21.9), (3.8, 20.6), (3.0, 20.0), (0, 20.0)][::-1], 24, "steel", bevel=0)
    for _ in s.around(8, start=22):
        with s.at(4.9, 0, 21.0):
            s.prism(8, 0.62, 1.6, "copper", bevel=0)
    link("Plug", mesh_of(s, gear, 2, "Plug"), upper)
    s = Shape(2)
    s.lathe([(0, 21.0), (6.6, 21.0), (6.8, 22.4), (6.8, 23.6), (5.8, 24.1), (5.0, 23.4), (0, 23.4)], 24, "steel", bevel=0)
    with s.at(z=23.2):
        s.lathe([(2.3, 0), (2.3, 3.4), (1.5, 3.6), (1.5, 6.4), (0.9, 6.9), (0, 6.9)], 16, ["dark", "dark", "steel", "steel", "copper", "copper"], bevel=0)
    link("Socket", mesh_of(s, gear, 2, "Socket"), lower)
    s, rng = Shape(3), random.Random(12)
    for k, paint in enumerate(("copper", "rubber", "accent", "hazard", "dark", "copper", "rubber")):
        a = math.radians(20 + 360 / 7 * k)
        p, q = upper @ Vector((4.4 * math.cos(a), 0.3 + 4.4 * math.sin(a), 21.6)), lower @ Vector((4.0 * math.cos(a + 0.5), 0.3 + 4.0 * math.sin(a + 0.5), 23.8))
        out = Vector((math.cos(a + 0.25), math.sin(a + 0.25), 0)) * K * rng.uniform(3.5, 8.0)
        s.tube([v / K for v in (p, p.lerp(q, 0.25) + out * 0.7, p.lerp(q, 0.62) + out, q + Vector((0, 0, 0.02)))], rng.uniform(0.40, 0.62), paint, sides=8, smooth=6)
    put(mesh_of(s, gear, 2, "Wires"))

    # The claw it hangs from, and holds on to.
    s = Shape(4)
    with s.at(0, 1.5, 62.0):
        s.lathe([(0, -3.0), (4.6, -3.0), (6.6, -1.0), (6.6, 3.4), (5.4, 4.6), (3.4, 5.2), (3.4, 9.0), (2.4, 9.6), (2.4, 90), (0, 90)], 20, ["dark", "steel", "hazard", "hazard", "dark", "dark", "steel", "steel", "steel"], bevel=0)
    for m in (1, -1):
        with s.at(0, 1.5, 62.0, scale=(m, 1, 1)), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):
            own_props.talon(s, [(3.0, 1.0, 5.0, 7.0), (11.5, 1.6, 6.2, 8.0), (20.0, -4.6, 6.4, 8.4), (24.0, -14.0, 5.8, 8.0), (23.4, -24.0, 5.0, 7.0), (19.4, -32.0, 3.8, 5.4), (14.6, -36.4, 1.0, 1.6)], "dark")
            own_props.talon(s, [(12.4, 3.2, 6.4, 6.0), (21.0, -3.4, 6.6, 6.4), (25.4, -13.4, 5.6, 6.0)], "hazard")
        with s.at(0, 1.5, 62.0, scale=(m, 1, 1)):
            s.tube([(4.6, -5.0, 6.4), (18.0, -5.0, -1.2)], 1.5, "dark", sides=12, smooth=1)
            s.tube([(12.0, -5.0, 2.2), (21.6, -5.0, -3.2)], 0.9, "steel", sides=12, smooth=1)
            for x, z in ((4.6, 6.4), (21.4, -3.6)):
                with s.at(x, -3.4, z), s.frame(*model_kit.FRONT):
                    s.prism(16, 2.1, 3.4, "steel", bevel=0.4)
    link("Claw", mesh_of(s, gear, 3, "Claw"), upper)

    # The welder, busy.
    arc = (upper @ Vector((0, 0, 20.0))).lerp(lower @ Vector((0, 0, 30.0)), 0.5) + Vector((-0.07, -0.12, 0.0))
    s = Shape(5)
    base, elbow, wrist, tip = (v / K for v in (Vector((-1.30, 0.30, 0.10)), Vector((-0.66, 0.02, 0.86)), Vector((-0.36, -0.10, 0.72)), arc + Vector((-0.012, -0.006, 0.006))))
    s.bar(base, elbow, 9.0, 8.0, "hazard", up=(0, -1, 0.2), sink=4.0, bevel=1.2, foot=True)
    s.bar(elbow, wrist, 6.6, 6.4, "hazard", up=(0, -1, 0.2), sink=3.2, bevel=1.0, foot=True)
    for at, r in ((elbow, 6.4), (wrist, 4.2)):
        with s.at(at.x, at.y + 1.4 * r / 2, at.z), s.frame(*model_kit.FRONT):
            s.lathe([(0, 0), (r, 0), (r, 1.7 * r), (r * 0.7, 1.9 * r), (r * 0.62, 1.7 * r), (0, 1.7 * r)], 20, ["dark", "dark", "steel", "steel", "dark"], bevel=0)
    with robots_squad.limb(s, tip, wrist, (0, 0, 1)) as l:
        s.lathe([(0.0, 0.2), (0.55, 0), (1.0, 3.6), (1.9, 4.2), (1.9, 9.6), (2.5, 10.0), (2.5, l), (0, l)], 16, ["copper", "copper", "copper", "dark", "dark", "hazard", "dark"], bevel=0)
    s.tube([wrist + Vector((-4, 0, 5)), wrist.lerp(elbow, 0.5) + Vector((2, 0, 9)), elbow + Vector((2, -1, 9)), elbow + Vector((-9, 0, 3)), base.lerp(elbow, 0.4) + Vector((-8, 0, 4))], 1.1, "rubber", sides=10, smooth=6)
    put(mesh_of(s, gear, 3, "Welder"))
    ball(arc, 0.034, soft("Arc", (0.80, 0.92, 1.0), 400.0, 1.2))
    ball(arc, 0.17, soft("Halo", (0.14, 0.46, 1.0), 1.1, 3.4))
    glint(arc, 30, (0.45, 0.72, 1.0), 0.03)
    sparks(arc, (-0.10, -0.45, 0.16), 88, 130, 1.7, seed=5, age=(0.02, 0.58), trail=0.045, width=0.0026)

    # Those who came before, on their shelf, and the lamp.
    rack = wardrobe(dim=0.28, glow=0.0)
    for i, (name, bones, x) in enumerate((("Scrapper", ("Chest", "Jaw"), -1.12), ("Gunbot", ("Head", "Eye", "LidT", "LidB"), -0.46), ("Hazmat", ("Head", "Eyes"), 0.42), ("Gunner", ("Head",), 1.02))):
        mid = rc.load(name, 2)[1].pivot[bones[0]]
        Actor(name, (x, 2.6, 1.36 + 0.04 * (i % 2)), yaw=(-1) ** i * 20, pitch=8, pivot=tuple(mid), skip=only(name, *bones, cuts=2), look=rack, cuts=2)
    s = Shape(6)
    s.bar((-150, 130, 62), (150, 130, 62), 16, 3.4, "grey", bevel=0.8, foot=True)
    for x in (-84, -28, 28, 84):
        s.bar((x, 137, 0), (x, 137, 120), 4, 4, "dark", up=(0, 1, 0), bevel=0.5, foot=True)
    put(mesh_of(s, rack, 1, "Shelf"))
    s = Shape(7)
    s.lathe([(6, 10), (7, 9), (8, 4), (19, -4), (20, -6), (19.4, -6), (7.4, 3.0), (0, 3.4)], 32, ["dark", "hazard", "hazard", "hazard", "steel", "hull", "hull"], bevel=0.4)
    s.tube([(0, 0, 9), (0, 0, 160)], 1.0, "rubber", sides=8, smooth=1)
    with s.at(z=-3.0):
        s.pod(4.4, 4.4, 4.4, "light", n=16, rings=8, bevel=0)
    bulb = Vector((0.70, 0.62, 1.48))
    put(mesh_of(s, wardrobe(side=(1.0, 0.62, 0.28), glow=1.0), 2, "Shade"), bulb, roll=12, size=0.52)
    rc.deck(wet=0.45, seed=8, x=(-5, 5), y=(-4, 6))
    haze(0.010, colour=(0.95, 0.92, 0.88), forward=0.3, low=(-4, -2.5, -0.2), high=(4, 5, 5))
    o = lamp(bulb + Vector((0, 0, -0.06)), (0.0, 0.0, 0.55), 0.18, 170, (1.0, 0.66, 0.34), haze=True)
    o.data.spread, o.visible_glossy = math.radians(105), False       # its image in the puddles would sit under the words
    rc.beam(bulb + Vector((0, 0, -0.02)), Vector((-0.42, -0.30, -1.0)), 1.9, 0.62, (1.0, 0.56, 0.24), 0.16, narrow=0.24, fade=1.6, edge=1.6)
    lamp((-1.5, -2.6, 2.3), (0, 0, 0.9), 1.2, 27, (0.70, 0.82, 1.0), floor=False)          # so its face can be read
    lamp((-1.6, 1.6, 1.7), (0, 0, 0.8), 0.5, 120, (0.12, 0.48, 1.0), tall=1.8, floor=False)
    lamp((1.7, 1.3, 0.9), (0, 0, 0.7), 0.5, 80, (1.0, 0.42, 0.14), tall=1.8, floor=False)
    eye = Vector((0.0, -4.2, 0.80))
    lens = Lens(eye, eye + Vector((0, 10, 0)), 50)
    lens.wide = POSTER[0] / POSTER[1]
    lens.frame([top, legs], 0.355, 0.845, 0.515).focus(top.spot("Head", (0, -8, 42)), 0.9)


def steel_hand(at, point, way, back, fingers, lit="middle", look=None, gold=1.0):
    """Your glove, still: `point` of it (mm, in the hand's own space) is at `at`, its fingers point that way and its back faces that
    way. The two that do the work are gold."""
    import own_gloves
    import render_film as rf
    import render_lessons as rl
    pivots = {node[0]: Vector(node[1]) for node in own_gloves.glove()[0].nodes if node}
    rf.SHELF.clear()                       # (its meshes went with the last picture)
    parts = rf.cast("Glove", 4)[0]
    place = rl.held(at, point, way, back)
    rest, busy = look or wardrobe(side=CYAN, glow=0.9), wardrobe(side=(1.0, 0.50, 0.06), glow=0.9 + 0.8 * gold)
    whose = [None] * 3 + [n for n in (*rl.FINGERS, "thumb") for _ in range(3)]
    for (name, m), mine in zip(own_gloves.wear(own_gloves.hand(**rl.posed(0, (0, fingers)))), whose):
        me = parts[name].copy()
        me.transform(Matrix.Translation(-pivots[name]))
        for material_ in busy if mine in (lit, "thumb") else rest:
            me.materials.append(material_)
        link(f"Glove.{name}", me, place @ m)
    rc.MODELS.clear()
    return place


def scrap_ball(at, size, look_at, roll=0.0, lids=(52, -50), glow=1.3, **dress):
    """The ball: a shockbot, looking at that point with its eye wide open."""
    off = Vector(look_at) - Vector(at)
    yaw, pitch = math.degrees(math.atan2(off.x, -off.y)), math.degrees(math.atan2(-off.z, math.hypot(off.x, off.y)))
    bot = Actor("Shockbot", at, yaw=yaw, pitch=pitch, roll=roll, size=size, side=(1.0, 0.50, 0.06), glow=glow, **dress)
    for lid, turn in zip(("LidT", "LidB"), lids):
        o = bot.objects[lid]
        o.matrix_world = o.matrix_world @ Matrix.Rotation(math.radians(-turn), 4, "X")
    return bot


def penalty(v):
    """The Overlord keeps goal. Of course it does."""
    rc.set_air(stops=((0.0, (0.003, 0.002, 0.007)), (0.44, (0.024, 0.004, 0.012)), (0.60, (0.034, 0.006, 0.020)), (1.0, (0.006, 0.005, 0.022))),
               glows=((0.56, 0.60, 0.40, 0.24, (0.42, 0.030, 0.022), 0.45), (0.06, 0.98, 0.34, 0.26, (0.16, 0.20, 0.34), 0.4)), density=0.030, start=7.5, seed=4.0, fill=(0.16, 0.14, 0.30), light=0.08)
    line, size = 4.6, 2.15
    Actor("BallGoal", (0.30, line, 0), size=1.0, look=wardrobe(side=RED, dim=0.62, glow=1.5, armour=rc.GUNMETAL), cuts=2)

    def guard(p, a):
        nudge(p, "Hips", move=(0, 0, -3.0))
        nudge(p, "Chest", pitch=13)
        nudge(p, "ArmL", roll=-46, pitch=-16)
        nudge(p, "ArmR", roll=46, pitch=-16)
        nudge(p, "ForearmL", roll=-18, pitch=-24)
        nudge(p, "ForearmR", roll=18, pitch=-24)
        rc.gaze(p, "Head", a.inside(Vector((-0.3, 0.0, 0.34))), 0.95)
        nudge(p, "Jaw", pitch=13)
    big = Actor("Overlord", (0.30, line - 0.60, 0), size=size, clip="idle", t=0.0, push=guard, side=RED, armour=rc.GUNMETAL, dim=1.0, glow=1.7, floor=0.0)
    spot, eye = Vector((-0.27, 0.0, 0.335)), Vector((0.0, -3.3, 0.42))
    # It has seen who's in goal, and hopes you've changed your mind.
    bot = scrap_ball(spot, 1.5, eye + Vector((0.10, 0, 0.10)), roll=9)
    rc.deck(wet=0.72, seed=33, x=(-7, 7), y=(-5, 12), tint=(0.046, 0.034, 0.044))
    # The box's lines, and the spot.
    chalk, front_ = rc.emitter("Chalk", (1.0, 0.66, 0.58), 0.9), line - 2.3
    for a, b, w in (((-2.5, front_), (3.1, front_), 0.035), ((-2.5, front_), (-2.5, line), 0.05), ((3.1, front_), (3.1, line), 0.05)):
        a, b = Vector((*a, 0.004)), Vector((*b, 0.004))
        side = Vector((0, 0, 1)).cross((b - a).normalized()) * w
        me = bpy.data.meshes.new("Line")
        me.from_pydata([a - side, a + side, b + side, b - side], [], [(0, 1, 2, 3)])
        me.materials.append(chalk)
        link("Line", me)
    haze(0.0055, colour=(1.0, 0.84, 0.80), forward=0.5, low=(-7, -4.5, -0.3), high=(7, 14, 8))
    # Floodlights, and what comes out of the dark behind it.
    lamp((-3.0, line + 4.0, 5.2), (0.1, line - 2.6, 0.2), 0.5, 1500, (0.90, 0.92, 1.0), haze=True)
    lamp((4.2, line + 3.6, 4.8), (0.3, line - 1.6, 0.6), 0.5, 1100, (1.0, 0.78, 0.70), haze=True)
    lamp((0.30, line + 2.2, 1.6), (0.30, line - 1.5, 0.9), 1.6, 300, (1.0, 0.10, 0.06), haze=True)
    lamp((-1.5, line - 3.0, 0.12), big.spot("Head"), 0.9, 190, (1.0, 0.34, 0.18), floor=False)             # from below, into its face
    lamp((2.6, line - 3.6, 2.8), big.spot("Chest"), 1.4, 260, (0.86, 0.90, 1.0), floor=False)
    lamp((-2.2, -2.3, 2.5), spot, 1.2, 74, (0.86, 0.92, 1.0))                                               # the ball
    lamp((1.7, -2.4, 1.3), spot, 1.0, 30, (1.0, 0.74, 0.48), floor=False)
    lamp((1.2, 1.3, 1.1), spot, 0.5, 80, (1.0, 0.16, 0.10), tall=1.2, floor=False)
    embers((-1.8, -0.6, 0.1), (1.9, 4.0, 2.8), 46, seed=6, size=0.007)
    lens = Lens(eye, eye + Vector((0.0, 10, 0.0)), 44)
    lens.wide = POSTER[0] / POSTER[1]
    lens.data.shift_y = 0.5 - 0.485                                                                         # (the horizon, from the bottom)
    lens.focus(bot.spot("LidT"), 2.4)


def rush(v):
    """All three of them. One after the other, they promised."""
    rc.set_air(stops=((0.0, (0.004, 0.002, 0.007)), (0.46, (0.030, 0.005, 0.012)), (0.62, (0.040, 0.007, 0.024)), (1.0, (0.008, 0.005, 0.026))),
               glows=((0.50, 0.60, 0.42, 0.30, (0.50, 0.040, 0.022), 0.5), (0.94, 0.72, 0.30, 0.34, (0.16, 0.05, 0.34), 0.4), (0.04, 0.66, 0.28, 0.30, (0.42, 0.13, 0.02), 0.4)),
               density=0.032, start=6.5, seed=9.0, fill=(0.18, 0.15, 0.30), light=0.08)
    eye = Vector((0.0, -3.7, 0.44))

    def stare(up=0.0, jaw=0.0, lean=0.0):
        def push(p, a):
            if lean:
                nudge(p, "Chest", pitch=lean)
            if "Head" in p.bones.pivot:
                rc.gaze(p, "Head", a.inside(eye + Vector((0, 0, up))), 0.9)
            if jaw:
                nudge(p, "Jaw", pitch=jaw)
        return push
    dress = dict(side=RED, armour=rc.GUNMETAL, dim=1.0, glow=1.7, floor=0.0)
    last = Actor("Overlord", (0.02, 1.35, 0), size=2.12, clip="taunt", t=0.85, push=stare(jaw=10, lean=8), **dress)
    first = Actor("Foreman", (-0.60, 0.25, 0), yaw=42, size=1.12, clip="hoist", t=0.95, push=stare(), **dress)          # the whole claw in the picture
    second = Actor("Architect", (0.86, 0.20, 0), yaw=-16, size=1.34, clip="taunt", t=0.7, push=stare(), **dress)
    rc.deck(wet=0.74, seed=21, x=(-7, 7), y=(-5, 12), tint=(0.046, 0.034, 0.044))
    haze(0.0065, colour=(1.0, 0.84, 0.80), forward=0.5, low=(-7, -4.5, -0.3), high=(7, 14, 8))
    # What's behind them, and what each of them stands in.
    lamp((0.05, 3.9, 2.9), (0.0, 0.4, 0.9), 1.8, 900, (1.0, 0.12, 0.06), haze=True)
    lamp((-3.4, 3.2, 3.6), (-0.6, 0.2, 0.8), 0.7, 620, (1.0, 0.46, 0.12), haze=True)
    lamp((3.4, 3.0, 3.6), (0.84, 0.2, 0.8), 0.7, 560, (0.62, 0.30, 1.0), haze=True)
    lamp((-2.6, -2.6, 2.6), (-0.8, 0.1, 1.0), 1.3, 110, (0.92, 0.94, 1.0), floor=False)
    lamp((2.6, -2.6, 2.4), (0.84, 0.2, 1.1), 1.3, 100, (0.92, 0.94, 1.0), floor=False)
    lamp((0.9, -1.9, 3.4), last.spot("Head"), 1.2, 210, (0.94, 0.90, 1.0), floor=False)
    lamp((0.0, -0.5, 0.10), last.spot("Head"), 0.8, 120, (1.0, 0.34, 0.18), floor=False)                    # from below, into its face
    embers((-1.8, -1.2, 0.1), (1.9, 3.0, 3.0), 60, seed=11, size=0.007)
    lens = Lens(eye, eye + Vector((0.0, 10, 0.0)), 44)
    lens.wide = POSTER[0] / POSTER[1]
    lens.data.shift_y = 0.5 - 0.455
    lens.focus(Vector((0, 0.1, 0.9)), 4.0)


def flat_glow(at, size, rgb, strength, edge, most=1.0):
    """A round light that lies flat behind something and faces you: hot in the middle, gone at its rim."""
    def build(s):
        flat = s.add("VectorMath", {0: s.add("TexCoord", out="Object"), 1: (1, 0, 1)}, operation="MULTIPLY")
        f = s.math("POWER", s.math("SUBTRACT", 1.0, s.add("VectorMath", {0: flat}, operation="LENGTH", out="Value"), clamp=True), edge)
        return s.add("MixShader", {0: s.math("MULTIPLY", f, most), 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": (*rgb, 1), "Strength": strength})})
    return ball(at, size, material("FlatGlow", build), squash=(1, 0.02, 1))


def save(v):
    """Not today: your palm, from behind the ball."""
    import render_lessons as rl
    rc.set_air(stops=((0.0, (0.003, 0.004, 0.012)), (0.45, (0.010, 0.022, 0.062)), (0.70, (0.014, 0.030, 0.084)), (1.0, (0.006, 0.008, 0.032))),
               glows=((0.42, 0.52, 0.40, 0.34, (0.05, 0.22, 0.40), 0.55),), density=0.035, start=5.0, seed=12.0, fill=(0.20, 0.24, 0.46), light=0.14)
    hit = Vector((0.0, 0.0, 1.62))
    eye = hit + Vector((-0.50, -3.75, -0.42))
    Actor("BallGoal", (0.10, 2.4, 0), yaw=-10, size=1.25, look=wardrobe(side=CYAN, dim=0.8, glow=1.3), cuts=2)
    bot = scrap_ball(hit + Vector((-0.10, -0.44, -0.04)), 1.5, eye + Vector((0.75, 0.0, 0.55)), roll=-20, lids=(34, -24))
    # The arm comes up from the lower right, the fingers spread behind the ball.
    steel_hand(hit, (4, 50, -16), (-0.40, 0.04, 0.92), (0.16, 1, 0.02), rl.WIDE, lit="none", gold=0.0)
    rc.deck(wet=0.7, seed=14, x=(-6, 6), y=(-4, 9))
    haze(0.014, colour=(0.80, 0.90, 1.0), forward=0.4, low=(-6, -3, -0.3), high=(6, 9, 6))
    at = hit + Vector((-0.07, -0.05, -0.02))
    flat_glow(at, 0.70, (0.75, 0.95, 1.0), 6.0, 1.5, most=0.9)
    flat_glow(at + Vector((0, 0.01, 0)), 1.25, (0.20, 0.62, 1.0), 0.9, 1.8, most=0.5)
    sparks(at, (-0.1, -1, 0.1), 84, 190, 3.4, seed=5, age=(0.05, 0.42), trail=0.04, width=0.0065, look=hot(ICE, 34, "Blue"))
    sparks(at, (-0.3, -0.8, 0.6), 74, 60, 2.6, seed=9, age=(0.06, 0.5), trail=0.03, width=0.006)
    lamp((-2.2, -3.0, 3.4), hit, 1.2, 120, (1.0, 0.94, 0.88))
    lamp((2.6, -2.2, 2.6), hit, 0.9, 80, (0.70, 0.86, 1.0), floor=False)
    lamp((1.6, 2.0, 3.4), hit, 0.8, 260, (0.16, 0.62, 1.0), tall=1.6, floor=False)
    lamp((-2.6, 1.6, 1.0), hit, 0.6, 170, (1.0, 0.30, 0.10), tall=1.6, floor=False)
    lens = Lens(eye, hit + Vector((-0.24, 0, 0.42)), 44, tilt=-4.0)
    lens.focus(bot.spot("LidT"), 2.8)


# MARK: Stages

STAGE, LENS = (2560, 1600), 64.0          # 40 mm on a frame 36 mm wide
EYE = Vector((0, 0, 0.40))                # chest height, looking level
LEVEL = 0.48                              # where the horizon is, from the top of the picture
SPOT = Vector((0.64, 2.96, 0))            # where the menu's own robot stands, 1 tall: feet at 72 percent of the height, x at 74


def seen(x, y, far):
    """The point that is seen at (x, y), 0-1 from the top left, this far into a stage."""
    f = LENS / 36
    return Vector(((x - 0.5) * 1.6 / f * far, far, EYE.z - (y - LEVEL) / f * far))


def ground(x, far):
    return Vector((seen(x, 0, far).x, far, 0))


def behind(p):
    """Whether a point is in the patch the menu's robot stands before: nothing small goes there."""
    f = LENS / 36
    return 0.625 < 0.5 + p.x / p.y * f / 1.6 < 0.815 and 0.26 < LEVEL - (p.z - EYE.z) / p.y * f < 0.62


def look_from(eye=Vector((0, 0, 0.40)), lens=64.0, level=0.48):
    """Where a picture is taken from, still looking level along +Y. Without arguments, where the menu's stages are."""
    global EYE, LENS, LEVEL
    EYE, LENS, LEVEL = eye, lens, level


def stage_camera(stop=3.0, sharp=None):
    lens = Lens(EYE, EYE + Vector((0, 10, 0)), LENS).focus(sharp or SPOT, stop)
    lens.data.shift_y = LEVEL - 0.5
    return lens


class Sky(rc.Air):
    """The air of a stage. It is painted where it's seen, 0-1 from the bottom left, but by direction: puddles mirror it too.
    cloudy: how much darker and brighter its clouds are than the air between them."""

    def __init__(self, cloudy=(0.62, 1.38), **kw):
        super().__init__(**kw)
        self.cloudy = cloudy

    def colour(self, s):
        way = s.add("SeparateXYZ", {0: s.add("NewGeometry", out="Incoming")}, out=0).node.outputs
        x = s.math("ADD", 0.5, s.math("MULTIPLY", s.math("DIVIDE", way[0], way[1]), LENS / 36 / 1.6))
        y = s.math("ADD", 1 - LEVEL, s.math("MULTIPLY", s.math("DIVIDE", way[2], way[1]), LENS / 36))
        out = tuple(self.stops[0][1])
        for (h0, _), (h1, c) in zip(self.stops, self.stops[1:]):
            out = s.mix(s.span(y, h0, h1), out, tuple(c))
        wide = s.add("CombineXYZ", {0: s.math("MULTIPLY", x, 1.6), 1: s.math("MULTIPLY", y, 1.7), 2: self.seed})
        cloud = s.add("TexNoise", {"Vector": wide, "Scale": 2.6, "Detail": 7.0, "Roughness": 0.56, "Distortion": 0.5}, noise_dimensions="3D")
        k = s.span(cloud, 0.25, 0.75, *self.cloudy)
        out = s.mix(1.0, out, s.add("CombineXYZ", {0: k, 1: k, 2: k}), "MULTIPLY")
        for gx, gy, across, up, c, *ragged in self.glows:
            dx, dy = (s.math("DIVIDE", s.math("SUBTRACT", a, b), wide_) for a, b, wide_ in ((x, gx, across), (y, gy, up)))
            f = s.math("EXPONENT", s.math("MULTIPLY", s.math("POWER", s.math("ADD", s.math("MULTIPLY", dx, dx), s.math("MULTIPLY", dy, dy)), 0.72), -1.0))
            if ragged:
                f = s.math("MULTIPLY", f, s.span(cloud, 0.5 - 0.42 * ragged[0], 0.74, 1 - ragged[0], 1.0 + 0.5 * ragged[0]))
            f = s.math("MULTIPLY", f, s.math("LESS_THAN", way[1], 0.0))
            out = s.mix(1.0, out, s.mix(1.0, tuple(c), s.add("CombineXYZ", {0: f, 1: f, 2: f}), "MULTIPLY"), "ADD")
        return out

    def looking(self, s):
        """1 for what is seen, straight or in a mirror; 0 for the light things throw on each other."""
        path = s.add("LightPath").node.outputs
        return s.math("MAXIMUM", path["Is Camera Ray"], path["Is Glossy Ray"]), path["Ray Length"]

    def world(self):
        w = bpy.data.worlds.new("Sky")
        bpy.context.scene.world = w
        w.use_nodes = True
        t = w.node_tree
        t.nodes.clear()
        s = rc.Nodes(t)
        up = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Generated")}, out=2)
        lit = s.add("Background", {"Color": s.mix(s.span(up, -0.3, 0.9), tuple(c * 0.12 for c in self.fill), self.fill), "Strength": self.light})
        out = t.nodes.new("ShaderNodeOutputWorld")
        t.links.new(s.add("MixShader", {0: self.looking(s)[0], 1: lit, 2: s.add("Background", {"Color": self.colour(s), "Strength": 1.0})}), out.inputs[0])

    def over(self, s, shader):
        see, far = self.looking(s)
        clear = s.math("EXPONENT", s.math("MULTIPLY", s.math("MAXIMUM", s.math("SUBTRACT", far, self.start), 0.0), -self.density))
        return s.add("MixShader", {0: s.math("MULTIPLY", s.math("SUBTRACT", 1.0, clear), see), 1: shader, 2: s.add("Emission", {"Color": self.colour(s), "Strength": 1.0})})


def set_sky(**kw):
    rc.AIR = Sky(**kw)
    rc.AIR.world()


def mist(far, tall, thick, seed=0.0, low=0.0, wide=60.0, grain=0.5):
    """A bank of haze standing across the picture, the colour of the sky behind it."""
    def build(s):
        x, _, z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
        at = s.add("CombineXYZ", {0: s.math("MULTIPLY", x, grain), 1: seed, 2: s.math("MULTIPLY", z, grain * 2.6)})
        cloud = s.add("TexNoise", {"Vector": at, "Scale": 1.0, "Detail": 5.0, "Roughness": 0.55, "Distortion": 0.3}, noise_dimensions="3D")
        f = s.math("MULTIPLY", s.span(cloud, 0.30, 0.72), s.span(z, low + tall, low))
        f = s.math("MULTIPLY", s.math("MULTIPLY", f, thick), rc.AIR.looking(s)[0])
        return s.add("MixShader", {0: f, 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": rc.AIR.colour(s), "Strength": 1.0})})
    me = bpy.data.meshes.new("Mist")
    me.from_pydata([(-wide, 0, low - 0.05), (wide, 0, low - 0.05), (wide, 0, low + tall), (-wide, 0, low + tall)], [], [(0, 1, 2, 3)])
    me.materials.append(material("Mist", build))
    o = link("Mist", me, Matrix.Translation((0, far, 0)))
    o.visible_shadow = False
    return o


# The arena decks' paints up close: metal, roughness, clear coat, how much brighter than in the game.
rc.STUFF.update({"deck": (0.20, 0.50, 0.0, 0.85), "patch": (0.20, 0.50, 0.0, 0.85), "treadplate": (0.65, 0.40, 0.0, 0.9), "worn": (0.70, 0.40, 0.0, 0.9), "bead": (0.70, 0.42, 0.0, 0.9),
                 "screw": (1.0, 0.28, 0.0, 1.0), "pit": (0.0, 0.80, 0.0, 0.6)})


def rained_on(puddles, rough=1.0, flakes=1.0):
    """A deck after rain. puddles: [(x, y, half as wide, half as deep into the picture, how deep the water)], where they lie on the set.
    flakes: how much of its paint has come off in patches."""
    def build(s):
        here = s.add("NewGeometry", out="Position")
        at = s.add("VectorMath", {0: s.add("TexCoord", out="Object"), 3: 0.001}, operation="SCALE")
        x, y, _ = s.add("SeparateXYZ", {0: here}, out=0).node.outputs
        level = -9.0
        for px, py, a, b, deep in puddles:
            u, v = (s.math("DIVIDE", s.math("SUBTRACT", q, c), r) for q, c, r in ((x, px, a), (y, py, b)))
            level = s.math("MAXIMUM", level, s.math("MULTIPLY", deep, s.math("SUBTRACT", 1.15, s.math("ADD", s.math("MULTIPLY", u, u), s.math("MULTIPLY", v, v)))))
        depth = s.math("ADD", s.math("ADD", level, s.math("MULTIPLY", s.math("SUBTRACT", s.noise(here, 1.6, 6), 0.5), 3.0)), -0.35)
        water, damp = s.span(depth, 0.0, 0.10), s.span(s.math("ADD", depth, s.math("MULTIPLY", s.math("SUBTRACT", s.noise(here, 9.0, 4), 0.5), 0.8)), -1.1, -0.15)
        dry = s.math("SUBTRACT", 1.0, water)
        paint = s.add("Attribute", attribute_name="tint")
        stuff = s.add("SeparateXYZ", {0: s.add("Attribute", attribute_name="stuff", out="Vector")}, out=0).node.outputs
        chip = s.add("Attribute", attribute_name="chip", out="Fac")
        fine, grit = s.noise(at, 260, 5), s.noise(at, 1500, 3)
        drag = s.math("MULTIPLY", s.span(s.noise(at, 90, 3, stretch=(1.0, 9.0, 1.0)), 0.52, 0.74), s.span(s.noise(at, 11, 2), 0.42, 0.66))
        flake = s.span(s.math("ADD", s.noise(at, 130, 5), s.math("MULTIPLY", s.span(s.noise(at, 8, 4), 0.45, 0.68), 0.16)), 0.665, 0.685)
        if flakes != 1.0:
            flake = s.math("MULTIPLY", flake, flakes)
        col = s.mix(s.math("MULTIPLY", s.span(fine, 0.35, 0.72), 0.35), paint, s.mix(1.0, paint, (0.55, 0.55, 0.58), "MULTIPLY"))
        col = s.mix(s.math("MULTIPLY", drag, 0.45), col, (0.026, 0.027, 0.031))
        col = s.mix(s.math("MAXIMUM", s.math("MULTIPLY", flake, 0.8), s.math("MULTIPLY", chip, 0.6)), col, (0.150, 0.148, 0.146))
        k = s.math("SUBTRACT", 1.0, s.math("ADD", s.math("MULTIPLY", damp, 0.28), s.math("MULTIPLY", water, 0.30)))
        col = s.mix(1.0, col, s.add("CombineXYZ", {0: k, 1: k, 2: k}), "MULTIPLY")
        r = s.math("MULTIPLY", s.math("ADD", stuff[1], s.math("MULTIPLY", s.math("SUBTRACT", fine, 0.5), 0.30)), rough)
        r = s.math("ADD", s.math("MULTIPLY", r, s.math("SUBTRACT", 1.0, s.math("MULTIPLY", damp, 0.58))), 0.0)
        r = s.math("ADD", s.math("MULTIPLY", r, dry), s.math("MULTIPLY", water, 0.02))
        bump = s.add("Bump", {"Strength": s.math("MULTIPLY", dry, 0.35), "Distance": 0.004, "Height": s.math("ADD", grit, s.math("MULTIPLY", fine, 1.6))})
        return rc.AIR.over(s, s.add("BsdfPrincipled", {"Base Color": col, "Metallic": s.math("MULTIPLY", s.math("MAXIMUM", stuff[0], s.math("MULTIPLY", flake, 0.7)), dry), "Roughness": r, "Normal": bump}))
    return material("Wet deck", build)


def floor(shape, look, spots):
    """An arena's own deck laid out as far as you can see: [(x, y, yaw)] of its middle."""
    me = mesh_of(shape, [look] * 8, 1, "Deck")
    for x, y, yaw in spots:
        put(me, (x, y, 0), yaw)


def lights(points, rgb, strength, r=0.05):
    """Lamps too far off to be more than a point: the lens makes discs of them."""
    look = material("Far lamp", lambda s: s.add("Emission", {"Color": (*rgb, 1), "Strength": strength}))
    for p in points:
        ball(p, r, look, n=12)


SEA = {"rust": ((0.23, 0.062, 0.026), 0.6), "sea": ((0.030, 0.115, 0.125), 0.6), "slate": ((0.070, 0.085, 0.115), 0.6), "ochre": ((0.33, 0.185, 0.045), 0.6),
       "shadow": ((0.010, 0.013, 0.016), 0.0)}
rc.STUFF["shadow"] = (0.0, 0.95, 0.0, 1.0)


def container(paint, seed=1, sheet=None):
    """A steel box 3.4 long (its doors at -Y), nothing written on it. sheet: another paint for its corrugated walls."""
    s = Shape(seed)
    w, d, h, post = 34.0, 85.0, 72.0, 3.0
    s.box(2 * w - 3, 2 * d - 3, 5, "dark", bevel=0.4)
    for x in (-w + post, w - post):
        for y in (-d + post, d - post):
            with s.at(x, y):
                s.box(2 * post, 2 * post, h, paint, bevel=0.5, foot=True)
                for z in (0, h - 5.4):
                    with s.at(z=z):
                        s.box(2 * post + 1.2, 2 * post + 1.2, 5.4, "grey", bevel=0.6, foot=True)
        for z, t in ((0, 5.0), (h - 4.2, 4.2)):
            with s.at(x, 0, z):
                s.box(4.4, 2 * d - 8, t, paint, bevel=0.6, foot=True)
    for y in (-d + post, d - post):
        for z, t in ((0, 5.0), (h - 4.2, 4.2)):
            with s.at(0, y, z):
                s.box(2 * w - 8, 4.4, t, paint, bevel=0.6, foot=True)

    def folded(length, pitch=9.6, deep=2.4):
        """A corrugated sheet from above, its folds toward -y."""
        n = round((length - 6) / pitch)
        out, x = [(-length / 2, 0)], -n * pitch / 2
        for _ in range(n):
            out += [(x + pitch * k, -deep if 0.3 < k < 0.8 else 0) for k in (0.12, 0.34, 0.66, 0.88)]
            x += pitch
        return out + [(length / 2, 0), (length / 2, 1.4), (-length / 2, 1.4)]
    for turn, off, length in ((90, w - 3.4, 2 * d - 9), (-90, w - 3.4, 2 * d - 9), (180, d - 3.4, 2 * w - 9)):
        with s.at(yaw=turn), s.at(0, -off, 4):
            s.extrude(folded(length), h - 7, sheet or paint, bevel=0)
    with s.at(0, 0, h - 2.6):
        s.box(2 * w - 6, 2 * d - 6, 1.6, paint, bevel=0)
    for m in (1, -1):                      # the doors: a leaf each, two bars with their handles
        with s.at(m * (w - 6) / 2, -d + 3.0, 4.6), s.at(scale=(m, 1, 1)):
            s.box(w - 7.4, 2.2, h - 9, paint, bevel=0.5, foot=True)
            for z in (h * 0.24, h * 0.52):
                with s.at(0, -1.2, z):
                    s.box(w - 12, 1.0, 13, paint, bevel=0.45, foot=True)
            for x in (-7.5, 6.5):
                with s.at(x, -2.6, 0.6):
                    s.prism(8, 0.95, h - 11, "steel", bevel=0.2)
                    for z in (4, 22, 44, 56):
                        with s.at(z=z):
                            s.box(3.4, 2.6, 2.0, "grey", bevel=0.4, foot=True)
                s.bar((x, -3.6, 24), (x + 7, -3.8, 22.5), 1.4, 2.0, "steel", up=(0, -1, 0), bevel=0.3, foot=True)
    return s


def crane():
    """A harbour crane, 11 tall: two portals, a long boom on its stays, the engine house, a cab, a box on its way down."""
    s = Shape(6)
    for y in (-62, 62):
        for x in (-74, 74):
            s.bar((x, y, 0), (x * 0.92, y * 0.9, 332), 15, 15, "slate", up=(0, 1, 0), sink=7.5, bevel=1.2, foot=True)
            with s.at(x, y):
                s.box(34, 20, 12, "dark", bevel=1.5, foot=True)
        s.bar((-72, y * 0.96, 128), (72, y * 0.96, 128), 11, 13, "slate", bevel=1.0, foot=True)
        s.bar((-72, y, 24), (70, y * 0.96, 126), 6, 6, "slate", bevel=0.6, foot=True)
        s.bar((70, y * 0.95, 136), (-68, y * 0.9, 326), 6, 6, "slate", bevel=0.6, foot=True)
    for x in (-68, 68):
        s.bar((x, -58, 326), (x, 58, 326), 12, 12, "slate", bevel=1.0, foot=True)
        s.bar((x * 1.05, -60, 128), (x * 1.05, 60, 128), 9, 10, "slate", bevel=1.0, foot=True)
    for y in (-15, 15):                    # the boom
        s.bar((-196, y, 340), (440, y, 340), 6, 7, "slate", bevel=0.8, foot=True)
        s.bar((-150, y, 362), (400, y, 362), 4, 4, "slate", bevel=0.6, foot=True)
        for i in range(22):
            x = -150 + 25 * i
            s.bar((x, y, 342), (x + 12.5, y, 363), 2.6, 2.6, "slate", up=(0, 1, 0), bevel=0, foot=True)
            s.bar((x + 12.5, y, 363), (x + 25, y, 342), 2.6, 2.6, "slate", up=(0, 1, 0), bevel=0, foot=True)
        s.bar((62, y * 2.6, 336), (40, y * 0.4, 548), 10, 10, "slate", up=(0, 1, 0), sink=5, bevel=1.0, foot=True)
        s.bar((-60, y * 2.6, 336), (36, y * 0.4, 544), 7, 7, "slate", up=(0, 1, 0), sink=3, bevel=0.8, foot=True)
        for x in (-184, 190, 405):
            s.tube([(38, y * 0.4, 546), (x, y, 352)], 1.7, "dark", sides=6, smooth=1)
    with s.at(38, 0, 540):
        s.box(22, 20, 12, "slate", bevel=1.5, foot=True)
    with s.at(-128, 0, 346):
        s.box(92, 54, 46, "ochre", top=(0.96, 0.9, 0, 0), bevel=2.0, foot=True)
    with s.at(158, 0, 306):
        s.box(24, 24, 26, "ochre", top=(1.15, 1.0, 3, 0), bevel=1.6, foot=True)
    with s.at(170.5, 0, 312):
        s.box(3, 18, 14, "gold", bevel=0.5, foot=True)
    with s.at(262, 0, 330):
        s.box(34, 34, 10, "dark", bevel=1.0, foot=True)
    for x, y in ((250, -12), (274, -12), (250, 12), (274, 12)):
        s.tube([(x, y, 332), (x, y, 214)], 0.9, "dark", sides=5, smooth=1)
    with s.at(262, 0, 206):
        s.box(66, 30, 8, "dark", bevel=1.0, foot=True)
    with s.at(262, 0, 134):
        s.box(150, 64, 70, "rust", bevel=1.6, foot=True)
    for x in (-60, 20, 100, 210, 320, 410):  # work lights along the boom
        with s.at(x, 0, 335):
            s.box(9, 7, 4, "gold", bevel=0.6, foot=True)
    return s


def mast():
    """A tower of floodlights, 5.4 tall, its lamps toward -Y."""
    s = Shape(7)
    with s.at(z=0):
        s.box(26, 26, 14, "dark", top=0.8, bevel=1.5, foot=True)
    s.prism(8, 4.4, 262, "slate", top=0.7, bevel=0.4)
    s.bar((-40, 0, 252), (40, 0, 252), 5, 6, "slate", bevel=0.8, foot=True)
    s.bar((-30, 0, 232), (30, 0, 232), 4, 5, "slate", bevel=0.8, foot=True)
    for x, z in ((-32, 258), (-11, 258), (11, 258), (32, 258), (-20, 238), (20, 238)):
        with s.at(x, -5, z, pitch=24):
            s.box(17, 8, 13, "dark", bevel=1.0, foot=True)
            with s.at(0, -4.2, 1.6):
                s.box(14, 1.0, 10, "gold", bevel=0.3, foot=True)
    return s


def docks(v):
    """After the rain, the fight goes on."""
    import own_arena
    import own_city
    own_city.add_paints(SEA, {})
    set_sky(stops=((0.0, (0.004, 0.012, 0.016)), (0.46, (0.012, 0.038, 0.044)), (0.55, (0.018, 0.100, 0.108)), (0.76, (0.016, 0.100, 0.124)), (1.0, (0.007, 0.040, 0.066))),
            glows=((0.735, 0.610, 0.095, 0.125, (2.30, 0.60, 0.050), 0.30), (0.73, 0.56, 0.25, 0.15, (0.62, 0.135, 0.008), 0.5), (0.47, 0.54, 0.22, 0.10, (0.010, 0.110, 0.115), 0.5)),
            density=0.0125, start=7.5, fill=(0.12, 0.30, 0.36), light=0.13, seed=14.0)
    rng = random.Random(3)

    # Container stacks: a street down the left, a corner on the right, a few across the back.
    colours = [c for c in SEA if c != "shadow"]
    boxes, shaded = ({c: mesh_of(container(c, i + 1, sheet), wardrobe(wet=wet, dim=dim), cuts=2, name="Box") for i, c in enumerate(colours)}
                     for sheet, wet, dim in ((None, 0.45, 1.0), ("shadow", 0.0, 0.35)))

    def stack(x, y, high, yaw=0.0):
        for k in range(high):
            put((shaded if x < -4 else boxes)[rng.choice(colours)], (x + rng.uniform(-0.03, 0.03), y + rng.uniform(-0.05, 0.05), 1.445 * k), yaw + (180 if rng.random() < 0.4 else 0) + rng.uniform(-0.6, 0.6))
    for i, high in enumerate((4, 4, 3, 4, 3, 2, 3, 2)):
        stack(-4.7, 8.2 + 3.55 * i, high)
    for y, high in ((16.4, 3), (20.0, 2), (23.6, 3)):
        stack(8.2 + 0.02 * y, y, high)
    for x, y, high, yaw in ((-3.4, 38, 2, 90), (15.0, 36, 2, 90), (0.4, 44, 1, 90)):
        stack(x, y, high, yaw)

    metal = wardrobe(wet=0.3)
    metal[3] = rc.emitter("Flood", (1.0, 0.52, 0.17), 30.0)
    gantry, tower = mesh_of(crane(), metal, cuts=1, name="Crane"), mesh_of(mast(), metal, cuts=1, name="Mast")
    for x, far, yaw, size in ((0.615, 58, 183, 1.0), (0.955, 82, 176, 1.1), (0.42, 100, 10, 1.1)):
        put(gantry, ground(x, far), yaw=yaw, size=size)
    for x, far, yaw in ((0.737, 30, -10), (0.565, 52, 6), (0.86, 46, -16)):
        put(tower, ground(x, far), yaw=yaw)
    skyline([(which, seen(x, 0, far).x, far, tall, yaw, -2) for which, x, far, tall, yaw in (
        (1, 0.52, 128, 24, 20), (4, 0.57, 140, 17, 0), (2, 0.67, 130, 21, 40), (3, 0.79, 136, 23, 10), (5, 0.85, 132, 19, 0), (2, 0.92, 138, 25, 0), (1, 0.98, 130, 20, 0), (3, 0.43, 134, 18, 0), (5, 0.36, 130, 20, 30))],
            dim=0.3, neon=1.3)
    lights([seen(0.44 + 0.56 * rng.random(), rng.uniform(0.448, 0.477), rng.uniform(60, 110)) for _ in range(30)], (1.0, 0.50, 0.15), 14.0, 0.09)
    lights([seen(0.44 + 0.56 * rng.random(), rng.uniform(0.440, 0.474), rng.uniform(60, 110)) for _ in range(12)], (0.30, 0.85, 1.0), 10.0, 0.08)

    # Two of ours hold the street and a third comes up behind; theirs come round the corner, more of them out of the light.
    ours, foes = wardrobe(wet=0.3, glow=1.2), wardrobe(side=RED, wet=0.3, dim=0.55, glow=1.4)
    team = [Actor("Trooper", ground(x, far), yaw=yaw, clip=clip, t=t, cuts=2, look=ours) for x, far, yaw, clip, t in (
        (0.580, 11.0, 98, "attack", 0.02), (0.502, 12.2, 104, "walk", 0.30), (0.546, 19.0, 88, "attack", 0.5))]

    def pounce(p, a):
        nudge(p, "Jaw", pitch=18)
        nudge(p, "ArmR", pitch=-50, roll=24)
        nudge(p, "ArmL", pitch=-60, roll=-24)
    band = [Actor("Scrapper", ground(0.893, 11.8) + Vector((0, 0, 0.46)), yaw=-62, pitch=12, roll=8, size=1.15, clip="fly", t=0.1, push=pounce, cuts=2, look=foes)]
    band += [Actor(name, ground(x, far), yaw=yaw, size=size, clip=clip, t=t, cuts=1, look=foes) for name, x, far, yaw, size, clip, t in (
        ("Gunbot", 0.972, 14.5, -80, 1.0, "attack", 0.03), ("Crusher", 0.818, 40.0, -20, 1.5, "walk", 0.3), ("Trooper", 0.841, 34.0, -14, 1.0, "walk", 0.4))]
    way = (band[0].spot("Chest") - team[0].spot("Chest")).normalized()
    end = muzzle(team[0])
    rc.flash(end, way, 0.30, seed=4, strength=16.0)
    glint(end + way * 0.1, 10, (0.25, 0.80, 1.0), 0.06)
    for look, runs in ((hot(ICE, 26.0, "Shot"), ((0.795, 0.832, 0.407, 11.4),)),
                       (hot(((0.6, 0.0, 0.0), (1.0, 0.06, 0.05), (1.0, 0.55, 0.45)), 26.0, "Red shot"), ((0.915, 0.940, 0.459, 14.5),))):
        rc.ribbons("Shots", [([seen(a, h, far), seen((a + b) / 2, h, far), seen(b, h, far)], 0.011, 1.0) for a, b, h, far in runs], look)
    hit = band[0].spot("Chest") + Vector((-0.24, -0.05, 0.06))
    sparks(hit, (-0.7, -0.2, 0.7), 60, 46, 2.2, seed=6, age=(0.03, 0.5), trail=0.05, width=0.007)
    glint(hit, 6, (1.0, 0.55, 0.2), 0.05)

    floor(own_arena.docks(), rained_on(((0.72, 2.45, 1.10, 0.55, 1.0), (1.55, 4.5, 1.5, 0.85, 1.1), (-0.1, 6.0, 1.3, 0.7, 1.0), (3.0, 8.2, 1.9, 1.0, 1.1), (0.9, 11.8, 2.4, 1.3, 1.0), (4.4, 15.5, 2.6, 2.0, 1.1),
                                        (-1.5, 3.3, 0.9, 0.35, 0.8), (-2.4, 9.5, 1.3, 1.2, 0.9), (2.0, 21, 4.0, 3.0, 1.1), (6.5, 27, 4.0, 4.0, 1.1))),
          [(1.0, 8.2, 180), (1.0, 24.2, 0), (17.0, 16.0, 0), (-15.0, 16.0, 0), (1.0, 40.2, 180), (17.0, 32.0, 180), (-15.0, 32.0, 180)])
    for far, tall, thick, seed in ((15.0, 1.4, 0.16, 1.0), (24.0, 2.6, 0.30, 5.0), (40.0, 5.0, 0.42, 9.0), (70.0, 9.0, 0.5, 13.0)):
        mist(far, tall, thick, seed)
    lamp((6.4, 27.5, 5.4), (0.6, 5, 0.0), 2.4, 4000, SODIUM, floor=False)          # the floodlight behind whoever stands on the spot
    lamp((-1.0, 24, 7.0), (0.5, 8, 0), 3.0, 1300, (0.20, 0.72, 0.85), floor=False)  # the sky's share
    lamp((6.0, 6.5, 4.6), (-4.0, 12, 1.6), 2.0, 300, (0.16, 0.62, 0.75), floor=False)
    lamp((-3.4, 1.0, 3.2), (6.5, 16, 1.5), 1.4, 170, (0.30, 0.55, 0.95), floor=False)
    for at, power, colour in (((5.0, 20, 5.0), 2600, SODIUM), ((-2.0, 9, 6.0), 380, (0.20, 0.72, 0.85))):       # on the deck, with no mirror image of their own
        o = lamp(at, (0.6, 4, 0), 2.0, power, colour)
        o.visible_glossy = False
    embers((0.2, 3.4, 0.05), (4.6, 12, 2.8), 34, seed=9, size=0.006)
    stage_camera(9.0)


def only_on(o, *things):
    """A lamp that lights nothing but these actors and objects."""
    c = bpy.data.collections.new("Lit")
    for t in things:
        for member in (t.objects.values() if hasattr(t, "objects") else [t]):
            c.objects.link(member)
    o.light_linking.receiver_collection = c
    return o


def laid(edge, turn):
    """A deck's own millimetres on the set, its middle `edge` and turned: at(x, y[, z])."""
    m = Matrix.Translation(edge) @ turned(0, 0, turn) @ Matrix.Scale(K, 4)
    return lambda x, y, z=0.0: m @ Vector((x, y, z))


def towers(spots, far_down=0.085):
    """Skylines by where their tips show: [(which 1-5, x, top, far, yaw)]. Their feet are out of sight."""
    out = []
    for which, x, top, far, yaw in spots:
        tip, foot = seen(x, top, far), EYE.z - far_down * far - 1.0
        out.append((which, tip.x, far, tip.z - foot, yaw, foot))
    return out


def traffic(lanes, seed=5):
    """Cars far off, a dash of light each: [(from, to, how many, look)], from and to as (x, y, far)."""
    rng = random.Random(seed)
    for a, b, n, look in lanes:
        a, b, items = seen(*a), seen(*b), []
        way = (b - a).normalized()
        for i in range(n):
            at = a.lerp(b, (i + rng.uniform(0.15, 0.85)) / n) + Vector((0, 0, rng.uniform(-0.10, 0.10)))
            if not behind(at):
                long = rng.uniform(0.0012, 0.0026) * at.y
                items.append(([at - way * long, at, at + way * long * 0.4], 0.00040 * at.y, rng.uniform(0.45, 1.0)))
        rc.ribbons("Cars", items, look)


def moon(at, r, veil=(0.06, 0.93), torn=2.4):
    """Big and orange, its foot in the city's haze. veil: how much of it is hidden, top and bottom; torn: how ragged that is."""
    def look(s):
        here = s.add("TexCoord", out="Object")
        z = s.add("SeparateXYZ", {0: here}, out=2)
        seas = s.span(s.noise(here, 1.5, 5), 0.42, 0.64)
        for scale, deep in ((3.2, 0.30), (7.5, 0.22)):      # craters, every one its own size: a dark floor and a bright rim
            pit = s.add("TexVoronoi", {"Vector": here, "Scale": scale}, out="Distance").node.outputs
            q = s.math("DIVIDE", pit["Distance"], s.span(pit["Color"], 0.2, 0.9, 0.06, 0.30))
            seas = s.math("ADD", seas, s.math("MULTIPLY", s.math("SUBTRACT", s.span(q, 0.95, 0.55), s.math("SUBTRACT", s.span(q, 0.75, 1.0), s.span(q, 1.0, 1.5))), deep))
        face = s.mix(1.0, s.mix(seas, (1.0, 0.50, 0.21), (0.46, 0.155, 0.075)), s.mix(s.span(z, -1.0, 0.6), (0.85, 0.42, 0.50), (1.0, 1.0, 1.0)), "MULTIPLY")
        cloud = s.noise(here, 2.2, 6, stretch=(0.55, 1.0, 3.2))
        f = s.span(s.math("ADD", z, s.math("MULTIPLY", s.math("SUBTRACT", cloud, 0.5), torn)), 0.45, -1.15, *veil)
        return s.add("MixShader", {0: f, 1: s.add("Emission", {"Color": face, "Strength": 1.6}), 2: s.add("Emission", {"Color": rc.AIR.colour(s), "Strength": 1.0})})
    return ball(at, r, material("Moon", look), n=96)


def span_bridge(n):
    """The arena's own bridge, n of them in a row along +X, on an arch of trusses."""
    import own_depths
    s = Shape(5)
    long = 57.0 * n
    for i in range(n):
        with s.at(57.0 * i + 28.5, yaw=90):
            own_depths.bridge(s)

    def low(x):
        return -9.0 - 25.0 * (2 * x / long - 1) ** 2
    for y in (-23, 23):
        for i in range(2 * n):
            x0, x1 = 28.5 * i, 28.5 * (i + 1)
            s.bar((x0, y, low(x0)), (x1, y, low(x1)), 3.6, 4.2, "dark", bevel=0.5, foot=True)
            s.bar((x1, y, -1), (x1, y, low(x1)), 2.4, 2.4, "dark", up=(0, 1, 0), bevel=0.3, foot=True)
            a, b = ((x0, y, low(x0)), (x1, y, -1.5)) if i < n else ((x0, y, -1.5), (x1, y, low(x1)))
            s.bar(a, b, 2.0, 2.0, "dark", up=(0, 1, 0), bevel=0.3, foot=True)
    for x, long_ in ((40, 1.0), (74, 0.7), (92, 1.2), (262, 0.9), (285, 1.3), (318, 0.8)):   # loose ends, streaming in the wind
        s.tube([(x, -23, low(x)), (x - 7 * long_, -23, low(x) - 9 * long_), (x - 21 * long_, -24, low(x) - 14 * long_), (x - 36 * long_, -23, low(x) - 14 * long_), (x - 50 * long_, -22, low(x) - 17 * long_)], 0.8, "rubber", sides=6)
    for i in range(1, 2 * n):
        s.bar((28.5 * i, -23, low(28.5 * i)), (28.5 * i, 23, low(28.5 * i)), 2.6, 2.6, "dark", bevel=0.3, foot=True)
    return s


def pier(seed, side):
    """The top of a tower with nothing on it but a way out: its wall is what you see. The bridge meets it at x = 0, on the side
    `side` (1: the pier lies to the right)."""
    s = Shape(seed)
    rng = random.Random(seed)
    w, d = 330.0, 300.0
    with s.at(side * w / 2, 60, -520):
        s.box(w, d, 519, "dark", bevel=2.0)
    for z, out, t in ((-14, 5, 13), (-60, 3, 7), (-150, 4, 9), (-240, 3, 7)):   # ledges
        with s.at(side * w / 2, 60, z):
            s.box(w + 2 * out, d + 2 * out, t, "grey" if z == -14 else "dark", bevel=1.4)
    for i in range(12):                    # ribs down its face, and what lives between them
        x = side * (14 + 27.5 * i)
        with s.at(x, 60 - d / 2 - 2, -500):
            s.box(5, 7, 487, "dark", bevel=1.0)
        for z in range(-48, -240, -16):
            if rng.random() < 0.30:
                with s.at(x + side * 14, 60 - d / 2 - 0.6, z):
                    s.box(rng.choice((8, 17)), 1.0, 7, rng.choice(("cyan", "magenta", "magenta", "warm")), bevel=0)
    for i in range(11):
        with s.at(side * -2, 60 - d / 2 + 14 + 27 * i, -500):
            s.box(7, 5, 487, "dark", bevel=1.0)
    return s


def heights(v):
    """High over the city, in the wind: ours hold the bridge."""
    import own_arena
    import own_depths
    set_sky(stops=((0.0, (0.008, 0.006, 0.030)), (0.40, (0.040, 0.016, 0.110)), (0.52, (0.040, 0.029, 0.165)), (0.70, (0.013, 0.018, 0.100)), (1.0, (0.003, 0.006, 0.034))),
            glows=((0.735, 0.62, 0.15, 0.19, (0.56, 0.17, 0.12), 0.3), (0.73, 0.49, 0.32, 0.10, (0.26, 0.050, 0.30), 0.5), (0.50, 0.47, 0.24, 0.09, (0.010, 0.080, 0.22), 0.5)),
            density=0.0105, start=9.0, fill=(0.22, 0.20, 0.55), light=0.15, seed=23.0)
    rng = random.Random(8)
    moon(seen(0.735, 0.335, 360), 0.185 * 360 * 36 / LENS)

    dim, lit = [], []
    for spot in ((3, 0.09, -0.10, 40, 10), (1, 0.215, 0.04, 58, 30), (5, 0.33, 0.15, 74, 0), (2, 0.40, 0.10, 90, 20)):
        dim.append(spot)
    dim.append((4, 0.472, 0.235, 96, 30))
    lit += [(1, 0.540, 0.17, 74, 20), (3, 0.585, 0.33, 110, 40), (5, 0.62, 0.395, 130, 0), (2, 0.665, 0.425, 150, 10), (4, 0.79, 0.43, 150, 0), (1, 0.822, 0.385, 125, 0),
            (3, 0.858, 0.30, 96, 10), (2, 0.905, 0.20, 74, 30), (5, 0.955, 0.12, 60, 0), (2, 1.012, -0.04, 52, 20)]
    for i in range(26):                    # what's under us
        lit.append((rng.randint(1, 5), 0.30 + 0.72 * (i + rng.random()) / 26, rng.uniform(0.492, 0.548), rng.uniform(26, 90), rng.uniform(0, 90)))
    skyline(towers(dim), dim=0.16, neon=0.11)
    skyline(towers(lit), dim=0.30, neon=1.35)
    hot_red = hot(((0.5, 0.0, 0.12), (1.0, 0.05, 0.30), (1.0, 0.50, 0.55)), 9.0, "Tail lights")
    traffic([((0.40, 0.300, 78), (1.02, 0.365, 104), 66, hot(ICE, 6.0, "Head lights")), ((1.02, 0.250, 66), (0.44, 0.400, 118), 66, hot_red), ((0.42, 0.462, 60), (1.02, 0.440, 84), 50, hot(ICE, 5.0, "Low lights"))])

    # The bridge, the tower at either end of it, and who is on it.
    a, b, n = Vector((-0.95, 11.0, 0.24)), Vector((5.30, 13.6, 0.24)), 6
    way = (b - a).normalized()
    yaw = math.degrees(math.atan2(way.y, way.x))
    metal = wardrobe(wet=0.25, glow=1.2, neon=0.8)
    put(mesh_of(span_bridge(n), metal, 1, "Bridge"), a, yaw)
    end = a + way * 57 * n * K
    put(mesh_of(pier(3, -1), wardrobe(dim=0.12, neon=0.10), 1, "Pier"), a, yaw)
    put(mesh_of(pier(4, 1), metal, 1, "Pier"), end, yaw)
    ours, foes = wardrobe(wet=0.2, glow=1.2), wardrobe(side=RED, wet=0.2, dim=0.55, glow=1.4)

    def on(t, side=0.0):
        return a + way * (t * 57 * n * K) + Vector((-way.y, way.x, 0)) * side + Vector((0, 0, 0.021))
    chest = seen(0.755, 0.425, 5.2)
    for name, t, side, turn, moment, shots in (("Gunner", 0.236, -0.10, 42, 0.02, ((0.16, 0.27), (0.44, 0.56), (0.74, 0.86))), ("Trooper", 0.150, 0.14, 36, 0.50, ((0.27, 0.37), (0.62, 0.74)))):
        one = Actor(name, on(t, side), yaw=turn, clip="attack", t=moment, cuts=3, look=ours)
        end = muzzle(one, "Barrels" if name == "Gunner" else "Gun")
        aim, path = (end - one.spot("Gun")).normalized(), chest - end
        if name == "Gunner":
            rc.flash(end, aim, 0.26, seed=4, strength=16.0)
            glint(end + aim * 0.1, 10, (0.25, 0.80, 1.0), 0.06)
        rc.ribbons("Shots", [([end + path * k for k in (a, (a + b) / 2, b)], 0.0085, 1.0) for a, b in shots], hot(ICE, 26.0, "Shot"))

    # In the air.
    Actor("Drone", seen(0.948, 0.178, 7.9), yaw=-40, pitch=10, roll=16, clip="fly", t=0.1, pivot=(0, 0, 38), cuts=3, look=foes)
    Actor("Drone", seen(0.846, 0.160, 12.5), yaw=-32, pitch=8, roll=12, clip="fly", t=0.5, pivot=(0, 0, 38), cuts=2, look=foes)
    Actor("Drone", seen(0.592, 0.225, 10.0), yaw=62, pitch=12, roll=-14, clip="fly", t=0.3, pivot=(0, 0, 38), cuts=2, look=ours)

    # Our landing deck, wet, and where it ends.
    turn, edge = -29.7, Vector((2.05, 5.45, 0))
    s = own_arena.Deck(11)
    with s.at(0, -204, -3):
        s.box(760, 352, 1, "pit", bevel=0)
    own_arena.landing(s)
    here = laid(edge, turn)
    wet = rained_on(((1.62, 3.95, 0.98, 0.72, 1.1), (2.9, 4.3, 0.9, 0.6, 1.0), (0.1, 2.5, 0.7, 0.35, 0.9), (1.4, 2.6, 0.7, 0.3, 0.9), (-0.7, 5.6, 1.2, 0.6, 0.9), (-2.6, 5.4, 1.2, 0.8, 0.8)), 0.9)
    put(mesh_of(s, [wet] * 8, 1, "Deck"), here(0, 28), turn)
    s = Shape(4)
    own_depths.gap_lip(s)
    lip = mesh_of(s, wardrobe(wet=0.3, glow=0.9), 2, "Lip")
    for k in range(8):
        put(lip, here(100 * k - 350, 0), turn)

    for far, tall, thick, seed, low in ((5.6, 0.16, 0.30, 21.0, 0.0), (9.0, 1.6, 0.30, 2.0, -1.5), (17.0, 2.4, 0.42, 5.0, -2.2), (30.0, 4.4, 0.45, 9.0, -3.6), (55.0, 7.0, 0.5, 13.0, -5.0), (95.0, 13.0, 0.5, 17.0, -8.0)):
        mist(far, tall, thick, seed, low)
    lamp((8.4, 34, 7.6), (1.8, 10, 0.4), 2.6, 5600, (1.0, 0.52, 0.27), floor=False)        # the moon's
    lamp((-2.0, 21, 8.5), (1.6, 11, 0.4), 3.0, 1300, (0.34, 0.33, 1.0), floor=False)       # the sky's
    lamp((3.6, 5.0, 4.4), (1.8, 12, 0.6), 2.0, 300, (0.42, 0.40, 1.0), floor=False)
    lamp((3.4, 9.0, -4.6), (3.4, 12.6, 0.2), 2.4, 560, (0.90, 0.14, 0.80), floor=False)     # the streets'
    lamp((-1.6, 9.4, -4.0), (0.4, 11.6, 0.2), 2.0, 330, (0.10, 0.60, 1.0), floor=False)
    for at, power, colour in (((5.4, 21, 5.4), 2300, (1.0, 0.50, 0.26)), ((-2.0, 9, 6.0), 420, (0.36, 0.34, 1.0))):     # on the deck, with no mirror image of their own
        lamp(at, (0.6, 4, 0), 2.0, power, colour).visible_glossy = False

    stage_camera(9.0)


def painted(shape, *names):
    """A shape's faces in these paints."""
    want = [code(n) for n in names]
    return [f for f in shape.bm.faces if f[shape.paint] in want]


def hall(across, glows=(), clear=behind, ribs=5200, spit=260):
    """The reactor hall, its shaft at `across` in the picture: the floor, the ring, a small sun in its claws, ribs up into the
    dark. clear: where no sparks fly. ribs: the light on them. spit: how many sparks. Gives the shaft's middle and the sun's."""
    import own_arena
    import own_depths
    set_sky(stops=((0.0, (0.0030, 0.0014, 0.0016)), (0.48, (0.012, 0.0036, 0.0026)), (0.66, (0.0060, 0.0020, 0.0024)), (1.0, (0.0014, 0.0008, 0.0020))),
            glows=((across, 0.45, 0.13, 0.085, (4.2, 1.70, 0.42)), (across, 0.49, 0.17, 0.12, (0.34, 0.068, 0.008), 0.5), (across, 0.62, 0.32, 0.30, (0.030, 0.0040, 0.0022), 0.6), *glows),
            density=0.020, start=9.5, fill=(0.40, 0.16, 0.12), light=0.030, seed=5.0)
    rng = random.Random(6)
    big = 1.35
    pit = ground(across, 7.6)

    # The floor, its hole open, the ring round it, and what burns inside.
    s = own_arena.core()
    s.bm.faces.ensure_lookup_table()
    bmesh.ops.delete(s.bm, geom=[f for f in painted(s, "pit") if f.calc_center_median().z < -2.2 and f.calc_area() > 5000], context="FACES")
    with s.at(z=-3.4):
        s.ring(48, 50, 536, 1.0, "pit", bevel=0)
    oily = rained_on([(pit.x + x, y, a, b, deep) for x, y, a, b, deep in ((-0.44, 4.3, 1.5, 0.7, 1.0), (1.06, 4.9, 1.0, 0.5, 1.0), (-1.14, 2.8, 0.9, 0.4, 0.9), (0.16, 2.9, 0.8, 0.35, 0.9), (-2.44, 6.4, 1.3, 0.8, 0.9),
                                                                          (-4.14, 5.2, 1.2, 0.7, 0.8), (3.06, 7.4, 1.2, 0.9, 0.9))], 0.72)
    put(mesh_of(s, [oily] * 8, 1, "Deck"), pit, 0, size=big)
    warm = wardrobe(side=RED, wet=0.1, glow=1.0)
    collar, _ = own_depths.shaft_collar()
    put(mesh_of(collar, warm, 2, "Collar"), pit, 8, size=big)
    s = Shape(9)
    s.lathe([(46.5, -90), (46.5, -26), (45.6, -25), (45.6, -13), (46.5, -12), (46.5, 0.4)], 96, "dark", bevel=0)
    put(mesh_of(s, warm, 1, "Shaft"), pit, 0, size=big)
    grip, _ = own_depths.reactor_core()    # its light is in paints that are black to anybody else: ours instead
    bmesh.ops.delete(grip.bm, geom=painted(grip, "heart"), context="FACES")
    for f in painted(grip, "ember"):
        f[grip.paint] = code("dark")
    heart = pit + Vector((0, 0, -0.62))
    put(mesh_of(grip, wardrobe(side=RED, dim=0.10, glow=2.4), 2, "Grip"), heart, 14, size=big)

    def star(s):
        at = s.add("TexCoord", out="Object")
        boil = s.noise(at, 3.4, 6)
        return s.add("Emission", {"Color": s.mix(s.span(boil, 0.38, 0.62), (1.0, 0.36, 0.055), (1.0, 0.78, 0.46)), "Strength": s.math("ADD", 5.0, s.math("MULTIPLY", s.span(boil, 0.35, 0.70), 16.0))})
    centre = heart + Vector((0, 0, 13.5 * K * big))
    ball(centre, 19.5 * K * big, material("Heart", star), n=96)

    s = Shape(3)
    s.bar((0, 0, 0), (0, 0, 240), 30, 44, "dark", up=(0, 1, 0), sink=22, bevel=3.0, foot=True)
    s.bar((0, 0, 232), (0, -80, 420), 28, 40, "dark", up=(0, 1, 0.4), sink=20, bevel=3.0, foot=True)
    s.bar((0, -76, 414), (0, -260, 560), 26, 36, "dark", up=(0, 1, 1), sink=18, bevel=3.0, foot=True)
    for f in s.bm.faces:
        f[s.wear] = 0.0
    rib = mesh_of(s, wardrobe(side=RED, dim=0.8, glow=0.8), 1, "Rib")
    row = []
    for k in range(-5, 6):
        a = math.radians(90 - 17 * k + 8.5)
        row.append(put(rib, pit + Vector((13.0 * math.cos(a), 13.0 * math.sin(a), 0)), math.degrees(a) - 90, size=1.6))

    for far, tall, thick, seed, low in ((7.6, 1.5, 0.55, 2.0, -0.1), (8.7, 1.5, 0.32, 6.0, -0.1), (12.0, 2.6, 0.35, 9.0, 0.0), (17.0, 5.0, 0.4, 12.0, 0.0)):
        mist(far, tall, thick, seed, low, grain=0.9)
    glint(centre, 1000, (1.0, 0.46, 0.15), 0.22, floor=False)              # from inside the claws: their shadows go up the walls
    glint(centre + Vector((0, 0, 0.9)), 220, (1.0, 0.44, 0.13), 0.5).visible_glossy = False       # on the floor
    only_on(lamp(pit + Vector((0, 0.5, 0.5)), pit + Vector((0, 9, 4.0)), 2.0, ribs, (1.0, 0.36, 0.08)), *row)
    for turn, lean, k in ((178, 33, 0.60), (4, 38, 0.50), (150, 16, 0.35)):       # light between the claws
        a, b = math.radians(turn), math.radians(lean)
        rc.beam(centre + Vector((0, 0.3, 0.2)), (math.cos(a) * math.sin(b), math.sin(a) * math.sin(b), math.cos(b)), 6.0, 0.62, (1.0, 0.27, 0.050), 0.34 * k, narrow=0.16, fade=2.0, edge=2.2)
    items = []
    for _ in range(spit):                  # what it spits, going up in its own heat
        a, r, z = rng.uniform(0, 2 * math.pi), rng.uniform(0.2, 1.0), 4.4 * rng.random() ** 1.5
        at = pit + Vector((math.cos(a) * r * (1 + 0.45 * z), math.sin(a) * r * (1 + 0.3 * z), 0.2 + z))
        if not clear(at) and rng.random() < 0.6 and at.z < EYE.z + 0.34 / (LENS / 36) * at.y:
            d = Vector((0.25 * math.cos(a) + rng.uniform(-0.2, 0.2), 0.0, 1.0)).normalized() * rng.uniform(0.02, 0.085)
            items.append(([at - d, at, at + d], rng.uniform(0.0028, 0.0060), rng.uniform(0.35, 1.0) * (1 - 0.13 * z)))
    rc.ribbons("Sparks", items, hot())
    embers((pit.x - 2.1, 4.2, 0.1), (pit.x + 2.4, 6.4, 2.4), 26, seed=9, size=0.006)
    stage_camera(9.0)
    return pit, centre


def court(spots, look, you, cuts=2):
    """Robots standing round, their faces turned to `you`: [(name, x, how far off, size, t)]."""
    def stare(p, m):
        if "Head" in p.bones.pivot:
            rc.gaze(p, "Head", m.inside(you), 0.7)
    out = []
    for name, x, far, size, t in spots:
        at = ground(x, far)
        out.append(Actor(name, at, yaw=math.degrees(math.atan2(you.x - at.x, at.y - you.y)), size=size, clip="idle", t=t, push=stare, cuts=cuts, look=look))
    return out


def embered(**dress):
    """Their side in the hall: dark, its eyes a deeper red than the light round it."""
    out = wardrobe(side=RED, glow=0.6, **dress)
    out[2] = rc.emitter("Eyes", (1.0, 0.022, 0.010), 1.9)
    return out


def core(v):
    """The shaft from its rim. Whoever stands on the spot stands in its light; the court waits in two ranks, all eyes on you."""
    pit, centre = hall(0.740, glows=((0.740, 0.66, 0.135, 0.34, (0.46, 0.100, 0.014), 0.40), (0.740, 0.50, 0.34, 0.060, (0.46, 0.100, 0.012), 0.35)), ribs=1500, spit=130)
    rng, rank = random.Random(4), []
    for k, (left, right) in enumerate((("Scrapper", "Trooper"), ("Trooper", "Scrapper"), ("Gunner", "Trooper"), ("Mech", "Crusher"))):
        for side, name in ((-1, left), (1, right)):
            far = 12.6 + 2.1 * k
            rank.append((name, 0.740 + side * 3.0 / far, far, {"Scrapper": 1.15, "Mech": 1.4, "Crusher": 1.6}.get(name, 1.0), rng.random()))
    them = court(rank, embered(dim=0.10), Vector((0.95, 5.0, 0.55)))
    for x in (-4.0, 7.0):
        only_on(lamp((x, 24, 5.0), (1.6, 15.5, 0.7), 1.0, 1100, (1.0, 0.16, 0.04), tall=3.0), *them)


def boss(v):
    """The tyrant receives. For where nothing is written over it but a line at the foot."""
    def clear(p):
        f = LENS / 36
        return abs(0.5 + p.x / p.y * f / 1.6 - 0.515) < 0.10 and 0.48 - (p.z - EYE.z) / p.y * f < 0.45
    pit, centre = hall(0.515, clear=clear)
    foes, you = embered(dim=0.24), Vector((0.3, 1.0, 0.45))

    def loom(p, m):
        nudge(p, "Chest", pitch=12, roll=-3, yaw=-8)
        nudge(p, "ArmL", pitch=-30, roll=-20, yaw=10)
        nudge(p, "ForearmL", pitch=-50, roll=6)
        rc.gaze(p, "Head", m.inside(you), 0.85)
        nudge(p, "Jaw", pitch=11)
    tyrant = Actor("Overlord", pit + Vector((0.10, 2.75, 0)), yaw=-4, size=2.75, clip="idle", t=0.0, push=loom, cuts=4, look=embered(size=2.75, dim=0.24))
    left = court((("Scrapper", 0.268, 9.4, 1.15, 0.1), ("Gunbot", 0.190, 10.4, 1.0, 0.3), ("Trooper", 0.318, 12.8, 1.0, 0.7), ("Hazmat", 0.125, 12.0, 1.0, 0.5)), foes, you)
    right = court((("Crusher", 0.735, 10.2, 1.5, 0.2), ("Scrapper", 0.842, 9.2, 1.15, 0.6), ("Gunner", 0.905, 11.0, 1.0, 0.5), ("Trooper", 0.665, 13.0, 1.0, 0.4)), foes, you)
    face = [o for title, o in tyrant.objects.items() if title in ("Chest", "Head", "Jaw", "Reactor", "ArmL", "ArmR", "ForearmL", "ForearmR") or title.startswith(("Rib", "Talon"))]
    only_on(lamp(tyrant.spot("Chest", (0, -20, 12)), tyrant.spot("Head", (0, -3, 40)), 0.35, 190, (1.0, 0.50, 0.17)), *face)      # from below, hard, into its face
    only_on(lamp(pit + Vector((-1.0, 0.7, 0.10)), left[0].spot("Chest"), 0.3, 50, (1.0, 0.46, 0.14)), *left)
    only_on(lamp(pit + Vector((0.9, 0.9, 0.10)), right[0].spot("Chest"), 0.3, 70, (1.0, 0.46, 0.14)), *right)
    for x in (-5.0, 5.5):                  # rims, so its back is somewhere
        only_on(lamp((pit.x + x, 17, 6.2), pit + Vector((0.16, 2.7, 1.7)), 1.0, 1500, (1.0, 0.05, 0.03), tall=3.0), tyrant, *left, *right)


# MARK: Close to the lens

def tucked(actor, left, top):
    """Slides a thing across the picture until it starts there, 0-1 from the top left."""
    p, f = actor.points(), LENS / 36
    x, y, far = 0.5 + p[:, 0] / p[:, 1] * f / 1.6, 0.48 - (p[:, 2] - EYE.z) / p[:, 1] * f, p[:, 1].mean()
    by = Matrix.Translation(((left - x.min()) * 1.6 / f * far, 0, (y.min() - top) / f * far))
    for o in actor.objects.values():
        o.matrix_world = by @ o.matrix_world
    return actor


def cables(runs, look):
    """[(points as (x, y, far), thickness)]: hoses and cables, hanging where the picture shows them."""
    s = Shape(3)
    for points, r in runs:
        s.tube([tuple(seen(*q) / K) for q in points], r, "rubber", sides=10, smooth=6)
    put(mesh_of(s, look, 1, "Cables"))


def post(x, far, wide, look):
    """An upright at the left edge, its bolts and all."""
    s = Shape(2)
    with s.at(0, 0, -30):
        s.box(wide, wide, 80, "dark", bevel=0.8)
    for z in range(-24, 48, 6):
        with s.at(wide * 0.18, -wide / 2, z), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):
            s.bolt(0, 0, 0, r=0.30, h=0.25)
    at = seen(x, 0.5, far)
    put(mesh_of(s, look, 2, "Post"), (at.x, far, 0), yaw=14)


def near_docks():
    """A crate somebody left there, and what was plugged into it."""
    rc.set_air(fill=(0.10, 0.26, 0.32), light=0.10)
    dark = wardrobe(dim=0.30, wet=0.4, glow=0.0)
    tucked(Actor("SupplyCrate", (0.62, 1.15, 0.0), yaw=-32, size=0.44, look=wardrobe(dim=0.45, wet=0.5, glow=0.20)), 0.884, 0.580)
    cables([([(1.02, 0.300, 1.1), (0.972, 0.420, 1.1), (0.952, 0.500, 1.08), (0.950, 0.580, 1.08), (0.968, 0.625, 1.14)], 0.36), ([(1.02, 0.215, 1.1), (0.985, 0.330, 1.1), (0.976, 0.500, 1.1), (1.02, 0.660, 1.1)], 0.26)], dark)
    post(0.003, 1.0, 1.5, dark)
    lamp((-1.2, 2.6, 1.3), (0.5, 1.1, 0.30), 0.5, 60, SODIUM)
    lamp((0.0, 0.1, 1.3), (0.5, 1.1, 0.25), 0.6, 2.6, (0.20, 0.62, 0.78))


def near_heights():
    """One of theirs that didn't make it over."""
    rc.set_air(fill=(0.20, 0.18, 0.50), light=0.12)
    dark = wardrobe(dim=0.30, glow=0.0)
    tucked(Actor("Drone", (0.6, 1.25, 0.2), yaw=-26, pitch=-16, roll=32, size=0.27, pivot=(0, 0, 38), look=wardrobe(side=RED, dim=0.45, glow=0.018)), 0.886, 0.570)
    cables([([(0.984, -0.02, 1.1), (0.978, 0.140, 1.1), (0.984, 0.300, 1.1), (1.02, 0.420, 1.1)], 0.30), ([(1.004, -0.02, 1.15), (0.990, 0.180, 1.15), (0.994, 0.330, 1.15), (0.976, 0.440, 1.15), (0.950, 0.490, 1.2)], 0.22)], dark)
    post(0.003, 1.0, 1.5, dark)
    lamp((-0.6, 5.5, 1.7), (0.5, 1.2, 0.25), 0.5, 120, (1.0, 0.50, 0.26))
    lamp((0.2, 0.2, 1.6), (0.5, 1.1, 0.2), 0.6, 2.0, (0.45, 0.35, 1.0))


def near_core():
    """The last one of ours who came this far."""
    rc.set_air(fill=(0.40, 0.14, 0.10), light=0.05)
    dark = wardrobe(dim=0.26, glow=0.0)
    tucked(Actor("Trooper", (0.6, 1.2, 0.2), yaw=-30, pitch=-12, roll=64, size=0.42, skip=only("Trooper", "Head", "Eyes"), pivot=(0, 0, 41), look=wardrobe(dim=0.42, glow=0.011)), 0.888, 0.590)
    cables([([(0.980, -0.02, 1.1), (0.974, 0.160, 1.1), (0.982, 0.300, 1.1), (0.970, 0.400, 1.1), (0.978, 0.440, 1.1)], 0.34), ([(0.998, -0.02, 1.15), (0.988, 0.240, 1.15), (0.994, 0.460, 1.15), (0.982, 0.540, 1.15)], 0.24)], dark)
    post(0.003, 1.0, 1.5, dark)
    lamp((-0.5, 5.0, 0.35), (0.5, 1.2, 0.25), 0.6, 130, (1.0, 0.42, 0.10))
    lamp((0.2, 0.2, 1.4), (0.5, 1.1, 0.2), 0.6, 1.2, (1.0, 0.12, 0.08))


FRONTS = {"key-docks-front": near_docks, "key-heights-front": near_heights, "key-core-front": near_core}


def front(folder, name, shot):
    """A layer of nothing but that: see-through, soft, gone before the picture's own edge and before the row of missions."""
    fresh(STAGE)
    bpy.context.scene["cutout"] = True
    FRONTS[name]()
    stage_camera(4.0)
    big, small, samples = SHOTS[shot]
    img = rc.render(round(STAGE[0] * big), round(STAGE[1] * big), samples * 2)
    img = rc.shrunk(img, small) if small > 1 else img
    h, w = img.shape[:2]
    img = np.maximum(rc.blurred(img, 0.0016 * h), 0)
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    x, y = (x + 0.5) / w * 1.6, (y + 0.5) / h
    r = 0.075                              # the window's round corners
    off = np.hypot(np.maximum(np.maximum(r - x, x - 1.6 + r), 0), np.maximum(np.maximum(r - y, y - 1 + r), 0))
    img *= (eased(off, r, r - 0.030) * eased(y, 0.800, 0.735))[..., None]
    done = shot in ("final", "best", "stage")
    os.makedirs(os.path.join(folder, "out" if done else "look"), exist_ok=True)
    save_cut(os.path.join(folder, "out" if done else "look", f"{name}.png"), cutout(img, bloom=0.0))


# MARK: Developing

def graded(img, calm, bloom=0.10, vignette=0.40, vivid=1.0, lift=(0.0016, 0.0010, 0.0042)):
    """Bloom on the lights, darker toward the edges, and calm where the menu writes: {side: (from, to, how dark)}, 0-1 from the
    top left."""
    h, w = img.shape[:2]
    rgb = np.minimum(img[..., :3], 40.0)
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    rgb = np.maximum(lum[..., None] + (rgb - lum[..., None]) * vivid, 0)
    bright = np.minimum(rgb, 14.0) * eased(lum, 0.7, 2.4)[..., None]
    glow = sum(k * rc.blurred(bright, s * min(h, w) / 640) for s, k in ((2.0, 0.55), (6.0, 0.60), (18.0, 0.55), (52.0, 0.50)))
    rgb = rgb + bloom * glow
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    x, y = (x + 0.5) / w, (y + 0.5) / h
    shade = 1 - vignette * eased(np.hypot((x - 0.5) * 1.1, y - 0.46), 0.30, 0.80)
    for side, (a, b, k) in calm.items():
        shade *= 1 - k * eased(x if side == "left" else y, a, b)
    return np.maximum(rgb * shade[..., None], 0) + np.array(lift, dtype=np.float32)


POSTER = (840, 1200)
FOOT = {"bottom": (0.56, 0.84, 0.86)}
MENU = {"left": (0.58, 0.32, 0.87), "top": (0.17, 0.02, 0.62), "bottom": (0.70, 0.90, 0.80)}
PICTURES = {"title": (title, STAGE, {"bottom": (0.70, 1.0, 0.45)}),
            "key-docks": (docks, STAGE, MENU | {"left": (0.58, 0.32, 0.77), "bottom": (0.69, 0.87, 0.83)}),
            "key-heights": (heights, STAGE, MENU), "key-core": (core, STAGE, MENU), "key-boss": (boss, STAGE, {"bottom": (0.72, 0.88, 0.88)}),
            "poster-gauntlet": (gauntlet, POSTER, FOOT), "poster-daily": (daily, POSTER, FOOT), "poster-siege": (siege, POSTER, {"bottom": (0.62, 0.82, 0.93), "top": (0.22, 0.0, 0.55)}), "poster-lab": (lab, POSTER, {"bottom": (0.63, 0.82, 0.92)}),
            "poster-ball": (penalty, POSTER, FOOT), "poster-rush": (rush, POSTER, FOOT), "feat-save": (save, rc.SIZE, {})}
SHOTS = {"draft": (0.42, 1, 28), "half": (0.75, 1, 64), "final": (1.0, 1, 192), "best": (2.0, 2, 72), "stage": (1.0, 1, 128)}     # how big it's rendered, how much that's shrunk, samples


def fresh(size):
    look_from()
    rc.MODELS.clear()
    rc.STUDIO.clear()
    rc.SIZE = size
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make(folder, name, shot):
    what, _, variant = name.partition(":")
    build, size, calm = PICTURES[what]
    fresh(size)
    build(variant)
    rc.finish_lamps()
    big, small, samples = SHOTS[shot]
    img = rc.render(round(size[0] * big), round(size[1] * big), samples)
    img = rc.shrunk(img, small) if small > 1 else img
    done = shot in ("final", "best", "stage")
    rc.save(os.path.join(folder, "out", f"{what}.jpg") if done else os.path.join(folder, "look", f"{what}{variant}.jpg"), rc.shown(graded(img, calm, vivid=1.18 if size == STAGE else 1.0)), quality=88 if done else 90)


# MARK: The icon

def studio(warm=1.0):
    """Light for a face with nothing round it."""
    rc.set_air(fill=(0.26, 0.22, 0.52), light=0.30)
    lamp((-0.95, -1.55, 1.25), (0, 0, 0), 0.9, 34 * warm, (1.0, 0.95, 0.90))
    lamp((-1.15, 0.85, 0.75), (0, 0, 0), 0.4, 60, (0.10, 0.70, 1.0), tall=1.2)
    lamp((1.15, 0.75, 0.35), (0, 0, 0), 0.4, 70, (1.0, 0.12, 0.62), tall=1.2)
    lamp((0.6, -1.1, -1.0), (0, 0, 0), 0.8, 5, (0.45, 0.25, 1.0)).visible_glossy = False


def square_lens():
    lens = Lens((0.0, -1.10, 0.36), (0, 0, 0), 52)
    lens.wide = 1.0
    return lens


def islands(me, slot):
    """The loose pieces of a mesh that are made of one of its materials, as sets of vertices."""
    out = []
    for f in me.polygons:
        if f.material_index == slot:
            mine, rest = set(f.vertices), []
            for other in out:
                if other & mine:
                    mine |= other
                else:
                    rest.append(other)
            out = rest + [mine]
    return out


def grin():
    """The middle layer: a Scrapper's face."""
    studio()

    def smile(p, a):
        nudge(p, "Jaw", pitch=7)
        p.fixed["Jaw"] = p.fixed["Jaw"] @ Matrix.Translation((0, -3, 21)) @ Matrix.Diagonal((1.06, 1.06, 1.12, 1)) @ Matrix.Translation((0, 3, -21))
    face = Actor("Scrapper", (0, 0, -0.015), yaw=17, pitch=0, roll=-9, push=smile, pivot=(0, 0, 27), skip=only("Scrapper", "Chest", "Jaw"), glow=1.1)
    me = face.objects["Chest"].data
    pieces = [vs for vs in islands(me, 2) if np.mean([me.vertices[i].co.y for i in vs]) < -8]
    wide = sorted(pieces, key=lambda vs: min(me.vertices[i].co.x for i in vs) - max(me.vertices[i].co.x for i in vs))[:2]      # the eyes, a touch bigger
    for vs in wide:
        x, z = (sum(f([me.vertices[i].co[k] for i in vs]) for f in (min, max)) / 2 for k in (0, 2))
        print(f"EYE at {x:.1f} {z:.1f}, {len(vs)} points")
        for i in vs:
            co = me.vertices[i].co
            co.x, co.z, co.y = x + (co.x - x) * 1.14, z + (co.z - z) * 1.14, co.y - 0.45
    square_lens().frame([face], 0.123, 0.905, 0.494)


def loose():
    """The front layer: it has a screw loose. Two, in fact."""
    studio()
    s = Shape(8)
    s.prism(6, 5.2, 4.2, "gold", bevel=0.8, foot=True)
    with s.at(z=4.0):
        s.lathe([(3.6, 0), (3.6, 0.5), (2.6, 0.9), (0, 0.9)], 24, "gold", bevel=0)
    s.lathe([(0, -12.0), (2.0, -12.0)] + [(r, -11.4 + 1.9 * i + z) for i in range(6) for r, z in ((2.5, 0.0), (3.1, 0.55), (3.1, 0.95), (2.5, 1.5))] + [(2.5, 0), (0, 0)], 28, "steel", bevel=0)
    me = mesh_of(s, wardrobe(glow=0.12), 3, "Screw")
    lens = square_lens()
    for x, y, pitch, roll, yaw, size in ((0.764, 0.796, 34, 42, 0, 0.24), (0.212, 0.782, 30, -40, 0, 0.18)):
        put(me, lens.point(x, y, 0.80), yaw=yaw, pitch=pitch, roll=roll, size=size)


def glow_back(n):
    """The back layer: teal light in violet air, and one soft beam."""
    y, x = np.mgrid[0:n, 0:n].astype(np.float32)
    x, y = (x + 0.5) / n * 2 - 1, 1 - (y + 0.5) / n * 2
    r = np.hypot(x - 0.06, y + 0.02)

    def tint(rgb, k):
        return np.array(rgb, dtype=np.float32) * k[..., None]
    img = tint((0.030, 0.012, 0.110), np.ones_like(r)) + tint((0.10, 0.026, 0.30), np.exp(-(r / 0.95) ** 2)) + tint((0.012, 0.42, 0.46), np.exp(-(r / 0.52) ** 2))
    a = math.radians(62)
    along, across = x * math.cos(a) + y * math.sin(a), -x * math.sin(a) + y * math.cos(a)
    beam = np.exp(-(across / (0.17 + 0.17 * (along + 1))) ** 2) * eased(along, -0.9, 1.1)
    img = img + tint((0.10, 0.44, 0.60), beam * 0.75)
    return img * (1 - 0.45 * eased(np.hypot(x, y), 0.55, 1.1))[..., None]


def cutout(img, bloom=0.08):
    """A render over nothing, developed: colour and how solid it is, 0-1."""
    a = np.clip(img[..., 3:], 0, 1)
    lum = img[..., :3] @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    bright = np.minimum(img[..., :3], 14.0) * eased(lum, 0.7, 2.4)[..., None]
    glow = sum(k * rc.blurred(bright, s * img.shape[0] / 640) for s, k in ((2.0, 0.5), (7.0, 0.6), (20.0, 0.6)))
    rgb = img[..., :3] / np.maximum(a, 1e-3) + bloom * glow * (a > 0)
    return np.dstack([rc.shown(np.minimum(rgb, 40.0)), a])


def save_cut(path, px):
    """A PNG with see-through parts, its colours left as they are at the edges."""
    import OpenImageIO as oiio
    px = np.ascontiguousarray(np.clip(px * 255 + 0.5, 0, 255).astype(np.uint8))
    spec = oiio.ImageSpec(px.shape[1], px.shape[0], 4, "uint8")
    spec.attribute("oiio:UnassociatedAlpha", 1)
    out = oiio.ImageOutput.create(path)
    if not out or not out.open(path, spec) or not out.write_image(px):
        raise RuntimeError(f"couldn't write {path}: {oiio.geterror()}")
    out.close()
    print(f"SAVED {os.path.basename(path)} {px.shape[1]} x {px.shape[0]}, {os.path.getsize(path) // 1024} KB")


def over(low, high):
    return low * (1 - high[..., 3:]) + high[..., :3] * high[..., 3:]


def icon(folder, shot):
    n, small, samples = {"draft": (512, 1, 32), "half": (1024, 1, 48)}.get(shot, (2048, 2, 160))
    layers = {}
    for name, build in (("middle", grin), ("front", loose)):
        fresh((1024, 1024))
        bpy.context.scene["cutout"] = True
        build()
        img = rc.render(n, n, samples)
        layers[name] = cutout(rc.shrunk(img, small) if small > 1 else img)
    n //= small
    fresh((1024, 1024))
    back = rc.shown(glow_back(n))
    if shot in ("final", "best", "stage"):
        rng = np.random.default_rng(1)
        rc.save(os.path.join(folder, "out", "icon-back.png"), back + rng.uniform(-0.5, 0.5, back.shape) / 255)
        for name, img in layers.items():
            save_cut(os.path.join(folder, "out", f"icon-{name}.png"), img)
    whole = over(over(back, layers["middle"]), layers["front"])
    y, x = np.mgrid[0:n, 0:n]
    disc = eased(np.hypot(x + 0.5 - n / 2, y + 0.5 - n / 2), n / 2 + 0.7, n / 2 - 0.7)[..., None]
    room = np.full((n, n + n // 2, 3), 0.55, dtype=np.float32)
    room[:, :n] = whole * disc + room[:, :n] * (1 - disc)
    top = 8
    for size, grey in ((n // 4, False), (120, False), (60, False), (60, True)):
        idx = (np.arange(size + 1) * n / size).round().astype(int)
        bit = np.stack([[room[a:b, c:d].mean((0, 1)) for c, d in zip(idx, idx[1:])] for a, b in zip(idx, idx[1:])])
        room[top:top + size, n + 20:n + 20 + size] = bit.mean(-1, keepdims=True) if grey else bit
        top += size + 12
    rc.save(os.path.join(folder, "look", "icon.jpg"), room, quality=92)


def main():
    folder, names, *rest = sys.argv[sys.argv.index("--") + 1:]
    shot = next((r for r in rest if r in SHOTS), "draft")
    for name in names.split(","):
        if name == "icon":
            icon(folder, shot)
        elif name in FRONTS:
            front(folder, name, shot)
        else:
            make(folder, name, shot)
    print("KEY_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
