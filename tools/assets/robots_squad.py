"""The people of the war, in powered suits: Trooper, Hazmat and Gunner. (Each function returns shape, parents, clips and look:
see rig_kit.py.)

What they fire is a bone hanging from the chest, and each hand is modelled closed round its grip. A clip says where the gun
is and the arms follow (Squaddie), so the weapon always sits in the hands.
"""
import math
from contextlib import contextmanager

import bmesh
from mathutils import Matrix, Quaternion, Vector
from mathutils.bvhtree import BVHTree

from model_kit import FRONT, SIDE, Shape, drop_buried, egg
from rig_kit import Biped, hump, sprint, step, track, turned, wave

SIDES = (("L", 1), ("R", -1))


# MARK: Shapes the kit has no word for

def rounded(points, r, steps=2):
    """An outline with its corners turned to curves of about r."""
    out = []
    for i, p in enumerate(points):
        p, a, b = Vector(p), Vector(points[i - 1]), Vector(points[(i + 1) % len(points)])
        start, end = p + (a - p).normalized() * min(r, (a - p).length * 0.49), p + (b - p).normalized() * min(r, (b - p).length * 0.49)
        out += [tuple(start.lerp(p, k / steps).lerp(p.lerp(end, k / steps), k / steps)) for k in range(steps + 1)]
    return out


def skin(rows, n):
    """The faces over rows of n points each, closed at both ends."""
    return [tuple(range(n))[::-1], tuple(range((rows - 1) * n, rows * n))] \
        + [(k * n + i, k * n + (i + 1) % n, k * n + n + (i + 1) % n, k * n + n + i) for k in range(rows - 1) for i in range(n)]


def loft(s, rings, paint, n=12, quilt=0.0, **kw):
    """A skin over soft-cornered ovals stacked along +Z: (x, y, z, rx, ry, square) each, closed at both ends. quilt: how
    far (a share of the radius) every other point sinks in, for padding."""
    verts = []
    for x, y, z, rx, ry, square in rings:
        for i in range(n):
            k = 1 - quilt * (i % 2)
            px, py, _ = egg(rx * k, ry * k, 0, 2 * math.pi * (i + 0.5) / n, 0, square)
            verts.append((x + px, y + py, z))
    s.solid(verts, skin(len(rings), n), paint, **({"sharp": 50, "curved": True, "foot": True, "bevel": 0.4} | kw))


def pillows(count, a, b, thin, fat, x=0.0, y=0.0, square=0.2):
    """Rings for a loft of quilted padding from z = a to z = b."""
    step = (b - a) / (2 * count)
    return [(x, y, a + step * i, fat if i % 2 else thin, fat if i % 2 else thin, square) for i in range(2 * count + 1)]


def bezier(points, t):
    row = [Vector(q) for q in points]
    while len(row) > 1:
        row = [a.lerp(b, t) for a, b in zip(row, row[1:])]
    return row[0]


def hose(s, points, r, folds, paint="rubber", sides=7):
    """A corrugated pipe along the Bezier curve through these control points."""
    verts, side, n = [], Vector((0.3, 0.2, 1)), 2 * folds
    for i in range(n + 1):
        along = (bezier(points, min(1.0, (i + 1) / n)) - bezier(points, max(0.0, (i - 1) / n))).normalized()
        side = (side - along * side.dot(along)).normalized()
        for k in range(sides):
            a = 2 * math.pi * k / sides
            verts.append(bezier(points, i / n) + (side * math.cos(a) + along.cross(side) * math.sin(a)) * (r if i % 2 else r * 0.76))
    s.solid(verts, skin(n + 1, sides), paint, bevel=0, curved=True)


def rounds(s, points, across, count, long=4.6):
    """Cartridges side by side along a Bezier curve, lying along `across`."""
    across = Vector(across).normalized()
    for i in range(count):
        t = (i + 0.5) / count
        at, along = bezier(points, t), (bezier(points, min(1.0, t + 0.05)) - bezier(points, max(0.0, t - 0.05))).normalized()
        out = along.cross(across).normalized()
        case, tip = at - across * long * 0.5, at + across * long * 0.22
        s.bar(case, tip, 1.45, 1.4, "copper", up=out, sink=0.7, bevel=0)
        s.bar(tip, at + across * long * 0.5, 0.85, 0.85, "steel", up=out, sink=0.42, bevel=0)


def wrap(s, rings, cuts, thick, paint, lift=0.0, n=6, lining=None, **kw):
    """A plate over a loft's rings (given from the bottom up). cuts: rows of (z, from, to), degrees round it with -90 in
    front, from the bottom up. It stands `lift` proud of them and is `thick`. lining: the paint of its inner side."""
    verts = []
    for up in (lift, lift - thick):
        for z, a, b in cuts:
            low, high = next((p, q) for p, q in zip(rings, rings[1:]) if z <= q[2] or q is rings[-1])
            k = (z - low[2]) / (high[2] - low[2])
            x, y, _, rx, ry, square = (p + (q - p) * k for p, q in zip(low, high))
            for i in range(n + 1):
                px, py, _ = egg(rx + up, ry + up, 0, math.radians(a + (b - a) * i / n), 0, square)
                verts.append((x + px, y + py, z))
    w, inner = n + 1, (n + 1) * len(cuts)
    faces, paints = [], []
    for k in range(len(cuts) - 1):
        for a in range(k * w, k * w + n):
            faces += [(a, a + 1, a + w + 1, a + w), (inner + a, inner + a + w, inner + a + w + 1, inner + a + 1)]
            paints += [paint, lining or paint]
    top = (len(cuts) - 1) * w
    rim = [(i, i + 1) for i in range(n)] + [(top + i + 1, top + i) for i in range(n)] \
        + [(k * w + n, k * w + w + n) for k in range(len(cuts) - 1)] + [(k * w + w, k * w) for k in range(len(cuts) - 1)]
    faces += [(b, a, inner + a, inner + b) for a, b in rim]
    paints += [paint] * len(rim)
    s.solid(verts, faces, paints, **({"sharp": 50, "curved": True, "foot": True, "bevel": 0} | kw))


def shell(s, radii, thick, paint, across, low, high, n=10, rings=4, square=0.2, pull=None, **kw):
    """Shape.plate with edges that may bend: low and high are latitudes, or functions of -1 to 1 across it. pull: moves
    each point, for a form that isn't quite round."""
    def edge(e, i):
        return e(2 * i / n - 1) if callable(e) else e
    verts = []
    for t in (0.0, thick):
        for k in range(rings + 1):
            for i in range(n + 1):
                tilt = edge(low, i) + (edge(high, i) - edge(low, i)) * k / rings
                at = egg(*(r - t for r in radii), math.radians(across[0] + (across[1] - across[0]) * i / n), math.radians(tilt), square)
                verts.append(pull(at) if pull else at)
    w, inner = n + 1, (n + 1) * (rings + 1)
    faces = []
    for k in range(rings):
        for a in range(k * w, k * w + n):
            faces += [(a, a + 1, a + w + 1, a + w), (inner + a, inner + a + w, inner + a + w + 1, inner + a + 1)]
    rim = [(i, i + 1) for i in range(n)] + [(k * w + n, k * w + w + n) for k in range(rings)] \
        + [(rings * w + i + 1, rings * w + i) for i in range(n)] + [(k * w + w, k * w) for k in range(rings)]
    faces += [(b, a, inner + a, inner + b) for a, b in rim]
    s.solid(verts, faces, paint, **({"sharp": 50, "curved": True, "foot": True, "bevel": min(0.4, thick * 0.35)} | kw))


def decal(s, radii, outline, paint, lift=0.35, square=0.2):
    """A patch that hugs the front of a pod of these radii (open at the back). outline: (x, z) as seen from the front."""
    k = 2 / (1 - square)

    def on(p, up):
        rx, ry, rz = (r + up for r in radii)
        return (p[0], -ry * max(0.0, 1 - abs(p[0] / rx) ** k - abs(p[1] / rz) ** k) ** (1 / k), p[1])
    outline = [Vector(p) for p in outline]
    middle, n = sum(outline, Vector((0, 0))) / len(outline), len(outline)
    verts = [on(p, up) for up in (-0.2, lift) for p in outline] + [on(middle, lift)]
    faces = []
    for i in range(n):
        j = (i + 1) % n
        faces += [(i, j, n + j, n + i), (n + i, n + j, 2 * n)]
    s.solid(verts, faces, paint, bevel=0, curved=True)


def thin_out(s, deep=1.8):
    """Drops faces that sit this far (mm) inside a part of another bone: ends of limbs that no bend brings to light."""
    drop_buried(s, floor=False, jointed=True)
    s.bm.normal_update()
    faces = {}
    for f in s.bm.faces:
        faces.setdefault(f[s.node], []).append(f)
    trees = {}
    for bone, own in faces.items():
        at = {}
        polys = [tuple(at.setdefault(v, len(at)) for v in f.verts) for f in own]
        trees[bone] = BVHTree.FromPolygons([v.co for v in at], polys)
    rays = [Vector(r).normalized() for r in ((0.31, 0.22, 0.92), (-0.73, 0.41, 0.55), (0.52, -0.80, -0.30))]

    def within(tree, p):
        if tree.find_nearest(p)[3] < deep:
            return False
        hits = [(tree.ray_cast(p, r), r) for r in rays]
        return all(hit[0] is not None and hit[1].dot(r) > 0 for hit, r in hits)
    gone = [f for bone, own in faces.items() for f in own
            if any(all(within(tree, v.co) for v in f.verts) for other, tree in trees.items() if other != bone)]
    bmesh.ops.delete(s.bm, geom=gone, context="FACES")


@contextmanager
def placed(s, matrix):
    """Parts made inside are moved by a matrix."""
    before, s.matrix = s.matrix, s.matrix @ matrix
    yield
    s.matrix = before


@contextmanager
def limb(s, a, b, out):
    """Parts made inside run along +Z from a to b, +X on the limb's outer side (out) and -Y to its front (its top when it
    reaches forward). Gives the length."""
    a, z = Vector(a), (Vector(b) - Vector(a)).normalized()
    x = (Vector(out) - z * z.dot(Vector(out))).normalized()
    y = z.cross(x)
    with s.at(*a), s.frame(x, y if y.dot(Vector((0, 1, -0.6))) > 0 else -y, z):
        yield (Vector(b) - a).length


def joined(**own):
    """Who hangs from whom, in everyone here."""
    up = {"Chest": "Hips", "Head": "Chest", "Eyes": "Head", "Gun": "Chest"}
    for side in "LR":
        up |= {f"Thigh{side}": "Hips", f"Shin{side}": f"Thigh{side}", f"Foot{side}": f"Shin{side}",
               f"Arm{side}": "Chest", f"Forearm{side}": f"Arm{side}", f"Hand{side}": f"Forearm{side}"}
    return up | own


def elbow_at(shoulder, wrist, upper, lower, bend):
    """Where the elbow between two points sits, pointing along bend."""
    way = Vector(wrist) - Vector(shoulder)
    u, d = way.normalized(), way.length
    side = (Vector(bend) - u * u.dot(Vector(bend))).normalized()
    along = (upper ** 2 + d ** 2 - lower ** 2) / (2 * d)
    return Vector(shoulder) + u * along + side * math.sqrt(upper ** 2 - along ** 2)


# MARK: Hands on a gun

WRIST = Vector((-1.1, 4.2, -0.6))  # where a fist's wrist is, seen from the grip it holds


def two_fists(hold, right, left, turn=0.0):
    """Both hands closed round a gun's upright grips (points in the gun's own space), the left one from its left side and
    the right one from behind it, or turned outward."""
    return {"R": hold @ Matrix.Translation(right) @ turned(0, 0, turn),
            "L": hold @ Matrix.Translation(left) @ turned(0, 0, -62) @ Matrix.Diagonal((-1, 1, 1, 1))}


def fist(s, plate="hull", palm="grey", fingers=(2.05, 0.0, -2.05), r=1.05):
    """A right hand closed round an upright grip at the origin."""
    with s.at(*WRIST):
        s.pod(2.2, 2.1, 2.2, "dark", n=8, rings=3, bevel=0)
    with s.at(-1.5, 1.8, 0, yaw=10), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):  # the palm, widening to the knuckles
        loft(s, [(0, 0, -1.7, 1.6, 2.2, 0.45), (0, 0, 0.7, 1.9, 3.0, 0.5), (-0.1, 0, 2.7, 1.5, 2.9, 0.5)], palm, n=8, bevel=0)
    for z in fingers:
        s.tube([(-2.2, 0.6, z), (-1.9, -1.95, z), (0.7, -2.45, z), (2.1, -0.7, z * 0.95)], r, "dark", sides=7, smooth=1)
    s.tube([(-0.4, 3.1, 1.6), (1.7, 1.9, 2.2), (2.2, 0.2, 2.2)], r, "dark", sides=7, smooth=1)
    with s.at(-3.0, 1.5, 0.1, yaw=10), s.frame((0, 1, 0), (0, 0, 1), (-1, 0, 0)):
        s.extrude([(-2.3, -2.3), (1.9, -1.7), (1.9, 1.7), (-2.3, 2.3)], 0.95, plate, top=0.8, bevel=0.5, foot=True)


def arm(s, side, m, shoulder, wrist, upper, lower, bend, sleeve="dark", guard="hull", cuff="grey"):
    """A sleeve to the elbow, and a guard from there to the wrist."""
    elbow = elbow_at(shoulder, wrist, upper, lower, (bend[0] * m, bend[1], bend[2]))
    with s.child(f"Arm{side}", shoulder), limb(s, shoulder, elbow, (m, 0, 0)) as l:
        loft(s, [(0, 0, -0.5, 2.4, 2.5, 0.2), (0, 0, 3.0, 2.8, 2.9, 0.25), (0, 0, l, 2.3, 2.4, 0.2)], sleeve, n=10, bevel=0)
    with s.child(f"Forearm{side}", elbow):
        with s.at(*elbow):
            s.pod(2.6, 2.6, 2.6, "rubber", n=8, rings=4, bevel=0)
        with limb(s, elbow, wrist, (m, 0, 0)) as l:
            loft(s, [(0, 0, 0.6, 2.6, 2.6, 0.3), (0.1, 0, 1.2, 3.2, 3.1, 0.35), (0.2, 0, 2.8, 3.6, 3.5, 0.35), (0.1, 0, l - 2.2, 3.2, 3.1, 0.3)],
                 guard, n=10, bevel=0)
            loft(s, [(0, 0, l - 2.6, 3.4, 3.3, 0.3), (0, 0, l - 0.7, 2.9, 2.8, 0.3)], cuff, n=10, bevel=0)
            with s.at(3.35, 0, 1.7), s.frame((0, -1, 0), (0, 0, 1), (1, 0, 0)):
                s.extrude([(-1.2, 0), (1.2, 0), (0.85, 4.2), (-0.85, 4.2)], 0.9, "accent", top=0.85, bevel=0.35, foot=True)


def boot(s, x, y, shoe="hull", cuff="grey"):
    """A heavy left boot: ankle over (x, y), 12.6 mm long."""
    with s.at(x, y, 0):
        s.extrude(rounded([(-3.3, 4.0), (-3.6, -5.0), (-2.6, -8.5), (2.6, -8.5), (4.0, -5.0), (3.5, 4.0)], 1.7, 1), 1.6, "dark", bevel=0.4)
        loft(s, [(0.1, -2.2, 1.5, 3.6, 5.9, 0.35), (0.1, -2.0, 3.0, 3.5, 5.4, 0.35), (0.05, -1.3, 4.3, 3.2, 4.3, 0.3), (0.05, -0.9, 4.9, 2.6, 3.2, 0.3)],
             shoe, n=12, bevel=0)
        loft(s, [(0, 0.3, 1.5, 3.7, 3.7, 0.3), (0, 0.2, 5.6, 3.6, 3.6, 0.3), (0, 0.1, 6.3, 3.1, 3.1, 0.3)], cuff, n=12, bevel=0)


def legs(s, guard="hull", pad="accent", shoe="hull", cuff="grey"):
    """Two armoured legs in heavy boots: hips at z = 18, knees at 11.2, ankles at 4.2."""
    for side, m in SIDES:
        with s.child(f"Thigh{side}", (4.1 * m, 0.2, 18.0)), s.at(scale=(m, 1, 1)):
            with limb(s, (4.1, 0.2, 18.0), (5.5, -0.8, 11.2), (1, 0, 0)) as l:
                loft(s, [(0, 0, -1.4, 3.2, 3.4, 0.2), (0, 0, 1.6, 3.6, 3.8, 0.25), (0, 0, l, 2.9, 3.1, 0.2)], "dark", n=10, bevel=0)
                # The plate is sunk into the leg: only its outer front stands out.
                loft(s, [(1.0, -1.1, -0.6, 3.0, 3.3, 0.35), (1.1, -1.2, 0.4, 3.5, 3.8, 0.35), (1.0, -1.2, 4.2, 3.1, 3.4, 0.35), (0.9, -1.1, 5.2, 2.6, 2.8, 0.35)],
                     guard, n=12, bevel=0)
        with s.child(f"Shin{side}", (5.5 * m, -0.8, 11.2)), s.at(scale=(m, 1, 1)):
            with s.at(5.5, -0.8, 11.2):
                s.pod(2.8, 2.9, 2.8, "rubber", n=8, rings=4, bevel=0)
            loft(s, [(6.1, 0.8, 5.4, 3.0, 3.2, 0.3), (6.0, 0.6, 6.0, 3.6, 3.8, 0.35), (5.9, 0.4, 8.4, 3.9, 4.1, 0.35), (5.6, -0.1, 10.0, 3.6, 3.8, 0.35),
                     (5.6, -0.2, 10.6, 2.9, 3.1, 0.3)], guard, n=12, bevel=0)
            with s.at(5.55, -3.4, 11.2, pitch=8):
                s.pod(2.9, 2.2, 3.0, pad, n=10, rings=4, square=0.15, bevel=0)
        with s.child(f"Foot{side}", (6.1 * m, 0.8, 4.2)), s.at(scale=(m, 1, 1)):
            boot(s, 6.1, 0.8, shoe, cuff)


class Squaddie(Biped):
    """A Biped with a gun in its fists. A clip says where the gun is (carry) and when a hand leaves it (free); once the body
    is posed the arms follow. It has Eyes (they blink) and may have Pad{L,R}, shoulder shells that go halfway with the arms."""

    def __init__(self, bones, ready, fists, ankle=4.2, toes=8.0, **kw):
        """ready: the gun as modelled: its grip (x, y, z), and (pitch, roll, yaw) from level and forward. fists: how
        the hands were placed. ankle: its height. toes: how far they turn out."""
        super().__init__(bones, hands={k: bones.pivot[f"Hand{k}"] for k in "LR"}, gun="Gun",
                         grips={k: tuple(bones.pivot[f"Hand{k}"]) for k in "LR"}, **kw)
        self.ready, self.ankle, self.toes, self.feed = ready, ankle, toes, None
        self.fists = {k: m.to_quaternion() if m.determinant() > 0 else (m @ Matrix.Diagonal((-1, 1, 1, 1))).to_quaternion()
                      for k, m in fists.items()}
        self.modelled = self.placing(ready).inverted()

    @staticmethod
    def placing(at):
        return Matrix.Translation(at[:3]) @ turned(*at[3:])

    # What a clip can say

    def carry(self, p, at, k=1.0, on="Chest"):
        """The gun goes to (x, y, z, pitch, roll, yaw), k of the way from where it was going. Carried by a bone, or
        standing in the world (on=None)."""
        p.carried.append((at, k, on))

    def free(self, p, side, at, k=1.0, on="Chest", thumb=(0, 0, 1), bend=None):
        """A hand leaves the gun for a point, k of the way: knuckles in line with the forearm, thumb toward `thumb`."""
        p.let_go[side] = (Vector(at), k, on, Vector(thumb), bend)

    def crook(self, p, side, *bend):
        """Which way an elbow points while its hand stays on the gun."""
        p.let_go[side] = (Vector(), 0.0, None, Vector((0, 0, 1)), bend)

    def eyes(self, p, tall, wide=1.0):
        p.grow("Eyes", wide, 1.0, max(0.06, tall))

    def foot(self, p, side, x=0.0, y=0.0, z=0.0, pitch=0.0, yaw=0.0):
        super().foot(p, side, x, y, z, pitch, yaw + (self.toes if side == "L" else -self.toes))

    def roll(self, pitch):
        """How far the ankle rises when the foot rolls onto its toe or heel."""
        a = math.radians(pitch)
        return max(self.toe * math.sin(a), -self.heel * math.sin(a)) - self.ankle * (1 - math.cos(a))

    # Putting it together

    def based(self, fn):
        def posed(p, t):
            p.carried, p.let_go = [(self.ready, 1.0, "Chest")], {}
            self.base(p, t)
            fn(p, t)
            self.settle(p)
        return posed

    def settle(self, p):
        """The gun where the clip wants it, the arms after it, then the hands and the shoulder shells."""
        gun = None
        for at, k, on in p.carried:
            goal = (p.world(on) if on else Matrix.Identity(4)) @ self.placing(at)
            gun = goal if gun is None or k >= 1 else blend(gun, goal, k)
        gun = gun @ self.modelled
        p.fixed["Gun"] = p.world("Chest").inverted() @ gun
        ride = p.world("Chest").to_quaternion()
        for side, m in SIDES:
            at, k, on, thumb, bend = p.let_go.get(side, (None, 0.0, None, None, None))
            wrist, bend = gun @ self.hands[side], bend or self.elbows
            if k > 0:
                wrist = wrist.lerp((p.world(on) if on else Matrix.Identity(4)) @ at, k)
            p.reach(f"Arm{side}", f"Forearm{side}", f"Hand{side}", tuple(wrist), bend=ride @ Vector((bend[0] * m, bend[1], bend[2])))
        p.solve()
        for side, m in SIDES:
            at, k, on, thumb, bend = p.let_go.get(side, (None, 0.0, None, None, None))
            fore, hand = p.world(f"Forearm{side}"), self.bones.pivot[f"Hand{side}"]
            now, q = fore @ hand, gun.to_quaternion()
            if k > 0:
                back = (fore @ self.bones.pivot[f"Forearm{side}"] - now).normalized()
                up = (thumb - back * back.dot(thumb)).normalized()
                q = q.slerp(Matrix((back.cross(up), back, up)).transposed().to_quaternion() @ self.fists[side].inverted(), min(1.0, k))
            p.fixed[f"Hand{side}"] = fore.inverted() @ Matrix.Translation(now) @ q.to_matrix().to_4x4() @ Matrix.Translation(-hand)
            if self.has(f"Pad{side}"):
                top = self.bones.pivot[f"Arm{side}"]
                down = self.bones.pivot[f"Forearm{side}"] - top
                half = Quaternion().slerp(down.rotation_difference(p.local(f"Arm{side}").to_3x3() @ down), 0.45)
                p.fixed[f"Pad{side}"] = Matrix.Translation(top) @ half.to_matrix().to_4x4() @ Matrix.Translation(-top)
        if self.feed:  # (two bones, where the second ends as modelled, which way they sag): a hose or belt from the back
            upper, lower, end, sag = self.feed
            p.reach(upper, lower, tuple(end), tuple(gun @ end), bend=ride @ Vector(sag))
            p.solve()

    def walk(self, p, t):
        super().walk(p, t)
        for side, off in (("L", 0.0), ("R", 0.5)):  # the kit's step, with each foot rolling exactly on its edge
            y, z, pitch = step(t + off, self.stride, self.lift, self.duty, toe=self.toe, heel=self.heel)
            self.foot(p, side, y=y, z=z - self.ankle * (1 - math.cos(math.radians(pitch))), pitch=pitch)

    def run(self, p, t):
        super().run(p, t)
        for side, off in (("L", 0.0), ("R", 0.5)):  # (as in walk)
            y, z, pitch = sprint(t + off, self.dash, self.high, toe=self.toe, heel=self.heel)
            self.foot(p, side, x=-0.9 if side == "L" else 0.9, y=y, z=z - self.ankle * (1 - math.cos(math.radians(pitch))) * max(0.0, 1 - z / self.high), pitch=pitch,
                      yaw=-0.7 * self.toes if side == "L" else 0.7 * self.toes)

    def dangle(self, p, t, swing=1.0, up=0.0):
        """Legs pedalling in the air, the whole body lifted so nothing reaches the ground."""
        self.loose(p, arms=False)
        p.move("root", z=up)
        for side, off in (("L", 0.0), ("R", 0.5)):
            m = 1 if side == "L" else -1
            p.turn(f"Thigh{side}", pitch=-26 + 34 * swing * wave(t, 1, off), roll=-7 * m)
            p.turn(f"Shin{side}", pitch=40 + 28 * swing * wave(t, 1, off + 0.25))
            p.turn(f"Foot{side}", pitch=24 + 14 * wave(t, 1, off))


def blend(a, b, k):
    """Between two placings: a straight line, and the short way round."""
    q, r = a.to_quaternion(), b.to_quaternion()
    if q.dot(r) < 0:
        r.negate()
    return Matrix.Translation(a.translation.lerp(b.translation, k)) @ q.slerp(r, k).to_matrix().to_4x4()


def more(at, *by, k=1.0):
    """A placing and a bit more: more(ready, 0, 0, 2) is 2 mm up."""
    return tuple(a + k * (by[i] if i < len(by) else 0) for i, a in enumerate(at))


def blink(s, *times):
    """1 with the eyes open, dropping to nearly 0 for a moment at each of these times (seconds)."""
    return 1 - 0.92 * max(track(s, (at - 0.07, 0), (at - 0.02, 1), (at + 0.05, 1), (at + 0.14, 0)) for at in times)


# MARK: Trooper

def rifle(s):
    """A bullpup pulse rifle: grip at the origin, muzzle toward -Y, 22 mm long."""
    with s.at(-1.4), s.frame(*SIDE):  # the frame everything sits on
        s.extrude([(5.0, -1.2), (5.0, 2.0), (-11.4, 2.0), (-12.2, 1.2), (-12.2, -0.4), (-11.0, -1.2)], 2.8, "dark", bevel=0.3, foot=True)
    with s.at(-1.95), s.frame(*SIDE):  # receiver and stock
        s.extrude([(5.6, -2.5), (5.6, 2.9), (2.8, 3.8), (-1.8, 3.8), (-3.2, 2.4), (-3.2, -0.4), (-1.8, -1.7), (1.8, -1.7), (3.0, -2.9)],
                  3.9, "hull", bevel=0.6, foot=True)
    with s.at(-2.2), s.frame(*SIDE):
        s.extrude([(4.4, 0.2), (4.4, 2.0), (0.0, 2.0), (-1.2, 0.2)], 4.4, "accent", bevel=0.25, foot=True)
    with s.at(-1.75), s.frame(*SIDE):  # shroud
        s.extrude([(-3.9, -1.5), (-3.9, 2.7), (-10.2, 2.7), (-11.4, 1.5), (-11.4, -0.4), (-10.3, -1.5)], 3.5, "hull", bevel=0.5, foot=True)
    for m in (1, -1):  # the cell glows through it
        for y in (-5.4, -7.4, -9.4):
            with s.at(1.7 * m, y, 0.65), s.frame((0, 1, 0), (0, 0, 1), (m, 0, 0)):
                s.extrude([(-0.4, -1.1), (0.8, -1.1), (0.4, 1.1), (-0.8, 1.1)], 0.35, "light", bevel=0, foot=True)
    with s.at(0, -12.0, 0.6, pitch=90):  # barrel and brake
        s.lathe([(1.2, 0), (1.2, 1.5), (1.85, 1.8), (1.85, 3.6), (1.35, 4.2), (0.95, 3.4)], 9, "grey", bevel=0)
        with s.at(z=3.4):
            s.prism(8, 1.0, 0.3, "light", bevel=0)
    with s.at(0, 1.2, 3.5):  # sight
        s.box(1.6, 5.4, 0.9, "dark", bevel=0)
        with s.at(0, -1.4, 0.5):
            s.box(2.3, 2.7, 2.1, "grey", top=(0.8, 0.8, 0, 0.1), bevel=0.4)
        with s.at(0, 0.05, 1.6), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
            s.prism(8, 0.7, 0.35, "light", bevel=0)
    with s.at(0, 3.4, -2.0, pitch=172):  # magazine
        s.box(2.3, 2.8, 3.6, "accent", top=0.92, bevel=0.35)
        with s.at(z=3.1):
            s.box(2.7, 3.2, 0.9, "dark", bevel=0)
    for y in (0.0, -6.2):  # grips
        with s.at(0, y, -7.2):
            s.prism(6, 1.25, 6.2, "dark", bevel=0)


def trooper():
    """The hero: a rifleman with a round helmet, a wide black visor and a pair of steady eyes."""
    s = Shape(21)
    ready = (-4.4, -11.0, 26.4, -17, 0, 60)  # the rifle across its chest
    hold = Squaddie.placing(ready)
    fists = two_fists(hold, (0, 0, -4.0), (0, -6.2, -4.0))
    glass, square = (8.55, 9.1, 7.9), 0.15

    with s.child("Hips", (0, 0.3, 20.0)):
        loft(s, [(0, 0.3, 15.2, 3.4, 3.0, 0.4), (0, 0.3, 17.2, 5.4, 4.2, 0.4), (0, 0.3, 20.6, 5.9, 4.5, 0.35)], "grey", bevel=0)
        loft(s, [(0, 0.3, 19.0, 6.2, 4.7, 0.35), (0, 0.3, 19.5, 6.6, 5.1, 0.35), (0, 0.3, 21.3, 6.4, 5.0, 0.35)], "dark", bevel=0)
        with s.at(0, -4.6, 18.0), s.frame(*FRONT):
            s.extrude([(-2.4, 3.6), (-2.7, 0.6), (-1.3, -2.5), (1.3, -2.5), (2.7, 0.6), (2.4, 3.6)], 1.4, "hull", bevel=0.5)
        for m in (1, -1):  # pouches
            with s.at(6.6 * m, 0.4, 17.2, yaw=8 * m):
                s.box(2.4, 4.4, 4.4, "grey", top=(0.85, 0.94, 0, 0), bevel=0)
                with s.at(0, 0, 2.8):
                    s.box(2.9, 4.9, 1.9, "hull", top=(0.85, 0.94, 0, 0), bevel=0.45, foot=True)
        with s.at(0, 0.3, 20.8), s.at(scale=(1, 0.8, 1)):  # the waist folds
            s.lathe([(5.0, 0), (5.5, 0.9), (5.0, 1.8), (5.9, 3.0)], 10, "rubber", bevel=0)

    with s.child("Chest", (0, 0.3, 23.0)):
        loft(s, [(0, 0.3, 23.4, 5.9, 4.6, 0.35), (0, 0.3, 26.6, 8.0, 6.3, 0.35), (0, 0.3, 32.0, 8.0, 6.2, 0.35), (0, 0.4, 34.4, 5.4, 4.6, 0.3)],
             "dark", n=12, bevel=0)
        with s.at(0, 0.2, 29.2):  # breastplate, coming to a point at the belt
            shell(s, (9.0, 7.6, 7.6), 1.7, "hull", (-166, -14), lambda u: -38 + 16 * abs(u) ** 1.5, lambda u: 34 + 14 * abs(u),
                  n=10, rings=3, square=0.3, bevel=0.5)
            shell(s, (9.0, 7.4, 7.4), 1.6, "hull", (18, 162), -34, 44, n=6, rings=2, square=0.3, bevel=0)
            for m in (1, -1):
                shell(s, (9.6, 8.2, 8.2), 1.0, "accent", (-90 + 24 * m, -90 + 60 * m), 12, 32, n=3, rings=1, square=0.3, bevel=0.35)
        with s.at(0, -7.1, 31.2, pitch=-16), s.frame(*FRONT):  # emblem
            s.extrude(rounded([(-2.7, 1.7), (-2.7, -0.6), (0, -2.8), (2.7, -0.6), (2.7, 1.7)], 0.5, 1), 1.1, "grey", bevel=0.35)
            with s.at(0, 0, 0.9):
                s.extrude([(-1.7, -1.1), (0, 0.4), (1.7, -1.1), (1.7, 0.1), (0, 1.6), (-1.7, 0.1)], 0.5, "light", bevel=0)
        with s.at(0, 0.4, 33.4):
            s.lathe([(5.4, 0), (5.9, 0.7), (5.6, 2.3), (4.5, 2.4)], 12, "grey", bevel=0)
        for m in (1, -1):
            with s.at(8.4 * m, 0.4, 31.0):
                s.pod(2.9, 3.1, 3.1, "dark", n=8, rings=3, bevel=0)

    with s.child("Head", (0, 0.4, 35.2)):
        with s.at(0, 0.4, 33.8):
            s.prism(9, 3.7, 3.0, "rubber", bevel=0)
        with s.at(0, -0.2, 42.4):
            s.pod(8.0, 8.5, 7.7, "hull", n=20, rings=9, square=square, bevel=0)
            shell(s, glass, 1.0, "glass", (-162, -18), lambda u: -28 + 6 * u * u, lambda u: 24 + 7 * abs(u) ** 1.5, n=12, rings=4, square=square, bevel=0)
            # Brow, chin guard, and the stripe over the crown.
            shell(s, (8.9, 9.5, 8.3), 1.5, "hull", (-168, -12), lambda u: 24 + 7 * abs(u) ** 1.5, lambda u: 40 + 4 * abs(u),
                  n=12, rings=1, square=square, bevel=0.5)
            shell(s, (8.7, 9.6, 8.4), 1.6, "grey", (-142, -38), -56, lambda u: -31 + 6 * u * u, n=8, rings=2, square=square, bevel=0.5)
            with s.at(roll=-90):
                s.plate(8.6, 9.4, 8.9, 1.6, "accent", across=(-62, 112), up=(-13, 13), n=11, rings=1, square=square, bevel=0.5)
            for m in (1, -1):
                with s.at(7.6 * m, 1.0, -0.6, roll=90 * m):
                    s.lathe([(3.1, 0), (3.1, 1.1), (2.6, 1.6)], 10, "grey", bevel=0)
                    with s.at(z=1.5):
                        s.lathe([(2.1, 0), (2.1, 0.6), (1.7, 1.0)], 10, "accent" if m < 0 else "hull", bevel=0)
            with s.at(8.7, 1.4, 0.0, pitch=-24), s.frame(*SIDE):  # antenna fin
                s.extrude([(-1.5, 0), (1.8, 0), (2.3, 6.2), (0.2, 6.2)], 1.3, "grey", bevel=0.35, foot=True)
                with s.at(0, 6.0, -0.15):
                    s.extrude([(0.0, 0), (2.5, 0), (2.7, 2.0), (1.7, 3.9)], 1.6, "accent", bevel=0.35, foot=True)
    with s.child("Eyes", (0, -8.6, 41.7)):
        with s.at(0, -0.2, 42.4):
            for m in (1, -1):  # tall and round, under a brow that dips toward the middle
                eye = [(m * x, z) for x, z in ((1.4, -2.9), (4.9, -2.9), (5.1, 1.7), (1.4, 0.6))]
                decal(s, glass, rounded(eye, 1.5, 3), "light", square=square)

    shoulders = {side: Vector((9.9 * m, 0.4, 31.0)) for side, m in SIDES}
    for side, m in SIDES:
        wrist = fists[side] @ WRIST
        arm(s, side, m, shoulders[side], wrist, 8.8, 9.2, (0.75, 0.7, -0.6))
        with s.child(f"Hand{side}", wrist), placed(s, fists[side]):
            fist(s)
        with s.child(f"Pad{side}", shoulders[side]):
            with s.at(10.4 * m, 0.4, 31.6, roll=16 * m), s.at(scale=(m, 1, 1)):
                s.pod(5.1, 5.6, 5.2, "hull", n=14, rings=4, square=0.25, low=-8, bevel=0)
                s.pod(4.9, 5.4, 5.2, "grey", n=14, rings=1, square=0.25, low=-28, high=-6, bevel=0)
                shell(s, (5.6, 6.1, 5.7), 1.1, "accent", (-40, 40), 8, 50, n=5, rings=2, square=0.25, bevel=0.35)
    with s.child("Gun", ready[:3]), placed(s, hold):
        rifle(s)

    with s.child("Pack", (0, 6.4, 29.0)):
        loft(s, [(0, 8.0, 23.6, 3.8, 2.4, 0.5), (0, 8.4, 25.0, 4.6, 3.2, 0.5), (0, 8.4, 32.4, 4.6, 3.2, 0.5), (0, 8.0, 34.0, 3.8, 2.4, 0.5)],
             "grey", n=8, bevel=0)
        with s.at(0, 11.2, 25.8), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):  # charge gauge
            s.extrude(rounded([(-1.7, 0), (1.7, 0), (1.7, 6.2), (-1.7, 6.2)], 0.5, 1), 0.9, "dark", bevel=0.3, foot=True)
            for i in range(3):
                with s.at(0, 0.75 + 1.65 * i, 0.7):
                    s.extrude([(-0.95, 0), (0.95, 0), (0.95, 1.25), (-0.95, 1.25)], 0.45, "light", bevel=0, foot=True)
        for m in (1, -1):
            with s.at(5.0 * m, 8.8, 25.0, roll=-7 * m, pitch=3):
                s.lathe([(2.4, -0.4), (3.0, 0.5), (3.0, 7.8)], 10, "hull", bevel=0)
                s.lathe([(3.2, 7.2), (3.2, 8.7), (2.3, 10.5), (0.0, 11.2)], 10, "accent", bevel=0)
                with s.at(z=-4.0):
                    s.lathe([(1.9, 0.5), (2.7, 0), (2.7, 0.7), (1.8, 3.8)], 9, "dark", bevel=0)
                    with s.at(z=0.3):
                        s.prism(6, 1.8, 0.3, "light", bevel=0)

    legs(s)

    def clips(bones):
        b = Squaddie(bones, ready, fists, elbows=(0.75, 0.7, -0.6), crouch=1.2, lean=3, stride=9.2, lift=5.0, duty=0.52, bob=1.35,
                     sway=1.0, twist=9, walk_lean=11, toe=8.5, heel=4.0)
        return trooper_clips(b)

    thin_out(s)
    return s, joined(Pack="Chest", PadL="Chest", PadR="Chest"), clips, dict(texture=512, ao=4.5, roughness=0.4, metallic=0.25)


def trooper_clips(b):
    ready = b.ready
    low = (-4.4, -9.8, 27.0, 20, 0, 46)              # low ready, to walk with
    aim = (-3.4, -13.4, 31.2, 0, 0, 0)               # levelled at the enemy: in the world, the body moves behind it
    raised = (-12.4, -3.0, 40.0, -82, 0, 8)          # in the right hand alone, muzzle up

    def idle(p, t):
        """Weight from one leg to the other, a look round, and one over its shoulder."""
        s = t * 2.8
        breath, shift = wave(t, 2), track(t, (0, 0), (0.12, -1), (0.30, -1), (0.42, 1), (0.66, 1), (0.82, 0), (1, 0))
        back = track(t, (0.36, 0), (0.40, -0.08), (0.49, 1.04), (0.53, 1), (0.60, 0.97), (0.70, -0.05), (0.76, 0))
        p.move("Hips", x=0.9 * shift, z=-0.2 * abs(shift))
        p.turn("Hips", roll=-2.2 * shift, yaw=-8 * back)
        p.move("Chest", z=0.22 * breath)
        p.turn("Chest", pitch=1.1 * breath, roll=2.6 * shift, yaw=-24 * back)
        b.head(p, pitch=-0.9 * breath + 3 * hump(t, 0.84, 0.95), roll=-1.5 * shift - 5 * back,
               yaw=track(t, (0.05, 0), (0.12, 30, "back"), (0.27, 30), (0.34, -9, "back"), (0.40, -6), (0.46, 0)) - 50 * back)
        settle = hump(t, 0.83, 0.93)  # a firmer grip on the rifle
        b.carry(p, more(ready, 0, 0, 0.25 * wave(t, 2, -0.08) + 0.9 * settle, -5 * settle,
                        0, 5 * track(t, (0.39, 0), (0.44, 1), (0.52, -0.6), (0.62, 0), (0.67, -1), (0.76, 0.3), (0.84, 0))))
        b.eyes(p, blink(s, 0.27, 1.25, 1.86, 2.5) * (1 - 0.2 * max(0.0, back)))

    def walk(p, t):
        """A jog with the muzzle down."""
        b.walk(p, t)
        beat = math.cos(4 * math.pi * (t - 0.10))
        b.carry(p, more(low, 0.4 * wave(t, 1, 0.1), 0, -0.45 * beat, 2.0 * beat, 0, 4 * math.cos(2 * math.pi * (t - 0.06))))
        p.move("Pack", z=-0.4 * math.cos(4 * math.pi * (t - 0.12)))
        p.turn("Pack", pitch=2.5 * math.cos(4 * math.pi * (t - 0.14)))
        b.eyes(p, 0.85)

    def attack(p, t):
        """Three rounds, each into the shoulder, and back on aim."""
        s = t * 0.85
        kick = sum(track(s - at, (0, 0), (0.03, 1, "out"), (0.10, 0.12), (0.16, 0)) for at in (0, 0.09, 0.18))
        climb = track(s, (0, 0), (0.05, 0.4, "out"), (0.14, 0.75), (0.24, 1, "out"), (0.42, -0.14), (0.56, 0.04), (0.70, 0))
        b.foot(p, "L", x=0.6, y=-3.6, yaw=-6)
        b.foot(p, "R", x=-0.8, y=3.4, yaw=-16)
        p.move("Hips", y=0.7 * climb + 0.6 * kick, z=-1.5 - 0.3 * kick)
        p.turn("Hips", yaw=-14)
        p.turn("Chest", pitch=6 - 3.0 * climb - 3.0 * kick, yaw=-18 - 4.5 * kick, roll=-2)
        b.head(p, pitch=3 + 2.0 * climb - 1.5 * kick, yaw=32 + 3.0 * kick, roll=-7)
        b.carry(p, more(aim, 0, 2.3 * kick + 0.6 * climb, 0.4 * kick + 0.4 * climb, -3.6 * kick - 3.0 * climb), on=None)
        p.turn("Pack", pitch=-3 * kick)
        b.eyes(p, track(s, (0, 0.62), (0.04, 0.5), (0.22, 0.5), (0.4, 0.78), (0.72, 0.78), (0.85, 0.62)))

    def held(p, t):
        """Hung up by its back: legs run on air, one arm snatches at whatever has it."""
        b.dangle(p, t, up=4.8)
        p.turn("Hips", pitch=-7 + 4 * wave(t), roll=5 * wave(t, 1, 0.25))
        p.turn("Chest", pitch=-4 + 4 * wave(t, 1, 0.1), roll=-7 * wave(t, 1, 0.2))
        b.head(p, pitch=-10 + 8 * wave(t, 2), yaw=16 + 12 * wave(t))
        b.carry(p, (-13.0, -4.0, 24.0, 58 + 14 * wave(t, 1, 0.6), 0, -12 + 10 * wave(t, 1, 0.35)))
        b.free(p, "L", (16.0 + 2.2 * wave(t, 2), -1 + 2.5 * wave(t, 2, 0.25), 43.0 + 1.5 * wave(t, 2, 0.1)), bend=(1, 0.3, -0.4), thumb=(-1, 0, 0))
        b.eyes(p, 1.16, 1.06)

    def fly(p, t):
        """Knocked for miles: everything flails, but it keeps hold of the rifle."""
        b.dangle(p, t, swing=0.9, up=5.2)
        p.turn("Chest", pitch=-12 + 6 * wave(t), roll=6 * wave(t, 1, 0.3))
        b.head(p, pitch=-14 + 8 * wave(t, 2))
        b.carry(p, (-20.0, -3.0 + 4 * wave(t, 1, 0.2), 32 + 3.5 * wave(t), 20 + 30 * wave(t, 1, 0.9), 0, -50))
        b.crook(p, "R", 0, 0.8, -0.6)
        b.free(p, "L", (17.0, 0.5 + 6 * wave(t, 1, 0.25), 33 + 7 * wave(t)), bend=(0.2, 1, 0.4))
        b.eyes(p, 1.2, 1.08)

    def hit(p, t):
        s = t * 0.4
        k = track(s, (0, 0), (0.05, 1, "snap"), (0.14, 0.8), (0.30, -0.14), (0.4, 0))
        p.move("Hips", y=2.4 * k, z=-0.9 * abs(k))
        p.turn("Chest", pitch=-19 * k, yaw=9 * k)
        b.head(p, pitch=track(s, (0, 0), (0.035, 9), (0.11, -22, "out"), (0.28, 5), (0.4, 0)), yaw=-10 * k)
        b.carry(p, more(ready, 0, 0.6, 2.4, -16, 0, -6, k=k))
        b.eyes(p, track(s, (0, 1), (0.03, 0.12), (0.16, 0.12), (0.24, 1)))

    def die(p, t):
        """Hit in the chest: a step back, down on both knees, then flat on its front. The rifle slides away."""
        s = t * 1.1
        jolt = track(s, (0, 0), (0.06, 1, "snap"), (0.26, 0.55), (0.44, 0))
        knees = track(s, (0.26, 0), (0.50, 1, "in"), (0.56, 0.94, "out"), (0.62, 1, "in"))
        fall = track(s, (0.60, 0), (0.86, 1, "in"), (0.92, 0.95, "out"), (0.99, 1, "in"))
        for side, m, back in (("L", 1, 0.0), ("R", -1, 5.0)):
            stepped = track(s, (0.08, 0), (0.24, 1)) * back
            pitch = 122 * knees + 18 * fall
            b.foot(p, side, x=0.6 * m * knees, y=stepped + (6.9 - stepped) * knees, z=max(-0.2, b.roll(pitch)) + (2.4 * hump(s, 0.08, 0.24) if back else 0), pitch=pitch)
        # Over the knees, then over them like a felled tree.
        lean, tilt = math.radians(55 * fall), 80 * fall - 7 * knees * (1 - fall)
        y, z = 1.2 - 7.2 * math.sin(lean) - 2 * math.sin(math.radians(tilt)), 3.6 + 7.2 * math.cos(lean) + 2 * math.cos(math.radians(tilt))
        p.move("Hips", y=2.6 * jolt * (1 - knees) + (y - 0.3) * knees, z=(z - 20.0 + b.crouch) * knees - 0.8 * jolt)
        p.turn("Hips", pitch=tilt)
        p.turn("Chest", pitch=-20 * jolt + 9 * knees * (1 - fall) - b.lean * knees, yaw=8 * jolt)
        b.head(p, pitch=track(s, (0, 0), (0.035, 10), (0.12, -20, "out"), (0.30, 4), (0.50, 16), (0.58, 26), (0.80, 0), (0.86, -2), (0.92, -12, "out"), (1.02, -4)),
               yaw=34 * track(s, (0.84, 0), (1.0, 1)), roll=10 * track(s, (0.84, 0), (1.0, 1)))
        # The left hand goes to the wound, then both reach for the floor.
        chest, floor = p.world("Chest"), track(s, (0.64, 0), (0.84, 1))
        b.free(p, "L", (chest @ Vector((3.4, -11.4, 28))).lerp(Vector((13.0, -24.5, 6.2)), floor), k=track(s, (0.04, 0), (0.20, 1)), on=None,
               thumb=(-0.5, 0, 1), bend=(1, 0.6 - 0.8 * floor, 0.3 * floor))
        b.free(p, "R", (chest @ Vector((-13, -4, 17))).lerp(Vector((-16.5, -8.0, 5.2)), floor), k=track(s, (0.38, 0), (0.48, 1)), on=None,
               thumb=(0.5, 0, 1), bend=(1, 0.6 - 0.8 * floor, 0.3 * floor))
        b.carry(p, more(ready, -2.0, 1.0, -2, 40, 0, -40, k=track(s, (0.05, 0), (0.36, 1))))
        slide = track(s, (0.50, 0), (0.95, 1, "out"))
        b.carry(p, (-9 - 10 * slide, -11 - 13 * slide, track(s, (0.36, 15), (0.52, 2.3, "in"), (0.58, 3.6, "out"), (0.64, 2.3, "in")), 0,
                    track(s, (0.36, 0), (0.52, 90)), 20 - 95 * slide), k=track(s, (0.36, 0), (0.44, 1)), on=None)
        b.eyes(p, track(s, (0, 1), (0.03, 0.15), (0.14, 0.15), (0.22, 0.9), (0.50, 0.7), (0.80, 0.4), (0.95, 0.10)))

    def rise(p, t):
        """Comes down on one knee and a fist, looks up, and springs past its height."""
        s = t * 0.72
        low = track(s, (0, 1.05), (0.05, 1), (0.17, 1), (0.36, -0.28, "out"), (0.50, 0.16), (0.72, 0))
        wide = track(s, (0.20, 1), (0.42, 0))
        air = 2.4 * hump(s, 0.27, 0.45)
        b.foot(p, "L", x=1.4 * wide, y=-4.5 * wide, z=air)
        b.foot(p, "R", x=-1.2 * wide, y=6.5 * wide, z=air + b.roll(60 * wide), pitch=60 * wide)
        p.move("Hips", y=0.8 * wide, z=-9.0 * low + 0.6 * air)
        p.turn("Hips", pitch=8 * max(0.0, low))
        p.turn("Chest", pitch=24 * low, yaw=-14 * wide)
        b.head(p, pitch=track(s, (0.03, 14), (0.13, -30, "back"), (0.24, -26), (0.44, 4), (0.6, 0)), yaw=14 * wide)
        b.free(p, "L", (8.5, -11.0, 7.7), k=track(s, (0.13, 1), (0.30, 0)), on=None, thumb=(-0.6, 0.8, 0), bend=(1, 0.2, 0.4))
        b.carry(p, (-14.5, -1.0, 27.0, 12, -20, -48), k=track(s, (0.14, 1), (0.40, 0)))
        b.eyes(p, track(s, (0.05, 0.12), (0.12, 1.1), (0.3, 1)))

    def taunt(p, t):
        """Forward! One arm up, chopped down at the enemy, and a nod to go with it."""
        s = t * 1.4
        up = track(s, (0.02, 0), (0.26, 1, "back"), (0.36, 1), (0.46, -0.7, "in"), (0.56, -0.5, "out"), (0.92, -0.45), (1.15, 0))
        point = track(s, (0.36, 0), (0.46, 1, "in"), (0.94, 1), (1.18, 0))
        p.move("Hips", y=-1.0 * point, z=-0.7 * abs(up))
        p.turn("Chest", pitch=-7 * up, yaw=16 * max(0.0, up) - 15 * point)
        b.head(p, pitch=track(s, (0.1, 0), (0.28, -8), (0.46, 2), (0.60, 0), (0.70, 15), (0.80, -3), (0.88, 9), (1.0, 0)), yaw=-12 * max(0.0, up) + 13 * point)
        hand = track(s, (0.0, (3.5, -12.0, 27.0)), (0.10, (9.0, -10.0, 25.0)), (0.26, (14.5, -2.5, 43.0), "out"), (0.36, (14.5, -1.0, 44.0)),
                     (0.41, (13.5, -11.5, 42.0)), (0.46, (11.2, -16.4, 35.5)), (0.52, (11.0, -16.8, 32.0), "out"), (0.60, (11.0, -16.8, 33.6)),
                     (0.92, (11.0, -16.6, 33.2)), (1.08, (6.0, -15.0, 27.0)))
        b.free(p, "L", hand, k=track(s, (0.0, 0), (0.12, 1), (0.98, 1), (1.18, 0)), thumb=(-0.5, 0.2, 1), bend=(1, 0.4, -0.5))
        b.carry(p, (-11.6, -6.6, 27.0, -64, 0, -8), k=track(s, (0.04, 0), (0.28, 1, "back"), (0.96, 1), (1.24, 0)))
        b.eyes(p, blink(s, 0.14, 1.05) * track(s, (0.36, 1), (0.46, 0.7), (0.9, 0.7), (1.1, 1)))

    def cheer(p, t):
        """The rifle goes up, and so does the rest of it."""
        air = hump(t, 0.30, 0.72)
        down = track(t, (0, 0.55), (0.18, 1), (0.31, -0.3, "out"), (0.70, -0.15), (0.82, 0.9, "out"), (1, 0.55))
        p.move("Hips", z=7.0 * air - 3.0 * max(0.0, down) + 1.0 * max(0.0, -down))
        p.turn("Chest", pitch=7 * down - 8 * air, yaw=5 * wave(t))
        b.head(p, pitch=-14 * air - 3, roll=5 * wave(t, 1, 0.1))
        for side, m in SIDES:
            tuck = 24 * air
            b.foot(p, side, y=1.6 * air * m, z=7.4 * air, pitch=tuck)
        pump = track(t, (0, 0.25), (0.16, 0), (0.42, 1, "back"), (0.66, 0.8), (0.84, 0.2), (1, 0.25))
        b.carry(p, more(raised, 0, 0, 8.0 * pump, 8 * (pump - 0.5), 0, 0))
        b.free(p, "L", (16.0, -1.5, 36.0 + 9 * track((t - 0.05) % 1, (0, 0.2), (0.16, 0), (0.42, 1, "back"), (0.66, 0.8), (0.86, 0.2), (1, 0.2))),
               bend=(1, 0.2, -0.3), thumb=(-1, 0, 0.2))
        p.move("Pack", z=0.7 * down)
        b.eyes(p, 0.6, 1.1)

    # A match: the rifle's slung across its back, muzzle over its left shoulder, and both hands are free.

    def slung(p, late=0.0):
        b.carry(p, (-3.4 + 0.3 * late, 14.6, 25.2 + 0.5 * late, -55 + 2 * late, 0, 90))

    def waits(p, t):
        """Waiting for the ball: knees bent, on its toes, from one foot to the other, its hands out."""
        over, bounce = wave(t), abs(wave(t, 1, 0.25))
        slung(p, bounce - 0.5)
        for side, m in SIDES:
            lift = max(0.0, -m * over) ** 1.5
            b.foot(p, side, x=2.6 * m, y=-1.2, z=1.5 * lift + b.roll(10 * lift), pitch=10 * lift)
            b.free(p, side, ((14.8 + 0.6 * bounce) * m, -8.6, 23.6 + 1.4 * bounce + 1.0 * m * over), thumb=(-0.25 * m, -0.5, 1), bend=(1, 0.7, -0.4))
        p.move("Hips", x=1.9 * over, y=0.9, z=-2.3 + 0.9 * bounce)
        p.turn("Hips", pitch=7, roll=2.0 * over)
        p.turn("Chest", pitch=9 - 1.5 * bounce, roll=-3.0 * over, yaw=3 * over)
        b.head(p, pitch=-14 + 1.5 * bounce, roll=1.5 * over, yaw=-3 * over)
        p.move("Pack", z=-0.4 * bounce)
        b.eyes(p, 0.8 * blink(t * 1.1, 0.5), 1.05)

    def run(p, t):
        """Flat out, its fists going."""
        b.run(p, t)
        beat = math.cos(4 * math.pi * (t - 0.22))
        slung(p, -beat)
        for side, m in SIDES:
            f = 0.5 - 0.5 * math.cos(2 * math.pi * (t - 0.02)) * m      # the left hand is in front as the right foot lands
            back, front = Vector((14.2 * m, 5.0, 21.5)), Vector((8.6 * m, -13.2, 31.0))
            b.free(p, side, back.lerp(front, f) + Vector((1.6 * m * math.sin(math.pi * f), 0, -2.0 * math.sin(math.pi * f))), thumb=(-0.3 * m, -0.5 + 0.4 * f, 1),
                   bend=(0.55, 1, -0.5))
        p.move("Pack", z=-0.6 * beat)
        p.turn("Pack", pitch=3.5 * math.cos(4 * math.pi * (t - 0.26)))
        b.eyes(p, 0.72, 1.04)

    def kick(p, t):
        """Through the ball as the clip starts."""
        up = b.punt(p, t)
        slung(p, 1.5 * up)
        b.free(p, "L", Vector((14.5, -8.0, 24)).lerp(Vector((9.0, -15.5, 32)), up), thumb=(-0.4, -0.3, 1), bend=(1, 0.7, -0.4))
        b.free(p, "R", Vector((-14.5, -8.0, 24)).lerp(Vector((-17.0, 5.5, 25)), up), thumb=(0.3, -0.4, 1), bend=(0.8, 0.8, -0.2))
        b.eyes(p, 1 - 0.45 * up, 1.06)

    def bump(p, t):
        """You've won: it holds its fist out to yours. It looks up at you, down at the fist, and nods it at you twice. Well?"""
        s = t * 2.4
        breath = wave(t)
        push = hump(s, 1.25, 1.50) + 0.8 * hump(s, 1.52, 1.76)
        look = track(s, (0.96, 0), (1.14, 1, "back"), (1.68, 1), (1.90, 0))
        b.foot(p, "L", x=0.6, y=-3.6, yaw=-4)
        b.foot(p, "R", x=-0.6, y=2.8, yaw=-10)
        p.move("Hips", y=-1.2 - 1.0 * push, z=-0.9 + 0.25 * breath)
        p.turn("Hips", yaw=-8)
        p.turn("Chest", pitch=3 + 4 * push + 0.8 * breath, yaw=-16 - 5 * push, roll=1.5 * breath)
        b.head(p, pitch=-20 + 27 * look + 0.8 * breath, yaw=22 - 8 * look, roll=-6 + 5 * look)
        b.free(p, "L", (7.0, -18.6, 34.6 + 0.35 * breath), thumb=(-0.35, 0, 1), bend=(1, 0.5, -0.5))
        b.carry(p, more((-15.5, 1.5, 21.0, 64, 0, -14), 0, 0, 0.3 * breath))      # out of the way: down at its side
        b.eyes(p, 0.74 * blink(s, 0.5, 2.1), 1.06)

    return b.clips(idle=(2.8, idle), walk=(0.6, walk), attack=(0.85, attack), held=(0.8, held), fly=(0.55, fly), hit=(0.4, hit), die=(1.1, die),
                   rise=(0.72, rise), taunt=(1.4, taunt), cheer=(0.8, cheer), bump=(2.4, bump), ready=(1.1, waits), run=(0.37, run), kick=(0.42, kick))


# MARK: Hazmat

def flamethrower(s):
    """Grip under the origin, nozzle toward -Y, 23 mm long. The pilot light burns on top of it, on a bone of its own."""
    with s.at(pitch=90):  # its length along +Z
        s.lathe([(1.3, -6.4), (2.0, -6.0), (2.0, -4.6), (2.6, -4.0), (2.6, 4.8), (1.6, 5.6)], 10, "dark", bevel=0)
        s.lathe([(1.5, 5.4), (2.5, 6.4), (2.5, 7.4), (1.5, 8.0), (2.5, 8.8), (2.5, 9.8), (1.5, 10.6)], 9, "grey", bevel=0)
        s.lathe([(2.0, 10.6), (2.3, 11.4), (2.3, 13.0), (3.3, 15.0), (3.3, 16.6), (2.6, 16.6), (1.7, 13.2)], 12, ["steel", "steel", "grey", "copper", "copper", "dark"], bevel=0)
        with s.at(z=13.2):
            s.prism(8, 1.7, 0.4, "light", bevel=0)
    with s.at(-2.4), s.frame(*SIDE):  # cover
        s.extrude([(4.6, 0.2), (4.6, 2.4), (3.4, 3.6), (-3.2, 3.6), (-4.8, 2.0), (-4.8, 0.2)], 4.8, "hull", bevel=0.55, foot=True)
    with s.at(0, 0.4, 4.4, pitch=90):  # fuel bottle
        s.lathe([(0.9, -4.0), (1.8, -3.2), (1.8, 2.4), (0.9, 3.4), (0.9, 4.2)], 10, "accent", bevel=0)
    s.tube([(0, -3.6, 4.2), (0, -8.0, 3.6), (0, -12.6, 4.4)], 0.6, "dark", sides=7, smooth=1)
    with s.at(0, -12.8, 3.6):
        s.lathe([(0.8, 0), (1.35, 0.5), (1.35, 1.7)], 8, "steel", bevel=0)
    for y in (0.0, -7.0):  # grips
        with s.at(0, y, -7.4):
            s.prism(6, 1.3, 6.2, "dark", bevel=0)
    with s.child("Flame", s.matrix @ Vector((0, -12.8, 5.0))), s.at(0, -12.8, 4.8, pitch=22):
        s.lathe([(0.7, 0), (1.35, 1.0), (1.1, 2.3), (0.5, 3.7), (0, 5.0)], 7, "light", bevel=0)


def tank(s):
    """A pressure bottle standing on the origin, 20 mm tall with its valve wheel, its gauge toward +Y."""
    s.lathe([(3.4, 0), (4.6, 1.7), (4.6, 13.4), (3.8, 15.3), (2.2, 16.1)], 12, "hull", bevel=0)
    for z in (2.9, 10.3):
        with s.at(z=z):
            s.lathe([(4.55, 0), (5.0, 0.35), (5.0, 2.05), (4.55, 2.4)], 12, "accent", bevel=0)
    s.lathe([(2.5, 15.2), (2.5, 16.9), (1.1, 17.3), (1.1, 19.0)], 8, "grey", bevel=0)
    with s.at(z=17.9):
        s.ring(8, 1.6, 2.7, 0.9, "copper", curved=True, sharp=50, bevel=0)
        s.box(4.0, 0.8, 0.6, "copper", bevel=0)
    with s.at(0, 4.3, 7.7), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
        s.lathe([(2.0, 0), (2.0, 0.9), (1.5, 1.2)], 8, "dark", bevel=0)
        with s.at(z=1.05):
            s.prism(8, 1.35, 0.3, "light", bevel=0)


def hazmat():
    """The flamer: a diver-sized quilted suit, two fat tanks, and a slightly mad face in a fishbowl."""
    s = Shape(22)
    ready = (-4.4, -12.4, 22.2, 4, 0, 45)  # across its belly
    hold = Squaddie.placing(ready)
    fists = two_fists(hold, (0, 0, -4.2), (0, -7.0, -4.2), turn=35)
    bowl, outlet, sag = 9.0, Vector((-7.4, 13.6, 14.0)), Vector((-15.6, 2.4, 12.8))

    with s.child("Hips", (0, 0, 16.0)):
        loft(s, [(0, 0.2, 10.2, 5.6, 5.0, 0.2), (0, 0.1, 11.2, 8.4, 7.4, 0.2), (0, 0, 13.4, 9.9, 8.7, 0.2), (0, 0, 16.0, 9.6, 8.4, 0.2),
                 (0, 0, 18.0, 8.8, 7.6, 0.2)], "hazard", n=14, quilt=0.03, bevel=0)
        loft(s, [(0, 0, 14.7, 9.8, 8.6, 0.2), (0, 0, 15.1, 10.6, 9.3, 0.2), (0, 0, 17.1, 10.6, 9.3, 0.2), (0, 0, 17.5, 9.8, 8.6, 0.2)], "grey", n=16, bevel=0)
        with s.at(0, -8.9, 16.1), s.frame(*FRONT):
            s.extrude(rounded([(-2.6, -1.7), (2.6, -1.7), (2.6, 1.7), (-2.6, 1.7)], 0.6, 1), 1.3, "dark", bevel=0.3)
        with s.at(9.9, 0.6, 13.2):  # a pouch on its left
            s.box(2.8, 5.4, 4.8, "grey", top=(0.9, 0.95, 0, 0), bevel=0.4, foot=True)

    with s.child("Chest", (0, 0, 17.0)):
        loft(s, [(0, 0, 15.4, 8.6, 7.4, 0.2), (0, -0.1, 16.8, 10.2, 8.9, 0.2), (0, -0.3, 19.0, 10.9, 9.6, 0.2), (0, -0.1, 21.2, 10.2, 8.8, 0.2),
                 (0, 0, 23.4, 10.6, 9.0, 0.2), (0, 0.1, 25.6, 9.8, 8.3, 0.2), (0, 0.1, 27.4, 9.6, 8.0, 0.2), (0, 0.1, 29.4, 7.0, 6.2, 0.2)],
             "hazard", n=14, quilt=0.03, bevel=0)
        with s.at(0, 0.1, 26.6):  # collar
            s.lathe([(8.4, 0), (9.6, 0.6), (9.4, 2.0), (8.2, 2.6), (8.0, 4.6)], 16, "grey", bevel=0)
        with s.at(3.4, -8.0, 23.7, yaw=20, pitch=-4), s.frame(*FRONT):  # the gauge it keeps an eye on
            s.lathe([(2.9, 0), (2.9, 1.5), (2.3, 1.9)], 12, "grey", bevel=0)
            with s.at(z=1.75):
                s.prism(10, 2.1, 0.35, "light", bevel=0)
                with s.at(0, -0.5, 0.2, yaw=-38):
                    s.extrude([(-0.5, -0.5), (0.5, -0.5), (0.0, 1.9)], 0.45, "dark", bevel=0)
        with s.at(-3.6, -8.0, 24.0, yaw=-22, pitch=-4), s.frame(*FRONT):
            s.extrude(rounded([(-2.6, -1.8), (2.6, -1.8), (2.6, 1.8), (-2.6, 1.8)], 0.5, 1), 1.2, "accent", bevel=0.35)
        with s.at(0, 8.0, 17.0):  # what the tanks hang on
            loft(s, [(0, 0, 0, 5.4, 1.8, 0.5), (0, 0.4, 1.4, 6.6, 2.6, 0.5), (0, 0.4, 10.6, 6.6, 2.6, 0.5), (0, 0, 12.0, 5.4, 1.8, 0.5)], "grey", n=8, bevel=0)

    with s.child("Head", (0, 0.4, 30.6)):
        with s.at(0, -0.2, 38.0):
            s.pod(bowl, bowl, bowl, "glass", n=20, rings=8, low=-55, bevel=0)
            with s.at(pitch=-68):  # the hood, open to the front and a little down
                s.pod(9.7, 9.7, 9.6, "hazard", n=20, rings=4, low=6, high=90, bevel=0)
                s.lathe([(8.9, -0.9), (10.0, -0.9), (10.6, -0.3), (10.6, 1.5), (9.6, 2.2)], 22, "steel", bevel=0)
                for i in s.around(8, start=22.5):
                    if i not in (1, 2):  # those are down behind the collar
                        with s.at(9.75, 0, -0.75, pitch=180):
                            s.prism(6, 0.75, 0.6, "dark", bevel=0)
                with s.at(roll=-90):  # a stripe over the crown, like the Trooper's
                    s.plate(10.4, 10.4, 10.4, 1.4, "accent", across=(-80, 52), up=(-15, 15), n=10, rings=1, bevel=0.45)
            with s.at(9.0, 3.0, -2.6, roll=78, yaw=18):  # filter
                s.lathe([(3.0, 0), (3.0, 1.6), (2.5, 2.1)], 12, "grey", bevel=0)
                with s.at(z=2.0):
                    s.lathe([(2.2, 0), (2.2, 1.0), (1.7, 1.5)], 10, "accent", bevel=0)
            for i in range(5):  # a grin like a radiator
                x = 1.5 * (i - 2)
                z, tall = -4.8 + 0.12 * x * x + 0.10 * x, (0.65, 0.95, 1.05, 0.95, 0.65)[i]
                decal(s, (bowl, bowl, bowl), [(x - 0.54, z - tall), (x + 0.54, z - tall), (x + 0.54, z + tall), (x - 0.54, z + tall)], "light", square=0)
    with s.child("Eyes", (0, -8.6, 39.8)), s.at(0, -0.2, 38.0):
        for x, r in ((3.6, 2.5), (-3.5, 1.95)):
            decal(s, (bowl, bowl, bowl), [(x + r * math.cos(a * math.pi / 8), 1.8 + r * math.sin(a * math.pi / 8)) for a in range(16)], "light", square=0)

    shoulders = {side: Vector((9.8 * m, -0.4, 25.6)) for side, m in SIDES}
    for side, m in SIDES:
        wrist = fists[side] @ WRIST
        elbow = elbow_at(shoulders[side], wrist, 9.0, 9.2, (0.9 * m, 0.1, -0.45))
        with s.child(f"Arm{side}", shoulders[side]):
            with limb(s, shoulders[side], elbow, (m, 0, 0)) as l:
                loft(s, pillows(2, 0.4, l + 0.6, 3.2, 3.9), "hazard", n=10, quilt=0.04, bevel=0)
                loft(s, [(0, 0, 3.7, 2.8, 2.8, 0.2), (0, 0, 3.8, 4.3, 4.3, 0.2), (0, 0, 5.8, 4.2, 4.2, 0.2), (0, 0, 5.9, 2.8, 2.8, 0.2)], "accent", n=12, bevel=0)
            with s.at(*shoulders[side], roll=38 * m):
                s.pod(4.7, 4.9, 4.5, "hazard", n=12, rings=4, low=-20, bevel=0)
        with s.child(f"Forearm{side}", elbow), limb(s, elbow, wrist, (m, 0, 0)) as l:
            s.pod(3.3, 3.3, 3.2, "hazard", n=10, rings=4, bevel=0)
            loft(s, pillows(1, 0.4, 4.4, 3.2, 3.9), "hazard", n=10, quilt=0.04, bevel=0)
            loft(s, [(0, 0, 3.6, 3.6, 3.6, 0.2), (0, 0, 4.0, 4.5, 4.5, 0.2), (0, 0, 5.0, 4.4, 4.4, 0.2), (0, 0, l, 2.7, 2.7, 0.2)], "dark", n=10, bevel=0)
        with s.child(f"Hand{side}", wrist), placed(s, fists[side]):
            fist(s, "grey", palm="dark", fingers=(1.6, -1.45), r=1.45)
    with s.child("Gun", ready[:3]), placed(s, hold):
        flamethrower(s)

    for side, m in SIDES:
        with s.child(f"Tank{side}", (5.3 * m, 12.4, 22.0)), s.at(5.3 * m, 13.6, 14.6, roll=4 * m, pitch=-3, yaw=-12 * m):
            tank(s)
    # The hose sags from the right tank to the gun: two pieces, jointed at the bottom of the loop.
    port = hold @ Vector((0, 6.2, 0))
    into = hold.to_3x3() @ Vector((0, 1, 0))
    with s.child("HoseA", outlet):
        hose(s, [outlet + Vector((0.6, 0.2, 1.6)), outlet + Vector((-1.6, 1.0, -3.6)), sag + Vector((0.6, 6.0, -1.4)), sag], 1.55, 4)
    with s.child("HoseB", sag):
        with s.at(*sag):
            s.pod(1.9, 1.9, 1.9, "grey", n=8, rings=4, bevel=0)
        hose(s, [sag, sag + Vector((-0.4, -4.0, 0.9)), port + into * 5.5, port], 1.55, 4)

    for side, m in SIDES:
        with s.child(f"Thigh{side}", (5.2 * m, 0.2, 14.6)), s.at(scale=(m, 1, 1)), limb(s, (5.2, 0.2, 14.6), (6.2, -0.8, 9.2), (1, 0, 0)) as l:
            loft(s, [(0, 0, -0.6, 3.4, 3.6, 0.2), (0, 0, 1.4, 4.3, 4.5, 0.2), (0, 0, 3.6, 3.7, 3.9, 0.2), (0, 0, l + 0.8, 3.4, 3.4, 0.2)], "hazard", n=10, quilt=0.04, bevel=0)
        with s.child(f"Shin{side}", (6.2 * m, -0.8, 9.2)), s.at(scale=(m, 1, 1)):
            loft(s, [(6.5, 0.2, 4.6, 3.6, 3.8, 0.2), (6.5, 0.1, 6.4, 4.5, 4.6, 0.2), (6.3, -0.3, 8.4, 4.2, 4.3, 0.2), (6.2, -0.7, 10.4, 3.4, 3.6, 0.2), (6.2, -0.8, 11.4, 2.0, 2.2, 0.2)],
                 "hazard", n=10, quilt=0.04, bevel=0)
            with s.at(6.2, -4.0, 9.0, pitch=6):
                s.pod(3.1, 1.8, 2.7, "grey", n=10, rings=4, square=0.25, bevel=0)
        with s.child(f"Foot{side}", (6.6 * m, 0.4, 4.2)), s.at(scale=(m, 1, 1)), s.at(6.6, 0.4, 0):
            s.extrude(rounded([(-3.6, 4.4), (-4.0, -5.0), (-2.8, -8.6), (3.0, -8.6), (4.6, -5.0), (3.9, 4.4)], 1.9, 1), 1.7, "rubber", bevel=0)
            loft(s, [(0.1, -1.8, 1.6, 4.0, 5.9, 0.3), (0.1, -1.6, 3.2, 4.0, 5.5, 0.3), (0.0, -0.9, 4.9, 3.5, 4.0, 0.25), (0.0, -0.4, 5.6, 2.6, 2.9, 0.25)], "dark", n=12, bevel=0)
            with s.at(0.1, -5.6, 1.6):  # toe cap
                s.pod(3.7, 2.9, 2.9, "grey", n=12, rings=3, square=0.2, low=0, bevel=0)
            loft(s, [(0, 0, 4.4, 3.9, 4.1, 0.2), (0, 0, 5.8, 4.1, 4.3, 0.2), (0, 0, 6.4, 3.5, 3.7, 0.2)], "grey", n=12, bevel=0)

    def clips(bones):
        b = Squaddie(bones, ready, fists, elbows=(0.9, 0.1, -0.45), crouch=0.7, lean=2, stride=10.0, lift=3.4, duty=0.56, bob=0.7, sway=1.5, twist=7,
                   walk_lean=3, toe=8.6, heel=4.4, toes=12, knees=(0.35, -1.0, 0.0))
        b.feed = ("HoseA", "HoseB", port, (-1, 0.2, -0.8))
        return hazmat_clips(b)

    thin_out(s)
    return s, joined(Flame="Gun", TankL="Chest", TankR="Chest", HoseA="Chest", HoseB="HoseA"), clips, dict(texture=512, ao=4.5, roughness=0.42, metallic=0.2)


def hazmat_clips(b):
    ready = b.ready
    aim = (-4.8, -10.8, 22.6, 0, 0, 0)               # in the world: the body leans about behind it
    raised = (-13.5, -4.0, 34.0, -58, 0, 10)         # in the right hand alone, nozzle up

    def tanks(p, z=0.0, pitch=0.0, roll=0.0):
        for side in "LR":
            p.move(f"Tank{side}", z=z)
            p.turn(f"Tank{side}", pitch=pitch, roll=roll)

    def flame(p, tall, wide=1.0):
        p.grow("Flame", wide, wide, tall)

    def idle(p, t):
        """Rocks on its heels, then has a word with its gauge."""
        s = t * 2.8
        rock = track(t, (0, 0), (0.07, 1), (0.16, -0.9), (0.26, 0.9), (0.36, -0.5), (0.44, 0))
        breath = wave(t, 3)
        for side in "LR":
            pitch = -11 * max(0.0, rock) + 9 * max(0.0, -rock)
            b.foot(p, side, z=b.roll(pitch), pitch=pitch)
        p.move("Hips", y=1.9 * rock, z=0.5 * abs(rock) - 0.15 * breath)
        p.turn("Hips", pitch=-2.5 * rock)
        look = track(t, (0.44, 0), (0.52, 1, "back"), (0.80, 1), (0.88, 0))
        tap = hump(t, 0.58, 0.64) + hump(t, 0.65, 0.71)
        p.turn("Chest", pitch=1.0 * breath + 4 * look, roll=1.5 * wave(t, 1, 0.1), yaw=-6 * look)
        b.head(p, pitch=-1.5 * rock - 0.8 * breath + 15 * look - 3 * tap, yaw=20 * look + track(t, (0.02, 0), (0.10, -16), (0.24, -16), (0.32, 14), (0.42, 0)),
               roll=8 * look + 5 * hump(t, 0.72, 0.84))
        b.carry(p, more(ready, 0, 0, 0.3 * wave(t, 3, -0.08) + 0.4 * rock, 3 * look))
        b.free(p, "L", (8.6 - 1.9 * tap, -14.4 + 1.6 * tap, 24.6), k=track(t, (0.46, 0), (0.55, 1), (0.74, 1), (0.86, 0)), thumb=(-0.3, 0.2, 1), bend=(1, -0.8, -0.3))
        tanks(p, z=0.25 * wave(t, 3, -0.2), pitch=-1.5 * rock)
        b.eyes(p, blink(s, 0.42, 1.36, 2.16) * (1 + 0.18 * hump(t, 0.60, 0.80)))
        flame(p, 1 + 0.16 * wave(t, 7) + 0.10 * wave(t, 11, 0.3), 1 + 0.06 * wave(t, 9))

    def walk(p, t):
        """A waddle: the whole suit tips over the leg it stands on, and the tanks arrive late."""
        b.walk(p, t)
        over, late = wave(t, 1, 0.02), wave(t, 1, -0.08)
        p.turn("Hips", roll=4.5 * over)
        p.turn("Chest", roll=5.5 * over)
        b.head(p, roll=-6.5 * late, pitch=1.5 * math.cos(4 * math.pi * (t - 0.08)))
        b.carry(p, more(ready, 0.6 * late, 0, -0.5 * math.cos(4 * math.pi * (t - 0.10)), 2, 0, 5 * math.cos(2 * math.pi * (t - 0.08))))
        tanks(p, z=-0.9 * math.cos(4 * math.pi * (t - 0.17)), roll=4.5 * wave(t, 1, -0.14))
        b.eyes(p, 0.9)
        flame(p, 1.05 + 0.18 * wave(t, 3), 1.0)

    def attack(p, t):
        """A steady stream: dug in, leaning back against the push, everything rattling."""
        shake, sweep = wave(t, 5), wave(t)
        b.foot(p, "L", x=1.2, y=-4.4, yaw=-8)
        b.foot(p, "R", x=-1.0, y=4.6, yaw=-16)
        p.move("Hips", x=2.4, y=1.2 + 0.2 * wave(t, 4, 0.2), z=-1.7 + 0.2 * shake)
        p.turn("Hips", pitch=-3, yaw=-14 + 2 * sweep)
        p.turn("Chest", pitch=-5 + 0.7 * wave(t, 5, 0.3), yaw=-27 + 3 * sweep, roll=-2 + 0.8 * shake)
        b.head(p, pitch=9 + 1.2 * wave(t, 5, 0.6), yaw=39 - 2 * sweep, roll=-5 - 1.0 * wave(t, 4, 0.1))
        b.carry(p, more(aim, 0.8 * sweep, 0.35 * wave(t, 5, 0.25), 0.25 * shake, -1 + 0.9 * wave(t, 4, 0.4), 0, 6.5 * sweep), on=None)
        tanks(p, z=0.35 * wave(t, 4, 0.55), pitch=1.2 * wave(t, 5, 0.1))
        b.eyes(p, 0.62 + 0.06 * wave(t, 3), 1.06)
        flame(p, 1.35 + 0.25 * wave(t, 4), 1.15)

    def held(p, t):
        """Hung up like a sack: short legs paddle, the free arm paddles too."""
        b.dangle(p, t, up=4.8)
        p.turn("Hips", pitch=-6 + 4 * wave(t), roll=7 * wave(t, 1, 0.25))
        p.turn("Chest", pitch=-4 + 3 * wave(t, 1, 0.1), roll=-6 * wave(t, 1, 0.2))
        b.head(p, pitch=12 + 6 * wave(t, 2), yaw=14 * wave(t))
        b.carry(p, (-12.0, -7.0, 20.0, 50 + 12 * wave(t, 1, 0.6), 0, 4 + 10 * wave(t, 1, 0.35)))
        b.free(p, "L", (18.0 + 1.6 * wave(t, 2), -3 + 3 * wave(t, 2, 0.25), 31.0 + 4 * wave(t, 2)), bend=(0.6, 1, -0.4), thumb=(-0.4, 0, 1))
        tanks(p, roll=6 * wave(t, 1, 0.1), pitch=4 * wave(t, 2, 0.2))
        b.eyes(p, 1.12, 1.1)
        flame(p, 0.9 + 0.2 * wave(t, 3))

    def fly(p, t):
        b.dangle(p, t, swing=0.9, up=5.3)
        p.turn("Chest", pitch=-10 + 5 * wave(t), roll=7 * wave(t, 1, 0.3))
        b.head(p, pitch=-10 + 8 * wave(t, 2), roll=8 * wave(t, 1, 0.1))
        b.carry(p, (-20.0, -4.0 + 4 * wave(t, 1, 0.2), 27 + 4 * wave(t), 10 + 28 * wave(t, 1, 0.9), 0, -40))
        b.crook(p, "R", 0, 0.8, -0.6)
        b.free(p, "L", (18.0, -1 + 6 * wave(t, 1, 0.25), 28 + 7 * wave(t)), bend=(0.2, 1, 0.2))
        tanks(p, z=0.6 * wave(t, 2), pitch=7 * wave(t, 1, 0.4))
        b.eyes(p, 1.16, 1.12)
        flame(p, 0.6 + 0.2 * wave(t, 3))

    def hit(p, t):
        """The belly takes it, and wobbles."""
        s = t * 0.42
        k = track(s, (0, 0), (0.05, 1, "snap"), (0.14, 0.75), (0.30, -0.18), (0.42, 0))
        wobble = track(s, (0.03, 0), (0.09, 1), (0.17, -0.8), (0.26, 0.5), (0.35, -0.2), (0.42, 0))
        p.move("Hips", y=2.8 * k, z=-0.8 * abs(k))
        p.turn("Chest", pitch=-15 * k, roll=5 * wobble)
        b.head(p, pitch=track(s, (0, 0), (0.04, 10), (0.12, -16, "out"), (0.30, 5), (0.42, 0)), roll=-9 * wobble)
        b.carry(p, more(ready, 0, 0.8, 2.6, -14, 0, -6, k=k))
        tanks(p, z=1.0 * wobble, pitch=6 * wobble)
        b.eyes(p, track(s, (0, 1), (0.03, 0.12), (0.17, 0.12), (0.26, 1)))
        flame(p, 1 - 0.7 * max(0.0, k))

    def die(p, t):
        """A tank goes off: it takes to the air by itself, and the other way goes its owner, on to its face."""
        s = t * 1.08
        fuse = track(s, (0, 0), (0.03, 0.5, "snap"), (0.07, 0.3), (0.12, 1))
        thrown = track(s, (0.11, 0), (0.46, 1, "linear"))
        flat = track(s, (0.11, 0), (0.44, 1, "in"), (0.52, 0.93, "out"), (0.60, 1, "in"))
        up = 6.0 * hump(s, 0.11, 0.46) + 1.0 * hump(s, 0.46, 0.60)
        lie = 10.5 - 16.0 + b.crouch
        p.move("Hips", y=-1.5 * fuse - 11.5 * thrown, z=lie * track(s, (0.16, 0), (0.46, 1, "in")) + up)
        p.turn("Hips", pitch=6 * fuse * (1 - flat) + 89 * flat)
        p.turn("Chest", pitch=(-14 * fuse * (1 - flat)) - b.lean * flat, roll=0)
        b.head(p, pitch=track(s, (0, 0), (0.12, -10), (0.20, 16, "out"), (0.42, -14), (0.48, 2, "in"), (0.60, 0)),
               yaw=track(s, (0.50, 0), (0.80, 68), (0.90, 60), (0.98, 62)))
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.03)):
            drag = track(s, (0.13 + off, 0), (0.46 + off, 1))
            pitch = 100 * drag
            b.foot(p, side, x=1.5 * m * drag, y=-2.7 * drag, z=b.roll(pitch) + 2.5 * hump(s, 0.13, 0.42), pitch=pitch)
        # Arms out in front to break the fall, too late.
        chest, floor = p.world("Chest"), track(s, (0.16, 0), (0.44, 1, "in"))
        for side, m in SIDES:
            b.free(p, side, (chest @ Vector((14.0 * m, -9, 30))).lerp(Vector((16.5 * m, -29.0 + 3 * m, 6.4 + m)), floor), k=track(s, (0.10, 0), (0.20, 1)), on=None,
                   thumb=(-0.6 * m, 0, 1), bend=(1, 0.2 - 0.6 * floor, 0.2 * floor))
        slide = track(s, (0.40, 0), (0.90, 1, "out"))
        b.carry(p, (-15.0 - 4 * slide, -20 - 5 * slide, track(s, (0.10, 24), (0.24, 25, "out"), (0.42, 3.9, "in"), (0.49, 5.4, "out"), (0.56, 3.9, "in")), 0,
                    track(s, (0.12, 0), (0.42, 88)), 30 - 70 * slide), k=track(s, (0.12, 0), (0.24, 1)), on=None)
        # The tank: it swells, and it's gone.
        p.grow("TankL", 1 + 0.16 * fuse * track(s, (0.12, 1), (0.15, 0)))
        away = track(s, (0.12, 0), (0.80, 1, "linear"))
        if away > 0:
            high = track(s, (0.12, 22), (0.36, 62, "out"), (0.74, 7.4, "in"), (0.81, 10.0, "out"), (0.88, 7.4, "in"))
            goal = Matrix.Translation((5.3 + 11 * away, 13 + 13 * away, high)) @ turned(-450 * away, 0, -12 - 40 * away)
            p.fixed["TankL"] = p.world("Chest").inverted() @ goal @ Matrix.Translation(-b.bones.pivot["TankL"])
        b.eyes(p, track(s, (0, 1), (0.10, 1.25), (0.40, 1.15), (0.47, 0.1, "snap"), (0.58, 0.8), (0.75, 0.45), (0.98, 0.10)))
        flame(p, track(s, (0.1, 1), (0.5, 0.4), (0.8, 0.05)), track(s, (0.5, 1), (0.8, 0.2)))

    def rise(p, t):
        """Lands like a dropped barrel, wobbles, and springs up."""
        s = t * 0.74
        low = track(s, (0, 1.0), (0.05, 1), (0.16, 0.92), (0.36, -0.30, "out"), (0.50, 0.18), (0.62, -0.05), (0.74, 0))
        wide = track(s, (0.18, 1), (0.42, 0))
        air = 2.2 * hump(s, 0.28, 0.44)
        for side, m in SIDES:
            b.foot(p, side, x=1.8 * m * wide, z=air)
        p.move("Hips", y=0.8 * wide, z=-4.6 * low + 0.6 * air)
        p.turn("Hips", pitch=5 * max(0.0, low))
        p.turn("Chest", pitch=16 * low, roll=5 * track(s, (0.04, 1), (0.10, -1), (0.18, 0.6), (0.26, 0)))
        b.head(p, pitch=track(s, (0.02, 16), (0.12, -20, "back"), (0.24, -18), (0.44, 5), (0.6, 0)), roll=-6 * track(s, (0.04, 1), (0.10, -1), (0.18, 0.6), (0.26, 0)))
        b.free(p, "L", (16.5, -7.0, 21.0), k=track(s, (0.16, 1), (0.36, 0)), bend=(1, 0.3, 0.2), thumb=(-1, 0, 0.3))
        b.carry(p, more(ready, -5, 2, 3, -10, 0, -20), k=track(s, (0.14, 1), (0.40, 0)))
        tanks(p, z=track(s, (0, -0.6), (0.06, 1.6, "out"), (0.14, -0.4), (0.20, 0.4), (0.28, 0), (0.40, 1.3), (0.52, -0.3), (0.62, 0)))
        b.eyes(p, track(s, (0.05, 0.12), (0.12, 1.15), (0.3, 1)))
        flame(p, track(s, (0, 0.2), (0.2, 0.3), (0.36, 1.7, "out"), (0.6, 1)), 1)

    def taunt(p, t):
        """A wheezing laugh, then a puff of flame to go with the joke."""
        s = t * 1.55
        back = track(s, (0, 0), (0.18, 1, "back"), (0.80, 1), (0.98, -0.35), (1.18, -0.2), (1.50, 0))
        heave = track(s, (0.18, 0), (0.24, 1), (0.92, 1), (1.0, 0)) * abs(math.sin(math.pi * (s - 0.18) / 0.155))
        puff = track(s, (0.96, 0), (1.04, 1, "snap"), (1.20, 0.5), (1.40, 0))
        p.move("Hips", y=1.6 * back, z=-1.1 * heave - 0.6 * max(0.0, -back))
        p.turn("Chest", pitch=-11 * back + 7 * heave - 7 * puff, roll=3 * wave(s / 0.62) * max(0.0, back))
        b.head(p, pitch=-17 * back + 11 * heave + 6 * puff, roll=7 * max(0.0, back) * wave(s / 0.62, 1, 0.2))
        b.free(p, "L", (8.4, -13.2 + 0.8 * heave, 20.0 - 0.8 * heave), k=track(s, (0.02, 0), (0.18, 1), (0.90, 1), (1.10, 0)), thumb=(-0.2, 0.3, 1), bend=(1, -0.3, -0.4))
        lift = track(s, (0.70, 0), (0.96, 1, "back"), (1.16, 1), (1.44, 0))
        b.carry(p, more(ready, 1.0, 0.6, 4.5, -42, 0, -32, k=lift))
        b.carry(p, more(ready, 1.0, 2.6, 5.5, -52, 0, -32), k=0.8 * puff * lift)
        tanks(p, z=0.9 * heave * wave(s / 0.31), pitch=-4 * puff)
        b.eyes(p, blink(s, 0.12, 1.40) * track(s, (0.12, 1), (0.22, 0.38), (0.88, 0.38), (0.96, 1.15), (1.2, 1.1), (1.4, 1)), 1.0)
        flame(p, 1 + 1.9 * puff + 0.2 * wave(s, 5), 1 + 0.9 * puff)

    def cheer(p, t):
        """Hops from foot to foot like a penguin with good news."""
        half, side = (2 * t) % 1, 1 if t < 0.5 else -1
        air = hump(half, 0.26, 0.80)
        down = track(half, (0, 0.8), (0.14, 1), (0.28, -0.3, "out"), (0.76, -0.1), (0.90, 1, "out"), (1, 0.8))
        lean = wave(t, 1, -0.02)
        p.move("Hips", x=1.8 * lean, z=5.6 * air - 2.0 * max(0.0, down))
        p.turn("Hips", roll=8 * lean)
        p.turn("Chest", pitch=5 * down - 6 * air, roll=5 * lean)
        b.head(p, pitch=-10 * air, roll=-9 * wave(t, 1, -0.10))
        for name, m in SIDES:
            kick = 1.0 if m != side else 0.35
            b.foot(p, name, x=2.4 * m * air * kick, z=(5.4 + 2.4 * kick) * air, pitch=16 * air)
        pump = hump((half - 0.06) % 1, 0.2, 0.95)
        b.carry(p, more(raised, 0, 0, 6.0 * pump, 10 * pump))
        b.free(p, "L", (17.0, -3.0, 30.0 + 8.0 * pump), bend=(1, 0.3, -0.2), thumb=(-1, 0, 0.2))
        tanks(p, z=-1.0 * down + 0.6 * air, roll=-5 * wave(t, 1, -0.12))
        b.eyes(p, 0.55, 1.12)
        flame(p, 1.2 + 0.7 * pump, 1.1)

    def run(p, t):
        """As fast as that suit goes: everything on it bounces, and the tanks arrive late."""
        b.run(p, t)
        over, beat = wave(t, 1, 0.07), math.cos(4 * math.pi * (t - 0.22))
        p.turn("Hips", roll=3.0 * over)
        p.turn("Chest", roll=3.5 * over)
        b.head(p, roll=-5.0 * wave(t, 1, -0.05), pitch=2.5 * math.cos(4 * math.pi * (t - 0.27)))
        b.carry(p, more(ready, 0.9 * over, 0, -0.9 * beat + 0.8, -6 + 3 * beat, 0, 8 * math.cos(2 * math.pi * (t - 0.06))))
        tanks(p, z=-1.3 * math.cos(4 * math.pi * (t - 0.30)), pitch=4 * math.cos(4 * math.pi * (t - 0.32)), roll=5 * wave(t, 1, -0.14))
        b.eyes(p, 0.85, 1.05)
        flame(p, 1.2 + 0.25 * wave(t, 3), 1.05)

    def kick(p, t):
        up = b.punt(p, t)
        b.carry(p, more(ready, -2.0 * up, 1.5 * up, 2.0 * up, 14 * up, 0, -26 * up))
        b.free(p, "L", Vector((9.0, -12.0, 24)).lerp(Vector((12.0, -15.5, 31)), up), k=min(1.0, 1.4 * up), thumb=(-0.4, -0.3, 1), bend=(1, 0.5, -0.4))
        tanks(p, z=1.2 * up, pitch=7 * up)
        b.eyes(p, 1 - 0.4 * up, 1.06)
        flame(p, 1 + 0.4 * up, 1.0)

    return b.clips(run=(0.42, run), kick=(0.42, kick), idle=(2.8, idle), walk=(0.62, walk), attack=(0.45, attack), held=(0.8, held), fly=(0.55, fly), hit=(0.42, hit), die=(1.08, die),
                   rise=(0.74, rise), taunt=(1.55, taunt), cheer=(1.1, cheer))


# MARK: Gunner

def cannon(s):
    """A rotary cannon, 45 mm long, muzzle toward -Y: the right hand's grip hangs behind the origin, the left hand's bar runs
    along its top. Its barrels are a bone that spins."""
    with s.at(pitch=90):  # its length along +Z
        s.lathe([(2.0, -3.4), (3.1, -2.6), (3.1, 9.8), (2.4, 10.4)], 12, "dark", bevel=0)
        s.lathe([(2.2, 9.8), (3.6, 10.4), (3.6, 12.6), (2.6, 13.4)], 12, "grey", bevel=0)
    with s.at(-2.7), s.frame(*SIDE):  # cover
        s.extrude([(2.6, 0.4), (2.6, 2.4), (0.6, 4.2), (-6.0, 4.2), (-8.8, 2.4), (-8.8, 0.4)], 5.4, "hull", bevel=0.6, foot=True)
    with s.at(0, -2.9, 4.1):
        s.box(2.6, 5.2, 0.5, "accent", bevel=0)
    with s.at(0, 2.2, 3.5, pitch=-42):  # the count of what's left, toward its own eyes
        s.box(4.2, 2.9, 0.8, "dark", bevel=0)
        for x in (-1.25, 0, 1.25):
            with s.at(x, 0, 0.7):
                s.box(0.8, 2.0, 0.4, "light", bevel=0)
    for y in (-5.4, -11.8):  # carrying bar
        with s.at(0, y, 3.2):
            s.box(1.8, 1.6, 4.0, "grey", bevel=0)
    with s.at(0, -4.4, 7.2, pitch=90):
        s.prism(7, 1.0, 8.6, "dark", bevel=0)
    with s.at(0, 3.9, -3.4):  # grip and what it hangs from
        s.box(2.2, 3.8, 2.8, "grey", bevel=0)
    with s.at(0, 4.9, -8.6):
        s.prism(6, 1.25, 6.0, "dark", bevel=0)
    with s.at(0, 3.0, -0.2):  # where the belt goes in
        s.box(5.6, 2.2, 2.6, "grey", bevel=0)
    with s.child("Barrels", s.matrix @ Vector((0, -14.0, 0))), s.at(pitch=90):
        with s.at(z=13.2):
            s.prism(12, 3.0, 1.8, "grey", bevel=0)
        for i in s.around(6, start=30):
            with s.at(2.05, 0, 14.6):
                s.prism(6, 0.9, 24.6, "steel", bevel=0)
        with s.at(z=23.5):
            s.prism(12, 3.0, 1.6, "dark", bevel=0)
        s.lathe([(1.0, 33.6), (3.3, 33.8), (3.3, 36.0), (1.0, 36.2)], 12, "accent", bevel=0)


def drum(s):
    """An ammo drum standing on its edge, its face toward +Y. It looks the same every 60 degrees."""
    with s.at(pitch=-90):  # out of its face along +Z
        s.lathe([(5.0, 0), (7.3, 0.6), (7.7, 1.5), (7.7, 5.2), (6.9, 6.2)], 18, "hull", bevel=0)
        s.lathe([(7.4, 2.1), (8.15, 2.4), (8.15, 4.2), (7.4, 4.5)], 18, "accent", bevel=0)
        for i in s.around(6):
            with s.at(4.6, 0, 6.0):
                s.prism(8, 1.6, 0.8, "copper", bevel=0, curved=True)
        s.lathe([(2.3, 5.8), (2.3, 7.0), (1.7, 7.4)], 10, "dark", bevel=0)
        with s.at(z=7.2):
            s.prism(6, 1.35, 0.4, "light", bevel=0)


def gunner():
    """Lives on top of the towers: a hooded figure in goggles, a scarf and a long armoured coat, with a cannon of its own height."""
    s = Shape(23)
    ready = (-10.5, -3.0, 20.0, 0, 0, 30)
    hold = Squaddie.placing(ready)
    fists = {"R": hold @ Matrix.Translation((0, 4.9, -5.4)) @ turned(0, 0, 28),
             "L": hold @ Matrix.Translation((0, -8.6, 7.2)) @ turned(0, 55, 0) @ turned(90, 0, 0) @ Matrix.Diagonal((-1, 1, 1, 1))}
    torso = [(0, 0.3, 19.5, 6.3, 5.0, 0.25), (0, 0.2, 22.5, 6.2, 4.9, 0.25), (0, 0.2, 28.0, 8.2, 6.0, 0.3), (0, 0.3, 31.4, 7.6, 5.6, 0.3), (0, 0.4, 33.6, 4.8, 4.4, 0.25)]
    skirt = [(0, 0.6, 6.4, 10.6, 10.2, 0.15), (0, 0.5, 12.0, 9.3, 8.4, 0.2), (0, 0.3, 17.0, 8.0, 6.7, 0.2), (0, 0.2, 21.6, 6.9, 5.5, 0.25)]

    with s.child("Hips", (0, 0.3, 20.0)):
        loft(s, [(0, 0.3, 14.8, 3.4, 3.0, 0.4), (0, 0.3, 17.0, 5.4, 4.2, 0.4), (0, 0.3, 20.8, 5.9, 4.6, 0.3)], "dark", n=10, bevel=0)
        loft(s, [(0, 0.2, 20.2, 6.0, 4.8, 0.25), (0, 0.2, 20.5, 7.5, 6.1, 0.25), (0, 0.2, 22.5, 7.4, 6.0, 0.25), (0, 0.2, 22.8, 6.0, 4.8, 0.25)], "dark", n=12, bevel=0)
        with s.at(0, -5.7, 21.5), s.frame(*FRONT):
            s.extrude(rounded([(-2.4, -1.7), (2.4, -1.7), (2.4, 1.7), (-2.4, 1.7)], 0.6, 1), 1.0, "hull", bevel=0.3)
    # Its coat, split in front and behind: hinged under the belt, lined in the side's colour.
    for side, m in SIDES:
        with s.child(f"Coat{side}", (6.0 * m, 0.4, 21.4)), s.at(scale=(m, 1, 1)):
            wrap(s, skirt, [(6.4, -26, 76), (12.0, -32, 81), (17.0, -40, 85), (21.6, -52, 88)], 1.1, "stone", n=6, lining="accent")
            wrap(s, skirt, [(10.0, 2, 62), (14.0, -1, 65), (18.8, -4, 68)], 1.4, "hull", lift=0.8, n=4, bevel=0.35)
            wrap(s, skirt, [(6.6, -24, 74), (8.5, -26, 76)], 1.0, "accent", lift=0.5, n=6)

    with s.child("Chest", (0, 0.3, 22.0)):
        loft(s, torso, "dark", n=12, bevel=0)
        wrap(s, torso, [(20.6, -58, 238), (24.0, -52, 232), (28.5, -40, 220), (32.8, -22, 202)], 1.6, "stone", lift=0.9, n=12)
        for m in (1, -1):
            with s.at(scale=(m, 1, 1)):  # lapels
                wrap(s, torso, [(22.4, -66, -48), (26.0, -60, -38), (29.5, -52, -22), (32.6, -44, -8)], 1.3, "hull", lift=1.6, n=2, bevel=0.4)
        with s.at(0, -5.7, 28.2, pitch=-8), s.frame(*FRONT):
            s.extrude([(0, -1.9), (1.5, 0), (0, 1.9), (-1.5, 0)], 0.9, "light", bevel=0)
        with s.at(0, 0.2, 31.2, pitch=6), s.at(scale=(1, 0.92, 1)):  # the scarf, twice round
            s.lathe([(5.0, 0), (7.3, 0.4), (7.9, 2.1), (5.6, 3.6)], 13, "accent", bevel=0)
        with s.at(0, 0.3, 33.2, pitch=-6, roll=5), s.at(scale=(1, 0.92, 1)):
            s.lathe([(5.0, 0), (6.9, 0.4), (7.3, 1.8), (5.4, 3.1)], 13, "accent", bevel=0)
        with s.at(4.4, -6.7, 32.4, roll=-10, pitch=10), s.frame(*FRONT):
            s.extrude([(-1.9, 0.6), (1.9, 0.6), (2.3, -8.6), (0.2, -7.6), (-1.9, -9.0)], 1.2, "accent", bevel=0.35, foot=True)
        with s.at(0, 5.0, 26.4, pitch=-90):  # what the drum turns on
            s.prism(10, 4.6, 3.4, "dark", bevel=0)
    with s.child("Drum", (0, 8.0, 26.4)), s.at(0, 8.0, 26.4):
        drum(s)

    with s.child("Head", (0, 0.4, 35.0)):
        def peak(v):  # drawn out behind, like cloth over a seam
            v = Vector(v)
            k = max(0.0, v.normalized().dot(Vector((0, 0.98, 0.2)))) ** 5
            return tuple(v + Vector((-0.12 * v.x, 2.4, 0.3)) * k)

        with s.at(0, 0.2, 39.7, pitch=36):  # the hood: open along two meridians that meet over its brow
            s.pod(6.4, 6.9, 6.6, "glass", n=14, rings=7, bevel=0)
            shell(s, (7.5, 8.1, 7.7), 1.4, "stone", (-42, 222), -62, 88, n=14, rings=6, square=0.05, pull=peak, bevel=0)
            shell(s, (8.0, 8.6, 8.2), 1.2, "accent", (70, 110), -54, 80, n=2, rings=6, square=0.05, pull=peak, bevel=0)
            edge = [egg(7.4, 8.0, 7.6, math.radians(a), math.radians(up), 0.05) for a, ups in ((-42, (-56, -28, 0, 28, 56, 88)), (222, (88, 56, 28, 0, -28, -56))) for up in ups]
            s.tube(edge, 0.9, "hull", sides=7, smooth=1)
        with s.at(0, -7.7, 39.9):
            s.box(2.4, 1.4, 1.2, "grey", bevel=0)
        for m in (1, -1):
            with s.at(3.0 * m, -5.9, 40.3, yaw=9 * m), s.at(pitch=90):
                s.lathe([(2.4, 0), (3.0, 0.8), (3.0, 2.9), (2.5, 3.3), (2.2, 2.6)], 13, "grey", bevel=0)
    with s.child("Eyes", (0, -8.4, 40.3)):
        for m in (1, -1):
            with s.at(3.0 * m, -5.9, 40.3, yaw=9 * m), s.at(pitch=90):
                s.lathe([(2.3, 2.5), (1.6, 3.2), (0, 3.6)], 12, "light", bevel=0)

    shoulders = {side: Vector((9.3 * m, 0.3, 30.0)) for side, m in SIDES}
    for side, m in SIDES:
        wrist = fists[side] @ WRIST
        arm(s, side, m, shoulders[side], wrist, 9.2, 9.4, (0.9, 0.5, 0.0) if m < 0 else (0.7, -0.3, -0.7), sleeve="stone", guard="stone", cuff="dark")
        with s.child(f"Hand{side}", wrist), placed(s, fists[side]):
            fist(s, "hull", palm="dark")
    with s.child("ArmL"), s.at(9.9, 0.3, 30.2, roll=22):  # one big shoulder guard, one small
        s.pod(5.4, 6.0, 5.0, "hull", n=14, rings=4, square=0.2, low=-8, bevel=0)
        shell(s, (5.9, 6.5, 5.5), 1.2, "accent", (-70, 70), -6, 14, n=6, rings=1, bevel=0.35)
    with s.child("ArmR"), s.at(-9.6, 0.3, 30.0, roll=-26):
        s.pod(4.5, 5.0, 4.3, "stone", n=12, rings=4, square=0.2, low=-10, bevel=0)
    with s.child("Gun", ready[:3]), placed(s, hold):
        cannon(s)

    outlet, sag, port = Vector((-6.4, 10.6, 22.4)), Vector((-11.8, 7.8, 13.6)), hold @ Vector((0, 3.9, 1.1))
    into, flat = hold.to_3x3() @ Vector((0, 1, 0)), hold.to_3x3() @ Vector((1, 0, 0))
    with s.child("BeltA", outlet):
        rounds(s, [outlet + Vector((1.4, 0, 1.4)), outlet + Vector((-2.6, 0, -2.6)), sag + Vector((-0.6, 0.6, 3.4)), sag], (0.45, 0.9, 0), 6)
    with s.child("BeltB", sag):
        rounds(s, [sag, sag + Vector((0.4, -0.8, -2.2)), port + into * 4.6 + Vector((0, 0, -1.6)), port], flat, 7)

    legs(s, guard="dark", pad="hull", shoe="dark", cuff="grey")

    def clips(bones):
        b = Gunner(bones, ready, fists, elbows=(0.8, 0.1, -0.35), crouch=1.2, lean=2, stride=10.9, lift=4.0, duty=0.56, bob=0.8, sway=1.0, twist=6,
                   walk_lean=5, toe=8.5, heel=4.0, toes=9)
        b.feed = ("BeltA", "BeltB", port, (-0.6, 0.5, -1))
        b.ready = (-8.7, -6.1, 19.4, 9, 0, 38)  # at the hip, once it stands half turned
        b.axle = hold.to_3x3() @ Vector((0, -1, 0))
        return gunner_clips(b)

    thin_out(s)
    return s, joined(Barrels="Gun", Drum="Chest", CoatL="Hips", CoatR="Hips", BeltA="Chest", BeltB="BeltA"), clips, \
        dict(texture=512, ao=4.5, roughness=0.42, metallic=0.25)


class Gunner(Squaddie):
    """A Squaddie that stands half turned, its left shoulder toward the enemy."""

    def base(self, p, t=0.0):
        super().base(p, t)
        p.turn("Hips", yaw=-10)
        p.turn("Chest", yaw=-14)
        self.head(p, yaw=22)
        self.foot(p, "L", x=0.5, y=-2.2)
        self.foot(p, "R", x=-0.5, y=2.2, yaw=-10)
        self.coat(p, out=3)

    def coat(self, p, back=0.0, out=0.0, late=0.0):
        """Both halves of the coat: swung back, spread, and one against the other."""
        for side, m in SIDES:
            p.turn(f"Coat{side}", pitch=back + late * m, roll=-out * m)

    def spin(self, p, barrels=0.0, drum=0.0):
        """How far the barrels and the drum have turned (degrees)."""
        at = self.bones.pivot["Barrels"]
        p.fixed["Barrels"] = Matrix.Translation(at) @ Matrix.Rotation(math.radians(barrels), 4, self.axle) @ Matrix.Translation(-at)
        p.turn("Drum", roll=drum)


def gunner_clips(b):
    ready = b.ready
    aim = (-7.4, 0.4, 17.0, 2, 0, 2)                 # in the world: from the hip, level
    raised = (-13.0, -1.0, 32.0, -62, 0, 8)          # in the right hand alone, muzzle up

    def idle(p, t):
        """Watches both ways, turns the barrels over, and gives the cannon a pat."""
        s = t * 2.6
        breath, shift = wave(t, 2), wave(t, 1, 0.05)
        p.move("Hips", x=0.7 * shift, z=-0.15 * abs(shift))
        p.turn("Hips", roll=-1.4 * shift)
        p.move("Chest", z=0.2 * breath)
        p.turn("Chest", pitch=1.0 * breath, roll=1.8 * shift)
        pat = track(t, (0.54, 0), (0.62, 1), (0.80, 1), (0.90, 0))
        slap = hump(t, 0.64, 0.70) + hump(t, 0.72, 0.78)
        b.head(p, pitch=-0.8 * breath + 9 * pat, roll=-4 * pat, yaw=track(t, (0.04, 0), (0.12, 26, "back"), (0.26, 26), (0.36, -30, "back"), (0.50, -30), (0.58, -14), (0.80, -14), (0.92, 0)))
        b.carry(p, more(ready, 0, 0, 0.3 * wave(t, 2, -0.08), 1.2 * wave(t, 2, -0.1) + 2.0 * pat + 1.6 * slap))
        b.free(p, "L", (-1.0, -10.4 + 1.0 * slap, 33.4 - 6.4 * slap), k=pat, thumb=(-0.6, -0.8, 0.2), bend=(0.8, -0.4, -0.3))
        b.spin(p, barrels=track(t, (0.30, 0), (0.56, 360)))
        b.coat(p, back=1.5 + 1.5 * wave(t, 1, -0.1), out=1.0 * wave(t, 2, -0.15), late=1.5 * wave(t, 1, 0.2))
        b.eyes(p, blink(s, 0.28, 0.96, 1.72) * (1 - 0.35 * pat))

    def walk(p, t):
        """Heavy going with that thing on its hip."""
        b.walk(p, t)
        beat = math.cos(4 * math.pi * (t - 0.10))
        b.carry(p, more(ready, 0, 0, -0.5 * beat, 1.5 * beat, 0, 3 * math.cos(2 * math.pi * (t - 0.06))))
        b.coat(p, back=5 + 2 * beat, out=2, late=-7 * math.cos(2 * math.pi * (t - 0.06)))
        b.eyes(p, 0.9)

    def attack(p, t):
        """Four rounds from the hip with everything rattling, then the barrels run down."""
        s = t * 0.8
        kick = sum(track(s - at, (0, 0), (0.025, 1, "out"), (0.07, 0.2), (0.13, 0)) for at in (0, 0.07, 0.14, 0.21))
        storm = track(s, (0, 0.6), (0.05, 1), (0.28, 1), (0.52, 0.15), (0.72, 0.1), (0.8, 0.6))
        push = track(s, (0, 0.25), (0.24, 1, "out"), (0.46, -0.12), (0.62, 0.05), (0.72, 0), (0.8, 0.25))
        rattle = [storm * wave(t, k, k / 7) for k in (9, 10, 11)]
        b.foot(p, "L", x=1.8, y=-4.4, yaw=-8)
        b.foot(p, "R", x=-1.0, y=4.2, yaw=-20)
        p.move("Hips", x=2.6 + 0.12 * rattle[0], y=0.4 + 0.9 * push, z=-1.7 + 0.14 * rattle[1])
        p.turn("Hips", yaw=-5)
        p.turn("Chest", pitch=5 - 3.0 * push - 1.2 * kick, yaw=-7 - 1.5 * kick, roll=0.8 * rattle[2])
        b.head(p, pitch=1.5 * push + 0.8 * rattle[0], yaw=13 + 1.5 * kick, roll=-5 + 0.8 * rattle[1])
        b.carry(p, more(aim, 0.1 * rattle[2], 1.5 * kick + 0.8 * push, 0.12 * rattle[0], -1.3 * kick - 1.2 * push + 0.5 * rattle[1]), on=None)
        b.spin(p, barrels=720 * (1 - (1 - t) ** 1.7), drum=360 * track(s, (0, 0), (0.06, 1 / 6), (0.13, 2 / 6), (0.20, 3 / 6), (0.27, 4 / 6), (0.50, 5.4 / 6), (0.8, 1)))
        b.coat(p, back=5 + 8 * push + 1.6 * rattle[0], out=4 + 3 * storm + 1.4 * rattle[1], late=1.5 * rattle[2])
        b.eyes(p, track(s, (0, 0.6), (0.04, 0.45), (0.26, 0.45), (0.45, 0.8), (0.72, 0.75), (0.8, 0.6)))

    def held(p, t):
        """Hung up by its hood: the coat swings, the free arm grabs at the air."""
        b.dangle(p, t, up=4.6)
        p.turn("Hips", pitch=-6 + 4 * wave(t), roll=5 * wave(t, 1, 0.25))
        p.turn("Chest", pitch=-4 + 4 * wave(t, 1, 0.1), roll=-6 * wave(t, 1, 0.2), yaw=10)
        b.head(p, pitch=8 + 6 * wave(t, 2), yaw=-10 + 14 * wave(t))
        b.carry(p, (-12.5, -3.0, 21.0, -6 + 9 * wave(t, 1, 0.6), 0, 18 + 8 * wave(t, 1, 0.35)))
        b.free(p, "L", (15.5 + 2.0 * wave(t, 2), -2 + 3 * wave(t, 2, 0.25), 38.0 + 3 * wave(t, 2, 0.1)), bend=(1, 0.3, -0.4), thumb=(-1, 0, 0))
        b.coat(p, back=4 + 9 * wave(t, 1, 0.15), out=9 + 4 * wave(t, 2, 0.3), late=5 * wave(t, 1, 0.4))
        b.spin(p, barrels=360 * t)
        b.eyes(p, 1.1, 1.05)

    def fly(p, t):
        b.dangle(p, t, swing=0.9, up=5.0)
        p.turn("Chest", pitch=-10 + 6 * wave(t), roll=6 * wave(t, 1, 0.3), yaw=8)
        b.head(p, pitch=-12 + 8 * wave(t, 2), yaw=-6)
        b.carry(p, (-16.0, -2.0 + 3 * wave(t, 1, 0.2), 25 + 3 * wave(t), -8 + 14 * wave(t, 1, 0.9), 0, -14))
        b.crook(p, "R", 0, 0.8, -0.6)
        b.free(p, "L", (17.0, 0.5 + 6 * wave(t, 1, 0.25), 31 + 7 * wave(t)), bend=(0.2, 1, 0.3))
        b.coat(p, back=12 + 12 * wave(t, 1, 0.1), out=16 + 7 * wave(t, 2, 0.2), late=8 * wave(t, 1, 0.35))
        b.spin(p, barrels=360 * t)
        b.eyes(p, 1.12, 1.08)

    def hit(p, t):
        s = t * 0.4
        k = track(s, (0, 0), (0.05, 1, "snap"), (0.14, 0.8), (0.30, -0.14), (0.4, 0))
        p.move("Hips", y=2.2 * k, z=-0.9 * abs(k))
        p.turn("Chest", pitch=-16 * k, yaw=8 * k)
        b.head(p, pitch=track(s, (0, 0), (0.035, 9), (0.11, -20, "out"), (0.28, 5), (0.4, 0)), yaw=-9 * k)
        b.carry(p, more(ready, 0, 0.6, 1.6, -11, 0, -6, k=k))
        b.coat(p, back=track(s, (0, 0), (0.05, -9, "out"), (0.17, 13), (0.30, -4), (0.4, 0)), out=6 * abs(k))
        b.eyes(p, track(s, (0, 1), (0.03, 0.12), (0.16, 0.12), (0.24, 1)))

    def die(p, t):
        """Knocked back off its feet, sits down against its own drum, and the cannon sinks into its lap."""
        s = t * 1.06
        blow = track(s, (0, 0), (0.05, 1, "snap"), (0.24, 0.5), (0.40, 0))
        sit = track(s, (0.10, 0), (0.44, 1, "in"), (0.51, 0.93, "out"), (0.58, 1, "in"))
        gone = track(s, (0.56, 0), (0.90, 1))
        p.move("Hips", y=2.4 * blow * (1 - sit) + 7.0 * sit, z=(7.0 - 20.0 + b.crouch) * sit - 0.6 * blow)
        p.turn("Hips", pitch=-10 * blow - 13 * sit, yaw=10 * sit)
        p.turn("Chest", pitch=-14 * blow * (1 - sit) - 13 * sit + 6 * gone, yaw=14 * sit, roll=5 * gone)
        b.head(p, pitch=track(s, (0, 0), (0.035, 9), (0.12, -20, "out"), (0.34, 6), (0.44, 24, "in"), (0.52, 6, "out"), (0.62, 14), (0.92, 34)), yaw=-22 * sit + 14 * gone, roll=12 * gone)
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.04)):
            out = track(s, (0.12 + off, 0), (0.42 + off, 1))
            pitch = -62 * out
            b.foot(p, side, x=(2.0 + 0.8 * gone) * m * out, y=(-2.2 * m) * (1 - out) - 6.6 * out, z=b.roll(pitch) + 3.0 * hump(s, 0.12 + off, 0.44 + off), pitch=pitch, yaw=6 * m * out)
        lap = track(s, (0.14, 0), (0.50, 1, "in"))
        drop = track(s, (0.44, 0), (0.54, 1, "in"), (0.61, 0.8, "out"), (0.68, 1, "in"))
        b.carry(p, more(ready, 0, 0.6, 2.0, -20, k=blow))
        b.carry(p, (-5.0, -4.6, 13.4 - 2.4 * drop, -6 + 17.5 * drop, 0, 6), k=lap, on=None)
        b.free(p, "L", (15.0, 8.0, 8.2), k=track(s, (0.32, 0), (0.58, 1)), on=None, thumb=(-0.6, 0, 1), bend=(1, 0.2, 0.1))
        b.coat(p, back=27 * sit, out=58 * sit + 5 * hump(s, 0.44, 0.60))
        b.spin(p, barrels=360 * track(s, (0, 0), (0.95, 1, "out")))
        b.eyes(p, track(s, (0, 1), (0.03, 0.15), (0.16, 0.15), (0.24, 1.0), (0.56, 0.8), (0.74, 0.35), (0.80, 0.5), (0.98, 0.08)))

    def rise(p, t):
        """Drops on to the roof in a crouch, coat flying, and stands up into it."""
        s = t * 0.72
        low = track(s, (0, 1.05), (0.05, 1), (0.16, 0.95), (0.36, -0.26, "out"), (0.50, 0.14), (0.72, 0))
        wide = track(s, (0.18, 1), (0.42, 0))
        air = 2.0 * hump(s, 0.28, 0.44)
        b.foot(p, "L", x=0.5 + 1.6 * wide, y=-2.2 - 2.0 * wide, z=air)
        b.foot(p, "R", x=-0.5 - 1.6 * wide, y=2.2 + 2.0 * wide, z=air, yaw=-10)
        p.move("Hips", y=0.8 * wide, z=-7.6 * low + 0.6 * air)
        p.turn("Hips", pitch=6 * max(0.0, low))
        p.turn("Chest", pitch=20 * low)
        b.head(p, pitch=track(s, (0.03, 14), (0.13, -26, "back"), (0.24, -22), (0.44, 4), (0.6, 0)))
        b.carry(p, more(ready, -0.6, 0, 4.0, -26, 0, 0, k=max(0.0, low)))
        b.coat(p, back=track(s, (0, -4), (0.10, 6), (0.40, 10, "out"), (0.56, -4), (0.72, 0)), out=track(s, (0, 46), (0.05, 50), (0.20, 26), (0.36, 6), (0.44, 18, "out"), (0.60, -2), (0.72, 0)))
        b.spin(p, barrels=360 * track(s, (0.0, 0), (0.6, 1, "out")))
        b.eyes(p, track(s, (0.05, 0.12), (0.12, 1.1), (0.3, 1)))

    def taunt(p, t):
        """Two fingers to the edge of the hood, while the barrels wind up."""
        s = t * 1.5
        up = track(s, (0.02, 0), (0.30, 1, "back"), (0.84, 1), (1.12, 0))
        tip = track(s, (0.34, 0), (0.44, 1, "out"), (0.66, 1), (0.80, 0))
        p.move("Hips", x=0.8 * up, z=-0.5 * tip)
        p.turn("Chest", pitch=-4 * up + 5 * tip, yaw=8 * up)
        b.head(p, pitch=-4 * up + 13 * tip, roll=7 * up, yaw=-8 * up)
        hand = track(s, (0, (2.0, -11.0, 28.0)), (0.12, (10.0, -11.0, 31.0)), (0.30, (9.2, -8.4, 40.6), "out"), (0.44, (9.0, -9.6, 39.2)), (0.66, (9.0, -9.6, 39.2)),
                     (0.78, (11.5, -14.5, 41.0), "out"), (0.90, (11.0, -13.0, 36.0)), (1.10, (3.0, -11.5, 29.0)))
        b.free(p, "L", hand, k=track(s, (0.0, 0), (0.12, 1), (0.92, 1), (1.14, 0)), thumb=(-0.6, 0.2, 0.8), bend=(1, 0.2, -0.6))
        b.carry(p, more(ready, -0.6, 1.0, 2.4, -17, 0, -10, k=track(s, (0.06, 0), (0.34, 1, "back"), (0.96, 1), (1.24, 0))))
        b.spin(p, barrels=1080 * track(s, (0.10, 0), (0.60, 0.42, "in"), (0.90, 0.80, "linear"), (1.40, 1, "out")))
        b.coat(p, back=6 * hump(s, 0.02, 0.5) - 3 * hump(s, 0.7, 1.2), out=3 * up)
        b.eyes(p, blink(s, 0.10, 1.20) * track(s, (0.3, 1), (0.42, 0.5), (0.7, 0.5), (0.9, 1)))

    def cheer(p, t):
        """The cannon up in the air, barrels whirring, and a hop that lifts the coat."""
        air = hump(t, 0.30, 0.72)
        down = track(t, (0, 0.55), (0.18, 1), (0.31, -0.3, "out"), (0.70, -0.15), (0.82, 0.9, "out"), (1, 0.55))
        p.move("Hips", z=5.6 * air - 2.6 * max(0.0, down) + 1.0 * max(0.0, -down))
        p.turn("Chest", pitch=6 * down - 7 * air, yaw=12 + 4 * wave(t))
        b.head(p, pitch=-12 * air - 3, roll=5 * wave(t, 1, 0.1), yaw=-10)
        for side, m in SIDES:
            b.foot(p, side, x=0.5 * m, y=-2.2 * m, z=6.0 * air, pitch=20 * air)
        pump = track(t, (0, 0.25), (0.16, 0), (0.42, 1, "back"), (0.66, 0.8), (0.84, 0.2), (1, 0.25))
        b.carry(p, more(raised, 0, 0, 7.0 * pump, 8 * (pump - 0.5)))
        b.free(p, "L", (15.5, -2.0, 35.0 + 9 * track((t - 0.05) % 1, (0, 0.2), (0.16, 0), (0.42, 1, "back"), (0.66, 0.8), (0.86, 0.2), (1, 0.2))), bend=(1, 0.2, -0.3), thumb=(-1, 0, 0.2))
        b.coat(p, back=5 * wave(t, 1, -0.1), out=5 + 20 * hump((t - 0.10) % 1, 0.30, 0.86))
        b.spin(p, barrels=720 * t)
        b.eyes(p, 0.6, 1.08)

    return b.clips(idle=(2.6, idle), walk=(0.66, walk), attack=(0.8, attack), held=(0.8, held), fly=(0.55, fly), hit=(0.4, hit), die=(1.06, die),
                   rise=(0.72, rise), taunt=(1.5, taunt), cheer=(0.8, cheer))


ROBOTS = {"Trooper": trooper, "Hazmat": hazmat, "Gunner": gunner}
