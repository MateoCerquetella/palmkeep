"""Palmkeep's own models: every one is built here, in Blender, from nothing.

Each model is a function that puts bevelled parts together in millimetres with the Shape toolkit (model_kit.py): the
rocks and the crate here, the buildings in own_buildings.py, the ships in own_ships.py, the city round the menu in
own_city.py, what stands on and round the board in own_props.py. build() then
  1. drops the faces buried inside other parts,
  2. unwraps the painted body and bakes its paint, ambient occlusion, worn edges and grime into one JPEG,
  3. gives the accents and the lights flat materials of their own (Art.tint recolours those per team),
  4. exports <Name>.usdz,
  5. saves palmkeep_models.blend with all of them on a lit floor.
The robots have a script of their own (own_robots.py: they're rigged and animated), and so has the board (own_arena.py).
What lies under two of the boards is lit once and for all in own_depths.py; build() does those too, by name.

Build all:      blender -b --factory-startup -noaudio --python tools/assets/own_models.py -- <out_dir>
                ONLY=Core,Rock1 builds a subset (and leaves the .blend alone); BLEND=<path> saves it somewhere else.
                On GitHub's machines instead of yours: .github/workflows/blender.yml.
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

import own_city  # noqa: E402
import own_depths  # noqa: E402
import own_props  # noqa: E402
from own_buildings import core, enemy_core, enemy_tower, gun_tower, sling, sling_pouch, turret, wreck  # noqa: E402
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


# MARK: Supplies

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

MODELS = {"Core": core, "GunTower": gun_tower, "Sling": sling, "SlingPouch": sling_pouch, "Rock1": rock1, "Rock2": rock2, "Rock3": rock3,
          "EnemyCore": enemy_core, "EnemyTower": enemy_tower, "Wreck": wreck, "Turret": turret,
          "ShipPlayer": gunship, "ShipEnemy": raider, "SupplyCrate": supply_crate, **own_props.MODELS, **own_city.MODELS}


def build(names, out):
    os.makedirs(out, exist_ok=True)
    for name in names:
        if name in own_depths.MODELS:
            own_depths.MODELS[name]()
        else:
            shape, look = MODELS[name]()
            (own_city.finish if name in own_props.MODELS or name in own_city.MODELS else finish)(name, shape, **look)
        export(name, out)


def stand(names, wide=0.62, gap=0.02):
    """Rows of models on the floor, in order, each with its foot on it."""
    x, y, deep = 0.0, 0.0, 0.0
    bpy.context.view_layer.update()
    for name in names:
        things = bpy.data.collections[name].objects
        root = next(o for o in things if not o.parent)
        points = [o.matrix_world @ Vector(c) for o in things if o.type == "MESH" for c in o.bound_box]
        lo, hi = (Vector(f(p[i] for p in points) for i in range(3)) for f in (min, max))
        if x > 0 and x + hi.x - lo.x > wide:
            x, y, deep = 0.0, y + deep + gap, 0.0
        root.location += Vector((x - lo.x - wide / 2, y - lo.y, -lo.z))
        x, deep = x + hi.x - lo.x + gap, max(deep, hi.y - lo.y)


def save_blend(path=os.path.join(HERE, "palmkeep_models.blend")):
    """Stands the models in rows on a lit floor, with a camera, and saves the file."""
    stand([n for n in MODELS if n in bpy.data.collections])
    scene = bpy.context.scene
    stage = bpy.data.collections.get("Stage")
    if not stage:
        stage = bpy.data.collections.new("Stage")
        scene.collection.children.link(stage)
        floor = bpy.data.meshes.new("Floor")
        floor.from_pydata([(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)], [], [(0, 1, 2, 3)])
        floor.materials.append(flat_material("Floor", (0.06, 0.063, 0.068), roughness=0.55))
        stage.objects.link(bpy.data.objects.new("Floor", floor))
        aim = Vector((0, 0.18, 0.03))
        for name, at, size, power, colour in (("Key", (-0.7, -0.75, 1.0), 0.6, 24, (1, 0.96, 0.9)), ("Rim", (0.8, 0.9, 0.7), 0.5, 16, (0.7, 0.85, 1))):
            lamp = bpy.data.lights.new(name, "AREA")
            lamp.size, lamp.energy, lamp.color = size, power, colour
            o = bpy.data.objects.new(name, lamp)
            o.location = at
            o.rotation_euler = (aim - o.location).to_track_quat("-Z", "Y").to_euler()
            stage.objects.link(o)
        camera = bpy.data.cameras.new("Camera")
        camera.lens, camera.clip_start = 50, 0.01
        o = bpy.data.objects.new("Camera", camera)
        o.location = (0, -0.85, 0.62)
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
    every = {**MODELS, **own_depths.MODELS}
    names = [n for n in every if n in only.split(",")] if only else list(MODELS)
    if all(n in bpy.data.collections for n in names):  # palmkeep_models.blend is open: export it as it stands
        os.makedirs(out, exist_ok=True)
        for name in names:
            export(name, out)
    else:
        for o in list(bpy.data.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        build(names, out)
        if not only:
            save_blend(*filter(None, [os.environ.get("BLEND")]))
    print("OWN_MODELS_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
