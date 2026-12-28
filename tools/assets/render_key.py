"""Palmkeep's key art: the four mode posters, the three districts that fill the menu's window (each with a layer close to the
lens) and the app icon's three layers.

    blender -b --factory-startup -noaudio --python tools/assets/render_key.py -- <folder> <picture>[:<variant>][,...] [draft|half|final]

draft and half write <folder>/look/<picture>.jpg, final writes the finished files to <folder>/out. The robots, buildings and
towers come from the scripts that build them; posing, light, materials and developing are render_cards.py's, so these
pictures and the cards are one set.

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
import robots_squad  # noqa: E402
from model_kit import Shape  # noqa: E402
from render_cards import CYAN, ICE, K, RED, Actor, ball, embers, eased, haze, hot, lamp, link, material, nudge, puff, soft, spark_lamp, sparks, wardrobe  # noqa: E402
from rig_kit import turned  # noqa: E402

VIOLET, MAGENTA, SODIUM = (0.42, 0.16, 1.0), (1.0, 0.10, 0.58), (1.0, 0.46, 0.12)


# MARK: The set

def mesh_of(shape, look, cuts=2, name="Set"):
    """A Shape made for a picture, as a mesh; put() sets it down as often as you like."""
    bm = shape.bm
    bm.faces.ensure_lookup_table()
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
    rc.camera(eye, eye + Vector((-0.6, 10, -0.36)), lens=42, focus=hero.spot("Pack"), blur=0.75)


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
    rc.city([(1, -9.0, 26, 9.5, 20, -5.5), (3, -5.4, 34, 9.5, 40, -6.0), (4, -2.0, 44, 9.0, 0, -7.0), (2, 2.6, 40, 9.4, 10, -7.0), (5, 6.4, 32, 9.6, 30, -6.4), (1, 9.8, 28, 10.0, 0, -6.0),
             (2, -13.0, 40, 13.0, 60, -7.0), (3, 13.6, 44, 13.0, 0, -7.0), (5, -7.5, 60, 12.0, 0, -9.0), (4, 4.6, 64, 11.0, 0, -9.0), (1, 0.8, 72, 13.0, 0, -10.0)], dim=0.22, neon=0.7)
    lamp((0.5, 6.0, 1.5), (0, 0, 1.2), 2.6, 900, (1.0, 0.52, 0.20))                           # the sun, on them
    lamp((-2.6, 1.6, 2.4), (0, 0, 1.1), 0.7, 150, (1.0, 0.40, 0.26), tall=2.0)
    lamp((-1.8, -3.0, 2.6), (0, 0, 1.1), 1.8, 70, (0.80, 0.82, 1.0))
    lamp((1.6, -2.4, 0.2), (0, 0, 1.0), 1.6, 16, (0.62, 0.30, 0.95))
    saw = hero.spot("Blade")
    sparks(saw, (-0.5, -0.1, -0.6), 26, 40, 1.8, seed=3, age=(0.03, 0.5), trail=0.05, width=0.004)
    eye = Vector((0.0, -3.0, 0.70))
    aim = eye + Vector((0, 10, 1.05))
    rc.camera(eye, aim, lens=38, focus=hero.spot("Chest", (0, -10, 28)), blur=1.1, tilt=5.0)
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
    x, y, _ = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
    r = s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", y, y)))
    turn = s.math("ADD", s.math("ARCTAN2", y, x), s.math("MULTIPLY", s.math("LOGARITHM", s.math("ADD", r, 0.06), 2.718), 2.1))
    at = s.add("CombineXYZ", {0: s.math("MULTIPLY", s.math("COSINE", turn), 1.6), 1: s.math("MULTIPLY", s.math("SINE", turn), 1.6), 2: s.math("MULTIPLY", r, 0.8)})
    arms = s.add("TexNoise", {"Vector": at, "Scale": 1.7, "Detail": 5.0, "Roughness": 0.55, "Distortion": 0.4}, noise_dimensions="3D")
    heat = s.math("ADD", s.span(arms, 0.30, 0.74), s.span(r, 0.70, 0.0, 0.0, 0.75), clamp=True)
    col = s.mix(s.span(heat, 0.35, 1.0), s.mix(s.span(heat, 0.0, 0.5), (0.10, 0.004, 0.020), (0.95, 0.030, 0.060)), (1.0, 0.44, 0.26))
    return s.add("Emission", {"Color": col, "Strength": s.math("ADD", 0.5, s.math("MULTIPLY", s.math("POWER", heat, 2.2), 5.0))})


def siege(v):
    """Ours is the only light left."""
    rc.set_air(stops=((0.0, (0.003, 0.002, 0.008)), (0.40, (0.030, 0.006, 0.030)), (0.70, (0.022, 0.006, 0.040)), (1.0, (0.006, 0.004, 0.022))),
               glows=((0.50, 0.62, 0.62, 0.36, (0.36, 0.020, 0.055), 0.6),), density=0.030, start=9.0, seed=3.0)
    size, gate = 4.2, Vector((0, 13.0, -1.5))
    hub, r = gate + Vector((0, 11.0 * K * size, 58.0 * K * size)), 55.9 * K * size
    foes = wardrobe(side=RED, dim=0.30, glow=1.4)
    Actor("GateFrame", gate, size=size, cuts=2, look=wardrobe(side=RED, size=size, dim=0.8, glow=1.2))
    portal(hub + Vector((0, 0.1, 0)), r * 1.03, material("Portal", swirl))
    core = Actor("Core", (0, 0, 0), yaw=180, glow=1.4)

    rng = random.Random(5)
    spots, taken = [], []
    for _ in range(4000):
        y = 2.6 + 10.6 * rng.random() ** 0.8
        wide = 5.2 - 1.6 * (y - 2.6) / 10.6
        x = rng.uniform(-wide, wide)
        if y < 5 and abs(x) < 1.15:
            continue
        name = rng.choices(("Scrapper", "Trooper", "Gunbot", "Hazmat", "Gunner", "Crusher", "Mech"), (8, 5, 3, 2, 2, 1, 1))[0]
        big = {"Scrapper": 1.15, "Crusher": 1.5, "Mech": 1.3}.get(name, 1.0)
        need = {1.5: 0.75, 1.3: 0.65}.get(big, 0.42)
        if any(math.hypot(x - a, y - b) < need + c for a, b, c in taken):
            continue
        taken.append((x, y, need))
        spots.append((name, x, y, 0.0, math.degrees(math.atan2(x, y)) * -0.6 + rng.uniform(-14, 14), big, rng.choice(("walk", "walk", "walk", "attack")), rng.random()))
        if len(spots) == 92:
            break
    for i in range(8):
        a = rng.uniform(0, 2 * math.pi)
        d = rng.uniform(0.2, 0.85) * r
        spots.append(("Drone", hub.x + d * math.cos(a) * 1.2, rng.uniform(5, 12), max(1.6, hub.z + d * math.sin(a)), rng.uniform(-20, 20), 1.0, "fly", rng.random()))
    crowd(spots, foes)
    rc.deck(wet=0.85, seed=31, x=(-9, 9), y=(-9, 13))
    haze(0.014, colour=(1.0, 0.76, 0.80), forward=0.55, low=(-9, -8, -0.4), high=(9, 15, 10))
    lamp(hub - Vector((0, 0.8, 0)), hub - Vector((0, 10, 2.6)), r * 1.7, 5200, (1.0, 0.09, 0.10), haze=True)
    spark_lamp(core.spot("CoreSpin"), 240, (0.10, 0.68, 1.0), 0.16)
    lamp((-3.0, -4.6, 4.4), (0, 0, 0.6), 2.0, 190, (0.42, 0.60, 1.0))
    lamp((3.4, -3.0, 2.2), (0, 0, 0.7), 1.0, 90, (0.10, 0.62, 1.0))
    embers((-3.2, -2.6, 0.1), (3.2, 8.0, 4.6), 90, seed=9, size=0.012)
    eye = Vector((0.0, -7.4, 0.95))
    rc.camera(eye, eye + Vector((0, 10, 0.0)), lens=38, focus=(0, 0.0, 0.9), blur=0.9)


def cone_of(length, r0, r1, look, n=48):
    """An open cone hanging down from its origin."""
    bm = bmesh.new()
    a = [2 * math.pi * i / n for i in range(n)]
    top = [bm.verts.new((r0 * math.cos(t), r0 * math.sin(t), 0)) for t in a]
    low = [bm.verts.new((r1 * math.cos(t), r1 * math.sin(t), -length)) for t in a]
    for i in range(n):
        bm.faces.new((low[i], low[(i + 1) % n], top[(i + 1) % n], top[i])).smooth = True
    me = bpy.data.meshes.new("Cone")
    bm.to_mesh(me)
    bm.free()
    me.materials.append(look)
    return me


def lab(v):
    """Hold still, this may tickle."""
    rc.set_air(stops=((0.0, (0.004, 0.004, 0.008)), (0.45, (0.012, 0.013, 0.026)), (1.0, (0.006, 0.006, 0.014))), density=0.06, start=5.0, fill=(0.10, 0.12, 0.22), light=0.10)

    def strung(b, p):
        b.loose(p, arms=False)
        p.move("root", z=0)
        p.turn("Hips", pitch=5, roll=-5)
        p.turn("Chest", pitch=-4, roll=3)
        b.head(p, pitch=10, yaw=-34, roll=-12)
        p.turn("ThighL", pitch=-16, roll=-8)
        p.turn("ShinL", pitch=26)
        p.turn("FootL", pitch=22)
        b.free(p, "L", (15.5, -6.0, 15.5), thumb=(-0.2, -1, 0), bend=(1, 0.8, 0.2))
        b.free(p, "R", (-17.0, -2.0, 17.0), thumb=(0.2, -1, 0), bend=(1, 0.8, 0.2))
        b.eyes(p, 0.9)
    also(robots_squad, "trooper_clips", strung=strung)
    at, tilt = Vector((0.0, 0.0, 1.30)), dict(yaw=12, pitch=0, roll=4)
    gone = ("ArmR", "ForearmR", "HandR", "PadR", "ThighR", "ShinR", "FootR", "Gun")
    body = Actor("Trooper", at, clip="strung", skip=gone, pivot=(0, 0, 22), **tilt)
    Actor("Trooper", at + Vector((-0.36, 0.0, 0.05)), clip="strung", skip=only("Trooper", "ArmR", "ForearmR", "HandR", "PadR"), pivot=(0, 0, 22), yaw=12, roll=12)
    Actor("Trooper", at + Vector((-0.10, 0.02, -0.34)), clip="strung", skip=only("Trooper", "ThighR", "ShinR", "FootR"), pivot=(0, 0, 22), yaw=20, roll=2)

    # What holds it: claws on cables.
    steel = wardrobe(side=(1.0, 0.42, 0.06), glow=0.5)
    for x, y, z, roll in ((0.30, 0.05, 2.10, -8), (-0.74, 0.02, 2.02, 6)):
        Actor("ClimbHook", (x, y, z), yaw=20, pitch=180, roll=roll, size=2.6, look=steel)
        s = Shape(1)
        s.tube([(0, 0, 0), (0, 0, 120)], 0.9, "rubber", sides=8, smooth=1)
        put(mesh_of(s, steel, 1), (x, y, z - 0.03), roll=-roll * 0.3)
    s = Shape(2)
    for k in range(5):
        s.tube([(0, 0, 0), (-3 - k, 1.0 * k - 2, -1 - k), (-7, 2 - k, -3.5 + 1.2 * k), (-12, 0.6 * k - 1, 0.5 * k)], 0.45, ("copper", "rubber", "accent", "hazard", "dark")[k], sides=8, smooth=5)
    put(mesh_of(s, steel, 1), body.spot("ArmR") + Vector((0.08, 0, 0)), yaw=12)

    # A rack of others who came before, and the lamp.
    rack = wardrobe(dim=0.35, glow=0.0)
    for i, (name, bones, x) in enumerate((("Scrapper", ("Chest", "Jaw"), -1.55), ("Gunbot", ("Head", "Eye", "LidT", "LidB"), -0.75), ("Hazmat", ("Head", "Eyes"), 0.85), ("Gunner", ("Head",), 1.55))):
        parts, bones_, _, box = rc.load(name, 2)
        mid = bones_.pivot[bones[0]]
        Actor(name, (x, 2.5, 1.62 + 0.06 * (i % 2)), yaw=(-1) ** i * 18, pitch=10, size=1.0, pivot=tuple(mid), skip=only(name, *bones, cuts=2), look=rack, cuts=2)
    s = Shape(4)
    s.bar((-150, 125, 104), (150, 125, 104), 5, 5, "grey", bevel=0.8, foot=True)
    for x in (-78, -38, 42, 78):
        s.bar((x, 125, 104), (x, 125, 92), 2, 2, "steel", up=(0, 1, 0), bevel=0.3, foot=True)
    put(mesh_of(s, rack))
    s = Shape(5)
    s.lathe([(6, 10), (7, 9), (8, 4), (19, -4), (20, -6), (19.4, -6), (7.4, 3.0), (0, 3.4)], 28, ["dark", "hazard", "hazard", "hazard", "steel", "hull", "hull"], bevel=0.4)
    s.tube([(0, 0, 9), (0, 0, 120)], 1.0, "rubber", sides=8, smooth=1)
    with s.at(z=-3.0):
        s.pod(4.4, 4.4, 4.4, "light", n=16, rings=8)
    lamp_at = Vector((0.34, -0.10, 2.26))
    put(mesh_of(s, wardrobe(side=(1.0, 0.72, 0.40), glow=2.0), 3), lamp_at, roll=8)
    rc.deck(wet=0.35, seed=8, x=(-5, 5), y=(-4, 6))
    haze(0.030, colour=(0.95, 0.92, 0.88), forward=0.3, low=(-4, -3, -0.2), high=(4, 5, 5))
    d = lamp(lamp_at + Vector((0, 0, -0.10)), at + Vector((-0.05, 0.0, -0.6)), 0.36, 210, (1.0, 0.76, 0.50), haze=True)
    d.data.shape, d.data.spread = "DISK", math.radians(100)
    lamp((-2.2, 1.4, 1.8), (0, 0, 1.3), 0.5, 60, (0.16, 0.52, 1.0), tall=2.0)
    lamp((2.2, 1.2, 1.2), (0, 0, 1.2), 0.5, 26, (0.55, 0.22, 1.0), tall=2.0)
    lamp((-1.4, -3.0, 1.0), (0, 0, 1.2), 1.4, 8, (0.62, 0.72, 1.0))
    torch = body.spot("ArmR") + Vector((-0.10, -0.12, 0.02))
    s = Shape(6)
    s.lathe([(0.0, 0), (0.7, 0.4), (1.1, 5), (2.1, 6), (2.1, 14), (2.6, 14.6), (2.6, 24), (1.6, 25), (1.6, 60)], 14, ["steel", "steel", "copper", "dark", "dark", "hazard", "dark", "dark"], bevel=0.3)
    put(mesh_of(s, steel, 3), torch + Vector((-0.02, -0.02, 0.01)), pitch=36, roll=-52)
    ball(torch, 0.050, soft("Arc", (0.72, 0.88, 1.0), 260.0, 1.2))
    ball(torch, 0.30, soft("Halo", (0.20, 0.52, 1.0), 2.4, 2.6))
    spark_lamp(torch, 20, (0.55, 0.78, 1.0), 0.03)
    sparks(torch, (-0.15, -0.35, 0.25), 80, 130, 1.5, seed=5, age=(0.03, 0.85), trail=0.04, width=0.0042)
    eye = Vector((0.0, -2.75, 1.0))
    rc.camera(eye, eye + Vector((0, 10, 0.55)), lens=45, focus=body.spot("Head", (0, -8, 42)), blur=0.8)


# MARK: Developing

def graded(img, calm, bloom=0.10, vignette=0.40, exposure=1.0, lift=(0.0016, 0.0010, 0.0042)):
    """Bloom on the lights, darker toward the edges, and calm where the menu writes: {side: (from, to, how dark)}, 0-1 from the
    top left."""
    h, w = img.shape[:2]
    rgb = np.minimum(img[..., :3] * exposure, 40.0)
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    bright = np.minimum(rgb, 14.0) * eased(lum, 0.7, 2.4)[..., None]
    glow = sum(k * rc.blurred(bright, s * min(h, w) / 640) for s, k in ((2.0, 0.55), (6.0, 0.60), (18.0, 0.55), (52.0, 0.50)))
    rgb = rgb + bloom * glow
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    x, y = (x + 0.5) / w, (y + 0.5) / h
    shade = 1 - vignette * eased(np.hypot((x - 0.5) * 1.1, y - 0.46), 0.30, 0.80)
    for side, (a, b, k) in calm.items():
        shade *= 1 - k * eased({"left": x, "top": y, "bottom": y}[side], a, b)
    return np.maximum(rgb * shade[..., None], 0) + np.array(lift, dtype=np.float32)


POSTER = (840, 1200)
FOOT = {"bottom": (0.56, 0.84, 0.86)}
PICTURES = {"poster-gauntlet": (gauntlet, POSTER, FOOT), "poster-daily": (daily, POSTER, FOOT), "poster-siege": (siege, POSTER, FOOT), "poster-lab": (lab, POSTER, FOOT)}
SHOTS = {"draft": (0.45, 1, 24), "half": (0.75, 1, 64), "final": (1.0, 1, 192), "best": (2.0, 2, 128)}     # how big it's rendered, how much that's shrunk, samples


def fresh(size):
    rc.MODELS.clear()
    rc.SIZE = size
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make(folder, name, shot):
    what, _, variant = name.partition(":")
    build, size, calm = PICTURES[what]
    fresh(size)
    build(variant)
    big, small, samples = SHOTS[shot]
    img = rc.render(round(size[0] * big), round(size[1] * big), samples)
    img = rc.shrunk(img, small) if small > 1 else img
    done = shot in ("final", "best")
    rc.save(os.path.join(folder, "out", f"{what}.jpg") if done else os.path.join(folder, "look", f"{what}{variant}.jpg"), rc.shown(graded(img, calm)), quality=88 if done else 90)


# MARK: The icon

def studio(warm=1.0):
    """Light for a face with nothing round it."""
    rc.set_air(fill=(0.26, 0.22, 0.52), light=0.30)
    lamp((-0.95, -1.55, 1.25), (0, 0, 0), 0.9, 34 * warm, (1.0, 0.95, 0.90))
    lamp((-1.15, 0.85, 0.75), (0, 0, 0), 0.4, 60, (0.10, 0.70, 1.0), tall=1.2)
    lamp((1.15, 0.75, 0.35), (0, 0, 0), 0.4, 70, (1.0, 0.12, 0.62), tall=1.2)
    lamp((0.6, -1.1, -1.0), (0, 0, 0), 0.8, 5, (0.45, 0.25, 1.0))


def grin(v):
    """Idea one: a Scrapper's face."""
    studio()

    def smile(p, a):
        nudge(p, "Jaw", pitch=7)
        p.fixed["Jaw"] = p.fixed["Jaw"] @ Matrix.Translation((0, -3, 21)) @ Matrix.Diagonal((1.06, 1.06, 1.12, 1)) @ Matrix.Translation((0, 3, -21))
    Actor("Scrapper", (0, 0, -0.015), yaw=17, pitch=0, roll=-9, push=smile, pivot=(0, 0, 27), skip=only("Scrapper", "Chest", "Jaw"), glow=1.1)
    rc.camera((0.0, -1.10, 0.36), (0, 0, 0.0), lens=52)


def goof(v):
    """Idea two: the Hazmat, delighted, in its fishbowl."""
    studio(1.15)
    Actor("Hazmat", (0, 0, 0), yaw=20, pitch=0, roll=-8, pivot=(0, 0.6, 38.6), skip=only("Hazmat", "Head", "Eyes"), glow=1.0)
    rc.camera((0.0, -1.0, 0.16), (0, 0, 0.0), lens=52)


def fireworks(v):
    """The front layer: a few sparks and one splinter, where they leave the face alone."""
    studio()
    look = hot(strength=9.0)
    rc.ribbons("Sparks", [([Vector((x, -0.35, z)) - Vector((dx, 0, dz)) * k for k in (0, 0.4, 1)], w, h) for x, z, dx, dz, w, h in (
        (0.215, -0.075, 0.060, 0.050, 0.0075, 1.0), (0.150, -0.160, 0.026, 0.052, 0.0065, 0.9), (0.232, -0.150, 0.050, 0.030, 0.0050, 0.75), (0.185, 0.010, 0.050, 0.014, 0.0050, 0.7),
        (0.085, -0.215, 0.008, 0.044, 0.0050, 0.75), (-0.205, 0.130, -0.034, -0.030, 0.0050, 0.7))], look)
    s = Shape(2)
    s.extrude([(-5.4, -2.6), (-1.2, -3.8), (2.4, -2.0), (5.6, -2.6), (3.8, 0.4), (4.6, 2.6), (0.6, 2.0), (-2.2, 3.6)], 1.3, "hull", bevel=0.45, foot=True)
    with s.at(-0.6, -0.2, 1.1):
        s.box(5.2, 1.5, 0.7, "accent", top=0.85, bevel=0.25)
    put(mesh_of(s, wardrobe(), 3), (-0.175, -0.40, -0.150), yaw=24, pitch=58, roll=28, size=0.62)


ICONS = {"a": grin, "b": goof}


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


def icon(folder, variant, shot):
    n, small, samples = {"draft": (512, 1, 32), "half": (1024, 1, 48)}.get(shot, (2048, 2, 160))
    layers = {}
    for name, build in (("middle", ICONS[variant]), ("front", fireworks)):
        fresh((1024, 1024))
        bpy.context.scene["cutout"] = True
        build(variant)
        if name == "front":
            fresh_eye = {"a": ((0.0, -1.10, 0.36), 52), "b": ((0.0, -1.0, 0.16), 52)}[variant]
            rc.camera(fresh_eye[0], (0, 0, 0), lens=fresh_eye[1])
        img = rc.render(n, n, samples)
        layers[name] = cutout(rc.shrunk(img, small) if small > 1 else img)
    n //= small
    fresh((1024, 1024))
    back = rc.shown(glow_back(n))
    if shot in ("final", "best"):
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
    rc.save(os.path.join(folder, "look", f"icon-{variant}.jpg"), room, quality=92)


def main():
    folder, names, *rest = sys.argv[sys.argv.index("--") + 1:]
    shot = next((r for r in rest if r in SHOTS), "draft")
    for name in names.split(","):
        if name.startswith("icon"):
            icon(folder, name.partition(":")[2] or "a", shot)
        else:
            make(folder, name, shot)
    print("KEY_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
