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
import robots_heavy  # noqa: E402
import the_palm as tp  # noqa: E402
import robots_squad  # noqa: E402
from model_kit import PAINTS, SIDE, Shape  # noqa: E402
from render_cards import ICE, K, RED, ball, glint, hot, lamp, link, material, nudge, wardrobe  # noqa: E402
from render_film import Camera, Finish, Puppet, Sprays, between, each, moves, stood, streaks  # noqa: E402
from rig_kit import Pose, hump, jolt, track, wave  # noqa: E402

REEL = {1: (1, 62), 2: (63, 132), 3: (133, 206), 4: (207, 432)}
LOOP = 144                  # from 289 on the last picture goes round and round, for as long as the credits take: 433 would be 289 again
# the frame each thing happens on: the pictures are keyed to these, and so is the soundtrack
BEATS = {"flicker": 3, "dies": 7, "half": 12, "catch": 20, "finger": 36, "poke": 45, "gone": 52, "dust": 53, "leaves": 56, "black": 59,
         "over": 143, "climbs": 152, "settles": 166,
         "turns": 213, "comes": 222, "stops": 240, "bump": 257, "happy": 261, "leg": 264, "still": 268, "loop": 289, "end": 432}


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


# MARK: Smoke and dust

def cloud(name, at, wide, tall, much, rgb, seed=1.0, climb=0.03, dust=None):
    """Smoke on one upright card, lit from above and behind: a plume from its foot up, or, with dust(f) (how high it has come,
    0-1), a bank that rolls up from the bottom. at(f): where its foot is; much(f): how thick, 0-1; climb: how far it gets in a
    frame."""
    dials = {}

    def build(s):
        x, _, z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
        for k in ("time", "much", "front"):
            dials[k] = s.add("Value")
        up = s.math("SUBTRACT", s.math("MULTIPLY", z, tall), s.math("MULTIPLY", dials["time"], climb))
        across = s.math("MULTIPLY", x, wide / 2)
        slow = s.math("MULTIPLY", dials["time"], 0.015)

        def noise(scale, detail, k, lift=0.0):
            here = s.add("CombineXYZ", {0: s.math("ADD", across, 0.6 * lift), 1: seed + k, 2: s.math("ADD", up, lift)})
            return s.add("TexNoise", {"Vector": here, "W": slow, "Scale": scale, "Detail": detail, "Roughness": 0.55, "Distortion": 0.6}, noise_dimensions="4D")
        big = 1.7 if dust else 3.0
        fine = noise(big, 5.0, 0.0)
        if dust:
            edge = s.math("ADD", dials["front"], s.math("MULTIPLY", s.math("SUBTRACT", noise(0.9, 2.0, 9.0), 0.5), 0.8))
            body = s.math("MULTIPLY", s.span(z, edge, s.math("SUBTRACT", edge, 0.55)), s.span(s.math("ABSOLUTE", x), 1.0, 0.45))
            thick = s.span(s.math("ADD", fine, s.math("MULTIPLY", body, 0.80)), 0.66, 1.10)
        else:
            drift = s.math("MULTIPLY", s.math("SUBTRACT", noise(1.1, 2.0, 5.0), 0.5), s.math("MULTIPLY", z, 1.6))
            half = s.math("ADD", 0.12, s.math("MULTIPLY", z, 0.62))
            body = s.span(s.math("DIVIDE", s.math("ABSOLUTE", s.math("SUBTRACT", x, drift)), half), 1.0, 0.0)
            body = s.math("MULTIPLY", body, s.math("MULTIPLY", s.span(z, 1.0, 0.35), s.span(z, 0.0, 0.05)))
            thick = s.span(s.math("ADD", fine, s.math("MULTIPLY", body, 0.85)), 0.66, 1.20)
        thick = s.math("MULTIPLY", s.math("MULTIPLY", thick, dials["much"]), rc.AIR.looking(s)[0])
        relief = s.math("SUBTRACT", fine, noise(big, 3.0, 0.0, lift=0.16 / big ** 0.5))         # thinner toward the light: lit
        lit = s.mix(s.span(relief, -0.12, 0.12), tuple(c * 0.35 for c in rgb), tuple(c * 1.6 for c in rgb))
        return s.add("MixShader", {0: thick, 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": lit, "Strength": 1.0})})
    me = bpy.data.meshes.new(name)
    me.from_pydata([(-1, 0, 0), (1, 0, 0), (1, 0, 1), (-1, 0, 1)], [], [(0, 1, 2, 3)])
    me.materials.append(material(name, build))
    o = link(name, me)
    o.visible_shadow = False
    moves([o], lambda f: [Matrix.Translation(at(f)) @ Matrix.Diagonal((wide / 2, 1, tall, 1))])

    @each
    def boil(f):
        dials["time"].default_value = f
        dials["much"].default_value = much(f)
        dials["front"].default_value = dust(f) if dust else 0.0
    return o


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
    stump = (-5.6, -6.4, 47.6)
    there = [boss.now(f, "Head", stump) for f in range(0, REEL[1][1] + 2)]

    def rises(f):
        i = min(int(max(f, 0)), len(there) - 2)
        return there[i].lerp(there[i + 1], f - i)
    ash = (0.20, 0.046, 0.048)

    def thin(f):
        return track(f, (b["poke"], 1.0), (b["poke"] + 5, 0.0))
    cloud("Smoke1", rises, 1.7, 2.0, thin, ash, seed=2.0, climb=0.045)
    cloud("Smoke2", lambda f: boss.now(f, "Chest", (8.0, 8.0, 36.0)), 2.2, 2.2, lambda f: 0.8 * thin(f), tuple(0.7 * c for c in ash), seed=5.0, climb=0.035)
    for k, (x, y) in enumerate(((-2.7, 2.2), (2.7, 3.0), (4.4, 5.4))):
        cloud(f"Smoke{k + 3}", lambda f, x=x, y=y: Vector((x, y, 0.2)), 2.6, 4.0, lambda f: 0.55, tuple(0.55 * c for c in ash), seed=11.0 + 3 * k, climb=0.030)
    t0 = b["dust"]
    for k, (x, y, wide, tall, seed, shade) in enumerate(((-0.3, 3.4, 11.0, 4.2, 3.0, 0.8), (-0.6, 2.2, 9.0, 3.3, 8.0, 1.2), (0.0, 0.8, 8.0, 2.5, 14.0, 1.7))):
        cloud(f"Dust{k}", lambda f, x=x, y=y: Vector((x, y, -0.1)), wide, tall, lambda f: track(f, (t0 - 0.6, 0.0), (t0 + 0.4, 1.0, "linear")), tuple(shade * c for c in ash), seed=seed, climb=0.03,
              dust=lambda f, k=k: track(f, (t0 - 0.6, 0.10), (t0 + 2.5, 0.72 - 0.06 * k, "out"), (t0 + 9, 0.95 - 0.06 * k)))
    rng, spray = random.Random(6), Sprays(fall=0.016, drag=0.05, width=0.007, shortest=0.02)

    def spit(when, at, n, fast, up=0.5):
        for _ in range(n):
            a = rng.uniform(0, 2 * math.pi)
            v = Vector((math.cos(a), math.sin(a) - 0.4, up + rng.random())).normalized() * fast * rng.uniform(0.3, 1.0)
            spray.add(when + rng.uniform(0, 1.2), at, v, rng.uniform(4, 12), rng.uniform(0.5, 1.0), rng.uniform(0.7, 1.6))
    for when, n in ((-3, 12), (0, 9), (b["flicker"], 18), (b["flicker"] + 2, 12), (b["half"], 20), (b["catch"], 7), (29, 3)):
        spit(when, rises(when), n, 0.13)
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


def steel_edge():
    """Two metres of the edge, y = 0 outward: bare steel to sit on, bolted down, and the dark face under it."""
    s = Shape(5)

    def run(paint, outline, bevel=0.0):
        with s.frame(*SIDE), s.at(z=-50):
            s.extrude(outline, 100, paint, bevel=bevel)
    run("steel", [(0, -3.4), (0, 1.0), (-0.5, 1.5), (-8.6, 1.5), (-9.2, 0.9), (-9.2, -1.0), (-3.0, -3.4)], 0.2)
    run("dark", [(-1.0, -60), (-1.0, -3.0), (-5, -3.0), (-5, -60)])
    for z in (-10.4, -27.0):
        run("grey", [(0.1, z), (0.1, z + 2.2), (-1.4, z + 2.2), (-1.4, z)], 0.2)
    for x in (-37.5, -12.5, 12.5, 37.5):
        with s.at(x, -6.4, 1.5):
            s.prism(6, 1.15, 0.55, "steel", bevel=0.12)
        with s.at(x, -1.0, -59):
            s.box(2.4, 1.6, 55.5, "grey", bevel=0.2)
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
    lip = rk.mesh_of(steel_edge(), wardrobe(wet=0.2), 2, "Lip")
    for k in range(-7, 8):
        rk.put(lip, (100 * k * K, edge, 0), 0 if edge == far else 180)


def city(dim, neon, seed=12, up=CITY):
    """All of it, as you see it from up here: what stands over the horizon, and the roofs below."""
    rng = random.Random(seed)
    down = [(rng.randint(1, 5), x + rng.uniform(-2, 2), y + rng.uniform(-3, 3), 30, rng.uniform(0, 90), -30 - top + rng.uniform(-2, 2))
            for y, top, xs in ((19, 7.5, (-15, -5, 6, 16)), (29, 9, (-23, -11, 0, 12, 24)), (44, 11, (-35, -21, -7, 7, 21, 35))) for x in xs]
    return rf.made_by(lambda: rk.skyline([(which, x, y, tall, yaw, -17 - 0.05 * y) for which, x, y, tall, yaw in up] + down, dim, neon))


def sunlight(way, power, colour, soft=2.5):
    """The sun, low. way: where it stands."""
    data = bpy.data.lights.new("Sun", "SUN")
    data.energy, data.color, data.angle = power, colour, math.radians(soft)
    o = link("Sun", data)
    o.rotation_euler = (-Vector(way)).to_track_quat("-Z", "Y").to_euler()
    return o


def rising_sun(at, r):
    """Big, as the moon was, its foot in the haze."""
    def look(s):
        z = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=2)
        face = s.mix(s.span(z, -0.9, 0.8), (1.0, 0.28, 0.10), (1.0, 0.70, 0.34))
        return s.add("MixShader", {0: s.span(z, 0.15, -1.0, 0.0, 0.80), 1: s.add("Emission", {"Color": face, "Strength": 4.5}), 2: s.add("Emission", {"Color": rc.AIR.colour(s), "Strength": 1.0})})
    return ball(at, r, material("Sun", look), n=96)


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
        b.free(p, side, (12.4, 3.4, 18.9), on=None, thumb=(-0.4, -1.0, 0.2), bend=(1, 0.6, 0.2))
    for side in ("R",) if "R" in sides else ():
        b.free(p, side, (-12.4, 3.4, 18.9), on=None, thumb=(0.4, -1.0, 0.2), bend=(1, 0.6, 0.2))


def rifle_down(b, p, *at):
    """The rifle lies on the roof: (x, y, z, pitch, roll, yaw) of its grip."""
    rf.put_bone(p, "Gun", b.placing(at) @ b.modelled)


SEAT = {"Trooper": (0, -2.4, 14.6), "Hazmat": (0, -1.6, 10.4), "Scrapper": (0, -1.2, 12.7)}        # the point of each that sits on the edge


def scrapper(place, look, turn, phase=0.0):
    """The hyena on the edge, legs stuck out. turn(f): where its head goes (pitch, roll, yaw)."""
    me = Puppet("Scrapper", lambda p, f: Matrix(), cuts=3, look=look)
    b = inside(me.clips["idle"][1], "b")[0]

    def act(p, f):
        b.base(p)
        b.loose(p, arms=False)
        p.move("Hips", z=b.crouch)
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.5)):
            t = f / 36 + phase + off
            p.turn(f"Thigh{side}", pitch=-76, roll=-7 * m)
            p.turn(f"Shin{side}", pitch=40 + 15 * wave(t))
            p.turn(f"Foot{side}", pitch=18 + 9 * wave(t, 1, -0.12))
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


# MARK: 3. The view

def the_view():
    """133-206. Dawn. They sit on the edge of the roof and look at what they've kept. Something small wants to look too."""
    b, far = BEATS, 3.6
    sun = Vector((0.22, 1.0, 0.055))
    rk.set_sky(stops=((-0.40, (0.020, 0.014, 0.050)), (0.30, (0.085, 0.040, 0.120)), (0.47, (0.36, 0.13, 0.15)), (0.535, (0.95, 0.42, 0.16)), (0.60, (0.72, 0.24, 0.13)),
                      (0.80, (0.36, 0.11, 0.17)), (1.10, (0.12, 0.052, 0.18)), (1.50, (0.030, 0.026, 0.11))),
               glows=((*rf.toward(sun.x, sun.z), 0.42, 0.24, (0.90, 0.30, 0.10)),), density=0.015, start=6.0, fill=(0.34, 0.25, 0.55), light=0.32, seed=31.0, cloudy=(0.84, 1.18))
    roof(-5.0, far, far, puddles=((-1.9, 1.5, 1.3, 0.5, 1.0), (1.5, 0.7, 1.2, 0.4, 0.9), (3.4, 2.4, 1.3, 0.5, 1.0)))
    city(0.24, 0.60)
    disc = rising_sun(sun * 300, 33)
    moves([disc], lambda f: [Matrix.Translation(sun * 300 + Vector((0, 0, 3.5 * track(f, (133, 0.0), (206, 1.0, "linear"))))) @ Matrix.Scale(33, 4)])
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
        return stood((1.15, far, TOP), yaw=180, pivot=SEAT["Trooper"])
    hero.act = trooper

    def seat(name, x, size=1.0, turn=0.0):
        return lambda f: stood((x, far, TOP), yaw=180 + turn, size=size, pivot=SEAT[name])
    glance = lambda f: track(f, (b["settles"] + 1, 0.0), (b["settles"] + 5, 1.0, "back"), (b["settles"] + 17, 1.0), (b["settles"] + 22, 0.0))
    scrapper(seat("Scrapper", 0.05, 1.12), ours, lambda f: (-6 + 3 * glance(f), 3 - 7 * glance(f) + 1.5 * wave(f / 90), 4 - 34 * glance(f)), 0.3)
    hazmat(seat("Hazmat", -0.95, 1.05), ours, lambda f: (-3 + wave(f / 70), 2 * wave(f / 96, 1, 0.4), 5 * wave(f / 120)), 0.6)

    mech = Puppet("Mech", lambda p, f: Matrix(), cuts=3, look=wardrobe(size=1.3, glow=1.0, dim=0.92))
    own, stand = inside(mech.clips["idle"][1], "act", "stand")

    def squats(p, f):
        breath = wave(f / 74, 1, 0.2)
        own(p, dict(stand, hips=(0.6 * wave(f / 110), 0.4, -11.5 + 0.5 * breath), pod=(5 + 0.8 * breath, 1.5 * wave(f / 110, 1, 0.1), -4), sink=1.0, pilot=(-4, 0, track(f, (140, -4), (150, -16), (172, -16), (184, 2))),
                    gunL=(-13 + breath, 3), gunR=(-15 - breath, 4), footL=(2.6, -1.0, 0, 0, 18), footR=(2.6, 0.6, 0, 0, 20)))
        p.solve()
        p.goals.clear()
        return stood((-2.35, far - 0.62, 0), yaw=176, size=1.3)
    mech.act = squats

    drone = Puppet("Drone", lambda p, f: Matrix(), cuts=3, look=ours)

    def hovers(p, f):
        drone.play(p, "idle", f / 72)
        return stood((-0.50 + 0.05 * wave(f / 96), far + 0.55, 1.42 + 0.045 * wave(f / 62)), yaw=168 + 8 * wave(f / 130), roll=4 * wave(f / 96, 1, 0.25), pitch=4, pivot=(0, 0, 38))
    drone.act = hovers

    # The crawler: over the edge, round behind it, up its back, onto its helmet.
    x, roost = 1.15, on_its_head(hero)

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
    motes(90, (-2.6, 0.2, 0.05), (2.8, 5.0, 2.0), 5)

    sunlight((sun.x, 1.0, 0.115), 5.0, (1.0, 0.50, 0.22))
    lamp((0.4, -1.6, 3.6), (0.2, far, 0.4), 3.0, 95, (0.58, 0.50, 1.0), floor=False)
    lamp((-3.5, 1.4, 1.6), (-0.4, far, 0.5), 1.4, 40, (0.85, 0.30, 0.75), floor=False)

    def path(f):
        k = track(f, (128, 0.0), (208, 1.0))
        return between((0.10, -0.75, 0.42), (0.48, 0.05, 0.66), k), between((0.02, far, 0.62), (0.42, far, 0.60), k), 0.0
    Camera(path, 42, lambda f: (1.15, far - 0.2, 0.6), 1.6)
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
               density=0.034, start=5.0, fill=(0.45, 0.32, 0.52), light=0.30, seed=8.0, cloudy=(0.86, 1.16))
    roof(0.0, 11.5, 0.0, puddles=((1.9, 2.0, 1.2, 0.5, 1.0), (-1.6, 3.4, 1.3, 0.5, 1.0)))
    city(0.24, 0.35, seed=4)
    for y, tall, thick, seed, low in ((13.0, 9.0, 0.22, 3.0, -9.0), (24.0, 14.0, 0.34, 6.0, -14.0), (38.0, 20.0, 0.42, 9.0, -20.0), (60.0, 30.0, 0.5, 13.0, -30.0)):
        rk.mist(y, tall, thick, seed, low)
    ours = wardrobe(glow=1.0, dim=0.9)
    x = 0.34

    def path(f):
        k = track(f, (200, 0.0), (b["happy"] + 3, 1.0))
        return between((0.20, -2.75, 0.72), (-0.06, -3.45, 1.22), k), between((0.36, 0, 0.44), (0.02, 0, 0.36), k), 0.0

    def eye(f):
        return path(f)[0]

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
        keys = ((b["turns"] - 1, "sun"), (b["turns"] + 3, "us"), (b["turns"] + 6, "us"), (b["turns"] + 9, "up"), (b["turns"] + 11.5, "up"), (b["turns"] + 15.5, "higher"), (b["comes"] + 9, "higher"),
                (b["comes"] + 14, "tip"), (b["stops"] + 3.5, "tip"), (b["stops"] + 7.5, "you"), (b["stops"] + 10, "you"), (b["stops"] + 13, "tip"), (b["bump"] + 1.5, "tip"), (b["happy"] + 1, "you"))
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
        quiet = track(f, (b["bump"], 1.0), (b["still"], 0.12))

        def sits(p):
            legs_over(kit, p, f, 12 * quiet, 48, 0.1)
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
        off = track(f, (b["comes"] - 7, 3.9), (b["stops"], 0.0), (b["bump"], 0.0), (b["bump"] + 1.5, 0.035, "out"), (b["bump"] + 6, 0.0))
        return (meet[0] if meet else Vector((0.95, -0.2, 0.4))) - way * off + sway(f), way, (-0.45, -0.25, -0.85)
    meet.append(hero.now(b["bump"], "HandL", knuckles))
    finger = Finger(tip, lambda f: track(f, (b["comes"], (30, 22)), (b["stops"], (17, 10)), (b["bump"], (17, 10)), (b["bump"] + 1.5, (19, 12), "out"), (b["bump"] + 7, (17, 10))), cuts=4)

    smile = smiling(hero.objects["Eyes"])
    each(lambda f: smile(track(f, (b["happy"] - 1.5, 0.0), (b["happy"] + 1.5, 1.0))))

    # A ring of light where they meet, and a spark or two.
    fade = []

    def ringing(s):
        px, _, pz = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Object")}, out=0).node.outputs
        r = s.math("SQRT", s.math("ADD", s.math("MULTIPLY", px, px), s.math("MULTIPLY", pz, pz)))
        band = s.math("MULTIPLY", s.span(r, 0.70, 0.93), s.span(r, 1.0, 0.94))
        fade.append(s.add("Value"))
        return s.add("AddShader", {0: s.add("BsdfTransparent"), 1: s.add("Emission", {"Color": (0.10, 0.66, 1.0, 1), "Strength": s.math("MULTIPLY", band, fade[0])})})
    me = bpy.data.meshes.new("Ring")
    me.from_pydata([(-1, 0, -1), (1, 0, -1), (1, 0, 1), (-1, 0, 1)], [], [(0, 1, 2, 3)])
    me.materials.append(material("Ring", ringing))
    ring = link("Ring", me)
    ring.visible_shadow = False
    turn = way.to_track_quat("Y", "Z").to_matrix().to_4x4()
    moves([ring], lambda f: [Matrix.Translation(meet[0]) @ turn @ Matrix.Scale(track(f, (b["bump"], 0.05), (b["bump"] + 9, 0.62, "out")), 4)])
    each(lambda f: setattr(fade[0], "default_value", 9.0 * track(f, (b["bump"] - 0.1, 0.0), (b["bump"], 1.0, "linear"), (b["bump"] + 9, 0.0, "out"))))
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
    scrapper(lambda f: stood((x + 1.22, 0.0, TOP), size=1.12, pivot=SEAT["Scrapper"]), ours,
             lambda f: tuple(track(f, (b["turns"] + 6, a), (b["turns"] + 10, c, "back"), (b["comes"] + 6, c), (b["stops"], d)) for a, c, d in ((-4, -14, -10), (3, -4, 5), (-24, 0, -10))), 0.3)
    motes(80, (-1.6, -2.2, 0.0), (1.8, 2.5, 1.7), 7)

    sunlight((-0.66, -1.0, 0.27), 4.6, (1.0, 0.55, 0.27))
    lamp((2.8, 5.0, 3.4), (x, 0, 0.5), 1.6, 330, (0.50, 0.36, 1.0), floor=False)
    lamp((-2.6, 3.4, 2.6), (x, 0, 0.5), 1.0, 120, (0.36, 0.50, 1.0), floor=False)
    Camera(path, 55, lambda f: hero.now(f, "Eyes"), 1.5)
    return Finish(calm={"left": (0.56, 0.22, 0.62)}, reds=0, vignette=0.40)


# MARK: The film

SHOTS = {1: last_push, 3: the_view, 4: thanks}


if __name__ == "__main__" and bpy.app.background:
    rf.REEL, rf.BEATS, rf.SHOTS, rf.FEWER = REEL, BEATS, SHOTS, {}
    rf.main()
