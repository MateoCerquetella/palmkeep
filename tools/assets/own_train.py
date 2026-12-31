"""The sky-train that crosses in front of your rooftop now and then, and the viaduct it runs on: SkyTrain.usdz.

Like the city round you (render_city.py) both wear a picture of themselves. The viaduct stands still, so it is pictured from where
you stand, as the nearest towers are. The train moves, so it is pictured from very far off: its near side and its roof from ahead
of it and a little above, its nose and its tail from their corners. Its windows are open when that is done: the lamps, the seats and
the robots on their way home behind them are in the picture only.

    blender -b --factory-startup -noaudio --python tools/assets/own_train.py -- <folder> [draft|half|final]

final writes <folder>/out/SkyTrain.usdz; draft and half write theirs to <folder>/look. Every time <folder>/look/ahead.jpg shows it all
in its place, from your rooftop, and look/side.jpg the train by itself.

Metres, your eyes at the origin, +Y ahead, as in render_city.py. A Shape's own units are UNIT of them.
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

import model_kit  # noqa: E402
import render_cards as rc  # noqa: E402
import render_city as town  # noqa: E402
import render_key as rk  # noqa: E402
from model_kit import FRONT, Shape  # noqa: E402
from own_city import add_faces, add_paints  # noqa: E402

UNIT = 0.05
AHEAD, UNDER = 62.0, -9.0           # how far ahead of you the beam runs, and how far under your eyes its top is (City.swift has them too)
CARS, CAR, GAP = 6, 216.0, 8.0      # how many, how long one is, what's between two
SPAN, SPANS, FIRST = 26.0, 7, -78.0  # metres from pylon to pylon, how many times, and where that starts, out of sight on your left
SLANT = 8.3                         # degrees you look down on the train
DENSE = 52.0                        # pixels a metre of train
SHOTS = {"draft": (0.6, 48), "half": (0.8, 96), "final": (1.0, 320)}

add_paints({"window": ((0.02, 0.03, 0.05), 0.0), "void": ((0, 0, 0), 0.0)}, {})
rc.STUFF.update({"ice": (0.0, 0.30, 0.6, 1.25), "ink": (0.2, 0.32, 0.5, 1.3)})      # fresh paint: clear coats
# Half of its section from the keel up, (how far from the middle, how high over the beam), and the paint of each strip between: the
# keel, the skirt, the line of light, the side, the band its windows are in, the shoulders, the roof.
BODY = ((15, 4), (23.5, 6), (26.9, 14), (27.1, 15.4), (27.4, 23), (26.4, 46), (24.2, 52.5), (20, 57), (11, 60))
STRIPS = ("ink", "ink", "ink", "cyan", "ice", "glass", "ice", "ice", "ice", "trim")
BAND = 5
# Its nose: how far along, how wide, from what height to what.
NOSE = ((0, 1, 4, 60), (12, 0.985, 4, 59.2), (24, 0.945, 4.4, 56.4), (35, 0.88, 5.1, 51.5), (44, 0.79, 6, 44.5), (51, 0.68, 7.2, 36.5), (56, 0.55, 8.8, 29),
        (59, 0.42, 10.5, 23.5), (60.5, 0.30, 12.5, 19.5))
END = CAR / 2
NECK = END - NOSE[-1][0]            # where it starts
GLASS = (25.6, 43.4)                # the panes, from and to
DOOR = 14.0                         # half of one
MIDDLE = dict(doors=(-54, 54), panes=((-102, -71), (-36.5, -13.2), (-11.65, 11.65), (13.2, 36.5), (71, 102)))
CAB = dict(doors=(-54,), panes=((-102, -71), (-36.5, -13.2), (-11.65, 11.65), (20, 44)))
GIRDER = ((6, -26), (8.5, -24), (8.5, -9), (12, -5), (12, 0))


# MARK: The models

def section(wide=1.0, low=4.0, high=60.0, shape=BODY):
    return [(w * wide, low + (z - 4) * (high - low) / 56) for w, z in shape]


def hull(s, stations, paint):
    """A body along X through sections [(x, [(half its width, height)])], each from the keel up. paint(k, i): strip i's, between
    sections k and k + 1."""
    m = len(stations[0][1])
    n = 2 * m
    verts, faces, paints = [], [], []
    for x, half in stations:
        verts += [(x, -w, z) for w, z in half] + [(x, w, z) for w, z in reversed(half)]
    for k in range(len(stations) - 1):
        for i in range(n):
            j = (i + 1) % n
            faces.append((k * n + i, k * n + j, (k + 1) * n + j, (k + 1) * n + i))
            paints.append(paint(k, i + 1 if i < m else n - 1 - i))
    faces += [tuple(range(n)), tuple(range(len(verts) - n, len(verts)))]
    s.solid(verts, faces, paints + [paint(0, 2), paint(len(stations) - 2, 4)], curved=True, sharp=181, shade=1)


def skin(s, x0, x1, z0, z1, paint, off=0.0):
    """A piece of the near side over what's there, `off` proud of it, from one height to another."""
    heights = [z0] + [z for _, z in BODY if z0 < z < z1] + [z1]
    out = [float(np.interp(z, [p[1] for p in BODY], [p[0] for p in BODY])) + off for z in heights]
    add_faces(s, [[(x0, -a, p), (x1, -a, p), (x1, -b, q), (x0, -b, q)] for a, b, p, q in zip(out, out[1:], heights, heights[1:])], paint, shade=1)


def carriage(s, cab=None):
    """One car, its middle at the origin. cab: it has a nose at its right end, with eyes in this paint."""
    look = CAB if cab else MIDDLE
    tip = section(0.96, 5, 58.4)
    stations = [(-END, tip), (3 - END, section())]
    stations += [(NECK + x, section(*rest)) for x, *rest in NOSE] if cab else [(END - 3, section()), (END, tip)]

    def paint(k, i):
        if i == BAND and k == 1:
            return "void"
        if cab and k > 1:       # from the neck on: the windscreen goes over the top
            return "glass" if k <= 7 and (i == BAND or (i > BAND and k >= 3)) else "ice" if i >= BAND and k > 2 else STRIPS[i]
        return STRIPS[i]
    hull(s, stations, paint)
    void = model_kit.code("void")
    bmesh.ops.delete(s.bm, geom=[f for f in s.bm.faces if f[s.paint] == void], context="FACES")

    # The band: black glass, but for the panes.
    first, last = 3 - END, NECK if cab else END - 3
    low, high = GLASS
    panes = sorted(list(look["panes"]) + [(d + a, d + b) for d in look["doors"] for a, b in ((-12.4, -1.3), (1.3, 12.4))])
    skin(s, first, last, BODY[BAND - 1][1], low, "glass")
    skin(s, first, last, high, BODY[BAND][1], "glass")
    for a, b in zip([first] + [p[1] for p in panes], [p[0] for p in panes] + [last]):
        skin(s, a, b, low, high, "glass")
    at = lambda z: -float(np.interp(z, (BODY[BAND - 1][1], BODY[BAND][1]), (BODY[BAND - 1][0], BODY[BAND][0]))) - 0.04
    c = 2.2
    for a, b in panes:
        skin(s, a, b, low, high, "window")
        add_faces(s, [[(a, at(low), low), (a + c, at(low), low), (a, at(low + c), low + c)], [(b - c, at(low), low), (b, at(low), low), (b, at(low + c), low + c)],
                      [(a, at(high - c), high - c), (a + c, at(high), high), (a, at(high), high)], [(b, at(high - c), high - c), (b, at(high), high), (b - c, at(high), high)]], "glass", shade=1)
    for d in look["doors"]:
        skin(s, d - DOOR, d + DOOR, 7, BODY[BAND - 1][1], "trim", 0.25)
        skin(s, d - DOOR, d + DOOR, BODY[2][1], BODY[3][1], "cyan", 0.3)
        for x in (-DOOR, 0, DOOR):
            skin(s, d + x - 0.4, d + x + 0.4, 6.5, 47, "deep", 0.35)
        skin(s, d - DOOR - 0.4, d + DOOR + 0.4, 46.3, 47.2, "deep", 0.35)
        skin(s, d - 4.5, d + 4.5, 48.8, 50.2, "warm", 0.35)
    for x in (-68, 0, 68):              # where its plates meet
        if x < last:
            skin(s, x - 0.25, x + 0.25, BODY[3][1], 22.8, "deep", 0.1)
            skin(s, x - 0.25, x + 0.25, 46.2, 59.8, "deep", 0.1)
    for x in range(-34, 35, 4):         # breathing holes
        skin(s, x - 1.2, x + 1.2, 8.4, 12.2, "deep", 0.12)
    for x in (-70, 70 if not cab else 24):      # its shoes, round the beam
        with s.at(x, 0, -5):
            s.box(42, 33, 10.5, "dark", top=(0.92, 1, 0, 0), sharp=181)
    for x in (-54, 54 if not cab else 6):
        with s.at(x, 0, 59.4):
            s.box(46, 24, 4.8, "trim", top=(0.86, 0.70, 0, 0), sharp=181)
        for k in range(5):
            with s.at(x - 14 + 7 * k, 0, 64.0):
                s.box(4.2, 13, 0.5, "deep", sharp=181)
    with s.at(-24 if cab else 0, -8.6, 59.7):
        s.box(56, 1.8, 1.6, "grey", sharp=181)
    if cab:
        for side in (-1, 1):
            with s.at(NECK + 53.4, side * 16.7, 21.4, yaw=-side * 35.0):
                s.pod(6.4, 1.9, 2.8, cab, n=12, rings=5, bevel=0.1, sharp=181)


def train():
    """All of it, its middle at the origin, on the beam."""
    s = Shape(9)
    step = CAR + GAP
    for k in range(CARS):
        x = (k - (CARS - 1) / 2) * step
        with s.at(x):
            if k == 0:                  # its tail is a nose too, with red lamps for eyes
                with s.at(scale=(-1, 1, 1)):
                    carriage(s, "light")
            else:
                carriage(s, "warm" if k == CARS - 1 else None)
        if k:
            with s.at(x - step / 2, 0, 8):
                s.box(GAP + 5, 43, 46, "rubber", sharp=181)
                for q in (-2.4, 2.4):
                    with s.at(q, 0, -0.8):
                        s.box(1.5, 45, 48, "deep", sharp=181)
    return s


def span():
    """The beam from one pylon to the next: a girder with a lip, two guide rails, small lamps along the lip."""
    s = Shape(3)
    long = SPAN / UNIT
    half = section(shape=GIRDER, low=4, high=60)
    hull(s, [(-long / 2 + 0.7, half), (long / 2 - 0.7, half)], lambda k, i: ("deep", "deep", "wall", "wall", "trim", "trim")[i])
    for y in (-6.5, 6.5):
        with s.at(0, y, 0):
            s.box(long, 1.8, 1.3, "steel", sharp=181)
    for k in range(4):
        with s.at((k - 1.5) * long / 4, -12, -2.6), s.frame(*FRONT):
            s.box(3.4, 1.5, 0.7, "warm", sharp=181)
    for k in range(8):                  # its ribs
        with s.at((k - 3.5) * long / 8, 0, -24):
            s.box(2.2, 19.5, 17, "wall", sharp=181)
    return s


def pylon():
    """What stands under every joint: a T with haunches, lit down its front from under its arms."""
    s = Shape(4)
    foot = -(65 / UNIT)
    with s.at(0, 9.5, 0), s.frame(*FRONT):
        s.extrude([(-44, -26), (44, -26), (44, -31), (14, -60), (13, foot), (-13, foot), (-14, -60), (-44, -31)], 19, "wall", sharp=181)
    with s.at(0, -9.5, 0), s.frame(*FRONT):
        s.extrude([(-3, -66), (3, -66), (3, foot), (-3, foot)], 0.5, "deep", sharp=181)
        for x in (-8.2, 8.2):
            with s.at(x, -63.5):
                s.box(5.0, 2.4, 2.6, "trim", sharp=181)
            with s.at(x, -65.2, 0.4):
                s.box(4.0, 1.0, 2.0, "warm", sharp=181)
    return s


# MARK: On the set

def meshed(shape, name, looks, clear=None):
    """A Shape as render_cards has them, in its own units. clear: the look of its panes."""
    points, normals, polys, source = rc.refine(shape, 1)
    faces = shape.bm.faces
    faces.ensure_lookup_table()
    me = bpy.data.meshes.new(name)
    me.from_pydata(points.tolist(), [], polys)
    me.polygons.foreach_set("use_smooth", [True] * len(polys))
    rc.dressed(me, *zip(*[(faces[f][shape.paint], faces[f][shape.shade], faces[f][shape.wear]) for f in source]))
    me.normals_split_custom_set_from_vertices(normals.tolist())
    for m in looks + ([clear] if clear else []):
        me.materials.append(m)
    if clear:
        pane = model_kit.code("window")
        for p, f in zip(me.polygons, source):
            if faces[f][shape.paint] == pane:
                p.material_index = len(looks)
    me.update()
    return me


def there(x=0.0, y=0.0, z=0.0):
    """From a Shape's units to its place over the viaduct, x metres along it."""
    return Matrix.Translation((x, AHEAD + y, UNDER + z)) @ Matrix.Scale(UNIT, 4)


def plain(name, rgb, rough=0.5, metal=0.0, glow=0.0):
    def build(s):
        paint = {"Base Color": (*rgb, 1), "Roughness": rough, "Metallic": metal}
        return rc.AIR.over(s, s.add("Emission", {"Color": (*rgb, 1), "Strength": glow}) if glow else s.add("BsdfPrincipled", paint))
    return rc.material(name, build)


def night_outside():
    """What the windows on the far side look out on: the city, a long way out of focus."""
    def build(s):
        at = s.add("TexCoord", out="Object")
        spot = s.span(s.noise(at, 0.045, 2, stretch=(1.0, 1.0, 1.8)), 0.56, 0.70)
        which = s.span(s.noise(at, 0.021, 1), 0.44, 0.56)
        return rc.AIR.over(s, s.add("Emission", {"Color": s.mix(spot, (0.010, 0.010, 0.040), s.mix(which, (0.02, 0.17, 0.26), (0.26, 0.03, 0.17))), "Strength": 1.0}))
    return rc.material("Night outside", build)


def clear_glass():
    """Nearly nothing: what's behind it, a shade cooler, and a hint of the sky."""
    def build(s):
        see = s.add("BsdfTransparent", {"Color": (0.93, 0.97, 0.96, 1)})
        return s.add("MixShader", {0: 0.05, 1: see, 2: s.add("BsdfGlossy", {"Color": (1, 1, 1, 1), "Roughness": 0.03})})
    return rc.material("Clear glass", build)


def blocks(name, rows, look):
    """Plain boxes [(from, to)] on the train, in one."""
    verts, faces = [], []
    for low, high in rows:
        n = len(verts)
        verts += [(x, y, z) for z in (low[2], high[2]) for x, y in ((low[0], low[1]), (high[0], low[1]), (high[0], high[1]), (low[0], high[1]))]
        faces += [(n, n + 1, n + 5, n + 4), (n + 1, n + 2, n + 6, n + 5), (n + 2, n + 3, n + 7, n + 6), (n + 3, n, n + 4, n + 7), (n + 4, n + 5, n + 6, n + 7), (n + 3, n + 2, n + 1, n)]
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.materials.append(look)
    rc.link(name, me, there())


FLOOR, CEILING, DEEP = 12.0, 50.5, 24.4
# Who rides in each car, from the tail: (who, how far along the car, how far from the middle toward the far side, the way they look:
# 0 at you, 90 to the front of the train; standing or sitting; their lamps and their armour).
CREAM, TEAL, PLUM, OCHRE, SLATE = (0.95, 0.86, 0.70), (0.34, 0.66, 0.66), (0.62, 0.36, 0.60), (0.92, 0.62, 0.22), (0.42, 0.48, 0.62)
RIDERS = (
    (("Trooper", 87, 6, 100, "sit", town.WARM, CREAM), ("Hazmat", 25, 8, -80, "sit", town.CYAN, TEAL), ("Trooper", -4, 8, 80, "sit", town.MAGENTA, SLATE)),
    (("Gunbot", -88, 4, 80, "sit", town.WARM, OCHRE), ("Trooper", -26, 2, 60, "stand", town.CYAN, CREAM), ("Gunbot", -8, 6, -70, "stand", town.MAGENTA, PLUM), ("Trooper", 58, -4, 20, "stand", town.WARM, TEAL), ("Trooper", 84, 8, -95, "sit", town.CYAN, SLATE)),
    (("Drone", -84, 2, 60, "fly", town.CYAN, CREAM), ("Trooper", -20, 8, 95, "sit", town.MAGENTA, PLUM), ("Trooper", 4, 8, 85, "sit", town.WARM, CREAM), ("Scrapper", 27, 0, -30, "stand", town.WARM, OCHRE), ("Gunner", 90, 6, -75, "sit", town.CYAN, SLATE)),
    (("Trooper", -92, 8, 85, "sit", town.WARM, SLATE), ("Trooper", -24, -6, 0, "wave", town.CYAN, CREAM), ("Trooper", 0, 4, -40, "stand", town.MAGENTA, TEAL), ("Gunbot", 26, 8, -90, "sit", town.WARM, CREAM), ("Hazmat", 80, 6, 90, "sit", town.WARM, OCHRE), ("Trooper", 95, 6, -90, "sit", town.CYAN, PLUM)),
    (("Gunner", -82, 6, 80, "sit", town.WARM, TEAL), ("Trooper", -56, -2, -60, "stand", town.CYAN, OCHRE), ("Gunbot", 2, 8, 90, "sit", town.CYAN, SLATE), ("Drone", 30, 0, -60, "fly", town.MAGENTA, CREAM), ("Trooper", 86, 8, 90, "sit", town.MAGENTA, CREAM)),
    (("Trooper", -86, 8, 90, "sit", town.CYAN, PLUM), ("Scrapper", -25, 4, 40, "stand", town.MAGENTA, CREAM), ("Trooper", 2, 8, -90, "sit", town.WARM, TEAL), ("Trooper", 32, 0, 72, "sit", town.WARM, CREAM)),
)


def aboard():
    """Everything behind the windows."""
    walls, floor, seats, steel, lamps, panes = [], [], [], [], [], []
    step = CAR + GAP
    for k, riders in enumerate(RIDERS):
        cx, cab, way = (k - (CARS - 1) / 2) * step, k in (0, CARS - 1), -1 if k == 0 else 1
        look = CAB if cab else MIDDLE
        end = 50 if cab else 104

        def put(rows, x0, x1, y0, y1, z0, z1):
            a, b = sorted((cx + way * x0, cx + way * x1))
            rows.append(((a, y0, z0), (b, y1, z1)))
        put(walls, -104, end, DEEP, DEEP + 1, FLOOR - 1, CEILING + 1)
        put(walls, -104, end, -DEEP, DEEP, CEILING, CEILING + 1)
        put(walls, -105, -104, -DEEP, DEEP, FLOOR, CEILING)
        put(walls, end, end + 1, -DEEP, DEEP, FLOOR, CEILING)
        put(floor, -104, end, -DEEP, DEEP, FLOOR - 1, FLOOR)
        for y in (-13, 5):
            put(lamps, -100, end - 4, y, y + 3, CEILING - 0.6, CEILING - 0.2)
        if cab:                         # the driver has a room of their own
            put(walls, 15.5, 17, -DEEP, DEEP, FLOOR, CEILING)
        for a, b in list(look["panes"]) + [(d - 12, d + 12) for d in look["doors"]]:
            put(panes, a + 1, b - 1, DEEP - 0.3, DEEP, FLOOR + 16, GLASS[1])
            if b - a > 24 and (a, b) not in look["panes"]:
                for x in (a - 3, b + 3):        # poles by the doors
                    put(steel, x - 0.5, x + 0.5, -5, -4, FLOOR, CEILING)
                continue
            n = 3 if b - a > 28 else 2          # seats, their backs to the far wall
            for q in range(n):
                x0, x1 = a + (b - a) * q / n + 0.7, a + (b - a) * (q + 1) / n - 0.7
                put(seats, x0, x1, DEEP - 6, DEEP - 2, FLOOR + 5, FLOOR + 13)
        put(steel, -100, end - 2, -7.5, -6.7, CEILING - 7, CEILING - 6.2)       # the rail to hold on to
        for who, x, y, yaw, how, side, armour in riders:
            low, high = rc.load(who, 2)[3]
            tall = {"Drone": 0.62, "Scrapper": 1.45, "Hazmat": 1.62}.get(who, 1.68)
            size = tall / (rc.K * (high[2] - low[2]))
            z = FLOOR + {"sit": -6.0, "fly": 17.0}.get(how, 0.0)
            look_at = yaw * way if abs(yaw) > 30 else yaw
            rc.Actor(who, ((cx + way * x) * UNIT, AHEAD + y * UNIT, UNDER + z * UNIT), yaw=look_at, size=size, clip="cheer" if how == "wave" else "idle", t=(x * 0.37) % 1.0, cuts=2,
                     skip=("Gun", "Guns", "Flame"), side=side, armour=armour, dim=0.85, glow=0.8)
    blocks("Walls", walls, plain("Wall", (0.74, 0.62, 0.48), 0.45))
    blocks("Floor", floor, plain("Floor", (0.10, 0.09, 0.10), 0.35))
    blocks("Seats", seats, plain("Seat", (0.34, 0.07, 0.10), 0.6))
    blocks("Steel", steel, plain("Pole", (0.62, 0.60, 0.58), 0.25, 1.0))
    blocks("Lamps", lamps, plain("Lamp", (1.0, 0.76, 0.47), glow=100.0))
    blocks("Panes", panes, night_outside())


def lights():
    """What the city's own night (town.night) leaves out for being so far off: the lit town behind you, on the side you see."""
    town.sun(166, 26, 1.5, (0.70, 0.78, 1.0), 30.0)


def wash(x):
    """A flood of lamplight down the front of the pylon there."""
    d = bpy.data.lights.new("Wash", "SPOT")
    d.energy, d.color, d.spot_size, d.spot_blend, d.shadow_soft_size = 2200.0, (1.0, 0.60, 0.28), math.radians(120), 1.0, 0.25
    o = bpy.data.objects.new("Wash", d)
    bpy.context.scene.collection.objects.link(o)
    o.matrix_world = there(x, -1.25, -2.8) @ Matrix.Scale(1 / UNIT, 4) @ Vector((0, 0.13, -1)).to_track_quat("-Z", "Y").to_matrix().to_4x4()


# MARK: Its pictures

def far_off(points, way, dense, samples):
    """What's there as it looks from very far off in the direction `way`: the picture over the box of these points (m), and where each
    of them is in it (px from its top left)."""
    z = way.normalized()
    right = Vector((0, 0, 1)).cross(z).normalized()
    up = z.cross(right)
    p = points @ np.array((right, up, z)).T
    pad = 5 / dense
    x0, y1 = p[:, 0].min() - pad, p[:, 1].max() + pad
    w, h = math.ceil((p[:, 0].max() + pad - x0) * dense), math.ceil((y1 - p[:, 1].min() + pad) * dense)
    d = bpy.data.cameras.new("Far")
    d.type, d.ortho_scale, d.clip_start, d.clip_end = "ORTHO", max(w, h) / dense, 0.1, 200.0
    o = bpy.data.objects.new("Far", d)
    bpy.context.scene.collection.objects.link(o)
    bpy.context.scene.camera = o
    o.matrix_world = Matrix.Translation(right * (x0 + w / dense / 2) + up * (y1 - h / dense / 2) + z * (p[:, 2].max() + 8)) @ Matrix((right, up, z)).transposed().to_4x4()
    bpy.context.scene["cutout"] = True
    img = rc.render(w, h, samples)
    solid = img[..., 3]
    light = town.filled(img[..., :3] / np.maximum(solid, 1e-3)[..., None], solid > 0.6)
    return town.developed(light, dense * AHEAD), np.stack([(p[:, 0] - x0) * dense, (y1 - p[:, 1]) * dense], 1)


def ways():
    """The directions it's pictured from, from it to you: side on, the corner of its nose, the corner of its tail."""
    e = math.radians(SLANT)
    return [Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e))) for a in (0, math.radians(46), math.radians(-46))]


def pictured_train(shape, scale, samples):
    """The train's points and faces, and its pictures: [(picture, {point of the model: where it is in it})] and each face's picture."""
    bm = shape.bm
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.normal_update()
    # Nobody ever sees it from behind or from below: whatever can't be seen from in front goes.
    e = [math.radians(v) for v in (3, 6, 9)]
    eyes = [Vector((math.sin(a) * math.cos(b), -math.cos(a) * math.cos(b), math.sin(b))) for a in np.radians(np.linspace(-62, 62, 13)) for b in e]
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if max(f.normal.dot(v) for v in eyes) < 0.03], context="FACES")
    for seq in (bm.verts, bm.faces):
        seq.index_update()
        seq.ensure_lookup_table()
    place = np.array(there())
    co = np.array([v.co[:] for v in bm.verts]) @ place[:3, :3].T + place[:3, 3]
    side, front, back = ways()
    nose = (CARS * (CAR + GAP) - GAP) / 2 - (CAR - NECK - END) * 0.95       # past here it's all nose
    sheets = [[], [], [], []]           # the left half's side, the right half's, the nose's corner, the tail's
    for f in bm.faces:
        x, facing = f.calc_center_median().x, [f.normal.dot(w) for w in (side, front, back)]
        if x > nose and facing[1] > facing[0]:
            sheets[2].append(f)
        elif x < -nose and facing[2] > facing[0]:
            sheets[3].append(f)
        else:
            sheets[x > 0].append(f)
    points, faces, pictures, where = [], [], [], []
    for own, way in zip(sheets, (side, side, front, back)):
        used = sorted({v.index for f in own for v in f.verts})
        picture, spots = far_off(co[used], way, DENSE * scale, samples)
        at = {v: len(points) + i for i, v in enumerate(used)}
        points += (co[used] - np.array((0, AHEAD, UNDER))).tolist()
        faces += [[at[v.index] for v in f.verts] for f in own]
        pictures.append(picture)
        where.append(spots)
    return points, faces, pictures, where


def pictured_track(looks, scale, samples):
    """The same of the viaduct, as you see it."""
    beam, post = meshed(span(), "Span", looks), meshed(pylon(), "Pylon", looks)
    things = [(FIRST + SPAN * (k + 0.5), rc.link("Span", beam, there(FIRST + SPAN * (k + 0.5)))) for k in range(SPANS)]
    things += [(FIRST + SPAN * k, rc.link("Pylon", post, there(FIRST + SPAN * k))) for k in range(SPANS + 1)]
    for k in range(SPANS + 1):
        wash(FIRST + SPAN * k)
    points, faces, pictures, where = [], [], [], []
    for x, o in things:
        az = math.degrees(math.atan2(x, AHEAD))
        foot = math.hypot(x, AHEAD) * math.tan(math.radians(town.lowest(az)))
        co, polys, u, v, picture, _, _ = town.pictured([o], az, foot, town.DENSE * scale * 180 / math.pi, samples)
        spots = np.stack([u, v], 1)
        if picture.shape[0] > 2 * picture.shape[1]:     # a tall one lies on its side
            spots = np.stack([v, picture.shape[1] - u], 1)
            picture = np.rot90(picture)
        n = len(points)
        points += co.tolist()
        faces += [[n + i for i in f] for f in polys]
        pictures.append(picture)
        where.append(spots)
    return points, faces, pictures, where


# MARK: From your rooftop

def ahead(folder, models):
    """The view with everything in its place: the city's walls and its nearest towers as the game has them, the viaduct, the train."""
    home = os.path.join(HERE, "..", "..", "Palmkeep", "Resources")
    rk.fresh((64, 64))
    scene = bpy.context.scene

    def shown(name, picture):
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        t = m.node_tree
        t.nodes.clear()
        s = model_kit.Nodes(t)
        t.links.new(s.add("Emission", {"Color": s.add("TexImage", image=bpy.data.images.load(picture))}), t.nodes.new("ShaderNodeOutputMaterial").inputs[0])
        return m

    def quad(name, corners, look):
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(c) for c in corners], [], [(0, 1, 2, 3)])
        for d, uv in zip(me.uv_layers.new(name="UVMap").data, ((0, 0), (1, 0), (1, 1), (0, 1))):
            d.uv = uv
        me.materials.append(look)
        rc.link(name, me)
    far, m = 300.0, 1.01
    for name in ("front", "left", "right"):
        right, _ = (Vector(v) for v in town.WALLS[name])
        out = Vector((0, 0, 1)).cross(right)
        quad(name, [(out + right * x + Vector((0, 0, z))) * far for x, z in ((-m, -town.DOWN - 0.01), (m, -town.DOWN - 0.01), (m, town.UP + 0.01), (-m, town.UP + 0.01))],
             shown(name, os.path.join(home, "Pictures", f"city-{name}.jpg")))
    bpy.ops.wm.usd_import(filepath=os.path.join(home, "Models", "CityNear.usdz"))
    look = shown("SkyTrain", os.path.join(models, "SkyTrain_body.jpg"))
    bpy.ops.wm.usd_import(filepath=os.path.join(models, "SkyTrain.usdz"))
    for o in scene.objects:
        if o.type == "MESH" and o.name.startswith(("Train", "Track")):
            o.data.materials.clear()
            o.data.materials.append(look)
    engine = next(o for o in scene.objects if o.name.startswith("Train"))
    w = bpy.data.worlds.new("Dark")
    w.use_nodes = True
    next(n for n in w.node_tree.nodes if n.type == "BACKGROUND").inputs[1].default_value = 0.0
    scene.world = w
    d = bpy.data.cameras.new("Eye")
    d.clip_start, d.clip_end, d.sensor_width = 0.1, 2000, 36.0
    eye = bpy.data.objects.new("Eye", d)
    scene.collection.objects.link(eye)
    scene.camera = eye
    scene.render.engine, scene.cycles.device, scene.cycles.samples, scene.cycles.use_denoising = "CYCLES", "CPU", 24, False
    scene.view_settings.view_transform, scene.view_settings.look = "Standard", "None"
    scene.render.image_settings.file_format, scene.render.image_settings.quality = "JPEG", 92
    rest = engine.matrix_world.copy()
    for title, x, az, el, wide, size in (("ahead", 14, 8, -4, 104, (2600, 1150)), ("ahead-near", 14, 14, -6, 34, (2000, 900)), ("ahead-nose", 6, 34, -5, 26, (2000, 900)), ("ahead-tail", 62, 14, -6, 26, (2000, 900))):
        engine.matrix_world = Matrix.Translation((x, AHEAD, UNDER)) @ rest
        d.lens = 18 / math.tan(math.radians(wide / 2))
        eye.matrix_world = (-town.toward(az, el)).to_track_quat("Z", "Y").to_matrix().to_4x4()
        scene.render.resolution_x, scene.render.resolution_y, scene.render.resolution_percentage = *size, 100
        scene.render.filepath = os.path.join(folder, "look", f"{title}.jpg")
        bpy.ops.render.render(write_still=True)
        print(f"SHOWN {title}")


def main():
    folder, *quality = sys.argv[sys.argv.index("--") + 1:]
    quality = quality[0] if quality else "draft"
    scale, samples = SHOTS[quality]
    out = os.path.join(folder, "out" if quality == "final" else "look")
    for path in (out, os.path.join(folder, "look")):
        os.makedirs(path, exist_ok=True)
    rk.fresh((64, 64))
    town.night()
    lights()
    looks = rc.wardrobe(side=town.RUBY, dim=0.55, size=5.0, neon=0.62, glow=0.7)
    track = pictured_track(looks, scale, samples)
    # The train by itself, but for the light the beam keeps from it.
    for o in list(bpy.context.scene.objects):
        if o.name.startswith(("Pylon", "Wash")):
            bpy.data.objects.remove(o)
        elif o.name.startswith("Span"):
            o.visible_camera = False
    shape = train()
    rc.link("Train", meshed(shape, "Train", looks, clear_glass()), there())
    aboard()
    engine = pictured_train(shape, scale, samples)
    page, spots = town.shelved(engine[2] + track[2], round(2048 * scale))
    parts, n = {}, 0
    for title, (points, faces, pictures, where) in (("Train", engine), ("Track", track)):
        parts[title] = points, faces, np.vstack([w + spots[n + i] for i, w in enumerate(where)])
        n += len(pictures)
    left, right = engine[2][:2]
    rc.save(os.path.join(folder, "look", "side.jpg"), np.vstack([p[:min(left.shape[0], right.shape[0]), :min(left.shape[1], right.shape[1])] for p in (left, right)]), 94)
    town.modelled("SkyTrain", parts, page, out)
    ahead(folder, out)


if __name__ == "__main__":
    main()
