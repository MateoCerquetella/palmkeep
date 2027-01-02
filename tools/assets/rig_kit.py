"""Palmkeep's robots, rigged and animated: a Shape (model_kit.py) whose children are bones, ten clips written as
functions of time, and one skinned USDZ out with every clip end to end on a single timeline.

A character is made of three things:
  shape     each `with s.child("ForearmL", (x, y, z)):` is a bone that turns about that pivot (model space, mm)
            and carries the parts made inside it, rigidly. Model it standing in a relaxed A-pose, feet at z = 0.
  parents   {"ForearmL": "ArmL", ...}; a bone left out hangs from the root.
  clips     {"idle": (seconds, fn), ...} for every name in CLIPS. fn(p, t) poses p (a Pose) for t in 0-1.
finish_character() bakes, skins, animates, grounds and exports it; clip_table() writes ArtClips.swift; sheet() and
beauty() render it to look at.

Angles, everywhere: degrees about the model's own axes, through the bone's pivot.
  pitch +   the top nods forward (the front is -Y); what hangs below swings back; toes go down
  roll +    leans to its left (+X)
  yaw +     turns to its left
.L is +X, .R is -X (its own left and right).
"""
import bmesh
import bpy
import math
import os
import re
import numpy as np
from mathutils import Matrix, Vector

from model_kit import MM, finish, select_only, tris, window

FPS = 30
CLIPS = ("idle", "walk", "attack", "held", "fly", "hit", "die", "rise", "taunt", "cheer")
LOOPS = {"idle", "walk", "run", "ready", "attack", "held", "fly", "cheer", "hoist", "weld", "twin"}  # (the last three: bosses' own)
FORWARD, BACK, UP = Vector((0, -1, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))
RED, CYAN = (0.95, 0.03, 0.05), (0.02, 0.62, 0.95)


# MARK: Time

def smooth(k):
    k = min(1.0, max(0.0, k))
    return k * k * (3 - 2 * k)


EASES = {
    "smooth": smooth,
    "linear": lambda k: k,
    "in": lambda k: k * k,
    "out": lambda k: 1 - (1 - k) ** 2,
    "snap": lambda k: 1 - (1 - k) ** 4,                                  # there almost at once
    "back": lambda k: 1 + 2.7 * (k - 1) ** 3 + 1.7 * (k - 1) ** 2,       # past the mark, then onto it
    "hold": lambda k: 0.0,
}


def track(t, *keys):
    """A value over time: (when, value[, ease into it]) keys. Values are numbers or tuples. Before the first and
    after the last it holds still."""
    if t <= keys[0][0]:
        return keys[0][1]
    for a, b in zip(keys, keys[1:]):
        if t <= b[0]:
            k = EASES[b[2] if len(b) > 2 else "smooth"]((t - a[0]) / max(1e-6, b[0] - a[0]))
            if isinstance(a[1], tuple):
                return tuple(x + (y - x) * k for x, y in zip(a[1], b[1]))
            return a[1] + (b[1] - a[1]) * k
    return keys[-1][1]


def wave(t, cycles=1, phase=0.0):
    """A sine, -1 to 1; whole cycles loop cleanly. phase in cycles."""
    return math.sin(2 * math.pi * (cycles * t + phase))


def hump(t, a, b):
    """0 up to 1 and back to 0 between a and b."""
    return math.sin(math.pi * min(1.0, max(0.0, (t - a) / (b - a)))) if b > a else 0.0


def jolt(t, at=0.0, decay=6.0, swings=2.0):
    """A knock at `at` that rings and dies away: 1, then swinging through 0."""
    return 0.0 if t < at else math.exp(-decay * (t - at)) * math.cos(2 * math.pi * swings * (t - at))


def step(phase, stride, lift, duty=0.6, push=20.0, strike=-10.0, toe=5.0, heel=4.0):
    """One foot's trip through a walk, phase in cycles: (y, z, pitch), y backward from its rest spot. It lands
    heel first in front, is carried back flat, pushes off its toe, and swings forward. toe, heel: how far the
    sole reaches in front of and behind the ankle (mm), so the edge it rolls over stays on the ground."""
    phase %= 1.0
    if phase < duty:
        k = phase / duty
        y, z = stride * (k - 0.5), 0.0
        pitch = strike * (1 - smooth(k / 0.18)) + push * smooth((k - 0.68) / 0.32)
    else:
        k = (phase - duty) / (1 - duty)
        y, z = stride * (0.5 - smooth(k)), lift * math.sin(math.pi * k) ** 0.8
        pitch = track(k, (0, push), (0.4, push * 0.6), (0.85, strike * 1.3), (1, strike))
    edge = toe if pitch > 0 else heel
    return y, z + edge * math.sin(math.radians(abs(pitch))), pitch


def sprint(phase, stride, high, duty=0.36, push=36.0, strike=5.0, toe=5.0, heel=4.0):
    """One foot's trip through a run, as step(): down on the ball of the foot a little in front, off the toe, the heel flung
    up behind (high: how far the ankle rises), the knee through. Less than half of it on the ground: between one foot
    and the other there's none."""
    phase %= 1.0
    edge = toe if strike > 0 else heel
    down, off = edge * math.sin(math.radians(abs(strike))), toe * math.sin(math.radians(push))
    if phase < duty:
        k = phase / duty
        pitch = strike * (1 - smooth(k / 0.35)) + push * smooth((k - 0.42) / 0.58)
        return stride * (k - 0.5), (toe if pitch > 0 else heel) * math.sin(math.radians(abs(pitch))), pitch
    k = (phase - duty) / (1 - duty)
    y = stride * track(k, (0, 0.5), (0.24, 0.80, "out"), (0.80, -0.64), (1, -0.5, "in"))
    z = track(k, (0, off), (0.36, high, "out"), (0.72, 0.5 * high), (1, down, "in"))
    return y, z, track(k, (0, push), (0.30, 1.75 * push), (0.74, -6), (1, strike))


# MARK: Bones and poses

class Bones:
    """Where the bones are at rest and who hangs from whom."""

    def __init__(self, shape, parents):
        self.pivot = {"root": Vector()}
        for spec in shape.nodes[1:]:
            self.pivot[spec[0]] = spec[1].copy()
        self.parent = {name: parents.get(name, "root") for name in self.pivot if name != "root"}
        for name, up in list(parents.items()) + list(self.parent.items()):
            if name not in self.pivot or up not in self.pivot:
                raise RuntimeError(f"no bone called {name if name not in self.pivot else up}")
        self.order = sorted(self.pivot, key=lambda b: (self.depth(b), b))

    def depth(self, bone):
        return 0 if bone == "root" else 1 + self.depth(self.parent[bone])


def turned(pitch, roll, yaw):
    return Matrix.Rotation(math.radians(yaw), 4, "Z") @ Matrix.Rotation(math.radians(pitch), 4, "X") \
        @ Matrix.Rotation(math.radians(roll), 4, "Y")


class Pose:
    """One moment. turn, move and grow add up; reach and level are goals, met after everything else is posed."""

    def __init__(self, bones):
        self.bones = bones
        self.angles = {b: [0.0, 0.0, 0.0] for b in bones.pivot}
        self.offset = {b: Vector() for b in bones.pivot}
        self.size = {b: Vector((1, 1, 1)) for b in bones.pivot}
        self.spun = {}    # bone -> a rotation about axes of its own
        self.goals = {}   # bone -> what it must do
        self.fixed = {}   # bone -> its solved local matrix

    # Posing

    def turn(self, bone, pitch=0.0, roll=0.0, yaw=0.0):
        for i, v in enumerate((pitch, roll, yaw)):
            self.angles[bone][i] += v

    def spin(self, bone, turn):
        """turn(), by a matrix: a finger bends about an axis that's none of the model's."""
        self.spun[bone] = turn.to_4x4()

    def move(self, bone, x=0.0, y=0.0, z=0.0):
        """mm, along the axes of the bone it hangs from."""
        self.offset[bone] += Vector((x, y, z))

    def grow(self, bone, x=1.0, y=None, z=None):
        """Stretched along its own axes: one number for all three."""
        s = Vector((x, x if y is None else y, x if z is None else z))
        self.size[bone] = Vector(a * b for a, b in zip(self.size[bone], s))

    def reach(self, upper, lower, tip, target, bend=BACK, pull=1.0):
        """Two bones stretch out so that tip (a bone at the end of lower, or a rest-space point) lands on target:
        a model-space point, or (bone, rest-space point) to follow a bone. The joint between them points along
        bend. pull below 1 goes only part of the way from where the bones already are."""
        self.goals[upper] = ("reach", lower, tip, target, Vector(bend), pull)

    def level(self, bone, pitch=0.0, roll=0.0, yaw=0.0):
        """Turned this way in model space whatever it hangs from: a foot flat on the ground, a level gun."""
        self.goals[bone] = ("level", turned(pitch, roll, yaw))

    def face(self, bone, turn):
        """level(), by a rotation matrix."""
        self.goals[bone] = ("level", turn.to_4x4())

    def free(self, *bones):
        """Forget the goals of these bones, so turn() decides."""
        for b in bones:
            self.goals.pop(b, None)

    # Reading

    def local(self, bone):
        if bone in self.fixed:
            return self.fixed[bone]
        at = self.bones.pivot[bone]
        return Matrix.Translation(at + self.offset[bone]) @ turned(*self.angles[bone]) @ self.spun.get(bone, Matrix.Identity(4)) \
            @ Matrix.Diagonal((*self.size[bone], 1)) @ Matrix.Translation(-at)

    def world(self, bone):
        """Takes a rest-space point on the bone to where it is now."""
        m = self.local(bone)
        while bone != "root":
            bone = self.bones.parent[bone]
            m = self.local(bone) @ m
        return m

    def spot(self, bone, point=None):
        return self.world(bone) @ Vector(self.bones.pivot[bone] if point is None else point)

    # Solving

    def solve(self):
        for bone in sorted(self.goals, key=self.bones.depth):
            goal = self.goals[bone]
            above = self.world(self.bones.parent[bone]) if bone != "root" else Matrix.Identity(4)
            at = self.bones.pivot[bone]
            if goal[0] == "level":
                now = above @ (at + self.offset[bone])
                self.fixed[bone] = above.inverted() @ Matrix.Translation(now) @ goal[1] @ Matrix.Translation(-at)
            else:
                self.stretch(bone, above, *goal[1:])
        return self

    def stretch(self, upper, above, lower, tip, target, bend, pull):
        a, b = self.bones.pivot[upper], self.bones.pivot[lower]
        c = Vector(self.bones.pivot[tip] if isinstance(tip, str) else tip)
        if isinstance(target[0], str):
            target = self.world(target[0]) @ Vector(target[1])
        target = Vector(target)
        if pull < 1:
            target = (self.world(lower) @ c).lerp(target, pull)
        start = above @ (a + self.offset[upper])
        l1, l2 = (b - a).length, (c - b).length
        way = target - start
        d = min(max(way.length, abs(l1 - l2) + 0.05), (l1 + l2) * 0.999)
        u = way.normalized() if way.length > 1e-6 else -UP
        side = bend - u * bend.dot(u)
        side = side.normalized() if side.length > 1e-4 else u.orthogonal().normalized()
        along = (l1 * l1 + d * d - l2 * l2) / (2 * d)
        joint = start + u * along + side * math.sqrt(max(0.0, l1 * l1 - along * along))
        end = start + u * d
        # The plane it bends in, at rest: from the joint's own offset if it has one, else from bend.
        line = (c - a).normalized()
        off = (b - a) - line * (b - a).dot(line)
        if off.length < 0.04 * (l1 + l2):
            off = bend - line * bend.dot(line)
        rest, now = line.cross(off).normalized(), u.cross(side).normalized()

        def basis(along, normal):
            x = along.normalized()
            n = (normal - x * normal.dot(x)).normalized()
            return Matrix((x, n.cross(x), n)).transposed()
        r1 = basis(joint - start, now) @ basis(b - a, rest).transposed()
        r2 = basis(end - joint, now) @ basis(c - b, rest).transposed()
        g1 = Matrix.Translation(start) @ r1.to_4x4() @ Matrix.Translation(-a)
        g2 = Matrix.Translation(joint) @ r2.to_4x4() @ Matrix.Translation(-b)
        self.fixed[upper] = above.inverted() @ g1
        self.fixed[lower] = g1.inverted() @ g2


# MARK: Clips two-legged robots share

class Biped:
    """The ten clips for something with two legs and two arms, shaped by a few numbers. A character takes these and
    replaces the ones that make it itself (they can call each other: `b.walk(p, t)` then change the arms).

    Bones it needs: Hips > Chest > Head, Chest > Arm{L,R} > Forearm{L,R} > Hand{L,R}, Hips > Thigh{L,R} > Shin{L,R} >
    Foot{L,R}. Head and Hand are optional. gun: a bone hanging from Chest that both hands hold at grips.

    hands: where the hands wait, as {"L": point, "R": point} in rest-space mm, carried by the chest.
    elbows: which way the elbows point, mirrored for R."""

    def __init__(self, bones, hands, elbows=(0.5, 1.0, -0.3), gun=None, grips=None, crouch=1.5, lean=4.0, spread=0.0,
                 stride=14.0, lift=4.0, duty=0.58, bob=0.8, sway=0.9, twist=7.0, swing=5.0, walk_lean=6.0, toe=5.0, heel=4.0,
                 knees=(0.15, -1.0, 0.0), hop=9.0, dash=12.0, high=10.0):
        self.bones, self.hands, self.gun, self.grips = bones, {k: Vector(v) for k, v in hands.items()}, gun, grips or {}
        self.elbows, self.knees = elbows, knees
        self.crouch, self.lean, self.spread = crouch, lean, spread
        self.stride, self.lift, self.duty, self.bob, self.sway = stride, lift, duty, bob, sway
        self.twist, self.swing, self.walk_lean, self.toe, self.heel, self.hop = twist, swing, walk_lean, toe, heel, hop
        self.dash, self.high = dash, high    # a run's stride on the ground, and how far its ankles come up
        self.has = bones.pivot.__contains__

    # Building blocks

    def hand(self, p, side, at, bend=None, on="Chest"):
        """Puts a hand at a rest-space point carried by a bone (on=None: a point in model space)."""
        m = 1 if side == "L" else -1
        e = bend or self.elbows
        tip = f"Hand{side}" if self.has(f"Hand{side}") else self.bones.pivot[f"Forearm{side}"] + self.tip(side)
        p.reach(f"Arm{side}", f"Forearm{side}", tip, (on, tuple(at)) if on else tuple(at), bend=(e[0] * m, e[1], e[2]))

    def tip(self, side):
        return (self.bones.pivot[f"Forearm{side}"] - self.bones.pivot[f"Arm{side}"])

    def foot(self, p, side, x=0.0, y=0.0, z=0.0, pitch=0.0, yaw=0.0):
        """Puts a foot this far from where it stands at rest."""
        m = 1 if side == "L" else -1
        at = self.bones.pivot[f"Foot{side}"] + Vector((x + self.spread * m, y, z))
        p.reach(f"Thigh{side}", f"Shin{side}", f"Foot{side}", tuple(at), bend=(self.knees[0] * m, self.knees[1], self.knees[2]))
        p.level(f"Foot{side}", pitch=pitch, yaw=yaw)

    def loose(self, p, arms=True, legs=True):
        """Off the ground: limbs swing from turn() instead of reaching for anything."""
        for side in "LR":
            if legs:
                p.free(f"Thigh{side}", f"Foot{side}")
            if arms:
                p.free(f"Arm{side}")

    def head(self, p, pitch=0.0, roll=0.0, yaw=0.0):
        if self.has("Head"):
            p.turn("Head", pitch, roll, yaw)

    def base(self, p, t=0.0):
        """How it stands when nothing is going on: every clip starts from this."""
        p.move("Hips", z=-self.crouch)
        p.turn("Chest", pitch=self.lean)
        self.head(p, pitch=-self.lean * 0.7)
        for side in "LR":
            self.foot(p, side)
            if side in self.grips:
                self.hand(p, side, self.grips[side], on=self.gun)
            else:
                self.hand(p, side, self.hands[side])

    # The clips

    def idle(self, p, t):
        breath = wave(t, 2)
        p.move("Hips", x=0.5 * wave(t), z=-0.25 * breath)
        p.turn("Chest", pitch=1.2 * breath, roll=-1.2 * wave(t), yaw=2.0 * wave(t, 1, 0.2))
        self.head(p, pitch=-1.0 * breath, yaw=track(t, (0.0, 0), (0.12, 14, "back"), (0.42, 14), (0.52, -12, "back"), (0.82, -12), (1.0, 0)),
                  roll=2.0 * wave(t, 1, 0.1))
        for side in "LR":
            if side not in self.grips:
                self.hand(p, side, self.hands[side] + Vector((0, 0, 0.5 * wave(t, 2, 0.15))))

    def walk(self, p, t):
        for side, off in (("L", 0.0), ("R", 0.5)):
            y, z, pitch = step(t + off, self.stride, self.lift, self.duty, toe=self.toe, heel=self.heel)
            self.foot(p, side, y=y, z=z, pitch=pitch)
        # L lands at t = 0. Lowest just after a landing, highest as the feet pass; the weight goes over the leg that stands.
        over = wave(t, 1, 0.02)
        p.move("Hips", x=self.sway * over, z=-self.bob * math.cos(4 * math.pi * (t - 0.04)) - self.bob * 0.4)
        p.turn("Hips", pitch=self.walk_lean * 0.35, roll=2.0 * over, yaw=self.twist * math.cos(2 * math.pi * t))
        p.turn("Chest", pitch=self.walk_lean * 0.65, roll=-3.0 * over, yaw=-1.8 * self.twist * math.cos(2 * math.pi * t))
        self.head(p, pitch=-self.walk_lean * 0.8 + 1.5 * math.cos(4 * math.pi * t), yaw=0.8 * self.twist * math.cos(2 * math.pi * t))
        for side, sign in (("L", 1), ("R", -1)):
            if side not in self.grips:
                c = math.cos(2 * math.pi * t) * sign      # the left hand is back as the left foot lands
                self.hand(p, side, self.hands[side] + Vector((0, self.swing * c, self.swing * 0.25 * (1 - abs(c)) * -1)))

    def run(self, p, t):
        """Flat out: leaning into it, both feet off the ground twice a round."""
        for side, off in (("L", 0.0), ("R", 0.5)):
            y, z, pitch = sprint(t + off, self.dash, self.high, toe=self.toe, heel=self.heel)
            self.foot(p, side, y=y, z=z, pitch=pitch)
        # L lands at t = 0, and that side's hip is in front. Lowest in the middle of each landing, highest between them.
        over, turn, beat = wave(t, 1, 0.07), math.cos(2 * math.pi * t), math.cos(4 * math.pi * (t - 0.18))
        p.move("Hips", x=0.5 * self.sway * over, y=-0.8, z=-1.3 * self.bob * beat - 0.9)
        p.turn("Hips", pitch=self.walk_lean * 0.6, roll=2.5 * over, yaw=-self.twist * turn)
        p.turn("Chest", pitch=self.walk_lean * 0.9, roll=-3.5 * over, yaw=2.3 * self.twist * turn)
        self.head(p, pitch=-self.walk_lean * 1.3 + 2.5 * beat, yaw=-1.2 * self.twist * turn)
        for side, sign in (("L", 1), ("R", -1)):
            if side not in self.grips:
                c = turn * sign      # the left hand is back as the left foot lands
                self.hand(p, side, self.hands[side] + Vector((0, 1.7 * self.swing * c, -0.9 * self.swing * c)))

    def punt(self, p, t, seconds=0.42):
        """Its right foot goes through the ball as the clip starts, and on up; its arms go the other way. Returns how far up it is."""
        s = t * seconds
        up = track(s, (0, 0.3), (0.09, 1, "out"), (0.16, 0.94), (0.31, 0.06), (0.42, 0))
        toes = 16 * hump(s, 0.0, 0.26)
        leg = self.bones.pivot["ThighR"].z - self.bones.pivot["FootR"].z
        self.foot(p, "R", x=1.0 * up, y=-0.88 * leg * up, z=0.7 * leg * max(0.0, (up - 0.25) / 0.75), pitch=-36 * up)
        self.foot(p, "L", y=1.2 * up, z=self.toe * math.sin(math.radians(toes)), pitch=toes)
        p.move("Hips", x=0.8 * up, y=0.9 * up, z=0.8 * up)
        p.turn("Hips", pitch=-9 * up, yaw=15 * up)
        p.turn("Chest", pitch=-5 * up, yaw=-32 * up)
        self.head(p, pitch=11 * up, yaw=15 * up)
        for side, m in (("L", 1), ("R", -1)):
            if side not in self.grips:
                self.hand(p, side, self.hands[side] + Vector((3 * m, -5 * m, 4)) * up)
        return up

    def held(self, p, t):
        """Dangling from something: legs pedal, arms wave."""
        self.loose(p)
        p.turn("Hips", pitch=-6 + 4 * wave(t), roll=5 * wave(t, 1, 0.25))
        p.turn("Chest", pitch=-6 + 4 * wave(t, 1, 0.1), roll=-8 * wave(t, 1, 0.2))
        self.head(p, pitch=10 + 6 * wave(t, 2), yaw=18 * wave(t))
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.5)):
            p.turn(f"Thigh{side}", pitch=-28 + 34 * wave(t, 1, off), roll=6 * m)
            p.turn(f"Shin{side}", pitch=38 + 26 * wave(t, 1, off + 0.25))
            p.turn(f"Foot{side}", pitch=20 + 14 * wave(t, 1, off))
            p.turn(f"Arm{side}", pitch=-20 + 20 * wave(t, 2, off), roll=-(95 + 22 * wave(t, 1, off + 0.3)) * m)
            p.turn(f"Forearm{side}", roll=-(35 + 25 * wave(t, 2, off)) * m)

    def fly(self, p, t):
        """Through the air, spread out and helpless (the game tumbles the whole body)."""
        self.loose(p)
        p.turn("Chest", pitch=-14 + 6 * wave(t), roll=6 * wave(t, 1, 0.3))
        self.head(p, pitch=-16 + 8 * wave(t, 2))
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.5)):
            p.turn(f"Thigh{side}", pitch=14 + 30 * wave(t, 1, off), roll=-22 * m)
            p.turn(f"Shin{side}", pitch=30 + 18 * wave(t, 1, off + 0.2))
            p.turn(f"Foot{side}", pitch=25)
            p.turn(f"Arm{side}", pitch=-10 + 40 * wave(t, 1, off + 0.5), roll=-(80 + 12 * wave(t, 2)) * m)
            p.turn(f"Forearm{side}", roll=-(20 + 14 * wave(t, 2, off)) * m)

    def hit(self, p, t):
        k = track(t, (0, 0), (0.14, 1, "snap"), (0.4, 0.75), (1, 0))
        p.move("Hips", y=2.6 * k, z=-1.2 * k)
        p.turn("Chest", pitch=-20 * k, yaw=10 * k)
        self.head(p, pitch=-22 * k + 12 * hump(t, 0.3, 0.8), yaw=-14 * k)
        for side, m in (("L", 1), ("R", -1)):
            if side not in self.grips:
                self.hand(p, side, self.hands[side] + Vector((5 * m, 1, 5)) * k)

    def die(self, p, t):
        """Knocked back off its feet, down flat on its back, a bounce, and still."""
        fall = track(t, (0.0, 0), (0.12, -8, "out"), (0.46, -86, "in"), (0.58, -78, "out"), (0.7, -88, "in"), (1, -88))
        hop = track(t, (0.0, 0), (0.16, 3.0, "out"), (0.46, 0, "in"), (0.58, 1.6, "out"), (0.7, 0, "in"), (1, 0))
        p.turn("root", pitch=fall)
        p.move("root", y=track(t, (0, 0), (0.46, 7, "out"), (1, 9)), z=hop)
        loose = track(t, (0.05, 0), (0.3, 1), (1, 1))
        self.limp(p, loose, t)

    def limp(self, p, k, t):
        """Limbs let go, k of the way to lying slack."""
        still = 1 - track(t, (0.4, 0), (0.95, 1))
        self.loose(p)
        p.turn("Chest", pitch=-10 * k)
        self.head(p, pitch=(-24 + 14 * jolt(t, 0.46, 9, 4)) * k, yaw=22 * k * track(t, (0.4, 0), (0.75, 1)))
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.35)):
            p.turn(f"Thigh{side}", pitch=(-26 * (1 + 0.6 * wave(t, 1.5, off) * still) - (14 if m > 0 else 0)) * k, roll=-10 * m * k)
            p.turn(f"Shin{side}", pitch=(34 + 24 * wave(t, 2, off) * still + (22 if m > 0 else 0)) * k)
            p.turn(f"Foot{side}", pitch=22 * k)
            p.turn(f"Arm{side}", pitch=(-22 * wave(t, 1.5, off) * still) * k, roll=-(62 + 24 * still * wave(t, 2, off)) * m * k)
            p.turn(f"Forearm{side}", roll=-(16 + 20 * still) * m * k, pitch=-14 * k)

    def rise(self, p, t):
        """Lands in a heap and springs up past its height."""
        k = track(t, (0, 1), (0.22, 1), (0.62, -0.32, "out"), (0.82, 0.12), (1, 0))
        p.move("Hips", z=-self.crouch * 0.2 - 7.0 * k)
        p.turn("Chest", pitch=34 * k)
        self.head(p, pitch=24 * k)
        for side, m in (("L", 1), ("R", -1)):
            if side not in self.grips:
                self.hand(p, side, self.hands[side].lerp(Vector((5 * m, -7, self.bones.pivot["Hips"].z * 0.55)), max(0.0, k))
                          + Vector((3 * m, 0, 6)) * max(0.0, -k) * 2)

    def cheer(self, p, t):
        """Jumping with its arms up."""
        air = hump(t, 0.28, 0.78)
        down = track(t, (0, 0.6), (0.2, 1), (0.3, -0.35, "out"), (0.72, -0.2), (0.84, 0.9, "out"), (1, 0.6))
        p.move("Hips", z=self.hop * air - 3.0 * max(0.0, down) + 1.0 * max(0.0, -down))
        p.turn("Chest", pitch=8 * down - 8 * air, yaw=6 * wave(t))
        self.head(p, pitch=-14 * air - 4, roll=6 * wave(t, 2))
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.12)):
            self.foot(p, side, z=self.hop * air * 1.05, pitch=26 * air, y=2.5 * air * m)
            shoulder = self.bones.pivot[f"Arm{side}"]
            up = shoulder + Vector((7 * m, -2, 11 + 5 * hump((t + off) % 1, 0.2, 0.9)))
            if side in self.grips and side == "L":
                self.hand(p, side, self.grips[side], on=self.gun)
            else:
                self.hand(p, side, up)

    def taunt(self, p, t):
        """Beats its chest and leans in for a look."""
        k = track(t, (0, 0), (0.16, 1, "back"), (0.84, 1), (1, 0))
        p.turn("Chest", pitch=(-10 + 22 * track(t, (0.55, 0), (0.68, 1, "back"))) * k)
        self.head(p, pitch=(6 - 14 * track(t, (0.55, 0), (0.68, 1))) * k, roll=8 * wave(t, 2) * k)
        chest = self.bones.pivot["Chest"]
        for side, m, off in (("L", 1, 0.0), ("R", -1, 0.5)):
            if side not in self.grips:
                knock = max(0.0, wave(t, 4, off)) * track(t, (0.15, 1), (0.55, 1), (0.6, 0))
                out = Vector((9 * m, -7, 4)) + chest
                self.hand(p, side, self.hands[side].lerp(out.lerp(Vector((3 * m, -8, 3)) + chest, knock), k))

    # Attacks

    def fire(self, p, t, kick=3.0, climb=9.0, rounds=1):
        """The gun goes off at the start of each round and settles."""
        r = (t * rounds) % 1.0
        k = math.exp(-5.5 * r) * (1 - math.exp(-60 * r - 0.8)) * smooth((1 - r) / 0.2)
        p.move(self.gun, y=kick * k)
        p.turn(self.gun, pitch=-climb * k)
        p.move("Hips", y=0.5 * kick * k)
        p.turn("Chest", pitch=-0.5 * climb * k, yaw=2 * k)
        self.head(p, pitch=0.25 * climb * k)

    def clips(self, **own):
        """{clip: (seconds, fn)}, with `own` replacing or retiming: attack=(0.6, fn), walk=0.5."""
        made = {"idle": (2.6, self.idle), "walk": (0.7, self.walk), "held": (0.8, self.held), "fly": (0.6, self.fly),
                "hit": (0.4, self.hit), "die": (0.95, self.die), "rise": (0.7, self.rise), "taunt": (1.5, self.taunt),
                "cheer": (0.75, self.cheer)}
        for name, spec in own.items():
            made[name] = (spec, made[name][1]) if isinstance(spec, (int, float)) else spec
        return {name: (seconds, self.based(fn)) for name, (seconds, fn) in made.items()}

    def based(self, fn):
        def posed(p, t):
            self.base(p, t)
            fn(p, t)
        return posed


# MARK: From shape to skinned, animated model

def rest_points(home, shape):
    """Every vertex by bone, rest-space mm (homogeneous, for numpy)."""
    out = {}
    for o in home.objects:
        if o.type != "MESH" or not o.data.vertices:
            continue
        co = np.empty(len(o.data.vertices) * 3)
        o.data.vertices.foreach_get("co", co)
        co = co.reshape(-1, 3) / MM
        name = re.sub(r"\.\d+$", "", o.name)
        pivot = next((s[1] for s in shape.nodes[1:] if s[0] == name), None)
        if pivot is None:
            name = "root"
        else:
            co = co + np.array(pivot)
        out[name] = np.hstack([co, np.ones((len(co), 1))])
    return out


def solve_clips(name, bones, clips, points, floating=()):
    """[(clip, first frame, [{bone: local matrix}])] with each frame lifted out of the ground, and how fast it walks and runs."""
    missing = [c for c in CLIPS if c not in clips]
    if missing:
        raise RuntimeError(f"{name} has no {missing}")
    made, gait = [], {}
    for clip in CLIPS + tuple(c for c in clips if c not in CLIPS):  # a boss brings some of its own
        seconds, fn = clips[clip]
        n = max(2, round(seconds * FPS))
        frames, lows, tops, soles = [], [], [], []
        for i in range(n + 1):
            p = Pose(bones)
            fn(p, i / n)
            p.solve()
            local = {b: p.local(b) for b in bones.order}
            spots = {b: (points[b] @ np.array(p.world(b)).T)[:, :3] for b in points}
            low = min(s[:, 2].min() for s in spots.values())
            if clip not in floating and low < 0:
                local["root"] = Matrix.Translation((0, 0, -low)) @ local["root"]
                for s in spots.values():
                    s[:, 2] -= low
            frames.append(local)
            lows.append(low)
            tops.append(max(s[:, 2].max() for s in spots.values()))
            if clip in ("walk", "run"):
                soles.append(np.vstack([spots[b] for b in sorted(spots)]))
        if clip in LOOPS:
            gap = max((a.to_translation() - b.to_translation()).length + 10 * (a.to_quaternion().rotation_difference(b.to_quaternion()).angle)
                      for a, b in ((frames[0][k], frames[-1][k]) for k in bones.order))
            if gap > 0.3:
                print(f"POP {name} {clip}: its end doesn't meet its start ({gap:.2f})")
        print(f"CLIP {name:9s} {clip:6s} {n / FPS:4.2f} s  lowest {min(lows):6.2f} to {max(lows):5.2f} mm, top {max(tops):5.1f} mm")
        if soles:
            speeds = []
            for a, b in zip(soles, soles[1:]):
                down = (a[:, 2] < 0.6) & (b[:, 2] < 0.6)
                if down.sum():
                    speeds.append(float(np.median(b[down, 1] - a[down, 1])) * FPS * MM)
            if speeds and np.median(speeds) > 0.002:
                gait[clip] = float(np.median(speeds))
                print(f"GAIT {name} {clip} {gait[clip]:.4f} m/s")
        made.append((clip, frames))
    return made, gait


def follow(bones, clips, points):
    """{label: [x, y, z, x, y, z ...]}: where a point on a bone is on every frame of a clip, in the game's axes and metres.
    points: {label: (clip, bone, rest-space point)}. The game puts things there: what a crane holds, a torch's sparks."""
    out = {}
    for label, (clip, bone, point) in points.items():
        seconds, fn = clips[clip]
        n = max(2, round(seconds * FPS))
        out[label] = []
        for i in range(n + 1):
            p = Pose(bones)
            fn(p, i / n)
            p.solve()
            x, y, z = p.spot(bone, point) * MM
            out[label] += [x, z, -y]
    return out


def skin_onto(name, home, bones):
    """One mesh, every vertex on one bone, and the armature it hangs on. Returns both."""
    parts = [o for o in home.objects if o.type == "MESH"]
    for o in parts:
        bone = re.sub(r"\.\d+$", "", o.name)
        o.vertex_groups.new(name=bone if bone in bones.parent else "root").add(range(len(o.data.vertices)), 1.0, "REPLACE")
    bpy.context.view_layer.update()
    for o in parts:
        place = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = Matrix.Identity(4)
        with bpy.context.temp_override(object=o, active_object=o, selected_objects=[o]):
            for m in list(o.modifiers):
                if o.data.polygons:
                    bpy.ops.object.modifier_apply(modifier=m.name)
                else:
                    o.modifiers.remove(m)
        o.data.transform(place)
        if not o.data.uv_layers:
            o.data.uv_layers.new(name="UVMap")
    body = max(parts, key=lambda o: len(o.data.vertices))
    select_only([body] + [o for o in parts if o is not body])
    with window():
        bpy.ops.object.join()
    body.name = name + "Mesh"
    body.data.name = name + "Mesh"
    body.location = (0, 0, 0)

    arm = bpy.data.objects.new(name + "Rig", bpy.data.armatures.new("Armature"))
    home.objects.link(arm)
    select_only([arm])
    with window():
        bpy.ops.object.mode_set(mode="EDIT")
        for b in bones.order:
            e = arm.data.edit_bones.new(b)
            e.head = bones.pivot[b] * MM
            e.tail = e.head + Vector((0, 0, 0.004))
            e.roll = 0
        for b, up in bones.parent.items():
            arm.data.edit_bones[b].parent = arm.data.edit_bones[up]
        bpy.ops.object.mode_set(mode="OBJECT")
    body.parent = arm
    body.modifiers.new("Rig", "ARMATURE").object = arm
    return arm, body


def usdz(path, arm, body, name, moving):
    """<path>: a skinned model, with its timeline if it's moving."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    select_only([arm, body])
    with window():
        bpy.ops.wm.usd_export(filepath=path, selected_objects_only=True, export_materials=True, generate_preview_surface=True,
                              evaluation_mode="RENDER", convert_orientation=True, export_global_forward_selection="NEGATIVE_Z",
                              export_global_up_selection="Y", export_lights=False, export_cameras=False, export_animation=moving,
                              export_armatures=True, only_deform_bones=False, root_prim_path="/root", triangulate_meshes=True,
                              accessibility_label=name)
    print(f"EXPORTED {name}.usdz  {tris(body)} tris  {os.path.getsize(path) // 1024} KB")


def finish_rig(name, shape, parents, out=None, **look):
    """A Shape baked, skinned to its bones and exported as it stands, without a clip: the game poses it bone by bone.
    Returns its bones and its collection (the parts, still apart, if there's no out)."""
    bones = Bones(shape, parents)
    home = finish(name, shape, jointed=True, **({"floor": False} | look))
    if out:
        arm, body = skin_onto(name, home, bones)
        print(f"RIGGED {name}: {len(bones.order)} bones, {tris(body)} tris")
        usdz(os.path.join(out, f"{name}.usdz"), arm, body, name, moving=False)
    return bones, home


def finish_character(name, shape, parents, clips, out=None, floating=(), points=None, **look):
    """Bakes the Shape, skins it to its bones, lays the clips on one timeline and exports <out>/<name>.usdz.
    clips: the dict, or a function of the Bones that returns it. floating: clips that may dip below the ground
    (a flyer's). points: see follow(). Returns (table row, gait, points' paths) for clip_table()."""
    bones = Bones(shape, parents)
    if callable(clips):
        clips = clips(bones)
    home = finish(name, shape, jointed=True, **({"floor": False} | look))
    spots = rest_points(home, shape)
    made, gait = solve_clips(name, bones, clips, spots, floating)
    scene = bpy.context.scene
    scene.render.fps = FPS
    arm, body = skin_onto(name, home, bones)

    # The timeline: every bone keyed on every frame, clips two frames apart.
    keys, table, frame = {}, [], 0
    rest = {b: arm.data.bones[b].matrix_local.copy() for b in bones.order}
    last = {}
    for clip, frames in made:
        table.append((clip, frame / FPS, (frame + len(frames) - 1) / FPS))
        for i, local in enumerate(frames):
            for b in bones.order:
                m = local[b].copy()
                m.translation = m.translation * MM
                loc, rot, size = (rest[b].inverted() @ m @ rest[b]).decompose()
                if b in last and last[b].dot(rot) < 0:
                    rot.negate()
                last[b] = rot
                for prop, value in (("location", loc), ("rotation_quaternion", rot), ("scale", size)):
                    keys.setdefault((b, prop), []).append((frame + i, tuple(value)))
        frame += len(frames) + 1
    action = bpy.data.actions.new(name + "Timeline")
    slot = action.slots.new(id_type="OBJECT", name=arm.name)
    data = arm.animation_data_create()
    data.action, data.action_slot = action, slot
    from bpy_extras.anim_utils import action_ensure_channelbag_for_slot
    bag = action_ensure_channelbag_for_slot(action, slot)
    for (b, prop), samples in keys.items():
        arm.pose.bones[b].rotation_mode = "QUATERNION"
        for k in range(len(samples[0][1])):
            fc = bag.fcurves.new(f'pose.bones["{b}"].{prop}', index=k, group_name=b)
            fc.keyframe_points.add(len(samples))
            fc.keyframe_points.foreach_set("co", [c for f, v in samples for c in (f, v[k])])
            fc.keyframe_points.foreach_set("interpolation", [1] * len(samples))  # LINEAR
            fc.update()
    scene.frame_start, scene.frame_end = 0, frame - 2
    scene.frame_set(0)
    print(f"RIGGED {name}: {len(bones.order)} bones, {tris(body)} tris, {frame - 1} frames")
    if out:
        usdz(os.path.join(out, f"{name}.usdz"), arm, body, name, moving=True)
    return table, gait, follow(bones, clips, points or {})


def clip_table(path, tables, gaits, paths=None):
    """Writes ArtClips.swift, keeping the rows of characters that weren't built this time."""
    rows, speeds, runs, tracks, section = {}, {}, {}, {}, None
    if os.path.exists(path):
        for line in open(path):
            if "static let" in line:
                section = speeds if "gait" in line else runs if "sprint" in line else tracks if "points" in line else rows
            elif line.startswith('        "') and section is not None:
                section[line.split('"')[1]] = line.rstrip("\n")
    for name, table in tables.items():
        entries = ", ".join(f'"{k}": ({a:.4f}, {b:.4f})' for k, a, b in table)
        rows[name] = f'        "{name}": [{entries}],'
        for clip, found in (("walk", speeds), ("run", runs)):
            found.pop(name, None)
            if (gaits.get(name) or {}).get(clip):
                found[name] = f'        "{name}": {gaits[name][clip]:.4f},'
        tracks.pop(name, None)
        if (paths or {}).get(name):
            spots = ", ".join(f'"{k}": [{", ".join(f"{v:.4f}" for v in line)}]' for k, line in paths[name].items())
            tracks[name] = f'        "{name}": [{spots}],'
    text = ["// Generated by tools/assets/own_robots.py. Do not edit.",
            "// Clip ranges (seconds) on each character's single animation timeline.", "", "enum ArtClips {",
            "    static let table: [String: [String: (start: Double, end: Double)]] = ["]
    text += [rows[n] for n in sorted(rows)]
    text += ["    ]", "",
             "    /// How fast (m/s) the walk clip's planted feet move back at 1x, at the model's export size. Playing",
             "    /// the walk at speed / (gait * model scale) keeps the feet from sliding. Flyers have none.",
             "    static let gait: [String: Double] = ["]
    text += [speeds[n] for n in sorted(speeds)] + ["    ]", "",
             "    /// The same for the run clip, of those that have one.",
             "    static let sprint: [String: Double] = [" + ("" if runs else ":]")]
    text += [runs[n] for n in sorted(runs)] + (["    ]"] if runs else []) + ["",
             f"    /// Where something a robot holds or works on is through some of its clips: x, y, z on its own axes at the model's",
             f"    /// size, {FPS} times a second.",
             f"    static let rate: Float = {FPS}",
             "    static let points: [String: [String: [Float]]] = [" + ("" if tracks else ":]")]
    text += [tracks[n] for n in sorted(tracks)] + (["    ]"] if tracks else []) + ["}", ""]
    with open(path, "w") as f:
        f.write("\n".join(text))
    print("WROTE", os.path.basename(path))


# MARK: Looking at it

def studio(team=CYAN, floor=True, size=0.12):
    """Soft key, cool rim, dark floor, and the side's colour on Accent and Light."""
    scene = bpy.context.scene
    for n in ("Accent", "Light"):
        m = bpy.data.materials.get(n)
        if m:
            b = next(x for x in m.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
            b.inputs["Base Color"].default_value = b.inputs["Emission Color"].default_value = (*team, 1)
            b.inputs["Emission Strength"].default_value = 2.5 if n == "Light" else 0.35
    stage = bpy.data.collections.get("Studio")
    if stage:
        for o in list(stage.objects):
            bpy.data.objects.remove(o, do_unlink=True)
    else:
        stage = bpy.data.collections.new("Studio")
        scene.collection.children.link(stage)
    if floor:
        me = bpy.data.meshes.new("Floor")
        me.from_pydata([(-3, -3, 0), (3, -3, 0), (3, 3, 0), (-3, 3, 0)], [], [(0, 1, 2, 3)])
        m = bpy.data.materials.get("StudioFloor") or bpy.data.materials.new("StudioFloor")
        m.use_nodes = True
        b = next(x for x in m.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
        b.inputs["Base Color"].default_value, b.inputs["Roughness"].default_value = (0.045, 0.05, 0.065, 1), 0.5
        me.materials.append(m)
        stage.objects.link(bpy.data.objects.new("Floor", me))
    k = size / 0.12
    aim = Vector((0, 0, 0.02 * k))
    for name, at, s, power, colour in (("Key", (-0.25, -0.35, 0.42), 0.25, 5.0, (1, 0.96, 0.9)),
                                       ("Fill", (0.42, -0.3, 0.2), 0.3, 1.6, (0.8, 0.88, 1)),
                                       ("Rim", (0.25, 0.4, 0.3), 0.2, 5.0, (0.6, 0.8, 1))):
        lamp = bpy.data.lights.new(name, "AREA")
        lamp.size, lamp.energy, lamp.color = s * k, power * k * k, colour
        o = bpy.data.objects.new(name, lamp)
        o.location = Vector(at) * k
        o.rotation_euler = (aim - o.location).to_track_quat("-Z", "Y").to_euler()
        stage.objects.link(o)
    world = scene.world or bpy.data.worlds.new("Studio")
    scene.world = world
    world.use_nodes = True
    sky = next(x for x in world.node_tree.nodes if x.type == "BACKGROUND")
    sky.inputs[0].default_value, sky.inputs[1].default_value = (0.55, 0.62, 0.75, 1), 0.55
    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = 24
    scene.view_settings.view_transform = "Standard"
    return stage


def camera(at, aim, lens=70, ortho=None):
    scene = bpy.context.scene
    o = scene.camera
    if not o:
        o = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
        scene.collection.objects.link(o)
        scene.camera = o
    o.data.type = "ORTHO" if ortho else "PERSP"
    if ortho:
        o.data.ortho_scale = ortho
    o.data.lens, o.data.clip_start, o.data.clip_end = lens, 0.005, 20
    o.location = at
    o.rotation_euler = (Vector(aim) - Vector(at)).to_track_quat("-Z", "Y").to_euler()


def shoot(path, width, height):
    r = bpy.context.scene.render
    r.resolution_x, r.resolution_y, r.resolution_percentage = width, height, 100
    r.image_settings.file_format = "JPEG" if path.endswith("jpg") else "PNG"
    r.filepath = path
    bpy.ops.render.render(write_still=True)


def still(body, frame, at, yaw=0.0):
    """A frozen copy of a skinned mesh at a frame of its timeline."""
    scene = bpy.context.scene
    scene.frame_set(frame)
    ev = body.evaluated_get(bpy.context.evaluated_depsgraph_get())
    me = bpy.data.meshes.new_from_object(ev)
    o = bpy.data.objects.new("Still", me)
    o.matrix_world = Matrix.Translation(at) @ Matrix.Rotation(math.radians(yaw), 4, "Z")
    bpy.data.collections["Studio"].objects.link(o)
    return o


def beauty(name, path, team=CYAN, pose="idle", table=None):
    """Front three-quarter, front, side and back in a row, plus one small as it looks on the board."""
    body = bpy.data.objects[name + "Mesh"]
    studio(team)
    start = next((round(a * FPS) for k, a, b in table or [] if k == pose), 0)
    body.hide_render = True
    tall = max((body.matrix_world @ Vector(c)).z for c in body.bound_box)
    wide = max(tall, max(abs(c[i]) * 2 for c in body.bound_box for i in (0, 1)))
    gap = wide * 1.12
    for i, yaw in enumerate((-32, 0, 90, 180)):
        still(body, start, ((i - 1.5) * gap, 0, 0), yaw)
    camera((0, -8 * wide, 2.6 * wide), (0, 0, tall * 0.48), ortho=gap * 4.15)
    shoot(path, 2000, round(2000 * (tall * 1.35 + 0.35 * wide) / (gap * 4.15)))
    body.hide_render = False


def sheet(name, path, table, team=RED, columns=8):
    """A contact sheet: a row per clip, `columns` moments across, seen from the front three-quarter."""
    body = bpy.data.objects[name + "Mesh"]
    studio(team, floor=False)
    body.hide_render = True
    tall = max((body.matrix_world @ Vector(c)).z for c in body.bound_box)
    gap = tall * 1.45
    me = bpy.data.meshes.new("Line")
    for row, (clip, a, b) in enumerate(table):
        z = -row * gap * 1.12
        for i in range(columns):
            f = a + (b - a) * i / (columns if clip in LOOPS else columns - 1)
            o = still(body, round(f * FPS), (0, 0, 0), -35)
            o.location = ((i - (columns - 1) / 2) * gap, 0, z)
        bar = bpy.data.meshes.new("Ground")
        w = columns * gap / 2
        bar.from_pydata([(-w, -tall * 0.6, z), (w, -tall * 0.6, z), (w, tall * 0.6, z), (-w, tall * 0.6, z)], [], [(0, 1, 2, 3)])
        m = bpy.data.materials.get("StudioFloor") or bpy.data.materials.new("StudioFloor")
        m.use_nodes = True
        bar.materials.append(m)
        bpy.data.collections["Studio"].objects.link(bpy.data.objects.new("Ground", bar))
    rows = len(table)
    middle = -(rows - 1) * gap * 1.12 / 2 + tall * 0.5
    camera((0, -3, middle + 0.35), (0, 0, middle), ortho=max(columns * gap, rows * gap * 1.12 * 1.02))
    k = columns * gap / (rows * gap * 1.12)
    shoot(path, round(1900 * min(1, k)) if k < 1 else 1900, 1900 if k < 1 else round(1900 / k))
    body.hide_render = False
