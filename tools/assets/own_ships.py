"""The two gunships among Palmkeep's own models: yours, a gunboat slung between two ducted fans, and theirs, a
black raider with scythes for wings. own_models.py has the conventions and builds them; a ship's origin is its
middle, and its two fans (FanL, FanR) turn.
"""
from model_kit import FRONT, SIDE, Shape, facing

BACK = ((-1, 0, 0), (0, 0, 1), (0, 1, 0))


def plate(s, outline, z, height, paint, taper=0.9, **kw):
    """A flat plate seen from above, [(x, y)], its top smaller than its foot."""
    cx = sum(p[0] for p in outline) / len(outline)
    cy = sum(p[1] for p in outline) / len(outline)
    with s.at(cx, cy, z):
        s.extrude([(x - cx, y - cy) for x, y in outline], height, paint, top=taper, **({"bevel": 0.6, "foot": True} | kw))


def fan(s, side, x, y, z, r, blades, paint):
    """A lift fan, made on the right and mirrored: blades round a hub with a lit cap, turning in its duct."""
    with s.child("FanL" if side < 0 else "FanR", (side * x, y, z)), s.at(x, y, z):
        s.prism(8, 2.2, 1.9, "grey", turn=22.5, bevel=0.3)
        with s.at(z=1.8):
            s.prism(8, 1.7, 0.9, "light", top=0.6, turn=22.5, bevel=0)
        for _ in s.around(blades):
            with s.at((r + 1.6) / 2, 0, 0.9, pitch=30):
                s.box(r - 1.6, 2.5, 0.4, paint, top=(1, 0.8, 0, 0), bevel=0)


# MARK: Yours

def gunship():
    """Yours: an off-white gunboat, all canopy and guns, between two ducts you can see the table through."""
    s = Shape(14)
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            # Half the hull, chamfered away to its flank, and half the canopy.
            with s.frame(*SIDE):
                s.extrude([(-30, -1.6), (-24.5, 2.0), (-15, 5.0), (-4, 7.0), (11, 7.0), (25, 5.0), (28, 2.6), (28, -1.6), (16, -4.8),
                           (-9, -5.4), (-23, -4.4), (-29.4, -3.2)], 8.6, "hull", top=(0.84, 0.56, 1.2, 0), bevel=0.8, shade=1,
                          inset=[(lambda f: f.normal.y > 0.6 and f.calc_center_median().x > -4, 1.3, -0.4, "grey"),
                                 (facing((0, 0, 1)), 1.2, -0.4, "grey")])
                s.extrude([(-26.4, 1.0), (-18.5, 6.0), (-10.5, 8.8), (-4.2, 9.0), (-2.6, 5.0), (-14, 2.0)], 5.4, "glass",
                          top=(0.88, 0.6, -0.8, 1.4), bevel=0.6, shade=1)
            # A cheek intake ahead of the wing.
            with s.at(8.2, -6.6, -2.6):
                s.box(4.4, 9.6, 5.6, "grey", top=(0.72, 0.9, -0.5, 0.3), bevel=0.7, foot=True,
                      inset=[(facing((0, -1, 0)), 0.8, -1.2, "dark")])

            # The wing: a stub with an armoured leading edge.
            with s.at(0, 2.8, 0.2):
                s.extrude([(6.5, -8.6), (18.0, -5.6), (18.0, 5.6), (6.5, 9.4)], 3.2, "hull", top=(1, 0.86, 0, 0), bevel=0.7, foot=True,
                          inset=[(facing((0, 0, 1)), 1.5, -0.45, "grey")])
            s.bar((9.0, -5.4, 1.8), (17.4, -3.1, 1.8), 2.4, 1.2, "accent", up=(0, -1, 0), sink=0.55, bevel=0.3)

            # The duct at its end, with a hub on three struts under the fan.
            with s.at(25.2, 2.8, -3.0):
                s.ring(18, 8.3, 10.9, 7.0, "hull", top0=8.7, top1=10.3, bevel=0.6, foot=True)
                with s.at(z=6.4):
                    s.ring(18, 8.3, 9.8, 1.4, "dark", top0=8.9, top1=9.6, bevel=0)
                for _ in s.around(3, start=-58, sweep=174):
                    with s.at(10.3, 0, 1.5):
                        s.box(1.8, 6.4, 3.2, "accent", top=(0.7, 0.9, -0.1, 0), bevel=0.4, foot=True)
                for _ in s.around(3, start=30):
                    with s.at(5.4, 0, 0.8):
                        s.box(6.6, 1.3, 2.0, "grey", bevel=0)
                with s.at(z=0.4):
                    s.prism(8, 2.6, 3.2, "dark", turn=22.5, bevel=0.4, foot=True)
            fan(s, side, 25.2, 2.8, 0.8, 7.9, 5, "steel")

            # Twin cannons under the wing.
            with s.at(13.4, 0.6, -5.0):
                s.box(5.0, 13.0, 4.8, "grey", top=(0.78, 0.92, 0, 0.3), bevel=0.8, foot=True)
                for x in (-1.2, 1.2):
                    with s.at(x, -5.4, 2.0), s.frame(*FRONT):
                        s.prism(6, 0.85, 13.0, "steel", bevel=0)
                        with s.at(z=10.2):
                            s.prism(6, 1.3, 2.6, "dark", bevel=0.2, foot=True)

            # A tail fin leaning out, its tip in your colour.
            with s.at(5.6, 0, 3.6, roll=26), s.at(-0.9), s.frame(*SIDE):
                s.extrude([(13.0, 0), (26.0, 0), (31.0, 13.0), (25.6, 13.0)], 1.8, "hull", bevel=0.5, foot=True)
                with s.at(0, 0, -0.25):
                    s.extrude([(23.0, 8.4), (29.0, 8.4), (31.0, 13.4), (25.6, 13.4)], 2.3, "accent", bevel=0.35, foot=True)
            s.tube([(3.0, 13.4, 7.4), (7.2, 12.0, 5.6), (12.0, 9.0, 4.2), (16.6, 6.6, 3.0)], 0.55, "copper", sides=5, smooth=3)
            s.bar((0, -10.8, 9.1), (5.3, -10.6, 6.9), 1.3, 0.9, "hull", sink=0.5, bevel=0.2)  # the canopy's frame
    for a, b in (((0, -26.2, 1.3), (0, -18.5, 6.3)), ((0, -18.9, 6.1), (0, -10.2, 9.1))):
        s.bar(a, b, 1.3, 0.9, "hull", sink=0.5, bevel=0.2)

    # The spine: engine deck, a plate in your colour, louvres.
    with s.at(0, 8.4, 6.2):
        s.box(8.0, 25.0, 2.4, "grey", top=(0.7, 0.9, 0, 0), bevel=0.7)
        with s.at(0, -4.6, 2.2):
            s.box(4.2, 11.0, 1.0, "accent", top=(0.8, 0.92, 0, 0), bevel=0.3)
        for k in range(4):
            with s.at(0, 3.2 + 2.0 * k, 2.2, pitch=24):
                s.box(4.6, 1.5, 0.5, "dark", bevel=0)

    # The engine behind, and an eye under the nose.
    with s.at(0, 26.8, 0.6), s.frame(*BACK):
        s.ring(12, 2.9, 4.3, 3.0, "dark", top0=3.4, top1=3.9, bevel=0.35)
        s.prism(12, 3.1, 1.0, "light", bevel=0)
    with s.at(0, -24.0, -4.4), s.frame(*FRONT):
        s.lathe([(2.3, 0), (2.7, 1.6), (2.3, 3.2), (1.3, 4.0)], 8, "dark", bevel=0.2)
        with s.at(z=3.9):
            s.prism(8, 1.1, 0.5, "light", bevel=0)
    return s, dict(texture=512, ao=8.0, roughness=0.4, metallic=0.25, floor=False)


# MARK: Theirs

def raider():
    """Theirs: a black beetle of a hull with a scowl, and two scythes that reach past its nose."""
    s = Shape(15)
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            with s.frame(*SIDE):
                s.extrude([(-19, -0.8), (-15, 4.4), (-3, 8.0), (10, 7.6), (22, 4.2), (34, 1.0), (22, -2.4), (5, -5.2), (-12, -4.8),
                           (-18, -3.0)], 8.8, "dark", top=(0.78, 0.5, 0, 0.3), bevel=0.9, shade=1,
                          inset=[(facing((0, 0, 1)), 1.3, -0.5, "rubber")])

            # The scythe: a bone from the hull to its point, armour over the elbow, and a bare steel edge.
            plate(s, [(7.0, -8.5), (7.0, 0.5), (23.5, 2.0), (31.0, -6.0), (30.6, -19.0), (28.0, -22.0), (25.0, -19.0), (21.6, -9.5)],
                  -1.4, 2.8, "grey", taper=0.95)
            plate(s, [(19.0, -3.0), (24.6, 3.4), (33.0, -6.0), (32.6, -17.0), (28.4, -17.6), (27.4, -8.6)], -2.2, 4.4, "dark",
                  taper=(0.82, 0.9, 0, 0), bevel=0.8)
            plate(s, [(32.0, -18.0), (30.8, -25.4), (21.6, -36.0), (24.2, -25.0), (24.4, -17.6)], -1.7, 3.4, "steel", taper=(0.72, 0.92, 0, 0),
                  bevel=0.5)
            s.bar((25.6, 2.0, 0.2), (32.0, -5.4, 0.2), 2.8, 1.2, "accent", up=(0.75, 0.66, 0), sink=0.4, bevel=0.35)
            s.bar((32.4, -7.6, 0.2), (32.1, -15.6, 0.2), 2.6, 1.2, "accent", up=(1, 0, 0), sink=0.4, bevel=0.35)
            s.bar((22.0, -10.4, 0.1), (24.3, -17.2, 0.1), 1.4, 1.0, "light", up=(-1, -0.34, 0), sink=0.3, bevel=0)

            # A lift fan in the crook of it, with fangs over the rim.
            with s.at(16.6, 9.4, -2.4):
                s.ring(16, 6.6, 9.2, 5.6, "dark", top0=7.0, top1=8.4, bevel=0.6, foot=True)
                with s.at(z=5.0):
                    s.ring(16, 6.6, 8.0, 1.2, "grey", top0=7.1, top1=7.7, bevel=0)
                for _ in s.around(3, start=-20, sweep=180):
                    s.bar((9.4, 0, 0.6), (8.4, 0, 6.4), 3.0, 1.2, "accent", up=(1, 0, 0.3), sink=0.4, bevel=0.3)
                for _ in s.around(3, start=30):
                    with s.at(4.4, 0, 0.6):
                        s.box(5.4, 1.2, 1.6, "grey", bevel=0)
                with s.at(z=0.3):
                    s.prism(6, 2.4, 2.4, "dark", bevel=0.4, foot=True)
            fan(s, side, 16.6, 9.4, 0.4, 6.2, 5, "steel")

            # A tail blade, and a gun beside the jaw.
            with s.at(6.0, 0, 3.0, roll=48), s.at(-0.8), s.frame(*SIDE):
                s.extrude([(12.0, 0), (22.0, 0), (35.0, 12.5), (27.0, 9.6)], 1.7, "dark", bevel=0.45, foot=True)
                with s.at(0, 0, 0.3):
                    s.extrude([(28.6, 6.2), (35.6, 13.0), (31.6, 11.6), (25.8, 7.4)], 1.1, "accent", bevel=0, foot=True)
            with s.at(7.6, -11.0, -3.4), s.frame(*FRONT):
                s.prism(6, 2.2, 6.0, "grey", bevel=0.4, foot=True)
                s.prism(6, 0.95, 14.0, "steel", bevel=0)
                with s.at(z=11.6):
                    s.prism(6, 1.4, 2.6, "dark", bevel=0.2, foot=True)

    # The scowl: a snout, two slits, a row of teeth.
    with s.at(0, -15.5, -3.6), s.frame(*FRONT):
        s.extrude([(-5.6, 0), (5.6, 0), (7.6, 3.6), (5.8, 8.0), (-5.8, 8.0), (-7.6, 3.6)], 7.0, "dark", top=(0.84, 0.84, 0, 0.4), bevel=0.7,
                  inset=[(facing((0, 0, 1)), 0.9, -0.5, "rubber")])
        for side in (-1, 1):
            s.bar((side * 4.9, 6.3, 6.6), (side * 1.2, 4.0, 6.6), 1.7, 1.0, "light", up=(0, 0, 1), sink=0.3, bevel=0)
        for k in range(4):
            with s.at(-2.4 + 1.6 * k, 1.8, 6.3):
                s.box(1.0, 2.0, 0.9, "steel", bevel=0)

    # Lapped plates down its back over a red-hot spine.
    for a, b in (((0, -12.0, 5.7), (0, -2.8, 8.4)), ((0, -3.2, 8.4), (0, 10.2, 8.0)), ((0, 9.8, 8.0), (0, 23.0, 4.3))):
        s.bar(a, b, 1.5, 0.9, "light", sink=0.35, bevel=0)
    for k, (y, z, w, pitch) in enumerate(((-10.0, 5.6, 9.6, 17), (-3.6, 7.6, 10.4, 10), (3.4, 7.7, 9.8, -2), (10.0, 7.2, 8.4, -9), (16.2, 5.6, 6.6, -15))):
        for side in (-1, 1):
            with s.at(side * w * 0.31, y, z, pitch=pitch, roll=side * 10):
                s.box(w * 0.42, 5.4, 1.9, "accent" if k == 1 else "grey", top=(0.8, 0.86, 0, 0.3), bevel=0.45, foot=True)
    with s.at(0, 23.0, 1.0), s.frame(*BACK):
        for x in (-3.6, 3.6):
            with s.at(x):
                s.ring(10, 1.9, 2.9, 3.4, "grey", top0=2.2, top1=2.5, bevel=0.25)
                s.prism(10, 2.0, 1.2, "light", bevel=0)
    return s, dict(texture=512, ao=8.0, roughness=0.42, metallic=0.3, floor=False)
