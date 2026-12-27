"""The small fast robots: Scrapper, Gunbot. (Each function returns shape, parents, clips and look: see rig_kit.py.)"""
import math

from model_kit import FRONT, SIDE, Shape, egg, facing
from rig_kit import BACK, Biped, hump, jolt, step, track, turned, wave
from mathutils import Vector

# A ball's front, top and sides as a pod's 0, 90 and poles: shells made in it are eyelids, hinged at the two sides.
LID = ((0, -1, 0), (0, 0, 1), (-1, 0, 0))


def lid(s, r, thick, paint, low, high, half=66, n=8, rings=8, **kw):
    """A piece of eyelid round the current origin: from low to high degrees above dead ahead, half: how near its hinges it gets."""
    with s.frame(*LID):
        s.plate(r, r, r, thick, paint, across=(low, high), up=(-half, half), n=n, rings=rings, **kw)


def iris(s, r, inner, outer, paint="light", n=20, proud=0.2):
    """A lit ring on a ball of radius r that faces -Y, from inner to outer degrees off its axis (inner 0: a dot)."""
    middle = (inner + outer) / 2
    section = [(r - 0.4, outer), (r + proud * 0.4, outer), (r + proud, outer - 2), (r + proud, middle)]
    section += [(r + proud, inner + 2), (r + proud * 0.4, inner), (r - 0.4, inner)] if inner else [(r + proud, 0)]
    points = [(q * math.sin(math.radians(a)), q * math.cos(math.radians(a))) for q, a in section]
    with s.frame(*FRONT):
        if not inner:
            s.lathe(points, n, paint, bevel=0)
            return
        verts = [(q * math.cos(2 * math.pi * i / n), q * math.sin(2 * math.pi * i / n), z) for q, z in points for i in range(n)]
        m = len(points)
        s.solid(verts, [(a * n + i, a * n + (i + 1) % n, (a + 1) % m * n + (i + 1) % n, (a + 1) % m * n + i)
                        for a in range(m) for i in range(n)], paint, bevel=0, curved=True)


def scrapper():
    """A junkyard hyena: one big round head on bird legs, a claw on one long arm and a circular saw on the other."""
    s = Shape(11)

    with s.child("Hips", (0, 0, 15)):
        with s.at(z=12.6):
            s.box(9.0, 7.0, 4.6, "dark", top=0.86, bevel=0.8, foot=True)
        with s.at(0, -3.6, 13.0):
            s.box(4.2, 1.6, 3.2, "grey", top=(0.8, 1, 0, 0), bevel=0.5, foot=True)
        with s.at(z=16.8):
            s.prism(12, 4.0, 2.4, "rubber", bevel=0.4)

    with s.child("Chest", (0, 0, 18)):
        # The skull: a round hull with a black glass face set into it.
        with s.at(0, 0.6, 27.0):
            s.pod(11.0, 10.4, 9.6, "hull", n=20, rings=10, square=0.18)
            s.pod(11.35, 10.7, 9.2, "grey", n=20, rings=3, square=0.18, low=-52, high=-14, bevel=0.6)
            s.plate(11.5, 11.0, 9.9, 1.4, "dark", across=(-146, -34), up=(-19, 33), n=10, rings=5, square=0.18, bevel=0.5)
            s.plate(11.9, 11.4, 10.1, 0.9, "glass", across=(-141, -39), up=(-15, 28), n=10, rings=5, square=0.18, bevel=0.35)
            for m in (1, -1):  # angry eyes
                with s.at(3.7 * m, -10.95, 1.7, pitch=-8, yaw=20 * m), s.frame(*FRONT):
                    s.extrude([(-2.5 * m, -1.9), (2.4 * m, -0.9), (2.7 * m, 2.1), (-2.1 * m, 0.2)], 0.75, "light", bevel=0.2)
            # A brow of armour over the face, and a crest down the back.
            s.plate(12.7, 12.0, 11.0, 1.7, "accent", across=(-150, -30), up=(36, 58), n=10, rings=2, square=0.18, bevel=0.5)
            s.plate(12.0, 11.4, 10.7, 1.4, "hull", across=(28, 152), up=(-8, 52), n=9, rings=4, square=0.18, bevel=0.5)
            with s.at(0, 3.0, 8.4, pitch=-14):
                s.box(3.4, 9.0, 2.4, "accent", top=(0.7, 0.84, 0, 0), bevel=0.6)
            for m in (1, -1):  # ears: intake drums on its temples
                with s.at(10.4 * m, 1.6, 1.6, roll=90 * m):
                    s.prism(12, 3.7, 2.2, "grey", bevel=0.5)
                    with s.at(z=1.7):
                        s.ring(12, 1.6, 2.9, 1.1, "accent", bevel=0.3)
                        s.prism(10, 1.5, 0.7, "dark", bevel=0.2)
        # Exhausts out of its back, one bent.
        for m, h in ((1, 8.4), (-1, 6.0)):
            with s.at(4.0 * m, 7.6, 31.0, pitch=-24, roll=10 * m):
                s.prism(10, 1.55, h, "steel", bevel=0.3, foot=True)
                with s.at(z=h - 1.2):
                    s.prism(10, 2.0, 1.7, "dark", bevel=0.35, foot=True)
        with s.at(0, 10.6, 24.6, yaw=180):
            s.vent(7.0, 4.4, 4)
        # Shoulders.
        for m in (1, -1):
            with s.at(10.2 * m, 0.8, 22.4, roll=90 * m):
                s.prism(10, 2.9, 2.6, "dark", bevel=0.5)

    with s.child("Jaw", (0, -3.0, 21.0)):
        with s.at(0, 0.6, 27.0):
            s.plate(12.6, 12.8, 11.0, 2.4, "grey", across=(-142, -38), up=(-50, -25), n=8, rings=2, square=0.18, bevel=0.6)
        for i in range(6):  # teeth, the outer ones biggest
            a = math.radians(-90 + (i - 2.5) * 15)
            with s.at(11.9 * math.cos(a), 0.6 + 11.9 * math.sin(a), 21.6, yaw=math.degrees(a) + 90, pitch=4):
                s.box(2.3, 1.5, 3.4 if i in (0, 5) else 2.3, "hull", top=(0.4, 0.7, 0, 0), bevel=0.25)

    # Arms: long, with heavy forearms.
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Arm{side}", (12.4 * m, 0.8, 22.4)), s.at(scale=(m, 1, 1)):
            with s.at(12.8, 0.8, 22.4):
                s.pod(3.3, 3.5, 3.4, "hull", n=12, rings=6, square=0.25)
            with s.at(14.3, 0.8, 23.2, roll=24):
                s.pod(2.9, 3.4, 2.4, "accent", n=12, rings=3, square=0.35, low=0, bevel=0.5)
            s.bar((13.4, 1.0, 21.6), (16.4, 3.4, 15.8), 2.6, 2.6, "dark", up=(0, -1, 0), sink=1.3, bevel=0.5, foot=True)
        with s.child(f"Forearm{side}", (16.4 * m, 3.4, 15.4)), s.at(scale=(m, 1, 1)):
            with s.at(14.7, 3.4, 15.4, roll=90):
                s.prism(12, 2.3, 3.5, "steel", bevel=0.4, foot=True)
            with s.at(16.6, 3.0, 15.0, pitch=66):  # tapers up toward the wrist, z along the arm
                s.pod(2.0, 2.0, 2.0, "dark", n=10, rings=4)
            s.bar((16.6, 3.4, 14.8), (16.9, -5.0, 11.2), 4.4, 4.8, "hull", up=(0, 0.4, 1), sink=2.4, bevel=1.0, segments=2, foot=True)
            s.bar((16.7, 1.4, 16.0), (16.85, -3.6, 14.0), 2.4, 1.3, "accent", up=(0, 0.4, 1), sink=0.2, bevel=0.4, foot=True)
            s.tube([(18.4, 3.4, 17.0), (20.2, 0.6, 16.6), (19.0, -3.2, 13.6)], 0.55, "copper", sides=6, smooth=3)

    with s.child("HandL", (16.9, -5.4, 11.0)):  # a three-finger grab
        with s.at(16.9, -5.0, 11.0, pitch=112):
            s.prism(10, 2.7, 2.6, "dark", bevel=0.45, foot=True)
            with s.at(z=2.2):
                for _ in s.around(3, start=90):
                    with s.at(2.0, 0, 0, roll=18):
                        s.box(1.9, 2.1, 4.2, "steel", top=0.86, bevel=0.45, foot=True)
                        with s.at(0.3, 0, 3.8, roll=-42):
                            s.box(1.6, 1.8, 4.4, "accent", top=(0.35, 0.5, -0.3, 0), bevel=0.35, foot=True)

    with s.child("HandR", (-16.9, -5.4, 11.0)):  # the saw's arm and guard
        with s.at(-16.9, -5.0, 11.0, pitch=112):
            s.prism(10, 2.5, 2.6, "dark", bevel=0.45, foot=True)
        s.bar((-15.2, -6.4, 10.4), (-15.2, -11.6, 8.6), 1.5, 3.4, "grey", up=(0, 0, 1), sink=1.7, bevel=0.45, foot=True)
        with s.at(-16.9, -11.8, 8.4), s.frame((0, -1, 0), (0, 0, 1), (-1, 0, 0)):
            with s.at(z=-1.5):
                s.ring(9, 5.2, 7.1, 3.0, "hazard", start=62, sweep=130, bevel=0.45, curved=True)
    with s.child("Blade", (-16.9, -11.8, 8.4)):
        with s.at(-17.5, -11.8, 8.4), s.frame((0, -1, 0), (0, 0, 1), (-1, 0, 0)), s.at(z=-1.2):
            teeth = 10
            outline = []
            for i in range(teeth):
                a = 2 * math.pi * i / teeth
                for da, r in ((0.0, 4.7), (0.42, 6.3), (0.5, 4.9)):
                    outline.append((r * math.cos(a + da), r * math.sin(a + da)))
            s.extrude(outline, 1.2, "steel", bevel=0.22, foot=True)
            with s.at(z=-0.6):
                s.prism(10, 1.9, 2.4, "accent", bevel=0.35, foot=True)

    # Bird legs: the knee points back.
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Thigh{side}", (5.4 * m, 0.2, 14.6)), s.at(scale=(m, 1, 1)):
            with s.at(4.0, 0.2, 14.6, roll=90):
                s.prism(12, 2.9, 3.6, "grey", bevel=0.5, foot=True)
            s.bar((6.6, -0.6, 15.2), (7.2, 5.2, 9.4), 3.6, 3.8, "hull", up=(0, 1, 1), sink=1.9, bevel=0.9, segments=2, foot=True)
        with s.child(f"Shin{side}", (7.2 * m, 5.2, 8.8)), s.at(scale=(m, 1, 1)):
            with s.at(5.5, 5.2, 8.8, roll=90):
                s.prism(12, 2.0, 3.4, "steel", bevel=0.4, foot=True)
            s.bar((7.2, 5.0, 8.6), (7.2, 0.2, 2.6), 2.3, 2.3, "dark", up=(0, -1, 1), sink=1.1, bevel=0.45, foot=True)
            s.bar((7.2, 3.6, 8.0), (7.2, 1.0, 4.6), 2.9, 1.2, "accent", up=(0, -1, 1), sink=-0.6, bevel=0.35, foot=True)
        with s.child(f"Foot{side}", (7.2 * m, 0.0, 2.4)), s.at(scale=(m, 1, 1)):
            with s.at(5.6, 0, 2.4, roll=90):
                s.prism(10, 1.6, 3.2, "steel", bevel=0.35, foot=True)
            with s.at(7.2, 0, 0):
                s.box(5.0, 4.6, 2.0, "grey", top=(0.7, 0.7, 0, 0.2), bevel=0.45)
                for a in (-20, 20):  # two broad toes in front, a spur behind
                    with s.at(yaw=a), s.at(0, -4.4, 0):
                        s.box(2.9, 5.0, 1.9, "hull", top=(0.72, 0.7, 0, 0.8), bevel=0.5)
                with s.at(0, 3.2, 0):
                    s.box(2.2, 3.2, 1.6, "dark", top=(0.7, 0.6, 0, -0.6), bevel=0.4)

    parents = {"Chest": "Hips", "Jaw": "Chest", "ArmL": "Chest", "ArmR": "Chest", "ForearmL": "ArmL", "ForearmR": "ArmR",
               "HandL": "ForearmL", "HandR": "ForearmR", "Blade": "HandR", "ThighL": "Hips", "ThighR": "Hips",
               "ShinL": "ThighL", "ShinR": "ThighR", "FootL": "ShinL", "FootR": "ShinR"}

    claw, saw_rest = Vector((15.5, -6.5, 14.0)), Vector((-16.0, -6.5, 17.0))

    def clips(bones):
        b = Biped(bones, hands={"L": claw, "R": saw_rest}, knees=(0.1, 1.0, 0.15), elbows=(0.8, 0.8, 0.25),
                  crouch=1.2, lean=6, stride=17, lift=5.5, duty=0.52, bob=1.3, sway=1.0, twist=9, swing=4.5, walk_lean=12, toe=6.5, heel=4.5, hop=10)

        def alive(p, t, turns=3, bite=0.0):
            p.turn("Blade", pitch=36 * turns * t * 10)  # whole turns of the blade, so loops meet
            p.turn("Jaw", pitch=bite)

        def idle(p, t):
            b.idle(p, t)
            alive(p, t, 2, 5 + 5 * wave(t, 2) + 10 * hump(t, 0.12, 0.2) + 10 * hump(t, 0.24, 0.32))
            p.turn("Chest", yaw=track(t, (0, 0), (0.1, 20, "back"), (0.42, 20), (0.52, -18, "back"), (0.84, -18), (1, 0)),
                   roll=track(t, (0, 0), (0.1, 6, "back"), (0.42, 6), (0.52, -6, "back"), (0.84, -6), (1, 0)))

        def walk(p, t):
            b.walk(p, t)
            alive(p, t, 1, 8 + 7 * wave(t, 2))

        def attack(p, t):
            """The claw grabs, then the saw comes down on it."""
            grab = track(t, (0, 0), (0.2, 1, "snap"), (0.42, 0.8), (0.66, 0), (1, 0))
            saw = track(t, (0, 0), (0.22, -1, "out"), (0.34, -1), (0.46, 1, "in"), (0.68, 0.85), (1, 0))
            up, down = max(0.0, -saw), max(0.0, saw)
            p.move("Hips", y=-3.0 * max(grab, down) + 1.5 * up, z=-1.5 * down)
            p.turn("Chest", pitch=14 * down - 10 * up + 6 * max(0, grab), yaw=-16 * grab + 22 * down - 14 * up)
            b.hand(p, "L", claw + Vector((-8, -8, 3)) * grab)
            b.hand(p, "R", saw_rest + Vector((2, 4, 14)) * up + Vector((9, -9, -1)) * down)
            alive(p, t, 2, 26 * max(up, 0.4 * down))

        def taunt(p, t):
            """Throws its head back and laughs, revving the saw."""
            k = track(t, (0, 0), (0.15, 1, "back"), (0.85, 1), (1, 0))
            p.turn("Chest", pitch=-24 * k + 5 * wave(t, 7) * k, roll=5 * wave(t, 3) * k)
            alive(p, t, 5, (20 + 16 * wave(t, 7)) * k)
            b.hand(p, "R", saw_rest.lerp(Vector((-19, -5, 31)), k))
            b.hand(p, "L", claw.lerp(Vector((9, -11, 20)), k))

        def spun(fn, turns, bite):
            def posed(p, t):
                fn(p, t)
                alive(p, t, turns, bite(t))
            return posed

        return b.clips(idle=(2.4, idle), walk=(0.46, walk), attack=(0.6, b.based(attack)), taunt=(1.2, taunt),
                       held=(0.7, spun(b.held, 1, lambda t: 16 + 12 * wave(t, 2))),
                       fly=(0.5, spun(b.fly, 1, lambda t: 26)), hit=(0.36, spun(b.hit, 0, lambda t: 20 * hump(t, 0, 0.7))),
                       die=(0.9, spun(b.die, 1, lambda t: 22 * track(t, (0, 0), (0.3, 1), (1, 1)) + 8 * jolt(t, 0.46, 8, 3))),
                       cheer=(0.7, spun(b.cheer, 1, lambda t: 12 + 12 * wave(t, 2))))

    return s, parents, clips, dict(texture=512, ao=7.0, roughness=0.4, metallic=0.25)


class Rifleman(Biped):
    """A Biped whose right forearm is its rifle: no hand to place there, but a barrel to point. After a clip has posed the
    rest, settle() turns the barrel the way p.aim says (pitch, yaw, roll in model space), closes the left hand round it
    and holds the head where p.head_at and p.gaze want it, whatever the body is doing."""

    def __init__(self, bones, rest, **kw):
        super().__init__(bones, hands={"L": rest, "R": rest}, **kw)

    def hand(self, p, side, at, bend=None, on="Chest"):
        if side == "L":
            super().hand(p, side, at, bend, on)

    def settle(self, p):
        above = p.world("ArmR").to_3x3().inverted() @ turned(p.aim[0], p.aim[2], p.aim[1]).to_3x3()
        a = above.to_euler("YXZ")
        p.turn("ForearmR", math.degrees(a.x), math.degrees(a.y), math.degrees(a.z))
        if p.grip:
            self.hand(p, "L", p.grip, on="ForearmR")
            p.level("HandL", p.aim[0], p.aim[2], p.aim[1])
        if p.head_at:
            p.reach("Neck", "Neck2", "Head", tuple(p.head_at), bend=(0, 1, 0.1))
            p.level("Head", p.gaze[0], p.gaze[2], p.gaze[1])


def gunbot():
    """The rifle bot: a heron in big boots. One camera eye with two eyelids on a desk-lamp neck, and a rifle for a forearm."""
    s = Shape(21)
    eye, head = (0, -4.8, 38.1), (0, -0.4, 35.0)
    neck, bow = (0, 1.6, 25.0), (0, 5.6, 29.8)
    elbow, wrist = (-8.0, 3.0, 18.4), (7.4, -5.4, 13.4)

    with s.child("Hips", (0, 0.6, 17.4)):
        with s.at(0, 0.6, 14.9):
            s.box(4.2, 3.8, 3.8, "dark", top=(1.15, 1, 0, 0), bevel=0.6, foot=True)
        with s.at(0, -1.3, 13.9, pitch=-8):
            s.box(2.8, 1.3, 4.2, "grey", top=(1.35, 1, 0, 0), bevel=0.45, foot=True)
        with s.at(0, 0.6, 18.0):
            s.lathe([(1.7, 0), (2.1, 0.45), (1.7, 0.9), (2.1, 1.35), (1.7, 1.8)], 10, "rubber", bevel=0)

    with s.child("Chest", (0, 0.6, 19.0)):
        # A wedge with a prow, wide at the shoulders.
        with s.at(0, 0.6, 19.0):
            s.extrude([(-2.4, 1.6), (-2.4, -0.8), (0, -2.5), (2.4, -0.8), (2.4, 1.6)], 6.0, "hull", top=(2.1, 1.7, 0, 0),
                      bevel=0.8, segments=2, foot=True)
        with s.at(0, 0.6, 23.6):
            s.extrude([(-5.4, 2.9), (-5.4, -1.6), (0, -4.7), (5.4, -1.6), (5.4, 2.9)], 1.8, "accent", top=(0.84, 0.84, 0, 0), bevel=0.5, foot=True)
        s.bar((0, -2.2, 20.0), (0, -3.3, 23.0), 1.9, 1.2, "dark", up=(0, -1, 0.3), sink=0.45, bevel=0.35)
        s.bar((0, -2.4, 20.5), (0, -3.2, 22.6), 0.8, 1.2, "light", up=(0, -1, 0.3), sink=0.25, bevel=0)
        with s.at(0, 1.6, 24.8):
            s.lathe([(2.6, 0), (2.6, 0.7), (1.9, 1.2)], 12, "dark", bevel=0)
        for m in (1, -1):
            with s.at(4.0 * m, 0.6, 22.6, roll=90 * m):
                s.prism(10, 1.8, 1.8, "dark", bevel=0)
        # The battery on its back, with its charge showing.
        with s.at(0, 3.0, 19.6):
            s.box(3.2, 2.6, 4.6, "dark", bevel=0.4, foot=True)
        with s.at(0, 5.4, 17.6):
            s.lathe([(1.7, 0), (2.5, 0.7), (2.5, 2.2), (2.1, 2.3)], 14, "grey", bevel=0)
            s.prism(14, 2.25, 6.6, "accent", bevel=0)
            with s.at(z=5.6):
                s.lathe([(2.1, 0), (2.5, 0.1), (2.5, 1.5), (1.7, 2.2), (1.0, 2.3), (1.0, 3.0)], 14, "grey", bevel=0)
            with s.at(0, 2.0, 2.5):
                s.box(2.3, 0.9, 3.0, "dark", bevel=0.2, foot=True)
                for k in range(3):
                    with s.at(0, 0.3, 0.4 + 0.8 * k):
                        s.box(1.6, 0.6, 0.5, "light", bevel=0)
        with s.at(-3.6, 2.4, 24.6):
            s.prism(8, 1.0, 1.0, "dark", top=0.8, bevel=0)

    with s.child("Whip", (-3.6, 2.4, 25.4)):
        with s.at(-3.6, 2.4, 25.4, pitch=-12, roll=-4):
            s.lathe([(0.6, 0), (0.8, 0.5), (0.6, 1.0), (0.8, 1.5), (0.6, 2.0)], 8, "steel", bevel=0)
            s.prism(6, 0.4, 9.6, "dark", bevel=0)
    with s.child("Whip2", (-4.26, 4.35, 34.6)):
        with s.at(-4.26, 4.35, 34.6, pitch=-17, roll=-6):
            s.prism(6, 0.4, 8.6, "dark", top=0.8, bevel=0, foot=True)
            with s.at(z=8.9):
                s.pod(0.95, 0.95, 0.95, "light", n=8, rings=4, bevel=0)

    # The neck: two arms of a desk lamp.
    with s.child("Neck", neck):
        with s.at(-1.6, *neck[1:], roll=90):
            s.prism(12, 1.3, 3.2, "steel", bevel=0.3, foot=True)
        s.bar(neck, bow, 1.7, 1.5, "grey", up=(0, -1, 0.5), sink=0.75, bevel=0.4)
        s.tube([(0, 0.8, 26.4), (0, 2.9, 28.9)], 0.5, "copper", sides=6)
    with s.child("Neck2", bow):
        with s.at(-1.7, *bow[1:], roll=90):
            s.prism(12, 1.4, 3.4, "steel", bevel=0.3, foot=True)
        s.bar(bow, head, 1.7, 1.5, "grey", up=(0, 1, 0.5), sink=0.75, bevel=0.4)

    with s.child("Head", head):
        with s.at(-1.6, *head[1:], roll=90):
            s.prism(12, 1.4, 3.2, "steel", bevel=0.3, foot=True)
        with s.at(*eye):
            with s.frame(*FRONT):
                s.lathe([(3.0, -5.6), (3.9, -4.6), (4.6, -2.8), (4.8, -1.0)], 20, "hull", bevel=0.35)
                with s.at(z=-1.4):
                    s.prism(20, 4.85, 2.7, "grey", bevel=0.3, foot=True)
                with s.at(z=-7.4):
                    s.prism(12, 2.3, 2.4, "dark", bevel=0.4, foot=True)
                    s.prism(8, 1.1, 0.5, "light", bevel=0)
                s.pod(4.5, 4.5, 4.5, "glass", n=20, rings=5, low=12, bevel=0)
            for m in (1, -1):
                with s.at(4.4 * m, roll=90 * m):
                    s.prism(12, 1.9, 1.9, "grey", bevel=0.35)
                    with s.at(z=1.5):
                        s.prism(12, 1.3, 0.85, "accent", bevel=0.25)
            s.tube([(0, 6.8, -1.0), (0, 8.2, -2.4), (0, 7.2, -4.2), (0, 5.0, -4.2)], 0.5, "copper", sides=6, smooth=3)
    with s.child("Eye", eye), s.at(*eye):
        iris(s, 4.5, 24, 43, n=18)
        iris(s, 4.5, 0, 13, n=10)
    with s.child("LidT", eye), s.at(*eye):
        lid(s, 5.9, 0.95, "hull", 28, 116, half=68, n=7, rings=8)
        lid(s, 6.25, 0.8, "accent", 48, 68, half=32, n=2, rings=5)
    with s.child("LidB", eye), s.at(*eye):
        lid(s, 5.85, 0.95, "hull", -104, -38, half=68, n=5, rings=8)

    # The left arm: thin, with a mitt that fits under the barrel.
    with s.child("ArmL", (5.8, 0.6, 23.0)):
        with s.at(6.2, 0.6, 22.8):
            s.pod(1.9, 1.9, 1.9, "grey", n=10, rings=5, bevel=0)
        with s.at(6.6, 0.6, 23.2, roll=24):
            s.pod(2.4, 2.6, 2.0, "hull", n=12, rings=4, square=0.25, low=-12, bevel=0.45)
        s.bar((6.6, 0.8, 22.4), (8.6, 2.4, 16.6), 1.6, 1.6, "dark", up=(0, -1, 0), sink=0.8, bevel=0.35)
    with s.child("ForearmL", (8.6, 2.4, 16.4)):
        with s.at(7.3, 2.4, 16.4, roll=90):
            s.prism(12, 1.35, 2.6, "steel", bevel=0.3, foot=True)
        s.bar((8.5, 1.4, 16.0), (7.6, -4.4, 13.8), 2.4, 2.6, "hull", up=(0, 0, 1), sink=1.3, bevel=0.65, segments=2, foot=True)
        s.bar((8.3, 0.2, 17.0), (7.8, -3.0, 15.7), 1.3, 0.8, "accent", up=(0, 0.4, 1), sink=0.15, bevel=0.25)
    with s.child("HandL", wrist), s.at(*wrist):
        s.pod(1.2, 1.2, 1.2, "dark", n=8, rings=4, bevel=0)
        with s.at(0, -2.4, -0.6):
            s.box(4.4, 3.6, 1.3, "grey", top=(0.95, 0.95, 0, 0), bevel=0.4, foot=True)
        for x, y in ((1.9, -1.5), (1.9, -3.3), (-1.9, -2.4)):
            with s.at(x, y, 0.0, roll=-8 if x > 0 else 8):
                s.box(1.1, 1.4, 2.8, "grey", top=(0.8, 0.8, 0, 0), bevel=0.28)

    # The right arm is the rifle from the elbow on.
    with s.child("ArmR", (-5.8, 0.6, 23.0)):
        with s.at(-6.2, 0.6, 22.8):
            s.pod(2.0, 2.0, 2.0, "grey", n=10, rings=5, bevel=0)
        with s.at(-6.8, 0.6, 23.2, roll=-24):
            s.pod(2.7, 2.9, 2.3, "accent", n=12, rings=4, square=0.25, low=-12, bevel=0.45)
        s.bar((-6.6, 0.8, 22.4), (-8.0, 3.0, 18.4), 1.8, 1.8, "dark", up=(0, -1, 0), sink=0.9, bevel=0.35)
    with s.child("ForearmR", elbow), s.at(*elbow):
        with s.at(-2.3, roll=90):
            s.prism(12, 1.8, 4.6, "steel", bevel=0.35, foot=True)
        with s.at(-1.7), s.frame(*SIDE):
            s.extrude([(5.2, -1.6), (5.2, 0.6), (1.6, 2.2), (-7.4, 2.2), (-8.6, 1.3), (-8.6, -1.4), (2.0, -1.8)], 3.4, "hull",
                      bevel=0.6, foot=True, inset=[(lambda f: abs(f.normal.z) > 0.9, 0.9, -0.35, "grey")])
        with s.at(0, -3.6, 1.9):
            s.box(1.6, 7.0, 0.8, "dark", bevel=0.2)
        with s.at(0, -2.0, 3.7), s.frame(*FRONT):  # its sight
            s.lathe([(0.9, 0), (1.15, 0.4), (1.15, 3.6), (0.9, 4.0)], 10, "dark", bevel=0)
            with s.at(z=3.8):
                s.prism(8, 0.75, 0.4, "light", bevel=0)
        with s.at(0, -3.8, 2.4):
            s.box(1.1, 1.8, 0.8, "dark", bevel=0)
        with s.at(-1.7, -4.4, -3.2, roll=90):  # the drum
            s.lathe([(2.5, 0), (3.1, 0.5), (3.1, 2.9), (2.5, 3.4)], 14, "dark", bevel=0)
            with s.at(z=-0.15):
                s.ring(14, 1.3, 2.2, 0.5, "accent", bevel=0)
                s.prism(6, 0.8, 0.5, "steel", bevel=0)
        with s.at(0, -8.2, 0), s.frame(*FRONT):
            s.prism(10, 1.3, 5.4, "dark", bevel=0)
            for z in (0.0, 2.1, 4.2):
                with s.at(z=z):
                    s.prism(10, 1.7, 1.3, "grey", bevel=0.2, foot=True)
            s.prism(8, 0.9, 11.4, "steel", bevel=0)
            with s.at(z=10.0):
                s.prism(8, 1.1, 3.6, "dark", bevel=0)
                for z in (0.0, 2.0):
                    with s.at(z=z):
                        s.prism(8, 1.65, 1.4, "dark", bevel=0.22, foot=True)
                with s.at(z=3.5):
                    s.prism(8, 0.75, 0.3, "light", bevel=0)

    # Long thin legs in big boots.
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Thigh{side}", (3.0 * m, 0.6, 16.6)), s.at(scale=(m, 1, 1)):
            with s.at(2.0, 0.6, 16.6, roll=90):
                s.prism(12, 1.7, 2.3, "grey", bevel=0.35, foot=True)
            s.bar((3.4, 0.3, 16.0), (4.6, -1.2, 10.8), 1.6, 1.7, "dark", up=(0, -1, 0), sink=0.85, bevel=0.35)
        with s.child(f"Shin{side}", (4.6 * m, -1.2, 10.4)), s.at(scale=(m, 1, 1)):
            with s.at(3.4, -1.2, 10.4, roll=90):
                s.prism(12, 1.3, 2.4, "steel", bevel=0.3, foot=True)
            with s.at(4.6, -1.9, 10.4, pitch=8):
                s.pod(1.45, 1.1, 1.9, "hull", n=8, rings=5, square=0.3, bevel=0)
            s.bar((4.6, -0.9, 10.0), (5.2, 0.8, 4.4), 1.4, 1.5, "steel", up=(0, -1, 0), sink=0.75, bevel=0.3)
        with s.child(f"Foot{side}", (5.2 * m, 0.8, 4.2)), s.at(scale=(m, 1, 1)):
            with s.at(5.4, -1.2, 0):
                sole = [egg(3.3, 5.1, 1, 2 * math.pi * (i + 0.5) / 12, 0, 0.4)[:2] for i in range(12)]
                s.extrude(sole, 1.5, "rubber", top=0.95, bevel=0.3, sharp=50, curved=True)
            with s.at(5.4, -2.7, 1.1):
                s.pod(2.95, 3.3, 3.2, "hull", n=12, rings=3, square=0.35, low=0, bevel=0)
                s.plate(3.2, 3.6, 3.4, 0.8, "accent", across=(-150, -30), up=(4, 48), n=5, rings=2, square=0.35, bevel=0.25)
            with s.at(5.4, 1.3, 1.1):
                s.pod(2.6, 2.4, 4.2, "hull", n=12, rings=3, square=0.45, low=0, high=62, bevel=0.35)
            with s.at(5.3, 0.9, 4.1):
                s.lathe([(1.8, 0), (2.15, 0.3), (2.15, 1.0), (1.6, 1.4)], 10, "dark", bevel=0)

    parents = {"Chest": "Hips", "Neck": "Chest", "Neck2": "Neck", "Head": "Neck2", "Eye": "Head", "LidT": "Head", "LidB": "Head",
               "Whip": "Chest", "Whip2": "Whip", "ArmL": "Chest", "ArmR": "Chest", "ForearmL": "ArmL", "ForearmR": "ArmR", "HandL": "ForearmL",
               "ThighL": "Hips", "ThighR": "Hips", "ShinL": "ThighL", "ShinR": "ThighR", "FootL": "ShinL", "FootR": "ShinR"}

    elbow, head = Vector(elbow), Vector(head)
    under = elbow + Vector((0, -11.4 + 2.4, -2.3))   # where the wrist goes to hold the barrel

    def clips(bones):
        b = Rifleman(bones, rest=(9, -7, 14), knees=(0.1, -1.0, 0.0), elbows=(0.9, 0.5, -0.6), crouch=1.4, lean=6, stride=10.5, lift=4.2,
                     duty=0.6, bob=0.7, sway=0.8, twist=5, walk_lean=5, toe=7.0, heel=3.0, hop=8)

        def eyes(p, top=0.0, low=0.0, slant=0.0, look=(0.0, 0.0), wide=1.0):
            """Lids: degrees closed from relaxed. look: where the iris points inside them (yaw, pitch). wide: its size."""
            p.turn("LidT", pitch=top, roll=slant)
            p.turn("LidB", pitch=-low, roll=slant * 0.5)
            p.turn("Eye", yaw=look[0], pitch=look[1])
            out = math.sqrt(4.5 ** 2 - (2.6 * wide) ** 2) / math.sqrt(4.5 ** 2 - 2.6 ** 2)
            p.grow("Eye", wide, out, wide)

        def blink(t, at, length=0.09):
            return hump(t, at, at + length)

        def stand(p, t):
            """At the ready: side on, rifle low across the front, its left hand under the barrel."""
            p.aim, p.grip, p.gaze, p.head_at = [16.0, 14.0, 0.0], under, [2.0, 0.0, 0.0], head + Vector((0, -0.8, -1.2))
            p.move("Hips", z=-b.crouch)
            p.turn("Chest", pitch=b.lean, yaw=-26)
            eyes(p, 8, 6, -5)
            b.foot(p, "L", x=0.2, y=-2.4, yaw=8)
            b.foot(p, "R", x=-0.2, y=2.6, yaw=-26)

        def posed(fn):
            def go(p, t):
                stand(p, t)
                fn(p, t)
                b.settle(p)
            return go

        def idle(p, t):
            breath = wave(t, 2)
            p.move("Hips", x=0.5 * wave(t), z=-0.2 * breath)
            p.turn("Chest", pitch=1.0 * breath)

        def walk(p, t):
            for side, off in (("L", 0.0), ("R", 0.5)):
                y, z, pitch = step(t + off, b.stride, b.lift, b.duty, toe=b.toe, heel=b.heel)
                b.foot(p, side, y=y, z=z, pitch=pitch)
            p.move("Hips", z=-0.7 * math.cos(4 * math.pi * (t - 0.04)))

        def still(p, t):
            pass

        made = dict(idle=(2.8, idle), walk=(0.5, walk), attack=(0.85, still), held=(0.7, still), fly=(0.5, still), hit=(0.4, still),
                    die=(1.1, still), rise=(0.7, still), taunt=(1.5, still), cheer=(0.8, still))
        return {k: (seconds, posed(fn)) for k, (seconds, fn) in made.items()}

    return s, parents, clips, dict(texture=512, ao=6.0, roughness=0.4, metallic=0.25)


ROBOTS = {"Scrapper": scrapper, "Gunbot": gunbot}
