"""Render a preview PNG of each exported USDZ (re-imported, so this also checks the round trip).
blender -b --factory-startup -noaudio --python tools/assets/render_previews.py -- <usdz_dir> <out_dir> [Name ...]"""
import bpy, sys, os, math
from mathutils import Vector
args = sys.argv[sys.argv.index("--") + 1:]
src, out = args[0], args[1]
only = args[2:]
os.makedirs(out, exist_ok=True)

def setup(res=(640, 640)):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE" if "BLENDER_EEVEE" in [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items] else "BLENDER_EEVEE_NEXT"
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.film_transparent = False
    w = bpy.data.worlds.new("w"); sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]; bg.inputs[0].default_value = (0.55, 0.6, 0.68, 1); bg.inputs[1].default_value = 0.55
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN")); sc.collection.objects.link(sun)
    sun.data.energy = 2.6; sun.rotation_euler = (math.radians(50), math.radians(10), math.radians(-35))
    sc.view_settings.view_transform = "Standard" if "Standard" in [i.identifier for i in sc.view_settings.bl_rna.properties["view_transform"].enum_items] else "Standard"
    return sc

def frame(sc, objs, yaw=-30, pitch=25, margin=1.25):
    pts = []
    for o in objs:
        if o.type == "MESH":
            pts += [o.matrix_world @ Vector(c) for c in o.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    c = (lo + hi) / 2; r = (hi - lo).length / 2 * margin
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.lens = 50; cam.data.clip_start = r * 0.01; cam.data.clip_end = r * 100
    d = r / math.tan(cam.data.angle / 2)
    y, p = math.radians(yaw), math.radians(pitch)
    cam.location = c + Vector((math.sin(y) * math.cos(p), -math.cos(y) * math.cos(p), math.sin(p))) * d
    cam.rotation_euler = (c - cam.location).to_track_quat("-Z", "Y").to_euler()
    # ground plane
    bpy.ops.mesh.primitive_plane_add(size=r * 20, location=(c.x, c.y, lo.z - 0.0005))
    g = bpy.context.object; m = bpy.data.materials.new("g"); m.diffuse_color = (0.8, 0.78, 0.74, 1)
    m.use_nodes = True; m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.75, 0.72, 0.68, 1); g.data.materials.append(m)

names = only or sorted(f[:-5] for f in os.listdir(src) if f.endswith(".usdz"))
for n in names:
    sc = setup()
    bpy.ops.wm.usd_import(filepath=os.path.join(src, n + ".usdz"))
    objs = [o for o in sc.objects if o.type == "MESH"]
    views = [("front", -25, 18), ("back", 155, 30)] if n != "Board" else [("front", 0, 55)]
    for tag, yaw, pitch in views:
        for o in list(sc.objects):
            if o.type in ("CAMERA",) or o.name.startswith("Plane"):
                bpy.data.objects.remove(o)
        frame(sc, objs, yaw, pitch)
        sc.render.filepath = os.path.join(out, f"{n}_{tag}.png")
        bpy.ops.render.render(write_still=True)
        print("RENDERED", sc.render.filepath)
