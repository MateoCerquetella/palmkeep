"""Palmkeep's closing film: 288 frames, 24 a second, 1920 x 1200, four shots and not a word. The last push; lights on; the view;
thanks. The app runs its credits over the last frame.

    SHOT=1 FROM=1 TO=62 blender -b --factory-startup -noaudio --python tools/assets/render_ending.py -- <folder> [block|look|final]

It is render_film.py's sister and lives off it: shots, puppets, camera, sparks, finish and files are all made there (see its first
lines for how to run it); here is only what this film adds. The great steel finger is the title picture's (the_palm.py).

Units are theirs: a robot stands 1 tall, the camera looks along +Y, robots face it (-Y). Time is in frames of the film, everywhere.
"""
import math
import os
import random
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import render_cards as rc  # noqa: E402
import render_film as rf  # noqa: E402
import render_key as rk  # noqa: E402
import robots_foreman  # noqa: E402
import robots_heavy  # noqa: E402
import robots_squad  # noqa: E402
import the_palm as tp  # noqa: E402
from model_kit import PAINTS, SIDE, Shape  # noqa: E402
from render_cards import ICE, K, RED, Actor, ball, glint, hot, lamp, link, material, nudge, wardrobe  # noqa: E402
from render_film import Camera, Finish, Puppet, Sprays, between, each, moves, stood, streaks  # noqa: E402
from rig_kit import Pose, hump, jolt, track, turned, wave  # noqa: E402

REEL = {1: (1, 62), 2: (63, 132), 3: (133, 206), 4: (207, 432)}
LOOP = 144                  # from 289 on the last picture goes round and round, for as long as the credits take: 433 would be 289 again
# the frame each thing happens on: the pictures are keyed to these, and so is the soundtrack
BEATS = {"flicker": 3, "dies": 7, "half": 12, "catch": 20, "finger": 36, "poke": 45, "gone": 52, "dust": 53, "leaves": 56, "black": 59,
         "grab": 70, "throw": 86, "city": 97, "all on": 116,
         "over": 143, "climbs": 152, "settles": 166,
         "turns": 213, "comes": 225, "stops": 240, "bump": 257, "happy": 261, "leg": 264, "still": 268, "loop": 289, "end": 432}


# MARK: What a robot keeps to itself

def inside(fn, *names):
    """The poses and functions a robot's clip is made of, by the names its own script gives them."""
    found, todo, seen = {}, [fn], set()
    while todo:
        f = todo.pop(0)
        if id(f) in seen or not hasattr(f, "__code__"):
            continue
        seen.add(id(f))
        code, given = f.__code__, f.__defaults__ or ()
        own = dict(zip(code.co_freevars, (c.cell_contents for c in f.__closure__ or ())))
        own |= dict(zip(code.co_varnames[code.co_argcount - len(given):code.co_argcount], given))
        for name, v in own.items():
            found.setdefault(name, v)
            todo.append(v)
    return [found[n] for n in names]


def broken(o, at, normal, low, high, seed=1):
    """Snaps off what of a mesh lies in a box (its own space, mm) past a plane, and leaves a ragged end."""
    at, normal, rng = Vector(at), Vector(normal).normalized(), random.Random(seed)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    mine = [f for f in bm.faces if all(a <= c <= b for a, c, b in zip(low, f.calc_center_median(), high))]
    parts = set(mine) | {e for f in mine for e in f.edges} | {v for f in mine for v in f.verts}
    cut = bmesh.ops.bisect_plane(bm, geom=list(parts), plane_co=at, plane_no=normal, clear_outer=True)["geom_cut"]
    rim = [v.co.copy() for v in cut if isinstance(v, bmesh.types.BMVert)]
    bm.to_mesh(o.data)
    bm.free()
    middle = sum(rim, Vector()) / len(rim)
    side = normal.orthogonal().normalized()
    rim.sort(key=lambda p: math.atan2((p - middle).dot(normal.cross(side)), (p - middle).dot(side)))
    n, verts = len(rim), list(rim)
    verts += [middle.lerp(p, 0.90) + normal * rng.uniform(0.0, 1.7) for p in rim] + [middle - normal * 0.5]
    faces = [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)] + [(n + i, n + (i + 1) % n, 2 * n) for i in range(n)]
    me = bpy.data.meshes.new("Stump")
    me.from_pydata(verts, [], faces)
    rc.dressed(me, [PAINTS.index("steel")] * len(faces), [rng.uniform(0.7, 1.2) for _ in faces], [1.0] * len(faces))
    me.materials.append(o.data.materials[0])
    stump = link("Stump", me)
    stump.parent = o
    return stump


def apart(o, name, want):
    """Some faces of a mesh as an object of their own that goes where it goes. want(a face's middle, its material)."""
    other = link(name, o.data.copy())
    other.parent = o
    for thing, mine in ((o, False), (other, True)):
        bm = bmesh.new()
        bm.from_mesh(thing.data)
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if bool(want(f.calc_center_median(), f.material_index)) != mine], context="FACES")
        bm.to_mesh(thing.data)
        bm.free()
    return other


# MARK: Your finger

SIZE = tp.SIZE / tp.SQUAD["Trooper"]["size"]            # how big the title picture's hand is against a robot 1 tall
LONG, WIDE = tp.FINGERS["index"][3], tp.FINGERS["index"][4]


class Finger:
    """The index finger of the title picture's hand. tip(f): where it ends, which way it points, which way its pad faces;
    bent(f): how far its two outer joints are bent (degrees)."""

    def __init__(self, tip, bent, cuts=3):
        self.tip, self.bent = tip, bent
        look = tp.steel()
        self.bones = [link(f"Finger{k}", rk.mesh_of(tp.bone(long, WIDE * (1 - 0.035 * k), k == 2), look, cuts, f"Finger{k}")) for k, long in enumerate(LONG)]
        moves(self.bones, self.matrices)

    def matrices(self, f):
        at, way, pad = self.tip(f)
        y = Vector(way).normalized()
        x = y.cross(Vector(pad)).normalized()
        m = Matrix.Translation(at) @ Matrix((x, y, x.cross(y))).transposed().to_4x4() @ Matrix.Scale(SIZE, 4) @ Matrix.Translation((0, -LONG[2], 0))
        out = [m]
        for long, bend in zip(LONG[1::-1], self.bent(f)[::-1]):
            m = m @ Matrix.Rotation(-math.radians(bend), 4, "X") @ Matrix.Translation((0, -long, 0))
            out.insert(0, m)
        return [m @ Matrix.Scale(K, 4) for m in out]


# MARK: Cards: smoke, dust, light in the air

def card(name, look):
    """An upright sheet, 2 by 2, that throws no shadow."""
    me = bpy.data.meshes.get(look.name + ".card") or bpy.data.meshes.new(look.name + ".card")
    if not me.polygons:
        me.from_pydata([(-1, 0, -1), (1, 0, -1), (1, 0, 1), (-1, 0, 1)], [], [(0, 1, 2, 3)])
        me.materials.append(look)
    o = link(name, me)
    o.visible_shadow = False
    return o


def upright(at, wide, tall=None):
    return Matrix.Translation(at) @ Matrix.Diagonal((wide / 2, 1, (tall or wide) / 2, 1))


class Puffs:
    """Smoke and dust: soft puffs that swell, drift and thin out, lit from above. add() them, then done()."""

    def __init__(self, shade, lit, grow=2.8, drag=0.10, lift=0.0):
        self.bits, self.grow, self.drag, self.lift = [], grow, drag, lift
        self.look = material("Puff", lambda s: self.build(s, shade, lit))

    @staticmethod
    def build(s, shade, lit):
        thick, age, _ = s.add("SeparateXYZ", {0: s.add("ObjectInfo", out="Color")}, out=0).node.outputs
        own = s.math("ADD", s.math("MULTIPLY", s.add("ObjectInfo", out="Random"), 50.0), s.math("MULTIPLY", age, 0.015))
        x, _, z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs

        def grain(dx, dz):
            return s.noise(s.add("CombineXYZ", {0: s.math("ADD", x, dx), 1: own, 2: s.math("ADD", z, dz)}), 1.25, 3)
        n = grain(0, 0)
        r = s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", z, z)))
        body = s.math("MULTIPLY", s.span(s.math("ADD", r, s.math("MULTIPLY", s.math("SUBTRACT", n, 0.5), 1.1)), 0.78, 0.22), thick)
        relief = s.math("ADD", s.math("MULTIPLY", s.math("SUBTRACT", n, grain(-0.08, 0.24)), 3.0), s.math("MULTIPLY", z, 0.7))
        return s.add("MixShader", {0: body, 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": s.mix(s.span(relief, -0.75, 0.75), shade, lit), "Strength": 1.0})})

    def add(self, when, where, speed, life, size, thick):
        """Born at a frame and a place, on its way (a frame), for so many frames, that big at first, that thick."""
        self.bits.append((when, Vector(where), Vector(speed), life, size, thick))

    def place(self, bit, f):
        when, at, v, life, size, _ = bit
        age = max(0.0, f - when)
        return upright(at + v * ((1 - math.exp(-self.drag * age)) / self.drag) + Vector((0, 0, self.lift * age)), 2 * size * (1 + (self.grow - 1) * (1 - math.exp(-3 * age / life))))

    def done(self):
        things = [card("Puff", self.look) for _ in self.bits]
        moves(things, lambda f: [self.place(bit, f) for bit in self.bits])

        @each
        def thin(f):
            for o, (when, _, _, life, _, thick) in zip(things, self.bits):
                age = f - when
                o.hide_render = not 0 < age < life
                o.color = (thick * min(1.0, age / 1.6) * max(0.0, 1 - age / life) ** 1.2, max(0.0, age), 0, 1)


def light_card(name, rgb, shape, power, where):
    """A card that only adds light. shape(s, how far from its middle, 0-1): how much of it is where; power(f); where(f): its matrix."""
    dial = []

    def build(s):
        x, _, z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
        r = s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", z, z)))
        dial.append(s.add("Value"))
        return s.add("AddShader", {0: s.add("BsdfTransparent"), 1: s.add("Emission", {"Color": (*rgb, 1), "Strength": s.math("MULTIPLY", shape(s, r), dial[0])})})
    o = card(name, material(name, build))
    moves([o], lambda f: [where(f)])
    each(lambda f: setattr(dial[0], "default_value", power(f)))
    return o


def patch(s, r):
    """Soft all over."""
    return s.math("POWER", s.math("MAXIMUM", s.math("SUBTRACT", 1.0, s.math("MULTIPLY", r, r)), 0.0), 2.0)


# MARK: 1. The last push

def last_push():
    """1-62. Their stage again. It has lost, and it won't lie down."""
    b, big = BEATS, 2.3
    mm = K * big
    rk.set_sky(stops=((0.0, (0.0012, 0.0008, 0.0014)), (0.50, (0.0070, 0.0020, 0.0032)), (0.80, (0.0050, 0.0014, 0.0030)), (1.4, (0.0010, 0.0008, 0.0018))),
               glows=((*rf.toward(0.03, 0.17), 0.30, 0.40, (0.150, 0.0110, 0.0110), 0.45), (0.5, 0.55, 0.9, 0.12, (0.036, 0.0035, 0.0050), 0.5)),
               density=0.004, start=9.0, fill=(0.20, 0.10, 0.16), light=0.03, seed=7.0)
    s = Shape(3)
    s.box(1500, 1000, 17, "dark", bevel=1.2)
    rk.put(rk.mesh_of(s, wardrobe(dim=0.35, wet=0.6), 1, "Quay"), (0, 6.0, -17 * K))
    dead = wardrobe(side=RED, dim=0.30, glow=0.02)
    for name, x, y, yaw, size in (("Scrapper", -2.7, 1.7, 50, 1.15), ("Trooper", 2.5, 2.4, -70, 1.0), ("Gunbot", -4.0, 4.2, 120, 1.0), ("Hazmat", 4.1, 4.8, 20, 1.0), ("Trooper", 0.9, 5.6, 160, 1.0)):
        rf.still(name, (x, y, 0), yaw=yaw, size=size, clip="die", t=1.0, look=dead)          # the rest of them

    look = wardrobe(side=RED, size=big, dim=0.40, glow=1.3, wear=1.8)
    rf.one_by_one(look[1])
    rf.one_by_one(look[2])
    boss = Puppet("Overlord", lambda p, f: Matrix(), cuts=3, look=look)
    own, stand = inside(boss.clips["idle"][1], "act", "stand")
    broken(boss.objects["Chest"], (-10.1, 3.0, 43.6), (-0.25, 0.1, 1.0), (-14, -2, 41.0), (-7.0, 8, 60), seed=4)
    broken(boss.objects["Head"], (-5.4, -6.4, 46.9), (-0.45, 0.1, 1.0), (-9, -9, 45.0), (-4.0, -4.0, 52), seed=5)
    lids = [apart(boss.objects["Head"], name, lambda c, m, side=side: m == 2 and c.z > 39.5 and c.x * side > 0) for name, side in (("EyeL", 1), ("EyeR", -1))]

    beaten = dict(stand, air=1, swing=(3, 5, 5, 0), hips=(0.4, 0.2, -3.6), hipsr=(4, -3, -4), chest=(9, -7, -2), head=(8, -10, 6), jaw=11, ribs=16, talons=(-6, -6, -6), claw=(-1.5, 2.0, -6.5))

    def channels(f):
        c = robots_heavy.play(
            f, (0, beaten), (b["dies"], {"chest": beaten["chest"], "head": beaten["head"], "hips": beaten["hips"], "claw": beaten["claw"], "jaw": 11, "hipsr": beaten["hipsr"]}),
            # out: everything drops
            (b["dies"] + 3, {"chest": (18, -8, -2), "head": (22, -12, 6), "hips": (0.4, 0.0, -5.2), "claw": (-2.5, 1.0, -7.8), "jaw": 17, "hipsr": (6, -3, -4)}, "in"),
            (b["half"], {"chest": (18, -8, -2), "head": (23, -12, 6), "hips": (0.4, 0.0, -5.3), "claw": (-2.5, 1.0, -7.8), "jaw": 17, "hipsr": (6, -3, -4), "swing": (3, 5, 5, 0), "talons": (-6, -6, -6), "ribs": 16}),
            # back at half: up with a jerk, too far, and over
            (b["half"] + 1.8, {"head": (-8, 5, 2), "chest": (0, 0, -3), "hips": (0.8, 0.8, -1.6), "jaw": 5}, "out"),
            (b["catch"] - 3.0, {"hips": (3.2, 0.4, -1.9), "hipsr": (0, 8, -4), "chest": (-5, 8, -6), "head": (-3, -10, 4), "claw": (6, -5, 10), "talons": (32, 32, 32), "swing": (-10, 8, 20, 0)}),
            # it catches itself
            (b["catch"] + 0.5, {"hips": (-1.4, 0.0, -3.4), "hipsr": (4, -4, -4), "chest": (9, -6, 0), "head": (9, 7, 6), "claw": (3, -2, 1), "swing": (12, 4, 0, 0)}, "in"),
            # and pulls itself up, as if nothing had been
            (b["catch"] + 6, {"hips": (0.4, 0.5, -0.3), "hipsr": (-1, 0, -4), "chest": (-7, 0, -3), "head": (1, 0, 5), "claw": (1.5, -1.0, 1.0), "talons": (8, 8, 8), "swing": (0, 6, 8, 0), "jaw": 0, "ribs": 3}, "back"),
            (b["poke"] - 5.0, {"head": (1, 0, 5)}), (b["poke"] - 2.6, {"head": (-3, -4, 18)}),        # what is that?
            (b["poke"], {"head": (-3, -4, 18), "talons": (8, 8, 8)}), (b["poke"] + 1.5, {"head": (-16, 4, 12), "talons": (30, 30, 30), "jaw": 0}, "out"))
        k = track(f, (b["half"], 1.0), (b["catch"] + 3, 0.0))
        return robots_heavy.add(c, head=(1.4 * k * wave(f, 0.37), 1.2 * k * wave(f, 0.29), 0), claw=(0.5 * k * wave(f, 0.41), 0, 0.5 * k * wave(f, 0.33)))
    heel, falls = Vector((-4.0, 6.0, 0)) * mm, Vector((-0.42, 0.91, 0.0))

    def act(p, f):
        own(p, channels(min(f, b["poke"] + 1.5)))
        p.solve()
        p.goals.clear()
        nudge(p, "Jaw", roll=7)
        # Like a wardrobe: stiff, about its heels, slow and then all at once.
        over = 90 * max(0.0, (f - b["poke"] - 0.2) / (b["dust"] + 0.4 - b["poke"] - 0.2)) ** 2.2
        return Matrix.Translation(heel) @ Matrix.Rotation(math.radians(min(over, 91)), 4, Vector((0, 0, 1)).cross(falls)) @ Matrix.Translation(-heel) @ stood(size=big)
    boss.act = act
    rf.cue(lambda f: f < b["dust"] + 0.6, *boss.objects.values(), *lids)

    def eyes(f, half):
        on, back = b["flicker"], b["half"]
        return track(f, (on - 1, 1.6), (on, 0.15, "linear"), (on + 1, 1.3, "linear"), (on + 2, 0.08, "linear"), (on + 2.9, 0.7, "linear"), (b["dies"], 0.0, "linear"),
                     (back - 0.6, 0.0), (back, 0.9 if half else 0.5, "linear"), (back + 1, 0.10, "linear"), (back + 2, half, "linear"), (b["poke"], half), (b["poke"] + 1, 2.2 * half, "linear"))

    @each
    def power(f):
        """Back at half: half its chest, and one eye."""
        rf.shine(boss.objects.values(), 0.35 * eyes(f, 0.40))
        rf.shine([boss.objects["Reactor"]], 1.2 * eyes(f - 1, 0.32) * (1 + 0.12 * wave(f, 0.31)))
        rf.shine([lids[0]], eyes(f, 0.0))
        rf.shine([lids[1]], 1.1 * eyes(f, 0.85))

    # The finger, from above, so that you see its face all the way.
    brow = boss.now(b["poke"], "Head", (1.0, -9.6, 46.4))
    way = Vector((-0.80, 0.42, -0.36)).normalized()

    def tip(f):
        off = track(f, (b["finger"] - 5, 3.2), (b["poke"] - 3.0, 0.20), (b["poke"] - 1.6, 0.30), (b["poke"], 0.0, "in"), (b["poke"] + 1.4, -0.12, "out"), (b["poke"] + 4, -0.05),
                    (b["leaves"] - 1, -0.05), (b["leaves"] + 5, 2.6, "in"))
        nod = track(f, (b["poke"] + 2, 0.0), (b["poke"] + 6, 0.07), (b["leaves"], 0.05))
        return brow - way * off + Vector((0, 0, nod)), way + Vector((0, 0, 0.5 * nod)), (-0.35, -0.35, -1.0)

    def bent(f):
        return track(f, (b["finger"], (34, 26)), (b["poke"] - 3.0, (17, 11)), (b["poke"] - 1.6, (22, 16)), (b["poke"], (12, 6), "in"), (b["poke"] + 1.4, (9, 4), "out"), (b["poke"] + 6, (13, 9)), (b["leaves"], (13, 9)), (b["black"], (28, 20)))
    finger = Finger(tip, bent)

    # Smoke, sparks, dust.
    stump, t0 = (-5.6, -6.4, 47.6), b["dust"]
    rng = random.Random(3)
    smoke = Puffs((0.030, 0.007, 0.009), (0.36, 0.070, 0.070), grow=4.0, lift=0.040)
    for when in np.arange(-38, b["poke"] + 1, 2.3):
        smoke.add(when, boss.now(when, "Head", stump), (rng.uniform(-0.004, 0.012), 0, 0.012), 36, rng.uniform(0.075, 0.10), 0.62)
        smoke.add(when + 1.1, boss.now(when, "Chest", (8.0, 8.0, 36.0)), (rng.uniform(-0.002, 0.014), 0, 0.008), 34, rng.uniform(0.09, 0.13), 0.42)
    for x, y in ((-2.7, 2.2), (2.7, 3.0)):
        for when in np.arange(-70, 60, 5.5):
            smoke.add(when, (x + rng.uniform(-0.1, 0.1), y, 0.25), (rng.uniform(-0.004, 0.008), 0, 0.0), 72, rng.uniform(0.16, 0.24), 0.34)
    smoke.done()
    dust = Puffs((0.050, 0.011, 0.014), (0.46, 0.105, 0.090), grow=2.3, drag=0.24)
    for k in range(20):
        x = -3.4 + 6.6 * (k + rng.uniform(0.1, 0.9)) / 20
        dust.add(t0 - 0.5 + 0.35 * abs(x + 0.4) + rng.uniform(0, 0.8), (x, rng.uniform(0.9, 3.4), 0.30), (0.05 * (x + 0.4), 0, rng.uniform(0.16, 0.34)), 30, rng.uniform(0.42, 0.68), 0.80)
    dust.done()
    rng, spray = random.Random(6), Sprays(fall=0.016, drag=0.05, width=0.007, shortest=0.02)

    def spit(when, at, n, fast, up=0.5):
        for _ in range(n):
            a = rng.uniform(0, 2 * math.pi)
            v = Vector((math.cos(a), math.sin(a) - 0.4, up + rng.random())).normalized() * fast * rng.uniform(0.3, 1.0)
            spray.add(when + rng.uniform(0, 1.2), at, v, rng.uniform(4, 12), rng.uniform(0.5, 1.0), rng.uniform(0.7, 1.6))
    for when, n in ((-3, 12), (0, 9), (b["flicker"], 18), (b["flicker"] + 2, 12), (b["half"], 20), (b["catch"], 7), (29, 3)):
        spit(when, boss.now(when, "Head", stump), n, 0.13)
    spit(b["half"], boss.now(b["half"], "Reactor"), 12, 0.10, 0.0)
    for _ in range(26):
        spray.add(t0 + rng.uniform(-0.3, 1.0), (rng.uniform(-1.9, 1.2), rng.uniform(1.2, 2.6), 0.2), (rng.uniform(-0.05, 0.05), 0.0, rng.uniform(0.12, 0.33)), rng.uniform(5, 14), rng.uniform(0.4, 0.9), rng.uniform(0.7, 1.5))
    streaks("Sparks", hot(), lambda f: spray.items(f))

    # Light: the red behind it all, violet from the side, a breath on its face; and the finger brings its own.
    lamp((0.8, 10.0, 5.2), (0, 0, 1.9), 4.5, 2600, (1.0, 0.07, 0.05), floor=False)
    lamp((-5.0, 2.4, 3.6), (0, 0, 1.7), 1.2, 520, (0.45, 0.10, 0.60), tall=2.6, floor=False)
    lamp((-1.6, -4.6, 3.4), (0, 0, 1.7), 1.8, 60, (1.0, 0.44, 0.36), floor=False)
    rk.only_on(lamp((3.0, 0.4, 5.6), brow + Vector((1.0, -0.6, 0.5)), 1.0, 260, (0.74, 0.88, 1.0)), *finger.bones)
    rk.only_on(lamp((-1.0, -3.0, 0.4), brow + Vector((1.0, -0.6, 0.5)), 1.0, 30, (0.60, 0.72, 1.0)), *finger.bones)

    def path(f):
        k = track(f, (-2, 0.0), (b["poke"] - 3, 1.0))
        shake = 0.022 * jolt(f, b["dust"], 1.1, 0.5) if f >= b["dust"] else 0.0
        return between((-0.35, -5.7, 1.00), (0.06, -3.75, 1.40), k) + Vector((0, 0, shake)), between((0.10, 0, 1.34), (0.28, 0, 2.06), k) + Vector((0, 0, shake)), 14 * shake
    Camera(path, 62, lambda f: (0, -0.42, 1.95), 1.0)
    return Finish(fade=lambda f: 1.0 if f < b["black"] else 0.0, vignette=0.40)


# MARK: The roof they've won

TOP = 1.5 * K               # how high its edge stands over the deck
# what stands up over the horizon: which of our towers, x, y, how tall, its yaw
CITY = ((3, -46, 66, 44, 10), (1, -33, 84, 46, 30), (5, -25, 62, 27, 0), (2, -17, 90, 44, 20), (4, -10, 110, 41, 30), (3, -2, 120, 36, 40), (5, 8, 116, 27, 0), (2, 17, 104, 33, 10),
        (4, 25, 100, 40, 0), (1, 33, 84, 42, 0), (3, 43, 80, 42, 10), (5, 54, 70, 30, 20))


def edge_of(part):
    """Two metres of the edge, y = 0 outward: bare steel to sit on, bolted down; or the dark face under it."""
    s = Shape(5)

    def run(paint, outline, bevel=0.0):
        with s.frame(*SIDE), s.at(z=-50):
            s.extrude(outline, 100, paint, bevel=bevel, foot=True)
    if part == "steel":
        run("steel", [(0, -3.4), (0, 1.0), (-0.5, 1.5), (-8.6, 1.5), (-9.2, 0.9), (-9.2, -1.0), (-3.0, -3.4)], 0.25)
        for x in (-37.5, -12.5, 12.5, 37.5):
            with s.at(x, -6.4, 1.5):
                s.prism(6, 1.15, 0.55, "steel", bevel=0.12)
    else:
        run("dark", [(-1.6, -90), (-1.6, -3.0), (-6, -3.0), (-6, -90)])
        run("dark", [(-0.5, -13.0), (-0.5, -10.6), (-2.0, -9.4), (-2.0, -14.2)], 0.3)
        for x in (-49, 0):
            with s.at(x, -1.2, -90):
                s.box(2.0, 1.8, 87, "dark", bevel=0.3)
    return s


def roof(near, far, edge, puddles=(), rough=1.15, seed=11):
    """Bolted steel plates from y = near to y = far, wet in places, with the bare steel along whichever of the two edge is."""
    import own_arena
    s, side = own_arena.Deck(seed), 78.0
    a, b = near / K, far / K
    with s.at(0, (a + b) / 2, -3):
        s.box(1400, b - a, 1, "pit", bevel=0)
    start, way = (b, -1) if edge == far else (a, 1)
    for j in range(math.ceil((b - a) / side)):
        for i in range(-8, 9):
            x, y = side * (i + 0.5 * (j % 2)), start + way * side * (j + 0.5)
            plate = [(x - side / 2, y - side / 2), (x + side / 2, y - side / 2), (x + side / 2, y + side / 2), (x - side / 2, y + side / 2)]
            s.slab(plate, "satin" if (i + 2 * j) % 5 else "deck", gap=1.1, edge=0.6, angle=90 * ((i + j) % 2))
            s.screws(plate, inset=5.5, r=1.3)
    rk.put(rk.mesh_of(s, [rk.rained_on(puddles, rough, flakes=0.0)] * 8, 1, "Deck"))
    lip, face = rk.mesh_of(edge_of("steel"), wardrobe(wet=0.2), 1, "Lip"), rk.mesh_of(edge_of("face"), wardrobe(dim=0.5), 1, "Face")
    for k in range(-7, 8):
        for part in (lip, face):
            rk.put(part, (100 * k * K, edge, 0), 0 if edge == far else 180)


def city(look, up=CITY, seed=12):
    """All of it, as you see it from up here: what stands over the horizon, and the roofs below. [(how far across it is, its objects)]"""
    rng = random.Random(seed)
    down = [(rng.randint(1, 5), x + rng.uniform(-2, 2), y + rng.uniform(-3, 3), 30, rng.uniform(0, 90), -30 - top + rng.uniform(-2, 2))
            for y, top, xs in ((19, 7.5, (-15, -5, 6, 16)), (29, 9, (-23, -11, 0, 12, 24)), (44, 11, (-35, -21, -7, 7, 21, 35))) for x in xs]
    out = []
    for which, x, y, tall, yaw, z in [(which, x, y, tall, yaw, -17 - 0.05 * y) for which, x, y, tall, yaw in up] + down:
        low, high = rc.load(f"Skyline{which}", 1)[3]
        tower = Actor(f"Skyline{which}", (x, y, z), yaw=yaw, size=tall / ((high[2] - low[2]) * K), pivot=(0, 0, low[2]), cuts=1, look=look)
        for o in tower.objects.values():
            o.visible_shadow = False
        out.append((x / y, list(tower.objects.values())))
    return out


def switched(look):
    """A wardrobe whose lights are each object's own business. Its colour says how bright they are, and how far up they are on (0-1)."""
    for m in look:
        s = rc.Nodes(m.node_tree)
        knobs = [n.inputs["Emission Strength" if n.type == "BSDF_PRINCIPLED" else "Strength"] for n in m.node_tree.nodes if n.type in ("BSDF_PRINCIPLED", "EMISSION")]
        k, up, _ = s.add("SeparateXYZ", {0: s.add("ObjectInfo", out="Color")}, out=0).node.outputs
        z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Generated")}, out=2)
        k = s.math("MULTIPLY", k, s.span(z, s.math("ADD", up, 0.03), s.math("SUBTRACT", up, 0.03)))
        for knob in knobs:
            if knob.default_value not in (0.0, 1.0):        # (the haze in front of it burns at 1, and stays)
                s.tree.links.new(s.math("MULTIPLY", k, knob.default_value), knob)
    return look


def sunlight(way, power, colour, soft=2.5):
    """The sun, low. way: where it stands."""
    data = bpy.data.lights.new("Sun", "SUN")
    data.energy, data.color, data.angle = power, colour, math.radians(soft)
    o = link("Sun", data)
    o.rotation_euler = (-Vector(way)).to_track_quat("-Z", "Y").to_euler()
    return o


def disc(at, r, foot, top, strength):
    """The sun or the moon: big, its foot in the haze."""
    def look(s):
        z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=2)
        face = s.add("Emission", {"Color": s.mix(s.span(z, -0.9, 0.8), foot, top), "Strength": strength})
        return s.add("MixShader", {0: s.span(z, 0.15, -1.0, 0.0, 0.80), 1: face, 2: s.add("Emission", {"Color": rc.AIR.colour(s), "Strength": 1.0})})
    return ball(at, r, material("Disc", look), n=96)


def motes(n, low, high, seed, strength=5.0, size=0.006):
    """Dust in the light. Every speck drifts round and is back where it was after LOOP frames."""
    rng = random.Random(seed)
    bits = [([rng.uniform(a, b) for a, b in zip(low, high)], [(rng.uniform(0.03, 0.14), rng.choice((1, 1, 2)), rng.random()) for _ in range(3)], rng.choice((1, 2)), rng.random(), rng.uniform(0.5, 1.4)) for _ in range(n)]

    def what(f):
        out = []
        for base, ways, twinkles, off, big in bits:
            at = Vector(c + much * wave(f / LOOP, turns, phase) for c, (much, turns, phase) in zip(base, ways))
            up = Vector((0, 0, size * big))
            out.append(([at - up, at, at + up], size * big, 0.25 + 0.75 * (0.5 + 0.5 * wave(f / LOOP, twinkles, off)) ** 2))
        return out
    return streaks("Motes", hot(((0.9, 0.30, 0.12), (1.0, 0.50, 0.24), (1.0, 0.74, 0.48)), strength, "Mote"), what)


# MARK: Who sits on it

def posed(b, p, fn):
    """A pose of our own with the squad's kit: fn(p) on top of how it stands."""
    b.based(lambda p, _: fn(p))(p, 0.0)
    p.solve()
    p.goals.clear()


def legs_over(b, p, f, swing=12.0, slow=48.0, phase=0.0):
    """For the squad's kit: sitting, legs over the edge, feet swinging."""
    b.loose(p, arms=False)
    p.move("Hips", z=b.crouch)
    for side, m, off in (("L", 1, 0.0), ("R", -1, 0.43)):
        t = f / slow + phase + off
        p.turn(f"Thigh{side}", pitch=-84 + 0.15 * swing * wave(t), roll=-5 * m)
        p.turn(f"Shin{side}", pitch=80 + swing * wave(t, 1, -0.05))
        p.turn(f"Foot{side}", pitch=12 + 0.6 * swing * wave(t, 1, -0.17))


def hands_down(b, p, *sides):
    """Fists on the edge beside it."""
    for side in sides:
        m = 1 if side == "L" else -1
        b.free(p, side, (12.4 * m, 3.4, 18.9), on=None, thumb=(-0.4 * m, -1.0, 0.2), bend=(1, 0.6, 0.2))


def rifle_down(b, p, *at):
    """The rifle lies on the roof: (x, y, z, pitch, roll, yaw) of its grip."""
    rf.put_bone(p, "Gun", b.placing(at) @ b.modelled)


SEAT = {"Trooper": (0, -2.4, 14.6), "Hazmat": (0, -1.6, 10.4), "Scrapper": (0, -1.2, 12.7)}        # the point of each that sits on the edge


def scrapper(place, look, turn, phase=0.0, swing=lambda f: 1.0):
    """The hyena on the edge, legs stuck out. turn(f): where its head goes (pitch, roll, yaw); swing(f): how lively its feet are."""
    me = Puppet("Scrapper", lambda p, f: Matrix(), cuts=3, look=look)
    b = inside(me.clips["idle"][1], "b")[0]

    def act(p, f):
        b.base(p)
        b.loose(p, arms=False)
        p.move("Hips", z=b.crouch)
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.5)):
            t = f / 36 + phase + off
            p.turn(f"Thigh{side}", pitch=-76, roll=-7 * m)
            p.turn(f"Shin{side}", pitch=40 + 15 * swing(f) * wave(t))
            p.turn(f"Foot{side}", pitch=18 + 9 * swing(f) * wave(t, 1, -0.12))
        b.hand(p, "L", (10.5, -9.0, 15.0))
        b.hand(p, "R", (-15.5, -4.5, 15.0))
        pitch, roll, yaw = turn(f)
        p.turn("Chest", pitch=pitch + 1.2 * wave(f / 48, 1, 0.3), roll=roll, yaw=yaw)
        p.turn("Jaw", pitch=5 + 3 * wave(f / 48, 1, 0.2))
        p.solve()
        p.goals.clear()
        return place(f)
    me.act = act
    return me


def hazmat(place, look, turn, phase=0.0):
    """The diver beside it, its burner across its knees."""
    me = Puppet("Hazmat", lambda p, f: Matrix(), cuts=3, look=look)
    b = inside(me.clips["idle"][1], "b")[0]

    def act(p, f):
        def sits(p):
            legs_over(b, p, f, 10, 40, phase)
            pitch, roll, yaw = turn(f)
            p.turn("Chest", pitch=-3 + 1.3 * wave(f / 48, 1, 0.6), roll=1.5 * wave(f / 72, 1, 0.2))
            b.head(p, pitch=pitch, roll=roll, yaw=yaw)
            b.carry(p, (-4.4, -11.6, 18.6, 2, 0, 62))
            p.grow("Flame", 0.3, 0.3, 0.12)
        posed(b, p, sits)
        return place(f)
    me.act = act
    return me


# MARK: The one on its head

def facing(at, up, ahead):
    """A place on the set for something that looks along `ahead`, its back to `up`."""
    z = Vector(up).normalized()
    y = -Vector(ahead)
    y = (y - z * y.dot(z)).normalized()
    return Matrix.Translation(at) @ Matrix((y.cross(z), y, z)).transposed().to_4x4()


def rigid(m):
    """A matrix without its size."""
    at, turn, _ = m.decompose()
    return Matrix.Translation(at) @ turn.to_matrix().to_4x4()


def by_way_of(stops):
    """A way round things: [(when, where(f))], in one smooth line from matrix to matrix."""
    def at(f):
        i = max(0, min(len(stops) - 2, sum(f >= when for when, _ in stops) - 1))
        k = min(1.0, max(0.0, (f - stops[i][0]) / (stops[i + 1][0] - stops[i][0])))
        a, b, c, d = (stops[min(max(j, 0), len(stops) - 1)][1](f) for j in (i - 1, i, i + 1, i + 2))
        p, q, r, t = (m.translation for m in (a, b, c, d))
        spot = 0.5 * (2 * q + (r - p) * k + (2 * p - 5 * q + 4 * r - t) * k * k + (3 * q - p - 3 * r + t) * k ** 3)
        return Matrix.Translation(spot) @ rf.slerped(b.to_quaternion(), c.to_quaternion(), k).to_matrix().to_4x4()
    return at


def crawler(where, steps, down, look, head=lambda f: (0, 0, 0), paw=lambda f: 0.0, shut=lambda f: 1.0, shift=lambda f, k: 0.0):
    """Ours now. where(f): its place; steps(f): how many strides it has made; down(f): 0 on its feet, 1 flat out on the helmet
    with its legs round it; paw(f): how high one leg is lifted; shut(f): how open its eyes are; shift(f, k): how far leg k (0-5)
    is off its hold for a moment."""
    me = Puppet("Crawler", lambda p, f: Matrix(), cuts=3, look=look)
    leg, bite, pairs = inside(me.clips["idle"][1], "leg", "bite", "pairs")

    def act(p, f):
        me.play(p, "walk", steps(f))
        k = down(f)
        if k > 0:
            q = Pose(p.bones)
            q.wants = {}
            for n, (side, m, i) in enumerate(pairs):
                hold, up = Vector((9.5 - 0.6 * abs(i - 2), (-5.6, 0.8, 7.2)[i - 1], -8.4 + 0.4 * (i == 2))), shift(f, n)
                hold += Vector((1.2 * up, 0, 1.6 * up))
                if n == 1:              # the front one on its right
                    hold = hold.lerp(Vector((12.5, -9.5, 12.0)), paw(f))
                leg(q, side, i, at=hold, bend=(1.0, 0.1 * (i - 2), 0.22 + 0.7 * (paw(f) if n == 1 else 0)))
            breath = wave(f / 72, 1, 0.3)
            q.move("Body", z=-2.2 + 0.16 * breath)
            q.turn("Body", pitch=2 + 0.6 * breath)
            pitch, roll, yaw = head(f)
            q.turn("Head", pitch=8 + pitch, roll=roll, yaw=yaw)
            q.turn("Tail", pitch=-13 + 1.0 * breath, yaw=6)
            q.turn("Shell", pitch=3 + 1.2 * breath)
            bite(q, 3 + 1.5 * breath)
            q.grow("Eyes", 1.0, 1.0, shut(f))
            q.solve()
            q.goals.clear()
            rf.mixed(p, q, k)
        return where(f) @ Matrix.Scale(K, 4)
    me.act = act
    return me


def on_its_head(hero):
    """Where the top of the Trooper's helmet is, and how it leans."""
    def at(f):
        p = Pose(hero.pose.bones)
        place = hero.act(p, f)
        return rigid(place @ p.world("Head") @ Matrix.Translation((0, 0.6, 50.8)))
    return at


# MARK: 2. Lights on

PIVOT, ARM = Vector((-22, -36, 10)), 40.0       # the switch, in the Foreman's own space (mm): where its lever turns, and how long that is


def switch():
    """A knife switch for a whole city: its frame, and its lever (which turns about the origin)."""
    s = Shape(9)
    with s.at(0, -1.5):
        s.box(23, 44, 2.6, "dark", bevel=0.5)
    for y in (-20.6, 17.6):
        with s.at(0, y, 2.4):
            s.box(19, 3.4, 0.7, "hazard", bevel=0.15)
    for m in (-1, 1):
        with s.at(6.6 * m - 1.7), s.frame(*SIDE):
            s.extrude([(-15, 2.2), (15, 2.2), (11, 12), (5.5, 17.0), (-5.5, 17.0), (-11, 12)], 3.4, "hull", bevel=0.6, foot=True)
        with s.at(6.6 * m - 1.0, 0, PIVOT.z), s.frame(*SIDE):
            s.ring(14, 24.0, 28.0, 2.0, "steel", start=24, sweep=96, bevel=0.25, foot=True)
        with s.at(9.0 * m, 0, PIVOT.z), s.frame(*SIDE):
            s.prism(6, 3.6, 1.6, "accent", bevel=0.3, foot=True)
    with s.at(-9.4, 0, PIVOT.z), s.frame(*SIDE):
        s.prism(16, 2.6, 18.8, "steel", bevel=0.4, foot=True)
    for lean in (-58, 22):                      # what it closes on, and where it rests
        for m in (-1, 1):
            with s.at(z=PIVOT.z), s.at(pitch=lean), s.at(3.3 * m, 0, 17.0):
                s.box(1.8, 8.0, 10.0, "copper", bevel=0.35, foot=True)
                with s.at(1.6 * m, 0, 3.0):
                    s.box(2.6, 5.0, 4.6, "dark", bevel=0.3, foot=True)
    arm = Shape(10)
    robots_heavy.horn(arm, [(0, 0, -5.5, 6.2, 7.0), (0, 0, 6, 5.6, 6.2), (0, 0, 22, 4.0, 4.6), (0, 0, 34, 3.4, 3.8)], "steel", bevel=0.5, pieces=1)
    with arm.at(z=13):
        arm.box(2.2, 10.0, 14.0, "copper", bevel=0.3, foot=True)
    with arm.at(z=31.0):
        arm.lathe([(2.4, 0), (3.6, 0.7), (3.6, 2.6), (2.4, 3.3)], 14, "accent")
    with arm.at(z=ARM):
        arm.pod(6.4, 6.4, 6.4, "hazard", n=18, rings=9)
    return s, arm


def lights_on():
    """63-132. It works for us now. It throws the switch. Nothing. And then everything."""
    b, big, far = BEATS, 2.0, 4.5
    g, t, on = b["grab"], b["throw"], b["city"]
    moon = Vector((0.30, 1.0, 0.36))
    rk.set_sky(stops=((0.0, (0.0030, 0.0035, 0.012)), (0.46, (0.012, 0.012, 0.034)), (0.56, (0.020, 0.017, 0.048)), (0.85, (0.010, 0.011, 0.036)), (1.4, (0.003, 0.004, 0.018))),
               glows=((*rf.toward(moon.x, moon.z), 0.30, 0.30, (0.030, 0.038, 0.075)),), density=0.012, start=7.0, fill=(0.22, 0.28, 0.62), light=0.07, seed=17.0, cloudy=(0.80, 1.22))
    roof(-6.5, far, far, puddles=((0.9, -1.9, 1.7, 0.55, 1.0), (2.6, 0.3, 1.5, 0.5, 1.0), (-1.9, -2.3, 1.2, 0.4, 0.9), (0.7, 2.5, 1.6, 0.5, 1.0)))
    disc(moon * 300, 300 * 0.050, (0.22, 0.28, 0.55), (0.80, 0.88, 1.0), 1.7)

    # The city, block after block, from the middle outwards and faster and faster.
    towers = sorted(city(switched(wardrobe(dim=0.34, neon=1.45))), key=lambda tower: abs(tower[0] - 0.08))
    turns = [on + (b["all on"] - on) * (i / (len(towers) - 1)) ** 0.62 for i in range(len(towers))]

    @each
    def power(f):
        for (_, things), when in zip(towers, turns):
            k = track(f, (when - 0.6, 0.0), (when, 1.7, "linear"), (when + 1.2, 0.3, "linear"), (when + 2.2, 1.2, "linear"), (when + 7, 1.0))
            for o in things:
                o.color = (k, track(f, (when, 0.12), (when + 5, 1.1, "out")), 0, 1)

    def lit(f, low=-9.0, high=9.0):
        """How much of the city is on, or of a part of it."""
        mine = [when for (across, _), when in zip(towers, turns) if low < across < high]
        return sum(track(f, (when - 0.6, 0.0), (when + 3, 1.0)) for when in mine) / len(mine)
    for rgb, x, wide, low, high in (((0.055, 0.110, 0.200), 14, 150, -0.15, 0.35), ((0.170, 0.030, 0.130), -46, 130, -9, -0.10), ((0.150, 0.055, 0.075), 70, 130, 0.25, 9)):
        light_card("Glow", rgb, patch, lambda f, low=low, high=high: lit(f, low, high), lambda f, x=x, wide=wide: upright((x, 150, 0), wide, 66))
    light_card("Dawn", (1.0, 0.36, 0.13), patch, lambda f: 0.55 * track(f, (on + 4, 0.0), (b["all on"] + 14, 1.0)), lambda f: upright((40, 290, 1), 520, 17))
    for y, tall, thick, seed, low in ((14.0, 9.0, 0.20, 3.0, -13.0), (24.0, 14.0, 0.30, 6.0, -20.0), (36.0, 20.0, 0.36, 9.0, -28.0), (58.0, 30.0, 0.40, 13.0, -36.0)):
        rk.mist(y, tall, thick, seed, low)

    # The switch, and its cables, which go where the city is.
    here = stood((-1.35, 0.6, 0), yaw=76, size=big)
    frame, arm = switch()
    dress = wardrobe(size=big, dim=0.9, glow=0.8, wet=0.1)
    frame = link("Switch", rk.mesh_of(frame, dress, 3, "Switch"), here @ Matrix.Translation((PIVOT.x, PIVOT.y, 0)))
    arm = link("Lever", rk.mesh_of(arm, dress, 3, "Lever"))

    def lean(f):
        """The lever, degrees from upright: it leans away from it, gives a little, sticks, and goes."""
        k = track(f, (g + 2.5, 22.0), (g + 4, 18.5, "out"), (g + 6, 20.0), (t - 9, 20.0), (t - 3.5, 12.0), (t, -58.0, "in"), (t + 1.5, -53.5, "out"), (t + 3.5, -58.0))
        return k + 0.5 * wave(f, 0.43) * hump(f, t - 9, t - 2)

    def knob(f):
        return PIVOT + turned(lean(f), 0, 0).to_3x3() @ Vector((0, 0, ARM))
    moves([arm], lambda f: [here @ Matrix.Translation(PIVOT) @ turned(lean(f), 0, 0)])
    s = Shape(12)
    for i, r in enumerate((2.5, 3.3, 2.1)):
        s.tube([(-4 + 7 * i, -14, 2), (14 + 9 * i, 28, r), (56 + 6 * i, 92, r), (38 + 9 * i, 165, r), (58 + 8 * i, far / K - 9, r + 1), (58 + 8 * i, far / K + 1.5, r + 1.0), (58 + 8 * i, far / K + 4, -30)], r, "rubber", sides=12, smooth=8)
    rk.put(rk.mesh_of(s, wardrobe(dim=0.7, wet=0.3), 1, "Cables"))

    boss = Puppet("Foreman", lambda p, f: Matrix(), cuts=3, look=wardrobe(size=big, dim=0.95, glow=1.15))
    own, stand, engine = inside(boss.clips["idle"][1], "act", "stand", "engine")

    def channels(f):
        c = robots_heavy.play(
            f, (62, dict(stand, body=(7, 0, -4), head=(-20, 0, -14), sink=-2.2, hand=(20.0, -7.0, 25.0), tines=(50, 50, 50), tash=(4, 4))),
            (g - 0.8, {"tines": (50, 50, 50)}), (g + 0.2, {"tines": (3, 3, 3)}, "in"),
            (g, {"body": (8, 0, -6), "sink": -2.4, "head": (-20, 0, -16)}),
            # a pull, and it won't
            (g + 2.5, {"body": (10, 0, -6), "sink": 1.0, "rock": (0, 0, 0), "roll": 0, "tash": (4, 4)}),
            (g + 4, {"body": (-7, 0, -3), "sink": 0.4, "rock": (-2.5, 0, 0), "roll": -0.6, "head": (-6, 0, -16), "tash": (12, 12)}, "out"),
            (g + 6.5, {"body": (0, 0, -4), "sink": 0.0, "rock": (0, 0, 0), "head": (-14, 5, -20), "tash": (-3, -3)}),
            # so it digs in, and puts its back into it
            (t - 8.5, {"body": (10, 0, -8), "sink": 2.6, "head": (0, 0, -12), "roll": 1.2, "hand": (19.5, -10.0, 23.0), "rock": (0, 0, 0)}),
            (t - 3.5, {"body": (-15, -3, -2), "sink": 1.4, "rock": (-7, 0, 0), "roll": -2.0, "head": (10, 0, -4), "tash": (18, 18), "hand": (18.0, -12.0, 27.0)}),
            (t, {"body": (9, -8, 10), "sink": 2.6, "rock": (0, 0, 0), "roll": -3.4, "head": (12, -4, 0), "tash": (-8, -8), "cap": (0, 0, 0), "hat": (0, 0, 0)}, "in"),
            (t + 1.2, {"cap": (0, 0, 2.6), "hat": (-9, 0, 0)}, "out"), (t + 3.2, {"cap": (0, 0, 0), "hat": (3, 0, 0)}, "in"),
            (t + 2.5, {"body": (-3, -2, 4), "sink": -0.6, "tash": (18, 18), "head": (-4, 0, 12)}, "out"),
            (t + 5.5, {"body": (0, -3, 6), "sink": 0.6, "hat": (0, 0, 0), "hand": tuple(robots_foreman.WRIST2)}),
            # nothing. It looks up at it
            (t + 6.5, {"head": (-22, 5, 38), "tash": (-10, -10)}, "back"),
            (on - 0.5, {"head": (-21, 7, 39), "body": (1, -3, 8), "sink": 1.0, "tash": (-11, -11), "cap": (0, 0, 0)}),
            # there
            (on + 1.8, {"head": (-28, 0, 34), "tash": (22, 22), "body": (-6, -2, 6), "sink": -1.2, "cap": (0, 0, 1.6)}, "out"),
            (on + 4.5, {"cap": (0, 0, 0)}, "in"),
            (b["all on"] + 3, {"head": (-17, -4, 30), "body": (-9, 3, 4), "sink": -2.0, "tash": (10, 10), "hand": (22.5, -4.0, 22.0)}))
        strain = hump(f, t - 9, t) + hump(f, g + 2.5, g + 6)
        return engine(c, 0.26 * f + 0.10 * max(0.0, min(f, t) - t + 9), 1.0 + 2.2 * strain)

    def act(p, f):
        c, down = channels(f), math.radians(15 + 60 * (lean(f) + 58) / 80)       # which way the claw points: forward to begin with, then down
        off = track(f, (61, 30.0), (g - 1.0, 0.0, "out"))
        c |= robots_foreman.grip(knob(f) + Vector((0, math.sin(down), math.cos(down))) * off, -math.degrees(down), 0, 0)
        slip = 9.0 * track(f, (t - 8, 0.0), (t - 3.5, 1.0))
        own(p, c, belt=0.4 * robots_foreman.PITCH + c["roll"] - slip)
        p.solve()
        p.goals.clear()
        return here
    boss.act = act
    for f in range(62, 133, 2):
        p = Pose(boss.pose.bones)
        act(p, f)
        print(f"MISS {f}: {p.miss:.1f}")

    # What it costs: sparks, and a cough from its exhaust.
    touch = here @ (PIVOT + turned(-58, 0, 0).to_3x3() @ Vector((0, 0, 23)))
    rng, spray = random.Random(8), Sprays(fall=0.013, drag=0.05, width=0.007, shortest=0.02, floor=0.01)
    for when, n, fast in ((g + 4, 6, 0.06), (t - 0.2, 70, 0.24), (t + 1.8, 14, 0.12)):
        for _ in range(n):
            a = rng.uniform(0, 2 * math.pi)
            spray.add(when + rng.uniform(0, 1.0), touch, Vector((math.cos(a), math.sin(a), rng.uniform(-0.2, 1.3))).normalized() * fast * rng.uniform(0.25, 1.0), rng.uniform(4, 13), rng.uniform(0.5, 1.0), rng.uniform(0.7, 1.6))
    streaks("Sparks", hot(), lambda f: spray.items(f))
    rf.dimmer(glint(touch + Vector((0, -0.15, 0.1)), 0, (1.0, 0.60, 0.28), 0.06),
              lambda f: 130 * track(f, (t - 0.4, 0.0), (t, 1.0, "linear"), (t + 1, 0.25, "linear"), (t + 1.8, 0.8, "linear"), (t + 7, 0.0, "out")))
    soot = Puffs((0.006, 0.007, 0.016), (0.060, 0.066, 0.120), grow=3.4, lift=0.024)
    for when, thick in [(g + 3.6, 0.6)] + [(t - 7 + 1.4 * i, 0.55) for i in range(5)] + [(on + 13, 0.7), (on + 14.5, 0.6)]:
        soot.add(when, boss.now(when, "Flap"), (rng.uniform(-0.012, 0.0), 0.004, 0.045), 26, rng.uniform(0.09, 0.13), thick)
    soot.done()

    # The light: the moon's, and then the city's, which comes over the edge and runs toward us. (The curtain that goes up before it
    # is there for the lamps alone.)
    sunlight((0.42, 1.0, 0.95), 0.75, (0.48, 0.64, 1.0))
    lamp((-2.4, -4.8, 3.0), (-0.9, 0, 0.9), 2.0, 46, (0.36, 0.42, 1.0), floor=False)
    for at, aim, size, watts, rgb, low, high in (((2.5, 17.0, 6.5), (-0.5, 0, 0.6), 6.0, 4200, (0.10, 0.64, 1.0), -0.15, 0.35), ((-8.0, 14.0, 5.0), (-0.8, 0, 0.8), 5.0, 3000, (1.0, 0.11, 0.62), -9, -0.10),
                                                 ((9.0, 13.0, 4.0), (0, 0, 0.6), 4.0, 2000, (1.0, 0.60, 0.24), 0.25, 9)):
        rf.dimmer(lamp(at, aim, size, 0, rgb), lambda f, watts=watts, low=low, high=high: watts * lit(f, low, high))
    curtain = card("Curtain", material("Curtain", lambda s: s.add("BsdfDiffuse", {"Color": (0, 0, 0, 1)})))
    curtain.visible_shadow = True
    curtain.visible_camera = curtain.visible_diffuse = curtain.visible_glossy = curtain.visible_transmission = False
    moves([curtain], lambda f: [upright((0, 8.0, 2.4 + 5.6 * track(f, (on, 0.0), (b["all on"] - 1, 1.0, "in"))), 80, 5.0)])
    rf.cue(lambda f: on - 2 < f < b["all on"], curtain)

    def path(f):
        k = track(f, (g - 2, 0.0), (b["all on"] + 9, 1.0))
        return between((-0.30, -3.3, 0.95), (0.55, -5.9, 0.80), k), between((-0.45, 0.2, 1.10), (0.50, 0.0, 1.52), k), 0.0
    Camera(path, 38, lambda f: boss.now(f, "Head"), 3.5)
    return Finish(reds=0, vignette=0.36)


# MARK: 3. The view

def the_view():
    """133-206. Dawn. They sit on the edge of the roof and look at what they've kept. Something small wants to look too."""
    b, far, x = BEATS, 3.6, 0.92
    sun = Vector((0.27, 1.0, 0.070))
    rk.set_sky(stops=((-0.40, (0.020, 0.014, 0.050)), (0.30, (0.085, 0.040, 0.120)), (0.47, (0.42, 0.15, 0.15)), (0.535, (0.90, 0.38, 0.15)), (0.61, (0.74, 0.25, 0.13)),
                      (0.80, (0.36, 0.11, 0.17)), (1.10, (0.12, 0.052, 0.18)), (1.50, (0.030, 0.026, 0.11))),
               glows=((*rf.toward(sun.x, sun.z), 0.42, 0.24, (0.90, 0.30, 0.10)),), density=0.015, start=6.0, fill=(0.34, 0.25, 0.55), light=0.32, seed=31.0, cloudy=(0.84, 1.18))
    roof(-5.0, far, far, puddles=((-1.9, 1.5, 1.3, 0.5, 1.0), (1.5, 0.7, 1.2, 0.4, 0.9), (3.4, 2.4, 1.3, 0.5, 1.0)))
    open_ = [t for t in CITY if not 0.02 < t[1] / t[2] < 0.36] + [(5, 5, 118, 27, 0), (2, 15, 112, 20, 10), (4, 24, 104, 22, 0), (5, 31, 110, 24, 20)]
    city(wardrobe(dim=0.24, neon=0.60), open_)
    moves([disc(sun * 300, 33, (1.0, 0.26, 0.09), (1.0, 0.66, 0.30), 4.2)], lambda f: [Matrix.Translation(sun * 300 + Vector((0, 0, 3.5 * track(f, (133, 0.0), (206, 1.0, "linear"))))) @ Matrix.Scale(33, 4)])
    for y, tall, thick, seed, low in ((12.0, 9.0, 0.20, 3.0, -13.0), (23.0, 14.0, 0.30, 6.0, -20.0), (36.0, 20.0, 0.40, 9.0, -28.0), (58.0, 30.0, 0.45, 13.0, -36.0), (108.0, 34.0, 0.45, 17.0, -36.0)):
        rk.mist(y, tall, thick, seed, low)
    ours = wardrobe(glow=1.0, dim=0.92)

    # The Trooper, at the near end.
    hero = Puppet("Trooper", lambda p, f: Matrix(), cuts=3, look=ours)
    kit = inside(hero.clips["idle"][1], "b")[0]

    def under(f):
        """What a crawler weighs."""
        return track(f, (b["settles"] - 1.0, 0.0), (b["settles"] + 3, 1.0, "out"), (b["settles"] + 5, 0.92), (b["settles"] + 12, 0.12), (b["settles"] + 18, 0.18))

    def trooper(p, f):
        breath, climbing = wave(f / 72), track(f, (b["climbs"], 0.0), (b["climbs"] + 3, 1.0), (b["settles"] - 2, 1.0), (b["settles"] + 6, 0.0))

        def sits(p):
            legs_over(kit, p, f, 13, 44, 0.1)
            p.turn("Chest", pitch=-5 + 1.2 * breath + 4 * climbing, roll=1.2 * wave(f / 88) + 1.0 * climbing * wave(f, 0.17))
            p.move("Chest", z=0.2 * breath)
            p.move("Head", z=-1.3 * under(f))
            kit.head(p, pitch=-2 + 13 * under(f) - 1.0 * breath, roll=3 * wave(f / 100, 1, 0.3), yaw=track(f, (b["climbs"] + 1, 5), (b["climbs"] + 5, -9), (b["settles"] - 1, -7), (b["settles"] + 14, 6)))
            hands_down(kit, p, "L", "R")
        posed(kit, p, sits)
        rifle_down(kit, p, 14.5, 15.0, 16.4, 0, 88, 28)
        return stood((x, far, TOP), yaw=180, pivot=SEAT["Trooper"])
    hero.act = trooper

    def seat(name, x, size=1.0, turn=0.0):
        return lambda f: stood((x, far, TOP), yaw=180 + turn, size=size, pivot=SEAT[name])
    glance = lambda f: track(f, (b["settles"] + 1, 0.0), (b["settles"] + 5, 1.0, "back"), (b["settles"] + 17, 1.0), (b["settles"] + 22, 0.0))
    scrapper(seat("Scrapper", 0.02, 1.12), ours, lambda f: (-6 + 3 * glance(f), 3 - 7 * glance(f) + 1.5 * wave(f / 90), 4 - 34 * glance(f)), 0.3)
    hazmat(seat("Hazmat", -0.84, 1.05), ours, lambda f: (-3 + wave(f / 70), 2 * wave(f / 96, 1, 0.4), 5 * wave(f / 120)), 0.6)

    mech = Puppet("Mech", lambda p, f: Matrix(), cuts=3, look=wardrobe(size=1.3, glow=1.0, dim=0.92))
    own, stand = inside(mech.clips["idle"][1], "act", "stand")

    def squats(p, f):
        breath = wave(f / 74, 1, 0.2)
        own(p, dict(stand, hips=(0.6 * wave(f / 110), 0.4, -11.5 + 0.5 * breath), pod=(5 + 0.8 * breath, 1.5 * wave(f / 110, 1, 0.1), -4), sink=1.0, pilot=(-4, 0, track(f, (140, -4), (150, -16), (172, -16), (184, 2))),
                    gunL=(-13 + breath, 3), gunR=(-15 - breath, 4), footL=(2.6, -1.0, 0, 0, 18), footR=(2.6, 0.6, 0, 0, 20)))
        p.solve()
        p.goals.clear()
        return stood((-1.92, far - 0.62, 0), yaw=178, size=1.25)
    mech.act = squats

    drone = Puppet("Drone", lambda p, f: Matrix(), cuts=3, look=ours)

    def hovers(p, f):
        drone.play(p, "idle", f / 72)
        return stood((-0.42 + 0.05 * wave(f / 96), far + 0.55, 1.36 + 0.045 * wave(f / 62)), yaw=168 + 8 * wave(f / 130), roll=4 * wave(f / 96, 1, 0.25), pitch=4, pivot=(0, 0, 38))
    drone.act = hovers

    # The crawler: over the edge, round behind it, up its back, onto its helmet.
    roost = on_its_head(hero)

    def there(at, up, ahead):
        m = facing(Vector(at) + Vector((x, far, 0)), up, ahead)
        return lambda f: m
    way = by_way_of(((b["over"] - 5, there((0.62, 0.05, -0.50), (0, 1, 0), (0, 0, 1))), (b["over"], there((0.60, 0.07, -0.06), (0, 0.85, 0.5), (0, -0.4, 0.9))),
                     (b["over"] + 3, there((0.56, -0.16, 0.05), (0, 0, 1), (-0.3, -1, 0))), (b["over"] + 6, there((0.34, -0.44, 0.02), (0, 0, 1), (-1, -0.2, 0))),
                     (b["climbs"], there((0.06, -0.44, 0.06), (0, -0.55, 0.85), (-0.3, 0.6, 0.6))), (b["climbs"] + 4.5, there((0.0, -0.36, 0.34), (0, -1, 0.1), (0, 0, 1))),
                     (b["climbs"] + 9, there((0.0, -0.27, 0.64), (0, -0.85, 0.5), (0, 0.4, 1))), (b["settles"] - 1, roost), (b["settles"] + 60, roost)))
    paced = [0.0]
    for f in range(0, 160):
        paced.append(paced[-1] + (way(133 + (f + 1) / 2).translation - way(133 + f / 2).translation).length * (133 + f / 2 < b["settles"]) / 0.376)

    def strides(f):
        i = min(max(0.0, 2 * (f - 133)), len(paced) - 2)
        return paced[int(i)] + (paced[int(i) + 1] - paced[int(i)]) * (i - int(i))
    crawler(way, strides, lambda f: track(f, (b["settles"] - 2.5, 0.0), (b["settles"] + 3, 1.0)), wardrobe(glow=1.3, dim=0.95),
            head=lambda f: (0, 0, track(f, (b["settles"] + 3, 0), (b["settles"] + 8, 22), (b["settles"] + 14, 22), (b["settles"] + 20, -6))))
    motes(60, (-2.2, 0.9, 0.05), (2.6, 4.6, 1.3), 5, 3.0, 0.0035)

    sunlight((sun.x, 1.0, 0.125), 5.6, (1.0, 0.50, 0.22))
    lamp((0.4, -1.6, 3.6), (0.2, far, 0.4), 3.0, 95, (0.58, 0.50, 1.0), floor=False)
    lamp((-3.5, 1.4, 1.6), (-0.4, far, 0.5), 1.4, 40, (0.85, 0.30, 0.75), floor=False)

    def path(f):
        k = track(f, (128, 0.0), (208, 1.0))
        return between((-0.42, -0.85, 0.44), (-0.12, 0.0, 0.62), k), between((-0.48, far, 0.66), (-0.26, far, 0.64), k), 0.0
    Camera(path, 42, lambda f: (x, far - 0.2, 0.6), 1.6)
    return Finish(reds=0, vignette=0.36)


# MARK: 4. Thanks

def smiling(o):
    """The Trooper's eyes: smile(0) as they were made, smile(1) two happy arcs, on the glass all the way."""
    rest = np.empty(len(o.data.vertices) * 3)
    o.data.vertices.foreach_get("co", rest)
    glass, middle, power = np.array((8.55, 9.1, 7.9)), np.array((0, -0.2, 42.4)), 2 / (1 - 0.15)     # robots_squad.trooper()'s own
    p = rest.reshape(-1, 3) - middle
    side, x, z = np.sign(p[:, 0]), np.abs(p[:, 0]), p[:, 2]

    def on_glass(x, z, lift):
        r = glass[None] + lift[:, None]
        return -r[:, 1] * np.maximum(0, 1 - np.abs(x / r[:, 0]) ** power - np.abs(z / r[:, 2]) ** power) ** (1 / power)
    back, front = (on_glass(x, z, np.full(len(x), v)) for v in (-0.2, 0.35))
    lift = -0.2 + 0.55 * np.clip((p[:, 1] - back) / np.minimum(front - back, -1e-6), 0, 1)
    top = 0.6 + (x - 1.4) * 1.1 / 3.7
    u, v = np.clip((x - 3.2) / 1.85, -1, 1), np.clip((z + 2.9) / (top + 2.9) * 2 - 1, -1, 1)
    x2, z2 = 3.25 + 2.25 * u, -1.55 + 2.3 * (1 - u * u) + 0.68 * v * np.sqrt(1 - 0.55 * u * u)

    def smile(k):
        xx, zz = x + (x2 - x) * k, z + (z2 - z) * k
        o.data.vertices.foreach_set("co", (np.stack((side * xx, on_glass(xx, zz, lift), zz), 1) + middle).ravel())
        o.data.update()
    return smile


def thanks():
    """207-288. Somebody is behind them; no, in front; no, up there. And then round and round to 432, all but still."""
    b = BEATS
    rk.set_sky(stops=((-0.40, (0.006, 0.005, 0.020)), (0.30, (0.020, 0.014, 0.050)), (0.50, (0.085, 0.040, 0.100)), (0.62, (0.090, 0.045, 0.120)), (0.85, (0.030, 0.024, 0.085)), (1.3, (0.010, 0.012, 0.050))),
               density=0.015, start=8.0, fill=(0.42, 0.34, 0.66), light=0.34, seed=8.0, cloudy=(0.86, 1.16))
    roof(0.0, 11.5, 0.0, puddles=((1.9, 2.0, 1.2, 0.5, 1.0), (-1.6, 3.4, 1.3, 0.5, 1.0)))
    west = [(which, -x, y, tall * (0.70 + 0.08 * (i % 3)), yaw + 40) for i, (which, x, y, tall, yaw) in enumerate(CITY)]
    city(wardrobe(dim=0.16, neon=0.42), west, seed=4)
    for y, tall, thick, seed, low in ((15.0, 9.0, 0.16, 3.0, -10.0), (24.0, 14.0, 0.26, 6.0, -15.0), (38.0, 20.0, 0.34, 9.0, -22.0), (60.0, 30.0, 0.42, 13.0, -32.0)):
        rk.mist(y, tall, thick, seed, low)
    ours = wardrobe(glow=1.0, dim=0.9)
    x = 0.34

    def path(f):
        k = track(f, (200, 0.0), (b["happy"] + 3, 1.0))
        return between((0.20, -2.75, 0.62), (-0.06, -3.45, 1.02), k), between((0.36, 0, 0.50), (0.02, 0, 0.50), k), 0.0

    def eye(f):
        return path(f)[0]

    def quiet(f):
        return track(f, (b["bump"], 1.0), (b["still"], 0.12))

    def round_(f, *keys):
        """What only happens while the credits run: 0 at 288 and at 432."""
        return track((f - b["still"] - 20) % LOOP if f > b["still"] + 20 else 0.0, *keys)

    hero = Puppet("Trooper", lambda p, f: Matrix(), cuts=4, look=ours)
    kit = inside(hero.clips["idle"][1], "b")[0]
    knuckles = robots_squad.two_fists(kit.placing(kit.ready), (0, 0, -4.0), (0, -6.2, -4.0))["L"] @ Vector((0.0, -3.6, 0.0))
    here = stood((x, 0, TOP), pivot=SEAT["Trooper"])
    reach = Vector((21.4, -5.4, 30.0))                        # where its wrist is when it meets you

    def looks(f):
        """Where it looks, as a direction."""
        skull = here @ Vector((0, 0, 42))
        end = tip(f)[0]
        at = {"sun": Vector((-6.0, -9.0, 2.4)), "us": eye(f), "up": eye(f) + Vector((0.1, 0.3, 1.1)), "higher": eye(f) + Vector((0.5, 0.8, 2.3)), "tip": end + Vector((0.12, 0, 0.12)), "you": eye(f) + Vector((0.15, 0.2, 0.75))}
        keys = ((b["turns"] - 1, "sun"), (b["turns"] + 3, "us"), (b["turns"] + 6, "us"), (b["turns"] + 9, "up"), (b["turns"] + 10.5, "up"), (b["turns"] + 13.5, "higher"), (b["comes"] + 3, "higher"),
                (b["comes"] + 8, "tip"), (b["stops"] + 3.5, "tip"), (b["stops"] + 7.5, "you"), (b["stops"] + 10, "you"), (b["stops"] + 13, "tip"), (b["bump"] + 1.5, "tip"), (b["happy"] + 1, "you"))
        i = max(0, min(len(keys) - 2, sum(f >= when for when, _ in keys) - 1))
        k = track(f, (keys[i][0], 0.0), (keys[i + 1][0], 1.0))
        k_down = round_(f, (22, 0.0), (48, 1.0), (76, 1.0), (104, 0.0))
        way = {name: (p - skull).normalized() for name, p in at.items()}
        return way[keys[i][1]].lerp(way[keys[i + 1][1]], k).lerp(way["tip"], 0.75 * k_down).normalized()

    def trooper(p, f):
        breath = wave((f - b["still"] - 20) / LOOP, 2)
        lean = round_(f, (62, 0.0), (90, 1.0), (112, 1.0), (140, 0.0))
        awe = track(f, (b["comes"] + 2, 0.0), (b["stops"] - 2, 1.0), (b["stops"] + 8, 0.6), (b["happy"], 0.0))
        out = track(f, (b["stops"] + 9, 0.0), (b["stops"] + 13.5, 0.55), (b["bump"] - 2, 0.45), (b["bump"], 1.0, "in"), (b["bump"] + 2, 0.93, "out"), (b["bump"] + 5, 1.0))

        def sits(p):
            legs_over(kit, p, f, 12 * quiet(f), 48, 0.1)
            p.turn("Hips", roll=0.8 * lean)
            p.turn("Chest", pitch=-4 + 0.9 * breath - 5 * awe + 3 * out, roll=1.4 * lean, yaw=track(f, (b["turns"], -9), (b["turns"] + 6, 2), (b["comes"] + 8, 4), (b["stops"], 12), (b["bump"] - 3, 16), (b["bump"], 28, "in"), (b["still"] - 2, 22)))
            p.move("Chest", z=0.22 * breath)
            hands_down(kit, p, "R")
            rest, cocked = Vector((12.4, 3.4, 18.9)), Vector((15.5, 0.5, 25.0))
            at = rest.lerp(cocked, min(1.0, out / 0.5)) if out < 0.5 else cocked.lerp(reach, (out - 0.5) / 0.5)
            kit.free(p, "L", at + here.inverted().to_3x3() @ sway(f) * min(1.0, out), on=None, thumb=(-0.4 + 0.2 * out, -1.0 + out, 0.2 + out), bend=(1, 0.6 - 0.3 * out, 0.2 - 0.9 * out))
            wide = track(f, (b["turns"] + 6, 1.0), (b["turns"] + 9, 1.12), (b["stops"] + 4, 1.12), (b["stops"] + 8, 1.0))
            blink = 1 - 0.92 * max(hump(f, at - 1.6, at + 2.0) for at in (b["turns"] - 0.5, b["stops"] + 5.5)) ** 0.5
            kit.eyes(p, wide * blink, 0.5 + 0.5 * wide)
        posed(kit, p, sits)
        rifle_down(kit, p, 14.5, 15.0, 16.4, 0, 88, 28)
        way = looks(f)
        rc.gaze(p, "Head", p.world("Head") @ p.bones.pivot["Head"] + way * 1000, 0.94)
        nudge(p, "Head", roll=track(f, (b["turns"] - 3, 0), (b["turns"], -5), (b["turns"] + 6, 4), (b["comes"], 0), (b["stops"], 5), (b["bump"], 3), (b["happy"] + 2, -4)) + 0.7 * breath - 1.5 * lean)
        return here
    hero.act = trooper

    # Your finger: down out of the top right, and there it waits.
    def sway(f):
        """As good as still, once round while the loop goes round."""
        t = (f - b["still"] - 20) / LOOP
        return Vector((0.006 * wave(t), 0.004 * wave(t, 1, 0.3), 0.009 * wave(t, 1, 0.12))) * track(f, (b["stops"], 0.0), (b["still"], 1.0))
    way = Vector((-0.76, 0.40, -0.51)).normalized()
    meet = []

    def tip(f):
        off = track(f, (b["comes"] - 11, 3.4), (b["stops"], 0.0, "out"), (b["bump"], 0.0), (b["bump"] + 1.5, 0.035, "out"), (b["bump"] + 6, 0.0))
        return (meet[0] if meet else Vector((0.95, -0.2, 0.4))) - way * off + sway(f), way, (-0.45, -0.25, -0.85)
    meet.append(hero.now(b["bump"], "HandL", knuckles))
    finger = Finger(tip, lambda f: track(f, (b["comes"], (30, 22)), (b["stops"], (17, 10)), (b["bump"], (17, 10)), (b["bump"] + 1.5, (19, 12), "out"), (b["bump"] + 7, (17, 10))), cuts=4)

    smile = smiling(hero.objects["Eyes"])
    each(lambda f: smile(track(f, (b["happy"] - 1.5, 0.0), (b["happy"] + 1.5, 1.0))))

    # A small ring of light where they meet, and a spark or two.
    turn = way.to_track_quat("Y", "Z").to_matrix().to_4x4()
    light_card("Ring", (0.10, 0.66, 1.0), lambda s, r: s.math("MULTIPLY", s.span(r, 0.70, 0.93), s.span(r, 1.0, 0.94)),
               lambda f: 9.0 * track(f, (b["bump"] - 0.1, 0.0), (b["bump"], 1.0, "linear"), (b["bump"] + 7, 0.0, "out")),
               lambda f: Matrix.Translation(meet[0]) @ turn @ Matrix.Scale(track(f, (b["bump"], 0.04), (b["bump"] + 7, 0.36, "out")), 4))
    rf.dimmer(glint(meet[0] + Vector((-0.05, -0.12, 0.05)), 0, (0.10, 0.64, 1.0), 0.05), lambda f: 14 * track(f, (b["bump"] - 0.1, 0.0), (b["bump"], 1.0, "linear"), (b["bump"] + 8, 0.0, "out")))
    spray = Sprays(fall=0.004, drag=0.05, width=0.007, shortest=0.02)
    for v in ((-0.030, -0.040, 0.075), (0.012, -0.05, 0.085), (-0.055, -0.02, 0.03)):
        spray.add(b["bump"], meet[0], v, 9, 1.0, 1.0)
    streaks("Sparks", hot(ICE, 26.0, "Cold spark"), lambda f: spray.items(f))

    # The one on its head, and the next one along.
    roost = on_its_head(hero)
    paw = lambda f: track(f, (b["leg"] - 3, 0.0), (b["leg"], 1.0, "back")) * (1 - 0.30 * round_(f, (18, 0.0), (44, 1.0), (96, 1.0), (124, 0.0)))
    crawler(roost, lambda f: 0.0, lambda f: 1.0, wardrobe(glow=1.2, dim=0.92), paw=paw,
            head=lambda f: (track(f, (b["turns"] + 8, 0), (b["turns"] + 16, -16), (b["comes"] + 12, -12), (b["stops"], 0)), 0, track(f, (b["turns"] - 2, -20), (b["turns"] + 4, 0), (b["comes"] + 8, 4), (b["stops"], 20), (b["bump"], 20), (b["happy"], 4))),
            shut=lambda f: 1 - 0.9 * round_(f, (113, 0.0), (115, 1.0), (117, 1.0), (120, 0.0)),
            shift=lambda f, n: round_(f, *{2: ((30, 0.0), (37, 1.0), (46, 0.0)), 5: ((52, 0.0), (60, 0.8), (70, 0.0))}.get(n, ((0, 0.0), (1, 0.0)))))

    def makes_room(f):
        """Three hops along, out of the finger's way."""
        k = 3 * track(f, (b["comes"] + 1, 0.0), (b["comes"] + 12, 1.0))
        return stood((x + 1.20 + 1.35 * k / 3, 0.0, TOP + 0.05 * abs(math.sin(math.pi * k))), roll=5 * math.sin(math.pi * k), size=1.12, pivot=SEAT["Scrapper"])
    scrapper(makes_room, ours,
             lambda f: tuple(track(f, (b["turns"] + 6, a), (b["turns"] + 10, c, "back"), (b["comes"] + 6, c), (b["stops"], d)) for a, c, d in ((-4, -14, -10), (3, -4, 5), (-24, 0, -10))), 0.3, quiet)
    motes(46, (0.0, -1.6, 0.0), (1.8, 1.5, 1.6), 7, 2.6, 0.0030)

    # Far off, the first traffic: one light moves on to where the next one was while the loop goes round.
    def traffic(f):
        out = []
        for a, b_, n, z in ((-34, 20, 8, 3.2), (30, -26, 7, 5.4), (-20, 38, 8, 1.2)):
            for i in range(n):
                k = (i + (f - 288) / LOOP) % n / n
                p = Vector((a + (b_ - a) * k, 72.0, z))
                out.append(([p - Vector((0.16, 0, 0)), p, p + Vector((0.16, 0, 0))], 0.075, 0.55 * math.sin(math.pi * k) ** 0.7))
        return out
    streaks("Traffic", hot(((0.30, 0.10, 0.20), (0.70, 0.30, 0.34), (1.0, 0.7, 0.5)), 1.2, "Traffic"), traffic)

    sunlight((-0.66, -1.0, 0.27), 3.6, (1.0, 0.63, 0.42))
    lamp((2.8, 5.0, 3.4), (x, 0, 0.5), 1.6, 420, (0.50, 0.36, 1.0), floor=False)
    lamp((-2.6, 3.4, 2.6), (x, 0, 0.5), 1.0, 150, (0.36, 0.50, 1.0), floor=False)
    Camera(path, 55, lambda f: hero.now(f, "Eyes"), 1.5)
    return Finish(calm={"left": (0.56, 0.22, 0.62), "bottom": (0.72, 1.0, 0.65)}, reds=0, vignette=0.40)


# MARK: The film

SHOTS = {1: last_push, 2: lights_on, 3: the_view, 4: thanks}


if __name__ == "__main__" and bpy.app.background:
    rf.REEL, rf.BEATS, rf.SHOTS, rf.FEWER = REEL, BEATS, SHOTS, {}
    rf.main()
