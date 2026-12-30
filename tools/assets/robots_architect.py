"""The second boss: the Architect. (See rig_kit.py for what a robot's function returns; the helpers are robots_heavy.py's.)

A pair of drafting compasses come to life. Its legs are a real compass: they only turn about the hinge between them, so the hips
are wherever the two needles and the hinge put them (stride() below), and it's posed by saying where those three are.
"""
import math

import model_kit
from mathutils import Matrix, Vector
from model_kit import FRONT, Shape
from rig_kit import LOOPS, hump, smooth, track, turned, wave
from robots_heavy import OCTAGON, SIDES, Trail, add, aimed, curve, horn, loft, place, play, ring, shell, trim

# Gold that's baked into the paint. On a robot the game takes the kit's flat gold for an accent, and gives it the side's colour.
if "brass" not in model_kit.PAINT:
    model_kit.PAINT["brass"] = ((0.58, 0.335, 0.07), 0.85)
    model_kit.PAINTS.append("brass")

# Its joints at rest (mm); the ones on its sides are its left ones.
HINGE, KNEE, NEEDLE = Vector((0, 0, 33.0)), Vector((4.12, 0, 16.8)), Vector((8.4, 0, 0))
WAIST = Vector((0, 0.2, 38.8))
SHOULDER, ELBOW, WRIST = Vector((7.3, 0.4, 48.6)), Vector((12.36, 1.48, 41.19)), Vector((13.56, -1.72, 33.59))
ROOT, CROOK, GRIP = Vector((7.4, 6.0, 46.0)), Vector((18.0, 7.6, 67.0)), Vector((19.4, -8.8, 47.6))
AIM, TORCH = Vector((-0.04, -0.36, -0.93)).normalized(), 11.6  # which way a torch points at rest, and how long it is
TIP = GRIP + AIM * TORCH
LENS, RIM = Vector((1.55, -5.3, 57.2)), Vector((4.9, -7.2, 56.0))  # the monocle, and where a hand takes hold of it
HALO, CORNER = Vector((0, 4.8, 57.4)), Vector((-9.0, 4.4, 66.6))  # the same for the protractor, once that has come off


def form(rows, pieces=3):
    """A body drawn in level slices, bottom to top: (z, half its width, front, back, how square, where its middle is in y). Gives a
    function for a point on its skin: longitude (degrees; -90 is the front), height, and how far proud of it."""
    fine = curve(rows, pieces)

    def at(a, z, out=0.0):
        z = min(max(z, fine[0][0]), fine[-1][0])
        i = next(i for i in range(len(fine) - 1) if z <= fine[i + 1][0] + 1e-6)
        k = (z - fine[i][0]) / (fine[i + 1][0] - fine[i][0])
        _, w, f, b, square, y = (p + (q - p) * k for p, q in zip(fine[i], fine[i + 1]))
        c, d = (math.copysign(abs(v) ** (1 - square), v) for v in (math.cos(math.radians(a)), math.sin(math.radians(a))))
        return ((w + out) * c, y + ((b if d > 0 else f) + out) * d, z)
    return at


def slices(at, zs, n, out=0.0, turn=0.0):
    return [[at(360 * i / n + turn, z, out) for i in range(n)] for z in zs]


def taper(s, sizes, paint, **kw):
    """An eight-sided beam up Z: (z, half its width, half its depth)."""
    loft(s, [[(x * w, y * d, z) for x, y in OCTAGON] for z, w, d in sizes], paint, **kw)


def architect():
    """A tall thin know-it-all in a tailored coat: a protractor for a halo, a monocle, and on its back a mantis's arms that weld."""
    s = Shape(47)

    # The hinge: a brass drum the legs turn on, worn like a belt buckle.
    with s.child("Hips", HINGE), s.at(*HINGE), s.frame(*FRONT):
        s.lathe([(4.8, -4.0), (4.8, 3.5), (4.5, 4.1), (3.7, 4.3), (3.4, 3.7), (2.2, 3.7), (2.0, 4.7), (1.5, 5.0), (0, 5.0)], 20,
                ["dark", "brass", "brass", "brass", "dark", "dark", "steel", "steel"], bevel=0)
        with s.at(z=5.0, yaw=38):
            s.box(2.6, 0.6, 0.25, "dark", bevel=0)

    # Legs: a ring round the drum, a fluted beam, and a needle.
    for side, m in SIDES:
        with s.child(f"Thigh{side}", HINGE), s.at(scale=(m, 1, 1)):
            with s.at(*HINGE), s.frame(*FRONT), s.at(z=0.1 if m > 0 else -2.9):
                s.ring(20, 4.7, 5.9, 2.8, "dark", bevel=0)
            with aimed(s, HINGE, KNEE):
                taper(s, ((4.4, 2.5, 1.8), (7.2, 2.0, 1.7), (16.0, 1.5, 1.45)), "dark", bevel=0.3)
                with s.at(0, -1.55, 7.6, pitch=1.4), s.frame(*FRONT):
                    s.extrude([(-0.9, -1.4), (0.9, -1.4), (0.6, 6.4), (-0.6, 6.4)], 0.5, "accent", bevel=0)
                    for k in range(6):  # marked off like a ruler
                        y, w = 1.05 * k - 0.35, 0.85 - 0.04 * k
                        s.extrude([(w - 0.7 + 0.35 * (k % 2), y), (w, y), (w, y + 0.24), (w - 0.7 + 0.35 * (k % 2), y + 0.24)], 0.62, "dark", bevel=0, foot=True)
        with s.child(f"Shin{side}", (KNEE.x * m, KNEE.y, KNEE.z)), s.at(scale=(m, 1, 1)):
            with s.at(*KNEE), s.frame(*FRONT), s.at(z=-1.9):
                s.lathe([(1.8, 0), (2.0, 0.4), (2.0, 3.4), (1.8, 3.8), (1.05, 3.8), (0.95, 4.3), (0, 4.3)], 12, ["steel"] * 4 + ["brass"] * 2, bevel=0)
            with aimed(s, KNEE, NEEDLE):
                taper(s, ((0.6, 1.35, 1.3), (3.0, 1.7, 1.55), (7.4, 1.25, 1.2)), "dark", bevel=0.25)
                s.lathe([(1.3, 6.7), (1.6, 7.1), (1.6, 8.2), (1.2, 8.6), (0.95, 8.7), (0.8, 11.2), (0, (NEEDLE - KNEE).length)], 10,
                        ["brass"] * 3 + ["steel"] * 3, bevel=0)

    # The coat, open to the waist.
    coat = form([(38.6, 3.4, 3.1, 3.1, 0.15, 0.2), (41.0, 3.9, 3.7, 3.5, 0.18, 0.1), (44.2, 5.5, 4.9, 4.4, 0.22, 0.0), (47.2, 6.8, 5.4, 4.8, 0.25, 0.0),
                 (49.6, 6.6, 4.5, 4.7, 0.25, 0.2), (51.3, 4.4, 2.9, 3.6, 0.2, 0.4)])

    def opening(z):
        """Half of how far it's open in front (degrees)."""
        return track(z, (39.8, 3, "linear"), (44.2, 15, "linear"), (47.2, 27, "linear"), (49.6, 38, "linear"), (51.3, 52, "linear"))

    with s.child("Chest", WAIST):
        with s.at(0, 0.2, 0):
            s.lathe([(2.6, 36.0), (3.2, 37.0), (2.6, 37.8), (3.2, 38.8), (2.8, 39.8)], 12, "rubber", bevel=0)
        loft(s, slices(coat, [39.2, 41.0, 44.2, 47.2, 49.6, 51.2], 14, -0.8), "dark", bevel=0, curved=True, sharp=50)
        shell(s, [[coat(-90 + opening(z) + (360 - 2 * opening(z)) * i / 16, z, 0.3) for i in range(17)] for z in (38.6, 40.4, 42.8, 45.4, 47.4, 48.2, 50.0, 51.3)], 1.0,
              "hull", inside=(0, 0.2, None), bevel=0.3)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):  # peaked lapels
                shell(s, [[coat(-90 + opening(z) - 1.5 + (w + 1.5) * k, z, 1.0) for k in (0, 0.5, 1)]
                          for z, w in ((40.4, 5), (42.8, 14), (45.4, 25), (47.4, 35), (48.2, 23), (50.0, 17))], 0.9, "accent", inside=(0, 0.2, None), bevel=0.2)
        for z in (41.4, 43.4, 45.4):
            with s.at(*coat(-90, z, -0.8)), s.frame(*FRONT):
                s.lathe([(0.62, -0.2), (0.62, 0.35), (0.35, 0.55), (0, 0.55)], 8, "brass", bevel=0)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)):  # shoulders cut to a point
                shell(s, [[(3.4, -2.4, 50.5), (3.4, 0.4, 51.5), (3.4, 3.4, 50.6)], [(7.2, -3.0, 49.9), (7.2, 0.4, 51.6), (7.2, 3.8, 50.0)], [(10.6, -1.0, 51.1), (11.6, 0.5, 52.9), (10.6, 2.2, 51.2)]],
                      0.8, "hull", inside=(6, 0.4, 47), fine=(2, 2), lining="dark", edge="brass", bevel=0.2)
        # A collar that stands up behind the head.
        around = [math.radians(a) for a in (-38, -8, 26, 58, 90, 122, 154, 188, 218)]
        shell(s, [[(3.3 * math.cos(a), 0.4 + 3.1 * math.sin(a), 50.6) for a in around],
                  [(4.6 * math.cos(a), 0.7 + 4.3 * math.sin(a), 54.6 - 2.4 * (abs(math.degrees(a) - 90) / 128) ** 2) for a in around]],
              0.8, "hull", inside=(0, 0.4, None), lining="dark", edge="brass", bevel=0.25)
        s.tube([(0, 0.5, 50.4), (0, 0.1, 53.8)], 1.7, "rubber", sides=8, smooth=1)
        # The tube across its back that the booms hang on.
        with s.at(-6.2, 6.0, 46.0, roll=90):
            s.lathe([(1.7, 0), (2.2, 0.5), (2.2, 2.0), (1.8, 2.4), (1.8, 10.0), (2.2, 10.4), (2.2, 11.9), (1.7, 12.4)], 10, ["brass"] * 3 + ["dark"] + ["brass"] * 3, bevel=0)
        with s.at(0, 4.6, 43.4):
            s.box(6.0, 3.0, 5.0, "dark", bevel=0.5, foot=True)
        for low, high, z in ((90, 90, 51.2), (66, 38, 49.4), (114, 142, 49.4)):  # its seams
            s.tube([coat(low + (high - low) * k, 39.4 + (z - 39.4) * k, 0.32) for k in (0, 0.25, 0.5, 0.75, 0.9, 1)], 0.16, "dark", sides=4, smooth=1)
        for a in (62, 118):
            with s.at(*coat(a, 40.9, 0.2)), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
                s.lathe([(0.75, -0.2), (0.75, 0.35), (0.4, 0.6), (0, 0.6)], 8, "brass", bevel=0)

    # Two stiff coat tails, open like a swallow's.
    for side, m in SIDES:
        with s.child(f"Tail{side}", (3.0 * m, 3.6, 39.4)), s.at(scale=(m, 1, 1)):
            shell(s, [[coat(a, 39.6, 0.75) for a in (6, 34, 61, 88)],
                      [(6.4, 2.9, 33.8), (5.4, 5.2, 33.5), (3.3, 6.8, 33.3), (0.9, 7.4, 33.2)],
                      [(6.9, 5.6, 27.8), (6.0, 7.8, 27.2), (4.4, 9.1, 27.0), (2.4, 9.4, 27.6)],
                      [(7.0, 9.0, 22.2), (6.7, 10.4, 18.6), (5.9, 11.0, 19.2), (4.4, 11.2, 23.6)]],
                  0.9, lambda r, c: "accent" if r > 0.84 else "hull", inside=(0, 0, None), fine=(2, 1), lining="dark", bevel=0.25)

    # The head: a high forehead, a pointed chin, and a shield of black glass for a face.
    skull = form([(52.2, 0.9, 4.7, 0.6, 0.0, -0.4), (53.6, 2.1, 4.7, 2.4, 0.1, -0.4), (56.0, 3.5, 4.6, 3.9, 0.15, -0.2), (58.4, 4.0, 4.4, 4.4, 0.15, 0.0),
                  (60.6, 3.6, 3.7, 4.0, 0.1, 0.2), (62.2, 1.6, 1.6, 1.9, 0.0, 0.4)])
    with s.child("Head", (0, 0.2, 53.4)):
        loft(s, slices(skull, [52.2, 53.6, 55.6, 57.6, 59.3, 60.6, 61.6, 62.2], 20, turn=9), "hull", bevel=0, curved=True, sharp=50)
        shell(s, [[skull(-90 + a * k, z, 0.4) for k in (-1, -0.6, -0.2, 0.2, 0.6, 1)] for z, a in ((60.9, 26), (59.6, 43), (57.4, 50), (55.2, 48), (53.4, 34))],
              0.8, "glass", inside=(0, 0, 57), bevel=0.15)
        horn(s, [(0, -4.6, 53.4, 1.9, 1.3), (0, -5.4, 52.1, 1.3, 1.0), (0, -6.1, 50.5, 0.3, 0.4)], "steel", bevel=0.2)
        horn(s, [(0, -3.6, 61.4, 0.9, 0.7), (0, -0.8, 63.0, 1.1, 0.9), (0, 2.6, 62.4, 1.0, 0.8), (0, 4.6, 59.6, 0.5, 0.6)], "accent", bevel=0.15)
        # A monocle, and beside it a slit under a raised eyebrow.
        with s.at(*LENS, yaw=8), s.frame(*FRONT):
            s.lathe([(2.4, -1.4), (2.6, -0.2), (2.6, 0.6), (2.3, 1.0), (1.95, 1.0), (1.85, 0.2), (0, 0.2)], 18, ["brass"] * 4 + ["rubber"] * 2, bevel=0)
        with s.at(-2.0, -4.95, 57.2, yaw=-14), s.frame(*FRONT):
            s.extrude([(-1.35, 0.0), (1.0, -0.42), (1.1, 0.12), (-1.35, 0.72)], 0.6, "light", bevel=0, foot=True)
        horn(s, [(-0.35, -5.3, 58.5, 0.55, 1.0), (-1.7, -5.3, 60.0, 0.95, 1.1), (-3.3, -4.2, 59.4, 0.5, 0.9)], "hull", across=(0, 0, 1), bevel=0.15)
        for _, m in SIDES:
            with s.at(scale=(m, 1, 1)), s.at(3.3, 0.6, 57.0, pitch=90, yaw=90):
                s.lathe([(1.5, 0), (1.4, 1.2), (0.85, 1.3), (0.7, 1.0), (0, 1.0)], 9, ["brass"] * 2 + ["dark"] * 2, bevel=0)
        s.tube([(4.0, -5.4, 56.1), (4.9, -4.5, 54.3), (5.2, -2.5, 53.8), (5.0, -0.6, 55.2), (4.6, 0.4, 56.4)], 0.28, "brass", sides=4, smooth=2)
        # A pencil behind its ear.
        with aimed(s, (-4.5, 4.4, 57.6), (-5.4, -6.6, 60.4)):
            s.lathe([(0.8, 0), (0.8, 1.1), (0.85, 1.1), (0.85, 2.1), (0.8, 2.1), (0.8, 9.0), (0.3, 10.9), (0, 11.7)], 6,
                    ["accent", "steel", "steel", "steel", "hazard", "hull", "dark"], bevel=0, curved=False)
    with s.child("Lens", LENS), s.at(*LENS, yaw=8), s.frame(*FRONT):
        s.lathe([(1.6, 0.2), (1.55, 0.6), (0.95, 0.95), (0, 1.05)], 16, "light", bevel=0)

    # The halo: a protractor, lit marks on a dark band between two steel rims.
    band = [(7.2, 0), (10.4, 0), (10.4, 1.2), (9.8, 1.2), (9.6, 0.8), (8.0, 0.8), (7.8, 1.2), (7.2, 1.2)]
    with s.child("Halo", HALO), s.at(*HALO, pitch=-12), s.frame(*FRONT):
        loft(s, [[(r * math.cos(math.radians(a)), r * math.sin(math.radians(a)), z) for r, z in band] for a in (-6 + 8 * k for k in range(25))],
             lambda k, i: "dark" if i in (0, 3, 4, 5) else "steel", bevel=0, curved=True, sharp=50)
        with s.at(z=-0.15):
            s.extrude([(-10.6, -1.9), (10.6, -1.9), (10.6, -0.5), (-10.6, -0.5)], 1.6, "steel", bevel=0.2, foot=True)
        for k in range(13):
            with s.at(yaw=15 * k, z=0.4):
                reach = 1.5 if k % 3 == 0 else 0.9
                s.extrude([(9.6 - reach, -0.24), (9.6, -0.24), (9.6, 0.24), (9.6 - reach, 0.24)], 0.65, "light", bevel=0, foot=True)

    # Its own two arms, slim, in white gloves.
    for side, m in SIDES:
        with s.child(f"Arm{side}", (SHOULDER.x * m, SHOULDER.y, SHOULDER.z)), s.at(scale=(m, 1, 1)), aimed(s, SHOULDER, ELBOW):
            taper(s, ((-2.0, 0.9, 1.0), (-1.2, 1.9, 2.0), (0.4, 2.3, 2.5), (3.6, 1.95, 2.1), (8.4, 1.45, 1.5)), "hull", bevel=0, curved=True, sharp=50)
        with s.child(f"Forearm{side}", (ELBOW.x * m, ELBOW.y, ELBOW.z)), s.at(scale=(m, 1, 1)):
            with s.at(*ELBOW):
                s.pod(1.65, 1.65, 1.65, "dark", n=8, rings=4, bevel=0)
            with aimed(s, ELBOW, WRIST):
                taper(s, ((0.9, 1.35, 1.35), (5.0, 1.75, 1.75), (6.4, 1.95, 1.95)), "hull", bevel=0.3)
                with s.at(z=6.2):
                    s.prism(10, 2.15, 1.3, "accent", bevel=0.2, foot=True)
        with s.child(f"Hand{side}", (WRIST.x * m, WRIST.y, WRIST.z)), s.at(scale=(m, 1, 1)), aimed(s, WRIST, WRIST + (WRIST - ELBOW)):
            s.prism(8, 1.1, 1.6, "dark", bevel=0)
            with s.at(0, 0, 0.8):
                s.box(1.3, 2.8, 2.4, "hull", bevel=0.35, foot=True)
            for y in (-1.0, 0, 1.0):
                horn(s, [(0, y, 3.0, 1.0, 0.95), (0.1, y * 1.1, 4.8, 0.95, 0.9), (0.35, y * 1.15, 6.6, 0.6, 0.6)], "hull", across=(0, 1, 0), bevel=0, pieces=1)
            horn(s, [(0, -1.3, 1.4, 1.0, 1.0), (0.2, -2.6, 2.6, 0.95, 0.9), (0.3, -3.0, 4.0, 0.6, 0.6)], "hull", across=(1, 0, 0), bevel=0, pieces=1)

    # Two folding booms on its back: a crane's lattice up to the crook, a jib down to the torch.
    flat = (CROOK - ROOT).cross(GRIP - CROOK).normalized()  # square to the plane one folds in

    def drum(at, r, wide, capped=False):
        """A joint: a dark wheel with steel rims and a brass cap, or one on both sides."""
        end = [(r * 0.8, wide), (r * 0.45, wide), (r * 0.4, wide + 0.35)]
        with aimed(s, at - flat * wide / 2, at + flat * wide / 2):
            s.lathe(([(a, wide - z) for a, z in end[:0:-1]] if capped else []) + [(r * 0.8, 0), (r, 0.4), (r, wide - 0.4)] + end + [(0, wide + 0.35)], 12,
                    (["brass", "dark"] if capped else []) + ["steel", "dark", "steel", "dark", "brass", "brass"], bevel=0)

    def truss(a, b, wide, narrow, bays):
        """One rail over two, and zigzags between them."""
        up = flat.cross((b - a).normalized())
        rail = [(a + (up * u + flat * v) * wide, b + (up * u + flat * v) * narrow) for u, v in ((0.42, 0), (-0.36, 0.5), (-0.36, -0.5))]
        for (p, q), colour, w in zip(rail, ("accent", "steel", "steel"), (1.7, 1.15, 1.15)):
            s.bar(p, q, w, 1.15, colour, up=tuple(up), sink=0.55, bevel=0.2)
        for one, other, out in ((0, 1, flat), (0, 2, -flat), (1, 2, -up)):
            pair = rail[one], rail[other]
            for i in range(bays * 2):
                p, q = pair[i % 2], pair[(i + 1) % 2]
                s.bar(p[0].lerp(p[1], (i + 0.2) / (bays * 2)), q[0].lerp(q[1], (i + 0.8) / (bays * 2)), 0.75, 0.75, "dark", up=tuple(out), sink=0.4, bevel=0)
    for side, m in SIDES:
        with s.child(f"Boom{side}", (ROOT.x * m, ROOT.y, ROOT.z)), s.at(scale=(m, 1, 1)):
            drum(ROOT, 2.9, 3.4)
            truss(ROOT.lerp(CROOK, 0.08), CROOK.lerp(ROOT, 0.05), 4.6, 2.8, 3)
        with s.child(f"Jib{side}", (CROOK.x * m, CROOK.y, CROOK.z)), s.at(scale=(m, 1, 1)):
            drum(CROOK, 2.6, 3.0, capped=True)
            along = (GRIP - CROOK).normalized()
            up = flat.cross(along)  # towards the body

            def on(z, rise, across=0.0):
                return CROOK + along * z + up * rise + flat * across
            horn(s, [(*on(1.2, 0.0), 2.0, 3.0), (*on(5.5, 0.5), 2.7, 4.0), (*on(14.0, 0.3), 2.3, 3.1), (*on(24.6, 0.0), 1.8, 2.2)], "dark", across=tuple(flat), bevel=0.35,
                 inlay=("accent", 0.16, 0.72, 0.5, 1 if flat.cross(along).dot(along.cross(flat)) < 0 else -1))
            s.tube([on(2.0, -1.4, 1.0), on(6.0, -2.3, 1.3), on(14.0, -1.7, 1.2), on(22.0, -1.3, 1.0), on(25.0, 0.0, 0.8)], 0.55, "copper", sides=5, smooth=2)
        with s.child(f"Torch{side}", (GRIP.x * m, GRIP.y, GRIP.z)), s.at(scale=(m, 1, 1)):
            drum(GRIP, 1.8, 2.8)
            with aimed(s, GRIP, TIP):
                s.lathe([(1.3, 0.6), (1.8, 1.6), (1.8, 3.6), (2.6, 3.8), (2.85, 4.4), (2.85, 5.5), (2.4, 6.0), (1.9, 6.0), (1.5, 8.2), (1.25, 8.8), (1.0, 8.8), (0.85, 10.0), (0, TORCH)], 12,
                        ["dark"] * 2 + ["brass"] * 5 + ["steel"] * 3 + ["light"] * 2, bevel=0)

    parents = {"Chest": "Hips", "Head": "Chest", "Lens": "Head", "Halo": "Chest"}
    for side, _ in SIDES:
        for bone, up in (("Thigh", "Hips"), ("Shin", "Thigh"), ("Tail", "Chest"), ("Arm", "Chest"), ("Forearm", "Arm"), ("Hand", "Forearm"), ("Boom", "Chest"), ("Jib", "Boom"), ("Torch", "Jib")):
            parents[bone + side] = up if up in ("Hips", "Chest") else up + side
    trim(s)

    def left(v, m):
        """A point on its left, or the same on its right."""
        return Vector((v[0] * m, v[1], v[2]))

    def clips(bones):
        l1, l2 = (KNEE - HINGE).length, (NEEDLE - KNEE).length
        bent = [math.atan2(b.x - a.x, a.z - b.z) for a, b in ((HINGE, KNEE), (KNEE, NEEDLE))]  # how far out each half of a leg leans at rest

        def stride(p, c):
            """The compass: the hips from the hinge and the two needles, then each leg folded in the plane those make."""
            hinge = Vector(c["hinge"])
            legs = {side: (Vector(c["pin" + side]) - hinge) for side, _ in SIDES}
            a, b = legs["L"].normalized(), legs["R"].normalized()
            back = a.cross(b)
            shut = smooth((0.24 - back.length) / 0.12)  # legs together: only this says which way it faces
            back = back.normalized().lerp(Vector((0, 1, 0)), shut).normalized()
            up = Vector((0, 0, 0.25)) - a - b
            up = (up - back * up.dot(back)).normalized()
            hips = Matrix.Translation(hinge) @ Matrix((back.cross(up), back, up)).transposed().to_4x4() @ Matrix.Translation(-HINGE)
            place(p, "Hips", hips)
            home = hips.inverted().to_3x3()
            for side, m in SIDES:
                v = home @ legs[side]
                d = min(max(math.hypot(v.x, v.z), abs(l1 - l2) + 0.1), (l1 + l2) * 0.99999)
                way = math.atan2(v.x * m, -v.z)
                thigh = way + math.acos(max(-1.0, min(1.0, (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d))))  # knees out
                shin = math.atan2(d * math.sin(way) - l1 * math.sin(thigh), d * math.cos(way) - l1 * math.cos(thigh))
                p.turn("Thigh" + side, roll=-math.degrees(thigh - bent[0]) * m)
                p.turn("Shin" + side, roll=-math.degrees(shin - thigh - bent[1] + bent[0]) * m)

        def act(p, c):
            """hinge, pin: the compass. chest: which way it's turned. hand: on the chest (x outward); grip: how far it has gone to RIM or CORNER.
            tip, aim: a torch's tip and the way it points (x outward); hang: carried by the chest (1) or where the world is (0). bow: which way its
            crook points. fallen: the halo on its own, where and turned how, and how far it has come off."""
            stride(p, c)
            chest = Matrix.Translation(p.world("Hips") @ WAIST) @ turned(*c["chest"]) @ Matrix.Translation(-WAIST)
            spin, frame = chest.to_quaternion(), chest.to_3x3()
            place(p, "Chest", chest)
            p.turn("Head", *c["head"])
            p.grow("Lens", c["lens"], 1, c["lens"])
            p.turn("Halo", roll=c["halo"])
            if c["fallen"][6] > 0:
                x, y, z, pitch, roll, yaw, k = c["fallen"]
                on = chest @ HALO
                q = spin.slerp(turned(pitch, roll, yaw).to_quaternion(), k)
                place(p, "Halo", Matrix.Translation(on.lerp(Vector((x, y, z)), k)) @ q.to_matrix().to_4x4() @ Matrix.Translation(-HALO))
            points = {}
            for side, m in SIDES:
                hold = p.world("Halo") @ left(CORNER, m) if c["fallen"][6] > 0 else p.world("Head") @ left(RIM, m)
                hand = (chest @ left(c["hand" + side], m)).lerp(hold, c["grip" + side])
                p.reach("Arm" + side, "Forearm" + side, "Hand" + side, tuple(hand), bend=frame @ left(c["elbow" + side], m))
                tip, aim, hang = left(c["tip" + side], m), left(c["aim" + side], m), c["hang" + side]
                points[side] = aim.lerp(frame @ aim, hang).normalized()
                p.reach("Boom" + side, "Jib" + side, "Torch" + side, tuple(tip.lerp(chest @ tip, hang) - points[side] * TORCH), bend=frame @ left(c["bow" + side], m))
            p.solve()
            for side, m in SIDES:
                rest, jib = left(GRIP, m), p.world("Jib" + side)
                q = jib.to_quaternion()
                q = (q @ left(AIM, m)).rotation_difference(points[side]) @ q
                place(p, "Torch" + side, Matrix.Translation(jib @ rest) @ q.to_matrix().to_4x4() @ Matrix.Translation(-rest))
                rest = left(WRIST, m)
                pitch, roll, yaw = c["palm" + side]
                q = spin @ turned(pitch, roll * m, yaw * m).to_quaternion()
                place(p, "Hand" + side, Matrix.Translation(p.world("Forearm" + side) @ rest) @ q.to_matrix().to_4x4() @ Matrix.Translation(-rest))

        def both(**channels):
            return {k + side: v for k, v in channels.items() for side, _ in SIDES}

        # Where it stands: weight on its right needle, hands behind its back, chin up, looking down at you.
        behind = dict(hand=(1.3, 7.9, 40.4), elbow=(1, 0.5, -0.4), palm=(60, 0, 80), grip=0.0)
        side_of, front_of = (11.0, 5.0, 36.5), (11.6, -4.4, 40.5)  # and the way round from there to the front
        stand = dict(hinge=(-1.1, 0.3, 32.8), pinL=(8.6, -2.4, 0), pinR=(-6.8, 1.4, 0), chest=(-4, 0, 3), head=(6, 0, -1), lens=1.0, halo=0.0, fallen=(0,) * 7,
                     **both(hang=1.0, bow=(0.42, 0.25, 1.0), aim=(-0.08, -0.42, -0.90), **behind), tipL=(17.4, -12.8, 38.6), tipR=(17.0, -12.0, 36.6))

        def drift(c, t, k=1.0):
            """The booms are never quite still: a mantis's, sizing you up."""
            for side, off in (("L", 0.0), ("R", 0.37)):
                x, y, z = c["tip" + side]
                c["tip" + side] = (x + 1.3 * k * wave(t, 1, off + 0.1), y + 2.0 * k * wave(t, 2, off + 0.3), z + 1.9 * k * wave(t, 1, off + 0.6) + 0.6 * k * wave(t, 3, off))
                x, y, z = c["aim" + side]
                c["aim" + side] = (x, y + 0.13 * k * wave(t, 2, off + 0.18), z)
            return c

        def idle(p, t):
            """Looks one way, then the other. Then at you: turns its monocle down to a point, taps a needle, and finds you wanting."""
            c = play(t, (0, stand),
                     (0.06, {"head": (6, 0, -1), "chest": stand["chest"]}), (0.12, {"head": (3, -2, -31)}, "back"), (0.16, {"chest": (-3, -1, -5)}),
                     (0.24, {"head": (4, -2, -29)}), (0.26, {"chest": (-3, -1, -5)}), (0.31, {"head": (3, 2, 28)}, "back"), (0.36, {"chest": (-3, 1, 9), "handL": behind["hand"], "gripL": 0.0}),
                     (0.395, {"handL": side_of, "palmL": (0, 0, 50)}, "in"), (0.43, {"head": (4, 2, 26), "lens": 1.0, "handL": front_of, "palmL": (-70, 0, 30), "elbowL": (1, 0.6, -0.4)}, "linear"), (0.45, {"chest": (-3, 1, 9)}),
                     (0.49, {"head": (9, 0, -3)}, "back"), (0.52, {"chest": (3, 0, 0), "gripL": 1.0, "palmL": (-150, -24, 30), "handL": (9, -8, 52)}, "out"), (0.55, {"lens": 1.0, "halo": 0, "palmL": (-150, -24, 30)}),
                     (0.60, {"head": (11, 13, -4), "lens": 0.5, "halo": -7, "palmL": (-150, 14, 30)}, "back"), (0.66, {"head": (11, 13, -4), "halo": -7}), (0.68, {"head": (12, 18, -4), "halo": -13}, "back"),
                     (0.80, {"head": (12, 18, -4), "chest": (3, 0, 0), "lens": 0.48, "halo": -13, "gripL": 1.0, "palmL": (-150, 14, 30), "handL": (9, -8, 52), "elbowL": (1, 0.6, -0.6)}),
                     (0.87, {"head": (0, 0, 7), "lens": 1.08}, "back"), (0.88, {"gripL": 0.0, "handL": front_of, "palmL": (-70, 0, 30), "elbowL": (1, 0.6, -0.4)}, "in"), (0.90, {"halo": 0}, "back"),
                     (0.915, {"handL": side_of, "palmL": (0, 0, 50)}, "linear"), (0.95, {"head": (2, 0, 5), "handL": behind["hand"], "palmL": behind["palm"], "elbowL": behind["elbow"]}, "out"), (1, stand))
            tap = sum(hump(t, a, a + 0.04) for a in (0.66, 0.715, 0.77))
            breath = 0.5 - 0.5 * math.cos(4 * math.pi * t)
            add(c, pinL=(0, 0, 1.8 * tap), chest=(-1.0 * breath, 0.7 * wave(t), 0), hinge=(0.4 * wave(t, 1, 0.1), 0, 0.15 * breath - 0.15), head=(0.6 * breath, 0, 0))
            act(p, drift(c, t))

        WALK, PACE, DUTY = 1.6, 7.0, 0.57  # seconds a loop, mm/s, and how much of it a needle is planted

        def walk(p, t):
            """A pair of compasses across a map: round the needle that's planted, then round the other one."""
            c, step = dict(stand), PACE * WALK
            for side, off, m in (("L", 0.0, 1), ("R", 0.5, -1)):
                u = (t + off) % 1.0
                k = max(0.0, u - DUTY) / (1 - DUTY)
                c["pin" + side] = ((7.9 + 3.4 * math.sin(math.pi * k)) * m, step * (min(u, DUTY) - DUTY / 2) - step * DUTY * track(k, (0, 0), (0.86, 1.0), (1, 1)),
                                   4.4 * track(k, (0, 0), (0.45, 1, "out"), (0.76, 0.85), (1, 0, "in")))
            over, swing = wave(t, 1, -0.035), math.cos(2 * math.pi * (t - 0.03))  # + over its left needle; + left needle in front
            beat = (2 * t) % 1.0
            tick = ring(beat * WALK / 2, 10, 6)
            c.update(hinge=(3.3 * over, -0.6, 32.0 + 0.8 * math.sin(math.pi * beat) - 0.6 * tick), chest=(1.5 + 1.4 * tick, 3.8 * over, -11 * swing),
                     head=(3 - 1.6 * tick, -3.4 * over, 9.5 * swing), halo=3 * tick)
            for side, off in (("L", 0.0), ("R", 0.5)):
                late = t + off - 0.12
                c["tip" + side] = (18.6 + 0.8 * wave(late), -12.0 + 3.4 * math.cos(2 * math.pi * late), 37.6 + 1.2 * wave(late, 1, 0.2) + 1.1 * ring(beat * WALK / 2 - 0.05, 9, 5))
                c["aim" + side] = (-0.10, -0.40 + 0.16 * math.cos(2 * math.pi * (late - 0.08)), -0.90)
            act(p, c)

        def attack(p, t):
            """Both torches up like a mantis's claws, down through the floor at 0.3 s, and apart."""
            x = t * 1.4
            up = both(tip=(12.5, -9.5, 73.0), aim=(-0.28, -0.72, -0.55), bow=(1.0, 0.5, -0.1), hang=1.0)
            down = both(tip=(3.4, -27.0, 1.8), aim=(-0.34, -0.42, -0.84), bow=(0.9, 0.2, 0.8), hang=0.0)
            apart = both(tip=(27.0, -17.0, 4.0), aim=(0.30, -0.55, -0.78), bow=(0.8, 0.4, 0.9), hang=0.0)
            wide = dict(pinL=(7.6, -1.8, 0), pinR=(-7.6, 1.2, 0))
            c = play(x, (0, stand),
                     (0.04, {"hinge": (-0.8, 0.8, 31.4), "chest": (3, 0, 0), "head": (8, 0, 0)}),
                     (0.17, {**up, **wide, "hinge": (0, 2.2, 32.9), "chest": (-17, 0, 0), "head": (20, 0, 0), "lens": 1.12, "halo": 0}, "out"),
                     (0.20, {**up, "hinge": (0, 2.4, 32.9), "chest": (-19, 0, 0)}),
                     (0.30, {**down, "hinge": (0, 1.2, 26.4), "chest": (45, 0, 0), "head": (-14, 0, 0), "lens": 0.6}, "in"),
                     (0.45, {**down, **wide, "hinge": (0, 1.2, 26.8), "chest": (43, 0, 0), "head": (-12, 0, 0)}),
                     (0.60, {**apart, "hinge": (0, 1.6, 28.8), "chest": (25, 0, 0), "head": (-10, 0, 0), "lens": 1.1}, "back"),
                     (0.76, {**apart, "hinge": (0, 1.4, 29.2), "chest": (21, 0, 0), "head": (-8, 0, 0)}),
                     (1.02, {"chest": (-7, 0, 3), "hinge": (-1.0, 0.6, 32.9), "head": (2, 0, -1), "tipL": (22, -9, 46), "tipR": (22, -9, 44), "lens": 1.0,
                             **both(hang=1.0, aim=(0.05, -0.55, -0.80), bow=stand["bowL"])}),
                     (1.4, stand))
            blow = ring(x - 0.30, 9, 6)
            act(p, add(c, chest=(4 * blow, 0, 0), head=(7 * ring(x - 0.32, 8, 5.5), 0, 0), halo=5 * ring(x - 0.31, 7, 6), hinge=(0, 0, -0.7 * blow)))

        def jabs(t, hits):
            """A torch at work: hits [(when, spot, aim, how far off it waits)], round and round. It hangs back, darts in, touches, is gone.
            Returns its tip, its aim, and how much it's touching."""
            t %= 1.0
            i = max((k for k in range(len(hits)) if hits[k][0] <= t + 1e-9), default=len(hits) - 1)
            (when, spot, aim, off), (then, spot2, aim2, off2) = hits[i], hits[(i + 1) % len(hits)]
            since, to = (t - when) % 1.0, (then - t) % 1.0 or 1.0
            k = smooth((since - 0.07) / max(0.05, since + to - 0.15))
            at, way = (Vector(spot) + Vector(off)).lerp(Vector(spot2) + Vector(off2), k), Vector(aim).lerp(Vector(aim2), k)
            leaving, coming = 1 - smooth((since - 0.05) / 0.06), max(0.0, 1 - to / 0.075) ** 1.6
            at, way = at.lerp(Vector(spot), leaving).lerp(Vector(spot2), coming), way.lerp(Vector(aim), leaving).lerp(Vector(aim2), coming)
            return tuple(at), tuple(way), max(coming, 1 - smooth((since - 0.04) / 0.10))

        def weld(p, t):
            """Bent over its work with its hands still behind its back: one torch, then the other."""
            flank, top = (3.0, 1.2, 1.4), (2.4, 0.8, 1.9)
            lefts = [(0.10, (7.5, -32.6, 5.0), (-0.62, -0.30, -0.72), flank), (0.4333, (5.2, -32.2, 17.6), (-0.34, -0.38, -0.86), top), (0.7667, (7.3, -34.6, 11.5), (-0.66, -0.34, -0.66), flank)]
            rights = [(0.2667, (5.0, -33.6, 17.8), (-0.34, -0.38, -0.86), top), (0.60, (7.5, -34.0, 8.0), (-0.64, -0.32, -0.70), flank), (0.9333, (7.4, -31.8, 3.6), (-0.60, -0.28, -0.74), flank)]
            c = dict(stand, hinge=(0, 4.2, 27.4), pinL=(8.6, -2.0, 0), pinR=(-8.6, 1.0, 0), chest=(39, 0, 0), **both(hang=0.0, bow=(0.95, 0.35, 0.9)))
            (c["tipL"], c["aimL"], l), (c["tipR"], c["aimR"], r) = jabs(t, lefts), jabs(t, rights)
            look = track(t, (0.0, -1), (0.05, -1), (0.09, 1, "back"), (0.215, 1), (0.255, -1, "back"), (0.385, -1), (0.425, 1, "back"), (0.55, 1), (0.59, -1, "back"),
                         (0.715, -1), (0.755, 1, "back"), (0.885, 1), (0.925, -1, "back"), (1, -1))
            c.update(head=(4 + 1.5 * wave(t, 6), 13 + 4 * look, 9 * look), lens=0.86 - 0.34 * max(l, r), halo=2 * wave(t, 3))
            act(p, add(c, chest=(0.9 * wave(t, 6, 0.1), 1.6 * look, 2.2 * look), hinge=(0.5 * look, 0, 0.3 * wave(t, 6))))

        def twin(p, t):
            """Two at once, without looking: arms out like a conductor, nose in the air."""
            flank, top = (-3.4, 0.6, 1.6), (0.4, 1.0, 2.0)
            work = [(0.10, (18.6, -13.6, 7.0), (0.62, -0.26, -0.74), flank), (0.40, (22.4, -13.0, 17.8), (0.12, -0.34, -0.93), top), (0.70, (26.0, -6.6, 11.0), (0.10, -0.68, -0.72), (-1.0, 3.6, 1.6))]
            other = sorted((((when + 0.15) % 1.0, *how) for when, *how in work), key=lambda h: h[0])
            beat = wave(t, 1)
            c = dict(stand, hinge=(0.9 * wave(t, 1, 0.1), 0.6, 32.6), pinL=(8.0, -1.6, 0), pinR=(-8.0, 1.0, 0), chest=(-11 + 1.5 * wave(t, 2), -2.5 * beat, 5 * wave(t, 1, 0.12)),
                     head=(-7 + 2.5 * wave(t, 2, 0.15), 6 * wave(t, 1, 0.05), 16 * wave(t, 1, 0.2)), lens=0.45, halo=3 * wave(t, 1, 0.3),
                     **both(hang=0.0, bow=(0.6, 0.3, 1.0), elbow=(0.5, -0.4, -0.9)))
            (c["tipL"], c["aimL"], _), (c["tipR"], c["aimR"], _) = jabs(t, work), jabs(t, other)
            for side, off in (("L", 0.0), ("R", 0.5)):  # one hand up as the other comes down
                k = wave(t, 2, off)
                c["hand" + side] = (15.6 + 1.4 * wave(t, 2, 0.25), -9.0 - 2.0 * k, 53.5 + 4.6 * k)
                c["palm" + side] = (-100 - 24 * wave(t, 2, off - 0.12), -36, 20)
            act(p, c)

        def snip(c, x, y, z, *legs):
            """Off the ground: the hinge there, and each leg as far out (degrees) and as long as this."""
            c["hinge"] = (x, y, z)
            for (side, m), (a, long) in zip(SIDES, legs):
                c["pin" + side] = (x + m * long * math.sin(math.radians(a)), y, z - long * math.cos(math.radians(a)))
            return c

        def held(p, t):
            """Dangling, which is beneath its dignity: the compass snips, the booms paw at the air."""
            c = snip(dict(stand), 1.2 * wave(t), 0, 40 + 0.6 * wave(t, 2), (16 + 15 * wave(t, 2), 31.5), (16 + 15 * wave(t, 2, 0.1), 30.5))
            c.update(chest=(-6 + 4 * wave(t, 1, 0.2), 6 * wave(t), 5 * wave(t, 1, 0.3)), head=(14 + 5 * wave(t, 2), 0, 14 * wave(t, 1, 0.1)), lens=0.8 + 0.2 * wave(t, 2),
                     halo=8 * wave(t, 1, 0.4), **both(elbow=(1, 0.4, 0.2), bow=(0.9, 0.3, 1.0)))
            for side, off in (("L", 0.0), ("R", 0.5)):
                c["tip" + side] = (25 + 4 * wave(t, 1, off), -8 + 7 * wave(t, 2, off + 0.2), 44 + 9 * wave(t, 1, off + 0.3))
                c["aim" + side] = (0.2 * wave(t, 1, off), -0.7, -0.6 + 0.3 * wave(t, 2, off))
                c["hand" + side], c["palm" + side] = (13.5, -6 + 3 * wave(t, 2, off), 47 + 5 * wave(t, 2, off + 0.25)), (-90, -20, 0)
            act(p, c)

        def fly(p, t):
            """Thrown: legs open and shut, booms going round."""
            a = 2 * math.pi * t
            c = snip(dict(stand), 0, 0, 38, (34 + 24 * wave(t), 31), (34 + 24 * wave(t, 1, 0.15), 31))
            c.update(chest=(-10 + 7 * math.sin(a), 8 * math.cos(a), 10 * math.sin(a)), head=(-14 + 8 * math.sin(a + 1), 0, 14 * math.cos(a)), lens=1.12, halo=8 * math.sin(a), **both(elbow=(1, 0.4, 0.2), bow=(0.8, 0.2, 1.0)))
            for side, off in (("L", 0.0), ("R", 0.5)):
                b = a + 2 * math.pi * off
                c["tip" + side], c["aim" + side] = (34 + 4 * math.cos(b), -9 + 9 * math.sin(b), 47 + 9 * math.cos(b)), (0.6, -0.6, -0.3 + 0.3 * math.sin(b))
                c["hand" + side], c["palm" + side] = (13 + 2 * math.cos(b), -7 + 5 * math.sin(b), 50 + 5 * math.cos(b)), (-90, -30, 0)
            act(p, c)

        def hit(p, t):
            """Knocked back like the arm of a metronome. How dare you."""
            x = t * 0.4
            act(p, play(x, (0, stand),
                        (0.06, {"chest": (-19, 4, 9), "hinge": (-0.6, 2.4, 31.8), "lens": 1.14, "halo": 11, "tipL": (23, -8, 48), "tipR": (23, -7, 47), **both(aim=(0.1, -0.75, -0.55))}, "snap"),
                        (0.09, {"head": (-20, 5, -12)}, "snap"), (0.20, {"chest": (5, -1, 1), "head": (13, 0, 0), "hinge": (-1.4, -0.3, 32.2), "tipL": (17, -13, 35), "tipR": (17, -12, 33)}),
                        (0.24, {"halo": -5}), (0.32, {"lens": 0.7}), (0.4, stand)))

        def die(p, t):
            """The compass opens too far. It catches itself on its torches and looks round: did anybody see that? Then it folds up sideways.
            The protractor, which hadn't noticed, drops last, right where one belongs on an angle of 180 degrees. It sets that straight, and
            goes out. (In a boss fight the last blast hides it from 0.8 s on.)"""
            x = t * 1.5
            reach, low = (l1 + l2) * 0.9995, 5.95  # a leg, and the hinge once its drum is on the floor
            out = track(x, (0.03, 8.0), (0.13, 11.0), (0.21, 18.0, "in"), (0.33, math.sqrt(reach * reach - low * low), "in"))
            wide = smooth((x - 0.03) / 0.22)
            flung = dict(hand=(15.5, -2.0, 50.0), palm=(-80, -40, 0), elbow=(1, 0.4, -0.3))
            catch = both(tip=(26.0, -13.0, 1.2), aim=(0.10, -0.30, -0.95), hang=0.0, bow=(0.7, 0.3, 1.0))
            c = play(x, (0, stand),
                     (0.05, {"chest": (-13, 0, 1), "lens": 1.16}, "snap"), (0.07, {"head": (-17, 0, 0), "tipL": (25, -9, 52), "tipR": (25, -9, 51), **both(aim=(0.3, -0.7, -0.5))}, "snap"),
                     (0.04, both(hand=behind["hand"], palm=behind["palm"], elbow=behind["elbow"])), (0.095, both(hand=side_of, palm=(0, 0, 50)), "in"), (0.14, both(hand=(14.6, 0.0, 42.0), palm=(-40, -20, 20)), "linear"), (0.15, {"chest": (9, 0, 0), "head": (24, 0, 0)}),
                     (0.215, {**both(**flung), "tipL": (31, -11, 47), "tipR": (31, -11, 47), **both(hang=1.0)}, "out"),
                     (0.33, {**catch, "chest": (12, 0, 0), "head": (-10, 0, 0)}, "in"), (0.39, {"chest": (14, 0, 0), "head": (6, 0, 0), "lens": 0.9}),
                     (0.44, {"head": (0, 0, 34)}, "back"), (0.48, {"head": (0, 0, 34)}), (0.54, {"head": (0, 0, -30), "tipL": catch["tipL"]}, "back"),
                     (0.57, {**both(**flung), **{k: v for k, v in catch.items() if k != "tipL"}, "chest": (12, -2, 0), "head": (0, 0, -30), "lens": 1.1}),
                     (0.62, {"tipL": (34.0, -8.0, 1.2), "lens": 1.16}, "in"), (0.65, {"head": (6, -10, 14)}),
                     (0.77, {"chest": (0, 89.5, 20), "head": (0, 38, -16), "tipL": (38.0, 17.0, 1.2), "aimL": (0.3, 0.2, -0.93), "bowL": (0.1, 1.0, 0.4), "tipR": (30.0, 26.0, 16.0), "aimR": (0.4, 0.5, -0.7), "bowR": (0.4, 0.6, 0.8),
                             "handL": (9.4, 0.5, 64.0), "palmL": (-170, 0, 0), "elbowL": (0, 1, 0), "handR": (15.0, -6.0, 46.0), "lens": 0.9}, "in"),
                     (0.83, {"chest": (0, 85, 20), "head": (0, 24, -16)}, "out"), (0.89, {"chest": (0, 89.5, 20), "head": (0, 40, -16), "tipR": (32.0, 24.0, 1.2)}, "in"),
                     # One thing is still not right.
                     (1.00, {"head": (0, 40, -16), "handR": (12.0, -10.0, 44.0), "gripR": 0.0, "palmR": flung["palm"], "elbowR": flung["elbow"]}),
                     (1.12, {"head": (24, 18, -8), "gripR": 1.0, "palmR": (-50, 40, 0), "elbowR": (1.0, -0.4, 0.6), "lens": 0.6}, "back"), (1.30, {"gripR": 1.0, "head": (24, 18, -8), "lens": 0.6}),
                     (1.40, {"gripR": 0.0, "handR": (-6.4, -9.6, 49.8), "head": (0, 42, -16)}, "in"), (1.44, {"lens": 0.12}), (1.50, {}))
            thud = ring(x - 0.33, 9, 6) * (x < 0.75)
            shake = 0.5 * math.sin(x * 95) * smooth((x - 0.38) / 0.05) * smooth((0.60 - x) / 0.04)
            c["pinL"], c["pinR"] = (out + 0.6 * (1 - wide), -2.4 - 3.4 * wide, 0), (-out + 1.2 * (1 - wide), 1.4 + 4.4 * wide, 0)
            c["hinge"] = (-1.1 * (1 - wide), 0.3 * (1 - wide), max(low, math.sqrt(max(0.0, reach * reach - (out + 0.7) ** 2 - 34 * wide)) - 0.25 * (1 - wide)))
            add(c, chest=(5 * thud, shake, 0), head=(8 * ring(x - 0.36, 8, 5) * (x < 0.6), 0, 0), halo=6 * thud)
            # The halo stays up there by itself for a moment, then notices.
            off = smooth((x - 0.60) / 0.04)
            if off > 0:
                rest, top, g, let = 1.95, 34.0, 950, 0.82
                land = let + math.sqrt((top - rest) / g)
                z = 31.5 + (top - 31.5) * smooth((x - 0.62) / 0.16) - g * max(0.0, x - let) ** 2
                if x > land:
                    z = rest + 2.4 * hump(x, land, land + 0.09) + 0.6 * hump(x, land + 0.09, land + 0.14)
                rock = 9 * ring(x - land, 11, 6.5) * smooth((1.20 - x) / 0.08)
                c["fallen"] = (-1.1, track(x, (0.69, 5.0), (0.84, -6.6)), z + 10.3 * abs(math.sin(math.radians(rock))), 12, rock, -10 - track(x, (1.17, 20.0), (1.26, 0.0, "out")), off)
            act(p, c)

        def rise(p, t):
            """Lands on its points folded up small, then opens like an umbrella."""
            x = t * 0.8
            small = {"hinge": (0, 1.0, 15.0), "pinL": (7.0, -1.8, 0), "pinR": (-7.0, 1.0, 0), "chest": (46, 0, 0), "head": (26, 0, 0), "lens": 0.5, "halo": 0,
                     **both(tip=(12.5, -14.0, 40.0), aim=(-0.10, -0.10, -0.98), bow=(0.62, 0.0, 1.0))}
            act(p, play(x, (0, {**stand, **small}), (0.10, {**small, "hinge": (0, 1.0, 12.0), "chest": (52, 0, 0)}, "out"), (0.15, {**small, "hinge": (0, 1.0, 12.6)}),
                        (0.34, {"hinge": (0, 0.6, 33.6), "chest": (-14, 0, 0), "pinL": (4.6, -1.6, 0), "pinR": (-4.6, 0.8, 0), "lens": 1.1}, "back"),
                        (0.36, {"head": (-10, 0, 0), **both(tip=(37.0, 2.0, 58.0), aim=(0.75, -0.2, 0.35), bow=(0.3, 0.3, 1.0))}, "out"), (0.44, both(tip=(37.0, 1.0, 55.0), aim=(0.75, -0.3, 0.1))),
                        (0.56, {"hinge": (-1.0, 0.3, 31.4), "chest": (3, 0, 2), "head": (9, 0, 0), "pinL": stand["pinL"], "pinR": stand["pinR"]}),
                        (0.64, {"tipL": (17.0, -13.0, 35.0), "tipR": (16.6, -12.4, 33.0), **both(aim=stand["aimL"], bow=stand["bowL"])}), (0.8, stand)))

        def taunt(p, t):
            """Draws a perfect arc in the air, checks it, and sends you off with the back of its hand."""
            x = t * 1.6
            a = math.radians(202 - 224 * track(x, (0.14, 0.0), (0.22, 0.07, "in"), (0.55, 0.93, "linear"), (0.63, 1.0, "out")))
            shoo = dict(handR=(16.0, -8.0, 49.5), palmR=(-122, 0, 20), elbowR=(1, 0.3, -0.5))
            c = play(x, (0, stand),
                     (0.13, {"head": (5, -5, 8), "chest": (-3, -1, -3), "lens": 0.8}), (0.38, {"head": (-7, 0, 20)}),
                     (0.63, {"head": (2, 0, 40), "chest": (-5, 0, 11), "lens": 0.8}), (0.70, {"head": (-4, -15, 34), "chest": (-11, 0, 8), "lens": 0.5}, "back"),
                     (0.82, {"tipR": stand["tipR"], **{k + "R": behind[k] for k in ("hand", "palm", "elbow")}}), (0.86, {"head": (-4, -17, 34), "chest": (-11, 0, 8), "lens": 0.5}),
                     (0.89, {"handR": (13.5, 1.0, 42.0), "palmR": (-40, 0, -10), "elbowR": (1, 0.6, -0.3)}, "in"),
                     (0.98, {"head": (9, 5, -5), "chest": (-4, 0, -7), "lens": 1.0, "handR": (1.0, -10.4, 47.6), "palmR": (-74, 0, -86), "elbowR": (1, 0.2, -0.3), "tipR": (25.0, -4.0, 42.0)}, "out"),
                     (1.07, {"head": (10, 5, -5), "chest": (-3, 0, -9), "handR": (0.4, -10.0, 47.0), "palmR": (-68, 0, -96)}),
                     (1.15, {**shoo, "chest": (-8, 1, 4), "lens": 0.7}, "back"), (1.18, {"head": (-9, 8, 9)}, "back"), (1.22, {"handR": (14.0, -8.6, 48.6), "palmR": (-84, 0, -16)}),
                     (1.29, shoo, "back"), (1.38, {**shoo, "head": (-10, 9, 11), "chest": (-8, 1, 4)}), (1.44, {"tipR": (25.0, -4.0, 42.0)}), (1.49, {"handR": (13.0, 2.0, 41.5), "palmR": (0, 0, 40), "elbowR": (1, 0.6, -0.3)}), (1.6, stand))
            on = smooth(x / 0.14) * smooth((1.02 - x) / 0.24)
            spoke = Vector((math.cos(a), 0, math.sin(a)))
            c["tipL"] = tuple(Vector(c["tipL"]).lerp(Vector((17.5, -17.0, 46.0)) + spoke * 14.0, on))
            c["aimL"] = tuple(Vector(c["aimL"]).lerp(spoke * 0.55 + Vector((0, -0.8, -0.25)), on))
            act(p, drift(c, t, 0.5))

        def cheer(p, t):
            """Applause: slow, beside its cheek, and not for you."""
            u = (2 * t) % 1.0
            apart = 1 - track(u, (0, 0.0), (0.30, 1.0, "in"), (0.42, 1.0), (1, 0.0))
            clap = ring((u - 0.30) * 0.6, 12, 7)
            c = dict(stand, chest=(-9 + 2.5 * (1 - apart) + 1.2 * clap, 1.5 * wave(t), 3 + 2 * wave(t)), head=(3 - 4 * apart, 12 + 4 * wave(t, 1, 0.1), 16 + 5 * wave(t, 1, 0.15)), lens=0.6, halo=2 * wave(t, 1, 0.2),
                     hinge=(-1.1 + 0.5 * wave(t), 0.3, 32.6), handL=(6.6, -9.4, 48.8 - 0.8 * clap), palmL=(-96, 58, 30), handR=(-4.6 + 2.4 * apart, -10.0, 50.4 + 6.4 * apart), palmR=(-96, 66 - 26 * apart, 30),
                     elbowL=(1, 0.2, -0.7), elbowR=(1, -0.5, -0.4), gripL=0.0, gripR=0.0)
            act(p, drift(c, t, 0.7))

        made = {"idle": (3.0, idle), "walk": (WALK, walk), "attack": (1.4, attack), "held": (0.8, held), "fly": (0.5, fly), "hit": (0.4, hit), "die": (1.5, die),
                "rise": (0.8, rise), "taunt": (1.6, taunt), "cheer": (1.2, cheer), "weld": (1.0, weld), "twin": (1.0, twin)}
        for side, m in SIDES:
            tail = Trail(bones, "Chest", ["Tail" + side], (6.4 * m, 10.6, 19.4), fall=1100, spring=260, drag=5, walls={"Hips": (7.0,)}, floor=3.8)
            made = {name: (seconds, tail.behind(seconds, fn, name in LOOPS, finish=0 if name == "die" else 0.3)) for name, (seconds, fn) in made.items()}
        return made

    return s, parents, clips, dict(texture=1024, ao=9.0, roughness=0.4, metallic=0.3,
                                   points={clip + side: (clip, "Torch" + side, tuple(left(TIP, m))) for clip in ("weld", "twin") for side, m in SIDES})


ROBOTS = {"Architect": architect}
