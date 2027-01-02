"""The board, built here from nothing: three floors (the docks' cargo deck, Chrome Heights' landing deck, the Core's reactor
floor), the docks' painted edge, and the rim round them all.

A floor is modelled for real: plates with chamfers, vents, grates, bolts. measure() looks at it from straight above, and
arena_paint.py turns what it sees into the pictures the game lays on the board: 720 x 720 mm, the board's middle in the
middle, the enemy's end at the top.

    ONLY=heights,rim SIZE=1024 blender -b --factory-startup --python tools/assets/own_arena.py -- <folder>

writes <folder>/tex/deck_*.jpg and <folder>/out/BoardRim.usdz. With LOOK=<folder> it also lays each of those floors out as a
whole board on a table, robots and all, and takes its picture from the player's chair (FIGHT and VIEWS, below).

Millimetres and Blender's axes: x to the right, y away from you (the enemy's end is +y), z up from the top of the deck.
"""
import json
import math
import os
import sys
import tempfile
from contextlib import contextmanager

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.geometry import tessellate_polygon

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import arena_paint  # noqa: E402
from model_kit import FRONT, MM, PAINT, PAINTS, Nodes, Shape, code, export, finish, flat_material  # noqa: E402

for title, (rgb, _, chip, _) in arena_paint.PAINTS.items():
    if title not in PAINT:
        PAINTS.append(title)
    PAINT[title] = (rgb, chip)
for title, look in {"gun": ((0.118, 0.124, 0.138), 0.85), "titan": ((0.345, 0.340, 0.330), 0.65), "black": ((0.024, 0.025, 0.029), 0.35)}.items():
    PAINTS.append(title)
    PAINT[title] = look


# MARK: Outlines

def ccw(loop):
    """The loop, counter-clockwise."""
    area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(loop, loop[1:] + loop[:1]))
    return list(loop) if area > 0 else list(loop)[::-1]


def grow(loop, by):
    """A counter-clockwise loop moved outward (or in, by less than 0) all round."""
    out = []
    for a, b, c in zip(loop[-1:] + loop[:-1], loop, loop[1:] + loop[:1]):
        d0, d1 = (Vector((q[0] - p[0], q[1] - p[1])).normalized() for p, q in ((a, b), (b, c)))
        n0, n1 = Vector((d0.y, -d0.x)), Vector((d1.y, -d1.x))
        m = (n0 + n1) * (by / max(0.25, 1 + n0.dot(n1)))
        out.append((b[0] + m.x, b[1] + m.y))
    return out


def turned(points, degrees, x=0.0, y=0.0):
    c, s = math.cos(math.radians(degrees)), math.sin(math.radians(degrees))
    return [(x + u * c - v * s, y + u * s + v * c) for u, v in points]


def cornered(x, y, length, width, corner, degrees=0.0):
    """A long rectangle with its corners cut."""
    a, b, k = length / 2, width / 2, corner
    return turned([(-a + k, -b), (a - k, -b), (a, -b + k), (a, b - k), (a - k, b), (-a + k, b), (-a, b - k), (-a, -b + k)], degrees, x, y)


# MARK: Floors

class Deck(Shape):
    """A floor in the making: a Shape that remembers what each of its parts is, for arena_paint."""

    def __init__(self, seed):
        super().__init__(seed)
        self.parts, self.now = [{}], {}

    @contextmanager
    def being(self, **what):
        """Parts made inside are said to be this: angle (which way the grain or the pattern runs, degrees), kind, pitch..."""
        before = self.now
        self.now = before | what
        yield
        self.now = before

    def solid(self, verts, faces, paint, **kw):
        me = dict(self.now)
        me["angle"] = round(me.get("angle", 0.0) + math.degrees(math.atan2(self.matrix[1][0], self.matrix[0][0])), 2)
        me["x"], me["y"] = round(self.matrix[0][3], 2), round(self.matrix[1][3], 2)
        self.parts.append(me)
        super().solid(verts, faces, paint, **(kw | {"shade": float(len(self.parts) - 1)}))

    def bed(self, top=-2.0):
        """What's under the plates."""
        with self.at(z=top - 1):
            self.box(760, 760, 1, "pit", bevel=0)

    def slab(self, loop, paint, top=0.0, thick=1.9, gap=1.3, edge=0.75, holes=(), **what):
        """A plate lying flat: a closed loop of points less half the gap to its neighbours, with chamfered edges, and holes
        in it. top: how high its face lies."""
        rings = [(grow(ccw(loop), -gap / 2), -1)] + [(ccw(h), 1) for h in holes]
        verts, faces, upper, lower = [], [], [], []
        for ring, out in rings:
            n, k = len(ring), len(verts)
            face = grow(ring, out * edge)
            verts += [(x, y, top - thick) for x, y in ring] + [(x, y, top - edge) for x, y in ring] + [(x, y, top) for x, y in face]
            for i in range(n):
                j = (i + 1) % n
                for a in (0, n):
                    quad = (k + a + i, k + a + j, k + a + n + j, k + a + n + i)
                    faces.append(quad if out < 0 else quad[::-1])
            lower.append((ring, k))
            upper.append((face, k + 2 * n))
        for loops, up in ((upper, True), (lower, False)):
            number = [first + i for points, first in loops for i in range(len(points))]
            for tri in tessellate_polygon([[Vector((x, y, 0)) for x, y in points] for points, _ in loops]):
                faces.append(tuple(number[i] for i in (tri if up else tri[::-1])))
        spots = [[[round(c, 2) for c in (self.matrix @ Vector((x, y, 0)))[:2]] for x, y in points] for points, _ in upper]
        with self.being(loops=spots, **what):
            self.solid(verts, faces, paint, bevel=0)

    def screw(self, x, y, r=1.55, top=0.0, turn=0.0):
        """A socket screw let into a plate."""
        with self.at(x, y, top):
            self.prism(14, r + 0.55, 0.02, "pit", bevel=0)
            self.prism(14, r, 0.14, "screw", bevel=0.12)
            with self.at(z=0.13):
                self.prism(6, r * 0.52, 0.03, "pit", bevel=0, turn=turn)

    def screws(self, loop, inset=6.5, r=1.55, top=0.0):
        """One in every corner of a plate."""
        for i, (x, y) in enumerate(grow(ccw(loop), -inset)):
            self.screw(x, y, r, top, turn=37 * i)

    def fins(self, x, y, length, width, turn=0.0, pitch=2.9, top=-0.3):
        """Blades across a long opening. Gives the opening, for the plate round it."""
        n = max(1, int((length - 1) / pitch))
        with self.at(x, y, top - 1.5, yaw=turn), self.being(angle=90):
            for i in range(n):
                with self.at((i + 0.5 - n / 2) * pitch):
                    self.box(pitch * 0.46, width + 0.8, 1.5, "fin", bevel=0.3)
        return cornered(x, y, length, width, 1.4, turn)

    def bolts(self, x, y, length, width, along, across=2, r=1.6, top=0.0):
        """Hexagon heads round a bolted plate: along of them on each long side, across on each short one (corners and all)."""
        spots = {(round((i / (along - 1) - 0.5) * length, 2), side * width / 2) for i in range(along) for side in (-1, 1)}
        spots |= {(side * length / 2, round((i / (across - 1) - 0.5) * width, 2)) for i in range(across) for side in (-1, 1)}
        for i, (u, v) in enumerate(sorted(spots)):
            with self.at(x + u, y + v, top):
                self.prism(12, r * 1.45, 0.10, "screw", bevel=0)
                self.prism(6, r, 0.42, "screw", bevel=0.14, turn=23 * i)

    def weld(self, a, b, wide=1.7, high=0.42):
        """A bead of weld from a to b."""
        d = Vector((b[0] - a[0], b[1] - a[1]))
        section = [(-wide, -0.05), (-wide * 0.62, high * 0.62), (0, high), (wide * 0.62, high * 0.62), (wide, -0.05)]
        with self.at((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, yaw=math.degrees(math.atan2(d.y, d.x))), self.being(kind=3, across=wide):
            n, l = len(section), d.length / 2
            verts = [(x, y, z) for x in (-l, l) for y, z in section]
            self.solid(verts, [tuple(range(n)), tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)], "bead", bevel=0)

    def pane(self, x, y, length, width, turn=0.0, corner=1.6):
        """A strip of black glass lying flush. Gives its opening."""
        hole = cornered(x, y, length, width, corner, turn)
        self.slab(hole, "pane", top=-0.10, gap=0.5, edge=0.6)
        return hole

    def cover(self, x, y, length, width, turn=0.0, paint="satin", corner=4.0):
        """A service cover let into a plate: four screws and a finger pull. Gives its opening."""
        hole = cornered(x, y, length, width, corner, turn)
        pull = cornered(*turned([(length / 2 - 9.5, 0)], turn, x, y)[0], 4.6, 11, 1.6, turn)
        self.slab(hole, paint, top=-0.05, thick=1.5, gap=0.9, edge=0.5, holes=[pull], angle=turn + 90)
        for u, v in turned([(i * (length / 2 - 4.2), j * (width / 2 - 4.2)) for i in (-1, 1) for j in (-1, 1)], turn, x, y):
            self.screw(u, v, 1.15, -0.05, turn=u + v)
        return hole


def heights():
    """Chrome Heights: the landing deck on top of a tower, cut in two by the gap. Each half the same, turned about."""
    s = Deck(11)
    s.bed()
    for half in (0, 180):
        with s.at(yaw=half):
            landing(s)
    return s


def landing(s):
    """Your half, from the gap to your edge: an eight-sided pad, and everything round it cut to its lines."""
    middle, t = 196.0, math.tan(math.radians(22.5))
    r0, r1, r2, r3 = 120.0, 102.0, 98.4, 36.0  # the pad's frame, an inlay, its petals, the hub

    def eight(a):
        return [(x, y - middle) for x, y in ((a, -a * t), (a, a * t), (a * t, a), (-a * t, a), (-a, a * t), (-a, -a * t), (-a * t, -a), (a * t, -a))]

    def piece(k, outer, inner):
        o, i = eight(outer), eight(inner)
        return [i[k], o[k], o[(k + 1) % 8], i[(k + 1) % 8]]

    def spot(k, r, side=0.0):
        a = math.radians(45 * k)
        return r * math.cos(a) - side * math.sin(a), r * math.sin(a) + side * math.cos(a) - middle

    # The pad.
    for k in range(8):
        frame = piece(k, r0, r1)
        holes = [s.pane(*spot(k, (r0 + r1) / 2), 66, 7.0, 45 * k + 90)] if k % 2 else []
        s.slab(frame, "anodised", holes=holes, angle=45 * k + 90)
        for side in (-1, 1):
            s.screw(*spot(k, (r0 + r1) / 2, side * (40.5 if k % 2 else 36)), 1.4, turn=20 * k)
        petal = piece(k, r2, r3)
        if k % 2:
            field = grow(ccw(petal), -9.0)
            s.slab(petal, "satin", holes=[field], angle=45 * k)
            s.slab(field, "grip", top=-0.12, gap=0.7, edge=0.4, kind=0, pitch=3.1, angle=45 * k + 90)
        else:
            s.slab(petal, "pale", angle=45 * k, groove=6.5)
            for side in (-1, 1):
                s.screw(*spot(k, r2 - 11.5, side * 25.5), 1.3, turn=11 * k)
    s.slab(eight(r1), "inlay", top=-0.05, gap=0.9, edge=0.3, holes=[eight(r2 + 0.45)])
    s.slab(eight(r3), "inlay", top=-0.05, gap=0.9, edge=0.3, holes=[eight(r3 - 2.6)])
    s.slab(eight(r3 - 3.0), "anodised", holes=[eight(13.0)] + [s.pane(*spot(k, 22.5), 11, 4.2, 45 * k + 90, 1.0) for k in range(8)], angle=0)
    s.slab(eight(13.0), "pale", top=0.1, gap=0.9, edge=0.6, angle=0, groove=3.4)
    s.screw(0, -middle, 3.0, 0.1, turn=15)
    for k in range(8):
        a = math.radians(45 * k + 22.5)
        s.screw(30.2 * math.cos(a), 30.2 * math.sin(a) - middle, 1.1, turn=13 * k)

    # Along the drop: dark plates with slanted ends, then an inlay from side to side.
    ends = [57, 147, 237, 327, 420]
    s.slab([(-57, -28), (57, -28), (33, -52), (-33, -52)], "anodised", angle=0)
    for a, b in zip(ends, ends[1:]):
        for m in (1, -1):
            s.slab([(m * a, -28), (m * b, -28), (m * (b - 24), -52), (m * (a - 24), -52)], "anodised", angle=0)
    for x in ends[:-1]:
        for m in (1, -1):
            for dx in (-9.5, 9.5):
                s.screw(m * (x - 12) + dx, -44, 1.4, turn=x)
    s.slab([(-380, -52), (380, -52), (380, -55.4), (-380, -55.4)], "inlay", top=-0.05, gap=0.9, edge=0.3)

    # Round the pad. e: where its straight sides end.
    e = r0 * t
    near, far, top, bottom = middle - e, middle + e, middle - r0, middle + r0
    hole = s.fins(0, -(55.4 + top) / 2, 62, 8)
    s.slab([(-e, -55.4), (e, -55.4), (e, -top), (-e, -top)], "satin", holes=[hole], angle=0)
    s.slab([(-e, -bottom), (e, -bottom), (e, -380), (-e, -380)], "satin", angle=0, groove=8.0)
    for m in (1, -1):
        def plate(points, paint, holes=(), angle=0.0, **what):
            s.slab([(m * x, -v) for x, v in points], paint, holes=holes, angle=m * angle, **what)

        corner = 55.4 + near - r0  # how far out the 45-degree cut reaches the inlay: x + v there
        cut = near + r0 - 55.4
        hole = s.fins(m * 97, -99, 60, 11, m * -45)
        plate([(e, 55.4), (cut, 55.4), (r0, near), (e, top)], "satin", [hole], -45)
        hole = s.cover(m * 111, -307, 56, 26, m * 45)
        plate([(e, bottom), (r0, far), (380 - far + r0, 380), (e, 380)], "satin", [hole], angle=45, groove=8.0)
        s.screws([(m * x, -v) for x, v in ((e, bottom), (r0, far), (360 - far + r0, 360), (e, 360))], 8.5)
        wing = 186.0
        hole = s.pane(m * 175, -middle, 118, 7.0, 90)
        plate([(r0, near), (wing, near + r0 - wing), (wing, far - r0 + wing), (r0, far)], "pale", [hole], 90)
        for v in (near + 8, far - 8):
            s.screw(m * (r0 + 7.5), -v, 1.4, turn=v)
        hole = s.cover(m * 252, -99, 48, 26, 90 + 90 * m)
        plate([(wing, near + r0 - wing), (cut, 55.4), (290, 55.4), (290, 178), (wing, 178)], "satin", [hole], angle=0, groove=8.0)
        field = [(202, 194), (274, 194), (274, 304), (256, 322), (220, 322), (202, 304)]
        plate([(wing, 178), (290, 178), (290, 380), (380 - far + r0, 380), (wing, far - r0 + wing)], "satin", [[(m * x, -v) for x, v in field]], 90)
        plate(field, "grip", top=-0.12, gap=0.7, edge=0.4, kind=1, pitch=4.6, angle=45)
        hole = s.fins(m * 325, -152, 96, 14, 90)
        plate([(290, 55.4), (380, 55.4), (380, 250), (290, 250)], "satin", [hole], 90)
        plate([(290, 250), (380, 250), (380, 380), (290, 380)], "pale", angle=0, groove=8.0)
        for x, v in ((298, 64), (298, 241), (298, 259), (282, 64), (282, 170), (194, 170), (194, 186), (282, 186)):
            s.screw(m * x, -v, 1.4, turn=x + v)


def docks():
    """Neon Docks: the cargo deck of something very big. Welded plates laid like bricks, with what a cargo deck needs."""
    s = Deck(23)
    s.bed()
    ys = (-400, -262, -130, 0, 124, 258, 400)
    rows = ((-400, -228, -62, 108, 282, 400), (-400, -300, -146, 20, 186, 352, 400), (-400, -232, -70, 96, 262, 400),
            (-400, -318, -152, 12, 178, 344, 400), (-400, -240, -84, 88, 250, 400), (-400, -300, -140, 30, 196, 400))
    # What's let into which plate: (row, plate): [(what, x and y from the plate's middle, turn)].
    pair = [(socket, -48, 0, 0), (socket, 48, 0, 0)]
    fittings = {(0, 1): [(treadplate, 0, 0, 0)], (0, 3): [(grate, 0, 18, 0)], (0, 0): pair,
                (1, 1): pair, (1, 3): [(hatch, 0, 0, 0)],
                (2, 0): pair, (2, 1): [(grate, 4, 0, 90)], (2, 3): pair,
                (3, 2): pair, (3, 3): [(treadplate, 0, 0, 0)], (3, 4): pair,
                (4, 1): [(hatch, 0, 0, 180)], (4, 3): pair, (4, 4): [(grate, 0, -16, 0)],
                (5, 1): pair, (5, 3): [(grate, 0, -8, 0)], (5, 4): [(treadplate, 0, 0, 0)]}
    for j, xs in enumerate(rows):
        y0, y1 = ys[j], ys[j + 1]
        for i, (x0, x1) in enumerate(zip(xs, xs[1:])):
            holes = [fit(s, (x0 + x1) / 2 + x, (y0 + y1) / 2 + y, turn) for fit, x, y, turn in fittings.get((j, i), ())]
            s.slab([(x0, y0), (x1, y0), (x1, y1), (x0, y1)], "deck", holes=holes, gap=1.0, edge=0.4, angle=0, row=j, col=i)
            if i:
                s.weld((x0, y0 + 1.2), (x0, y1 - 1.2))
        if j:
            s.weld((-380, y0), (380, y0), 2.0, 0.5)
    for x, y, w, h in ((44, -48, 46, 28), (-196, -110, 24, 30), (214, 158, 30, 40)):  # repairs
        s.slab([(x - w / 2, y - h / 2), (x + w / 2, y - h / 2), (x + w / 2, y + h / 2), (x - w / 2, y + h / 2)], "patch", top=0.32, thick=0.5, gap=0, edge=0.2)
        for a, b in (((-1, -1), (1, -1)), ((1, -1), (1, 1)), ((1, 1), (-1, 1)), ((-1, 1), (-1, -1))):
            s.weld((x + a[0] * w / 2, y + a[1] * h / 2), (x + b[0] * w / 2, y + b[1] * h / 2), 1.0, 0.34)
    return s


def socket(s, x, y, turn):
    """A lashing socket: a clover-shaped hole with a cross in it, for a hook."""
    hole = [(x + r * math.cos(a), y + r * math.sin(a)) for a, r in ((math.radians(7.5 * i), 3.9 + 2.5 * abs(math.sin(math.radians(15 * i)))) for i in range(48))]
    s.slab(ring_of(x, y, 8.6, 24), "patch", top=0.16, thick=0.4, gap=0, edge=0.14, holes=[hole])
    with s.at(x, y, -1.0):
        for a in (0, 90):
            with s.at(yaw=a):
                s.box(12.6, 1.35, 0.72, "worn", bevel=0.3)
        s.prism(12, 1.5, 0.80, "worn", bevel=0.3)
    return hole


def ring_of(x, y, r, n):
    return [(x + r * math.cos(2 * math.pi * i / n), y + r * math.sin(2 * math.pi * i / n)) for i in range(n)]


def grate(s, x, y, turn):
    """A drain: flat bars on edge in a frame."""
    s.slab(cornered(x, y, 100, 23, 2.4, turn), "worn", top=0.14, thick=0.6, gap=0.6, edge=0.2, holes=[cornered(x, y, 90, 13, 1.0, turn)], angle=turn)
    with s.at(x, y, -1.4, yaw=turn), s.being(angle=90):
        for i in range(25):
            with s.at((i - 12) * 3.6):
                s.box(1.25, 13.6, 1.42, "worn", bevel=0.25)
        for v in (-2.6, 2.6):
            with s.at(0, v, 0.55), s.being(angle=0):
                s.box(90.6, 0.9, 0.7, "worn", bevel=0.2)
        for u in (-47.6, 47.6):
            with s.at(u, 0, 1.54):
                s.prism(12, 1.3, 0.12, "screw", bevel=0.1)
    return cornered(x, y, 98, 21, 2.0, turn)


def treadplate(s, x, y, turn):
    """A cover of tread plate, bolted down over an opening."""
    s.slab(cornered(x, y, 116, 82, 5, turn), "treadplate", top=0.30, thick=0.8, gap=1.0, edge=0.3, kind=2, pitch=5.2, angle=turn)
    s.bolts(x, y, 105, 71, 5, 4, top=0.30)
    return cornered(x, y, 112, 78, 4, turn)


def hatch(s, x, y, turn):
    """A way down: a cover with a rim, two hinges, two catches and a handle let into it."""
    hole = cornered(x, y, 78, 62, 9, turn)
    s.slab(cornered(x, y, 90, 74, 11, turn), "worn", top=0.18, thick=0.7, gap=0, edge=0.3, holes=[hole])
    grip = cornered(x, y - 13 * math.cos(math.radians(turn)), 19, 7.5, 3, turn)
    panel = cornered(x, y, 58, 42, 6, turn)
    s.slab(hole, "patch", top=0.36, thick=1.2, gap=1.5, edge=0.5, holes=[panel], angle=turn)
    s.slab(panel, "patch", top=0.05, thick=1.0, gap=0.0, edge=0.25, holes=[grip], angle=turn)
    with s.at(x, y, 0, yaw=turn):
        with s.at(0, -13, -1.0):
            s.box(20, 2.0, 0.85, "worn", bevel=0.5)
        for u in (-22, 22):
            with s.at(u, 33, 0.1):
                s.box(13, 9, 0.30, "worn", bevel=0.2)
                with s.at(-6.5, 0, -1.0), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                    s.prism(12, 1.5, 13, "worn", bevel=0, foot=True)
            with s.at(u * 0.8, -33.5, 0.1):
                s.box(6.5, 8, 0.32, "worn", bevel=0.25)
                with s.at(0, 0.8, 0.32):
                    s.prism(6, 1.7, 0.16, "screw", bevel=0.1)
    return cornered(x, y, 86, 70, 10, turn)


def core():
    """The Core: the floor over the reactor. Armour in rings round the shaft, cut by six ducts that carry its cables."""
    s = Deck(37)
    s.bed(-2.4)

    def sector(r0, r1, a0, a1, d0=0.0, d1=0.0):
        """A piece of a ring. d0, d1: how far its two ends keep off the line through the middle there (for a duct)."""
        out = []
        for r, back in ((r0, False), (r1, True)):
            b0, b1 = math.radians(a0) + math.asin(d0 / r), math.radians(a1) - math.asin(d1 / r)
            n = max(1, round((b1 - b0) * r / 9))
            arc = [(r * math.cos(b0 + (b1 - b0) * i / n), r * math.sin(b0 + (b1 - b0) * i / n)) for i in range(n + 1)]
            out += arc if back else arc[::-1]
        return ccw(out)

    def spot(r, a, side=0.0):
        """A place on a ring: side mm along it from the angle a."""
        a = math.radians(a) + side / r
        return r * math.cos(a), r * math.sin(a)

    def big_bolt(r, a, size=3.3, top=0.0, side=0.0):
        """A bolt sunk into a plate, washer and all. Gives the bore, for the plate round it."""
        x, y = spot(r, a, side)
        with s.at(x, y, top - 1.3):
            s.prism(20, size * 1.62, 0.42, "rail", bevel=0.15)
            with s.at(z=0.42):
                s.prism(6, size * 1.12, 0.82, "bolt", bevel=0.32, turn=a * 7 % 60)
                with s.at(z=0.82):
                    s.prism(16, size * 0.55, 0.04, "rail", bevel=0)
        return ring_of(x, y, size * 1.9, 24)
    duct = 9.0  # half a duct's width, frame and all
    for k in range(6):
        way, a = 30 + 60 * k, 30 + 60 * k
        ends = [(r0, r1, [a + 60 * i / n for i in range(n + 1)]) for r0, r1, n in ((56, 104, 2), (104.6, 172, 1), (172.6, 262, 2), (262.4, 354, 3), (354.4, 540, 3))]
        for ring, (r0, r1, cuts) in enumerate(ends):
            for i, (a0, a1) in enumerate(zip(cuts, cuts[1:])):
                d0, d1 = duct if i == 0 else 0, duct if i == len(cuts) - 2 else 0
                loop, mid = sector(r0, r1, a0, a1, d0, d1), (a0 + a1) / 2
                if ring == 0:  # the innermost: thick blocks
                    bores = [big_bolt(84, mid, 3.0, 0.30, side * 8.4 + (4.5 if d0 else -4.5)) for side in (-1, 1)]
                    s.slab(loop, "armour", top=0.30, thick=2.2, gap=1.6, edge=1.1, angle=mid + 90, holes=bores)
                elif ring == 1:  # wedges with a raised plate
                    inner = sector(r0 + 9, r1 - 20, a0, a1, duct + 10, duct + 10)
                    slot = sector(r1 - 13.5, r1 - 7, a0 + 12, a1 - 12)
                    s.slab(loop, "scorched", gap=1.6, edge=0.9, holes=[inner, slot], angle=mid + 90)
                    bores = [big_bolt(r, mid, 2.5, 0.30, side * (r * math.radians(30) - duct - 20)) for r in (r0 + 18, r1 - 29) for side in (-1, 1)]
                    s.slab(inner, "armour", top=0.30, thick=2.2, gap=1.6, edge=1.0, angle=mid + 90, holes=bores)
                    n = 22
                    for j in range(n):  # blades in the slot
                        with s.at(*spot(r1 - 10.25, a0 + 12 + 36 * (j + 0.5) / n), -1.8, yaw=a0 + 12 + 36 * (j + 0.5) / n):
                            s.box(7.4, 1.7, 1.5, "fin", bevel=0.3)
                elif ring == 2:
                    if (k + i) % 3 == 0:  # cooling ribs
                        field = sector(r0 + 13, r1 - 13, a0, a1, d0 + 13, d1 + 13)
                        s.slab(loop, "scorched", gap=1.6, edge=0.8, holes=[field], angle=mid + 90)
                        s.slab(field, "ribbed", top=-0.1, gap=0.8, edge=0.4, kind=0, pitch=4.4, angle=mid)
                    elif (k + i) % 3 == 1:
                        s.slab(loop, "scorched", gap=1.6, edge=0.8, angle=mid + 90, groove=6.0)
                    else:
                        hole = s.cover(*spot(218, mid), 62, 30, mid + 90, "armour", 5)
                        s.slab(loop, "scorched", gap=1.6, edge=0.8, angle=mid + 90, holes=[hole])
                    for r in (r0 + 7.5, r1 - 7.5):
                        for side in (-1, 1):
                            s.screw(*spot(r, mid, side * (r * math.radians(15) - (12 if (side < 0 and d0) or (side > 0 and d1) else 7) - (3 if d0 or d1 else 0))), 1.7, turn=r)
                else:
                    holes = []
                    if ring == 3 and i != 1:  # louvres, lying along the ring
                        for r in (r0 + 34, r0 + 42, r0 + 50):
                            holes.append(sector(r, r + 3.6, mid - 5.2, mid + 5.2))
                    if ring == 3 and i == 1:
                        holes = [big_bolt(r, mid, 2.3, 0, side * v) for r, v in ((r0 + 12, 36), (r1 - 12, 47)) for side in (-1, 1)]
                    # Bronze where it's bolted down, burnt steel beside it, and the other way about in the board's corners.
                    paint = ("armour" if i == 1 else "scorched") if ring == 3 else ("scorched" if i == 1 else "ribbed")
                    s.slab(loop, paint, gap=1.6, edge=0.8, angle=mid + 90, holes=holes, kind=9, groove=7.0 if ring == 4 or i == 1 else 0)
        # The duct: rails, grates and covers by turns, and what runs under them.
        with s.at(yaw=way), s.being(way=way):
            for v in (-6.9, 6.9):
                s.slab([(56, v - 1.7), (540, v - 1.7), (540, v + 1.7), (56, v + 1.7)], "rail", top=0.12, gap=0.3, edge=0.5, angle=0)
            for v, r, paint in ((-3.1, 1.15, "cable"), (0.0, 1.25, "ember"), (3.1, 1.15, "cable")):
                with s.at(56, v, -2.0), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                    s.prism(10, r, 484, paint, bevel=0)
            u = 58.0
            for n in range(9):
                long, plate = 46.0, 15.0
                for i in range(int(long / 3.3)):
                    with s.at(u + (i + 0.5) * 3.3, 0, -0.95):
                        s.box(1.35, 10.2, 0.95, "fin", bevel=0.25)
                s.slab([(u + long, -5.1), (u + long + plate, -5.1), (u + long + plate, 5.1), (u + long, 5.1)], "armour", top=0.05, thick=1.0, gap=0.5, edge=0.4, angle=0)
                s.screw(u + long + plate / 2, 0, 1.4, 0.05, turn=n * 20)
                u += long + plate + 0.5
    return s


FLOORS = {"heights": heights, "docks": docks, "core": core}


def fresh():
    """An empty Blender."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.render.resolution_percentage = 100
    return scene


def read(path):
    import OpenImageIO as oiio
    f = oiio.ImageInput.open(path)
    a = np.asarray(f.read_image("float"), np.float32)
    f.close()
    return a[..., :3]


def measure(name, deck, size, folder):
    """Looks at a modelled floor from straight above, twice as finely as its picture will be, and writes down for every spot
    what it is, which way it faces, how high it lies and how sheltered it is: arena_paint.Ground."""
    scene = fresh()
    bm = deck.bm
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        e.smooth = not e.is_manifold or math.degrees(e.calc_face_angle(0)) < 40  # a chamfer stays crisp, its plate flat
    bmesh.ops.scale(bm, verts=bm.verts[:], vec=(MM, MM, MM))
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    n = len(me.polygons)
    part, paint, corners = np.empty(n, np.float32), np.empty(n, np.int32), np.empty(n, np.int32)
    me.attributes["shade"].data.foreach_get("value", part)
    me.attributes["paint"].data.foreach_get("value", paint)
    me.polygons.foreach_get("loop_total", corners)
    about = np.repeat(np.stack([part, paint, part * 0, part * 0 + 1], 1).astype(np.float32), corners, 0)
    me.attributes.new("about", "FLOAT_COLOR", "CORNER").data.foreach_set("color", about.ravel())
    o = bpy.data.objects.new(name, me)
    scene.collection.objects.link(o)
    o.modifiers.new("Weighted normals", "WEIGHTED_NORMAL").keep_sharp = True
    print(f"FLOOR {name}: {len(deck.parts) - 1} parts, {n} faces, z {min(v.co.z for v in me.vertices) / MM:.2f} to {max(v.co.z for v in me.vertices) / MM:.2f} mm")

    m = bpy.data.materials.new("Measure")
    m.use_nodes = True
    t = m.node_tree
    t.nodes.clear()
    s = Nodes(t)
    lamp, out = t.nodes.new("ShaderNodeEmission"), t.nodes.new("ShaderNodeOutputMaterial")
    t.links.new(lamp.outputs[0], out.inputs[0])
    at, way = s.add("NewGeometry", out="Position"), s.add("NewGeometry", out="Normal")

    def half(v):
        return s.math("ADD", s.math("MULTIPLY", v, 0.5), 0.5)

    def sheltered(distance, **kw):
        return s.add("AmbientOcclusion", {"Distance": distance * MM}, out="AO", **kw)
    looks = {
        "about": s.add("Attribute", attribute_name="about", out="Color"),
        "way": s.add("CombineXYZ", {0: half(s.add("SeparateXYZ", {0: way}, out=0)), 1: half(s.add("SeparateXYZ", {0: way}, out=1)),
                                    2: s.math("ADD", s.math("MULTIPLY", s.add("SeparateXYZ", {0: at}, out=2), 100), 0.5)}),
        "shelter": s.add("CombineXYZ", {0: sheltered(9.0, samples=12), 1: sheltered(1.6, samples=8), 2: sheltered(0.8, samples=8, inside=True)}),
    }
    me.materials.append(m)
    camera = bpy.data.cameras.new("Above")
    camera.type, camera.ortho_scale, camera.clip_start, camera.clip_end = "ORTHO", arena_paint.SPAN * MM, 0.01, 3
    eye = bpy.data.objects.new("Above", camera)
    eye.location = (0, 0, 1)
    scene.collection.objects.link(eye)
    scene.camera = eye
    r, c = scene.render, scene.cycles
    c.use_denoising, c.use_adaptive_sampling, c.max_bounces, c.pixel_filter_type = False, False, 0, "BOX"
    r.image_settings.media_type = "IMAGE"
    r.image_settings.file_format, r.image_settings.color_mode, r.image_settings.color_depth = "OPEN_EXR", "RGB", "32"

    def shot(look, pixels, samples, filter_width):
        t.links.new(looks[look], lamp.inputs["Color"])
        r.resolution_x = r.resolution_y = pixels
        c.samples, c.filter_width = samples, filter_width
        with tempfile.TemporaryDirectory() as work:
            r.filepath = os.path.join(work, look + ".exr")
            bpy.ops.render.render(write_still=True)
            return read(r.filepath)
    what, facing, shelter = shot("about", 2 * size, 1, 0.01), shot("way", 2 * size, 1, 0.01), shot("shelter", size, 24, 1.0)
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, f"{name}.npz")
    np.savez_compressed(path, part=what[..., 0].round().astype(np.uint16), paint=what[..., 1].round().astype(np.uint8),
                        nx=((facing[..., 0] * 2 - 1) * 32767).astype(np.int16), ny=((facing[..., 1] * 2 - 1) * 32767).astype(np.int16),
                        z=((facing[..., 2] - 0.5) * 10000).astype(np.int16), ao=(shelter.clip(0, 1) * 255 + 0.5).astype(np.uint8),
                        about=json.dumps({"paints": PAINTS, "parts": deck.parts}))
    print(f"MEASURED {name}  {os.path.getsize(path) // 1024} KB")


# MARK: The rim

def eased(section, paints, bevel):
    """A section with its convex corners cut: (points, a paint for each side, which sides are cuts). A corner between short
    sides loses less."""
    out, colours, worn, n = [], [], [], len(section)
    for i, b in enumerate(section):
        a, c = Vector(section[i - 1]), Vector(section[(i + 1) % n])
        b = Vector(b)
        into, away = b - a, c - b
        turn = math.degrees(math.atan2(into.x * away.y - into.y * away.x, into.dot(away)))
        if turn > 20:
            cut = min(bevel / math.sin(math.radians(min(90, turn))), 0.34 * into.length, 0.34 * away.length)
            out += [tuple(b - into.normalized() * cut), tuple(b + away.normalized() * cut)]
            lighter = paints[i] if paints[i] != "black" else paints[i - 1]
            colours += [lighter, paints[i]]
            worn += [1, 0]
        else:
            out.append(tuple(b))
            colours.append(paints[i])
            worn.append(0)
    return out, colours, worn


class Metal(Shape):
    def sweep(self, section, path, paint, bevel=0.3, segments=1, square=True, ends="black"):
        """A cross-section [(outward, up)] drawn along path, which gives the corners of the way for a distance outward. Its
        convex edges get a bevel. square: the two ends stay as cut, to meet the next piece."""
        paints = [paint] * len(section) if isinstance(paint, str) else paint
        worn = [0] * len(section)
        if square and bevel > 0:
            section, paints, worn = eased(section, paints, bevel)
        rows = [path(o) for o, _ in section]
        n, m = len(section), len(rows[0])
        t = bmesh.new()
        vs = [[t.verts.new((*rows[i][j], section[i][1])) for j in range(m)] for i in range(n)]
        paint_l, wear_l = t.faces.layers.int.new("paint"), t.faces.layers.float.new("wear")
        for i in range(n):
            for j in range(m - 1):
                k = (i + 1) % n
                f = t.faces.new((vs[i][j], vs[k][j], vs[k][j + 1], vs[i][j + 1]))
                f[paint_l], f[wear_l] = code(paints[i]), worn[i]
        for j in (0, m - 1):
            t.faces.new([vs[i][j] for i in range(n)])[paint_l] = code(ends if square else paints[0])
        bmesh.ops.recalc_face_normals(t, faces=t.faces[:])
        t.normal_update()
        if bevel > 0 and not square:
            edges = [e for e in t.edges if e.is_manifold and e.is_convex and math.degrees(e.calc_face_angle(0)) > 20
                     and (m > 2 or not all(v.co.y > -0.4 and v.co.z < 0.1 for v in e.verts))]  # (on a straight piece those face the board's side)
            made = bmesh.ops.bevel(t, geom=edges, offset=bevel, offset_type="OFFSET", segments=segments, profile=0.7,
                                   affect="EDGES", clamp_overlap=True, material=-1, loop_slide=True)
            for f in made["faces"]:
                f[wear_l] = 1
        self.take(t, paint_l, wear_l, 1.0, True)

    def lamp(self, length, wide=1.3, paint="light", bed=((-1.6, 0), (1.3, 0), (2.6, 0.5), (1.3, 1), (-1.6, 1))):
        """A lamp let into the metal, lying on the current plane: the glass and its black bed. bed: its corners, how far past the
        glass's ends (mm, minus: the left one) and how far across (0 to 1)."""
        deep = wide + 1.4
        self.extrude([(x + math.copysign(length / 2, x), (y - 0.5) * deep) for x, y in bed], 0.06, "black", bevel=0)
        with self.at(z=0.05):
            self.box(length, wide, 0.16, paint, bevel=0)

    def cap_screw(self, r=2.2, h=0.7, n=16):
        """A socket screw in its counterbore, standing on the current plane."""
        self.prism(n, r * 1.35, 0.06, "black", bevel=0)
        self.prism(n, r, h, "steel", bevel=0.25)
        with self.at(z=h):
            self.prism(6, r * 0.55, 0.05, "black", bevel=0, turn=12)


# The rim's cross-section: (outward from the play area's edge, up from the deck), and the paint from there to the next.
SECTION = [((0.0, -12.0), "black"), ((13.4, -12.0), "gun"), ((16.0, -9.6), "gun"), ((16.0, -7.5), "black"), ((14.9, -7.0), "black"),
           ((14.9, -5.8), "black"), ((16.0, -5.3), "gun"), ((16.0, -1.7), "gun"), ((11.45, 2.85), "gun"), ((8.9, 2.85), "black"), ((8.65, 2.45), "black"),
           ((8.35, 2.45), "black"), ((8.1, 2.85), "gun"), ((5.0, 2.85), "gun"), ((4.7, 2.5), "black"), ((4.7, 1.4), "black"), ((4.1, 1.4), "black"),
           ((4.1, 2.0), "gun"), ((1.1, 2.0), "gun"), ((0.0, 0.9), "black")]
# No light in it. Lit all along, in dashes, or even with a few lamps on it, it draws the board's outline in neon from where the
# player sits: the lamps are on the corners and the latches, with plain metal between those.
CUT = 0.75  # how much of its distance outward the corner loses, each way: the corner's own 45 degrees


def straight(half, at=0.0):
    return lambda o: [(at + half, -o), (at - half, -o)]


def round_corner(reach, slant=0.0, start=0.0):
    """The way round the near right corner, from reach along one edge to reach along the other."""
    def way(o):
        c, r = CUT * o, reach - slant * (o - start)
        return [(-r, -o), (o - c, -o), (o, -o + c), (o, r)]
    return way


def rim():
    s = Metal(71)
    outline, paints = [p for p, _ in SECTION], [c for _, c in SECTION]
    with s.child("RimBar", (0, 0, 0)):
        s.sweep(outline, straight(50), paints)
    with s.child("RimCorner", (0, 160, 0)), s.at(y=160):
        rim_corner(s, outline, paints)
    with s.child("RimBlock", (0, 260, 0)), s.at(y=260):
        rim_block(s)
    with s.child("RimMid", (0, 330, 0)), s.at(y=330):
        rim_mid(s)
    with s.child("MidSeam", (0, 400, 0)), s.at(y=400):
        mid_seam(s)
    home = finish("BoardRim", s, texture=1024, ao=6.0, roughness=0.34, metallic=0.6, floor=False, jointed=True)
    # The seam's tube is nobody's side: a colour of its own instead of gold.
    magenta = flat_material("Magenta", (0.90, 0.12, 0.65), glow=1.0, roughness=0.35)
    principled(magenta).inputs["Base Color"].default_value = (0.02, 0.003, 0.015, 1)
    for slot in next(o for o in home.objects if o.name == "MidSeam").material_slots:
        if slot.material.name.startswith("Gold"):
            slot.material = magenta
    # What holds the pieces together has nothing to draw: an empty, not a mesh without faces.
    root = next(o for o in home.objects if not o.parent)
    top = bpy.data.objects.new("Top", None)
    home.objects.link(top)
    for o in list(home.objects):
        if o.parent is root:
            o.parent = top
    bpy.data.objects.remove(root)
    top.name = "BoardRim"
    for o in home.objects:
        if o.type == "MESH":
            v = [c.co / MM for c in o.data.vertices]
            print(f"PIECE {o.name}: {sum(len(p.vertices) - 2 for p in o.data.polygons)} tris, " +
                  ", ".join(f"{a} {min(sign * c[i] for c in v):.2f} to {max(sign * c[i] for c in v):.2f}" for a, i, sign in (("x", 0, 1), ("y", 2, 1), ("z", 1, -1))))
    return home


# The shell that corner, clamps and hinge share: a little higher and wider than the bar, a lip over the deck's edge.
SHELL = [(-0.5, 0.05), (0.3, 0.05), (0.3, -10.7), (14.6, -10.7), (17.0, -8.6), (17.0, -1.3), (11.7, 4.0), (0.8, 4.0), (-0.5, 2.7)]


def on_chamfer(s, along=0.0, up=0.0):
    """Moves to the shell's big chamfer: x along the rim, y up the slope, z out of it."""
    q = math.sqrt(0.5)
    return s.at(along, -14.35 + up * q, 1.35 + up * q), s.frame((1, 0, 0), (0, q, q), (0, -q, q))


def rim_corner(s, outline, paints):
    """The corner people look at: the bar turning through 45 degrees, clasped by a heavy machined cap."""
    s.sweep(outline, round_corner(44), paints)
    # A dark collar, and the cap over it.
    s.sweep([(6.4, -10.3), (14.2, -10.3), (16.5, -8.3), (16.5, -1.5), (11.5, 3.5), (6.4, 3.5), (5.6, 2.9), (5.6, 0.6)],
            round_corner(33.4, 0.7, 5.6), "dark", bevel=0.45, square=False)
    s.sweep([(6.0, -10.7), (14.4, -10.7), (16.8, -8.6), (16.8, -1.1), (11.7, 4.0), (6.0, 4.0), (5.3, 3.3), (5.3, 0.6)],
            round_corner(29, 0.7, 5.3), "titan", bevel=0.65, segments=2, square=False)
    with s.at(5.55, -5.55, 4.0):
        s.cap_screw(2.1, 0.5)
    q = math.sqrt(0.5)
    # A light on the corner's own chamfer: it runs from (16.8, -1.1) to (11.7, 4.0) in the section.
    out = 1 - CUT / 2
    up = Vector((-5.1 * out, 5.1 * out, 5.1)).normalized()
    with s.at(14.25 * out, -14.25 * out, 1.45), s.frame((q, q, 0), up, Vector((q, q, 0)).cross(up)):
        s.extrude([(-6.1, -1.0), (-5.0, -1.9), (5.0, -1.9), (6.1, -1.0), (5.2, 1.9), (-5.2, 1.9)], 0.12, "black", bevel=0)
        with s.at(z=0.1):
            s.box(8.6, 1.4, 0.26, "light", bevel=0)
    for flip in (False, True):
        # One arm; the other is the same, folded over the diagonal.
        with s.frame(*(((0, -1, 0), (-1, 0, 0), (0, 0, 1)) if flip else ((1, 0, 0), (0, 1, 0), (0, 0, 1)))):
            with s.at(-12.2, -8.6, 4.0):  # a lamp in the top of the cap
                s.lamp(6.4)
            with s.at(-22.2, -8.6, 4.0):
                s.cap_screw(1.25, 0.3, 10)
            for up in (-1.0, 1.0):  # two lines milled along the chamfer
                place, plane = on_chamfer(s, -7.4, up)
                with place, plane:
                    s.box(13.0, 0.4, 0.05, "black", bevel=0)
            place, plane = on_chamfer(s, -34.4)  # louvres in the bar beside it
            with place, plane, s.at(z=-0.68):
                for i in range(3):
                    with s.at(-3.2 * i):
                        s.box(1.5, 4.4, 0.1, "black", bevel=0)
            with s.at(-10, -16.8, -5.1), s.frame(*FRONT):  # a socket in the outer wall
                s.box(9.0, 3.1, 0.07, "black", bevel=0)
                with s.at(z=0.05):
                    s.box(7.0, 0.8, 0.12, "steel", bevel=0)


def rim_block(s):
    """A latch over the bar: a vent on top, a lever on the chamfer, a small light beside it."""
    s.sweep(SHELL, straight(20), "gun", bevel=0.7, square=False)
    with s.at(0, -6.3, 4.0):
        s.box(29.0, 6.6, 0.08, "black", bevel=0)
        for i in range(9):
            with s.at(-12.8 + 3.2 * i):
                s.box(1.5, 6.0, 0.5, "gun", bevel=0.2)
    place, plane = on_chamfer(s)
    with place, plane:
        with s.at(-4.5):
            s.box(21.0, 5.4, 0.7, "titan", bevel=0.35)
            with s.at(z=0.7):
                s.box(12.5, 2.2, 0.05, "black", bevel=0)
                for x in (-8.4, 8.4):
                    with s.at(x):
                        s.prism(10, 1.2, 0.3, "steel", bevel=0.15)
        with s.at(12.6):
            s.box(7.4, 3.2, 0.12, "black", bevel=0)
            with s.at(z=0.1):
                s.box(5.4, 1.3, 0.28, "light", bevel=0)


def rim_mid(s):
    """The hinge the board folds on, at the end of its seam: a barrel in three knuckles between two blocks."""
    for side in (-1, 1):
        with s.at(side * 14.7):
            s.sweep(SHELL, straight(7.3), "gun", bevel=0.7, square=False)
            with s.at(0, -6.3, 4.0):
                s.prism(12, 3.0, 0.06, "black", bevel=0)
                s.prism(6, 2.2, 0.5, "steel", bevel=0.25)
    r = 6.35
    with s.at(0, 0.3, -2.4), s.frame(*FRONT):
        s.lathe([(r - 0.5, 0), (r, 0.5), (r, 4.9), (5.5, 5.0), (5.5, 5.6), (r, 5.7), (r, 11.4), (5.5, 11.5), (5.5, 12.1), (r, 12.2), (r, 16.4), (r - 0.6, 16.9)], 12,
                ["titan", "titan", "black", "black", "black", "titan", "black", "black", "black", "titan", "titan"], bevel=0)
        with s.at(z=16.9):
            s.prism(12, 4.2, 0.05, "black", bevel=0)
            s.prism(6, 3.3, 0.3, "steel", bevel=0.15)


def mid_seam(s):
    """The front line: a channel across the board with a steel strip in it, and five lamps in that, high enough to be seen over
    the channel's near lip from a chair."""
    s.sweep([(-6.0, -5.0), (6.0, -5.0), (6.0, 0.0), (5.0, 0.0), (3.5, -1.5), (3.2, -4.4), (-3.2, -4.4), (-3.5, -1.5), (-5.0, 0.0), (-6.0, 0.0)],
            straight(50), ["black", "black", "gun", "gun", "black", "black", "black", "gun", "gun", "black"], bevel=0.25)
    s.sweep([(-2.7, -4.5), (2.7, -4.5), (2.1, -1.9), (-2.1, -1.9)], straight(50), "gun", bevel=0)
    for i in range(5):
        with s.at((i - 2) * 20, 0, -1.9):  # (gold: rim() makes it magenta)
            s.lamp(2.2, 1.5, "gold", ((-0.35, 0), (0.35, 0), (0.35, 1), (-0.35, 1)))


# MARK: The whole board, from the chair

CYAN, RED = (0.20, 0.90, 1.00), (1.00, 0.24, 0.32)                  # Palette.cyan and .red
COOL, WARM = (1.0, 1.0, 1.0), (1.0, 1.0, 1.0)                       # (The sides' colours are in the pictures.)
MODELS, TEXTURES = (os.path.normpath(os.path.join(HERE, "..", "..", "Palmkeep", "Resources", n)) for n in ("Models", "Textures"))

# Who stands where: (robot or building, side, x and z on a board 480 wide as the game counts them, turn, clip, moment).
FIGHT = [("Trooper", 1, -62, 118, 8, "attack", 0.1), ("Trooper", 1, -18, 96, -6, "idle", 0.2), ("Trooper", 1, 36, 128, 0, "walk", 0.3),
         ("Gunbot", -1, 52, -84, 8, "attack", 0.15), ("Gunbot", -1, 96, -112, -4, "idle", 0.0), ("Scrapper", -1, -56, -70, -12, "walk", 0.2),
         ("Scrapper", -1, -92, -96, 6, "taunt", 0.5), ("Drone", -1, 10, -128, 4, "fly", 0.2),
         ("Core", 1, 0, 300, 0, None, 0), ("GunTower", 1, -150, 235, 0, None, 0), ("GunTower", 1, 150, 235, 0, None, 0),
         ("EnemyCore", -1, 0, -300, 0, None, 0), ("EnemyTower", -1, -150, -235, 0, None, 0), ("EnemyTower", -1, 150, -235, 0, None, 0)]
# Where from: eye and aim (metres, Blender's axes), lens (mm).
VIEWS = {
    "chair": ((0, -0.74, 0.45), (0, -0.045, 0), 37),
    "wide": ((0, -0.76, 0.46), (0, -0.075, 0), 26),
    "corner": ((0.33, -0.62, 0.20), (0.20, -0.335, 0.0), 45),
    "low": ((-0.16, -0.70, 0.27), (0.0, -0.06, 0.01), 36),
    "rim": ((0.36, -0.60, 0.17), (0.225, -0.345, -0.002), 62),
    "hinge": ((0.47, -0.20, 0.15), (0.232, -0.01, 0.0), 55),
}


def linear(c):
    return tuple(v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in c)


def principled(m):
    return next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")


def in_colours(o, side):
    """An object's flat bright materials in a side's colour, as Art.recolor does it. Only this object's."""
    for slot in o.material_slots:
        m = slot.material
        if not m or m.name.split(".")[0] not in ("Accent", "Light"):
            continue
        eye = m.name.startswith("Light")
        title = f"{'Light' if eye else 'Accent'} {'cyan' if side > 0 else 'red'}"
        mine = bpy.data.materials.get(title)
        if not mine:
            mine = m.copy()
            mine.name = title
            b = principled(mine)
            c = (*linear(CYAN if side > 0 else RED), 1)
            b.inputs["Base Color"].default_value = b.inputs["Emission Color"].default_value = c
            b.inputs["Emission Strength"].default_value = 2.5 if eye else 0.35
        slot.link = "OBJECT"
        slot.material = mine


def around(x0, x1, y0, y1, hole=None):
    """A rectangle, as the rectangles left round a hole in its middle (half its width, half its depth)."""
    a, b = hole or (0, 0)
    parts = [(x0, x1, y0, -b), (x0, x1, b, y1), (x0, -a, -b, b), (a, x1, -b, b)] if hole else [(x0, x1, y0, y1)]
    return [p for p in parts if p[1] - p[0] > 0.01 and p[3] - p[2] > 0.01]


def as_painted(o):
    """Shown as its picture is and seen by the eye alone: the light is painted in (Art.unlit)."""
    for slot in o.material_slots:
        m = slot.material.copy()
        colour, tree = principled(m).inputs["Base Color"], m.node_tree
        lamp = tree.nodes.new("ShaderNodeEmission")
        if colour.is_linked:
            tree.links.new(colour.links[0].from_socket, lamp.inputs[0])
        else:
            lamp.inputs[0].default_value = colour.default_value
        tree.links.new(lamp.outputs[0], next(n for n in tree.nodes if n.type == "OUTPUT_MATERIAL").inputs[0])
        slot.link = "OBJECT"
        slot.material = m
    o.visible_diffuse = o.visible_glossy = o.visible_shadow = o.visible_transmission = False


class Board:
    """A board on a table, laid out as the game does it (Models.slab), for a picture. tex: where new floors are; those that
    aren't there are the game's own."""

    def __init__(self, tex, skin, width=480):
        self.tex, self.skin, self.width = tex, skin, width
        self.made = {}
        self.scene = bpy.context.scene
        self.home = bpy.data.collections.new("Board")
        self.scene.collection.children.link(self.home)

    def put(self, o, matrix, side=0):
        o = o.copy()
        self.home.objects.link(o)
        o.parent = None
        o.matrix_world = matrix
        o.hide_render = False
        if side:
            in_colours(o, side)
        return o

    def sheet(self, name, points, z, material, uv=None):
        """A flat piece with these corners, counter-clockwise. uv: where each lies on its picture (else as a floor's does)."""
        me = bpy.data.meshes.new(name)
        me.from_pydata([(x * MM, y * MM, z * MM) for x, y in points], [], [tuple(range(len(points)))])
        for loop, spot in zip(me.uv_layers.new(name="UVMap").data, uv or [(x / arena_paint.SPAN + 0.5, y / arena_paint.SPAN + 0.5) for x, y in points]):
            loop.uv = spot
        me.materials.append(material)
        o = bpy.data.objects.new(name, me)
        self.home.objects.link(o)
        return o

    def painted(self, skin, part):
        return next((p for p in (os.path.join(f, f"deck_{skin}_{part}.jpg") for f in (self.tex, TEXTURES)) if os.path.exists(p)), None)

    def deck_material(self, skin, tint):
        """Slab.deck."""
        m = bpy.data.materials.new(f"Deck {skin}")
        m.use_nodes = True
        s, b = Nodes(m.node_tree), principled(m)

        def picture(part, colour):
            image = bpy.data.images.load(self.painted(skin, part), check_existing=True)
            image.colorspace_settings.name = "sRGB" if colour else "Non-Color"
            return s.add("TexImage", image=image, extension="REPEAT")
        m.node_tree.links.new(s.mix(1.0, picture("albedo", True), linear(tint), "MULTIPLY"), b.inputs["Base Color"])
        m.node_tree.links.new(picture("rough", False), b.inputs["Roughness"])
        m.node_tree.links.new(s.add("NormalMap", {"Color": picture("normal", False)}), b.inputs["Normal"])
        b.inputs["Metallic"].default_value = 0.15
        if self.painted(skin, "glow"):
            m.node_tree.links.new(picture("glow", True), b.inputs["Emission Color"])
            b.inputs["Emission Strength"].default_value = 1
        return m

    def lay(self):
        """The slab, its deck and its rim."""
        w, d = self.width, 720.0
        half = {"heights": 28.0}.get(self.skin, 6.0)
        self.hole = self.depths()
        for sign, tint in ((1, COOL), (-1, WARM)):
            points = [(-w / 2, -half), (-w / 2, -d / 2), (w / 2, -d / 2), (w / 2, -half)]
            if self.skin == "core" and self.hole:  # round the shaft
                a = math.degrees(math.asin(half / 45))
                points += [(45 * math.cos(t), 45 * math.sin(t)) for t in (math.radians(-a - (180 - 2 * a) * i / 48) for i in range(49))]
            self.sheet("Deck", [(sign * x, sign * y) for x, y in points], 0, self.deck_material(self.skin, tint))
        if self.skin == "docks":
            m = self.deck_material("edge", (1, 1, 1))
            for sx in (-1, 1):
                o = self.sheet("Edge", [(-d / 2, -6), (d / 2, -6), (d / 2, 6), (-d / 2, 6)], 0, m, [(0, 0), (6, 0), (6, 1), (0, 1)])
                o.matrix_world = Matrix.Translation((sx * (w / 2 - 6) * MM, 0, 0.0003)) @ Matrix.Rotation(sx * math.pi / 2, 4, "Z")
        body = flat_material("Body", (0.006, 0.007, 0.009), roughness=0.42, metallic=0.1)
        for x0, x1, y0, y1 in around(-w / 2, w / 2, -d / 2, d / 2, (w / 2, half) if self.skin == "heights" else self.hole):
            me = bpy.data.meshes.new("Body")
            bm = bmesh.new()
            bmesh.ops.create_cube(bm, size=1, matrix=Matrix.Translation(((x0 + x1) / 2 * MM, (y0 + y1) / 2 * MM, -0.009)) @ Matrix.Diagonal(((x1 - x0) * MM, (y1 - y0) * MM, 0.006, 1)))
            bm.to_mesh(me)
            bm.free()
            me.materials.append(body)
            self.home.objects.link(bpy.data.objects.new("Body", me))
        if self.skin == "heights" and not self.hole:  # the gap: night, until there's a city in it
            self.sheet("Night", [(-w / 2, -half), (w / 2, -half), (w / 2, half), (-w / 2, half)], -11.5, flat_material("Night", (0.02, 0.006, 0.035), glow=1.0, roughness=0.9))

        rim = {o.name: o for o in bpy.data.collections["BoardRim"].objects}
        for o in rim.values():
            o.hide_render = True

        def piece(name, side, x, z, turn, length=None):
            m = Matrix.Translation((x * MM, -z * MM, 0)) @ Matrix.Rotation(turn, 4, "Z")
            self.put(rim[name], m @ Matrix.Diagonal((length / 100 if length else 1, 1, 1, 1)), side)
        arm, mid, quarter = 44.0, 22.0, math.pi / 2
        middle = (mid + d / 2 - arm) / 2
        for sz in (1, -1):
            back = 0 if sz > 0 else math.pi
            piece("RimBar", sz, 0, sz * d / 2, back, w - 2 * arm)
            for sx in (-1, 1):
                piece("RimCorner", sz, sx * w / 2, sz * d / 2, (0 if sz > 0 else quarter) if sx > 0 else (-quarter if sz > 0 else math.pi))
                piece("RimBlock", sz, sx * w * 0.23, sz * d / 2, back)
                piece("RimBar", sz, sx * w / 2, sz * middle, sx * quarter, d / 2 - arm - mid)
                piece("RimBlock", sz, sx * w / 2, sz * middle, sx * quarter)
        for sx in (-1, 1):
            piece("RimMid", 0, sx * w / 2, 0, sx * quarter)
        if self.skin != "heights":
            piece("MidSeam", 0, 0, 0, 0, w)

    def depths(self):
        """What lies under the gap or down the shaft (own_depths.py), as Depths.swift lays it out, once it's in the game's
        files. Gives the hole it needs in the table: half its width and depth."""
        w = self.width
        at, turn, wide = Matrix.Translation, Matrix.Rotation(math.pi, 4, "Z"), Matrix.Diagonal((w / 100, 1, 1, 1))
        if self.skin == "heights":
            file, hole = "ArenaHeights", (w / 2, 28.0)
            plan = [("Bridge", at((sx * 0.3125 * w * MM, 0, 0)), False) for sx in (-1, 1)]
            plan += [("GapLip", at((0, -0.028, 0)) @ wide, False), ("GapLip", at((0, 0.028, 0)) @ turn @ wide, False), ("GapWall", at((0, 0.028, 0)) @ wide, True)]
        elif self.skin == "core":
            file, hole = "ArenaCore", (46.0, 46.0)
            plan = [("ShaftCollar", at((0, 0, 0)), False), ("ReactorHall", at((0, 0, 0)), True), ("ReactorCore", at((0, 0, -0.060)), True)]
        else:
            return None
        if not os.path.exists(os.path.join(MODELS, file + ".usdz")):
            return None
        if self.skin == "heights" and os.path.exists(os.path.join(MODELS, "CityBelow.usdz")):
            for o, m in self.bring("CityBelow"):
                as_painted(self.put(o, m))
        for piece, where, painted in plan:
            for o, m in self.bring(file, piece):
                o = self.put(o, where @ m)
                if painted:
                    as_painted(o)
        return hole

    def bring(self, name, piece=None):
        """A model from the game's files, or one piece of it from its own origin: [(object, where)]."""
        if name not in self.made:
            before = set(bpy.data.objects)
            bpy.ops.wm.usd_import(filepath=os.path.join(MODELS, name + ".usdz"))
            bpy.context.view_layer.update()
            self.made[name] = [o for o in bpy.data.objects if o not in before]
            for o in self.made[name]:
                o.hide_render = True
        out = []
        for o in self.made[name]:
            up = o
            while piece and up and up.name.split(".")[0] not in (piece, piece + "Mesh"):
                up = up.parent
            if o.type == "MESH" and (up or not piece):
                out.append((o, (Matrix.Translation(-up.matrix_world.translation) if piece else Matrix.Identity(4)) @ o.matrix_world))
        return out

    # Who's on it

    def cast(self, name, clip, moment):
        """A robot (built by its own script and posed) or a building (from the game's files): [(object, where)]."""
        key = (name, clip, moment)
        if key in self.made:
            return self.made[key]
        import rig_kit
        import own_robots
        if name in own_robots.ROBOTS:
            shape, parents, clips, look = own_robots.ROBOTS[name]()
            bones = rig_kit.Bones(shape, parents)
            clips = clips(bones) if callable(clips) else clips
            home = finish(name, shape, jointed=True, **({"floor": False} | {k: v for k, v in look.items() if k != "floating"}))
            points = rig_kit.rest_points(home, shape)
            objects = {o: o.name.split(".")[0] for o in home.objects if o.type == "MESH" and o.data.vertices}
            for n, _, _, _, _, c, t in FIGHT:
                if n == name:
                    self.made[n, c, t] = self.posed(rig_kit.Pose(bones), clips[c][1], t, objects, points, c in look.get("floating", ()))
            for o in home.objects:
                o.hide_render = True
        else:
            self.made[key] = self.bring(name)
        return self.made[key]

    @staticmethod
    def posed(p, clip, t, objects, points, flies):
        """Where each bone's object goes at one moment of a clip, lifted out of the ground like rig_kit.solve_clips does."""
        clip(p, t)
        p.solve()
        low = min((points[b] @ np.array(p.world(b)).T)[:, 2].min() for b in points)
        out = []
        for o, bone in objects.items():
            bone = bone if bone in p.bones.pivot else "root"
            m = Matrix.Translation((0, 0, 0 if flies else max(0, -low))) @ p.world(bone) @ Matrix.Translation(p.bones.pivot[bone])
            m.translation = m.translation * MM
            out.append((o, m))
        return out

    def people(self, fight):
        for name, side, x, z, turn, clip, moment in fight:
            try:
                parts = self.cast(name, clip, moment)
            except Exception as e:  # a picture without one robot is better than none
                print(f"MISSING {name}: {type(e).__name__} {e}")
                continue
            at = Matrix.Translation((x * self.width / 480 * MM, -z * MM, 0.012 if name == "Drone" else 0)) \
                @ Matrix.Rotation(math.radians(turn + (180 if side > 0 else 0)), 4, "Z")
            for o, m in parts:
                self.put(o, at @ m, side)

    # The room it's in

    def room(self, table="walnut", lamps=0.0):
        """lamps: how strong the board's own two are next to the room's light (1: about as strong)."""
        scene = self.scene
        w = bpy.data.worlds.new("Room")
        scene.world = w
        w.use_nodes = True
        t = w.node_tree
        s = Nodes(t)
        up = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Generated")}, out=2)
        walls = s.mix(s.span(up, -0.05, 0.55), (0.070, 0.060, 0.052), (0.34, 0.33, 0.32))
        sky = next(n for n in t.nodes if n.type == "BACKGROUND")
        t.links.new(s.mix(s.span(up, -0.02, -0.5), walls, (0.030, 0.024, 0.020)), sky.inputs[0])
        sky.inputs[1].default_value = 0.75

        def lamp(name, at, aim, size, power, colour):
            light = bpy.data.lights.new(name, "AREA")
            light.shape, light.size, light.size_y, light.energy, light.color = "RECTANGLE", size[0], size[1], power, colour
            o = bpy.data.objects.new(name, light)
            o.location = at
            o.rotation_euler = (Vector(aim) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
            self.home.objects.link(o)
        for i in range(2):  # a window in two halves, a ceiling light, a lamp in the corner, and the wall behind you
            lamp("Window", (-1.75 + 0.62 * i, 2.0, 1.02), (-0.4, 0, 0.5), (0.54, 1.15), 17, (0.78, 0.89, 1.0))
        lamp("Ceiling", (0.55, 0.75, 1.65), (0, 0, 0), (0.7, 0.7), 13, (1.0, 0.94, 0.86))
        lamp("Lamp", (1.45, 1.5, 0.62), (0, 0, 0.1), (0.24, 0.30), 6, (1.0, 0.74, 0.46))
        lamp("Behind", (0.6, -2.2, 1.3), (0, 0, 0), (1.8, 1.2), 9, (1.0, 0.97, 0.93))
        for at, colour, lux in (((-0.7, -0.8, 1.2), (1, 0.93, 0.84), 1500), ((0.6, 1.2, 0.7), (0.66, 0.82, 1), 2600)) if lamps else ():
            sun = bpy.data.lights.new("Sun", "SUN")  # the board's own (Models.lamps)
            sun.energy, sun.color, sun.angle = lamps * lux / 2000, linear(colour), math.radians(1)
            o = bpy.data.objects.new("Sun", sun)
            o.rotation_euler = (-Vector(at)).to_track_quat("-Z", "Y").to_euler()
            self.home.objects.link(o)

        m = bpy.data.materials.new("Table")
        m.use_nodes = True
        s, b = Nodes(m.node_tree), principled(m)
        light, dark, shine = {"walnut": ((0.150, 0.078, 0.042), (0.050, 0.025, 0.014), 0.36), "oak": ((0.36, 0.235, 0.135), (0.20, 0.118, 0.062), 0.42),
                              "black": ((0.020, 0.019, 0.019), (0.011, 0.010, 0.010), 0.30)}[table]
        at = s.add("NewGeometry", out="Position")
        x, y = (s.add("SeparateXYZ", {0: at}, out=i) for i in (0, 1))
        plank = s.math("FLOOR", s.math("DIVIDE", s.math("ADD", y, 7.03), 0.145))
        own = s.add("TexWhiteNoise", {"W": plank}, out="Value", noise_dimensions="1D")
        there = s.add("CombineXYZ", {0: s.math("ADD", x, s.math("MULTIPLY", own, 9.0)), 1: y, 2: s.math("MULTIPLY", own, 3.0)})
        sway = s.math("MULTIPLY", s.math("SUBTRACT", s.noise(there, 3.2, 2), 0.5), 0.09)  # wood grain wanders
        there = s.add("CombineXYZ", {0: s.math("ADD", x, s.math("MULTIPLY", own, 9.0)), 1: s.math("ADD", y, sway), 2: s.math("MULTIPLY", own, 3.0)})
        figure = s.noise(there, 7.5, 5, stretch=(0.55, 5.5, 1.0))
        fibre, pore = s.noise(there, 150, 3, stretch=(0.10, 5.0, 1.0)), s.noise(there, 420, 2, stretch=(0.05, 2.6, 1.0))
        wood = s.mix(s.span(figure, 0.34, 0.66), light, dark)
        wood = s.mix(s.math("MULTIPLY", s.span(fibre, 0.42, 0.68), 0.42), wood, dark)
        wood = s.mix(s.math("MULTIPLY", s.span(pore, 0.60, 0.70), 0.55), wood, tuple(c * 0.45 for c in dark))
        wood = s.mix(1.0, wood, s.mix(own, (0.82, 0.82, 0.82), (1.12, 1.10, 1.08)), "MULTIPLY")
        joint = s.math("PINGPONG", s.math("ADD", y, 7.03), 0.0725)
        m.node_tree.links.new(s.mix(s.span(joint, 0.0010, 0.0003), wood, tuple(c * 0.3 for c in dark)), b.inputs["Base Color"])
        m.node_tree.links.new(s.math("ADD", s.math("MULTIPLY", fibre, 0.14), shine - 0.07), b.inputs["Roughness"])
        b.inputs["Specular IOR Level"].default_value = 0.28
        for x0, x1, y0, y1 in around(-2600, 2600, -1100, 2600, self.hole):
            self.sheet("Table", [(x0, y0), (x1, y0), (x1, y1), (x0, y1)], -12.4, m)

    def picture(self, path, view, size=(1000, 680), samples=80):
        scene, (eye, aim, lens) = self.scene, VIEWS[view]
        if not scene.camera:
            scene.camera = bpy.data.objects.new("Eye", bpy.data.cameras.new("Eye"))
            scene.collection.objects.link(scene.camera)
        o = scene.camera
        o.data.lens, o.data.clip_start, o.data.clip_end = lens, 0.02, 30
        o.location = eye
        o.rotation_euler = (Vector(aim) - Vector(eye)).to_track_quat("-Z", "Y").to_euler()
        r, c = scene.render, scene.cycles
        r.engine = "CYCLES"
        c.device, c.samples, c.use_denoising, c.denoiser = "CPU", samples, True, "OPENIMAGEDENOISE"
        c.use_adaptive_sampling, c.adaptive_threshold = True, 0.02
        c.max_bounces, c.diffuse_bounces, c.glossy_bounces, c.pixel_filter_type, c.filter_width = 5, 2, 3, "BLACKMAN_HARRIS", 1.5
        c.sample_clamp_indirect = 4
        r.resolution_x, r.resolution_y, r.resolution_percentage = *size, 100
        scene.view_settings.view_transform = "AgX"
        scene.view_settings.look = "AgX - Medium High Contrast"
        r.image_settings.file_format, r.image_settings.color_mode, r.image_settings.color_depth = "JPEG", "RGB", "8"
        r.image_settings.quality = 90
        r.filepath = path
        bpy.ops.render.render(write_still=True)
        print(f"LOOK {os.path.basename(path)}")

    def away(self):
        """Clears the table (what it's built from stays)."""
        for o in list(self.home.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        bpy.data.collections.remove(self.home)


def pictures(skins, tex, look):
    """Every floor as a whole board: from the chair at the usual width, wide, and close by a corner."""
    os.makedirs(look, exist_ok=True)
    shots = [v.split(":") for v in os.environ.get("SHOTS", "chair:480,wide:720,corner:480").split(",")]
    size, samples = [int(v) for v in os.environ.get("PIXELS", "1000x680").split("x")], int(os.environ.get("SAMPLES", "80"))
    made = {}
    for skin in skins:
        for width in sorted({int(w) for _, w in shots}):
            board = Board(tex, skin, width)
            board.made = made
            board.lay()
            board.people([f for f in FIGHT if os.environ.get("CAST", "all") != "none"])
            board.room(os.environ.get("TABLE", "walnut"), float(os.environ.get("LAMPS", "0")))
            for view, w in shots:
                if int(w) == width:
                    board.picture(os.path.join(look, f"{skin}-{view}-{width}.jpg"), view, size, samples)
            board.away()


def main():
    folder = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "/tmp/palmkeep-arena"
    only = [n for n in os.environ.get("ONLY", "").split(",") if n]
    size, look = int(os.environ.get("SIZE", "2048")), os.environ.get("LOOK")
    tex, out = os.path.join(folder, "tex"), os.path.join(folder, "out")
    os.makedirs(out, exist_ok=True)
    floors = [n for n in FLOORS if not only or n in only]
    if not only or "edge" in only:
        arena_paint.edge(tex)
    with tempfile.TemporaryDirectory() as work:
        for name in floors:
            keep = os.environ.get("KEEP", work)  # KEEP=<folder>: what was measured, to try paint on
            measure(name, FLOORS[name](), size, keep)
            arena_paint.paint(name, keep, tex, size)
    fresh()
    if not only or "rim" in only or look:
        rim()
        export("BoardRim", out)
    if look:  # SHOW=docks,heights: others than the floors just made
        pictures([n for n in os.environ.get("SHOW", ",".join(floors)).split(",") if n in FLOORS], tex, look)
    print("OWN_ARENA_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
