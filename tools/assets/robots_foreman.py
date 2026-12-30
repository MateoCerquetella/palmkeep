"""The Foreman, boss of the docks: a harbour crane on caterpillar tracks with a hard hat, a necktie, a steel walrus
moustache, and a claw as big as the rest of it. It grabs one of your robots, hoists it over its head and hurls it.

Posed by dope sheet like the other big ones (robots_heavy.py). The claw's arm is solved from the claw back: a clip says
where the claw is and which way it hangs; the boom, the stick and the piston between them follow.
"""
import math

from mathutils import Matrix, Vector

from model_kit import FRONT, SIDE, Shape, facing
from rig_kit import hump, smooth, track, turned, wave
from robots_heavy import OCTAGON, SIDES, add, aimed, hinge, horn, loft, lowest, place, play, ring, skins, slice_of, trim
from robots_swarm import trail

# The tracks. Five cleats go round a wheel, so a fifth of a turn moves the belt on by exactly one cleat.
PITCH, LUG = 5.6, 0.9                      # from one cleat to the next; how far they stand out
RIM = 5 * PITCH / (2 * math.pi)            # the belt's radius round a wheel
AXLE, HUB = 1.5 * PITCH, LUG + RIM         # the wheels: how far in front and behind, how high

# Joints (rest space, mm). Its right arm, the one with the claw, is at -X.
WAIST, NECK = Vector((0, 1.0, 14.0)), Vector((1.2, -2.6, 33.0))
SHOULDER, ELBOW, WRIST = Vector((-12.5, 1.0, 32.6)), Vector((-32.2, -0.8, 45.5)), Vector((-24.8, -13.6, 29.6))
GRIP = WRIST - Vector((0, 0, 20.6))        # the middle of the closed tines: what it holds hangs from here
HATCH = (SHOULDER - ELBOW).cross(ELBOW - WRIST).normalized()  # square to the arm: the way its hubs face
HEAD, HAT = Vector((1.2, -6.4, 34.6)), Vector((1.2, -5.0, 37.5))
SHOULDER2, ELBOW2, WRIST2 = Vector((13.8, 0.6, 30.0)), Vector((20.2, 2.8, 24.6)), Vector((18.5, -5.3, 21.3))

# The barrel, from the waist up: (z, half its width, how far it reaches in front and behind).
GIRTH = ((15.0, 9.5, 9.0, 8.0), (17.5, 12.6, 12.6, 10.0), (21.5, 14.2, 14.4, 11.0), (26.0, 14.0, 13.2, 11.0), (30.5, 12.4, 10.0, 10.0), (34.0, 9.6, 6.6, 8.4),
         (36.5, 6.0, 3.6, 5.6))


BACK = ((-1, 0, 0), (0, 0, 1), (0, 1, 0))    # draws outlines on something's back (see FRONT)
ROUND = tuple((x / 2, y / 2) for x, y in OCTAGON)  # a round section for horn()


def girth(z):
    for a, b in zip(GIRTH, GIRTH[1:]):
        if z <= b[0]:
            k = max(0.0, (z - a[0]) / (b[0] - a[0]))
            return [u + (v - u) * k for u, v in zip(a[1:], b[1:])]
    return list(GIRTH[-1][1:])


def round_body(z, more=0.0, n=16):
    """A slice of the barrel, this much fatter."""
    w, front, back = girth(z)
    return slice_of(z, w + more, front + more, back + more, n, 0.22, 0.4, 1.0)


def barber(s, rows, sides, run, paints, twist=1.0):
    """A sleeve round this space's Z with slanting stripes: rows of (radius, z), each turned on by `twist` sides.
    Every stripe is a piece of its own: that keeps its edges sharp, however small the texture."""
    m = run + 1
    for n in range(0, sides, run):
        s.solid([(r * math.cos(a), r * math.sin(a), z) for k, (r, z) in enumerate(rows) for a in (2 * math.pi * (n + i + k * twist) / sides for i in range(m))],
                [(k * m + i, k * m + i + 1, k * m + m + i + 1, k * m + m + i) for k in range(len(rows) - 1) for i in range(run)], paints[n // run % len(paints)], bevel=0, shade=1.0, curved=True)


def bars(s, w, h, n, lean=0.7):
    """Warning stripes on something flat: yellow bars that stand proud of a dark plate, w by h, for the same reason."""
    def cut(poly, side):
        out = []
        for (x, y), (u, v) in zip(poly, poly[1:] + poly[:1]):
            if x * side <= w / 2:
                out.append((x, y))
            if (x * side - w / 2) * (u * side - w / 2) < 0:
                out.append((w / 2 * side, y + (v - y) * (w / 2 * side - x) / (u - x)))
        return out
    s.box(w, h, 0.4, "dark", bevel=0)
    run, wide = h * lean, (w + h * lean) / (2 * n)
    for i in range(n):
        x = wide * (2 * i + 0.5) - w / 2 - run
        with s.at(z=0.2):
            s.extrude(cut(cut([(x, -h / 2), (x + wide, -h / 2), (x + wide + run, h / 2), (x + run, h / 2)], 1), -1), 0.35, "hazard", bevel=0, shade=1.0)


def grip(c, *hang):
    """The claw hanging this way (pitch, roll, yaw; -90 points it forward, -180 up) with the middle of its tines at c."""
    return {"wrist": tuple(Vector(c) + turned(*hang).to_3x3() @ (WRIST - GRIP)), "hang": tuple(hang)}


def swing(t, *keys):
    """play(), but the claw goes round the shoulder from key to key instead of cutting across."""
    c = play(t, *keys)
    stops = [(k[0], k[1]["wrist"], *k[2:]) for k in keys if "wrist" in k[1]]
    for a, b in zip(stops, stops[1:]):
        if t <= b[0] or b is stops[-1]:
            k = track(t, (a[0], 0.0), (b[0], 1.0, *b[2:]))
            u, v = Vector(a[1]) - SHOULDER, Vector(b[1]) - SHOULDER
            turn, far = u.angle(v), u.length + (v.length - u.length) * k
            if turn > 0.02:
                c["wrist"] = tuple(SHOULDER + (u.normalized() * math.sin((1 - k) * turn) + v.normalized() * math.sin(k * turn)) * (far / math.sin(turn)))
            break
    return c


def foreman():
    s = Shape(47)

    # MARK: Tracks

    def cleat(m, z):
        """Across the belt, standing on this space's Z. Nobody sees the side it lies on, so it has none."""
        low, high = ([(x * w, y * d) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))] for w, d in ((3.7, 1.45), (3.5, 0.96)))
        with s.at(9.1 * m, 0, z - 0.4):
            s.solid([(*q, 0) for q in low] + [(*q, LUG + 0.4) for q in high], [(4, 5, 6, 7)] + [(i, (i + 1) % 4, 4 + (i + 1) % 4, 4 + i) for i in range(4)], "grey", bevel=0)

    def loop(r):
        """Round both wheels, this far from their middles."""
        return [(end * AXLE + r * math.cos(math.radians(a + 36 * i)), HUB + r * math.sin(math.radians(a + 36 * i))) for end, a in ((-1, 90), (1, 270)) for i in range(6)]
    for _, m in SIDES:
        with s.at(scale=(m, 1, 1)):
            with s.at(5.4), s.frame(*SIDE):  # the belt, as wide as its cleats, and a side plate that hides them on their way round inside
                s.extrude(loop(RIM), 7.4, "rubber", bevel=0, curved=True)
                with s.at(z=7.2):
                    s.extrude(loop(RIM - 1.0), 0.35, "dark", bevel=0)
            with s.at(11.2, 0, HUB - 0.3, roll=90):  # a road wheel
                s.lathe([(3.0, 1.6), (3.0, 1.8), (2.7, 2.0), (0, 2.0)], 10, "grey", bevel=0)
                with s.at(z=1.9):
                    s.prism(6, 1.2, 0.4, "steel", top=0.9, bevel=0)
            horn(s, [(9.4, -10.6, 11.5, 8.2, 1.3), (9.4, -8.6, 11.9, 8.2, 1.5), (9.4, 8.8, 11.9, 8.2, 1.5), (9.4, 12.8, 10.7, 8.2, 1.5), (9.4, 14.6, 7.4, 8.2, 1.3)],
                 ["accent", "hull", "hull", "hull"], bevel=0.4, pieces=1)
    with s.at(0, 0, 3.0):
        s.box(12.0, 21.0, 8.4, "dark", bevel=0.6, foot=True)
    with s.at(0, 1.0, 11.0):
        s.lathe([(9.6, 0), (9.6, 1.5), (8.7, 2.1), (6.0, 2.1)], 16, ["steel", "steel", "dark"], bevel=0)
    with s.at(0, -11.8, 3.6, pitch=-14):  # the bumper
        s.box(11.2, 4.6, 6.6, "steel", bevel=0.7, foot=True)
        with s.at(0, -2.3, 3.4), s.frame(*FRONT):
            bars(s, 9.6, 4.8, 3)
    for name, end in (("WheelF", -1), ("WheelB", 1)):
        with s.child(name, (0, end * AXLE, HUB)), s.at(0, end * AXLE, HUB):
            for _, m in SIDES:
                with s.at(11.1 * m, roll=90 * m):
                    s.lathe([(3.6, 1.6), (3.6, 1.9), (3.3, 2.15), (0, 2.15)], 10, "steel", bevel=0)
                    with s.at(z=2.0):
                        s.prism(5, 2.4, 0.4, "accent", top=0.92, bevel=0, turn=18)
                for k in range(5):
                    with s.at(pitch=180 + 72 * k):
                        cleat(m, RIM)
    for side, m in SIDES:
        with s.child(f"Tread{side}", (9.4 * m, 0, 0.5)):
            for k in range(3):
                with s.at(0, -AXLE + PITCH * k, LUG, pitch=180):
                    cleat(m, 0)

    # MARK: The barrel

    with s.child("Body", WAIST):
        with s.at(0, 1.0):
            s.lathe([(8.0, 10.2), (8.4, 11.4), (7.4, 12.6), (8.6, 13.9), (7.6, 15.2), (8.6, 16.0)], 12, "rubber", bevel=0)
        loft(s, [round_body(z) for z, *_ in GIRTH], "dark", bevel=0.4, sharp=50, curved=True)
        for z0, z1, more, paint in ((16.4, 19.2, 0.8, "dark"), (28.0, 29.8, 0.6, "steel")):  # two hoops: the lower one is its belt
            loft(s, [round_body(z, g) for z, g in ((z0, -0.4), (z0 + 0.3, more), (z1 - 0.3, more), (z1, -0.4))], paint, bevel=0, sharp=50, curved=True)
        with s.at(0.4, 1.0 - girth(17.8)[1] - 0.5, 17.8, pitch=-16), s.frame(*FRONT):  # the buckle
            s.box(5.4, 4.0, 1.4, "steel", bevel=0.45, inset=[(facing((0, 0, 1)), 0.9, -0.5, "light")])
        # A waistcoat open on a white shirt, and a necktie.
        horn(s, [(0.4, 0.75 - girth(z)[1], z, w, 0.9) for z, w in ((31.0, 11.0), (28.6, 10.4), (25.0, 8.4), (21.6, 4.6), (19.4, 1.4))], "hull", bevel=0.25, pieces=1)
        horn(s, [(0.4, 0.25 - girth(z)[1], z, w, 1.4) for z, w in ((29.4, 3.0), (25.6, 3.7), (22.6, 4.7), (21.2, 4.8), (19.8, 0.7))], "accent", bevel=0.3, pieces=1)
        # A slab of cast iron and a drum of cable to balance the claw.
        loft(s, [[(0.4 + x * w, y, 22.4 + z * h) for x, z in ((-1, -0.62), (-0.8, -1), (0.8, -1), (1, -0.62), (1, 0.66), (0.84, 1), (-0.84, 1), (-1, 0.66))]
                 for y, w, h in ((10.6, 12.4, 6.2), (17.2, 12.4, 6.2), (19.2, 11.2, 5.2))], "stone", bevel=0.6,
             inset=[(facing((0, 1, 0)), 1.5, -0.9, None)])
        with s.at(0.4, 18.2, 20.6), s.frame(*BACK):
            s.box(12.0, 2.6, 0.9, "accent", bevel=0.25, foot=True)
        for x in (-8.0, 8.0):
            with s.at(0.4 + x, 18.2, 22.4), s.frame(*BACK):
                s.prism(6, 1.7, 1.3, "steel", top=0.8, bevel=0)
        for x in (-8.3, 9.8):
            with s.at(x, 13.4, 26.6):
                s.box(1.8, 6.4, 5.4, "dark", top=(1, 0.6, 0, 0), bevel=0)
        # The exhaust, on the left shoulder.
        with s.at(13.2, 7.0, 30.0, pitch=-7, roll=9):
            s.lathe([(2.4, 0), (2.4, 4.4), (3.0, 4.7), (3.0, 8.4), (2.4, 8.7), (2.4, 11.0), (1.8, 11.0), (1.5, 9.0), (0, 9.0)], 9,
                    ["dark", "steel", "steel", "steel", "dark", "dark", "dark", "rubber"], bevel=0)
            flap = s.matrix @ Vector((0, 2.5, 11.2))
    with s.child("Drum", (0.4, 13.4, 30.6)), s.at(-7.4, 13.4, 30.6, roll=90):
        for z in (0, 14.8):
            with s.at(z=z):
                s.extrude([(r * math.cos(a), r * math.sin(a)) for k in range(6) for r, a in ((4.8, 1.0472 * k + 0.32), (5.6, 1.0472 * k + 0.36), (5.6, 1.0472 * k + 0.69), (4.8, 1.0472 * k + 0.73))],
                          1.6, "steel", bevel=0, foot=True)
        s.lathe([(4.7 if i % 2 else 3.7, 1.0 + 14.4 * i / 10) for i in range(11)], 10, "copper", bevel=0)
    with s.child("Flap", flap), s.at(13.2, 7.0, 30.0, pitch=-7, roll=9), s.at(0, 2.5, 11.2, pitch=-24), s.at(0, -2.5, 0):
        s.prism(10, 2.9, 0.8, "steel", top=0.9, bevel=0)

    # MARK: The head

    with s.child("Head", NECK):
        with s.at(*HEAD):
            s.pod(7.4, 6.8, 6.4, "dark", n=14, rings=6, square=0.15, low=-62)
            s.plate(8.0, 7.8, 6.8, 1.0, "glass", across=(-168, -12), up=(-26, 36), n=10, rings=3, square=0.15, bevel=0)
            for _, m in SIDES:
                with s.at(scale=(m, 1, 1)):
                    with s.at(3.1, -7.3, 1.3, yaw=20, pitch=-6), s.frame(*FRONT):
                        s.extrude([(-1.9, -1.15), (1.5, -0.7), (2.1, 1.5), (-1.7, 0.15)], 0.6, "light", bevel=0, foot=True)
                    with s.at(6.8, 0.6, -0.8, roll=90):  # ear defenders
                        s.prism(12, 3.2, 1.8, "grey", bevel=0.45, sharp=60)
                        with s.at(z=1.6):
                            s.prism(10, 2.1, 0.7, "accent", bevel=0)
            with s.at(0, -4.2, -7.4):  # the chin, and a mouth that shows when the moustache flies up
                s.box(8.4, 7.0, 3.8, "grey", top=(0.84, 1.05, 0, 0), bevel=0.9, foot=True)
                with s.at(0, -3.5, 2.2), s.frame(*FRONT):
                    s.box(6.0, 2.0, 0.4, "light", bevel=0, foot=True)
                    for x in (-1.5, 0, 1.5):
                        with s.at(x):
                            s.box(0.6, 2.4, 0.8, "dark", bevel=0, foot=True)
    for side, m in SIDES:
        with s.child(f"Tash{side}", HEAD + Vector((0.6 * m, -8.2, -2.6))), s.at(*HEAD), s.at(scale=(m, 1, 1)):
            for path in ([(0.2, -8.6, -3.5, 3.6, 3.0), (5.4, -9.5, -3.0, 5.0, 3.6), (11.0, -8.3, -6.0, 5.1, 3.1), (13.6, -6.8, -11.6, 1.7, 1.4)],
                         [(0.2, -9.2, -5.3, 3.2, 2.8), (5.0, -10.1, -5.8, 4.5, 3.3), (9.2, -9.1, -9.3, 4.5, 2.7), (10.5, -8.0, -13.8, 1.5, 1.3)],
                         [(0.2, -9.8, -6.5, 2.4, 2.4), (3.0, -10.9, -7.9, 3.7, 2.9), (5.2, -10.5, -10.4, 3.8, 2.5), (6.0, -9.6, -13.2, 1.5, 1.3)]):
                horn(s, path, "steel", across=(0.7, 0, 0.7), bevel=0.35)

    with s.child("Hat", HAT), s.at(*HAT, pitch=-10):
        s.pod(8.8, 9.8, 7.5, "hull", n=18, rings=5, low=0, square=0.05, bevel=0)
        with s.at(z=-0.2, scale=(1, 1.11, 1)):
            s.lathe([(9.1, 0.5), (9.1, 2.0), (8.7, 2.3)], 18, "dark", bevel=0)
        rim = []
        for i in range(26):
            a = 2 * math.pi * i / 26
            rim.append((10.0 * math.cos(a), 10.7 * math.sin(a) - 0.7 * max(0.0, -math.sin(a)) ** 1.5))
        with s.at(z=-0.6):
            s.extrude(rim, 1.3, "hull", top=(0.985, 0.985, 0, 0), bevel=0.4, foot=True, curved=True)

        def over(x, more, first=18, last=165, n=7):
            """A line over the dome from front to back, x to one side."""
            k = math.sqrt(1 - (x / 8.8) ** 2)
            return [(x, -(9.8 * k + more) * math.cos(math.radians(a)), (7.5 * k + more) * math.sin(math.radians(a))) for a in (first + (last - first) * i / (n - 1) for i in range(n))]
        horn(s, [(*q, 3.4, 1.7) for q in over(0, 0.35)], "accent", bevel=0.35, pieces=1)
        for x in (-4.9, 4.9):
            horn(s, [(*q, 1.7, 1.5) for q in over(x, 0.2, 30, 150, 6)], "hull", bevel=0, pieces=1)
        with s.at(0, -8.4, 3.6, pitch=-12), s.frame(*FRONT):
            s.lathe([(3.0, 0), (3.0, 2.3), (2.8, 3.0), (2.5, 3.0), (1.6, 3.8), (0, 4.1)], 11, ["steel", "steel", "steel", "light", "light"], bevel=0)

    # MARK: The arm with the claw

    long1, long2 = (ELBOW - SHOULDER).length, (WRIST - ELBOW).length
    boom, stick = (lambda: aimed(s, SHOULDER, ELBOW, front=HATCH)), (lambda: aimed(s, ELBOW, WRIST, front=HATCH))

    def hub(at, r, deep, paint, *groove):
        """A hinge: a drum square to the arm, perhaps with a groove for cable; sunk in its end a dark plate, a cap of the side's colour and a nut."""
        with aimed(s, at - HATCH * deep / 2, at + HATCH * deep / 2, front=(0, 0, 1)):
            s.lathe([(r - 0.7, 0), (r, 0.7), *groove, (r, deep - 1.3), (r - 1.1, deep - 0.2), (r - 1.5, deep - 0.2), (r - 2.1, deep - 1.0)], 16,
                    [paint, paint, *(["dark", "copper", "dark", paint] if groove else []), paint, paint, paint], bevel=0)
            with s.at(z=deep - 1.6):
                s.prism(16, r - 1.6, 1.0, "dark", bevel=0)
                s.prism(16, r - 2.6, 1.7, "accent", bevel=0.35, sharp=60)
                with s.at(z=1.6):
                    s.prism(6, 0.42 * (r - 2.6), 0.9, "steel", top=0.85, bevel=0)

    def windows(low, high):
        """Windows in the outer side of a limb: the long one, between these heights, in the side's colour, the short ones dark."""
        out = facing((1, 0, 0), 0.9)

        def long(f):
            return low < f.calc_center_median().z < high
        return [(lambda f: out(f) and long(f), 1.1, -0.8, "accent"), (lambda f: out(f) and not long(f), 1.1, -0.8, "dark")]
    with s.child("ArmR", SHOULDER):
        hub(SHOULDER, 6.9, 12.0, "grey")
        with boom():
            loft(s, [[(x * w, y * d, z) for x, y in OCTAGON] for z, w, d in ((2.0, 4.4, 4.0), (6.4, 5.5, 4.7), (15.0, 5.1, 4.4), (20.4, 3.9, 3.8))], "hull", bevel=0.55, inset=windows(6.4, 15.0))
        hub(ELBOW, 5.8, 11.0, "grey", (5.8, 2.6), (4.8, 3.0), (4.8, 7.0), (5.8, 7.4))
    with s.child("ForearmR", ELBOW):
        with stick():
            loft(s, [[(x * w, y * d, z) for x, y in OCTAGON] for z, w, d in ((1.0, 3.7, 3.6), (5.0, 5.0, 4.4), (12.4, 4.6, 4.2), (15.6, 3.7, 3.7))], "hull", bevel=0.55, inset=windows(5.0, 12.4))
            with s.at(z=long2 - 6.4):
                s.lathe([(3.6, 0), (4.5, 0.4), (4.5, 2.4), (3.5, 2.9)], 12, "dark", bevel=0)
    # The piston: a cylinder on the boom, a rod on the stick, both on the side its hubs face. Pinned so that the rod
    # neither leaves the cylinder with the arm stretched out nor comes out of its back with the arm folded.
    with boom():
        ram = s.matrix @ Vector((0, -7.3, long1 - 14.5))
        with s.child("ArmR"), s.at(0, -4.3, long1 - 16.1):
            s.box(3.8, 6.4, 3.2, "dark", bevel=0.5, foot=True)
    with stick():
        rod = s.matrix @ Vector((0, -7.3, 6.5))
        with s.child("ForearmR"), s.at(0, -4.3, 4.9):
            s.box(3.8, 6.4, 3.2, "dark", bevel=0.5, foot=True)
    with s.child("Ram", ram), aimed(s, ram, rod, front=HATCH):
        s.lathe([(1.7, -1.6), (2.7, -0.7), (2.7, 7.6), (3.1, 7.6), (3.1, 9.4), (1.5, 9.4)], 10, ["dark", "copper", "steel", "steel", "steel"], bevel=0)
    with s.child("Rod", rod), aimed(s, rod, ram, front=HATCH):
        s.lathe([(1.4, -1.6), (2.0, -1.0), (2.0, 0.6), (1.5, 1.0), (1.5, 12.2)], 8, "steel", bevel=0)

    with s.child("Claw", WRIST), s.at(*WRIST, pitch=180):  # built upside down: Z runs from the wrist to the tines
        s.pod(4.2, 4.2, 4.2, "steel", n=14, rings=6, bevel=0)
        s.lathe([(3.4, 2.9), (6.8, 4.0), (6.8, 5.1), (6.3, 5.1)], 16, ["accent", "steel", "steel"], bevel=0)
        barber(s, [(6.0, 4.4), (7.4, 6.2), (8.5, 8.0), (9.1, 9.8)], 16, 2, ("hazard", "dark"), 0.8)
        s.lathe([(8.7, 9.1), (9.8, 9.5), (10.0, 11.1), (9.1, 12.0), (7.7, 12.0), (7.5, 12.5), (5.9, 12.5), (4.6, 11.8), (4.4, 13.0), (0, 13.2)], 16,
                ["steel", "steel", "steel", "dark", "light", "light", "copper", "steel", "steel"], bevel=0)
    tines = {}
    petal = ((-0.5, -0.5), (0.5, -0.5), (0.5, 0.12), (0.24, 0.5), (-0.24, 0.5), (-0.5, 0.12))
    for k, turn in enumerate((-150, -30, 90)):
        with s.at(*WRIST), s.at(yaw=turn):
            at, tines[k + 1] = s.matrix @ Vector((9.2, 0, -10.0)), s.matrix.to_3x3() @ Vector((0, -1, 0))  # + opens it
            with s.child(f"Tine{k + 1}", at):
                with s.at(9.2, 4.0, -10.0, pitch=90):
                    s.lathe([(2.4, 0), (2.9, 0.5), (2.9, 7.5), (2.4, 8.0)], 8, "steel", bevel=0)
                horn(s, [(9.4, 0, -9.6, 6.2, 4.8), (10.8, 0, -11.3, 6.8, 5.2), (11.6, 0, -13.4, 7.0, 5.4), (11.9, 0, -15.8, 6.8, 5.3), (11.6, 0, -18.2, 6.2, 5.0), (9.9, 0, -22.6, 4.8, 4.0),
                         (6.8, 0, -25.8, 3.2, 2.8), (4.0, 0, -27.4, 0.9, 0.9)], ["hull"] * 5 + ["steel"] * 2, across=(0, 1, 0), section=petal, bevel=0.4, pieces=1,
                         inlay=("accent", 0.13, 0.72, 0.3, 1))

    # MARK: The other arm

    with s.child("ArmL", SHOULDER2):
        with s.at(*(SHOULDER2 + Vector((1.4, 0, 0.2)))):
            s.pod(5.0, 5.5, 5.1, ["dark", "accent", "hull", "hull", "hull"], n=16, rings=5, square=0.1, low=-22, bevel=0)
        with aimed(s, SHOULDER2, ELBOW2):
            s.prism(10, 2.5, 9.6, "dark", bevel=0)
    with s.child("ForearmL", ELBOW2):
        with s.at(*ELBOW2):
            s.pod(3.0, 3.0, 3.0, "steel", n=10, rings=5, bevel=0)
        with aimed(s, ELBOW2, WRIST2):
            s.lathe([(2.4, 1.6), (3.3, 3.2), (3.8, 6.4)], 10, "hull", bevel=0)
            s.lathe([(3.6, 5.9), (4.4, 6.3), (4.6, 8.2), (3.9, 8.8), (3.0, 8.8)], 12, ["accent", "accent", "accent", "dark"], bevel=0)

    def fist():
        """The left hand's own space: Z out of the cuff, X toward its thumb, -Y the back of the hand."""
        return aimed(s, WRIST2, WRIST2 * 2 - ELBOW2, front=(0, 0, 1))
    with s.child("HandL", WRIST2), fist():
        s.prism(8, 2.4, 2.4, "dark", bevel=0)
        with s.at(-0.3, 0.3, 1.4):
            s.box(7.8, 5.8, 6.4, "copper", top=(1.08, 1.02, 0, 0), bevel=1.3, foot=True)
        with s.at(-1.9, 0.9, 6.4):  # three fingers in one
            s.box(5.0, 5.4, 4.0, "copper", top=(0.96, 0.8, 0, 0.3), bevel=1.2, foot=True)
        horn(s, [(2.8, 0.6, 2.2, 3.0, 3.0), (5.0, 1.2, 4.2, 3.2, 3.2), (5.1, 2.3, 6.2, 3.0, 3.0), (4.0, 3.6, 7.8, 2.4, 2.4)], "copper", across=(0, 1, 0), section=ROUND, bevel=0, curved=True, pieces=1)
        knuckle = s.matrix @ Vector((2.2, -0.9, 7.2))
    with s.child("PointL", knuckle), fist():
        horn(s, [(2.2, -0.9, 6.2, 3.2, 3.2), (2.2, -0.9, 10.4, 3.2, 3.2), (2.2, -0.7, 14.2, 2.4, 2.4)], "copper", section=ROUND, bevel=0, curved=True, pieces=1)
        curl = s.matrix.to_3x3() @ Vector((-1, 0, 0))  # + folds the finger into the fist

    parents = {"WheelF": "root", "WheelB": "root", "TreadL": "root", "TreadR": "root", "Body": "root", "Drum": "Body", "Flap": "Body", "Head": "Body", "Hat": "Head", "TashL": "Head", "TashR": "Head",
               "ArmR": "Body", "ForearmR": "ArmR", "Ram": "ArmR", "Rod": "ForearmR", "Claw": "ForearmR", "Tine1": "Claw", "Tine2": "Claw", "Tine3": "Claw",
               "ArmL": "Body", "ForearmL": "ArmL", "HandL": "ForearmL", "PointL": "HandL"}
    trim(s)
    skin = skins(s)

    def clips(bones):
        rest = bones.pivot
        under, mitt = ("root", "WheelF", "WheelB", "TreadL", "TreadR"), ("Claw", "Tine1", "Tine2", "Tine3")

        def act(p, c, belt=None):
            """belt: how far the tracks have run (mm), when that isn't how far it has rolled."""
            x, y, air = c["root"]
            belt = 0.4 * PITCH + c["roll"] if belt is None else belt
            for wheel in ("WheelF", "WheelB"):
                p.turn(wheel, pitch=math.degrees(belt / RIM))
            for side, _ in SIDES:
                p.move("Tread" + side, y=belt)
            p.turn("root", *c["rock"])
            p.move("root", x, y - c["roll"], air - lowest(p, skin, *under))  # tipped up, it stands on whatever is lowest
            p.move("Body", z=-c["sink"])
            p.turn("Body", *c["body"])
            p.turn("Drum", pitch=c["winch"])
            p.turn("Flap", pitch=-c["flap"])
            p.turn("Head", *c["head"])
            p.turn("Hat", *c["hat"])
            p.move("Hat", *c["cap"])
            for (side, m), k in zip(SIDES, c["tash"]):
                p.turn("Tash" + side, pitch=-0.9 * max(0.0, c["head"][0]), roll=-k * m)  # his belly pushes it out when he nods
            p.reach("ArmL", "ForearmL", "HandL", ("Body", c["hand"]), bend=c["elbow"])
            p.turn("HandL", *c["palm"])
            hinge(p, "PointL", curl, c["finger"])
            # The claw goes where the clip says, but never into the ground.
            goal = Vector(c["wrist"])
            for _ in range(2):
                p.reach("ArmR", "ForearmR", tuple(WRIST), tuple(goal), bend=c["bend"])
                p.solve()
                tip = p.world("ForearmR") @ WRIST
                place(p, "Claw", Matrix.Translation(tip) @ turned(*c["hang"]) @ Matrix.Rotation(math.radians(c["spin"]), 4, "Z") @ Matrix.Translation(-WRIST))
                for k in (1, 2, 3):
                    hinge(p, f"Tine{k}", tines[k], c["tines"][k - 1])
                low = lowest(p, skin, *mitt)
                if low >= 0:
                    break
                goal.z -= low
            p.miss = (goal - tip).length
            # The piston: its two halves point at each other.
            ends = [("Ram", p.world("ArmR") @ rest["Ram"]), ("Rod", p.world("ForearmR") @ rest["Rod"])]
            q = p.world("ArmR").to_quaternion()
            q = (q @ (rest["Rod"] - rest["Ram"])).rotation_difference(ends[1][1] - ends[0][1]) @ q
            for bone, spot in ends:
                place(p, bone, Matrix.Translation(spot) @ q.to_matrix().to_4x4() @ Matrix.Translation(-rest[bone]))

        # How it stands: chin up, glaring at you. up: how it holds what it has caught.
        stand = dict(root=(0, 0, 0), rock=(0, 0, 0), roll=0, sink=0, body=(0, 0, 0), winch=0, flap=0, head=(-4, 0, 0), hat=(0, 0, 0), cap=(0, 0, 0), tash=(0, 0),
                     wrist=tuple(WRIST), bend=(-0.62, 0.35, 0.70), hang=(0, 0, 0), spin=0, tines=(10, 10, 10), hand=tuple(WRIST2), elbow=(0.7, 0.7, -0.1), palm=(0, 0, 0), finger=100)
        up = dict(stand, sink=-2.6, body=(-4, 9, 6), head=(-19, -5, -25), **grip((-15.6, -13.4, 58), -40, 0, 0), bend=(-0.75, 0.65, -0.1), tines=(0, 0, 0),
                  hand=(20.0, -8.0, 26.0), elbow=(1, 0.4, 0.2), tash=(8, -8))
        fist = (-12, -12, -12)

        def engine(c, beat, k=1.0):
            """The engine turning over, `beat` strokes in: all of it shivers, what's loose the most."""
            a, b = wave(beat), wave(beat, 1, -0.2)
            return add(c, sink=-0.12 * k * a, body=(0, 0.4 * k * b, 0), hat=(0, 0.9 * k * wave(beat, 1, 0.3), 0), tash=(1.6 * k * a, -1.6 * k * b), flap=k * (5 - 5 * wave(beat, 1, 0.25)))

        def idle(p, t):
            """It looks over the work, drums a tine on the ground, and its engine misses a beat."""
            x = t * 2.8
            planted = {"wrist": (-25.0, -15.5, 27.5), "tines": (14, 14, 14)}
            c = swing(x, (0, stand), (0.20, {"head": (-4, 0, 0), "body": (0, 0, 0)}),
                      (0.46, {"head": (-6, -3, 22)}, "back"), (0.55, {"body": (0, 0, 6), "wrist": (-25.8, -12.6, 30.4)}),
                      (0.95, {"head": (-5, -3, 20), "body": (0, 0, 6), "wrist": stand["wrist"], "tines": stand["tines"]}),
                      (1.18, {"head": (1, 5, -19)}, "back"), (1.28, {"body": (3, -2, -5), **planted}),
                      (2.02, {"head": (0, 5, -18), "body": (3, -2, -5), **planted}),
                      (2.20, {"head": (-8, 0, 0)}, "back"), (2.45, {"body": (-1, 0, 0), "wrist": (-25.4, -13.4, 30.6), "tines": (8, 8, 8)}), (2.8, stand))
            for beat in (1.40, 1.56, 1.72, 1.88):
                k = track(x, (beat - 0.11, 0.0), (beat - 0.045, 1.0, "out"), (beat, 0.0, "in"))
                c["tines"] = (c["tines"][0] + 34 * k, *c["tines"][1:])
                add(c, tash=(3 * ring(x - beat, 14, 7), 3 * ring(x - beat, 14, 7)))
            left, right = hump(x, 0.62, 0.74) + hump(x, 0.76, 0.86), hump(x, 0.70, 0.84)  # a twitch
            miss = ring(x - 2.08, 9, 6) * smooth((2.8 - x) / 0.2)
            add(c, tash=(9 * left + 16 * miss, 9 * right + 16 * miss), sink=-0.9 * miss, cap=(0, 0, 0.8 * abs(miss)), hat=(-5 * miss, 0, 0), flap=46 * hump(x, 2.08, 2.24), body=(-2 * miss, 0, 0))
            act(p, engine(c, 17 * t))

        def walk(p, t):
            """It rolls: belly first, the claw held off the ground and swinging late."""
            a = 2 * math.pi * t
            c = dict(stand, body=(-3 + 0.8 * math.sin(2 * a), 1.6 * math.sin(a), 2.0 * math.cos(a)), sink=-0.25 + 0.3 * math.cos(2 * a),
                     head=(-1 - 0.9 * math.sin(2 * a - 0.5), -1.2 * math.sin(a), -2.0 * math.cos(a)),
                     hat=(1.0 * math.sin(2 * a - 0.9), 0, 0), tash=(2.5 * math.sin(2 * a - 0.8), 2.5 * math.sin(2 * a - 1.0)),
                     wrist=(-26.0 + 0.8 * math.sin(a - 0.5), -14.6 - 1.5 * math.cos(a - 0.6), 33.0 + 0.6 * math.sin(2 * a - 0.7)),
                     hang=(5 * math.sin(a - 1.2), 3.5 * math.sin(a - 0.9), 0), tines=(6, 6, 6), hand=tuple(WRIST2 + Vector((1.4, 0.5 + 2.6 * math.cos(a), 0.8 + 0.8 * math.sin(2 * a)))))
            act(p, engine(c, 5 * t), belt=PITCH * t)

        def attack(p, t):
            """The claw shut into a fist, hauled round and hammered down in front: it lands at 0.3 s."""
            x = t * 1.6
            blow = {"wrist": (-7.0, -33.0, 24.0), "hang": (-6, 0, 6), "tines": fist}
            c = swing(x, (0, stand), (0.05, {"bend": stand["bend"], "sink": 1.0}),
                      (0.17, {"wrist": (-22, 5, 60), "hang": (-46, 0, 10), "tines": fist, "bend": (-0.8, 0.6, 0.1), "body": (-12, 4, -26), "rock": (-5, 0, 0),
                              "roll": -1.4, "sink": -1.6, "head": (6, 0, 12),
                              "hand": (23.0, -5.0, 32.0), "tash": (12, 18)}, "out"),
                      (0.24, {"hand": (25.0, -1.0, 28.0)}),
                      (0.30, {**blow, "bend": (-0.6, 0.3, 0.8), "body": (5, 4, 22), "rock": (3.0, 0, 0), "roll": 2.2, "sink": 1.8, "head": (-6, 0, -14), "hand": (21.0, 3.0, 24.0)}, "in"),
                      (0.34, {"tash": (-6, -6)}),
                      (0.42, {"rock": (0, 0, 0)}),
                      (0.60, {**blow, "bend": (-0.6, 0.3, 0.8), "body": (4, 4, 20), "roll": 2.0, "sink": 1.2, "head": (-6, 0, -13), "hand": (20.0, 0.0, 23.0), "tash": (4, 4), "rock": (0, 0, 0)}),
                      (0.86, {"wrist": (-16, -29, 41), "hang": (-16, 0, 0), "tines": (0, 0, 0), "body": (-3, 4, -2), "rock": (-1.6, 0, 0), "head": (-4, 0, 0), "sink": -0.6}),
                      (1.16, {"wrist": (-27.4, -12.0, 32.4), "hang": (7, 0, 0), "tines": (14, 14, 14), "body": (-2, 0, -5), "rock": (0, 0, 0), "roll": 0,
                              "hand": tuple(WRIST2), "bend": stand["bend"]}),
                      (1.36, {"wrist": (-24.8, -14.2, 29.2), "hang": (-3, 0, 0), "body": (1, 0, 1), "sink": 0.3}), (1.6, stand))
            calm = smooth((1.6 - x) / 0.2)
            hard, late = ring(x - 0.30, 8, 5) * calm, ring(x - 0.34, 7, 5) * calm
            add(c, body=(5 * hard, 0, 0), sink=1.0 * hard, head=(9 * late, 0, 0), hat=(8 * late, 0, 0), cap=(0, 0, 1.2 * abs(late)), tash=(14 * late, 14 * late), flap=40 * hump(x, 0.30, 0.46))
            act(p, engine(c, 10 * t))

        def held(p, t):
            """Off the ground, tracks running on nothing."""
            c = dict(stand, root=(0, 0, 7), rock=(-5 + 3 * wave(t), 5 * wave(t, 1, 0.2), 0), body=(-5 + 4 * wave(t, 1, 0.1), 7 * wave(t, 1, 0.3), 0),
                     head=(8 + 5 * wave(t, 2), 0, 14 * wave(t, 1, 0.1)),
                     hat=(4 * wave(t, 2, 0.1), 0, 0), wrist=(-27 + 2 * wave(t), -14 + 2 * wave(t, 1, 0.25), 34 + 2 * wave(t, 2)), hang=(10 * wave(t, 1, 0.1), 8 * wave(t, 1, 0.3), 0),
                     tines=tuple(24 + 16 * wave(t, 2, k / 3) for k in range(3)), hand=(21 + 2 * wave(t, 2), -7, 35 + 3 * wave(t, 2, 0.25)), tash=(10 * wave(t, 2), 10 * wave(t, 2)))
            act(p, c, belt=PITCH * t)

        def fly(p, t):
            """Thrown: the claw goes round and takes the rest of it along."""
            a = 2 * math.pi * t
            c = dict(stand, root=(0, 0, 12), body=(-10 + 5 * math.sin(a), 8 * math.cos(a), 6 * math.sin(a)), head=(-12 + 8 * math.sin(a + 1.4), 0, 12 * math.cos(a)),
                     cap=(0, 0, 1.2 + 0.8 * math.sin(a)), hat=(8 * math.sin(a), 0, 0),
                     wrist=(-34 + 6 * math.cos(a), -4 + 9 * math.sin(a), 48 + 8 * math.sin(a + 1.0)), hang=(-60 + 35 * math.sin(a), 25 * math.cos(a), 0), tines=(40, 40, 40),
                     hand=(22, -4 + 5 * math.cos(a), 36 + 4 * math.sin(2 * a)), tash=(18 * math.sin(2 * a), 18 * math.sin(2 * a + 1)), flap=40)
            act(p, c, belt=PITCH * t)

        def hit(p, t):
            """It takes the knock on its belly: the hat jumps, the moustache flies up, the tracks grind back."""
            x = t * 0.45
            c = swing(x, (0, stand), (0.07, {"body": (-13, 3, 7), "rock": (-4, 0, 0), "roll": -1.8, "wrist": (-28, -17, 35), "hang": (-16, 6, 0), "tines": (34, 34, 34),
                                             "hand": (21, -7, 27), "tash": (26, 26)}, "snap"),
                      (0.10, {"head": (-14, 4, -8), "cap": (0, 0.4, 2.2), "hat": (-12, 0, 0)}, "snap"),
                      (0.20, {"rock": (1.2, 0, 0), "cap": (0, 0, 0), "body": (-5, 1, 3), "tash": (-8, -8)}, "in"), (0.45, stand))
            act(p, add(c, body=(3 * ring(x - 0.2, 9, 6) * smooth((0.45 - x) / 0.1), 0, 0), hat=(5 * ring(x - 0.2, 10, 6) * smooth((0.45 - x) / 0.1), 0, 0)))

        def die(p, t):
            """The engine coughs, coughs again, and stops. The claw drops like a dead weight and pulls it over; the hat comes down over its eyes."""
            x = t * 1.5
            down = {"wrist": (-29, -17, 3.0), "hang": (-78, 0, -24), "tines": (26, 20, 30), "bend": (-0.9, 0.5, 0.05), "body": (15, -13, -9), "sink": 2.6,
                    "hand": (21.0, -1.0, 15.5), "elbow": (1, 0.6, -0.2), "roll": 0.8}
            c = swing(x, (0, stand),
                      (0.09, {"body": (-7, 0, 3), "sink": -1.6, "head": (-14, 0, 6), "tash": (18, 22), "cap": (0, 0, 1.6), "rock": (-1.6, 0, 0), "hand": (21.5, -3.5, 24.0)}, "snap"),
                      (0.22, {"body": (5, 0, 0), "sink": 1.2, "head": (10, 0, -4), "tash": (-8, -8), "cap": (0, 0, 0), "rock": (0, 0, 0), "wrist": stand["wrist"],
                              "hang": stand["hang"], "tines": stand["tines"]}, "in"),
                      (0.32, {"body": (-13, 6, 6), "sink": -2.4, "head": (-24, 0, 10), "tash": (30, 30), "cap": (0, 0.4, 2.6), "rock": (-3.4, 0, 0),
                              "wrist": (-31, -14, 42), "hang": (-24, 10, 0), "tines": (46, 46, 46), "bend": stand["bend"],
                              "hand": (23.5, -4.5, 33), "elbow": stand["elbow"], "roll": 0}, "snap"),
                      (0.46, {"body": (-10, 5, 4), "sink": -1.2, "head": (-18, 0, 8), "tash": (16, 16), "cap": (0, 0.2, 0.0), "rock": (-1.0, 0, 0), "wrist": (-31, -15, 43), "hang": (-34, 8, -8)}),
                      (0.66, {**down, "head": (0, -6, 6), "rock": (0, -6.5, 0), "tash": (6, 6)}, "in"),
                      (0.86, {"rock": (0, 0.0, 0), "head": (13, -8, -8), "tash": (-6, -6), "cap": (0, -0.5, -0.4), "hat": (3, 0, 0)}, "in"),
                      (0.95, {"cap": (0, -0.5, -0.4), "hat": (4, 0, 0)}),
                      (1.12, {"cap": (0.3, -2.0, -3.0), "hat": (15, -5, 0)}, "in"),
                      (1.5, {**down, "head": (15, -9, -8), "rock": (0, 0, 0), "tash": (-7, -7), "cap": (0.3, -2.0, -3.0), "hat": (15, -5, 0)}))
            calm = smooth((1.42 - x) / 0.2)
            thud, sag, clonk = ring(x - 0.66, 9, 5.5) * calm, ring(x - 0.86, 9, 6) * calm, ring(x - 1.12, 12, 7) * calm
            add(c, rock=(0, -2.2 * hump(x, 0.88, 1.02), 0), body=(4 * thud + 2.4 * sag, 2 * sag, 0), sink=0.8 * thud, head=(8 * sag + 3 * clonk, 0, 0),
                hat=(5 * clonk, 0, 0), cap=(0, 0, 0.9 * abs(clonk)),
                flap=60 * hump(x, 0.04, 0.18) + 64 * hump(x, 0.27, 0.50), tines=(10 * thud,) * 3)
            act(p, engine(c, 7 * x, smooth((0.5 - x) / 0.2)))

        def rise(p, t):
            """Slams down on its tracks, squashes, and bounces up."""
            x = t * 0.8
            low = {"sink": 3.0, "body": (13, 0, 0), "head": (8, 0, 0), "tash": (-16, -16), "wrist": (-29, -17, 24.0), "tines": (40, 40, 40), "hand": (20.5, -2.0, 17.0),
                   "cap": (0, 0, 0), "rock": (0, 0, 0), "root": (0, 0, 0)}
            c = swing(x, (0, {**stand, **low}), (0.10, low),
                      (0.22, {"root": (0, 0, 2.6), "sink": -2.6, "body": (-9, 0, 0), "head": (-18, 0, 0), "tash": (22, 22), "wrist": (-29, -13, 41), "tines": (6, 6, 6),
                              "hand": (20, -7, 30), "rock": (-3, 0, 0), "cap": (0, 0, 1.0)}, "out"),
                      (0.30, {"cap": (0, 0, 3.4)}, "out"), (0.34, {"root": (0, 0, 0), "rock": (0, 0, 0)}, "in"),
                      (0.42, {"sink": 1.5, "body": (6, 0, 0), "head": (6, 0, 0), "tash": (-8, -8), "cap": (0, 0, 0), "wrist": (-25.6, -14.5, 28.6),
                              "tines": (18, 18, 18), "hand": (20.4, -4, 21.0)}, "in"),
                      (0.58, {"sink": -0.6, "body": (-2.5, 0, 0), "head": (-7, 0, 0), "tash": (4, 4)}), (0.8, stand))
            add(c, flap=50 * hump(x, 0.0, 0.16) + 30 * hump(x, 0.36, 0.5), hat=(6 * ring(x - 0.42, 10, 6) * smooth((0.8 - x) / 0.2), 0, 0))
            act(p, c)

        def taunt(p, t):
            """Thumps the claw down for silence. You! You! Off my dock!"""
            x = t * 1.6
            planted = {"wrist": (-26.5, -16.5, 26.0), "hang": (0, 0, 0), "tines": (22, 22, 22)}
            jab, back = {"hand": (19.8, -15.0, 35.4), "elbow": (1, 0.3, -0.5)}, {"hand": (22.4, -7.0, 32.5)}
            c = swing(x, (0, stand),
                      (0.18, {"wrist": (-28, -14, 43), "hang": (-10, 0, 0), "tines": fist, "body": (-7, 4, -6), "sink": -1.4, "head": (-12, 0, 6), "tash": (16, 16), "rock": (-2, 0, 0)}, "out"),
                      (0.32, {**planted, "body": (5, -3, -4), "sink": 1.4, "head": (4, 0, 2), "tash": (-6, -6), "rock": (0, 0, 0), "hand": tuple(WRIST2),
                              "elbow": stand["elbow"], "finger": 100}, "in"),
                      (0.46, {**back, "elbow": (1, 0.3, -0.2), "finger": 0, "body": (-5, 0, 4), "head": (-8, 0, -4), "tash": (4, 4), "sink": 0}),
                      (0.56, {**jab, "body": (13, 0, -15), "head": (-12, 0, 12), "tash": (4, 24), "sink": 0.4}, "in"),
                      (0.68, {**back, "body": (7, 0, -9), "head": (-5, 0, 7), "tash": (-2, 6)}),
                      (0.77, {**jab, "body": (15, 0, -16), "head": (-14, 0, 13), "tash": (4, 26)}, "in"),
                      (0.92, {"hand": (21.4, -11.0, 34.5), "body": (12, 0, -13), "head": (-10, 0, 10), "tash": (-4, 10), "elbow": (1, 0.3, -0.5)}),
                      (1.06, {"hand": (30.5, -5.5, 33.0), "elbow": (0.2, 0.4, -1), "body": (0, 5, 8), "head": (-10, 5, -6), "tash": (24, 24), "sink": -0.8}, "back"),
                      (1.24, {**planted, "hand": (30.5, -5.0, 32.0), "elbow": (0.2, 0.4, -1), "body": (0, 5, 7), "head": (-10, 5, -5), "tash": (10, 10), "finger": 0}),
                      (1.6, stand))
            calm = smooth((1.6 - x) / 0.2)
            thud, one, two = ring(x - 0.32, 9, 6) * calm, ring(x - 0.56, 14, 8), ring(x - 0.77, 12, 8) * calm
            add(c, body=(4 * thud + 2 * one + 2 * two, 0, 0), sink=0.8 * thud, head=(7 * thud + 4 * one + 4 * two, 0, 0), cap=(0, 0, 1.4 * abs(thud)),
                tash=(10 * thud, 10 * thud), flap=46 * hump(x, 0.32, 0.48) + 30 * hump(x, 1.0, 1.2),
                hat=(6 * thud + 3 * one + 3 * two, 0, 0))
            act(p, engine(c, 10 * t))

        def cheer(p, t):
            """Hoist away: the claw pumps overhead, and the little finger goes round like a crane signaller's."""
            pump = 0.5 - 0.5 * math.cos(4 * math.pi * t)
            a, late = 4 * math.pi * t, 0.5 - 0.5 * math.cos(4 * math.pi * t - 0.9)
            c = dict(stand, rock=(0, 2.0 * wave(t), 0), sink=1.0 - 2.6 * pump, body=(-7 - 3 * pump, 5 + 3 * pump, 5 * wave(t)),
                     head=(-12 - 5 * late, 5 * wave(t, 1, 0.1), -6), cap=(0, 0, 1.4 * max(0.0, wave(2 * t, 1, -0.25))),
                     tash=(4 + 12 * late, 4 + 12 * late), wrist=(-24, -5, 50 + 10 * pump), hang=(-172 + 8 * pump, 0, 0), bend=(-0.8, 0.6, -0.1), tines=(44 - 56 * late,) * 3,
                     hand=(22.0 + 1.6 * math.cos(a), -5.0 + 1.6 * math.sin(a), 41.0), elbow=(1, 0.4, -0.6), finger=0)
            act(p, engine(c, 7 * t))

        def grab(p, t):
            """The warning: it rears back, the claw goes up over its shoulder and opens, it takes aim. At 1.3 s it has one."""
            x = t * 2.0
            cocked = {"wrist": (-25, 9, 59), "hang": (-70, 0, 20), "tines": (52, 52, 52), "body": (-12, 4, -26), "rock": (-5, 0, 0), "roll": -1.6, "sink": -1.8,
                      "head": (9, 0, 8), "hand": (20.4, -14.8, 34.6), "elbow": (1, 0.3, -0.5),
                      "finger": 0, "tash": (12, 12), "bend": (-0.8, 0.6, 0.0), "winch": -30}
            f = 1 / 30  # the strike is posed frame by frame
            caught = {**grip((-6, -34, 13), -24, 0, 0), "tines": (0, 0, 0), "body": (0, 6, 19), "roll": 1.2, "sink": 1.8, "head": (6, 0, -15), "rock": (1.6, 0, 0)}
            c = swing(x, (0, stand),
                      (0.14, {"head": (12, 0, -14), "body": (3, 0, -5), "tash": (14, 14), "tines": (22, 22, 22)}, "back"),
                      (0.40, {"wrist": (-41, -6, 45), "hang": (-34, 0, 6), "bend": (-0.6, 0.6, 0.5), "hand": (22.6, -8.0, 28.0), "elbow": (1, 0.4, 0)}),
                      (0.70, {**cocked, "tines": (30, 30, 30)}), (0.80, {"tines": (52, 52, 52)}, "back"),
                      (1.13, {**cocked, "wrist": (-25.4, 10.6, 59.4), "body": (-13, 4, -29), "head": (10, 0, 10)}),
                      (36 * f, {"wrist": (-24, -7, 59), "hang": (-60, 0, 14), "bend": (-0.8, 0.5, 0.3), "body": (-8, 8, -8), "rock": (0, 0, 0), "sink": 0, "hand": (25.0, -5.5, 31.0)}, "in"),
                      (37 * f, {"wrist": (-15, -23, 51), "hang": (-42, 0, 6), "body": (-3, 8, 8), "tines": (52, 52, 40)}, "linear"),
                      (38 * f, {**grip((-6.4, -35.8, 20.5), -30, 0, 0), "tines": (52, 52, 6), "body": (0, 7, 16), "hand": (21, 3, 25)}, "linear"),
                      (39 * f, {**caught, "bend": (-0.6, 0.4, 0.7), "finger": 100, "elbow": stand["elbow"]}, "linear"),
                      (1.42, {**caught, "body": (1, 5, 20), "rock": (3.0, 0, 0), "sink": 2.4, "winch": 0}),
                      (1.54, {**grip((-8, -34.5, 19), -22, 0, 0), "tines": (-3, -3, -3), "body": (-5, 6, 14), "rock": (0, 0, 0), "sink": 0.4, "head": (2, 0, -14), "bend": (-0.7, 0.5, 0.5)}),
                      (1.61, {**grip((-9, -34.5, 18), -22, 0, 0), "body": (-2, 6, 14), "sink": 1.2, "hand": (21, -4, 25)}),
                      (1.80, {**grip((-18, -27, 47), -34, 0, 0), "body": (-10, 8, 6), "rock": (-5, 0, 0), "roll": -0.6, "sink": -2.0, "tash": (18, 18)}, "smooth"),
                      (1.90, {**grip((-16.0, -14.0, 59.4), -40, 0, 0), "rock": (0.0, 0, 0), "winch": 360}),
                      (2.0, dict(up, winch=360)))
            nerves = track(x, (0.76, 0), (1.1, 1), (1.15, 0))
            shut = ring(x - 1.30, 12, 7) * smooth((1.9 - x) / 0.2)
            add(c, wrist=(0.8 * wave(9 * x) * nerves, 0, 0.8 * wave(11 * x) * nerves), body=(0.9 * wave(11 * x) * nerves + 3 * shut, 0, 0),
                tines=(5 * wave(13 * x) * nerves,) * 3, tash=(7 * wave(12 * x) * nerves + 12 * shut,) * 2,
                hat=(2 * wave(11 * x, 1, 0.3) * nerves + 7 * shut, 0, 0), cap=(0, 0, 1.4 * abs(shut)), flap=40 * hump(x, 1.13, 1.3) + 50 * hump(x, 1.6, 1.8))
            act(p, engine(c, 12 * t, smooth((2.0 - x) / 0.1)))

        def hoist(p, t):
            """It has one, right by its face: a good look, a good shake, a chuckle."""
            x = t * 1.2
            shake = hump(x, 0.06, 0.52)
            laugh = hump(x, 0.54, 1.18)
            jig, ha = wave(x - 0.06, 5.0), wave(x - 0.54, 6.25)
            c = dict(up)
            add(c, wrist=(2.6 * jig * shake, 0, 0.8 * wave(x - 0.06, 10) * shake), hang=(0, 11 * jig * shake, 0),
                body=(-3.0 * laugh + 1.6 * ha * laugh, -1.4 * jig * shake, 0), sink=0.8 * ha * laugh, head=(-5 * laugh + 3.5 * ha * laugh, 4 * laugh, 4 * jig * shake),
                tash=(15 * ha * laugh + 5 * laugh, 12 * ha * laugh + 1 * laugh), hat=(4 * wave(x - 0.60, 6.25) * laugh, 0, 0),
                cap=(0, 0, 0.5 * laugh * abs(wave(x - 0.60, 3.125))), hand=(0, 0.8 * ha * laugh, 1.3 * ha * laugh))
            act(p, engine(c, 7 * t))

        def hurl(p, t):
            """Winds back, whips over and lets go at 0.4 s. Then it dusts itself off."""
            x = t * 1.1
            f = 1 / 30  # the whip is posed frame by frame
            c = swing(x, (0, up),
                      (0.24, {"wrist": (-28, 12, 49), "hang": (-150, 0, 8), "bend": (-0.8, 0.5, 0.2), "body": (-14, 0, -27), "rock": (-6, 0, 0), "roll": -1.8,
                              "sink": 0.6, "head": (4, 0, 9), "hand": (20.8, -14.4, 34.6),
                              "elbow": (1, 0.2, -0.5), "tash": (0, 14)}),
                      (10 * f, {**grip((-18, -8, 49), -96, 0, 5), "body": (-5, 11, -14), "head": (0, 6, 6), "rock": (-2.0, 0, 0), "tash": (0, -8)}, "in"),
                      (11 * f, {**grip((-15.6, -19.6, 47.2), -76, 0, 2), "body": (1, 13, -5), "head": (-4, 7, 2), "rock": (0.6, 0, 0), "tines": (0, 0, 0), "roll": 0.6}, "linear"),
                      (12 * f, {**grip((-12, -30, 48), -65, 0, 0), "body": (8, 12, 6), "head": (-8, 6, -4), "rock": (2.6, 0, 0), "tines": (54, 54, 54), "roll": 1.8,
                                "sink": -1.6, "bend": (-0.8, 0.3, 0.3)}, "linear"),
                      (13 * f, {**grip((-9.6, -39, 49.6), -52, 0, 4), "body": (12, 9, 13)}, "linear"),
                      (0.55, {"wrist": (0, -39, 38), "hang": (-20, 0, 20), "body": (9, 3, 28), "rock": (5.0, 0, 0), "roll": 2.8, "head": (-10, 0, -14),
                              "hand": (21, 5, 25), "sink": 0.8, "bend": (-0.6, 0.4, 0.7), "tash": (4, 4), "elbow": (1, 0.5, 0)}, "out"),
                      (0.63, {"hand": (25.0, -2.5, 27.0)}),
                      (0.70, {"wrist": (-24, -21, 38), "hang": (4, 0, 0), "tines": (30, 30, 30), "hand": (21.6, -10.5, 32.0), "elbow": (1, 0.4, -0.2),
                              "palm": (-26, 0, 0), "finger": 40, "body": (-4, 0, 4), "rock": (-1.8, 0, 0), "roll": 0.6,
                              "head": (4, 0, 6), "bend": stand["bend"]}),
                      (0.76, {"palm": (34, 0, 0), "tines": (-10, -10, -10), "rock": (0, 0, 0)}, "in"),
                      (0.82, {"palm": (-26, 0, 0), "tines": (30, 30, 30), "wrist": (-24.6, -16, 34)}), (0.88, {"palm": (34, 0, 0), "tines": (-10, -10, -10)}, "in"),
                      (0.92, {"head": (0, 0, 4), "body": (-3, 0, 2), "hand": (21.6, -10.0, 30.0), "finger": 40}), (1.1, stand))
            calm = smooth((1.1 - x) / 0.2)
            snap = ring(x - 0.56, 9, 6) * calm
            add(c, body=(3 * snap, 0, 0), hat=(8 * snap, 0, 0), cap=(0, 0, 1.6 * abs(snap)), tash=(12 * snap, 12 * snap), flap=50 * hump(x, 0.24, 0.42))
            act(p, engine(c, 7 * t))

        made = {"idle": (2.8, idle), "walk": (0.8, walk), "attack": (1.6, attack), "held": (0.8, held), "fly": (0.5, fly), "hit": (0.45, hit), "die": (1.5, die), "rise": (0.8, rise),
                "taunt": (1.6, taunt), "cheer": (1.1, cheer), "grab": (2.0, grab), "hoist": (1.2, hoist), "hurl": (1.1, hurl)}
        return trail(bones, made, [(f"Tash{side}", tuple(HEAD + Vector((13.0 * m, -7.0, -10.0))), 34, 16) for side, m in SIDES], damp=0.3)

    points = {clip: (clip, "Claw", tuple(GRIP)) for clip in ("grab", "hoist", "hurl")}
    return s, parents, clips, dict(texture=1024, ao=9.0, roughness=0.4, metallic=0.3, points=points)


ROBOTS = {"Foreman": foreman}
