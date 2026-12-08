"""Renders the Middle (the Overlord stepping out of a wall breach) and Front (a flicked scrapper)
layers of the visionOS app icon as 1024x1024 transparent PNGs, from the game's own USDZ models,
lit in the game's neon: a cyan key, a magenta rim from the breach behind.
blender -b --factory-startup -noaudio --python tools/assets/render_icon.py -- <models_dir> <out_dir>"""
import bpy, sys, os, math
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
models, out = args[0], args[1]
os.makedirs(out, exist_ok=True)

CYAN = (0.2, 0.9, 1.0)
MAGENTA = (1.0, 0.3, 0.85)
GOLD = (1.0, 0.8, 0.3)


def scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    # Cycles on the CPU: slower than EEVEE but dependable headless (EEVEE's shadow buffer can
    # overflow without a GPU and silently render nothing).
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 96
    sc.cycles.use_denoising = True
    sc.render.resolution_x = sc.render.resolution_y = 1024
    sc.render.film_transparent = True
    sc.render.image_settings.color_mode = "RGBA"
    sc.view_settings.view_transform = "Standard"
    w = bpy.data.worlds.new("w"); sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.25, 0.22, 0.45, 1)
    bg.inputs[1].default_value = 0.35
    return sc


def light(sc, name, color, energy, rotation):
    sun = bpy.data.objects.new(name, bpy.data.lights.new(name, "SUN")); sc.collection.objects.link(sun)
    sun.data.energy = energy
    sun.data.color = color
    sun.rotation_euler = tuple(math.radians(a) for a in rotation)


def imported(name):
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=os.path.join(models, name + ".usdz"))
    new = [o for o in bpy.data.objects if o not in before]
    top = [o for o in new if o.parent is None or o.parent not in new]
    return new, top


def bounds(objs):
    pts = [o.matrix_world @ Vector(c) for o in objs if o.type == "MESH" for c in o.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return (lo + hi) / 2, (hi - lo).length


def camera(sc, target, distance, yaw=0, pitch=12, lens=85):
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.lens = lens
    y, p = math.radians(yaw), math.radians(pitch)
    cam.location = Vector(target) + Vector((math.sin(y) * math.cos(p), -math.cos(y) * math.cos(p), math.sin(p))) * distance
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()


# Middle: the Overlord, seen a little from below so it looms, lit magenta from the breach behind it.
sc = scene()
objs, top = imported("Warlord")
bpy.context.view_layer.update()
center, size = bounds(objs)
light(sc, "key", CYAN, 2.4, (50, 0, -35))
light(sc, "rim", MAGENTA, 9.0, (115, 0, 165))
light(sc, "fill", (1, 1, 1), 0.6, (20, 0, 40))
camera(sc, center, size * 2.25, yaw=-22, pitch=6)
sc.render.filepath = os.path.join(out, "middle.png")
bpy.ops.render.render(write_still=True)
print("ICON middle")

# Front: a scrapper mid-flick, tumbling, lit cyan with a gold rim.
sc = scene()
objs, top = imported("Gnawling")
# Tilt it under a pivot (setting the import's own rotation would undo its axis conversion).
pivot = bpy.data.objects.new("pivot", None); sc.collection.objects.link(pivot)
for o in top:
    o.parent = pivot
pivot.rotation_euler = (math.radians(14), math.radians(-24), math.radians(-14))
bpy.context.view_layer.update()
center, size = bounds(objs)
light(sc, "key", CYAN, 2.6, (45, 0, -30))
light(sc, "rim", GOLD, 3.5, (100, 0, 150))
light(sc, "fill", (1, 1, 1), 0.7, (20, 0, 40))
camera(sc, center, size * 2.6, yaw=-10, pitch=8)
sc.render.filepath = os.path.join(out, "front.png")
bpy.ops.render.render(write_still=True)
print("ICON front")
