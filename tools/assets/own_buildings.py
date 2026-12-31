"""The buildings among Palmkeep's own models: both cores, the turret card's gun, both gun towers and the
wreck a fallen one leaves. own_models.py has the conventions and builds them.
"""
import math

from model_kit import FRONT, SIDE, Shape, facing


# MARK: The player's core

def core():
    """The reactor: an armoured plinth, four pylons cupping an energy cell inside an open ring, so the cell
    shows from above as well as between the pylons. CoreSpin (the cell and its rings) turns upright."""
    s = Shape(3)

    def upright(f):
        return abs(f.normal.z) < 0.5

    # Plinth and drum.
    s.prism(8, 55.5, 4.4, "grey", turn=22.5, bevel=1.1)
    with s.at(z=4.4):
        s.prism(8, 50.5, 3.4, "hull", top=0.95, turn=22.5, bevel=0.9)
    with s.at(z=7.8):
        s.prism(8, 39.5, 12.2, "hull", top=0.9, turn=22.5, bevel=1.0, inset=[(upright, 2.4, -0.9, "grey")])
    with s.at(z=20.0):
        s.prism(8, 33.0, 1.8, "dark", turn=22.5, bevel=0.6)

    # Front: a turbine intake over a service pad; louvres on the other three sides.
    with s.at(0, -34.6, 13.9, pitch=-16), s.frame(*FRONT):
        s.ring(12, 5.0, 7.0, 1.7, "steel", top0=5.6, top1=6.6, bevel=0.35)
        s.prism(12, 5.2, 0.2, "dark", bevel=0)
        for _ in s.around(6):
            with s.at(3.1, 0, 0.35, pitch=32):
                s.box(4.2, 1.9, 0.35, "steel", bevel=0)
        s.prism(6, 1.7, 1.5, "accent", top=0.6, bevel=0.3)
    for yaw in (90, 180, 270):
        with s.at(yaw=yaw), s.at(0, -34.0, 13.9, pitch=-16):
            s.vent(17, 6.6, 4)
    with s.at(0, -43.6, 7.6):
        s.box(17, 9.5, 1.4, "grey", bevel=0.5)
        for k in range(5):
            with s.at(-5.6 + 2.8 * k, 0, 1.4):
                s.box(1.0, 7.0, 0.45, "dark", bevel=0)
        for side in (-1, 1):
            with s.at(side * 10.4, 0, -0.2):
                s.box(2.2, 10.5, 3.0, "dark", bevel=0.5)
                with s.at(0, 0, 3.0):
                    s.box(0.9, 6.5, 0.4, "light", bevel=0)

    # Twin coolant tanks on each side, piped into the drum.
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            for y in (-5.4, 5.4):
                with s.at(43.6, y, 7.6):
                    s.lathe([(4.6, 0), (4.6, 2.4), (5.1, 2.6), (5.1, 4.2), (4.6, 4.4), (4.6, 5.6), (4.6, 9.4), (4.6, 10.6), (5.1, 10.8),
                             (5.1, 12.2), (4.5, 12.4), (3.5, 15.6), (1.6, 16.6), (1.6, 18.4)], 9,
                            ["hull", "dark", "dark", "dark", "hull", "accent", "hull", "dark", "dark", "dark", "hull", "hull", "steel"],
                            bevel=0)
                s.tube([(43.6, y, 25.4), (41.4, y * 0.95, 27.4), (36.5, y * 0.85, 26.4), (31.0, y * 0.75, 21.0)], 1.15, "copper", sides=5, smooth=2)

    # Generator at the back, its two mains running up to the ring.
    with s.at(0, 42.6, 7.4):
        s.box(23, 9.5, 13.5, "grey", top=(0.92, 0.8, 0, -0.6), bevel=0.9)
        for k in range(4):
            with s.at(-6.9 + 4.6 * k, -0.4, 13.4):
                s.box(2.4, 5.8, 1.0, "dark", bevel=0)
    for x in (-6.4, 6.4):
        s.tube([(x, 40.5, 19.5), (x, 38.5, 32), (x * 0.95, 34.0, 48), (x * 0.9, 25.5, 62.5)], 1.7, "rubber", sides=6, smooth=2)
        with s.at(x, 39.9, 25.2, pitch=8):
            s.prism(6, 2.6, 2.4, "steel", bevel=0.3)

    # Four pylons, armoured at the foot and the shoulder, the side's colour between.
    for _ in s.around(4, start=45):
        with s.at(0, 4.0), s.frame(*FRONT):
            s.extrude([(51, 4), (52, 11), (46, 20.5), (37.6, 33), (33.8, 46), (32.6, 60), (28.6, 80), (23.4, 81), (24.8, 60), (26.6, 46),
                       (29.6, 32), (32, 21), (32, 4)], 8.0, "grey", bevel=0.7,
                      inset=[(facing((0, 0, 1)), 1.6, -0.9, "dark"), (facing((0, 0, -1)), 1.6, -0.9, "dark")])
        with s.at(0, 6.2), s.frame(*FRONT):
            s.extrude([(53.6, 3.6), (54.4, 11.8), (48.3, 21.6), (43.4, 29), (39.6, 26.6), (45, 17.4), (46.4, 10.5), (46.4, 3.6)], 12.4, "hull",
                      bevel=0.9, foot=True)
        with s.at(0, 5.5), s.frame(*FRONT):
            s.extrude([(36.4, 47), (35.2, 61.5), (30.6, 83), (26.6, 90), (22.4, 90), (22.4, 82), (27.6, 76), (30.8, 60), (32.0, 47)], 11.0,
                      "hull", bevel=0.9, foot=True)
        s.bar((41.7, 0, 27.3), (36.2, 0, 43.0), 5.0, 1.4, "accent", up=(1, 0, 0.4), sink=0.2, bevel=0.35)
        s.bar((54.0, 0, 12.4), (49.6, 0, 19.5), 3.4, 1.2, "dark", up=(1, 0, 0.6), sink=0.5, bevel=0.3)
        s.bar((53.5, 0, 13.2), (50.1, 0, 18.7), 1.3, 1.6, "light", up=(1, 0, 0.6), sink=0.5, bevel=0)
        s.bar((34.6, 0, 64.3), (32.0, 0, 76.4), 1.3, 1.0, "light", up=(1, 0, 0.2), sink=0.5, bevel=0)
        # A clamp reaching down from the ring to the top of the cell.
        s.bar((23.5, 0, 75.5), (9.0, 0, 64.6), 3.6, 2.8, "hull", up=(0, 0, 1), sink=1.4, bevel=0.5, foot=True)
        s.bar((10.6, 0, 65.6), (5.2, 0, 61.4), 1.9, 1.7, "dark", up=(0, 0, 1), sink=0.8, bevel=0)
        # A conduit across the deck from its foot to the cell.
        s.bar((31, 0, 21.6), (14, 0, 21.6), 3.2, 1.8, "grey", bevel=0.4)

    # The ring that ties them together, high enough to see the cell under it.
    with s.at(z=73.6):
        s.ring(16, 18.0, 25.2, 5.6, "hull", top0=19.0, top1=23.6, turn=11.25, bevel=0.8, foot=True)
        with s.at(z=1.4):
            s.ring(16, 17.2, 19.4, 2.4, "dark", turn=11.25, bevel=0)
        for _ in s.around(4):
            s.bar((24.8, 0, 0.9), (23.8, 0, 4.7), 8.5, 1.4, "accent", up=(1, 0, 0.3), sink=0.5, bevel=0.4)

    # The seat under the cell.
    with s.at(z=21.4):
        s.lathe([(16.5, 0), (16.5, 1.8), (11.5, 3.4), (8.6, 6.0), (4.6, 7.4)], 12, "steel", bevel=0.4)
        for _ in s.around(4):
            with s.at(13.6, 0, 1.4):
                s.box(4.2, 5.0, 2.4, "dark", top=0.8, bevel=0.35)

    # The cell: a bright spindle in a cage of four fins, a ring riding round it at a tilt.
    with s.child("CoreSpin", (0, 0, 45)):
        with s.at(z=45):
            s.lathe([(2.6, -16), (5.6, -11.5), (7.6, -3), (7.6, 4), (5.6, 11.5), (2.6, 16)], 10, "light", bevel=0)
            for _ in s.around(4, start=45):
                with s.at(0, 1.5), s.frame(*FRONT):
                    s.extrude([(3.4, -16), (7.6, -14.4), (11.0, -8.6), (12.0, 0), (11.0, 8.6), (7.6, 14.4), (3.4, 16), (6.6, 10.8), (8.8, 3.6),
                               (8.8, -3.6), (6.6, -10.8)], 3.0, "accent", bevel=0.5, foot=True)
            with s.at(pitch=20):
                with s.at(z=-1.2):
                    s.ring(18, 17.0, 19.4, 2.4, "hull", bevel=0)
                for i in s.around(3):
                    with s.at(18.2, 0, -2.0):
                        s.box(4.0, 5.4, 4.0, "steel", bevel=0.6, foot=True)
    return s, dict(texture=1024, ao=16.0, roughness=0.42, metallic=0.2)


# MARK: The slingshot on the player's core

def sling():
    """The fork that stands on the core's pylons, its origin the core's: two armoured prongs on the front pair,
    tied by a yoke, and a cup on each of the back pair for the shockbots that wait. The game hangs the pouch at
    (0, -16, 118) and runs its bands from the rollers at (+-27, -10, 128); the shockbots (r 10.5) sit in the cups
    with their middles at (+-19.5, 19.5, 103)."""
    s = Shape(15)
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            # Clamped over the front pylon's shoulder.
            with s.at(yaw=-45), s.at(25.4, 0, 79.6):
                s.box(11.6, 14.2, 9.4, "dark", top=(0.9, 0.94, -0.4, 0), bevel=0.7, foot=True)
                with s.at(0.2, 0, 2.4):
                    s.box(12.6, 15.4, 3.4, "grey", bevel=0.5, foot=True)
                for y in (-5.4, 5.4):
                    with s.at(6.2, y, 4.1), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                        s.bolt(0, 0, 0, r=1.1, h=0.7)
                with s.at(-0.6, 0, 9.0):
                    s.prism(8, 6.2, 2.4, "steel", top=0.9, turn=22.5, bevel=0.5)
            # The prong: a bone bent out and back in, with a joint at each bend.
            a, b, c, d = (17.6, -17.6, 90.0), (25.6, -15.2, 101.5), (30.2, -12.2, 115.0), (27.0, -10.0, 128.0)
            s.tube([a, b, c, d], 2.3, "dark", sides=8, smooth=3)
            for p, r in ((b, 3.9), (c, 3.5)):
                with s.at(p[0], p[1] - 3.3, p[2]), s.frame((1, 0, 0), (0, 0, -1), (0, 1, 0)):
                    s.prism(12, r, 6.6, "steel", bevel=0.4, foot=True)
                    with s.at(z=-0.5):
                        s.prism(8, r * 0.55, 0.9, "dark", turn=22.5, bevel=0, foot=True)

            def between(p, q, u, v):
                return tuple(p[i] + (q[i] - p[i]) * u for i in range(3)), tuple(p[i] + (q[i] - p[i]) * v for i in range(3))

            # Armour lapped up its outside, the side's colour on the last plate.
            for (p, q), out, w, h, paint in (((a, b), (0.8, 0.1, -0.6), 9.4, 4.4, "hull"), ((b, c), (1, 0.1, -0.35), 8.4, 4.0, "hull"),
                                             ((c, d), (1, 0.1, 0.25), 7.0, 3.6, "hull")):
                e, g = between(p, q, 0.12, 0.90)
                s.bar(e, g, w, h, paint, up=out, sink=-0.6, bevel=0.8, foot=True, top=(0.86, 0.74, 0, 0))
            for (p, q), out, off in (((b, c), (1, 0.1, -0.35), -4.1), ((c, d), (1, 0.1, 0.25), -3.7)):
                e, g = between(p, q, 0.28, 0.74)
                s.bar(e, g, 3.4, 1.0, "accent", up=out, sink=off, bevel=0.3)
            # A light up the edge that faces you.
            e, g = between(b, c, 0.2, 0.84)
            s.bar(e, g, 1.3, 0.9, "light", up=(0, -1, 0.2), sink=-1.9, bevel=0)
            # The roller its band runs from.
            with s.at(27.0, -14.6, 128.0), s.frame((1, 0, 0), (0, 0, -1), (0, 1, 0)):
                s.lathe([(1.6, 0), (4.0, 0.6), (4.0, 2.2), (2.7, 3.2), (2.7, 6.0), (4.0, 7.0), (4.0, 8.6), (1.6, 9.2)], 12,
                        ["steel", "hull", "hull", "dark", "hull", "hull", "steel"], bevel=0)
                with s.at(z=-0.5):
                    s.prism(12, 2.1, 0.8, "light", bevel=0, foot=True)
            # A cup on the back pylon: three claws round a dish.
            with s.at(yaw=45), s.at(25.0, 0, 80.0):
                s.box(11.0, 13.4, 8.4, "dark", top=(0.86, 0.9, 0, 0), bevel=0.7, foot=True)
                with s.at(0.2, 0, 2.2):
                    s.box(12.0, 14.6, 3.0, "grey", bevel=0.5, foot=True)
            with s.at(19.5, 19.5, 87.6):
                s.lathe([(4.8, 0), (4.2, 2.6), (8.2, 6.2), (9.6, 9.0), (9.6, 10.6), (8.5, 10.6), (7.2, 7.6), (3.6, 5.4), (0, 5.0)], 14,
                        ["steel", "steel", "hull", "accent", "hull", "dark", "dark", "dark"], bevel=0)
                for _ in s.around(3, start=45):
                    s.bar((8.4, 0, 4.4), (11.2, 0, 14.6), 3.6, 1.7, "hull", up=(1, 0, -0.3), sink=0.6, bevel=0.45, foot=True, top=(0.9, 0.7, 0, 0))
    # The yoke that ties the prongs, under where the pouch hangs.
    s.bar((-13.5, -18.4, 87.2), (13.5, -18.4, 87.2), 5.6, 4.6, "grey", up=(0, -1, 0.25), sink=2.4, bevel=0.6, foot=True)
    with s.at(0, -20.3, 87.4, pitch=-14), s.frame(*FRONT):
        s.extrude([(-9.0, -3.4), (9.0, -3.4), (11.0, 0), (8.0, 4.4), (-8.0, 4.4), (-11.0, 0)], 2.4, "hull", top=(0.9, 0.84, 0, 0), bevel=0.6, foot=True)
        with s.at(0, 0.5, 2.2):
            s.box(9.6, 1.5, 0.7, "light", bevel=0)
    return s, dict(texture=512, ao=10.0, roughness=0.42, metallic=0.2, floor=False)


def sling_pouch():
    """What you pinch: a low cradle behind a shockbot, which looks out over it (its middle is the origin), an eye on each
    side for a band at (+-10.8, -1, 0), and a tab for thumb and finger."""
    s = Shape(16)
    s.plate(12.6, 12.6, 12.6, 1.4, "rubber", across=(-168, -12), up=(-42, 5), n=12, rings=5)
    s.plate(13.7, 13.7, 13.7, 1.5, "hull", across=(-128, -52), up=(-34, 1), n=8, rings=4)
    for side in (-1, 1):
        s.plate(13.4, 13.4, 13.4, 1.3, "accent", across=(-90 + side * 45, -90 + side * 60) if side > 0 else (-150, -135), up=(-30, -2), n=3, rings=3)
        with s.at(side * 10.2, -1.0, 0), s.frame((0, 0, 1), (0, side, 0), (side, 0, 0)):  # the band's eye
            s.lathe([(3.0, 0), (3.0, 2.2), (1.7, 2.8), (1.7, 3.4)], 10, "steel", bevel=0, foot=True)
    # The tab, ribbed so it reads as something to hold.
    with s.at(0, -12.6, -1.0), s.frame(*FRONT):
        s.extrude([(-4.6, -3.4), (4.6, -3.4), (5.4, 0), (4.6, 3.4), (-4.6, 3.4), (-5.4, 0)], 8.2, "dark", top=(0.86, 0.8, 0, 0), bevel=0.7, foot=True)
        for z in (2.6, 4.6, 6.6):
            with s.at(0, 0, z):
                s.box(9.4, 7.0, 0.8, "rubber", bevel=0.2, foot=True)
        with s.at(0, 0, 8.0):
            s.prism(6, 1.9, 0.7, "light", bevel=0)
    return s, dict(texture=256, ao=7.0, roughness=0.45, metallic=0.15, floor=False)


# MARK: The Rogue AI's core

def enemy_core():
    """Theirs: a black claw closing on a red shard. One horn behind and two in front, so the gap between them
    faces you, with a scowl on the plinth under it. CoreSpin (the shard and its splinters) turns upright."""
    s = Shape(9)

    def upright(f):
        return abs(f.normal.z) < 0.5

    # Plinth: a hexagon, a flat side to the front, standing on six talons.
    s.prism(6, 42, 4.0, "grey", bevel=1.0)
    with s.at(z=4.0):
        s.prism(6, 38.5, 6.0, "dark", top=0.88, bevel=0.9, inset=[(upright, 1.7, -0.7, "rubber")])
    with s.at(z=10.0):
        s.prism(6, 31.5, 1.8, "grey", bevel=0.6)
    for _ in s.around(6):
        with s.at(0, 4.5), s.frame(*FRONT):
            s.extrude([(34, 0), (49.5, 0), (47, 4.2), (40.5, 10.2), (34, 10.2)], 9.0, "dark", bevel=0.8, foot=True)
        s.bar((46.6, 0, 4.9), (41.0, 0, 10.0), 3.4, 1.1, "accent", up=(1, 0, 1), sink=0.4, bevel=0.3)

    # The throat the shard rose out of.
    with s.at(z=11.4):
        s.ring(18, 13.5, 21.5, 4.0, "dark", top0=15.5, top1=19.0, bevel=0.6)
        s.prism(18, 14.6, 1.0, "rubber", bevel=0)
        s.ring(18, 9.5, 12.5, 1.9, "light", bevel=0)
        s.lathe([(9.0, 0), (7.0, 4.0), (2.2, 9.0), (0, 11.5)], 6, "dark", bevel=0.3, curved=False)
        for _ in s.around(6, start=30):  # ribs over its rim
            with s.at(17.4, 0, 0.4):
                s.box(9.0, 2.6, 4.6, "grey", top=(0.7, 0.8, -0.8, 0), bevel=0.4)

    # Three horns: a bone, and three plates lapped along it.
    for _ in s.around(3, start=90):
        with s.at(0, 2.8), s.frame(*FRONT):
            s.extrude([(41, 6), (45, 16), (45.5, 32), (42, 50), (35, 68), (25, 85), (13, 99), (20, 82), (29, 65), (35, 48), (37.5, 32),
                       (36, 18), (31, 8)], 5.6, "grey", bevel=0.6)
        with s.at(0, 6.4), s.frame(*FRONT):
            s.extrude([(37, 4), (46.5, 4), (50, 15), (50.5, 28), (46, 37), (41, 33), (40, 18)], 12.8, "dark", bevel=1.0, foot=True,
                      inset=[(facing((0, 0, 1)), 2.0, -0.7, "rubber"), (facing((0, 0, -1)), 2.0, -0.7, "rubber")])
        with s.at(0, 5.0), s.frame(*FRONT):
            s.extrude([(48.8, 38), (47, 53), (40.5, 67.5), (34.5, 63.5), (39.5, 50), (41.8, 40)], 10.0, "dark", bevel=0.9, foot=True)
        with s.at(0, 3.7), s.frame(*FRONT):
            s.extrude([(39.5, 70), (30, 87.5), (10, 107), (20.5, 84.5), (31, 67)], 7.4, "dark", bevel=0.8, foot=True)
        s.bar((50.2, 0, 16.5), (50.6, 0, 27.0), 5.4, 1.3, "accent", up=(1, 0, 0), sink=0.5, bevel=0.35)
        s.bar((48.4, 0, 41.5), (47.0, 0, 52.0), 4.0, 1.2, "accent", up=(1, 0, 0.2), sink=0.5, bevel=0.35)
        s.bar((38.4, 0, 72.5), (30.4, 0, 86.4), 1.8, 1.2, "light", up=(1, 0, 0.6), sink=0.5, bevel=0)
        s.bar((37.0, 0, 20.0), (38.4, 0, 31.5), 2.4, 1.0, "light", up=(-1, 0, 0.1), sink=0.4, bevel=0)
        for y in (-3.4, 3.4):  # mains from the throat up its inside
            s.tube([(20, y * 0.7, 13.5), (28, y, 14.0), (35.2, y, 21.0), (36.6, y, 34.0), (34.0, y * 0.8, 48.0)], 1.15, "rubber", sides=5, smooth=2)

    # The scowl: a snout on the front, two slits and a row of teeth.
    with s.at(0, -28, 2.0), s.frame(*FRONT):
        s.extrude([(-14.5, 0), (14.5, 0), (18.5, 8.5), (13, 19.5), (-13, 19.5), (-18.5, 8.5)], 11.5, "dark", top=(0.9, 0.88, 0, 0.8),
                  bevel=1.0, inset=[(facing((0, 0, 1)), 1.6, -0.9, "rubber")])
        for side in (-1, 1):
            s.bar((side * 11.4, 14.6, 10.8), (side * 3.0, 9.6, 10.8), 2.8, 1.0, "light", up=(0, 0, 1), sink=0.3, bevel=0)
        for k in range(5):
            with s.at(-6.8 + 3.4 * k, 4.2, 10.4):
                s.box(1.9, 4.2, 1.1, "steel", bevel=0)

    # Exhausts on the other two open sides.
    for yaw in (120, 240):
        for x in (-6.2, 6.2):
            with s.at(yaw=yaw), s.at(x, -36.5, 3.0, pitch=8):
                s.lathe([(4.3, 0), (4.3, 5.5), (4.9, 5.7), (4.9, 7.6), (4.3, 7.8), (4.3, 9.6), (4.3, 16.0), (4.9, 16.2), (4.9, 19.4), (3.1, 19.8), (3.1, 17.5)], 9,
                        ["grey", "dark", "dark", "dark", "grey", "accent", "dark", "dark", "dark", "rubber"], bevel=0)

    # The shard, and three black splinters riding round it.
    with s.child("CoreSpin", (0, 0, 52)):
        with s.at(z=52):
            s.lathe([(0, -26), (8.2, -4), (6.4, 13), (0, 25)], 6, "light", bevel=0)
            for _ in s.around(3, start=30):
                with s.at(0, 2.6), s.frame(*FRONT):
                    s.extrude([(8.4, -17), (14.0, -7), (15.5, 5), (9.6, 21), (11.0, 5), (10.0, -6)], 5.2, "dark", bevel=0.6, foot=True)
                s.bar((14.2, 0, -5.6), (15.4, 0, 4.0), 2.2, 1.0, "accent", up=(1, 0, 0), sink=0.4, bevel=0.25)
    return s, dict(texture=1024, ao=16.0, roughness=0.42, metallic=0.3)


# MARK: The turret card's gun

def turret():
    """A gun you drop on your half: a low ring mount on four feet, and a twin-barrelled head (TurretHead) that
    swings round to aim. Its shots leave over the top of it."""
    s = Shape(8)
    s.prism(8, 24.5, 3.0, "grey", turn=22.5, bevel=0.8)
    with s.at(z=3.0):
        s.prism(8, 20.5, 3.0, "hull", top=0.9, turn=22.5, bevel=0.7)
    for i in s.around(4, start=45):
        with s.at(0, 5.0), s.frame(*FRONT):
            s.extrude([(17, 0), (29.5, 0), (30, 2.6), (25.5, 7.2), (17, 7.8)], 10.0, "hull", bevel=0.8,
                      inset=[(facing((0, 0, 1)), 1.4, -0.5, "grey"), (facing((0, 0, -1)), 1.4, -0.5, "grey")])
        s.bar((28.8, 0, 4.0), (25.2, 0, 7.4), 6.4, 1.2, "accent", up=(1, 0, 1), sink=0.45, bevel=0.3)
        s.bolt(21.6, 0, 7.4, r=1.3)
    for _ in s.around(4):  # shell trays between the feet
        with s.at(20.5, 0, 2.4):
            s.box(4.0, 8.0, 2.6, "dark", top=(0.7, 0.9, -0.5, 0), bevel=0.4)
    with s.at(z=6.0):  # the ring it turns on
        s.ring(20, 11.0, 16.4, 1.8, "steel", top1=15.4, bevel=0.35)
        s.prism(12, 11.4, 1.2, "dark", bevel=0)

    with s.child("TurretHead", (0, 0, 7.6)):
        with s.at(z=7.6):
            s.prism(12, 13.6, 2.4, "dark", top=0.94, bevel=0.5)
            # The body between two cheek plates.
            with s.at(0, 0.5, 2.0):
                s.box(15, 21, 13.0, "hull", top=(0.78, 0.72, 0, 1.2), bevel=1.0, foot=True)
            for side in (-1, 1):
                with s.at(scale=(side, 1, 1)):
                    with s.at(7.6), s.frame(*SIDE):
                        s.extrude([(-10, 2.0), (-12.5, 8.5), (-7.5, 16.0), (5.5, 17.0), (12, 10.5), (11.5, 2.0)], 3.4, "grey", bevel=0.6,
                                  inset=[(facing((0, 0, 1)), 1.7, -0.6, "dark")])
                    with s.at(11.0, 0, 9.6), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):  # the trunnion it tilts on
                        s.prism(10, 3.6, 1.2, "steel", top=0.85, bevel=0.3)
                    # A barrel: shroud, tube, brake.
                    with s.at(4.3, -7.5, 9.8), s.frame(*FRONT):
                        s.prism(8, 3.7, 9.0, "dark", top=0.9, turn=22.5, bevel=0.5)
                        s.prism(8, 2.1, 23.5, "steel", turn=22.5, bevel=0)
                        with s.at(z=20.0):
                            s.prism(8, 3.0, 5.2, "grey", turn=22.5, bevel=0.45, foot=True)
                            s.prism(8, 1.5, 5.4, "rubber", turn=22.5, bevel=0)
                        with s.at(z=10.6):
                            s.prism(8, 2.7, 1.6, "accent", turn=22.5, bevel=0.25, foot=True)
            # The sight between the barrels, and a lit plate on top.
            with s.at(0, -8.5, 14.6), s.frame(*FRONT):
                s.box(5.6, 4.6, 3.6, "dark", bevel=0.5, foot=True)
                with s.at(z=3.4):
                    s.prism(8, 1.6, 0.6, "light", turn=22.5, bevel=0)
            with s.at(0, 1.6, 14.4):
                s.box(8.4, 12.5, 1.8, "accent", top=(0.88, 0.9, 0, 0), bevel=0.4)
                for y in (-3.4, 0, 3.4):
                    with s.at(0, y, 1.6):
                        s.box(5.2, 1.2, 0.5, "dark", bevel=0)
            # The ammunition drum behind, feeding both guns.
            with s.at(-8.4, 12.6, 8.6), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                s.lathe([(3.0, 0), (5.4, 0.9), (5.4, 4.6), (5.4, 6.6), (5.4, 10.2), (5.4, 12.2), (5.4, 15.9), (3.0, 16.8)], 12,
                        ["steel", "grey", "accent", "grey", "accent", "grey", "steel"], bevel=0)
            for x in (-6.0, 6.0):
                s.tube([(x, 13.0, 13.6), (x * 1.02, 8.0, 17.6), (x * 0.95, 1.0, 17.4), (x * 0.8, -4.0, 14.4)], 1.25, "rubber", sides=6, smooth=3)
    return s, dict(texture=512, ao=10.0, roughness=0.42, metallic=0.2)


# MARK: The gun tower

def gun_tower():
    """Either side's turret: a buttressed pylon with a flared head. The gunner stands on the grip plate,
    whose top is at z = 72 exactly, with 14.6 mm clear round the middle."""
    s = Shape(4)
    s.prism(8, 23.6, 3.0, "grey", turn=22.5, bevel=0.8)
    with s.at(z=3.0):
        s.prism(8, 19.6, 2.4, "hull", top=0.93, turn=22.5, bevel=0.6)

    # The shaft: four recessed faces, a light down the front one, the hoist up the back.
    with s.at(z=5.0):
        s.prism(8, 10.8, 50, "hull", top=0.8, turn=22.5, bevel=0.7,
                inset=[(lambda f: abs(f.normal.z) < 0.5 and max(abs(f.normal.x), abs(f.normal.y)) > 0.95, 1.4, -0.7, "grey")])
    s.bar((0, -9.35, 21), (0, -8.45, 47), 2.6, 0.9, "dark", up=(0, -1, 0), sink=0.5, bevel=0)
    s.bar((0, -9.3, 22.2), (0, -8.5, 45.8), 1.1, 0.9, "light", up=(0, -1, 0), sink=0.1, bevel=0)
    s.bar((0, 9.6, 5), (0, 8.2, 57), 4.4, 1.6, "dark", up=(0, 1, 0), sink=0.5, bevel=0.3)
    for z in (13, 21, 29, 45, 53):
        with s.at(0, 11.0 - z * 0.027, z):
            s.box(5.6, 1.4, 1.2, "steel", bevel=0)
    with s.at(0, 11.4, 33.4):
        s.box(6.4, 4.4, 7.4, "grey", bevel=0.6, foot=True)
        with s.at(0, 0, 2.6):
            s.box(6.9, 4.9, 1.8, "accent", bevel=0.3, foot=True)
    for x, paint in ((-1, "rubber"), (1, "copper")):
        s.tube([(x * 15.5, 4.6, 4.6), (x * 11.4, 3.6, 9.0), (x * 9.7, 2.4, 24), (x * 9.0, 2.2, 44), (x * 10.6, 2.4, 58)], 0.95, paint, sides=5, smooth=2)

    # Four legs, armoured at the foot.
    for _ in s.around(4, start=45):
        with s.at(0, 2.2), s.frame(*FRONT):
            s.extrude([(21, 3), (21.6, 8), (14.6, 24), (11.6, 39), (8, 39), (8, 3)], 4.4, "grey", bevel=0.5)
        with s.at(0, 3.3), s.frame(*FRONT):
            s.extrude([(22.8, 2.4), (23.4, 8.4), (17.4, 21.6), (14.4, 20.2), (18.6, 8.4), (18.6, 2.4)], 6.6, "hull", bevel=0.6, foot=True)
        s.bar((22.5, 0, 10.4), (18.2, 0, 20.0), 4.2, 1.0, "accent", up=(1, 0, 0.5), sink=0.35, bevel=0.25)

    # A collar where the legs meet the shaft.
    with s.at(z=38.0):
        s.prism(8, 12.0, 4.4, "dark", turn=22.5, bevel=0.6, foot=True)
        for _ in s.around(4):
            with s.at(11.0, 0, 0.6):
                s.box(1.5, 6.6, 3.2, "accent", bevel=0.35, foot=True)

    # The head: brackets carrying an octagonal platform.
    with s.at(z=53.0):
        s.lathe([(8.6, 0), (9.6, 3.0), (15.4, 11.0), (17.0, 12.4), (17.0, 14.8)], 8, "grey", turn=22.5, bevel=0.5, curved=False)
    for _ in s.around(4, start=45):
        with s.at(0, 1.7), s.frame(*FRONT):
            s.extrude([(8.0, 47), (9.8, 47), (17.8, 60.5), (17.8, 66.5), (15.4, 66.5), (8.0, 56)], 3.4, "hull", bevel=0.5, foot=True)
    with s.at(z=67.2):
        s.prism(8, 18.8, 4.2, "hull", turn=22.5, bevel=0.6, foot=True)
    with s.at(z=71.4):
        s.prism(8, 15.6, 0.6, "dark", turn=22.5, bevel=0)
    for i in s.around(8):
        # Parapet plates with gaps between them; the four main ones carry the side's colour.
        with s.at(16.2, 0, 71.0):
            s.box(2.6, 9.6 if i % 2 == 0 else 7.6, 4.6 if i % 2 == 0 else 3.4, "hull", bevel=0.5)
            if i % 2 == 0:
                with s.at(0.1, 0, 0.5):  # a saddle of it over the plate, seen from above and outside
                    s.box(3.3, 6.0, 4.6, "accent", bevel=0.35)
    for x in (-1, 1):  # lamps under the front corners
        with s.at(x * 6.2, -16.6, 67.4, yaw=x * 18):
            s.box(3.2, 2.2, 2.4, "dark", bevel=0.35, foot=True)
            with s.at(0, -1.1, 0.6):
                s.box(2.0, 0.5, 1.2, "light", bevel=0)
    return s, dict(texture=512, ao=11.0, roughness=0.42, metallic=0.2)


def enemy_tower():
    """Their turret: a black spire in three talons that close round the platform. The same size as gun_tower:
    the platform's top at z = 72 exactly, 14.6 mm clear round the middle."""
    s = Shape(12)

    def upright(f):
        return abs(f.normal.z) < 0.5

    # The core's hexagon again, a flat side to the front, and a spire of recessed faces on it.
    s.prism(6, 23.6, 3.0, "grey", bevel=0.8)
    with s.at(z=3.0):
        s.prism(6, 19.6, 3.4, "dark", top=0.88, bevel=0.6)
    with s.at(z=5.0):
        s.prism(6, 12.4, 52, "dark", top=0.74, bevel=0.7, inset=[(upright, 1.7, -0.8, "rubber")])
    for _ in s.around(3):  # a light up each open face
        s.bar((0, -9.9, 15), (0, -8.9, 34), 1.5, 0.9, "light", up=(0, -1, 0), sink=0.2, bevel=0)
        for y, z in ((-10.1, 13.2), (-8.9, 35.4)):
            s.bar((-2.6, y, z), (2.6, y, z), 1.8, 1.3, "grey", up=(0, -1, 0), sink=0.4, bevel=0.3)

    # Three talons: a bone, and three plates lapped along it, the last ending in a claw over the platform's edge.
    for _ in s.around(3, start=90):
        with s.at(0, 2.0), s.frame(*FRONT):
            s.extrude([(20, 3), (21.6, 9), (16.0, 25), (13.0, 39), (14.4, 51), (19.4, 63), (19.4, 70), (16.0, 68), (9.0, 55), (7.6, 40),
                       (8.0, 5)], 4.0, "grey", bevel=0.5)
        with s.at(0, 3.9), s.frame(*FRONT):
            s.extrude([(16.5, 1.6), (23.4, 1.6), (24.4, 7.6), (19.2, 22.6), (15.4, 20.6), (18.2, 8.6)], 7.8, "dark", bevel=0.8, foot=True)
        with s.at(0, 3.0), s.frame(*FRONT):
            s.extrude([(18.6, 23.6), (15.0, 38.6), (11.6, 38.0), (14.6, 22.0)], 6.0, "dark", bevel=0.6, foot=True)
        with s.at(0, 2.7), s.frame(*FRONT):
            s.extrude([(14.6, 42.5), (16.8, 51.0), (22.4, 62.0), (23.8, 70.0), (19.8, 71.0), (17.6, 64.5), (12.2, 53.5), (11.2, 43.5)],
                      5.4, "dark", bevel=0.6, foot=True)
        s.solid([(23.4, -2.3, 69), (23.4, 2.3, 69), (20.0, 2.3, 69), (20.0, -2.3, 69), (18.8, 0, 83)],
                [(3, 2, 1, 0), (0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)], "dark", bevel=0.35, foot=True)
        s.bar((23.4, 0, 9.6), (19.8, 0, 20.2), 3.8, 1.1, "accent", up=(1, 0, 0.4), sink=0.35, bevel=0.3)
        s.bar((17.6, 0, 52.0), (21.6, 0, 60.4), 2.8, 1.1, "accent", up=(1, 0, -0.5), sink=0.45, bevel=0.3)
        s.bar((22.8, 0, 70.9), (20.9, 0, 76.6), 1.2, 1.0, "light", up=(1, 0, 0.35), sink=0.6, bevel=0)
    with s.at(z=38.6):  # the band that ties them
        s.prism(6, 13.2, 4.0, "grey", bevel=0.6, foot=True)

    # The platform, and a scowl hung under its front edge.
    with s.at(z=53.0):
        s.lathe([(8.6, 0), (9.8, 3.4), (16.4, 11.4), (17.8, 12.8), (17.8, 14.8)], 6, "grey", bevel=0.5, curved=False)
    with s.at(z=67.2):
        s.prism(6, 19.6, 4.2, "dark", bevel=0.6, foot=True)
    with s.at(z=71.4):
        s.prism(6, 17.0, 0.3, "grey", bevel=0, inset=[(facing((0, 0, 1)), 1.6, 0.3, "dark")])
    with s.at(0, -11.0, 56.4), s.frame(*FRONT):
        s.extrude([(-5.6, 0), (5.6, 0), (8.6, 4.6), (8.0, 11.6), (-8.0, 11.6), (-8.6, 4.6)], 7.2, "dark", top=(0.9, 0.9, 0, 0.6), bevel=0.6,
                  inset=[(facing((0, 0, 1)), 1.0, -0.5, "rubber")])
        for side in (-1, 1):
            s.bar((side * 5.8, 9.4, 6.8), (side * 1.4, 6.2, 6.8), 1.9, 0.9, "light", up=(0, 0, 1), sink=0.3, bevel=0)
        for k in range(4):
            with s.at(-2.7 + 1.8 * k, 2.0, 6.5):
                s.box(1.1, 2.4, 0.8, "steel", bevel=0)

    # Fangs along the three open edges: the middle one carries their colour.
    for _ in s.around(3, start=30):
        for y, h in ((-5.2, 4.4), (0, 6.4), (5.2, 4.4)):
            with s.at(16.6, y, 70.6), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                s.extrude([(-2.1, 0), (2.1, 0), (1.7, h * 0.55), (0, h), (-1.7, h * 0.55)], 1.9, "accent" if y == 0 else "dark", bevel=0.4, foot=True)

    # Mains from the foot to the platform, either side of the back talon.
    for x in (-1, 1):
        s.tube([(x * 9.0, 14.0, 5.0), (x * 7.6, 10.6, 11.0), (x * 6.4, 8.6, 26.0), (x * 6.0, 8.0, 42.0), (x * 7.6, 10.4, 58.0)], 1.05,
               "rubber" if x < 0 else "copper", sides=5, smooth=2)
    return s, dict(texture=512, ao=11.0, roughness=0.42, metallic=0.3)


def wreck():
    """What a fallen tower leaves (a core leaves the same, bigger): a snapped stump still burning inside, on a
    plinth broken in three, and what came down round it. Low, since robots walk over it, and nobody's colours."""
    s = Shape(23)
    rng = s.rng

    def rim(a):
        """How far the octagonal plinth reaches in direction a (degrees)."""
        return 21.8 / math.cos(math.radians((a + 22.5) % 45 - 22.5))

    def polar(r, a):
        return r * math.cos(math.radians(a)), r * math.sin(math.radians(a))

    # The plinth. Neighbours share the ragged line between them, so they fit, then each is moved.
    cracks = [(a, [polar(3, a), polar(9, a + rng.uniform(6, 14)), polar(14, a - rng.uniform(5, 10)), polar(18, a + rng.uniform(2, 6)),
                   polar(rim(a), a)]) for a in (38, 172, 281)]
    for i, (push, tip) in enumerate(((0.3, 0), (2.4, 5), (1.8, -4))):
        (a, near), (b, far) = cracks[i], cracks[(i + 1) % 3]
        b += 360 if b < a else 0
        corners = [22.5 + 45 * k for k in range(16)]
        mid = (a + b) / 2
        with s.at(*polar(push, mid), 24 * math.sin(math.radians(abs(tip))) if tip else 0, yaw=mid), s.at(roll=tip), s.at(yaw=-mid):
            s.extrude(near + [polar(rim(c), c) for c in corners if a + 4 < c < b - 4] + far[::-1], 3.0, "grey", bevel=0.6, foot=tip != 0, shade=0.55)
    for a in (50, 172, 290):  # still hot down in the cracks
        s.bar((*polar(11, a), 0.6), (*polar(17.5, a - 3), 0.6), 1.4, 0.8, "gold", bevel=0)

    # The stump: a shaft torn off aslant, full of coals with the glow showing between them.
    n = 18
    turns = [360 * i / n + rng.uniform(-6, 6) for i in range(n)]
    top = [11 + 4 * math.cos(math.radians(a - 110)) + (rng.uniform(1.5, 4.5) if i % 2 else -rng.uniform(0.5, 2.5)) for i, a in enumerate(turns)]
    ring = [polar(rim(a) * 0.5, a) for a in turns]
    verts = [(x, y, 0) for x, y in ring] + [(x * 1.03, y * 1.03, h) for (x, y), h in zip(ring, top)] \
        + [(x * 0.84, y * 0.84, h - 0.8) for (x, y), h in zip(ring, top)] + [(x * 0.78, y * 0.78, 5.5) for x, y in ring]
    faces, paint = [], []
    for i in range(n):
        j = (i + 1) % n
        for k, colour in ((0, "dark"), (1, "steel"), (2, "rubber")):
            a, b, c, d = k * n + i, k * n + j, (k + 1) * n + j, (k + 1) * n + i
            faces += [(a, b, c), (a, c, d)]
            paint += [colour] * 2
    faces += [tuple(range(n))[::-1], tuple(range(3 * n, 4 * n))]
    s.solid(verts, faces, paint + ["dark", "gold"], bevel=0, shade=0.8)
    for k in range(13):
        a, r = 137.5 * k, 2.25 * math.sqrt(k + 0.3)
        with s.at(*polar(r, a), 4.4, yaw=rng.uniform(0, 90), pitch=rng.uniform(-14, 14), roll=rng.uniform(-14, 14)):
            s.box(rng.uniform(4.0, 5.2), rng.uniform(3.6, 4.6), rng.uniform(1.8, 3.6), "rubber", top=0.72, bevel=0.35)
    for a, lean in ((60, 3.5), (205, 5.0), (320, 2.5)):  # ribs left standing
        x, y = polar(8.2, a)
        s.bar((x, y, 5), (*polar(8.2 + lean, a + 8), 18.5), 1.6, 1.0, "steel", up=(*polar(1, a), 0), bevel=0)
    for points, colour in (([(3, -2, 5.5), (7, -6, 14), (12.5, -10, 12.5), (17, -13.5, 4), (21, -14, 1.2)], "rubber"),
                           ([(-2, 3, 5.5), (-6, 7.5, 13.5), (-9.5, 13, 10), (-10.5, 17, 2.5), (-14, 20, 1.0)], "copper"),
                           ([(1, 3, 5.5), (4, 8, 15.5), (6, 14, 13.0), (5.5, 18.5, 5.5)], "rubber")):
        s.tube(points, 0.75, colour, sides=5, smooth=3)

    # What came down: a length of the shaft, the platform in pieces round the stump, two leg plates, scrap.
    with s.at(-15.5, -13.0, 6.2, yaw=52, pitch=90), s.at(z=-8):
        s.ring(8, 5.0, 6.7, 16, "dark", turn=22.5, bevel=0.5, curved=False)
        s.prism(8, 5.4, 11, "rubber", turn=22.5, bevel=0)
        with s.at(z=6.0):
            s.ring(8, 6.4, 7.6, 3.2, "grey", turn=22.5, bevel=0.4, curved=False)
    # (In one piece, leaning there with its rim, half the platform looked like a pair of lips.)
    for x, y, z, yaw, roll, pitch, slab in ((17.0, -2.5, 4.6, 6, 27, 8, [(-6.5, -8.0), (4.0, -9.5), (8.5, -3.0), (6.0, 2.0), (7.5, 5.5), (0.5, 7.5), (-3.0, 3.5), (-7.5, 4.0)]),
                                            (12.5, 13.5, 2.0, 40, 11, -6, [(-6.0, -4.5), (1.5, -6.0), (7.0, -2.5), (4.5, 1.0), (5.5, 4.5), (-2.0, 5.5), (-4.0, 1.5)])):
        with s.at(x, y, z, yaw=yaw, roll=roll, pitch=pitch), s.at(z=-1.4):
            s.extrude(slab, 2.6, "dark", top=0.93, bevel=0.45, foot=True, shade=0.9)
            for u, v in ((slab[0][0] * 0.6, slab[0][1] * 0.6), (slab[2][0] * 0.6, slab[2][1] * 0.6)):
                s.bolt(u, v, 2.5, r=0.7)
    with s.at(-19.5, 9.0, 1.4, yaw=-28, pitch=6):
        s.extrude([(-7.5, -3.6), (5.0, -4.4), (8.6, -1.0), (6.0, 4.0), (-6.5, 3.2)], 2.6, "dark", top=0.88, bevel=0.5, foot=True)
    with s.at(4.5, -21.5, 0.9, yaw=12, roll=-7):
        s.extrude([(-6.0, -2.8), (6.5, -3.4), (8.0, 1.0), (2.0, 3.6), (-7.0, 2.6)], 2.4, "grey", top=0.86, bevel=0.5, foot=True, shade=0.75)
    for k in range(13):
        a, r, d = 27.7 * k + rng.uniform(-9, 9), rng.uniform(17, 27), rng.uniform(1.8, 4.4)
        with s.at(*polar(r, a), d * 0.12, yaw=rng.uniform(0, 360), pitch=rng.uniform(-16, 16), roll=rng.uniform(-16, 16)):
            s.box(d, d * rng.uniform(0.5, 0.9), d * 0.5, rng.choice(("dark", "grey", "steel", "dark")), top=(0.7, 0.5, d * 0.1, 0), bevel=0.25, foot=True)
    return s, dict(texture=512, ao=12.0, roughness=0.6, metallic=0.2)
