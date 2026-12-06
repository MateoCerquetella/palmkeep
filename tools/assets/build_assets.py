"""Palmkeep asset builder: models every game asset procedurally in Blender and exports USDZ.

Run headless (Blender 5.x):
    blender -b --factory-startup -noaudio --python tools/assets/build_assets.py -- <out_dir>

Conventions (match the game code):
  * Real-world meters. Raiders are ~4 cm tall "unit" models; the game scales Brutes up.
  * Origin at the base, centered. Models face the player = RealityKit +Z = Blender -Y.
  * Exported Y-up. Named parts (Xforms) the game animates:
      raiders:  Body, Head, Ear_L, Ear_R, Arm_L, Arm_R, Leg_L, Leg_R  (+ Kite on kite raiders)
      keep:     Flag        tower: Archer        warden: Spear, Arm_R
Art direction: storybook tabletop diorama — chunky, beveled, toy-like, warm palette.
"""
import bpy
import bmesh
import math
import os
import random
import sys
from mathutils import Vector, Matrix, Euler

OUT = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "/tmp/palmkeep-assets"
os.makedirs(OUT, exist_ok=True)

# ----------------------------------------------------------------------------- palette

PALETTE = {
    # Cyberpunk gear: (colour, roughness, metallic, emission)
    "carbon": ((0.05, 0.055, 0.07), 0.35, 0.7),
    "alloy": ((0.58, 0.61, 0.66), 0.3, 0.9),
    "neon_cyan": ((0.25, 0.85, 1.0), 0.3, 0.0, 4.0),
    "grass": ((0.26, 0.47, 0.20), 0.95),
    "grass_dark": ((0.18, 0.36, 0.15), 0.95),
    "grass_light": ((0.40, 0.62, 0.26), 0.9),
    "path": ((0.55, 0.44, 0.30), 0.95),
    "earth": ((0.36, 0.24, 0.15), 1.0),
    "earth_dark": ((0.20, 0.13, 0.08), 1.0),
    "hole": ((0.05, 0.035, 0.03), 1.0),
    "stone": ((0.70, 0.67, 0.61), 0.85),
    "stone_dark": ((0.48, 0.46, 0.43), 0.9),
    "stone_light": ((0.82, 0.79, 0.72), 0.8),
    "roof": ((0.74, 0.28, 0.17), 0.7),
    "roof_dark": ((0.55, 0.19, 0.12), 0.75),
    "wood": ((0.52, 0.34, 0.19), 0.85),
    "wood_dark": ((0.32, 0.20, 0.11), 0.9),
    "wood_light": ((0.68, 0.50, 0.30), 0.8),
    "bark": ((0.38, 0.26, 0.16), 1.0),
    "thatch": ((0.80, 0.63, 0.33), 0.95),
    "iron": ((0.22, 0.22, 0.24), 0.45, 0.8),
    "steel": ((0.72, 0.74, 0.78), 0.3, 0.9),
    "gold": ((1.0, 0.74, 0.28), 0.3, 1.0),
    "banner_red": ((0.72, 0.12, 0.14), 0.8),
    "banner_blue": ((0.17, 0.33, 0.70), 0.8),
    "cloth_cream": ((0.93, 0.86, 0.70), 0.9),
    "kite_orange": ((0.98, 0.52, 0.16), 0.75),
    "kite_teal": ((0.16, 0.62, 0.62), 0.75),
    "skin_gnaw": ((0.53, 0.40, 0.72), 0.7),
    "skin_gnaw_light": ((0.80, 0.70, 0.88), 0.7),
    "skin_brute": ((0.36, 0.28, 0.46), 0.75),
    "skin_brute_light": ((0.60, 0.50, 0.66), 0.75),
    "inner_ear": ((0.96, 0.58, 0.68), 0.7),
    "nose": ((0.85, 0.40, 0.55), 0.5),
    "tooth": ((0.98, 0.96, 0.88), 0.4),
    "eye_glow": ((1.0, 0.86, 0.25), 0.3, 0.0, 6.0),
    "pupil": ((0.03, 0.02, 0.03), 0.2),
    "window_glow": ((1.0, 0.70, 0.32), 0.5, 0.0, 4.0),
    "skin_human": ((0.95, 0.76, 0.60), 0.7),
    "hood_green": ((0.24, 0.50, 0.28), 0.85),
    "tabard_blue": ((0.18, 0.35, 0.75), 0.8),
    "plume_red": ((0.85, 0.16, 0.16), 0.85),
    "leaf": ((0.24, 0.52, 0.22), 0.9),
    "leaf_dark": ((0.15, 0.38, 0.17), 0.9),
    "flower_white": ((0.98, 0.96, 0.92), 0.8),
    "flower_yellow": ((1.0, 0.85, 0.25), 0.8),
    "flower_pink": ((0.96, 0.50, 0.70), 0.8),
    "rope": ((0.75, 0.62, 0.40), 1.0),
    "feather": ((0.95, 0.93, 0.88), 0.9),
    "black": ((0.04, 0.04, 0.05), 0.6),
    "cape_purple": ((0.42, 0.10, 0.40), 0.8),
    "skin_digger": ((0.52, 0.40, 0.50), 0.75),
    "lamp_glow": ((1.0, 0.92, 0.55), 0.3, 0.0, 8.0),
    "helmet_yellow": ((0.86, 0.66, 0.20), 0.45, 0.3),
    "bramble_cane": ((0.30, 0.12, 0.10), 0.65),
    "bramble_leaf": ((0.20, 0.42, 0.18), 0.85),
    "bramble_leaf_dark": ((0.12, 0.30, 0.13), 0.9),
    "thorn": ((0.95, 0.90, 0.74), 0.45),
    "berry": ((0.62, 0.06, 0.16), 0.25),
}

_mats = {}


def mat(name):
    if name in _mats and _mats[name].name in bpy.data.materials:
        return _mats[name]
    spec = PALETTE[name]
    color, rough = spec[0], spec[1]
    metal = spec[2] if len(spec) > 2 else 0.0
    emit = spec[3] if len(spec) > 3 else 0.0
    m = bpy.data.materials.new(name)
    try:
        m.use_nodes = True
    except Exception:
        pass
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    if emit > 0:
        bsdf.inputs["Emission Color"].default_value = (*color, 1)
        bsdf.inputs["Emission Strength"].default_value = emit
    m.diffuse_color = (*color, 1)
    _mats[name] = m
    return m


# ----------------------------------------------------------------------------- helpers


def rk(x, y, z):
    """RealityKit coordinates (Y up, +Z toward player) -> Blender (Z up, -Y toward player)."""
    return Vector((x, -z, y))


def new_object(name, bm, material, smooth=False, parent=None):
    me = bpy.data.meshes.new(name + "_mesh")
    if smooth:
        for f in bm.faces:
            f.smooth = True
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    if isinstance(material, (list, tuple)):
        for m in material:
            obj.data.materials.append(mat(m))
    else:
        obj.data.materials.append(mat(material))
    if parent is not None:
        obj.parent = parent
    return obj


def empty(name, loc=(0, 0, 0), parent=None):
    obj = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = loc
    if parent is not None:
        obj.parent = parent
    return obj


def place(obj, loc, rot=(0, 0, 0), scale=(1, 1, 1)):
    obj.location = loc
    obj.rotation_euler = Euler(rot, "XYZ")
    obj.scale = scale
    return obj


def bevel(obj, width, segments=2, limit=True):
    mod = obj.modifiers.new("Bevel", "BEVEL")
    mod.width = width
    mod.segments = segments
    if limit:
        mod.limit_method = "ANGLE"
        mod.angle_limit = math.radians(40)
    return obj


def subsurf(obj, levels=2):
    mod = obj.modifiers.new("Subsurf", "SUBSURF")
    mod.levels = levels
    mod.render_levels = levels
    return obj


def box(name, size, loc, material, parent=None, rot=(0, 0, 0), bev=0.0, segs=2):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=Vector(size), verts=bm.verts)
    obj = new_object(name, bm, material, parent=parent)
    place(obj, loc, rot)
    if bev > 0:
        bevel(obj, bev, segs)
    return obj


def cylinder(name, r, depth, loc, material, parent=None, rot=(0, 0, 0), verts=16, r2=None, bev=0.0, smooth=True):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=verts,
                          radius1=r, radius2=r if r2 is None else r2, depth=depth)
    obj = new_object(name, bm, material, smooth=smooth, parent=parent)
    place(obj, loc, rot)
    if bev > 0:
        bevel(obj, bev, 2)
    return obj


def cone(name, r, depth, loc, material, parent=None, rot=(0, 0, 0), verts=16, smooth=True):
    """Cone whose base sits at loc, pointing +Z (local)."""
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=True, segments=verts, radius1=r, radius2=0.0, depth=depth)
    bmesh.ops.translate(bm, vec=Vector((0, 0, depth / 2)), verts=bm.verts)
    obj = new_object(name, bm, material, smooth=smooth, parent=parent)
    place(obj, loc, rot)
    return obj


def sphere(name, r, loc, material, parent=None, scale=(1, 1, 1), rot=(0, 0, 0), seg=16, rings=10):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=rings, radius=r)
    obj = new_object(name, bm, material, smooth=True, parent=parent)
    place(obj, loc, rot, scale)
    return obj


def torus(name, major, minor, loc, material, parent=None, rot=(0, 0, 0), seg=24, ring=8, arc=1.0):
    bm = bmesh.new()
    verts = []
    segs = seg if arc >= 1.0 else seg + 1
    for i in range(segs):
        a = 2 * math.pi * arc * i / seg
        row = []
        for j in range(ring):
            b = 2 * math.pi * j / ring
            p = Vector(((major + minor * math.cos(b)) * math.cos(a),
                        (major + minor * math.cos(b)) * math.sin(a),
                        minor * math.sin(b)))
            row.append(bm.verts.new(p))
        verts.append(row)
    n = len(verts)
    for i in range(n if arc >= 1.0 else n - 1):
        for j in range(ring):
            a, b = verts[i][j], verts[i][(j + 1) % ring]
            c, d = verts[(i + 1) % n][(j + 1) % ring], verts[(i + 1) % n][j]
            bm.faces.new((a, b, c, d))
    obj = new_object(name, bm, material, smooth=True, parent=parent)
    place(obj, loc, rot)
    return obj


def tube(name, points, radius, material, parent=None, ring=8):
    """Smooth tube along a polyline (Blender coords)."""
    bm = bmesh.new()
    rows = []
    for i, p in enumerate(points):
        p = Vector(p)
        t = (Vector(points[min(i + 1, len(points) - 1)]) - Vector(points[max(i - 1, 0)])).normalized()
        up = Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((1, 0, 0))
        u = t.cross(up).normalized()
        v = t.cross(u).normalized()
        r = radius(i / (len(points) - 1)) if callable(radius) else radius
        rows.append([bm.verts.new(p + (u * math.cos(2 * math.pi * j / ring) + v * math.sin(2 * math.pi * j / ring)) * r)
                     for j in range(ring)])
    for i in range(len(rows) - 1):
        for j in range(ring):
            bm.faces.new((rows[i][j], rows[i][(j + 1) % ring], rows[i + 1][(j + 1) % ring], rows[i + 1][j]))
    bm.faces.new(list(reversed(rows[0])))
    bm.faces.new(rows[-1])
    return new_object(name, bm, material, smooth=True, parent=parent)



def flat_blob(name, x, z, r, y, material, parent, rng, n=12):
    """Irregular flat patch lying on the board (RealityKit x/z), built as a triangle fan around its
    center so it stays valid however concave the outline gets (an n-gon would not triangulate safely)."""
    bm = bmesh.new()
    center = bm.verts.new(rk(x, y, z))
    rim = []
    for i in range(n):
        a = 2 * math.pi * i / n
        rr = r * rng.uniform(0.7, 1.1)
        rim.append(bm.verts.new(rk(x + math.cos(a) * rr, y, z + math.sin(a) * rr * 0.8)))
    for i in range(n):
        bm.faces.new((center, rim[i], rim[(i + 1) % n]))
    for f in bm.faces:
        f.normal_update()
        if f.normal.z < 0:
            f.normal_flip()
    return new_object(name, bm, material, parent=parent)


def ribbon(name, pts, widths, y, material, parent):
    """Flat strip along RealityKit x/z points with per-point width, rounded ends, flat-shaded."""
    bm = bmesh.new()
    left, right = [], []
    for i, (px, pz) in enumerate(pts):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, len(pts) - 1)]
        tx, tz = b[0] - a[0], b[1] - a[1]
        ln = math.hypot(tx, tz) or 1
        nx, nz = -tz / ln, tx / ln
        w = widths[i] / 2
        left.append(bm.verts.new(rk(px + nx * w, y, pz + nz * w)))
        right.append(bm.verts.new(rk(px - nx * w, y, pz - nz * w)))
    for i in range(len(pts) - 1):
        bm.faces.new((left[i], right[i], right[i + 1], left[i + 1]))
    for (px, pz), w in ((pts[0], widths[0]), (pts[-1], widths[-1])):  # round caps
        cap = [bm.verts.new(rk(px + math.cos(2 * math.pi * k / 12) * w / 2, y - 0.0001, pz + math.sin(2 * math.pi * k / 12) * w / 2))
               for k in range(12)]
        bm.faces.new(cap)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    for f in bm.faces:
        if f.normal.z < 0:
            f.normal_flip()
    return new_object(name, bm, material, parent=parent)


def set_origin(obj, world_point):
    """Move an object's origin to world_point without moving its geometry."""
    world_point = Vector(world_point)
    offset = obj.matrix_world.inverted() @ world_point
    if obj.type == "MESH":
        obj.data.transform(Matrix.Translation(-offset))
    obj.matrix_world = obj.matrix_world @ Matrix.Translation(offset)


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _mats.clear()
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0


def consolidate():
    """Bake modifiers and join every joint's direct mesh children into one mesh (fewer draw calls on device)."""
    deps = bpy.context.evaluated_depsgraph_get()
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    for o in meshes:
        baked = bpy.data.meshes.new_from_object(o.evaluated_get(deps), preserve_all_data_layers=True, depsgraph=deps)
        o.modifiers.clear()
        o.data = baked
    for joint in [o for o in bpy.context.scene.objects if o.type == "EMPTY"]:
        kids = [c for c in joint.children if c.type == "MESH"]
        if not kids:
            continue
        if len(kids) > 1:
            with bpy.context.temp_override(active_object=kids[0], object=kids[0],
                                           selected_objects=kids, selected_editable_objects=kids):
                bpy.ops.object.join()
        kids[0].name = joint.name + "Mesh"
        kids[0].data.name = joint.name + "Mesh"


def export(name):
    consolidate()
    bpy.context.view_layer.update()
    path = os.path.join(OUT, f"{name}.usdz")
    bpy.ops.wm.usd_export(
        filepath=path,
        selected_objects_only=False,
        export_materials=True,
        generate_preview_surface=True,
        export_subdivision="TESSELLATE",
        evaluation_mode="RENDER",
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        export_lights=False,
        export_cameras=False,
        export_animation=False,
        root_prim_path="/root",
        triangulate_meshes=True,  # RealityKit gets plain triangles, no n-gon guesswork
        accessibility_label=name,
    )
    tris = 0
    deps = bpy.context.evaluated_depsgraph_get()
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            ev = o.evaluated_get(deps)
            m = ev.to_mesh()
            tris += sum(len(p.vertices) - 2 for p in m.polygons)
            ev.to_mesh_clear()
    print(f"EXPORTED {name}.usdz  ~{tris} tris")
    return path


# ----------------------------------------------------------------------------- raiders


def raider(kind, name):
    """kind: gnawling | brute | kite | warlord | digger. Unit-size (~4 cm), feet at origin, facing -Y."""
    rng = random.Random(hash(kind) & 0xFFFF)
    heavy = kind in ("brute", "warlord")
    skin = "skin_brute" if heavy else ("skin_digger" if kind == "digger" else "skin_gnaw")
    belly = "skin_brute_light" if heavy else "skin_gnaw_light"
    root = empty(name)

    # Body (pivot at hips so it can sway)
    body_root = empty("Body", (0, 0, 0.007), root)
    w = 1.15 if heavy else 1.0
    body = sphere("BodyMesh", 0.0105, (0, 0, 0.0075), skin, body_root, scale=(w, 0.92 * w, 1.12))
    sphere("Belly", 0.0078, (0, -0.0052 * w, 0.0065), belly, body_root, scale=(w * 0.95, 0.6, 1.05))
    # belt
    belt = torus("Belt", 0.0099 * w, 0.0011, (0, 0, 0.0035), "wood_dark", body_root, seg=28, ring=6)
    belt.scale = (1, 0.93, 1)
    sphere("Buckle", 0.0016, (0, -0.0094 * w, 0.0035), "gold", body_root, scale=(1.2, 0.5, 1))
    if kind != "kite":
        cone("Tail", 0.0022, 0.012, (0, 0.009 * w, 0.004), skin, body_root, rot=(math.radians(-110), 0, 0), verts=10)

    # Head (pivot at neck)
    head = empty("Head", (0, 0, 0.0195), body_root)
    hs = 1.08 if heavy else 1.0
    sphere("Skull", 0.0098 * hs, (0, 0, 0.0082), skin, head, scale=(1.06, 0.96, 0.92))
    sphere("Snout", 0.0048 * hs, (0, -0.0083 * hs, 0.0058), belly, head, scale=(1.15, 0.9, 0.82))
    sphere("Nose", 0.0017, (0, -0.0127 * hs, 0.0072), "nose", head, scale=(1.3, 1, 0.9))
    for sx in (-1, 1):
        sphere("Eye", 0.0026, (sx * 0.0041, -0.0073 * hs, 0.0108), "eye_glow", head)
        sphere("Pupil", 0.0011, (sx * 0.0043, -0.0097 * hs, 0.0108), "pupil", head)
        # brow
        box("Brow", (0.0042, 0.0012, 0.0011), (sx * 0.0042, -0.0083 * hs, 0.0138), skin, head,
            rot=(0, sx * math.radians(-18 if heavy else 12), 0), bev=0.0004)
        cone("Tooth", 0.0009, 0.0026, (sx * 0.0016, -0.0118 * hs, 0.0036), "tooth", head, rot=(math.pi, 0, 0), verts=6)
        # Ears: long, floppy, with pink inner
        ear = empty("Ear_L" if sx < 0 else "Ear_R", (sx * 0.0062, 0.0006, 0.0145), head)
        ear.rotation_euler = Euler((math.radians(-8), sx * math.radians(52), sx * math.radians(-10)), "XYZ")
        outer = cone("EarOuter", 0.0047, 0.0165 if not heavy else 0.012, (0, 0, 0), skin, ear, verts=14)
        outer.scale = (1, 0.38, 1)
        inner = cone("EarInner", 0.0031, 0.012 if not heavy else 0.009, (0, -0.0012, 0.0008), "inner_ear", ear, verts=12)
        inner.scale = (1, 0.25, 1)

    # Gear on the head
    if kind == "brute":
        helm = sphere("Helmet", 0.0102 * hs, (0, 0.0008, 0.0105), "iron", head, scale=(1.08, 1.02, 0.7))
        for sx in (-1, 1):
            tube("Horn", [(sx * 0.008, 0, 0.014), (sx * 0.0125, -0.001, 0.0175), (sx * 0.0145, -0.004, 0.0225)],
                 lambda t: 0.0024 * (1 - t) + 0.0003, "tooth", head)
    if kind == "warlord":
        crown = cylinder("Crown", 0.0068, 0.0045, (0, 0, 0.0185), "gold", head, verts=10, r2=0.0076)
        for i in range(5):
            a = 2 * math.pi * i / 5
            cone("CrownSpike", 0.0016, 0.0045, (math.cos(a) * 0.0068, math.sin(a) * 0.0068, 0.0205), "gold", head, verts=6)
            sphere("Gem", 0.0009, (math.cos(a) * 0.0072, math.sin(a) * 0.0072, 0.0185), "banner_red", head)
    if kind == "digger":
        # Miner's helmet with a glowing lamp, dirt-smudged goggles pushed up on top.
        sphere("Hardhat", 0.0104, (0, 0.0004, 0.0108), "helmet_yellow", head, scale=(1.08, 1.04, 0.68))
        torus("Brim", 0.0102, 0.0012, (0, 0.0004, 0.0102), "helmet_yellow", head, seg=28, ring=6)
        cylinder("LampHousing", 0.0028, 0.0024, (0, -0.0096, 0.0128), "iron", head, rot=(math.radians(90), 0, 0), verts=14)
        sphere("Lamp", 0.0021, (0, -0.0109, 0.0128), "lamp_glow", head, scale=(1, 0.5, 1))
        for sx in (-1, 1):
            torus("Goggle", 0.0022, 0.0006, (sx * 0.0036, -0.0062, 0.0168), "wood_dark", head,
                  rot=(math.radians(60), 0, 0), seg=14, ring=5)
        sphere("Smudge", 0.0024, (0.004, -0.0088, 0.0052), "earth", head, scale=(1, 0.3, 0.7))
    if kind == "kite":
        # goggles
        for sx in (-1, 1):
            torus("Goggle", 0.0027, 0.0007, (sx * 0.0041, -0.0078, 0.0108), "wood_dark", head,
                  rot=(math.radians(90), 0, 0), seg=16, ring=6)
        torus("Strap", 0.0098, 0.0006, (0, 0, 0.0108), "wood_dark", head, seg=28, ring=5)

    # Arms (pivot at shoulder), hands
    arm_len = 0.0115 if heavy else 0.01
    for sx in (-1, 1):
        arm = empty("Arm_L" if sx < 0 else "Arm_R", (sx * 0.0098 * w, -0.001, 0.0145), body_root)
        a = sphere("ArmMesh", 0.0034 * w, (0, 0, -arm_len / 2), skin, arm, scale=(0.85, 0.85, arm_len / 0.0068 * 0.5 + 0.9))
        sphere("Hand", 0.0032 * w, (0, -0.0005, -arm_len), belly, arm)
        arm.rotation_euler = Euler((math.radians(-15), sx * math.radians(-12), 0), "XYZ")
        if sx > 0 and kind == "gnawling":
            club = empty("Club", (0, -0.001, -arm_len), arm)
            club.rotation_euler = Euler((math.radians(35), 0, 0), "XYZ")
            cylinder("Handle", 0.0011, 0.010, (0, 0, 0.004), "wood", club, verts=8)
            sphere("ClubHead", 0.0032, (0, 0, 0.011), "wood_dark", club, scale=(1, 1, 1.4))
            for i in range(4):
                a2 = i * math.pi / 2
                cone("Stud", 0.0008, 0.0016, (math.cos(a2) * 0.0028, math.sin(a2) * 0.0028, 0.012), "iron", club,
                     rot=(0, math.radians(90), a2), verts=6)
        if sx > 0 and kind == "digger":
            pick = empty("Pick", (0, -0.001, -arm_len), arm)
            pick.rotation_euler = Euler((math.radians(35), 0, 0), "XYZ")
            cylinder("Handle", 0.001, 0.016, (0, 0, 0.007), "wood", pick, verts=8)
            tube("PickHead", [(0, -0.0075, 0.0125), (0, -0.002, 0.0152), (0, 0.002, 0.0152), (0, 0.0075, 0.0125)],
                 lambda t: 0.0013 * (1 - abs(t - 0.5)) + 0.0004, "steel", pick, ring=6)
        if sx < 0 and kind == "digger":
            # A sack of loot (or dirt) slung on the off hand.
            sphere("Sack", 0.0044, (0, 0.002, -arm_len - 0.002), "cloth_cream", arm, scale=(1, 1, 1.15))
        if sx > 0 and kind in ("brute", "warlord"):
            mace = empty("Mace", (0, -0.001, -arm_len), arm)
            mace.rotation_euler = Euler((math.radians(35), 0, 0), "XYZ")
            cylinder("Handle", 0.0014, 0.014, (0, 0, 0.006), "wood_dark", mace, verts=8)
            sphere("MaceHead", 0.0045, (0, 0, 0.0145), "iron", mace)
            for i in range(8):
                th = 2 * math.pi * i / 8
                d = Vector((math.cos(th), math.sin(th), 0.3 if i % 2 else -0.3)).normalized()
                spike = cone("Spike", 0.0012, 0.0032, tuple(Vector((0, 0, 0.0145)) + d * 0.0038), "steel", mace, verts=6)
                spike.rotation_euler = d.to_track_quat("Z", "Y").to_euler()
        if sx < 0 and kind in ("brute", "warlord"):
            sphere("Pauldron", 0.0052, (0, 0, 0.0005), "iron", arm, scale=(1.1, 1.1, 0.7))

    # Legs (pivot at hip) and feet
    for sx in (-1, 1):
        leg = empty("Leg_L" if sx < 0 else "Leg_R", (sx * 0.0048 * w, 0, 0.0072), root)
        sphere("LegMesh", 0.0034 * w, (0, 0, -0.0035), skin, leg, scale=(0.9, 0.9, 1.25))
        sphere("Foot", 0.0034 * w, (0, -0.002, -0.0062), "skin_brute" if not heavy else "black", leg, scale=(1.0, 1.45, 0.55))

    if kind == "warlord":
        # Cape
        cape = tube("Cape", [(0, 0.0105, 0.0245), (0, 0.0135, 0.014), (0, 0.016, 0.002)],
                    lambda t: 0.006 + 0.004 * t, "cape_purple", body_root, ring=10)
        cape.scale = (1.6, 0.35, 1)
        cape.location = (0, 0.002, 0)

    # Kite raider: rider hangs under a patchwork kite
    if kind == "kite":
        kite = empty("Kite", (0, 0.002, 0.034), root)
        for sx in (-1, 1):
            arm = bpy.data.objects["Arm_L" if sx < 0 else "Arm_R"]
            arm.rotation_euler = Euler((math.radians(-170), sx * math.radians(-20), 0), "XYZ")
        bar = cylinder("Crossbar", 0.0008, 0.024, (0, 0, 0.0), "wood_dark", kite, rot=(0, math.radians(90), 0), verts=8)
        # Diamond sail: 4 triangles in alternating colors, tilted back
        sail = empty("Sail", (0, 0.004, 0.026), kite)
        sail.rotation_euler = Euler((math.radians(-22), 0, 0), "XYZ")
        top, bottom, left, right = Vector((0, 0, 0.024)), Vector((0, 0, -0.02)), Vector((-0.018, 0, 0.004)), Vector((0.018, 0, 0.004))
        center = Vector((0, 0.0025, 0.004))
        for i, (a, b) in enumerate([(top, right), (right, bottom), (bottom, left), (left, top)]):
            bm = bmesh.new()
            vs = [bm.verts.new(p) for p in (center, a, b)]
            bm.faces.new(vs)
            bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.0006)
            new_object("Panel", bm, "kite_orange" if i % 2 == 0 else "cloth_cream", parent=sail)
        tube("Spar", [tuple(top), tuple(center), tuple(bottom)], 0.0005, "wood_dark", sail, ring=6)
        tube("Spar2", [tuple(left), tuple(center), tuple(right)], 0.0005, "wood_dark", sail, ring=6)
        for sx in (-1, 1):
            tube("Line", [(sx * 0.011, 0, 0), (sx * 0.006, 0.004, 0.022)], 0.00025, "rope", kite, ring=4)
        # Tail with bows
        tail_pts = [(0, 0.006 + 0.004 * i, 0.006 - 0.008 * i + 0.002 * math.sin(i * 1.3)) for i in range(6)]
        tail = tube("KiteTail", tail_pts, 0.00035, "rope", sail, ring=4)
        for i, p in enumerate(tail_pts[1:]):
            bow = box("Bow", (0.004, 0.0006, 0.002), p, "kite_teal" if i % 2 else "kite_orange", sail, rot=(0, 0, 0), bev=0.0002)
    return root


# ----------------------------------------------------------------------------- buildings


def battlements(parent, cx, cy, z, half, step, material):
    n = int(round(2 * half / step))
    for i in range(n + 1):
        t = -half + i * (2 * half / n)
        if i % 2 == 0:
            for (x, y) in ((cx + t, cy - half), (cx + t, cy + half), (cx - half, cy + t), (cx + half, cy + t)):
                box("Merlon", (step * 0.95, step * 0.95, step * 1.1), (x, y, z + step * 0.55), material, parent, bev=step * 0.12)


def keep():
    root = empty("Keep")
    rng = random.Random(4)
    # plinth
    box("Plinth", (0.104, 0.104, 0.008), (0, 0, 0.004), "stone_dark", root, bev=0.0015)
    # main hall
    box("Hall", (0.09, 0.09, 0.064), (0, 0, 0.04), "stone", root, bev=0.0012)
    # stone courses: slightly protruding blocks for texture
    for z in (0.016, 0.03, 0.044, 0.058):
        for side in range(4):
            for i in range(5):
                if rng.random() < 0.45:
                    continue
                t = -0.036 + i * 0.018 + rng.uniform(-0.003, 0.003)
                size = (rng.uniform(0.010, 0.016), 0.0016, rng.uniform(0.007, 0.010))
                pos = {0: (t, -0.0452, z), 1: (t, 0.0452, z), 2: (-0.0452, t, z), 3: (0.0452, t, z)}[side]
                rot = (0, 0, 0) if side < 2 else (0, 0, math.pi / 2)
                box("Stone", size, pos, rng.choice(["stone_light", "stone_dark", "stone"]), root, rot=rot, bev=0.0007)
    box("Walk", (0.094, 0.094, 0.004), (0, 0, 0.074), "stone_dark", root, bev=0.001)
    battlements(root, 0, 0, 0.076, 0.044, 0.009, "stone")
    # corner turrets
    for sx in (-1, 1):
        for sy in (-1, 1):
            x, y = sx * 0.047, sy * 0.047
            cylinder("Turret", 0.0175, 0.104, (x, y, 0.052), "stone", root, verts=20, bev=0.0008)
            cylinder("Corbel", 0.021, 0.007, (x, y, 0.1, ), "stone_dark", root, verts=20, bev=0.001)
            for i in range(6):
                a = 2 * math.pi * i / 6
                box("TMerlon", (0.007, 0.006, 0.008), (x + math.cos(a) * 0.018, y + math.sin(a) * 0.018, 0.1075), "stone",
                    root, rot=(0, 0, a), bev=0.0008)
            cone("TurretRoof", 0.023, 0.04, (x, y, 0.1035), "roof", root, verts=20)
            sphere("Finial", 0.0024, (x, y, 0.1445), "gold", root)
            # arrow slit
            ang = math.atan2(-y, -x)
            box("Slit", (0.0024, 0.0015, 0.011), (x - math.cos(ang) * -0.0172 * -1 if False else x + (0.0172 if sx > 0 else -0.0172) * 0.0, y - 0.0168 if sy < 0 else y + 0.0168, 0.06),
                "window_glow", root)
    # donjon
    box("Donjon", (0.052, 0.052, 0.056), (0, 0, 0.104), "stone_light", root, bev=0.0012)
    for sx in (-1, 1):
        box("DWindow", (0.008, 0.002, 0.013), (sx * 0.012, -0.0265, 0.106), "window_glow", root, bev=0.0005)
        cylinder("DWindowArch", 0.004, 0.002, (sx * 0.012, -0.0265, 0.1125), "window_glow", root, rot=(math.radians(90), 0, 0), verts=12)
    # pyramid roof with eaves
    roof = cone("DonjonRoof", 0.046, 0.05, (0, 0, 0.132), "roof", root, verts=4, smooth=False)
    roof.rotation_euler = (0, 0, math.radians(45))
    bevel(roof, 0.0012, 1)
    box("Eave", (0.058, 0.058, 0.004), (0, 0, 0.133), "roof_dark", root, bev=0.0012)
    # flag
    cylinder("Pole", 0.0011, 0.05, (0, 0, 0.19), "wood_dark", root, verts=8)
    sphere("PoleTop", 0.0018, (0, 0, 0.2155), "gold", root)
    flag = empty("Flag", (0, 0, 0.21), root)
    bm = bmesh.new()
    cols, rows = 8, 4
    grid = [[bm.verts.new((0.024 * c / cols, 0.0016 * math.sin(c * 0.9), -0.015 * r / rows)) for c in range(cols + 1)] for r in range(rows + 1)]
    for r in range(rows):
        for c in range(cols):
            bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c]))
    bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.0008)
    f = new_object("FlagCloth", bm, "banner_red", smooth=True, parent=flag)
    f.location = (0.0011, 0, 0)
    sphere("FlagEmblem", 0.0035, (0.012, -0.0012, -0.0075), "gold", flag, scale=(1, 0.3, 1))
    # gate
    box("GateFrame", (0.028, 0.004, 0.034), (0, -0.0455, 0.025), "stone_light", root, bev=0.0012)
    cylinder("GateArchFrame", 0.014, 0.004, (0, -0.0455, 0.042), "stone_light", root, rot=(math.radians(90), 0, 0), verts=24)
    box("Door", (0.02, 0.004, 0.026), (0, -0.0475, 0.021), "wood", root, bev=0.0006)
    cylinder("DoorArch", 0.01, 0.004, (0, -0.0475, 0.034), "wood", root, rot=(math.radians(90), 0, 0), verts=20)
    for z in (0.014, 0.028):
        box("Band", (0.021, 0.0012, 0.0018), (0, -0.0498, z), "iron", root)
    sphere("Knocker", 0.0014, (0.005, -0.05, 0.021), "gold", root)
    # banners on the front wall
    for sx in (-1, 1):
        box("Banner", (0.013, 0.0012, 0.03), (sx * 0.028, -0.0458, 0.05), "banner_red", root, bev=0.0003)
        box("BannerTrim", (0.014, 0.0014, 0.002), (sx * 0.028, -0.0462, 0.0652), "gold", root)
        cone("BannerTip", 0.0065, 0.006, (sx * 0.028, -0.0458, 0.035), "banner_red", root, rot=(math.pi, 0, 0), verts=4)
        sphere("BannerSigil", 0.0032, (sx * 0.028, -0.0468, 0.053), "gold", root, scale=(1, 0.3, 1))
    # side windows
    for side in (2, 3):
        for t in (-0.015, 0.015):
            x = -0.0455 if side == 2 else 0.0455
            box("Window", (0.002, 0.007, 0.012), (x, t, 0.05), "window_glow", root)
    # torches by the door
    for sx in (-1, 1):
        cylinder("Torch", 0.0012, 0.008, (sx * 0.018, -0.048, 0.03), "wood_dark", root, verts=8)
        sphere("TorchFlame", 0.0022, (sx * 0.018, -0.048, 0.0355), "window_glow", root, scale=(1, 1, 1.5))
    return root


def ruins():
    """What is left of the keep after a defeat: broken wall stumps and turret stubs around a
    rubble heap, the donjon roof fallen on its side, a snapped flagpole with the torn banner and
    a few charred beams. Same footprint as the keep, so it drops in where the keep stood."""
    root = empty("Ruins")
    rng = random.Random(11)
    box("Plinth", (0.104, 0.104, 0.006), (0, 0, 0.003), "stone_dark", root, bev=0.0015)
    # Broken curtain walls: segments of uneven height with gaps.
    for side in range(4):
        for i in range(5):
            if rng.random() < 0.3:
                continue
            t = -0.036 + i * 0.018
            h = rng.uniform(0.008, 0.034) * (1.3 if i in (0, 4) else 1.0)
            pos = {0: (t, -0.043, h / 2 + 0.006), 1: (t, 0.043, h / 2 + 0.006),
                   2: (-0.043, t, h / 2 + 0.006), 3: (0.043, t, h / 2 + 0.006)}[side]
            rot = (0, 0, 0) if side < 2 else (0, 0, math.pi / 2)
            seg = box("Wall", (0.0175, 0.008, h), pos, rng.choice(["stone", "stone", "stone_dark"]), root,
                      rot=(rng.uniform(-0.08, 0.08), rng.uniform(-0.08, 0.08), rot[2]), bev=0.0012)
    # Turret stubs with jagged crowns.
    for n, (sx, sy) in enumerate(((-1, -1), (1, -1), (-1, 1), (1, 1))):
        x, y = sx * 0.047, sy * 0.047
        h = (0.05, 0.026, 0.038, 0.018)[n]
        cylinder("Stub", 0.0175, h, (x, y, h / 2 + 0.003), "stone", root, verts=20, bev=0.0008)
        for i in range(5):
            a = 2 * math.pi * i / 5 + rng.uniform(-0.3, 0.3)
            ch = rng.uniform(0.004, 0.012)
            box("Jag", (0.008, 0.006, ch), (x + math.cos(a) * 0.013, y + math.sin(a) * 0.013, h + ch / 2),
                rng.choice(["stone", "stone_light"]), root, rot=(rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), a), bev=0.0008)
    # Rubble heap: a dusty mound under blocks piled on top of it.
    sphere("Heap", 0.048, (0, 0, 0.004), "stone_dark", root, scale=(1, 1, 0.5), seg=20, rings=10)
    for i in range(120):
        r = 0.05 * math.sqrt(rng.random())
        a = rng.uniform(0, 2 * math.pi)
        x, y = math.cos(a) * r, math.sin(a) * r
        top = 0.024 * math.sqrt(max(0, 1 - (r / 0.05) ** 2)) + 0.004
        z = rng.uniform(top * 0.7, top)
        size = rng.uniform(0.006, 0.013)
        box("Rubble", (size, size * rng.uniform(0.7, 1.2), size * rng.uniform(0.6, 1.0)), (x, y, z),
            rng.choice(["stone", "stone_light", "stone_dark", "stone"]), root,
            rot=(rng.uniform(0, 3), rng.uniform(0, 3), rng.uniform(0, 3)), bev=0.001, segs=1)
    # Loose blocks that tumbled out onto the grass.
    for i in range(14):
        a = rng.uniform(0, 2 * math.pi)
        r = rng.uniform(0.062, 0.09)
        size = rng.uniform(0.005, 0.009)
        box("Tumbled", (size, size, size * 0.8), (math.cos(a) * r, math.sin(a) * r, size * 0.4),
            rng.choice(["stone", "stone_dark"]), root, rot=(0, 0, rng.uniform(0, 3)), bev=0.0008, segs=1)
    # The donjon roof, fallen and tipped over against the heap.
    roof = cone("FallenRoof", 0.04, 0.044, (0.02, 0.016, 0.034), "roof", root, verts=4, smooth=False)
    roof.rotation_euler = (math.radians(78), math.radians(-8), math.radians(35))
    bevel(roof, 0.0012, 1)
    # Two turret roofs: one on its side in front, one crushed into the rubble.
    tr = cone("TurretRoof", 0.023, 0.04, (-0.03, -0.068, 0.013), "roof", root, verts=20)
    tr.rotation_euler = (math.radians(100), 0, math.radians(20))
    tr2 = cone("TurretRoof2", 0.021, 0.034, (0.05, 0.03, 0.03), "roof_dark", root, verts=20)
    tr2.rotation_euler = (math.radians(-35), math.radians(25), 0)
    # Charred beams poking out.
    for i, (x, y, rx, rz) in enumerate(((-0.012, 0.01, 50, 20), (0.008, -0.018, -40, 70), (-0.024, -0.01, 35, -40))):
        box("Beam", (0.004, 0.004, 0.05), (x, y, 0.03), "earth_dark", root,
            rot=(math.radians(rx), 0, math.radians(rz)), bev=0.0006)
    # Snapped flagpole leaning out of the heap, banner hanging torn.
    pole = empty("Pole", (-0.006, -0.004, 0.03), root)
    pole.rotation_euler = (math.radians(-28), math.radians(18), 0)
    cylinder("PoleShaft", 0.0011, 0.05, (0, 0, 0.025), "wood_dark", pole, verts=8)
    bm = bmesh.new()
    cols, rows = 6, 4
    grid = [[bm.verts.new((0.018 * c / cols, 0.0018 * math.sin(c * 1.3), -0.014 * r / rows - (0.004 if (c + r) % 3 == 0 and r == rows else 0)))
             for c in range(cols + 1)] for r in range(rows + 1)]
    for r in range(rows):
        for c in range(cols):
            if r == rows - 1 and c in (2, 5):
                continue  # torn
            bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c]))
    bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.0008)
    f = new_object("Tatter", bm, "banner_red", smooth=True, parent=pole)
    f.location = (0.0011, 0, 0.048)
    # Scorched ground ring.
    flat_blob("Scorch", 0, 0, 0.075, 0.0007, "earth_dark", root, rng, n=18)
    return root


def archer_tower():
    root = empty("Tower")
    for sx in (-1, 1):
        for sy in (-1, 1):
            leg = cylinder("Leg", 0.0028, 0.082, (sx * 0.0135, sy * 0.0135, 0.041), "wood", root, verts=10)
            leg.rotation_euler = (sy * math.radians(-4), sx * math.radians(4), 0)
            cylinder("Foot", 0.004, 0.004, (sx * 0.016, sy * 0.016, 0.002), "stone_dark", root, verts=10)
    # cross braces
    for side in range(4):
        for z0, z1 in ((0.008, 0.042), (0.042, 0.076)):
            sx = 1 if side in (0, 1) else -1
            if side % 2 == 0:
                tube("Brace", [(-0.014, sx * 0.0145, z0), (0.014, sx * 0.0145, z1)], 0.0011, "wood_dark", root, ring=6)
            else:
                tube("Brace", [(sx * 0.0145, -0.014, z0), (sx * 0.0145, 0.014, z1)], 0.0011, "wood_dark", root, ring=6)
    # ladder at the back
    for sx in (-1, 1):
        cylinder("Rail", 0.0009, 0.08, (sx * 0.005, 0.021, 0.04), "wood_light", root, rot=(math.radians(-8), 0, 0), verts=6)
    for i in range(7):
        z = 0.008 + i * 0.011
        cylinder("Rung", 0.0007, 0.011, (0, 0.0195 + z * 0.14, z), "wood_light", root, rot=(0, math.radians(90), 0), verts=6)
    # platform planks
    for i in range(5):
        box("Plank", (0.042, 0.0078, 0.0035), (0, -0.016 + i * 0.008, 0.0835), rng_pick(i, ["wood", "wood_light", "wood"]), root, bev=0.0005)
    # railing
    for sx in (-1, 1):
        for sy in (-1, 1):
            cylinder("Post", 0.0013, 0.04, (sx * 0.0195, sy * 0.0195, 0.104), "wood_dark", root, verts=8)
    for side in range(4):
        if side == 0:
            box("Rail", (0.04, 0.0018, 0.0022), (0, -0.0195, 0.094), "wood_dark", root, bev=0.0004)
        elif side == 1:
            box("Rail", (0.04, 0.0018, 0.0022), (0, 0.0195, 0.094), "wood_dark", root, bev=0.0004)
        else:
            x = -0.0195 if side == 2 else 0.0195
            box("Rail", (0.0018, 0.04, 0.0022), (x, 0, 0.094), "wood_dark", root, bev=0.0004)
    # thatched roof
    roof = cone("Roof", 0.031, 0.03, (0, 0, 0.123), "thatch", root, verts=8, smooth=False)
    bevel(roof, 0.0008, 1)
    cylinder("RoofRim", 0.031, 0.0035, (0, 0, 0.1235), "wood_dark", root, verts=8, smooth=False)
    sphere("RoofKnob", 0.0022, (0, 0, 0.153), "wood_dark", root)
    # archer (rotates to aim)
    archer = empty("Archer", (0, 0, 0.0855), root)
    sphere("Torso", 0.0062, (0, 0, 0.007), "hood_green", archer, scale=(1, 0.9, 1.25))
    sphere("Face", 0.0045, (0, -0.0012, 0.0158), "skin_human", archer)
    hood = cone("Hood", 0.0055, 0.011, (0, 0.0004, 0.0145), "hood_green", archer, verts=12)
    hood.rotation_euler = (math.radians(12), 0, 0)
    for sx in (-1, 1):
        sphere("Eye", 0.0006, (sx * 0.0016, -0.0055, 0.0162), "black", archer)
    bow = torus("Bow", 0.0085, 0.0007, (0.0055, -0.006, 0.01), "wood_dark", archer, rot=(0, math.radians(90), 0), seg=20, ring=6, arc=0.42)
    bow.rotation_euler = (math.radians(-60), math.radians(90), 0)
    tube("String", [(0.0055, -0.0042, 0.0178), (0.0055, -0.0002, 0.0098), (0.0055, -0.0042, 0.0022)], 0.00018, "feather", archer, ring=4)
    cylinder("Quiver", 0.002, 0.009, (-0.003, 0.0055, 0.011), "wood_dark", archer, rot=(math.radians(20), 0, 0), verts=8)
    for i in range(3):
        cone("Fletch", 0.0009, 0.002, (-0.003 + (i - 1) * 0.0012, 0.0072, 0.0158), "feather", archer, verts=5)
    return root


_rng_pick_state = random.Random(11)


def rng_pick(i, options):
    return options[i % len(options)]


def warden():
    root = empty("Warden")
    sphere("Torso", 0.0092, (0, 0, 0.0125), "steel", root, scale=(1, 0.9, 1.15))
    tab = cylinder("Tabard", 0.0092, 0.016, (0, 0, 0.0095), "tabard_blue", root, verts=16, r2=0.0078)
    sphere("TabardSigil", 0.0026, (0, -0.0093, 0.012), "gold", root, scale=(1, 0.3, 1))
    torus("Belt", 0.0088, 0.0008, (0, 0, 0.0062), "wood_dark", root, seg=24, ring=6)
    for sx in (-1, 1):
        sphere("Leg", 0.0032, (sx * 0.004, 0, 0.0025), "iron", root, scale=(1, 1.2, 0.9))
    head = empty("Head", (0, 0, 0.022), root)
    sphere("Face", 0.0068, (0, 0, 0.0052), "skin_human", head)
    sphere("Helmet", 0.0075, (0, 0.0005, 0.0072), "steel", head, scale=(1, 1, 0.82))
    box("Nasal", (0.0012, 0.0015, 0.0055), (0, -0.0072, 0.0048), "steel", head, bev=0.0003)
    plume = tube("Plume", [(0, 0.001, 0.013), (0, 0.004, 0.0175), (0, 0.009, 0.019), (0, 0.013, 0.016)],
                 lambda t: 0.0022 * (1 - 0.6 * t), "plume_red", head, ring=8)
    for sx in (-1, 1):
        sphere("Eye", 0.0008, (sx * 0.0024, -0.006, 0.0058), "black", head)
    # shield arm (left)
    arm_l = empty("Arm_L", (-0.0095, 0, 0.0175), root)
    sphere("ArmMesh", 0.0028, (0, 0, -0.004), "steel", arm_l, scale=(1, 1, 1.6))
    shield = empty("Shield", (-0.003, -0.006, -0.005), arm_l)
    cylinder("ShieldFace", 0.0095, 0.0018, (0, 0, 0), "tabard_blue", shield, rot=(math.radians(90), 0, 0), verts=24, bev=0.0004)
    torus("ShieldRim", 0.0093, 0.0008, (0, -0.0001, 0), "gold", shield, rot=(math.radians(90), 0, 0), seg=28, ring=6)
    sphere("Boss", 0.0026, (0, -0.0012, 0), "gold", shield, scale=(1, 0.6, 1))
    # spear arm (right), Spear has its own pivot for the thrust
    arm_r = empty("Arm_R", (0.0095, 0, 0.0175), root)
    sphere("ArmMesh", 0.0028, (0, 0, -0.004), "steel", arm_r, scale=(1, 1, 1.6))
    spear = empty("Spear", (0.001, -0.002, -0.007), arm_r)
    spear.rotation_euler = (math.radians(62), 0, 0)
    cylinder("Shaft", 0.0009, 0.058, (0, 0, 0.012), "wood", spear, verts=8)
    cone("Head", 0.0022, 0.009, (0, 0, 0.041), "steel", spear, verts=4, smooth=False)
    box("Pennant", (0.0004, 0.006, 0.004), (0, 0.003, 0.036), "plume_red", spear, bev=0.0001)
    return root


def palisade():
    root = empty("Palisade")
    rng = random.Random(9)
    n = 9
    for i in range(n):
        x = -0.06 + 0.12 * i / (n - 1)
        h = 0.031 + rng.uniform(0, 0.007)
        r = 0.0056 + rng.uniform(-0.0006, 0.0006)
        log = cylinder("Log", r, h, (x, rng.uniform(-0.001, 0.001), h / 2), rng.choice(["bark", "wood", "bark"]), root, verts=10)
        log.rotation_euler = (rng.uniform(-0.05, 0.05), rng.uniform(-0.06, 0.06), rng.uniform(0, 1))
        cone("Point", r, 0.009, (x, 0, h), "wood_light", root, verts=10)
        cylinder("Ring", r * 0.9, 0.0008, (x, 0, h + 0.0002), "wood_light", root, verts=10)
    for z in (0.011, 0.025):
        box("Beam", (0.13, 0.003, 0.0035), (0, 0.0062, z), "wood_dark", root, bev=0.0006)
        for i in range(0, n, 2):
            x = -0.06 + 0.12 * i / (n - 1)
            torus("Rope", 0.0061, 0.0007, (x, 0, z), "rope", root, seg=16, ring=5)
    # little earth berm along the base
    box("Berm", (0.13, 0.016, 0.004), (0, 0.001, 0.001), "earth", root, bev=0.0018)
    return root


def bramble():
    """A low, dense thicket: a mound of small leaves with thin thorny canes arching over and
    through it, plus a few berries. About 7 cm across (Tuning.brambleRadius[0] = 3.4 cm) and
    under 3 cm tall, so raiders read as wading into it."""
    root = empty("Bramble")
    rng = random.Random(21)
    flat_blob("Soil", 0, 0, 0.036, 0.0006, "earth_dark", root, rng, n=16)
    # The mound: many small, flattened leaf clumps over a low dome.
    for k in range(46):
        a = rng.uniform(0, 2 * math.pi)
        r = 0.03 * math.sqrt(rng.uniform(0, 1))
        dome = 0.016 * (1 - (r / 0.032) ** 2) + 0.003
        sphere("Leaves", rng.uniform(0.0045, 0.0068), (math.cos(a) * r, math.sin(a) * r, dome * rng.uniform(0.7, 1.0)),
               rng.choice(["bramble_leaf", "bramble_leaf_dark", "leaf_dark"]), root,
               scale=(1.25, 1.0, 0.55), rot=(rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), rng.uniform(0, 3)), seg=8, rings=5)
    # Canes: thin arcs from inside the mound, up over it and down past its edge, curling sideways.
    for i in range(16):
        a = 2 * math.pi * i / 16 + rng.uniform(-0.25, 0.25)
        r0 = rng.uniform(0.0, 0.012)
        r1 = rng.uniform(0.028, 0.038)
        height = rng.uniform(0.022, 0.03)
        curl = rng.uniform(-0.6, 0.6)
        pts = []
        for k in range(11):
            t = k / 10
            r = r0 + (r1 - r0) * t
            ang = a + curl * t
            pts.append((math.cos(ang) * r, math.sin(ang) * r, 0.002 + height * math.sin(math.pi * t) * (1 - 0.25 * t)))
        tube("Cane", pts, lambda u: 0.00095 * (1 - 0.5 * u), "bramble_cane", root, ring=6)
        for k in range(1, 10):
            x, y, z = pts[k]
            cone("Thorn", 0.00055, 0.0026, (x, y, z), "thorn", root, verts=4, smooth=False,
                 rot=(rng.uniform(-1.2, 1.2), rng.uniform(-1.2, 1.2), 0))
            if k in (3, 7):
                sphere("Leaf", 0.0026, (x, y, z + 0.0008), rng.choice(["bramble_leaf", "leaf"]), root,
                       scale=(1.6, 0.8, 0.35), rot=(0, 0, rng.uniform(0, 3)), seg=6, rings=4)
    # Berries in little bunches of three.
    for k in range(4):
        a = rng.uniform(0, 2 * math.pi)
        r = rng.uniform(0.008, 0.022)
        for b in range(3):
            off = (math.cos(b * 2.1) * 0.0022, math.sin(b * 2.1) * 0.0022)
            sphere("Berry", 0.0019, (math.cos(a) * r + off[0], math.sin(a) * r + off[1], 0.016 * (1 - (r / 0.032) ** 2) + 0.007),
                   "berry", root, seg=8, rings=6)
    return root


def arrow():
    """Tip points along RealityKit -Z (Blender +Y): the game aims arrows with look(at:), whose forward is -Z."""
    root = empty("Arrow")
    cylinder("Shaft", 0.0006, 0.026, (0, 0, 0), "alloy", root, rot=(math.radians(90), 0, 0), verts=6)
    cone("Tip", 0.0013, 0.004, (0, 0.013, 0), "neon_cyan", root, rot=(math.radians(-90), 0, 0), verts=4, smooth=False)
    for i in range(3):
        a = 2 * math.pi * i / 3
        box("Fletch", (0.0002, 0.006, 0.0022), (math.cos(a) * 0.0011, -0.011, math.sin(a) * 0.0011), "neon_cyan", root,
            rot=(0, a, 0))
    return root


def bow():
    """The player's neon longbow (carbon limbs, glowing nocks), held in the hand: 22 cm, grip at the origin, limbs along Y, shooting
    toward RealityKit -Z with the tips swept back toward the archer (+Z). The string is drawn by
    the game from the tips (0, +-0.108, 0.034) to the drawing hand."""
    root = empty("Bow")
    n = 28

    def limb_point(t):
        sweep = 0.03 * t * t + 0.012 * max(0.0, abs(t) - 0.8) / 0.2  # tips flick back
        return rk(0, 0.108 * t, sweep)

    pts = [limb_point(-1 + 2 * i / n) for i in range(n + 1)]
    tube("Limbs", pts, lambda k: 0.0018 + 0.0032 * (1 - abs(2 * k - 1)) ** 0.7, "carbon", root, ring=10)
    cylinder("Grip", 0.0052, 0.034, rk(0, 0, 0.0005), "alloy", root, rot=(0, 0, 0), verts=12)
    for sign in (1, -1):
        sphere("Nock", 0.0026, rk(0, 0.108 * sign, 0.034), "neon_cyan", root, seg=10, rings=6)
        cylinder("Band", 0.0042, 0.003, rk(0, 0.019 * sign, 0.0006), "neon_cyan", root, verts=12)
    box("Rest", (0.003, 0.004, 0.006), rk(0.004, 0.012, -0.001), "carbon", root, bev=0.001)
    return root


# ----------------------------------------------------------------------------- the board

BURROWS = [(-0.22, -0.195), (0, -0.2), (0.22, -0.195), (-0.315, -0.06), (0.315, -0.06)]  # RealityKit x, z
KEEP = (0.0, 0.06)
HALF_W, HALF_D = 0.35, 0.225


def board():
    rng = random.Random(21)
    root = empty("Board")
    w, d = HALF_W * 2, HALF_D * 2
    # Slab: grass top at height 0, earth sides, stone foundation band
    box("Earth", (w, d, 0.014), (0, 0, -0.0085), "earth", root, bev=0.004, segs=3)
    box("Strata", (w + 0.002, d + 0.002, 0.004), (0, 0, -0.0125), "stone_dark", root, bev=0.0015)
    top = box("Grass", (w - 0.004, d - 0.004, 0.003), (0, 0, -0.0015), "grass", root, bev=0.0014, segs=3)
    # Grass lip hanging over the edge, in clumps
    for i in range(70):
        side = i % 4
        t = rng.uniform(-1, 1)
        if side < 2:
            pos = (t * (HALF_W - 0.01), (HALF_D - 0.002) * (1 if side == 0 else -1), -0.002)
        else:
            pos = ((HALF_W - 0.002) * (1 if side == 2 else -1), t * (HALF_D - 0.01), -0.002)
        sphere("Lip", rng.uniform(0.004, 0.007), pos, rng.choice(["grass", "grass_dark"]), root, scale=(1.4, 1.4, 0.45), seg=10, rings=6)
    # Grass patches: flat, irregular, flat-shaded decals (the walking surface stays flat)
    # Patches never overlap (coplanar overlaps z-fight on device) and each sits at its own height.
    placed = []
    for i in range(60):
        if len(placed) >= 22:
            break
        x, z, r = rng.uniform(-0.31, 0.31), rng.uniform(-0.19, 0.19), rng.uniform(0.018, 0.034)
        if any((x - px) ** 2 + (z - pz) ** 2 < (r * 1.1 + pr * 1.1) ** 2 for px, pz, pr in placed):
            continue
        placed.append((x, z, r))
        flat_blob("Patch", x, z, r, 0.0004 + 0.00002 * len(placed), rng.choice(["grass_light", "grass_dark", "grass_dark"]), root, rng)
    # Dirt paths from each burrow toward the keep: one continuous wavy ribbon each
    for bx, bz in BURROWS:
        ex, ez = KEEP[0] + (bx - KEEP[0]) * 0.36, KEEP[1] + (bz - KEEP[1]) * 0.36
        pts, widths = [], []
        steps = 24
        for i in range(steps + 1):
            t = i / steps
            dx, dz = ex - bx, ez - bz
            ln = math.hypot(dx, dz)
            nx, nz = -dz / ln, dx / ln
            wob = 0.008 * math.sin(t * 6.0 + bx * 13) * math.sin(t * math.pi)
            pts.append((bx + dx * t + nx * wob, bz + dz * t + nz * wob))
            widths.append(0.024 + 0.005 * math.sin(i * 1.3) - 0.008 * t)
        ribbon("Path", pts, widths, 0.0012, "path", root)  # 1 mm above the patches
        for i in range(10):  # little stones scattered along the path edges
            t = rng.uniform(0.1, 0.95)
            k = int(t * steps)
            px, pz = pts[k]
            side = rng.choice([-1, 1])
            sphere("PathStone", rng.uniform(0.0012, 0.002), rk(px + side * widths[k] * 0.55, 0.0008, pz + side * widths[k] * 0.1),
                   rng.choice(["stone", "stone_dark"]), root, scale=(1.3, 1.0, 0.6), seg=8, rings=5)
    # Burrows: earthen mound ring + dark hole + pebbles
    for bx, bz in BURROWS:
        cylinder("Mound", 0.026, 0.006, rk(bx, 0.0015, bz), "earth", root, verts=20, r2=0.019)
        cylinder("Hole", 0.0145, 0.0068, rk(bx, 0.002, bz), "hole", root, verts=20)
        for k in range(6):
            a = rng.uniform(0, 2 * math.pi)
            r = rng.uniform(0.026, 0.032)
            sphere("Pebble", rng.uniform(0.0018, 0.003), rk(bx + math.cos(a) * r, 0.001, bz + math.sin(a) * r),
                   rng.choice(["stone", "stone_dark"]), root, scale=(1.3, 1.0, 0.7), seg=8, rings=5)
    # Keep courtyard: flagstones around the keep
    for k in range(22):
        a = 2 * math.pi * k / 22
        r = rng.uniform(0.064, 0.074)
        box("Flagstone", (0.011, 0.008, 0.0016), rk(KEEP[0] + math.cos(a) * r, 0.0006, KEEP[1] + math.sin(a) * r),
            rng.choice(["stone", "stone_dark"]), root, rot=(0, 0, -a), bev=0.0006)

    # Decoration only near the borders and corners so lanes stay clear
    def deco_spot():
        while True:
            x, z = rng.uniform(-0.335, 0.335), rng.uniform(-0.21, 0.21)
            near_edge = abs(x) > 0.29 or abs(z) > 0.18
            clear_of_burrows = all((x - bx) ** 2 + (z - bz) ** 2 > 0.045 ** 2 for bx, bz in BURROWS)
            clear_of_keep = (x - KEEP[0]) ** 2 + (z - KEEP[1]) ** 2 > 0.12 ** 2
            if near_edge and clear_of_burrows and clear_of_keep:
                return x, z

    for i in range(14):  # rocks
        x, z = deco_spot()
        s = rng.uniform(0.004, 0.008)
        rock = sphere("Rock", s, rk(x, s * 0.35, z), rng.choice(["stone", "stone_dark", "stone_light"]), root,
                      scale=(1.3, 1.0, 0.75), rot=(0, 0, rng.uniform(0, 3)), seg=7, rings=5)
    for i in range(12):  # bushes
        x, z = deco_spot()
        for k in range(3):
            sphere("Bush", rng.uniform(0.006, 0.009), rk(x + rng.uniform(-0.006, 0.006), 0.005, z + rng.uniform(-0.006, 0.006)),
                   rng.choice(["leaf", "leaf_dark"]), root, scale=(1, 1, 0.8), seg=12, rings=8)
    for i in range(40):  # flowers
        x, z = rng.uniform(-0.33, 0.33), rng.uniform(-0.21, 0.21)
        if any((x - bx) ** 2 + (z - bz) ** 2 < 0.04 ** 2 for bx, bz in BURROWS):
            continue
        cylinder("Stem", 0.0004, 0.004, rk(x, 0.002, z), "leaf_dark", root, verts=4, smooth=False)
        sphere("Bloom", 0.0013, rk(x, 0.0042, z), rng.choice(["flower_white", "flower_yellow", "flower_pink"]), root,
               seg=6, rings=4)
    for (x, z) in ((-0.32, 0.195), (0.32, 0.195), (-0.335, -0.205), (0.335, -0.205)):  # corner trees
        cylinder("Trunk", 0.0035, 0.03, rk(x, 0.015, z), "bark", root, verts=8, r2=0.0028)
        for k, (dx, dy, dz, r) in enumerate([(0, 0.034, 0, 0.014), (0.007, 0.028, 0.004, 0.011), (-0.006, 0.029, -0.004, 0.011),
                                             (0.002, 0.043, 0.001, 0.009)]):
            sphere("Canopy", r, rk(x + dx, dy, z + dz), "leaf" if k % 2 == 0 else "leaf_dark", root, seg=14, rings=9)
    return root


# ----------------------------------------------------------------------------- run

BUILDERS = [
    ("Gnawling", lambda: raider("gnawling", "Gnawling")),
    ("Brute", lambda: raider("brute", "Brute")),
    ("KiteRaider", lambda: raider("kite", "KiteRaider")),
    ("Warlord", lambda: raider("warlord", "Warlord")),
    ("Digger", lambda: raider("digger", "Digger")),
    ("Keep", keep),
    ("Ruins", ruins),
    ("ArcherTower", archer_tower),
    ("Warden", warden),
    ("Palisade", palisade),
    ("Bramble", bramble),
    ("Arrow", arrow),
    ("Bow", bow),
    ("Board", board),
]

# These now come from hand-made CC0 models (tools/assets/import_kaykit.py). The procedural
# versions stay buildable for comparison with ONLY=Name or LEGACY=1.
KAYKIT = {"Gnawling", "Brute", "KiteRaider", "Warlord", "Digger", "Keep", "Ruins", "ArcherTower", "Warden",
          "Palisade", "Board", "Bramble"}

if __name__ == "__main__":
    only = os.environ.get("ONLY")
    for name, build in BUILDERS:
        if only and name not in only.split(","):
            continue
        if not only and name in KAYKIT and not os.environ.get("LEGACY"):
            continue
        reset_scene()
        build()
        export(name)
        if os.environ.get("SAVE_BLEND"):
            bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, f"{name}.blend"))
    print("ASSETS_DONE")
