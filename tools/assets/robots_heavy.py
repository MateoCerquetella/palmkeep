"""The big ones: Overlord and Crusher. (Each function returns shape, parents, clips and look: see rig_kit.py.)

They are posed by dope sheet: a pose is a dict of channels ("hips", "chest", "footL", ...), play() runs between poses,
and each robot's act() puts the channels on its bones. Trail then swings what hangs loose, by simulation.
"""
import math
from contextlib import contextmanager

import bmesh
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

from model_kit import FRONT, Shape, egg, facing
from rig_kit import FPS, LOOPS, Pose, hump, smooth, track, turned, wave

SIDES = (("L", 1), ("R", -1))


# MARK: Sculpting (on top of Shape)

BOX = ((-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5))
OCTAGON = ((-1, -0.62), (-0.62, -1), (0.62, -1), (1, -0.62), (1, 0.62), (0.62, 1), (-0.62, 1), (-1, 0.62))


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
    """A skin over rows of points (each going round the same way), closed at both ends. paint: a name, one per gap
    between rows, or a function of (gap, side)."""
    n = len(rows[0])
    bands = paint if isinstance(paint, list) else [paint] * (len(rows) - 1)
    verts = [p for row in rows for p in row]
    faces, paints = [], []
    for k, colour in enumerate(bands):
        for i in range(n):
            j = (i + 1) % n
            faces.append((k * n + i, k * n + j, (k + 1) * n + j, (k + 1) * n + i))
            paints.append(colour(k, i) if callable(colour) else colour)
    faces += [tuple(range(n))[::-1], tuple(range(len(verts) - n, len(verts)))]
    s.solid(verts, faces, paints + [paints[0], paints[-1]], **({"foot": True, "bevel": 0.4} | kw))


def horn(s, path, paint, across=(1, 0, 0), section=BOX, pieces=2, inlay=None, **kw):
    """A claw, blade or limb along path [(x, y, z, width, depth)]. Width lies along `across`; section is drawn in
    (width, depth), whose depth points along path x across. paint: a name, or several from its root to its tip.
    inlay: (paint, from, to, share of the width, which face: 1 or -1 along the depth), a strip let into it."""
    line = curve(path, pieces)
    rows, strip = [], []
    for i, p in enumerate(line):
        along = (Vector(line[min(i + 1, len(line) - 1)][:3]) - Vector(line[max(i - 1, 0)][:3])).normalized()
        side = Vector(across) - along * along.dot(across)
        side.normalize()
        deep = along.cross(side)
        rows.append([tuple(Vector(p[:3]) + side * u * p[3] + deep * v * p[4]) for u, v in section])
        if inlay and inlay[1] - 1e-6 <= i / (len(line) - 1) <= inlay[2] + 1e-6:
            strip.append((Vector(p[:3]) + deep * inlay[4] * p[4] / 2, side * p[3] * inlay[3], deep * inlay[4] * 0.4))
    if isinstance(paint, list):
        paint = [paint[min(len(paint) - 1, k * len(paint) // (len(rows) - 1))] for k in range(len(rows) - 1)]
    loft(s, rows, paint, **({"bevel": 0.3, "sharp": 35} | kw))
    if strip:
        thin = [1.0] * (len(strip) - 1) + [0.45]
        loft(s, [[tuple(at + across * u * k + out * v) for u, v in ((-0.5, -1), (0.5, -1), (0.4, 1), (-0.4, 1))]
                 for (at, across, out), k in zip(strip, thin)], inlay[0], bevel=0)


def shell(s, grid, thick, paint, inside=(0, 0, None), edge=None, fine=(1, 1), hollow=False, lining=None, **kw):
    """An armour plate: rows of points on its outer face, given a thickness inward. inside: a point it wraps round
    (None: level with it). edge: the rim's paint. paint: a name, or a function of the cell (row, column) from 0 to 1.
    hollow: no inner face, for a plate that lies on something else's bone. lining: the inner face's paint."""
    grid = [curve(row, fine[1]) for row in grid]
    grid = [list(col) for col in zip(*[curve(col, fine[0]) for col in zip(*grid)])]
    h, w = len(grid), len(grid[0])
    p = [[Vector(q) for q in row] for row in grid]
    middle = sum((q for row in p for q in row), Vector()) / (h * w)
    core = Vector([m if i is None else i for i, m in zip(inside, middle)])
    normals = [[Vector() for _ in row] for row in p]
    for r in range(h - 1):
        for c in range(w - 1):
            n = (p[r + 1][c + 1] - p[r][c]).cross(p[r][c + 1] - p[r + 1][c])
            for a, b in ((r, c), (r, c + 1), (r + 1, c), (r + 1, c + 1)):
                normals[a][b] += n
    out = 1 if sum(n.dot(q - core) for a, b in zip(normals, p) for n, q in zip(a, b)) > 0 else -1
    verts = [tuple(q) for row in p for q in row]
    verts += [tuple(q - n.normalized() * thick * out) for a, b in zip(normals, p) for n, q in zip(a, b)]
    colour = paint if callable(paint) else lambda r, c: paint
    faces, paints = [], []
    for r in range(h - 1):
        for c in range(w - 1):
            a = r * w + c
            faces.append((a, a + 1, a + w + 1, a + w) if out > 0 else (a + w, a + w + 1, a + 1, a))
            paints.append(colour((r + 0.5) / (h - 1), (c + 0.5) / (w - 1)))
            if not hollow:
                faces.append(tuple(h * w + k for k in faces[-1][::-1]))
                paints.append(lining or paints[-1])
    rim = [(0, c) for c in range(w)] + [(r, w - 1) for r in range(1, h)] + [(h - 1, c) for c in range(w - 2, -1, -1)] \
        + [(r, 0) for r in range(h - 2, 0, -1)]
    rim = [r * w + c for r, c in rim]
    for a, b in zip(rim, rim[1:] + rim[:1]):
        faces.append((a, b, h * w + b, h * w + a))
        paints.append(edge or colour(0.5, 0.5))
    s.solid(verts, faces, paints, **({"sharp": 50, "curved": True, "foot": True, "bevel": min(0.45, thick * 0.35)} | kw))


def cap(s, radii, thick, paint, across, up, n=8, rings=4, square=0.0, **kw):
    """A plate cut from a pod's skin: across in longitude (degrees; -90 is the front), up in latitude."""
    shell(s, [[egg(*radii, math.radians(across[0] + (across[1] - across[0]) * i / n), math.radians(up[0] + (up[1] - up[0]) * k / rings), square)
               for i in range(n + 1)] for k in range(rings + 1)], thick, paint, inside=(0, 0, 0), **kw)


def trim(s, gap=1.3):
    """Drops what lies against something else of the same bone, closer than anyone can look between: the backs of
    plates, and the body under them."""
    bm = s.bm
    bm.normal_update()
    gone = []
    for k in range(len(s.nodes)):
        own = [f for f in bm.faces if f[s.node] == k]
        at = {}
        polys = [tuple(at.setdefault(v, len(at)) for v in f.verts) for f in own]
        tree = BVHTree.FromPolygons([v.co for v in at], polys, epsilon=0)
        for f in own:
            n, c = f.normal, f.calc_center_median()
            for p in [c] + [c.lerp(v.co, 0.9) for v in f.verts] + [c.lerp((a.co + b.co) / 2, 0.9) for a, b in zip(f.verts, f.verts[1:] + f.verts[:1])]:
                hit = tree.ray_cast(p + n * 0.02, n, gap)
                if hit[0] is None or hit[1].dot(n) > -0.3:
                    break
            else:
                gone.append(f)
    bmesh.ops.delete(bm, geom=gone, context="FACES")  # with their corners: finish() gives a loose one to every bone
    print(f"TRIMMED {len(gone)} faces nobody can see")
    return s


def stripes(s, w, h, thick, n, paints=("hazard", "dark"), lean=0.7, **kw):
    """Warning stripes: a panel w by h across this space's X and Y and thick along Z, in n slanting bands."""
    run = h * lean
    wide, spots, faces, colours = (w + run) / n, {}, [], []

    def cut(poly, edge, side):
        out = []
        for a, b in zip(poly, poly[1:] + poly[:1]):
            if a[0] * side <= edge:
                out.append(a)
            if (a[0] * side - edge) * (b[0] * side - edge) < 0:
                out.append((edge * side, a[1] + (b[1] - a[1]) * (edge * side - a[0]) / (b[0] - a[0])))
        return out
    for i in range(n):
        x = -w / 2 - run + wide * i
        band = cut(cut([(x, -h / 2), (x + wide, -h / 2), (x + wide + run, h / 2), (x + run, h / 2)], w / 2, 1), w / 2, -1)
        band = list(dict.fromkeys(spots.setdefault((round(a, 3), round(b, 3)), len(spots)) for a, b in band))
        if len(band) > 2:
            faces.append(tuple(band))
            colours.append(paints[i % len(paints)])
    m, edges = len(spots), {(a, b) for f in faces for a, b in zip(f, f[1:] + f[:1])}
    rim = [(a, b) for a, b in sorted(edges) if (b, a) not in edges]
    s.solid([(x, y, thick) for x, y in spots] + [(x, y, 0) for x, y in spots], faces + [(b, a, m + a, m + b) for a, b in rim],
            colours + [paints[-1]] * len(rim), **({"bevel": 0} | kw))


@contextmanager
def aimed(s, a, b, front=(0, -1, 0)):
    """Parts made inside stand on a, their Z toward b and their -Y toward front."""
    z = (Vector(b) - Vector(a)).normalized()
    y = (z * z.dot(front) - Vector(front)).normalized()
    before = s.matrix
    s.matrix = before @ Matrix.Translation(a) @ Matrix((y.cross(z), y, z)).transposed().to_4x4()
    yield
    s.matrix = before


def round_the(x, y, longitude, radius, z):
    """A point at a longitude (degrees; -90 is the front) round an upright line."""
    a = math.radians(longitude)
    return (x + radius * math.cos(a), y + radius * math.sin(a), z)


def slice_of(z, w, front, back, n=12, square=0.4, x=0.0, y=0.0):
    """A rounded slice through a body, to loft."""
    out = []
    for i in range(n):
        c, d = (math.copysign(abs(v) ** (1 - square), v) for v in (math.cos(2 * math.pi * i / n), math.sin(2 * math.pi * i / n)))
        out.append((x + w * c, y + (back if d > 0 else front) * d, z))
    return out


# MARK: Moving

def play(t, *keys):
    """A dope sheet: (when, {channel: value}[, ease into it]) keys, the first with every channel. A channel runs
    between the keys that name it, so parts can arrive at different times."""
    return {name: track(t, *[(k[0], k[1][name], *k[2:]) for k in keys if name in k[1]]) for name in keys[0][1]}


def ring(x, decay=8.0, hz=5.0):
    """x seconds after a blow: past the mark and back, dying away. Starts from nothing, so nothing jumps."""
    return math.exp(-decay * x) * math.sin(2 * math.pi * hz * x) if x > 0 else 0.0


def skins(s):
    """The model's corners by bone (rest space), so a clip can ask how low something hangs."""
    spots = {}
    for f in s.bm.faces:
        bone = s.nodes[f[s.node]][0] if f[s.node] else "root"
        spots.setdefault(bone, set()).update(tuple(v.co) for v in f.verts)
    return {bone: np.array(sorted(spots[bone])) for bone in spots}


def lowest(p, skin, *bones):
    """How low the pose hangs: all of it, or some bones."""
    p.solve()
    lows = []
    for b in bones or skin:
        m = np.array(p.world(b))
        lows.append(float((skin[b] @ m[2, :3]).min() + m[2, 3]))
    return min(lows)


def add(c, **more):
    """Puts something on top of a pose's channels."""
    for k, v in more.items():
        c[k] = tuple(a + b for a, b in zip(c[k], v)) if isinstance(v, tuple) else c[k] + v
    return c


def stand_on(p, feet, c):
    """Both legs: a foot where foot{L,R} puts it, or None and the leg hangs by leg{L,R}: thigh, how far out, knee, toes."""
    for side, m in SIDES:
        if c["foot" + side] is None:
            thigh, out, knee, toes = c["leg" + side]
            p.turn("Thigh" + side, pitch=thigh, roll=-out * m)
            p.turn("Shin" + side, pitch=knee)
            p.turn("Foot" + side, pitch=toes)
        else:
            feet.put(p, side, *c["foot" + side], knee=c["knee" + side])


def settled(bones, act, c, lows):
    """How far up the pose has to go to lie on whatever is lowest. lows(p): how low it hangs."""
    rest = 0.0
    for _ in range(3):
        q = Pose(bones)
        act(q, dict(c, root=(0, 0, rest)))
        rest -= lows(q)
    return rest


def place(p, bone, m):
    """Puts a bone where m (rest space to model space) says, whatever it hangs from."""
    p.goals.pop(bone, None)
    p.fixed[bone] = p.world(p.bones.parent[bone]).inverted() @ m


def hinge(p, bone, axis, degrees):
    """Turns a bone about any axis (rest space) through its pivot."""
    at = p.bones.pivot[bone]
    p.fixed[bone] = Matrix.Translation(at) @ Matrix.Rotation(math.radians(degrees), 4, axis) @ Matrix.Translation(-at)


class Feet:
    """Feet that roll: tipped onto the toe or the heel, the edge they stand on stays where it was."""

    def __init__(self, bones, skin, knee=(0.15, -1.0, 0.0)):
        self.at = {side: bones.pivot[f"Foot{side}"] for side, _ in SIDES}
        self.sole = {side: skin[f"Foot{side}"][:, 1:] - np.array(self.at[side][1:]) for side, _ in SIDES}
        self.knee = knee

    def put(self, p, side, x=0.0, y=0.0, z=0.0, pitch=0.0, yaw=0.0, knee=None):
        """x outward, y back, z clear of the ground, from where it stands at rest; yaw + turns the toes out."""
        m = 1 if side == "L" else -1
        a, sole, at = math.radians(pitch), self.sole[side], self.at[side]
        drop = float((sole[:, 0] * math.sin(a) + sole[:, 1] * math.cos(a)).min())
        edge = sole[:, 0].min() if pitch > 0 else sole[:, 0].max()
        slide = edge * (1 - math.cos(a)) - at.z * math.sin(a)
        k = knee or self.knee
        p.reach(f"Thigh{side}", f"Shin{side}", f"Foot{side}", (at.x + x * m, at.y + y + slide, z - drop), bend=(k[0] * m, k[1], k[2]))
        p.level(f"Foot{side}", pitch=pitch, yaw=yaw * m)


def stomp(phase, stride, lift, duty, push=24.0, hang=0.72):
    """One foot's trip through a heavy walk: flat on the ground and carried back, peeled off its toe, swung forward,
    held up there a moment, dropped. (y, z, pitch) for Feet.put; it lands at phase 0."""
    phase %= 1.0
    if phase < duty:
        k = phase / duty
        return stride * (k - 0.5), 0.0, push * smooth((k - 0.66) / 0.34)
    k = (phase - duty) / (1 - duty)
    y = stride * (0.5 - track(k, (0, 0.0), (hang, 1.03), (1, 1.0)))
    z = lift * track(k, (0, 0.0), (0.5, 1.0, "out"), (hang, 0.92), (1, 0.0, "in"))
    return y, z, track(k, (0, push), (0.45, push * 0.25), (hang, -9.0), (1, 0.0, "in"))


class Trail:
    """A chain of bones that hangs off another and swings late. The clip is run through once beforehand to see how
    the body moves, and the chain simulated behind it: each link a weight on a stick.

    links: the bones in order, end: where the last one ends (rest space). fall: gravity, mm/s2. spring: how hard it is
    pulled back to its rest shape, 1/s2. drag: 1/s. walls: {bone: how far forward (y) each weight may come in that
    bone's rest space}. rods: [(bone, point, radius)] it hangs over, as if they ran from side to side."""

    def __init__(self, bones, anchor, links, end, fall=1500.0, spring=0.0, drag=3.0, walls=None, rods=(), floor=1.0):
        self.bones, self.anchor, self.links = bones, anchor, links
        self.rest = [bones.pivot[b].copy() for b in links] + [Vector(end)]
        self.fall, self.spring, self.drag, self.walls, self.rods, self.floor = fall, spring, drag, walls or {}, rods, floor
        self.watch = [anchor] + list(self.walls) + [r[0] for r in rods]

    def tick(self, now, before, body, h):
        """One small step: weights fall and are pulled into line. body: where the watched bones are."""
        hook = body[self.anchor]
        lengths = [(b - a).length for a, b in zip(self.rest, self.rest[1:])]
        new = [hook @ self.rest[0]]
        for i in range(1, len(now)):
            pull = (hook @ self.rest[i] - now[i]) * self.spring - Vector((0, 0, self.fall))
            new.append(now[i] + (now[i] - before[i]) * max(0.0, 1 - self.drag * h) + pull * h * h)
        for _ in range(6):
            for i in range(1, len(new)):
                way = new[i] - new[i - 1]
                off = way * (1 - lengths[i - 1] / max(way.length, 1e-6))
                if i == 1:
                    new[i] -= off
                else:
                    new[i - 1] += off * 0.4
                    new[i] -= off * 0.6
            for bone, fronts in self.walls.items():
                back = body[bone].inverted()
                for i, y in enumerate(fronts, 1):
                    q = back @ new[i]
                    if q.y < y:
                        q.y = y
                        new[i] = body[bone] @ q
            for bone, point, radius in self.rods:
                c = body[bone] @ Vector(point)
                for i in range(1, len(new)):
                    d = Vector((0, new[i].y - c.y, new[i].z - c.z))
                    if d.length < radius:
                        d = Vector((0, max(d.y, 0.05), max(d.z, 0.0))).normalized() * radius
                        new[i] = Vector((new[i].x, c.y + d.y, c.z + d.z))
            if self.floor is not None:
                for i in range(1, len(new)):
                    new[i].z = max(new[i].z, self.floor)
            new[0] = hook @ self.rest[0]
        return new, now

    def bent(self, spots, hook):
        """The links' own matrices for these weights."""
        out, above, spin = [], hook, hook.to_quaternion()
        for i in range(len(self.links)):
            spin = (spin @ (self.rest[i + 1] - self.rest[i])).rotation_difference(spots[i + 1] - spots[i]) @ spin
            m = Matrix.Translation(above @ self.rest[i]) @ spin.to_matrix().to_4x4() @ Matrix.Translation(-self.rest[i])
            out.append(above.inverted() @ m)
            above = m
        return out

    def behind(self, seconds, fn, loop, finish=0.3):
        """The clip fn with the chain swinging behind it. finish: over how much of its end a clip that doesn't loop
        comes to rest."""
        n, fine = max(2, round(seconds * FPS)), 4
        h = seconds / (n * fine)
        body = []
        for i in range(n * fine + 1):
            p = Pose(self.bones)
            fn(p, i / (n * fine))
            p.solve()
            body.append({b: p.world(b) for b in self.watch})

        def still(where, spots, time=3.0):
            before = spots
            for _ in range(round(time / 0.01)):
                spots, before = self.tick(spots, before, where, 0.01)
                before = [a.lerp(b, 0.08) for a, b in zip(before, spots)]
            return spots
        spots = still(body[0], [body[0][self.anchor] @ q for q in self.rest])
        before, made = spots, []
        for lap in range(4 if loop else 1):
            made = [spots]
            for i in range(1, n * fine + 1):
                spots, before = self.tick(spots, before, body[i], h)
                if i % fine == 0:
                    made.append(spots)
        if loop:
            made[-1] = made[0]
        elif finish:
            end = still(body[-1], spots)
            home = body[-1][self.anchor].inverted()
            for i in range(n + 1):
                k = smooth((i / n - 1 + finish) / finish)
                there = body[i * fine][self.anchor] @ home
                made[i] = [a.lerp(there @ b, k) for a, b in zip(made[i], end)]
        frames = [self.bent(spots, body[i * fine][self.anchor]) for i, spots in enumerate(made)]

        def posed(p, t):
            fn(p, t)
            for bone, m in zip(self.links, frames[min(n, round(t * n))]):
                p.fixed[bone] = m
        return posed


# MARK: Overlord

def overlord():
    """The boss, and the Titan card: a tyrant in pale plate and black iron. A crown of five blades, a reactor held in
    three claws, a cape of plates, a war hammer for a right arm and a cannon in a claw for a left."""
    s = Shape(40)

    # The hips, and a short skirt of plates.
    with s.child("Hips", (0, 0, 21.5)):
        with s.at(0, 0.3, 17.9):
            s.box(7.8, 6.0, 5.0, "dark", top=(1.3, 1.15, 0, 0), bevel=0.9, foot=True)
        with s.at(0, 0, 21.6, scale=(1, 0.82, 1)):
            s.prism(12, 6.4, 2.3, "steel", bevel=0.5, foot=True)
        horn(s, [(0, -5.6, 23.8, 4.4, 1.7), (0, -6.8, 20.2, 5.0, 1.8), (0, -7.0, 16.2, 4.2, 1.7), (0, -6.2, 12.2, 0.8, 1.0)], "hull", bevel=0.4)
        horn(s, [(0, -7.9, 21.6, 1.9, 0.8), (0, -8.1, 17.2, 1.7, 0.8), (0, -7.6, 14.4, 0.7, 0.7)], "accent", bevel=0.25, pieces=1)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                shell(s, [[round_the(0.6, 0.2, a, r, z) for a in (-62, -34, -6, 22, 48)] for r, z in ((6.9, 23.6), (9.4, 16.8))], 1.5, "dark", bevel=0.45)
                shell(s, [[round_the(0.6, 0.2, a, r + 0.5, z) for a in (-46, -20, 6, 32)] for r, z in ((7.4, 22.6), (9.0, 18.7))], 1.0, "hull", bevel=0.35)

    def seat():
        """The reactor's own space: X and Y across its mouth, Z out of the chest."""
        return s.at(0, -6.4, 30.0, pitch=-7)

    with s.child("Chest", (0, 0.2, 24.6)):
        # A ribbed waist, and the barrel of the chest.
        with s.at(0, 0.2, 0, scale=(1, 0.82, 1)):
            s.lathe([(4.6, 22.4), (5.3, 23.4), (4.5, 24.3), (5.2, 25.2), (4.6, 26.0)], 12, "rubber", bevel=0)
        loft(s, [slice_of(25.2, 4.8, 4.4, 4.2), slice_of(27.8, 7.8, 6.4, 5.8), slice_of(31.0, 10.0, 7.6, 6.8), slice_of(34.4, 10.6, 7.2, 7.0),
                 slice_of(37.4, 6.4, 4.0, 5.0)], "dark", bevel=0.4, sharp=50, curved=True)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                # Breastplates that sweep up to the shoulders, and plates down the flanks.
                shell(s, [[(0.8, -5.0, 37.6), (4.6, -5.4, 38.6), (8.6, -4.4, 38.6), (11.4, -1.8, 37.8)],
                          [(0.8, -8.6, 36.3), (4.8, -8.8, 36.2), (9.0, -7.3, 35.6), (12.0, -3.4, 35.0)],
                          [(0.8, -9.5, 34.9), (4.6, -9.5, 33.6), (8.8, -7.9, 31.8), (11.8, -3.8, 31.0)]], 1.7, "hull",
                      inside=(0, 0, 32), edge="dark", fine=(1, 2), bevel=0.45)
                shell(s, [[(5.7, -8.0, 30.6), (8.2, -6.4, 30.0), (10.2, -3.2, 29.6), (10.6, 0.6, 29.8)],
                          [(3.8, -6.4, 26.3), (5.8, -5.6, 26.0), (7.6, -3.2, 25.9), (8.0, 0.6, 26.2)]], 1.3, "grey",
                      inside=(0, 0, 28), bevel=0.4)
        # The reactor's seat, and the lowest of the claws that hold it.
        with seat(), s.frame(*FRONT):
            s.lathe([(5.7, 0), (5.7, 1.5), (5.0, 2.7), (4.3, 2.8), (3.6, 2.2), (3.4, 0.9), (0, 0.9)], 18, ["dark", "dark", "dark", "steel", "rubber", "rubber"], bevel=0)
        # A collar that stands up behind the head, and a blade on each side of it.
        around = (-14, 20, 55, 90, 125, 160, 194)
        shell(s, [[round_the(0, 0.6, a, 7.4, 36.6 + 0.5 * abs(a - 90) / 90) for a in around],
                  [round_the(0, 0.6, a, 8.8, 42.6 - 2.6 * (abs(a - 90) / 104) ** 2) for a in around]], 1.4, "hull", inside=(0, 0.6, None), edge="dark", bevel=0.45)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                horn(s, [(8.0, 2.4, 38.0, 3.6, 2.6), (10.0, 3.2, 42.4, 3.5, 2.5), (10.3, 3.0, 46.2, 2.4, 1.8), (8.9, 2.0, 50.2, 0.4, 0.5)], "dark", bevel=0.4,
                     inlay=("accent", 0.32, 0.84, 0.5, -1))
                # Clasps where the cape hangs from the shoulder blades.
                with s.at(6.0, 7.4, 34.8, pitch=-96):
                    s.prism(10, 2.4, 2.8, "steel", bevel=0.5, foot=True)
                    with s.at(z=2.6):
                        s.prism(8, 1.4, 0.7, "accent", bevel=0, foot=True)

    with s.child("Reactor", (0, -7.0, 30.1)):
        with seat(), s.frame(*FRONT):
            s.lathe([(3.1, 0.8), (3.2, 1.8), (2.6, 3.2), (1.4, 3.9), (0, 4.1)], 16, "light", bevel=0)

    def rib(turn):
        """A claw over the reactor, from its rim to its middle."""
        with seat(), s.frame(*FRONT), s.at(yaw=turn):
            horn(s, [(5.2, 0, 0.6, 2.6, 2.0), (6.3, 0, 2.9, 2.5, 2.1), (5.0, 0, 5.1, 2.0, 1.7), (2.8, 0, 5.9, 1.3, 1.2), (1.1, 0, 5.3, 0.4, 0.5)],
                 "dark", across=(0, 1, 0), bevel=0.35, pieces=1)
    rib_axis = {}
    with s.child("Chest"):
        rib(-90)
    for side, m in SIDES:
        turn = 32 if m > 0 else 148
        with seat(), s.frame(*FRONT), s.at(yaw=turn):
            at, rib_axis[side] = s.matrix @ Vector((5.6, 0, 1.0)), s.matrix.to_3x3() @ Vector((0, 1, 0))  # + swings it open
        with s.child(f"Rib{side}", at):
            rib(turn)

    # The head: black glass and two cruel eyes under an iron scowl, framed in pale plate.
    head = (0, -3.0, 42.0)
    with s.child("Head", (0, -0.8, 38.2)):
        with s.at(0, -0.8, 36.0):
            s.prism(10, 2.9, 4.0, "rubber", bevel=0, foot=True)
        with s.at(*head):
            s.pod(4.7, 4.9, 5.0, "hull", n=14, rings=6, square=0.22, low=-48)
            s.plate(5.0, 5.7, 5.3, 1.0, "glass", across=(-150, -30), up=(-52, 30), n=6, rings=2, square=0.15, bevel=0)
            with s.at(0, -4.9, -4.4), s.frame(*FRONT):  # what shows when the jaw drops
                s.box(2.8, 1.3, 0.5, "light", bevel=0, foot=True)
            for _, m in SIDES:
                with s.at(scale=(m, 1, 1)):
                    with s.at(2.15, -5.55, 0.15, pitch=-5, yaw=17), s.frame(*FRONT):
                        s.extrude([(-1.7, -1.35), (1.6, -0.1), (2.3, 1.75), (-1.5, -0.25)], 0.65, "light", bevel=0, foot=True)
                    horn(s, [(0.0, -6.7, 1.0, 2.3, 1.6), (2.6, -6.0, 2.6, 2.1, 1.7), (4.9, -3.5, 4.0, 2.0, 1.7), (5.5, 0.4, 4.2, 1.6, 1.3)], "dark",
                         across=(0, 0, 1), bevel=0.35)
                    shell(s, [[(4.0, -5.2, 1.8), (5.4, -2.8, 3.0), (5.5, 0.6, 3.0)], [(4.2, -5.0, -0.8), (5.6, -2.5, -0.6), (5.6, 0.6, -0.6)],
                              [(3.4, -4.8, -3.0), (4.7, -2.2, -3.8), (4.8, 0.4, -3.4)]], 1.3, "hull", inside=(0, 0, 0), bevel=0.4)
                    horn(s, [(4.5, -3.5, 3.4, 2.5, 2.0), (6.1, -3.5, 5.8, 2.3, 1.9), (6.6, -2.6, 8.4, 0.4, 0.5)], "dark", bevel=0.35)
            horn(s, [(0, -5.6, 1.8, 2.9, 2.4), (0, -6.3, 4.6, 3.3, 2.7), (0, -5.2, 7.0, 2.2, 2.0), (0, -3.2, 9.2, 0.4, 0.5)], "dark", bevel=0.4,
                 inlay=("accent", 0.17, 0.84, 0.5, -1))
            # The crown's band goes on round the back, and a crest runs down from it.
            s.plate(5.4, 5.6, 5.5, 1.1, "dark", across=(8, 172), up=(33, 52), n=6, rings=1, square=0.22, bevel=0.35)
            horn(s, [(0, 0.4, 5.1, 1.6, 1.2), (0, 3.2, 4.3, 2.0, 1.4), (0, 5.2, 0.6, 1.4, 1.2)], "accent", bevel=0.3)

    with s.child("Jaw", (0, -2.4, 40.6)):
        with s.at(*head):
            rows = ((4.9, -1.6, -0.9), (4.5, -4.2, -1.7), (2.3, -6.2, -2.3), (1.0, -6.9, -2.4)), ((4.2, -1.4, -4.0), (3.6, -3.6, -4.6), (1.9, -5.4, -5.2), (0.9, -6.4, -5.9))
            shell(s, [list(row) + [(-x, y, z) for x, y, z in row[::-1]] for row in rows], 1.3,
                  lambda r, c: "rubber" if abs(abs(c - 0.5) - 1 / 7) < 0.03 else "steel", inside=(0, 0, -3), edge="steel", bevel=0.3)

    # Arms, each under a shoulder of plates lapped like tiles.
    for side, m in SIDES:
        with s.child(f"Arm{side}", (13.0 * m, 0.4, 34.4)), s.at(scale=(m, 1, 1)):
            with s.at(13.0, 0.4, 34.4):
                s.pod(3.8, 4.0, 3.8, "dark", n=8, rings=4, bevel=0)
            with aimed(s, (13.6, 0.7, 33.4), (17.9, 2.4, 25)):
                s.prism(10, 2.7, 8.6, "dark", bevel=0)
            with s.at(14.0, 0.4, 34.4):
                s.pod(8.0, 8.3, 8.4, "hull", n=16, rings=3, square=0.12, low=26, high=90, bevel=0.6)
                s.plate(7.8, 8.1, 8.3, 1.6, "accent", across=(-112.5, 112.5), up=(13, 31), n=10, rings=1, square=0.12, bevel=0)
                s.plate(7.3, 7.6, 8.3, 1.5, "hull", across=(-101.25, 101.25), up=(-12, 20), n=9, rings=1, square=0.12, bevel=0.5)
                s.plate(6.6, 6.9, 8.5, 1.4, "dark", across=(-84, 84), up=(-32, -8), n=6, rings=1, square=0.12, bevel=0.4)
                for a, k in ((-54, 0.8), (0, 1.1), (54, 0.8)) if m < 0 else ((-32, 0.9), (32, 0.9)):
                    x, y = math.cos(math.radians(a)), math.sin(math.radians(a))
                    horn(s, [(5.8 * x, 6.0 * y, 5.2, 4.0 * k, 3.7 * k), (8.2 * x, 8.4 * y, 7.2 + k, 3.0 * k, 2.8 * k), (9.4 * x, 9.5 * y, 8.8 + 2.6 * k, 0.5, 0.5)],
                         "dark", across=(-y, x, 0), bevel=0.4)

    # The hammer: forearm, haft and head in one. It stands on the ground, head down.
    fist = Vector((-20.4, -1.4, 0))
    with s.child("ForearmR", (-18.0, 2.4, 24.8)):
        with s.at(-20.9, 2.4, 24.8, roll=90):
            s.prism(12, 2.9, 5.8, "steel", bevel=0.5, foot=True)
        with aimed(s, (-18.0, 2.2, 25.6), (-20.3, -1.4, 11)):
            loft(s, [[(x * w, y * w * 1.08, z) for x, y in OCTAGON] for z, w in ((0.4, 2.8), (3.2, 4.1), (8.2, 4.7), (9.8, 4.0))], "hull", bevel=0.55)
            with s.at(0, -4.9, 3.2, pitch=4):
                s.box(2.6, 1.2, 4.6, "accent", bevel=0.35, foot=True)
            with s.at(z=9.4):
                s.prism(10, 3.7, 1.7, "dark", bevel=0.4, foot=True)
        with s.at(fist.x, fist.y, 9.6):
            s.prism(10, 2.9, 6.4, "steel", bevel=0)
        with s.at(*fist):
            s.box(9.8, 11.0, 10.8, "dark", bevel=0.8, foot=True, inset=[(lambda f: abs(f.normal.x) > 0.9, 1.6, -0.8, "rubber")])
            with s.at(z=0.1):
                s.box(10.8, 3.0, 11.4, "accent", bevel=0.5, foot=True)
            for m in (1, -1):
                with s.at(0, -4.4 * m, 5.8), s.frame((1, 0, 0), (0, 0, m), (0, -m, 0)):
                    loft(s, [[(x * w, y * w, z) for x, y in OCTAGON] for z, w in ((0, 5.0), (1.5, 5.8), (5.2, 5.8))], "hull", bevel=0.65)
                    with s.at(z=4.8):
                        s.box(7.4, 7.4, 1.1, "dark", bevel=0.4)
                        s.box(4.0, 4.0, 1.7, "light", bevel=0)
                        for x in (-1, 1):
                            for y in (-1, 1):
                                with s.at(3.1 * x, 3.1 * y, 0.7):
                                    s.prism(4, 1.8, 2.8, "steel", top=0.12, turn=45, bevel=0)

    # The cannon in a claw.
    elbow, wrist = Vector((17.6, 3.0, 25.2)), Vector((19.8, -4.8, 17.4))
    barrel = (wrist - elbow).normalized()
    bore = elbow + barrel * 15
    with s.child("ForearmL", elbow):
        with s.at(elbow.x - 2.9, elbow.y, elbow.z, roll=90):
            s.prism(12, 2.8, 5.8, "steel", bevel=0.5, foot=True)
        with aimed(s, elbow, wrist, front=(0, -1, 1)):
            loft(s, [[(x * w, y * w, z) for x, y in OCTAGON] for z, w in ((0.0, 2.8), (2.4, 4.0), (6.8, 4.6), (8.2, 4.2))], "hull", bevel=0.55)
            with s.at(0, -4.5, 3.0, pitch=5):
                s.box(2.6, 1.2, 3.8, "accent", bevel=0.35, foot=True)
            with s.at(z=7.8):
                s.lathe([(4.3, 0), (4.9, 0.6), (4.9, 1.8), (4.0, 3.6), (3.2, 3.6), (2.6, 1.6), (0, 1.6)], 14, ["dark"] * 5 + ["light"], bevel=0)
    talon_axis = {}
    for k in range(3):
        with aimed(s, elbow, wrist, front=(0, -1, 1)), s.at(yaw=-90 + 120 * k):
            at, talon_axis[k + 1] = s.matrix @ Vector((4.6, 0, 9.4)), s.matrix.to_3x3() @ Vector((0, 1, 0))  # + opens it
            with s.child(f"Talon{k + 1}", at):
                with s.at(4.5, 1.5, 9.4, pitch=90):
                    s.prism(8, 1.7, 3.0, "steel", bevel=0, foot=True)
                horn(s, [(4.6, 0, 9.0, 2.8, 2.4), (6.8, 0, 12.4, 2.7, 2.4), (6.4, 0, 16.4, 2.0, 1.9), (3.4, 0, 19.8, 0.4, 0.5)], ["hull", "hull", "accent"],
                     across=(0, 1, 0), bevel=0.35)

    # Long armoured greaves.
    for side, m in SIDES:
        with s.child(f"Thigh{side}", (5.2 * m, 0.3, 20.8)), s.at(scale=(m, 1, 1)):
            with s.at(5.2, 0.3, 20.8):
                s.pod(3.0, 3.0, 3.0, "dark", n=8, rings=4, bevel=0)
            with aimed(s, (5.3, 0.2, 20.6), (6.2, -1.0, 12.9)):
                s.prism(8, 2.6, 8.0, "dark", bevel=0)
                with s.at(0.3, -0.5, 1.6):
                    s.box(5.0, 4.4, 4.6, "hull", top=0.88, bevel=0.7, foot=True)
        with s.child(f"Shin{side}", (6.2 * m, -1.0, 12.9)), s.at(scale=(m, 1, 1)):
            with s.at(3.5, -1.0, 12.9, roll=90):
                s.prism(12, 2.5, 5.4, "steel", bevel=0.4, foot=True)

            def calf(z, x, y, w, f, b):
                return [(x, y - f, z), (x + 0.75 * w, y - 0.6 * f, z), (x + w, y, z), (x + 0.7 * w, y + 0.85 * b, z), (x, y + b, z),
                        (x - 0.7 * w, y + 0.85 * b, z), (x - w, y, z), (x - 0.75 * w, y - 0.6 * f, z)]
            loft(s, [calf(2.9, 6.8, 0.6, 3.5, 4.0, 2.8), calf(5.2, 6.8, 0.6, 2.7, 3.0, 2.5), calf(10.2, 6.5, -0.2, 3.7, 4.0, 3.2), calf(13.3, 6.2, -1.0, 3.3, 3.6, 1.6)],
                 "hull", bevel=0.45)
            horn(s, [(6.3, -4.5, 10.0, 1.4, 1.2), (6.2, -5.7, 13.0, 4.2, 2.0), (6.2, -5.2, 15.8, 3.0, 1.8), (6.2, -3.5, 18.8, 0.5, 0.6)], "dark", bevel=0.35)
            s.bar((6.7, -3.4, 5.6), (6.4, -4.5, 9.6), 1.4, 0.8, "accent", up=(0, -1, 0), sink=0.3, bevel=0.2)
        with s.child(f"Foot{side}", (6.8 * m, 0.8, 3.6)), s.at(scale=(m, 1, 1)):
            with s.at(4.6, 0.8, 3.6, roll=90):
                s.prism(8, 2.0, 4.4, "dark", bevel=0, foot=True)

            def sole(y, w, h):
                return [(6.8 - w, y, 0), (6.8 + w, y, 0), (6.8 + w, y, h * 0.5), (6.8 + w * 0.6, y, h), (6.8 - w * 0.6, y, h), (6.8 - w, y, h * 0.5)]
            loft(s, [sole(5.0, 2.1, 2.4), sole(2.2, 3.0, 3.8), sole(-2.4, 3.5, 3.6), sole(-7.0, 3.2, 2.2)], "hull", bevel=0.5, foot=False)
            for x in (-1.7, 1.7):
                horn(s, [(6.8 + x, -6.0, 1.5, 2.8, 2.6), (6.8 + x * 1.1, -8.8, 1.3, 2.3, 2.2), (6.8 + x * 1.2, -11.0, 0.5, 0.5, 0.6)], "dark", bevel=0.3, pieces=1)

    # The cape: rows of pointed plates, each row a bone that follows the one above, its top tucked under that one's hem.
    rows = ((36.6, 8.2, 29.6, 11.2, 14.0, 17.0), (30.4, 9.8, 22.4, 12.5, 16.5, 19.0), (23.2, 11.1, 15.2, 13.7, 18.5, 20.5), (16.0, 12.3, 8.2, 14.9, 20.0, 21.5))
    for i, (top, y0, low, y1, w0, w1) in enumerate(rows):
        with s.child("Chest" if i == 0 else f"Cape{i}", (0, y0, top)):
            for x in (-1, 1, 0):
                def spot(f, z):
                    """Across the plate (f from -1 to 1), down it (z from 0 to 1)."""
                    w = (w0 + (w1 - w0) * z) / 2
                    across = (x * 0.63 + f * (0.41 if x else 0.36)) * w
                    point = (2.4 if x else 3.6) * (1 - abs(f)) * z
                    return (across, y0 + (y1 - y0) * z + (0 if x else 0.9 * z) - 3.6 * (across / w) ** 2, top + (low - top) * z - point)
                shell(s, [[spot(f, z) for f in (-1, 0, 1)] for z in (0, 1)], 1.4, "dark" if x else "hull", inside=(0, -20, None), bevel=0.45)
                if x == 0:
                    s.bar(spot(0, 0.42), spot(0, 0.9), 1.8, 0.8, "accent", up=(0, 1, 0.1), sink=0.3, bevel=0.25)

    parents = {"Chest": "Hips", "Head": "Chest", "Jaw": "Head", "Reactor": "Chest", "RibL": "Chest", "RibR": "Chest",
               "ArmL": "Chest", "ArmR": "Chest", "ForearmL": "ArmL", "ForearmR": "ArmR", "Talon1": "ForearmL", "Talon2": "ForearmL", "Talon3": "ForearmL",
               "ThighL": "Hips", "ThighR": "Hips", "ShinL": "ThighL", "ShinR": "ThighR", "FootL": "ShinL", "FootR": "ShinR",
               "Cape1": "Chest", "Cape2": "Cape1", "Cape3": "Cape2"}
    trim(s)
    skin = skins(s)

    def clips(bones):
        feet = Feet(bones, skin)
        shoulder0, elbow0 = bones.pivot["ArmR"], bones.pivot["ForearmR"]
        upper = elbow0 - shoulder0
        block = skin["ForearmR"] - np.array(fist)
        body = [b for b in skin if not b.startswith("Cape") and b not in ("ArmR", "ForearmR")]

        def wield(p, c):
            """The hammer: on the ground (x, y, lift, pitch, roll, yaw of its head's foot), or swung from the shoulder (angle:
            0 hangs, 90 behind, 180 overhead, 270 in front; bend of the elbow; how far out; twist), or between the two (air)."""
            p.solve()
            chest = p.world("Chest")
            shoulder, spin = chest @ shoulder0, chest.to_quaternion()
            x, y, lift, *way = c["ground"]
            r = turned(*way)
            low = float((block @ np.array(r)[2, :3]).min())
            on = Matrix.Translation((x, y, lift - low)) @ r @ Matrix.Translation(-fist)
            angle, bend, out, twist = c["swing"]
            q = spin @ turned(angle - bend, out, twist).to_quaternion()
            joint = shoulder + (spin @ turned(angle, out, 0).to_quaternion()) @ upper
            k = c["air"]
            q = on.to_quaternion().slerp(q, k)
            joint = (on @ elbow0).lerp(joint, k)
            # The shoulder shrugs to meet it; past that the hammer gives way. It never goes into the ground.
            way = joint - shoulder
            slack = way.length - upper.length
            joint -= way.normalized() * (slack - max(-1.6, min(1.6, slack)))
            m = Matrix.Translation(joint) @ q.to_matrix().to_4x4() @ Matrix.Translation(-elbow0)
            low = float((skin["ForearmR"] @ np.array(m)[2, :3]).min()) + m[2][3]
            if low < 0:
                m = Matrix.Translation((0, 0, -low)) @ m
                joint.z -= low
            turn = (spin @ upper).rotation_difference(joint - shoulder) @ spin
            place(p, "ArmR", Matrix.Translation(joint) @ turn.to_matrix().to_4x4() @ Matrix.Translation(-elbow0))
            place(p, "ForearmR", m)

        def act(p, c):
            p.move("root", *c["root"])
            p.move("Hips", *c["hips"])
            p.turn("Hips", *c["hipsr"])
            p.turn("Chest", *c["chest"])
            p.turn("Head", *c["head"])
            p.turn("Jaw", pitch=c["jaw"])
            p.grow("Reactor", c["core"])
            stand_on(p, feet, c)
            for side, _ in SIDES:
                hinge(p, "Rib" + side, rib_axis[side], c["ribs"])
            for k in (1, 2, 3):
                hinge(p, f"Talon{k}", talon_axis[k], c["talons"][k - 1])
            p.reach("ArmL", "ForearmL", tuple(bore), ("Chest", tuple(bore + Vector(c["claw"]))), bend=c["elbow"])
            wield(p, c)

        # Where it stands: hammer planted, left foot forward, looking down its nose at you.
        stand = dict(root=(0, 0, 0), hips=(0.4, 0, -0.9), hipsr=(0, 0, -4), chest=(-2, 0, -4), head=(5, 0, 7), jaw=0, core=1.0, ribs=0,
                     talons=(6, 6, 6), footL=(0.6, -2.6, 0, 0, 14), footR=(0.6, 1.8, 0, 0, 18), kneeL=(0.25, -1, 0), kneeR=(0.35, -1, 0),
                     claw=(0.5, -1.0, 0.5), elbow=(0.8, 1.0, -0.1), ground=(-20.6, -1.8, 0, 0, 0, 0), swing=(0, 6, 8, 0), air=0)

        def idle(p, t):
            """Hammer planted, talons drumming. It looks over your city, then down at you."""
            breath = 0.5 - 0.5 * math.cos(4 * math.pi * (t + 0.05 * math.sin(4 * math.pi * t)))
            c = play(t, (0, stand),
                     (0.10, {"head": (5, 0, 7), "hipsr": (0, 0, -4), "chest": (-2, 0, -4)}),
                     (0.20, {"head": (-5, -3, 34)}, "back"), (0.22, {"hipsr": (0, 0, -1), "chest": (-3, 1.5, 3)}),
                     (0.46, {"head": (-4, -3, 32), "hipsr": (0, 0, -1), "chest": (-3, 1.5, 3)}),
                     (0.56, {"head": (13, 5, 4)}, "back"), (0.60, {"hipsr": (0, 0, -4), "chest": (1, -1.5, -5)}),
                     (0.90, {"head": (12, 5, 5)}), (1, stand))
            for beat in (0.60, 0.70, 0.80):
                c["talons"] = tuple(v + 26 * hump(t, beat + 0.025 * k - 0.03, beat + 0.025 * k + 0.06) for k, v in enumerate(c["talons"]))
            sway = wave(t, 1, -0.1)
            add(c, hips=(0.45 * sway, 0, 0.35 * breath), chest=(-1.8 * breath, 0.8 * sway, 0), head=(1.2 * breath, 0, 0), core=0.13 * breath,
                ribs=5 * breath, claw=(0.2, 0.3 * sway, 0.7 * breath), talons=(2 * sway, 2 * sway, 2 * sway))
            act(p, c)

        def walk(p, t):
            """Upright and in no hurry: each foot hangs, then drops, and the hammer drags behind."""
            c = dict(stand)
            for side, off in (("L", 0.0), ("R", 0.5)):
                y, z, pitch = stomp(t + off, 9.7, 3.4, 0.63)
                c["foot" + side] = (0.5, y, z, pitch, 8)
            beat = (2 * t) % 1.0
            over, turn = wave(t, 1, -0.06), math.cos(2 * math.pi * t)
            fall = track(beat, (0, -0.55), (0.16, -1.15, "out"), (0.62, 0.35), (1, -0.55, "in"))
            shake = ring(beat * 0.85, 9, 5)
            c.update(hips=(1.5 * over, -0.4, -0.9 + fall), hipsr=(0, 2.4 * over, -6 * turn), chest=(-3 + 4.5 * shake, -3.4 * over, 8 * turn - 5),
                     head=(4 + 3.5 * ring(beat * 0.85 - 0.05, 8, 4), 1.0 * over, 5 - 2.5 * turn), core=1 + 0.10 * shake, ribs=6 * abs(shake),
                     claw=(1.0, 3.2 * turn - 1.2, 1.2 - 0.8 * turn + 0.7 * shake), talons=(10 + 8 * shake,) * 3,
                     ground=(-19.4 + 0.5 * over, 11.2 + 1.1 * wave(t, 2, 0.1), 0, 25 + 2 * wave(t, 2, 0.2), 2.5 * wave(t, 1, 0.1), -6))
            act(p, c)

        def attack(p, t):
            """Round, over and down: it lands at 0.3 s with everything behind it. Then the hammer has to be dragged back."""
            x = t * 1.6
            slam = {"ground": (-9, -29.5, 0, -68, 0, 24), "footL": (1.0, -7.5, 0, 0, 12), "footR": (0.8, 3.6, 0, 16, 20)}
            c = play(x, (0, stand),
                     (0.05, {"air": 0.0, "swing": (14, 10, 10, 0)}),
                     (0.09, {"air": 1.0, "swing": (75, 14, 16, 0)}, "linear"),
                     (0.17, {"hips": (0.4, 1.4, -0.6), "hipsr": (-3, 0, -14), "chest": (-16, -4, -18), "head": (0, 0, 22), "claw": (1, -8, 6),
                             "swing": (178, 26, 14, 0), "footL": (0.6, -4.5, 2.4, -6, 12), "footR": (0.6, 1.8, 0, 0, 18), "ground": (-15, -20, 6, -90, 0, 14),
                             "talons": (24, 24, 24), "jaw": 10, "ribs": 10}, "out"),
                     (0.24, {"swing": (258, 40, 8, 0), "air": 1.0}, "linear"),
                     (0.30, {**slam, "hips": (-0.6, -2.0, -7.2), "hipsr": (10, 0, 8), "chest": (32, 3, 13), "head": (-24, 0, -10), "claw": (4, 4, 7), "air": 0.0,
                             "jaw": 16, "core": 1.3}, "in"),
                     (0.36, {"swing": (0, 6, 8, 0)}, "hold"),
                     (0.64, {**slam, "hips": (-0.6, -1.8, -6.6), "hipsr": (9, 0, 8), "chest": (28, 3, 12), "head": (-21, 0, -10), "claw": (3, 2, 4), "core": 1.0,
                             "jaw": 0, "talons": (0, 0, 0), "ribs": 0}),
                     (0.98, {"ground": (-19.0, -17, 0, -36, 0, 8), "hips": (1.0, 0.4, -3.0), "chest": (4, 8, -10), "footL": (0.8, -7.0, 0, 0, 12), "footR": (0.7, 2.4, 0, 0, 18)}),
                     (1.12, {"footL": (0.7, -4.6, 1.8, 0, 13)}),
                     (1.22, {"ground": (-20.6, -4.0, 0, -13, 0, 0), "hips": (0.8, 0.6, -1.2), "chest": (-9, 5, -10), "head": (0, 0, 12), "claw": (1, -2, 2)}),
                     (1.26, {"footL": stand["footL"]}, "in"),
                     (1.34, {"ground": stand["ground"]}, "in"), (1.6, stand))
            rest = smooth((1.6 - x) / 0.15)
            blow, thud = ring(x - 0.30, 7, 5) * rest, ring(x - 1.34, 10, 6) * rest
            add(c, hips=(0, 0, -1.4 * blow - 0.5 * thud), chest=(7 * blow + 3 * thud, 0, 0), head=((12 * ring(x - 0.33, 7, 5) + 4 * ring(x - 1.37, 9, 5)) * rest, 0, 0),
                claw=(0, 0, 5 * blow), core=0.15 * blow, ribs=16 * abs(blow))
            act(p, c)

        def loose(c, t, reach=1.0):
            """Legs that tread air."""
            for side, off in (("L", 0.0), ("R", 0.5)):
                c["foot" + side] = None
                c["leg" + side] = ((-20 + 26 * wave(t, 1, off)) * reach, 5 + 6 * (reach - 1), (34 + 22 * wave(t, 1, off + 0.25)) * reach, 24 + 12 * wave(t, 1, off + 0.1))
            return c

        def held(p, t):
            """Hung up by the shoulders: the hammer pulls it crooked and its legs tread air."""
            c = dict(stand, root=(0, 0, 7.2), hips=(0, 0, 0), hipsr=(-4 + 4 * wave(t), -7 + 3 * wave(t, 1, 0.25), 5 * wave(t, 1, 0.1)),
                     chest=(-6 + 4 * wave(t, 1, 0.15), 6 - 3 * wave(t, 1, 0.3), 0), head=(16 + 5 * wave(t, 2), 0, 16 * wave(t, 1, 0.1)), jaw=8 + 8 * wave(t, 2, 0.2),
                     claw=(3, -4 + 4 * wave(t, 1, 0.4), 9 + 4 * wave(t, 1, 0.6)), talons=(22 + 14 * wave(t, 2), 22 + 14 * wave(t, 2, 0.33), 22 + 14 * wave(t, 2, 0.66)),
                     swing=(12 * wave(t, 1, 0.55), 5, 16 + 4 * wave(t), 0), air=1)
            act(p, loose(c, t))

        def fly(p, t):
            """Thrown: the hammer goes round and takes the rest of it along."""
            a = 2 * math.pi * t
            c = dict(stand, root=(0, 0, 5.4), hips=(0, 0, 0), hipsr=(-8 + 5 * math.sin(a), 7 * math.cos(a), 0), chest=(-12 + 6 * math.sin(a + 0.6), 10 * math.cos(a + 0.5), 10 * math.sin(a)),
                     head=(-14 + 8 * math.sin(a + 1.4), 0, 14 * math.cos(a)), jaw=20, ribs=14,
                     claw=(5 + 2 * math.sin(a), -5 + 5 * math.cos(a), 16 + 4 * math.sin(2 * a)), talons=(34 + 8 * math.sin(2 * a),) * 3,
                     swing=(360 * t + 40, 8, 34, 0), air=1)
            act(p, loose(c, t, 1.5))

        def hit(p, t):
            """It hardly gives: the head snaps back, the plates ring, the hammer doesn't move."""
            x = t * 0.45
            c = play(x, (0, stand), (0.07, {"hips": (0.8, 1.3, -1.4), "chest": (-15, 3, 8), "claw": (3, 1, 7), "talons": (34, 34, 34), "core": 0.8, "ribs": 18}, "snap"),
                     (0.10, {"head": (-20, 5, -8), "jaw": 14}, "snap"), (0.20, {"chest": (-10, 2, 5), "head": (-6, 3, 0), "claw": (2, 0, 4)}), (0.45, stand))
            act(p, add(c, chest=(3 * ring(x - 0.2, 9, 6) * smooth((0.45 - x) / 0.1), 0, 0)))

        kneel = dict(footR=(0.4, 10.5, 0, 66, 6), kneeR=(0.15, -1, -0.8))

        def die(p, t):
            """The reactor flares, a knee goes, it leans on its hammer. Then it comes down like a tower."""
            x = t * 1.4
            both = dict(kneel, footL=(0.4, 9.6, 0, 66, 6), kneeL=(0.15, -1, -0.8))
            down = {**both, "hips": (0, -7.0, -12.6), "hipsr": (68, 0, 0), "chest": (6, 0, 0), "claw": (4, -1, 13), "ground": (-20, -5, 0, 104, 0, -6), "elbow": (1, 0.6, 0.6)}
            c = play(x, (0, stand),
                     (0.10, {"core": 1.6, "ribs": 62, "chest": (-17, 0, -4), "head": (-26, 0, 6), "jaw": 24, "hips": (0.4, 1.2, -1.2), "claw": (5, 1, 8), "talons": (36, 36, 36)}, "snap"),
                     (0.24, {"core": 1.15, "chest": (-14, -2, -4), "head": (-22, 0, 6), "ribs": 50, "hips": (0.2, 1.2, -2.0), "footR": stand["footR"], "footL": stand["footL"],
                             "kneeR": stand["kneeR"], "ground": stand["ground"], "hipsr": stand["hipsr"]}),
                     (0.46, {**kneel, "hips": (-0.8, 0.6, -9.0), "hipsr": (6, -2, -4), "chest": (14, -5, -2), "head": (14, 0, 4), "jaw": 8, "claw": (3, -2, 4), "core": 1.4,
                             "ground": (-20, -4.0, 0, 3, 0, 0)}, "in"),
                     (0.60, {"core": 0.7, "footL": stand["footL"], "kneeL": stand["kneeL"], "talons": (10, 10, 10)}),
                     (0.72, {"core": 1.15, "head": (26, 4, 2), "chest": (18, -6, 0), "hips": (-0.8, 0.0, -9.2), "hipsr": (9, -2, -2), "ground": (-20, -4.5, 0, 5, 0, 0)}),
                     (0.86, {**both, "core": 0.5, "hips": (-0.4, -1.0, -9.2), "hipsr": (14, -1, 0), "ribs": 40}),
                     (1.10, {**down, "head": (10, 6, 12), "jaw": 16, "core": 0.8}, "in"),
                     (1.4, {**down, "head": (30, 8, 16), "jaw": 12, "core": 0.35, "talons": (4, 4, 4), "ribs": 30}))
            knee, land = ring(x - 0.46, 8, 6), ring(x - 1.10, 9, 5.5) * smooth((1.4 - x) / 0.1)
            add(c, chest=(6 * knee, 0, 0), head=(8 * ring(x - 0.49, 7, 5) * (x < 0.9), 0, 0), claw=(0, 0, 3 * knee + 2 * land), core=0.2 * ring(x - 0.5, 1, 9) * (x < 1.1))
            if x > 0.8:  # from here it lies on whatever is lowest
                rest = settled(bones, act, c, lambda q: lowest(q, skin, *body))
                c["root"] = (0, 0, rest * smooth((x - 0.8) / 0.25) + 1.2 * hump(x, 1.10, 1.24))
            act(p, c)

        def rise(p, t):
            """Lands on a knee and a hammer blow, then stands up to its full height and lets you look."""
            x = t * 0.8
            low = {**kneel, "hips": (-0.8, 0.8, -8.6), "hipsr": (8, 0, -4), "chest": (18, -3, -4), "head": (14, 0, 6), "footL": (1.0, -5.0, 0, 0, 14),
                   "claw": (3, -3, 6.4), "ground": (-20.6, -3.0, 0, 0, 0, 0), "talons": (20, 20, 20), "core": 1.3}
            c = play(x, (0, {**stand, **low}), (0.16, low),
                     (0.36, {"footR": (0.6, 5.0, 2.2, 20, 12), "kneeR": stand["kneeR"], "ground": (-20.6, -2.6, 0, 0, 0, 0)}),
                     (0.46, {"footR": stand["footR"], "ground": stand["ground"]}, "in"),
                     (0.52, {"hips": (0.4, 0.4, 0.0), "hipsr": (-2, 0, -4), "chest": (-14, 0, -4), "head": (-8, 0, 7), "claw": (4, 1, 5), "talons": (30, 30, 30), "core": 1.3,
                             "ribs": 24, "footL": (0.8, -3.0, 0, 0, 14)}, "out"),
                     (0.66, {"hips": (0.4, 0, -1.5), "chest": (2, 0, -4), "head": (9, 0, 7), "ribs": 0}), (0.8, stand))
            slam = ring(x, 9, 6) * smooth((0.8 - x) / 0.2)
            add(c, chest=(6 * slam, 0, 0), hips=(0, 0, -0.5 * abs(slam)), head=(5 * ring(x - 0.03, 8, 5) * smooth((0.8 - x) / 0.2), 0, 0))
            act(p, c)

        def taunt(p, t):
            """The hammer goes up, the ribs open, it roars. Then the hammer comes down where it was."""
            x = t * 1.6
            roar = dict(chest=(-15, 3, -10), head=(-25, 0, 10), jaw=27, ribs=58, core=1.4, claw=(7, -1, 11), talons=(40, 40, 40), hips=(0.8, 0.6, -1.2), swing=(-172, 14, 12, 0))
            c = play(x, (0, stand),
                     (0.10, {"hips": (0.2, 0.2, -2.2), "chest": (7, 0, -6), "head": (12, 0, 7), "air": 0.0, "swing": (0, 6, 8, 0)}),
                     (0.18, {"air": 1.0, "swing": (-40, 10, 16, 0)}),
                     (0.38, roar, "back"), (0.86, roar),
                     (0.98, {"swing": (-50, 20, 14, 0), "air": 1.0, "ground": stand["ground"]}, "in"),
                     (1.06, {"air": 0.0, "swing": (0, 6, 8, 0), "chest": (9, 0, -4), "hips": (0.4, 0, -2.4), "head": (12, 0, 7), "jaw": 0, "ribs": 0, "core": 1.0, "claw": (2, 0, -1),
                              "talons": (0, 0, 0)}, "in"),
                     (1.36, {"chest": (-4, 0, -4), "hips": (0.4, 0, -0.7)}), (1.6, stand))
            shake = hump(x, 0.34, 0.90)
            thud = ring(x - 1.06, 9, 6) * smooth((1.6 - x) / 0.2)
            add(c, head=(3.5 * math.sin(x * 62) * shake, 5 * math.sin(x * 14) * shake, 7 * math.sin(x * 11) * shake), chest=(1.6 * math.sin(x * 62 + 1) * shake + 4 * thud, 0, 0),
                core=0.12 * math.sin(x * 50) * shake, hips=(0, 0, -0.8 * thud), jaw=3 * math.sin(x * 62 + 2) * shake, swing=(3 * math.sin(x * 23) * shake, 0, 0, 0))
            act(p, c)

        def cheer(p, t):
            """Both arms up, slowly, and the claw shuts into a fist."""
            up = track(t, (0, 0), (0.45, 1, "back"), (0.62, 1), (1, 0))
            shut = track(t, (0.2, 0), (0.5, 1, "back"), (0.7, 1), (1, 0))
            c = dict(stand, hips=(0.4 * wave(t), 0, -1.6 + 1.1 * up), hipsr=(0, 0, -2), chest=(-6 - 8 * up, 0, -2), head=(-4 - 12 * up, 3 * wave(t), 4), jaw=6 + 14 * up, ribs=10 + 22 * up,
                     core=1.05 + 0.25 * up, claw=(3.5, -7 + 2 * up, 24 + 7 * up), elbow=(1.0, 0.6, -0.3), talons=(30 - 62 * shut,) * 3,
                     swing=(-138 - 24 * up, 30 - 18 * up, 16, 0), air=1)
            act(p, c)

        cape = Trail(bones, "Chest", ["Cape1", "Cape2", "Cape3"], (0, 15.8, 4.2), fall=1500, spring=14, drag=3.2, floor=1.9,
                     walls={"Hips": (10.3, 11.4, 12.8), "Chest": (10.0, 9.8, 9.6)},
                     rods=[("ShinL", (6.6, 1.0, 8.0), 6.0), ("ShinR", (-6.6, 1.0, 8.0), 6.0), ("FootL", (6.8, 2.0, 2.6), 5.2), ("FootR", (-6.8, 2.0, 2.6), 5.2)])
        made = {"idle": (2.8, idle), "walk": (1.7, walk), "attack": (1.6, attack), "held": (0.8, held), "fly": (0.5, fly), "hit": (0.45, hit),
                "die": (1.4, die), "rise": (0.8, rise), "taunt": (1.6, taunt), "cheer": (1.1, cheer)}
        return {name: (seconds, cape.behind(seconds, fn, name in LOOPS, finish=0 if name == "die" else 0.3)) for name, (seconds, fn) in made.items()}

    return s, parents, clips, dict(texture=1024, ao=9.0, roughness=0.4, metallic=0.3)


# MARK: Crusher

def crusher():
    """The tank that walks straight at your buildings: a gorilla in riveted plate. A wedge of back and shoulders with a
    scowl sunk between them, pile drivers for arms, and two lids on its back that lift when it breathes."""
    s = Shape(41)
    spine = [(-7.4, 43.4), (-3.2, 47.4), (2.8, 49.4), (8.6, 47.2), (12.4, 42.0), (13.6, 35.6)]  # over the back, front to rear (y, z)

    # Short thick hips.
    with s.child("Hips", (0, 4.0, 16.5)):
        loft(s, [slice_of(12.2, 4.4, 3.4, 3.8, 10, 0.3, y=4.0), slice_of(15.0, 6.6, 4.8, 5.2, 10, 0.3, y=4.0), slice_of(19.2, 6.4, 4.6, 5.0, 10, 0.3, y=3.8)],
             "dark", bevel=0.5)
        with s.at(0, 3.9, 17.0, scale=(1, 0.8, 1)):
            s.prism(12, 7.6, 2.4, "steel", bevel=0.55, foot=True)
        horn(s, [(0, -1.4, 19.0, 6.6, 1.9), (0, -2.6, 15.4, 6.2, 2.2), (0, -1.6, 11.0, 3.6, 1.7)], "hull", bevel=0.5, pieces=1)
        horn(s, [(0, 9.4, 19.2, 8.4, 1.9), (0, 10.8, 15.2, 7.8, 2.2), (0, 9.8, 10.8, 4.6, 1.7)], "hull", bevel=0.5, pieces=1)

    with s.child("Chest", (0, 3.0, 20.5)):
        # A ribbed waist, and a barrel of a body that widens to the shoulders.
        with s.at(0, 3.2, 0, scale=(1, 0.82, 1)):
            s.lathe([(5.4, 18.2), (6.6, 19.6), (5.8, 20.9), (7.0, 22.2), (6.2, 23.6)], 12, "rubber", bevel=0)
        loft(s, [slice_of(22.0, 7.0, 5.8, 5.8, 14, 0.25, y=3.0), slice_of(26.0, 10.4, 8.2, 7.8, 14, 0.3, y=2.0), slice_of(31.5, 13.4, 10.0, 9.4, 14, 0.35, y=1.0),
                 slice_of(38.0, 13.4, 10.0, 10.2, 14, 0.35, y=0.8), slice_of(43.4, 10.6, 7.4, 8.8, 14, 0.35, y=1.6), slice_of(47.0, 5.4, 3.4, 5.0, 14, 0.3, y=2.6)],
             "dark", bevel=0.5, sharp=50, curved=True)
        with s.at(0, -2.6, 21.0, pitch=16):
            s.box(9.4, 2.4, 2.5, "grey", bevel=0.55, foot=True)
        with s.at(0, -4.6, 24.0, pitch=22):
            s.box(11.6, 2.6, 2.7, "grey", bevel=0.55, foot=True)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                # Slabs for a chest, trimmed along the bottom.
                shell(s, [[(0.8, -10.0, 34.6), (5.6, -10.6, 36.0), (10.6, -8.6, 36.8), (13.8, -4.0, 36.6)],
                          [(0.8, -12.0, 30.6), (5.8, -12.2, 31.4), (11.0, -9.8, 32.0), (14.6, -4.6, 32.4)],
                          [(0.8, -11.0, 27.4), (5.2, -11.0, 27.6), (9.8, -8.6, 28.4), (13.0, -4.0, 29.4)]], 1.9, "hull",
                      inside=(0, 0, 32), edge="accent", fine=(1, 2), bevel=0.55)
        # The back below the lids, with the exhaust grille in the middle of it.
        shell(s, [[(x, y, z) for x, y in ((-11.6, 6.6), (-7.6, 10.6), (-3.4, 12.4), (3.4, 12.4), (7.6, 10.6), (11.6, 6.6))] for z in (38.0, 32.0)]
              + [[(x * 0.9, y - 0.6, 26.8) for x, y in ((-11.6, 6.6), (-7.6, 10.6), (-3.4, 12.4), (3.4, 12.4), (7.6, 10.6), (11.6, 6.6))],
                 [(x * 0.72, y * 0.78, 22.4) for x, y in ((-11.6, 6.6), (-7.6, 10.6), (-3.4, 12.4), (3.4, 12.4), (7.6, 10.6), (11.6, 6.6))]], 1.6, "grey",
              inside=(0, 0, 30), bevel=0.45)
        with s.at(0, 11.2, 29.6, yaw=180, pitch=4), s.frame(*FRONT):
            s.box(9.4, 9.0, 2.6, "steel", bevel=0.6, inset=[(lambda f: f.normal.z > 0.9, 1.3, -1.1, "light")])
            for i in range(3):
                with s.at(0, -2.3 + 2.3 * i, 1.5, pitch=-28):
                    s.box(7.0, 1.35, 0.7, "dark", bevel=0)
        # What glows between the lids.
        horn(s, [(0, y * 0.86 + 0.3, z - 2.2, 3.4, 1.2) for y, z in spine], "light", bevel=0, pieces=1)
        with s.at(0, -5.4, 36.4, pitch=80):
            s.prism(10, 3.5, 6.0, "rubber", bevel=0)

    def lid(u, v):
        """The left lid of its back: u from its front lip (0) to its hem (5), v from the seam to the shoulder."""
        i = min(int(u), len(spine) - 2)
        (ya, za), (yb, zb) = spine[i], spine[i + 1]
        k = u - i
        a, b = Vector(spine[max(i - 1, 0)]), Vector(spine[min(i + 1, len(spine) - 1)])
        c, d = Vector(spine[i]), Vector(spine[min(i + 2, len(spine) - 1)])
        along = (b - a).normalized().lerp((d - c).normalized(), k)
        out = Vector((-along.y, along.x)).normalized()
        wide = (11.6, 13.4, 14.6, 14.6, 13.4, 12.2)
        x = 0.95 + (wide[i] + (wide[i + 1] - wide[i]) * k - 0.95) * v
        drop = 7.6 * v ** 2.1
        return (x, ya + (yb - ya) * k - out.x * drop, za + (zb - za) * k - out.y * drop)

    for side, m in SIDES:
        with s.child(f"Lid{side}", (13.0 * m, 3.0, 41.0)), s.at(scale=(m, 1, 1)):
            shell(s, [[lid(u, v) for v in (0, 0.22, 0.46, 0.76, 1)] for u in range(6)], 1.7,
                  lambda r, c: "accent" if 0.25 < c < 0.5 else "hull", inside=(0, 2, 36), lining="dark", bevel=0.5)
            for u, v in ((0.35, 0.62), (2.5, 0.66), (4.65, 0.62), (4.65, 0.13), (0.35, 0.13)):
                a, b, c = (Vector(lid(*q)) for q in ((u, v), (u, v + 0.05), (u + 0.05, v)))
                n = (b - a).cross(c - a).normalized()
                with aimed(s, a - n * 0.1 if n.z + n.y > 0 else a + n * 0.1, a + n if n.z + n.y > 0 else a - n):
                    s.bolt(0, 0, 0, r=0.95, h=0.6)
            at = Vector(lid(3.0, 0.72))
            with aimed(s, at - Vector((0.2, 1.1, 1.7)), at + Vector((0.9, 3.4, 5.4))):
                s.lathe([(2.1, 0), (2.1, 4.4), (2.8, 5.0), (2.8, 7.2), (1.9, 7.2), (1.7, 5.4), (0, 5.4)], 10, ["steel", "dark", "dark", "dark", "rubber", "light"], bevel=0)

    # The head: a slit of black glass between an iron brow and an underbite wider than itself.
    head = (0, -13.0, 36.4)
    with s.child("Head", (0, -8.6, 36.0)), s.at(*head):
        s.pod(4.7, 4.9, 4.5, "hull", n=12, rings=5, square=0.28, low=-45)
        s.plate(5.0, 5.6, 4.9, 1.0, "glass", across=(-152, -28), up=(-40, 26), n=6, rings=2, square=0.2, bevel=0)
        horn(s, [(0, -4.6, 3.9, 2.0, 1.3), (0, -0.4, 5.1, 2.2, 1.6), (0, 4.2, 3.0, 1.6, 1.2)], "accent", bevel=0.35)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                with s.at(2.0, -5.35, -0.35, yaw=14), s.frame(*FRONT):
                    s.extrude([(-1.5, -0.75), (1.5, 0.1), (1.8, 1.25), (-1.4, 0.45)], 0.7, "light", bevel=0, foot=True)
                horn(s, [(-0.1, -6.3, 1.5, 2.3, 2.1), (2.8, -5.8, 2.3, 2.4, 2.2), (5.2, -3.0, 3.0, 2.3, 2.0), (5.5, 1.0, 3.0, 1.6, 1.4)], "dark",
                     across=(0, 0, 1), bevel=0.4, pieces=1)
                with s.at(4.2, -0.6, -1.9, roll=90):
                    s.prism(10, 2.3, 1.9, "steel", bevel=0.4, foot=True)

    with s.child("Jaw", (0, -13.6, 34.5)), s.at(*head):
        side = [(5.4, 0.8, -2.6, 2.6, 1.7), (5.7, -3.6, -3.3, 3.6, 2.4), (3.3, -7.5, -3.8, 4.2, 3.0)]
        horn(s, side + [(-x, *rest) for x, *rest in side[::-1]], "steel", across=(0, 0, 1), bevel=0.5, pieces=1)
        with s.at(0, -3.4, -5.6):
            s.box(9.6, 7.6, 1.8, "dark", bevel=0, foot=True)
        for x, r, h in ((-4.0, 1.15, 3.1), (4.0, 1.15, 3.1), (-1.35, 0.9, 1.7), (1.35, 0.9, 1.7)):
            with s.at(x, -7.3 if abs(x) > 2 else -7.9, -2.4):
                s.prism(4, r, h, "hull", top=0.4, turn=45, bevel=0)

    # Arms: a shoulder like a boiler end, then a pile driver.
    shoulder, elbow, wrist = Vector((16.5, -1.0, 37.0)), Vector((20.2, 2.0, 23.5)), Vector((19.2, -4.0, 10.8))
    rod, ram = Vector((19.4, 8.4, 31.6)), Vector((20.0, 7.6, 15.8))  # the piston behind each elbow, from arm to forearm
    for side, m in SIDES:
        def at(v):
            return (v.x * m, v.y, v.z)
        with s.child(f"Arm{side}", at(shoulder)), s.at(scale=(m, 1, 1)):
            with s.at(*shoulder):
                s.pod(4.4, 4.4, 4.4, "dark", n=8, rings=4, bevel=0)
            with aimed(s, (17.1, -0.5, 35.0), elbow):
                s.prism(10, 3.7, 12, "dark", bevel=0)
            with s.at(16.9, -1.0, 37.0, roll=12):
                s.pod(8.2, 9.4, 8.8, ["dark", "accent", "hull", "hull", "hull"], n=14, rings=5, square=0.22, low=-18, high=90, bevel=0.55)
                for a in (-50, 0, 50):
                    x, y, z = egg(8.2, 9.4, 8.8, math.radians(a), math.radians(36), 0.22)
                    with aimed(s, (x, y, z), (x * 1.6, y * 1.6, z * 1.6), front=(0, 0, -1)):
                        s.bolt(0, 0, -0.15, r=1.0, h=0.7)
            s.bar((18.3, 2.4, 31.4), (19.4, 8.8, 31.6), 2.8, 2.8, "dark", up=(0, 0, 1), sink=1.4, bevel=0.4)
        with s.child(f"Forearm{side}", at(elbow)), s.at(scale=(m, 1, 1)):
            with s.at(16.0, elbow.y, elbow.z, roll=90):
                s.prism(12, 4.0, 8.4, "steel", bevel=0.6, foot=True)
            with aimed(s, elbow, wrist):
                loft(s, [[(x * w, y * d, z) for x, y in OCTAGON] for z, w, d in ((-1.6, 3.6, 3.6), (1.8, 5.5, 5.8), (8.4, 6.1, 6.4), (10.8, 5.6, 5.9), (11.6, 4.6, 4.8))],
                     "hull", bevel=0.6)
                with s.at(z=11.0):
                    s.prism(12, 4.7, 2.0, "steel", bevel=0.45, foot=True)
                with s.at(5.6, 0, 5.2, roll=5.2), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                    stripes(s, 7.2, 4.6, 0.6, 6)
                with s.at(0, -5.8, 2.4, pitch=5):
                    s.box(3.4, 1.3, 6.4, "accent", bevel=0.35, foot=True)
            s.bar((20.0, 2.6, 17.2), (20.0, 8.0, 15.7), 3.0, 3.0, "dark", up=(0, 0, 1), sink=1.5, bevel=0.4)
        with s.child(f"Rod{side}", at(rod)), s.at(scale=(m, 1, 1)):
            with aimed(s, rod, ram):
                s.prism(8, 1.1, 12.6, "steel", bevel=0)
            with s.at(rod.x - 2.0, rod.y, rod.z, roll=90):
                s.prism(8, 1.7, 4.0, "steel", bevel=0.3, foot=True)
        with s.child(f"Ram{side}", at(ram)), s.at(scale=(m, 1, 1)):
            with aimed(s, ram, rod):
                s.lathe([(1.5, 0), (1.8, 0.6), (1.8, 8.2), (2.2, 8.2), (2.2, 9.8), (0, 9.8)], 8, ["dark", "copper", "steel", "steel", "steel"], bevel=0)
            with s.at(ram.x - 2.0, ram.y, ram.z, roll=90):
                s.prism(8, 1.7, 4.0, "steel", bevel=0.3, foot=True)
        with s.child(f"Fist{side}", at(wrist)), s.at(scale=(m, 1, 1)):
            with aimed(s, wrist + (wrist - elbow).normalized() * 3, elbow):
                s.prism(10, 3.1, 11, "steel", bevel=0)
            with s.at(19.2, -4.8, 3.2):
                s.box(10.2, 8.2, 7.4, "dark", top=(0.8, 0.8, 0, 0.4), bevel=1.0, foot=True)
            with s.at(19.2, -8.4, 5.2, pitch=9):
                s.box(9.2, 2.0, 4.9, "hull", bevel=0.55, foot=True)
                with s.at(0, -1.0, 2.45), s.frame(*FRONT):
                    stripes(s, 7.4, 3.2, 0.45, 6)
            for x in (-3.9, -1.3, 1.3, 3.9):
                with s.at(19.2 + x, -7.6, 0):
                    s.box(2.5, 4.6, 5.0, "steel", top=(1, 0.9, 0, 0.2), bevel=0.55, foot=True)
                    with s.at(0, -2.2, 0.9), s.frame(*FRONT):
                        s.box(1.7, 2.8, 0.75, "accent", bevel=0, foot=True)
            with s.at(19.2, -2.6, 0.2):
                s.box(9.6, 5.4, 4.4, "grey", bevel=0.7, foot=True)
            horn(s, [(14.9, -2.6, 7.4, 2.8, 2.6), (13.5, -6.0, 5.2, 2.8, 2.6), (14.6, -9.2, 3.2, 1.9, 1.9)], "steel", bevel=0.45, pieces=1)

    # Short thick legs in boots.
    for side, m in SIDES:
        with s.child(f"Thigh{side}", (6.0 * m, 4.0, 16.5)), s.at(scale=(m, 1, 1)):
            with s.at(6.2, 4.0, 16.5):
                s.pod(4.2, 4.2, 4.0, "dark", n=8, rings=4, bevel=0)
            with aimed(s, (6.4, 3.8, 16.2), (7.6, 0.2, 10)):
                s.box(7.4, 7.0, 6.2, "hull", top=0.86, bevel=0.9, foot=True)
        with s.child(f"Shin{side}", (7.6 * m, 0.2, 10.0)), s.at(scale=(m, 1, 1)):
            with s.at(3.8, 0.2, 10.0, roll=90):
                s.prism(12, 3.3, 7.6, "steel", bevel=0.5, foot=True)
            loft(s, [slice_of(2.6, 4.5, 4.6, 4.2, 10, 0.35, 7.5, 2.4), slice_of(5.4, 4.0, 4.0, 3.9, 10, 0.35, 7.5, 2.0), slice_of(9.6, 3.9, 3.6, 3.8, 10, 0.35, 7.6, 1.0)],
                 "hull", bevel=0.55)
            with s.at(7.6, -2.6, 6.4, pitch=6):
                s.box(5.2, 2.4, 5.6, "dark", top=(0.8, 1, 0, 0.2), bevel=0.6, foot=True)
                with s.at(0, -1.0, 1.0):
                    s.box(2.6, 0.9, 3.2, "accent", bevel=0, foot=True)
        with s.child(f"Foot{side}", (7.5 * m, 3.0, 4.2)), s.at(scale=(m, 1, 1)):
            with s.at(4.8, 3.0, 4.0, roll=90):
                s.prism(8, 2.4, 5.4, "dark", bevel=0, foot=True)

            def sole(y, w, h):
                return [(7.5 - w, y, 0), (7.5 + w, y, 0), (7.5 + w, y, h * 0.55), (7.5 + w * 0.62, y, h), (7.5 - w * 0.62, y, h), (7.5 - w, y, h * 0.55)]
            loft(s, [sole(8.4, 3.2, 2.8), sole(5.4, 4.3, 4.4), sole(-1.0, 4.6, 4.2), sole(-5.2, 4.4, 2.8)], "hull", bevel=0.55, foot=False)
            for x in (-3.05, 0, 3.05):
                with s.at(7.5 + x, -5.4, 0):
                    s.box(2.7, 5.0, 2.7, "steel", top=(0.9, 0.7, 0, 0.6), bevel=0.55)

    parents = {"Chest": "Hips", "Head": "Chest", "Jaw": "Head", "LidL": "Chest", "LidR": "Chest", "ArmL": "Chest", "ArmR": "Chest",
               "ForearmL": "ArmL", "ForearmR": "ArmR", "FistL": "ForearmL", "FistR": "ForearmR", "RodL": "ArmL", "RodR": "ArmR", "RamL": "ForearmL", "RamR": "ForearmR",
               "ThighL": "Hips", "ThighR": "Hips", "ShinL": "ThighL", "ShinR": "ThighR", "FootL": "ShinL", "FootR": "ShinR"}
    trim(s)

    def clips(bones):
        return {}

    return s, parents, clips, dict(ao=9.0, roughness=0.42, metallic=0.3)


# MARK: Mech

def mech(glass=False):
    """A walking cannon with a pilot: an egg of a cockpit on bird's legs, a gun on each shoulder, and somebody small and
    very sure of themselves sitting in it."""
    s = Shape(42)

    # The hips: an axle through a block, with the ring the pod turns on.
    with s.child("Hips", (0, 1.0, 30.0)):
        loft(s, [slice_of(24.8, 4.2, 3.2, 3.6, 10, 0.3, y=1.0), slice_of(28.0, 7.2, 5.2, 5.6, 10, 0.3, y=1.0), slice_of(32.0, 6.8, 5.0, 5.4, 10, 0.3, y=1.0)],
             "dark", bevel=0.6)
        with s.at(-10.6, 1.0, 29.5, roll=90):
            s.prism(12, 3.6, 21.2, "steel", bevel=0, foot=True)
        with s.at(0, 1.0, 31.4):
            s.lathe([(6.4, 0), (8.2, 0.7), (8.2, 2.2), (6.8, 2.8)], 14, ["dark", "steel", "dark"], bevel=0)
        with s.at(0, -4.2, 24.6, pitch=-9):
            s.box(8.6, 2.2, 6.6, "hull", top=(1.15, 1, 0, 0), bevel=0.6, foot=True)
            with s.at(0, -1.1, 3.4), s.frame(*FRONT):
                stripes(s, 7.2, 3.6, 0.45, 6)
        with s.at(0, 6.2, 25.2, pitch=9):
            s.box(8.0, 2.0, 5.6, "hull", top=(1.15, 1, 0, 0), bevel=0.6, foot=True)

    with s.child("Pod", (0, 1.0, 33.5)):
        # The tub, open at the top, with somewhere to sit.
        with s.at(0, -1.2, 45.0):
            s.pod(11.6, 14.4, 12.2, ["dark", "hull", "hull", "hull", "hull"], n=16, rings=5, square=0.3, low=-82, high=7, bevel=0.6,
                  inset=[(facing((0, 0, 1)), 1.5, -6.5, "dark")])
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                with s.at(8.8, 2.0, 47.6, roll=90):  # the stub the gun turns on
                    s.prism(10, 3.7, 5.0, "steel", bevel=0.4, foot=True)
        # A lamp for a nose.
        with s.at(0, -13.2, 38.6, pitch=18), s.frame(*FRONT):
            s.lathe([(3.3, -1.0), (3.3, 1.4), (2.7, 2.0), (2.2, 2.0), (2.0, 1.3), (0, 1.9)], 12, ["dark", "steel", "steel", "steel", "light"], bevel=0)
        # The engine behind the seat.
        loft(s, [slice_of(43.6, 10.6, 4.6, 7.0, 12, 0.3, y=6.4), slice_of(50.0, 10.4, 4.4, 6.9, 12, 0.3, y=6.4), slice_of(54.4, 8.8, 3.6, 5.6, 12, 0.3, y=6.2),
                 slice_of(56.6, 6.0, 2.4, 3.6, 12, 0.3, y=5.8)], lambda k, i: "dark" if i >= 6 else "hull", bevel=0.7, sharp=35)
        with s.at(0, 1.0, 43.0):
            s.box(7.0, 2.6, 9.4, "rubber", top=0.85, bevel=0.8, foot=True)
        with s.at(0, 12.9, 46.0, yaw=180, pitch=3), s.frame(*FRONT):
            s.box(8.4, 7.4, 1.6, "steel", bevel=0.5, foot=True, inset=[(facing((0, 0, 1)), 1.2, -0.8, "light")])
            for i in range(3):
                with s.at(0, -1.7 + 1.7 * i, 0.9, pitch=-28):
                    s.box(6.0, 1.0, 0.6, "dark", bevel=0)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)), aimed(s, (7.0, 9.8, 48.6), (8.0, 14.6, 53.4)):
                s.lathe([(2.4, 0), (2.4, 4.6), (3.0, 5.2), (3.0, 7.4), (2.1, 7.4), (1.8, 5.6), (0, 5.6)], 10, ["steel", "dark", "dark", "dark", "rubber", "light"], bevel=0)
        # Four rockets on one shoulder.
        with s.at(4.4, 6.8, 54.6, pitch=-7):
            s.box(9.0, 9.4, 6.2, "hull", bevel=0.8, foot=True)
            with s.at(0, 1.4, -0.1):
                s.box(9.5, 2.0, 6.7, "accent", bevel=0.3, foot=True)
            with s.at(0, -4.5, 3.1), s.frame(*FRONT):
                for x in (-1.85, 1.85):
                    for y in (-1.2, 1.2):
                        with s.at(x, y, -0.6):
                            s.lathe([(1.35, 0), (1.35, 1.6), (0.95, 1.6), (0, 2.5)], 8, ["dark", "dark", "accent"], bevel=0)
        with s.at(-6.0, 8.6, 54.4):
            s.prism(8, 1.7, 2.0, "steel", bevel=0.3, foot=True)

    with s.child("Whip", (-6.0, 8.6, 56.0)):
        horn(s, [(-6.0, 8.6, 55.6, 0.95, 0.95), (-6.2, 9.4, 61.0, 0.75, 0.75), (-6.4, 11.0, 66.0, 0.6, 0.6)], "dark", bevel=0, pieces=1)
        with s.at(-6.4, 11.0, 66.0):
            s.pod(0.95, 0.95, 0.95, "accent", n=6, rings=3, bevel=0)

    # The pilot.
    with s.child("Pilot", (0, -3.0, 43.5)):
        with s.at(0, -2.6, 41.6):
            s.box(8.6, 5.2, 5.8, "grey", top=(0.95, 0.9, 0, 0), bevel=1.0, foot=True)
        with s.at(0, -2.8, 47.0):
            s.prism(10, 3.3, 1.9, "accent", bevel=0.5, foot=True)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):
                s.tube([(4.0, -2.8, 46.2), (5.6, -5.4, 44.2), (3.6, -9.4, 45.2)], 1.45, "grey", sides=6, smooth=2)
        with s.at(0, -3.2, 52.0):
            s.pod(4.7, 5.0, 4.5, "hull", n=12, rings=6, square=0.12, low=-70, bevel=0)
            s.plate(5.0, 5.5, 4.7, 0.9, "glass", across=(-158, -22), up=(-34, 28), n=6, rings=2, square=0.12, bevel=0)
            horn(s, [(0, -3.6, 4.0, 1.9, 1.0), (0, 0.4, 5.0, 2.0, 1.1), (0, 4.6, 2.2, 1.7, 1.0)], "accent", bevel=0.25)
            for _, m in SIDES:
                with s.at(scale=(m, 1, 1)):
                    with s.at(1.95, -5.15, -0.3, yaw=17), s.frame(*FRONT):
                        s.extrude([(-1.15, -1.0), (1.15, -1.0), (1.15, 1.05), (-1.15, 0.45)], 0.6, "light", bevel=0, foot=True)
                    with s.at(4.3, 0.2, -0.4, roll=90):
                        s.prism(8, 1.9, 1.3, "steel", bevel=0.3, foot=True)

    # The canopy: the bones of a bubble (or all of it, in black glass).
    bubble, middle = (10.6, 12.2, 12.4), Vector((0, -2.4, 46.4))

    def over(lon, lat):
        return tuple(middle + Vector(egg(*bubble, math.radians(lon), math.radians(lat), 0.12)))
    with s.child("Canopy", (0, 3.4, 57.0)):
        def rib(points, width, depth, across, paint="steel"):
            horn(s, [(*q, width, depth) for q in points], paint, across=across, bevel=0.3, pieces=1)
        rib([over(a, 1) for a in range(-196, 17, 26)][:9], 1.9, 1.5, (0, 0, 1))
        rib([over(-90, u) for u in (2, 24, 46, 68, 90, 112)], 1.8, 1.4, (1, 0, 0), "hull")
        hoop = [(-math.cos(math.radians(k)) * 9.0, -9.0 + 1.2 * math.sin(math.radians(k)), 46.6 + 10.4 * math.sin(math.radians(k))) for k in range(0, 181, 30)]
        rib(hoop, 1.5, 1.4, (0, 1, 0))
        if glass:
            with s.at(*middle):
                s.pod(bubble[0] - 0.5, bubble[1] - 0.5, bubble[2] - 0.5, "glass", n=14, rings=4, square=0.12, low=0, high=90, bevel=0)
            for _, m in SIDES:
                with s.at(scale=(m, 1, 1)), s.at(3.3, -12.6, 51.0, yaw=16, pitch=-22), s.frame(*FRONT):
                    s.extrude([(-1.7, -1.5), (1.7, -1.5), (1.7, 1.6), (-1.7, 0.6)], 1.2, "light", bevel=0, foot=True)

    # A gun on each shoulder, its barrel free to kick back.
    for side, m in SIDES:
        with s.child(f"Gun{side}", (16.6 * m, 2.0, 48.0)), s.at(scale=(m, 1, 1)), s.at(16.6, 0, 48.0), s.frame(*FRONT):
            loft(s, [[(x * w, y * h, z) for x, y in OCTAGON] for z, w, h in ((-11.4, 3.2, 3.4), (-9.8, 4.4, 4.7), (-1.0, 4.9, 5.3), (4.6, 4.6, 5.0), (6.4, 3.7, 4.0))], "hull", bevel=0.6)
            loft(s, [[(x * w, y * h, z) for x, y in OCTAGON] for z, w, h in ((-7.6, 4.85, 5.2), (-4.4, 5.05, 5.45))], "accent", bevel=0.3)
            with s.at(z=-13.0):
                s.prism(10, 2.8, 2.4, "dark", bevel=0.4, foot=True)
            with s.at(4.72, 0, 1.4), s.frame((0, 0, -1), (0, 1, 0), (1, 0, 0)):
                stripes(s, 6.4, 3.6, 0.45, 5)
            with s.at(0, 4.9, 0.6), s.frame((1, 0, 0), (0, 0, -1), (0, 1, 0)):
                s.box(3.0, 6.4, 1.7, "dark", top=(0.8, 0.85, 0, 0), bevel=0.4, foot=True)
        with s.child(f"Barrel{side}", (16.6 * m, -5.0, 48.0)), s.at(scale=(m, 1, 1)), s.at(16.6, 0, 48.0), s.frame(*FRONT):
            s.lathe([(2.8, 2.6), (2.8, 12.6), (4.1, 13.6), (4.1, 15.4), (4.1, 19.2), (3.6, 20.0), (2.6, 20.0), (2.3, 15.6), (0, 15.6)], 12,
                    ["dark", "steel", "accent", "steel", "steel", "steel", "rubber", "light"], bevel=0)

    # Bird's legs.
    hip, knee, ankle = Vector((12.4, 1.0, 29.5)), Vector((12.6, 9.6, 17.4)), Vector((12.8, 0.0, 5.2))
    for side, m in SIDES:
        with s.child(f"Thigh{side}", (hip.x * m, hip.y, hip.z)), s.at(scale=(m, 1, 1)):
            with s.at(9.4, hip.y, hip.z, roll=90):
                s.prism(12, 5.2, 6.6, "hull", bevel=0.8, foot=True)
                with s.at(z=6.2):
                    s.prism(10, 3.0, 1.1, "accent", bevel=0, foot=True)
            with aimed(s, hip, knee):
                loft(s, [[(x * w, y * d, z) for x, y in OCTAGON] for z, w, d in ((0.0, 3.1, 3.6), (4.2, 3.6, 4.9), (10.4, 3.3, 4.2), (13.6, 2.6, 3.0))], "hull", bevel=0.55)
        with s.child(f"Shin{side}", (knee.x * m, knee.y, knee.z)), s.at(scale=(m, 1, 1)):
            with s.at(knee.x - 4.3, knee.y, knee.z, roll=90):
                s.prism(12, 3.7, 8.6, "steel", bevel=0.55, foot=True)
            with aimed(s, knee, ankle):
                loft(s, [[(x * w, y * d, z) for x, y in OCTAGON] for z, w, d in ((1.4, 2.8, 3.0), (4.4, 3.4, 4.2), (10.6, 2.9, 3.3), (13.8, 2.3, 2.5))], "hull", bevel=0.5)
                with s.at(0, -3.9, 4.6, pitch=-7):
                    s.box(2.8, 1.0, 5.6, "accent", bevel=0.25, foot=True)
            horn(s, [(knee.x, 12.2, 17.6, 3.6, 3.0), (knee.x, 15.2, 18.8, 2.6, 2.2), (knee.x, 17.4, 21.4, 0.5, 0.5)], "dark", bevel=0.35, pieces=1)
        with s.child(f"Foot{side}", (ankle.x * m, ankle.y, ankle.z)), s.at(scale=(m, 1, 1)):
            with s.at(ankle.x - 3.4, ankle.y, ankle.z, roll=90):
                s.prism(10, 2.7, 6.8, "steel", bevel=0.4, foot=True)
            with s.at(ankle.x, ankle.y, 0.6):
                s.lathe([(4.4, 0), (4.8, 1.4), (3.6, 3.6), (2.4, 4.6)], 10, "dark", bevel=0)

            def sole(y, w, h):
                return [(-w, y, 0), (w, y, 0), (w, y, h * 0.5), (w * 0.6, y, h), (-w * 0.6, y, h), (-w, y, h * 0.5)]
            for turn, k in ((-25, 1.0), (25, 1.0), (180, 0.78)):
                with s.at(ankle.x, ankle.y, 0, yaw=turn):
                    loft(s, [sole(-1.6 * k, 2.1, 3.9), sole(-6.4 * k, 2.6, 3.5), sole(-10.4 * k, 2.3, 2.2)], "hull", bevel=0.5, foot=False)
                    horn(s, [(0, -9.6 * k, 1.35, 3.0, 2.4), (0, -12.0 * k, 1.1, 2.2, 1.9), (0, -14.2 * k, 0.45, 0.5, 0.6)], "dark", bevel=0.3, pieces=1)

    parents = {"Pod": "Hips", "Pilot": "Pod", "Canopy": "Pod", "Whip": "Pod", "GunL": "Pod", "GunR": "Pod", "BarrelL": "GunL", "BarrelR": "GunR",
               "ThighL": "Hips", "ThighR": "Hips", "ShinL": "ThighL", "ShinR": "ThighR", "FootL": "ShinL", "FootR": "ShinR"}
    trim(s)

    def clips(bones):
        return {}

    return s, parents, clips, dict(texture=1024, ao=9.0, roughness=0.42, metallic=0.3)


ROBOTS = {"Overlord": overlord, "Crusher": crusher, "Mech": mech, "MechGlass": lambda: mech(True)}
