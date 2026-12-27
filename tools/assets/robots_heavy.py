"""The big ones: Overlord. (Each function returns shape, parents, clips and look: see rig_kit.py.)"""
import math
from contextlib import contextmanager

from mathutils import Matrix, Vector

from model_kit import FRONT, SIDE, Shape, facing
from rig_kit import Biped, hump, jolt, smooth, step, track, wave

SIDES = (("L", 1), ("R", -1))


# MARK: Sculpting (on top of Shape)

BOX = ((-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5))
GEM = ((0, -0.5), (0.5, 0), (0, 0.5), (-0.5, 0))
KEEL = ((0, -0.5), (0.5, 0.0), (0.36, 0.5), (-0.36, 0.5), (-0.5, 0.0))  # an edge on one side, flat on the other


def curve(points, pieces):
    """A smooth line through points (tuples of any length, so widths can ride along), `pieces` steps to each gap."""
    if pieces < 2 or len(points) < 3:
        return [tuple(p) for p in points]
    def past(a, b):
        return tuple(2 * x - y for x, y in zip(a, b))
    ext = [past(points[0], points[1])] + [tuple(p) for p in points] + [past(points[-1], points[-2])]
    out = []
    for a, b, c, d in zip(ext, ext[1:], ext[2:], ext[3:]):
        for k in range(pieces):
            t = k / pieces
            out.append(tuple(0.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - w) * t * t + (3 * q - p - 3 * r + w) * t ** 3)
                             for p, q, r, w in zip(a, b, c, d)))
    return out + [tuple(points[-1])]


def loft(s, rows, paint, **kw):
    """A skin over rows of points (each going round the same way), closed at both ends. paint: a name, or one per gap."""
    n = len(rows[0])
    bands = paint if isinstance(paint, list) else [paint] * (len(rows) - 1)
    verts = [p for row in rows for p in row]
    faces, paints = [tuple(range(n))[::-1]], [bands[0]]
    for k, colour in enumerate(bands):
        for i in range(n):
            j = (i + 1) % n
            faces.append((k * n + i, k * n + j, (k + 1) * n + j, (k + 1) * n + i))
            paints.append(colour)
    faces.append(tuple(range(len(verts) - n, len(verts))))
    s.solid(verts, faces, paints + [bands[-1]], **({"foot": True, "bevel": 0.4} | kw))


def horn(s, path, paint, across=(1, 0, 0), section=BOX, pieces=3, **kw):
    """A claw, blade or limb along path [(x, y, z, width, depth)]. Width lies along `across`; section is drawn in
    (width, depth), whose depth points along path x across (up a blade seen from the front: away from you)."""
    line = curve(path, pieces)
    rows = []
    for i, p in enumerate(line):
        along = (Vector(line[min(i + 1, len(line) - 1)][:3]) - Vector(line[max(i - 1, 0)][:3])).normalized()
        side = Vector(across) - along * along.dot(across)
        side.normalize()
        deep = along.cross(side)
        rows.append([tuple(Vector(p[:3]) + side * u * p[3] + deep * v * p[4]) for u, v in section])
    if isinstance(paint, list):
        paint = [paint[min(len(paint) - 1, k * len(paint) // (len(rows) - 1))] for k in range(len(rows) - 1)]
    loft(s, rows, paint, **({"bevel": 0.3, "sharp": 35} | kw))


def shell(s, grid, thick, paint, inside=(0, 0, None), edge=None, fine=(1, 1), **kw):
    """An armour plate: rows of points on its outer face, given a thickness inward. inside: a point it wraps round
    (None: level with it). edge: the rim's paint. paint: a name, or a function of the cell (row, column) from 0 to 1."""
    grid = [curve(row, fine[1]) for row in grid]
    grid = [list(col) for col in zip(*[curve(col, fine[0]) for col in zip(*grid)])]
    h, w = len(grid), len(grid[0])
    p = [[Vector(q) for q in row] for row in grid]
    middle = sum((q for row in p for q in row), Vector()) / (h * w)
    core = Vector(m if i is None else i for i, m in zip(inside, middle))
    normals = [[Vector() for _ in row] for row in p]
    for r in range(h - 1):
        for c in range(w - 1):
            n = (p[r + 1][c + 1] - p[r][c]).cross(p[r][c + 1] - p[r + 1][c])
            for a, b in ((r, c), (r, c + 1), (r + 1, c), (r + 1, c + 1)):
                normals[a][b] += n
    out = 1 if sum((n.dot(q - core) for a, b in zip(normals, p) for n, q in zip(a, b))) > 0 else -1
    verts = [tuple(q) for row in p for q in row]
    verts += [tuple(q - n.normalized() * thick * out) for a, b in zip(normals, p) for n, q in zip(a, b)]
    colour = paint if callable(paint) else lambda r, c: paint
    faces, paints = [], []
    for r in range(h - 1):
        for c in range(w - 1):
            a = r * w + c
            faces += [(a, a + 1, a + w + 1, a + w), tuple(h * w + k for k in (a, a + w, a + w + 1, a + 1))]
            paints += [colour((r + 0.5) / (h - 1), (c + 0.5) / (w - 1))] * 2
    rim = [(0, c) for c in range(w)] + [(r, w - 1) for r in range(1, h)] + [(h - 1, c) for c in range(w - 2, -1, -1)] \
        + [(r, 0) for r in range(h - 2, 0, -1)]
    rim = [r * w + c for r, c in rim]
    for a, b in zip(rim, rim[1:] + rim[:1]):
        faces.append((a, b, h * w + b, h * w + a))
        paints.append(edge or colour(0.5, 0.5))
    s.solid(verts, faces, paints, **({"sharp": 50, "curved": True, "foot": True, "bevel": min(0.45, thick * 0.35)} | kw))


@contextmanager
def aimed(s, a, b, front=(0, -1, 0)):
    """Parts made inside stand on a, their Z toward b and their -Y toward front."""
    z = (Vector(b) - Vector(a)).normalized()
    y = (z * z.dot(front) - Vector(front)).normalized()
    before = s.matrix
    s.matrix = before @ Matrix.Translation(a) @ Matrix((y.cross(z), y, z)).transposed().to_4x4()
    yield
    s.matrix = before


def round_the(axis_x, axis_y, longitude, radius, z):
    """A point at a longitude (degrees; -90 is the front) round an upright line."""
    a = math.radians(longitude)
    return (axis_x + radius * math.cos(a), axis_y + radius * math.sin(a), z)


# MARK: Overlord

def overlord():
    """The boss, and the Titan card: a tyrant in black iron and pale plate. A crown of five blades, a reactor held in
    three claws, a cape of plates, a war hammer for a right arm and a cannon in a claw for a left."""
    s = Shape(40)

    def ring_of(z, w, front, back, n=12, square=0.4, y=0.0):
        """A rounded slice through the body."""
        out = []
        for i in range(n):
            a = 2 * math.pi * i / n
            c, d = math.cos(a), math.sin(a)
            c, d = (math.copysign(abs(v) ** (1 - square), v) for v in (c, d))
            out.append((w * c, y + (back if d > 0 else front) * d, z))
        return out

    # The hips, and a skirt of plates.
    with s.child("Hips", (0, 0, 21)):
        with s.at(0, 0.3, 17.4):
            s.box(8.0, 6.0, 5.6, "dark", top=(1.25, 1.15, 0, 0), bevel=0.9, foot=True)
        with s.at(0, 0, 21.8, scale=(1, 0.82, 1)):
            s.prism(12, 6.4, 2.4, "steel", bevel=0.5, foot=True)
        horn(s, [(0, -5.4, 23.6, 4.2, 1.6), (0, -6.6, 19.8, 5.0, 1.7), (0, -6.9, 15.2, 4.2, 1.6), (0, -6.0, 10.4, 0.8, 1.0)], "hull", bevel=0.4)
        horn(s, [(0, -7.6, 21.4, 1.9, 0.9), (0, -7.9, 16.4, 1.7, 0.9), (0, -7.5, 13.2, 0.7, 0.8)], "accent", pieces=2, bevel=0.25)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                shell(s, [[round_the(0.6, 0.2, a, r, z) for a in (-64, -38, -8, 24, 50)]
                          for r, z in ((6.6, 23.2), (8.2, 19.6), (9.4, 15.4))], 1.4, "hull", edge="dark", bevel=0.4)

    with s.child("Chest", (0, 0.2, 24.6)):
        # A ribbed waist, and the barrel of the chest.
        with s.at(0, 0.2, 0, scale=(1, 0.82, 1)):
            s.lathe([(4.6, 22.6), (5.2, 23.6), (4.5, 24.4), (5.1, 25.2), (4.6, 26.0), (5.4, 26.9), (5.0, 27.8)], 14, "rubber", bevel=0)
        loft(s, [ring_of(26.4, 4.6, 4.2, 4.0), ring_of(28.8, 7.6, 6.2, 5.6), ring_of(32.0, 10.0, 7.6, 6.8), ring_of(35.4, 10.8, 7.6, 7.2),
                 ring_of(37.8, 9.0, 6.0, 6.2), ring_of(39.0, 5.6, 4.0, 4.6)], "dark", bevel=0.4, sharp=50, curved=True)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                # Breastplates that sweep up to the shoulders, plates down the flanks.
                shell(s, [[(0.7, -5.4, 39.4), (4.6, -5.6, 40.0), (8.6, -4.6, 39.8), (11.4, -2.0, 38.8)],
                          [(0.7, -8.9, 37.6), (4.8, -8.8, 37.4), (9.0, -7.4, 36.8), (12.0, -3.6, 36.0)],
                          [(0.7, -9.7, 35.9), (4.6, -9.6, 34.6), (8.8, -8.0, 32.8), (11.8, -4.0, 32.0)]], 1.7, "hull",
                      inside=(0, 0, 33), edge="dark", fine=(1, 2), bevel=0.45)
                shell(s, [[(5.6, -8.2, 31.6), (8.2, -6.6, 31.0), (10.2, -3.4, 30.6), (10.6, 0.6, 30.8)],
                          [(3.6, -6.4, 27.2), (5.8, -5.6, 26.9), (7.4, -3.2, 26.8), (7.8, 0.6, 27.2)]], 1.3, "grey",
                      inside=(0, 0, 29), fine=(1, 1), bevel=0.4)
        # The reactor's seat.
        with s.at(0, -6.6, 31.0, pitch=-6), s.frame(*FRONT):
            s.ring(16, 3.7, 5.3, 2.8, "steel", top1=4.6, bevel=0.45, foot=True)
            s.prism(16, 3.9, 1.0, "rubber", bevel=0)
        # A collar that stands up behind the head, with a blade on each side of it.
        shell(s, [[round_the(0, 0.8, a, 7.6, 38.0 + 0.4 * abs(a - 90) / 90) for a in (-18, 8, 36, 63, 90, 117, 144, 172, 198)],
                  [round_the(0, 0.8, a, 8.7, 43.6 - 2.6 * (abs(a - 90) / 108) ** 2) for a in (-18, 8, 36, 63, 90, 117, 144, 172, 198)]],
              1.3, "hull", inside=(0, 0.8, None), edge="dark", bevel=0.4)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                horn(s, [(7.8, 2.2, 39.4, 3.2, 2.4), (9.6, 3.2, 43.4, 3.0, 2.2), (9.8, 3.2, 47.0, 2.0, 1.6), (8.4, 2.2, 50.4, 0.4, 0.5)], "dark")
                horn(s, [(9.3, 1.8, 42.4, 1.3, 0.8), (9.8, 2.1, 45.0, 1.2, 0.7), (9.5, 2.1, 47.6, 0.5, 0.5)], "accent", pieces=2, bevel=0.2)

    with s.child("Reactor", (0, -8.2, 31.0)):
        with s.at(0, -6.6, 31.0, pitch=-6), s.frame(*FRONT):
            s.lathe([(3.1, 0.6), (3.2, 1.8), (2.6, 3.0), (1.4, 3.8), (0, 4.0)], 12, "light", bevel=0)

    def rib(turn):
        """A claw over the reactor, from its rim to its middle."""
        with s.at(0, -6.6, 31.0, pitch=-6), s.frame(*FRONT), s.at(yaw=turn):
            horn(s, [(5.0, 0, 0.6, 2.2, 1.8), (6.0, 0, 2.8, 2.2, 1.9), (4.9, 0, 5.0, 1.8, 1.6), (2.7, 0, 5.8, 1.2, 1.1), (1.0, 0, 5.2, 0.4, 0.5)],
                 "dark", across=(0, 1, 0), pieces=2)
    with s.child("Chest"):
        rib(-90)
    for side, m in SIDES:
        with s.child(f"Rib{side}", (4.6 * m, -7.4, 33.4)):
            rib(30 if m > 0 else 150)

    # The head: a black glass face under a scowling brow.
    with s.child("Head", (0, -0.8, 38.6)):
        with s.at(0, -0.8, 37.4):
            s.prism(10, 2.8, 3.4, "rubber", bevel=0.3, foot=True)
        with s.at(0, -2.4, 42.0):
            s.pod(4.2, 4.6, 4.6, "hull", n=16, rings=8, square=0.2, low=-60)
            s.plate(4.5, 5.2, 4.9, 1.0, "glass", across=(-152, -28), up=(-52, 34), n=8, rings=5, square=0.15, bevel=0.3)
            for _, m in SIDES:
                with s.at(1.9 * m, -5.05, 0.3, pitch=-6, yaw=16 * m), s.frame(*FRONT):
                    s.extrude([(-1.5 * m, -1.0), (1.7 * m, 0.0), (2.1 * m, 1.7), (-1.3 * m, -0.1)], 0.6, "light", bevel=0.12, foot=True)
            # The crown's band comes down between the eyes.
            for _, m in SIDES:
                with s.at(scale=(m, 1, 1)):
                    horn(s, [(0.0, -5.7, 1.0, 1.6, 1.3), (2.4, -5.2, 2.3, 1.8, 1.4), (4.3, -3.2, 3.4, 1.9, 1.4), (4.9, 0.2, 3.7, 1.7, 1.2)], "accent",
                         across=(0, 0, 1), pieces=2)
                    horn(s, [(3.6, -3.6, 2.6, 1.9, 1.6), (5.0, -3.6, 5.0, 1.8, 1.5), (5.4, -2.8, 8.0, 0.4, 0.5)], "dark", pieces=2)
            horn(s, [(0, -5.0, 1.6, 2.4, 2.0), (0, -5.4, 4.6, 2.6, 2.4), (0, -4.4, 7.4, 1.7, 1.7), (0, -2.8, 9.6, 0.4, 0.5)], "dark")
            horn(s, [(0, -6.6, 3.6, 1.0, 0.8), (0, -6.2, 5.6, 1.0, 0.7), (0, -5.0, 7.6, 0.4, 0.5)], "accent", pieces=2, bevel=0.2)

    with s.child("Jaw", (0, -1.6, 40.6)):
        with s.at(0, -2.4, 42.0):
            shell(s, [[(4.7, -1.4, -0.6), (4.4, -3.6, -1.4), (2.4, -5.6, -2.2), (0, -6.4, -2.5), (-2.4, -5.6, -2.2), (-4.4, -3.6, -1.4), (-4.7, -1.4, -0.6)],
                      [(4.0, -1.2, -3.4), (3.4, -3.4, -4.4), (1.8, -5.0, -5.4), (0, -5.8, -6.4), (-1.8, -5.0, -5.4), (-3.4, -3.4, -4.4), (-4.0, -1.2, -3.4)]],
                  1.2, "steel", inside=(0, -1.0, -3), bevel=0.35)

    # Arms.
    for side, m in SIDES:
        with s.child(f"Arm{side}", (13.0 * m, 0.4, 35.6)), s.at(scale=(m, 1, 1)):
            with s.at(13.0, 0.4, 35.6):
                s.pod(4.0, 4.2, 4.0, "dark", n=12, rings=6)
            with aimed(s, (13.6, 0.8, 34.5), (18.0, 2.8, 26)):
                s.prism(10, 2.7, 9.0, "dark", bevel=0.4, foot=True)
            # Pauldron: three plates lapped like tiles.
            with s.at(14.2, 0.4, 35.6):
                s.plate(8.4, 8.6, 8.4, 1.6, "hull", across=(-128, 128), up=(26, 84), n=12, rings=4, square=0.12, bevel=0.5)
                s.plate(8.0, 8.2, 8.2, 1.6, "accent", across=(-118, 118), up=(14, 30), n=12, rings=1, square=0.12, bevel=0.4)
                s.plate(7.5, 7.9, 8.2, 1.5, "hull", across=(-100, 100), up=(-12, 20), n=10, rings=2, square=0.12, bevel=0.45)
                s.plate(6.8, 7.2, 8.4, 1.4, "dark", across=(-84, 84), up=(-34, -8), n=8, rings=2, square=0.12, bevel=0.45)
                for a, k in ((-48, 0.85), (0, 1.0), (48, 0.85)):
                    x, y = math.cos(math.radians(a)), math.sin(math.radians(a))
                    horn(s, [(6.2 * x, 6.4 * y, 4.6, 3.2 * k, 3.0 * k), (8.4 * x, 8.6 * y, 6.8, 2.6 * k, 2.4 * k), (9.6 * x, 9.6 * y, 9.6 + 2 * k, 0.4, 0.4)],
                         "dark", across=(-y, x, 0), pieces=2)

    # The hammer: forearm, haft and head in one.
    with s.child("ForearmR", (-18.4, 2.6, 25.4)):
        with s.at(-18.4, 2.6, 25.4):
            with s.at(-2.9, roll=90):
                s.prism(12, 2.9, 5.8, "steel", bevel=0.5, foot=True)
        with aimed(s, (-18.4, 2.4, 26.4), (-20.4, -1.2, 10)):
            loft(s, [[(x * w, y * w, z) for x, y in ((-1, -0.7), (-0.6, -1.1), (0.6, -1.1), (1, -0.7), (1, 0.7), (0.6, 1.1), (-0.6, 1.1), (-1, 0.7))]
                     for z, w in ((0.6, 2.9), (3.4, 4.2), (8.6, 4.8), (10.4, 4.2))], "hull", bevel=0.6)
            with s.at(z=10.2):
                s.prism(10, 3.8, 1.6, "dark", bevel=0.4, foot=True)
        with s.at(-20.4, -1.2, 9.0):
            s.prism(10, 3.0, 7.4, "steel", bevel=0.4)
        with s.at(-20.4, -1.2, 0):
            s.box(9.6, 11.0, 10.4, "dark", bevel=1.0, foot=True, inset=[(lambda f: abs(f.normal.x) > 0.9, 2.0, -0.8, "rubber")])
            s.box(10.4, 3.2, 11.0, "accent", bevel=0.5)
            for m in (1, -1):
                with s.at(0, -4.2 * m, 5.5), s.frame((1, 0, 0), (0, 0, m), (0, -m, 0)):
                    loft(s, [[(x * w, y * w, z) for x, y in ((-1, -0.62), (-0.62, -1), (0.62, -1), (1, -0.62), (1, 0.62), (0.62, 1), (-0.62, 1), (-1, 0.62))]
                             for z, w in ((0, 5.0), (1.4, 5.5), (4.2, 5.5), (5.0, 5.0))], "hull", bevel=0.5)
                    with s.at(z=4.6):
                        s.box(7.0, 7.0, 1.0, "steel", bevel=0.4)
                        s.box(3.6, 3.6, 1.5, "light", bevel=0.2)
                        for x in (-1, 1):
                            for y in (-1, 1):
                                with s.at(3.0 * x, 3.0 * y, 0.6):
                                    s.prism(4, 1.7, 2.6, "dark", top=0.15, turn=45, bevel=0.2)

    # The cannon in a claw.
    elbow, wrist = Vector((18.0, 2.8, 26.2)), Vector((20.0, -4.6, 18.4))
    with s.child("ForearmL", elbow):
        with s.at(elbow.x - 2.9, elbow.y, elbow.z, roll=90):
            s.prism(12, 2.9, 5.8, "steel", bevel=0.5, foot=True)
        with aimed(s, elbow, wrist, front=(0, -1, 1)):
            loft(s, [[(x * w, y * w, z) for x, y in ((-1, -0.7), (-0.6, -1.1), (0.6, -1.1), (1, -0.7), (1, 0.7), (0.6, 1.1), (-0.6, 1.1), (-1, 0.7))]
                     for z, w in ((0.0, 2.8), (2.6, 4.0), (7.4, 4.5), (8.6, 4.0))], "hull", bevel=0.6)
            with s.at(z=8.2):
                s.ring(14, 2.3, 4.3, 3.4, "dark", top1=3.7, bevel=0.45, foot=True)
                s.prism(12, 2.5, 1.8, "light", bevel=0)
    along = (wrist - elbow).normalized()
    for k in range(3):
        turn = -90 + 120 * k
        with aimed(s, elbow, wrist, front=(0, -1, 1)):
            place = s.matrix
        at = place @ Matrix.Rotation(math.radians(turn), 4, "Z") @ Vector((4.0, 0, 9.6))
        with s.child(f"Talon{k + 1}", at):
            with aimed(s, elbow, wrist, front=(0, -1, 1)), s.at(yaw=turn):
                with s.at(3.8, 1.3, 9.8, pitch=90):
                    s.prism(8, 1.6, 2.6, "steel", bevel=0.3, foot=True)
                horn(s, [(4.0, 0, 9.4, 2.4, 2.2), (5.9, 0, 12.4, 2.3, 2.1), (5.6, 0, 15.8, 1.7, 1.6), (3.2, 0, 18.6, 0.4, 0.5)], ["hull", "hull", "accent"],
                     across=(0, 1, 0), pieces=3)

    # Legs.
    for side, m in SIDES:
        with s.child(f"Thigh{side}", (5.0 * m, 0.3, 20.6)), s.at(scale=(m, 1, 1)):
            with s.at(5.0, 0.3, 20.6):
                s.pod(3.0, 3.0, 3.0, "dark", n=10, rings=5)
            with aimed(s, (5.1, 0.2, 20.4), (6.0, -1.0, 12.6)):
                s.prism(10, 2.5, 8.0, "dark", bevel=0.4, foot=True)
                with s.at(0.2, -0.6, 1.4):
                    s.box(4.8, 4.0, 5.2, "grey", top=0.9, bevel=0.7, foot=True)
        with s.child(f"Shin{side}", (6.0 * m, -1.0, 12.6)), s.at(scale=(m, 1, 1)):
            with s.at(3.4, -1.0, 12.6, roll=90):
                s.prism(12, 2.5, 5.2, "steel", bevel=0.4, foot=True)

            def slice_of(z, x, y, w, f, b):
                return [(x, y - f, z), (x + 0.7 * w, y - 0.62 * f, z), (x + w, y, z), (x + 0.7 * w, y + 0.85 * b, z), (x, y + b, z),
                        (x - 0.7 * w, y + 0.85 * b, z), (x - w, y, z), (x - 0.7 * w, y - 0.62 * f, z)]
            loft(s, [slice_of(2.8, 6.6, 0.6, 3.1, 3.6, 2.6), slice_of(5.0, 6.6, 0.6, 2.6, 2.9, 2.4), slice_of(8.6, 6.4, 0.2, 3.3, 3.6, 3.2),
                     slice_of(11.6, 6.1, -0.6, 3.5, 3.8, 2.6), slice_of(13.0, 6.0, -1.0, 3.2, 3.6, 1.6)], "hull", bevel=0.45)
            horn(s, [(6.1, -4.4, 10.4, 1.4, 1.2), (6.0, -5.3, 13.0, 3.8, 1.9), (6.0, -4.9, 15.6, 2.8, 1.7), (6.0, -3.4, 18.4, 0.5, 0.6)], "dark", section=KEEL)
        with s.child(f"Foot{side}", (6.6 * m, 0.8, 3.6)), s.at(scale=(m, 1, 1)):
            with s.at(4.4, 0.8, 3.6, roll=90):
                s.prism(10, 2.0, 4.4, "dark", bevel=0.35, foot=True)

            def sole(y, w, h):
                return [(6.6 - w, y, 0), (6.6 + w, y, 0), (6.6 + w, y, h * 0.5), (6.6 + w * 0.6, y, h), (6.6 - w * 0.6, y, h), (6.6 - w, y, h * 0.5)]
            loft(s, [sole(5.0, 2.0, 2.4), sole(2.4, 2.9, 3.8), sole(-2.0, 3.3, 3.8), sole(-6.0, 3.2, 2.5), sole(-9.0, 1.8, 1.5)], "hull", bevel=0.45, foot=False)
            for x in (-1.6, 1.6):
                horn(s, [(6.6 + x, -7.0, 1.3, 2.4, 2.4), (6.6 + x * 1.1, -9.4, 1.1, 1.8, 1.9), (6.6 + x * 1.2, -11.4, 0.4, 0.5, 0.6)], "dark", pieces=2)

    # The cape: rows of plates, each row a bone that follows the one above.
    rows = ((38.0, 8.4, 28.6, 10.6, 15.0, 17.0), (30.0, 10.8, 20.6, 12.2, 17.0, 19.0), (22.0, 12.4, 12.6, 13.4, 19.0, 20.5), (14.0, 13.6, 4.0, 14.8, 20.0, 21.0))
    for i, (top, y0, low, y1, w0, w1) in enumerate(rows):
        with s.child("Chest" if i == 0 else f"Cape{i}", (0, y0, top)):
            for k, x in enumerate((-1, 1, 0)):
                drop = 1.8 if x == 0 else 0.0
                back = 0.9 if x == 0 else 0.0

                def spot(f, z):
                    """Across the plate (f from -1 to 1), down it (z from 0 to 1)."""
                    w = (w0 + (w1 - w0) * z) / 2
                    across = (x * 0.62 + f * (0.40 if x else 0.42)) * w
                    point = 2.0 * (1 - abs(f)) * z * z
                    return (across, y0 + (y1 - y0) * z + back - 3.4 * (across / w) ** 2, top + (low - drop - top) * z - point)
                shell(s, [[spot(f, z) for f in (-1, 0, 1)] for z in (0, 0.55, 1)], 1.3, "hull" if x else "grey", inside=(0, -20, None), edge="dark", bevel=0.4)

    parents = {"Chest": "Hips", "Head": "Chest", "Jaw": "Head", "Reactor": "Chest", "RibL": "Chest", "RibR": "Chest",
               "ArmL": "Chest", "ArmR": "Chest", "ForearmL": "ArmL", "ForearmR": "ArmR", "Talon1": "ForearmL", "Talon2": "ForearmL", "Talon3": "ForearmL",
               "ThighL": "Hips", "ThighR": "Hips", "ShinL": "ThighL", "ShinR": "ThighR", "FootL": "ShinL", "FootR": "ShinR",
               "Cape1": "Chest", "Cape2": "Cape1", "Cape3": "Cape2"}

    def clips(bones):
        b = Biped(bones, hands={"L": (20, -5, 18), "R": (-20, -1, 2)}, crouch=0.6, lean=0, knees=(0.15, -1, 0), stride=9.8, lift=3.0)
        made = b.clips()
        made["attack"] = made["idle"]
        return made

    return s, parents, clips, dict(texture=1024, ao=9.0, roughness=0.4, metallic=0.3)


ROBOTS = {"Overlord": overlord}
