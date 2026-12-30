"""The gloves you wear in Palmkeep: the great steel hand of the title picture (the_palm.py), your size. Black fingers with pale
armour down their backs, a lamp in every fingertip, a reactor on the back of the hand and one in the palm, a gauntlet to the elbow.

One model, "Glove", with a child for every kind of part. The game hangs them on the joints ARKit finds (GameController+Gloves):
  Finger1, Finger2, Finger3   a finger's three bones, from the knuckle out. Finger3 is the fingertip.
  Thumb1                      the thumb's first, in the ball of the thumb. (Its other two are Finger2 and Finger3.)
  PalmR, PalmL                a right and a left hand from the wrist to the knuckles
  Web                         the gusset from the palm to the thumb's middle joint
  Arm                         the gauntlet, from the wrist to the elbow

Every part has its own origin at the joint it turns about, lies along +Y toward the fingertips and has the back of the hand at
+Z. (In the game: along -Z, back of the hand +Y.) They're posed here side by side, so none shades another in the bake.

Part of own_models.py. LOOK=<folder> on its own renders a hand wearing them:
  LOOK=<folder> blender -b --factory-startup -noaudio --python tools/assets/own_gloves.py -- <out_dir>
"""
import math
import os
import sys

from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)

from model_kit import SIDE, Shape  # noqa: E402

RIGHT = ((0, 1, 0), (0, 0, 1), (1, 0, 0))   # draws (y, z) and stands it up along +X
DOWN = ((1, 0, 0), (0, -1, 0), (0, 0, -1))  # draws the palm's side, seen from below

# A grown hand, in millimetres: how long the model's bones are, and where its knuckles stand (a right hand, back up, thumb on
# the left). The game stretches each part to yours.
FINGER = (44.0, 27.0, 24.0)
THUMB = 46.0
KNUCKLES = {"index": (-24, 92, 2), "middle": (-3, 95, 4), "ring": (16, 89, 2.5), "little": (33, 78, -1)}
SPAN = 57.0      # from the index finger's knuckle to the little one's, across the hand
ARM = 240.0      # from the wrist to the elbow
WEB = 40.0       # from inside the palm to the thumb's middle joint
PALM = 95.0      # from the wrist to the middle finger's knuckle
BALL = 16.5      # the wrist's joint: a barrel lying across it, this far from its axle all round. Bend the hand up or down and it's the
                 # same barrel, so nothing on the hand that's further out than this ever has it poke through.


def skin(s, stations, paint, **kw):
    """A closed hull through cross-sections, each a whole loop [(x, y, z)] with as many points as the others.
    paint(k, i): the face between stations k and k + 1 at point i."""
    n = len(stations[0])
    verts = [p for loop in stations for p in loop]
    faces, colours = [], []
    for k in range(len(stations) - 1):
        for i in range(n):
            j = (i + 1) % n
            faces.append((k * n + i, k * n + j, (k + 1) * n + j, (k + 1) * n + i))
            colours.append(paint(k, i))
    faces += [tuple(range(n)), tuple(range(len(verts) - n, len(verts)))]
    colours += [paint(0, 0), paint(len(stations) - 2, 0)]
    s.solid(verts, faces, colours, **({"curved": True, "sharp": 32, "foot": True, "bevel": 0.6} | kw))


def oval(wide, high, low, y, n=12, square=0.45, lift=0.0):
    """A loop round a limb at y: `high` over its middle, `low` under it, its corners as square as asked."""
    loop = []
    for i in range(n):
        a = 2 * math.pi * (i + 0.5) / n - math.pi / 2
        c, z = math.cos(a), math.sin(a)
        soft = 2 / (2 + 3 * square)
        x = math.copysign(abs(c) ** soft, c) * wide
        loop.append((x, y, math.copysign(abs(z) ** soft, z) * (high if z > 0 else low) + lift))
    return loop


# MARK: Fingers

def drum(s, r, half):
    """The joint a bone turns on: a ribbed rubber roller between two steel caps with a hub in them."""
    side = [(0, -half + 0.4), (0.34 * r, -half + 0.4), (0.42 * r, -half + 1.1), (0.62 * r, -half + 1.1), (0.70 * r, -half), (0.90 * r, -half), (0.99 * r, -half + 1.0), (0.99 * r, -half + 2.4),
            (0.90 * r, -half + 2.8)]
    paint = ["steel", "dark", "dark", "dark", "steel", "steel", "steel", "dark"]
    ribs = [(0.90 * r, -half * 0.45), (0.96 * r, -half * 0.35), (0.96 * r, half * 0.35), (0.90 * r, half * 0.45)]
    with s.frame(*RIGHT):
        s.lathe(side + ribs + [(x, -z) for x, z in reversed(side)], 18, paint + ["rubber"] * 5 + paint[::-1], bevel=0)


def bone(s, long, wide, plate, tip=False):
    """One bone of a finger: the joint at its near end, a black channel round it, pads under it, armour down its back and a line of
    light either side. plate: how wide the armour is at each end."""
    w = wide / 2
    drum(s, w * 0.90, w * 0.90)
    a, b = w * 0.62, long + (2.4 if tip else -w * 0.52)

    def loop(y, k, drop=0.0):
        return oval(w * k, w * 0.90 * k, w * 0.86 * k, y, square=0.35, lift=drop)
    if tip:
        ends = [loop(long * 0.62, 0.97), loop(long * 0.86, 0.86, -0.3), loop(b, 0.56, -0.8)]
    else:
        ends = [loop(b - 3.2, 0.98), loop(b, 0.84)]
    skin(s, [loop(a, 0.84), loop(a + 3.0, 1.0), *ends], lambda k, i: "rubber" if i in (11, 0, 1, 2, 3) and k in (1, 2) else "dark", bevel=0.5)
    # Pads.
    low, high = a + 3.4, (long * 0.80 if tip else b - 2.6)
    n = 2 if high - low < 20 else 3
    step = (high - low) / n
    for i in range(n):
        with s.at(0, low + step * (i + 0.5), -w * 0.80), s.frame(*DOWN):
            s.box(w * 1.12, step * 0.80, w * 0.22, "rubber", top=(0.84, 0.72, 0, 0), bevel=0.35, foot=True)
    # Armour: a wedge that rises to a ridge, cut off square where the next joint starts.
    near, far = plate
    top = w * 0.80
    p, q = a + 0.6, (long * 0.52 if tip else b - 0.4)
    with s.at(z=top):
        s.extrude([(-near * 0.36, p), (near * 0.36, p), (near * 0.5, p + 3.0), (far * 0.5, q - 2.2), (far * 0.36, q), (-far * 0.36, q), (-far * 0.5, q - 2.2), (-near * 0.5, p + 3.0)],
                  w * 0.34, "hull", top=(0.80, 0.93, 0, 0), bevel=0.55)
    # A line of light down either side.
    for m in (-1, 1):
        s.bar((m * w * 0.985, a + 5.0, w * 0.20), (m * w * 0.985, (long * 0.56 if tip else b - 4.0), w * 0.20), 1.25, 0.7, "light", up=(m, 0, 0.12), sink=0.25, bevel=0)
    if not tip:
        return a, b, top + w * 0.34
    # The fingertip: a lamp under a steel rim, where a nail would be, and a band of light round the end of the finger.
    with s.at(0, long * 0.80, w * 0.60, pitch=-13):
        s.extrude([(-w * 0.52, -4.6), (w * 0.52, -4.6), (w * 0.60, -3.2), (w * 0.50, 4.0), (w * 0.26, 5.4), (-w * 0.26, 5.4), (-w * 0.50, 4.0), (-w * 0.60, -3.2)], w * 0.34, "steel",
                  top=(0.88, 0.90, 0, 0), bevel=0.4)
        with s.at(z=w * 0.34 - 0.25):
            s.extrude([(-w * 0.36, -3.2), (w * 0.36, -3.2), (w * 0.40, -2.2), (w * 0.33, 2.8), (w * 0.16, 3.9), (-w * 0.16, 3.9), (-w * 0.33, 2.8), (-w * 0.40, -2.2)], 0.55, "light", bevel=0)
    return a, b, top


def fingers(s):
    with s.child("Finger1", (0, 0, 0)):
        a, b, top = bone(s, FINGER[0], 20.6, (15.6, 12.2))
        # The knuckle guard, standing over the joint, and a slot of light down the armour behind it.
        with s.at(0, 1.4, 0), s.frame(*SIDE):
            guard = [(-9.4, 4.0), (-7.4, 9.0), (-1.4, 12.2), (6.6, 12.6), (9.6, 10.2), (9.6, 7.0), (-4.0, 6.0)]
            for m, wide, paint in ((0, 12.4, "hull"),):
                with s.at(0, 0, -wide / 2):
                    s.extrude(guard, wide, paint, bevel=0.8, foot=True)
        with s.at(0, 1.4, 0), s.frame(*SIDE), s.at(0, 0, -1.3):
            s.extrude([(-7.0, 9.6), (-1.3, 12.7), (6.4, 13.1), (6.4, 12.0), (-1.2, 11.4), (-6.4, 8.6)], 2.6, "grey", bevel=0.25, foot=True)
        s.bar((0, a + 9.0, top), (0, b - 4.4, top), 2.0, 0.7, "light", up=(0, 0, 1), sink=0.35, bevel=0)
    with s.at(60), s.child("Finger2", (60, 0, 0)):
        bone(s, FINGER[1], 19.0, (12.8, 10.8))
    with s.at(120), s.child("Finger3", (120, 0, 0)):
        bone(s, FINGER[2], 17.4, (10.8, 9.4), tip=True)


def thumb(s):
    """The thumb's first bone: a stout one, half in the ball of the thumb, with a shoulder of armour."""
    with s.at(190), s.child("Thumb1", (190, 0, 0)):
        def loop(y, wide, high, low):
            return oval(wide, high, low, y, square=0.35)
        skin(s, [loop(-9, 9.0, 8.0, 8.5), loop(-4, 12.6, 11.0, 12.0), loop(16, 13.4, 11.4, 12.6), loop(32, 12.2, 10.6, 11.4), loop(THUMB - 4.5, 9.8, 9.0, 9.0)],
             lambda k, i: "rubber" if i in (11, 0, 1, 2, 3) and k in (1, 2) else "dark", bevel=0.6)
        with s.at(0, 0, 9.4):
            s.extrude([(-6.0, -2.5), (6.0, -2.5), (9.4, 2.4), (9.0, 21.0), (6.4, 33.5), (4.0, 36.5), (-4.0, 36.5), (-6.4, 33.5), (-9.0, 21.0), (-9.4, 2.4)], 4.2, "hull", top=(0.80, 0.93, 0, 0), bevel=0.7)
            with s.at(0, 0, 3.9):
                s.extrude([(-2.6, 3.0), (2.6, 3.0), (2.6, 8.2), (1.0, 10.4), (1.0, 28.0), (-1.0, 28.0), (-1.0, 10.4), (-2.6, 8.2)], 0.6, "light", bevel=0)
        for i in range(3):
            with s.at(0, 4.0 + 9.6 * i, -11.6), s.frame(*DOWN):
                s.box(15.0 - i, 7.8, 2.4, "rubber", top=(0.86, 0.74, 0, 0), bevel=0.4, foot=True)


# MARK: The hand

def reactor(s, r):
    """A lamp in a steel seat: the one on the back of the hand and the one in the palm."""
    s.lathe([(r * 1.34, 0), (r * 1.34, 1.0), (r * 1.22, 1.9), (r * 1.02, 1.9), (r * 0.98, 1.0), (r * 0.86, 1.0), (r * 0.86, 1.35), (r * 0.52, 1.35), (r * 0.50, 0.9), (r * 0.40, 0.9), (r * 0.36, 1.7), (0, 1.9)], 24,
            ["grey", "steel", "steel", "steel", "dark", "dark", "light", "dark", "dark", "steel", "light"], bevel=0)


def palm(s):
    """A right hand from the wrist to the knuckles: a black body, armour over its back round a reactor, a tray for the flicks you have
    left (the game puts the lights in it), pads and a second reactor in the palm."""
    # The line of the knuckles falls away to the little finger, and so does the front of the hand.
    def front(x):
        return 94.0 if x < 2 else 94.0 - (x - 2) * 0.42

    def loop(k, x0, x1, high, low):
        """One cross-section: from x0 (the thumb's side) to x1, k of the way to the knuckles."""
        wide, mid = (x1 - x0) / 2, (x1 + x0) / 2
        return [(x + mid, -4.0 + (front(x + mid) + 4.0) * k, z) for x, _, z in oval(wide, high, low, 0, n=16, square=0.75)]
    stations = [loop(0.0, -20, 21, 10.0, 11.0), loop(0.06, -26, 27, 12.6, 14.0), loop(0.28, -33.5, 35, 13.8, 16.4), loop(0.62, -38, 41, 14.4, 15.4),
                loop(0.90, -38.5, 45, 13.6, 13.8), loop(0.985, -36, 42.5, 10.8, 11.0)]
    skin(s, stations, lambda k, i: "rubber" if i in (15, 0, 1, 2, 3, 4, 5, 6) and 0 < k < 4 else "dark", bevel=0.8)

    def armour(points, thick, lean=0.0, paint="hull", z=12.2, at=(0, 0), light=None, top=(0.93, 0.94, 0, 0)):
        with s.at(at[0], at[1], z, roll=lean):
            s.extrude([(x - at[0], y - at[1]) for x, y in points], thick, paint, top=top, bevel=0.7)
            if light:
                with s.at(z=thick - 0.3):
                    s.extrude([(x - at[0], y - at[1]) for x, y in light], 0.75, "light", bevel=0)
    # A shield down the middle: a wide shoulder behind the knuckles, a waist, a tail to the wrist. Black shows round it...
    mid = (1.0, 40.0)
    armour([(-9.5, 5.0), (11.5, 5.0), (15.5, 17.0), (22.5, 30.0), (22.5, 50.0), (17.0, 62.5), (-15.0, 65.5), (-20.5, 52.0), (-20.5, 31.0), (-13.5, 17.0)], 3.4, z=12.4, at=mid, top=(0.94, 0.965, 0, 0))
    with s.at(1.0, 43.5, 15.5):
        reactor(s, 9.0)
    for m in (-1, 1):
        for k in (-1, 1):
            s.bar((1.0 + m * 13.4, 43.5 + k * 5.4, 15.8), (1.0 + m * 18.4, 43.5 + k * 9.6, 15.8), 1.6, 0.6, "dark", bevel=0)
    # (vents in its tail)
    for i in range(4):
        with s.at(1.0, 10.0 + 4.0 * i, 15.5):
            s.box(11.0 + 1.5 * i, 1.9, 0.6, "dark", bevel=0)
    # ...one either side of it, leaning with the back of the hand, a line of light along each...
    armour([(-34.0, 27), (-24.6, 21), (-23.6, 32), (-23.6, 53), (-18.6, 66.0), (-33.0, 69.5), (-37.0, 58)], 3.4, lean=-15, z=11.0, at=(-29, 47), light=[(-30.6, 32), (-28.8, 31), (-28.8, 59), (-30.6, 61)])
    armour([(26.6, 21), (35.0, 28), (41.5, 51), (40.5, 60.0), (20.6, 64.5), (25.6, 53), (25.6, 32)], 3.4, lean=16, z=11.0, at=(33, 45), light=[(30.8, 32), (32.6, 33), (36.0, 55), (34.2, 56)])
    # ...and a rail down each edge of the hand.
    s.bar((-37.6, 40, -0.5), (-39.0, 84, 0.5), 10.0, 2.4, "grey", up=(-1, 0, 0), sink=0.4, top=(0.94, 0.8, 0, 0), bevel=0.6, foot=True)
    s.bar((38.0, 30, -1.0), (45.2, 70, -0.5), 10.0, 2.4, "grey", up=(1, -0.15, 0), sink=0.4, top=(0.94, 0.8, 0, 0), bevel=0.6, foot=True)
    # The socket the wrist's joint turns in (BALL): it stands clear of that all round.
    skin(s, [oval(w, h, h, y, n=20, square=0.42) for y, w, h in ((0.6, 26.4, 16.0), (2.0, 28.4, 17.6), (6.6, 29.6, 17.8), (8.6, 28.0, 15.4))], lambda k, i: ("steel", "grey", "steel")[k], bevel=0.5, sharp=24)
    # The tray behind the knuckles.
    with s.at(1.5, 73.0, 12.0, yaw=-4):
        s.box(45.0, 10.0, 3.4, "grey", top=(0.95, 0.84, 0, 0), bevel=0.6)
        with s.at(z=3.0):
            s.box(38.0, 5.6, 0.9, "rubber", bevel=0)
    for x, y in ((-16.6, 33.0), (18.6, 32.0), (-15.6, 58.6), (17.0, 56.6)):
        s.bolt(x, y, 15.7, r=1.35, h=0.6)
    # Where the fingers go in: a collar round every knuckle.
    for x, y, z in KNUCKLES.values():
        with s.at(x, y - 7.5, z - 1.4), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):
            s.ring(16, 7.0, 9.4, 3.4, "grey", bevel=0.4, foot=True)
    # The palm: pads, and the lamp the title's hand has its keep on.
    with s.frame(*DOWN):
        for points, high in (([(-4, 9), (-23, 13), (-31, 28), (-28, 46), (-15, 50), (-6, 34)], 3.4),       # the ball of the thumb
                             ([(6, 9), (24, 11), (34, 30), (38, 52), (22, 50), (14, 32)], 3.0),           # its opposite
                             ([(-35, 66), (-33, 83), (-14, 87), (-14, 66)], 2.8), ([(-11.5, 66), (-11.5, 87.5), (6.0, 87), (6.0, 66)], 2.8),
                             ([(8.5, 65), (8.5, 85.5), (24, 80), (24, 64)], 2.8), ([(26.5, 63), (26.5, 78.5), (39, 74), (40, 62)], 2.6)):
            cx, cy = sum(x for x, _ in points) / len(points), -sum(y for _, y in points) / len(points)
            with s.at(cx, cy, 13.4):
                s.extrude([(x - cx, -y - cy) for x, y in points], high, "rubber", top=0.90, bevel=0.7)
        with s.at(2.0, -52.0, 15.2):
            reactor(s, 7.4)


def web(s):
    """The gusset between the thumb and the hand: ribbed rubber, from inside the palm to the thumb's middle joint."""
    def loop(y, wide, thick):
        return oval(wide, thick, thick, y, n=12, square=0.6)
    with s.at(245), s.child("Web", (245, 0, 0)):
        rows = []
        for i in range(9):
            t = i / 8
            wide, thick = 17.0 + (8.6 - 17.0) * t, 7.4 + (6.4 - 7.4) * t
            rows += [loop(-4 + 44.0 * t, wide, thick), loop(-4 + 44.0 * t + 2.2, wide * 0.94, thick - 0.9)]
        skin(s, rows, lambda k, i: "rubber" if k % 2 else "dark", bevel=0)


def arm(s):
    """The gauntlet: the wrist's rubber joint, then armour in three lengths all the way to the elbow, where it's shut with a boot. (Shorter,
    you'd look down its open end at your own arm, or at none: the game is drawn over that.)"""
    wide = 25.5
    with s.at(scale=(1, 1, BALL / wide)), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):
        rib = [(0.0, -15.8)]
        for i in range(10):                     # ribbed like a bellows
            z = -14.85 + 3.3 * i
            r = wide * math.sqrt(1 - (z / BALL) ** 2)
            rib += [(r - 0.3, z - 0.55), (r - 0.3, z + 0.55), (min(r, wide * math.sqrt(max(0.0, 1 - ((z + 1.65) / BALL) ** 2))) - 2.0, z + 1.65)]
        s.lathe(rib[:-1] + [(0.0, 15.8)], 28, "rubber", bevel=0)
    sleeve = (("steel", -13, 27.5, 19.6), ("grey", -16, 30.5, 22.2), ("dark", -24.5, 31.8, 23.4), ("dark", -26.5, 29.8, 21.4), ("dark", -29.5, 29.8, 21.4), ("dark", -31.5, 33.5, 25.2),
              ("dark", -78, 36.5, 28.6), ("dark", -80, 34.6, 26.8), ("grey", -84, 34.6, 26.8), ("grey", -86, 38.6, 31.0), ("dark", -91, 39.0, 31.4), ("grey", -155, 43.2, 36.2), ("dark", -160, 43.6, 36.6),
              ("dark", -162, 41.0, 34.0), ("dark", -166, 41.0, 34.0), ("dark", -168, 44.5, 37.6), ("grey", -201, 45.6, 39.0), ("rubber", -206, 45.6, 39.0), ("rubber", -208, 42.4, 36.0),
              ("rubber", -212, 43.6, 37.2), ("rubber", -215, 40.6, 34.4), ("rubber", -219, 41.4, 35.0), ("rubber", -222, 37.6, 31.6), ("rubber", -226, 38.0, 32.0), ("rubber", -232, 31.0, 25.6),
              ("rubber", -235, 18.0, 14.0))
    skin(s, [oval(w, h, h * 0.94, y, n=20, square=0.42) for _, y, w, h in sleeve], lambda k, i: sleeve[k][0], bevel=0.5, sharp=24)
    # Rings of light in the grooves.
    for y, w, h in ((-28.0, 30.8, 22.4), (-82.0, 35.6, 27.8), (-164.0, 42.0, 35.0)):
        skin(s, [oval(w, h, h * 0.94, y + d, n=20, square=0.42) for d in (0.9, -0.9)], lambda k, i: "light", bevel=0)
    # Down the back of the arm: a tab that points at the hand...
    with s.at(0, -20.4, 21.6, pitch=-4):
        s.extrude([(-6, 7.5), (6, 7.5), (10, 1), (8.4, -4), (-8.4, -4), (-10, 1)], 3.4, "hull", top=(0.9, 0.9, 0, 0), bevel=0.6)
    # ...a screen let into a plate...
    with s.at(0, -54.5, 26.0, pitch=-4.2):
        s.extrude([(-12, 20.5), (12, 20.5), (17.5, 14), (20, -12), (15.5, -21), (-15.5, -21), (-20, -12), (-17.5, 14)], 4.8, "hull", top=(0.92, 0.95, 0, 0), bevel=0.8)
        with s.at(0, 0, 4.4):
            s.box(22, 25, 1.5, "grey", top=(0.95, 0.95, 0, 0), bevel=0.4)
            with s.at(z=1.3):
                s.box(18.4, 21.4, 0.6, "glass", bevel=0)
                for i, long in enumerate((11, 7, 14.4, 5, 9)):
                    with s.at(-(14.4 - long) / 2, 7.8 - 3.9 * i, 0.4):
                        s.box(long, 1.5, 0.5, "light", bevel=0)
        for x, y in ((-12.4, 16.4), (12.4, 16.4), (-15.4, -15.6), (15.4, -15.6)):
            s.bolt(x, y, 4.6, r=1.35, h=0.6)
    # ...a long shield with the lamp your cards stand over and a slot of light behind it...
    with s.at(0, -123.0, 32.6, pitch=-4.2):
        s.extrude([(-11, 34), (11, 34), (20.5, 23), (24.5, -14), (19, -28), (12, -34), (-12, -34), (-19, -28), (-24.5, -14), (-20.5, 23)], 5.4, "hull", top=(0.93, 0.965, 0, 0), bevel=0.9)
        with s.at(0, 10.0, 5.2):
            reactor(s, 9.4)
        for m in (-1, 1):
            s.bar((m * 15.0, 18.0, 5.2), (m * 19.6, -12.0, 5.2), 1.5, 0.6, "dark", bevel=0)
            s.bar((m * 4.6, -8.0, 5.2), (m * 4.6, -28.0, 5.2), 1.5, 0.6, "dark", bevel=0)
        s.bar((0, -7.0, 5.2), (0, -29.0, 5.2), 3.4, 0.8, "light", bevel=0)
        for x, y in ((-12.6, 28.0), (12.6, 28.0), (-16.6, -25.4), (16.6, -25.4)):
            s.bolt(x, y, 5.2, r=1.5, h=0.7)
    # ...and a guard over the elbow.
    with s.at(0, -186.0, 36.4, pitch=-2.2):
        s.extrude([(-16, 16), (16, 16), (24, 10), (25, -9), (17, -18), (-17, -18), (-25, -9), (-24, 10)], 6.0, "hull", top=(0.88, 0.88, 0, 0), bevel=0.9)
        for i in range(3):
            with s.at(0, 6.6 - 6.4 * i, 5.8):
                s.box(23 - 2 * i, 2.6, 0.6, "dark", bevel=0)
    # Fins down either side, a light in the long ones, and clasps underneath.
    for m in (-1, 1):
        for y, long, x, z, lit in ((-55, 40, 30.6, 14.2, False), (-123, 64, 36.6, 19.0, True), (-186, 30, 40.4, 22.0, False)):
            with s.at(m * x, y, z, roll=m * 54, yaw=m * 3.0):
                h = long / 2
                s.extrude([(-7, h), (7, h), (9.5, h - 6), (9.5, -h + 6), (5, -h), (-5, -h), (-9.5, -h + 6), (-9.5, h - 6)], 4.2, "hull", top=(0.88, 0.95, 0, 0), bevel=0.7)
                with s.at(z=3.9):
                    if lit:
                        s.extrude([(-1.1, h - 6), (1.1, h - 6), (1.1, -h + 9), (-1.1, -h + 6)], 0.8, "light", bevel=0)
                    else:
                        s.box(1.8, long - 16, 0.6, "dark", bevel=0)
        for y, z, wide in ((-54, -26.0, 13.0), (-123, -32.0, 16.0), (-186, -36.0, 16.0)):
            with s.at(m * wide * 0.80, y, z, pitch=4.0), s.frame(*DOWN):
                s.box(wide, 26.0, 3.2, "grey", top=(0.9, 0.93, 0, 0), bevel=0.6)
                for i in range(3):
                    with s.at(0, -7.0 + 7.0 * i, 2.9):
                        s.box(wide * 0.66, 2.4, 0.6, "dark", bevel=0)


def glove():
    s = Shape(83)
    fingers(s)
    thumb(s)
    for name, x, side in (("PalmR", 280, 1), ("PalmL", 400, -1)):
        with s.at(x), s.child(name, (x, 0, 0)), s.at(scale=(side, 1, 1)):
            palm(s)
    web(s)
    with s.at(520), s.child("Arm", (520, 0, 0)):
        arm(s)
    return s, dict(texture=2048, ao=7.0, roughness=0.40, metallic=0.35, floor=False, jointed=True)


MODELS = {"Glove": glove}


# MARK: A hand to look at them on

def hand(bend=(16, 22, 14), spread=(-7, -1, 5, 12), thumb_to=None, curl=None):
    """A right hand's joints as ARKit gives them (mm, wrist at the origin, back up): {name: [knuckle, ..., tip]}. bend: how far each
    joint of a finger is bent (degrees), curl: other bends for some of the fingers."""
    long = {"index": (44, 26, 24), "middle": (48, 30, 25), "ring": (45, 28, 25), "little": (35, 21, 22)}
    chains = {}
    for name, turn in zip(long, spread):
        p, down = Vector(KNUCKLES[name]), 0.0
        chain = [p.copy()]
        for length, more in zip(long[name], (curl or {}).get(name, bend)):
            down += more
            way = Matrix.Rotation(math.radians(-turn), 3, "Z") @ Matrix.Rotation(math.radians(-down), 3, "X") @ Vector((0, 1, 0))
            p = p + way * length
            chain.append(p.copy())
        chains[name] = chain
    base = Vector((-20, 20, -7))
    if thumb_to is None:
        chains["thumb"] = [base, base + Vector((-26, 33, -11)), base + Vector((-41, 60, -16)), base + Vector((-50, 85, -19))]
    else:                               # two bones and a tip that ends up there
        tip = Vector(thumb_to)
        far = tip - base
        out = (Vector((-0.8, 0.25, -0.35)) - far * (Vector((-0.8, 0.25, -0.35)).dot(far) / far.dot(far))).normalized()
        chains["thumb"] = [base, base + far * 0.42 + out * 17, base + far * 0.74 + out * 15, tip]
    return chains


def frame(way, side):
    """A part's turn: along +Y, the way the bone runs, its X as near `side` as that allows."""
    y = way.normalized()
    x = (side - y * side.dot(y)).normalized()
    return Matrix((x, y, x.cross(y))).transposed()


def wear(chains, forearm=(4, -240, -6)):
    """[(part, matrix)] for a right hand, the way the game places them, in millimetres."""
    wrist, across = Vector((0, 0, 0)), (chains["little"][0] - chains["index"][0])
    middle = (chains["middle"][0] + chains["ring"][0]) / 2
    turn = frame(chains["middle"][0] - wrist, across)
    up = turn.col[2]

    def part(name, at, turn, thick, long):
        return name, Matrix.Translation(at) @ turn.to_4x4() @ Matrix.Diagonal((thick, long, thick, 1))
    worn = [part("PalmR", wrist, turn, across.dot(turn.col[0]) / SPAN, (chains["middle"][0] - wrist).length / PALM)]
    worn.append(part("Arm", wrist, frame(wrist - Vector(forearm), across), 1, Vector(forearm).length / ARM))
    # From inside the palm, just behind the index finger's knuckle, to the thumb's middle joint.
    root = chains["index"][0].lerp(wrist, 0.42) + turn @ Vector((3, 0, -2))
    to = chains["thumb"][1] - root
    worn.append(part("Web", root, frame(to, chains["index"][0] - wrist), 1, to.length / WEB))
    stout = {"index": 1.0, "middle": 1.03, "ring": 0.98, "little": 0.88, "thumb": 1.16}
    for name, chain in chains.items():
        side = across if name != "thumb" else None
        for k, (a, b) in enumerate(zip(chain, chain[1:])):
            if name == "thumb":
                back = (up * 0.55 - across.normalized() * 0.85)
                y = (b - a).normalized()
                z = (back - y * back.dot(y)).normalized()
                turned = Matrix((y.cross(z), y, z)).transposed()
                which, nominal = (("Thumb1", THUMB), ("Finger2", FINGER[1]), ("Finger3", FINGER[2]))[k]
                worn.append(part(which, a, turned, 1.0 if k == 0 else stout[name], (b - a).length / nominal))
            else:
                worn.append(part(f"Finger{k + 1}", a, frame(b - a, side), stout[name], (b - a).length / FINGER[k]))
    return worn


def look(folder):
    """Pictures of a hand in the gloves: from where you see it, from the front, from below, a pinch, a flick and a fist."""
    import bpy
    os.makedirs(folder, exist_ok=True)
    home = bpy.data.collections["Glove"]
    parts = {o.name.split(".")[0]: o for o in home.objects}
    scene = bpy.context.scene
    for o in home.objects:
        o.hide_render = True
    # The lamps are cyan in the game.
    for m in bpy.data.materials:
        if m.name.startswith("Light") and m.use_nodes:
            for n in m.node_tree.nodes:
                if n.type == "BSDF_PRINCIPLED":
                    n.inputs["Base Color"].default_value = (0.05, 0.62, 1.0, 1)
                    n.inputs["Emission Color"].default_value = (0.10, 0.72, 1.0, 1)
                    n.inputs["Emission Strength"].default_value = 5.0
    world = bpy.data.worlds.new("Room")
    world.use_nodes = True
    sky = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    sky.inputs[0].default_value, sky.inputs[1].default_value = (0.42, 0.44, 0.50, 1), 0.55
    scene.world = world
    for name, at, size, power, colour in (("Key", (-0.5, -0.3, 0.8), 0.5, 10, (1, 0.95, 0.88)), ("Rim", (0.6, 0.7, 0.5), 0.4, 9, (0.70, 0.84, 1)), ("Low", (0.1, 0.2, -0.7), 0.6, 3, (0.9, 0.7, 1))):
        lamp = bpy.data.lights.new(name, "AREA")
        lamp.size, lamp.energy, lamp.color = size, power, colour
        o = bpy.data.objects.new(name, lamp)
        o.location = at
        o.rotation_euler = (Vector((0, 0.06, 0)) - o.location).to_track_quat("-Z", "Y").to_euler()
        scene.collection.objects.link(o)
    camera = bpy.data.cameras.new("Eye")
    camera.lens, camera.clip_start = 60, 0.01
    eye = bpy.data.objects.new("Eye", camera)
    scene.collection.objects.link(eye)
    scene.camera = eye
    scene.render.engine = "CYCLES"
    scene.cycles.device, scene.cycles.samples, scene.cycles.use_denoising = "CPU", 48, True
    scene.render.resolution_x, scene.render.resolution_y = 1100, 900
    scene.view_settings.view_transform = "AgX"
    pinch = hand(curl={"index": (46, 50, 30)}, thumb_to=(-25, 121, -48))
    flick = hand(curl={"middle": (62, 62, 38), "index": (8, 16, 8)}, thumb_to=(-7, 108, -56))
    fist = hand(curl={n: (78, 96, 58) for n in ("index", "middle", "ring", "little")}, thumb_to=(-4, 78, -46))
    shots = {
        "open-back": (hand(), (0.05, -0.36, 0.30), (0, 0.055, 0)),
        "open-side": (hand(), (-0.40, 0.02, 0.17), (-0.005, 0.05, 0)),
        "open-front": (hand(), (-0.14, 0.44, 0.16), (0, 0.06, 0)),
        "open-palm": (hand(bend=(6, 10, 6)), (0.02, -0.16, -0.42), (0, 0.05, 0)),
        "pinch": (pinch, (-0.26, -0.24, 0.24), (-0.005, 0.06, -0.015)),
        "flick": (flick, (-0.32, 0.10, 0.16), (-0.005, 0.07, -0.02)),
        "fist": (fist, (-0.10, 0.34, 0.24), (0, 0.045, -0.01)),
        "gauntlet": (hand(), (0.26, -0.36, 0.40), (0, -0.07, 0.01)),
        "yours": (hand(), (-0.17, -0.40, 0.40), (0, 0.03, 0)),
        # The wrist bent every way it goes.
        "wrist-up": (hand(), (-0.20, -0.22, 0.22), (0, 0, 0), (4, -154, -184)),
        "wrist-up-back": (hand(), (0.06, -0.10, 0.36), (0, 0, 0), (4, -154, -184)),
        "wrist-down": (hand(), (-0.20, -0.26, 0.20), (0, 0, 0), (4, -154, 184)),
        "wrist-down-palm": (hand(), (-0.16, -0.24, -0.26), (0, 0, 0), (4, -154, 184)),
        "wrist-aside": (hand(), (-0.10, -0.26, 0.30), (0, 0, 0), (100, -218, -20)),
    }
    only = os.environ.get("SHOTS")
    for name, (chains, at, aim, *forearm) in shots.items():
        if only and name not in only.split(","):
            continue
        worn = []
        for part, m in wear(chains, *forearm):
            o = parts[part].copy()
            o.hide_render, o.parent = False, None
            o.matrix_world = Matrix.Scale(0.001, 4) @ m @ Matrix.Scale(1000, 4)
            scene.collection.objects.link(o)
            worn.append(o)
        eye.location = at
        eye.rotation_euler = (Vector(aim) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = os.path.join(folder, f"glove-{name}.jpg")
        scene.render.image_settings.file_format, scene.render.image_settings.quality = "JPEG", 90
        bpy.ops.render.render(write_still=True)
        print(f"LOOK glove-{name}.jpg")
        for o in worn:
            bpy.data.objects.remove(o, do_unlink=True)


def main():
    import bpy
    from model_kit import export, finish
    out = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "/tmp/palmkeep-own"
    os.makedirs(out, exist_ok=True)
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    shape, how = glove()
    if os.environ.get("TEXTURE"):
        how["texture"] = int(os.environ["TEXTURE"])
    finish("Glove", shape, **how)
    export("Glove", out)
    for o in bpy.data.collections["Glove"].objects:
        print(f"  {o.name}: {sum(len(p.vertices) - 2 for p in o.data.polygons)} tris, {len(o.data.materials)} materials")
    if os.environ.get("LOOK"):
        look(os.environ["LOOK"])
    print("OWN_GLOVES_DONE")


if __name__ == "__main__":
    main()
