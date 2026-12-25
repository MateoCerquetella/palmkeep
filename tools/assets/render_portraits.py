"""Renders the level tiles' enemy portraits (Palmkeep/Resources/Portraits): each USDZ tinted like
Art.instance(name, team: .enemy), 3/4 front, transparent background, a key light and a red rim.
  cd Palmkeep/Resources/Models && blender -b --factory-startup -noaudio --python ../../../tools/assets/render_portraits.py -- /tmp/p 384 Gnawling.usdz ...
then shrink each to 256 px (magick -resize 256x256 -strip) into Palmkeep/Resources/Portraits."""
import bpy, sys, os, math, mathutils

args = sys.argv[sys.argv.index("--") + 1:]
out, size, files = args[0], int(args[1]), args[2:]
os.makedirs(out, exist_ok=True)
# TEAM=player renders your side (cyan, files named portrait-player-<Name>.png); default is theirs.
PLAYER = os.environ.get("TEAM") == "player"
TEAM = (0.20, 0.90, 1.00) if PLAYER else (1.0, 0.24, 0.32)  # Palette.cyan, Palette.red

def linear(rgb):
    """Swift's colours are sRGB, Blender's are linear light."""
    return (*(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in rgb), 1)

RED = linear(TEAM)

def principled(mat):
    if not mat or not mat.use_nodes: return None
    return next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)

def tint(objs):
    mats = {s.material for o in objs for s in o.material_slots if s.material}
    count = 0
    for m in mats:
        p = principled(m)
        if not p or p.inputs["Base Color"].is_linked: continue
        r, g, b, a = p.inputs["Base Color"].default_value
        hi, lo = max(r, g, b), min(r, g, b)
        sat = (hi - lo) / hi if hi > 0 else 0
        if sat > 0.6 and hi > 0.2:
            eye = g < 0.05 and b < 0.05
            p.inputs["Base Color"].default_value = RED
            p.inputs["Emission Color"].default_value = RED
            p.inputs["Emission Strength"].default_value = 2.5 if eye else 0.35
            count += 1
    if count: return
    mix = linear([0.45 + c * 0.55 for c in TEAM])
    for m in mats:
        p = principled(m)
        if not p: continue
        nt = m.node_tree
        if p.inputs["Base Color"].is_linked:
            src = p.inputs["Base Color"].links[0].from_socket
            mul = nt.nodes.new("ShaderNodeMix"); mul.data_type = "RGBA"; mul.blend_type = "MULTIPLY"
            mul.inputs[0].default_value = 1
            nt.links.new(src, mul.inputs[6]); mul.inputs[7].default_value = mix
            nt.links.new(mul.outputs[2], p.inputs["Base Color"])
        else:
            c = p.inputs["Base Color"].default_value
            p.inputs["Base Color"].default_value = tuple(c[i] * mix[i] for i in range(3)) + (1,)
        p.inputs["Emission Color"].default_value = RED
        p.inputs["Emission Strength"].default_value = 0.12

for f in files:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.wm.usd_import(filepath=f)
    scene = bpy.context.scene
    scene.frame_set(int(0.5 * scene.render.fps) + 1)
    bpy.context.view_layer.update()
    objs = [o for o in scene.objects if o.type == "MESH"]
    # As in the game: only the robots take their side's colour (CardKind.isRobot).
    if os.path.splitext(os.path.basename(f))[0] not in ("Archer", "Mech", "Soldier", "Warden"): tint(objs)
    deps = bpy.context.evaluated_depsgraph_get()
    lo = mathutils.Vector((1e9,) * 3); hi = mathutils.Vector((-1e9,) * 3)
    for o in objs:
        ev = o.evaluated_get(deps)
        me = ev.to_mesh()
        for v in me.vertices:
            w = ev.matrix_world @ v.co
            lo = mathutils.Vector(map(min, lo, w)); hi = mathutils.Vector(map(max, hi, w))
        ev.to_mesh_clear()
    center = (lo + hi) / 2
    ext = hi - lo
    scene.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items] else "BLENDER_EEVEE"
    scene.render.resolution_x = scene.render.resolution_y = size
    scene.render.film_transparent = True
    scene.view_settings.view_transform = "Standard"
    world = bpy.data.worlds.new("w"); scene.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.55, 0.57, 0.62, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.9
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    cam.data.lens = 70
    scene.collection.objects.link(cam); scene.camera = cam
    radius = max(ext.x, ext.y, ext.z) * 0.62
    d = radius / math.tan(cam.data.angle / 2) * 1.08
    view = mathutils.Vector((0.55, -1.0, 0.32)).normalized()
    cam.location = center + view * d
    cam.rotation_euler = (center - cam.location).to_track_quat("-Z", "Y").to_euler()
    def light(kind, energy, rot, color=(1, 1, 1)):
        l = bpy.data.objects.new(kind, bpy.data.lights.new(kind, "SUN"))
        l.data.energy = energy; l.data.color = color; l.rotation_euler = rot
        scene.collection.objects.link(l)
    light("key", 2.4, (math.radians(50), 0, math.radians(35)))
    light("rim", 5.0, (math.radians(-60), 0, math.radians(-20)), RED[:3])
    light("fill", 0.8, (math.radians(70), 0, math.radians(-120)), (0.6, 0.85, 1.0))
    scene.render.filepath = os.path.join(out, ("portrait-player-" if PLAYER else "portrait-") + os.path.splitext(os.path.basename(f))[0] + ".png")
    bpy.ops.render.render(write_still=True)
