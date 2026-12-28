"""The people of the war, in powered suits: Trooper. (Each function returns shape, parents, clips and look: see rig_kit.py.)

What they fire is a bone hanging from the chest, and each hand is modelled closed round its grip. A clip says where the gun
is and the arms follow (Squaddie), so the weapon always sits in the hands.
"""
import math
from contextlib import contextmanager

from mathutils import Matrix, Quaternion, Vector

from model_kit import FRONT, SIDE, Shape, egg
from rig_kit import Biped, hump, step, track, turned, wave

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


def loft(s, rings, paint, n=12, **kw):
    """A skin over soft-cornered ovals stacked along +Z: (x, y, z, rx, ry, square) each, closed at both ends. paint: a
    name, or a function of (band, degrees round it: -90 is the front) that gives one."""
    turn = [2 * math.pi * (i + 0.5) / n for i in range(n)]
    verts = []
    for x, y, z, rx, ry, square in rings:
        verts += [(x + px, y + py, z) for px, py, _ in (egg(rx, ry, 0, a, 0, square) for a in turn)]
    colour = paint if callable(paint) else lambda band, degrees: paint
    faces, paints = [tuple(range(n))[::-1], tuple(range(len(verts) - n, len(verts)))], [colour(0, 0), colour(len(rings) - 2, 0)]
    for k in range(len(rings) - 1):
        for i in range(n):
            j = (i + 1) % n
            faces.append((k * n + i, k * n + j, k * n + n + j, k * n + n + i))
            paints.append(colour(k, (360 * (i + 1) / n + 180) % 360 - 180))
    s.solid(verts, faces, paints, **({"sharp": 50, "curved": True, "foot": True, "bevel": 0.4} | kw))


def shell(s, radii, thick, paint, across, low, high, n=10, rings=4, square=0.2, **kw):
    """Shape.plate with edges that may bend: low and high are latitudes, or functions of -1 to 1 across it."""
    def edge(e, i):
        return e(2 * i / n - 1) if callable(e) else e
    verts = []
    for t in (0.0, thick):
        for k in range(rings + 1):
            for i in range(n + 1):
                tilt = edge(low, i) + (edge(high, i) - edge(low, i)) * k / rings
                verts.append(egg(*(r - t for r in radii), math.radians(across[0] + (across[1] - across[0]) * i / n), math.radians(tilt), square))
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
    verts = [on(middle.lerp(p, size), up) for size, up in ((1, -0.2), (1, lift), (0.55, lift)) for p in outline] + [on(middle, lift)]
    faces = []
    for i in range(n):
        j = (i + 1) % n
        faces += [(i, j, n + j, n + i), (n + i, n + j, 2 * n + j, 2 * n + i), (2 * n + i, 2 * n + j, 3 * n)]
    s.solid(verts, faces, paint, bevel=0, curved=True)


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


def elbow_at(shoulder, wrist, upper, lower, bend):
    """Where the elbow between two points sits, pointing along bend."""
    way = Vector(wrist) - Vector(shoulder)
    u, d = way.normalized(), way.length
    side = (Vector(bend) - u * u.dot(Vector(bend))).normalized()
    along = (upper ** 2 + d ** 2 - lower ** 2) / (2 * d)
    return Vector(shoulder) + u * along + side * math.sqrt(upper ** 2 - along ** 2)


# MARK: Hands on a gun

WRIST = Vector((-1.1, 4.2, -0.6))  # where a fist's wrist is, seen from the grip it holds


def fist(s, plate="hull"):
    """A right hand closed round an upright grip at the origin."""
    with s.at(*WRIST):
        s.pod(2.2, 2.1, 2.2, "dark", n=8, rings=3, bevel=0)
    with s.at(-1.5, 1.8, 0, yaw=10), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):  # the palm, widening to the knuckles
        loft(s, [(0, 0, -1.7, 1.6, 2.2, 0.45), (0, 0, 0.7, 1.9, 3.0, 0.5), (-0.1, 0, 2.7, 1.5, 2.9, 0.5)], "grey", n=8, bevel=0)
    for z in (2.05, 0.0, -2.05):
        s.tube([(-2.2, 0.6, z), (-1.9, -1.95, z), (0.7, -2.45, z), (2.1, -0.7, z * 0.95)], 1.05, "dark", sides=7, smooth=1)
    s.tube([(-0.4, 3.1, 1.6), (1.7, 1.9, 2.2), (2.2, 0.2, 2.2)], 1.05, "dark", sides=7, smooth=1)
    with s.at(-3.0, 1.5, 0.1, yaw=10), s.frame((0, 1, 0), (0, 0, 1), (-1, 0, 0)):
        s.extrude(rounded([(-2.3, -2.3), (1.9, -1.7), (1.9, 1.7), (-2.3, 2.3)], 0.7, 1), 0.9, plate, top=0.82, bevel=0.3, foot=True)


def arm(s, side, m, shoulder, wrist, upper, lower, bend):
    """A sleeve to the elbow, and a guard from there to the wrist."""
    elbow = elbow_at(shoulder, wrist, upper, lower, (bend[0] * m, bend[1], bend[2]))
    with s.child(f"Arm{side}", shoulder), limb(s, shoulder, elbow, (m, 0, 0)) as l:
        loft(s, [(0, 0, -0.5, 2.4, 2.5, 0.2), (0, 0, 3.0, 2.8, 2.9, 0.25), (0, 0, l, 2.3, 2.4, 0.2)], "dark", n=10, bevel=0)
    with s.child(f"Forearm{side}", elbow):
        with s.at(*elbow):
            s.pod(2.6, 2.6, 2.6, "rubber", n=8, rings=4, bevel=0)
        with limb(s, elbow, wrist, (m, 0, 0)) as l:
            loft(s, [(0, 0, 0.6, 2.6, 2.6, 0.3), (0.1, 0, 1.2, 3.2, 3.1, 0.35), (0.2, 0, 2.8, 3.6, 3.5, 0.35), (0.1, 0, l - 2.2, 3.2, 3.1, 0.3)],
                 "hull", n=12, bevel=0)
            loft(s, [(0, 0, l - 2.6, 3.4, 3.3, 0.3), (0, 0, l - 1.0, 3.1, 3.0, 0.3), (0, 0, l - 0.5, 2.6, 2.6, 0.3)], "grey", n=12, bevel=0)
            with s.at(3.35, 0, 1.7), s.frame((0, -1, 0), (0, 0, 1), (1, 0, 0)):
                s.extrude([(-1.2, 0), (1.2, 0), (0.85, 4.2), (-0.85, 4.2)], 0.9, "accent", top=0.85, bevel=0.35, foot=True)


class Squaddie(Biped):
    """A Biped with a gun in its fists. A clip says where the gun is (carry) and when a hand leaves it (free); once the body
    is posed the arms follow. It has Pad{L,R} (shoulder shells that follow the arms halfway) and Eyes (they blink) too."""

    def __init__(self, bones, ready, fists, ankle=4.2, toes=8.0, **kw):
        """ready: the gun as modelled: its grip (x, y, z), and (pitch, roll, yaw) from level and forward. fists: how
        the hands were placed. ankle: its height. toes: how far they turn out."""
        super().__init__(bones, hands={k: bones.pivot[f"Hand{k}"] for k in "LR"}, gun="Gun",
                         grips={k: tuple(bones.pivot[f"Hand{k}"]) for k in "LR"}, **kw)
        self.ready, self.ankle, self.toes = ready, ankle, toes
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
        ride, turn = p.world("Chest").to_quaternion(), {}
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
            top, bottom = self.bones.pivot[f"Arm{side}"], self.bones.pivot[f"Forearm{side}"]
            now = p.local(f"Arm{side}").to_3x3() @ (bottom - top)
            half = Quaternion().slerp((bottom - top).rotation_difference(now), 0.45)
            p.fixed[f"Pad{side}"] = Matrix.Translation(top) @ half.to_matrix().to_4x4() @ Matrix.Translation(-top)

    def walk(self, p, t):
        super().walk(p, t)
        for side, off in (("L", 0.0), ("R", 0.5)):  # the kit's step, with each foot rolling exactly on its edge
            y, z, pitch = step(t + off, self.stride, self.lift, self.duty, toe=self.toe, heel=self.heel)
            self.foot(p, side, y=y, z=z - self.ankle * (1 - math.cos(math.radians(pitch))), pitch=pitch)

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
        s.extrude(rounded([(5.6, -2.5), (5.6, 2.9), (2.8, 3.8), (-1.8, 3.8), (-3.2, 2.4), (-3.2, -0.4), (-1.8, -1.7), (1.8, -1.7), (3.0, -2.9)], 0.5, 1),
                  3.9, "hull", bevel=0.55, foot=True)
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
            s.box(2.7, 3.2, 0.9, "dark", bevel=0.25)
    for y in (0.0, -6.2):  # grips
        with s.at(0, y, -7.2):
            s.prism(6, 1.25, 6.2, "dark", bevel=0)


def boot(s, x, y):
    """A heavy left boot: ankle over (x, y), 12.6 mm long."""
    with s.at(x, y, 0):
        s.extrude(rounded([(-3.3, 4.0), (-3.6, -5.0), (-2.6, -8.5), (2.6, -8.5), (4.0, -5.0), (3.5, 4.0)], 1.9, 2), 1.6, "dark", bevel=0.4)
        loft(s, [(0.1, -2.2, 1.4, 3.6, 5.9, 0.35), (0.1, -2.0, 3.1, 3.5, 5.4, 0.35), (0.05, -0.9, 4.8, 3.1, 3.8, 0.3)], "hull", n=12, bevel=0.6)
        loft(s, [(0, 0.3, 1.5, 3.7, 3.7, 0.3), (0, 0.2, 5.6, 3.6, 3.6, 0.3), (0, 0.1, 6.3, 3.1, 3.1, 0.3)], "grey", n=12, bevel=0)


def trooper():
    """The hero: a rifleman with a round helmet, a wide black visor and a pair of steady eyes."""
    s = Shape(21)
    ready = (-4.4, -11.0, 26.4, -17, 0, 60)  # the rifle across its chest
    hold = Squaddie.placing(ready)
    fists = {"R": hold @ Matrix.Translation((0, 0, -4.0)),
             "L": hold @ Matrix.Translation((0, -6.2, -4.0)) @ turned(0, 0, -62) @ Matrix.Diagonal((-1, 1, 1, 1))}
    glass, square = (8.55, 9.1, 7.9), 0.15

    with s.child("Hips", (0, 0.3, 20.0)):
        loft(s, [(0, 0.3, 15.2, 3.4, 3.0, 0.4), (0, 0.3, 17.2, 5.4, 4.2, 0.4), (0, 0.3, 20.6, 5.9, 4.5, 0.35)], "grey", bevel=0)
        loft(s, [(0, 0.3, 19.3, 6.6, 5.1, 0.35), (0, 0.3, 21.3, 6.4, 5.0, 0.35)], "dark", bevel=0.5)
        with s.at(0, -4.6, 18.0), s.frame(*FRONT):
            s.extrude([(-2.4, 3.6), (-2.7, 0.6), (-1.3, -2.5), (1.3, -2.5), (2.7, 0.6), (2.4, 3.6)], 1.4, "hull", bevel=0.5)
        for m in (1, -1):  # pouches
            with s.at(6.6 * m, 0.4, 17.2, yaw=8 * m):
                s.box(2.4, 4.4, 4.4, "grey", top=(0.85, 0.94, 0, 0), bevel=0.5, foot=True)
                with s.at(0, 0, 2.8):
                    s.box(2.9, 4.9, 1.9, "hull", top=(0.85, 0.94, 0, 0), bevel=0.45, foot=True)
        with s.at(0, 0.3, 20.8), s.at(scale=(1, 0.8, 1)):  # the waist folds
            s.lathe([(5.0, 0), (5.5, 0.9), (5.0, 1.8), (5.9, 3.0)], 12, "rubber", bevel=0)

    with s.child("Chest", (0, 0.3, 23.0)):
        loft(s, [(0, 0.3, 23.4, 5.9, 4.6, 0.35), (0, 0.3, 26.6, 8.0, 6.3, 0.35), (0, 0.3, 32.0, 8.0, 6.2, 0.35), (0, 0.4, 34.4, 5.4, 4.6, 0.3)],
             "dark", n=12, bevel=0)
        with s.at(0, 0.2, 29.2):  # breastplate, coming to a point at the belt
            shell(s, (9.0, 7.6, 7.6), 1.7, "hull", (-166, -14), lambda u: -38 + 16 * abs(u) ** 1.5, lambda u: 34 + 14 * abs(u),
                  n=10, rings=4, square=0.3, bevel=0.5)
            shell(s, (9.0, 7.4, 7.4), 1.6, "hull", (18, 162), -34, 44, n=6, rings=2, square=0.3, bevel=0.5)
            for m in (1, -1):
                shell(s, (9.6, 8.2, 8.2), 1.0, "accent", (-90 + 24 * m, -90 + 60 * m), 12, 32, n=3, rings=1, square=0.3, bevel=0.35)
        with s.at(0, -7.1, 31.2, pitch=-16), s.frame(*FRONT):  # emblem
            s.extrude(rounded([(-2.7, 1.7), (-2.7, -0.6), (0, -2.8), (2.7, -0.6), (2.7, 1.7)], 0.5, 1), 1.1, "grey", bevel=0.35)
            with s.at(0, 0, 0.9):
                s.extrude([(-1.7, -1.1), (0, 0.4), (1.7, -1.1), (1.7, 0.1), (0, 1.6), (-1.7, 0.1)], 0.5, "light", bevel=0)
        with s.at(0, 0.4, 33.4):
            s.lathe([(5.4, 0), (5.9, 0.7), (5.6, 2.3), (4.5, 2.4)], 14, "grey", bevel=0)
        for m in (1, -1):
            with s.at(8.4 * m, 0.4, 31.0):
                s.pod(2.9, 3.1, 3.1, "dark", n=8, rings=4, bevel=0)

    with s.child("Head", (0, 0.4, 35.2)):
        with s.at(0, 0.4, 33.8):
            s.prism(12, 3.7, 3.0, "rubber", bevel=0)
        with s.at(0, -0.2, 42.4):
            s.pod(8.0, 8.5, 7.7, "hull", n=20, rings=10, square=square)
            shell(s, glass, 1.0, "glass", (-162, -18), lambda u: -28 + 6 * u * u, lambda u: 24 + 7 * abs(u) ** 1.5, n=12, rings=4, square=square)
            # Brow, chin guard, and the stripe over the crown.
            shell(s, (8.9, 9.5, 8.3), 1.5, "hull", (-168, -12), lambda u: 24 + 7 * abs(u) ** 1.5, lambda u: 40 + 4 * abs(u),
                  n=12, rings=1, square=square, bevel=0.5)
            shell(s, (8.7, 9.6, 8.4), 1.6, "grey", (-142, -38), -56, lambda u: -31 + 6 * u * u, n=8, rings=2, square=square, bevel=0.5)
            with s.at(roll=-90):
                s.plate(8.6, 9.4, 8.9, 1.6, "accent", across=(-62, 112), up=(-13, 13), n=13, rings=1, square=square, bevel=0.5)
            for m in (1, -1):
                with s.at(7.6 * m, 1.0, -0.6, roll=90 * m):
                    s.lathe([(3.1, 0), (3.1, 1.1), (2.6, 1.6)], 12, "grey", bevel=0)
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
                decal(s, glass, rounded(eye, 1.4), "light", square=square)

    shoulders = {side: Vector((9.9 * m, 0.4, 31.0)) for side, m in SIDES}
    for side, m in SIDES:
        wrist = fists[side] @ WRIST
        arm(s, side, m, shoulders[side], wrist, 8.8, 9.2, (0.75, 0.7, -0.6))
        with s.child(f"Hand{side}", wrist), placed(s, fists[side]):
            fist(s)
        with s.child(f"Pad{side}", shoulders[side]):
            with s.at(10.4 * m, 0.4, 31.6, roll=16 * m), s.at(scale=(m, 1, 1)):
                s.pod(5.1, 5.6, 5.2, "hull", n=16, rings=4, square=0.25, low=-8, bevel=0)
                s.pod(4.9, 5.4, 5.2, "grey", n=16, rings=1, square=0.25, low=-28, high=-6, bevel=0)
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
                s.lathe([(3.2, 7.2), (3.2, 8.7), (2.3, 10.5), (0.0, 11.2)], 10, "accent", bevel=0.3)
                with s.at(z=-4.0):
                    s.lathe([(1.9, 0.5), (2.7, 0), (2.7, 0.7), (1.8, 3.8)], 10, "dark", bevel=0)
                    with s.at(z=0.3):
                        s.prism(8, 1.9, 0.3, "light", bevel=0)

    for side, m in SIDES:
        with s.child(f"Thigh{side}", (4.1 * m, 0.2, 18.0)), s.at(scale=(m, 1, 1)):
            with limb(s, (4.1, 0.2, 18.0), (5.5, -0.8, 11.2), (1, 0, 0)) as l:
                loft(s, [(0, 0, -1.4, 3.2, 3.4, 0.2), (0, 0, 1.6, 3.6, 3.8, 0.25), (0, 0, l, 2.9, 3.1, 0.2)], "dark", n=10, bevel=0)
                # The plate is sunk into the leg: only its outer front stands out.
                loft(s, [(1.0, -1.1, -0.6, 3.0, 3.3, 0.35), (1.1, -1.2, 0.4, 3.5, 3.8, 0.35), (1.0, -1.2, 4.2, 3.1, 3.4, 0.35), (0.9, -1.1, 5.2, 2.6, 2.8, 0.35)],
                     "hull", n=12, bevel=0)
        with s.child(f"Shin{side}", (5.5 * m, -0.8, 11.2)), s.at(scale=(m, 1, 1)):
            with s.at(5.5, -0.8, 11.2):
                s.pod(2.8, 2.9, 2.8, "rubber", n=8, rings=4, bevel=0)
            loft(s, [(6.1, 0.8, 5.4, 3.0, 3.2, 0.3), (6.0, 0.6, 6.0, 3.6, 3.8, 0.35), (5.9, 0.4, 8.4, 3.9, 4.1, 0.35), (5.6, -0.1, 10.0, 3.6, 3.8, 0.35),
                     (5.6, -0.2, 10.6, 2.9, 3.1, 0.3)], "hull", n=12, bevel=0)
            with s.at(5.55, -3.6, 11.2, pitch=8):
                s.pod(2.8, 1.9, 2.9, "accent", n=12, rings=4, square=0.35, bevel=0)
        with s.child(f"Foot{side}", (6.1 * m, 0.8, 4.2)), s.at(scale=(m, 1, 1)):
            boot(s, 6.1, 0.8)

    parents = {"Chest": "Hips", "Head": "Chest", "Eyes": "Head", "Gun": "Chest", "Pack": "Chest", "ThighL": "Hips", "ThighR": "Hips"}
    for side in "LR":
        parents |= {f"Arm{side}": "Chest", f"Pad{side}": "Chest", f"Forearm{side}": f"Arm{side}", f"Hand{side}": f"Forearm{side}",
                    f"Shin{side}": f"Thigh{side}", f"Foot{side}": f"Shin{side}"}

    def clips(bones):
        b = Squaddie(bones, ready, fists, elbows=(0.75, 0.7, -0.6), crouch=1.2, lean=3, stride=10.0, lift=5.0, duty=0.52, bob=1.35,
                     sway=1.0, twist=9, walk_lean=11, toe=8.5, heel=4.0)
        return trooper_clips(b)

    return s, parents, clips, dict(texture=512, ao=7.0, roughness=0.4, metallic=0.25)


def trooper_clips(b):
    ready = b.ready
    low = (-4.4, -9.8, 27.0, 20, 0, 46)              # low ready, to walk with
    aim = (-3.4, -13.4, 31.2, 0, 0, 0)               # levelled at the enemy: in the world, the body moves behind it
    raised = (-12.4, -3.0, 40.0, -82, 0, 8)          # in the right hand alone, muzzle up

    def idle(p, t):
        """Weight from one leg to the other, a look round, and one over its shoulder."""
        s = t * 2.8
        breath, shift = wave(t, 2), track(t, (0, 0), (0.12, -1), (0.30, -1), (0.42, 1), (0.66, 1), (0.82, 0), (1, 0))
        back = track(t, (0.38, 0), (0.41, -0.10), (0.49, 1, "back"), (0.61, 0.96), (0.70, -0.06, "back"), (0.78, 0))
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
        b.dangle(p, t, up=3.0)
        p.turn("Hips", pitch=-7 + 4 * wave(t), roll=5 * wave(t, 1, 0.25))
        p.turn("Chest", pitch=-4 + 4 * wave(t, 1, 0.1), roll=-7 * wave(t, 1, 0.2))
        b.head(p, pitch=-10 + 8 * wave(t, 2), yaw=16 + 12 * wave(t))
        b.carry(p, (-13.0, -4.0, 24.0, 58 + 14 * wave(t, 1, 0.6), 0, -12 + 10 * wave(t, 1, 0.35)))
        b.free(p, "L", (16.0 + 2.2 * wave(t, 2), -1 + 2.5 * wave(t, 2, 0.25), 43.0 + 1.5 * wave(t, 2, 0.1)), bend=(1, 0.3, -0.4), thumb=(-1, 0, 0))
        b.eyes(p, 1.16, 1.06)

    def fly(p, t):
        """Knocked for miles: everything flails, but it keeps hold of the rifle."""
        b.dangle(p, t, swing=0.9, up=2.4)
        p.turn("Chest", pitch=-12 + 6 * wave(t), roll=6 * wave(t, 1, 0.3))
        b.head(p, pitch=-14 + 8 * wave(t, 2))
        b.carry(p, (-15.0, -2.0 + 4 * wave(t, 1, 0.2), 32 + 3.5 * wave(t), 20 + 30 * wave(t, 1, 0.9), 0, -50))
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
            b.foot(p, side, x=0.6 * m * knees, y=stepped + (6.9 - stepped) * knees, z=max(-0.9, b.roll(pitch)) + (2.4 * hump(s, 0.08, 0.24) if back else 0), pitch=pitch)
        # Over the knees, then over them like a felled tree.
        lean, tilt = math.radians(75 * fall), 86 * fall - 7 * knees * (1 - fall)
        y, z = 1.2 - 7.2 * math.sin(lean) - 2 * math.sin(math.radians(tilt)), 2.9 + 7.2 * math.cos(lean) + 2 * math.cos(math.radians(tilt))
        p.move("Hips", y=2.6 * jolt * (1 - knees) + (y - 0.3) * knees, z=(z - 20.0 + b.crouch) * knees - 0.8 * jolt)
        p.turn("Hips", pitch=tilt)
        p.turn("Chest", pitch=-20 * jolt + 9 * knees * (1 - fall) - b.lean * knees, yaw=8 * jolt)
        b.head(p, pitch=track(s, (0, 0), (0.035, 10), (0.12, -20, "out"), (0.30, 4), (0.50, 16), (0.58, 26), (0.80, -4), (0.86, -10), (0.92, -20, "out"), (1.02, -13)),
               yaw=34 * track(s, (0.84, 0), (1.0, 1)), roll=10 * track(s, (0.84, 0), (1.0, 1)))
        # The left hand goes to the wound, then both reach for the floor.
        chest, floor = p.world("Chest"), track(s, (0.64, 0), (0.84, 1))
        b.free(p, "L", (chest @ Vector((3.4, -11.4, 28))).lerp(Vector((14.5, -26.0, 3.6)), floor), k=track(s, (0.04, 0), (0.20, 1)), on=None,
               thumb=(-0.5, 0, 1), bend=(1, 0.6, 0.5 * floor))
        b.free(p, "R", (chest @ Vector((-13, -4, 17))).lerp(Vector((-16.0, -14.0, 3.6)), floor), k=track(s, (0.38, 0), (0.48, 1)), on=None,
               thumb=(0.5, 0, 1), bend=(1, 0.6, 0.5 * floor))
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
        b.free(p, "L", (8.5, -11.0, 7.4), k=track(s, (0.16, 1), (0.36, 0)), on=None, thumb=(-0.6, 0.8, 0), bend=(1, 0.2, 0.4))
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
                     (0.41, (12.5, -11.5, 42.0)), (0.46, (7.5, -16.6, 34.0)), (0.52, (7.0, -17.0, 31.0), "out"), (0.60, (7.0, -17.0, 32.6)),
                     (0.92, (7.0, -16.8, 32.2)), (1.08, (6.0, -15.0, 27.0)))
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

    return b.clips(idle=(2.8, idle), walk=(0.6, walk), attack=(0.85, attack), held=(0.8, held), fly=(0.55, fly), hit=(0.4, hit), die=(1.1, die),
                   rise=(0.72, rise), taunt=(1.4, taunt), cheer=(0.8, cheer))


ROBOTS = {"Trooper": trooper}
