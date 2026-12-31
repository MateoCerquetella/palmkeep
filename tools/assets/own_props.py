"""What stands on and round Palmkeep's board besides robots and buildings: the enemy's drop pod, uplink, grappling
claw and portal gate, your buzzsaw, the star you win, the grips that set the board up, and what it stands on in Neon
City. own_models.py has the conventions. Build them with own_city.finish: the uplink stands on the night city's roofs
too, and the star brings two golds of its own.
"""
import bmesh
import math
from contextlib import contextmanager
from mathutils import Vector

import model_kit
from model_kit import FRONT, Shape, facing
from own_city import BACK, RIGHT, add_paints, decal, loft, square

UPRIGHT = ((1, 0, 0), (0, 0, 1), (0, -1, 0))  # draws (x, z), like FRONT: for talons, which are centred on it

add_paints({"blade": ((0.52, 0.54, 0.58), 0.8), "edge": ((0.80, 0.82, 0.86), 0.3)},  # a saw's steel, and where it's ground
           # The star's golds, solid ones. They glow just enough not to go black in a dim room: much more and the facets
           # would no longer shade.
           {"gem": ("StarGold", (1.0, 0.44, 0.018), 0.42, 0.24, 0.45), "rim": ("StarFrame", (1.0, 0.66, 0.14), 0.42, 0.22, 0.45)})


def knurl(s, w, d, nx, ny, h=0.7, paint="rubber"):
    """A patch, w by d, of little pyramids to hold on to, standing on z = 0."""
    t = bmesh.new()
    paint_l = t.faces.layers.int.new("paint")
    wear_l = t.faces.layers.float.new("wear")
    a, b = w / nx, d / ny
    for i in range(nx):
        for j in range(ny):
            x, y = -w / 2 + i * a, -d / 2 + j * b
            foot = [t.verts.new(p) for p in ((x, y, 0), (x + a, y, 0), (x + a, y + b, 0), (x, y + b, 0))]
            tip = t.verts.new((x + a / 2, y + b / 2, h))
            for k in range(4):
                t.faces.new((foot[k], foot[(k + 1) % 4], tip))[paint_l] = model_kit.code(paint)
    s.take(t, paint_l, wear_l, shade=1)


def talon(s, path, paint, shade=None):
    """A claw, horn or cuff drawn along a path in the XY plane, centred on z = 0: [(x, y, how thick, how wide)], thick
    in the plane, wide across it. Its edges are chamfered; end on something tiny for a point."""
    t = bmesh.new()
    paint_l = t.faces.layers.int.new("paint")
    wear_l = t.faces.layers.float.new("wear")
    rows = []
    for i, (x, y, thick, wide) in enumerate(path):
        (x0, y0), (x1, y1) = path[max(i - 1, 0)][:2], path[min(i + 1, len(path) - 1)][:2]
        d = math.hypot(x1 - x0, y1 - y0)
        nx, ny = -(y1 - y0) / d, (x1 - x0) / d
        a, b = thick / 2, wide / 2
        c = min(a, b) * 0.42
        rows.append([t.verts.new((x + nx * u, y + ny * u, v)) for u, v in
                     ((a - c, -b), (a, c - b), (a, b - c), (a - c, b), (c - a, b), (-a, b - c), (-a, c - b), (c - a, -b))])
    faces = [(rows[0], 0), (rows[-1][::-1], 0)]
    for low, high in zip(rows, rows[1:]):
        for k in range(8):
            j = (k + 1) % 8
            faces.append(((low[k], high[k], high[j], low[j]), 1 - k % 2))
    for loop, worn in faces:
        f = t.faces.new(loop)
        f[paint_l], f[wear_l] = model_kit.code(paint), worn
    bmesh.ops.recalc_face_normals(t, faces=t.faces[:])
    s.take(t, paint_l, wear_l, shade, curved=True)


def fan_of(points):
    """[(radius, degrees)] as [(x, y)]."""
    return [(r * math.cos(math.radians(a)), r * math.sin(math.radians(a))) for r, a in points]


# MARK: Theirs

def drop_pod():
    """A black capsule in the grip of three talons that become its legs. What looks out of the porthole in its hatch
    is what you're about to meet."""
    s = Shape(51)
    # What it lands on first: a spike, and the collar that takes the blow.
    s.lathe([(0, 0), (1.9, 4.0), (3.0, 7.4)], 6, "steel", bevel=0, curved=False)
    with s.at(z=6.6):
        s.lathe([(4.2, 0), (7.4, 1.5), (7.4, 2.9)], 12, ["dark", "grey"], bevel=0)

    with s.at(z=22):
        s.pod(8.6, 8.6, 15.0, "rubber", n=12, rings=4, square=0.25, low=-62, high=60, bevel=0)
        for a in (30, 150):  # a shell on each flank, louvred
            s.plate(10.0, 10.0, 15.8, 1.8, "dark", across=(a - 44, a + 44), up=(-34, 44), n=4, rings=3, square=0.25, bevel=0.5)
            with s.at(yaw=a + 90):
                for k in range(3):
                    with s.at(0, -10.0, 0.5 - 3.0 * k, pitch=-4 + 5 * k):
                        s.box(7.4 - 0.7 * k, 1.8, 1.3, "rubber", bevel=0)

        # The hatch: a lid with light leaking out all round it.
        s.plate(9.2, 9.2, 15.4, 1.0, "light", across=(-128, -52), up=(-32, 42), n=4, rings=3, square=0.25, bevel=0)
        s.plate(10.3, 10.3, 16.2, 2.0, "grey", across=(-123, -57), up=(-27, 37), n=4, rings=4, square=0.25, bevel=0.55)
    with s.at(0, -9.5, 26.6, pitch=-3), s.frame(*FRONT):
        s.ring(10, 2.9, 4.5, 2.2, "steel", top0=3.3, top1=3.8, bevel=0)
        s.prism(10, 3.2, 1.3, "glass", bevel=0)
        for side in (-1, 1):
            decal(s, [[(side * 2.3, 1.3), (side * 0.5, 0.2), (side * 0.6, -0.8), (side * 2.0, -0.1)]], "light", 1.45)
    with s.at(0, -9.6, 17.6), s.frame(*FRONT):
        s.box(8.2, 3.8, 1.2, "dark", bevel=0.35)
        s.box(6.0, 1.5, 2.3, "steel", bevel=0.4)
    for z in (13.8, 28.2):  # hinges
        with s.at(yaw=33), s.at(0, -9.6, z):
            s.prism(6, 1.5, 3.6, "steel", bevel=0.3, foot=True)

    # The crown: a throat still glowing from the drop.
    with s.at(z=33.6):
        s.lathe([(6.4, 0), (8.0, 1.0), (7.6, 3.4), (5.4, 4.4), (4.8, 2.8), (0, 2.8)], 12, ["dark", "grey", "grey", "dark", "light"], bevel=0)

    # The talons: they hold the crown and stand on the ground.
    for _ in s.around(3, start=-30):
        with s.frame(*UPRIGHT):
            talon(s, [(4.4, 39.6, 0.8, 1.0), (7.6, 38.2, 3.0, 2.8), (10.3, 32.6, 4.0, 3.6), (10.9, 23, 4.0, 3.6), (11.8, 13.5, 3.6, 3.4), (13.8, 4.5, 3.4, 3.4), (14.2, 0.6, 3.4, 3.4)], "dark")
            talon(s, [(9.5, 35.0, 4.4, 4.6), (10.8, 31.4, 5.4, 5.4), (11.3, 26.6, 5.4, 5.4), (11.4, 23.4, 4.6, 4.6)], "accent")
        with s.at(0, 2.3), s.frame(*FRONT):
            s.extrude([(12.0, 0), (17.0, 0), (16.2, 4.6), (13.4, 7.2), (11.8, 3.4)], 4.6, "steel", bevel=0.6)
    return s, dict(texture=512, ao=8.0, roughness=0.42, metallic=0.3)


def antenna():
    """The sniper's uplink, and a mast on the city's roofs: a dish and a lit tip on a crate-top stand."""
    s = Shape(52)
    s.night = 0.4
    s.extrude(square(17, 3.0), 2.4, "dark", bevel=0.6)
    with s.at(z=2.2):
        s.extrude(square(14.6, 2.6), 2.2, "grey", top=0.92, bevel=0.6, inset=[(facing((0, 0, 1)), 1.5, -0.4, "dark")])
    for _ in s.around(4, start=45):
        with s.at(8.9):
            s.box(4.6, 6.4, 3.8, "hull", top=(0.72, 0.86, -0.4, 0), bevel=0.6)
        s.bar((7.0, 0, 3.4), (1.5, 0, 17.6), 1.6, 1.6, "grey", up=(1, 0, 0.5), sink=0.8, bevel=0)

    # The mast, drawn out in three.
    with s.at(z=4):
        s.lathe([(3.2, 0), (3.0, 2.0), (2.2, 2.8), (2.2, 13.0), (2.9, 13.3), (2.9, 15.6), (1.7, 16.0), (1.7, 28.6), (2.4, 28.9), (2.4, 31.0), (1.2, 31.4), (1.2, 38.6)], 20,
                ["dark", "dark", "steel", "dark", "accent", "dark", "steel", "dark", "accent", "dark", "steel"], bevel=0)
    with s.at(z=42.2):
        s.lathe([(1.9, 0), (1.9, 1.0), (1.45, 1.1), (1.7, 1.8), (1.72, 2.8), (1.5, 4.0), (1.1, 5.1), (0.5, 5.8)], 20,
                ["dark", "dark", "light", "light", "light", "light", "light"], bevel=0)

    # The set at its foot.
    with s.at(0, -4.4, 4.0):
        s.box(7.0, 4.6, 7.4, "hull", top=(0.94, 0.86, 0, 0.2), bevel=0.8)
        with s.at(0, -2.15, 4.3, pitch=-4), s.frame(*FRONT):
            s.box(5.0, 3.6, 0.5, "glass", bevel=0)
            decal(s, [[(-1.9, 0.4), (0.4, 0.4), (0.4, 1.0), (-1.9, 1.0)], [(-1.9, -1.0), (1.9, -1.0), (1.9, -0.4), (-1.9, -0.4)]], "light", 0.62)

    # The dish, looking up and out, its horn held in front by three rods.
    with s.at(0, -2.6, 26.6, pitch=66):
        s.box(4.4, 5.4, 2.6, "dark", bevel=0.5)
        with s.at(z=1.6):
            s.lathe([(1.4, 0), (4.8, 0.8), (7.4, 2.5), (9.1, 4.9), (9.4, 6.3), (8.4, 6.3), (6.6, 4.0), (4.0, 2.5), (0, 1.9)], 36,
                    ["grey", "grey", "grey", "accent", "accent", "hull", "hull", "hull"], bevel=0)
            for _ in s.around(3, start=-90):
                s.bar((7.0, 0, 4.4), (0.7, 0, 9.6), 0.9, 0.9, "dark", bevel=0)
            with s.at(z=8.6):
                s.lathe([(0.9, 0), (1.7, 0.7), (1.7, 2.2), (1.0, 2.8)], 16, "dark", bevel=0)
    with s.at(0, 3.6, 24.6):  # what balances it
        s.box(4.6, 3.6, 5.2, "grey", bevel=0.6, foot=True)
    s.tube([(0, 5.0, 25.4), (0, 7.0, 21.0), (0.4, 6.2, 12.0), (0.6, 5.0, 4.0)], 0.8, "rubber", sides=10, smooth=5)
    for yaw in (25, 155):  # a panel each side, up by the lamp
        with s.at(yaw=yaw), s.at(3.9, 0, 34.4):
            s.box(1.8, 3.4, 7.2, "hull", bevel=0.45, foot=True)
            with s.at(-1.6, 0, 2.8):
                s.box(3.0, 1.3, 1.6, "dark", bevel=0)
    return s, dict(texture=512, ao=7.0, roughness=0.42, metallic=0.25)


def claw():
    """The grappling claw a robot on your floor throws at the table's edge. The cable meets it at the origin."""
    s = Shape(54)
    s.lathe([(0.9, 0), (1.5, 0.4), (1.5, 1.6), (1.1, 1.9), (1.1, 2.6), (2.3, 3.0), (2.3, 4.6), (1.7, 5.0), (1.7, 6.4), (0.7, 7.4)], 8,
            ["dark", "dark", "dark", "steel", "dark", "accent", "dark", "dark", "light"], bevel=0)
    for _ in s.around(3, start=-90):
        with s.frame(*UPRIGHT):
            talon(s, [(1.2, 3.6, 1.7, 1.9), (2.7, 6.2, 2.1, 2.2), (4.0, 8.5, 2.0, 2.2), (5.4, 9.0, 1.9, 2.1), (6.4, 7.6, 1.6, 1.8), (6.7, 4.4, 0.3, 0.4)], "steel")
        with s.at(3.2, 1.5, 7.2), s.frame(*FRONT):
            s.prism(6, 1.0, 3.0, "dark", bevel=0)
    return s, dict(texture=256, ao=3.0, roughness=0.38, metallic=0.35, floor=False)


def portal_gate():
    """The gate they pour out of: a ring of black armour round a lit throat, claws hooked over its rim, their scowl on
    the keystone, and a power pylon on each foot. Nothing reaches inside the 55 mm the portal is drawn in."""
    s = Shape(57)
    hub, back = 58.0, 11.0  # the opening's centre, and how far the ring reaches behind it

    @contextmanager
    def on_ring(turn, depth=0.0):
        """Own X out along the ring's radius at this angle (0 is right, 90 the top), own Z toward you from its back."""
        with s.at(0, back, hub), s.frame(*FRONT), s.at(0, 0, depth, yaw=turn):
            yield

    # The throat: a steel lining, and the light that runs round its lip.
    with on_ring(0):
        s.ring(30, 55.9, 60.5, 20.0, "dark", start=-69, sweep=318, bevel=0)
        lip = [(-64 + 308 * i / 30, -64 + 308 * (i + 1) / 30) for i in range(30)]
        decal(s, [fan_of([(56.6, a), (58.9, a), (58.9, b), (56.6, b)]) for a, b in lip], "light", 20.2)

    # Armour: eight stones of the arch, big ones and small ones in turn.
    def stone(c, half, r0, r1, depth, paint, panel):
        mid = (r0 + r1) / 2
        outline = [(x - mid, y) for x, y in fan_of([(r0, -half), (r0 / math.cos(math.radians(half / 2)), 0), (r0, half), (r1 - 2.4, half), (r1, half * 0.72), (r1, 0), (r1, -half * 0.72), (r1 - 2.4, -half)])]
        with on_ring(c), s.at(mid):
            s.extrude(outline, depth, paint, top=(0.86, 0.90, 0, 0), bevel=1.1, foot=True, inset=[(facing((0, 0, 1)), 2.0, -0.9, panel)])

    for c in (-36, 26, 154, 216):
        stone(c, 14.0, 58.6, 71.5, 25.0, "dark", "rubber")
        for k in (-1, 0, 1):
            with on_ring(c + 5.4 * k, 23.4), s.at(65.2):
                s.box(7.0, 2.6, 1.8, "grey", top=(0.9, 0.7, 0, 0), bevel=0)
    for c in (-5, 57, 123, 185):
        stone(c, 13.0, 59.0, 69.0, 21.6, "grey", "dark")
        with on_ring(c, 21.0), s.at(64.2):
            s.box(2.6, 12.0, 1.4, "accent", top=(0.7, 0.88, 0, 0), bevel=0.4)

    # Claws hooked over the rim from behind, where the stones meet.
    for c in (10.5, 41.5, 138.5, 169.5):
        with on_ring(c), s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):
            talon(s, [(62.0, 0.6, 3.4, 5.0), (69.6, 1.0, 4.6, 7.0), (72.8, 6.6, 6.2, 8.2), (73.0, 16.0, 6.2, 8.2), (70.2, 23.6, 5.6, 7.2), (64.2, 26.6, 4.0, 5.2), (57.6, 23.6, 0.9, 1.2)], "dark")
            talon(s, [(72.6, 5.6, 7.4, 9.6), (73.2, 8.6, 8.2, 10.4), (73.2, 14.6, 8.2, 10.4), (72.4, 18.2, 7.4, 9.6)], "accent")

    # The keystone: a brow like horns, slits for eyes, bared teeth.
    with s.at(0, back + 0.6), s.frame(*FRONT):
        s.extrude([(-9.0, 114.6), (9.0, 114.6), (16.0, 117.6), (18.0, 123), (11.0, 128.6), (-11.0, 128.6), (-18.0, 123), (-16.0, 117.6)], 20, "grey", bevel=1.1, foot=True)
    with s.at(0, back - 14.5), s.frame(*FRONT):
        s.extrude([(-9.0, 114.6), (9.0, 114.6), (17.4, 117.6), (20.6, 125), (24.0, 134.6), (13.4, 130.0), (5.6, 131.4), (0, 135), (-5.6, 131.4), (-13.4, 130.0), (-24.0, 134.6), (-20.6, 125),
                   (-17.4, 117.6)], 7.0, "dark", bevel=1.1, foot=True)
    with s.at(0, back - 20.5, 121.8), s.frame(*FRONT):
        s.extrude([(-8.4, -7.2), (8.4, -7.2), (15.4, -2.8), (16.2, 4.8), (6.6, 7.4), (0, 4.8), (-6.6, 7.4), (-16.2, 4.8), (-15.4, -2.8)], 7.6, "dark", top=(0.88, 0.88, 0, 0.2), bevel=1.0,
                  inset=[(facing((0, 0, 1)), 1.2, -0.8, "rubber")])
        for side in (-1, 1):
            s.bar((side * 12.2, 3.9, 6.9), (side * 3.0, -0.9, 6.9), 3.1, 1.3, "light", up=(0, 0, 1), bevel=0)
        for k in range(5):
            with s.at(-5.4 + 2.7 * k, -3.9, 6.6):
                s.box(1.9, 3.0 if k % 2 else 2.4, 1.4, "steel", top=(0.8, 1, 0, 0), bevel=0)

    # Its feet, and the step between them.
    with s.at(0, -0.5):
        s.box(118, 25, 2.4, "dark", top=(0.98, 0.88, 0, 0), bevel=0.6)
    for x in range(-2, 3):
        with s.at(x * 9.0, -1.0, 2.0):
            s.box(6.0, 15.0, 0.7, "steel", top=(0.86, 0.94, 0, 0), bevel=0)
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            with s.at(0, back + 0.6), s.frame(*FRONT):
                arch = fan_of([(56.4, -73), (56.4, -62), (56.4, -51), (56.4, -40)])
                s.extrude([(15.0, 1.0), (62.0, 1.0), (64.0, 8.0), (57.0, 23.0), (48.0, 24.6)] + [(x, y + hub) for x, y in arch[::-1]], 21.0, "grey", bevel=1.0, foot=True)

            # A pylon: a stack of coils with the light between them, and a horned cap.
            with s.at(65.6, -1.0):
                s.prism(8, 9.2, 5.0, "dark", turn=22.5, bevel=1.0)
                with s.at(z=4.6):
                    s.lathe([(6.4, 0), (6.4, 3.2), (4.4, 3.8), (4.4, 7.0), (6.6, 7.4), (6.6, 10.4), (4.4, 10.8), (4.4, 14.0), (6.6, 14.4), (6.6, 17.4), (4.4, 17.8), (4.4, 21.0), (6.8, 21.6), (6.8, 25.4),
                             (4.2, 27.6)], 8, ["grey", "grey", "light", "dark", "dark", "dark", "light", "dark", "dark", "dark", "light", "dark", "grey", "grey"], turn=22.5, bevel=0)
                for _ in s.around(3, start=-90):
                    with s.at(0, 1.5), s.frame(*FRONT):
                        s.extrude([(7.4, 4), (9.2, 4), (8.6, 26), (8.0, 34), (3.6, 40.4), (5.4, 33), (6.6, 26)], 3.0, "dark", bevel=0.6, foot=True)
                with s.at(z=31.6):
                    s.prism(6, 2.0, 5.4, "light", top=0.5, bevel=0)

            # What feeds the ring.
            s.tube([(60.5, -5.0, 9.0), (54.0, -13.0, 12.0), (52.5, -14.5, 24.0), (58.0, -12.0, 33.0)], 1.9, "copper", sides=6, smooth=3)
            s.tube([(66.0, 5.0, 8.0), (72.0, 9.0, 20.0), (73.0, 8.0, 40.0), (69.0, 5.0, 53.0)], 2.2, "rubber", sides=6, smooth=3)
    return s, dict(texture=1024, ao=16.0, roughness=0.42, metallic=0.3)


# MARK: Yours

def buzzsaw():
    """Three fat saw blades on one axle (X) with a motor drum between each two. It rolls away from you, and so are the
    teeth raked."""
    s = Shape(53)
    teeth = 10

    def ring_of(turn, points):
        return [(r * math.cos(math.radians(360 * k / teeth + turn + a)), r * math.sin(math.radians(360 * k / teeth + turn + a))) for k in range(teeth) for r, a in points]

    def blade(thick, turn, well):
        """From z = 0 up. Both its sides are ground back from the cutting edge; well: how deep its hub sits, on top."""
        full, ground = ring_of(turn, [(7.0, 0), (10.0, 3), (9.2, 15)]), ring_of(turn, [(6.5, 1.5), (8.7, 5.5), (8.2, 15.5)])
        n = len(full)
        verts = [(x, y, z) for line, z in ((ground, 0), (full, thick * 0.32), (full, thick * 0.68), (ground, thick)) for x, y in line]
        faces, paint = [tuple(range(n))[::-1]], ["blade"]
        for row, colour in enumerate(("edge", "blade", "edge")):
            faces += [(row * n + i, row * n + (i + 1) % n, (row + 1) * n + (i + 1) % n, (row + 1) * n + i) for i in range(n)]
            paint += [colour] * n
        if well:
            lip = len(verts)
            verts += [(x, y, z) for z in (thick, thick - well) for x, y in ring_of(turn, [(5.6, 0)])]
            for k in range(teeth):
                j = (k + 1) % teeth
                faces += [(3 * n + 3 * k, 3 * n + 3 * k + 1, 3 * n + 3 * k + 2, 3 * n + 3 * j, lip + j, lip + k), (lip + k, lip + j, lip + teeth + j, lip + teeth + k)]
                paint += ["blade", "dark"]
            faces.append(tuple(range(lip + teeth, lip + 2 * teeth)))
            paint.append("dark")
        else:
            faces.append(tuple(range(3 * n, 4 * n)))
            paint.append("blade")
        s.solid(verts, faces, paint, bevel=0, shade=1)

    with s.at(-1.4), s.frame(*RIGHT):
        blade(2.8, 12, 0)
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            with s.at(9.2), s.frame(*RIGHT):
                blade(2.8, 0 if side < 0 else 24, 0.9)
                with s.at(z=1.7):
                    s.prism(10, 5.0, 0.7, "dark", top=0.94, bevel=0)
                    for _ in s.around(5):
                        s.ring(1, 2.1, 4.55, 1.0, "hazard", sweep=36, top1=4.4, bevel=0)
                with s.at(z=2.5):
                    s.prism(6, 1.9, 0.3, "light", bevel=0)
            # The motor: two collars, the side's colour between them, clamps across it.
            with s.at(1.2), s.frame(*RIGHT):
                s.lathe([(5.4, 0), (6.3, 0.7), (6.3, 2.2), (5.5, 2.5), (5.5, 5.8), (6.3, 6.1), (6.3, 7.6), (5.4, 8.3)], 12, ["dark", "grey", "grey", "accent", "grey", "grey", "dark"], bevel=0)
                for _ in s.around(5, start=18):
                    with s.at(5.6, 0, 1.6), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                        with s.at(0, 2.5):
                            s.box(2.6, 5.2, 1.3, "dark", top=(0.76, 0.86, 0, 0), bevel=0)
    return s, dict(texture=512, ao=5.0, roughness=0.32, metallic=0.4, floor=False)


def star():
    """What a turret is worth: a fat gold star, cut like a gem and set in a bevelled frame. Both its faces are alike,
    since it turns."""
    s = Shape(55)
    reach, notch = 26.9, 15.4

    def outline(inset, blunt=1.4):
        """The star, moved in by inset; each point is cut off blunt mm wide of its tip."""
        # The edge from a tip to a notch, as a line; the inset star's corners are where the moved lines meet.
        a, b = (reach + blunt * 1.6, 0.0), fan_of([(notch, 36)])[0]
        d = math.hypot(b[0] - a[0], b[1] - a[1])
        nx, ny = (b[1] - a[1]) / d, -(b[0] - a[0]) / d  # the way out
        if nx * a[0] + ny * a[1] < 0:
            nx, ny = -nx, -ny
        c = nx * a[0] + ny * a[1] - inset
        tip, dip = c / nx, c / (nx * math.cos(math.radians(36)) + ny * math.sin(math.radians(36)))
        flat = min(tip - 1.5, reach - inset)  # the cut
        side = (c - nx * flat) / ny
        points = []
        for k in range(5):
            t = 90 + 72 * k
            points += [(math.hypot(flat, side), t - math.degrees(math.atan2(side, flat))), (math.hypot(flat, side), t + math.degrees(math.atan2(side, flat))), (dip, t + 36)]
        return fan_of(points)

    lines = [(outline(0.0), 2.8), (outline(1.5), 6.2), (outline(3.3), 6.2), (outline(4.2), 3.0)]
    n = len(lines[0][0])
    verts, faces, paint = [], [], []
    for face in (1, -1):
        base = len(verts)
        verts += [(x, y, face * z) for line, z in lines for x, y in line]
        for row in range(3):
            faces += [(base + row * n + i, base + row * n + (i + 1) % n, base + (row + 1) * n + (i + 1) % n, base + (row + 1) * n + i) for i in range(n)]
            paint += ["rim"] * n
        # The gem: a five-sided table, a ridge out along every arm, a valley down to every notch.
        rim, table, ridge = base + 3 * n, len(verts), len(verts) + 10
        for k in range(5):
            verts += [(x, y, face * 7.0) for x, y in fan_of([(5.6, 90 + 72 * k), (4.6, 126 + 72 * k)])]
        verts += [(x, y, face * 5.9) for x, y in fan_of([(11.8, 90 + 72 * k) for k in range(5)])]
        for k in range(5):
            j = (k + 1) % 5
            right, left, dip = rim + 3 * k, rim + 3 * k + 1, rim + 3 * k + 2
            before = rim + 3 * ((k - 1) % 5) + 2
            faces += [(ridge + k, left, right), (ridge + k, dip, left), (ridge + k, right, before), (table + 2 * k, table + 2 * k + 1, dip, ridge + k), (table + 2 * k, ridge + k, before, table + 2 * ((k - 1) % 5) + 1)]
            paint += ["gem"] * 5
        faces.append(tuple(range(table, table + 10)))
        paint.append("gem")
    faces += [(i, (i + 1) % n, n * 4 + 15 + (i + 1) % n, n * 4 + 15 + i) for i in range(n)]
    paint += ["rim"] * n
    with s.frame(*FRONT):
        s.solid(verts, faces, paint, bevel=0)
    return s, dict(texture=64, ao=4.0, roughness=0.3, metallic=0.4, floor=False)


# MARK: The board's grips

def corner():
    """The grip on the board's near right corner, its arms along the edges (-X and +Y) and a finger pad at the elbow.
    The origin is the middle of the elbow, halfway up."""
    s = Shape(61)
    with s.at(z=-3.5):
        s.extrude([(4.0, -4.0), (4.0, 31.4), (-1.4, 34.0), (-4.0, 34.0), (-4.0, 4.0), (-34.0, 4.0), (-34.0, 1.4), (-31.4, -4.0)], 3.4, "dark", bevel=0.8, foot=True)
    for mirror in (False, True):
        # One arm along -X; the other is the same, folded over the corner's diagonal.
        with s.frame(*(((0, -1, 0), (-1, 0, 0), (0, 0, 1)) if mirror else ((1, 0, 0), (0, 1, 0), (0, 0, 1)))):
            with s.at(0, 0, -1.8):
                s.extrude([(-6.0, -3.9), (-28.4, -3.9), (-31.0, 1.4), (-31.0, 3.9), (-6.0, 3.9)], 5.0, "hull", top=(0.98, 0.78, -0.3, 0), bevel=0.9, foot=True)
            with s.at(-16.4, 0, 3.0):
                s.box(14.0, 3.0, 0.4, "dark", bevel=0)
                with s.at(z=0.25):
                    s.box(12.6, 1.5, 0.25, "light", bevel=0)
            with s.at(-26.4, 0, -1.6):
                s.box(2.2, 8.0, 5.0, "accent", top=(1, 0.78, 0, 0), bevel=0.6, foot=True)
    pad(s, 7.0, -3.5, 7.0)
    return s, dict(texture=512, ao=5.0, roughness=0.42, metallic=0.2, floor=False)


def pad(s, r, z, h):
    """A round finger pad: a hull cup with a knurled rubber face."""
    with s.at(z=z):
        s.lathe([(r - 0.8, 0), (r, 0.8), (r, h - 1.9), (r - 0.9, h - 0.7), (r - 1.8, h - 0.7), (r - 2.0, h - 1.2), (0, h - 1.2)], 16,
                ["hull", "hull", "hull", "hull", "dark", "rubber"], bevel=0)
        with s.at(z=h - 1.2, yaw=45):
            knurl(s, 6.4, 6.4, 4, 4, 1.2)


def bar():
    """The bar you drag to move the board: a knurled grip between two smooth ends."""
    s = Shape(62)
    with s.at(yaw=90):
        for end in (0, 180):
            with s.at(yaw=end):
                loft(s, [(20.0, [(4.2, 0.0), (5.3, 1.3), (5.3, 5.8), (3.7, 7.6)]), (43.0, [(4.2, 0.0), (5.3, 1.3), (5.3, 5.8), (3.7, 7.6)]),
                         (47.8, [(3.7, 0.4), (4.8, 1.6), (4.8, 5.5), (3.2, 7.1)]), (50.0, [(2.2, 1.6), (3.0, 2.4), (3.0, 4.6), (1.9, 5.6)])],
                     ["grey", "grey", "hull", "hull", "hull"], bevel=0.6)
                with s.at(0, 32.0, 7.5):
                    s.box(3.4, 19.0, 0.35, "dark", bevel=0)
                    with s.at(z=0.25):
                        s.box(1.7, 17.4, 0.25, "light", bevel=0)
                with s.at(0, 21.4, 0.1), s.frame((-1, 0, 0), (0, 0, 1), (0, 1, 0)):
                    s.extrude([(-4.3, 0), (4.3, 0), (5.5, 1.2), (5.5, 5.9), (3.9, 7.8), (-3.9, 7.8), (-5.5, 5.9), (-5.5, 1.2)], 2.4, "accent", bevel=0)
    with s.at(-20.5, 0, 0.5), s.frame(*RIGHT):
        s.extrude([(-3.9, 0), (3.9, 0), (4.8, 1.0), (4.8, 5.6), (3.8, 6.6), (-3.8, 6.6), (-4.8, 5.6), (-4.8, 1.0)], 41, "dark", bevel=0)
    with s.at(z=7.1):
        knurl(s, 38.0, 7.6, 15, 3, 0.9)
    for yaw in (0, 180):
        with s.at(yaw=yaw), s.at(0, -4.8, 3.8), s.frame(*FRONT):
            knurl(s, 38.0, 4.6, 15, 2, 0.7)
    return s, dict(texture=512, ao=5.0, roughness=0.42, metallic=0.2, floor=False)


def knob():
    """The knob you twist to turn the board: a knurled wheel with two arrows chasing each other round its top."""
    s = Shape(63)
    s.lathe([(9.4, 0), (10.4, 0.9), (10.4, 2.2), (9.6, 2.6)], 16, ["dark", "grey", "dark"], bevel=0)
    with s.at(z=2.4):
        s.lathe([(9.6, 0), (9.6, 5.4), (9.0, 5.8)], 16, "dark", bevel=0)
        for _ in s.around(16):
            with s.at(9.4, 0, 0.3), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
                with s.at(0, 2.5):
                    s.box(2.4, 5.0, 1.6, "rubber", top=(0.5, 0.9, 0, 0), bevel=0)
    with s.at(z=7.6):
        s.lathe([(9.4, 0), (10.2, 0.7), (10.2, 1.8), (9.0, 3.4), (8.2, 3.4), (7.9, 2.9), (0, 2.9)], 20, ["hull", "hull", "hull", "hull", "dark", "glass"], bevel=0)
        for start in (15, 195):
            decal(s, arrow(5.4, 1.9, start, 125), "light", 3.12)
        with s.at(z=2.8):
            s.prism(8, 1.9, 0.6, "hull", top=0.8, turn=22.5, bevel=0)
    return s, dict(texture=512, ao=5.0, roughness=0.42, metallic=0.2, floor=False)


def stand():
    """What the board stands on out on the roof, a tenth of its size: the foot, and beside it two parts of their own. StandPost is
    10 mm of post, for the game to draw out; StandHead holds the slab up on four arms, its origin where they touch it."""
    s = Shape(64)
    s.extrude(square(40, 10.0), 1.3, "dark", bevel=0.4)
    with s.at(z=1.2):
        s.extrude(square(33, 8.4), 1.9, "grey", top=0.92, bevel=0.5, inset=[(facing((0, 0, 1)), 2.6, -0.5, "dark")])
    for _ in s.around(4, start=45):
        with s.at(18.4):  # a claw bolted to the deck, a brace from it to the sleeve
            s.box(9.4, 8.6, 3.2, "hull", top=(0.72, 0.84, -0.8, 0), bevel=0.7)
            for y in (-2.3, 2.3):
                s.bolt(1.4, y, 3.2, r=0.9, h=0.5)
        s.bar((17.0, 0, 3.4), (6.8, 0, 10.2), 3.4, 2.2, "hull", up=(0.6, 0, 1), sink=1.1, bevel=0.5)
        s.bar((14.2, 0, 5.3), (9.6, 0, 8.4), 1.5, 0.4, "accent", up=(0.6, 0, 1), sink=-0.9, bevel=0)
    for side in (-1, 1):
        with s.at(0, side * 14.4, 2.7):
            s.box(11.0, 1.8, 0.7, "hazard", bevel=0.2)
    with s.at(z=2.4):  # the sleeve the post runs in
        s.lathe([(9.0, 0), (9.0, 1.6), (7.4, 2.8), (7.4, 6.4), (8.2, 7.0), (8.2, 8.6), (7.2, 9.2), (7.2, 9.9), (6.0, 10.4)], 20,
                ["dark", "dark", "grey", "dark", "hull", "dark", "light", "dark"], bevel=0)
    s.tube([(-4.4, -12.4, 2.6), (-4.6, -11.0, 6.2), (-3.0, -8.6, 9.2), (-1.6, -6.2, 11.6), (-1.2, -5.4, 13.0)], 0.75, "rubber", smooth=3)

    with s.child("StandPost", (48, 0, 0)), s.at(48):
        s.prism(20, 4.9, 10, "steel", bevel=0)
        for yaw in (0, 180):
            with s.at(yaw=yaw), s.at(4.9):
                s.box(1.3, 2.6, 10, "dark", bevel=0)
            with s.at(yaw=yaw), s.at(0, 5.0):
                s.prism(8, 0.75, 10, "rubber", bevel=0)

    with s.child("StandHead", (110, 0, 14)), s.at(110, 0, 14):
        with s.at(z=-11.5):
            s.lathe([(5.8, 0), (7.6, 1.0), (7.6, 3.6), (6.6, 4.2), (6.6, 5.2), (8.8, 5.8), (8.8, 8.0), (7.6, 8.9)], 20,
                    ["dark", "hull", "dark", "light", "dark", "grey", "dark"], bevel=0)
        for x in (-1, 1):
            for y in (-1, 1):
                with s.at(scale=(x, y, 1)):
                    s.bar((4.6, 5.4, -5.0), (13.0, 17.4, -1.8), 4.0, 2.4, "hull", sink=1.2, bevel=0.6)
                    s.bar((6.6, 8.3, -3.0), (10.8, 14.3, -1.4), 1.5, 0.4, "accent", sink=-1.0, bevel=0)
                    with s.at(13.2, 17.8, -2.6):
                        s.box(7.4, 7.4, 2.0, "dark", bevel=0.5, foot=True)
                        with s.at(z=1.9):
                            s.box(5.8, 5.8, 0.7, "rubber", bevel=0.2)
        for side in (-1, 1):  # rails from pad to pad, a ram up to the two short ones
            with s.at(side * 13.2, 0, -2.3):
                s.box(1.9, 30, 1.5, "grey", bevel=0.35, foot=True)
            with s.at(0, side * 17.8, -2.3):
                s.box(20, 1.9, 1.5, "grey", bevel=0.35, foot=True)
            s.bar((0, side * 6.6, -9.2), (0, side * 17.0, -1.8), 1.6, 1.6, "steel", up=(0, -0.6 * side, 1), sink=0.8, bevel=0)
    return s, dict(texture=512, ao=8.0, roughness=0.42, metallic=0.25, floor=False, jointed=True)


def arrow(r, w, start, sweep, n=6):
    """An arrow bent round the origin, counter-clockwise, as flat pieces."""
    a = [start + sweep * i / n for i in range(n + 1)]
    inner, outer = fan_of([(r - w / 2, t) for t in a]), fan_of([(r + w / 2, t) for t in a])
    head = fan_of([(r - w * 1.15, a[-1]), (r + w * 1.15, a[-1]), (r, a[-1] + 34)])
    return [[inner[i], outer[i], outer[i + 1], inner[i + 1]] for i in range(n)] + [head]


def bomb():
    """The charge some of their robots carry: a fat round bomb in the grip of three claws, striped round its waist, with a lamp
    on top that shows over the carrier's shoulder. Its origin is where it meets the robot's back, and it sits behind that (+Y).
    BombLamp is a part of its own, lit: with that hidden there's a dark one under it."""
    s = Shape(61)
    middle, r = Vector((0, 10.0, 1.6)), 8.4

    def stripe(a, b, paint, n=3, lean=17, inner=7.6, outer=9.15, half=2.5):
        """A piece of the band round its waist, from angle a to b, leaning like the stripes on a barrier."""
        verts, faces = [], []
        for i in range(n + 1):
            t = a + (b - a) * i / n
            for reach, z in ((inner, -half), (outer, -half), (outer, half), (inner, half)):
                turn = math.radians(t + lean * z / half)
                verts.append((reach * math.cos(turn), reach * math.sin(turn), z))
        for i in range(n):
            faces += [(4 * i + j, 4 * i + (j + 1) % 4, 4 * i + 4 + (j + 1) % 4, 4 * i + 4 + j) for j in range(4)]
        s.solid(verts, faces + [(0, 1, 2, 3), tuple(4 * n + j for j in range(4))], paint, bevel=0)

    with s.at(*middle):
        s.pod(r, r, r, "dark", n=18, rings=10, bevel=0)
        for i in range(12):
            stripe(30 * i, 30 * (i + 1), "hazard" if i % 2 else "rubber")
        for z in (-3.3, 2.5):  # the hoops that hold the band on
            with s.at(z=z):
                s.ring(18, 7.2, 8.9, 0.8, "steel", bevel=0)
        # The crown: a collar bolted on, and the lamp in it.
        with s.at(z=7.2):
            s.lathe([(5.0, 0), (5.0, 1.1), (4.3, 1.7), (4.3, 2.7), (3.5, 3.1), (3.2, 2.7), (0, 2.7)], 14, ["steel", "steel", "grey", "grey", "dark", "dark"], bevel=0)
            for _ in s.around(6, start=30):
                s.bolt(4.55, 0, 1.0, r=0.62, h=0.75)
            s.lathe([(2.9, 2.6), (3.0, 4.0), (2.5, 5.7), (1.4, 6.7), (0, 7.0)], 12, "glass", bevel=0)
            for _ in s.around(3, start=90):  # what keeps it from being knocked off
                s.bar((3.95, 0, 2.2), (3.6, 0, 5.4), 0.9, 0.8, "steel", up=(1, 0, 0), bevel=0)
            with s.child("BombLamp", (0, middle.y, middle.z + 10.5)):
                s.lathe([(3.1, 2.7), (3.25, 4.1), (2.7, 5.95), (1.5, 7.0), (0, 7.3)], 12, "light", bevel=0)

    # The harness: a plate on the back, two claws under the bomb and one over its shoulder, all hooked round behind it.
    with s.at(0, 0.7, -5.2):
        s.box(9.4, 3.0, 11.6, "dark", top=(0.86, 0.9, 0, 0), bevel=0.7, foot=True)
    for side in (-1, 1):
        with s.at(side * 3.7), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
            talon(s, [(0.8, -2.6, 2.6, 2.8), (4.2, -7.0, 2.8, 3.0), (10.0, -9.0, 2.6, 2.8), (15.8, -7.0, 2.3, 2.4), (19.4, -2.2, 1.7, 1.8), (19.6, 1.4, 0.4, 0.5)], "grey")
        with s.at(side * 3.7, 0.2, 2.4), s.frame(*BACK):
            s.bolt(0, 0, 1.9, r=1.0, h=0.7)
    # Two wires, from the crown to the plate.
    s.tube([(3.0, 7.6, 10.2), (6.0, 3.4, 10.0), (5.4, 0.6, 7.4), (3.4, 0.8, 4.6)], 0.62, "copper", sides=5, smooth=3)
    s.tube([(-3.0, 7.6, 10.2), (-6.0, 3.6, 9.4), (-5.6, 0.8, 6.8), (-3.4, 0.8, 4.2)], 0.62, "rubber", sides=5, smooth=3)
    # How long it has: a row of lamps on a box behind it.
    with s.at(0, middle.y + 8.2, middle.z), s.frame(*BACK):
        s.box(8.4, 4.4, 1.7, "dark", top=(0.92, 0.88, 0, 0), bevel=0.5, foot=True)
        decal(s, [[(x - 0.75, -1.05), (x + 0.75, -1.05), (x + 0.75, 1.05), (x - 0.75, 1.05)] for x in (-2.4, 0, 2.4)], "light", 1.75)
    return s, dict(texture=512, ao=5.0, roughness=0.4, metallic=0.35, floor=False)


MODELS = {"PropPod": drop_pod, "PropAntenna": antenna, "Buzzsaw": buzzsaw, "ClimbHook": claw, "TrophyStar": star, "GateFrame": portal_gate,
          "HandleCorner": corner, "HandleBar": bar, "HandleTurn": knob, "CityStand": stand, "BombPack": bomb}
