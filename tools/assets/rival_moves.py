"""How Ace moves (own_rival.py made him). Every move is a function of time that sets a stance: how his body leans, where his wrists are,
which way his hands look, each finger, his face. The game blends stances, turns his head to what he looks at and works out the arms
itself (Palmkeep/Game/RivalBody.swift does the sums of `Act`), so what's exported is the stances, not bones:

  Palmkeep/Resources/Moves/rival.moves   every stance of every move, 24 a second, two bytes a number
  Palmkeep/Game/RivalMoves.swift         which move is where in it, and what the numbers are
  tools/headless/Harness/RivalGolden.swift   where he is in some of them, for the checks

Millimetres and degrees, in the model's axes: +X his left, -Y toward you, +Z up.

  LOOK=<folder> MOVES=laugh,rage TEXTURE=512 blender -b --factory-startup -noaudio --python tools/assets/rival_moves.py -- [repository]
"""
import math
import os
import struct
import sys

from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)

from rig_kit import hump, jolt, smooth, track, wave  # noqa: E402

FPS = 24
FINGERS = ("Thumb", "Index", "Middle", "Ring", "Little")
# What a stance is made of, in the file's order: (group, names, unit). "unit": mm and degrees are kept to 1/32, the rest to 1/16000.
TORSO = [f"{b}.{a}" for b in ("waist", "chest", "neck", "head") for a in ("pitch", "roll", "yaw")]
ARM = ["x", "y", "z", "up", "ahead"]                                                       # the wrist; the shoulder, raised and pushed forward
WAY = ["fx", "fy", "fz", "bx", "by", "bz", "ex", "ey", "ez", "head", "rim"]                 # fingers, back of the hand, elbow; what it goes with
BEND = [f"{f}{k}" for f in FINGERS for k in ("1", "2", "3", "s")]
FACE = [f"{n}{s}" for n in ("top", "low") for s in "LR"], [f"{n}{s}" for n in ("slant", "brow", "frown", "smile") for s in "LR"] + ["jaw", "lookX", "lookY"]
CHANNELS = [("torso", n, 32) for n in ["x", "y", "z"] + TORSO]
for side in "LR":
    CHANNELS += [(f"arm{side}", f"{side}.{n}", 32) for n in ARM] + [(f"arm{side}", f"{side}.{n}", 16000) for n in WAY] + [(f"arm{side}", f"{side}.{n}", 32) for n in BEND]
CHANNELS += [("face", n, 16000) for n in FACE[0]] + [("face", n, 32) for n in FACE[1]]
CHANNELS += [("hat", n, 32) for n in ("tie", "hat.pitch", "hat.roll", "hat.yaw", "hat.z")]
NAMES = [n for _, n, _ in CHANNELS]
GROUPS = ("torso", "armL", "armR", "face", "hat")

# The far rim of the board, where he puts his right hand: how far in front of him and how far under his foot, in the middle of what the
# game allows. (It tells him where it really is.)
RIM_Y, RIM_Z = -262.0, -38.0


class Stance(dict):
    """All of him at one moment."""

    def __init__(self, other=None):
        super().__init__(other or {n: 0.0 for n in NAMES})

    def torso(self, waist=None, chest=None, neck=None, head=None):
        """Each (pitch, roll, yaw): pitch + leans toward you, roll + to his left, yaw + turns to his left. Added to what's there."""
        for bone, turn in (("waist", waist), ("chest", chest), ("neck", neck), ("head", head)):
            for axis, v in zip(("pitch", "roll", "yaw"), turn or ()):
                self[f"{bone}.{axis}"] += v
        return self

    def shift(self, x=0.0, y=0.0, z=0.0):
        for n, v in (("x", x), ("y", y), ("z", z)):
            self[n] += v
        return self

    def hand(self, side, at, fingers, back, elbow=(0.7, 0.6, -0.5), head=0.0, rim=0.0, shoulder=(0, 0)):
        """Where the wrist is, which way the fingers point and the back of the hand looks. head, rim: 1 goes with his head, or the board's rim."""
        m = 1 if side == "L" else -1
        self.update(zip((f"{side}.{n}" for n in ARM + WAY), (*at, *shoulder, *fingers, *back, elbow[0] * m, elbow[1], elbow[2], head, rim)))
        return self

    def grip(self, side, shape, other=None, k=0.0):
        """A shape of the fingers, or k of the way from it to another."""
        a, b = HANDS[shape], HANDS[other or shape]
        for f in FINGERS:
            for i, n in enumerate(("1", "2", "3")):
                self[f"{side}.{f}{n}"] = a[f][0][i] + (b[f][0][i] - a[f][0][i]) * k
            self[f"{side}.{f}s"] = a[f][1] + (b[f][1] - a[f][1]) * k
        return self

    def face(self, mood, other=None, k=0.0):
        a, b = FACES[mood], FACES[other or mood]
        for n in FACE[0] + FACE[1]:
            self[n] = a.get(n, 0.0) + (b.get(n, 0.0) - a.get(n, 0.0)) * k
        return self


def toward(a, b, k):
    """A stance k of the way from a to b."""
    return Stance({n: a[n] + (b[n] - a[n]) * k for n in NAMES})


HANDS = {
    "rest": {"Thumb": ((6, 12, 10), 0), "Index": ((16, 24, 14), 0), "Middle": ((22, 30, 18), 0), "Ring": ((28, 34, 20), 0), "Little": ((32, 36, 22), 0)},
    "table": {"Thumb": ((4, 14, 10), 6), "Index": ((14, 26, 18), 4), "Middle": ((15, 27, 18), 0), "Ring": ((16, 28, 18), -4), "Little": ((16, 30, 20), -9)},
    "fist": {"Thumb": ((26, 40, 40), 0), "Index": ((72, 88, 56), 0), "Middle": ((74, 90, 56), 0), "Ring": ((76, 90, 56), 0), "Little": ((76, 88, 54), 0)},
    "open": {"Thumb": ((-6, 2, 0), 12), "Index": ((-4, 4, 2), 5), "Middle": ((-4, 4, 2), 0), "Ring": ((-3, 5, 2), -5), "Little": ((-2, 6, 4), -12)},
    "flat": {"Thumb": ((2, 8, 6), 0), "Index": ((2, 6, 4), 0), "Middle": ((3, 7, 4), 0), "Ring": ((4, 8, 5), 0), "Little": ((5, 9, 6), 0)},
    "card": {"Thumb": ((24, 34, 26), 0), "Index": ((10, 10, 6), -3), "Middle": ((14, 12, 8), 3), "Ring": ((70, 82, 50), 0), "Little": ((74, 84, 50), 0)},
    "salute": {"Thumb": ((24, 38, 30), 0), "Index": ((4, 6, 4), -2), "Middle": ((6, 8, 4), 2), "Ring": ((72, 84, 50), 0), "Little": ((74, 86, 52), 0)},
    "fan": {"Thumb": ((12, 22, 14), 0), "Index": ((34, 38, 20), 0), "Middle": ((38, 42, 22), 0), "Ring": ((42, 46, 26), 0), "Little": ((46, 50, 28), 0)},
    "point": {"Thumb": ((24, 42, 34), 0), "Index": ((2, 4, 2), 0), "Middle": ((72, 88, 54), 0), "Ring": ((74, 88, 54), 0), "Little": ((74, 86, 52), 0)},
    "pinch": {"Thumb": ((22, 26, 16), 0), "Index": ((40, 44, 18), 0), "Middle": ((34, 40, 20), 0), "Ring": ((40, 46, 24), -3), "Little": ((44, 48, 26), -6)},
    "claw": {"Thumb": ((2, 26, 24), 10), "Index": ((10, 44, 34), 6), "Middle": ((10, 46, 34), 0), "Ring": ((12, 46, 34), -6), "Little": ((14, 46, 34), -13)},
}


def faces(top=(0, 0), low=(0, 0), slant=(0, 0), brow=(0, 0), frown=(0, 0), smile=(0, 0), jaw=0.0, look=(0, 0)):
    """Pairs are his left then his right. top, low: how far the lids are shut (1 and 1 meet). slant, frown: + angry. brow: mm up. smile: + up.
    look: where his eyes go, to his left and up."""
    out = {"jaw": jaw, "lookX": look[0], "lookY": look[1]}
    for name, pair in (("top", top), ("low", low), ("slant", slant), ("brow", brow), ("frown", frown), ("smile", smile)):
        out[name + "L"], out[name + "R"] = pair
    return out


FACES = {
    "cocky": faces(top=(0.55, 0.85), low=(0.10, 0.25), slant=(6, 2), brow=(3.5, -1), frown=(-8, 10), smile=(9, 3)),
    "furious": faces(top=(0.55, 0.55), low=(0.45, 0.45), slant=(24, 24), brow=(-3, -3), frown=(22, 22), smile=(-10, -10), jaw=5),
    "laughing": faces(top=(0.95, 0.95), low=(0.62, 0.62), slant=(-8, -8), brow=(5, 5), frown=(-10, -10), smile=(10, 10), jaw=17),
    "shocked": faces(top=(-0.1, -0.1), low=(-0.05, -0.05), brow=(6, 6), frown=(-14, -14), smile=(-6, -6), jaw=14),
    "beaten": faces(top=(0.75, 0.75), low=(0.05, 0.05), slant=(-20, -20), brow=(2, 2), frown=(-22, -22), smile=(-13, -13), jaw=3),
    "scheming": faces(top=(0.95, 0.60), low=(0.45, 0.30), slant=(14, 10), brow=(-2, 4), frown=(16, -4), smile=(2, 10)),
    "worried": faces(top=(0.25, 0.25), low=(0.20, 0.20), slant=(-12, -12), brow=(4, 4), frown=(-20, -20), smile=(-9, -9), jaw=2),
    "bored": faces(top=(1.05, 1.05), low=(0.10, 0.10), slant=(0, 0), brow=(-1, 2), frown=(2, -4), smile=(-4, -4)),
    "smug": faces(top=(1.45, 1.45), low=(0.40, 0.40), slant=(-4, -4), brow=(4, 4), frown=(-6, -6), smile=(11, 11)),
    "dazed": faces(top=(0.85, 0.35), low=(0.10, 0.10), slant=(-14, -6), brow=(1, 5), frown=(-16, -10), smile=(-8, 2), jaw=9),
    "squint": faces(top=(1.35, 1.35), low=(0.60, 0.60), slant=(10, 10), brow=(-3, -3), frown=(12, 12), smile=(-12, -12), jaw=3),
}


# MARK: How he sits there

def rest():
    """Waiting for you: cards in his left hand, the fingers of his right on the rim of the board."""
    s = Stance()
    s.torso(waist=(5, 0, -3), chest=(5, -2, -3), neck=(1, 2, 2), head=(0, 1, 4))
    s.hand("L", (122, -190, 172), fingers=(-0.55, -0.10, 0.85), back=(0.10, -1, 0.05), elbow=(0.9, 0.5, -0.6)).grip("L", "fan")
    s.hand("R", (-186, RIM_Y + 118, RIM_Z + 46), fingers=(0.14, -1, 0.02), back=(0.04, 0.03, 1), elbow=(0.95, 0.5, 0.1), rim=1).grip("R", "table")
    return s.face("cocky")


BASE = rest()


def still(t, s):
    """Breathing; he hovers, so he floats a little. Once in a while his fingers roll on the rim."""
    s.shift(z=3.0 * wave(t, 2 / 8), x=3.5 * wave(t, 1 / 8, 0.2))
    s.torso(waist=(0.5 * wave(t, 2 / 8, 0.1), 0.7 * wave(t, 1 / 8), 1.2 * wave(t, 1 / 8, 0.3)), chest=(0.9 * wave(t, 2 / 8, 0.25), 0, 0), neck=(-0.9 * wave(t, 2 / 8, 0.25), 0, 0))
    s["L.z"] += 2.5 * wave(t, 2 / 8, 0.15)
    s["L.y"] += 2.0 * wave(t, 1 / 8, 0.4)
    for k, f in enumerate(("Little", "Ring", "Middle", "Index")):
        s[f"R.{f}1"] -= 15 * hump(t, 4.6 + 0.11 * k, 4.86 + 0.11 * k)


def drum(t, s):
    """Bored: his fingers on the rim, over and over, and his head on one side."""
    for k, f in enumerate(("Little", "Ring", "Middle", "Index")):
        s[f"R.{f}1"] -= 20 * hump(t, 0.10 + 0.10 * k, 0.32 + 0.10 * k) + 20 * hump(t, 0.90 + 0.10 * k, 1.12 + 0.10 * k)
    s.torso(waist=(3, 2, 0), chest=(4, 3, 0), head=(2, 8 + 1.0 * wave(t, 1 / 1.6), -4))


def tense(t, s):
    """It's close: he leans in over the board, his shoulders up, the cards near his chest."""
    s.shift(y=-26 + 2 * wave(t, 1 / 3), z=-12 + 2 * wave(t, 1 / 3, 0.25))
    s.torso(waist=(7, 0, 2), chest=(7 + 0.8 * wave(t, 1 / 3), 0, 3), neck=(-7, 0, 0), head=(-5, 0, -2))
    s["L.up"] = s["R.up"] = 7 + 1.2 * wave(t, 1 / 3)
    s["L.x"] -= 22
    s["L.y"] += 26
    s["L.z"] += 4
    for k, f in enumerate(("Little", "Ring", "Middle", "Index")):
        s[f"R.{f}1"] -= 12 * hump(t, 0.3 + 0.06 * k, 0.5 + 0.06 * k) + 12 * hump(t, 1.8 + 0.06 * k, 2.0 + 0.06 * k)


# MARK: What he does

def greet(t, s):
    """Two fingers to the brim, a nod, and off it."""
    k = track(t, (0, 0), (0.50, 1, "back"), (1.50, 1), (2.1, 0))
    nod = track(t, (0.55, 0), (0.85, 1), (1.15, 1), (1.45, 0, "back"))
    off = track(t, (1.22, 0), (1.46, 1, "snap"), (1.7, 1), (2.1, 0))
    up = Stance(s).hand("R", (-172, -128, 408), fingers=(0.66, 0.14, 0.74), back=(-0.45, -0.72, 0.52), elbow=(1, 0.3, -0.5), head=1, shoulder=(10, 4)).grip("R", "salute")
    out = Stance(s).hand("R", (-236, -232, 448), fingers=(0.10, -0.52, 0.85), back=(-0.72, 0.52, 0.42), elbow=(1, 0.3, -0.5), shoulder=(8, 8)).grip("R", "salute")
    s.update(toward(s, toward(up, out, off), k))
    s.torso(waist=(3 * nod, 0, 0), chest=(4 * nod, 0, 0), head=(13 * nod, -4 * nod, -5 * k))
    s["hat.pitch"] = 9 * nod
    s.face("cocky", "smug", nod)


def laugh(t, s):
    """Thrown back in his seat, then slapping the board."""
    k = track(t, (0, 0), (0.28, 1, "out"), (2.1, 1), (2.7, 0))
    shake = wave(t, 5.2) * track(t, (0.15, 0), (0.35, 1), (1.6, 0.9), (2.3, 0))
    slap = track(t, (0.70, 0), (0.88, 1, "out"), (0.98, 0, "in"), (1.12, 1, "out"), (1.22, 0, "in"), (1.36, 0.9, "out"), (1.46, 0, "in"))
    back = track(t, (0, 0), (0.30, 1, "out"), (0.75, 1), (1.15, 0.25), (2.1, 0.25), (2.7, 0))
    s.shift(z=3.5 * shake, y=20 * back)
    s.torso(waist=(-7 * back, 0, 0), chest=(-9 * back + 1.6 * shake, 0, 0), neck=(-9 * back, 0, 0), head=(-13 * back + 2.6 * shake, 5 * k, 0))
    s["L.up"] = s["R.up"] = k * (6 + 4 * shake)
    s["R.z"] += 92 * slap
    s["R.y"] += 14 * slap
    s["R.rim"] = 1.0
    s.grip("R", "table", "flat", 0.85 * smooth(slap * 1.6) + 0.15 * k)
    s.face("cocky", "laughing", k)
    s["jaw"] += 5.5 * shake * k


def startle(t, s):
    """What was that: up and back, one hand in the air."""
    k = track(t, (0, 0), (0.13, 1, "snap"), (0.75, 0.92), (1.35, 0))
    hop = hump(t, 0.02, 0.36)
    s.shift(y=40 * k, z=20 * hop + 6 * k)
    s.torso(waist=(-8 * k, 0, 0), chest=(-8 * k, 0, 0), neck=(5 * k, 0, 0), head=(7 * k, 0, 0))
    s["L.up"] = 12 * k
    s["L.z"] += 42 * k
    s["L.x"] += 26 * k
    up = Stance(s).hand("R", (-238, -142, 296), fingers=(-0.12, -0.35, 0.93), back=(-0.15, 0.92, 0.35), elbow=(1, 0.5, -0.6), shoulder=(14, -4)).grip("R", "open")
    s.update(toward(s, up, k))
    s.face("cocky", "shocked", k)
    s["hat.z"] = 15 * hump(t, 0.03, 0.34)
    s["hat.pitch"] = -6 * hump(t, 0.03, 0.45)


def rage(t, s):
    """A fist at you, his teeth together, and his bow tie spinning."""
    k = track(t, (0, 0), (0.24, 1, "back"), (1.55, 1), (2.1, 0))
    shake = wave(t, 4.6) * track(t, (0.22, 0), (0.34, 1), (1.35, 0.85), (1.6, 0))
    fist = Stance(s).hand("R", (-206, -226, 322 + 15 * shake), fingers=(0.14, -0.42 - 0.10 * shake, 0.90), back=(-0.88, 0.32, 0.30), elbow=(0.9, 0.3, -0.8), shoulder=(10, 12)).grip("R", "fist")
    s.update(toward(s, fist, k))
    s.shift(y=-34 * k, z=4 * k)
    s.torso(waist=(8 * k, 0, 3 * k), chest=(7 * k + 1.4 * shake, 0, 4 * k), neck=(-5 * k, 0, 0), head=(-4 * k, 0, -3 * k + 1.5 * shake))
    s["L.up"] = 9 * k
    s["L.z"] += 9 * shake
    s.face("cocky", "furious", k)
    s["jaw"] += 4 * abs(shake)
    s["tie"] = 720 * track(t, (0.15, 0), (1.5, 1, "out"))


def palm_to_face(t, s):
    """His hand over his eyes. He can't look."""
    k = track(t, (0, 0), (0.42, 1, "out"), (1.95, 1), (2.55, 0))
    no = wave(t, 1.5) * track(t, (0.55, 0), (0.8, 1), (1.6, 1), (1.9, 0))
    hand = Stance(s).hand("R", (-58, -134, 368), fingers=(0.42, 0.14, 0.90), back=(-0.10, -0.96, 0.20), elbow=(0.9, -0.2, -0.9), head=1, shoulder=(6, 10)).grip("R", "flat", "claw", 0.35)
    s.update(toward(s, hand, k))
    s.torso(waist=(4 * k, 0, 0), chest=(7 * k, 0, 0), neck=(6 * k, 0, 0), head=(13 * k, 0, -4 * k + 7 * no))
    s["L.z"] -= 34 * k
    s["L.y"] += 20 * k
    s.face("cocky", "beaten", k)


def point(t, s):
    """You."""
    k = track(t, (0, 0), (0.30, 1, "back"), (1.35, 1), (1.9, 0))
    jab = hump(t, 0.52, 0.74) + hump(t, 0.80, 1.02)
    arm = Stance(s).hand("R", (-108, -352 - 30 * jab, 274), fingers=(0.10, -1, 0.17), back=(-0.55, 0.08, 0.83), elbow=(0.9, 0.3, -0.7), shoulder=(4, 20)).grip("R", "point")
    s.update(toward(s, arm, k))
    s.shift(y=-20 * k)
    s.torso(waist=(5 * k, 0, 4 * k), chest=(4 * k, 0, 9 * k), neck=(-3 * k, 0, -4 * k), head=(-3 * k + 3 * jab, 4 * k, -9 * k))
    s.face("cocky", "scheming", k)


def wag(t, s):
    """No, no, no: one finger."""
    k = track(t, (0, 0), (0.32, 1, "out"), (1.55, 1), (2.05, 0))
    w = wave(t, 2.1, -0.1) * track(t, (0.28, 0), (0.42, 1), (1.4, 1), (1.6, 0))
    hand = Stance(s).hand("R", (-132, -232, 316), fingers=(0.06 + 0.42 * w, -0.16, 0.95), back=(0.05, 0.97, 0.18), elbow=(0.9, 0.3, -0.8), shoulder=(3, 10)).grip("R", "point")
    s.update(toward(s, hand, k))
    s.torso(chest=(3 * k, 0, 3 * k), head=(3 * k, -7 * k, 5 * w * k))
    s.face("cocky", "smug", 0.55 * k)


def shrug(t, s):
    """Who knows. Not his problem."""
    k = track(t, (0, 0), (0.34, 1, "back"), (1.05, 1), (1.65, 0))
    hand = Stance(s).hand("R", (-292, -196, 176), fingers=(-0.62, -0.72, 0.20), back=(0.10, -0.26, -0.96), elbow=(0.6, 0.7, -0.7)).grip("R", "open")
    s.update(toward(s, hand, k))
    s["L.up"] = s["R.up"] = 17 * k
    s["L.x"] += 30 * k
    s["L.z"] += 16 * k
    s.torso(chest=(-4 * k, 0, 0), neck=(4 * k, 0, 0), head=(1 * k, 14 * k, 0))
    s.face("cocky", "bored", 0.7 * k)
    s["browL"] += 4 * k
    s["browR"] += 5 * k


def tick(t, s):
    """Tapping a watch he hasn't got."""
    k = track(t, (0, 0), (0.40, 1, "out"), (1.55, 1), (2.1, 0))
    tap = hump(t, 0.50, 0.72) + hump(t, 0.80, 1.02) + hump(t, 1.10, 1.32)
    for n, v in (("L.x", -60), ("L.y", -20), ("L.z", -4)):
        s[n] += v * k
    left = Stance(s).hand("L", (62, -214, 190), fingers=(-0.96, -0.18, 0.20), back=(0.10, -0.55, 0.83), elbow=(0.9, 0.5, -0.5)).grip("L", "fan")
    s.update(toward(s, left, k))
    hand = Stance(s).hand("R", (-46, -262, 268 - 20 * tap), fingers=(0.66, 0.30, -0.68), back=(0.10, -0.90, -0.42), elbow=(0.95, 0.1, -0.1), shoulder=(8, 12)).grip("R", "point")
    s.update(toward(s, hand, k))
    s.torso(waist=(2 * k, 0, 0), chest=(5 * k, 0, 2 * k), head=(5 * k, 6 * k, -4 * k))
    s.face("cocky", "bored", k)


def present(t, s):
    """Behold: his arm swept out over the board."""
    k = track(t, (0, 0), (0.34, 1), (1.65, 1), (2.25, 0))
    out = track(t, (0.30, 0), (0.78, 1, "back"))
    near = Stance(s).hand("R", (-62, -214, 262), fingers=(0.92, -0.30, 0.25), back=(-0.20, -0.88, 0.42), elbow=(0.95, 0.2, -0.3), shoulder=(4, 12)).grip("R", "flat")
    far = Stance(s).hand("R", (-262, -338, 214), fingers=(-0.42, -0.88, 0.12), back=(0.24, -0.22, -0.94), elbow=(0.8, 0.4, -0.7), shoulder=(2, 12)).grip("R", "open", "flat", 0.4)
    s.update(toward(s, toward(near, far, out), k))
    s.shift(y=-14 * k * out)
    s.torso(waist=(3 * k, 0, -5 * out * k + 4 * (1 - out) * k), chest=(4 * k, 0, -9 * out * k + 6 * (1 - out) * k), head=(2 * k, -4 * k, 9 * out * k))
    s.face("cocky", "scheming", k)
    s["smileL"] += 7 * k


def clap(t, s):
    """Very slowly, the flat of his hand on the back of the one with the cards."""
    k = track(t, (0, 0), (0.45, 1, "out"), (2.35, 1), (2.9, 0))
    beat = sum(hump(t, a - 0.28, a + 0.30) for a in (0.85, 1.45, 2.05))
    left = Stance(s).hand("L", (72, -246, 168), fingers=(-0.62, -0.20, 0.75), back=(-0.45, -0.85, 0.20), elbow=(0.9, 0.4, -0.7)).grip("L", "fan")
    s.update(toward(s, left, k))
    hand = Stance(s).hand("R", (-66 - 74 * (1 - beat), -310, 156 + 10 * (1 - beat)), fingers=(0.40, -0.10, 0.90), back=(-0.90, -0.30, 0.34), elbow=(0.95, 0.2, -0.5), shoulder=(2, 14)).grip("R", "flat")
    s.update(toward(s, hand, k))
    s.torso(chest=(3 * k, 0, 0), head=(4 * k, -9 * k, 0))
    s.face("cocky", "bored", 0.8 * k)
    s["smileL"] += 8 * k


def fix_tie(t, s):
    """Straightens his bow tie. Chin up."""
    k = track(t, (0, 0), (0.40, 1, "out"), (1.45, 1), (2.0, 0))
    w = wave(t, 2.6) * track(t, (0.45, 0), (0.6, 1), (1.2, 1), (1.35, 0))
    hand = Stance(s).hand("R", (-98, -186, 252), fingers=(0.74, 0.28, 0.60), back=(-0.30, -0.92, 0.22), elbow=(0.95, 0.1, -0.5), shoulder=(2, 10)).grip("R", "pinch")
    s.update(toward(s, hand, k))
    s.torso(chest=(-3 * k, 0, 0), neck=(-4 * k, 0, 0), head=(-7 * k, 2 * w * k, 2 * w * k))
    s["tie"] = 15 * w * k
    s.face("cocky", "smug", 0.8 * k)


def think(t, s):
    """Hm. A finger on his chin."""
    k = track(t, (0, 0), (0.50, 1), (2.5, 1), (3.1, 0))
    tap = hump(t, 0.95, 1.15) + hump(t, 1.30, 1.50) + hump(t, 1.95, 2.15)
    hand = Stance(s).hand("R", (-74, -176, 262), fingers=(0.34, 0.16, 0.93), back=(-0.55, -0.72, 0.42), elbow=(0.8, -0.1, -0.9), head=1, shoulder=(0, 8)).grip("R", "point", "rest", 0.18)
    s.update(toward(s, hand, k))
    s["R.Index1"] += 10 - 16 * tap * k
    s.torso(chest=(3 * k, 0, 0), head=(-5 * k, 9 * k, 7 * k))
    s.face("cocky", "scheming", k)
    s["lookX"] += 10 * k * track(t, (0.4, 0), (0.6, 1), (1.5, 1), (1.7, -0.6), (2.4, -0.6), (2.7, 0))
    s["lookY"] += 13 * k


def beckon(t, s):
    """Come on, then: two fingers."""
    k = track(t, (0, 0), (0.34, 1, "out"), (1.35, 1), (1.85, 0))
    curl = hump(t, 0.42, 0.78) + hump(t, 0.84, 1.20)
    hand = Stance(s).hand("R", (-128, -304, 222), fingers=(0.16, -0.94, 0.30), back=(0.05, -0.28, -0.96), elbow=(0.9, 0.3, -0.7), shoulder=(0, 14)).grip("R", "flat", "fist", 0.12 + 0.5 * curl)
    s.update(toward(s, hand, k))
    s.shift(y=-8 * k)
    s.torso(chest=(3 * k, 0, 4 * k), head=(-3 * k - 4 * curl * k, -6 * k, 0))
    s.face("cocky", "scheming", 0.5 * k)


def explain(t, s):
    """What a hand does while he talks."""
    k = track(t, (0, 0), (0.30, 1, "out"), (1.15, 1), (1.65, 0))
    beat = hump(t, 0.34, 0.66) + 0.8 * hump(t, 0.76, 1.08)
    hand = Stance(s).hand("R", (-206, -242, 184 - 24 * beat), fingers=(0.06, -0.88, 0.46), back=(-0.45, 0.02, -0.89), elbow=(0.8, 0.5, -0.7), shoulder=(0, 6)).grip("R", "open", "rest", 0.55)
    s.update(toward(s, hand, k))
    s.torso(chest=(2 * k + 1.5 * beat * k, 0, 0), head=(3.5 * beat * k, 3 * k, 0))


def hatless(t, s):
    """Where is it? His hand all over his bald head."""
    k = track(t, (0, 0), (0.30, 1, "out"), (1.55, 1), (2.05, 0))
    pat = track(t, (0.35, 0), (0.50, 1), (0.66, 0), (0.82, 1), (0.98, 0), (1.14, 1))
    hand = Stance(s).hand("R", (-128 + 34 * pat, -58 + 34 * pat, 478 + 8 * pat), fingers=(0.90, 0.20 - 0.3 * pat, 0.40), back=(-0.34, -0.06, 0.94), elbow=(1, -0.1, -0.1), head=1, shoulder=(20, 2)).grip("R", "flat", "claw", 0.4)
    s.update(toward(s, hand, k))
    s.shift(z=7 * k)
    s.torso(chest=(-3 * k, 0, 0), head=(5 * k, -5 * k * pat, 0))
    s["L.z"] += 22 * k
    s.face("cocky", "shocked", k)
    s["lookY"] += 20 * k


def hat_on(t, s):
    """Back where it belongs (it's on his head from 0.45 s), pulled down over his eyes."""
    k = track(t, (0, 0), (0.45, 1, "out"), (1.05, 1), (1.6, 0))
    down = track(t, (0.45, 0), (0.60, 1, "snap"), (1.0, 1), (1.4, 0))
    high = track(t, (0.2, 0), (0.45, 1, "in"))
    hand = Stance(s).hand("R", (-176, -98, 556 - 74 * high - 8 * down), fingers=(0.84, 0.10, 0.34), back=(-0.34, -0.30, 0.88), elbow=(1, 0, -0.2), head=1, shoulder=(20, 2)).grip("R", "pinch")
    s.update(toward(s, hand, k))
    s.torso(chest=(3 * down, 0, 0), head=(9 * down, 0, 0))
    s["hat.z"] = 30 * (1 - smooth((t - 0.45) / 0.10))
    s["hat.pitch"] = 9 * down
    s.face("cocky", "furious", 0.75 * k)


def dazed(t, s):
    """Seeing stars. (Goes round and round.)"""
    a = 2 * math.pi * t / 1.8
    s.shift(z=-16, x=7 * math.sin(a))
    s.torso(waist=(3 + 2 * math.cos(a), 3 * math.sin(a), 0), chest=(6 + 3 * math.cos(a), 4 * math.sin(a), 0), neck=(4 * math.cos(a), 5 * math.sin(a), 0), head=(6 + 9 * math.cos(a - 0.5), 13 * math.sin(a - 0.5), 4 * math.sin(a)))
    s["L.up"] = s["R.up"] = -6
    s["L.z"] -= 44
    s["L.x"] += 16
    s.grip("R", "table", "rest", 0.8)
    s.face("dazed")
    s["lookX"], s["lookY"] = 17 * math.cos(2 * a), 14 * math.sin(2 * a)


def slap(t, s):
    """Your finger, off his face. The game puts the middle of the swing where your finger is."""
    k = track(t, (0, 0), (0.17, 1, "out"), (0.50, 1), (0.95, 0))
    swing = track(t, (0.15, 0), (0.33, 1, "in"), (0.48, 1.25, "out"))
    a = Stance(s).hand("R", (-292, -232, 356), fingers=(-0.15, -0.62, 0.77), back=(-0.92, 0.38, 0.10), elbow=(1, 0.4, -0.5), shoulder=(8, 4)).grip("R", "flat")
    b = Stance(s).hand("R", (-24, -298, 366), fingers=(0.55, -0.62, 0.56), back=(-0.62, -0.74, 0.25), elbow=(1, 0.2, -0.3), shoulder=(8, 18)).grip("R", "flat")
    s.update(toward(s, toward(a, b, swing), k))
    s.torso(chest=(0, 0, (-9 + 22 * swing) * k), neck=(-4 * k, 0, 0), head=(-5 * k, 0, (6 - 14 * swing) * k))
    s.face("cocky", "furious", k)


def duck(t, s):
    """Something's coming: down, behind his cards."""
    k = track(t, (0, 0), (0.16, 1, "snap"), (0.70, 1), (1.25, 0))
    s.shift(z=-34 * k, y=16 * k)
    s.torso(waist=(3 * k, 0, 0), chest=(9 * k, 0, 0), neck=(8 * k, 0, 0), head=(13 * k, 0, 0))
    left = Stance(s).hand("L", (62, -176, 326), fingers=(-0.48, -0.10, 0.87), back=(0.08, -1, 0.02), elbow=(0.9, 0.2, -0.7), shoulder=(14, 8)).grip("L", "fan")
    s.update(toward(s, left, k))
    right = Stance(s).hand("R", (-176, -166, 420), fingers=(0.62, -0.05, 0.78), back=(-0.20, -0.96, 0.16), elbow=(1, 0.1, -0.6), shoulder=(14, 6)).grip("R", "open")
    s.update(toward(s, right, k))
    s.face("cocky", "squint", k)


def wince(t, s):
    """Ow. He can't watch: his head away and one eye shut."""
    k = track(t, (0, 0), (0.12, 1, "snap"), (0.45, 0.92), (0.95, 0))
    s.shift(y=16 * k, z=-5 * k)
    s.torso(chest=(-3 * k, 0, 5 * k), neck=(0, 4 * k, 4 * k), head=(5 * k, 8 * k, 12 * k))
    s["L.up"] = s["R.up"] = 11 * k
    s["L.z"] += 18 * k
    s.face("cocky", "squint", k)
    s["topL"] += 0.35 * k
    s["topR"] -= 0.55 * k


def nod(t, s):
    """Just as he planned it."""
    k = track(t, (0, 0), (0.18, 1), (0.75, 1), (1.05, 0))
    n = hump(t, 0.10, 0.42) + 0.6 * hump(t, 0.46, 0.76)
    s.torso(chest=(1.5 * n, 0, 0), neck=(4 * n, 0, 0), head=(9 * n - 3 * k, -5 * k, 0))
    s.face("cocky", "smug", 0.75 * k)


def peek(t, s):
    """A look at your cards, over the top of his own. Who, him?"""
    k = track(t, (0, 0), (0.60, 1), (1.50, 1), (1.66, 0, "snap"))
    off = track(t, (1.60, 0), (1.78, 1, "out"), (2.35, 1), (2.7, 0))
    s.shift(x=-18 * k, y=-58 * k, z=30 * k)
    s.torso(waist=(9 * k, 3 * k, 0), chest=(7 * k, 4 * k, 0), neck=(-7 * k, 5 * k, 0), head=(7 * k - 8 * off, 9 * k - 5 * off, 15 * off))
    left = Stance(s).hand("L", (74, -214, 250), fingers=(-0.50, -0.14, 0.86), back=(0.08, -1, 0.02), elbow=(0.9, 0.3, -0.7), shoulder=(8, 8)).grip("L", "fan")
    s.update(toward(s, left, k))
    s.face("cocky", "scheming", k)
    s["topL"] -= 0.35 * k
    s["lookY"] += -17 * k + 15 * off
    s["lookX"] += 15 * off
    s["smileL"] -= 7 * off
    s["smileR"] += 2 * off


def doze(t, s):
    """Nobody's playing: his hat over his eyes. (Goes round.)"""
    b = wave(t, 0.25)
    s.shift(y=26, z=-16 + 4 * b)
    s.torso(waist=(-8, 0, 0), chest=(-4 + 1.8 * b, 0, 0), neck=(7, 3, 0), head=(17 + 2.2 * b, 9, 0))
    s.hand("L", (128, -168, 92 + 4 * b), fingers=(-0.52, -0.62, 0.58), back=(0.34, -0.62, 0.70), elbow=(0.95, 0.5, -0.3)).grip("L", "fan")
    s.hand("R", (-150, RIM_Y + 128, RIM_Z + 42), fingers=(0.24, -0.97, -0.02), back=(0, 0.02, 1), elbow=(1, 0.5, 0), rim=1).grip("R", "table", "rest", 0.6)
    s.face("bored")
    s["topL"] = s["topR"] = 1.62
    s["lowL"] = s["lowR"] = 0.42
    s["jaw"] = 3 + 3 * max(0.0, b)
    s["hat.pitch"], s["hat.z"] = 19, -3


def offer(t, s):
    """His fist, out over the board. Well? (Goes round.)"""
    w = wave(t, 0.5)
    s.shift(y=-34, z=-6 + 2 * wave(t, 0.5, 0.2))
    s.torso(waist=(7, 0, 3), chest=(6, 0, 9), neck=(-5, 0, -4), head=(-1, 8 + 1.5 * w, -6))
    s.hand("R", *KNUCKLES, elbow=(0.9, 0.4, -0.5), shoulder=(0, 24)).grip("R", "fist")
    s["R.z"] += 4 * w
    s["L.z"] -= 22
    s["L.x"] += 14
    s.face("cocky", "bored", 0.45)
    s["smileL"], s["smileR"] = 6, -3


KNUCKLES = (-88, -398, 148), (0.05, -1, 0.02), (-0.16, 0.03, 1)


def bump(t, s):
    """Knuckles! And his hand goes up in smoke, from where `offer` holds it."""
    k = track(t, (0, 1), (1.05, 1), (1.6, 0))
    back = track(t, (0, 0), (0.12, 1, "snap"), (0.5, 0.86), (1.1, 0.7))
    s.shift(y=(-34 + 30 * back) * k, z=-6 * k)
    s.torso(waist=((7 - 5 * back) * k, 0, 3 * k), chest=((6 - 6 * back) * k, 0, 9 * (1 - back) * k), neck=(-5 * k, 0, -4 * k), head=((-1 - 6 * back) * k, 8 * k, -6 * k))
    fist = Stance(s).hand("R", *KNUCKLES, elbow=(0.9, 0.4, -0.5), shoulder=(0, 24)).grip("R", "fist")
    boom = Stance(s).hand("R", (-176, -262, 262), fingers=(-0.18, -0.50, 0.85), back=(-0.20, 0.86, 0.46), elbow=(0.9, 0.3, -0.7), shoulder=(8, 10)).grip("R", "fist", "open", smooth((t - 0.06) / 0.14))
    for i, f in enumerate(FINGERS[1:]):
        boom[f"R.{f}1"] += 13 * wave(t, 4.2, 0.17 * i) * track(t, (0.2, 0), (0.32, 1), (0.9, 1), (1.1, 0))
    s.update(toward(s, toward(fist, boom, back), k))
    s["L.z"] -= 22 * k * (1 - back)
    s["L.x"] += 14 * k
    s.face("cocky", "laughing", 0.7 * k * back)


# MARK: The cards

def pluck(t, s):
    """Picks one out of his hand. (0.30 s: it's between his fingers.)"""
    k = track(t, (0, 0), (0.26, 1, "out"), (0.42, 1))
    up = track(t, (0.28, 0), (0.42, 1, "out"))
    hand = Stance(s).hand("R", (-34 - 22 * up, -226, 236 + 34 * up), fingers=(0.66, 0.02, 0.75), back=(-0.42, -0.85, 0.32), elbow=(0.95, 0.2, -0.5), shoulder=(2, 12)).grip("R", "pinch", "card", smooth((t - 0.2) / 0.12))
    s.update(toward(s, hand, k))
    s["L.x"] -= 14 * k
    s.torso(chest=(2 * k, 0, 5 * k), head=(7 * k * (1 - up), -3 * k, 9 * k * (1 - up)))


def throw(t, s):
    """Sends it spinning on its way (0.16 s: it leaves his fingers), from where `pluck` ends."""
    wind = track(t, (0, 0), (0.09, 1, "out"))
    go = track(t, (0.08, 0), (0.20, 1, "in"), (0.34, 1.12, "out"))
    k = track(t, (0, 1), (0.42, 1), (0.85, 0))
    a = Stance(s).hand("R", (-34 - 22 - 20 * wind, -226 + 46 * wind, 270), fingers=(0.66 + 0.25 * wind, 0.02 + 0.2 * wind, 0.75 - 0.4 * wind), back=(-0.42, -0.85, 0.32 + 0.3 * wind), elbow=(0.95, 0.2, -0.5), shoulder=(2, 12)).grip("R", "card")
    b = Stance(s).hand("R", (-176, -372, 226), fingers=(-0.22, -0.96, 0.06), back=(-0.62, 0.20, 0.76), elbow=(0.85, 0.3, -0.5), shoulder=(0, 22)).grip("R", "salute", "flat", 0.25)
    s.update(toward(s, toward(a, b, go), k))
    s.shift(y=-16 * go * k)
    s["L.x"] -= 14 * (1 - go) * k
    s.torso(waist=(3 * go * k, 0, (4 * wind - 8 * go) * k), chest=(3 * go * k, 0, (5 + 5 * wind - 18 * go) * k), head=(2 * go * k, 0, (-4 * wind + 12 * go) * k))


# MARK: How it ends

def gloat(t, s):
    """He's won: leaning back, cooling himself with his cards. (Goes round.)"""
    f = wave(t, 2.5)
    s.shift(y=34, z=6 + 3 * wave(t, 0.25))
    s.torso(waist=(-10, 0, 0), chest=(-9 + wave(t, 0.25), 0, 2), neck=(3, 0, 0), head=(3, 7 + 2 * wave(t, 0.25, 0.2), 3))
    s.hand("L", (132 + 10 * f, -152, 292 + 4 * f), fingers=(-0.44 + 0.16 * f, -0.30, 0.84), back=(0.42 + 0.10 * f, -0.80, 0.34), elbow=(0.95, 0.3, -0.7), shoulder=(4, 4)).grip("L", "fan")
    s.hand("R", (-196, -128, 96), fingers=(0.40, -0.86, 0.30), back=(-0.62, -0.10, 0.78), elbow=(0.95, 0.5, -0.2)).grip("R", "rest")
    s.face("smug")
    s["jaw"] = 2 + 1.5 * wave(t, 0.5)


def cheer(t, s):
    """Both arms up: yes!"""
    k = track(t, (0, 0), (0.26, 1, "back"), (1.5, 1), (2.1, 0))
    pump = wave(t, 2.4) * track(t, (0.28, 0), (0.4, 1), (1.4, 1), (1.6, 0))
    for side, m in (("L", 1), ("R", -1)):
        up = Stance(s).hand(side, (236 * m, -116, 430 + 20 * pump), fingers=(0.10 * m, -0.10, 1), back=(0.35 * m, 0.92 if side == "R" else -0.92, 0.1), elbow=(1, 0.3, -0.4), shoulder=(18, 0)).grip(side, "fan" if side == "L" else "fist")
        s.update(toward(s, up, k))
    s.shift(z=(16 + 7 * pump) * k)
    s.torso(waist=(-5 * k, 0, 0), chest=(-7 * k, 2 * pump, 0), neck=(-4 * k, 0, 0), head=(-8 * k, 5 * pump, 0))
    s.face("cocky", "laughing", k)
    s["jaw"] += 4 * pump * k


def slam(t, s):
    """He's lost: both fists on the board (0.50 s: the cards fly), and down he goes. Ends where `slump` is."""
    up = track(t, (0, 0), (0.32, 1, "out"), (0.50, 0, "in"))
    down = track(t, (0.40, 0), (0.50, 1, "in"))
    sink = track(t, (0.95, 0), (1.9, 1))
    for side, m in (("L", 1), ("R", -1)):
        high = Stance(s).hand(side, (176 * m, -186, 372), fingers=(0.05 * m, -0.55, 0.84), back=(0.80 * m, 0.35, 0.45), elbow=(0.9, 0.3, -0.5), shoulder=(14, 10)).grip(side, "fist")
        hit = Stance(s).hand(side, (168 * m, RIM_Y + 46, RIM_Z + 48), fingers=(-0.12 * m, -0.98, -0.06), back=(0.86 * m, 0.02, 0.5), elbow=(0.9, 0.4, 0.1), rim=1, shoulder=(-2, 14)).grip(side, "fist")
        s.update(toward(toward(s, high, up), hit, down))
    s.shift(y=-12 * down, z=(18 * up - 12 * down) * (1 - sink))
    s.torso(waist=(-5 * up + 9 * down, 0, 0), chest=(-6 * up + 9 * down + 4 * jolt(t, 0.5, 9, 3), 0, 0), neck=(-4 * down * (1 - sink), 0, 0), head=(-6 * up - 2 * down * (1 - sink), 0, 0))
    s.face("furious", "beaten", sink)
    s["hat.pitch"], s["hat.z"] = 7 * jolt(t, 0.5, 7, 2) * down, 9 * hump(t, 0.50, 0.78)
    s.update(toward(s, slumped(), sink))


def slumped():
    s = Stance(BASE)
    s.shift(y=-10, z=-34)
    s.torso(waist=(9, 0, 0), chest=(13, 0, 0), neck=(13, 0, 0), head=(20, 3, 0))
    s.hand("L", (136, RIM_Y + 110, RIM_Z + 40), fingers=(-0.30, -0.95, -0.02), back=(0.05, 0.02, 1), elbow=(1, 0.5, 0), rim=1, shoulder=(-10, 6)).grip("L", "table")
    s.hand("R", (-136, RIM_Y + 110, RIM_Z + 40), fingers=(0.30, -0.95, -0.02), back=(-0.05, 0.02, 1), elbow=(1, 0.5, 0), rim=1, shoulder=(-10, 6)).grip("R", "table")
    return s.face("beaten")


def slump(t, s):
    """He can't believe it. (Goes round.)"""
    s.update(slumped())
    sob = max(0.0, wave(t, 1.5)) * hump(t, 0.6, 2.2)
    s.shift(z=2.5 * wave(t, 0.25) + 2.5 * sob)
    s.torso(chest=(1.2 * wave(t, 0.25, 0.2) - 2 * sob, 0, 0), head=(-1.5 * sob, 0, 5 * wave(t, 0.5) * hump(t, 2.3, 3.9)))
    s["L.up"] += 4 * sob
    s["R.up"] += 4 * sob


# name: (its stances, seconds, loops, which parts of him it has: the rest carry on with what they were doing, how much of his gaze he keeps:
# at 0 the move has all of it)
ALL = "torso armL armR face hat"
MOVES = {
    "still": (still, 8.0, True, "torso armL armR", 1),
    "drum": (drum, 1.6, True, "torso armR", 1),
    "tense": (tense, 3.0, True, "torso armL armR", 1),
    "greet": (greet, 2.1, False, "torso armR face hat", 0.7),
    "laugh": (laugh, 2.7, False, ALL, 0.35),
    "startle": (startle, 1.35, False, ALL, 0.8),
    "rage": (rage, 2.1, False, ALL, 0.9),
    "facepalm": (palm_to_face, 2.55, False, ALL, 0),
    "point": (point, 1.9, False, "torso armR face", 1),
    "wag": (wag, 2.05, False, "torso armR face", 0.8),
    "shrug": (shrug, 1.65, False, "torso armL armR face", 0.7),
    "tick": (tick, 2.1, False, "torso armL armR face", 0.7),
    "present": (present, 2.25, False, "torso armR face", 0.4),
    "clap": (clap, 2.9, False, "torso armL armR face", 1),
    "tie": (fix_tie, 2.0, False, "torso armR face hat", 0.5),
    "think": (think, 3.1, False, "torso armR face", 0.3),
    "beckon": (beckon, 1.85, False, "torso armR face", 1),
    "explain": (explain, 1.65, False, "torso armR", 1),
    "hatless": (hatless, 2.05, False, "torso armL armR face", 0),
    "hatOn": (hat_on, 1.6, False, "torso armR face hat", 0.3),
    "dazed": (dazed, 1.8, True, "torso armL armR face", 0),
    "slap": (slap, 0.95, False, "torso armR face", 0.6),
    "duck": (duck, 1.25, False, "torso armL armR face", 0.6),
    "wince": (wince, 0.95, False, "torso armL armR face", 0.2),
    "nod": (nod, 1.05, False, "torso face", 0.9),
    "peek": (peek, 2.7, False, "torso armL face", 0.1),
    "doze": (doze, 4.0, True, ALL, 0),
    "offer": (offer, 2.0, True, "torso armL armR face", 1),
    "bump": (bump, 1.6, False, "torso armL armR face", 0.9),
    "pluck": (pluck, 0.42, False, "torso armL armR", 0.3),
    "throw": (throw, 0.85, False, "torso armL armR", 0.3),
    "gloat": (gloat, 4.0, True, "torso armL armR face", 0.7),
    "cheer": (cheer, 2.1, False, ALL, 0.3),
    "slam": (slam, 1.95, False, ALL, 0.3),
    "slump": (slump, 4.0, True, "torso armL armR face", 0),
}


def stance(move, t):
    s = Stance(BASE)
    MOVES[move][0](t, s)
    return s


# MARK: What the game gets

def game(v):
    """A direction or a place from Blender's axes (left, back, up) to the game's (left, up, toward you)."""
    return (v[0], v[2], -v[1])


def vector(v, digits=5):
    """Written down for Swift."""
    return "SIMD3<Float>(" + ", ".join(f"{x:.{digits}f}".rstrip("0").rstrip(".").replace("-0", "0") if abs(x) < 10 ** -digits / 2 else f"{x:.{digits}f}".rstrip("0").rstrip(".") for x in v) + ")"


def quaternion(m):
    q = m.to_quaternion()
    x, y, z = game((q.x, q.y, q.z))
    return f"simd_quatf(ix: {x:.5f}, iy: {y:.5f}, iz: {z:.5f}, r: {q.w:.5f})"


def export(repository):
    """The stances and where each move's are; what the game has to know of his hands; and some stances worked out here, for its checks."""
    import own_rival
    data, rows = bytearray(), []
    for name, (_, long, loops, parts, watch) in MOVES.items():
        frames = round(long * FPS) + (0 if loops else 1)
        rows.append((name, len(data) // (2 * len(CHANNELS)), frames, loops, [g for g in GROUPS if g in parts.split()], watch))
        for i in range(frames):
            s = stance(name, i * long / (frames if loops else frames - 1))
            for _, channel, scale in CHANNELS:
                v = round(s[channel] * scale)
                if abs(v) > 32767:
                    raise RuntimeError(f"{name}: {channel} is {s[channel]}")
                data += struct.pack("<h", v)
    for folder in ("Palmkeep/Resources/Moves", "Palmkeep/Game", "tools/headless/Harness"):
        os.makedirs(os.path.join(repository, folder), exist_ok=True)
    with open(os.path.join(repository, "Palmkeep/Resources/Moves/rival.moves"), "wb") as f:
        f.write(data)
    cases = ", ".join(f"`{n}`" if n in ("throw",) else n for n in MOVES)
    spans, start = [], 0
    for group in GROUPS:
        size = sum(1 for g, *_ in CHANNELS if g == group)
        spans.append(f"            case .{group}: return {start}..<{start + size}")
        start += size
    at = {n: i for i, n in enumerate(NAMES)}
    arm = at["L.x"]
    channel = {n: at[c] for n, c in (("shift", "x"), ("waist", "waist.pitch"), ("chest", "chest.pitch"), ("neck", "neck.pitch"), ("head", "head.pitch"), ("armL", "L.x"), ("armR", "R.x"))}
    limb = {n: at[c] - arm for n, c in (("wrist", "L.x"), ("up", "L.up"), ("ahead", "L.ahead"), ("fingers", "L.fx"), ("back", "L.bx"), ("elbow", "L.ex"), ("withHead", "L.head"), ("onRim", "L.rim"), ("bends", "L.Thumb1"))}
    face = {n: at[c] for n, c in (("lidTop", "topL"), ("lidLow", "lowL"), ("slant", "slantL"), ("brow", "browL"), ("frown", "frownL"), ("smile", "smileL"), ("jaw", "jaw"), ("look", "lookX"), ("tie", "tie"), ("hat", "hat.pitch"))}

    def lets(table):
        return "        static let " + ", ".join(f"{n} = {i}" for n, i in table.items())
    # His hands: the axes each joint of a right hand bends and spreads about, and where the cards go.
    grip, frames = own_rival.grip(), {name: turn for name, turn, *_ in own_rival.fingers()}
    knuckles = []
    for finger in FINGERS:
        joints = [grip @ frames[f"{finger}{k}"] for k in (1, 2, 3)]
        knuckles.append("        " + ", ".join(f"({vector(game(m.col[0].to_3d().normalized()), 4)}, {vector(game(m.col[2].to_3d().normalized()), 4)})" for m in joints) + ",")
    flip = Matrix.Diagonal((-1, 1, 1, 1))

    def held(m, left):
        hand = flip @ grip @ flip if left else grip
        wrist = hand.to_translation()
        card = Matrix.Translation(-wrist) @ hand @ m
        return f"({quaternion(card)}, {vector([x / 1000 for x in game(card.to_translation())])})"
    lines = [
        "import simd",
        "",
        "// Made by tools/assets/rival_moves.py: what the numbers in Resources/Moves/rival.moves are. Don't edit.",
        "",
        "extension Rival {",
        "    enum Move: String, CaseIterable {",
        f"        case {cases}",
        "    }",
        "",
        "    /// Which numbers of a stance are which part of him.",
        "    enum Part: CaseIterable {",
        f"        case {', '.join(GROUPS)}",
        "        var span: Range<Int> {",
        "            switch self {",
        *spans,
        "            }",
        "        }",
        "    }",
        "",
        "    /// Where things are in a stance.",
        "    enum Channel {",
        lets(channel),
        "        /// From an arm's first number.",
        lets(limb),
        lets(face),
        "    }",
        "",
        "    /// A move: its stances in the file, how long it takes, the parts of him it has, and how much of his gaze it leaves him (at 0 it decides",
        "    /// where he looks).",
        "    struct Take {",
        "        let first, count: Int",
        "        let length: Float",
        "        let loops: Bool",
        "        let parts: [Part]",
        "        let watch: Float",
        "    }",
        "",
        f"    static let channels = {len(CHANNELS)}, perSecond: Float = {FPS}",
        "    static let scales: [Float] = [" + ", ".join(str(s) for _, _, s in CHANNELS) + "]",
        "    static let takes: [Move: Take] = [",
        *[f"        .{n}: Take(first: {a}, count: {c}, length: {MOVES[n][1]}, loops: {str(loop).lower()}, parts: [{', '.join('.' + p for p in parts)}], watch: {watch})," for n, a, c, loop, parts, watch in rows],
        "    ]",
        "",
        "    /// His face, as the numbers of Part.face.",
        "    enum Mood: String, CaseIterable {",
        f"        case {', '.join(FACES)}",
        "    }",
        "    static let faces: [Mood: [Float]] = [",
        *[f"        .{mood}: [{', '.join(f'{f[n]:g}' for n in FACE[0] + FACE[1])}]," for mood, f in FACES.items()],
        "    ]",
        "",
        "    static let fingers = [" + ", ".join(f'"{f}"' for f in FINGERS) + "]",
        "    /// What each joint of a right hand bends about, and spreads about: three a finger.",
        "    static let knuckles: [(across: SIMD3<Float>, up: SIMD3<Float>)] = [",
        *knuckles,
        "    ]",
        "    /// Where the cards of his fan are in his left hand, and the one he plays in his right: from the wrist of a hand that hangs down.",
        "    static let fan: [(turn: simd_quatf, at: SIMD3<Float>)] = [",
        *[f"        {held(m, True)}," for m in own_rival.fan()],
        "    ]",
        f"    static let plucked: (turn: simd_quatf, at: SIMD3<Float>) = {held(own_rival.CARD_UP, False)}",
        f"    /// The rim of the board, from the foot he hovers on, where the moves were made for.",
        f"    static let rim = {vector([x / 1000 for x in game((0, RIM_Y, RIM_Z))])}",
        "}",
        "",
    ]
    with open(os.path.join(repository, "Palmkeep/Game/RivalMoves.swift"), "w") as f:
        f.write("\n".join(lines))
    golden(os.path.join(repository, "tools/headless/Harness/RivalGolden.swift"), {n: a for n, a, *_ in rows})
    print(f"MOVES {len(rows)} moves, {len(data) // (2 * len(CHANNELS))} stances of {len(CHANNELS)}, {len(data) // 1024} KB")


# Stances the game's checks work out for themselves and compare: (move, which of its stances).
SAMPLES = (("still", 12), ("greet", 20), ("laugh", 10), ("rage", 16), ("facepalm", 24), ("point", 15), ("throw", 4), ("dazed", 9), ("slump", 30), ("offer", 7), ("hatOn", 16), ("cheer", 14))


def golden(path, firsts):
    """Where his head, hands, fingertips and hat are in some stances, by the rig he's rendered with."""
    import own_rival
    from rig_kit import Bones, turned
    bones, lines = {}, []
    for name in ("Rival", "RivalHead"):
        shape, parents, _ = own_rival.MODELS[name]()
        bones[name] = Bones(shape, parents)
    at = own_rival.grip()
    for name, turn, *_ in own_rival.fingers():
        own_rival.BENT[name] = at @ turn

    def skeleton(b):
        def way(bone):
            return "root" if bone == "root" else way(b.parent[bone]) + "/" + bone
        return [f'        ("{way(n)}", {vector([x / 1000 for x in game(b.pivot[n] - (b.pivot[b.parent[n]] if n != "root" else b.pivot[n]))])}),' for n in b.order]
    for name, label in (("Rival", "body"), ("RivalHead", "head")):
        lines += [f"    /// The joints of {name}, each from the one it hangs from.", f"    static let {label}: [(String, SIMD3<Float>)] = [", *skeleton(bones[name]), "    ]", ""]
    tips = {(side, f): p for side in "LR" for f, p in own_rival.tips(side).items()}
    lines += ["    /// The ends of his fingers at rest.", "    static let tips: [String: SIMD3<Float>] = [",
              *[f'        "{f}3{side}": {vector([x / 1000 for x in game(p)])},' for (side, f), p in tips.items()], "    ]", ""]
    lines += ["    /// The stance in the file, and where things are in it.", "    static let places: [(stance: Int, move: String, points: [String: SIMD3<Float>])] = ["]
    for move, i in SAMPLES:
        _, long, loops, *_ = MOVES[move]
        frames = round(long * FPS) + (0 if loops else 1)
        s = stance(move, i * long / (frames if loops else frames - 1))
        a = act(bones, s)
        a.body.solve()
        a.face.solve()
        head = a.body.world("Head") @ Matrix.Translation(a.body.bones.pivot["Head"])
        hat = head @ a.face.world("Hat") @ Matrix.Translation(a.face.bones.pivot["Hat"]) @ Matrix.Translation((0, 0, s["hat.z"])) @ turned(-7 + s["hat.pitch"], 5 + s["hat.roll"], 6 + s["hat.yaw"])
        points = {"Head": head @ Vector(), "Crown": head @ Vector((0, 0, 100)), "Nose": head @ Vector((0, -100, 0)), "Hat": hat @ Vector(), "HatFront": hat @ Vector((0, -100, 0)),
                  "HandL": a.body.spot("HandL"), "HandR": a.body.spot("HandR")}
        for (side, f), p in tips.items():
            points[f"{f}3{side}"] = a.body.world(f"{f}3{side}") @ p
        for bone in ("JawL", "Jaw", "EyeL", "LidTopR", "BrowL", "LipR"):
            if bone in bones["RivalHead"].pivot:
                points[f"face.{bone}"] = a.face.world(bone) @ (bones["RivalHead"].pivot[bone] + Vector((10, -20, 30)))
        lines.append(f'        ({firsts[move] + i}, "{move}", [')
        row = [f'"{n}": {vector([x / 1000 for x in game(p)])}' for n, p in points.items()]
        lines += ["            " + ", ".join(row[k:k + 4]) + "," for k in range(0, len(row), 4)]
        lines.append("        ]),")
    lines.append("    ]")
    with open(path, "w") as f:
        f.write("\n".join(["import simd", "", "// Made by tools/assets/rival_moves.py, for the checks: Ace as Blender stands him. Don't edit.", "",
                           "enum RivalGolden {", *lines, "}", ""]))


# MARK: Looking at them

def act(bones, s):
    """own_rival's Act in this stance: what the game works out from one."""
    from own_rival import Act
    a = Act(bones)
    b = a.body
    b.move("Waist", s["x"], s["y"], s["z"])
    for bone in ("waist", "chest", "neck", "head"):
        b.turn(bone.capitalize(), s[f"{bone}.pitch"], s[f"{bone}.roll"], s[f"{bone}.yaw"])
    b.spin("Tie", Matrix.Rotation(math.radians(s["tie"]), 4, "Y"))
    for side, m in (("L", 1), ("R", -1)):
        b.turn(f"Clav{side}", roll=-s[f"{side}.up"] * m, yaw=-s[f"{side}.ahead"] * m)
        for f in FINGERS:
            a.finger(side, f, [s[f"{side}.{f}{k}"] for k in "123"], s[f"{side}.{f}s"])
    # The head first: a hand may go with it.
    over = b.world("Head")
    for side in "LR":
        def read(*names):
            return Vector([s[f"{side}.{n}"] for n in names])
        k = s[f"{side}.head"]
        wrist, fingers, back, elbow = read("x", "y", "z"), read("fx", "fy", "fz"), read("bx", "by", "bz"), read("ex", "ey", "ez")
        turn = over.to_3x3()
        wrist, fingers, back = wrist.lerp(over @ wrist, k), fingers.lerp(turn @ fingers, k), back.lerp(turn @ back, k)
        a.reach(side, wrist, fingers, back, (elbow.x * (1 if side == "L" else -1), elbow.y, elbow.z))
    a.expression(top=(s["topL"], s["topR"]), low=(s["lowL"], s["lowR"]), slant=(s["slantL"], s["slantR"]), brow=(s["browL"], s["browR"]),
                 frown=(s["frownL"], s["frownR"]), smile=(s["smileL"], s["smileR"]), jaw=s["jaw"], look=(s["lookX"], s["lookY"]))
    return a


def sheets(folder, bones, homes, moves, columns=8):
    """A strip per move, from where you sit but nearer: how it goes from start to end."""
    import bpy
    import model_kit
    import own_rival
    shoot = own_rival.stage(homes, folder, row=True)
    bar = bpy.data.meshes.new("Rim")
    y, z = RIM_Y / 1000, RIM_Z / 1000
    bar.from_pydata([(-5, y, z), (40, y, z), (40, y - 0.10, z), (-5, y - 0.10, z), (-5, y, z - 0.05), (40, y, z - 0.05)], [], [(0, 1, 2, 3), (4, 5, 1, 0)])
    bar.materials.append(model_kit.flat_material("Rim", (0.05, 0.02, 0.025), roughness=0.5))
    bpy.context.scene.collection.objects.link(bpy.data.objects.new("Rim", bar))
    wide = 0.78
    for name in moves:
        long, loops = MOVES[name][1], MOVES[name][2]
        made = []
        for i in range(columns):
            t = long * i / (columns if loops else columns - 1)
            s = stance(name, t)
            a = act(bones, s)
            at = Matrix.Translation((i * wide, 0, 0))
            more = own_rival.stand(a, bones, homes, at, tilt=(-7 + s["hat.pitch"], 5 + s["hat.roll"], 6 + s["hat.yaw"]), lift=s["hat.z"])
            if name not in ("slump",) and not (name == "slam" and t > 0.5):
                more += [place(o, at) for o in own_rival.holding(a, "L", own_rival.fan())]
            if name == "pluck" and t > 0.28 or name == "throw" and t < 0.17:
                more += [place(o, at) for o in own_rival.holding(a, "R", [own_rival.CARD_UP])]
            made += more
            tips = [a.body.world(f"{f}3{side}") @ tip for side in "LR" for f, tip in own_rival.tips(side).items()]
            low = min(tips, key=lambda p: p.z)
            print(f"TIPS {name} {t:.2f} lowest {low.z - RIM_Z:+.0f} mm from the rim at y {low.y - RIM_Y:+.0f}")
        middle = (columns - 1) * wide / 2
        shoot(f"move-{name}", (middle - 0.5, -9.0, 1.15), (middle, 0, 0.27), 50, 300 * columns, 330, across=columns * wide)
        for o in made:
            bpy.data.objects.remove(o, do_unlink=True)


def place(o, at):
    o.matrix_world = at @ o.matrix_world
    return o


def main():
    import bpy
    if os.environ.get("LOOK"):
        for o in list(bpy.data.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        import own_rival
        own_rival.HANDS.update(HANDS)
        bones, homes = own_rival.figure(texture=int(os.environ.get("TEXTURE", 512)))
        only = os.environ.get("MOVES")
        sheets(os.environ["LOOK"], bones, homes, only.split(",") if only else list(MOVES))
    if "--" in sys.argv and len(sys.argv) > sys.argv.index("--") + 1:
        export(sys.argv[sys.argv.index("--") + 1])
    print("RIVAL_MOVES_DONE")


if __name__ == "__main__":
    main()
