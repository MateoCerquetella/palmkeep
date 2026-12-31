"""Neon City as you see it from your rooftop while the menu is open. What is too far off to have depth is rendered once, as the
walls of a box round your head: city-front, city-right, city-back, city-left, city-up and city-down. The nearest towers are
real, for they move against the rest when you do: CityNear.usdz, wearing the picture of themselves from where you stand.
city-beaten is a piece of city-front to lay over it: their tyrant with the power gone from his eyes and his core. (rival renders
that same piece as he is, and lays it into the city-front the game has: for a change to him alone.)

    blender -b --factory-startup -noaudio --python tools/assets/render_city.py -- <folder> <wall, near, beaten or rival>[,...] [draft|half|final]

draft and half are for looking at: <folder>/look. What's finished goes to <folder>/out. The towers, the robots, the light and the
developing are the key art's own (render_key.py, render_cards.py), so the city round you is the one in the pictures.

Units are metres, your eyes are at the origin, +Y is ahead (the app's -Z), +Z is up.
"""
import bmesh
import bpy
import json
import math
import os
import random
import sys

import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import model_kit  # noqa: E402
import own_depths  # noqa: E402
import render_cards as rc  # noqa: E402
import render_key as rk  # noqa: E402
import robots_heavy  # noqa: E402
from render_cards import RED, Actor, link, material, wardrobe  # noqa: E402
from rig_kit import turned  # noqa: E402

STREET = -84.0          # how far down the streets are
MOON = (-33.0, 17.0)    # where things stand: degrees to the right of straight ahead, degrees up
RIVAL = 36.0
UP, DOWN = 0.92, 0.62   # how far the walls of the box reach, for each metre they are away
SHARP = {"front": 1.0, "left": 0.72, "right": 0.72, "back": 0.40, "up": 0.40, "down": 0.36}     # against 34 pixels a degree, which is the headset's
SHOTS = {"draft": (0.22, 40), "half": (0.5, 64), "final": (1.0, 72)}       # how big, samples


def toward(az, el=0.0):
    a, e = math.radians(az), math.radians(el)
    return Vector((math.sin(a) * math.cos(e), math.cos(a) * math.cos(e), math.sin(e)))


# MARK: The air

class Night(rk.Sky):
    """The night over the whole city. Its colour goes by direction: stops [(degrees up, colour)], glows [(az, el, across, up,
    colour, how ragged)] in degrees. It is thick in the streets and thin over the roofs: `thick` at street level, gone
    `deep` metres up, and `thin` everywhere, a metre."""

    def __init__(self, stops, glows, thick, thin, deep, sky, streets, cloudy=(0.72, 1.30), seed=0.0):
        super().__init__(cloudy=cloudy, stops=stops, glows=glows, seed=seed)
        self.thick, self.thin, self.deep, self.sky, self.streets = thick, thin, deep, sky, streets

    def colour(self, s):
        way = s.add("VectorMath", {0: s.add("NewGeometry", out="Incoming"), 3: -1.0}, operation="SCALE")
        x, y, z = s.add("SeparateXYZ", {0: way}, out=0).node.outputs
        el = s.math("MULTIPLY", s.math("ARCSINE", z), 180 / math.pi)
        az = s.math("MULTIPLY", s.math("ARCTAN2", x, y), 180 / math.pi)
        out = tuple(self.stops[0][1])
        for (h0, _), (h1, c) in zip(self.stops, self.stops[1:]):
            out = s.mix(s.span(el, h0, h1), out, tuple(c))
        at = s.add("CombineXYZ", {0: x, 1: y, 2: s.math("ADD", s.math("MULTIPLY", z, 3.4), self.seed)})
        cloud = s.add("TexNoise", {"Vector": at, "Scale": 2.3, "Detail": 7.0, "Roughness": 0.56, "Distortion": 0.5}, noise_dimensions="3D")
        k = s.span(cloud, 0.25, 0.75, *self.cloudy)
        out = s.mix(1.0, out, s.add("CombineXYZ", {0: k, 1: k, 2: k}), "MULTIPLY")
        for gaz, gel, across, up, c, ragged in self.glows:
            off = s.add("Math", {0: s.math("SUBTRACT", az, gaz), 1: 180.0, 2: -180.0}, operation="WRAP")
            dx, dy = s.math("DIVIDE", off, across), s.math("DIVIDE", s.math("SUBTRACT", el, gel), up)
            f = s.math("EXPONENT", s.math("MULTIPLY", s.math("POWER", s.math("ADD", s.math("MULTIPLY", dx, dx), s.math("MULTIPLY", dy, dy)), 0.72), -1.0))
            if ragged:
                f = s.math("MULTIPLY", f, s.span(cloud, 0.5 - 0.42 * ragged, 0.74, 1 - ragged, 1.0 + 0.5 * ragged))
            out = s.mix(1.0, out, s.mix(1.0, tuple(c), s.add("CombineXYZ", {0: f, 1: f, 2: f}), "MULTIPLY"), "ADD")
        return out

    def stars(self, s):
        """Only where the city's own light doesn't reach."""
        way = s.add("VectorMath", {0: s.add("NewGeometry", out="Incoming"), 3: -1.0}, operation="SCALE")
        z = s.add("SeparateXYZ", {0: way}, out=2)
        cell = s.add("TexVoronoi", {"Vector": way, "Scale": 46.0}, out="Distance").node.outputs
        odds = s.add("SeparateXYZ", {0: cell["Color"]}, out=0).node.outputs
        dot = s.span(cell["Distance"], 0.030, 0.008)
        f = s.math("MULTIPLY", s.math("MULTIPLY", dot, s.math("POWER", odds[0], 5.0)), s.span(z, 0.30, 0.72))
        return s.mix(s.math("MULTIPLY", f, 1.0, clamp=True), (0, 0, 0), s.mix(odds[1], (0.62, 0.72, 1.0), (1.0, 0.86, 0.78)))

    def world(self):
        w = bpy.data.worlds.new("Night")
        bpy.context.scene.world = w
        w.use_nodes = True
        t = w.node_tree
        t.nodes.clear()
        s = rc.Nodes(t)
        up = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Generated")}, out=2)
        lit = s.add("Background", {"Color": s.mix(s.span(up, -0.35, 0.25), self.streets, self.sky), "Strength": 1.0})
        out = t.nodes.new("ShaderNodeOutputWorld")
        seen = s.add("Background", {"Color": s.mix(1.0, self.colour(s), self.stars(s), "ADD"), "Strength": 1.0})
        t.links.new(s.add("MixShader", {0: self.looking(s)[0], 1: lit, 2: seen}), out.inputs[0])

    def over(self, s, shader):
        here = s.add("NewGeometry", out="Position")
        far = s.add("VectorMath", {0: here}, operation="LENGTH", out="Value")
        a = s.math("MAXIMUM", s.math("DIVIDE", s.math("SUBTRACT", s.add("SeparateXYZ", {0: here}, out=2), STREET), self.deep), 0.0)
        b = -STREET / self.deep
        # How thick it is on the way there, on average: e^-h between your height and that one's.
        mean = s.math("DIVIDE", s.math("SUBTRACT", s.math("EXPONENT", s.math("MULTIPLY", a, -1.0)), math.exp(-b)), s.math("ADD", s.math("SUBTRACT", b, a), 0.00071))
        depth = s.math("MULTIPLY", far, s.math("ADD", self.thin, s.math("MULTIPLY", mean, self.thick)))
        fog = s.math("SUBTRACT", 1.0, s.math("EXPONENT", s.math("MULTIPLY", depth, -1.0)))
        return s.add("MixShader", {0: s.math("MULTIPLY", fog, self.looking(s)[0], clamp=True), 1: shader, 2: s.add("Emission", {"Color": self.colour(s), "Strength": 1.0})})


def bank(far, tall, thick, seed, low, stretch=1.0):
    """A bank of haze all the way round you, the colour of the sky behind it."""
    n = 96
    verts = [(far * math.sin(2 * math.pi * i / n), far * math.cos(2 * math.pi * i / n), z) for z in (low, low + tall) for i in range(n)]

    def build(s):
        here = s.add("NewGeometry", out="Position")
        x, y, z = s.add("SeparateXYZ", {0: here}, out=0).node.outputs
        at = s.add("CombineXYZ", {0: s.math("DIVIDE", x, 42.0 * stretch), 1: s.math("DIVIDE", y, 42.0 * stretch), 2: s.math("ADD", s.math("DIVIDE", z, 15.0 * stretch), seed)})
        cloud = s.add("TexNoise", {"Vector": at, "Scale": 1.0, "Detail": 6.0, "Roughness": 0.56, "Distortion": 0.4}, noise_dimensions="3D")
        f = s.math("MULTIPLY", s.span(cloud, 0.32, 0.72), s.math("MULTIPLY", s.span(z, low + tall, low + 0.15 * tall), thick))
        return s.add("MixShader", {0: s.math("MULTIPLY", f, rc.AIR.looking(s)[0]), 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": rc.AIR.colour(s), "Strength": 1.0})})
    me = bpy.data.meshes.new("Bank")
    me.from_pydata(verts, [], [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)])
    me.materials.append(material("Bank", build))
    link("Bank", me).visible_shadow = False


# MARK: The city

TOPS = ((-180, 26), (-150, 32), (-112, 22), (-84, 34), (-60, 27), (-51, 20), (-44, 7), (-23, 5), (-15, 11), (-4, 13), (6, 9), (14, 12), (21, 1), (51, 1), (59, 21), (72, 33), (98, 23), (130, 33), (155, 24), (180, 26))
TURN = 17.0             # the street grid, against straight ahead
PITCH = 46.0            # from one street to the next


def tops(az):
    """How high the city reaches in that direction, in degrees: it leaves room for the moon and for the rival."""
    for (a, p), (b, q) in zip(TOPS, TOPS[1:]):
        if a <= az <= b:
            k = (az - a) / (b - a)
            return p + (q - p) * k * k * (3 - 2 * k)
    return TOPS[0][1]


def rooms(name, rgb, strength):
    """What's behind the towers' windows: lamps nearer to one pane than to the next, blinds, somebody's shadow."""
    def build(s):
        x, y, z = s.add("SeparateXYZ", {0: s.add("NewGeometry", out="Position")}, out=0).node.outputs
        at = s.add("CombineXYZ", {0: x, 1: y, 2: s.math("MULTIPLY", z, 1.6)})
        lamp = s.span(s.noise(at, 0.20, 1), 0.30, 0.68, 0.55, 1.20)
        slat = s.span(s.math("ABSOLUTE", s.math("SUBTRACT", s.math("FRACT", s.math("DIVIDE", z, 0.42)), 0.5)), 0.12, 0.30, 0.58, 1.0)
        blind = s.math("GREATER_THAN", s.noise(at, 0.21, 0), 0.56)
        k = s.math("MULTIPLY", lamp, s.mix(blind, (1, 1, 1), s.add("CombineXYZ", {0: slat, 1: slat, 2: slat})))
        return rc.AIR.over(s, s.add("Emission", {"Color": (*rgb, 1), "Strength": s.math("MULTIPLY", k, strength)}))
    return material(name, build)


def tower(which, at, tall, yaw, red=False, slim=1.0, *, kept={}):
    """One of the city's five, standing on the street, in our light or in theirs."""
    parts, _, _, (low, high) = rc.load(f"Skyline{which}", 1)
    if (which, red) not in kept:
        kept[which, red] = []
        for me in parts.values():
            me = me.copy()
            for m in TOWERS[red]:
                me.materials.append(m)
            kept[which, red].append(me)
    k = tall / (high[2] - low[2])
    return [link("Tower", me, Matrix.Translation((at[0], at[1], STREET)) @ turned(0, 0, yaw) @ Matrix.Diagonal((k * slim, k * slim, k, 1)) @ Matrix.Translation((0, 0, -low[2])))
            for me in kept[which, red]]


def is_theirs(az, rng):
    """The city is split like the board: blue on your left, red round their tyrant."""
    k = min(1.0, max(0.0, (24 - abs(az - 50)) / 22 + 1.0)) if -20 < az < 120 else 0.0
    return rng.random() < 0.94 * k


CYAN, MAGENTA, WARM, RUBY = (0.06, 0.60, 0.92), (0.90, 0.08, 0.60), (1.0, 0.56, 0.22), (1.0, 0.055, 0.050)


def lit_walls():
    """The city's plain blocks: rows of windows, some lit, in the towers' own colours. who: a number of its own for each."""
    def build(s):
        x, y, z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
        nx, _, nz = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Normal")}, out=0).node.outputs
        who = s.add("Attribute", attribute_name="who", out="Fac")
        along = s.math("ADD", s.math("MULTIPLY", s.math("GREATER_THAN", s.math("ABSOLUTE", nx), 0.5), s.math("SUBTRACT", y, x)), x)

        def dice(a, b, salt):
            return s.add("TexWhiteNoise", {"Vector": s.add("CombineXYZ", {0: a, 1: b, 2: s.math("ADD", s.math("MULTIPLY", who, 97.0), salt)})}, out="Value", noise_dimensions="3D")
        wide, high = s.span(dice(0.0, 0.0, 1.0), 0.0, 1.0, 3.2, 5.6), s.span(dice(0.0, 0.0, 2.0), 0.0, 1.0, 3.4, 5.0)
        u, v = s.math("DIVIDE", along, wide), s.math("DIVIDE", z, high)
        cu, cv, fu, fv = s.math("FLOOR", u), s.math("FLOOR", v), s.math("FRACT", u), s.math("FRACT", v)
        pane = s.math("MULTIPLY", s.math("MULTIPLY", s.math("GREATER_THAN", fu, 0.16), s.math("LESS_THAN", fu, 0.84)),
                      s.math("MULTIPLY", s.math("GREATER_THAN", fv, 0.24), s.math("LESS_THAN", fv, 0.80)))
        # Whole floors are lit or dark together more often than not, and each block has a colour it keeps to.
        on = s.math("GREATER_THAN", s.math("ADD", s.math("MULTIPLY", dice(cu, cv, 3.0), 0.55), s.math("MULTIPLY", dice(7.0, cv, 4.0), 0.45)), s.span(dice(2.0, 2.0, 7.0), 0.0, 1.0, 0.56, 0.76))
        theirs = s.add("Attribute", attribute_name="theirs", out="Fac")
        kind, stray = dice(3.0, 3.0, 6.0), dice(cu, cv, 5.0)
        ours = s.mix(s.math("GREATER_THAN", kind, 0.56), CYAN, s.mix(s.math("GREATER_THAN", kind, 0.80), MAGENTA, WARM))
        red = s.mix(s.math("GREATER_THAN", kind, 0.62), RUBY, s.mix(s.math("GREATER_THAN", kind, 0.86), MAGENTA, WARM))
        light = s.mix(theirs, ours, red)
        light = s.mix(s.math("GREATER_THAN", stray, 0.90), light, WARM)
        side = s.math("LESS_THAN", s.math("ABSOLUTE", nz), 0.5)
        side = s.math("MULTIPLY", side, s.math("GREATER_THAN", who, -0.5))
        power = s.math("MULTIPLY", s.math("MULTIPLY", s.math("MULTIPLY", pane, on), side), s.span(dice(cu, cv, 8.0), 0.0, 1.0, 0.6, 3.6))
        wall = s.mix(dice(5.0, 5.0, 9.0), (0.030, 0.036, 0.062), (0.052, 0.034, 0.066))
        return rc.AIR.over(s, s.add("BsdfPrincipled", {"Base Color": wall, "Roughness": 0.45, "Metallic": 0.3, "Emission Color": light, "Emission Strength": power}))
    return material("Lit walls", build)


def blocks(rows):
    """The plain ones, all in one: [(x, y, wide, deep, foot, top, a number of its own, whether it's theirs)] on the grid."""
    verts, faces, who, theirs = [], [], [], []
    for x, y, w, d, low, high, own, red in rows:
        n = len(verts)
        verts += [(x + sx * w / 2, y + sy * d / 2, z) for z in (low, high) for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        faces += [(n, n + 1, n + 5, n + 4), (n + 1, n + 2, n + 6, n + 5), (n + 2, n + 3, n + 7, n + 6), (n + 3, n, n + 4, n + 7), (n + 4, n + 5, n + 6, n + 7)]
        who += [own] * 5
        theirs += [float(red)] * 5
    me = bpy.data.meshes.new("Blocks")
    me.from_pydata(verts, [], faces)
    me.attributes.new("who", "FLOAT", "FACE").data.foreach_set("value", who)
    me.attributes.new("theirs", "FLOAT", "FACE").data.foreach_set("value", theirs)
    me.materials.append(lit_walls())
    link("Blocks", me, turned(0, 0, TURN))


def bars(rows, rgb, strength, name):
    """Tubes of light and lamps, as boxes on the grid: [(x, y, z, wide, deep, tall)]."""
    verts, faces = [], []
    for x, y, z, w, d, h in rows:
        n = len(verts)
        verts += [(x + sx * w / 2, y + sy * d / 2, z + sz * h) for sz in (0, 1) for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        faces += [(n, n + 1, n + 5, n + 4), (n + 1, n + 2, n + 6, n + 5), (n + 2, n + 3, n + 7, n + 6), (n + 3, n, n + 4, n + 7), (n + 4, n + 5, n + 6, n + 7), (n + 3, n + 2, n + 1, n)]
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.materials.append(rc.emitter(name, rgb, strength))
    link(name, me, turned(0, 0, TURN))


def streets():
    """What the ground gives off: lamps along the kerbs, and two files of cars down every street."""
    def build(s):
        x, y, _ = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
        light, glow = (0, 0, 0), 0.0
        for a, b, way in ((x, y, 0.0), (y, x, 50.0)):
            street = s.math("FLOOR", s.math("DIVIDE", a, PITCH))
            off = s.math("MULTIPLY", s.math("SUBTRACT", s.math("FRACT", s.math("DIVIDE", a, PITCH)), 0.5), PITCH)       # metres from its middle
            glow = s.math("MAXIMUM", glow, s.span(s.math("ABSOLUTE", off), 9.0, 2.0))
            lamps = s.math("MULTIPLY", s.span(s.math("ABSOLUTE", s.math("SUBTRACT", s.math("ABSOLUTE", off), 6.2)), 0.8, 0.3),
                           s.span(s.math("ABSOLUTE", s.math("SUBTRACT", s.math("FRACT", s.math("DIVIDE", b, 13.0)), 0.5)), 0.06, 0.03))
            light = s.mix(1.0, light, s.mix(lamps, (0, 0, 0), (3.4, 1.9, 0.9)), "ADD")
            for side, rgb in ((-2.3, (4.2, 2.6, 1.5)), (2.3, (3.6, 0.16, 0.14))):
                file = s.span(s.math("ABSOLUTE", s.math("SUBTRACT", off, side)), 1.0, 0.6)
                at = s.math("DIVIDE", b, 8.0)
                there = s.math("GREATER_THAN", s.add("TexWhiteNoise", {"Vector": s.add("CombineXYZ", {0: s.math("ADD", street, way), 1: s.math("FLOOR", at), 2: side})}, out="Value", noise_dimensions="3D"), 0.52)
                car = s.math("MULTIPLY", s.math("MULTIPLY", file, there), s.span(s.math("ABSOLUTE", s.math("SUBTRACT", s.math("FRACT", at), 0.5)), 0.28, 0.20))
                light = s.mix(1.0, light, s.mix(car, (0, 0, 0), rgb), "ADD")
        where = s.noise(s.add("TexCoord", out="Object"), 0.006, 3)
        base = s.mix(1.0, s.mix(s.span(where, 0.40, 0.60), (0.30, 0.030, 0.150), (0.28, 0.105, 0.035)), s.add("CombineXYZ", {0: glow, 1: glow, 2: glow}), "MULTIPLY")
        return rc.AIR.over(s, s.add("Emission", {"Color": s.mix(1.0, light, base, "ADD"), "Strength": 1.0}))
    me = bpy.data.meshes.new("Streets")
    r = 1600
    me.from_pydata([(-r, -r, 0), (r, -r, 0), (r, r, 0), (-r, r, 0)], [], [(0, 1, 2, 3)])
    me.materials.append(material("Streets", build))
    link("Streets", me, Matrix.Translation((0, 0, STREET)) @ turned(0, 0, TURN))


def built():
    """Every block from 80 metres to the haze, tall or low as tops() has it: near ones in full, far ones as blocks of windows."""
    rng = random.Random(2077)
    plain, tubes, lamps, whips = [], {"cyan": [], "magenta": [], "red": []}, [], []
    turn = turned(0, 0, TURN)
    n = 24
    for i in range(-n, n + 1):
        for j in range(-n, n + 1):
            gx, gy = i * PITCH, j * PITCH
            p = turn @ Vector((gx, gy, 0))
            r, az = math.hypot(p.x, p.y), math.degrees(math.atan2(p.x, p.y))
            if not 84 < r < 1080:
                continue
            # They may only be as tall as they'd look from here; a few reach that, most don't.
            limit = r * math.tan(math.radians(tops(az))) - STREET
            reach = 0.36 + 0.64 * rng.random() ** (1.2 if r < 260 else 2.2)
            tall = min(max(34.0, limit * reach), 330.0)
            red = is_theirs(az, rng)
            if r < 215 or rng.random() < (0.55 if r < 400 else 0.16):
                which = rng.choice((1, 2, 3, 4, 5, 1, 2, 3, 5))
                low, high = rc.load(f"Skyline{which}", 1)[3]
                broad = max(high[0] - low[0], high[1] - low[1]) / (high[2] - low[2])
                slim = rng.uniform(0.85, 1.35)
                tower(which, p, min(tall, 42.0 / broad / slim), rng.choice((0, 90, 180, 270)) + TURN, red, slim)
                continue
            own, w, d = rng.random(), rng.uniform(17, 32), rng.uniform(17, 32)
            top, x, y = STREET + tall, gx, gy
            plain.append((x, y, w, d, STREET, top, own, red))
            for _ in range(rng.choice((0, 1, 1, 2))):       # it steps back on its way up
                k = rng.uniform(0.60, 0.86)
                x, y = x + rng.uniform(-1, 1) * w * (1 - k) / 2, y + rng.uniform(-1, 1) * d * (1 - k) / 2
                w, d, foot, top = w * k, d * k, top, top + tall * rng.uniform(0.05, 0.16)
                plain.append((x, y, w, d, foot, top, own, red))
            for _ in range(rng.choice((1, 2, 3))):          # what stands on its roof: no window in it, so a number under 0
                a, b = rng.uniform(2.0, 6.5), rng.uniform(2.0, 6.5)
                plain.append((x + rng.uniform(-0.5, 0.5) * (w - a), y + rng.uniform(-0.5, 0.5) * (d - b), a, b, top, top + rng.uniform(1.5, 5.0), -1.0, red))
            if rng.random() < 0.34:
                sx, sy = rng.choice((-1, 1)), rng.choice((-1, 1))
                long = tall * rng.uniform(0.25, 0.7)
                tubes[rng.choice(("red", "red", "magenta") if red else ("cyan", "cyan", "magenta"))].append((x + sx * (w / 2 + 0.3), y + sy * (d / 2 + 0.3), top - long, 1.0, 1.0, long))
            if tall > 80 and rng.random() < 0.7:
                whips.append((x, y, top, 0.5, 0.5, rng.uniform(8, 24)))
                if rng.random() < 0.5:
                    lamps.append((x, y, top + whips[-1][5], 1.1, 1.1, 1.1))
    blocks(plain)
    for paint, rgb in (("cyan", CYAN), ("magenta", MAGENTA), ("red", RUBY)):
        bars(tubes[paint], rgb, 3.2, f"{paint} tubes")
    bars(lamps, (1.0, 0.08, 0.05), 9.0, "Beacons")
    bars(whips, (0.010, 0.010, 0.018), 0.0, "Masts")
    print(f"BUILT {len(plain)} plain blocks, {sum(o.name.startswith('Tower') for o in bpy.data.objects)} towers")


def horned():
    """From the streets the two blades at his temples are a cat's ears. Up there he gets a bull's horns in their place: out, up, and
    forward over his eyes."""
    plain = robots_heavy.horn

    def horn(s, path, *rest, **kw):
        if path[0][:3] == (4.5, -3.5, 3.4):
            path = [(4.0, -1.2, 2.6, 4.2, 3.9), (7.0, -0.8, 6.0, 4.0, 3.7), (8.7, -1.8, 10.4, 3.3, 3.1), (8.5, -4.6, 14.6, 2.4, 2.3), (6.9, -8.2, 17.8, 1.4, 1.4),
                    (5.0, -11.6, 19.2, 0.3, 0.4)]
            kw = {"bevel": 0.45, "pieces": 3, "inlay": ("accent", 0.2, 0.86, 0.36, -1)}
        plain(s, path, *rest, **kw)
    robots_heavy.horn = horn


def rival(power=1.0):
    """The one who runs this town stands over it: their tyrant, as tall as a hill, up to its knees in the haze."""
    far, tall = 540.0, 380.0
    at = toward(RIVAL) * far
    size = tall / 1.35
    look = wardrobe(side=RED, size=size, dim=0.22, glow=0.55, wet=0.35, grain=2.2)
    if power < 1:       # his eyes and his core: red glass with the lamp behind it out
        look[2] = rc.glowing("Out", (0.05, 0.004, 0.006), RED, 7.0 * 0.55 * power)
    horned()
    head = Actor("Overlord", (at.x, at.y, STREET - 6), yaw=-RIVAL + 16, size=size, clip="idle", t=0.15, cuts=2, look=look).points(only=["Head"])
    print("HIS HEAD goes from", *(f"{f(head[:, 0] / head[:, 1]):.3f}, {f(head[:, 2] / head[:, 1]):.3f}" for f in (np.min, np.max)), "on the wall")


def sun(az, el, power, colour, soft):
    data = bpy.data.lights.new("Sun", "SUN")
    data.energy, data.color, data.angle = power, colour, math.radians(soft)
    o = bpy.data.objects.new("Sun", data)
    bpy.context.scene.collection.objects.link(o)
    o.rotation_euler = (-toward(az, el)).to_track_quat("-Z", "Y").to_euler()


def night():
    """The air, the moon's light and the sky's, and what the towers are made of."""
    global TOWERS
    rc.AIR = Night(stops=((-60, (0.070, 0.010, 0.060)), (-22, (0.074, 0.012, 0.074)), (-7, (0.040, 0.013, 0.082)), (1, (0.026, 0.014, 0.088)), (9, (0.017, 0.013, 0.080)), (24, (0.007, 0.009, 0.050)), (48, (0.002, 0.004, 0.024)), (90, (0.001, 0.002, 0.011))),
                   glows=((MOON[0], MOON[1] - 2, 17, 13, (0.300, 0.085, 0.055), 0.35), (MOON[0] + 4, 1, 40, 5.5, (0.150, 0.026, 0.110), 0.4), (RIVAL, 9, 17, 14, (0.150, 0.010, 0.022), 0.4),
                          (4, 0, 22, 5, (0.006, 0.050, 0.110), 0.4), (92, 1, 46, 7, (0.006, 0.070, 0.120), 0.5), (-98, 1, 44, 7, (0.006, 0.050, 0.110), 0.5), (180, 1, 60, 8, (0.110, 0.016, 0.095), 0.5)),
                   thick=0.050, thin=0.00125, deep=25.0, sky=(0.040, 0.050, 0.170), streets=(0.30, 0.034, 0.190), seed=11.0)
    rc.AIR.world()
    ours = wardrobe(dim=0.40)[:4]
    light = [rooms("Neon magenta", MAGENTA, 2.3), rooms("Neon warm", WARM, 1.9)]
    TOWERS = {False: ours + [rooms("Neon cyan", CYAN, 2.2)] + light, True: ours + [rooms("Neon ruby", RUBY, 2.6)] + light}
    sun(MOON[0], MOON[1], 3.4, (1.0, 0.48, 0.24), 3.0)
    sun(150, 42, 0.22, (0.36, 0.50, 1.0), 20.0)


def city(power=1.0):
    night()
    streets()
    built()
    rival(power)
    r = 1500.0
    rk.moon(toward(*MOON) * r, r * math.tan(math.radians(8.2)), veil=(0.04, 0.90), torn=2.0)
    for far, tall, thick, seed, low in ((130, 60, 0.30, 2.0, STREET), (240, 84, 0.40, 5.0, STREET), (390, 118, 0.45, 9.0, STREET), (640, 150, 0.50, 13.0, STREET)):
        bank(far, tall, thick, seed, low, stretch=far / 200)


# MARK: The walls

WALLS = {"front": ((1, 0, 0), (0, 0, 1)), "right": ((0, -1, 0), (0, 0, 1)), "back": ((-1, 0, 0), (0, 0, 1)), "left": ((0, 1, 0), (0, 0, 1)),
         "up": ((1, 0, 0), (0, -1, 0)), "down": ((1, 0, 0), (0, 1, 0))}       # which way its picture's right and top point
EDGE = 0.10             # rendered this much wider, so light spills over from what is past the edge
KEEP = 0.01             # of which the picture keeps this much: a texture's own edge is never seen (City.swift)


def fine(wall, scale):
    """Pixels for one unit of slope."""
    return round(34 * 180 / math.pi * SHARP[wall] * scale)


def seen(wall, middle, w, h, n, samples):
    """w x h pixels of a wall as light, seen from your eyes, round the slopes `middle`. Rows from the top."""
    right, top = (Vector(v) for v in WALLS[wall])
    d = bpy.data.cameras.new("Eye")
    o = bpy.data.objects.new("Eye", d)
    bpy.context.scene.collection.objects.link(o)
    bpy.context.scene.camera = o
    d.sensor_fit, d.sensor_width, d.clip_start, d.clip_end = "HORIZONTAL" if w >= h else "VERTICAL", 36.0, 0.5, 4000.0
    d.sensor_height = 36.0
    d.lens = 36.0 * n / max(w, h)
    d.shift_x, d.shift_y = (v * n / max(w, h) for v in middle)
    o.matrix_world = Matrix((right, top, right.cross(top))).transposed().to_4x4()
    return rc.render(w, h, samples)


def shot(wall, scale, samples):
    """A whole wall, how much of its rim to cut off, and how many pixels a unit of slope is."""
    # Slopes to its edges. The box is as high and as deep as UP and DOWN say, so its lid and its floor are nearer than its walls.
    across = {"up": 1 / UP, "down": 1 / DOWN}.get(wall, 1.0)
    high, low = (UP, DOWN) if wall not in ("up", "down") else (across, across)
    n, edge = fine(wall, scale), EDGE * across
    w, h = 2 * round(n * (across + edge)), 2 * round(n * ((high + low) / 2 + edge))
    return seen(wall, (0, (high - low) / 2), w, h, n, samples), round(n * edge) - round(n * across * KEEP), n


def developed(img, n):
    """Bloom on the lights, then the film's own view."""
    rgb = np.minimum(img[..., :3], 40.0)
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    bright = np.minimum(rgb, 14.0) * rc.eased(lum, 0.55, 2.0)[..., None]
    glow = sum(k * rc.blurred(bright, s * n) for s, k in ((0.0022, 0.55), (0.007, 0.60), (0.021, 0.55), (0.060, 0.50)))
    return rc.shown(np.maximum(rgb + 0.10 * glow, 0) + np.array((0.0014, 0.0010, 0.0036), dtype=np.float32))


def grained(rgb):
    """A hair of grain, or a dark sky shows its steps."""
    return rgb + (np.random.default_rng(1).random(rgb.shape[:2], dtype=np.float32)[..., None] - 0.5) / 255 * 1.6


# Where his horns, his face and his core are on the front wall, in slopes: from the left, from below (Tyrant.swift has them too).
FACE = ((0.55, 1.00), (0.05, 0.79))
SOFT = 0.06             # how far the piece fades out at its edges


def solid(n):
    """How solid that piece is, n pixels to a unit of slope: it fades out at its edges."""
    x, y = ((np.arange(round((b - a) * n)) + 0.5) / n for a, b in FACE)
    fade = [rc.eased(np.minimum(v, size - v), 1 / n, SOFT) for v, size in ((x, FACE[0][1] - FACE[0][0]), (y, FACE[1][1] - FACE[1][0]))]
    return (fade[1][:, None] * fade[0][None, :]).astype(np.float32)[..., None]


def face(quality, power):
    """That piece of the front wall, and how many pixels a unit of slope is."""
    scale, samples = SHOTS[quality]
    city(power)
    n = fine("front", scale)
    (x0, x1), (y0, y1) = FACE
    return grained(developed(seen("front", ((x0 + x1) / 2, (y0 + y1) / 2), 2 * round(n * (x1 - x0) / 2), 2 * round(n * (y1 - y0) / 2), n, samples), n)), n


def beaten(folder, quality):
    """It once he has lost his power, and how solid it is (white: all of it)."""
    out = os.path.join(folder, "out" if quality == "final" else "look")
    rc.save(os.path.join(out, "city-beaten.jpg"), face(quality, 0.012)[0], 88)
    # Coarse is fine for that: it's all one soft edge.
    rc.save(os.path.join(out, "city-beaten-mask.png"), np.repeat(solid(240), 3, axis=2), most=10 ** 9)


def again(folder, quality):
    """city-front.jpg with him painted anew."""
    img, n = face(quality, 1.0)
    rc.save(os.path.join(folder, "look", "rival.jpg"), img, 90)
    if quality != "final":
        return
    wall = bpy.data.images.load(os.path.join(HERE, "../../Palmkeep/Resources/Pictures/city-front.jpg"))
    w, h = wall.size
    old = np.empty(w * h * 4, dtype=np.float32)
    wall.pixels.foreach_get(old)
    old = old.reshape(h, w, 4)[::-1, :, :3]
    # (Its own edge is a little past the wall's: KEEP.)
    left, top = round(w / 2 + n * FACE[0][0]), round(h / 2 + n * ((UP - DOWN) / 2 - FACE[1][1]))
    ph, pw = min(img.shape[0], h - top), min(img.shape[1], w - left)
    k = solid(n)
    k = np.pad(k, ((0, max(0, ph - k.shape[0])), (0, max(0, pw - k.shape[1])), (0, 0)))[:ph, :pw]
    there = old[top:top + ph, left:left + pw]
    print(f"LAID IN at {left}, {top}: {pw} x {ph} of {w} x {h}, off by {np.abs(there - img[:ph, :pw])[k[..., 0] < 0.5].mean():.4f} at the edges")
    old[top:top + ph, left:left + pw] = there * (1 - k) + img[:ph, :pw] * k
    rc.save(os.path.join(folder, "out", "city-front.jpg"), old, 90)


# MARK: The nearest towers

# (degrees to the right, metres off, which, how far its top is above your eyes, turned, theirs, how much stouter)
NEAR = ((-57, 47, 1, 20, 20, False, 1.0), (-80, 62, 5, 30, 0, False, 1.1), (-103, 44, 4, 9, 35, False, 1.1), (-128, 58, 3, 24, 0, False, 1.1), (-155, 48, 2, 17, 15, False, 1.0),
        (178, 60, 1, 34, 40, False, 1.0), (152, 46, 5, 12, 10, False, 1.1), (126, 57, 4, 22, 0, True, 1.15), (101, 46, 2, 26, 25, True, 1.0), (77, 60, 3, 19, 0, True, 1.15),
        (59, 45, 1, 10, 45, True, 1.1), (25, 52, 5, -14, 20, True, 1.2), (-15, 47, 4, -9.5, 14, False, 1.2), (-37, 60, 2, -6, 30, False, 1.1))
DENSE = 28.0            # pixels a degree
STEP = 4.0              # a picture lies on them in pieces no wider than this


def lowest(az):
    """How far down you can see past the edge of your roof, from a step or two off its middle, in degrees."""
    return -32 if abs(az) < 48 else -14 if abs(az) < 130 else -24


def filled(rgb, solid, steps=12):
    """What's solid, grown outward: the picture's edge must not show what's behind it."""
    rgb = np.where(solid[..., None], rgb, 0).astype(np.float32)
    known = solid.astype(np.float32)
    for _ in range(steps):
        total, count = np.zeros_like(rgb), np.zeros_like(known)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                total += np.roll(rgb * known[..., None], (dy, dx), (0, 1))
                count += np.roll(known, (dy, dx), (0, 1))
        new = (known < 0.5) & (count > 0)
        rgb[new] = total[new] / count[new][:, None]
        known[new] = 1.0
    return rgb


def sheet(spec, dense, samples):
    """One near tower as you see it."""
    az, r, which, top, yaw, red, slim = spec
    objects = tower(which, toward(az) * r, top - STREET, yaw, red, slim)
    out = pictured(objects, az, r * math.tan(math.radians(lowest(az))), dense, samples)
    for q in objects:
        bpy.data.objects.remove(q, do_unlink=True)
    print(f"SHEET {which} at {az}: {out[4].shape[1]} x {out[4].shape[0]}, {len(out[1])} triangles")
    return out


def pictured(objects, az, foot, dense, samples):
    """What of these you can see from where you stand, above `foot` (m), cut small; the angles its picture spans, round the direction
    `az`; and the picture (straight up and down, straight across, `dense` pixels a radian)."""
    bm = bmesh.new()
    for o in objects:
        me = o.data.copy()
        me.transform(o.matrix_world)
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)

    def cut(at, normal, away=False):
        bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=at, plane_no=normal, clear_outer=away)
    cut((0, 0, foot), (0, 0, -1), away=True)
    bm.normal_update()
    hidden = [f for f in bm.faces if f.normal.dot(-f.calc_center_median().normalized()) < -0.035]
    bmesh.ops.delete(bm, geom=hidden, context="FACES")
    box = np.array([v.co[:] for v in bm.verts])
    for axis in range(3):
        normal = [0, 0, 0]
        normal[axis] = 1
        for c in np.arange(math.ceil(box[:, axis].min() / STEP), box[:, axis].max() / STEP) * STEP:
            cut([c * q for q in normal], normal)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    co = np.array([v.co[:] for v in bm.verts])
    a = math.radians(az)
    side = np.arctan2(co[:, 0] * math.cos(a) - co[:, 1] * math.sin(a), co[:, 0] * math.sin(a) + co[:, 1] * math.cos(a))
    up = np.arctan2(co[:, 2], np.hypot(co[:, 0], co[:, 1]))
    pad = 5 / dense
    x0, x1, y0, y1 = side.min() - pad, side.max() + pad, up.min() - pad, up.max() + pad
    w, h = round((x1 - x0) * dense), round((y1 - y0) * dense)

    d = bpy.data.cameras.new("Eye")
    d.type, d.panorama_type, d.clip_start, d.clip_end = "PANO", "EQUIRECTANGULAR", 0.5, 4000.0
    d.longitude_min, d.longitude_max, d.latitude_min, d.latitude_max = x0, x1, y0, y1
    o = bpy.data.objects.new("Eye", d)
    bpy.context.scene.collection.objects.link(o)
    bpy.context.scene.camera = o
    o.matrix_world = Matrix.Rotation(-a, 4, "Z") @ Matrix.Rotation(math.pi / 2, 4, "X")
    bpy.context.scene["cutout"] = True
    img = rc.render(w, h, samples)
    solid = img[..., 3]
    light = filled(img[..., :3] / np.maximum(solid, 1e-3)[..., None], solid > 0.6)
    picture = developed(light, dense)
    faces = [[v.index for v in f.verts] for f in bm.faces]
    bm.free()
    return co, faces, (side - x0) * dense, (y1 - up) * dense, picture, solid, (a, x0, x1, y0, y1)


def shelved(pictures, wide):
    """Pictures on one page: the tallest first, side by side, as many rows as it takes. Returns the page and each one's (left, top)."""
    x, y, row, spots = 0, 0, 0, {}
    for i in sorted(range(len(pictures)), key=lambda i: -pictures[i].shape[0]):
        h, w, _ = pictures[i].shape
        if x + w > wide:
            x, y, row = 0, y + row, 0
        spots[i], x, row = (x, y), x + w, max(row, h)
    page = np.zeros((-(-(y + row) // 4) * 4, wide, 3), dtype=np.float32)
    for i, (left, top) in spots.items():
        h, w, _ = pictures[i].shape
        page[top:top + h, left:left + w] = pictures[i]
    return page, spots


def modelled(name, parts, page, folder):
    """<folder>/<name>.usdz, off one page: {part: (points, faces, where each point is on the page (px from its top left))}."""
    path = os.path.join(folder, f"{name}_body.jpg")
    rc.save(path, page, 90)
    image = bpy.data.images.load(path, check_existing=False)
    image.name = f"{name}_body"
    image.pack()
    image.filepath_raw = image.packed_files[0].filepath = f"//{name}_body.jpg"
    look, home, root = own_depths.printed(name, image), own_depths.collection(name), None
    if len(parts) > 1:
        root = bpy.data.objects.new(name, None)
        home.objects.link(root)
    for title, (points, faces, spots) in parts.items():
        me = bpy.data.meshes.new(title + "Mesh")
        me.from_pydata(points, [], faces)
        layer = me.uv_layers.new(name="UVMap")
        loops = np.empty(len(me.loops), dtype=np.int32)
        me.loops.foreach_get("vertex_index", loops)
        uv = np.array(spots, dtype=np.float32) / (page.shape[1], page.shape[0])
        uv[:, 1] = 1 - uv[:, 1]
        layer.data.foreach_set("uv", uv[loops].ravel())
        me.materials.append(look)
        o = bpy.data.objects.new(title, me)
        o.parent = root
        home.objects.link(o)
    model_kit.export(name, folder)
    print(f"PAGE {page.shape[1]} x {page.shape[0]}, {sum(len(f) for _, f, _ in parts.values())} triangles")


def near(folder, quality):
    """CityNear.usdz: all of them in one, off one picture."""
    scale, samples = {"draft": (0.4, 32), "half": (0.7, 64), "final": (1.0, 160)}[quality]
    night()
    sheets = [sheet(spec, DENSE * scale * 180 / math.pi, samples) for spec in NEAR]
    page, spots = shelved([s[4] for s in sheets], round(4096 * scale))
    points, faces, where = [], [], []
    for i, (co, polys, u, v, picture, solid, span) in enumerate(sheets):
        n = len(points)
        points += co.tolist()
        faces += [[n + k for k in f] for f in polys]
        where += list(zip(spots[i][0] + u, spots[i][1] + v))
        rc.save(os.path.join(folder, "look", f"near-{i}.png"), np.dstack([picture, solid[..., None]]), most=1 << 40)
    with open(os.path.join(folder, "look", "near.json"), "w") as f:
        json.dump([list(map(float, s[6])) for s in sheets], f)
    modelled("CityNear", {"CityNear": (points, faces, where)}, page, os.path.join(folder, "out" if quality == "final" else "look"))


def main():
    folder, walls, *quality = sys.argv[sys.argv.index("--") + 1:]
    quality = quality[0] if quality else "draft"
    scale, samples = SHOTS[quality]
    for wall in walls.split(","):
        rk.fresh((64, 64))
        tower.__kwdefaults__["kept"].clear()
        if wall in ("near", "beaten", "rival"):
            {"near": near, "beaten": beaten, "rival": again}[wall](folder, quality)
            continue
        city()
        img, cut, n = shot(wall, scale, samples)
        rgb = developed(img, n)
        rgb = grained(rgb[cut:-cut, cut:-cut])
        rc.save(os.path.join(folder, "out" if quality == "final" else "look", f"city-{wall}.jpg"), rgb, 88 if quality == "final" else 90)


if __name__ == "__main__":
    main()
