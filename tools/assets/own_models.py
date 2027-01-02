"""Palmkeep's own models: every one is built here, in Blender, from nothing.

Each model is a function that puts bevelled parts together in millimetres with the Shape toolkit (model_kit.py): the
shockbot and the crate here, the buildings in own_buildings.py, the ships in own_ships.py, the city round the menu in
own_city.py, what stands on and round the board in own_props.py, what you play with on it in own_play.py, the gloves in
own_gloves.py. build() then
  1. drops the faces buried inside other parts,
  2. unwraps the painted body and bakes its paint, ambient occlusion, worn edges and grime into one JPEG,
  3. gives the accents and the lights flat materials of their own (Art.tint recolours those per team),
  4. exports <Name>.usdz,
  5. saves palmkeep_models.blend with all of them on a lit floor.
The robots have a script of their own (own_robots.py: they're rigged and animated), and so has the board (own_arena.py).
What lies under two of the boards is lit once and for all in own_depths.py; build() does those too, by name.

Build all:      blender -b --factory-startup -noaudio --python tools/assets/own_models.py -- <out_dir>
                ONLY=Core,Shockbot builds a subset (and leaves the .blend alone); BLEND=<path> saves it somewhere else.
                On GitHub's machines instead of yours: .github/workflows/blender.yml.
Edit by hand:   change palmkeep_models.blend in Blender, save it, then export what's in it:
                blender -b tools/assets/palmkeep_models.blend -noaudio --python tools/assets/own_models.py -- <out_dir>
Blender MCP:    in the running Blender, put this folder on sys.path, import own_models and call
                own_models.build(["Core"], out_dir). After an edit, importlib.reload model_kit, own_buildings,
                own_ships and own_models, in that order.
Then copy the USDZ files into Palmkeep/Resources/Models.

Conventions: metres, origin at the base's centre (a shockbot: its own centre), up is Blender +Z (RealityKit
+Y), the front faces Blender -Y (RealityKit +Z). Every random number is seeded: a rebuild gives the same models.
"""
import bpy
import os
import sys
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import own_city  # noqa: E402
import own_depths  # noqa: E402
import own_gloves  # noqa: E402
import own_play  # noqa: E402
import own_props  # noqa: E402
from own_buildings import core, enemy_core, enemy_tower, gun_tower, sling, sling_pouch, turret, wreck  # noqa: E402
from own_ships import gunship, raider  # noqa: E402
from model_kit import FRONT, Shape, export, finish, flat_material, select_only  # noqa: E402


# MARK: The shockbot

ROUND = ((0, -1, 0), (0, 0, 1), (-1, 0, 0))  # for pods and plates round the axle (X): 0 degrees is the front, 90 the top


def shockbot():
    """What the slingshot throws: a little ball of a robot, all eye, with two armoured lids on an axle (X). Shut, there's only a
    seam of light; the wider they open, the more of the coil under them shows. LidT and LidB turn about the middle and are
    posed shut. 21 mm across without its fins, the eye toward -Y."""
    s = Shape(71)
    s.pod(8.9, 8.9, 8.9, "dark", n=16, rings=8, bevel=0)
    with s.frame(*ROUND):
        for a in (57, 71, 85, 99, 113, -57, -71, -85):  # the coil, a winding at a time
            s.plate(9.15, 9.15, 9.15, 0.6, "light", across=(a - 3, a + 3), up=(-33, 33), n=1, rings=4, bevel=0)
        for a in (64, 78, 92, 106, -64, -78):
            s.plate(9.1, 9.1, 9.1, 0.6, "copper", across=(a - 2.2, a + 2.2), up=(-36, 36), n=1, rings=4, bevel=0)
    with s.frame(*FRONT):  # the eye: a slotted iris, a pupil and the spark in it
        s.lathe([(6.5, 5.6), (6.3, 6.6), (5.7, 7.15), (5.25, 7.35), (4.9, 7.6), (4.25, 8.1), (2.1, 8.95), (1.95, 8.8), (0, 9.05)], 28,
                ["steel", "steel", "steel", "dark", "glass", "light", "dark", "glass"], bevel=0)
        for _ in s.around(8, start=22.5):
            s.bar((4.3, 0, 8.09), (2.05, 0, 8.98), 0.34, 0.1, "dark", up=(0.35, 0, 1), bevel=0)
        with s.at(-0.72, 0.76, 8.9):
            s.prism(8, 0.42, 0.25, "light", bevel=0)
    with s.at(0, 7.4, 0), s.frame(*own_city.BACK):  # the socket it charges through
        s.lathe([(4.7, 0), (4.5, 1.2), (3.9, 1.7), (3.3, 1.3), (2.2, 1.35), (1.9, 1.8), (0, 1.8)], 20, ["steel", "steel", "steel", "dark", "copper", "light"], bevel=0)
    for side in (-1, 1):  # the axle's hubs, each with a fin swept back
        with s.at(scale=(side, 1, 1)), s.frame(*own_city.RIGHT):
            s.lathe([(5.9, 5.8), (6.3, 7.0), (6.3, 8.2), (5.5, 9.0), (4.8, 9.0), (4.4, 8.4), (2.3, 8.4), (2.0, 9.3), (0, 9.5)], 20,
                    ["dark", "grey", "hull", "accent", "dark", "dark", "steel", "light"], bevel=0)
            for _ in s.around(3, start=90):
                s.bolt(3.35, 0, 8.4, r=0.6, h=0.35)
            with s.at(z=7.1):
                s.extrude([(0.4, 5.4), (4.6, 3.4), (7.4, 6.4), (9.6, 11.2), (5.6, 9.7), (1.8, 7.7)], 1.4, "grey", top=(0.97, 0.97, 0.1, 0.1), bevel=0.3, foot=True)
                with s.at(z=1.3):
                    s.extrude([(4.4, 6.0), (6.4, 7.4), (8.4, 10.3), (5.4, 8.9)], 0.35, "accent", bevel=0)
    for name, shut, back in (("LidT", 3, 122), ("LidB", -3, -96)):
        way = 1 if back > 0 else -1

        def arc(a, b):
            return tuple(sorted((a * way, b * way)))
        with s.child(name), s.frame(*ROUND):
            far = abs(back)
            s.plate(10.0, 10.0, 10.0, 0.75, "dark", across=arc(4, far - 1), up=(-45.5, 45.5), n=8, rings=6, bevel=0)  # what the armour is bolted to
            for low, high in ((-47, -17), (-15, 15), (17, 47)):
                s.plate(10.6, 10.6, 10.6, 1.1, "hull", across=arc(abs(shut), far), up=(low, high), n=8, rings=2, bevel=0.3)
            s.plate(11.05, 11.05, 11.05, 1.0, "grey", across=arc(abs(shut), 12), up=(-43, 43), n=1, rings=6, bevel=0.3)  # the brow
            s.plate(10.85, 10.85, 10.85, 0.5, "accent", across=arc(19, far - 6), up=(-6, 6), n=8, rings=1, bevel=0)
    return s, dict(texture=512, ao=4.0, roughness=0.36, metallic=0.2, floor=False, jointed=True)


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

MODELS = {"Core": core, "GunTower": gun_tower, "Sling": sling, "SlingPouch": sling_pouch, "Shockbot": shockbot,
          "EnemyCore": enemy_core, "EnemyTower": enemy_tower, "Wreck": wreck, "Turret": turret,
          "ShipPlayer": gunship, "ShipEnemy": raider, "SupplyCrate": supply_crate, **own_props.MODELS, **own_play.MODELS, **own_city.MODELS, **own_gloves.MODELS}


def build(names, out):
    os.makedirs(out, exist_ok=True)
    for name in names:
        if name in own_depths.MODELS:
            own_depths.MODELS[name]()
        else:
            shape, look = MODELS[name]()
            (own_city.finish if name in {**own_props.MODELS, **own_play.MODELS, **own_city.MODELS} else finish)(name, shape, **look)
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
