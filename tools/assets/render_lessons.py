"""The first lesson's moving pictures: our own glove shows what your hands can do. The hint over the board plays them, and so does
"How to play" (Palmkeep/Arena/LessonLoop.swift).

    blender -b --factory-startup -noaudio --python tools/assets/render_lessons.py -- <folder> <lesson,...> [block|look|final] [frame ...]

A lesson is one sheet of pictures, read like a page: FRAMES of them, ACROSS to a row, played PACE a second. block and look are for
looking at (<folder>/look, and only the frames you name if you name some); final goes to <folder>/out. The models, their light and
the way they move are the film's (render_film.py). 50 mm is 1 here, and the camera looks along +Y.
"""
import math
import os
import random
import sys
import time

import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import own_gloves  # noqa: E402
import render_cards as rc  # noqa: E402
import render_film as rf  # noqa: E402
import render_key as rk  # noqa: E402
import robots_squad  # noqa: E402
from model_kit import Shape  # noqa: E402
from render_cards import CYAN, GUNMETAL, ICE, K, RED, lamp, link, material, nudge, wardrobe  # noqa: E402
from render_ending import inside, smiling  # noqa: E402
from render_film import dimmer, each, moves, stood, streaks  # noqa: E402
from rig_kit import Pose, hump, jolt, track, turned, wave  # noqa: E402
from robots_swarm import LEGS  # noqa: E402

SIZE = (480, 320)
FRAMES, ACROSS, PACE = 36, 6, 15
QUALITY = {"block": (240, 10, 1), "look": (480, 28, 1), "final": (960, 44, 2)}      # how wide, samples, how much that's shrunk
AMBER = ((0.70, 0.10, 0.01), (1.0, 0.42, 0.05), (1.0, 0.82, 0.46))                  # a flick's light, from cold to hot
BLOOD = ((0.45, 0.0, 0.01), (1.0, 0.06, 0.045), (1.0, 0.58, 0.46))                   # a crawler's
GOLD = (1.0, 0.56, 0.10)


# MARK: The hand

FINGERS = ("index", "middle", "ring", "little")
REST = dict(index=(14, 22, 12), middle=(18, 26, 14), ring=(22, 30, 16), little=(26, 32, 18), thumb=(-50, 94, -36), spread=(-7, -1, 5, 12))
# The middle finger held back by the thumb, the others out of the way; and let go.
LOADED = dict(index=(-8, 14, 8), middle=(58, 52, 26), ring=(8, 20, 12), little=(-2, 16, 10), thumb=(-6, 109, -77), spread=(-10, -1, 7, 17))
FLICKED = dict(index=(-10, 10, 6), middle=(0, 5, 3), ring=(4, 14, 8), little=(-4, 12, 8), thumb=(-34, 90, -56), spread=(-11, -1, 8, 19))
# Thumb and index finger round something flat, round a shockbot, and just before.
REACH = dict(index=(20, 24, 12), middle=(30, 34, 18), ring=(38, 42, 22), little=(42, 44, 24), thumb=(-42, 98, -66), spread=(-8, -1, 5, 11))
PLATE = dict(index=(40, 38, 18), middle=(48, 46, 24), ring=(56, 54, 28), little=(60, 56, 30), thumb=(-24, 113, -72), spread=(-7, -1, 5, 11))
PEBBLE = dict(index=(36, 36, 20), middle=(46, 48, 26), ring=(54, 56, 30), little=(58, 58, 30), thumb=(-24, 100, -79), spread=(-7, -1, 5, 11))
# A hand that isn't yours for the moment, one going to and fro, a fist, and all of it back.
CRAMPED = dict(index=(2, 48, 34), middle=(-4, 54, 38), ring=(2, 52, 36), little=(-6, 50, 32), thumb=(-52, 78, -40), spread=(-13, -3, 8, 20))
LOOSE = dict(index=(4, 20, 12), middle=(8, 24, 14), ring=(12, 28, 16), little=(10, 28, 16), thumb=(-52, 90, -30), spread=(-10, -2, 7, 16))
FIST = dict(index=(62, 74, 40), middle=(66, 76, 42), ring=(68, 76, 42), little=(66, 72, 40), thumb=(-20, 78, -50), spread=(-5, -1, 4, 8))
WIDE = dict(index=(-8, 6, 4), middle=(-4, 6, 4), ring=(-2, 8, 5), little=(-8, 8, 6), thumb=(-66, 84, -18), spread=(-14, -3, 9, 22))
# What's between the fingertips then, in the hand's own space (mm).
HOLD, CARD, SHOT = (-4, 101, -80), (-24, 121, -70), (-24, 118.5, -69)


def posed(f, *keys):
    """A hand on its way from pose to pose, as own_gloves.hand() wants it: (when, pose[, ease])."""
    order = (*FINGERS, "thumb", "spread")
    row = track(f, *((when, tuple(v for part in order for v in pose[part]), *ease) for when, pose, *ease in keys))
    return dict(curl={n: row[3 * i:3 * i + 3] for i, n in enumerate(FINGERS)}, thumb_to=row[12:15], spread=row[15:19])


def held(at, point, way, back):
    """Where a hand is when `point` of it is at `at`, its fingers point that way and its back faces that way."""
    y = Vector(way).normalized()
    z = Vector(back)
    z = (z - y * z.dot(y)).normalized()
    turn = Matrix((y.cross(z), y, z)).transposed().to_4x4()
    return Matrix.Translation(at) @ turn @ Matrix.Scale(K, 4) @ Matrix.Translation(-Vector(point))


class Glove:
    """Your right hand: place(f) is held()'s, pose(f) posed()'s. The two fingers it takes, thumb and `finger`, turn from your light to
    gold as the game's own glove does: gold(f), 0 to 1. forearm(f): where the elbow is, in the hand's own space."""

    def __init__(self, place, pose, finger, gold, cuts=4, forearm=lambda f: (4, -240, -6)):
        self.place, self.pose, self.forearm = place, pose, forearm
        pivots = {node[0]: Vector(node[1]) for node in own_gloves.glove()[0].nodes if node}
        parts = rf.cast("Glove", cuts)[0]
        rest, busy = self.looks = wardrobe(side=CYAN, glow=0.9), wardrobe(side=CYAN, glow=0.9)
        whose = [None] * 3 + [n for n in (*FINGERS, "thumb") for _ in range(3)]      # wear()'s order
        self.objects = []
        for (name, _), mine in zip(self.worn(0), whose):
            me = parts[name].copy()
            me.transform(Matrix.Translation(-pivots[name]))
            for m in busy if mine in (finger, "thumb") else rest:
                me.materials.append(m)
            self.objects.append(link(f"Glove.{name}", me))
        moves(self.objects, lambda f: [self.place(f) @ m for _, m in self.worn(f)])
        paint = rf.repaint(busy)

        @each
        def lit(f):
            k = gold(f)
            paint(rf.between(CYAN, (1.0, 0.50, 0.06), k), 1.0 + 0.8 * k)

    def worn(self, f):
        return own_gloves.wear(own_gloves.hand(**self.pose(f)), self.forearm(f))

    def spot(self, f, point):
        return self.place(f) @ Vector(point)


# MARK: The set

def night(lens, level, glows=(), light=0.16):
    """The dark round the board: indigo, with something bright far off. level: where the horizon is, from the top of the picture."""
    rk.look_from(lens=lens, level=level)
    rk.set_sky(stops=((0.0, (0.004, 0.005, 0.020)), (0.42, (0.014, 0.012, 0.056)), (0.60, (0.026, 0.018, 0.088)), (1.2, (0.008, 0.010, 0.046))),
               glows=glows, density=0.012, start=10.0, fill=(0.22, 0.25, 0.52), light=light, seed=47.0, cloudy=(0.80, 1.22))


def board(far, wide=(-12, 12), near=-6, glow=1.0, tint=(0.060, 0.064, 0.084), wet=0.0):
    """The board's plates, and its far edge: a striped rim with a lit line in it. Beyond that there's nothing to stand on."""
    rc.deck(seed=9, wet=wet, tint=tint, x=wide, y=(near, far))
    s = Shape(5)
    long = (wide[1] - wide[0]) / K
    s.box(long, 16, 13, "dark", bevel=1.2)
    with s.at(0, -8.4, 7.2):
        s.box(long, 1.2, 2.0, "light", bevel=0.2)
    for i in range(int(long // 24)):
        with s.at((i - long // 48) * 24, 0, 12.6):
            s.extrude([(-9, -7), (1, -7), (9, 7), (-1, 7)], 0.9, "hazard", bevel=0.2)
    rk.put(rk.mesh_of(s, wardrobe(side=CYAN, glow=0.5 * glow), name="Rim"), ((wide[0] + wide[1]) / 2, far + 0.16, -0.06))


def burst(f, at, when, rng, n, r):
    """Lightning out of a point, new for every picture."""
    k = 1 - (f - when) / 3.2
    if not 0 < k <= 1:
        return []
    return [(rc.zigzag(at, Vector(at) + rc.cone(rng, (0, -0.2, 0.6), 100) * r * rng.uniform(0.5, 1.1), 0.24, rng, 5), 0.014 * k * rng.uniform(0.5, 1.1), k) for _ in range(n)]


def ringed(at, r, look, wide=0.05, n=72):
    """A flat ring on the ground."""
    me = bpy.data.meshes.new("Ring")
    me.from_pydata([(q * math.cos(a), q * math.sin(a), 0) for a in (2 * math.pi * i / n for i in range(n)) for q in (r - wide, r)], [],
                   [(2 * i, 2 * i + 1, (2 * i + 3) % (2 * n), (2 * i + 2) % (2 * n)) for i in range(n)])
    me.materials.append(look)
    o = link("Ring", me, Matrix.Translation(at))
    o.visible_shadow = False
    return o


def light(name, rgb, strength):
    """Plain light whose brightness is its object's own (rf.shine), and which isn't there at all at 0."""
    def build(s):
        k = s.add("SeparateXYZ", {0: s.add("ObjectInfo", out="Color")}, out=0)
        return s.add("MixShader", {0: s.math("MINIMUM", k, 1.0), 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": (*rgb, 1), "Strength": s.math("MULTIPLY", k, strength)})})
    return material(name, build)


# MARK: Flick

def flick():
    """Middle finger on the thumb. It builds. Snap: and there's one fewer of them on the board."""
    night(60, 0.23, glows=((0.20, 0.56, 0.34, 0.26, (0.34, 0.05, 0.13), 0.2), (0.86, 0.72, 0.40, 0.34, (0.05, 0.12, 0.36), 0.2)))
    board(3.0)
    snap, off = 17.0, 17.7                                      # the finger goes, and the robot with it
    home, size, meet = Vector((-1.45, 0.10, 0)), 1.50, Vector((0.02, 0.0, 0.84))

    def place(f):
        far = track(f, (0, 1.0), (7, 0.0, "out")) + track(f, (25, 0.0), (36, 0.8))
        draw = track(f, (8, 0.0), (snap - 0.5, 0.20), (snap + 0.6, -0.24, "out"), (snap + 4, 0.62, "out"))
        tense = 0.007 * track(f, (8, 0), (snap - 0.5, 1), (snap, 0, "linear"))
        at = meet + Vector((1.5 * far + draw + tense * math.sin(7.9 * f), -0.2 * far, 0.8 * far + 0.25 * draw + tense * math.sin(9.7 * f)))
        return held(at, HOLD, (-1, 0.24, -0.34 + 0.10 * far), (-0.1, -0.16, 1))
    hand = Glove(place, lambda f: posed(f, (2, REST), (7, LOADED, "out"), (snap - 0.1, LOADED), (snap + 0.75, FLICKED, "out"), (24, FLICKED), (33, REST)),
                 "middle", lambda f: track(f, (6, 0), (8, 1), (snap, 1), (snap + 6, 0)))

    # The robot. It has seen this before.
    robot = rf.Bot(4, wardrobe(side=RED, armour=GUNMETAL, glow=1.0))
    start = stood(home, yaw=48, size=size)
    middle = Vector((0, 0.6, 22.0))

    def flown(f):
        t = max(0.0, f - off)
        return Vector((-0.46 * t, 0.22 * t, 0.30 * t - 0.038 * t * t))

    def act(p, f):
        dread = track(f, (5, 0.0), (9, 1.0, "back"))
        if f < off:
            robot.play(p, "idle", 0.2 + f / 60)
            rf.stare(p, start, place(f) @ Vector(HOLD) + Vector((0, 0, 0.35)), 0.55 + 0.45 * dread, 0.95 + 0.30 * dread, (44 + 18 * dread, -44 - 20 * dread))
            nudge(p, "Chest", pitch=9 * dread)
            nudge(p, "Hips", roll=1.8 * dread * math.sin(3.1 * f))
            nudge(p, "ArmR", pitch=14 * dread)
            hit = track(f, (snap + 0.35, 0), (off, 1))
            nudge(p, "Chest", pitch=-34 * hit)
            return start @ Matrix.Translation(Vector((0, 3.0, 1.0)) * hit)
        x = f - off
        robot.play(p, "fly", x / 9.0)
        nudge(p, "ArmL", pitch=34 * rf.wave(x, 0.17, 0.1), roll=-22 * rf.wave(x, 0.21))
        nudge(p, "ArmR", pitch=30 * rf.wave(x, 0.19, 0.4), roll=24 * rf.wave(x, 0.16, 0.2))
        nudge(p, "ThighL", pitch=26 * rf.wave(x, 0.18, 0.3), roll=-14)
        nudge(p, "ThighR", pitch=-26 * rf.wave(x, 0.18, 0.2), roll=14)
        rf.peep(p, 1.28, lids=(60, -64), pupil=0.6)
        spin = Matrix.Rotation(math.radians(-34) * x, 4, Vector((0.6, 0.8, 0.15)).normalized())
        return Matrix.Translation(flown(f)) @ start @ Matrix.Translation(middle) @ spin @ Matrix.Translation(-middle)
    robot.act = act
    chest = start @ middle

    # What the finger holds back, the blow, and the streak of light the game draws behind whoever it hits.
    def held_back(f):
        k = track(f, (7, 0.0), (snap - 0.5, 1.0), (snap + 0.1, 0.0, "linear"))
        return rf.arcs(random.Random(int(f)), hand.spot(f, HOLD), 0.17 + 0.05 * k, round(9 * k), width=0.0075) if k > 0.05 else []
    streaks("Charge", rc.hot(AMBER, 34.0, "Charge"), held_back)

    def tail(f):
        if f <= off:
            return []
        n, last = 14, min(f, off + 12)
        first = max(off, f - 7.5)
        if last <= first:
            return []
        way = [chest + flown(first + (last - first) * i / n) for i in range(n + 1)]
        return [((way[i], way[i + 1]), 0.075 * ((i + 1) / n) ** 0.6, 0.10 + 0.72 * ((i + 1) / n) ** 1.7) for i in range(n)]
    streaks("Tail", rc.hot(AMBER, 13.0, "Tail"), tail)
    rng, spray = random.Random(4), rf.Sprays(fall=0.012, drag=0.10, width=0.011, shortest=0.03)
    for _ in range(64):
        spray.add(snap + 0.4, chest + Vector((0.24, 0, 0)), rc.cone(rng, (-0.7, 0.35, 0.55), 70) * rng.uniform(0.06, 0.42), rng.uniform(3, 8), rng.uniform(0.5, 1.0), rng.uniform(0.6, 1.4))
    streaks("Sparks", rc.hot(AMBER, 30.0, "Sparks"), lambda f: spray.items(f))
    glow = rc.glint(meet, 1, GOLD, 0.08)
    moves([glow], lambda f: [Matrix.Translation(hand.spot(f, HOLD) + Vector((-0.12, -0.30, 0.05)) if f < snap + 0.4 else chest + Vector((0.3, -0.3, 0.2)))])
    dimmer(glow, lambda f: track(f, (7, 0), (snap - 0.5, 26)) if f < snap + 0.3 else 120 * max(0.0, 1 - (f - snap - 0.3) / 2.5))

    lamp((-3.6, -5.2, 6.0), (0, 0, 1.2), 2.6, 640, (1.0, 0.95, 0.90))
    lamp((2.6, -6.0, 3.0), (0.6, 0, 1.8), 2.4, 210, (0.86, 0.90, 1.0), floor=False)
    lamp((4.6, 3.4, 4.4), (0.6, 0, 1.8), 0.8, 620, (0.20, 0.62, 1.0), tall=3.0, floor=False)
    lamp((-4.8, 2.6, 2.6), (-1.0, 0, 0.8), 0.7, 420, (1.0, 0.16, 0.14), tall=2.2, floor=False)
    lamp((-4.5, 0.8, 4.0), (-2.6, 0.8, 0), 2.4, 90, (1.0, 0.18, 0.16))
    lamp((1.5, -4.0, -0.4), (0.4, 0, 1.6), 2.0, 60, (0.50, 0.30, 1.0), floor=False)

    def path(f):
        kick = jolt(f, snap + 0.5, 0.42, 0.30)
        near = track(f, (4, 0.0), (snap, 1.0), (snap + 5, 0.35), (35, 0.0))
        # (It looks after what flew, and comes back.)
        after = track(f, (snap + 0.6, 0.0), (snap + 5, 0.42, "out"), (26, 0.42), (35, 0.0))
        return Vector((0.10, -7.6 + 0.55 * near, 2.70)), Vector((-0.88 - after + 0.05 * kick, 0.2, 1.32 + 0.06 * kick)), 0.7 * kick
    rf.Camera(path, 60, lambda f: hand.spot(min(f, snap), HOLD), 4.0)


# MARK: Play a card

def picture(name):
    """A card's own art, as bright as the game shows it."""
    image = bpy.data.images.load(os.path.join(HERE, "../../Palmkeep/Resources/Pictures", f"card-{name}.jpg"), check_existing=True)

    def build(s):
        art = s.add("TexImage", out="Color", image=image, extension="EXTEND")
        return s.add("BsdfPrincipled", {"Base Color": s.mix(1.0, art, (0.25, 0.25, 0.25), "MULTIPLY"), "Roughness": 0.22, "Emission Color": art, "Emission Strength": 1.05})
    return material(f"Art {name}", build)


def card(name, look):
    """One of yours: a dark plate with a lit edge, its picture and its price tag. 60 x 84 mm, standing up, its face to you."""
    s = Shape(7)
    wide, tall, cut = 31.5, 43.5, 9.0
    outline = [(-wide, -tall), (wide - cut, -tall), (wide, -tall + cut), (wide, tall), (-wide + cut, tall), (-wide, tall - cut)]
    s.extrude(outline, 3.0, "dark", bevel=0.6)
    with s.at(0, 0, 1.0):
        s.extrude([(x * 1.022, y * 1.016) for x, y in outline], 1.0, "light", bevel=0.1)
    with s.at(-wide + 8.5, tall - 9.5, 3.2):
        s.extrude([(-7.0, -8.0), (4.5, -8.0), (7.5, -5.0), (7.5, 8.0), (-3.5, 8.0), (-7.0, 4.5)], 1.2, "accent", bevel=0.3)
    plate = rk.mesh_of(s, look, name=f"Card {name}")
    face = bpy.data.meshes.new(f"Face {name}")
    inner = [(x * 0.955, y * 0.965) for x, y in outline]
    face.from_pydata([(x, y, 3.7) for x, y in inner], [], [tuple(range(6))])
    uv = face.uv_layers.new(name="UVMap")
    for i, (x, y) in enumerate(inner):
        uv.data[i].uv = (0.5 + x / (2 * wide), 0.5 + y / (2 * tall))
    face.materials.append(picture(name))
    return [link(plate.name, plate), link(face.name, face)]


def ghost():
    """What a card is about to put down: only its edges, in your light."""
    def build(s):
        rim = s.math("POWER", s.add("LayerWeight", {"Blend": 0.35}, out="Facing"), 1.5)
        k = s.add("SeparateXYZ", {0: s.add("ObjectInfo", out="Color")}, out=0)
        return s.add("MixShader", {0: s.math("MULTIPLY", s.math("ADD", 0.10, s.math("MULTIPLY", rim, 0.75)), k, clamp=True), 1: s.add("BsdfTransparent"),
                                   2: s.add("Emission", {"Color": (0.12, 0.62, 1.0, 1), "Strength": 2.2})})
    return material("Ghost", build)


def drag():
    """Pinch a card, carry it over the board, let go. Where it was going, your robots land."""
    night(58, -0.71, glows=((0.50, 1.06, 0.70, 0.22, (0.05, 0.10, 0.34), 0.2),))
    board(5.2, near=-1.15, tint=(0.044, 0.062, 0.092))
    grab, lift, there, gives, lands = 7.0, 8.5, 20.0, 22.0, 25.0
    spot = Vector((-1.05, 2.05, 0.02))
    mine = wardrobe(side=CYAN, glow=1.0)

    # The tray's cards, leaning back; and the one you take.
    lean = Matrix.Rotation(math.radians(52), 4, "X")
    slots = [Vector((x, -1.95, 0.42)) for x in (-2.35, -0.80, 0.75)]
    for at, name in ((slots[0], "scrappers"), (slots[2], "drones")):
        for o in card(name, wardrobe(side=CYAN, glow=0.35)):
            o.matrix_world = Matrix.Translation(at) @ lean @ Matrix.Scale(K, 4)
    taken = card("troopers", wardrobe(side=CYAN, glow=0.9))

    def carried(f):
        """The card's own place, and how much of it there still is."""
        k = track(f, (lift - 1, 0.0), (there, 1.0))
        at = slots[1].lerp(spot + Vector((0.10, -0.35, 1.75)), k) + Vector((0, 0, 0.85 * math.sin(math.pi * k)))
        pop = track(f, (grab, 0.0), (lift, 0.16, "out"), (there, 0.0))
        gone = track(f, (gives, 1.0), (gives + 1.6, 0.0, "in"))
        fall = track(f, (gives, 0.0), (gives + 1.8, -1.2, "in"))
        tip = Matrix.Rotation(math.radians(52 + 12 * k), 4, "X") @ Matrix.Rotation(math.radians(5 * math.sin(math.pi * k)), 4, "Z")
        return Matrix.Translation(at + Vector((0, 0, pop + fall))) @ tip, gone
    moves(taken, lambda f: [carried(f)[0] @ Matrix.Diagonal((K * max(1e-3, carried(f)[1]),) * 3 + (1,)) for _ in taken])

    # Your hand has it by its right edge, thumb on the face.
    edge = Vector((29.5 * K, 6 * K, 1.5 * K))

    def place(f):
        body, _ = carried(min(f, gives))
        turn = body.to_3x3()
        away = track(f, (0, 1.0), (grab - 0.5, 0.0, "out")) + track(f, (gives + 0.6, 0.0), (33, 1.0))
        at = body @ edge + Vector((1.7, -0.5, 1.0)) * away
        return held(at, CARD, turn @ Vector((-0.50, 0.10, -1.0)), turn @ Vector((0.86, 0.40, -0.35)))
    Glove(place, lambda f: posed(f, (3, REACH), (grab, PLATE), (gives, PLATE), (gives + 1.2, REACH, "out"), (33, REST)), "index",
          lambda f: track(f, (grab - 1, 0), (grab + 0.5, 1), (gives, 1), (gives + 3, 0)))

    # Where it will come down, and what.
    ring = ringed(spot + Vector((0, 0, 0.01)), 1.22, light("Landing", (0.10, 0.60, 1.0), 2.6), wide=0.08)
    inner = ringed(spot + Vector((0, 0, 0.01)), 1.02, light("Landing inner", (0.10, 0.60, 1.0), 1.3), wide=0.025)
    hologram = [ghost()] * 7
    two, size = [(Vector((-0.52, 0.12, 0)), 12), (Vector((0.52, -0.12, 0)), -10)], 1.45
    ghosts = []
    for off, yaw in two:
        ghosts += rf.still("Trooper", spot + off, yaw=yaw, size=size, cuts=2, clip="idle", t=0.1, look=hologram).objects.values()
    for o in ghosts:
        o.visible_shadow = False

    @each
    def show(f):
        k = track(f, (10, 0.0), (13, 1.0), (gives + 0.5, 1.0), (lands, 0.0)) * (0.88 + 0.12 * math.sin(1.4 * f))
        rf.shine([ring, inner], k)
        rf.shine(ghosts, 0.9 * k)
        for o in (ring, inner, *ghosts):
            o.hide_render = k < 0.01
        for o in taken:
            o.hide_render = f > gives + 1.6
    for i, (off, yaw) in enumerate(two):
        late = lands + 1.0 * i

        def act(p, f, off=off, yaw=yaw, late=late, i=i):
            me.play(p, "idle", 0.1 + max(0.0, f - late) / 40)
            squash = jolt(f, late, 0.55, 0.22) if f >= late else 0.0
            nudge(p, "Hips", move=(0, 0, -5.0 * squash))
            drop = track(f, (late - 3.2, 3.4), (late, 0.0, "in"))
            return stood(spot + off + Vector((0, 0, drop)), yaw=yaw, size=size)
        me = rf.Puppet("Trooper", act, cuts=3, look=mine)
        rf.cue(lambda f, late=late: f > late - 3.2, *me.objects.values())
    rng, spray = random.Random(6), rf.Sprays(fall=0.010, drag=0.14, width=0.010, shortest=0.03)
    for i, (off, _) in enumerate(two):
        for _ in range(26):
            a = rng.uniform(0, 2 * math.pi)
            spray.add(lands + i - 0.2, spot + off + Vector((0, 0, 0.05)), Vector((math.cos(a), math.sin(a), rng.uniform(0.2, 0.9))) * rng.uniform(0.05, 0.22), rng.uniform(3, 7), rng.uniform(0.5, 1.0))
    streaks("Landing sparks", rc.hot(ICE, 24.0, "Ice"), lambda f: spray.items(f))
    glow = rc.glint(spot + Vector((0, -0.4, 0.7)), 1, (0.30, 0.75, 1.0), 0.2)
    dimmer(glow, lambda f: 7 * track(f, (10, 0), (13, 1), (gives, 1), (lands - 0.5, 0.4)) + (110 * max(0.0, 1 - (f - lands) / 3.5) if f >= lands else 0.0))

    lamp((-4.5, -6.0, 8.0), (0, 0.6, 0.6), 3.4, 1150, (1.0, 0.95, 0.90))
    lamp((3.0, -7.5, 5.0), (0.8, -0.5, 1.0), 2.4, 260, (0.86, 0.90, 1.0), floor=False)
    lamp((6.0, 5.5, 5.5), (0.4, 0.6, 1.0), 1.0, 900, (0.24, 0.62, 1.0), tall=3.6, floor=False)
    lamp((-6.0, 5.0, 3.0), (-0.6, 1.0, 0.8), 1.0, 520, (0.55, 0.30, 1.0), tall=3.0, floor=False)
    rf.Camera(lambda f: (Vector((0.30, -7.9, 6.9)), Vector((-0.10 - 0.1 * track(f, (6, 0), (26, 1)), 0.24, 0.62)), 0.0), 67, lambda f: Vector((0, 0.2, 0.8)), 8.0)


# MARK: Slingshot

def sling():
    """Thumb and index finger on the shockbot, pull it back, let go."""
    night(56, 0.03, glows=((0.20, 0.72, 0.34, 0.24, (0.34, 0.05, 0.13), 0.2), (0.86, 0.84, 0.44, 0.34, (0.05, 0.12, 0.36), 0.2)))
    board(9.0, wide=(-16, 14))
    grab, drawn, go = 6.5, 15.0, 20.0
    rest = Vector((-0.55, 0.0, 2.36))
    yaw = 52.0
    back = Vector((math.sin(math.radians(yaw)), -math.cos(math.radians(yaw)), 0))     # toward you
    pull = (back + Vector((0, 0, -0.13))) * 1.75
    mark = rest - back * 5.0
    mark.z = 0.0
    size = 1.70
    hits = go + 4.0
    chest = mark + Vector((0, 0, 0.62 * size))
    base = Matrix.Translation(rest) @ turned(0, 0, yaw) @ Matrix.Scale(K, 4)
    mine, band = wardrobe(side=CYAN, glow=0.9), wardrobe(side=CYAN, glow=1.0)
    for name in ("Core", "Sling"):
        for o in rf.still(name, cuts=3, look=mine).objects.values():
            o.matrix_world = base @ Matrix.Translation((0, 16, -118))

    def drawn_to(f):
        """How far back the pouch is, 0-1, and past its rest once it's let go."""
        if f <= go:
            return track(f, (grab + 1, 0.0), (drawn, 1.0), (go, 1.04))
        x = f - go
        return 1.04 * (1 - x / 0.7) if x < 0.7 else -0.26 * math.exp(-0.55 * (x - 0.7)) * math.sin(2.1 * (x - 0.7))

    def pouch_at(f):
        k = drawn_to(f)
        tense = 0.006 * track(f, (drawn, 0), (go, 1), (go + 0.1, 0))
        return rest + pull * k + Vector((tense * math.sin(8.3 * f), 0, tense * math.sin(9.9 * f)))

    def shot_at(f):
        """The shockbot: in the pouch, then on its way."""
        if f <= go + 0.7:
            return pouch_at(f)
        k = min(1.0, (f - go - 0.7) / (hits - go - 0.7))
        return rest.lerp(chest, k) + Vector((0, 0, 0.75 * math.sin(math.pi * k)))

    def turn(f):
        """It looks at you, then where it's going."""
        ahead = yaw + 180 - 360
        look = track(f, (0, 8.0), (grab, 8.0), (drawn, ahead, "smooth"))
        return Matrix.Translation(shot_at(f)) @ turned(0, 0, look) @ turned(-34 * max(0.0, f - go - 0.7), 0, 0) @ Matrix.Scale(K, 4)
    keen = lambda f: rf.ajar(track(f, (0, 0.75), (grab, 0.75), (drawn, 1.0), (go, 0.7)))  # noqa: E731
    rf.shockbot(turn, keen, wardrobe(side=CYAN, glow=1.0))
    rf.cue(lambda f: f < hits, *[o for o in bpy.data.objects if o.name.startswith("Shockbot")])

    rf.cast("SlingPouch", 4)
    pouch = rc.Actor("SlingPouch", cuts=4, look=mine).objects
    moves(pouch.values(), lambda f: [Matrix.Translation(pouch_at(f)) @ turned(-7 * drawn_to(f), 0, yaw) @ Matrix.Scale(K, 4) for _ in pouch])
    rubber = material("Rubber", lambda s: s.add("BsdfPrincipled", {"Base Color": (0.018, 0.018, 0.022, 1), "Roughness": 0.42}))
    for m in (-1, 1):
        def tip(f, m=m):
            return base @ Vector((27 * m, 6, 10))

        def eye(f, m=m):
            return Matrix.Translation(pouch_at(f)) @ turned(0, 0, yaw) @ Matrix.Scale(K, 4) @ Vector((11.5 * m, -1, 0))
        rf.strung("Band", tip, eye, 0.075, 0.026, rubber)
        rf.strung("Band light", tip, eye, 0.020, 0.032, band[2])

    # Your hand: index finger over the front of it, thumb behind.
    def place(f):
        away = track(f, (0, 1.0), (grab - 0.5, 0.0, "out")) + track(f, (go + 2, 0.0), (34, 0.8))
        at = (pouch_at(f) if f <= go else rest + pull * 1.04 + back * 0.10 * track(f, (go, 0), (go + 1.5, 1, "out"))) + (back * 0.9 + Vector((0.8, 0, 0.7))) * away
        return held(at, SHOT, -back + Vector((0, 0, -0.30)), (0.10, -0.22, 1.0))
    Glove(place, lambda f: posed(f, (2, REACH), (grab, PEBBLE), (go, PEBBLE), (go + 0.8, REACH, "out"), (33, REST)), "index",
          lambda f: track(f, (grab - 1, 0), (grab + 0.5, 1), (go, 1), (go + 5, 0)))

    # The one it's meant for.
    robot = rf.Bot(3, wardrobe(side=RED, armour=GUNMETAL, glow=1.0))
    start = stood(mark, yaw=yaw - 8, size=size)
    middle = Vector((0, 0.6, 22.0))

    def act(p, f):
        dread = track(f, (drawn - 3, 0.0), (drawn + 1, 1.0, "back"))
        if f < hits:
            robot.play(p, "idle", 0.1 + f / 60)
            rf.stare(p, start, shot_at(f), 0.5 + 0.5 * dread, 0.95 + 0.30 * dread, (44 + 18 * dread, -44 - 20 * dread))
            nudge(p, "Hips", roll=1.8 * dread * math.sin(3.1 * f))
            return start
        x = f - hits
        robot.play(p, "fly", x / 9.0)
        rf.peep(p, 1.3, lids=(62, -66), pupil=0.5)
        t = min(x, 11)
        spin = Matrix.Rotation(math.radians(-24) * t, 4, Vector((0.75, 0.6, 0)).normalized())
        return Matrix.Translation(-back * 0.30 * t + Vector((0, 0, 0.36 * t - 0.040 * t * t))) @ start @ Matrix.Translation(middle) @ spin @ Matrix.Translation(-middle)
    robot.act = act

    # Its way there in dots, and the brackets round whoever has it coming.
    aim = light("Aim", (0.32, 0.80, 1.0), 5.0)
    dots = []
    for i in range(1, 13):
        k = i / 13
        dots.append(rc.ball(rest.lerp(chest, k) + Vector((0, 0, 0.75 * math.sin(math.pi * k))), 0.040 * (1 + 0.5 * k), aim, n=12))
    locked, corners = light("Locked", GOLD, 6.0), []
    for x in (-1, 1):
        for z in (-1, 1):
            me = bpy.data.meshes.new("Bracket")
            a, b, w = 0.74, 0.30, 0.065
            me.from_pydata([(x * a, 0, z * (a + 0.1)), (x * (a - b), 0, z * (a + 0.1)), (x * (a - b), 0, z * (a + 0.1 - w)), (x * (a - w), 0, z * (a + 0.1 - w)), (x * (a - w), 0, z * (a + 0.1 - b)), (x * a, 0, z * (a + 0.1 - b))],
                           [], [(0, 1, 2, 3), (0, 3, 4, 5)])
            me.materials.append(locked)
            corners.append(link("Bracket", me))
    facing = turned(0, 0, 24)
    moves(corners, lambda f: [Matrix.Translation(chest + Vector((0, -0.1, 0.1))) @ facing @ Matrix.Scale(track(f, (drawn - 2, 1.6), (drawn, 1.0, "out")), 4) for _ in corners])
    for o in (*dots, *corners):
        o.visible_shadow = False

    @each
    def show(f):
        for i, o in enumerate(dots):
            k = track(f, (grab + 2 + 0.45 * i, 0.0), (grab + 3.5 + 0.45 * i, 1.0)) * track(f, (go, 1.0), (go + 1.5, 0.0))
            rf.shine([o], k * (0.75 + 0.25 * math.sin(1.9 * f - 0.9 * i)))
            o.hide_render = k < 0.01
        k = track(f, (drawn - 2, 0.0), (drawn, 1.0)) * track(f, (hits, 1.0), (hits + 1, 0.0))
        rf.shine(corners, k)
        for o in corners:
            o.hide_render = k < 0.01

    # Lightning: round it as it charges, all over the one it hits.
    def crackle(f):
        rng = random.Random(int(f))
        if f < hits:
            k = track(f, (grab + 2, 0.0), (go, 1.0))
            return rf.arcs(rng, shot_at(f), rf.BALL * 1.05, round(6 * k), width=0.0060) if k > 0.05 else []
        return burst(f, chest, hits - 0.01, rng, 16, 1.5)
    streaks("Arcs", rc.hot(ICE, 24.0, "Arcs"), crackle)

    def tail(f):
        first, last = max(go + 0.7, f - 3.4), min(f, hits)
        if f <= go + 0.7 or last <= first:
            return []
        way = [shot_at(first + (last - first) * i / 10) for i in range(11)]
        return [((way[i], way[i + 1]), 0.070 * ((i + 1) / 10) ** 0.6, 0.12 + 0.8 * ((i + 1) / 10) ** 1.6) for i in range(10)]
    streaks("Tail", rc.hot(ICE, 16.0, "Tail"), tail)
    rng, spray = random.Random(9), rf.Sprays(fall=0.012, drag=0.10, width=0.012, shortest=0.03)
    for _ in range(80):
        spray.add(hits - 0.1, chest, rc.cone(rng, -back + Vector((0, 0, 0.8)), 95) * rng.uniform(0.05, 0.36), rng.uniform(3, 9), rng.uniform(0.5, 1.0), rng.uniform(0.6, 1.4))
    streaks("Sparks", rc.hot(ICE, 30.0, "Sparks"), lambda f: spray.items(f))
    glow = rc.glint(rest, 1, (0.35, 0.80, 1.0), 0.08)
    moves([glow], lambda f: [Matrix.Translation(shot_at(f) + Vector((0, -0.36, 0.20)))])
    dimmer(glow, lambda f: 1.5 + 5 * track(f, (grab, 0), (go, 1)) if f < hits else 260 * max(0.0, 1 - (f - hits) / 3.5))

    lamp((-3.6, -5.2, 7.2), (0, 0, 2.2), 2.6, 680, (1.0, 0.95, 0.90))
    lamp((3.0, -6.4, 5.0), (0.8, -0.4, 2.4), 2.4, 230, (0.86, 0.90, 1.0), floor=False)
    lamp((5.0, 3.4, 5.4), (0.6, 0, 2.4), 0.8, 620, (0.20, 0.62, 1.0), tall=3.0, floor=False)
    lamp(mark + Vector((-3.0, 2.4, 2.4)), chest, 0.8, 380, (1.0, 0.16, 0.14), tall=2.2, floor=False)
    lamp(mark + Vector((-0.6, -3.4, 3.0)), chest, 1.6, 170, (1.0, 0.92, 0.88), floor=False)
    lamp(mark + Vector((0, 0.6, 4.0)), mark, 2.4, 110, (1.0, 0.18, 0.16))

    def path(f):
        kick = jolt(f, hits, 0.42, 0.30)
        near = track(f, (4, 0.0), (go, 1.0), (go + 6, 0.2))
        return Vector((0.75, -7.4 + 0.4 * near, 4.35)), Vector((-0.55 + 0.05 * kick, 0.4, 2.02 + 0.05 * kick)), 0.6 * kick
    rf.Camera(path, 56, lambda f: rest + Vector((0.3, -0.3, 0)), 6.0)


# MARK: Shake one off

def shake():
    """One of them is on your hand: its lamps go, and nothing works. To and fro, hard, and it's gone."""
    night(62, 0.08, glows=((0.20, 0.72, 0.34, 0.24, (0.34, 0.05, 0.13), 0.2), (0.86, 0.84, 0.44, 0.34, (0.05, 0.12, 0.36), 0.2)))
    board(9.0, wide=(-16, 14), near=-1.0, wet=-1.0)
    lands, off, big = 5.2, 21.4, 1.95                           # it's on, it's off, and larger than life
    ahead, back = Vector((-0.50, 0.62, 0.55)).normalized(), Vector((-0.10, -0.70, 0.70)).normalized()
    calm = held((-0.05, 0.3, 2.20), (1, 44, 17), ahead, back)
    elbow = calm @ Vector((4, -240, -6))

    def swing(f):
        """Your forearm, in degrees about the elbow: the last one throws it to the right and away."""
        return track(f, (11, 0.0), (12.5, -5.0), (15, 11.0), (17.5, -12.0), (20, 12.0), (22.5, -15.0), (28, 0.0))

    def place(f):
        """The hand comes after the arm, and goes further."""
        wrist = elbow + Matrix.Rotation(math.radians(swing(f)), 3, back) @ (calm.translation - elbow)
        shock = 0.011 * track(f, (lands, 0), (lands + 1, 1), (11, 1), (12, 0))
        dip = -0.16 * jolt(f, lands, 0.5, 0.22) if f >= lands else 0.0
        wrist += Vector((shock * math.sin(7.9 * f), 0, shock * math.sin(9.7 * f) + dip + 0.03 * wave(f / FRAMES)))
        late = swing(f - 0.6)
        return Matrix.Translation(wrist) @ Matrix.Rotation(math.radians(1.45 * late), 4, back) @ Matrix.Rotation(math.radians(-0.9 * late), 4, ahead) @ calm.to_3x3().to_4x4()
    hand = Glove(place, lambda f: posed(f, (lands - 0.2, REST), (lands + 1, CRAMPED, "out"), (11, CRAMPED), (12.5, LOOSE), (off, LOOSE), (24, WIDE, "out"), (27, FIST), (28, FIST), (30, WIDE, "back"), (35, REST)),
                 "index", lambda f: 0.0, forearm=lambda f: place(f).inverted() @ elbow)

    # Its lamps: red and failing while it's there, and yours again.
    paints = [rf.repaint(look) for look in hand.looks]

    def live(f):
        """How much current there is, in fits and starts: never more than three a second."""
        return track(f, (lands, 0), (lands + 0.6, 1), (off - 0.4, 1), (off, 0)) * (1 - max(hump(f, a, a + 2.2) for a in (6.4, 11.4, 16.4)))

    @each
    def lamps(f):
        mine = track(f, (off + 0.8, 0), (off + 2.0, 1.7), (off + 4.5, 1.0)) if f > off else 1.0 - track(f, (lands, 0), (lands + 0.5, 1))
        for paint in paints:
            paint(rf.between(RED, CYAN, 1.0 if mine > 0.05 else 0.0), max(mine, 1.25 * live(f), 0.04))

    # The crawler.
    me = rf.Puppet("Crawler", lambda p, f: Matrix(), cuts=3, look=wardrobe(side=RED, armour=GUNMETAL, glow=1.1))
    leg, bite, pairs = inside(me.clips["idle"][1], "leg", "bite", "pairs")
    slips = {"L1": 0.16, "R1": 0.30, "R2": 0.52, "L2": 0.66, "L3": 0.92, "R3": 1.0}      # the order its claws go in

    def seat(f):
        """On the back of your hand, its face to you."""
        return hand.place(f) @ hand.worn(f)[0][1] @ Matrix.Translation((1, 44, 15.2)) @ Matrix.Scale(big, 4)

    def thrown(f):
        """Which way it's being swung, on its own X: -1 to 1."""
        a, b, c = (seat(f + d) for d in (-0.6, 0, 0.6))
        way = (a.translation + c.translation - 2 * b.translation) / 0.36
        return max(-1.0, min(1.0, -way.dot(b.to_3x3().col[0].normalized()) / 1.9))

    def stabs(f):
        """Its jaws: in from 0 to 1, out again, and in for good."""
        return track(f, (lands + 0.4, 0), (lands + 1.2, 1, "in"), (7.4, 1), (8.4, 0), (9.2, 1, "in"), (11, 1), (12.5, 0))

    def clings(p, f):
        q, pull, lost, deep = Pose(p.bones), thrown(f), track(f, (14, 0), (off, 1, "linear")), stabs(f)
        q.wants = {}
        hum = wave(f / 2.7) * deep
        squash = jolt(f, lands, 0.7, 0.25)
        q.move("Body", x=3.4 * pull, y=0.9 - 1.6 * deep, z=-1.0 - 1.4 * deep - 1.6 * squash + 6.5 * lost ** 2 + 0.1 * hum)
        q.turn("Body", pitch=-6 + 12 * deep - 42 * lost ** 2, roll=26 * pull + 1.6 * hum, yaw=14 * pull)
        for side, m, i in pairs:
            x, y, _ = LEGS[i][2]
            hold = q.world("Body").inverted() @ Vector((x * m, y, -0.7))
            k = min(1.0, max(0.0, (lost - slips[f"{side}{i}"] + 0.12) * 8))
            free = Vector(((x + 2.5) * m, y - 1.5, 8.0 + 3.6 * wave(f / 4.4, 1, 0.17 * i + (0.5 if m < 0 else 0))))
            spot = hold.lerp(free, k)
            leg(q, side, i, on="Body", at=(spot.x * m, spot.y, spot.z), bend=(0.8, 0.3 * (i - 2), 1.0))
        up = 1 - deep
        q.turn("Head", pitch=-22 * up + 14 * deep + 3 * hum, yaw=-12 * pull, roll=-10 * pull)
        bite(q, 30 * up - 3 * deep + 10 * lost)
        q.turn("Tail", pitch=6 + 10 * deep, yaw=20 * pull)
        q.turn("Shell", pitch=4 + 12 * deep * live(f))
        fright = 1 + 0.30 * track(f, (12, 0), (14, 1, "back"))
        q.grow("Eyes", fright)
        for side in "LR":
            q.turn(f"Feeler{side}", pitch=-20 * lost, yaw=24 * pull)
        q.solve()
        for bone in p.bones.order:
            p.fixed[bone] = q.local(bone)

    gone, way, middle = seat(off), Vector((0.43, 0.02, 0.42)), Vector((0, 0, 4.5))

    def flown(x):
        """Up off your hand, and then away over the board."""
        return way * (1 - math.exp(-0.06 * x)) / 0.06 + Vector((0, 0.034 * x * x, -0.013 * x * x))

    def act(p, f):
        if f < lands:
            me.play(p, "fly", f / 7)
            k, there = ((f + 1.5) / (lands + 1.5)) ** 1.35, seat(lands)
            at, q, size = there.decompose()
            start = Matrix.Rotation(math.radians(130), 3, "Z").to_quaternion()
            spot = (at + Vector((-2.5, 0.5, -1.5))).lerp(at, k) + Vector((0, 0, 0.95 * math.sin(math.pi * k)))
            return Matrix.LocRotScale(spot, rf.slerped(start, q, k ** 1.5), size)
        if f < off:
            clings(p, f)
            return seat(f)
        x = f - off
        me.play(p, "fly", x / 5)
        spin = Matrix.Rotation(math.radians(-41) * x, 4, Vector((0.5, 0.8, 0.3)).normalized())
        return Matrix.Translation(flown(x)) @ gone @ Matrix.Translation(middle) @ spin @ Matrix.Translation(-middle)
    me.act = act

    # What it does to the glove: lightning from its jaws to your knuckles, and out along your fingers.
    def jaws(f):
        return seat(f) @ Vector((0, -13, 1.5))

    def shorts(f):
        k = live(f)
        if k < 0.1 or f >= off:
            return []
        rng, chains, m = random.Random(int(f)), own_gloves.hand(**hand.pose(f)), hand.place(f)
        out = []
        for name in rng.sample([*FINGERS, "thumb"], 3):
            stops = [jaws(f)] + [m @ (at + Vector((0, 0, 14 - 2 * i))) for i, at in enumerate(chains[name][:rng.choice((2, 3, 3, 4))])]
            for i, (a, b) in enumerate(zip(stops, stops[1:])):
                out.append((rc.zigzag(a, b, 0.20, rng, 4), 0.0105 * k * 0.8 ** i * rng.uniform(0.7, 1.2), k * rng.uniform(0.65, 1.0)))
        return out + [(points, width, heat * k) for points, width, heat in rf.arcs(rng, jaws(f), 0.16, round(5 * k * stabs(f)), width=0.0070)]
    streaks("Shorts", rc.hot(BLOOD, 34.0, "Shorts"), shorts)

    def tail(f):
        first, last = max(off, f - 7.5), min(f, off + 14)
        if f <= off or last <= first:
            return []
        n = 14
        line = [gone @ middle + flown(first + (last - first) * i / n - off) for i in range(n + 1)]
        return [((line[i], line[i + 1]), 0.070 * ((i + 1) / n) ** 0.6, 0.10 + 0.72 * ((i + 1) / n) ** 1.7) for i in range(n)]
    streaks("Tail", rc.hot(AMBER, 13.0, "Tail"), tail)
    rng, bits, spray = random.Random(12), rf.Sprays(fall=0.014, drag=0.12, width=0.010, shortest=0.03), rf.Sprays(fall=0.012, drag=0.10, width=0.011, shortest=0.03)
    for when in (lands + 1.2, 9.2):
        for _ in range(30):
            bits.add(when, jaws(when), rc.cone(rng, back + Vector((0, 0, 0.5)), 80) * rng.uniform(0.05, 0.26), rng.uniform(3, 7), rng.uniform(0.5, 1.0), rng.uniform(0.6, 1.3))
    for _ in range(54):
        spray.add(off - 0.2, gone @ middle, rc.cone(rng, way, 60) * rng.uniform(0.08, 0.50), rng.uniform(3, 8), rng.uniform(0.5, 1.0), rng.uniform(0.6, 1.4))
    streaks("Bite sparks", rc.hot(BLOOD, 40.0, "Bite"), lambda f: bits.items(f))
    streaks("Sparks", rc.hot(AMBER, 30.0, "Sparks"), lambda f: spray.items(f))
    glow = rc.glint(calm.translation, 1, (1.0, 0.07, 0.05), 0.08)
    moves([glow], lambda f: [Matrix.Translation(jaws(min(f, off)) + back * 0.35)])
    dimmer(glow, lambda f: 20 * live(f) * (0.45 + 0.55 * stabs(f)) if f < off else 0.0)
    flash = rc.glint(gone @ middle + Vector((0.3, -0.4, 0.2)), 1, GOLD, 0.08)
    dimmer(flash, lambda f: 110 * max(0.0, 1 - (f - off) / 2.5) if f >= off else 0.0)

    lamp((-3.6, -5.2, 7.0), (0, 0.3, 2.2), 2.6, 640, (1.0, 0.95, 0.90))
    lamp((2.8, -6.2, 4.4), (0.3, 0, 2.2), 2.4, 200, (0.86, 0.90, 1.0), floor=False)
    lamp((4.8, 3.4, 5.2), (0.3, 0.3, 2.2), 0.8, 640, (0.20, 0.62, 1.0), tall=3.0, floor=False)
    lamp((-4.8, 2.8, 3.4), (-0.4, 0.3, 2.2), 0.7, 420, (0.62, 0.22, 1.0), tall=2.2, floor=False)
    lamp((-3.0, 8.0, 5.0), (0, 6.0, 0), 2.4, 160, (0.30, 0.55, 1.0))

    def path(f):
        kick = jolt(f, off, 0.42, 0.30) if f >= off else 0.0
        near = track(f, (3, 0.0), (11, 1.0), (off, 1.0), (30, 0.0))
        after = track(f, (off, 0.0), (off + 4, 0.30, "out"), (34, 0.0))
        return Vector((0.20, -7.7 + 0.5 * near, 3.60)), Vector((0.02 + after + 0.05 * kick, 0.4, 2.30 + 0.05 * kick)), 0.6 * kick
    rf.Camera(path, 62, lambda f: seat(min(f, off)).translation, 5.0)


# MARK: Slam

def slam():
    """Your fist goes up, gold all over. Down on your table: the board jumps, and every one of them is in the air."""
    night(56, 0.20, glows=((0.20, 0.56, 0.34, 0.26, (0.34, 0.05, 0.13), 0.2), (0.86, 0.72, 0.40, 0.34, (0.05, 0.12, 0.36), 0.2)))
    board(4.6)
    hits, spot = 16.0, Vector((1.10, -0.30, 0.0))               # it lands, and where
    side = (45, 74, -26)                                        # the edge of a fist that does, in the hand's own space
    down = held(spot + Vector((0, 0, 0.02)), side, (-0.92, 0.38, -0.05), (0.36, 0.92, 0.16))
    elbow = down @ Vector((4, -240, -6))
    hinge = (spot - elbow).cross(Vector((0, 0, 1))).normalized()

    def lift(f):
        """Your arm, in degrees about the elbow."""
        return track(f, (0, 30.0), (6, 13.0, "out"), (8, 12.0), (12.6, 15.5), (hits, 0.0, "in"), (hits + 7, 0.0), (29, 11.0), (35, 30.0))

    def place(f):
        up = Matrix.Rotation(math.radians(lift(f)), 3, hinge)
        cock = track(f, (7, 0.0), (12.6, 15.0), (hits - 0.5, -3.0, "in"), (hits + 0.6, 0.0), (hits + 7, 0.0), (29, 8.0))
        tense = 0.008 * track(f, (7, 0), (12.6, 1), (hits, 0, "linear"))
        shock = 0.05 * jolt(f, hits, 0.8, 0.4)
        wrist = elbow + up @ (down.translation - elbow) + Vector((tense * math.sin(7.9 * f), 0, tense * math.sin(9.7 * f) + shock))
        return Matrix.Translation(wrist) @ Matrix.Rotation(math.radians(cock), 4, hinge) @ up.to_4x4() @ down.to_3x3().to_4x4()
    hand = Glove(place, lambda f: posed(f, (1, LOOSE), (6.5, FIST, "out"), (hits + 7, FIST), (29, LOOSE), (34, REST)), "index", lambda f: 0.0,
                 forearm=lambda f: place(f).inverted() @ elbow)
    paints = [rf.repaint(look) for look in hand.looks]

    @each
    def lamps(f):
        k = track(f, (4, 0), (8.5, 1), (hits + 2, 1), (hits + 9, 0))
        for paint in paints:
            paint(rf.between(CYAN, (1.0, 0.50, 0.06), k), 1.0 + 1.0 * k + 1.5 * max(0.0, jolt(f, hits, 0.5, 0.0)))

    # The wave: fast at first, then slower, as the game draws it.
    far, lasts = 9.0, 15.0
    rings = [ringed((0, 0, 0), 1.0, light("Wave", (1.0, 0.46, 0.07), 15.0), wide=0.036), ringed((0, 0, 0), 1.0, light("Crest", (1.0, 0.62, 0.20), 9.0), wide=0.012)]

    def reach(f):
        return far * (1 - (1 - min(max(f - hits, 0.0) / lasts, 1.0)) ** 2)
    moves(rings, lambda f: [Matrix.Translation(spot + Vector((0, 0, 0.012 + 0.006 * i))) @ Matrix.Scale(max(reach(f) * (1, 0.86)[i], 1e-3), 4) for i in range(2)])

    @each
    def fades(f):
        rf.shine(rings, max(0.0, 1 - (f - hits) / lasts) ** 1.4 if f >= hits else 0.0)

    # They've seen it coming.
    def foe(home, yaw, size, beat, axis, rate, throw, cuts):
        robot, start = rf.Bot(cuts, wardrobe(side=RED, armour=GUNMETAL, glow=1.0)), stood(home, yaw=yaw, size=size)
        up, middle = hits + lasts * (1 - math.sqrt(1 - (home - spot).length / far)), Vector((0, 0.6, 22.0))

        def act(p, f):
            dread = track(f, (4 + 2 * beat, 0.0), (9 + 2 * beat, 1.0, "back"))
            if f < up:
                robot.play(p, "idle", beat + f / 60)
                rf.stare(p, start, place(f) @ Vector((6, 84, -24)), 0.55 + 0.45 * dread, 0.95 + 0.30 * dread, (44 + 18 * dread, -44 - 20 * dread))
                nudge(p, "Chest", pitch=9 * dread)
                nudge(p, "Hips", roll=1.8 * dread * math.sin(3.1 * f + 9 * beat))
                nudge(p, "ArmR", pitch=14 * dread)
                return start
            x = f - up
            robot.play(p, "fly", x / 9.0 + beat)
            nudge(p, "ArmL", pitch=34 * rf.wave(x, 0.17, 0.1 + beat), roll=-22 * rf.wave(x, 0.21))
            nudge(p, "ArmR", pitch=30 * rf.wave(x, 0.19, 0.4 + beat), roll=24 * rf.wave(x, 0.16, 0.2))
            nudge(p, "ThighL", pitch=26 * rf.wave(x, 0.18, 0.3 + beat), roll=-14)
            nudge(p, "ThighR", pitch=-26 * rf.wave(x, 0.18, 0.2 + beat), roll=14)
            rf.peep(p, 1.28, lids=(60, -64), pupil=0.6)
            spin = Matrix.Rotation(math.radians(rate) * x, 4, Vector(axis).normalized())
            flown = Vector((throw[0] * x, 0.01 * x, throw[1] * x - 0.5 * throw[1] / 7.8 * x * x))
            return Matrix.Translation(flown) @ start @ Matrix.Translation(middle) @ spin @ Matrix.Translation(-middle)
        robot.act = act
    foe(Vector((-1.62, -0.55, 0)), 42, 1.62, 0.0, (0.5, 0.8, 0.2), 17, (-0.030, 0.46), 4)
    foe(Vector((-0.50, 1.75, 0)), 16, 1.62, 0.35, (-0.6, 0.5, 0.3), -14, (0.020, 0.54), 3)
    foe(Vector((-3.15, 1.25, 0)), 52, 1.62, 0.7, (0.3, 0.9, -0.4), 21, (-0.012, 0.40), 3)

    # What it gathers on the way up, and what comes out of the deck: lightning, cracks with light in them, sparks.
    def gathers(f):
        k = track(f, (5, 0.0), (12.6, 1.0), (hits - 0.6, 1.0), (hits, 0.0, "linear"))
        return rf.arcs(random.Random(int(f)), hand.spot(f, (6, 84, -24)), 0.62, round(11 * k), width=0.0080) if k > 0.05 else []
    streaks("Charge", rc.hot(AMBER, 34.0, "Charge"), gathers)
    rng = random.Random(8)
    cracks = []
    for i in range(11):
        a, long = 2 * math.pi * (i + rng.uniform(-0.35, 0.35)) / 11, rng.uniform(0.8, 2.1)
        at, turn, stops = spot + Vector((0.12 * math.cos(a), 0.12 * math.sin(a), 0)), a, []
        for k in range(7):                                      # straight, a corner, straight; and a side crack now and then
            stops.append(Vector((at.x, at.y, 0.006)))
            turn = a + rng.uniform(-0.75, 0.75)
            at = at + Vector((math.cos(turn), math.sin(turn), 0)) * long / 7 * rng.uniform(0.6, 1.4)
            if 1 < k < 6 and rng.random() < 0.4:
                b = turn + rng.choice((-1, 1)) * rng.uniform(0.6, 1.1)
                cracks.append(([Vector((at.x, at.y, 0.006)), Vector((at.x + 0.30 * long * math.cos(b), at.y + 0.30 * long * math.sin(b), 0.006))], 0.0045, 0.5))
        cracks += [([p, q], 0.0105 * (1 - 0.12 * k), 1 - 0.11 * k) for k, (p, q) in enumerate(zip(stops, stops[1:]))]
    streaks("Cracks", rc.hot(AMBER, 15.0, "Cracks"),
            lambda f: [(line, wide, heat * track(f, (hits, 1.0), (hits + 3, 0.72), (hits + 12, 0.04))) for line, wide, heat in cracks] if f >= hits else [])
    spray = rf.Sprays(fall=0.012, drag=0.10, width=0.012, shortest=0.03)
    for _ in range(90):
        spray.add(hits, spot + Vector((0, 0, 0.05)), rc.cone(rng, (0, -0.1, 1), 84) * rng.uniform(0.08, 0.50), rng.uniform(3, 9), rng.uniform(0.5, 1.0), rng.uniform(0.6, 1.5))
    streaks("Sparks", rc.hot(AMBER, 30.0, "Sparks"), lambda f: spray.items(f))
    glow = rc.glint(spot, 1, GOLD, 0.08)
    moves([glow], lambda f: [Matrix.Translation(hand.spot(f, (-40, 84, -60)) if f < hits else spot + Vector((-0.55, -0.55, 0.45)))])
    dimmer(glow, lambda f: track(f, (5, 0), (12.6, 24)) if f < hits else 190 * max(0.0, 1 - (f - hits) / 4.5) ** 1.5)

    lamp((-3.6, -5.2, 6.0), (0, 0, 1.2), 2.6, 680, (1.0, 0.95, 0.90))
    lamp((2.6, -6.4, 3.0), (0.6, 0, 1.6), 2.4, 260, (0.86, 0.90, 1.0), floor=False)
    lamp((4.6, 3.4, 4.4), (0.6, 0, 1.8), 0.8, 620, (0.20, 0.62, 1.0), tall=3.0, floor=False)
    lamp((-5.6, 3.4, 2.6), (-1.6, 0.8, 0.8), 0.7, 460, (1.0, 0.16, 0.14), tall=2.2, floor=False)

    def path(f):
        kick = jolt(f, hits, 0.42, 0.30)
        near = track(f, (4, 0.0), (hits, 1.0), (hits + 5, 0.2, "out"), (35, 0.0))
        up = track(f, (hits, 0.0), (hits + 8, 0.34, "out"), (30, 0.2), (35, 0.0))
        return Vector((0.0, -8.9 + 0.5 * near, 2.45)), Vector((-0.72 + 0.05 * kick, 0.3, 1.50 + up + 0.11 * kick)), 0.9 * kick
    rf.Camera(path, 56, lambda f: Vector((-1.1, 0.0, 1.0)), 5.0)


# MARK: Fist bump

def bump():
    """You've won. One of yours holds its fist out; yours comes down to it, and it's beside itself."""
    night(64, 0.34, glows=((0.22, 0.60, 0.36, 0.28, (0.05, 0.12, 0.36), 0.2), (0.80, 0.70, 0.42, 0.34, (0.34, 0.05, 0.13), 0.2)))
    board(3.6)
    meets, size = 15.0, 1.95
    here = stood((-1.02, 0.0, 0.0), yaw=58, size=size)

    hero = rf.Puppet("Trooper", lambda p, f: Matrix(), cuts=4, look=wardrobe(side=CYAN, glow=1.0))
    smile = smiling(hero.objects["Eyes"])
    each(lambda f: smile(track(f, (meets + 0.5, 0.0), (meets + 2.5, 1.0), (33, 1.0), (35, 0.0))))
    flies = 2.4 * 15                                            # one round of its clip, in pictures

    def act(p, f):
        joy = f - meets - 3.0
        if joy < 0:
            # The clip's own nod comes twice before you're there; then it only holds still for you.
            hero.play(p, "bump", min(f + 13.0, 28.0) / flies)
            push = track(f, (meets - 1.0, 0.0), (meets, 1.0, "in"), (meets + 1.2, -0.7, "out"), (meets + 3.0, 0.0))
            nudge(p, "Chest", pitch=5 * push, yaw=-5 * push)
            nudge(p, "Hips", pitch=3 * push)
            return here
        hero.play(p, "cheer", 0.10 + joy / (0.8 * 15))
        return here
    hero.act = act
    kit = inside(hero.clips["idle"][1], "b")[0]
    front = robots_squad.two_fists(kit.placing(kit.ready), (0, 0, -4.0), (0, -6.2, -4.0))["L"] @ Vector((0.0, -3.6, 0.0))
    fist = hero.now(meets, "HandL", front)                      # its knuckles, as they meet yours
    for k in range(8):                                          # (the game wants to know where that is: GameController+Bump)
        p = Pose(hero.pose.bones)
        hero.play(p, "bump", k / 8)
        print(f"FIST {k / 8:.3f} {tuple(round(v, 1) for v in p.world('HandL') @ front)} mm")

    # Yours: the whole of it's bigger than the robot, so it comes gently.
    knuckles = (6, 112, -22)

    def place(f):
        far = track(f, (0, 1.7), (10, 0.34, "out"), (12.4, 0.42), (meets, 0.0, "in"), (meets + 2.0, 0.20, "out"), (meets + 9, 0.72), (29, 0.86), (36, 1.6))
        give = 0.05 * jolt(f, meets, 0.8, 0.35)
        at = fist + Vector((0.02 + 1.75 * far + give, -0.34 * far, 0.62 * far + 0.02 * wave(f / 36, 2)))
        return held(at, knuckles, (-0.94, 0.30, -0.14), (-0.10, -0.50, 0.86))
    hand = Glove(place, lambda f: posed(f, (0, LOOSE), (6, FIST, "out"), (30, FIST), (36, LOOSE)), "index", lambda f: 0.0,
                 forearm=lambda f: (20, -240, 6))
    paints = [rf.repaint(look) for look in hand.looks]

    @each
    def lamps(f):
        k = track(f, (6, 0), (9, 0.45), (meets, 1), (meets + 5, 1), (meets + 13, 0))
        for paint in paints:
            paint(rf.between(CYAN, (1.0, 0.50, 0.06), k), 1.0 + 0.5 * k + 1.3 * max(0.0, jolt(f, meets, 0.5, 0.0)))

    # Gold where they meet: two rings across the blow, and sparks.
    across = Vector((0.94, -0.30, 0.14)).to_track_quat("Z", "Y").to_matrix().to_4x4()
    rings = [ringed((0, 0, 0), 1.0, light("Wave", (1.0, 0.46, 0.07), 16.0), wide=0.075), ringed((0, 0, 0), 1.0, light("Crest", (1.0, 0.62, 0.20), 10.0), wide=0.03)]
    moves(rings, lambda f: [Matrix.Translation(fist) @ across @ Matrix.Scale(max((1.25, 0.86)[i] * (1 - (1 - min(max(f - meets, 0.0) / 9.0, 1.0)) ** 2), 1e-3), 4) for i in range(2)])

    @each
    def fades(f):
        rf.shine(rings, max(0.0, 1 - (f - meets) / 9.0) ** 1.3 if f >= meets else 0.0)
    rng, spray = random.Random(5), rf.Sprays(fall=0.010, drag=0.10, width=0.011, shortest=0.03)
    for _ in range(70):
        a = rng.uniform(0, 2 * math.pi)
        spray.add(meets, fist, (across.to_3x3() @ Vector((math.cos(a), math.sin(a), rng.uniform(-0.35, 0.35)))) * rng.uniform(0.06, 0.40), rng.uniform(3, 9), rng.uniform(0.5, 1.0), rng.uniform(0.6, 1.4))
    streaks("Sparks", rc.hot(AMBER, 30.0, "Sparks"), lambda f: spray.items(f))
    glow = rc.glint(fist, 1, GOLD, 0.08)
    moves([glow], lambda f: [Matrix.Translation(fist + Vector((0.0, -0.45, 0.15)))])
    dimmer(glow, lambda f: (7 * track(f, (0, 0.4), (6, 1.0), (11, 0.5), (meets, 1.0))) if f < meets else 7 + 130 * max(0.0, 1 - (f - meets) / 4.0) ** 1.5 - 7 * track(f, (meets, 0), (meets + 8, 1)))

    lamp((-3.6, -5.2, 6.0), (0, 0, 1.2), 2.6, 700, (1.0, 0.95, 0.90))
    lamp((2.6, -6.4, 3.0), (0.6, 0, 1.6), 2.4, 260, (0.86, 0.90, 1.0), floor=False)
    lamp((4.6, 3.4, 4.4), (0.6, 0, 1.8), 0.8, 620, (1.0, 0.30, 0.50), tall=3.0, floor=False)
    lamp((-4.8, 2.6, 2.8), (-1.0, 0, 1.0), 0.7, 560, (0.20, 0.62, 1.0), tall=2.4, floor=False)

    def path(f):
        kick = jolt(f, meets, 0.45, 0.30)
        near = track(f, (4, 0.0), (meets, 1.0), (meets + 6, 0.45, "out"), (35, 0.0))
        return Vector((0.05, -7.9 + 0.5 * near, 2.35)), Vector((-0.10 + 0.03 * kick, 0.1, 1.36 + 0.04 * kick)), 0.5 * kick
    rf.Camera(path, 64, lambda f: fist, 4.5)


# MARK: Taking the pictures

LESSONS = {"drag": drag, "flick": flick, "sling": sling, "shake": shake, "slam": slam, "bump": bump}


def filmed(name, frames, quality):
    """The lesson's pictures as they're shown, dark at both ends so that it can begin again."""
    start = time.time()
    rf.SIZE = SIZE
    rk.fresh(SIZE)
    rf.MOVERS.clear()
    rf.LIVE.clear()
    rf.SHELF.clear()
    LESSONS[name]()
    rc.finish_lamps()
    rf.key_all(0, FRAMES - 1)
    print(f"BUILT {name}, {len(bpy.data.objects)} things, {time.time() - start:.0f} s")
    wide, samples, small = QUALITY[quality]
    out = []
    for f in frames:
        start = time.time()
        for fn in rf.LIVE:
            fn(f)
        bpy.context.scene.frame_set(f)
        img = rf.exposed(wide, wide * SIZE[1] // SIZE[0], samples)
        img = rc.shrunk(img, small) if small > 1 else img
        dark = track(f, (0, 0.25), (2, 1.0)) * track(f, (FRAMES - 4, 1.0), (FRAMES - 1, 0.12))
        img = rk.graded(img * dark, {}, vignette=0.30, vivid=1.18, bloom=0.11)
        out.append(rf.redder(rc.shown(img), img, 0.5))
        print(f"FRAME {name} {f}: {time.time() - start:.0f} s")
    return out


def main():
    folder, names, *rest = sys.argv[sys.argv.index("--") + 1:]
    quality = next((r for r in rest if r in QUALITY), "look")
    picked = [int(r) for r in rest if r.isdigit()] or range(FRAMES)
    for name in names.split(","):
        shots = filmed(name, picked, quality)
        rows = [np.hstack(shots[i:i + ACROSS] + [np.zeros_like(shots[0])] * (ACROSS - len(shots[i:i + ACROSS]))) for i in range(0, len(shots), ACROSS)]
        done = quality == "final" and len(shots) == FRAMES
        rc.save(os.path.join(folder, "out" if done else "look", f"lesson-{name}.jpg"), np.vstack(rows), quality=84 if done else 90, most=4_000_000)
    print("LESSONS_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
