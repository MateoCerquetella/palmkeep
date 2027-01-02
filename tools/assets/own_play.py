"""What you play with on Palmkeep's board besides robots: the plate an upgraded robot of yours wears on its back, the bumper and
the magnet two cards put down, and what Scrap Ball needs, a goal and the boards round the field. own_models.py has the
conventions. Build them with own_city.finish: the plate's gold is the star's.
"""
import math

import own_props
from model_kit import FRONT, Shape
from own_city import BACK, decal

assert own_props  # (it brings the star's golds, "gem" and "rim")


# MARK: The plate on an upgraded robot

def rank_plate():
    """A little shield, gold round the edge, with a chevron for each level past the one that upgraded it. Its origin is where
    it's bolted to the robot's back, and it stands off that (+Y). Three pieces, side by side: Rank1, Rank2, Rank3."""
    s = Shape(83)
    shield = [(-6.3, 5.4), (6.3, 5.4), (6.3, -1.4), (0, -6.6), (-6.3, -1.4)]
    for n in (1, 2, 3):
        x = (n - 2) * 22.0
        with s.child(f"Rank{n}", (x, 0, 0)), s.at(x), s.frame(*BACK):
            with s.at(z=-0.9):
                s.extrude([(a * 0.7, b * 0.7) for a, b in shield], 1.2, "dark", bevel=0)  # what holds it on
            s.extrude(shield, 1.5, "rim", top=0.95, bevel=0.35, foot=True)
            with s.at(z=1.1):
                s.extrude([(a * 0.83, b * 0.83 + 0.05) for a, b in shield], 0.75, "dark", bevel=0.15, foot=True)
            pitch, thick = (0, 2.3, 2.05)[n - 1], (2.1, 1.5, 1.2)[n - 1]
            for k in range(n):
                with s.at(0, (0.35, 0.75, 1.1)[n - 1] + (k - (n - 1) / 2) * pitch, 1.8):
                    # Narrower lower down, where the shield is.
                    wide = (4.1, 4.2, 4.3)[n - 1] - (n - 1 - k) * (0, 0.8, 0.95)[n - 1]
                    s.extrude([(-wide, -1.5 - thick / 2), (0, 1.1 - thick / 2), (wide, -1.5 - thick / 2), (wide, -1.5 + thick / 2),
                               (0, 1.1 + thick / 2), (-wide, -1.5 + thick / 2)], 0.65, "gem", bevel=0.15)
    return s, dict(texture=256, ao=2.5, roughness=0.4, metallic=0.3, floor=False)


# MARK: The bumper card

def bumper():
    """A pinball bumper, 46 mm across: whoever runs into the rubber is thrown off it. BumperCap, the mushroom on top, is a part
    of its own: it's knocked down and springs back. The stripes are nobody's: it throws everyone."""
    s = Shape(89)
    s.prism(12, 22.0, 2.6, "dark", bevel=0.6)
    with s.at(z=2.6):
        s.prism(12, 20.4, 1.6, "steel", top=0.97, bevel=0.5)
    for i in range(6):  # its feet, bolted down
        with s.at(yaw=60 * i + 15), s.at(21.2, 0, 0):
            s.box(6.0, 7.0, 3.6, "grey", top=(0.78, 0.84, -0.5, 0), bevel=0.6)
            s.bolt(0.6, 0, 3.6, r=1.25, h=0.7)
    for i in range(16):  # the striped drum
        with s.at(z=4.2):
            s.ring(2, 13.0, 17.4, 5.6, "hazard" if i % 2 else "rubber", start=22.5 * i, sweep=22.5, bevel=0, sharp=50, curved=True)
    with s.at(z=9.8):
        s.ring(24, 12.0, 17.9, 0.9, "steel", bevel=0.25)
    for i in range(4):  # the spring under the cap
        with s.at(z=10.5 + 1.5 * i):
            s.ring(18, 9.4, 11.3, 0.95, "steel", bevel=0.3)
    s.prism(12, 8.6, 8.0, "dark", bevel=0)
    with s.child("BumperCap", (0, 0, 15.5)):
        s.lathe([(8.0, 15.2), (16.6, 15.4), (20.4, 16.5), (22.6, 18.5), (22.9, 20.2), (21.9, 21.9), (19.4, 22.9), (18.2, 22.9)], 28,
                ["dark", "rubber", "rubber", "rubber", "rubber", "rubber", "rubber"], bevel=0)
        s.lathe([(18.6, 22.4), (18.4, 23.8), (17.3, 24.6), (14.9, 25.3), (14.5, 25.0)], 28, ["hull", "hull", "hull", "dark"], bevel=0)
        s.lathe([(14.7, 24.6), (14.4, 25.9), (12.9, 26.7), (10.9, 27.2), (10.5, 26.8)], 28, ["light", "light", "light", "dark"], bevel=0)
        s.lathe([(10.7, 26.2), (10.5, 27.5), (9.2, 28.5), (6.4, 29.1), (0, 29.4)], 28, ["grey", "hull", "hull", "hull"], bevel=0)
        for _ in s.around(3, start=90):  # a bolt of lightning would be too small: three fins say which way it throws (all of them)
            with s.at(5.6, 0, 28.2, yaw=-90):
                s.extrude([(-2.0, -1.4), (0, 1.9), (2.0, -1.4), (0, -0.5)], 1.3, "accent", bevel=0.2)
        s.bolt(0, 0, 28.9, r=1.7, h=0.9)
    return s, dict(texture=512, ao=5.0, roughness=0.42, metallic=0.25)


# MARK: The magnet card

def magnet():
    """An electromagnet, 52 mm across: copper wound round an iron core between two plates, on three pole shoes that grip the
    deck. MagnetRing, the lit hoop round the coil, is a part of its own: it spins up as the magnet pulls."""
    s = Shape(97)
    for _ in s.around(3, start=90):
        # A pole shoe: out from under the plate, down, and flat on the floor, its face to what it pulls in.
        with s.at(0, 0, 0), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)), s.at(z=-4.6):
            s.extrude([(9.0, 9.4), (9.0, 5.6), (15.4, 3.6), (17.4, 0), (26.2, 0), (26.2, 4.4), (22.4, 6.0), (19.0, 11.2), (13.0, 11.2)], 9.2, "grey", bevel=0.7, foot=True)
        with s.at(26.0, 0, 0.3):
            s.box(1.4, 10.6, 4.6, "steel", top=(1, 0.9, 0, 0), bevel=0.35)
        with s.at(19.9, 0, 10.2, roll=32):
            s.box(4.6, 3.2, 0.6, "accent", bevel=0.15)
        for side in (-1, 1):
            s.bolt(21.4, side * 2.7, 6.3, r=0.9, h=0.8)
    with s.at(z=5.0):
        s.prism(18, 16.6, 4.0, "steel", bevel=0.6, foot=True)
    # The winding: turn upon turn, a groove between each.
    coil, paints = [(13.4, 9.0)], []
    for k in range(7):
        z = 9.3 + 2.15 * k
        coil += [(15.0, z), (15.75, z + 0.55), (15.75, z + 1.3), (15.0, z + 1.85)]
        paints += ["dark", "copper", "copper", "copper"]
    s.lathe(coil + [(13.4, 24.7)], 24, paints + ["dark"], bevel=0)
    with s.at(z=24.6):
        s.prism(12, 17.8, 2.2, "steel", turn=15, bevel=0.5, foot=True)
    with s.at(z=26.8):
        s.prism(12, 17.0, 3.4, "hull", top=0.86, turn=15, bevel=0.7)
        for _ in s.around(6, start=15):
            s.bolt(12.4, 0, 3.4, r=1.0, h=0.5)
    with s.at(z=30.2):
        s.lathe([(8.6, 0), (8.6, 1.6), (7.4, 2.4), (6.6, 2.1)], 20, ["dark", "dark", "dark"], bevel=0)
        s.lathe([(6.8, 1.0), (6.7, 2.6), (5.6, 4.5), (3.2, 5.8), (0, 6.3)], 20, "light", bevel=0)
        for _ in s.around(3, start=30):  # a cage over its lamp
            s.bar((7.9, 0, 1.6), (4.4, 0, 6.5), 1.3, 1.1, "steel", up=(1, 0, 0.6), bevel=0.2)
    for side in (-1, 1):  # its leads
        s.tube([(side * 5.0, 15.6, 11.0), (side * 7.5, 19.5, 12.0), (side * 8.0, 20.2, 20.0), (side * 6.0, 14.5, 28.0)], 1.0, "rubber", sides=6, smooth=4)
    with s.child("MagnetRing", (0, 0, 17.0)):
        with s.at(z=15.2):
            s.ring(30, 20.2, 22.6, 3.6, "grey", bevel=0.5, foot=True)
        for _ in s.around(3, start=30):
            with s.at(z=15.9):
                s.ring(6, 22.0, 23.2, 2.2, "light", start=-22, sweep=44, bevel=0, curved=True, sharp=50)
            with s.at(yaw=60), s.at(21.4, 0, 14.5):
                s.box(4.4, 5.6, 5.0, "hull", top=(0.86, 0.86, 0, 0), bevel=0.6, foot=True)
    return s, dict(texture=512, ao=5.0, roughness=0.42, metallic=0.3)


# MARK: Scrap Ball

GOAL = (65.0, 46.0, 36.0)  # half the opening, its height, how deep it is
RAIL = 32.0  # how far in front of its line the keeper's rail is (BallField.keeperPost)


def ball_goal():
    """A goal: an armoured frame with the side's light round the mouth of it, and a steel net behind. It faces -Y, and its
    origin is on the floor in the middle of its line."""
    s = Shape(101)
    half, high, deep = GOAL
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            with s.at(half + 5.0, 2.0, 0):
                s.box(12.0, 12.0, 7.0, "grey", top=(0.84, 0.84, 0, 0), bevel=0.8)
                with s.at(z=6.4):
                    s.box(8.6, 8.6, high - 2.0, "hull", top=(0.92, 0.92, 0, 0), bevel=1.0, foot=True)
                for z in (13.0, 32.0):
                    with s.at(z=z):
                        s.box(9.8, 9.8, 3.0, "dark", bevel=0.5, foot=True)
            with s.at(half + 0.9, 2.0, 8.0):  # the light on the inside of the post
                s.box(1.2, 3.0, high - 10.0, "light", bevel=0.2, foot=True)
            with s.at(half + 5.0, -2.9, 18.5):
                s.box(3.4, 1.0, 11.0, "accent", bevel=0.25, foot=True)
            # The frame behind: along the floor and up to the bar.
            s.tube([(half + 5.0, 6.0, 3.0), (half + 3.0, deep, 3.0)], 1.9, "dark", sides=8, smooth=1)
            s.tube([(half + 5.0, 4.0, high + 2.0), (half + 3.0, deep * 0.62, high - 5.0), (half + 3.0, deep, 3.0)], 1.5, "steel", sides=8, smooth=5)
    with s.at(0, 2.0, high + 1.0):
        s.box(2 * half + 22.0, 9.6, 8.4, "hull", top=(0.985, 0.8, 0, 0), bevel=1.0, foot=True)
        with s.at(0, 0, -1.0):
            s.box(2 * half - 4.0, 3.0, 1.3, "light", bevel=0.2, foot=True)
        for x in (-44.0, 44.0):
            with s.at(x):
                s.box(5.0, 10.8, 9.4, "dark", top=(0.9, 0.82, 0, 0), bevel=0.6, foot=True)
        with s.at(0, -4.2, 4.2), s.frame(*FRONT):  # a badge: an eye, like the ball's
            s.lathe([(6.6, -1.0), (6.6, 1.4), (5.6, 2.2), (4.6, 1.8)], 20, ["steel", "steel", "dark"], bevel=0)
            s.lathe([(4.7, 0.6), (4.6, 2.0), (2.6, 2.9), (2.3, 2.7), (0, 3.2)], 20, ["light", "light", "dark", "glass"], bevel=0)
    s.tube([(-half - 3.0, deep, 3.0), (half + 3.0, deep, 3.0)], 1.9, "dark", sides=8, smooth=1)
    s.tube([(-half - 3.0, deep * 0.62, high - 5.0), (half + 3.0, deep * 0.62, high - 5.0)], 1.2, "steel", sides=6, smooth=1)

    def back(t):
        """Down the net, from the bar (0) over the top and to the floor (1)."""
        a, b, c = (4.0, high + 2.0), (deep * 0.62, high - 5.0), (deep, 3.0)
        if t < 0.35:
            k = t / 0.35
            return a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k
        k = (t - 0.35) / 0.65
        return b[0] + (c[0] - b[0]) * k + 2.2 * math.sin(math.pi * k), b[1] + (c[1] - b[1]) * k

    for i in range(1, 14):  # the net
        x = -half - 3.0 + (2 * half + 6.0) * i / 14
        s.tube([(x, *back(t / 8)) for t in range(9)], 0.42, "steel", sides=4, smooth=1)
    for k in range(1, 8):
        y, z = back(k / 8)
        s.tube([(-half - 3.0, y, z), (half + 3.0, y, z)], 0.42, "steel", sides=4, smooth=1)
        for side in (-1, 1):
            if k > 2:
                s.tube([(side * (half + 4.0), 6.0, z), (side * (half + 3.0), y, z)], 0.42, "steel", sides=4, smooth=1)
    with s.at(0, 2.0, 0):  # the line
        s.box(2 * half, 3.2, 0.7, "light", bevel=0)
    with s.at(0, -RAIL, 0):  # the keeper's rail: two rods in a groove, with a stop at each end
        s.box(2 * half + 26.0, 8.0, 0.4, "dark", bevel=0)
        for y in (-2.3, 2.3):
            s.tube([(-half - 12.0, y, 0.75), (half + 12.0, y, 0.75)], 0.75, "steel", sides=6, smooth=1)
        for side in (-1, 1):
            with s.at(side * (half + 13.0)):
                s.box(5.0, 10.0, 5.0, "grey", top=(0.8, 0.86, 0, 0), bevel=0.7)
                with s.at(z=4.6):
                    s.box(2.4, 5.0, 0.9, "light", bevel=0.2, foot=True)
    return s, dict(texture=512, ao=7.0, roughness=0.42, metallic=0.25)


def ball_sled():
    """What a keeper stands in: a tray that runs on its goal's rail, as in table football. Its floor is the deck, near enough,
    and the rim goes round its feet."""
    s = Shape(107)
    with s.at(scale=(1, 0.74, 1)):
        s.prism(8, 16.0, 0.6, "dark", turn=22.5, bevel=0)
        s.ring(8, 14.8, 18.8, 2.3, "hull", start=22.5, bevel=0.5)
        with s.at(z=2.1):
            s.ring(8, 16.1, 17.4, 0.7, "light", start=22.5, bevel=0)
    for side in (-1, 1):
        with s.at(side * 17.6):
            s.box(5.4, 10.4, 3.4, "grey", top=(0.78, 0.86, 0, 0), bevel=0.6)
            with s.at(z=3.1):
                s.box(2.6, 5.6, 0.8, "accent", bevel=0.2, foot=True)
    return s, dict(texture=256, ao=3.0, roughness=0.42, metallic=0.3)


def ball_board():
    """The boards round the field, 100 mm of them along X (stretched to fit): low enough to see over, with the side's light along
    the top. The field is at -Y."""
    s = Shape(103)
    s.box(100, 7.0, 3.4, "grey", bevel=0.6)
    with s.at(z=3.4):
        s.box(100, 4.4, 10.4, "dark", bevel=0.5, foot=True)
    with s.at(z=13.4):
        s.box(100, 6.0, 2.6, "hull", top=(1, 0.8, 0, 0), bevel=0.5, foot=True)
    with s.at(0, -2.1, 11.6):
        s.box(100, 1.0, 1.1, "light", bevel=0, foot=True)
    for x in (-37.5, -12.5, 12.5, 37.5):
        with s.at(x, 0, 2.0):
            s.box(4.6, 6.4, 12.4, "hull", top=(0.86, 0.94, 0, 0), bevel=0.6, foot=True)
    for x in (-25.0, 0.0, 25.0):  # kick marks: two strokes a panel
        with s.at(x, -2.2, 6.4), s.frame(*FRONT):
            decal(s, [[(-7.0, -0.7), (6.0, -0.7), (7.0, 0.7), (-6.0, 0.7)]], "accent", 0.12)
    return s, dict(texture=256, ao=4.0, roughness=0.45, metallic=0.25)


MODELS = {"RankPlate": rank_plate, "Bumper": bumper, "Magnet": magnet, "BallGoal": ball_goal, "BallBoard": ball_board,
          "BallSled": ball_sled}
