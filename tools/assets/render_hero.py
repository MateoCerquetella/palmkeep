"""Renders a hero shot of a battle in progress from the game's USDZ models (docs/hero.png).
blender -b --factory-startup -noaudio --python tools/assets/render_hero.py -- <models_dir> <out_png>"""
import bpy, sys, os, math
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
models, out = args[0], args[1]
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = "CYCLES"
sc.cycles.device = "CPU"
sc.cycles.samples = 128
sc.cycles.use_denoising = True
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.view_settings.view_transform = "Standard"
w = bpy.data.worlds.new("w"); sc.world = w
w.use_nodes = True
w.node_tree.nodes["Background"].inputs[0].default_value = (0.62, 0.58, 0.52, 1)
w.node_tree.nodes["Background"].inputs[1].default_value = 0.5
sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN")); sc.collection.objects.link(sun)
sun.data.energy = 2.4; sun.data.angle = math.radians(8)
sun.rotation_euler = (math.radians(48), math.radians(12), math.radians(-40))

# A wooden tabletop under the board.
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, -0.035))
table = bpy.context.object
table.scale = (1.6, 1.0, 0.04)
m = bpy.data.materials.new("table"); m.use_nodes = True
m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.42, 0.27, 0.16, 1)
m.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.45
table.data.materials.append(m)


def place(name, x, z, yaw=0.0, scale=1.0, y=0.0, tilt=(0.0, 0.0)):
    """x, z, y in game (RealityKit) board coordinates; yaw: radians, 0 faces the player."""
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=os.path.join(models, name + ".usdz"))
    new = [o for o in bpy.data.objects if o not in before]
    tops = [o for o in new if o.parent is None]
    holder = bpy.data.objects.new(name + "_at", None); sc.collection.objects.link(holder)
    for t in tops:
        t.parent = holder
    holder.location = (x, -z, y)
    holder.rotation_euler = (tilt[0], tilt[1], yaw)
    holder.scale = (scale,) * 3
    return holder


def facing(x, z, tx, tz):
    return math.atan2(tx - x, -(tz - z)) + math.pi  # model faces Blender -Y


place("Board", 0, 0)
place("Keep", 0, 0.06)
for x, z in ((-0.11, -0.07), (0.13, 0.0)):
    place("ArcherTower", x, z, facing(x, z, 0, 0.06) + math.pi)
for x, z in ((-0.07, 0.13), (0.08, -0.01)):
    place("Warden", x, z, facing(x, z, 0, -0.2))
place("Palisade", 0, -0.13, 0)
raiders = [("Gnawling", -0.2, -0.16), ("Gnawling", -0.16, -0.12), ("Gnawling", 0.03, -0.18), ("Gnawling", 0.2, -0.15),
           ("Gnawling", 0.27, -0.07), ("Brute", 0.18, -0.12), ("Gnawling", -0.25, -0.05)]
for kind, x, z in raiders:
    place(kind, x, z, facing(x, z, 0, 0.06), 1.7 if kind == "Brute" else 1.0)
place("Warlord", -0.06, -0.19, facing(-0.06, -0.19, 0, 0.06), 2.3)
place("KiteRaider", 0.11, 0.12, facing(0.11, 0.12, 0, 0.06), 0.9, y=0.17)
place("Gnawling", 0.05, 0.02, 0.6, 1.0, y=0.16, tilt=(0.6, -0.9))  # mid-fling

cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
cam.data.lens = 40
target = Vector((0.0, 0.0, 0.04))
cam.location = Vector((0.12, -0.78, 0.46))
cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()
cam.data.dof.use_dof = True
cam.data.dof.focus_distance = (target - cam.location).length
cam.data.dof.aperture_fstop = 5.6
sc.render.filepath = out
bpy.ops.render.render(write_still=True)
print("HERO", out)
