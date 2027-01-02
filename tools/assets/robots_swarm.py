"""The small fast robots: Scrapper, Gunbot, Crawler, Drone. (Each function returns shape, parents, clips and look: see rig_kit.py.)"""
import math
from contextlib import contextmanager

from model_kit import FRONT, SIDE, Shape, egg, facing
from rig_kit import FPS, LOOPS, Biped, Pose, hump, jolt, smooth, sprint, step, track, turned, wave
from mathutils import Matrix, Vector

# A ball's front, top and sides as a pod's 0, 90 and poles: shells made in it are eyelids, hinged at the two sides.
LID = ((0, -1, 0), (0, 0, 1), (-1, 0, 0))


# MARK: Parts they share

def limb(s, a, b, start, end, paint, front=(0, -1, 0), **kw):
    """A tapered box from a to b: start and end are its (width, depth) there, the depth along front."""
    a, b = Vector(a), Vector(b)
    z = (b - a).normalized()
    x = Vector(front).cross(z).normalized()
    w, d = start
    with s.at(*a), s.frame(x, z.cross(x), z):
        s.extrude([(-w / 2, -d / 2), (w / 2, -d / 2), (w / 2, d / 2), (-w / 2, d / 2)], (b - a).length, paint,
                  top=(end[0] / w, end[1] / d, 0, 0), **({"foot": True} | kw))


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


def horn(s, points, radii, paint, sides=6, smooth=3):
    """A tube through points that is as thick as radii says at each: claws, prongs, feelers, thorns."""
    p, r = [Vector(q) for q in points], list(radii)
    p, r, path = [2 * p[0] - p[1]] + p + [2 * p[-1] - p[-2]], r[:1] + r + r[-1:], []
    for i in range(1, len(p) - 2):
        a, b, c, d = p[i - 1:i + 3]
        for k in range(smooth):
            t = k / smooth
            path.append((0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3),
                         r[i] + (r[i + 1] - r[i]) * t))
    path.append((p[-2], r[-1]))
    verts, side = [], None
    for i, (q, w) in enumerate(path):
        along = (path[min(i + 1, len(path) - 1)][0] - path[max(i - 1, 0)][0]).normalized()
        side = along.orthogonal() if side is None else side - along * side.dot(along)
        side = side.normalized()
        up = along.cross(side)
        verts += [q + (side * math.cos(2 * math.pi * k / sides) + up * math.sin(2 * math.pi * k / sides)) * w for k in range(sides)]
    faces = [tuple(range(sides))[::-1], tuple(range(len(verts) - sides, len(verts)))]
    faces += [(i * sides + k, i * sides + (k + 1) % sides, (i + 1) * sides + (k + 1) % sides, (i + 1) * sides + k)
              for i in range(len(path) - 1) for k in range(sides)]
    s.solid(verts, faces, paint, bevel=0, curved=True)


# MARK: Motion they share

def face(p, bone, turn, k=1.0):
    """Turns a bone to a rotation in model space, k of the way from where it is. For after p.solve()."""
    above, now, at = p.world(p.bones.parent[bone]), p.world(bone), p.bones.pivot[bone]
    q = now.to_quaternion().slerp(turn.to_quaternion(), k)
    p.fixed[bone] = above.inverted() @ Matrix.Translation(now @ at) @ q.to_matrix().to_4x4() @ Matrix.Translation(-at)


def trail(bones, clips, chains, damp=0.25):
    """Follow-through: antennas and tails swing behind whatever carries them, as damped springs would. chains: (bone, the point
    at its end, how fast it rings (radians a second), how far it bends (degrees)), nearest the body first."""
    made = {}
    for clip, (seconds, fn) in clips.items():
        n, loops, kept = max(2, round(seconds * FPS)), clip in LOOPS, {}
        poses = []
        for i in range(n + 1):
            p = Pose(bones)
            fn(p, i / n)
            poses.append(p.solve())
        for bone, end, swing, most in chains:
            root = [p.spot(bone) for p in poses]
            rest = [p.spot(bone, end) for p in poses]
            x, v, dt = rest[0].copy(), Vector(), 1 / FPS / 8
            tips = [x.copy()] * (n + 1)
            for i in list(range(n)) * (4 if loops else 1):
                speed = (rest[i + 1] - rest[i]) * FPS
                calm = damp + (1 - damp) * smooth((i / n - 0.7) / 0.15) if clip == "die" else damp  # the dead lie still
                for k in range(8):
                    v += (swing ** 2 * (rest[i].lerp(rest[i + 1], (k + 1) / 8) - x) + 2 * calm * swing * (speed - v)) * dt
                    x += v * dt
                    x.z = max(x.z, 1.0)
                tips[i + 1] = x.copy()
            if loops:
                tips[0] = tips[n]
            kept[bone] = []
            for i, p in enumerate(poses):
                fade = 1.0 if loops or clip == "die" else 1 - smooth((i / n - 0.75) / 0.25)
                bent = (rest[i] - root[i]).rotation_difference(tips[i] - root[i])
                axis, angle = bent.to_axis_angle()
                bent = Matrix.Rotation(min(angle, math.radians(most)) * fade, 3, axis)
                above = p.world(bones.parent[bone]).to_quaternion().to_matrix()
                e = (above.inverted() @ bent @ p.world(bone).to_quaternion().to_matrix()).to_euler("YXZ")
                p.angles[bone] = [math.degrees(q) for q in (e.x, e.y, e.z)]
                kept[bone].append(list(p.angles[bone]))

        def trailing(p, t, fn=fn, n=n, kept=kept):
            fn(p, t)
            for bone, angles in kept.items():
                p.angles[bone] = list(angles[round(t * n)])
        made[clip] = (seconds, trailing)
    return made


# MARK: Scrapper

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
                       cheer=(0.7, spun(b.cheer, 1, lambda t: 12 + 12 * wave(t, 2))),
                       kick=(0.42, spun(b.punt, 2, lambda t: 26 * hump(t, 0, 0.6))))

    return s, parents, clips, dict(texture=512, ao=7.0, roughness=0.4, metallic=0.25)


# MARK: Gunbot

class Rifleman(Biped):
    """A Biped whose right forearm is its rifle, with one eye on a long neck. A clip says what it wants on the pose, and settle()
    makes it so once everything else is posed:
      aim        where the barrel points, (pitch, yaw, roll) in model space
      grip, hold a point on the rifle the left hand holds, and how firmly (0 lets go)
      head, gaze where the head is and looks, whatever the body does; poise 0 leaves the neck to its own angles
      lids, look the lids' edges (degrees above dead ahead, tilt), the iris (yaw, pitch) and its size"""

    LENS, IRIS = 4.5, 2.6

    def __init__(self, bones, lids, **kw):
        super().__init__(bones, hands={"L": (0, 0, 0), "R": (0, 0, 0)}, **kw)
        self.rest_lids = lids

    def foot(self, p, side, x=0.0, y=0.0, z=0.0, pitch=0.0, yaw=0.0, knee=None):
        p.feet[side] = (Vector((x, y, z)), pitch, yaw, knee or self.knees)

    def blink(self, p, k):
        p.lids[0] += (-5 - p.lids[0]) * k
        p.lids[1] += (-5 - p.lids[1]) * k

    def settle(self, p):
        q = p.world("ArmR").to_3x3().inverted() @ turned(p.aim[0], p.aim[2], p.aim[1]).to_3x3()
        a = q.to_euler("YXZ")
        p.turn("ForearmR", math.degrees(a.x), math.degrees(a.y), math.degrees(a.z))
        root = p.local("root")
        for side, (at, pitch, yaw, knee) in p.feet.items():
            m = 1 if side == "L" else -1
            p.reach(f"Thigh{side}", f"Shin{side}", f"Foot{side}", tuple(root @ (self.bones.pivot[f"Foot{side}"] + at)),
                    bend=root.to_3x3() @ Vector((knee[0] * m, knee[1], knee[2])))
        if p.hold > 0:
            p.reach("ArmL", "ForearmL", "HandL", ("ForearmR", tuple(p.grip)), bend=p.world("Chest").to_3x3() @ Vector(p.elbow), pull=p.hold)
        if p.poise > 0:
            p.reach("Neck", "Neck2", "Head", tuple(p.head), bend=(0, 1, 0.15), pull=p.poise)
        p.solve()
        p.goals.clear()
        for side, (at, pitch, yaw, knee) in p.feet.items():
            face(p, f"Foot{side}", root.to_3x3() @ turned(pitch, 0, yaw).to_3x3())
        if p.hold > 0:
            face(p, "HandL", p.world("ForearmR").to_3x3(), p.hold)
        if p.poise > 0:
            face(p, "Head", turned(p.gaze[0], p.gaze[2], p.gaze[1]).to_3x3(), p.poise)
        p.turn("LidT", pitch=self.rest_lids[0] - p.lids[0], roll=p.lids[2])
        p.turn("LidB", pitch=self.rest_lids[1] - p.lids[1], roll=p.lids[2] * 0.4)
        p.turn("Eye", yaw=p.look[0], pitch=p.look[1])
        w = max(p.wide, 0.02)  # the iris stays on the glass as it widens; at 0 it is a speck inside, and the light is out
        p.grow("Eye", w, math.sqrt(self.LENS ** 2 - (self.IRIS * w) ** 2) / math.sqrt(self.LENS ** 2 - self.IRIS ** 2) if w > 0.2 else w, w)


def gunbot():
    """The rifle bot: a heron in big boots. One camera eye with two eyelids on a desk-lamp neck, and a drum-fed rifle for a forearm."""
    s = Shape(21)
    eye, head = (0, -4.8, 38.2), (0, -0.4, 35.1)
    neck, bow = (0, 1.6, 25.6), (0, 5.6, 30.2)
    elbow, wrist = (-8.0, 3.0, 19.0), (7.4, -5.4, 14.0)

    with s.child("Hips", (0, 0.6, 18.0)):
        with s.at(0, 0.6, 15.5):
            s.box(4.2, 3.8, 3.8, "dark", top=(1.15, 1, 0, 0), bevel=0.6, foot=True)
        with s.at(0, -1.3, 14.4, pitch=-8):
            s.box(2.8, 1.3, 4.3, "grey", top=(1.35, 1, 0, 0), bevel=0.45, foot=True)
        with s.at(0, 0.6, 18.6):
            s.lathe([(1.7, 0), (2.1, 0.45), (1.7, 0.9), (2.1, 1.35), (1.7, 1.8)], 10, "rubber", bevel=0)

    with s.child("Chest", (0, 0.6, 19.6)):
        # A wedge with a prow, wide at the shoulders.
        with s.at(0, 0.6, 19.6):
            s.extrude([(-2.3, 1.6), (-2.3, -0.8), (0, -2.5), (2.3, -0.8), (2.3, 1.6)], 5.8, "hull", top=(2.1, 1.7, 0, 0),
                      bevel=0.8, segments=2, foot=True)
        with s.at(0, 0.6, 24.1):
            s.extrude([(-5.1, 2.9), (-5.1, -1.6), (0, -4.7), (5.1, -1.6), (5.1, 2.9)], 1.8, "accent", top=(0.84, 0.84, 0, 0), bevel=0.5, foot=True)
        s.bar((0, -2.2, 20.6), (0, -3.3, 23.5), 1.9, 1.2, "dark", up=(0, -1, 0.3), sink=0.45, bevel=0.35)
        s.bar((0, -2.4, 21.1), (0, -3.2, 23.1), 0.8, 1.2, "light", up=(0, -1, 0.3), sink=0.25, bevel=0)
        with s.at(0, 1.6, 25.4):
            s.lathe([(2.6, 0), (2.6, 0.7), (1.9, 1.2)], 12, "dark", bevel=0)
        for m in (1, -1):
            with s.at(3.8 * m, 0.6, 23.2, roll=90 * m):
                s.prism(10, 1.7, 1.8, "dark", bevel=0)
        # The battery on its back, with its charge showing.
        with s.at(0, 3.0, 20.2):
            s.box(3.2, 2.6, 4.6, "dark", bevel=0.4, foot=True)
        with s.at(0, 5.4, 18.2):
            s.lathe([(1.7, 0), (2.5, 0.7), (2.5, 2.2), (2.1, 2.3)], 12, "grey", bevel=0)
            with s.at(z=1.6):
                s.prism(12, 2.25, 4.6, "accent", bevel=0)
            with s.at(z=5.6):
                s.lathe([(2.1, 0), (2.5, 0.1), (2.5, 1.5), (1.7, 2.2), (1.0, 2.3), (1.0, 3.0)], 12, "grey", bevel=0)
            with s.at(0, 1.9, 2.5):
                s.box(2.3, 0.9, 3.0, "dark", bevel=0.2, foot=True)
                for k in range(3):
                    with s.at(0, 0.3, 0.4 + 0.8 * k):
                        s.box(1.6, 0.6, 0.5, "light", bevel=0)
        with s.at(-3.4, 2.4, 25.2):
            s.prism(8, 1.0, 1.0, "dark", top=0.8, bevel=0)

    with s.child("Whip", (-3.4, 2.4, 26.0)):
        with s.at(-3.4, 2.4, 26.0, pitch=-12, roll=-4):
            s.lathe([(0.6, 0), (0.85, 0.5), (0.6, 1.0), (0.85, 1.5), (0.6, 2.0)], 8, "steel", bevel=0)
            s.prism(6, 0.42, 9.4, "dark", bevel=0)
    with s.child("Whip2", (-4.05, 4.3, 35.0)):
        with s.at(-4.05, 4.3, 35.0, pitch=-17, roll=-6):
            s.prism(6, 0.42, 8.4, "dark", top=0.8, bevel=0, foot=True)
            with s.at(z=8.8):
                s.pod(1.0, 1.0, 1.0, "light", n=8, rings=4, bevel=0)

    # The neck: two arms of a desk lamp, with a cable along the lower one.
    with s.child("Neck", neck):
        with s.at(-1.6, *neck[1:], roll=90):
            s.prism(12, 1.3, 3.2, "steel", bevel=0.3, foot=True)
        s.bar(neck, bow, 1.7, 1.5, "grey", up=(0, -1, 0.5), sink=0.75, bevel=0.4)
        s.tube([(0, 0.6, 25.6), (0, 1.6, 28.4), (0, 4.9, 30.6)], 0.5, "copper", sides=5, smooth=3)
    with s.child("Neck2", bow):
        with s.at(-1.7, *bow[1:], roll=90):
            s.prism(12, 1.4, 3.4, "steel", bevel=0.3, foot=True)
        s.bar(bow, head, 1.7, 1.5, "grey", up=(0, 1, 0.5), sink=0.75, bevel=0.4)

    with s.child("Head", head):
        with s.at(-1.6, *head[1:], roll=90):
            s.prism(10, 1.4, 3.2, "steel", bevel=0, foot=True)
        with s.at(*eye):
            with s.frame(*FRONT):
                s.lathe([(3.0, -5.6), (3.9, -4.6), (4.6, -2.8), (4.8, -1.0)], 16, "hull", bevel=0.35)
                with s.at(z=-1.4):
                    s.prism(16, 4.85, 2.7, "grey", bevel=0.3, foot=True)
                with s.at(z=-7.4):
                    s.prism(12, 2.3, 2.4, "dark", bevel=0.4, foot=True)
                    with s.at(z=-0.25):
                        s.prism(8, 1.1, 0.5, "light", bevel=0)
                s.pod(4.5, 4.5, 4.5, "glass", n=18, rings=5, low=12, bevel=0)
            for m in (1, -1):
                with s.at(4.4 * m, roll=90 * m):
                    s.prism(12, 1.9, 1.9, "grey", bevel=0.35)
                    with s.at(z=1.5):
                        s.prism(12, 1.3, 0.85, "accent", bevel=0.25)
            s.tube([(0, 6.8, -1.0), (0, 8.2, -2.4), (0, 7.2, -4.2), (0, 5.0, -4.2)], 0.5, "copper", sides=5, smooth=2)
    with s.child("Eye", eye), s.at(*eye):
        iris(s, 4.5, 24, 43, n=18)
        iris(s, 4.5, 0, 13, n=12)
    with s.child("LidT", eye), s.at(*eye):
        lid(s, 5.9, 0.95, "hull", 28, 116, half=68, n=7, rings=8)
        lid(s, 6.25, 0.8, "accent", 48, 68, half=32, n=2, rings=4)
    with s.child("LidB", eye), s.at(*eye):
        lid(s, 5.85, 0.95, "hull", -104, -38, half=68, n=5, rings=8)

    # The left arm: thin, with a mitt that fits under the barrel.
    with s.child("ArmL", (5.8, 0.6, 23.6)):
        with s.at(6.0, 0.6, 23.4):
            s.pod(1.8, 1.8, 1.8, "grey", n=8, rings=4, bevel=0)
        with s.at(6.9, 0.6, 23.6, roll=26):
            s.pod(2.2, 2.6, 1.9, "hull", n=12, rings=4, square=0.25, low=-12, bevel=0.45)
        limb(s, (6.4, 0.8, 23.0), (8.6, 2.4, 17.0), (1.8, 1.8), (1.5, 1.5), "dark", bevel=0.35)
    with s.child("ForearmL", (8.6, 2.4, 17.0)):
        with s.at(7.3, 2.4, 17.0, roll=90):
            s.prism(10, 1.4, 2.6, "steel", bevel=0.3, foot=True)
        limb(s, (8.5, 1.7, 16.7), (7.6, -4.3, 14.4), (1.9, 2.0), (2.6, 2.8), "hull", front=(0, 0.4, 1), bevel=0.6, segments=2)
        s.bar((8.3, -0.4, 17.0), (7.8, -3.4, 16.0), 1.3, 0.8, "accent", up=(0, 0.4, 1), sink=0.15, bevel=0.25)
    with s.child("HandL", wrist), s.at(*wrist):
        s.pod(1.2, 1.2, 1.2, "steel", n=8, rings=4, bevel=0)
        with s.at(-2.6, -0.9, -0.1):
            s.box(4.9, 3.6, 1.3, "dark", top=(0.95, 0.95, 0, 0), bevel=0.4, foot=True)
        for x, y in ((-4.9, 0.0), (-4.9, -1.8), (-0.3, -0.9)):
            with s.at(x, y, 0.5, roll=-8 if x > -2 else 8):
                s.box(1.1, 1.4, 3.1, "dark", top=(0.8, 0.8, 0, 0), bevel=0.28)

    # The right arm is the rifle from the elbow on.
    with s.child("ArmR", (-5.8, 0.6, 23.6)):
        with s.at(-6.0, 0.6, 23.4):
            s.pod(1.9, 1.9, 1.9, "grey", n=8, rings=4, bevel=0)
        with s.at(-7.0, 0.6, 23.6, roll=-26):
            s.pod(2.6, 2.9, 2.2, "accent", n=12, rings=4, square=0.25, low=-12, bevel=0.45)
        limb(s, (-6.4, 0.8, 23.0), (-8.0, 3.0, 19.0), (1.9, 1.9), (1.8, 1.8), "dark", bevel=0.35)
    with s.child("ForearmR", elbow), s.at(*elbow):
        with s.at(-2.5, roll=90):
            s.prism(12, 1.8, 5.0, "steel", bevel=0.35, foot=True)
        with s.at(-1.9), s.frame(*SIDE):
            s.extrude([(5.4, -1.7), (5.4, 0.5), (1.6, 2.3), (-7.2, 2.3), (-8.6, 1.4), (-8.6, -1.5), (2.0, -1.9)], 3.8, "hull",
                      bevel=0.65, foot=True, inset=[(lambda f: abs(f.normal.z) > 0.9, 0.95, -0.35, "grey")])
        with s.at(0, -3.4, 2.0):
            s.box(1.7, 7.0, 0.8, "dark", bevel=0.2)
        with s.at(0, -1.4, 3.9), s.frame(*FRONT):  # its sight
            s.lathe([(0.9, 0), (1.25, 0.4), (1.25, 4.2), (0.9, 4.6)], 10, "dark", bevel=0)
        with s.at(0, -3.7, 2.5):
            s.box(1.2, 1.9, 0.9, "dark", bevel=0)
        with s.at(0, -6.2, -3.5), s.frame(*FRONT):  # the drum, facing whoever it points at
            s.lathe([(2.6, 0), (3.2, 0.5), (3.2, 2.7), (2.7, 3.2)], 12, "dark", bevel=0)
            with s.at(z=3.0):
                s.ring(12, 1.45, 2.4, 0.55, "accent", bevel=0)
                s.prism(6, 0.95, 0.7, "steel", bevel=0)
        with s.at(0, -8.3, 0), s.frame(*FRONT):
            with s.at(z=0.2):
                s.prism(8, 1.75, 4.9, "dark", turn=22.5, bevel=0)
            for z in (0.0, 3.1):
                with s.at(z=z):
                    s.prism(8, 2.1, 2.3, "hull", turn=22.5, bevel=0.35, foot=True)
            s.prism(8, 1.15, 11.6, "steel", bevel=0)
            with s.at(z=10.4):
                with s.at(z=0.2):
                    s.prism(8, 1.5, 4.2, "dark", turn=22.5, bevel=0)
                for z, h in ((0.0, 1.5), (2.4, 1.9)):
                    with s.at(z=z):
                        s.prism(8, 2.15, h, "steel", turn=22.5, bevel=0.35, foot=True)
                with s.at(z=4.3):
                    s.prism(8, 0.9, 0.3, "light", bevel=0)

    # Long legs, light where they flare into big boots.
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Thigh{side}", (3.0 * m, 0.6, 17.2)), s.at(scale=(m, 1, 1)):
            with s.at(2.0, 0.6, 17.2, roll=90):
                s.prism(12, 1.75, 2.4, "steel", bevel=0.35, foot=True)
            limb(s, (3.2, 0.4, 16.8), (4.4, -1.2, 11.0), (2.1, 2.2), (1.7, 1.8), "grey", bevel=0.4)
        with s.child(f"Shin{side}", (4.4 * m, -1.2, 10.8)), s.at(scale=(m, 1, 1)):
            with s.at(3.0, -1.2, 10.8, roll=90):
                s.prism(12, 1.5, 2.8, "dark", bevel=0.35, foot=True)
            limb(s, (4.4, -1.2, 10.4), (5.0, 0.7, 4.6), (1.8, 2.0), (2.7, 2.6), "hull", bevel=0.45)
            s.tube([(4.6, 0.2, 10.4), (5.0, 2.6, 5.0)], 0.5, "steel", sides=6)
        with s.child(f"Foot{side}", (5.0 * m, 0.8, 4.2)), s.at(scale=(m, 1, 1)):
            with s.at(5.2, -1.3, 0):
                sole = [egg(3.4, 5.3, 1, 2 * math.pi * (i + 0.5) / 12, 0, 0.4)[:2] for i in range(12)]
                s.extrude(sole, 1.5, "rubber", top=0.96, bevel=0.3, sharp=50, curved=True)
            with s.at(5.2, -1.4, 1.2):
                s.pod(2.95, 4.75, 3.2, "hull", n=12, rings=3, square=0.4, low=0, bevel=0)
                s.plate(3.2, 5.05, 3.45, 0.85, "accent", across=(-145, -35), up=(1, 48), n=5, rings=2, square=0.4, bevel=0.28)
            with s.at(5.1, 0.8, 2.6):
                s.lathe([(2.2, 0), (2.2, 1.7), (1.9, 1.9)], 10, "hull", bevel=0)
                with s.at(z=1.5):
                    s.lathe([(2.0, 0), (2.7, 0.3), (2.7, 1.0), (1.9, 1.5)], 10, "dark", bevel=0)

    parents = {"Chest": "Hips", "Neck": "Chest", "Neck2": "Neck", "Head": "Neck2", "Eye": "Head", "LidT": "Head", "LidB": "Head",
               "Whip": "Chest", "Whip2": "Whip", "ArmL": "Chest", "ArmR": "Chest", "ForearmL": "ArmL", "ForearmR": "ArmR", "HandL": "ForearmL",
               "ThighL": "Hips", "ThighR": "Hips", "ShinL": "ThighL", "ShinR": "ThighR", "FootL": "ShinL", "FootR": "ShinR"}

    under = Vector(elbow) + Vector((2.6, -10.9, -3.3))   # where its wrist goes to hold the barrel
    perch = Vector(head) + Vector((0, -0.8, -0.5))

    def clips(bones):
        b = Rifleman(bones, lids=(28, -38), knees=(0.1, -1.0, 0.0), crouch=1.5, lean=7, stride=10.8, lift=4.6, duty=0.6, bob=0.75, sway=0.7,
                     twist=5, toe=6.6, heel=3.2, hop=8)

        def stand(p, t):
            """At the ready: rifle low across its front, left hand under the barrel, one lid lower than it should be."""
            p.aim, p.grip, p.hold, p.elbow = [5.0, 22.0, 0.0], under, 1.0, (0.7, 0.5, -0.8)
            p.head, p.gaze, p.poise = perch.copy(), [3.0, 0.0, 0.0], 1.0
            p.lids, p.look, p.wide, p.feet = [19.0, -30.0, -5.0], [0.0, 0.0], 1.0, {}
            p.move("Hips", z=-b.crouch)
            p.turn("Chest", pitch=b.lean, yaw=-14)
            p.turn("ArmR", pitch=-74, roll=6)
            b.foot(p, "L", x=0.2, y=-2.2, yaw=10)
            b.foot(p, "R", x=-0.2, y=3.6, yaw=-22)

        def aimed(p, k=1.0):
            """From the ready to the shoulder: side on, barrel dead ahead, its head down to the sight."""
            p.aim = [5.0 - 5.0 * k, 22.0 - 19.0 * k, 0.0]
            p.turn("Chest", yaw=-24 * k, pitch=-2 * k)
            p.turn("ArmR", roll=16 * k, pitch=6 * k)
            p.head += Vector((-2.2, -0.6, -1.2)) * k
            p.gaze[2] -= 9 * k
            p.lids[0] -= 6 * k
            p.lids[1] += 8 * k
            p.wide = 1 - 0.14 * k

        def loose(p, k=1.0):
            """Off the ground and off balance: everything lets go, and the eye is wide open."""
            p.feet, p.hold, p.poise = {}, 0.0, 0.0
            p.lids, p.wide = [46.0, -56.0, 0.0], 0.78

        def idle(p, t):
            """Never at ease: the eye darts, the head snaps after it, and its fingers drum on the barrel."""
            looks = ((0, 0), (0.10, 0), (0.14, 36, "back"), (0.34, 36), (0.385, -32, "back"), (0.60, -32), (0.645, 0, "back"), (1, 0))
            turn, ahead, late = track(t, *looks), track(t + 0.03, *looks), track(t - 0.035, *looks)
            squint = track(t, (0, 0), (0.44, 0), (0.48, 1, "out"), (0.57, 1), (0.60, 0), (0.70, 0), (0.75, 1, "out"), (0.90, 1), (0.945, 0), (1, 0))
            breath = wave(t, 2)
            p.move("Hips", x=0.55 * wave(t, 1, 0.1), z=-0.22 * breath)
            p.turn("Chest", pitch=0.9 * breath, yaw=0.22 * late, roll=-0.8 * wave(t, 1, 0.1))
            p.aim[0] += 0.9 * breath
            p.aim[1] += 0.12 * late
            p.head += Vector((0.035 * turn, 0, 0.3 * hump(t, 0.10, 0.3) - 0.5 * squint))
            p.gaze = [3 + 3 * squint, turn, 11 * track(t, (0.66, 0), (0.71, 1, "back"), (0.90, 1), (0.95, 0))]
            p.look = [0.55 * (ahead - turn) + 7 * (hump(t, 0.2, 0.23) - hump(t, 0.26, 0.3)), 0]
            p.lids[0] -= 9 * squint
            p.lids[1] += 14 * squint
            for at in (0.045, 0.352, 0.945):
                b.blink(p, hump(t, at, at + 0.045))
            p.grip = p.grip + Vector((0, 0, -0.9)) * sum(hump(t, at, at + 0.03) for at in (0.76, 0.795, 0.83))

        def walk(p, t):
            """Quick careful steps, toes down first. The body bobs; the head hangs back, then darts ahead of it, dead level."""
            for side, off in (("L", 0.0), ("R", 0.5)):
                y, z, pitch = step(t + off, b.stride, b.lift, b.duty, push=22, strike=5, toe=b.toe, heel=b.heel)
                b.foot(p, side, y=y, z=z, pitch=pitch)
            over = wave(t, 1, 0.02)
            p.move("Hips", x=b.sway * over, z=-b.bob * math.cos(4 * math.pi * (t - 0.04)) - 0.3)
            p.turn("Hips", pitch=2, roll=2.2 * over, yaw=b.twist * math.cos(2 * math.pi * t))
            p.turn("Chest", pitch=2.5, roll=-3 * over, yaw=-1.6 * b.twist * math.cos(2 * math.pi * t))
            p.aim[0] += 1.6 * math.cos(4 * math.pi * (t - 0.1))
            p.head += Vector((0, track((2 * t + 0.1) % 1, (0, -2.2), (0.6, 0.9, "linear"), (1, -2.2)), 0))
            p.gaze[0] = 2

        def run(p, t):
            """Long legs, flat out: the rifle up out of the way, and the head out in front, dead level."""
            for side, off in (("L", 0.0), ("R", 0.5)):
                y, z, pitch = sprint(t + off, 14.5, 11.5, toe=b.toe, heel=b.heel)
                b.foot(p, side, y=y, z=z, pitch=pitch)
            over, turn, beat = wave(t, 1, 0.07), math.cos(2 * math.pi * t), math.cos(4 * math.pi * (t - 0.18))
            p.move("Hips", x=0.5 * over, y=-1.0, z=-1.1 * beat - 1.0)
            p.turn("Hips", pitch=8, roll=2.5 * over, yaw=-5 * turn)
            p.turn("Chest", pitch=9, roll=-3 * over, yaw=12 + 11 * turn)
            p.aim = [-44 + 5 * math.cos(4 * math.pi * (t - 0.24)), 26 + 4 * turn, 0.0]
            p.head += Vector((0, -2.6 - 0.8 * math.cos(4 * math.pi * (t - 0.05)), 0.2))
            p.gaze = [4, 0, 2 * over]
            p.lids[0] -= 4

        def kick(p, t):
            """Through the ball as the clip starts, and on up. The eye follows it."""
            s = t * 0.42
            up = track(s, (0, 0.3), (0.09, 1, "out"), (0.16, 0.94), (0.31, 0.06), (0.42, 0))
            toes = 16 * hump(s, 0.0, 0.26)
            b.foot(p, "R", x=1.0 * up, y=3.6 * (1 - up) - 13.5 * up, z=10.5 * max(0.0, (up - 0.25) / 0.75), pitch=-36 * up, yaw=-22 * (1 - up))
            b.foot(p, "L", y=-2.2 + 2.6 * up, z=b.toe * math.sin(math.radians(toes)), pitch=toes, yaw=10)
            p.move("Hips", x=0.8 * up, y=1.0 * up, z=0.8 * up)
            p.turn("Hips", pitch=-9 * up, yaw=14 * up)
            p.turn("Chest", pitch=-6 * up, yaw=-16 * up)
            p.aim[0] -= 26 * up
            p.aim[1] += 10 * up
            p.head += Vector((0, 1.0, 0.8)) * up
            p.gaze[0] -= 5 * up
            p.wide = 1 - 0.1 * up

        def attack(p, t):
            """The shot leaves as the clip starts: the kick runs up the arm into the neck, then it takes aim again."""
            def kick(t):
                return track(t, (0, 0), (0.05, 1, "out"), (0.12, 0.75), (0.34, -0.1), (0.5, 0))
            aimed(p)
            k, late = kick(t), kick(t - 0.04)
            again = hump(t, 0.5, 0.64) - 0.5 * hump(t, 0.64, 0.78)
            p.aim[0] -= 15 * k - 1.5 * again
            p.aim[1] += 3 * k + 2.5 * again
            p.turn("ArmR", pitch=20 * k)
            p.turn("Chest", pitch=-9 * late, yaw=-6 * k)
            p.move("Hips", y=1.1 * late, z=-0.5 * late)
            p.head += Vector((0, 2.6 * late, 0.5 * late)) + Vector((0.3, 0, -0.3)) * again
            p.gaze[0] -= 9 * late
            p.gaze[1] += 3 * again
            p.lids[0] += 6 * hump(t, 0.1, 0.45)
            b.blink(p, hump(t, 0.0, 0.13))
            p.wide += 0.16 * hump(t, 0.12, 0.5)

        def held(p, t):
            loose(p)
            p.turn("Hips", pitch=-4 + 4 * wave(t), roll=6 * wave(t, 1, 0.25))
            p.turn("Chest", pitch=-10 + 4 * wave(t, 1, 0.1), roll=-9 * wave(t, 1, 0.2), yaw=12)
            p.turn("Neck", pitch=6 * wave(t, 1, 0.3), roll=8 * wave(t, 1, 0.35))
            p.turn("Neck2", pitch=8 * wave(t, 1, 0.15))
            p.turn("Head", pitch=8 + 6 * wave(t, 2), yaw=30 * wave(t, 1, 0.05), roll=8 * wave(t, 1, 0.4))
            p.look = [12 * wave(t, 2, 0.2), 14]
            for side, m, off in (("L", 1, 0.0), ("R", -1, 0.5)):
                p.turn(f"Thigh{side}", pitch=-24 + 32 * wave(t, 1, off), roll=-6 * m)
                p.turn(f"Shin{side}", pitch=36 + 26 * wave(t, 1, off + 0.75))
                p.turn(f"Foot{side}", pitch=18 + 14 * wave(t, 1, off))
            p.turn("ArmL", pitch=-20 + 16 * wave(t, 2), roll=-88 - 18 * wave(t, 1, 0.3))
            p.turn("ForearmL", roll=-50 - 24 * wave(t, 2, 0.1))
            p.turn("ArmR", pitch=20, roll=34 + 10 * wave(t, 1, 0.6))
            p.aim = [24 + 12 * wave(t, 1, 0.55), -34 + 12 * wave(t, 1, 0.7), -10]

        def fly(p, t):
            loose(p)
            p.turn("Chest", pitch=-14 + 6 * wave(t), roll=6 * wave(t, 1, 0.3), yaw=14)
            p.turn("Neck", pitch=-14 + 16 * wave(t, 1, 0.2), roll=10 * wave(t, 1, 0.1))
            p.turn("Neck2", pitch=14 * wave(t, 1, 0.05))
            p.turn("Head", pitch=-8 + 10 * wave(t, 1, 0.9), roll=12 * wave(t, 1, 0.3))
            p.look = [16 * wave(t, 1), 10 * wave(t, 1, 0.25)]
            for side, m, off in (("L", 1, 0.0), ("R", -1, 0.5)):
                p.turn(f"Thigh{side}", pitch=4 + 30 * wave(t, 1, off), roll=-24 * m)
                p.turn(f"Shin{side}", pitch=30 + 18 * wave(t, 1, off + 0.8))
                p.turn(f"Foot{side}", pitch=20 + 12 * wave(t, 1, off + 0.6))
            p.turn("ArmL", pitch=-10 + 36 * wave(t), roll=-92 - 12 * wave(t, 2))
            p.turn("ForearmL", roll=-26 - 16 * wave(t, 2, 0.2))
            p.turn("ArmR", pitch=10 * wave(t, 1, 0.4), roll=60 + 10 * wave(t, 1, 0.2))
            p.aim = [-20 + 16 * wave(t, 1, 0.3), -58 + 14 * wave(t, 1, 0.1), 0]

        def hit(p, t):
            k = track(t, (0, 0), (0.12, 1, "snap"), (0.42, 0.7), (1, 0))
            late = track(t, (0, 0), (0.06, 0), (0.26, 1, "out"), (0.55, 0.5), (0.8, -0.12), (1, 0))
            p.move("Hips", y=2.0 * k, z=-1.4 * k)
            p.turn("Chest", pitch=-20 * k, yaw=-10 * k)
            p.aim[0] -= 22 * late
            p.aim[1] += 8 * k
            p.head += Vector((-0.8, 5.0, -0.6)) * late
            p.gaze = [3 - 30 * late, -8 * late, -8 * late]
            p.lids[0] += 24 * k
            p.lids[1] -= 18 * k
            p.wide = 1 - 0.2 * k
            b.blink(p, hump(t, 0.5, 0.72))

        def die(p, t):
            """The neck goes limp, the knees buckle, it kneels a moment, then tips over onto its gun arm and the eye goes out."""
            shot = track(t, (0, 0), (0.08, 1, "snap"), (0.22, 0))
            down = track(t, (0.05, 0), (0.32, 1, "in"))
            slump = track(t, (0.05, 0), (0.40, 1), (0.50, 0.88), (0.60, 1))
            tip = track(t, (0.44, 0), (0.72, 1, "in"), (0.79, 0.93, "out"), (0.86, 1, "in"))
            flop = track(t, (0.48, 0), (0.75, 1, "in"), (0.83, 0.7, "out"), (0.91, 1, "in"))
            p.hold, p.poise = 1 - smooth((t - 0.08) / 0.14), 1 - smooth(t / 0.2)
            p.move("Hips", y=1.6 * shot, z=-7.6 * down + 0.8 * hump(t, 0.32, 0.42))
            p.turn("Chest", pitch=-16 * shot + 13 * slump, yaw=9 * slump, roll=-5 * flop)
            for side, y in (("L", 7.4), ("R", 5.6)):
                at, pitch, yaw, _ = p.feet[side]
                p.feet[side] = (at.lerp(Vector((0, y, 2.6)), down), 72 * down, yaw * (1 - down), Vector((0.1, -1, 0)).lerp(Vector((0.1, -0.5, -1)), down))
            p.turn("Neck", pitch=58 * slump - 16 * flop, roll=-9 * flop)
            p.turn("Neck2", pitch=20 * slump - 22 * flop, roll=-7 * flop)
            p.turn("Head", pitch=14 * slump - 10 * flop, yaw=16 * flop)
            p.turn("ArmL", pitch=-22 * slump + 9 * wave(t, 2) * flop * (1 - flop), roll=-12 * slump + 34 * flop)
            p.turn("ForearmL", pitch=26 * slump)
            p.turn("HandL", yaw=60 * slump)
            p.turn("ArmR", pitch=24 * slump, roll=6 * slump - 22 * tip)
            p.aim = [5 + 17 * hump(t, 0.05, 0.75) - 5 * tip, 22 * (1 - slump) - 10 * slump, -90 * tip]
            # Over it goes, about its right knee.
            a, edge = math.radians(93 * tip), 5.4
            p.turn("root", roll=-93 * tip)
            p.move("root", x=-edge * (1 - math.cos(a)), z=edge * math.sin(a) - 1.5 * smooth(tip * 4))
            p.lids = [19 + 27 * shot - 21 * slump, -30 - 20 * shot + 6 * slump, -5 - 7 * slump]
            p.wide = track(t, (0, 1), (0.08, 0.7), (0.3, 1.0), (0.62, 0.95), (0.66, 0.3), (0.70, 0.9), (0.80, 0.8), (0.86, 0.0))

        def rise(p, t):
            """Lands in a crouch with its eye shut, shoots up onto its toes, and looks about."""
            k = track(t, (0, 1), (0.2, 1.05), (0.52, -0.34, "out"), (0.76, 0.08), (1, 0))
            up = max(0.0, -k)
            p.move("Hips", z=-7.2 * max(0.0, k) + 5.6 * up)
            p.turn("Chest", pitch=30 * k)
            for side in "LR":
                at, _, yaw, knee = p.feet[side]
                p.feet[side] = (at + Vector((0, 0, 7.6 * up)), 72 * up, yaw, knee)
            p.head += Vector((0, -2.0, -11.5)) * max(0.0, k) + Vector((0, 0.5, 9.0)) * up
            p.gaze[0] += 16 * k
            p.aim[0] += 4 * k
            p.lids[0] += 60 * up
            p.lids[1] -= 50 * up
            b.blink(p, 1 - track(t, (0.24, 0), (0.36, 1)))

        def taunt(p, t):
            """Left, right... and then it narrows its eye at you."""
            looks = ((0, 0), (0.05, -8), (0.11, 48, "back"), (0.27, 48), (0.34, -48, "back"), (0.5, -48), (0.57, 0, "back"), (1, 0))
            turn, ahead, late = track(t, *looks), track(t + 0.03, *looks), track(t - 0.04, *looks)
            tall = track(t, (0, 0), (0.1, 1, "back"), (0.5, 1), (0.6, 0), (1, 0))
            lean = track(t, (0.52, 0), (0.64, 1, "back"), (0.86, 1), (1, 0))
            slit = track(t, (0.58, 0), (0.74, 1), (0.88, 1), (0.95, 0))
            p.move("Hips", z=0.8 * tall - 1.0 * lean, y=-1.2 * lean)
            p.turn("Chest", yaw=0.3 * late * (1 - lean), pitch=-3 * tall + 9 * lean)
            p.head += Vector((0.05 * turn, 0.6 * tall - 5.0 * lean, 2.2 * tall - 1.8 * lean))
            p.gaze = [3 - 4 * tall + 5 * lean, turn, 10 * track(t, (0.66, 0), (0.76, 1), (0.88, 1), (0.97, 0))]
            p.look = [0.5 * (ahead - turn), 0]
            p.lids[0] += 20 * tall - 14 * slit
            p.lids[1] += -16 * tall + 21 * slit
            p.lids[2] -= 4 * slit
            p.wide = 1 + 0.08 * tall - 0.2 * slit
            p.aim[0] += 5 * tall - 20 * lean
            p.aim[1] += 10 * tall   # stood this tall, its left arm is a little short: the rifle comes to it
            p.turn("ArmR", pitch=5 * tall)
            b.blink(p, max(hump(t, 0.28, 0.335), hump(t, 0.93, 0.98)))

        def cheer(p, t):
            """Bouncing on its toes, rifle over its head, its lower lid up: as near as it gets to a smile."""
            air = hump(t, 0.3, 0.78)
            sink = track(t, (0, 0.5), (0.18, 1), (0.32, -0.3, "out"), (0.74, -0.2), (0.86, 0.9, "out"), (1, 0.5))
            p.hold = 0.0
            p.move("Hips", z=b.hop * air - 2.6 * max(0.0, sink) + 1.0)
            p.turn("Chest", pitch=8 * sink - 10, yaw=14 + 8 * wave(t))
            for side, m in (("L", 1), ("R", -1)):
                b.foot(p, side, y=1.5 * m * air, z=b.hop * air * 1.1 + 6.6 * math.sin(math.radians(24)) * smooth(air * 4), pitch=24 * smooth(air * 4) + 10 * air, yaw=12 * m)
            p.head += Vector((1.4 * wave(t), 1.0, b.hop * 0.9 * air - 2.4 * max(0.0, sink) + 1.0))
            p.gaze = [-10, 8 * wave(t), 12 * wave(t)]
            p.lids, p.wide = [40.0, -15.0, 0.0], 1.04
            pump = track(t, (0, 0), (0.18, -0.3), (0.42, 1, "out"), (0.66, 0.8), (0.9, 0), (1, 0))
            p.turn("ArmR", pitch=50, roll=78 + 14 * pump)
            p.aim = [-76 + 4 * wave(t), -34 + 8 * pump, 0]
            p.turn("ArmL", pitch=-14, roll=-112 - 34 * pump)
            p.turn("ForearmL", roll=-52 + 28 * pump)
            p.turn("HandL", yaw=70)

        def posed(fn):
            def go(p, t):
                stand(p, t)
                fn(p, t)
                b.settle(p)
            return go

        made = dict(idle=(2.8, idle), walk=(0.5, walk), attack=(0.85, attack), held=(0.7, held), fly=(0.5, fly), hit=(0.4, hit),
                    die=(1.1, die), rise=(0.7, rise), taunt=(1.5, taunt), cheer=(0.8, cheer), run=(0.4, run), kick=(0.42, kick))
        return trail(bones, {k: (seconds, posed(fn)) for k, (seconds, fn) in made.items()},
                     (("Whip", (-4.05, 4.3, 35.0), 42, 14), ("Whip2", (-5.0, 6.9, 43.2), 34, 22)))

    return s, parents, clips, dict(texture=512, ao=6.0, roughness=0.4, metallic=0.25, floating=("held", "fly"))


# MARK: Crawler

LEGS = {1: ((3.2, -3.4, 4.0), (6.2, -7.0, 9.0), (8.8, -10.2, 0.0)),   # hip, knee and claw on its left, front to back
        2: ((3.8, 0.8, 4.0), (8.2, 0.9, 9.6), (13.0, 1.0, 0.0)),
        3: ((3.3, 4.8, 4.0), (6.4, 8.2, 8.8), (9.4, 11.4, 0.0))}


def crawler():
    """The one that gets on your hand: a beetle no longer than a thumb joint, all claws and armour, with a taser for a mouth."""
    s = Shape(31)
    skull = (0, -7.8, 4.2)

    def shell(r, low, high, side=14, thick=0.9, paint="hull", n=12, rings=4, **kw):
        """A band of armour across its back round the current origin, from low to high degrees toward its head. r: half its
        width, height and length."""
        with s.frame(*FRONT):
            s.plate(*r, thick, paint, across=(side, 180 - side), up=(low, high), n=n, rings=rings, **kw)

    def gills(r, rows, reach):
        """Dark slots either side of its spine, reach: from and to in degrees round its back."""
        with s.frame(*FRONT):
            for low in rows:
                for a, b in (reach, (180 - reach[1], 180 - reach[0])):
                    s.plate(*r, 0.5, "rubber", across=(a, b), up=(low, low + 4.5), n=2, rings=1, bevel=0)

    def thorns(*spikes):
        for m in (1, -1):
            with s.at(scale=(m, 1, 1)):
                for a, b, r in spikes:
                    horn(s, [a, b], [r, 0.08], "steel", sides=5, smooth=1)

    with s.child("Body", (0, 0.6, 4.2)):
        with s.at(0, 0.8, 4.0):
            s.pod(3.4, 6.4, 2.4, "dark", n=12, rings=6, square=0.15, bevel=0)
        with s.at(0, -5.6, 4.3):
            s.pod(1.9, 1.9, 1.9, "dark", n=8, rings=4, bevel=0)
        for y in (-3.0, 3.8):  # ribs under its belly, and the plug it feeds through
            with s.at(0, y, 1.5):
                s.box(4.0, 1.5, 1.4, "grey", bevel=0.35, foot=True)
        with s.at(0, 0.5, 2.0, pitch=180):
            s.prism(10, 1.7, 0.8, "grey", bevel=0.25)
            s.prism(10, 1.0, 1.0, "light", bevel=0)
        with s.at(0, 1.8, 3.2):
            shell((5.7, 5.3, 4.6), -14, 28, rings=3)
            shell((5.95, 5.55, 4.8), -16, -6, side=17, paint="grey", rings=1, bevel=0)
            shell((6.0, 5.65, 4.9), -4, 22, side=79, thick=0.7, paint="accent", n=2, rings=2)
            gills((5.75, 5.35, 4.65), (2, 12), (40, 56))
        thorns(((5.2, 1.6, 4.6), (7.3, 3.4, 4.2), 0.6))
        for m in (1, -1):
            for hip, knee, _ in LEGS.values():
                out = Vector((knee[0] - hip[0], knee[1] - hip[1], 1.5)).normalized()
                with s.at(scale=(m, 1, 1)), s.at(*(Vector(hip) - out * 1.6)), s.frame(out.orthogonal().normalized(), out.cross(out.orthogonal().normalized()), out):
                    s.prism(8, 1.35, 2.2, "steel", bevel=0)
    with s.child("Core", (0, 1.0, 4.4)):
        with s.at(0, 1.0, 4.2):
            s.pod(3.7, 4.6, 3.2, "light", n=10, rings=4, low=8, bevel=0)
    with s.child("Shell", (0, -6.0, 5.8)):
        with s.at(0, -2.4, 3.4):
            shell((5.2, 5.6, 4.8), -10, 58)
            shell((5.45, 5.85, 5.0), -12, -3, side=17, paint="grey", rings=1, bevel=0)
            shell((5.5, 5.95, 5.1), 0, 44, side=79, thick=0.7, paint="accent", n=2, rings=3)
            gills((5.25, 5.65, 4.85), (8, 18, 28), (38, 58))
        thorns(((4.7, -2.6, 4.9), (6.9, -0.8, 4.6), 0.6), ((4.0, -4.6, 5.0), (5.5, -6.9, 4.9), 0.55))
    with s.child("Tail", (0, 4.4, 4.4)):
        with s.at(0, 6.2, 4.0):
            s.pod(2.9, 4.0, 2.2, "dark", n=10, rings=4, square=0.1, bevel=0)
        with s.at(0, 5.8, 3.2):
            shell((4.7, 4.6, 4.9), -62, 20, n=10, rings=5)
            shell((5.0, 4.95, 5.25), -50, 13, side=78, thick=0.7, paint="accent", n=2, rings=4)
            gills((4.75, 4.65, 4.95), (3, -10, -23), (38, 56))
        with s.at(0, 9.2, 4.7), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
            s.prism(12, 1.9, 1.1, "grey", top=0.9, bevel=0)
            s.prism(12, 1.15, 1.3, "light", bevel=0)
        thorns(((4.0, 6.4, 4.3), (5.8, 8.3, 3.9), 0.55), ((2.7, 8.6, 4.3), (4.0, 10.6, 4.0), 0.5))

    # A black glass head with four eyes that don't match, under a helmet.
    with s.child("Head", (0, -5.4, 4.4)), s.at(*skull):
        with s.frame(*FRONT):
            s.pod(2.8, 2.8, 2.8, "glass", n=16, rings=6, low=-15, bevel=0)
        lid(s, 3.25, 0.8, "hull", 40, 150, half=70, n=6, rings=8)
        lid(s, 3.15, 0.8, "grey", -150, -44, half=64, n=5, rings=6)
        for m in (1, -1):
            with s.at(2.3 * m, -0.9, -2.7):
                s.prism(10, 1.2, 1.9, "dark", bevel=0, foot=True)
    with s.child("Eyes", skull), s.at(*skull):
        for yaw, up, r in ((26, 8, 17.5), (-21, 13, 12.5), (-44, 0, 8.0), (1, 27, 7.0)):
            with s.at(yaw=yaw, pitch=-up):
                if r > 15:
                    iris(s, 2.8, 9.5, r, n=15)
                    iris(s, 2.8, 0, 5, n=8)
                else:
                    iris(s, 2.8, 0, r, n=10 if r > 10 else 8)
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Mandible{side}", (2.3 * m, -8.8, 2.5)), s.at(scale=(m, 1, 1)):
            horn(s, [(2.3, -8.6, 2.7), (5.0, -9.9, 3.3), (4.9, -12.3, 3.2), (2.5, -13.8, 2.3)], [0.95, 1.15, 0.9, 0.45], "steel", sides=8, smooth=3)
            horn(s, [(3.0, -8.9, 2.75), (4.6, -9.7, 3.2)], [1.25, 1.42], "dark", sides=8, smooth=1)
            horn(s, [(2.8, -13.65, 2.42), (1.2, -14.2, 1.6)], [0.58, 0.16], "light", sides=8, smooth=1)
            horn(s, [(4.6, -11.9, 3.2), (2.7, -12.0, 2.6)], [0.5, 0.08], "steel", sides=5, smooth=1)
        with s.child(f"Feeler{side}", (1.3 * m, -8.0, 6.8)), s.at(scale=(m, 1, 1)):
            horn(s, [(1.3, -8.0, 6.6), (2.2, -9.6, 8.6), (3.8, -11.2, 9.4)], [0.42, 0.32, 0.22], "dark", sides=5)
            with s.at(3.9, -11.3, 9.45):
                s.pod(0.55, 0.55, 0.55, "light", n=8, rings=3, bevel=0)

    # Six legs that stand taller than it does: an armoured thigh, a lit knee, a hooked claw.
    for i, (hip, knee, claw) in LEGS.items():
        hip, knee, claw = Vector(hip), Vector(knee), Vector(claw)
        out = Vector((claw.x - hip.x, claw.y - hip.y, 0)).normalized()
        along = (knee - hip).normalized()
        top = (Vector((0, 0, 1)) - along * along.z).normalized()
        across = out.cross(Vector((0, 0, 1)))
        for side, m in (("L", 1), ("R", -1)):
            with s.child(f"Leg{side}{i}", (hip.x * m, hip.y, hip.z)), s.at(scale=(m, 1, 1)):
                limb(s, hip, knee, (1.3, 1.5), (1.1, 1.2), "dark", front=top, bevel=0.3)
                limb(s, hip + along * 1.0 + top * 0.55, knee - along * 0.5 + top * 0.45, (2.0, 1.2), (1.6, 1.0), "hull", front=top, bevel=0.38)
            with s.child(f"Shin{side}{i}", (knee.x * m, knee.y, knee.z)), s.at(scale=(m, 1, 1)):
                with s.at(*(knee - across * 0.95)), s.frame(out, Vector((0, 0, 1)), across):
                    s.prism(8, 1.18, 1.9, "accent", turn=22.5, bevel=0.25, foot=True)
                    with s.at(z=-0.25):
                        s.prism(6, 0.6, 2.4, "dark", bevel=0)
                down = claw - knee
                horn(s, [knee, knee + down * 0.3 + out * 0.9, knee + down * 0.62 + out * 0.75], [0.8, 0.95, 0.6], "dark", sides=5, smooth=2)
                horn(s, [knee + down * 0.56 + out * 0.85, knee + down * 0.8 + out * 0.75, claw], [0.75, 0.5, 0.1], "steel", sides=5, smooth=2)
                limb(s, knee + down * 0.12 + out * 1.35, knee + down * 0.52 + out * 1.6, (1.9, 0.9), (1.2, 0.7), "hull", front=out, bevel=0.28)
                horn(s, [knee + down * 0.62 + out * 0.6, knee + down * 0.7 + out * 2.0], [0.4, 0.08], "steel", sides=5, smooth=1)

    parents = {"Core": "Body", "Shell": "Body", "Tail": "Body", "Head": "Body", "Eyes": "Head"}
    for side in "LR":
        parents |= {f"Mandible{side}": "Head", f"Feeler{side}": "Head"}
        for i in LEGS:
            parents |= {f"Leg{side}{i}": "Body", f"Shin{side}{i}": f"Leg{side}{i}"}

    pairs = [(side, m, i) for i in LEGS for side, m in (("L", 1), ("R", -1))]
    first = {"L1", "L3", "R2"}   # the three that step together; the other three follow

    def clips(bones):
        def leg(p, side, i, x=0.0, y=0.0, z=0.0, on=None, at=None, bend=None):
            """Puts a claw this far from where it stands (x outward), or at a point; on: a bone that carries the goal along."""
            m = 1 if side == "L" else -1
            hip, _, claw = LEGS[i]
            spot = Vector((claw[0] + x, claw[1] + y, claw[2] + z) if at is None else at)
            spot.x *= m
            way = Vector(bend or (0.5, 0.25 * (claw[1] - hip[1]) / 6, 1.0))
            way.x *= m
            p.reach(f"Leg{side}{i}", f"Shin{side}{i}", (claw[0] * m, claw[1], claw[2]), (on, tuple(spot)) if on else tuple(spot),
                    bend=p.world(on).to_3x3() @ way if on else way)
            p.wants[(f"Shin{side}{i}", (claw[0] * m, claw[1], claw[2]))] = (on, tuple(spot)) if on else tuple(spot)

        def bite(p, wide, nod=0.0):
            """Mandibles, degrees open from where they rest (they touch at about -9)."""
            p.turn("MandibleL", yaw=wide, pitch=nod)
            p.turn("MandibleR", yaw=-wide, pitch=nod)

        def glow(p, k):
            p.grow("Core", 0.5 + 0.5 * k, k, k)

        def curl(p, k, i, kick=0.0):
            """Where a claw goes when the leg folds in under its belly, carried by the body, k: 0 stood to 1 shut."""
            _, _, claw = LEGS[i]
            shut = Vector((1.5 + 0.5 * (i % 2), (claw[1] + 0.8) * 0.42, -4.6 - 0.5 * (i % 2)))
            return Vector(claw).lerp(shut, k * (1 - 0.35 * kick)), (1.0, 0.12 * (i - 2), 1 - 1.1 * k)

        def stand(p, t):
            p.wants = {}
            for side, m, i in pairs:
                leg(p, side, i)

        def idle(p, t):
            """Hunched and never quite still: a claw at a time shifts its grip, it chews, and the core breathes."""
            breath = wave(t, 2)
            turn = track(t, (0, 0), (0.12, 0), (0.17, 17, "back"), (0.42, 17), (0.48, -15, "back"), (0.78, -15), (0.84, 0, "back"), (1, 0))
            lift = {"L1": 0.03, "R2": 0.2, "L3": 0.33, "R1": 0.5, "L2": 0.66, "R3": 0.84}
            up = {k: hump(t, a, a + 0.055) + 0.6 * hump(t, a + 0.06, a + 0.1) for k, a in lift.items()}
            p.move("Body", x=-0.35 * sum(up[f"L{i}"] - up[f"R{i}"] for i in LEGS), z=-0.4 + 0.18 * breath)
            p.turn("Body", pitch=0.9 * breath, roll=1.4 * sum(up[f"R{i}"] - up[f"L{i}"] for i in LEGS), yaw=0.12 * turn)
            for side, m, i in pairs:
                k = up[f"{side}{i}"]
                leg(p, side, i, x=0.5 * k, z=1.7 * k)
            p.turn("Head", yaw=turn, pitch=-2 + 4 * hump(t, 0.5, 0.78), roll=0.2 * turn)
            bite(p, 7 + 7 * wave(t, 5) * (0.4 + 0.6 * hump(t, 0.05, 0.6)))
            p.turn("Shell", pitch=2.5 + 2.0 * breath)
            p.turn("Tail", pitch=-3 + 2.5 * wave(t, 2, 0.2), yaw=5 * wave(t, 1, 0.1))
            glow(p, 1.0 + 0.1 * breath)

        def walk(p, t):
            """A flat-out scuttle, three legs at a time, its body slung low and rocking."""
            for side, m, i in pairs:
                k = (t + (0 if f"{side}{i}" in first else 0.5)) % 1
                y = 9.4 * (k * 2 - 0.5) if k < 0.5 else 9.4 * (0.5 - smooth((k - 0.5) * 2))
                leg(p, side, i, y=y, z=3.0 * math.sin(math.pi * (k * 2 - 1)) if k > 0.5 else 0.0)
            p.move("Body", x=0.35 * wave(t, 1, 0.1), z=-0.45 + 0.2 * wave(t, 2))
            p.turn("Body", pitch=-1.5 + 1.5 * wave(t, 2, 0.3), roll=4 * wave(t, 1, 0.05), yaw=4 * wave(t, 1, 0.3))
            p.turn("Head", yaw=-5 * wave(t, 1, 0.2), pitch=-6 + 2 * wave(t, 2, 0.1), roll=-3 * wave(t))
            bite(p, 9 + 5 * wave(t, 2), nod=-3)
            p.turn("Tail", yaw=-9 * wave(t, 1, 0.15), pitch=3 + 3 * wave(t, 2, 0.4))
            p.turn("Shell", pitch=3 + 2 * wave(t, 2, 0.2))
            glow(p, 1.0 + 0.05 * wave(t, 2))

        def attack(p, t):
            """Dug in and shorting you out: two stabs of the prongs, and the current shaking all of it. The tips go a
            millimetre into whatever it sits on, which is why this one may dip below the ground."""
            def stab(at):   # buried from 0, pulled out and reared by 0.4, back in at 0.5
                return track((t - at) % 1, (0, 1), (0.2, 0.8), (0.34, 0, "smooth"), (0.4, -0.05), (0.5, 1, "in"), (1, 1))
            deep = stab(0.08) * stab(0.58)
            live = track(deep, (0.5, 0), (0.95, 1))
            buzz, hum = wave(t, 12, 0.25) * live, wave(t, 8, 0.1) * live
            for side, m, i in pairs:
                leg(p, side, i, x=1.1 if i != 2 else 0.5, y=(-0.6, 0, 0.8)[i - 1], bend=(0.8, 0.3 * (i - 2), 1.0))
            p.move("Body", x=0.16 * buzz, y=0.9 - 1.6 * deep, z=0.3 - 1.7 * deep + 0.1 * hum)
            p.turn("Body", pitch=-9 + 12 * deep, roll=1.6 * hum + 0.8 * buzz, yaw=0.8 * buzz)
            p.turn("Head", pitch=-12 + 19 * deep, roll=2.5 * hum)
            bite(p, 30 - 33 * track(deep, (0.35, 0), (0.95, 1)) + 1.5 * buzz)
            p.turn("Shell", pitch=4 + 13 * live + 1.5 * hum)
            p.turn("Tail", pitch=4 + 14 * live + 2 * hum, yaw=2 * buzz)
            glow(p, 0.95 + 0.17 * live + 0.06 * buzz)

        def held(p, t):
            """Hanging on: its claws right round a finger 16 mm thick under it, while the finger does its best."""
            for side, m, i in pairs:
                y = (-5.4, 0.9, 7.6)[i - 1]
                grip = 0.35 * wave(t, 2, 0.17 * i + (0.5 if m < 0 else 0))
                leg(p, side, i, at=(7.4 - 0.1 * abs(i - 2), y, -11.2 + (0.0, -0.4, 0.0)[i - 1] + grip * 0.3), bend=(1.0, 0.1 * (i - 2), 0.22))
            lag = wave(t, 1, -0.12)
            p.move("Body", x=1.0 * wave(t), y=0.5 * wave(t, 2, 0.2), z=-1.25 + 0.3 * wave(t, 2))
            p.turn("Body", roll=8 * wave(t), yaw=6 * wave(t, 1, 0.2), pitch=1 + 3 * wave(t, 2, 0.1))
            p.turn("Head", pitch=9 + 5 * wave(t, 2, 0.05), yaw=-9 * lag, roll=-8 * lag)
            bite(p, 2 + 5 * wave(t, 2, 0.3))
            p.turn("Tail", yaw=15 * lag, pitch=-10 + 7 * wave(t, 2, -0.1))
            p.turn("Shell", pitch=6 + 3 * wave(t, 2, 0.35))
            glow(p, 1.0 + 0.08 * wave(t, 2))

        def fly(p, t):
            """Thrown: spread like a spider, every leg after something to hold."""
            p.turn("Body", pitch=6 * wave(t, 1, 0.25), roll=8 * wave(t))
            for side, m, i in pairs:
                hip, _, claw = LEGS[i]
                off = 0.17 * i + (0.5 if m < 0 else 0)
                far = Vector((claw[0] - hip[0], claw[1] - hip[1], 0)).normalized() * (13.6 + 1.3 * wave(t, 1, off))
                leg(p, side, i, on="Body", bend=(0.4, 0.1 * (i - 2), 1.0),
                    at=(hip[0] + far.x, hip[1] + far.y + 3.0 * wave(t, 1, off + 0.25), 3.0 + 3.6 * wave(t, 1, off)))
            p.turn("Head", pitch=-14 + 8 * wave(t, 1, 0.4), yaw=12 * wave(t, 1, 0.1))
            bite(p, 24 + 10 * wave(t, 2))
            p.turn("Tail", pitch=12 * wave(t, 1, 0.15), yaw=16 * wave(t, 1, 0.35))
            p.turn("Shell", pitch=9 + 4 * wave(t, 2, 0.2))
            glow(p, 1.05 + 0.06 * wave(t, 2))

        def hit(p, t):
            """Flat on its belly, then up again."""
            flat = track(t, (0, 0), (0.14, 1, "snap"), (0.36, 0.9), (0.62, -0.45, "out"), (0.82, 0.12), (1, 0))
            p.move("Body", y=1.0 * max(0, flat), z=-1.35 * max(0, flat) + 1.8 * max(0, -flat))
            p.turn("Body", pitch=-4 * flat, roll=5 * jolt(t, 0.0, 7, 4) * smooth(t * 9) * (1 - t))
            for side, m, i in pairs:
                k = hump(t, 0.02, 0.24) if f"{side}{i}" in first else hump(t, 0.1, 0.32)
                out = 1.6 * track(t, (0, 0), (0.2, 1, "out"), (0.45, 1), (0.8, 0))
                back = hump(t, 0.45, 0.68) if f"{side}{i}" in first else hump(t, 0.58, 0.82)
                leg(p, side, i, x=out, z=0.9 * k + 1.3 * back)
            p.turn("Head", pitch=-10 * flat, yaw=9 * hump(t, 0.05, 0.6))
            bite(p, 24 * max(0, flat))
            p.turn("Shell", pitch=14 * hump(t, 0.05, 0.6))
            p.turn("Tail", pitch=12 * flat)
            glow(p, 1 - 0.25 * max(0, flat))

        def die(p, t):
            """Flipped onto its back. The legs thrash, fold in over its belly, kick once more, and its lights go out."""
            over = track(t, (0, 0), (0.05, -0.04), (0.36, 1, "smooth"), (0.46, 1.06, "out"), (0.58, 0.96), (0.7, 1.02), (0.8, 1))
            p.turn("Body", roll=180 * over, pitch=-14 * hump(t, 0, 0.36) + 5 * jolt(t, 0.36, 9, 4) * smooth((t - 0.34) * 30), yaw=22 * smooth(t / 0.4))
            p.move("Body", x=3.2 * smooth(t / 0.4), z=9.0 * hump(t, 0.02, 0.38) + 0.55 * smooth((t - 0.1) / 0.26) + 1.6 * hump(t, 0.38, 0.54))
            fold = track(t, (0.42, 0), (0.74, 1))
            twitch = hump(t, 0.83, 0.93)
            for side, m, i in pairs:
                off = 0.21 * i + (0.5 if m < 0 else 0)
                loose = smooth(t * 8) * (1 - smooth((t - 0.45) / 0.25))
                at, bend = curl(p, fold, i, twitch * (1.0 if f"{side}{i}" in ("L1", "R3") else 0.25))
                at += Vector((-0.4 + 1.2 * wave(t, 4, off), 1.8 * wave(t, 4, off + 0.25), 0.8 + 1.6 * wave(t, 4, off))) * loose
                leg(p, side, i, on="Body", at=at, bend=bend)
            p.turn("Head", pitch=-18 * hump(t, 0, 0.4) + 12 * fold, yaw=10 * twitch)
            for side in "LR":
                p.turn(f"Feeler{side}", pitch=62 * smooth((t - 0.05) / 0.25))
            bite(p, 26 * hump(t, 0, 0.6) + 8 * fold + 8 * twitch)
            p.turn("Tail", pitch=-20 * fold + 14 * hump(t, 0.1, 0.5))
            p.turn("Shell", pitch=8 * hump(t, 0.02, 0.36))
            out = track(t, (0, 1), (0.36, 1.1), (0.4, 0.6), (0.46, 1.0), (0.62, 0.9), (0.66, 0.45), (0.7, 0.8), (0.82, 0.55), (0.84, 0.9), (0.9, 0.3), (0.95, 0.12))
            glow(p, out)
            p.grow("Eyes", 1.0 if t < 0.84 or 0.87 < t < 0.92 else 0.6)

        def rise(p, t):
            """Lands rolled up in a ball, springs open like a trap, and settles."""
            ball = track(t, (0, 1), (0.1, 1.05), (0.22, 0.98), (0.46, -0.3, "out"), (0.72, 0.1), (1, 0))
            shut, open_ = max(0.0, ball), max(0.0, -ball)
            p.move("Body", z=track(t, (0, 4.8), (0.2, 4.6), (0.36, 6.5, "out"), (0.6, -0.9, "in"), (0.8, 0.25), (1, 0)))
            p.turn("Body", pitch=6 * ball, roll=7 * jolt(t, 0, 5, 2) * smooth(t * 12) * (1 - smooth(t * 3)))
            for side, m, i in pairs:
                late = 0.0 if f"{side}{i}" in first else 0.05
                k = 1 - track(t - late, (0.2, 0), (0.42, 1.0, "out"))
                if k > 0:
                    at, bend = curl(p, k, i)
                    leg(p, side, i, on="Body", at=at, bend=bend)
                else:
                    leg(p, side, i)
            p.turn("Head", pitch=30 * shut - 26 * open_)
            p.turn("Tail", pitch=-34 * shut + 30 * open_)
            p.turn("Shell", pitch=-2 * shut + 40 * open_)
            bite(p, -6 * shut + 80 * open_)
            glow(p, 0.8 + 0.2 * smooth(t / 0.4) + 0.5 * open_)

        def taunt(p, t):
            """Up on its back four legs, prongs spread, shaking with it."""
            up = track(t, (0, 0), (0.07, -0.1), (0.26, 1, "back"), (0.72, 1), (0.86, -0.1, "smooth"), (0.94, 0.03), (1, 0))
            rage = track(t, (0.2, 0), (0.3, 1), (0.68, 1), (0.76, 0))
            shake, high = wave(t, 18, 0.25) * rage, max(0.0, up)
            p.move("Body", y=1.8 * up, z=2.6 * up + 0.08 * shake)
            p.turn("Body", pitch=-37 * up, roll=1.2 * wave(t, 9) * rage)
            for side, m, i in pairs:
                if i == 1:
                    beat = 0.0 if m > 0 else 0.5
                    paw = Vector((8.2 + 0.8 * wave(t, 6, beat) * rage, -11.0, 17.5 + 2.2 * wave(t, 6, beat + 0.25) * rage))
                    leg(p, side, 1, at=Vector(LEGS[1][2]).lerp(paw, high) + Vector((0, -2.0, 0)) * hump(high, 0, 1), bend=(0.5, -0.3 * high, 1.0))
                else:
                    leg(p, side, i, y=0.8 * high, bend=(0.8, 0.25 * high + 0.1 * (i - 2), 1.0))
            p.turn("Head", pitch=26 * up, roll=6 * wave(t, 3) * rage)
            bite(p, 6 + 34 * high + 2.5 * shake)
            p.turn("Tail", pitch=30 * high + 3 * wave(t, 9, 0.2) * rage)
            p.turn("Shell", pitch=15 * high + 1.5 * shake)
            glow(p, 1 + 0.14 * high + 0.04 * shake)

        def cheer(p, t):
            """Four hops, a quarter turn in each: a horrid little victory dance."""
            t %= 1
            k = (t * 4) % 1
            air, lap = hump(k, 0.34, 0.92), math.floor(t * 4) + smooth((k - 0.34) / 0.58)
            squat = track(k, (0, 0.9), (0.2, 1), (0.36, -0.4, "out"), (0.8, 0), (0.94, 0.9, "out"), (1, 0.9))
            p.turn("root", yaw=90 * lap)
            p.move("Body", z=5.2 * air - 0.9 * max(0.0, squat) + 0.8 * max(0.0, -squat))
            beat = wave(t, 2)
            p.turn("Body", roll=7 * beat, pitch=-4 - 5 * air)
            for side, m, i in pairs:
                leg(p, side, i, on="root", x=-1.2 * air, z=(5.4 + 1.2 * (i == 2)) * air + (3.0 * air if i == 1 else 0))
            p.turn("Head", pitch=-10 * air, roll=12 * beat)
            bite(p, 8 + 14 * air)
            p.turn("Tail", pitch=18 * air - 4, yaw=10 * wave(t, 4))
            p.turn("Shell", pitch=10 * air)
            glow(p, 1 + 0.12 * air)

        def posed(fn):
            def go(p, t):
                stand(p, t)
                fn(p, t)
            return go

        made = dict(idle=(2.4, idle), walk=(8 / 30, walk), attack=(0.8, attack), held=(0.7, held), fly=(0.5, fly), hit=(0.4, hit), die=(1.0, die),
                    rise=(0.7, rise), taunt=(1.2, taunt), cheer=(1.2, cheer))
        return trail(bones, {k: (seconds, posed(fn)) for k, (seconds, fn) in made.items()},
                     (("FeelerL", (3.9, -11.3, 9.45), 46, 26), ("FeelerR", (-3.9, -11.3, 9.45), 40, 26)))

    return s, parents, clips, dict(texture=512, ao=4.0, roughness=0.38, metallic=0.3, floating=("attack", "held", "fly"))


# MARK: Drone

def drone():
    """The flying gunner: a hornet that is nearly all eye. It hangs from two fans by the shoulders, its guns tucked under its
    chin and its lights on, though not always with anyone at home."""
    s = Shape(41)
    ball = Vector((0, 0, 38))
    fan, brow = (11.8, 5.4, 42.6), 36            # the left fan's middle, and the visor's edge (degrees above dead ahead)
    waist, sting = (0, 12.6, 36.0), (0, 18.6, 32.6)
    behind = ((-1, 0, 0), (0, 0, 1), (0, 1, 0))

    @contextmanager
    def along(a, b):
        """Parts made inside stand on a, their Z toward b."""
        z = (Vector(b) - Vector(a)).normalized()
        with s.at(*a), s.frame((1, 0, 0), z.cross(Vector((1, 0, 0))), z):
            yield

    with s.child("Body", ball), s.at(*ball):
        with s.frame(*FRONT):
            s.pod(7.7, 7.7, 7.7, "glass", n=26, rings=6, low=18, bevel=0)
        with s.frame(*behind):
            s.pod(8.1, 8.1, 8.1, "hull", n=26, rings=6, low=-22, bevel=0)
        iris(s, 8.0, 57, 71, "grey", n=26, proud=0.5)                       # the goggle's rim
        lid(s, 8.75, 0.9, "grey", -118, -76, half=38, n=4, rings=5)        # a plate under its chin
        for m in (1, -1):
            with s.at(scale=(m, 1, 1)):
                with s.at(7.4, roll=90):                                    # what the visor turns on
                    s.prism(14, 2.1, 2.2, "dark", bevel=0.4)
                    s.prism(8, 0.9, 2.7, "steel", bevel=0)
                limb(s, (4.6, 3.6, 2.2), (6.9, 4.3, 5.4), (3.4, 3.6), (2.6, 3.0), "grey", front=(0, 1, 0), bevel=0.5)
                with s.frame(*behind):                                      # gills
                    for up in (6, 18):
                        s.plate(8.3, 8.3, 8.3, 0.6, "rubber", across=(180 - 14, 180 + 14), up=(up + 12, up + 17), n=2, rings=1, bevel=0)
    with s.child("Eye", ball), s.at(*ball):
        iris(s, 7.7, 19, 37, n=24, proud=0.3)
        with s.at(yaw=-8, pitch=-8):
            iris(s, 7.7, 0, 5.5, n=10, proud=0.3)
    with s.child("Lid", ball), s.at(*ball):
        lid(s, 9.45, 0.9, "hull", brow, 96, half=59, n=7, rings=9)       # three plates, narrower toward the back: the fans are there
        lid(s, 9.32, 0.77, "hull", 90, 118, half=45, n=3, rings=6)
        lid(s, 9.2, 0.65, "hull", 112, 136, half=30, n=3, rings=4)
        lid(s, 9.85, 0.8, "accent", brow + 5, 132, half=9, n=9, rings=2)
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Feeler{side}", (2.9 * m, -3.7, 46.2)), s.at(scale=(m, 1, 1)):
            with s.at(2.9, -3.6, 45.6, pitch=-18):
                s.prism(8, 0.95, 1.5, "dark", top=0.8, bevel=0)
            horn(s, [(2.9, -3.7, 46.4), (3.5, -4.4, 49.4), (5.0, -6.9, 51.2)], [0.5, 0.42, 0.34], "dark", sides=6)
            with s.at(5.1, -7.1, 51.3):
                s.pod(0.85, 0.85, 0.85, "accent", n=8, rings=4, bevel=0)

    # A fan on each shoulder.
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Duct{side}", (6.6 * m, 4.3, 43.0)), s.at(scale=(m, 1, 1)):
            with s.at(6.6, 4.3, 43.2):
                s.pod(1.9, 1.9, 1.7, "dark", n=10, rings=5, bevel=0)
            with s.at(*fan):
                s.ring(20, 4.2, 5.4, 3.2, "hull", bevel=0.45, foot=True)
                with s.at(z=2.55):
                    s.ring(20, 4.45, 5.65, 1.0, "accent", bevel=0.3, foot=True)
                s.lathe([(0.9, -0.2), (1.5, 0.3), (1.5, 1.2), (1.1, 1.5)], 10, "dark", bevel=0)
                for i in s.around(3, 180):
                    s.bar((1.0, 0, 0.7), (4.6, 0, 0.7), 1.0, 0.8, "dark", sink=0.4, bevel=0)
        with s.child(f"Rotor{side}", (fan[0] * m, fan[1], fan[2] + 2.0)), s.at(scale=(m, 1, 1)), s.at(fan[0], fan[1], fan[2] + 2.0):
            s.lathe([(1.25, -0.5), (1.25, 0.2), (0.8, 0.9), (0.0, 1.1)], 10, "steel", bevel=0)
            for i in s.around(3, 20):
                with s.at(2.4, 0, -0.2, pitch=22):
                    s.box(3.0, 1.9, 0.5, "steel", bevel=0.15, foot=True)

    # Two stubby guns under its chin.
    with s.child("Guns", (0, -0.8, 30.4)):
        with s.at(0, -0.8, 28.6):
            s.lathe([(2.3, 0), (3.1, 0.5), (3.1, 1.5), (2.5, 2.3)], 14, "dark", bevel=0)
        with s.at(0, -0.8, 27.1):
            s.box(6.0, 2.8, 2.0, "grey", bevel=0.5, foot=True)
    for side, m in (("L", 1), ("R", -1)):
        with s.child(f"Gun{side}", (3.9 * m, -0.4, 27.9)), s.at(scale=(m, 1, 1)), s.at(3.9, -0.4, 27.9):
            with s.at(-1.45), s.frame(*SIDE):
                s.extrude([(3.4, -1.1), (3.4, 0.9), (2.4, 1.6), (-2.6, 1.6), (-3.2, 0.9), (-3.2, -1.3), (1.8, -1.6)], 2.9, "hull", bevel=0.5, foot=True)
            with s.at(1.3, 0.2, -0.2), s.frame(*SIDE):
                s.extrude([(2.2, -0.6), (2.2, 0.7), (-2.4, 0.7), (-2.4, -0.6)], 0.5, "accent", bevel=0.2)
            with s.at(0, -3.0), s.frame(*FRONT):
                s.lathe([(1.45, 0), (1.45, 0.6), (1.05, 0.9), (1.05, 2.9)], 12, "dark", bevel=0)
                with s.at(z=2.7):
                    s.prism(12, 1.65, 1.9, "steel", bevel=0.35, foot=True)
                    with s.at(z=1.8):
                        s.prism(10, 0.95, 0.3, "light", bevel=0)

    # A hornet's tail, in hoops, with a fin and a sting that lights up.
    with s.child("Tail", (0, 7.2, 37.2)), along((0, 7.0, 37.2), waist):
        s.lathe([(3.0, -1.0), (3.2, 2.5), (2.5, 6.3)], 14, "rubber", bevel=0)
        s.lathe([(3.0, 0.4), (4.15, 0.8), (4.2, 2.3), (3.2, 3.0)], 16, "hull", bevel=0.35, foot=True)
        s.lathe([(2.8, 3.4), (3.75, 3.8), (3.6, 5.1), (2.7, 5.7)], 16, "accent", bevel=0.3, foot=True)
    with s.child("Tail2", waist), along(waist, sting):
        s.lathe([(2.4, -0.8), (2.2, 2.5), (1.3, 5.6)], 12, "rubber", bevel=0)
        s.lathe([(2.4, 0.3), (3.2, 0.7), (3.0, 2.1), (2.2, 2.7)], 14, "hull", bevel=0.3, foot=True)
        s.lathe([(1.9, 3.0), (2.55, 3.3), (2.3, 4.5), (1.6, 5.0)], 14, "accent", bevel=0.25, foot=True)
        s.lathe([(1.35, 5.2), (1.5, 5.7), (1.1, 6.5)], 10, "steel", bevel=0)
        s.lathe([(0.95, 6.3), (0.75, 7.4), (0.0, 9.6)], 10, "light", bevel=0)
        with s.at(-0.55), s.frame((0, 0, 1), (0, 1, 0), (-1, 0, 0)), s.at(z=-1.1):
            s.extrude([(0.6, -2.4), (3.2, -6.4), (5.2, -6.6), (4.4, -1.6)], 1.1, "hull", bevel=0.35, foot=True)

    parents = {"Eye": "Body", "Lid": "Body", "Guns": "Body", "Tail": "Body", "Tail2": "Tail"}
    for side in "LR":
        parents |= {f"Feeler{side}": "Lid", f"Duct{side}": "Body", f"Rotor{side}": f"Duct{side}", f"Gun{side}": "Guns"}

    def clips(bones):
        def spin(p, left, right=None):
            """How far round the fans are, in turns: they go opposite ways."""
            p.turn("RotorL", yaw=360 * left)
            p.turn("RotorR", yaw=-360 * (left if right is None else right))

        def fans(p, up=0.0, nod=0.0):
            """Both fans' outer edges raised, and tipped forward, like ears."""
            for side, m in (("L", 1), ("R", -1)):
                p.turn(f"Duct{side}", pitch=nod, roll=-m * up)

        def visor(p, edge, tilt=0.0):
            """Its edge, degrees above dead ahead: 36 is open, -41 shut."""
            p.turn("Lid", pitch=brow - edge, roll=tilt)

        def gaze(p, yaw=0.0, pitch=0.0, wide=1.0):
            """Where the iris is on the glass and how big. It stays on the surface as it grows; at 0 the light is out: a speck
            inside the ball, as a bone of no size at all has no direction either and the exporter chokes on it."""
            wide = max(wide, 0.02)
            p.turn("Eye", yaw=yaw, pitch=pitch)
            p.grow("Eye", wide, math.sqrt(59.3 - 13.0 * wide * wide) / 6.8 if wide > 0.3 else wide, wide)

        def feel(p, pitch=0.0, out=0.0):
            for side, m in (("L", 1), ("R", -1)):
                p.turn(f"Feeler{side}", pitch=pitch, roll=m * out)

        def blink(t, seconds, *whens):
            """0 open to 1 shut, in a clip this long: down in two frames, up in four."""
            return max(track((t - at) * seconds, (0, 0), (0.07, 1, "in"), (0.1, 1), (0.24, 0)) for at in whens)

        def idle(p, t):
            """It hangs there, minding nothing. Something catches its eye; then nothing does, and it nods off in mid-air, until it
            starts to fall and wakes with a jump."""
            look = track(t, (0, 0), (0.07, 0), (0.095, 27, "back"), (0.27, 27), (0.30, -6, "back"), (0.36, 0), (0.70, 0), (0.725, -29, "back"),
                         (0.785, -29), (0.815, 28, "back"), (0.88, 28), (0.92, 0), (1, 0))
            turn = track(t, (0, 0), (0.09, 0), (0.18, 17, "back"), (0.29, 17), (0.42, 0), (0.72, 0), (0.78, -13, "out"), (0.81, -12), (0.87, 10, "out"), (1, 0))
            tilt = track(t, (0, 0), (0.10, 0), (0.19, -12, "back"), (0.29, -12), (0.42, 0), (1, 0))
            doze = track(t, (0.40, 0), (0.50, 0.6), (0.53, 0.5), (0.61, 1.0), (0.68, 1.12), (0.705, 0, "out"), (1, 0))
            jump = track(t, (0.68, 0), (0.725, 1, "out"), (0.81, -0.28), (0.89, 0.1), (0.96, 0), (1, 0))
            bob = wave(t, 3)
            spin(p, 15 * t)
            p.move("Body", x=0.8 * wave(t, 1, 0.3), z=0.8 * bob * (1 - 0.6 * doze) - 3.4 * doze + 3.4 * jump)
            p.turn("Body", pitch=1 + wave(t, 3, 0.2) + 10 * doze - 9 * jump, roll=tilt - 1.6 * wave(t, 1, 0.3) + 3 * doze, yaw=turn)
            fans(p, up=8 - 14 * doze + 16 * jump, nod=1.5 * wave(t, 3, 0.1))
            gaze(p, look, 12 * doze - 6 * jump, 1.0 - 0.1 * jump + 0.05 * abs(tilt) / 12)
            shut = blink(t, 3.0, 0.335, 0.905)
            edge = 33 + 6 * abs(tilt) / 12 - 32 * doze + 18 * max(0.0, jump)
            visor(p, edge - (edge + 41) * shut, 0.25 * tilt)
            feel(p, pitch=4 * wave(t, 2, 0.1) + 14 * doze - 18 * jump, out=3 * wave(t, 3) + 8 * jump)
            p.turn("Guns", yaw=0.5 * track(t - 0.05, (0, 0), (0.09, 0), (0.18, 17), (0.3, 17), (0.42, 0)) - 0.5 * turn, pitch=8 * doze)
            pump = max(0.0, wave(t, 6)) ** 2
            p.turn("Tail", pitch=-3 + 4 * pump - 12 * doze + 16 * jump, yaw=-0.5 * turn)
            p.turn("Tail2", pitch=-2 + 6 * pump - 8 * doze + 12 * jump, yaw=-0.4 * turn)

        def fly(p, t):
            """Nose down, banking gently from side to side, everything streaming out behind."""
            spin(p, 6 * t)
            p.move("Body", x=-1.6 * wave(t), z=0.7 * wave(t, 2, 0.1))
            p.turn("Body", pitch=15 + 1.6 * wave(t, 2, 0.35), roll=9 * wave(t), yaw=4 * wave(t, 1, -0.12))
            fans(p, up=5, nod=12)
            for side in "LR":
                p.turn(f"Duct{side}", roll=5 * wave(t))
            gaze(p, 7 * wave(t, 1, 0.08), -10)
            visor(p, 28 + 3 * wave(t, 2), 2 * wave(t))
            feel(p, pitch=-34 + 4 * wave(t, 4), out=4)
            p.turn("Guns", pitch=-13, yaw=-3 * wave(t, 1, 0.1))
            p.turn("Tail", pitch=-9 + 4 * wave(t, 2, -0.1), yaw=-9 * wave(t, 1, -0.16))
            p.turn("Tail2", pitch=-6 + 5 * wave(t, 2, -0.2), yaw=-12 * wave(t, 1, -0.3))

        def attack(p, t):
            """Left, right: each shot shoves it back and round, and it leans in again before the next pair."""
            def kick(at):
                return track(t - at, (0, 0), (0.045, 1, "out"), (0.1, 0.8), (0.34, -0.1), (0.5, 0))
            left, right = kick(0.0), kick(0.12 / 0.9)
            both = left + right
            ready = track(t, (0.55, 0), (0.75, 1), (0.95, 0))
            spin(p, 5 * t)
            p.move("Body", x=0.5 * (right - left), y=2.0 * both + -0.9 * ready, z=0.5 * wave(t) + 0.7 * both)
            p.turn("Body", pitch=5 - 7 * both + 3 * ready, yaw=5 * (left - right), roll=3 * (left - right))
            fans(p, up=8 + 5 * both, nod=5 - 9 * both)
            gaze(p, 0, 1, 0.94 + 0.05 * both)
            visor(p, 22 + 9 * both - 5 * ready)
            feel(p, pitch=-14 + 10 * both, out=5)
            p.turn("Guns", pitch=-4 - 4 * both)
            for side, k in (("L", left), ("R", right)):
                p.move(f"Gun{side}", y=2.3 * k)
                p.turn(f"Gun{side}", pitch=-9 * k)
            p.turn("Tail", pitch=-8 + 9 * both, yaw=-6 * (left - right))
            p.turn("Tail2", pitch=-10 + 8 * both, yaw=-6 * (left - right))

        def held(p, t):
            """Hung up by the shoulders: the fans strain, the rest of it swings, and it can't make out why."""
            swing = wave(t)
            spin(p, 5 * t + 0.06 * wave(t, 3), 5 * t + 0.06 * wave(t, 2, 0.3))
            p.move("Body", x=2.2 * swing, z=-1.0 + 0.8 * wave(t, 2, 0.25))
            p.turn("Body", pitch=-9 + 5 * wave(t, 1, 0.25), roll=-13 * swing, yaw=9 * wave(t, 1, 0.3))
            fans(p, up=16 + 7 * wave(t, 2), nod=-8 + 6 * wave(t, 2, 0.4))
            gaze(p, 25 * wave(t, 1, 0.15), 16 * wave(t, 1, 0.4), 0.9)
            visor(p, 48 + 4 * wave(t, 2), 6 * swing)
            feel(p, pitch=10 * wave(t, 2, 0.2), out=12 * wave(t, 2))
            p.turn("Guns", pitch=5 + 4 * wave(t, 1, 0.1), yaw=8 * wave(t, 1, 0.55))
            p.turn("Tail", pitch=-20 + 9 * wave(t, 2, 0.1), yaw=11 * wave(t, 1, -0.2))
            p.turn("Tail2", pitch=-22 + 10 * wave(t, 2, -0.05), yaw=13 * wave(t, 1, -0.35))

        def hit(p, t):
            """Knocked spinning: half way round at once, the rest as it catches itself."""
            round_ = track(t, (0, 0), (0.32, 200, "out"), (0.86, 372), (1, 360))
            k = track(t, (0, 0), (0.12, 1, "snap"), (0.45, 0.6), (0.82, -0.12), (1, 0))
            spin(p, 3 * t)
            p.move("Body", y=3.0 * k, z=-3.6 * hump(t, 0.05, 0.75) + 1.4 * hump(t, 0.7, 1.0), x=1.6 * hump(t, 0, 0.6))
            p.turn("root", yaw=0)
            p.turn("Body", yaw=round_, pitch=-15 * k, roll=17 * hump(t, 0.03, 0.8))
            fans(p, up=8 + 18 * k, nod=-10 * k)
            gaze(p, 22 * wave(t, 1, 0.1) * hump(t, 0, 0.9), -12 * k, 1 - 0.13 * hump(t, 0, 0.9))
            visor(p, 33 + 22 * max(0.0, k) - 70 * blink(t, 0.5, 0.52), -5 * k)
            feel(p, pitch=-16 * k, out=14 * k)
            p.turn("Tail", pitch=14 * k)
            p.turn("Tail2", pitch=16 * k)

        # How it comes to rest: on its right gun, the bent fan and the tail.
        lie = dict(pitch=-20.0, roll=-36.9, yaw=-34.7, z=-25.75, bent=45.0)

        def die(p, t):
            """The right fan stops. It goes over that way and comes down in a spiral, bounces, and the visor falls shut."""
            land = 0.52
            fall = track(t, (0, 0), (0.06, -0.03, "out"), (land, 1, "in"), (1, 1))
            hop = 5.0 * hump(t, land, 0.73) + 1.2 * hump(t, 0.73, 0.83)
            over = track(t, (0, 0), (0.12, -0.55, "out"), (0.3, -0.8), (land, -1.25), (0.62, -0.7), (0.74, -1.08), (0.83, -0.97), (0.9, -1))
            round_ = track(t, (0, 0), (0.08, 6), (land, 296, "in"), (0.74, 360 + lie["yaw"], "out"), (1, 360 + lie["yaw"]))
            limp = track(t, (land, 0), (0.66, 1, "out"), (0.74, 0.8), (0.84, 1))
            shock = track(t, (0, 0), (0.06, 1, "snap"), (0.5, 0.8), (0.6, 0), (1, 0))
            a = math.radians(round_)
            spin(p, track(t, (0, 0), (land, 3.4, "linear"), (0.9, 4.3, "out")), track(t, (0, 0), (0.03, 0.12), (0.05, 0.08), (0.12, 0.3, "out"), (1, 0.3)))
            wide = 5.5 * track(t, (0, 0), (0.2, 1), (land, 0.7), (0.74, 0))
            p.move("Body", x=-wide * math.sin(a), y=wide * (math.cos(a) - 1), z=lie["z"] * fall + hop)
            p.turn("Body", yaw=round_, roll=-lie["roll"] * over, pitch=track(t, (0, 0), (0.1, -10, "out"), (0.4, 20), (land, 14), (0.6, -16, "out"), (0.74, lie["pitch"] - 3), (0.84, lie["pitch"])))
            fans(p, up=8 - 14 * limp)
            p.turn("DuctR", roll=-lie["bent"] * limp - 12 * shock, pitch=8 * limp)
            p.turn("DuctL", roll=-14 * shock, pitch=-7 * limp)
            dizzy = hump(t, 0.05, 0.6)
            gaze(p, 20 * dizzy * wave(t, 5) + 8 * limp, 15 * dizzy * wave(t, 5, 0.25), track(t, (0, 1), (0.06, 0.86), (0.86, 0.9), (0.9, 0.9), (0.93, 0.0)))
            visor(p, track(t, (0, 33), (0.06, 54, "snap"), (0.46, 50), (0.55, 14, "in"), (0.62, 26, "out"), (0.76, 18), (0.80, 20), (0.88, -41, "in"), (0.92, -30, "out"), (0.96, -41, "in")),
                  6 * shock)
            feel(p, pitch=10 * limp, out=10 * shock + 6 * limp)
            p.turn("Guns", pitch=6 * limp, yaw=-9 * limp)
            p.turn("Tail", pitch=16 * shock - 4 * limp, yaw=-5 * limp)
            p.turn("Tail2", pitch=18 * shock - 3 * limp, yaw=-10 * limp)

        def rise(p, t):
            """Drops out of the sky, wakes up just above the ground, and shoots back to its height."""
            z = track(t, (0, 15), (0.34, -21.5, "in"), (0.42, -23.0, "out"), (0.76, 3.6), (0.9, -0.7), (1, 0))
            brake = track(t, (0.24, 0), (0.38, 1, "out"), (0.52, 0.7), (0.76, 0), (1, 0))
            fall = 1 - smooth((t - 0.2) / 0.16)
            spin(p, track(t, (0, 0), (0.25, 0.5, "in"), (0.8, 4.4, "linear"), (1, 5.4, "linear")))
            p.move("Body", z=z)
            p.turn("Body", pitch=14 * fall - 15 * brake, roll=-10 * fall + 5 * hump(t, 0.5, 0.95), yaw=26 * fall)
            fans(p, up=8 + 20 * fall - 16 * brake, nod=-10 * brake)
            gaze(p, 0, 16 * fall + 6 * brake, 1 - 0.12 * brake)
            edge = track(t, (0, -20), (0.18, -20), (0.28, 56, "back"), (0.6, 50), (0.9, 33))
            visor(p, edge - (edge + 41) * blink(t, 0.8, 0.7))
            feel(p, pitch=-20 * fall, out=10 * fall + 8 * brake)
            p.turn("Guns", pitch=10 * brake)
            p.turn("Tail", pitch=18 * fall - 8 * brake)
            p.turn("Tail2", pitch=14 * fall - 6 * brake)

        def taunt(p, t):
            """Comes right up to you, looks you over one way and the other, and blinks."""
            near = track(t, (0, 0), (0.08, -0.12), (0.28, 1, "back"), (0.74, 1), (0.92, -0.06), (1, 0))
            tilt = track(t, (0.2, 0), (0.33, 15, "back"), (0.5, 15), (0.58, -13, "back"), (0.74, -13), (0.88, 0))
            late = track(t - 0.03, (0.2, 0), (0.33, 15, "back"), (0.5, 15), (0.58, -13, "back"), (0.74, -13), (0.88, 0))
            spin(p, 7 * t)
            p.move("Body", y=-10.5 * near, z=1.4 * near + 0.6 * wave(t, 2), x=0.09 * tilt)
            p.turn("Body", pitch=-4 * near + 17 * hump(t, 0.06, 0.26) - 15 * hump(t, 0.74, 0.94), roll=tilt, yaw=-0.3 * tilt)
            fans(p, up=8 + 7 * near, nod=8 * hump(t, 0.06, 0.26) - 8 * hump(t, 0.74, 0.94))
            gaze(p, 0.5 * (tilt - late), 1 - 5 * near, 1 + 0.08 * near)
            edge = 33 + 14 * max(0.0, near)
            visor(p, edge - (edge + 41) * blink(t, 1.4, 0.41, 0.62), 0.2 * late)
            feel(p, pitch=12 * near + 9 * hump(t, 0.36, 0.42) + 9 * hump(t, 0.44, 0.5), out=6 * near)
            p.turn("Guns", pitch=5 * near)
            p.turn("Tail", pitch=9 * near + 3 * wave(t, 6) * near, yaw=-0.5 * late)
            p.turn("Tail2", pitch=12 * near + 5 * wave(t, 6, -0.1) * near, yaw=-0.5 * late)

        def cheer(p, t):
            """A barrel roll, and it is very pleased with it."""
            over = track(t, (0, 0), (0.14, 0), (0.24, -16), (0.62, 372), (0.74, 356), (0.84, 360), (1, 360))
            up = hump(t, 0.2, 0.68)
            glad = track(t, (0, 1), (0.12, 1), (0.25, 0), (0.66, 0), (0.8, 1), (1, 1))
            spin(p, 6 * t)
            p.move("Body", z=4.5 * up - 1.6 * hump(t, 0.08, 0.28) - 0.8 * hump(t, 0.68, 0.86), x=-2.4 * math.sin(math.radians(over)) * up)
            p.turn("Body", roll=over, pitch=-7 * glad + 6 * up)
            fans(p, up=8 + 8 * glad * wave(t, 4) + 6 * up, nod=0)
            gaze(p, 0, -5 * glad, 1.04)
            visor(p, 34 + 10 * up, 0)
            feel(p, pitch=9 * glad * wave(t, 4, 0.25) - 12 * up, out=4 + 6 * glad * wave(t, 4))
            p.turn("Tail", pitch=6 * glad, yaw=9 * glad * wave(t, 4))
            p.turn("Tail2", pitch=5 * glad, yaw=11 * glad * wave(t, 4, -0.12))

        made = dict(idle=(3.0, idle), walk=(0.7, fly), attack=(0.9, attack), held=(0.7, held), fly=(0.7, fly), hit=(0.5, hit), die=(1.1, die),
                    rise=(0.8, rise), taunt=(1.4, taunt), cheer=(1.1, cheer))
        return trail(bones, made, (("Tail", waist, 30, 14), ("Tail2", sting, 24, 22), ("FeelerL", (5.1, -7.1, 51.3), 46, 24), ("FeelerR", (-5.1, -7.1, 51.3), 40, 24)))

    return s, parents, clips, dict(texture=512, ao=6.0, roughness=0.38, metallic=0.28,
                                   floating=("idle", "walk", "attack", "held", "fly", "hit", "taunt", "cheer", "rise"))


ROBOTS = {"Scrapper": scrapper, "Gunbot": gunbot, "Crawler": crawler, "Drone": drone}
