"""Renders the Middle (keep on a grass mound) and Front (a flung gnawling) layers of the
visionOS app icon as 1024x1024 transparent PNGs, from the game's own USDZ models.
blender -b --factory-startup -noaudio --python tools/assets/render_icon.py -- <models_dir> <out_dir>"""
import bpy, sys, os, math
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
models, out = args[0], args[1]
os.makedirs(out, exist_ok=True)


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
    bg.inputs[0].default_value = (0.75, 0.82, 0.95, 1)
    bg.inputs[1].default_value = 0.42
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN")); sc.collection.objects.link(sun)
    sun.data.energy = 2.1
    sun.rotation_euler = (math.radians(45), math.radians(-15), math.radians(-30))
    rim = bpy.data.objects.new("rim", bpy.data.lights.new("rim", "SUN")); sc.collection.objects.link(rim)
    rim.data.energy = 1.1
    rim.data.color = (1.0, 0.85, 0.6)
    rim.rotation_euler = (math.radians(70), 0, math.radians(160))
    return sc


def camera(sc, target, distance, yaw=0, pitch=12, lens=85):
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.lens = lens
    y, p = math.radians(yaw), math.radians(pitch)
    cam.location = Vector(target) + Vector((math.sin(y) * math.cos(p), -math.cos(y) * math.cos(p), math.sin(p))) * distance
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat("-Z", "Y").to_euler()


def material(name, color, rough=0.9):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    return m


def imported(name):
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=os.path.join(models, name + ".usdz"))
    new = [o for o in bpy.data.objects if o not in before]
    top = [o for o in new if o.parent is None or o.parent not in new]
    return new, top


# Middle: the keep on a rounded grass mound
sc = scene()
objs, top = imported("Keep")
bpy.ops.mesh.primitive_uv_sphere_add(radius=0.13, location=(0, 0, -0.095), segments=48, ring_count=24)
mound = bpy.context.object
mound.scale = (1, 1, 0.8)
mound.data.materials.append(material("grass", (0.22, 0.42, 0.16)))
bpy.ops.object.shade_smooth()
camera(sc, (0, 0, 0.085), 0.78, yaw=-28, pitch=14)
sc.render.filepath = os.path.join(out, "middle.png")
bpy.ops.render.render(write_still=True)
print("ICON middle")

# Front: a gnawling mid-fling, tilted, upper right
sc = scene()
objs, top = imported("Gnawling")
for o in top:
    o.rotation_euler = (math.radians(-25), math.radians(35), math.radians(-30))
bpy.context.view_layer.update()
# raise the arms (joints are empties under the model)
for o in objs:
    if o.name.startswith("Arm_L") or o.name.startswith("Arm_R"):
        o.rotation_euler.x += math.radians(150)
    if o.name.startswith("Leg_L"):
        o.rotation_euler.x += math.radians(35)
    if o.name.startswith("Leg_R"):
        o.rotation_euler.x -= math.radians(35)
camera(sc, (-0.035, 0.0, 0.0), 0.42, yaw=-10, pitch=8, lens=85)
sc.render.filepath = os.path.join(out, "front.png")
bpy.ops.render.render(write_still=True)
print("ICON front")
