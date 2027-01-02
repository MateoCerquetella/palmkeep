"""Ace, who sits across the table from you in Palmkeep and plays the other side: a card shark of a robot, as big as a person, in the
colours of a pack of cards. An ivory mask with a grin of steel teeth under a black hat, a red enamel waistcoat, white gloves. No legs:
he hangs over the far end of the table on a ring.

Three models, all in millimetres, their front -Y, his left +X:
  Rival      from the ring to the collar, with both arms. Bones: Waist, Chest, Neck, Head (empty: RivalHead hangs there), Tie, and
             for L and R: Clav, Arm, Forearm, Hand, and Thumb, Index, Middle, Ring, Little 1 to 3.
  RivalHead  from where it turns on the neck. Bones: Jaw, Hat (empty: RivalHat sits there), and for L and R: Eye, LidTop, LidLow,
             Brow, Lip.
  RivalHat   from where it sits on his head.
None has a clip: the game poses them, bone by bone. At rest his arms hang straight down and his eyes are wide open.

  TEXTURE=1024 LOOK=<folder> SHOTS=portrait,seat blender -b --factory-startup -noaudio --python tools/assets/own_rival.py -- [out folder]
"""
import math
import os
import sys
from bisect import bisect_right
from contextlib import contextmanager

from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)

import model_kit  # noqa: E402
from model_kit import FRONT, MM, Shape  # noqa: E402
from own_gloves import KNUCKLES, hand, oval, skin  # noqa: E402

# Paint: linear colour, how readily its edges wear bright, how rough, how metallic.
PAINTS = {
    "ivory": ((0.70, 0.655, 0.57), 0.25, 0.34, 0.0),
    "ink": ((0.022, 0.021, 0.026), 0.35, 0.20, 0.10),
    "ruby": ((0.33, 0.010, 0.018), 0.30, 0.26, 0.35),
    "brass": ((0.66, 0.43, 0.15), 0.60, 0.26, 0.95),
    "chrome": ((0.66, 0.66, 0.68), 0.50, 0.17, 1.0),
    "steel": ((0.36, 0.365, 0.375), 0.90, 0.32, 0.9),
    "grey": ((0.20, 0.205, 0.22), 0.75, 0.42, 0.7),
    "dark": ((0.060, 0.062, 0.072), 0.60, 0.48, 0.6),
    "rubber": ((0.030, 0.030, 0.034), 0.20, 0.70, 0.0),
    "felt": ((0.016, 0.015, 0.020), 0.15, 0.62, 0.0),
}
FEEL = {}
for name, (rgb, wears, rough, metal) in PAINTS.items():
    model_kit.PAINT[name] = (rgb, wears)
    if name not in model_kit.PAINTS:
        model_kit.PAINTS.append(name)
    FEEL[name] = (rough, metal)

OUT_LEFT = ((0, 1, 0), (0, 0, 1), (1, 0, 0))   # draws (y, z) and stands it up along +X


def smooth(k):
    k = min(1.0, max(0.0, k))
    return k * k * (3 - 2 * k)


def spade(r):
    """A spade's outline, r from its middle to its tip."""
    half = [(0.0, 1.0), (0.13, 0.76), (0.36, 0.46), (0.60, 0.18), (0.76, -0.10), (0.74, -0.38), (0.56, -0.54), (0.34, -0.52), (0.14, -0.38), (0.15, -0.62), (0.32, -0.90)]
    return [(x * r, y * r) for x, y in half] + [(-x * r, y * r) for x, y in half[:0:-1]]


# MARK: Plates that lie on a rounded body

class Surface:
    """A rounded body by its cross-sections: rows of (height, half its width, how far its front is from the axis, how far its back),
    how square they are, and swell(u, v), how far it stands out from that."""

    def __init__(self, rows, square=0.12, swell=None):
        self.rows, self.square, self.swell, self.runs = rows, square, swell, {}

    def section(self, z):
        rows = self.rows
        if z <= rows[0][0]:
            return rows[0][1:]
        if z >= rows[-1][0]:
            return rows[-1][1:]
        k = next(i for i in range(len(rows) - 1) if z <= rows[i + 1][0])
        a, b, before, after = rows[k], rows[k + 1], rows[max(k - 1, 0)], rows[min(k + 2, len(rows) - 1)]
        long = b[0] - a[0]
        t = (z - a[0]) / long
        out = []
        for i in (1, 2, 3):
            s0, s1 = (b[i] - before[i]) / (b[0] - before[0]) * long, (after[i] - a[i]) / (after[0] - a[0]) * long
            out.append((2 * t ** 3 - 3 * t * t + 1) * a[i] + (t ** 3 - 2 * t * t + t) * s0 + (3 * t * t - 2 * t ** 3) * b[i] + (t ** 3 - t * t) * s1)
        return tuple(out)

    def rim(self, z, angle, h=0.0):
        """Round it at height z: 0 degrees is the middle of its front, 90 its left."""
        wide, front, back = self.section(z)
        s, c, soft = math.sin(math.radians(angle)), math.cos(math.radians(angle)), 1 - self.square
        return Vector(((wide + h) * math.copysign(abs(s) ** soft, s), -((front if c > 0 else back) + h) * math.copysign(abs(c) ** soft, c), z))

    def angle(self, u, z):
        """How far round it u millimetres along it is, from the middle of its front."""
        key = round(z, 2)
        if key not in self.runs:
            spots = [self.rim(key, 3.0 * i) for i in range(61)]
            run = [0.0]
            for a, b in zip(spots, spots[1:]):
                run.append(run[-1] + (b - a).length)
            self.runs[key] = run
        run = self.runs[key]
        d = min(abs(u), run[-1] - 1e-6)
        i = bisect_right(run, d) - 1
        return math.copysign(3.0 * (i + (d - run[i]) / (run[i + 1] - run[i])), u)

    def on(self, u, v, h=0.0):
        """The point u along it from the middle of its front (+ to its left) at height v, h out from it."""
        def spot(u, v):
            return self.rim(v, self.angle(u, v))
        p = spot(u, v)
        n = (spot(u + 1.5, v) - spot(u - 1.5, v)).cross(spot(u, v + 1.5) - spot(u, v - 1.5)).normalized()
        return p + n * (h + (self.swell(u, v) if self.swell else 0.0))


@contextmanager
def wrapped(s, surface, step=8.0):
    """Outlines drawn inside, (u, v) on the surface, stand out from it."""
    s.bend = (step, lambda p: surface.on(p.x, p.z, -p.y), 0, 2)
    with s.frame(*FRONT):
        yield
    s.bend = None


@contextmanager
def placed(s, m):
    before = s.matrix
    s.matrix = before @ m
    yield
    s.matrix = before


def both(s):
    """for side, m in both(s): its left, as it's drawn, then its right, mirrored."""
    for side, m in (("L", 1), ("R", -1)):
        with s.at(scale=(m, 1, 1)):
            yield side, m


def core(s, surface, heights, paint, h=0.0, n=32, **kw):
    """The body itself, closed, through its sections at these heights."""
    skin(s, [[surface.rim(z, 360.0 * (i + 0.5) / n, h) for i in range(n)] for z in heights], paint if callable(paint) else lambda k, i: paint, **({"bevel": 0} | kw))


def mirrored(half):
    """A whole outline from its left half, drawn from the top of its middle to the bottom of it."""
    return half + [(-x, y) for x, y in half[::-1] if abs(x) > 0.01]


def moved(s, by):
    """Everything made so far, pivots too, goes along by this much."""
    import bmesh
    bmesh.ops.translate(s.bm, verts=s.bm.verts[:], vec=by)
    s.nodes = [None] + [(name, pivot + Vector(by)) for name, pivot in s.nodes[1:]]


# MARK: The head. Drawn with the middle of his eyes at 0, and moved at the end to where it turns on the neck.

NECK = (0, 14, -72)          # where that is
HAT = (0, 7, 53)             # and where the hat sits
EYE, BALL = (31.0, -61.5, 0.0), 17.0


def hole(a, out=0.0):
    """The edge of his left eye's hole in the mask, an almond with its outer corner up: a in degrees from that corner, out: millimetres
    wider all round."""
    c, d = math.cos(math.radians(a)), math.sin(math.radians(a))
    return 33.0 + (27.0 + out) * c, 0.6 + (17.2 + out) * math.copysign(abs(d) ** 1.22, d) + 5.4 * c - 1.6 * c * c


def stripe(points, wide):
    """The outline of a line this wide through these points, tapering to its ends."""
    left, right = [], []
    for i, p in enumerate(points):
        a, b = Vector(points[max(i - 1, 0)]), Vector(points[min(i + 1, len(points) - 1)])
        way = (b - a).normalized()
        k = wide / 2 * (0.35 if i in (0, len(points) - 1) else 1)
        left.append((p[0] - way.y * k, p[1] + way.x * k))
        right.append((p[0] + way.y * k, p[1] - way.x * k))
    return left + right[::-1]


def cheeks(u, v):
    u = abs(u)
    line = -25 + 0.20 * u
    bone = math.exp(-((v - line) / 10.5) ** 2) * smooth((u - 12) / 18) * smooth((88 - u) / 26)
    hollow = math.exp(-((v + 52 - 0.18 * u) / 15) ** 2) * smooth((u - 30) / 16) * smooth((84 - u) / 22)
    brow = math.exp(-((v - 30) / 11) ** 2) * smooth((u - 4) / 16) * smooth((80 - u) / 30)
    return 6.0 * bone - 4.5 * hollow + 3.0 * brow


FACE = Surface([(-114, 15, 67, 30), (-104, 30, 76, 40), (-88, 43, 82, 50), (-66, 55, 85, 58), (-42, 65, 86, 66), (-18, 71, 85, 74), (4, 72, 83, 82),
                (26, 73, 84, 86), (50, 72, 82, 88), (76, 60, 68, 76), (94, 38, 44, 50), (102, 14, 18, 20)], square=0.14, swell=cheeks)


def grin(u):
    """The line of his upper lip."""
    return -50.0 + 16.0 * (abs(u) / 54.0) ** 1.8


def mask(s):
    half = [(0.6, 50), (18, 50), (40, 49), (60, 45), (74, 37), (83, 27), (88, 15.5)]
    half += [hole(a) for a in range(5, 358, 12)]
    half += [(88.5, 13.4), (86, -4), (81, -18), (71, -30), (59, -37)] + [(u, grin(u)) for u in (54, 47, 39, 31, 23, 15, 8, 0.6)]
    for _, m in both(s):
        with wrapped(s, FACE):
            s.extrude(half, 6.0, "ivory", bevel=1.2, segments=2)
            # A line round the eye, as if it was drawn there.
            s.tube([(*hole(a, 0.5), 5.0) for a in range(0, 361, 12)], 1.7, "ink", sides=8, smooth=1)
            # Where its plates meet: under the cheekbone, over the brow, beside the nose.
            for points in ([(13, -12), (19, -22), (30, -27.5), (46, -27), (62, -21), (79, -12)], [(12, 47), (14, 30), (11.5, 19)], [(64, 42), (67, 30), (66, 19)]):
                with s.at(0, 0, 5.55):
                    s.extrude(stripe(points, 1.25), 0.75, "grey", bevel=0)
            # Slits in the cheek...
            for i in range(3):
                with s.at(74 - 2.6 * i, 4.5 - 6.2 * i, 5.5, yaw=14):
                    s.box(13 - 1.5 * i, 2.1, 0.9, "ink", bevel=0)
            # ...and a screw at the temple.
            s.bolt(77, 27, 5.7, r=2.2, h=0.9, paint="brass")
    with wrapped(s, FACE):
        # A diamond under his left eye.
        with s.at(36, -33.5, 5.5):
            s.extrude([(0, 8.5), (5.2, 0), (0, -8.5), (-5.2, 0)], 1.3, "ruby", bevel=0.35)
        # The nose: a blade from the forehead to its tip.
        rows = ((-38.5, 5.6, 5.4), (-35, 8.4, 12.0), (-29.5, 9.2, 19.5), (-17, 6.6, 16.5), (0, 4.5, 12.0), (16, 4.4, 9.4), (32, 3.4, 7.4), (46, 1.6, 6.2))
        skin(s, [[(-w, v, 3), (-w * 0.60, v, 3 + (h - 3) * 0.62), (-min(1.2, w * 0.4), v, h), (min(1.2, w * 0.4), v, h), (w * 0.60, v, 3 + (h - 3) * 0.62), (w, v, 3)] for v, w, h in rows],
             lambda k, i: "ivory", bevel=0.5, sharp=34)


def eyes(s):
    for side, m in both(s):
        x, y, z = EYE
        at = (m * x, y, z)
        with s.child(f"Eye{side}", at), s.at(x, y, z), s.frame(*FRONT):
            def on(angle, out=0.0):
                a = math.radians(angle)
                return (BALL + out) * math.sin(a), (BALL + out) * math.cos(a)
            ball = [on(180), on(150), on(120), on(90), on(74), on(58), on(43), on(40, -0.9), on(39, -0.2), on(25, -0.2), on(23, -1.2), on(13, -1.2), on(11.5, -0.1), on(0, -0.1)]
            s.lathe(ball, 28, ["ink"] * 5 + ["ink", "steel", "steel", "light", "steel", "dark", "steel", "light"], bevel=0)
        # The lids are pieces of a shell round it. Modelled open.
        r = BALL + 2.0
        with s.child(f"LidTop{side}", at), s.at(x, y, z, pitch=-50):
            s.plate(r, r, r, 1.6, "ivory", across=(-180, 0), up=(0, 84), n=16, rings=6)
            s.plate(r + 0.7, r + 0.7, r + 0.7, 2.2, "ink", across=(-176, -4), up=(-3, 6), n=16, rings=1, bevel=0.3)
        with s.child(f"LidLow{side}", at), s.at(x, y, z, pitch=44):
            s.plate(r - 0.3, r - 0.3, r - 0.3, 1.5, "ivory", across=(-180, 0), up=(-84, 0), n=16, rings=6)


def brows(s):
    for side, m in both(s):
        x, y, z = FACE.on(28, 33, 6)
        with s.child(f"Brow{side}", (m * x, y, z)), wrapped(s, FACE, 6.0):
            with s.at(0, 0, 7.2):
                s.extrude([(9, 20.5), (8, 30), (16, 37), (36, 41), (58, 39), (78, 27), (80, 23), (58, 31), (34, 31.5), (18, 26)], 5.2, "ink", top=(0.97, 0.90, 1.0, 3.0), bevel=1.0, foot=True)


def teeth(s, top, low, gold=None):
    u = 0.35
    for i, wide in enumerate((8.8, 8.3, 7.8, 7.4, 6.9, 6.2)):
        for m in (1, -1):
            c = m * (u + wide / 2)
            slope = math.degrees(math.atan((grin(c + 1) - grin(c - 1)) / 2))
            with s.at(c, grin(c) + (top + low) / 2, -3.5, yaw=slope):
                s.box(wide - 0.8, top - low, 5.6, "brass" if (i, m) == gold else "chrome", top=(0.96, 0.97, 0, 0), bevel=1.1, foot=True)
        u += wide


def mouth(s):
    with wrapped(s, FACE, 6.0):
        teeth(s, 5.0, -12.2, gold=(2, 1))
        # Behind them, what lights up when he talks.
        s_ = [(u, grin(u) - 7) for u in (-46, -36, -24, -12, 0, 12, 24, 36, 46)]
        with s.at(0, 0, -8.5):
            s.extrude(s_ + [(u, v - 20) for u, v in s_[::-1]], 2.0, "accent", bevel=0)
    for side, m in both(s):
        x, y, z = FACE.on(0, -45, 6)
        with s.child(f"Lip{side}", (0, y, z)), wrapped(s, FACE, 6.0):
            line = (1.0, 8, 16, 24, 32, 40, 48, 56)
            with s.at(0, 0, 5.0):
                s.extrude([(u, grin(u) + 5.5 - 2.6 * (u / 56) ** 2) for u in line] + [(61, grin(58) + 2.0)] + [(u, grin(u) - 3.6 + 1.6 * (u / 56) ** 2) for u in line[::-1]], 3.8, "ivory", bevel=1.0, foot=True)
    with wrapped(s, FACE):
        with s.at(0, -45, 5):
            s.lathe([(3.4, 0), (3.4, 4.0), (2.6, 4.8), (0, 4.8)], 16, "ivory", bevel=0)


def jaw(s):
    with s.child("Jaw", (0, 4, -20)):
        with wrapped(s, FACE, 6.0):
            teeth(s, -12.8, -25.0)
        with wrapped(s, FACE):
            top = [(u, grin(u) - 21.5) for u in (0, 8, 16, 24, 32, 40, 47)]
            s.extrude(mirrored(top + [(54, -60), (53, -72), (44, -87), (31, -99), (15, -108), (0, -111)]), 7.0, "ivory", bevel=1.3, segments=2)
            with s.at(0, -88, 6.5):
                s.extrude([(0, 9), (4.6, 1), (0, -14), (-4.6, 1)], 1.3, "ruby", bevel=0.35)
            for m in (1, -1):
                s.bolt(m * 34, -84, 6.7, r=2.2, h=0.9, paint="brass")
        for _, m in both(s):
            with wrapped(s, FACE):
                with s.at(0, 0, -2):
                    s.extrude([(50, -50), (62, -41), (76, -33), (92, -21), (106, -16), (118, -20), (116, -36), (98, -48), (78, -66), (62, -84), (48, -92), (55, -76), (56, -62)], 6.6, "ink", bevel=1.0)
        # What the chin is on.
        core(s, FACE, [-110, -100, -88, -76, -68], "dark", h=-3.5, n=24)


def skull(s):
    core(s, FACE, [-66, -50, -34, -18, -2, 14, 30, 46, 62, 76, 88, 96, 101], "ink", h=-9.0)
    with s.at(0, 12, -80):
        s.lathe([(20, -4), (31, 0), (34, 8), (34, 18), (30, 22)], 24, ["rubber", "dark", "grey", "dark"], bevel=0.4)
    for side, m in both(s):
        with wrapped(s, FACE, 12.0):
            with s.at(0, 0, -5):
                s.extrude([(91, 15), (86, 32), (76, 50), (60, 66), (40, 78), (40, 90), (170, 90), (225, 60), (236, 20), (226, -30), (190, -52), (140, -52), (112, -40), (100, -12), (91, -2)], 9.0, "ink", bevel=1.0)
        # Ears.
        with s.at(71, 6, -6), s.frame(*OUT_LEFT):
            s.lathe([(26, -4), (26, 7), (23, 10), (19.5, 10), (19, 8), (17.8, 8), (17.4, 9), (14, 9), (13.6, 8), (11, 8), (10, 11.5), (6, 12.5), (0, 12.5)], 30,
                    ["ink", "ink", "brass", "dark", "dark", "dark", "light", "dark", "dark", "steel", "steel", "steel"], bevel=0)


def head():
    s = Shape(72)
    skull(s)
    mask(s)
    eyes(s)
    brows(s)
    mouth(s)
    jaw(s)
    with s.child("Hat", HAT):
        pass
    moved(s, tuple(-c for c in NECK))
    parents = {}
    return s, parents, dict(texture=2048, ao=16.0, feel=FEEL)


# MARK: The hat

def hat():
    s = Shape(73)
    n = 48

    def loop(r, z, curl=1.0, rx=80.0, ry=95.0):
        """r millimetres out from where it sits, the sides turned up and the front down."""
        out = []
        for i in range(n):
            a = 2 * math.pi * i / n
            c, d = math.cos(a), math.sin(a)
            k = smooth(r / 64.0) * curl
            out.append(((rx + r * 0.94) * c, (ry + r * 1.08) * d, z + k * (19.0 * abs(c) ** 2.4 - 9.0 * max(0.0, -d) ** 2 - 3.0 * max(0.0, d) ** 2)))
        return out
    brim = [loop(-3, 2.6), loop(14, 2.4), loop(30, 2.2), loop(46, 2.0), loop(58, 1.8), loop(63, 0.9), loop(64, -0.4), loop(63, -1.6), loop(58, -2.0), loop(46, -2.0), loop(30, -2.0),
            loop(14, -2.0), loop(-3, -2.0)]
    skin(s, brim, lambda k, i: "felt" if k not in (4, 5, 6, 7) else "ink", bevel=0, sharp=60)
    # A line of light round the edge.
    edge = loop(64.4, -0.5)
    s.tube(edge + edge[:1], 1.15, "light", sides=6, smooth=1)
    crown = [loop(0, 0, 0), loop(-0.5, 10, 0), loop(-2.5, 34, 0), loop(-5, 62, 0), loop(-7, 82, 0), loop(-10.5, 90, 0), loop(-16, 92.5, 0), loop(-21, 90, 0), loop(-24, 84, 0), loop(-34, 81, 0)]
    skin(s, crown, lambda k, i: "felt", bevel=0, sharp=60)
    # The band, a buckle with a spade on it, and a card stuck in it.
    skin(s, [loop(-3, 3, 0), loop(1.8, 3, 0), loop(1.5, 18, 0), loop(-3, 18, 0)], lambda k, i: "ruby", bevel=0.4, sharp=40)
    skin(s, [loop(-3, 18.2, 0), loop(1.0, 18.2, 0), loop(0.9, 20.4, 0), loop(-3, 20.4, 0)], lambda k, i: "light", bevel=0)
    with s.at(0, -96.6, 11.0, pitch=-3), s.frame(*FRONT):
        s.extrude([(-15, -6), (-11, -10), (11, -10), (15, -6), (15, 6), (11, 10), (-11, 10), (-15, 6)], 3.6, "brass", bevel=0.9)
        with s.at(0, 0.4, 3.2):
            s.extrude([(-10.5, -6.6), (10.5, -6.6), (10.5, 6), (-10.5, 6)], 1.0, "ink", bevel=0.3)
            with s.at(0, 0, 0.8):
                s.extrude(spade(5.4), 0.8, "light", bevel=0)
    turn = math.radians(-52)
    with s.at(math.cos(turn) * 81.5, math.sin(turn) * 96.5, 13, yaw=-52 + 90 - 4, pitch=-5), s.frame(*FRONT), s.at(0, 0, 0.6, yaw=-13):
        s.extrude([(-21, 0), (21, 0), (21, 55), (18, 58), (-18, 58), (-21, 55)], 1.1, "ivory", bevel=0.25)
        with s.at(0, 33, 0.8):
            s.extrude(spade(12.5), 0.9, "ink", bevel=0.15)
        with s.at(-15, 50, 0.8):
            s.extrude(spade(3.6), 0.9, "ink", bevel=0)
    return s, {}, dict(texture=1024, ao=18.0, feel=FEEL)


# MARK: The body

CHEST = Surface([(64, 43, 36, 36), (84, 51, 43, 42), (112, 69, 54, 52), (150, 94, 68, 64), (190, 116, 78, 72), (226, 129, 82, 76), (254, 130, 76, 74), (280, 108, 62, 64),
                 (297, 74, 50, 54), (310, 50, 42, 46)], square=0.10)
SHOULDER, ELBOW, WRIST = Vector((-168, 2, 256)), Vector((-186, 12, 2)), Vector((-190, -4, -236))   # his right arm's
PALM = ((0, 1, 0), (0, 0, -1), (-1, 0, 0))      # his right hand at rest: fingers down, its back outward, its thumb in front
SIZE = 1.06                                     # of his hands, next to the gloves' (a grown person's)
LONG = {"Index": (44, 26, 24), "Middle": (48, 30, 25), "Ring": (45, 28, 25), "Little": (35, 21, 22), "Thumb": (46, 27, 24)}
WIDE = {"Index": 19.4, "Middle": 20.0, "Ring": 19.2, "Little": 17.0, "Thumb": 22.0}


def quilt(s, at, paint):
    """The waistcoat's cloth: fine diamonds, a dot in each."""
    import bpy  # noqa: F401
    x, _, z = s.add("SeparateXYZ", {0: at}).node.outputs
    parts = s.add("SeparateColor", {0: paint}).node.outputs
    red = s.span(s.math("SUBTRACT", parts[0], parts[1]), 0.10, 0.2)

    def saw(v, every):
        return s.math("ABSOLUTE", s.math("SUBTRACT", s.math("FRACT", s.math("DIVIDE", v, every * MM)), 0.5))
    far = s.math("ADD", saw(x, 15.0), saw(z, 24.0))
    line = s.span(s.math("ABSOLUTE", s.math("SUBTRACT", far, 0.5)), 0.055, 0.03)
    dot = s.span(far, 0.10, 0.07)
    return s.mix(s.math("MULTIPLY", red, s.math("MAXIMUM", s.math("MULTIPLY", line, 0.8), dot)), paint, (0.62, 0.075, 0.045))


def hover(s):
    """What he hangs in the air on: a jet, and rings round it that touch nothing."""
    s.lathe([(0, 2), (13, 3), (15, 0), (19, -1), (22, 3), (26, 12), (31, 24), (30, 30), (0, 32)], 30, ["light", "light", "steel", "brass", "ink", "ink", "ink", "dark"], bevel=0)
    for r, z, thick in ((47, 14, 1.0), (35, -9, 0.8)):
        s.lathe([(r, z), (r + 3.0, z - 2.4 * thick), (r + 8.0 * thick, z - 1.2), (r + 9.0 * thick, z + 2.6), (r + 7.4 * thick, z + 6.4 * thick), (r + 1.0, z + 5.6 * thick), (r, z)], 44,
                ["light", "ink", "ink", "ink", "ink", "light"], bevel=0)


def waist(s):
    rib = []
    for i in range(7):
        z, r = 26 + 6.6 * i, 29 + 1.9 * i
        rib += [(r, z), (r + 2.6, z + 2.0), (r + 2.6, z + 4.2), (r, z + 6.2)]
    s.lathe([(0, 24)] + rib + [(0, 72)], 28, "rubber", bevel=0)
    for m in (1, -1):
        s.tube([(m * 20, 26, 24), (m * 34, 34, 44), (m * 36, 34, 74)], 4.0, "ink", sides=8)


def chest(s):
    core(s, CHEST, [64, 74, 86, 100, 118, 138, 160, 184, 206, 226, 242, 256, 268, 280, 290, 299, 306], lambda k, i: "ink" if k >= 13 else "ruby", n=40)
    # The shirt, and its pleats.
    with wrapped(s, CHEST):
        s.extrude(mirrored([(0, 300), (46, 300), (41, 262), (28, 226), (13, 188), (0, 160)]), 2.2, "ivory", bevel=0.5)
        for m in (1, -1):
            for i, (u, low) in enumerate(((6, 178), (13, 194), (20, 210))):
                with s.at(0, 0, 1.9):
                    s.bar((m * u, low, 0), (m * u, 292, 0), 3.4, 1.4, "ivory", bevel=0.4)
        for z in (192, 220, 248):
            with s.at(0, z, 2.0):
                s.lathe([(3.4, 0), (3.4, 1.6), (2.6, 2.4), (0, 2.4)], 14, ["ink"] * 3, bevel=0)
    for side, m in both(s):
        with wrapped(s, CHEST):
            # The waistcoat's front...
            s.extrude([(0.8, 92), (0.8, 164), (16, 190), (30, 226), (42, 262), (47, 294), (76, 292), (98, 272), (100, 246), (104, 216), (116, 190), (118, 160), (100, 120), (80, 92), (52, 84), (30, 78),
                       (14, 74)], 3.6, "ruby", bevel=0.9)
            # ...its lapel, notched...
            with s.at(0, 0, 3.2):
                s.extrude([(2.2, 150), (2.2, 166), (17, 191), (31, 227), (43, 263), (48, 297), (70, 295), (65, 268), (60, 248), (72, 238), (54, 214), (38, 184), (18, 156)], 3.4, "ink", bevel=0.8)
            # ...a seam down it, and the hem.
            with s.at(0, 0, 3.2):
                s.bar((58, 92, 0), (82, 186, 0), 1.6, 0.9, "ink", bevel=0)
                for a, b in (((1.5, 95.5), (14, 78.2)), ((14, 78.2), (52, 87.6)), ((52, 87.6), (80, 95.6)), ((80, 95.6), (99, 122))):
                    s.bar((*a, 0), (*b, 0), 2.2, 1.3, "brass", bevel=0)
        # His collar.
        with wrapped(s, COLLAR, 10.0):
            s.extrude([(5, 300), (26, 296), (60, 298), (150, 300), (150, 336), (80, 337), (46, 335), (26, 327), (12, 312)], 3.0, "ivory", bevel=0.8, foot=True)
            with s.at(0, 0, 2.6):
                s.extrude([(8, 303), (25, 300), (47, 312), (44, 332), (27, 324), (14, 311)], 2.4, "ivory", bevel=0.7)
    with wrapped(s, CHEST):
        for z in (104, 122, 140):
            with s.at(0, z, 3.0):
                s.lathe([(6.0, 0), (6.0, 2.4), (5.0, 3.6), (3.8, 3.6), (3.4, 3.0), (0, 3.0)], 18, ["brass", "brass", "brass", "ink", "ink"], bevel=0)
        # A pocket on his left, with an ace in it.
        with s.at(76, 222, 3.2, yaw=6):
            with s.at(1, 2, 0.1, yaw=-5):
                s.extrude([(-13, 0), (13, 0), (13, 17), (11, 19), (-11, 19), (-13, 17)], 1.5, "ivory", bevel=0.25)
                with s.at(-7.4, 11.6, 1.2):
                    s.extrude(spade(4.2), 0.7, "ink", bevel=0)
            s.extrude([(-19, -5), (19, -5), (19, 4), (-19, 4)], 2.6, "ruby", bevel=0.7)
            s.bar((-18.4, 3.0, 2.3), (18.4, 3.0, 2.3), 1.6, 0.8, "brass", up=(0, 0, 1), bevel=0)
    # His belt.
    ring = [[CHEST.rim(z, 360 * (i + 0.5) / 40, h) for i in range(40)] for z, h in ((66, -3), (66, 2.4), (76, 2.8), (76, -3))]
    skin(s, ring, lambda k, i: "ink", bevel=0.5, sharp=40)
    with s.at(0, -41.5, 70.6, pitch=-8), s.frame(*FRONT):
        s.extrude([(0, 15), (17, 0), (0, -15), (-17, 0)], 4.0, "brass", bevel=0.9)
        with s.at(0, 0, 3.6):
            s.extrude([(0, 10), (11.5, 0), (0, -10), (-11.5, 0)], 1.0, "ink", bevel=0.3)
            with s.at(0, 0.6, 0.8):
                s.extrude(spade(5.6), 0.8, "light", bevel=0)
    # Down his back: a spine, and vents either side of it.
    for i in range(7):
        z = 96 + 26 * i
        y = CHEST.section(z)[2]
        with s.at(0, y + 1, z), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
            s.extrude([(-9, -9), (9, -9), (13, 3), (7, 11), (-7, 11), (-13, 3)], 7, "ink", top=0.8, bevel=0.9, foot=True)
            with s.at(0, 0, 6.6):
                s.box(4.0, 9.0, 0.8, "light" if i % 2 else "steel", bevel=0)


COLLAR = Surface([(290, 46, 46, 46), (340, 54, 53, 50)], square=0.06)


def tie(s):
    """A bow tie of folded metal. It spins when he's angry."""
    with s.at(0, -62, 300), s.frame(*FRONT):
        for m in (1, -1):
            with s.at(scale=(m, 1, 1)):
                for i in range(5):
                    with s.at(0, 0, 1.2 + 1.5 * (i % 2), yaw=(i - 2) * 12.0):
                        s.extrude([(7, -3.0), (40, -6.6), (44, -4.6), (44, 4.6), (40, 6.6), (7, 3.0)], 3.0, "ink" if i % 2 else "ruby", bevel=0.6, foot=True)
        s.lathe([(11.5, 0), (11.5, 6.4), (9.6, 9), (7.4, 9), (7.0, 7.8), (0, 7.8)], 22, ["brass", "brass", "brass", "dark", "light"], bevel=0)


def neck(s):
    rib = []
    for i in range(7):
        z = 292 + 8.4 * i
        rib += [(28.5 - 0.5 * i, z), (31 - 0.5 * i, z + 2.6), (31 - 0.5 * i, z + 5.4), (28.5 - 0.5 * i, z + 8.0)]
    with s.at(0, 8, 0):
        s.lathe([(0, 290)] + rib + [(0, 352)], 26, "rubber", bevel=0)
    for m in (1, -1):
        s.tube([(m * 24, -22, 292), (m * 25, -21, 326), (m * 22, -16, 352)], 3.2, "steel", sides=8)


@contextmanager
def along(s, a, b):
    """+Z from a to b, +X his left, +Y his front (for what hangs down)."""
    z = (b - a).normalized()
    x = (Vector((1, 0, 0)) - z * z.x).normalized()
    with s.at(*a), s.frame(x, z.cross(x), z):
        yield


def upper(s):
    """His right arm from the shoulder to the elbow: a white sleeve with a garter round it."""
    s.pod(36, 38, 36, "ivory", n=26, rings=12)
    s.lathe([(33, 8), (35.6, 20), (36.4, 44), (35.4, 78), (33.4, 90), (30, 92)], 28, "ivory", bevel=0)
    s.lathe([(28, 90), (32.6, 91), (34.4, 93), (34.4, 98), (33.0, 99), (33.0, 102.5), (34.4, 103.5), (34.4, 108), (32.6, 110), (28, 111)], 28,
            ["dark", "brass", "ink", "ink", "light", "ink", "ink", "brass", "dark"], bevel=0)
    s.lathe([(30, 109), (33.0, 112), (34.4, 134), (33.6, 166), (31.0, 190), (31.6, 200), (29.4, 206), (22, 207)], 28, "ivory", bevel=0)
    rib = []
    for i in range(4):
        rib += [(23.4 - 0.5 * i, 204 + 7 * i), (25.4 - 0.5 * i, 206 + 7 * i), (25.4 - 0.5 * i, 209 + 7 * i), (23.4 - 0.5 * i, 211 + 7 * i)]
    s.lathe([(0, 200)] + rib + [(0, 236)], 22, "rubber", bevel=0)
    # Seams down the sleeve, and a strap over the shoulder.
    for turn in (0, 180):
        with s.at(yaw=turn):
            s.bar((0, 35.4, 26), (0, 34.4, 86), 2.2, 1.6, "ink", up=(0, 1, 0), sink=0.8, bevel=0)
            s.bar((0, 33.4, 116), (0, 30.4, 192), 2.2, 2.6, "ink", up=(0, 1, 0), sink=0.8, bevel=0)
    with s.at(-36.4, 0, 0), s.frame((0, 1, 0), (0, 0, -1), (-1, 0, 0)):
        s.lathe([(14, -3), (14, 1.6), (12, 3.2), (9.6, 3.2), (9.2, 2.4), (0, 2.4)], 22, ["brass", "brass", "brass", "ink", "ink"], bevel=0)
        with s.at(0, 0.4, 2.0):
            s.extrude(spade(6.4), 1.0, "light", bevel=0)


def fore(s, ace):
    """From the elbow to the wrist: a rolled sleeve, a black arm with a white guard, a cuff."""
    s.pod(23, 23, 23, "dark", n=22, rings=10)
    for m in (1, -1):
        with s.at(m * 15, 0, 0), s.frame((0, 1, 0), (0, 0, 1), (m, 0, 0)):
            s.lathe([(17, 0), (17, 7), (15, 9.4), (11, 9.4), (10.4, 8.2), (5.4, 8.2), (4.6, 10.2), (0, 10.2)], 22, ["ink", "steel", "steel", "dark", "dark", "brass", "brass"], bevel=0)
    s.lathe([(18, 14), (20, 22), (28, 27), (32.4, 30), (33.0, 42), (31.4, 46), (29.6, 47), (31.8, 49), (32.2, 60), (30.0, 64), (24, 64)], 28, ["rubber", "dark"] + ["ivory"] * 8, bevel=0)

    def loop(z, w, d, n=20):
        return [(w * math.copysign(abs(math.cos(a)) ** 0.9, math.cos(a)), d * math.copysign(abs(math.sin(a)) ** 0.9, math.sin(a)), z)
                for a in (2 * math.pi * (i + 0.5) / n for i in range(n))]
    skin(s, [loop(58, 24, 24), loop(78, 26, 25.6), loop(108, 25.4, 24.6), loop(146, 22, 21), loop(176, 19, 18), loop(192, 18, 17)], lambda k, i: "ink", bevel=0)
    # The guard down the outside, light in its slot, and pistons inside.
    with s.at(-24.4, 0, 124, pitch=0), s.frame((0, 1, 0), (0, 0, -1), (-1, 0, 0)), s.at(pitch=-3.6):
        s.extrude([(-9, 52), (9, 52), (17, 40), (18.5, 4), (12, -38), (6, -48), (-6, -48), (-12, -38), (-18.5, 4), (-17, 40)], 5.0, "ivory", top=(0.86, 0.95, 0, 0), bevel=1.0)
        with s.at(0, 0, 4.6):
            s.extrude([(-2.2, 36), (2.2, 36), (1.4, -32), (-1.4, -32)], 0.9, "light", bevel=0)
        for x, y in ((0, 44.5), (10.4, 30), (-10.4, 30), (0, -40)):
            s.bolt(x, y, 4.7, r=2.0, h=0.9, paint="brass")
    for m in (1, -1):
        s.tube([(17, 13 * m, 66), (20, 14 * m, 100), (15.5, 10 * m, 168)], 4.2, "steel", sides=10)
        s.tube([(18.5, 13.5 * m, 78), (20.4, 14 * m, 104), (18.6, 12.6 * m, 132)], 5.6, "dark", sides=10)
    s.lathe([(17, 184), (23.5, 186), (26.4, 190), (27.6, 212), (26.2, 215), (22.6, 215), (21.6, 196), (16, 196)], 28, ["ivory"] * 5 + ["dark"] * 2, bevel=0)
    with s.at(-27.2, 0, 202), s.frame((0, 1, 0), (0, 0, -1), (-1, 0, 0)):
        s.lathe([(5.0, -1.5), (5.0, 1.4), (3.8, 2.6), (0, 2.6)], 16, "brass", bevel=0)
    s.lathe([(0, 186), (14.5, 190), (14.5, 214), (13, 222)], 18, "rubber", bevel=0)
    s.lathe([(17.4, 216), (18.6, 218), (18.6, 223), (17.4, 225), (12, 225), (12, 216)], 22, ["steel", "ink", "steel", "dark", "dark"], bevel=0)
    if ace:
        # The ace up his sleeve.
        with s.at(23.6, 2, 214, roll=-3), s.frame((0, 1, 0), (0, 0, -1), (-1, 0, 0)):
            s.extrude([(-17, -19), (-15, -21), (15, -21), (17, -19), (17, 12), (-17, 12)], 1.0, "ivory", bevel=0.2)


def palm(s):
    """A right hand from the wrist to the knuckles, back up: a white glove, black inside."""
    def front(x):
        return 94.0 if x < 2 else 94.0 - (x - 2) * 0.42

    def loop(k, x0, x1, high, low):
        wide, mid = (x1 - x0) / 2, (x1 + x0) / 2
        return [(x + mid, -4.0 + (front(x + mid) + 4.0) * k, z) for x, _, z in oval(wide, high, low, 0, n=20, square=0.62)]
    rows = [loop(0.0, -18, 19, 11.0, 12.0), loop(0.07, -24, 25, 13.0, 14.4), loop(0.28, -33.0, 34, 14.4, 16.6), loop(0.60, -38, 41, 14.8, 15.6), loop(0.88, -38.5, 44.5, 14.0, 14.2),
            loop(0.985, -36, 42.0, 10.8, 11.2)]
    skin(s, rows, lambda k, i: "ivory" if 4 <= i < 16 else "ink", bevel=0.6)
    s.pod(15.4, 15.4, 15.4, "rubber", n=16, rings=8)
    for name, (x, y, z) in KNUCKLES.items():
        with s.at(x, y - 3, z + 1.5):
            s.pod(10.6, 12.0, 10.8, "ivory", n=14, rings=6)
    # Three darts down its back, as gloves have, and a spade by the wrist.
    for x0, x1, top in ((-17, -13.5, 74), (1.5, 1.5, 78), (20, 16.5, 72)):
        s.bar((x1, 36, 14.0), (x0, top, 13.6), 2.8, 1.5, "ink", bevel=0.4)
    with s.at(1.5, 19, 12.6, pitch=4):
        s.lathe([(10.5, 0), (10.5, 2.4), (9.2, 3.4), (8.0, 3.4), (7.7, 2.8), (0, 2.8)], 22, ["brass", "brass", "brass", "ink", "ink"], bevel=0)
        with s.at(0, 0.2, 2.5):
            s.extrude(spade(6.0), 0.9, "light", bevel=0)
    # Pads in the palm.
    with s.frame((1, 0, 0), (0, -1, 0), (0, 0, -1)):
        for points in ([(-4, 9), (-23, 13), (-31, 28), (-28, 46), (-15, 50), (-6, 34)], [(6, 9), (24, 11), (34, 30), (38, 52), (22, 50), (14, 32)], [(-35, 66), (-33, 83), (-2, 87), (-2, 66)],
                       [(0.5, 65), (0.5, 86), (38, 74), (39, 62)]):
            cx, cy = sum(x for x, _ in points) / len(points), -sum(y for _, y in points) / len(points)
            with s.at(cx, cy, 13.4):
                s.extrude([(x - cx, -y - cy) for x, y in points], 3.2, "rubber", top=0.90, bevel=0.7)


def phalanx(s, long, wide, tip):
    """A finger's bone, along +Y, its back +Z: a black joint and a white shell with a black pad."""
    w = wide / 2
    s.pod(w * 0.88, w * 0.88, w * 0.88, "rubber", n=12, rings=6)

    def loop(y, k, drop=0.0):
        return oval(w * k, w * 0.94 * k, w * 0.88 * k, y, n=14, square=0.28, lift=drop)
    a, b = w * 0.52, long - w * 0.46
    if tip:
        rows = [loop(a, 0.82), loop(a + 2.2, 0.99), loop(long * 0.55, 0.98), loop(long * 0.80, 0.87, -0.4), loop(long * 0.97, 0.66, -1.0), loop(long + 2.6, 0.34, -1.6)]
    else:
        rows = [loop(a, 0.82), loop(a + 2.4, 1.0), loop((a + b) / 2, 0.985), loop(b - 2.2, 0.97), loop(b, 0.82)]
    skin(s, rows, lambda k, i: "ink" if i in (13, 0, 1) and 0 < k < len(rows) - 2 else "ivory", bevel=0)
    if tip:
        with s.at(0, long * 0.60, w * 0.84, pitch=-9):
            s.extrude([(-w * 0.34, -4), (w * 0.34, -4), (w * 0.38, 3), (w * 0.2, 5.4), (-w * 0.2, 5.4), (-w * 0.38, 3)], 1.2, "light", bevel=0.3)


def fingers():
    """[(bone, its frame in the hand, how long, how wide, tip)] of a right hand at rest, fingers nearly straight, in the gloves' size."""
    chains = hand(bend=(6, 8, 6), spread=(-5, -1, 4, 9))
    across, up, out = Vector((1, 0, 0)), Vector((0, 0, 1)), []
    for name, chain in chains.items():
        name = name.capitalize()
        for k, (a, b) in enumerate(zip(chain, chain[1:])):
            y = (b - a).normalized()
            if name == "Thumb":
                back = up * 0.55 - across * 0.85
                z = (back - y * back.dot(y)).normalized()
                x = y.cross(z)
            else:
                x = (across - y * across.dot(y)).normalized()
                z = x.cross(y)
            wide = WIDE[name] * (1.22 if name == "Thumb" and k == 0 else 1 - 0.05 * k)
            out.append((f"{name}{k + 1}", Matrix.Translation(a) @ Matrix((x, y, z)).transposed().to_4x4(), (b - a).length, wide, k == 2))
    return out


def grip():
    """Where his right hand is, in the body's space."""
    return Matrix.Translation(WRIST) @ Matrix(PALM).transposed().to_4x4() @ Matrix.Diagonal((SIZE, SIZE, SIZE, 1))


def arm(s, side, m):
    """One arm. Drawn as his right; his left is its mirror image. m: 1 for his left."""
    def here(p):
        return (p[0] * -m, p[1], p[2])
    with s.at(scale=(-m, 1, 1)):
        with s.child(f"Clav{side}", here((-62, 4, 262))):
            with s.at(-122, 4, 258):
                s.pod(44, 38, 33, "ink", n=24, rings=10, square=0.15)
                with s.at(0, 0, 0):
                    s.plate(47, 41, 36, 3.0, "ruby", across=(-176, -4), up=(4, 62), n=14, rings=4)
            with s.at(*SHOULDER), s.frame((0, 1, 0), (0, 0, 1), (-1, 0, 0)):
                s.ring(28, 33.0, 40.0, 13.0, "ink", bevel=0.8, foot=True)
                with s.at(z=5):
                    s.ring(28, 39.6, 41.4, 3.4, "brass", bevel=0.3, foot=True)
        with s.child(f"Arm{side}", here(SHOULDER)), along(s, SHOULDER, ELBOW):
            upper(s)
        with s.child(f"Forearm{side}", here(ELBOW)), along(s, ELBOW, WRIST):
            fore(s, ace=side == "R")
        at = grip()
        with s.child(f"Hand{side}", here(WRIST)), placed(s, at):
            palm(s)
        for name, turn, long, wide, tip in fingers():
            with s.child(f"{name}{side}", here(at @ turn.translation)), placed(s, at @ turn):
                phalanx(s, long, wide, tip)


def body():
    s = Shape(71)
    hover(s)
    parents = {"Chest": "Waist", "Neck": "Chest", "Head": "Neck", "Tie": "Chest"}
    with s.child("Waist", (0, 0, 46)):
        waist(s)
    with s.child("Chest", (0, 0, 86)):
        chest(s)
    with s.child("Neck", (0, 8, 300)):
        neck(s)
    with s.child("Head", (0, 8, 362)):
        pass
    with s.child("Tie", (0, -62, 300)):
        tie(s)
    for side, m in (("L", 1), ("R", -1)):
        arm(s, side, m)
        parents |= {f"Clav{side}": "Chest", f"Arm{side}": f"Clav{side}", f"Forearm{side}": f"Arm{side}", f"Hand{side}": f"Forearm{side}"}
        for finger in LONG:
            parents |= {f"{finger}1{side}": f"Hand{side}", f"{finger}2{side}": f"{finger}1{side}", f"{finger}3{side}": f"{finger}2{side}"}
    return s, parents, dict(texture=2048, ao=20.0, feel=FEEL, pattern=quilt)


def playing_card():
    """One of his cards, 63 by 82 mm, lying with its face up (+Z) and its top away from you (+Y): a spade on both sides."""
    s = Shape(5)
    s.extrude([(-29, -41), (29, -41), (31.5, -38.5), (31.5, 38.5), (29, 41), (-29, 41), (-31.5, 38.5), (-31.5, -38.5)], 0.8, "ivory", bevel=0)
    for z, flip in ((0.7, 1), (0.1, -1)):
        with s.at(0, 0, z, scale=(1, 1, flip)):
            s.extrude([(-27, -37), (27, -37), (27, 37), (-27, 37)], 0.3, "ink", bevel=0)
            with s.at(0, 0, 0.2):
                s.extrude(spade(17), 0.3, "light", bevel=0)
    return s


def card():
    return playing_card(), {}, dict(texture=256, ao=6.0)


MODELS = {"Rival": body, "RivalHead": head, "RivalHat": hat, "RivalCard": card}


# MARK: Posing him

class Act:
    """One moment of him: his body, his face, where his hat is and what he holds."""

    def __init__(self, bones):
        from rig_kit import Pose
        self.body, self.face = Pose(bones["Rival"]), Pose(bones["RivalHead"])
        self.spun = {}

    def finger(self, side, name, bends, spread=0.0):
        """Bends a finger (degrees at each joint) and spreads it (+ toward the thumb)."""
        m = -1 if side == "R" else 1
        for k, bend in enumerate(bends):
            turn = BENT[f"{name}{k + 1}"]
            # A right hand's axes, mirrored for the left.
            x, z = (Vector((c[0] * -m, c[1], c[2])) for c in (turn.col[0].to_3d(), turn.col[2].to_3d()))
            r = Matrix.Rotation(math.radians(bend * m), 4, x)
            if k == 0 and spread:
                r = Matrix.Rotation(math.radians(-spread * m), 4, z) @ r
            self.body.spin(f"{name}{k + 1}{side}", r)

    def grip(self, side, shape):
        for name, (bends, spread) in HANDS[shape].items():
            self.finger(side, name, bends, spread)

    def reach(self, side, wrist, fingers, back, elbow=(0.6, 0.5, -0.8)):
        """His hand: where the wrist is, which way the fingers point and which way the back of it looks (model space)."""
        m = 1 if side == "L" else -1
        self.body.reach(f"Arm{side}", f"Forearm{side}", f"Hand{side}", wrist, bend=(elbow[0] * m, elbow[1], elbow[2]))

        def basis(f, b):
            f = Vector(f).normalized()
            b = Vector(b)
            b = (b - f * b.dot(f)).normalized()
            return Matrix((f, b, f.cross(b))).transposed()
        self.body.face(f"Hand{side}", basis(fingers, back) @ basis((0, 0, -1), (m, 0, 0)).transposed())

    def expression(self, top=(0, 0), low=(0, 0), slant=(0, 0), brow=(0, 0), frown=(0, 0), smile=(0, 0), jaw=0.0, look=(0, 0)):
        """Pairs are his left then his right. top, low: how far the lids are shut (0 to 1 is half the eye each). slant: degrees, + angry.
        brow: millimetres up, frown: degrees, + angry. smile: + up. look: where the eyes go, to his left and up (degrees)."""
        p = self.face
        for k, (side, m) in enumerate((("L", 1), ("R", -1))):
            p.turn(f"Eye{side}", pitch=-look[1], yaw=look[0])
            p.turn(f"LidTop{side}", pitch=50 * top[k], roll=-slant[k] * m)
            p.turn(f"LidLow{side}", pitch=-44 * low[k])
            p.move(f"Brow{side}", z=brow[k], y=-0.05 * abs(frown[k]))
            p.turn(f"Brow{side}", roll=-frown[k] * m)
            p.turn(f"Lip{side}", roll=-smile[k] * m)
        p.turn("Jaw", pitch=jaw)


BENT = {}
STRAIGHT, CURLED = ((4, 6, 4), 0), ((68, 84, 52), 0)
HANDS = {
    "rest": {"Thumb": ((6, 12, 10), 0), "Index": ((16, 24, 14), 0), "Middle": ((22, 30, 18), 0), "Ring": ((28, 34, 20), 0), "Little": ((32, 36, 22), 0)},
    "fist": {"Thumb": ((26, 40, 40), 0), "Index": ((72, 88, 56), 0), "Middle": ((74, 90, 56), 0), "Ring": ((76, 90, 56), 0), "Little": ((76, 88, 54), 0)},
    "open": {"Thumb": ((-6, 2, 0), 12), "Index": ((-4, 4, 2), 5), "Middle": ((-4, 4, 2), 0), "Ring": ((-3, 5, 2), -5), "Little": ((-2, 6, 4), -12)},
    "card": {"Thumb": ((24, 34, 26), 0), "Index": ((10, 10, 6), -3), "Middle": ((14, 12, 8), 3), "Ring": ((70, 82, 50), 0), "Little": ((74, 84, 50), 0)},
    "fan": {"Thumb": ((12, 22, 14), 0), "Index": ((34, 38, 20), 0), "Middle": ((38, 42, 22), 0), "Ring": ((42, 46, 26), 0), "Little": ((46, 50, 28), 0)},
    "point": {"Thumb": ((24, 42, 34), 0), "Index": ((2, 4, 2), 0), "Middle": ((72, 88, 54), 0), "Ring": ((74, 88, 54), 0), "Little": ((74, 86, 52), 0)},
}
FACES = {
    "cocky": dict(top=(0.55, 0.85), low=(0.10, 0.25), slant=(6, 2), brow=(3.5, -1), frown=(-8, 10), smile=(9, 3), look=(0, -4)),
    "furious": dict(top=(0.55, 0.55), low=(0.45, 0.45), slant=(24, 24), brow=(-3, -3), frown=(22, 22), smile=(-10, -10), jaw=5, look=(0, -3)),
    "laughing": dict(top=(0.95, 0.95), low=(0.62, 0.62), slant=(-8, -8), brow=(5, 5), frown=(-10, -10), smile=(10, 10), jaw=17),
    "shocked": dict(top=(-0.1, -0.1), low=(-0.05, -0.05), brow=(6, 6), frown=(-14, -14), smile=(-6, -6), jaw=14),
    "beaten": dict(top=(0.75, 0.75), low=(0.05, 0.05), slant=(-20, -20), brow=(2, 2), frown=(-22, -22), smile=(-13, -13), jaw=3, look=(0, -14)),
    "scheming": dict(top=(0.95, 0.60), low=(0.45, 0.30), slant=(14, 10), brow=(-2, 4), frown=(16, -4), smile=(2, 10), look=(16, -2)),
}


def figure(out=None, texture=None):
    """Builds all three. Returns {name: Bones} and {name: collection}."""
    from rig_kit import finish_rig
    bones, homes = {}, {}
    for name, make in MODELS.items():
        shape, parents, how = make()
        if texture:
            how["texture"] = min(how["texture"], texture)
        bones[name], homes[name] = finish_rig(name, shape, parents, out, **how)
    at = grip()
    for name, turn, *_ in fingers():
        BENT[name] = at @ turn
    return bones, homes


# MARK: Looking at him

def stand(act, bones, homes, at=Matrix.Identity(4), tilt=(-7, 5, 6), lift=0.0):
    """Copies of his parts, posed, in metres. tilt: the hat's pitch, roll and yaw; lift: how far it's off his head."""
    import bpy
    from rig_kit import turned
    act.body.solve()
    act.face.solve()
    made = []

    def put(home, pose, over):
        for o in homes[home].objects:
            bone = o.name.split(".")[0]
            known = bone in pose.bones.parent
            pivot = pose.bones.pivot[bone] if known else Vector()
            m = over @ pose.world(bone if known else "root") @ Matrix.Translation(pivot)
            c = o.copy()
            c.parent, c.hide_render = None, False
            c.matrix_world = at @ Matrix.Scale(MM, 4) @ m @ Matrix.Scale(1 / MM, 4)
            bpy.context.scene.collection.objects.link(c)
            made.append(c)
    eye = Matrix.Identity(4)
    put("Rival", act.body, eye)
    head = act.body.world("Head") @ Matrix.Translation(act.body.bones.pivot["Head"])
    put("RivalHead", act.face, head)
    put("RivalHat", HatPose(bones["RivalHat"]), head @ act.face.world("Hat") @ Matrix.Translation(act.face.bones.pivot["Hat"]) @ Matrix.Translation((0, 0, lift)) @ turned(*tilt))
    return made


def HatPose(bones):
    from rig_kit import Pose
    return Pose(bones)


def tips(side):
    """The end of each finger of a hand at rest, in the body's space."""
    out = {}
    for name, turn, long, _, tip in fingers():
        if tip:
            p = grip() @ turn @ Vector((0, long, 0))
            out[name[:-1]] = Vector((-p.x, p.y, p.z)) if side == "L" else p
    return out


def holding(act, side, cards):
    """Cards in a hand: [(matrix in the hand's space, mm)]. Returns objects to add to what stand() made."""
    import bpy
    made = []
    me = bpy.data.meshes.get("PlayingCard")
    if not me:
        for home in (model_kit.finish("PlayingCard", playing_card(), texture=256, floor=False),):
            me = home.objects[0].data
            for o in home.objects:
                o.hide_render = True
        me.name = "PlayingCard"
    # The hand's own axes: fingers +Y, its back +Z, a right hand (mirrored for the left).
    at = grip()
    if side == "L":
        at = Matrix.Diagonal((-1, 1, 1, 1)) @ at @ Matrix.Diagonal((-1, 1, 1, 1))
    hand_now = act.body.world(f"Hand{side}") @ at
    for m in cards:
        o = bpy.data.objects.new("Card", me)
        o.matrix_world = Matrix.Scale(MM, 4) @ hand_now @ m @ Matrix.Scale(1 / MM, 4)
        bpy.context.scene.collection.objects.link(o)
        made.append(o)
    return made


def fan(n=4):
    """Where the cards of a fan are in a left hand."""
    out = []
    for i in range(n):
        a = (i - (n - 1) / 2) * 17.0
        out.append(Matrix.Translation((-8, 62, -24 - 1.3 * i)) @ Matrix.Rotation(math.radians(a), 4, "Z") @ Matrix.Translation((0, 46, 0)))
    return out


def acting(bones, mood="cocky", hands="fan"):
    """How he waits for you to play: cards in his left hand, one more held up in his right."""
    act = Act(bones)
    b = act.body
    b.turn("Waist", pitch=3, yaw=-4)
    b.turn("Chest", pitch=4, roll=-3, yaw=-4)
    b.turn("Neck", pitch=2, roll=4)
    b.turn("Head", pitch=2, roll=5, yaw=8)
    act.reach("L", (118, -196, 176), fingers=(-0.55, -0.10, 0.85), back=(0.10, -1, 0.05), elbow=(0.9, 0.5, -0.6))
    act.grip("L", "fan")
    act.reach("R", (-196, -150, 282), fingers=(0.16, -0.22, 1), back=(-0.35, 0.95, 0.2), elbow=(0.9, 0.3, -0.9))
    act.grip("R", "card")
    act.expression(**FACES[mood])
    return act


def stage(homes, folder, row=False):
    """The light, a wall and a camera. Returns shoot(name, at, aim, lens, wide, high, across). row: for many of him side by side, seen
    from far off (across: how many metres the picture shows)."""
    import bpy
    os.makedirs(folder, exist_ok=True)
    scene = bpy.context.scene
    for home in homes.values():
        for o in home.objects:
            o.hide_render = True
    for m in bpy.data.materials:
        for key, rgb, strength in (("Light", (1.0, 0.030, 0.022), 7.0), ("Accent", (1.0, 0.040, 0.020), 3.0)):
            if m.name.split(".")[0] == key and m.use_nodes:
                b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
                b.inputs["Base Color"].default_value = b.inputs["Emission Color"].default_value = (*rgb, 1)
                b.inputs["Emission Strength"].default_value = strength
    world = bpy.data.worlds.new("Room")
    world.use_nodes = True
    sky = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    sky.inputs[0].default_value, sky.inputs[1].default_value = (0.42, 0.44, 0.50, 1), 0.42
    scene.world = world

    def lamp(name, at, aim, size, power, colour):
        light = bpy.data.lights.new(name, "SUN" if row else "AREA")
        if row:
            # As bright on him as the lamp is from where it stands.
            light.angle, light.energy = 0.3, power / (Vector(at) - Vector(aim)).length_squared / math.pi
        else:
            light.size, light.energy = size, power
        light.color = colour
        o = bpy.data.objects.new(name, light)
        o.location = at
        o.rotation_euler = (Vector(aim) - o.location).to_track_quat("-Z", "Y").to_euler()
        scene.collection.objects.link(o)
    lamp("Key", (-0.9, -1.1, 1.25), (0, 0, 0.35), 0.5, 30, (1, 0.94, 0.86))
    lamp("Fill", (1.1, -1.0, 0.5), (0, 0, 0.3), 0.8, 7, (0.72, 0.84, 1))
    lamp("Rim", (0.8, 0.9, 0.9), (0, 0, 0.35), 0.5, 34, (0.62, 0.80, 1))
    lamp("RimRed", (-0.9, 0.7, 0.4), (0, 0, 0.3), 0.5, 16, (1, 0.25, 0.2))
    if not row:
        wall = bpy.data.meshes.new("Wall")
        wall.from_pydata([(-6, 2.2, -3), (6, 2.2, -3), (6, 2.2, 5), (-6, 2.2, 5)], [], [(0, 1, 2, 3)])
        wall.materials.append(model_kit.flat_material("Wall", (0.05, 0.055, 0.075), roughness=0.9))
        scene.collection.objects.link(bpy.data.objects.new("Wall", wall))
    eye = bpy.data.objects.new("Eye", bpy.data.cameras.new("Eye"))
    eye.data.clip_start = 0.01
    scene.collection.objects.link(eye)
    scene.camera = eye
    scene.render.engine = "CYCLES"
    scene.cycles.device, scene.cycles.samples, scene.cycles.use_denoising = "CPU", int(os.environ.get("SAMPLES", 40)), True
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"

    def shoot(name, at, aim, lens, wide, high, across=None):
        eye.location = at
        eye.rotation_euler = (Vector(aim) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
        eye.data.lens = lens
        if across:
            eye.data.type, eye.data.ortho_scale = "ORTHO", across
        r = scene.render
        r.resolution_x, r.resolution_y = wide, high
        r.image_settings.file_format, r.image_settings.quality = "JPEG", 92
        r.filepath = os.path.join(folder, f"rival-{name}.jpg")
        bpy.ops.render.render(write_still=True)
        print(f"LOOK rival-{name}.jpg")
    return shoot


def look(folder, bones, homes):
    """Pictures of him: a portrait, his whole figure, the way you see him over the board, and his faces."""
    import bpy
    shoot = stage(homes, folder)
    scene = bpy.context.scene
    shots = {
        "portrait": ("cocky", (-0.30, -1.15, 0.50), (0.0, -0.02, 0.405), 95, 1100, 1200),
        "figure": ("cocky", (0.0, -1.9, 0.44), (0.0, 0, 0.27), 60, 1200, 1100),
        "side": ("cocky", (1.45, -0.95, 0.52), (0.0, -0.05, 0.32), 70, 1100, 1100),
        "face": ("cocky", (0.02, -0.80, 0.445), (0.006, 0, 0.425), 100, 1000, 1000),
        "hands": ("cocky", (-0.28, -0.85, 0.50), (-0.03, -0.17, 0.28), 62, 1300, 900),
        "back": ("cocky", (0.7, 1.5, 0.7), (0.0, 0, 0.27), 60, 1000, 1000),
    }
    only = os.environ.get("SHOTS")
    only = only.split(",") if only else list(shots) + ["seat"] + list(FACES)

    def clear(made):
        for o in made:
            bpy.data.objects.remove(o, do_unlink=True)
    made = []
    for name, (mood, *camera) in shots.items():
        if name not in only:
            continue
        if not made:
            act = acting(bones, mood)
            made = stand(act, bones, homes) + holding(act, "L", fan()) + holding(act, "R", [CARD_UP])
        shoot(name, *camera)
    clear(made)
    for mood in FACES:
        if mood in only:
            act = Act(bones)
            act.body.turn("Head", pitch=2, roll=3 if mood in ("cocky", "scheming") else 0, yaw=10)
            act.expression(**FACES[mood])
            made = stand(act, bones, homes)
            shoot(f"mood-{mood}", (0.02, -0.95, 0.46), (0.0, 0, 0.435), 100, 640, 640)
            clear(made)
    if "seat" in only:
        # The board, 72 by 48 cm, him 28 cm behind it, and your eye where it is when you sit at the other end.
        act = acting(bones)
        by = Matrix.Translation((0, 0.64, 0.05))
        made = stand(act, bones, homes, by)
        for o in holding(act, "L", fan()) + holding(act, "R", [CARD_UP]):
            o.matrix_world = by @ o.matrix_world
            made.append(o)
        for name, corners, rgb in (("Yours", (-0.24, -0.36, 0.24, 0), (0.03, 0.06, 0.16)), ("Theirs", (-0.24, 0, 0.24, 0.36), (0.16, 0.03, 0.03)), ("Board", (-0.255, -0.375, 0.255, 0.375), (0.01, 0.01, 0.012))):
            x0, y0, x1, y1 = corners
            z = 0.0 if name != "Board" else -0.002
            me = bpy.data.meshes.new(name)
            me.from_pydata([(x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z)], [], [(0, 1, 2, 3)])
            me.materials.append(model_kit.flat_material(name, rgb, roughness=0.4))
            o = bpy.data.objects.new(name, me)
            scene.collection.objects.link(o)
            made.append(o)
        me = bpy.data.meshes.new("Score")
        me.from_pydata([(-0.13, 0.39, 0.17), (0.13, 0.39, 0.17), (0.13, 0.39, 0.29), (-0.13, 0.39, 0.29)], [], [(0, 1, 2, 3)])
        me.materials.append(model_kit.flat_material("Score", (0.012, 0.016, 0.04), roughness=0.6))
        o = bpy.data.objects.new("Score", me)
        scene.collection.objects.link(o)
        made.append(o)
        shoot("seat", (0, -0.78, 0.46), (0, 0.45, 0.16), 24, 1400, 1100)
        clear(made)


CARD_UP = Matrix.Translation((-12, 168, 1)) @ Matrix.Rotation(math.radians(-8), 4, "Z")


def main():
    import bpy
    out = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv and len(sys.argv) > sys.argv.index("--") + 1 else None
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    texture = int(os.environ["TEXTURE"]) if os.environ.get("TEXTURE") else None
    if os.environ.get("LOOK"):
        look(os.environ["LOOK"], *figure(texture=texture))
    if out:
        figure(out, texture)
    print("OWN_RIVAL_DONE")


if __name__ == "__main__":
    main()
