"""The people of the war, in powered suits: Trooper. (Each function returns shape, parents, clips and look: see rig_kit.py.)

What they fire is a bone hanging from the chest, and each hand is modelled closed round its grip.
"""
import math
from contextlib import contextmanager

from mathutils import Matrix, Vector

from model_kit import FRONT, SIDE, Shape, egg, facing
from rig_kit import Biped, hump, jolt, track, turned, wave


# MARK: Shapes the kit has no word for

def rounded(points, r, steps=3):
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
    verts = [(x + egg(rx, ry, 0, a, 0, square)[0], y + egg(rx, ry, 0, a, 0, square)[1], z)
             for x, y, z, rx, ry, square in rings for a in turn]
    top = len(verts) - n
    faces, paints = [tuple(range(n))[::-1], tuple(range(top, top + n))], []
    colour = paint if callable(paint) else lambda band, degrees: paint
    paints = [colour(0, 0), colour(len(rings) - 2, 0)]
    for k in range(len(rings) - 1):
        for i in range(n):
            j = (i + 1) % n
            faces.append((k * n + i, k * n + j, k * n + n + j, k * n + n + i))
            paints.append(colour(k, (math.degrees(turn[i]) + 180 / n + 180) % 360 - 180))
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
    """A patch that hugs the front of a pod of these radii. outline: (x, z) as seen from the front."""
    k = 2 / (1 - square)

    def on(p, up):
        rx, ry, rz = (r + up for r in radii)
        return (p[0], -ry * max(0.0, 1 - abs(p[0] / rx) ** k - abs(p[1] / rz) ** k) ** (1 / k), p[1])
    outline = [Vector(p) for p in outline]
    middle, n = sum(outline, Vector((0, 0))) / len(outline), len(outline)
    verts = [on(middle.lerp(p, size), up) for size, up in ((1, -0.5), (1, lift), (0.55, lift)) for p in outline] + [on(middle, lift)]
    faces = [tuple(range(n))]
    for i in range(n):
        j = (i + 1) % n
        faces += [(i, j, n + j, n + i), (n + i, n + j, 2 * n + j, 2 * n + i), (2 * n + i, 2 * n + j, 3 * n)]
    s.solid(verts, faces, paint, bevel=0, curved=True)


@contextmanager
def limb(s, a, b, out):
    """Parts made inside run along +Z from a to b, +X on the limb's outer side (out) and -Y to its front (its top when it
    reaches forward)."""
    z = (Vector(b) - Vector(a)).normalized()
    x = (Vector(out) - z * z.dot(Vector(out))).normalized()
    y = z.cross(x)
    with s.at(*a), s.frame(x, y if y.dot(Vector((0, 1, -0.6))) > 0 else -y, z):
        yield (Vector(b) - Vector(a)).length


def joint(a, c, l1, l2, bend):
    """Where the elbow between a and c sits, pointing along bend."""
    a, way, bend = Vector(a), Vector(c) - Vector(a), Vector(bend)
    d = way.length
    if d > l1 + l2:
        raise RuntimeError(f"{d:.1f} mm is out of reach of {l1 + l2:.1f}")
    u = way / d
    side = (bend - u * bend.dot(u)).normalized()
    along = (l1 * l1 + d * d - l2 * l2) / (2 * d)
    return a + u * along + side * math.sqrt(l1 * l1 - along * along)


# MARK: Trooper

def fist(s, plate="hull"):
    """A right hand closed round an upright grip at the origin, its wrist behind it at (-1.0, 3.9, -0.6)."""
    with s.at(-1.0, 3.7, -0.6):
        s.pod(2.0, 1.9, 2.0, "dark", n=10, rings=5)
    with s.at(-1.35, 1.7, 0, yaw=10), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):  # the palm, narrowing to the knuckles
        loft(s, [(0, 0, -1.6, 1.5, 2.0, 0.45), (0, 0, 0.6, 1.75, 2.75, 0.5), (-0.1, 0, 2.6, 1.4, 2.65, 0.5)], "grey", n=8)
    for z in (1.85, 0.0, -1.85):
        s.tube([(-1.9, 0.2, z), (-1.7, -1.75, z), (0.5, -2.25, z), (1.9, -0.9, z * 0.95), (1.5, 0.5, z * 0.9)], 0.95, "dark", sides=6, smooth=1)
    s.tube([(-0.4, 2.9, 1.3), (1.5, 1.9, 2.0), (2.1, 0.1, 2.1)], 0.95, "dark", sides=6, smooth=2)
    with s.at(-2.75, 1.4, 0.2, yaw=10), s.frame((0, 1, 0), (0, 0, 1), (-1, 0, 0)):
        s.extrude(rounded([(-2.0, -2.0), (1.7, -1.5), (1.7, 1.5), (-2.0, 2.0)], 0.7, 2), 0.8, plate, top=0.82, bevel=0.3, foot=True)


def rifle(s):
    """A bullpup pulse rifle: grip at the origin, muzzle toward -Y, 22 mm long."""
    with s.at(-1.4), s.frame(*SIDE):  # the frame everything sits on
        s.extrude([(6.2, -1.2), (6.2, 2.0), (-10.5, 2.0), (-11.6, 1.3), (-11.6, -0.4), (-10.2, -1.2)], 2.8, "dark", bevel=0.35, foot=True)
    with s.at(-1.95), s.frame(*SIDE):  # receiver and stock
        s.extrude(rounded([(6.6, -2.4), (6.6, 2.9), (3.6, 3.7), (-1.6, 3.7), (-2.9, 2.4), (-2.9, -0.4), (-1.6, -1.7), (2.0, -1.7), (3.4, -2.8)], 0.5, 1),
                  3.9, "hull", bevel=0.55, segments=2, foot=True)
    with s.at(-2.2), s.frame(*SIDE):
        s.extrude([(5.2, 0.2), (5.2, 2.0), (0.4, 2.0), (-0.8, 0.2)], 4.4, "accent", bevel=0.25, foot=True)
    with s.at(-1.75), s.frame(*SIDE):  # shroud
        s.extrude(rounded([(-3.6, -1.5), (-3.6, 2.7), (-9.4, 2.7), (-10.6, 1.6), (-10.6, -0.4), (-9.6, -1.5)], 0.4, 1), 3.5, "hull", bevel=0.5, foot=True)
    for m in (1, -1):  # the cell glows through it
        for y in (-5.0, -6.9, -8.8):
            with s.at(1.7 * m, y, 0.75), s.frame((0, 1, 0), (0, 0, 1), (m, 0, 0)):
                s.extrude([(-0.35, -1.0), (0.75, -1.0), (0.35, 1.0), (-0.75, 1.0)], 0.35, "light", bevel=0, foot=True)
    with s.at(0, -11.2, 0.6, pitch=90):
        s.lathe([(1.15, 0), (1.15, 1.6), (1.75, 1.9), (1.75, 3.6), (1.35, 4.2), (1.0, 4.2), (0.9, 3.4)], 10, "grey", bevel=0.2)
        with s.at(z=3.3):
            s.prism(8, 0.95, 0.5, "light", bevel=0)
    with s.at(0, 2.4, 3.4):  # sight
        s.box(1.6, 5.4, 0.9, "dark", bevel=0.25)
        with s.at(0, -1.4, 0.5):
            s.box(2.2, 2.6, 2.0, "grey", top=(0.8, 0.8, 0, 0.1), bevel=0.4)
        with s.at(0, 0.0, 1.6), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
            s.prism(8, 0.65, 0.35, "light", bevel=0)
    with s.at(0, 3.9, -2.0, pitch=172):
        s.box(2.3, 3.0, 3.6, "accent", top=0.92, bevel=0.4)
        with s.at(z=3.1):
            s.box(2.7, 3.4, 0.9, "dark", bevel=0.3)
    for y, tilt in ((0.0, 0), (-6.6, 0)):  # grips
        with s.at(0, y, -5.9, pitch=tilt):
            s.prism(8, 1.15, 5.0, "dark", bevel=0.3, foot=True)


GRIP, FOREGRIP = Vector((0, 0, -3.6)), Vector((0, -6.6, -3.6))


def trooper():
    """The hero: a rifleman with a round helmet, a wide black visor and a pair of steady eyes."""
    s = Shape(21)
    hold = Matrix.Translation((-4.0, -10.8, 27.0)) @ turned(-22, 0, 62)      # the rifle across its chest

    with s.child("Hips", (0, 0.3, 20.0)):
        loft(s, [(0, 0.3, 15.2, 3.4, 3.0, 0.4), (0, 0.3, 17.2, 5.4, 4.2, 0.4), (0, 0.3, 20.6, 5.9, 4.5, 0.35)], "grey")
        loft(s, [(0, 0.3, 19.3, 6.6, 5.1, 0.35), (0, 0.3, 21.3, 6.4, 5.0, 0.35)], "dark", bevel=0.5)
        with s.at(0, -4.6, 18.0), s.frame(*FRONT):
            s.extrude(rounded([(-2.3, 3.6), (-2.6, 0.6), (-1.2, -2.4), (1.2, -2.4), (2.6, 0.6), (2.3, 3.6)], 0.5, 2), 1.3, "hull", bevel=0.45)
        for m in (1, -1):
            with s.at(6.6 * m, 0.4, 17.4, yaw=8 * m):
                s.box(2.3, 4.4, 4.2, "grey", top=(0.85, 0.94, 0, 0), bevel=0.55, foot=True)
                with s.at(0, 0, 2.7):
                    s.box(2.8, 4.8, 1.8, "hull", top=(0.85, 0.94, 0, 0), bevel=0.45, foot=True)
        for z, r in ((21.2, 5.0), (22.7, 5.3), (24.2, 5.7)):
            with s.at(0, 0.3, z), s.at(scale=(1, 0.8, 1)):
                s.lathe([(r - 0.5, 0), (r, 0.4), (r, 1.1), (r - 0.5, 1.5)], 14, "rubber", bevel=0)

    with s.child("Chest", (0, 0.3, 23.0)):
        loft(s, [(0, 0.4, 24.0, 5.9, 4.6, 0.35), (0, 0.4, 28.0, 7.9, 5.7, 0.35), (0, 0.4, 31.8, 7.9, 5.6, 0.35), (0, 0.4, 34.4, 5.2, 4.4, 0.3)], "dark", n=14)
        with s.at(0, 0.2, 29.2):  # breastplate, coming to a point at the belt
            shell(s, (9.0, 7.6, 7.6), 1.7, "hull", (-166, -14), lambda u: -38 + 16 * abs(u) ** 1.5, lambda u: 34 + 14 * abs(u), n=12, rings=5, square=0.3, bevel=0.5)
            shell(s, (9.0, 7.4, 7.4), 1.6, "hull", (18, 162), -34, 44, n=8, rings=3, square=0.3, bevel=0.5)
            for m in (1, -1):
                shell(s, (9.5, 8.1, 8.1), 0.9, "accent", (-90 + 22 * m, -90 + 58 * m), 14, 30, n=4, rings=2, square=0.3, bevel=0.3)
        with s.at(0, -7.0, 30.6, pitch=-14), s.frame(*FRONT):  # emblem
            s.extrude(rounded([(-2.5, 1.5), (-2.5, -0.6), (0, -2.6), (2.5, -0.6), (2.5, 1.5)], 0.5, 1), 1.1, "grey", bevel=0.35)
            with s.at(0, 0, 0.9):
                s.extrude([(-1.5, -0.9), (0, 0.4), (1.5, -0.9), (1.5, 0.1), (0, 1.4), (-1.5, 0.1)], 0.5, "light", bevel=0)
        with s.at(0, 0.4, 33.4):
            s.lathe([(5.4, 0), (5.9, 0.6), (5.7, 2.2), (4.6, 2.4), (4.4, 1.0)], 16, "grey", bevel=0.3)
        for m in (1, -1):
            with s.at(8.4 * m, 0.4, 31.0):
                s.pod(2.9, 3.1, 3.1, "dark", n=10, rings=6)

    with s.child("Head", (0, 0.4, 35.2)):
        with s.at(0, 0.4, 33.8):
            s.prism(12, 3.7, 3.0, "rubber", bevel=0)
        with s.at(0, -0.2, 42.4):
            s.pod(8.0, 8.5, 7.7, "hull", n=22, rings=12, square=0.15)
            glass = (8.55, 9.1, 7.9)
            shell(s, (8.4, 8.9, 7.8), 1.0, "dark", (-164, -16), lambda u: -30 + 6 * abs(u) ** 2, lambda u: 27 + 7 * abs(u) ** 1.5, n=14, rings=6, square=0.15)
            shell(s, glass, 0.9, "glass", (-160, -20), lambda u: -26 + 6 * abs(u) ** 2, lambda u: 22 + 7 * abs(u) ** 1.5, n=14, rings=6, square=0.15)
            # Brow, chin guard, and the stripe over the crown.
            shell(s, (8.9, 9.5, 8.3), 1.5, "hull", (-168, -12), lambda u: 24 + 7 * abs(u) ** 1.5, lambda u: 40 + 4 * abs(u), n=14, rings=2, square=0.15, bevel=0.5)
            shell(s, (8.7, 9.6, 8.4), 1.6, "grey", (-142, -38), -56, lambda u: -31 + 6 * abs(u) ** 2, n=10, rings=2, square=0.15, bevel=0.5)
            with s.at(roll=-90):
                s.plate(8.6, 9.4, 8.9, 1.6, "accent", across=(-62, 112), up=(-13, 13), n=14, rings=2, square=0.15, bevel=0.5)
            for m in (1, -1):
                with s.at(7.6 * m, 1.0, -0.6, roll=90 * m):
                    s.prism(12, 3.0, 1.5, "grey", bevel=0.4)
                    with s.at(z=1.2):
                        s.prism(12, 2.1, 1.0, "accent" if m < 0 else "hull", bevel=0.35)
            with s.at(8.9, 1.6, 0.0, pitch=-24), s.frame(*SIDE):  # antenna fin
                s.extrude([(-1.1, 0), (1.6, 0), (1.9, 7.6), (0.8, 10.4), (0.0, 8.4)], 0.9, "grey", bevel=0.3, foot=True)
    with s.child("Eyes", (0, -8.6, 42.0)):
        with s.at(0, -0.2, 42.4):
            for m in (1, -1):
                eye = rounded([(m * x, z) for x, z in ((1.5, -2.7), (4.7, -2.7), (4.9, 1.9), (1.5, 0.7))], 1.3, 3)
                decal(s, glass, eye, "light", square=0.15)

    # Arms: they reach for the rifle, so each is its own shape.
    turn = hold.to_3x3()
    wrists = {"R": hold @ (GRIP + Vector((-1.0, 3.9, -0.6))), "L": hold @ (FOREGRIP + Vector((3.9, 0.9, -0.6)))}
    elbows = {}
    for side, m in (("L", 1), ("R", -1)):
        shoulder = Vector((9.9 * m, 0.4, 31.0))
        elbow = elbows[side] = joint(shoulder, wrists[side], 8.4, 8.8, (0.75 * m, 0.7, -0.6))
        with s.child(f"Arm{side}", shoulder):
            with limb(s, shoulder, elbow, (m, 0, 0)) as l:
                loft(s, [(0, 0, -1.0, 2.3, 2.4, 0.2), (0, 0, 2.5, 2.7, 2.8, 0.25), (0, 0, l, 2.2, 2.3, 0.2)], "dark", n=10)
        with s.child(f"Forearm{side}", elbow):
            with s.at(*elbow):
                s.pod(2.5, 2.5, 2.5, "rubber", n=10, rings=6)
            with limb(s, elbow, wrists[side], (m, 0, 0)) as l:
                loft(s, [(0, 0, 0.6, 2.7, 2.7, 0.3), (0.2, 0, 2.4, 3.4, 3.3, 0.35), (0.1, 0, 5.4, 3.2, 3.1, 0.35), (0, 0, l - 1.4, 2.6, 2.6, 0.3)], "hull", n=12, bevel=0.5)
                loft(s, [(0, 0, l - 2.2, 2.9, 2.9, 0.3), (0, 0, l - 0.6, 2.7, 2.7, 0.3)], "grey", n=12)
                with s.at(3.2, 0, 1.6), s.frame((0, -1, 0), (0, 0, 1), (1, 0, 0)):
                    s.extrude(rounded([(-1.1, 0), (1.1, 0), (0.8, 4.2), (-0.8, 4.2)], 0.4, 1), 0.9, "accent", top=0.85, bevel=0.3, foot=True)
        with s.child(f"Pad{side}", shoulder):
            with s.at(10.4 * m, 0.4, 31.6, roll=16 * m), s.at(scale=(m, 1, 1)):
                s.pod(5.1, 5.6, 5.2, ["grey", "hull", "hull", "hull", "hull"], n=16, rings=5, square=0.25, low=-24, bevel=0.6)
                shell(s, (5.6, 6.1, 5.7), 1.1, "accent", (-40, 40), 6, 50, n=6, rings=3, square=0.25, bevel=0.35)
    with s.child("HandR", wrists["R"]), s.at(*hold.translation), s.at(yaw=62, pitch=-22), s.at(*GRIP):
        fist(s)
    with s.child("HandL", wrists["L"]), s.at(*hold.translation), s.at(yaw=62, pitch=-22), s.at(*FOREGRIP), s.at(yaw=62), s.at(scale=(-1, 1, 1)):
        fist(s)
    with s.child("Gun", hold.translation), s.at(*hold.translation), s.at(yaw=62, pitch=-22):
        rifle(s)

    with s.child("Pack", (0, 6.4, 29.0)):
        loft(s, [(0, 8.0, 23.6, 3.8, 2.4, 0.5), (0, 8.4, 25.0, 4.6, 3.2, 0.5), (0, 8.4, 32.4, 4.6, 3.2, 0.5), (0, 8.0, 34.0, 3.8, 2.4, 0.5)], "grey", bevel=0.5)
        with s.at(0, 11.2, 26.0), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
            s.extrude(rounded([(-1.6, 0), (1.6, 0), (1.6, 6.0), (-1.6, 6.0)], 0.4, 1), 0.9, "dark", bevel=0.3, foot=True)
            for i in range(3):
                with s.at(0, 0.7 + 1.65 * i, 0.7):
                    s.extrude([(-0.9, 0), (0.9, 0), (0.9, 1.2), (-0.9, 1.2)], 0.45, "light", bevel=0, foot=True)
        for m in (1, -1):
            with s.at(5.0 * m, 8.8, 25.0, roll=-7 * m, pitch=3):
                s.lathe([(2.5, 0), (2.95, 0.8), (2.95, 7.6)], 12, "hull", bevel=0.4)
                s.lathe([(3.1, 7.2), (3.1, 8.6), (2.2, 10.4), (0.0, 11.2)], 12, "accent", bevel=0.3)
                with s.at(z=-4.0):
                    s.lathe([(2.6, 0), (2.7, 0.6), (1.7, 3.4), (1.9, 4.4)], 12, "dark", bevel=0.25)
                    with s.at(z=-0.05):
                        s.prism(12, 1.9, 0.4, "light", bevel=0)

    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Thigh{side}", (4.0 * m, 0.2, 18.0)), s.at(scale=(m, 1, 1)):
            with limb(s, (4.0, 0.2, 18.0), (5.3, -0.8, 11.0), (1, 0, 0)) as l:
                loft(s, [(0, 0, -1.4, 3.2, 3.4, 0.2), (0, 0, 1.6, 3.6, 3.8, 0.25), (0, 0, l, 2.8, 3.0, 0.2)], "dark", n=12)
                loft(s, [(0.7, -0.6, 0.8, 3.7, 3.9, 0.35), (0.6, -0.6, 4.6, 3.3, 3.5, 0.35)], "grey", n=12, bevel=0.5)
        with s.child(f"Shin{side}", (5.3 * m, -0.8, 11.0)), s.at(scale=(m, 1, 1)):
            with s.at(5.3, -0.8, 11.0):
                s.pod(2.8, 2.9, 2.8, "rubber", n=10, rings=6)
            loft(s, [(5.9, 0.8, 4.6, 3.2, 3.4, 0.3), (5.7, 0.4, 7.6, 3.6, 3.8, 0.35), (5.4, -0.2, 10.0, 3.2, 3.4, 0.3)], "hull", n=12, bevel=0.5)
            with s.at(5.35, -3.6, 11.0, pitch=8):
                s.pod(2.5, 1.7, 2.7, "accent", n=12, rings=6, square=0.35)
        with s.child(f"Foot{side}", (5.9 * m, 0.8, 4.2)), s.at(scale=(m, 1, 1)):
            s.extrude(rounded([(2.9, 4.6), (2.6, -4.2), (3.6, -7.2), (8.4, -7.2), (9.6, -4.0), (9.0, 4.6)], 1.8, 3), 1.5, "dark", bevel=0.4)
            loft(s, [(6.0, -1.2, 1.3, 3.3, 5.7, 0.35), (6.0, -1.0, 3.0, 3.2, 5.2, 0.35), (5.95, 0.4, 4.6, 3.0, 3.8, 0.3), (5.9, 0.9, 6.0, 3.1, 3.2, 0.25)],
                 lambda band, degrees: "hull" if abs(degrees + 90) < 62 and band < 2 else "grey", n=14, bevel=0.45)

    parents = {"Chest": "Hips", "Head": "Chest", "Eyes": "Head", "Gun": "Chest", "Pack": "Chest", "ThighL": "Hips", "ThighR": "Hips"}
    for side in "LR":
        parents |= {f"Arm{side}": "Chest", f"Pad{side}": "Chest", f"Forearm{side}": f"Arm{side}", f"Hand{side}": f"Forearm{side}",
                    f"Shin{side}": f"Thigh{side}", f"Foot{side}": f"Shin{side}"}

    def clips(bones):
        b = Biped(bones, hands={"L": wrists["L"], "R": wrists["R"]}, gun="Gun", grips={k: tuple(v) for k, v in wrists.items()},
                  elbows=(0.75, 0.7, -0.6), crouch=1.2, lean=3, stride=9, toe=8, heel=3.8)
        return b.clips(attack=(0.85, lambda p, t: b.fire(p, t, rounds=1)))

    return s, parents, clips, dict(texture=512, ao=7.0, roughness=0.4, metallic=0.25)


ROBOTS = {"Trooper": trooper}
