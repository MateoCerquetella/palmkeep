"""Palmkeep's own models: every one is built here, in Blender, from nothing.

Each model is a function (rock1, rock_bin, gauntlet, ..., the buildings in own_buildings.py and the ships in
own_ships.py) that puts bevelled parts together in millimetres with the Shape toolkit (model_kit.py). build() then
  1. drops the faces buried inside other parts,
  2. unwraps the painted body and bakes its paint, ambient occlusion, worn edges and grime into one JPEG,
  3. gives the accents and the lights flat materials of their own (Art.tint recolours those per team),
  4. exports <Name>.usdz with the same options as import_kaykit.py,
  5. saves palmkeep_models.blend with all of them on a lit floor.

Build all:      blender -b --factory-startup -noaudio --python tools/assets/own_models.py -- <out_dir>
                ONLY=Core,Rock1 builds a subset (and leaves the .blend alone).
Edit by hand:   change palmkeep_models.blend in Blender, save it, then export what's in it:
                blender -b tools/assets/palmkeep_models.blend -noaudio --python tools/assets/own_models.py -- <out_dir>
Blender MCP:    in the running Blender, put this folder on sys.path, import own_models and call
                own_models.build(["Core"], out_dir). After an edit, importlib.reload model_kit, own_buildings,
                own_ships and own_models, in that order.
Then copy the USDZ files into Palmkeep/Resources/Models.

Conventions: metres, origin at the base's centre (a rock: its own centre), up is Blender +Z (RealityKit
+Y), the front faces Blender -Y (RealityKit +Z). Every random number is seeded: a rebuild gives the same models.
"""
import bmesh
import bpy
import math
import os
import random
import sys
from itertools import combinations
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

from own_buildings import core, enemy_core, enemy_tower, gun_tower, turret, wreck  # noqa: E402
from own_ships import gunship, raider  # noqa: E402
from model_kit import FRONT, LIGHT, MM, PAINTS, SIDE, Shape, export, facing, finish, flat_material, select_only  # noqa: E402


# MARK: Rocks

def hull(points, flat=0.02):
    """The convex hull of a few dozen points as a bmesh, one face per flat side. (bmesh's own hull comes out
    in a different order every run, and with it the texture.)"""
    sides = {}
    for tri in combinations(range(len(points)), 3):
        a, b, c = (points[i] for i in tri)
        n = (b - a).cross(c - a)
        if n.length < 1e-6:
            continue
        n.normalize()
        out = [n.dot(p - a) for p in points]
        if max(out) > flat:
            if min(out) < -flat:
                continue
            n, out = -n, [-d for d in out]
        on = frozenset(i for i, d in enumerate(out) if d > -flat)
        if not any(on <= other for other in sides):
            for other in [o for o in sides if o < on]:
                del sides[other]
            sides[on] = n
    t = bmesh.new()
    verts = [t.verts.new(p) for p in points]
    for on, n in sides.items():
        middle = sum((points[i] for i in sorted(on)), Vector()) / len(on)
        u = (points[min(on)] - middle).normalized()
        w = n.cross(u)
        t.faces.new([verts[i] for i in sorted(on, key=lambda i: math.atan2((points[i] - middle).dot(w), (points[i] - middle).dot(u)))])
    bmesh.ops.delete(t, geom=[v for v in t.verts if not v.link_faces], context="VERTS")
    assert all(len(e.link_faces) == 2 for e in t.edges), "the stone has a hole"
    return t


def block(rng, size, planes, near=0.60, chips=4):
    """One chiselled lump, size (x, y, z) mm across, round the origin: a cube sliced by planes set at uneven
    distances (so some faces are broad and some are slivers), then its corners knocked off."""
    t = bmesh.new()
    bmesh.ops.create_cube(t, size=2.6)

    def cut(normal, distance):
        bmesh.ops.bisect_plane(t, geom=t.verts[:] + t.edges[:] + t.faces[:], dist=1e-5, plane_co=normal * distance,
                               plane_no=normal, clear_outer=True)
        rim = [e for e in t.edges if e.is_boundary]
        if rim:
            bmesh.ops.contextual_create(t, geom=rim)

    for i in range(planes):  # spread round the sphere, then jittered
        z = 1 - 2 * (i + 0.5) / planes
        a = i * 2.39996 + rng.uniform(-0.45, 0.45)
        r = math.sqrt(1 - z * z)
        cut(Vector((r * math.cos(a), r * math.sin(a), z + rng.uniform(-0.3, 0.3))).normalized(), rng.uniform(near, 1.0))
    for _ in range(chips):
        corner = max(t.verts, key=lambda v: v.co.length + rng.uniform(0, 0.25)).co.copy()
        n = (corner.normalized() + Vector([rng.uniform(-0.5, 0.5) for _ in range(3)])).normalized()
        cut(n, corner.dot(n) * rng.uniform(0.84, 0.94))
    points = [v.co.copy() for v in t.verts]
    t.free()
    lo = [min(p[k] for p in points) for k in range(3)]
    hi = [max(p[k] for p in points) for k in range(3)]
    points = [Vector([((p[k] - lo[k]) / (hi[k] - lo[k]) - 0.5) * size[k] for k in range(3)]) for p in points]
    kept = []
    for p in points:  # no slivers: they would starve the edge bevels
        if all((p - q).length > 1.5 for q in kept):
            kept.append(p)
    t = hull(kept)
    bmesh.ops.dissolve_limit(t, angle_limit=math.radians(7), verts=t.verts[:], edges=t.edges[:])
    t.faces.layers.int.new("cut")
    return t


def halves(t, co, no):
    """The two pieces of a block either side of a plane; the faces the cut made are marked."""
    out = []
    for side in (1, -1):
        h = t.copy()
        bmesh.ops.bisect_plane(h, geom=h.verts[:] + h.edges[:] + h.faces[:], dist=1e-4, plane_co=co, plane_no=no * side,
                               clear_outer=True)
        rim = [e for e in h.edges if e.is_boundary]
        for f in bmesh.ops.contextual_create(h, geom=rim)["faces"]:
            f[h.faces.layers.int["cut"]] = 1
        out.append(h)
    return out


def swing(t, hinge, axis, degrees):
    turn = Matrix.Translation(hinge) @ Matrix.Rotation(math.radians(degrees), 4, axis) @ Matrix.Translation(-hinge)
    bmesh.ops.transform(t, matrix=turn, verts=t.verts[:])


def stone(seed, size, planes, cracks, lumps):
    """A stone: a chiselled block split by cracks that gape on one side and close on the other, light deep
    inside them, with smaller lumps fused to its flanks so the outline isn't a gem's.
    cracks: (plane normal, offset mm, widest toward, degrees open). lumps: (centre as a share of size, scale)."""
    rng = random.Random(seed)
    s = Shape(seed)
    pieces = [block(rng, size, planes)]
    for normal, offset, toward, angle in cracks:
        # Each crack splits the piece on its far side again: one crack, then a branch off it.
        no = Vector(normal).normalized()
        t = pieces.pop()
        a, b = halves(t, no * offset, no)
        t.free()
        toward = Vector(toward)
        toward = (toward - no * toward.dot(no)).normalized()
        hinge = no * offset - toward * max(size) * 0.5
        axis = no.cross(toward)
        swing(a, hinge, axis, angle / 2)
        swing(b, hinge, axis, -angle / 2)
        pieces += [a, b]
    for centre, scale in lumps:
        t = block(rng, [d * scale * rng.uniform(0.85, 1.15) for d in size], planes - 2, chips=2)
        bmesh.ops.translate(t, verts=t.verts[:], vec=[c * d for c, d in zip(centre, size)])
        pieces.append(t)
    every = [v.co for t in pieces for v in t.verts]
    lo = [min(p[k] for p in every) for k in range(3)]
    hi = [max(p[k] for p in every) for k in range(3)]
    for t in pieces:
        for v in t.verts:
            v.co = [((v.co[k] - lo[k]) / (hi[k] - lo[k]) - 0.5) * size[k] for k in range(3)]
        cut_l = t.faces.layers.int["cut"]
        paint_l = t.faces.layers.int.new("paint")
        wear_l = t.faces.layers.float.new("wear")
        bmesh.ops.recalc_face_normals(t, faces=t.faces[:])
        edges = [e for e in t.edges if e.is_manifold and e.is_convex and math.degrees(e.calc_face_angle(0)) > 14]
        made = bmesh.ops.bevel(t, geom=edges, offset=0.55, offset_type="OFFSET", segments=1, profile=0.5, affect="EDGES",
                               clamp_overlap=True, material=-1, loop_slide=True)
        new = set(made["faces"])
        for f in t.faces:
            f[paint_l] = PAINTS.index("stone")
            f[wear_l] = f in new
        for f in [f for f in t.faces if f[cut_l] and f not in new]:
            f[paint_l] = LIGHT
            for w in bmesh.ops.inset_region(t, faces=[f], thickness=0.5, depth=0, use_even_offset=True)["faces"]:
                w[paint_l] = PAINTS.index("stone_in")
        s.take(t, paint_l, wear_l, shade=1.0)
    return s


ROCK = dict(texture=512, ao=8.0, roughness=0.88, metallic=0.0, stone=True, floor=False)


def rock1():
    return stone(216, (17.6, 19.6, 19.4), 9, [((0.64, 0.12, 0.78), -1.47, (0.18, -0.7, 0.7), 3.2),
                                              ((-0.03, -0.51, -0.07), 0.17, (0.44, -0.6, 0.6), 2.9)],
                 [((-0.21, 0.21, 0.04), 0.65), ((-0.25, 0.18, -0.07), 0.53)]), ROCK


def rock2():
    return stone(207, (17.6, 19.6, 19.4), 9, [((-0.51, 0.1, 0.98), 0.47, (-0.02, -0.7, 0.7), 2.8),
                                              ((1.0, 0.51, -0.2), 0.19, (0.25, -0.6, 0.6), 3.1)],
                 [((0.2, -0.25, -0.02), 0.53), ((0.19, -0.17, -0.15), 0.58)]), ROCK


def rock3():
    return stone(202, (18.6, 22.6, 18.2), 10, [((-0.7, 0.14, 0.34), 0.64, (0.13, -0.7, 0.7), 2.9)],
                 [((-0.25, -0.23, -0.11), 0.54), ((-0.19, -0.23, -0.05), 0.58)]), ROCK


# MARK: The rock bin

def rock_bin():
    """An open hopper with three cradles. A stone's centre rests at x = -19, 0, 19, y = 0, z = 13.5; it
    comes up through the hatch under the cradle. Open to the player (front, -Y) and above."""
    s = Shape(2)
    s.extrude([(-31, -17), (-27, -21.5), (27, -21.5), (31, -17), (31, 18), (27, 22), (-27, 22), (-31, 18)], 3.2, "grey", bevel=0.7)
    with s.at(0, -0.5, 3.2):
        s.box(55, 35, 0.5, "dark", bevel=0)
    for side in (-1, 1):
        with s.at(scale=(side, 1, 1)):
            # Side wall, low by your fingers and rising to the back, ribbed outside.
            with s.at(28.2), s.frame(*SIDE):
                s.extrude([(-17.5, 2), (-17, 7.6), (-7, 8.6), (5, 12.5), (12, 18), (21, 18.6), (21, 2)], 2.4, "hull", bevel=0.7,
                          inset=[(facing((0, 0, 1)), 2.0, -0.45, "grey")])
            for y, z in ((-11.5, 7.6), (11.5, 16.2)):
                with s.at(29.9, y, 1.5):
                    s.box(1.6, 2.6, z - 1.5, "grey", bevel=0.35)
            # Hinge block and bolt where the wall meets the lip.
            with s.at(28.6, -18.6, 1.0):
                s.box(4.4, 4.6, 7.2, "dark", bevel=0.7)
                s.bolt(0, 0, 7.2, r=1.2)
    # Back wall: three recessed bays, a rail in the side's colour on top.
    with s.at(0, 21.2), s.frame(*FRONT):
        s.extrude([(-29, 2), (29, 2), (29, 15.5), (25.5, 18.4), (-25.5, 18.4), (-29, 15.5)], 3.0, "hull", bevel=0.7)
    for x in (-19, 0, 19):
        with s.at(x, 18.4, 9.0), s.frame(*FRONT):
            s.extrude([(-7.2, -4.2), (7.2, -4.2), (7.2, 3.6), (5.0, 5.6), (-5.0, 5.6), (-7.2, 3.6)], 0.9, "grey", bevel=0.35,
                      inset=[(facing((0, 0, 1)), 1.1, -0.8, "dark")])
        for dx in (-1, 1):  # two feed hoses from each bay into its cradle
            s.tube([(x + 3.2 * dx, 17.6, 10.6), (x + 3.2 * dx, 14.4, 10.2), (x + 3.4 * dx, 11.0, 7.0), (x + 3.4 * dx, 8.2, 4.4)],
                   1.1, "copper" if dx > 0 else "rubber", sides=5, smooth=2)
    for x in (-9.5, 9.5):
        with s.at(x, 18.0, 3.0):
            s.box(2.6, 2.2, 15.6, "grey", bevel=0.45)
    with s.at(0, 19.7, 18.0):
        s.box(43, 2.9, 1.6, "accent", bevel=0.45)
        for x in (-23.4, 23.4):
            with s.at(x):
                s.box(2.6, 3.6, 1.7, "steel", bevel=0.4)
    # Front lip: a ramp you can see over, a lamp for each cradle set into it.
    with s.at(-26.5), s.frame(*SIDE):
        s.extrude([(-21.8, 1), (-21.8, 3.0), (-18.4, 6.6), (-15.6, 6.6), (-14.6, 2)], 53, "hull", bevel=0.5)
    for i, x in enumerate((-19, 0, 19)):
        with s.at(x, -20.1, 4.8, pitch=46.6):
            s.box(11.4, 3.2, 0.55, "dark", bevel=0.25)
            with s.child(f"BinLight{i}", (x, -20.1, 4.8)):
                with s.at(0, 0, 0.3):
                    s.box(8.6, 1.2, 0.6, "light", bevel=0.2)
    for x in (-9.5, 9.5):
        with s.at(x, -20.1, 4.8, pitch=46.6):
            s.box(3.2, 3.0, 0.4, "grey", bevel=0.2)
            s.bolt(0, 0, 0.4, r=0.95)
    # Cradles.
    for x in (-19, 0, 19):
        with s.at(x, 0, 3.4):
            s.prism(12, 6.2, 0.5, "dark", bevel=0)
            for side in (-1, 1):  # the hatch's two leaves
                with s.at(side * 2.75, 0, 0.3):
                    s.box(5.0, 7.6, 0.5, "steel", bevel=0.25)
            s.ring(10, 6.0, 8.8, 3.0, "grey", top0=6.8, top1=8.2, bevel=0.45)
            for _ in s.around(3, start=30):
                with s.at(8.0, 0, 0.4):
                    s.box(2.7, 3.6, 4.8, "steel", top=(0.55, 0.75, 0.35, 0), bevel=0.45)
    return s, dict(texture=512, ao=11.0, roughness=0.45, metallic=0.2)


# MARK: The gauntlet

# Its shell: half an oval over the forearm, from the elbow (x = -120) to the wrist (x = 120). Parts are
# laid out flat, y running round the arm and z out from the shell, then wrapped onto it.
def forearm(x):
    """(half width, height of the crown, where its axis lies) of the shell at x, mm."""
    t = min(max((x + 120) / 240, 0), 1)
    return 29.0 - 4.5 * t, 26.5 - 6.6 * t, -20.2 + 2.2 * t


def wrap(p):
    a, b, z0 = forearm(p.x)
    # Angle from the crown for an arc length y, on the circle whose radius is the mean of the oval's.
    r = (a + b) / 2
    t = p.y / r
    n = Vector((0, math.sin(t) / a, math.cos(t) / b)).normalized()
    return Vector((p.x, a * math.sin(t), z0 + b * math.cos(t))) + n * p.z


def gauntlet():
    """Armour for the left forearm, facing up (Blender +Z). The wrist screen's glass is flat at z = 6.2,
    50 x 36 mm round x = 80, with nothing over it: the game draws your cards' lights there."""
    s = Shape(5)
    s.bend = (5.0, wrap)

    # Under-sleeve: a thin dark shell the armour sits on.
    with s.at(z=-1.2):
        s.extrude([(-118, -37), (110, -32), (110, 32), (-118, 37)], 1.6, "dark", bevel=0)

    # Elbow cuff: two layers, a swept leading edge, the side's colour in the step between them.
    with s.at(z=0.6):
        s.extrude([(-120, -33), (-84, -33), (-70, -20), (-62, 0), (-70, 20), (-84, 33), (-120, 33)], 2.4, "grey", bevel=0.8)
    with s.at(z=2.6):
        s.extrude([(-121, -24), (-92, -24), (-79, -13), (-73, 0), (-79, 13), (-92, 24), (-121, 24)], 1.6, "accent", bevel=0.4)
    with s.at(z=3.0):
        s.extrude([(-122, -21.5), (-95, -21.5), (-83, -11.5), (-77.5, 0), (-83, 11.5), (-95, 21.5), (-122, 21.5)], 2.8, "hull", bevel=0.9,
                  inset=[(facing((0, 0, 1)), 3.4, -0.7, None)])
    for y in (-9, 9):
        with s.at(-114, y, 5.0):
            s.box(9, 5.0, 1.2, "dark", bevel=0.3)
        for k in range(3):
            with s.at(-105 + 4.2 * k, y, 5.0):
                s.box(1.6, 8.5, 0.7, "dark", bevel=0)
    for x, y in ((-90, -28.5), (-90, 28.5), (-112, -28.5), (-112, 28.5)):
        s.bolt(x, y, 2.8, r=1.7, h=1.0)

    # Forearm lames: plates lapped like a lobster's tail, open along the spine.
    for k in range(4):
        x = -66 + 23 * k
        for side in (-1, 1):
            with s.at(x, 0, 0.6, roll=-2.2, scale=(1, side, 1)):
                s.extrude([(-3, 11), (19, 11), (24, 17), (24, 30), (18, 35), (-3, 35)], 2.8, "hull", bevel=0.8)
            with s.at(x, 0, 2.2, scale=(1, side, 1)):
                s.extrude([(4, 33.2), (15, 33.2), (15, 36.5), (4, 36.5)], 2.2, "dark", bevel=0.4)
        for side in (-1, 1):
            with s.at(x + 17.5, side * 23.5, 3.2):
                s.box(1.6, 9, 1.0, "accent", bevel=0.25)

    # The spine between them: a channel with a power cell, twin cables and a louvred vent.
    with s.at(-23, 0, 0.6):
        s.box(92, 20, 1.6, "dark", bevel=0.4)
    with s.at(-45, 0, 1.6):  # the cell, held at both ends
        s.box(32, 13, 1.4, "grey", bevel=0.4)
    with s.at(-61, 0, 5.6), s.frame((0, 1, 0), (0, 0, 1), (1, 0, 0)):
        s.lathe([(2.4, 0), (4.0, 1.2), (4.0, 6), (3.3, 6.6), (3.3, 25.4), (4.0, 26), (4.0, 30.8), (2.4, 32)], 12,
                ["steel", "steel", "steel", "light", "steel", "steel", "steel"], bevel=0)
    for x in (-56.5, -33.5):
        with s.at(x, 0, 1.6):
            s.box(3.0, 11, 8.6, "grey", top=(1, 0.8, 0, 0), bevel=0.7)
    for y in (-4.6, 4.6):  # rails that keep a sleeve from catching on it
        s.bar((-56, y, 7.4), (-34, y, 7.4), 1.0, 1.0, "dark", bevel=0)
    for k in range(6):  # vent
        with s.at(-18 + 4.0 * k, 0, 1.8, roll=-32):
            s.box(3.4, 14, 0.8, "steel", bevel=0)
    for y in (-8.6, 8.6):
        with s.at(-8, y, 1.4):
            s.box(28, 2.2, 2.6, "grey", bevel=0.5)
    with s.at(24, 0, 1.6):  # the breaker plate between the vent and the screen
        s.box(17, 12.5, 1.8, "grey", bevel=0.5, inset=[(facing((0, 0, 1)), 1.6, -0.6, "dark")])
        for k in range(3):
            with s.at(-4.4 + 4.4 * k, 0, 1.2):
                s.box(2.4, 6.4, 1.5, "hull" if k else "accent", top=(0.8, 0.7, 0, 0.4), bevel=0.35)
    for y, paint in ((-13.2, "copper"), (13.2, "rubber")):
        with s.at(-74, y * 0.45, 2.4):  # where each cable plugs into the cuff
            s.box(7, 5.6, 4.2, "dark", bevel=0.7)
        s.tube([(-72, y * 0.45, 2.8), (-64, y * 0.8, 3.6), (-52, y, 3.7), (-10, y, 3.7), (14, y, 3.7), (30, y * 0.8, 3.4), (46, y * 0.62, 1.4)],
               1.25, paint, sides=6, smooth=2)
        for x in (-49, -26, -3, 20):
            with s.at(x, y, 1.6):
                s.box(3.0, 4.2, 4.0, "dark", bevel=0.5)

    # Straps: a clamp on each flank where the sleeve closes.
    for x in (-98, 36):
        for side in (-1, 1):
            with s.at(x, side * 34, 0.5):
                s.box(11, 9, 3.2, "dark", bevel=0.6)
                with s.at(0, 0, 2.8):
                    s.box(7.5, 5.0, 1.4, "steel", bevel=0.45)
                    s.bolt(0, 0, 1.3, r=1.3)

    # Wrist: a flat housing for the screen, framed by armour that slopes away to a cuff.
    s.bend = None
    top = 6.2
    with s.at(80, 0, top - 1.4):
        s.box(50.6, 36.6, 1.4, "glass", bevel=0)
    for side in (-1, 1):
        with s.at(scale=(1, side, 1)):
            # The long rails beside the glass.
            with s.at(50), s.frame(*SIDE):
                s.extrude([(18.2, 4), (18.2, 7.4), (19.6, 8.4), (22.2, 7.6), (26.6, 0.5), (27.4, -7), (25.0, -13), (23.0, -13), (23.0, 0)], 60, "hull", bevel=0.8,
                          foot=True)
            with s.at(80, 24.7, 3.4, pitch=-58):
                s.box(34, 3.4, 1.2, "accent", bevel=0.3)
            for x in (58, 102):
                with s.at(x, 26.4, -4.6, pitch=-86):
                    s.box(7.5, 7.0, 1.5, "grey", bevel=0.5)
                    s.bolt(0, 0, 1.4, r=1.3)
    # Hood at the arm side of the screen, sill at the hand side.
    with s.at(48.5, 0, -3):
        s.extrude([(-10, -24), (6.2, -23), (6.2, 23), (-10, 24)], 11.8, "hull", top=(0.78, 0.84, 0, 0), bevel=0.9)
    with s.at(42.4, 0, 6.4):
        s.box(3.6, 22, 2.6, "accent", top=(0.6, 0.95, 0.5, 0), bevel=0.4)
    with s.at(111.0, 0, -2):
        s.extrude([(-5.8, -21.5), (6.5, -20), (6.5, 20), (-5.8, 21.5)], 9.8, "hull", top=(0.7, 0.88, -1.0, 0), bevel=0.9)
    for y in (-12, 0, 12):
        with s.at(112.0, y, 7.6):
            s.box(3.6, 6.0, 0.8, "dark", bevel=0.2)
    s.bend = (5.0, wrap)
    with s.at(106, 0, -1.0):  # cuff round the wrist under it
        s.extrude([(0, -33), (15, -31), (15, 31), (0, 33)], 2.4, "grey", bevel=0.7, foot=True)
    s.bend = None
    return s, dict(texture=1024, ao=13.0, roughness=0.40, metallic=0.25, floor=False)


# MARK: Board pieces

def hatch_rim():
    """The frame round a floor shaft: painted segments between an inner steel lip and four clamps. Flat
    enough to walk over. The lip stands clear of the game's black disc (top at 1.3 in these units) and
    under the shutters that close over it (1.9)."""
    s = Shape(6)
    s.ring(24, 24.0, 25.6, 1.6, "steel", top1=25.2, bevel=0)
    for i in range(12):
        s.ring(2, 25.4, 30.4, 1.4, "hazard" if i % 2 else "dark", start=30 * i + 1.2, sweep=27.6, bevel=0.3)
    s.ring(24, 25.0, 31.0, 0.7, "grey", bevel=0)
    for _ in s.around(4, start=45):
        with s.at(27.9):
            s.box(6.0, 4.4, 1.7, "grey", bevel=0.4)
            s.bolt(0, 0, 1.6, r=1.1, h=0.4)
    return s, dict(texture=512, ao=6.0, roughness=0.5, metallic=0.2)


def supply_crate():
    """A drop crate: a ribbed cargo body between eight armoured corners, a painted band round its middle
    and a lit lock front and back."""
    s = Shape(7)
    with s.at(z=1.4):
        s.box(31, 21, 19.2, "grey", bevel=0.8, foot=True,
              inset=[(lambda f: abs(f.normal.z) < 0.5, 2.0, -0.9, "dark")])
    for x in (-1, 1):
        for y in (-1, 1):
            for low in (True, False):
                with s.at(0, 0, 0 if low else 14.4, scale=(x, y, 1)):
                    # A corner block, cut away so the ribs show between them.
                    s.extrude([(8.6, 9.0), (8.6, 12.0), (14.6, 12.0), (17.0, 9.6), (17.0, 4.6), (14.0, 4.6), (14.0, 9.0)], 7.0, "hull", bevel=0.6, foot=True)
                    if not low:
                        with s.at(11.9, 7.4, 5.0):
                            s.box(6.2, 6.2, 2.4, "hull", bevel=0.6)
                            s.bolt(0, 0, 2.4, r=1.2, h=0.4)
    with s.at(z=9.0):
        s.box(32.6, 22.6, 4.0, "hazard", bevel=0.45, foot=True)
        for x in (-11.4, 11.4):
            with s.at(x, 0, -0.3):
                s.box(2.0, 23.4, 4.6, "dark", bevel=0.35, foot=True)
    for side in (-1, 1):
        with s.at(scale=(1, side, 1)):
            for x in (-6.0, 6.0):  # ribs
                with s.at(x, 10.0, 2.6):
                    s.box(1.8, 1.4, 16.8, "steel", bevel=0)
            with s.at(0, 10.9, 6.4):  # the lock
                s.box(9.0, 2.6, 9.2, "steel", top=(0.86, 1, 0, 0), bevel=0.6, foot=True)
                with s.at(0, 1.1, 2.4):
                    s.box(5.6, 1.0, 4.4, "dark", bevel=0.3, foot=True)
                    with s.at(0, 0.45, 1.3):
                        s.box(3.8, 0.5, 1.8, "gold", bevel=0)
        with s.at(yaw=90 * side), s.at(0, -15.5, 4.0):  # a grab bar on each end
            for z in (0, 12.2):
                with s.at(0, 0, z):
                    s.box(7.0, 2.4, 1.6, "steel", bevel=0.35, foot=True)
    # Top: a sunken panel with a lamp down it.
    with s.at(z=20.2):
        s.box(24, 9.0, 1.2, "dark", bevel=0.35)
        with s.at(z=1.0):
            s.box(16.5, 2.4, 0.7, "gold", bevel=0.2)
        for x in (-9.8, 9.8):
            with s.at(x, 0, 1.0):
                s.box(1.6, 6.4, 0.9, "steel", bevel=0.25)
    return s, dict(texture=512, ao=9.0, roughness=0.45, metallic=0.2)


# MARK: Build

MODELS = {"Rock1": rock1, "Rock2": rock2, "Rock3": rock3, "RockBin": rock_bin, "Core": core, "EnemyCore": enemy_core,
          "GunTower": gun_tower, "EnemyTower": enemy_tower, "Wreck": wreck, "Turret": turret,
          "ShipPlayer": gunship, "ShipEnemy": raider,
          "Gauntlet": gauntlet, "HatchRim": hatch_rim, "SupplyCrate": supply_crate}


# Where each one stands in the .blend, mm (a stone's origin is its middle, and a ship's: lifted off the floor).
STANDS = {"Core": (0, 0, 0), "GunTower": (90, 0, 0), "RockBin": (0, -95, 0), "Rock1": (-60, -95, 9.6), "Rock2": (-86, -95, 9.7),
          "Rock3": (-112, -95, 7.4), "Gauntlet": (0, -160, 20), "HatchRim": (-95, 0, 0), "SupplyCrate": (72, -95, 0),
          "EnemyCore": (0, 125, 0), "EnemyTower": (-90, 125, 0), "Turret": (90, 80, 0),
          "Wreck": (-150, 60, 0), "ShipPlayer": (155, 20, 12), "ShipEnemy": (155, 110, 12)}


def build(names, out):
    os.makedirs(out, exist_ok=True)
    for name in names:
        shape, look = MODELS[name]()
        finish(name, shape, **look)
        export(name, out)


def save_blend(path=os.path.join(HERE, "palmkeep_models.blend")):
    """Stands the models side by side on a lit floor, with a camera, and saves the file."""
    for name, stand in STANDS.items():
        root = next(o for o in bpy.data.collections[name].objects if not o.parent)
        root.location = Vector(stand) * MM
    scene = bpy.context.scene
    stage = bpy.data.collections.get("Stage")
    if not stage:
        stage = bpy.data.collections.new("Stage")
        scene.collection.children.link(stage)
        floor = bpy.data.meshes.new("Floor")
        floor.from_pydata([(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)], [], [(0, 1, 2, 3)])
        floor.materials.append(flat_material("Floor", (0.06, 0.063, 0.068), roughness=0.55))
        stage.objects.link(bpy.data.objects.new("Floor", floor))
        aim = Vector((0, -0.07, 0.02))
        for name, at, size, power, colour in (("Key", (-0.5, -0.65, 0.8), 0.5, 12, (1, 0.96, 0.9)), ("Rim", (0.6, 0.5, 0.5), 0.4, 8, (0.7, 0.85, 1))):
            lamp = bpy.data.lights.new(name, "AREA")
            lamp.size, lamp.energy, lamp.color = size, power, colour
            o = bpy.data.objects.new(name, lamp)
            o.location = at
            o.rotation_euler = (aim - o.location).to_track_quat("-Z", "Y").to_euler()
            stage.objects.link(o)
        camera = bpy.data.cameras.new("Camera")
        camera.lens, camera.clip_start = 50, 0.01
        o = bpy.data.objects.new("Camera", camera)
        o.location = (0, -0.62, 0.42)
        o.rotation_euler = (aim - o.location).to_track_quat("-Z", "Y").to_euler()
        stage.objects.link(o)
        scene.camera = o
        world = bpy.data.worlds.new("Stage")
        world.use_nodes = True
        sky = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
        sky.inputs[0].default_value, sky.inputs[1].default_value = (0.75, 0.8, 0.9, 1), 0.6
        scene.world = world
    select_only([bpy.data.collections["Core"].objects["Core"]])
    for space in (space for screen in bpy.data.screens for area in screen.areas for space in area.spaces):
        if space.type == "FILE_BROWSER" and space.params:
            # Blender saves your home folder's path here, and the repo is public. A long one first: a short one
            # alone leaves the end of the old path in the file.
            for folder in (b"/" * 255, b"//"):
                space.params.directory = folder
    bpy.context.preferences.filepaths.save_version = 0  # no .blend1 left beside it
    bpy.ops.wm.save_as_mainfile(filepath=path, compress=True, copy=True)
    print(f"SAVED {os.path.basename(path)}  {os.path.getsize(path) // 1024} KB")


def main():
    out = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "/tmp/palmkeep-own"
    only = os.environ.get("ONLY")
    names = [n for n in MODELS if not only or n in only.split(",")]
    if all(n in bpy.data.collections for n in names):  # palmkeep_models.blend is open: export it as it stands
        os.makedirs(out, exist_ok=True)
        for name in names:
            export(name, out)
    else:
        for o in list(bpy.data.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        build(names, out)
        if not only:
            save_blend()
    print("OWN_MODELS_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
