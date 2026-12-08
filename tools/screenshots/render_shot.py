"""Renders a snapshot (tools/headless/out/shots/<name>.json) the way the player would see it:
the real USDZ models posed as in the game, effects and text, simplified hands, the HUD panel
(from hud_mock.py) and a stand-in room with a wooden table. Camera at the player's eyes.
blender -b --factory-startup -noaudio --python tools/screenshots/render_shot.py -- <models> <shots_dir> <out_dir> [names...]"""
import bpy, sys, os, json, math, glob
from mathutils import Matrix, Vector, Quaternion

args = sys.argv[sys.argv.index("--") + 1:]
MODELS, SHOTS, OUT = args[0], args[1], args[2]
NAMES = args[3:] or sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(SHOTS, "*.json")))
SAMPLES = int(os.environ.get("SAMPLES", "48"))
RES = os.environ.get("RES", "1600x900").split("x")
PT_PER_M = 1360.0  # visionOS: SwiftUI points per meter for attachments

# RealityKit (Y up, +Z toward the player) -> Blender (Z up, -Y toward the player)
C = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
CI = C.inverted()


def rk(v):
    return Vector((v[0], -v[2], v[1]))


_mats = {}


def material(color, unlit=False, opacity=1.0, rough=0.7):
    key = (tuple(round(c, 3) for c in color), unlit, round(opacity, 2))
    if key in _mats:
        return _mats[key]
    m = bpy.data.materials.new("m")
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color[:3], 1)
    b.inputs["Roughness"].default_value = rough
    alpha = opacity * (color[3] if len(color) > 3 else 1)
    if unlit:
        b.inputs["Emission Color"].default_value = (*color[:3], 1)
        b.inputs["Emission Strength"].default_value = float(os.environ.get("GLOW", "1.0"))
        b.inputs["Base Color"].default_value = (0, 0, 0, 1)
    b.inputs["Alpha"].default_value = alpha
    _mats[key] = m
    return m


_pbr = {}


def pbr_material(color, look, opacity=1.0):
    """A RealityKit PhysicallyBasedMaterial: tint, roughness, metallic, emission and (when the
    snapshot names them) the albedo / normal / roughness textures, tiled by uvScale over the
    box's top face (object coordinates, so it needs no UVs)."""
    key = json.dumps([color, look, round(opacity, 2)], sort_keys=True)
    if key in _pbr:
        return _pbr[key]
    m = bpy.data.materials.new("pbr")
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Roughness"].default_value = look.get("rough", 0.5)
    b.inputs["Metallic"].default_value = look.get("metal", 0)
    em = look.get("emissive", [0, 0, 0, 1])
    if look.get("emissiveIntensity", 0) > 0 and max(em[:3]) > 0:
        b.inputs["Emission Color"].default_value = (*em[:3], 1)
        b.inputs["Emission Strength"].default_value = look["emissiveIntensity"]
    b.inputs["Base Color"].default_value = (*color[:3], 1)
    b.inputs["Alpha"].default_value = opacity
    if look.get("albedo"):
        coord = nt.nodes.new("ShaderNodeTexCoord")
        to01 = nt.nodes.new("ShaderNodeMapping")
        to01.inputs["Location"].default_value = (0.5, 0.5, 0.5)
        to01.inputs["Scale"].default_value = (0.5, 0.5, 0.5)
        nt.links.new(coord.outputs["Object"], to01.inputs["Vector"])
        tile = nt.nodes.new("ShaderNodeMapping")
        sx, sy = look.get("uvScale", [1, 1])
        tile.inputs["Scale"].default_value = (sx, sy, 1)
        nt.links.new(to01.outputs["Vector"], tile.inputs["Vector"])

        def image(path, color_data):
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = bpy.data.images.load(os.path.join(ROOT, path), check_existing=True)
            if not color_data:
                t.image.colorspace_settings.name = "Non-Color"
            nt.links.new(tile.outputs["Vector"], t.inputs["Vector"])
            return t
        alb = image(look["albedo"], True)
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        mix.blend_type = "MULTIPLY"
        mix.inputs["Factor"].default_value = 1
        nt.links.new(alb.outputs["Color"], mix.inputs[6])
        mix.inputs[7].default_value = (*color[:3], 1)
        nt.links.new(mix.outputs[2], b.inputs["Base Color"])
        if look.get("roughMap"):
            r = image(look["roughMap"], False)
            nt.links.new(r.outputs["Color"], b.inputs["Roughness"])
        if look.get("normal"):
            n = image(look["normal"], False)
            nm = nt.nodes.new("ShaderNodeNormalMap")
            nt.links.new(n.outputs["Color"], nm.inputs["Color"])
            nt.links.new(nm.outputs["Normal"], b.inputs["Normal"])
    _pbr[key] = m
    return m


ROOT = os.environ.get("ROOT", os.getcwd())


def setup():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _mats.clear()
    _pbr.clear()
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = SAMPLES
    sc.cycles.use_denoising = True
    sc.render.resolution_x, sc.render.resolution_y = int(RES[0]), int(RES[1])
    sc.view_settings.view_transform = "AgX"
    w = bpy.data.worlds.new("w"); sc.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.85, 0.82, 0.78, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.45
    # Room: floor, back wall, side wall, and a wooden table under the board.
    def slab(name, size, loc, color, rough=0.8):
        bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
        o = bpy.context.object
        o.name = name
        o.scale = size
        o.data.materials.append(material(color, rough=rough))
        return o
    slab("Table", (1.5, 0.95, 0.04), (0, 0.05, -0.032), (0.30, 0.18, 0.10), 0.45)
    for sx in (-1, 1):
        for sy in (-1, 1):
            slab("TableLeg", (0.05, 0.05, 0.72), (sx * 0.68, 0.05 + sy * 0.42, -0.4165), (0.38, 0.24, 0.14))
    slab("Floor", (6, 6, 0.02), (0, -1, -0.785), (0.55, 0.5, 0.45))
    slab("BackWall", (6, 0.05, 3), (0, 1.6, 0.7), (0.86, 0.84, 0.8))
    slab("SideWall", (0.05, 6, 3), (-1.7, -1, 0.7), (0.8, 0.79, 0.76))
    # A window on the back wall, as a soft light source.
    bpy.ops.mesh.primitive_plane_add(size=1, location=(0.9, 1.57, 0.9), rotation=(math.radians(90), 0, 0))
    win = bpy.context.object
    win.scale = (1.0, 0.9, 1)
    win.data.materials.append(material((1.0, 0.97, 0.9, 1), unlit=True))
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN")); sc.collection.objects.link(sun)
    sun.data.energy = 1.6; sun.data.angle = math.radians(12)
    sun.rotation_euler = (math.radians(40), math.radians(-18), math.radians(160))
    lamp = bpy.data.objects.new("lamp", bpy.data.lights.new("lamp", "AREA")); sc.collection.objects.link(lamp)
    lamp.data.energy = 25; lamp.data.size = 1.2; lamp.location = (0, 0.2, 1.3)
    return sc


def place_asset(a):
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=os.path.join(MODELS, a["name"] + ".usdz"))
    new = [o for o in bpy.data.objects if o not in before]
    holder = bpy.data.objects.new(a["name"] + "_at", None)
    bpy.context.scene.collection.objects.link(holder)
    for o in new:
        if o.parent is None:
            o.parent = holder
    M = Matrix(a["matrix"])
    holder.matrix_world = C @ M @ CI
    # Joint poses: rotation deltas in each joint's parent frame (Blender's Z-up joint frames).
    for o in new:
        base = o.name.split(".")[0]
        j = a["joints"].get(base)
        if not j:
            continue
        q = j["rotation"]
        delta = Quaternion((q[3], q[0], q[1], q[2]))
        o.rotation_mode = "QUATERNION"
        o.rotation_quaternion = delta @ o.rotation_quaternion
        o.location = o.location + Vector(j["offset"])
    if a.get("opacity", 1) < 0.999:
        for o in new:
            if o.type == "MESH":
                for slot in o.material_slots:
                    if slot.material and slot.material.node_tree:
                        slot.material = slot.material.copy()
                        slot.material.node_tree.nodes["Principled BSDF"].inputs["Alpha"].default_value = a["opacity"]


def place_prim(p):
    kind = p["kind"]
    hx, hy, hz = p["half"]
    if kind.startswith("text:"):
        bpy.ops.object.text_add()
        o = bpy.context.object
        o.data.body = p["text"]
        o.data.align_x = "CENTER"
        o.data.align_y = "CENTER"
        o.data.size = hy * 2 * 1.15
        o.data.extrude = hz * 0.5
        o.data.font = bpy.data.fonts.load("/usr/share/fonts/noto/NotoSans-Black.ttf", check_existing=True)
        # Text is built in the RK XY plane facing +Z: in Blender that is the XZ plane facing -Y.
        o.matrix_world = C @ Matrix(p["matrix"]) @ CI @ Matrix.Rotation(math.radians(90), 4, "X")
    else:
        if kind == "sphere":
            bpy.ops.mesh.primitive_uv_sphere_add(radius=1, segments=20, ring_count=12)
            bpy.ops.object.shade_smooth()
        elif kind == "box":
            bpy.ops.mesh.primitive_cube_add(size=2)
        elif kind == "cylinder":
            bpy.ops.mesh.primitive_cylinder_add(radius=1, depth=2, vertices=40)
        elif kind == "cone":
            bpy.ops.mesh.primitive_cone_add(radius1=1, depth=2, vertices=24)
        elif kind.startswith("annulus:"):
            # A flat ring in the RK XZ plane, outer radius 1 (scaled by half below).
            import bmesh
            inner = float(kind.split(":")[1])
            mesh = bpy.data.meshes.new("annulus")
            bm = bmesh.new()
            n = 64
            outer_v = [bm.verts.new((math.cos(2 * math.pi * k / n), math.sin(2 * math.pi * k / n), 0)) for k in range(n)]
            inner_v = [bm.verts.new((inner * math.cos(2 * math.pi * k / n), inner * math.sin(2 * math.pi * k / n), 0)) for k in range(n)]
            for k in range(n):
                j = (k + 1) % n
                bm.faces.new((outer_v[k], outer_v[j], inner_v[j], inner_v[k]))
            bm.to_mesh(mesh)
            bm.free()
            o = bpy.data.objects.new("annulus", mesh)
            bpy.context.collection.objects.link(o)
            o.matrix_world = C @ Matrix(p["matrix"]) @ CI @ Matrix.Diagonal((hx, hz, 1, 1))
            color = p.get("color", [1, 1, 1, 1])
            o.data.materials.append(material(color, unlit=p.get("unlit", False), opacity=p.get("opacity", 1)))
            return
        else:
            return
        o = bpy.context.object
        o.matrix_world = C @ Matrix(p["matrix"]) @ CI @ Matrix.Diagonal((hx, hz, hy, 1))
    color = p.get("color", [1, 1, 1, 1])
    if "pbr" in p:
        o.data.materials.append(pbr_material(color, p["pbr"], opacity=p.get("opacity", 1)))
    else:
        o.data.materials.append(material(color, unlit=p.get("unlit", False), opacity=p.get("opacity", 1)))


def place_hands(hands):
    skin = material((0.86, 0.66, 0.54, 1), rough=0.6)
    chains = [("wrist", "indexKnuckle", "indexTip"), ("wrist", "middleKnuckle", "middleTip"),
              ("wrist", "ringKnuckle", "ringTip"), ("wrist", "littleKnuckle", "littleTip"), ("wrist", "thumbTip")]
    for h in hands:
        for chain in chains:
            pts = [rk(h[n]) for n in chain]
            for a, b in zip(pts, pts[1:]):
                d = b - a
                bpy.ops.mesh.primitive_cylinder_add(radius=0.0085, depth=max(d.length, 1e-4), vertices=12,
                                                    location=(a + b) / 2)
                o = bpy.context.object
                o.rotation_mode = "QUATERNION"
                o.rotation_quaternion = d.to_track_quat("Z", "Y")
                o.data.materials.append(skin)
            for pt in pts:
                bpy.ops.mesh.primitive_uv_sphere_add(radius=0.009, location=pt, segments=12, ring_count=8)
                bpy.context.object.data.materials.append(skin)
        # palm
        palm = [rk(h[n]) for n in ("wrist", "indexKnuckle", "littleKnuckle")]
        c = sum(palm, Vector()) / 3
        bpy.ops.mesh.primitive_uv_sphere_add(radius=0.035, location=c, segments=16, ring_count=10)
        o = bpy.context.object
        o.scale = (1, 1, 0.45)
        n = (palm[1] - palm[0]).cross(palm[2] - palm[0]).normalized()
        o.rotation_mode = "QUATERNION"
        o.rotation_quaternion = n.to_track_quat("Z", "Y")
        o.data.materials.append(skin)


def place_hud(name, hud):
    if "position" not in hud:
        return
    path = os.path.join(OUT, f"hud_{name}.png")
    if not os.path.exists(path):
        return
    img = bpy.data.images.load(path)
    w = img.size[0] / 2 / PT_PER_M
    h = img.size[1] / 2 / PT_PER_M
    pos = list(hud["position"])
    if "floor" in hud:  # the game keeps the panel's lower edge at a fixed height (GameController.layoutHUD)
        pos[1] = hud["floor"] + h / 2
    bpy.ops.mesh.primitive_plane_add(size=1, location=rk(pos), rotation=(math.radians(90), 0, 0))
    o = bpy.context.object
    o.scale = (w, h, 1)
    m = bpy.data.materials.new("hud"); m.use_nodes = True
    nt = m.node_tree
    tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = img
    emit = nt.nodes.new("ShaderNodeEmission")
    transp = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    out = nt.nodes["Material Output"]
    nt.links.new(tex.outputs["Color"], emit.inputs["Color"])
    emit.inputs["Strength"].default_value = 0.95
    nt.links.new(tex.outputs["Alpha"], mix.inputs["Fac"])
    nt.links.new(transp.outputs[0], mix.inputs[1])
    nt.links.new(emit.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    o.data.materials.append(m)


TONES = {"white": (0.95, 0.97, 1.0), "cyan": (0.2, 0.9, 1.0), "red": (1.0, 0.3, 0.38), "gold": (1.0, 0.82, 0.32),
         "magenta": (1.0, 0.3, 0.85), "lime": (0.6, 1.0, 0.45)}
FONT = os.path.join(os.path.dirname(MODELS), "Fonts", "ChakraPetch-Bold.ttf")


def place_popups(popups, eye):
    """The game's SwiftUI labels (RING OUT, WALL BREACH...) as glowing text facing the camera."""
    size = {"banner": 0.034, "callout": 0.017, "damage": 0.011, "hint": 0.014}
    for p in popups:
        style = p["style"]
        bpy.ops.object.text_add()
        o = bpy.context.object
        o.data.body = p["text"]
        o.data.align_x = "CENTER"
        o.data.align_y = "CENTER"
        o.data.size = size.get(style, 0.016) * float(os.environ.get("LABEL_SCALE", "1.6"))
        o.data.extrude = 0.0008
        if os.path.exists(FONT):
            o.data.font = bpy.data.fonts.load(FONT, check_existing=True)
        at = rk(p["position"])
        o.location = at
        look = (eye - at).normalized()
        # Text faces +Z in its own frame: turn that toward the eye, keeping it upright.
        o.rotation_mode = "QUATERNION"
        o.rotation_quaternion = look.to_track_quat("Z", "Y")
        color = TONES.get(p["tone"], TONES["white"])
        o.data.materials.append(material((*color, 1), unlit=True))
        m = o.data.materials[0]
        m.node_tree.nodes["Principled BSDF"].inputs["Emission Strength"].default_value = 3.0


def camera(sc, cam_doc):
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.sensor_fit = "HORIZONTAL"
    cam.data.angle = math.radians(float(os.environ.get("HFOV", "90")))
    cam.data.clip_start = 0.01
    eye, target = rk(cam_doc["eye"]), rk(cam_doc["target"])
    cam.location = eye
    cam.rotation_euler = (target - eye).to_track_quat("-Z", "Y").to_euler()


for name in NAMES:
    doc = json.load(open(os.path.join(SHOTS, name + ".json")))
    sc = setup()
    for a in doc["assets"]:
        place_asset(a)
    for p in doc["prims"]:
        place_prim(p)
    place_hands(doc["hands"])
    place_hud(name, doc.get("hud", {}))
    place_popups(doc["state"].get("popups", []), rk(doc["camera"]["eye"]))
    camera(sc, doc["camera"])
    sc.render.filepath = os.path.join(OUT, name + ".png")
    bpy.ops.render.render(write_still=True)
    print("SHOT", name)
