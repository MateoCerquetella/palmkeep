"""The palm in Palmkeep: a great steel hand high over the night city, your core and your squad standing in it, the moon behind its
fingers. It is the title picture (render_key.py's "title") and the end of the film (render_film.py), where it is a fist first.

Units are render_cards.py's: a robot stands 1 tall, the camera looks along +Y. The hand's own space: its palm faces up at z = 0,
the fingers point away from the camera (+Y), the thumb is on the right.
"""
import math
import random

from mathutils import Matrix, Vector

import own_city
import render_cards as rc
import render_key as rk
from model_kit import SIDE, Shape
from own_arena import ccw, grow
from render_cards import K, Actor, glint, lamp, link, wardrobe

RIGHT = own_city.RIGHT                    # draws (y, z) and stands it up along +X
MM = 1 / K                                # a unit of the picture, in a Shape's millimetres


# MARK: The hand

# Each finger: where its knuckle is (x, y), which way it points (degrees from +Y, to the left) and leans (to the right), how long
# its three bones are, how wide it is, and how far each joint bends, open and in a fist (degrees; the first from level, the others
# on from there).
FINGERS = {
    "little": ((-1.74, 1.80), 12, -10, (1.55, 1.08, 0.92), 0.78, (50, 40, 34), (92, 100, 74)),
    "ring": ((-0.60, 2.08), 4, -4, (2.00, 1.32, 1.04), 0.88, (42, 38, 32), (90, 99, 72)),
    "middle": ((0.56, 2.14), -3, 2, (2.14, 1.42, 1.08), 0.92, (37, 35, 30), (89, 98, 70)),
    "index": ((1.66, 1.94), -12, 9, (1.96, 1.28, 1.02), 0.88, (38, 30, 24), (88, 98, 72)),
    "thumb": ((2.15, -0.35), -56, 0, (1.20, 1.00, 0.86), 0.82, (36, 34, 28), (40, -12, -10)),
}


def bone(long, wide, tip=False):
    """A joint and the bone past it, lying along +Y with its pad up: a drum, an armoured channel, ribbed pads, and a yoke round
    the next joint. A tip ends blunt instead."""
    s, w, l = Shape(21), wide * MM, long * MM
    r = 0.33 * w
    with s.at(-0.345 * w), s.frame(*RIGHT):
        s.lathe([(0.5 * r, 0), (0.92 * r, 0), (r, 0.03 * w), (r, 0.13 * w), (0.84 * r, 0.16 * w), (0.84 * r, 0.53 * w), (r, 0.56 * w), (r, 0.66 * w), (0.92 * r, 0.69 * w), (0.5 * r, 0.69 * w)], 28,
                ["steel", "grey", "grey", "light", "dark", "light", "grey", "grey", "steel"], bevel=0)
    a, b = 0.27 * w, l - (0.02 if tip else 0.30) * w

    def ring(k, drop=0.0):
        return [(x * w * k, z * w * k + drop * w) for x, z in ((0.24, -0.46), (0.44, -0.34), (0.485, -0.04), (0.44, 0.17), (0.34, 0.26))]
    ends = [(b - 0.50 * w, ring(0.98)), (b - 0.18 * w, ring(0.84)), (b, ring(0.50))] if tip else [(b - 0.20 * w, ring(0.97)), (b, ring(0.80))]
    own_city.loft(s, [(a, ring(0.78)), (a + 0.16 * w, ring(1.0)), *ends], ["hull", "hull", "hull", "grey", "dark", "dark"], bevel=0.045 * w)
    # Armour down its back, a line of light either side.
    s.bar((0, a + 0.24 * w, -0.46 * w), (0, b - (0.62 if tip else 0.30) * w, -0.46 * w), 0.36 * w, 0.07 * w, "grey", up=(0, 0, -1), sink=0.02 * w, bevel=0.02 * w, foot=True)
    for m in (-1, 1):
        with s.at(scale=(m, 1, 1)):
            s.bar((0.468 * w, a + 0.30 * w, 0.075 * w), (0.468 * w, b - (0.66 if tip else 0.32) * w, 0.075 * w), 0.045 * w, 0.02 * w, "light", up=(1, 0, 0.35), bevel=0)
            for y in (a + 0.20 * w, b - (0.60 if tip else 0.26) * w):
                with s.at(0.474 * w, y, -0.16 * w), s.frame(*RIGHT):
                    s.bolt(0, 0, 0, r=0.034 * w, h=0.022 * w)
    # Pads, ribbed for grip.
    low, high = a + 0.12 * w, b - (0.24 if tip else 0.12) * w
    n = max(2, round((high - low) / (0.27 * w)))
    step = (high - low) / n
    for i in range(n):
        last = tip and i == n - 1
        with s.at(0, low + step * (i + 0.5), 0.23 * w * (0.94 if last else 1)):
            s.box((0.46 if last else 0.60) * w, step * 0.84, 0.115 * w, "rubber", top=(0.88, 0.76, 0, 0), bevel=0.018 * w, foot=True)
    if not tip:                           # the yoke
        lug = [(l - 0.66 * w, -0.25 * w)] + [(l + 0.30 * w * math.sin(math.radians(q)), -0.30 * w * math.cos(math.radians(q))) for q in range(0, 181, 20)] + [(l - 0.66 * w, 0.20 * w)]
        for m in (-1, 1):
            with s.at(scale=(m, 1, 1)):
                with s.at(0.355 * w), s.frame(*SIDE):
                    s.extrude(lug, 0.115 * w, "grey", bevel=0.022 * w, foot=True)
                with s.at(0.462 * w, l, 0), s.frame(*RIGHT):
                    s.lathe([(0.19 * w, 0), (0.18 * w, 0.030 * w), (0.12 * w, 0.034 * w), (0.10 * w, 0.018 * w), (0, 0.018 * w)], 24, ["steel", "steel", "dark", "light"], bevel=0)
    return s


def sole():
    """The palm itself: armour in the shape of a palm, creases between its plates, and a round place in the middle for a keep."""
    s = Shape(22)

    def flat(points, paint, top, thick, bevel, gap=0.0, **kw):
        loop = grow(ccw([(x * MM, y * MM) for x, y in points]), -gap * MM / 2)
        with s.at(z=(top - thick) * MM):
            s.extrude(loop, thick * MM, paint, bevel=bevel, **kw)
    edge = [(-2.34, -2.9), (1.62, -2.9), (2.42, -2.1), (2.72, -1.0), (2.56, 0.30), (2.24, 1.72), (1.66, 2.02), (-0.6, 2.16), (-1.74, 1.92), (-2.30, 1.42), (-2.52, 0.10)]
    flat(edge, "dark", -0.10, 0.62, 5.0)
    flat(grow(ccw(edge), -0.10), "grey", -0.055, 0.06, 1.2)
    seat, mid = (0.10, 0.36), 1.16
    ring = [(seat[0] + mid * math.cos(math.radians(22.5 + 45 * k)), seat[1] + mid * math.sin(math.radians(22.5 + 45 * k))) for k in range(8)]
    plates = {
        "heel": [(-2.30, -2.86), (-0.30, -2.86), (-0.30, -1.62), (-1.02, -0.98), (-2.42, -0.98)],
        "side": [(-2.42, -0.94), (-1.04, -0.94), (-1.10, 0.10), (-1.10, 0.78), (-2.30, 1.02), (-2.46, 0.10)],
        "web": [(-0.96, -0.98), (-0.26, -1.60), (0.62, -1.60), (0.90, -0.72), (0.56, -0.74), (-0.36, -0.74), (-1.00, -0.12)],
    }
    for name, points in plates.items():
        flat(points, "dark", 0.0, 0.10, 1.3, gap=0.05)
    flat([(-0.22, -2.86), (1.58, -2.86), (2.34, -2.08), (2.62, -1.0), (2.48, 0.18), (1.42, 0.10), (1.02, -0.72), (0.70, -1.66), (-0.22, -1.66)], "dark", 0.02, 0.14, 1.6, gap=0.06)  # the ball of the thumb
    flat([(1.62, -2.30), (2.10, -1.98), (2.40, -1.04), (2.30, -0.12), (1.90, -0.16), (1.62, -0.90)], "grey", 0.05, 0.06, 0.9, gap=0.06)
    # The seat: an octagon with a ring of light round it.
    flat(ring, "dark", 0.0, 0.10, 1.3, gap=0.05)
    with s.at(seat[0] * MM, seat[1] * MM, -0.02 * MM):
        s.ring(64, 0.93 * MM, 1.005 * MM, 0.045 * MM, "grey", bevel=0.5)
        s.ring(64, 0.955 * MM, 0.98 * MM, 0.055 * MM, "light", bevel=0)
        for _ in s.around(16, start=11.25):
            s.bolt(0.86 * MM, 0, 0.02 * MM, r=1.0, h=0.5)
    for name, ((x, y), way, _, _, wide, *_) in FINGERS.items():     # a cushion under each knuckle, and the bearing it turns in
        with s.at(x * MM, (y - 0.42) * MM, -5.0, yaw=way):
            s.box(wide * 0.98 * MM, 0.60 * MM, 6.4, "rubber", top=(0.93, 0.86, 0, 0), bevel=1.2, foot=True)
        with s.at(x * MM, y * MM, 0, yaw=way):
            for m in (-1, 1):
                with s.at(scale=(m, 1, 1)), s.at(0.355 * wide * MM), s.frame(*SIDE):
                    s.extrude([(-0.40 * wide * MM, -0.5 * MM)] + [(0.31 * wide * MM * math.sin(math.radians(q)), -0.31 * wide * MM * math.cos(math.radians(q))) for q in range(60, 181, 20)] + [(-0.40 * wide * MM, 0.02 * MM)],
                              0.115 * wide * MM, "grey", bevel=0.9, foot=True)
    for x, y, turn, long in ((-1.70, -1.90, 0, 0.9), (-1.76, 0.02, 4, 1.1)):     # lines of light down its edge
        with s.at(x * MM, y * MM, 0, yaw=turn):
            s.box(0.10 * MM, long * MM, 0.5, "rubber", bevel=0)
            with s.at(z=0.3):
                s.box(0.035 * MM, (long - 0.1) * MM, 0.5, "light", bevel=0)
    for x, y in ((-2.10, -1.12), (-1.20, -1.12), (-2.10, -2.60), (-0.50, -2.60), (-0.50, -1.80), (-2.16, -0.74), (-1.28, -0.74), (-1.28, 0.62), (-2.10, 0.86), (0.62, -2.56), (1.42, -2.56), (1.98, -1.94), (2.22, -1.06), (2.14, -0.32), (1.62, -0.36)):
        with s.at(x * MM, y * MM, 0.05 * MM if x > 1.7 else 0.02 * MM if x > 0.5 else 0):
            s.prism(14, 2.6, 0.5, "steel", bevel=0.25)
            with s.at(z=0.45):
                s.prism(6, 1.35, 0.08, "rubber", bevel=0)
    return s


class Palm:
    """The hand on the set. where: its matrix. shut: 0 open, 1 a fist, or one of those for each finger."""

    def __init__(self, where, look, cuts=2):
        self.where = where
        self.sole = link("Sole", rk.mesh_of(sole(), look, cuts, "Sole"), where @ Matrix.Scale(K, 4))
        self.bones = {}
        for name, (_, _, _, long, wide, *_) in FINGERS.items():
            self.bones[name] = [link(f"{name}{k}", rk.mesh_of(bone(l, wide * (1 - 0.035 * k), k == 2), look, cuts, name)) for k, l in enumerate(long)]
        self.bend()

    def matrices(self, shut=0.0, only=None):
        """Where every bone goes: {finger: [matrix, ...]}, or one finger's."""
        out = {}
        for name, ((x, y), way, lean, long, _, ajar, fist) in FINGERS.items():
            if only not in (None, name):
                continue
            k = shut[name] if isinstance(shut, dict) else shut
            lift = 0.0
            if name == "thumb":            # across the front of the fingers; it goes up and over to get there
                way, lift = way + (80 - way) * k, 46 * math.sin(math.pi * k)
            else:
                way, lean = way * (1 - 0.7 * k), lean * (1 - k)
            m = self.where @ Matrix.Translation((x, y, 0)) @ Matrix.Rotation(math.radians(way), 4, "Z") @ Matrix.Rotation(math.radians(lean), 4, "Y")
            out[name] = []
            for i, (l, a, b) in enumerate(zip(long, ajar, fist)):
                m = m @ Matrix.Rotation(math.radians(a + (b - a) * k + (lift if i == 0 else 0)), 4, "X")
                out[name].append(m @ Matrix.Scale(K, 4))
                m = m @ Matrix.Translation((0, l, 0))
        return out[only] if only else out

    def bend(self, shut=0.0):
        for name, row in self.matrices(shut).items():
            for o, m in zip(self.bones[name], row):
                o.matrix_world = m


# MARK: The set

EYE, LENS, LEVEL = Vector((0.0, 0.0, 1.12)), 45.0, 0.388
HERE, SIZE = Vector((-0.08, 4.85, 0.0)), 0.85      # the middle of the palm, and how big the hand is
MIDDLE = 0.497                            # where the core and the moon are, across the picture


def where():
    return Matrix.Translation(HERE) @ Matrix.Scale(SIZE, 4)


def on(x, far, up=0.0):
    """A place in the palm that shows at x across the picture, that far from the lens."""
    p = rk.ground(x, far)
    return Vector((p.x, p.y, (0.02 + up) * SIZE))


def shockbot(at, yaw=0.0, pitch=-24.0, roll=0.0, lids=(34, 22), size=1.0, look=None):
    """The little ball, its lids this far apart."""
    a = Actor("Shockbot", Vector(at) + Vector((0, 0, 10.5 * K * size)), yaw=yaw, pitch=pitch, roll=roll, size=size, look=look or wardrobe(size=size, glow=1.1))
    for name, turn in (("LidT", -lids[0]), ("LidB", lids[1])):
        a.objects[name].matrix_world = a.matrix @ Matrix.Rotation(math.radians(turn), 4, "X")
    return a


def night():
    """The sky, the moon and the city it all hangs over."""
    rk.look_from(EYE, LENS, LEVEL)
    rk.set_sky(stops=((0.0, (0.004, 0.003, 0.018)), (0.40, (0.030, 0.012, 0.085)), (0.54, (0.060, 0.026, 0.150)), (0.74, (0.018, 0.016, 0.092)), (1.0, (0.004, 0.006, 0.034))),
               glows=((MIDDLE, 0.71, 0.26, 0.40, (0.42, 0.115, 0.080), 0.10), (0.50, 0.49, 0.60, 0.10, (0.20, 0.036, 0.22), 0.25)),
               density=0.0085, start=12.0, fill=(0.20, 0.20, 0.55), light=0.16, seed=31.0, cloudy=(0.86, 1.14))
    rk.moon(rk.seen(MIDDLE, 0.275, 360), 0.262 * 360 * 36 / LENS, veil=(0.02, 0.90), torn=1.0)
    rng = random.Random(8)
    lit = [(3, 0.030, 0.30, 58, 10), (1, 0.115, 0.375, 74, 30), (5, 0.185, 0.43, 96, 0), (2, 0.245, 0.40, 84, 20), (4, 0.315, 0.455, 120, 0), (1, 0.76, 0.40, 96, 10), (3, 0.825, 0.35, 78, 30), (2, 0.90, 0.40, 84, 0), (5, 0.975, 0.30, 60, 20)]
    lit += [(rng.randint(1, 5), 1.04 * (i + rng.random()) / 30 - 0.02, rng.uniform(0.475, 0.545), rng.uniform(60, 140), rng.uniform(0, 90)) for i in range(30)]
    lit += [(rng.randint(1, 5), 1.04 * (i + rng.random()) / 12 - 0.02, rng.uniform(0.60, 0.70), rng.uniform(34, 50), rng.uniform(0, 90)) for i in range(12)]
    rk.skyline(rk.towers(lit, far_down=0.42), dim=0.26, neon=1.25)


def poses():
    """What the squad does here that it doesn't in the game, made with its own kits."""
    import robots_squad

    def hold(b, p):
        """Rifle up, fist on its hip, and a look that says: come on, then."""
        b.foot(p, "L", x=2.2, y=-1.0, yaw=14)
        b.foot(p, "R", x=-2.2, y=1.2, yaw=-14)
        p.move("Hips", x=-0.9, z=-0.6)
        p.turn("Hips", roll=2.5)
        p.turn("Chest", pitch=-5, roll=-4, yaw=6)
        b.head(p, pitch=0, yaw=-10, roll=4)
        b.carry(p, (-15.2, -5.0, 33.5, -80, 0, 6))
        b.crook(p, "R", 0.7, 0.1, -1)
        b.free(p, "L", (12.6, -2.6, 19.6), on="Hips", thumb=(0.1, 0.5, 0.9), bend=(1, 0.35, 0.1))
        b.eyes(p, 0.72)
    rk.also(robots_squad, "trooper_clips", hold=hold)


def snarl(p, _):
    rc.nudge(p, "Jaw", pitch=14)
    rc.nudge(p, "Chest", pitch=7)
    rc.nudge(p, "ArmR", pitch=14, roll=-8)


# Who stands where: how far across the picture and past the middle of the palm, which way it faces, and the moment of which clip.
SQUAD = {
    "Trooper": dict(x=0.372, far=-1.00, yaw=13, size=1.10, clip="hold", glow=1.1),
    "Scrapper": dict(x=0.630, far=-0.98, yaw=-14, size=1.12, clip="idle", t=0.10, push=snarl, glow=1.1),
    "Crusher": dict(x=0.772, far=-0.46, yaw=-24, size=1.42, clip="idle", t=0.1, glow=1.0),
    "Gunner": dict(x=0.236, far=-0.16, yaw=22, size=1.0, clip="idle", t=0.3, glow=1.0),
    "Drone": dict(at=(0.158, 0.290, -0.3), yaw=20, pitch=6, roll=-10, size=1.0, clip="fly", t=0.2, pivot=(0, 0, 38), glow=1.1),
}
BALL = dict(x=0.490, far=-1.34, yaw=4)    # the shockbot, in front
FAR = HERE.y


def spot(name):
    """Where one of them stands, on the set."""
    who = SQUAD[name]
    if "at" in who:
        x, y, far = who["at"]
        return rk.seen(x, y, FAR + far)
    return on(who["x"], FAR + who["far"])


def lights():
    """The moon's, the city's on their backs, and enough in front to read their faces by."""
    return [lamp(HERE + Vector((1.4, 15.4, 7.4)), HERE + Vector((0, -0.8, 0.8)), 2.4, 5200, (1.0, 0.55, 0.28)),
            lamp(HERE + Vector((-4.8, 4.9, 3.6)), HERE + Vector((-0.4, -1.0, 0.7)), 1.2, 620, (0.62, 0.34, 1.0), tall=2.6),
            lamp(HERE + Vector((5.0, 3.0, 2.6)), HERE + Vector((0.6, -0.8, 0.8)), 1.0, 420, (1.0, 0.18, 0.60), tall=2.2),
            lamp((-2.3, 0.1, 3.0), HERE + Vector((0, -1.2, 0.6)), 1.5, 115, (0.86, 0.92, 1.0)),
            lamp((2.2, 0.8, 0.5), HERE + Vector((0.2, -1.0, 0.5)), 1.6, 14, (0.45, 0.30, 1.0))]


def steel():
    """What the hand is made of: its paint as coarse as its size asks for."""
    return wardrobe(size=2.2, dim=0.85, glow=0.8, grain=2.4, wear=0.25)


KEEP = dict(yaw=10, size=0.92, glow=0.95)  # the core


def title(v=""):
    """The keep in the palm of a hand."""
    night()
    poses()
    Palm(where(), steel())
    core = Actor("Core", on(MIDDLE, FAR + 0.34), cuts=3, **KEEP)
    crew = {name: Actor(name, spot(name), **{k: w for k, w in who.items() if k not in ("x", "far", "at")}) for name, who in SQUAD.items()}
    shockbot(on(BALL["x"], FAR + BALL["far"]), yaw=BALL["yaw"])
    glint(core.spot("CoreSpin", (0, 0, 45)), 70, (0.10, 0.68, 1.0), 0.16)
    lights()
    rk.stage_camera(9.0, crew["Trooper"].spot("Chest"))
