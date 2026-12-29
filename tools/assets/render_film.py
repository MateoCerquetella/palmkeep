"""Palmkeep's opening film: 216 frames, 24 a second, 1600 x 1000, seven shots and not a word. It wakes, they step out, there are
so many of them, the charge, something is above them, the flick, and the stage the menu opens on.

    SHOT=4 FROM=97 TO=110 blender -b --factory-startup -noaudio --python tools/assets/render_film.py -- <folder> [block|look|final]

Writes a numbered JPEG for every frame: final to <folder>/out/shot4, the others to <folder>/look/<quality>. STEP=6 takes every sixth.
The robots act in their own rigs (rig_kit.py), on sets, in light and through a lens borrowed from render_cards.py and render_key.py.

Units are theirs: a robot stands 1 tall, the camera looks along +Y, robots face it (-Y). Time is in frames of the film, everywhere.
"""
import bpy
import math
import os
import random
import sys
import tempfile
import time

import numpy as np
from mathutils import Matrix, Quaternion, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import render_cards as rc  # noqa: E402
import render_key as rk  # noqa: E402
from model_kit import Nodes, Shape  # noqa: E402
from render_cards import CYAN, FIRE, ICE, K, RED, Actor, Lens, ball, gaze, glint, hot, lamp, link, material, nudge, wardrobe  # noqa: E402
from render_key import MAGENTA, SODIUM, VIOLET  # noqa: E402
from rig_kit import Pose, hump, jolt, smooth, track, turned, wave  # noqa: E402

SIZE = (1600, 1000)
REEL = {1: (1, 36), 2: (37, 67), 3: (68, 96), 4: (97, 132), 5: (133, 161), 6: (162, 190), 7: (191, 216)}
QUALITY = {"block": (480, 8), "look": (800, 16), "final": (1600, 24)}      # how wide, how many samples
GAIT = {"Trooper": 0.0347, "Gunner": 0.0299, "Hazmat": 0.0289, "Mech": 0.0203, "Gunbot": 0.0360, "Scrapper": 0.0718}    # ArtClips.swift: m/s


# MARK: Things that move

MOVERS, LIVE = [], []       # what goes on curves, and what is set anew for each picture
SHELF = {}


def moves(objects, where):
    """where(f): a matrix for each of these objects, at any moment, between two frames too."""
    MOVERS.append((list(objects), where))


def each(fn):
    """fn(f) is called before each picture is taken."""
    LIVE.append(fn)
    return fn


def curves(o, times, rows):
    """An object's way as straight lines from key to key. rows: (place, turn, size) in one line of ten numbers each."""
    from bpy_extras.anim_utils import action_ensure_channelbag_for_slot
    action = bpy.data.actions.new(o.name)
    slot = action.slots.new(id_type="OBJECT", name=o.name)
    data = o.animation_data_create()
    data.action, data.action_slot = action, slot
    bag = action_ensure_channelbag_for_slot(action, slot)
    o.rotation_mode = "QUATERNION"
    rows = np.array(rows, dtype=np.float64)
    k = 0
    for path, n in (("location", 3), ("rotation_quaternion", 4), ("scale", 3)):
        setattr(o, path, rows[0, k:k + n].tolist())
        for i in range(n):
            if np.ptp(rows[:, k + i]) > 1e-7:
                fc = bag.fcurves.new(path, index=i)
                fc.keyframe_points.add(len(times))
                fc.keyframe_points.foreach_set("co", np.column_stack([times, rows[:, k + i]]).ravel())
                fc.keyframe_points.foreach_set("interpolation", [1] * len(times))      # LINEAR
                fc.update()
        k += n


def key_all(first, last):
    """Everything that moves, keyed twice a frame: the shutter is open for one straight line."""
    start = time.time()
    times = [first - 1 + k / 2 for k in range(2 * (last - first + 2) + 1)]
    for objects, where in MOVERS:
        rows = [[] for _ in objects]
        turns = [None] * len(objects)
        for f in times:
            for i, m in enumerate(where(f)):
                at, turn, size = m.decompose()
                if turns[i] is not None and turns[i].dot(turn) < 0:
                    turn.negate()
                turns[i] = turn
                rows[i].append((*at, *turn, *size))
        for o, row in zip(objects, rows):
            curves(o, times, row)
    print(f"KEYED {sum(len(o) for o, _ in MOVERS)} things, {time.time() - start:.1f} s")


def cast(name, cuts):
    """A model as fine as its part asks for: render_cards remembers only one mesh of each."""
    rc.MODELS.clear()
    rc.MODELS.update(SHELF.setdefault(cuts, {}))
    SHELF[cuts][name] = rc.load(name, cuts)
    return SHELF[cuts][name]


def stood(at=(0, 0, 0), yaw=0.0, pitch=0.0, roll=0.0, size=1.0, pivot=(0, 0, 0)):
    """Where an Actor's own space goes on the set."""
    return Matrix.Translation(at) @ turned(pitch, roll, yaw) @ Matrix.Scale(K * size, 4) @ Matrix.Translation(-Vector(pivot))


def still(name, *args, cuts=1, **kw):
    """Somebody who doesn't move."""
    cast(name, cuts)
    return Actor(name, *args, cuts=cuts, **kw)


class Puppet(Actor):
    """Somebody who acts: act(p, f) poses p, solved, and gives where it is (stood())."""

    def __init__(self, name, act, cuts=3, **kw):
        cast(name, cuts)
        super().__init__(name, cuts=cuts, **kw)
        self.act = act
        moves(self.objects.values(), self.where)

    def play(self, p, clip, t):
        """A moment of one of its clips, t in 0-1 (it goes round), for this film to change."""
        self.clips[clip][1](p, t - math.floor(t) if t != 1 else 1.0)
        p.solve()
        p.goals.clear()

    def where(self, f):
        p = Pose(self.pose.bones)
        place = self.act(p, f)
        return [place @ p.world(title) for title in self.objects]

    def now(self, f, bone, point=None):
        """Where a point of a bone (rest space, mm; its joint if none) is at that moment."""
        p = Pose(self.pose.bones)
        place = self.act(p, f)
        return place @ (p.world(bone) @ Vector(p.bones.pivot[bone] if point is None else point))


def slerped(a, b, k):
    """Between two turns, and past them."""
    d = a.inverted() @ b
    if d.w < 0:
        d.negate()
    axis, angle = d.to_axis_angle()
    return a @ Quaternion(axis, angle * k)


def bend(p, bone, pitch=0.0, roll=0.0, yaw=0.0, grow=(1, 1, 1), move=(0, 0, 0)):
    """On a solved pose: a bone turned, stretched or moved on its own axes (nudge() does it on the model's)."""
    at = Matrix.Translation(p.bones.pivot[bone])
    p.fixed[bone] = p.local(bone) @ at @ Matrix.Translation(move) @ turned(pitch, roll, yaw) @ Matrix.Diagonal((*grow, 1)) @ at.inverted()


def mixed(p, q, k, *bones):
    """On a solved pose: k of the way to another, bone by bone (all of them if none are named)."""
    for b in bones or p.bones.order:
        at = Matrix.Translation(p.bones.pivot[b])
        (la, ra, sa), (lb, rb, sb) = ((at.inverted() @ m.local(b) @ at).decompose() for m in (p, q))
        p.fixed[b] = at @ Matrix.LocRotScale(la.lerp(lb, k), slerped(ra, rb, k), sa.lerp(sb, k)) @ at.inverted()


def plant(p, side, at, pitch=0.0, yaw=0.0, knee=(0.1, -1.0, 0.0)):
    """On a solved pose: a foot goes to a place in the model's space, whatever the body has done."""
    p.reach(f"Thigh{side}", f"Shin{side}", f"Foot{side}", tuple(at), bend=knee)
    p.level(f"Foot{side}", pitch=pitch, yaw=yaw)
    p.solve()
    p.goals.clear()


def put_bone(p, bone, m):
    """On a solved pose: a bone goes where m (rest space to model space) says."""
    p.fixed[bone] = p.world(p.bones.parent[bone]).inverted() @ m


class Take:
    """Key poses, and the way from one to the next. keys: (when, pose(p)[, ease into it]). late: {bone: how many frames it
    lags the rest}, and all that hangs from it lags along."""

    def __init__(self, bones, keys, late=None):
        self.bones, self.keys, late = bones, [], late or {}
        self.late = {}
        for b in bones.order:
            self.late[b] = late.get(b, self.late.get(bones.parent.get(b), 0.0))
        for when, pose, *ease in keys:
            p = Pose(bones)
            pose(p)
            p.solve()
            row = {}
            for b in bones.order:
                at = Matrix.Translation(bones.pivot[b])
                row[b] = (at.inverted() @ p.local(b) @ at).decompose()
            self.keys.append((when, row, ease[0] if ease else "smooth"))

    def into(self, p, f):
        for b in self.bones.order:
            x = f - self.late[b]
            i = max([0] + [i for i, k in enumerate(self.keys) if k[0] <= x])
            a, z = self.keys[i], self.keys[min(i + 1, len(self.keys) - 1)]
            k = track(x, (a[0], 0.0), (max(z[0], a[0] + 1e-3), 1.0, z[2]))
            (la, ra, sa), (lb, rb, sb) = a[1][b], z[1][b]
            at = Matrix.Translation(self.bones.pivot[b])
            p.fixed[b] = at @ Matrix.LocRotScale(la.lerp(lb, k), slerped(ra, rb, k), sa.lerp(sb, k)) @ at.inverted()


def gait(puppet, size=1.0):
    """How far it gets on the set in one turn of its walk."""
    return GAIT[puppet.name] * puppet.clips["walk"][0] * 1000 * K * size


class Camera(Lens):
    """The camera on its one move: path(f) gives (where it is, what it looks at, lean in degrees), sharp(f) what is in focus."""

    def __init__(self, path, mm, sharp, stop, at=0):
        self.path = path
        eye, aim, tilt = path(at)
        super().__init__(eye, aim, mm, tilt, SIZE[0] / SIZE[1])
        self.object = bpy.context.scene.camera
        moves([self.object], lambda f: [self.matrix(f)])
        d = self.data.dof
        d.use_dof, d.aperture_fstop, d.aperture_blades = True, stop, 0

        @each
        def focus(f):
            m = self.matrix(f)
            d.focus_distance = max(0.03, (Vector(sharp(f)) - m.translation).dot(m.to_3x3() @ Vector((0, 0, -1))))

    def matrix(self, f):
        eye, aim, tilt = self.path(f)
        way = (Vector(aim) - Vector(eye)).to_track_quat("-Z", "Y").to_matrix() @ Matrix.Rotation(math.radians(tilt), 3, "Z")
        return Matrix.Translation(eye) @ way.to_4x4()


def between(a, b, k):
    return Vector(a).lerp(Vector(b), k)


# MARK: Light that changes

def dial(m):
    """A lit paint's switch: dial(m)(0.5) for half as bright."""
    knob = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED").inputs["Emission Strength"]
    full = knob.default_value

    def turn(k):
        knob.default_value = full * k
    return turn


def one_by_one(m):
    """Lit paint whose light is each object's own business: shine(o, k)."""
    s = Nodes(m.node_tree)
    knob = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED").inputs["Emission Strength"]
    s.tree.links.new(s.math("MULTIPLY", s.add("SeparateXYZ", {0: s.add("ObjectInfo", out="Color")}, out=0), knob.default_value), knob)


def shine(things, k):
    for o in things:
        o.color = (k, k, k, 1.0)


def dimmer(o, power):
    """A lamp's switch: power(f) in watts."""
    @each
    def turn(f):
        o.data.energy = power(f)
    return o


def cue(on, *objects):
    """These are there only while on(f) says so."""
    @each
    def show(f):
        for o in objects:
            o.hide_render = not on(f)


def made_by(make):
    """What make() puts on the set."""
    before = set(bpy.data.objects.keys())
    make()
    return [o for o in bpy.data.objects if o.name not in before]


def streaks(name, look, what):
    """Thin lights made anew for each picture: what(f) gives ribbons()' items, (points, width, heat)."""
    holder = link(name, bpy.data.meshes.new(name))
    holder.visible_shadow = False

    @each
    def draw(f):
        old, items = holder.data, what(f)
        if items:
            drawn = rc.ribbons(name, items, look)
            holder.data = drawn.data
            bpy.data.objects.remove(drawn)
        else:
            holder.data = bpy.data.meshes.new(name)
        bpy.data.meshes.remove(old)
    return holder


class Sprays:
    """Sparks or drops in flight. add(when, where, speed (a frame), how long it lives, heat); items(f, clock) draws them."""

    def __init__(self, fall, drag=0.04, width=0.006, shortest=0.010, floor=None):
        self.fall, self.drag, self.width, self.shortest, self.floor, self.bits = fall, drag, width, shortest, floor, []

    def add(self, when, where, speed, life, heat=1.0, size=1.0):
        self.bits.append((when, Vector(where), Vector(speed), life, heat, size))

    def place(self, bit, age):
        _, at, v, *_ = bit
        return at + v * ((1 - math.exp(-self.drag * age)) / self.drag) - Vector((0, 0, 0.5 * self.fall * age * age))

    def items(self, now, shutter=0.5):
        out = []
        for bit in self.bits:
            when, _, _, life, heat, size = bit
            age = now - when
            if not 0 < age < life:
                continue
            a, b = self.place(bit, max(0.0, age - max(shutter, 1e-3))), self.place(bit, age)
            if self.floor is not None and b.z < self.floor:
                continue
            if (b - a).length < self.shortest * size:
                a = b - ((b - a).normalized() if (b - a).length > 1e-9 else Vector((0, 0, 1))) * self.shortest * size
            fade = 1 - (age / life) ** 1.6
            out.append(([a, a.lerp(b, 0.5), b], self.width * size * (0.4 + 0.6 * fade), max(0.05, heat * fade)))
        return out


# MARK: 1. It wakes

def wakes():
    """1-36. Black. An eye, no, yes: and it looks at you."""
    rc.set_air(stops=((0.0, (0.0005, 0.0012, 0.0018)), (0.5, (0.0012, 0.0034, 0.0046)), (1.0, (0.0004, 0.0010, 0.0016))), fill=(0.10, 0.24, 0.32), light=0.02)
    look = wardrobe(wet=0.7)

    def power(f):
        return track(f, (7, 0.0), (8, 0.7, "linear"), (9, 0.42, "linear"), (10, 0.0, "linear"), (12, 0.0), (13, 0.45, "linear"), (14, 0.0, "linear"), (15, 0.2, "linear"),
                     (16, 0.03, "linear"), (17, 0.03), (18, 1.6, "linear"), (22, 0.95), (25, 1.0))

    def up(f):
        return track(f, (19, 0.0), (22, -0.12), (31, 1.0, "back"), (40, 1.05))

    def act(p, f):
        hero.play(p, "idle", 0.0)
        k = up(f)
        nudge(p, "Head", pitch=13 - 15 * k, roll=5 - 3 * k, yaw=10 - 24 * k)
        wide = track(f, (17, 0.10), (21, 0.16), (25, 1.14, "out"), (28, 1.0), (31, 1.0), (32.5, 0.62, "out"), (40, 0.66))
        bend(p, "Eyes", grow=(1.0, 1.0, wide))
        return stood(pivot=(0, 0, 42))
    cast("Trooper", 5)
    hero = Puppet("Trooper", act, cuts=5, skip=rk.only("Trooper", "Head", "Eyes", "Chest", "PadL", "PadR", "Pack", cuts=5), look=look)
    eyes, paint = dial(look[2]), dial(look[1])

    @each
    def light(f):
        eyes(power(f))
        paint(track(f, (18, 0.0), (26, 0.8)))
    dimmer(lamp((1.0, 0.85, 0.50), (0, 0, 0), 0.10, 1, SODIUM, tall=1.2), lambda f: 70 * track(f, (6, 0.01), (18, 0.05), (33, 1.0)))
    dimmer(lamp((-1.2, 0.65, 0.30), (0, 0, 0), 0.10, 1, (0.08, 0.60, 0.90), tall=1.2), lambda f: 46 * track(f, (2, 0.0), (9, 0.10), (18, 0.22), (32, 1.0)))
    rain_down((-0.6, -0.55, -0.4), (0.6, 0.9, 0.5), 130, 0.55, 0.0016, strength=0.55, colour=(0.75, 0.75, 0.80))
    Camera(lambda f: (between((-0.44, -1.10, -0.13), (-0.33, -0.86, -0.09), track(f, (0, 0.0), (37, 1.0, "linear"))), (0.012, -0.05, 0.0), -3.0),
           82, lambda f: hero.now(f, "Eyes"), 0.9)


def rain_down(low, high, n, speed, width, strength=0.35, colour=(0.60, 0.80, 1.0), slant=(0.05, 0.0), seed=4):
    """Rain through a box of air, `speed` a frame."""
    rng = random.Random(seed)
    low, high = Vector(low), Vector(high)
    tall = high.z - low.z
    drops = [(rng.uniform(low.x, high.x), rng.uniform(low.y, high.y), rng.random() * tall, rng.uniform(0.75, 1.25), rng.uniform(0.3, 1.0)) for _ in range(n)]

    def build(s):
        heat = s.add("Attribute", attribute_name="heat", out="Fac")
        return s.add("MixShader", {0: s.math("MULTIPLY", heat, 0.5), 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": (*colour, 1), "Strength": strength})})

    def what(f):
        out = []
        for x, y, z, k, heat in drops:
            at = Vector((x, y, high.z - (z + speed * k * f) % tall))
            way = Vector((slant[0], slant[1], 1.0)) * speed * k * 0.5
            out.append(([at, at + way * 0.5, at + way], width * (0.6 + 0.8 * heat), heat))
        return out
    return streaks("Rain", material("Rain", build), what)


# MARK: 2. They step out

def toward(across, up):
    """Where in a stage's sky (render_key.Sky's own 0-1) something shows that lies this far across and up for each step ahead."""
    f = rk.LENS / 36
    return 0.5 + across * f / 1.6, 0.52 + up * f


def splash(at, when, seed, n=90, high=0.075, wide=0.040, look=None):
    """A boot in a puddle: a crown of drops, thrown forward and out."""
    rng, spray = random.Random(seed), Sprays(fall=0.0095, drag=0.03, width=0.0075, shortest=0.012, floor=0.004)
    for _ in range(n):
        a, k = rng.uniform(0, 2 * math.pi), rng.random() ** 1.4
        out = Vector((math.cos(a), 0.75 * math.sin(a), 0))
        spray.add(when + rng.uniform(-0.2, 1.4), Vector(at) + out * rng.uniform(0.08, 0.16), out * wide * rng.uniform(0.4, 1.3) + Vector((0, 0, high * (0.35 + 0.75 * k))),
                  rng.uniform(9, 20), rng.uniform(0.35, 1.0), rng.uniform(0.5, 1.7) * (1.2 - 0.5 * k))
    return streaks("Splash", look or hot(((0.30, 0.10, 0.02), (1.0, 0.45, 0.13), (1.0, 0.82, 0.55)), 5.0, "Drops"), spray.items)


def step_out():
    """37-67. After the rain. Four of ours, against the lamps."""
    import own_arena
    import own_city
    own_city.add_paints(rk.SEA, {})
    lamps = toward(0.16, 0.13)
    rk.set_sky(stops=((0.0, (0.004, 0.012, 0.016)), (0.46, (0.012, 0.038, 0.044)), (0.55, (0.020, 0.090, 0.098)), (0.90, (0.014, 0.080, 0.104)), (1.6, (0.005, 0.026, 0.046))),
               glows=((*lamps, 0.34, 0.40, (2.4, 0.66, 0.070), 0.35), (lamps[0], 0.56, 0.85, 0.30, (0.62, 0.135, 0.010), 0.5)),
               density=0.030, start=4.0, fill=(0.12, 0.30, 0.36), light=0.10, seed=14.0)

    def eye(f):
        return Vector((track(f, (35, -0.80), (70, -0.02)), 0.0, 0.235))
    Camera(lambda f: (eye(f), eye(f) + Vector((0.55 - 0.35 * track(f, (35, 0), (70, 1)), 10, 0.62)), -1.2), 32, lambda f: lead.now(f, "Chest"), 2.2)

    # The wall they come out from behind, and what stands about in the light.
    near = rk.mesh_of(rk.container("slate", 2), wardrobe(wet=0.45, dim=0.5), cuts=2, name="Box")
    rk.put(near, (-0.96 - 1.70, 0.56, 0), yaw=90)
    boxes = [rk.mesh_of(rk.container(c, i + 3), wardrobe(wet=0.45, dim=0.8), cuts=1, name="Box") for i, c in enumerate(("rust", "sea", "ochre"))]
    for i, (x, y, z, yaw) in enumerate(((-5.6, 8.0, 0, 0), (-5.6, 8.0, 1.445, 0), (-5.7, 11.7, 0, 0), (-5.5, 11.7, 1.445, 0), (-5.6, 11.7, 2.89, 0), (6.6, 9.0, 0, 0), (6.6, 9.0, 1.445, 0), (6.7, 12.7, 0, 0),
                                        (6.6, 16.2, 0, 0), (6.6, 16.2, 1.445, 0), (1.2, 26, 0, 90), (-2.6, 27, 0, 90), (-2.4, 27, 1.445, 90))):
        rk.put(boxes[i % 3], (x, y, z), yaw)
    metal = wardrobe(wet=0.3)
    metal[3] = rc.emitter("Flood", (1.0, 0.52, 0.17), 30.0)
    gantry, tower = rk.mesh_of(rk.crane(), metal, cuts=1, name="Crane"), rk.mesh_of(rk.mast(), metal, cuts=1, name="Mast")
    rk.put(gantry, (-4.5, 34, 0), yaw=178)
    for x, y, yaw in ((3.1, 17.0, -10), (-1.6, 31.0, 5), (9.5, 26.0, -18)):
        rk.put(tower, (x, y, 0), yaw=yaw)
    rk.skyline([(1, -16, 60, 13, 20, -1), (3, -7, 66, 12, 40, -1), (2, 6, 70, 13, 0, -1), (5, 15, 64, 11, 10, -1), (4, 26, 70, 13, 0, -1)], dim=0.3, neon=1.2)
    puddle = Vector((-0.30, 1.60, 0.0))
    rk.floor(own_arena.docks(), rk.rained_on(((puddle.x + 0.05, puddle.y - 0.10, 1.10, 0.42, 1.3), (0.7, 2.7, 1.2, 0.5, 1.0), (-1.2, 3.4, 1.3, 0.6, 1.0), (1.6, 4.6, 1.8, 0.9, 1.1), (-1.0, 6.2, 2.0, 1.0, 1.0),
                                                 (2.6, 8.5, 2.2, 1.4, 1.1), (-2.0, 11.0, 2.6, 1.6, 1.0), (1.0, 15.0, 3.4, 2.4, 1.1))), [(1.0, 6.2, 180), (1.0, 22.2, 0), (17.0, 14.0, 0), (-15.0, 14.0, 0)])
    for far, tall, thick, seed in ((7.0, 1.8, 0.30, 1.0), (11.0, 2.6, 0.34, 5.0), (20.0, 4.0, 0.42, 9.0), (40.0, 7.0, 0.5, 13.0)):
        rk.mist(far, tall, thick, seed)

    # Ours. Each one's left boot comes down at `lands`, at `at`; from there it walks both ways in time.
    ours = wardrobe(wet=0.5, glow=1.25, dim=0.85)

    def walker(name, at, lands, yaw, pace, size=1.0, cuts=2):
        me = Puppet(name, lambda p, f: Matrix(), cuts=cuts, look=ours)
        way, round_ = Vector((math.sin(math.radians(yaw)), -math.cos(math.radians(yaw)), 0)), gait(me, size)
        speed = pace * round_ / (me.clips["walk"][0] * 24)

        def act(p, f):
            me.play(p, "walk", (f - lands) * speed / round_)
            return Matrix.Translation(Vector(at) + way * speed * (f - lands)) @ stood(yaw=yaw, size=size) @ Matrix.Translation(foot)
        p = Pose(me.pose.bones)
        me.play(p, "walk", 0.0)
        down = p.world("FootL") @ Vector(p.bones.pivot["FootL"])
        foot = Vector((-down.x, -down.y, 0))
        me.act = act
        return me
    lead = walker("Trooper", puddle, 52, 74, 1.55, cuts=3)
    walker("Gunner", (-1.25, 2.66, 0), 49, 72, 1.6)
    walker("Hazmat", (-1.95, 3.60, 0), 56, 70, 1.6)
    walker("Mech", (-0.62, 5.30, 0), 47, 66, 1.6, size=1.35)
    splash(puddle, 52, seed=3)

    lamp((2.2, 13.0, 3.6), (-0.5, 1.8, 0.4), 1.6, 5200, SODIUM, floor=False)
    lamp((2.2, 12.0, 3.4), (-0.5, 1.2, 0.0), 2.0, 2600, SODIUM).visible_glossy = False
    lamp((-3.0, 6.0, 4.0), (-0.3, 2.0, 0.5), 1.4, 240, (0.14, 0.62, 0.80), floor=False)
    lamp((-0.4, -2.0, 2.2), (-0.2, 2.2, 0.5), 2.0, 26, (0.25, 0.55, 0.80), floor=False)
    rain_down((-3.0, 0.5, 0.0), (3.0, 7.0, 3.2), 90, 0.75, 0.0022, strength=0.8, colour=(1.0, 0.70, 0.42))


# MARK: 3. So many of them

def so_many():
    """68-96. Across the water: five, a dozen, forty. And then what they belong to."""
    glow = toward(0.0, 0.30)
    rk.set_sky(stops=((0.0, (0.0012, 0.0008, 0.0014)), (0.50, (0.0060, 0.0020, 0.0032)), (0.80, (0.0040, 0.0014, 0.0030)), (1.4, (0.0010, 0.0008, 0.0018))),
               glows=((*glow, 0.36, 0.46, (0.085, 0.0075, 0.0085), 0.45), (0.5, 0.55, 0.9, 0.12, (0.030, 0.0035, 0.0050), 0.5)), density=0.030, start=9.0, fill=(0.20, 0.10, 0.16), light=0.02, seed=7.0)
    s = Shape(3)
    s.box(1500, 800, 17, "dark", bevel=1.2)
    for i in range(-24, 25):
        with s.at(30 * i, -402, 2):
            s.box(9, 5, 13, "dark", bevel=0.8)
    rk.put(rk.mesh_of(s, wardrobe(dim=0.35, wet=0.6), 1, "Quay"), (0, 7.0 + 8.0, 0))
    ripple = []

    def water(n):
        at = n.add("NewGeometry", out="Position")
        swell = n.add("TexNoise", {"Vector": n.add("Mapping", {"Vector": at, "Scale": (0.9, 3.2, 1.0)}), "Scale": 2.6, "Detail": 3.0, "W": 0.0}, noise_dimensions="4D")
        ripple.append(swell.node.inputs["W"])
        bump = n.add("Bump", {"Strength": 0.35, "Distance": 0.05, "Height": swell})
        return n.add("BsdfPrincipled", {"Base Color": (0.0015, 0.0030, 0.0040, 1), "Roughness": 0.05, "Normal": bump})
    me = bpy.data.meshes.new("Water")
    me.from_pydata([(-30, -1, 0), (30, -1, 0), (30, 9, 0), (-30, 9, 0)], [], [(0, 1, 2, 3)])
    me.materials.append(material("Water", water))
    link("Water", me)

    @each
    def drift(f):
        ripple[0].default_value = 0.035 * f

    foes = wardrobe(side=RED, dim=0.30, glow=1.4)
    one_by_one(foes[1])
    one_by_one(foes[2])
    rng = random.Random(5)
    top = 0.34
    names = ("Scrapper", "Gunbot", "Trooper", "Hazmat")

    def lit(thing, start):
        """Its eyes: on with a jump, then steady."""
        mine = [o for t, o in thing.objects.items()]
        each(lambda f: shine(mine, track(f, (start - 0.5, 0.0), (start + 0.5, 1.9, "linear"), (start + 3.5, 1.0))))
    for i, x in enumerate((0.0, -1.15, 1.2, -2.35, 2.3)):
        thing = still(("Scrapper", "Gunbot", "Trooper", "Scrapper", "Gunbot")[i], (x, 7.55 + 0.12 * (i % 2), top), yaw=-6 * x, size=1.15 if i in (0, 3) else 1.0, clip="idle", t=0.13 * i, cuts=2, look=foes)
        lit(thing, 71 + 0.7 * i)
    for j, (y, n, wide, start) in enumerate(((8.7, 12, 9.4, 75.5), (9.9, 14, 11.6, 79.5), (11.1, 15, 13.2, 81.0), (12.4, 11, 13.8, 82.5))):
        for i in range(n):
            x = (i / (n - 1) - 0.5) * wide + rng.uniform(-0.18, 0.18)
            if j == 3 and abs(x) < 2.6:
                continue
            thing = still(rng.choice(names), (x, y + rng.uniform(-0.2, 0.2), top), yaw=-5 * x + rng.uniform(-10, 10), size=rng.uniform(0.95, 1.2), clip="idle", t=rng.random(), cuts=1, look=foes)
            lit(thing, start + 0.42 * abs(x) + rng.uniform(-0.4, 0.4))

    def bow(f):
        return track(f, (81, 1.0), (84, 1.12), (91.5, -0.10, "out"), (95, 0.0))

    def act(p, f):
        boss.play(p, "idle", 0.05)
        k = bow(f)
        nudge(p, "Chest", pitch=20 * k, roll=-3 * k)
        bend(p, "Head", pitch=26 * bow(f - 1.0) - 6, yaw=-8 + 8 * (1 - k))
        bend(p, "Jaw", pitch=track(f, (91, 0), (95, 13, "out")))
        return stood((0.0, 13.2, top), yaw=0, size=4.3)
    boss = Puppet("Overlord", act, cuts=3, look=foes)
    head = [boss.objects[t] for t in ("Head", "Jaw") if t in boss.objects]
    each(lambda f: (shine([o for t, o in boss.objects.items() if t not in ("Head", "Jaw")], track(f, (83, 0.0), (90, 0.35))),
                    shine(head, track(f, (89.5, 0.0), (90.5, 2.4, "linear"), (95, 1.3)))))
    dimmer(lamp((0.0, 24, 7.0), (0, 10, 2.2), 7.0, 1, (1.0, 0.07, 0.05), floor=False), lambda f: 5200 * track(f, (74, 0.0), (90, 1.0)))
    dimmer(lamp((-9, 17, 6.0), (0, 11, 1.8), 2.0, 1, (0.45, 0.10, 0.60), floor=False), lambda f: 900 * track(f, (70, 0.0), (86, 1.0)))
    Camera(lambda f: ((0.0, 0.0, 0.62), Vector((0.0, 0.0, 0.62)) + Vector((0, 10, 10 * math.tan(math.radians(track(f, (72, 0.6), (94, 12.0)))))), 0.0), 50,
           lambda f: (0, track(f, (80, 7.6), (90, 12.6)), 1), 2.0)


# MARK: 4. The charge

SLOW = (111, 118)           # time all but stops between these two
CLOCK = []


def clock(f):
    """The film's frame to the fight's own time: seven frames in the middle hardly pass."""
    if not CLOCK:
        a, b = SLOW
        now = a - 1.0
        for i in range(2000):
            x = a - 1 + i / 40
            CLOCK.append(now)
            now += track(x, (a - 1, 1.0), (a, 0.07, "linear"), (b - 0.6, 0.07), (b + 0.4, 1.15, "linear"), (b + 3, 1.0)) / 40
    x = (f - SLOW[0] + 1) * 40
    if x <= 0:
        return float(f)
    i = int(x)
    return CLOCK[i] + (CLOCK[i + 1] - CLOCK[i]) * (x - i)


def film_time(now):
    """The other way round."""
    if now <= SLOW[0] - 1:
        return now
    clock(0)
    i = next(i for i, c in enumerate(CLOCK) if c >= now)
    return SLOW[0] - 1 + i / 40


def moon(at, r, veil=0.35):
    """Big, orange, and half behind the city's haze."""
    def look(s):
        here = s.add("TexCoord", out="Object")
        z = s.add("SeparateXYZ", {0: here}, out=2)
        seas = s.span(s.noise(here, 1.5, 5), 0.42, 0.64)
        face = s.mix(1.0, s.mix(seas, (1.0, 0.50, 0.21), (0.60, 0.22, 0.10)), s.mix(s.span(z, -1.0, 0.6), (0.85, 0.42, 0.50), (1.0, 1.0, 1.0)), "MULTIPLY")
        cloud = s.noise(here, 2.2, 6, stretch=(0.55, 1.0, 3.2))
        f = s.span(s.math("ADD", z, s.math("MULTIPLY", s.math("SUBTRACT", cloud, 0.5), 2.4)), 0.45, -1.15, 0.04, veil + 0.55)
        return s.add("MixShader", {0: f, 1: s.add("Emission", {"Color": face, "Strength": 1.9}), 2: s.add("Emission", {"Color": rc.AIR.colour(s), "Strength": 1.0})})
    return ball(at, r, material("Moon", look), n=96)


def shots_from(muzzle, frames, seed, size=0.30, rgb=(1.0, 0.30, 0.16)):
    """A muzzle flash at each of these frames, two moments long. muzzle(f): (where, which way)."""
    for i, f0 in enumerate(frames):
        for j, big in ((0, 1.0), (1, 0.55)):
            def make():
                at, way = muzzle(f0 + j)
                rc.flash(at, way, size * big, seed=seed + i, rgb=rgb, strength=22.0)
                glint(Vector(at) + Vector(way) * 0.12, 9 * big, rgb, 0.06)
            cue(lambda f, a=clock(f0) + j - 0.02: a <= clock(f) < a + 1, *made_by(make))


def charge():
    """97-132. Over the bridge at the Heights. One of them doesn't stop at the edge."""
    import own_depths  # noqa: F401  (its paints)
    ahead = toward(-0.04, 0.46)
    rk.set_sky(stops=((0.0, (0.010, 0.006, 0.034)), (0.40, (0.050, 0.016, 0.120)), (0.55, (0.055, 0.030, 0.165)), (0.95, (0.022, 0.018, 0.110)), (1.7, (0.004, 0.006, 0.036))),
               glows=((*ahead, 0.44, 0.62, (0.62, 0.17, 0.12), 0.35), (0.6, 0.50, 0.8, 0.14, (0.34, 0.050, 0.32), 0.5)), density=0.0120, start=9.0, fill=(0.24, 0.20, 0.55), light=0.16, seed=23.0)
    moon((-13, 330, 152), 80)
    towers = [(3, -46, 66, 44, 10), (1, -33, 84, 46, 30), (5, -25, 62, 27, 0), (2, -17, 90, 44, 20), (4, -10, 110, 41, 30), (1, -3.5, 96, 33, 20), (3, 4, 120, 40, 40), (5, 9, 100, 28, 0), (2, 16, 130, 44, 10),
              (4, 24, 120, 36, 0), (1, 33, 96, 38, 0), (3, 40, 80, 40, 10), (2, 47, 70, 46, 30), (5, 30, 56, 22, 0), (4, -38, 48, 24, 0)]
    rk.skyline([(which, x, y, tall, yaw, -17 - 0.05 * y) for which, x, y, tall, yaw in towers], dim=0.30, neon=1.35)
    rk.traffic([((0.10, 0.36, 78), (1.02, 0.42, 104), 36, hot(ICE, 7.0, "Head lights")), ((0.98, 0.30, 66), (0.05, 0.45, 118), 36, hot(((0.5, 0.0, 0.12), (1.0, 0.05, 0.30), (1.0, 0.50, 0.55)), 9.0, "Tail lights"))])
    edge = 2.75
    metal = wardrobe(wet=0.25, glow=1.2, neon=0.8)
    n = 6
    rk.put(rk.mesh_of(rk.span_bridge(n), metal, 1, "Bridge"), (0.0, edge, 0.0), 90)
    rk.put(rk.mesh_of(rk.pier(4, 1), metal, 1, "Pier"), (0.0, edge + 57 * n * K, 0.0), 90)
    deck = 0.021
    foes = wardrobe(side=RED, wet=0.2, dim=0.80, glow=1.3)

    # The one that jumps. Its own time is clock(f).
    size, jump = 1.2, 104.8

    def crouch(p):
        hero.play(p, "rise", 0.08)
        nudge(p, "Jaw", pitch=10)
        nudge(p, "ArmR", pitch=40, roll=20)
        nudge(p, "ArmL", pitch=46, roll=-16)

    def stretch(p):
        hero.play(p, "fly", 0.10)
        nudge(p, "Chest", pitch=14, yaw=-10)
        nudge(p, "Jaw", pitch=16)
        nudge(p, "ArmR", pitch=40, roll=16)
        nudge(p, "ArmL", pitch=-96, roll=-10)
        nudge(p, "ThighL", pitch=-52)
        nudge(p, "ShinL", pitch=46)
        nudge(p, "ThighR", pitch=56, roll=6)
        nudge(p, "ShinR", pitch=6)

    def hang(p):
        hero.play(p, "fly", 0.10)
        nudge(p, "Chest", pitch=-10, yaw=-16)
        nudge(p, "Jaw", pitch=28)
        nudge(p, "ArmR", pitch=-58, roll=34, yaw=6)
        nudge(p, "ForearmR", pitch=-30, yaw=10)
        nudge(p, "ArmL", pitch=-70, roll=-40, yaw=-10)
        nudge(p, "ForearmL", pitch=-18, roll=-20)
        nudge(p, "ThighL", pitch=-34, roll=-10)
        nudge(p, "ShinL", pitch=70)
        nudge(p, "ThighR", pitch=34, roll=14)
        nudge(p, "ShinR", pitch=34)

    def strike(p):
        hero.play(p, "fly", 0.10)
        nudge(p, "Chest", pitch=26, yaw=24)
        nudge(p, "Jaw", pitch=30)
        nudge(p, "ArmR", pitch=-24, roll=-14, yaw=20)
        nudge(p, "ForearmR", pitch=20, yaw=20)
        nudge(p, "ArmL", pitch=34, roll=-34)
        nudge(p, "ThighL", pitch=10, roll=-12)
        nudge(p, "ShinL", pitch=60)
        nudge(p, "ThighR", pitch=44, roll=12)
        nudge(p, "ShinR", pitch=50)
    hero = Puppet("Scrapper", lambda p, f: Matrix(), cuts=4, look=wardrobe(side=RED, wet=0.2, dim=0.9, glow=1.4, size=size))
    leap = Take(hero.pose.bones, ((jump - 1.6, crouch), (jump + 0.9, stretch, "out"), (jump + 5.6, hang), (jump + 8.6, hang), (jump + 11.0, strike, "in")), late={"ArmL": 0.5, "ArmR": 0.7, "Jaw": 0.3, "ShinL": 0.4, "ShinR": 0.4})
    middle = Vector((0, 0, 24))
    tall = 24 * K * size

    def path(x):
        y = track(x, (jump - 11.2, edge + 1.62), (jump - 1.2, edge + 0.12, "linear"), (jump, edge + 0.02), (jump + 5.8, 1.74, "linear"), (jump + 11.0, -0.60, "in"))
        z = track(x, (jump - 3.2, tall), (jump - 1.4, tall - 0.13), (jump, tall + 0.05, "in"), (jump + 5.8, 1.04, "out"), (jump + 11.0, 0.66, "in"))
        return Vector((track(x, (jump - 6, -0.14), (jump + 9, 0.12)), y, deck + z))

    def leaps(p, f):
        x = clock(f)
        if x < jump - 1.6:
            hero.play(p, "walk", (x - 97) * 0.15 / gait(hero, size) + 0.2)
            nudge(p, "Chest", pitch=10)
            nudge(p, "Jaw", pitch=14)
            nudge(p, "ArmR", pitch=-34, roll=20)
            if x > jump - 3.4:
                q = Pose(p.bones)
                leap.into(q, jump - 1.6)
                mixed(p, q, smooth((x - jump + 3.4) / 1.8))
        else:
            leap.into(p, x)
        bend(p, "Blade", pitch=x * 97)
        lean = track(x, (jump - 1.4, 0), (jump + 1.0, 10, "out"), (jump + 6, -4), (jump + 11, 22, "in"))
        roll = track(x, (jump - 1, 0), (jump + 6, -13), (jump + 11, -24))
        turn = track(x, (jump - 4, 3), (jump + 6, -9), (jump + 11, 16))
        return stood(path(x), yaw=turn, pitch=lean, roll=roll, size=size, pivot=middle)
    hero.act = leaps

    # What comes off the saw.
    rng, spray = random.Random(6), Sprays(fall=0.004, drag=0.10, width=0.0052, shortest=0.011)
    for i in range(620):
        when = 97 + (jump + 12 - 97) * i / 620
        saw = hero.now(film_time(when), "Blade", (-16.9, -14.0, 4.0))
        way = Vector((rng.gauss(-0.35, 0.5), rng.gauss(0.55, 0.45), rng.gauss(0.35, 0.5))).normalized()
        spray.add(when, saw, way * rng.uniform(0.03, 0.125), rng.uniform(4, 13), rng.uniform(0.5, 1.0), rng.uniform(0.6, 1.5))
    streaks("Sparks", hot(), lambda f: spray.items(clock(f), max(0.02, clock(f + 0.25) - clock(f - 0.25))))
    heat = glint((0, 0, 0), 5, (1.0, 0.5, 0.15), 0.05)
    moves([heat], lambda f: [Matrix.Translation(hero.now(f, "Blade", (-15.0, -17.0, 9.0)))])

    # Those behind it: they run and shoot, and one of them has had enough at frame 121.
    hit = clock(121)

    def runner(name, x, y, pace, off, turn=0.0, shoots=(), size=1.0, cuts=2):
        me = Puppet(name, lambda p, f: Matrix(), cuts=cuts, look=foes)
        round_ = gait(me, size)
        speed, long = pace * round_ / (me.clips["walk"][0] * 24), me.clips["attack"][0] * 24

        def act(p, f):
            now = clock(f)
            me.play(p, "walk", (now - 97) * speed / round_ + off)
            for at in shoots:
                if at - 3 <= f <= at + 7:
                    q = Pose(p.bones)
                    me.play(q, "attack", max(0.0, now - clock(at)) / long)
                    mixed(p, q, track(f, (at - 3, 0), (at - 0.5, 1), (at + 5, 1), (at + 7, 0)), *[b for b in p.bones.order if not b.startswith(("Thigh", "Shin", "Foot", "Hips", "root"))])
            return stood((x, y - speed * (now - 97), deck), yaw=turn, size=size)
        me.act = act

        def muzzle(f):
            if name != "Gunbot":
                return me.now(f, "Gun") + Vector((0, -0.30, 0)), Vector((0, -1, 0))
            a, b = (me.now(f, "ForearmR", (-8.0, y_, 19.0)) for y_ in (-13.0, -20.8))
            return b, (b - a).normalized()
        shots_from(muzzle, shoots, seed=int(10 * y), size=0.26)
        return me
    runner("Gunbot", 0.24, edge + 2.75, 1.3, 0.3, 4, shoots=(99, 110.6, 122, 128))
    runner("Trooper", -0.24, edge + 3.55, 1.4, 0.7, -4, shoots=(103, 119, 126))
    runner("Gunbot", 0.12, edge + 4.60, 1.4, 0.1, 0, shoots=(105, 121))
    runner("Scrapper", -0.22, edge + 5.30, 0.8, 0.5, 0, size=1.15)
    runner("Hazmat", 0.22, edge + 6.10, 1.4, 0.2, 0)

    def folds(p, f):
        now = clock(f)
        speed = 1.3 * gait(victim) / 12
        if now < hit:
            victim.play(p, "walk", (now - 97) * speed / gait(victim))
        else:
            victim.play(p, "die", min(1.0, (now - hit) * 1.45 / 26.4 + 0.01))
            nudge(p, "Chest", pitch=-26 * jolt(now - hit, 0, 0.35, 0.05), yaw=20 * jolt(now - hit, 0, 0.3, 0.05))
        back = track(now, (hit, 0.0), (hit + 5, 0.34, "out"))
        return stood((-0.17, edge + 0.85 + speed * (hit - min(now, hit)) + back, deck), yaw=-3, size=1.0)
    victim = Puppet("Gunbot", folds, cuts=3, look=foes)
    chest = victim.now(121, "Chest", (0, -4, 24))
    burst, rng = Sprays(fall=0.006, drag=0.10, width=0.006, shortest=0.012), random.Random(9)
    for _ in range(90):
        way = rc.cone(rng, (0.1, -0.9, 0.55), 75)
        burst.add(hit - 0.3, chest, way * rng.uniform(0.02, 0.13), rng.uniform(4, 12), rng.uniform(0.6, 1.0), rng.uniform(0.7, 1.6))
    streaks("Burst", hot(), lambda f: burst.items(clock(f)))
    dimmer(glint(chest + Vector((0, -0.14, 0.05)), 1, (1.0, 0.55, 0.2), 0.05), lambda f: 16 * track(f, (120, 0), (121, 1, "linear"), (125, 0)))
    ours = hot(ICE, 26.0, "Shot")
    runs = [(119, Vector((0.55, -0.6, 0.55)), chest, 0.0), (117, Vector((-0.7, -0.6, 0.35)), Vector((0.1, 8, 0.9)), 0), (123, Vector((0.7, -0.6, 0.3)), Vector((0.3, 9, 0.7)), 0), (126, Vector((-0.6, -0.5, 0.6)), Vector((-0.2, 9, 0.5)), 0)]

    def tracers(f):
        out = []
        for f0, a, b, _ in runs:
            k = (f - f0) * 1.55 / (b - a).length
            if 0 <= k < 1:
                way = (b - a).normalized()
                at = a + (b - a) * k
                out.append(([at, at + way * 0.32, at + way * 0.64], 0.011, 1.0))
        return out
    streaks("Shots", ours, tracers)

    for far, thick, low, tall_, seed in ((12.0, 0.30, -1.8, 1.9, 2.0), (22.0, 0.42, -3.0, 3.4, 5.0), (40.0, 0.45, -5.0, 6.0, 9.0), (75.0, 0.5, -8.0, 11.0, 13.0)):
        rk.mist(far, tall_, thick, seed, low)
    lamp((3.2, 22, 9.0), (0, 2.6, 0.8), 2.4, 6200, (1.0, 0.50, 0.25), floor=False)
    lamp((-3.4, 6.0, 4.6), (0, 2.4, 0.8), 1.6, 420, (0.40, 0.34, 1.0), floor=False)
    lamp((-1.8, -1.6, 2.6), (0, 2.2, 0.8), 1.4, 70, (0.78, 0.76, 1.0), floor=False)
    lamp((0.8, 0.9, -2.4), (0, 2.2, 0.8), 1.6, 90, (0.95, 0.14, 0.75), floor=False)
    Camera(lambda f: (between((0.36, -0.10, 0.20), (0.02, 0.45, 0.29), track(f, (94, 0.0), (134, 1.0))), between((0.10, 3.0, 0.90), (0.0, 3.4, 0.92), track(f, (94, 0.0), (134, 1.0))), 2.0),
           30, lambda f: between(hero.now(f, "Chest"), (0, edge + 1.2, 0.5), track(f, (118, 0), (121, 1))), 1.4)


# MARK: 5 and 6. The hand

# finger: (its knuckle, how long its bones are, how thick at its root and at its tip), in widths of the palm, the hand lying palm down
# with its fingers along +y and its thumb at -x
FINGERS = {"index": ((-0.36, 1.04), (0.48, 0.30, 0.22), 0.140, 0.105), "middle": ((-0.10, 1.12), (0.53, 0.34, 0.24), 0.145, 0.108),
           "ring": ((0.16, 1.08), (0.49, 0.32, 0.23), 0.137, 0.102), "pinky": ((0.39, 0.94), (0.38, 0.24, 0.20), 0.118, 0.090),
           "thumb": ((-0.30, 0.26), (0.50, 0.40, 0.34), 0.185, 0.118)}
PALM = ((-0.24, 0.92, 0.24, 0.24, 0.86, 0.22), (-0.22, 0.88, 0.25, -0.10, 0.18, 0.30), (0.24, 0.84, 0.23, 0.12, 0.18, 0.28), (0.0, 0.85, 0.26, 0.0, 0.2, 0.34),
        (0.0, 0.12, 0.31, 0.0, -0.5, 0.27), (0.0, -0.5, 0.27, 0.04, -1.6, 0.36), (0.04, -1.6, 0.36, 0.08, -4.4, 0.52))
# how its fingers point: the first bone against the hand (degrees, + toward the thumb), each other against the one before
OPEN = {"index": (9, -3, -2), "middle": (1, -2, 0), "ring": (-8, 1, 2), "pinky": (-20, 4, 4), "thumb": (52, -14, -8)}
COCKED = {"index": (40, 62, 66), "middle": (0, -3, 0), "ring": (-12, 1, 2), "pinky": (-27, 4, 4), "thumb": (52, -22, -30)}
FLICKED = {"index": (4, -3, -4), "middle": (-5, -3, 0), "ring": (-16, 1, 2), "pinky": (-31, 4, 4), "thumb": (44, -16, -10)}


def rod(name, r, r2, long):
    """A round-ended bar along +Y."""
    import bmesh
    bm = bmesh.new()
    rings, n = [], 20
    for k in range(9):
        a = math.pi / 2 * (1 - k / 8)
        rings.append((-r * math.sin(a), r * math.cos(a)))
    for k in range(9):
        a = math.pi / 2 * k / 8
        rings.append((long + r2 * math.sin(a), r2 * math.cos(a)))
    rows = [[bm.verts.new((w * math.cos(2 * math.pi * i / n), y, w * math.sin(2 * math.pi * i / n))) for i in range(n)] for y, w in rings]
    for a, b in zip(rows, rows[1:]):
        for i in range(n):
            bm.faces.new((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]))
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return me


class Hand:
    """Yours. Only its shadow is ever seen. where(f): (x, y) of the wrist's shadow on the floor and which way the hand points (degrees,
    0 for +x). pose(f): how the fingers point. sun: which way the light comes from. high: how far up it is."""

    def __init__(self, where, pose, sun, size=1.9, high=6.0):
        self.where, self.pose, self.size = where, pose, size
        self.lift = Vector(sun) / sun[2] * high
        self.bits = []
        for i, (x, y, r, x2, y2, r2) in enumerate(PALM):
            self.bits.append(link(f"Palm{i}", rod("Palm", r, r2, math.hypot(x2 - x, y2 - y))))
        for name, (_, bones, thick, thin) in FINGERS.items():
            whole = sum(bones)
            for j, bone in enumerate(bones):
                a, b = (thick + (thin - thick) * k / whole for k in (sum(bones[:j]), sum(bones[:j + 1])))
                self.bits.append(link(f"{name}{j}", rod(name, a, b, bone)))
        for o in self.bits:
            o.visible_camera = o.visible_glossy = o.visible_diffuse = o.visible_transmission = False
        moves(self.bits, self.matrices)

    def frame(self, f):
        x, y, turn = self.where(f)
        return Matrix.Translation(Vector((x, y, 0)) + self.lift) @ Matrix.Rotation(math.radians(turn - 90), 4, "Z") @ Matrix.Scale(self.size, 4)

    def matrices(self, f):
        m, pose = self.frame(f), self.pose(f)
        out = [m @ Matrix.Translation((x, y, 0)) @ Matrix.Rotation(math.atan2(y2 - y, x2 - x) - math.pi / 2, 4, "Z") for x, y, _, x2, y2, _ in PALM]
        for name, (at, bones, _, _) in FINGERS.items():
            here, way = Vector((*at, 0)), 90.0
            for bone, turn in zip(bones, pose[name]):
                way += turn
                out.append(m @ Matrix.Translation(here) @ Matrix.Rotation(math.radians(way - 90), 4, "Z"))
                here = here + Vector((math.cos(math.radians(way)), math.sin(math.radians(way)), 0)) * bone
        return out

    def tip(self, f, finger="index"):
        """Where a fingertip's shadow falls."""
        at, bones, _, _ = FINGERS[finger]
        here, way = Vector((*at, 0)), 90.0
        for bone, turn in zip(bones, self.pose(f)[finger]):
            way += turn
            here = here + Vector((math.cos(math.radians(way)), math.sin(math.radians(way)), 0)) * bone
        p = self.frame(f) @ here - self.lift
        return Vector((p.x, p.y, 0))


def fingers(a, b, k):
    return {name: tuple(x + (y - x) * k for x, y in zip(a[name], b[name])) for name in a}


SUN = Vector((-0.42, 0.52, 1.0)).normalized()         # where the moon stands in shots 5 and 6
ROW = ((-2.15, 0.22, 8), (-1.08, -0.12, -6), (0.02, 0.0, 2), (1.10, 0.20, -9), (2.18, -0.16, 5))     # where they stop: x, y, which way they face


def pad():
    """The landing deck at the Heights by moonlight, where the charge comes to a stop."""
    import own_arena
    rk.set_sky(stops=((0.0, (0.008, 0.006, 0.030)), (0.40, (0.045, 0.016, 0.115)), (0.55, (0.050, 0.030, 0.165)), (1.0, (0.012, 0.014, 0.090))),
               glows=((0.4, 0.62, 0.5, 0.4, (0.50, 0.16, 0.12), 0.4),), density=0.010, start=9.0, fill=(0.26, 0.20, 0.60), light=0.42, seed=23.0)
    s = own_arena.Deck(11)
    with s.at(0, -204, -3):
        s.box(760, 352, 1, "pit", bevel=0)
    own_arena.landing(s)
    dry = rk.rained_on(((-2.6, -1.9, 1.1, 0.40, 0.9), (2.7, -1.5, 1.0, 0.36, 0.9), (0.6, 2.6, 1.6, 0.6, 1.0), (-3.2, 2.4, 1.2, 0.6, 0.9)), 1.1)
    deck = rk.mesh_of(s, [dry] * 8, 1, "Deck")
    for yaw in (0, 180):
        rk.put(deck, (0, 196 * K, 0), yaw)
    data = bpy.data.lights.new("Moon", "SUN")
    data.energy, data.color, data.angle = 7.5, (1.0, 0.60, 0.36), math.radians(2.4)
    o = bpy.data.objects.new("Moon", data)
    bpy.context.scene.collection.objects.link(o)
    o.rotation_euler = (-SUN).to_track_quat("-Z", "Y").to_euler()
    lamp((3.6, -3.4, 3.4), (0, 0, 0.4), 2.4, 90, (0.45, 0.42, 1.0))
    lamp((-3.6, 3.6, 1.4), (0, 0, 0.5), 1.0, 90, (0.95, 0.16, 0.70), floor=False)


def stare(p, me, place, at, k, wide):
    """A Gunbot looks up at something: k of the way there, its lids wide open."""
    nudge(p, "Neck", pitch=-10 * k)
    nudge(p, "Chest", pitch=-9 * k)
    gaze(p, "Head", place.inverted() @ Vector(at), max(0.0, k))
    bend(p, "LidT", pitch=-27 * wide)
    bend(p, "LidB", pitch=21 * wide)


def above():
    """133-161. They stop. It gets dark, and one after the other they look up."""
    pad()
    foes = wardrobe(side=RED, wet=0.1, dim=1.0, glow=1.2)
    first = {0: 142.0, 1: 144.5, 2: 147.0, 3: 149.0, 4: 151.0}       # when each looks up
    poses = (("walk", 0.12), ("attack", 0.55), ("walk", 0.62), ("attack", 0.62), ("walk", 0.30))
    drops, lands = 152.0, 156.5
    you = Vector((0.0, -2.6, 4.6))

    def bot(i):
        x, y, yaw = ROW[i]
        clip, t = poses[i]
        start = first[i]

        def act(p, f):
            stop = track(f, (133, 0.055), (136.5, 0.0, "out"))          # the last of the running goes out of them
            me.play(p, clip, t - stop if clip == "walk" else t)
            place = stood((x, y + 0.55 * stop, 0), yaw=yaw)
            k = track(f, (start, 0), (start + 1.2, -0.12), (start + 5.0, 1.0, "back"), (170, 1.04))
            wide = track(f, (start + 1.5, 0), (start + 4.5, 1.15, "out"), (start + 7, 0.95))
            stare(p, me, place, you + Vector((0.25 * x, 0, 0)), k, wide)
            bend(p, "Eye", grow=(1 - 0.16 * wide,) * 3)
            bend(p, "Whip", pitch=9 * jolt(f, start + 4, 0.16, 0.14) * (f > start + 4))
            sag = track(f, (start + 3, 0), (start + 9, 1))
            if i != 3:
                nudge(p, "ArmR", pitch=16 * sag)
            elif f > drops:                                             # its gun goes: down, a bounce, and still
                loose = f - drops
                fall = track(f, (drops, 0.0), (lands, 1.0, "in"))
                hop = 1.7 * hump(f, lands, lands + 3.6) + 0.5 * hump(f, lands + 3.6, lands + 5.4)
                at = Vector((-8.6 - 0.35 * loose, -6.0 - 0.5 * min(loose, 7), 21.0 * (1 - fall) + 2.6 + hop))
                tip = track(f, (drops, 10), (lands, 64, "in"), (lands + 3.6, 96), (lands + 6, 90))
                put_bone(p, "ForearmR", Matrix.Translation(at) @ turned(track(f, (drops, 6), (lands, 34), (lands + 3.6, -6), (lands + 6, 0)), tip, track(f, (drops, 14), (lands + 6, 42, "out")))
                         @ Matrix.Translation((8.0, 6.0, -19.0)))
                nudge(p, "ArmR", pitch=-14 * jolt(f, drops, 0.25, 0.12), roll=10 * jolt(f, drops, 0.2, 0.12))
            return place
        me = Puppet("Gunbot", act, cuts=3, look=foes)
        return me
    row = [bot(i) for i in range(len(ROW))]
    hand = Hand(reach_over, lambda f: fingers(OPEN, COCKED, track(f, (155, 0), (160.5, 1))), SUN)
    print("TIP", [tuple(round(c, 2) for c in hand.tip(f)[:2]) for f in (150, 156, 161)])
    Camera(lambda f: (between((0.62, -4.0, 0.92), (0.16, -3.55, 3.05), track(f, (134, 0), (160, 1))), between((0.0, 0.0, 0.50), (0.0, 0.10, 0.34), track(f, (134, 0), (160, 1))), 0.0),
           34, lambda f: row[2].now(f, "Head"), 2.8)


def reach_over(f):
    """The wrist's shadow: in from the left over the row, a stop, and back a little to take aim."""
    x = track(f, (133, -9.6), (152, -3.45, "out"), (156, -3.30), (161, -3.05))
    y = track(f, (133, 0.55), (152, 0.10), (161, -0.55))
    return x, y, track(f, (133, 4), (152, -3), (161, -2))


def flick():
    """162-190. And that is that for one of them."""
    pad()
    foes = wardrobe(side=RED, wet=0.1, dim=1.0, glow=1.2)
    snap, smack = 165, 178
    you = Vector((0.0, -2.6, 4.6))
    eye, aim = Vector((0.10, -2.75, 2.35)), Vector((0.02, 0.10, 0.36))

    def shake(f):
        k = max(0.0, 1 - (f - smack) / 3.0) if f >= smack - 0.01 else 0.0
        return k * math.sin(4.6 * (f - smack) + 1.2), k * math.cos(5.3 * (f - smack))

    def path(f):
        a, b = shake(f)
        way = (aim - eye).normalized()
        return eye - way * (0.05 * a), aim + Vector((0.09 * b, 0, 0.12 * a)), 2.2 * b
    lens = Camera(path, 36, lambda f: star.now(f, "Head") if f < smack else glass @ Vector((0, 3, 0)), 2.6, at=162)
    # The pane it ends up on, in the robot's own axes and millimetres: x to the right, z up, y away from us.
    pane = 0.345
    glass = lens.matrix(162) @ Matrix.Translation((0.012, 0.012, -pane)) @ Matrix.Rotation(math.radians(-90), 4, "X") @ Matrix.Scale(K, 4)
    x0, y0, yaw0 = ROW[2]
    start = stood((x0, y0, 0), yaw=yaw0, pivot=(0, 0, 0))
    neck, face = Vector((0, -0.4, 35.1)), Vector((0, -9.9, 38.2))
    first = glass.inverted() @ start          # where it stands, seen from the pane

    def flying(p, f):
        """Off its feet: everything it has goes everywhere."""
        x = f - snap
        star.play(p, "fly", x / 9.0)
        nudge(p, "ArmL", pitch=34 * wave(x, 0.17, 0.1), roll=-22 * wave(x, 0.21))
        nudge(p, "ArmR", pitch=30 * wave(x, 0.19, 0.4), roll=24 * wave(x, 0.16, 0.2))
        nudge(p, "ThighL", pitch=26 * wave(x, 0.18, 0.3), roll=-14)
        nudge(p, "ThighR", pitch=-26 * wave(x, 0.18, 0.2), roll=14)
        bend(p, "LidT", pitch=-20)
        bend(p, "LidB", pitch=16)

    def splat(p, f):
        """Flat on the pane: mitt here, gun there, legs still on their way."""
        star.play(p, "fly", (smack - snap) / 9.0)
        late = track(f, (smack, 0), (smack + 3, 1, "out"))
        nudge(p, "ThighL", pitch=-30 + 40 * late, roll=-30)
        nudge(p, "ThighR", pitch=-20 + 34 * late, roll=34)
        nudge(p, "ShinL", pitch=20 * (1 - late))
        nudge(p, "ShinR", pitch=26 * (1 - late))

    def slide(f):
        """How far it has slid down the pane, mm: it sticks, it gives, it sticks, it goes."""
        return track(f, (183.5, 0.0), (185, 1.6), (186.2, 2.0), (187.4, 5.2), (188.2, 5.8), (191, 15.0, "in"))

    def act(p, f):
        if f < snap:
            star.play(p, "walk", 0.62)
            shiver = 0.6 + 0.4 * (f - 162) / 3
            stare(p, star, start, you, 1.04, 0.95 + 0.1 * shiver)
            bend(p, "Eye", grow=(0.80,) * 3)
            nudge(p, "Hips", roll=1.6 * shiver * math.sin(3.1 * f))
            nudge(p, "Head", yaw=2.2 * shiver * math.sin(3.4 * f))
            return start
        go = (f - snap) / (smack - snap)
        if f < smack:
            flying(p, f)
            q = Pose(p.bones)
            star.play(q, "walk", 0.62)
            mixed(p, q, track(f, (snap, 1.0), (snap + 1.4, 0.0, "out")))
            k = track(f, (snap, 0.0), (snap + 0.7, 0.035, "in"), (smack, 1.0, "linear"))
            here, turn, _ = first.decompose()
            end = Matrix.Rotation(math.radians(62), 4, "X").to_quaternion()
            spin = Matrix.Rotation(-2 * math.pi * k, 4, Vector((1.0, 0.18, 0.30)).normalized())
            middle = Vector((0, 0.6, 22.0))
            last = Matrix.Translation(-(end.to_matrix() @ (neck - middle))) @ Vector((0, 9.5, -3.0))
            at = (first @ middle).lerp(last, k) + Vector((-26 * math.sin(math.pi * k), 0, 16 * math.sin(math.pi * k)))
            place = glass @ Matrix.Translation(at) @ (spin @ slerped(turn, end, smooth(k)).to_matrix().to_4x4()) @ Matrix.Translation(-middle)
            gaze(p, "Head", place.inverted() @ eye, track(f, (smack - 5, 0.0), (smack - 0.5, 1.0)))
            return place
        splat(p, f)
        flat = track(f, (smack, 0.60), (smack + 1, 0.42, "out"), (smack + 3, 0.80), (smack + 5, 0.66), (smack + 7, 0.70))
        wide = 1 + 0.42 * (1 - flat)
        roll = 7 + track(f, (184, 0), (190, 9))
        head = Matrix.Translation((0, 0, -slide(f))) @ turned(0, roll, 0) @ Matrix.Diagonal((wide, flat, wide * 0.96, 1)) @ Matrix.Translation(-face)
        swing = track(f, (smack, 62), (smack + 2.4, 4, "in"), (smack + 4, 15, "out"), (smack + 6, 6), (190, 4))
        joint = p.spot("Head")
        body = Matrix.Translation(head @ neck) @ turned(swing, roll * 0.5, 0) @ Matrix.Translation(-joint)
        p.reach("ArmL", "ForearmL", "HandL", tuple(body.inverted() @ Vector((13.2, 2.2, 0.5 - 0.7 * slide(f)))), bend=(1, 0.6, -0.4))
        p.solve()
        p.goals.clear()
        nudge(p, "ArmR", pitch=-30, roll=30 * (1 - 0.4 * go))
        # The lids: shut on the blow, then as wide as they go.
        shut = track(f, (smack - 1, 0), (smack, 1, "linear"), (smack + 1, 1), (smack + 2.2, 0, "out"))
        open_ = track(f, (smack + 1, 0), (smack + 2.6, 1.25, "out"), (smack + 4, 1.0), (185, 1.0), (190, 0.72))
        put_bone(p, "Head", body.inverted() @ head)
        for lid, a, b in (("LidT", 26, -34), ("LidB", -24, 26)):
            bend(p, lid, pitch=a * shut + b * open_)
        look = track(f, (smack + 3.2, 0), (smack + 3.9, -15, "out"), (smack + 4.9, -15), (smack + 5.6, 13, "out"), (186, 13), (188, 0))
        bend(p, "Eye", yaw=look, pitch=track(f, (185, 0), (188, 13)), grow=(track(f, (smack + 1, 0.8), (smack + 2.6, 1.16, "back"), (smack + 4, 0.86), (190, 0.9)),) * 3)
        return glass @ body
    star = Puppet("Gunbot", lambda p, f: start, cuts=4, look=foes)
    star.act = act

    # The others watch it go.
    def bot(i):
        x, y, yaw = ROW[i]
        clip, t = {0: ("walk", 0.12), 1: ("attack", 0.55), 3: ("walk", 0.40), 4: ("walk", 0.30)}[i]

        def watch(p, f):
            me.play(p, clip, t)
            place = stood((x, y, 0), yaw=yaw)
            k = track(f, (snap + 1 + 0.4 * i, 0), (snap + 5 + 0.4 * i, 1, "back"))
            stare(p, me, place, between(you, (0.1, -2.2, 2.6), k), 1.0, 0.95 + 0.2 * k)
            bend(p, "Eye", grow=(0.84,) * 3)
            return place
        me = Puppet("Gunbot", watch, cuts=2, look=foes)
        return me
    for i in (0, 1, 3, 4):
        bot(i)

    def point(f):
        return fingers(COCKED, FLICKED, track(f, (snap - 1.0, 0.0), (snap - 0.4, -0.05), (snap + 0.9, 1.12, "in"), (snap + 4, 0.96), (snap + 7, 1.0)))

    def where(f):
        x, y, turn = reach_over(161)
        tense = 0.02 * math.sin(4.0 * f) * (f < snap)
        return x + tense + track(f, (snap - 1, 0.0), (snap + 1.5, 0.30, "out"), (snap + 14, 0.05)), y, turn + track(f, (snap - 1, 0), (snap + 2, -4, "out"), (snap + 14, 1))
    hand = Hand(where, point, SUN)
    print("TIP", [(f, tuple(round(c, 2) for c in hand.tip(f)[:2])) for f in (162, 164, 165, 166, 167, 170)])

    # What it leaves behind.
    rng, dust = random.Random(4), Sprays(fall=0.004, drag=0.14, width=0.008, shortest=0.016, floor=0.01)
    for _ in range(80):
        a = rng.uniform(0, 2 * math.pi)
        out = Vector((math.cos(a), math.sin(a), 0))
        dust.add(snap, Vector((x0, y0, 0.06)) + out * 0.1, out * rng.uniform(0.03, 0.12) + Vector((0, 0, rng.uniform(0.005, 0.07))), rng.uniform(4, 12), rng.uniform(0.4, 1.0), rng.uniform(0.6, 1.4))
    streaks("Kick", hot(), dust.items)
    return lambda f: track(f, (186, 1.0), (190, 0.0))


# MARK: Developing

def exposed(width, height, samples):
    """One frame as linear light, height x width x 3, from the top."""
    scene = bpy.context.scene
    r, c = scene.render, scene.cycles
    r.engine, c.device = "CYCLES", "CPU"
    r.resolution_x, r.resolution_y, r.resolution_percentage = width, height, 100
    r.use_motion_blur, r.motion_blur_shutter, r.motion_blur_position = True, 0.5, "CENTER"
    r.use_persistent_data = True
    c.samples, c.use_adaptive_sampling, c.adaptive_threshold, c.seed = samples, True, 0.02, 7
    c.use_denoising, c.denoiser, c.denoising_input_passes = True, "OPENIMAGEDENOISE", "RGB_ALBEDO_NORMAL"
    c.max_bounces, c.diffuse_bounces, c.glossy_bounces, c.transmission_bounces, c.volume_bounces, c.transparent_max_bounces = 5, 2, 3, 4, 0, 16
    c.sample_clamp_indirect, c.caustics_reflective, c.caustics_refractive, c.blur_glossy = 4.0, False, False, 0.8
    c.pixel_filter_type, c.filter_width = "BLACKMAN_HARRIS", 1.5
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, "light.exr")
        r.image_settings.file_format, r.image_settings.color_mode, r.image_settings.color_depth = "OPEN_EXR", "RGB", "16"
        r.filepath = path
        bpy.ops.render.render(write_still=True)
        image = bpy.data.images.load(path, check_existing=False)
        px = np.empty(width * height * 4, dtype=np.float32)
        image.pixels.foreach_get(px)
        bpy.data.images.remove(image)
    return px.reshape(height, width, 4)[::-1, :, :3].copy()


SHOTS = {1: wakes, 2: step_out, 3: so_many, 4: charge, 5: above, 6: flick}


def shoot(folder, shot, first, last, step, quality):
    start = time.time()
    rk.fresh(SIZE)
    MOVERS.clear()
    LIVE.clear()
    SHELF.clear()
    fade = SHOTS[shot]() or (lambda f: 1.0)
    rc.finish_lamps()
    key_all(*REEL[shot])
    print(f"BUILT shot {shot}, {len(bpy.data.objects)} things, {time.time() - start:.0f} s")
    width, samples = QUALITY[quality]
    place = os.path.join(folder, "out", f"shot{shot}") if quality == "final" else os.path.join(folder, "look", quality)
    for f in range(first, last + 1, step):
        start = time.time()
        for fn in LIVE:
            fn(f)
        bpy.context.scene.frame_set(f)
        img = exposed(width, width * SIZE[1] // SIZE[0], samples) * fade(f)
        took = time.time() - start
        rc.save(os.path.join(place, f"{f:04d}.jpg"), rc.shown(rk.graded(img, {}, vignette=0.34, vivid=1.18, lift=tuple(c * fade(f) for c in (0.0016, 0.0010, 0.0042)))), quality=95)
        print(f"FRAME {f}: {took:.0f} s, {time.time() - start:.0f} s with developing")


def main():
    folder, *rest = sys.argv[sys.argv.index("--") + 1:]
    quality = next((r for r in rest if r in QUALITY), "block")
    for shot in (int(n) for n in os.environ.get("SHOT", "1").split(",")):
        a, b = REEL[shot]
        shoot(folder, shot, int(os.environ.get("FROM", a)), int(os.environ.get("TO", b)), int(os.environ.get("STEP", 1)), quality)
    print("FILM_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
