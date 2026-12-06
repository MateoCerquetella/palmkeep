"""Palmkeep asset importer: converts hand-made CC0 models by Kay Lousberg (KayKit) to USDZ.

The KayKit packs are CC0 (https://kaylousberg.com). Get them once:
    git clone --depth 1 https://github.com/KayKit-Game-Assets/KayKit-Character-Pack-Skeletons-1.0
    git clone --depth 1 https://github.com/KayKit-Game-Assets/KayKit-Character-Pack-Adventures-1.0
    git clone --depth 1 https://github.com/KayKit-Game-Assets/KayKit-Medieval-Hexagon-Pack-1.0
into one folder, then run headless (Blender 5.x):
    KAYKIT=<that folder> blender -b --factory-startup -noaudio --python tools/assets/import_kaykit.py -- <out_dir>
Optional ONLY=Name,Name builds a subset.

Characters are exported as one skinned mesh with every clip the game uses laid end to end on a
single timeline (24 fps). The clip table is written to Palmkeep/Game/ArtClips.swift; the game
trims the timeline per clip. Props are re-scaled, re-centred and exported static.
Conventions match build_assets.py: meters, origin at the base, facing RealityKit +Z (Blender -Y).
"""
import bpy
import math
import os
import sys
from mathutils import Matrix, Vector

OUT = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "/tmp/palmkeep-assets"
SRC = os.environ.get("KAYKIT", "/tmp/assets-dl")
os.makedirs(OUT, exist_ok=True)
FPS = 24
HERE = os.path.dirname(os.path.abspath(__file__))
CLIPS_SWIFT = os.path.join(HERE, "..", "..", "Palmkeep", "Game", "ArtClips.swift")

SKEL = "KayKit-Character-Pack-Skeletons-1.0/addons/kaykit_character_pack_skeletons"
ADV = "KayKit-Character-Pack-Adventures-1.0/addons/kaykit_character_pack_adventures"
HEX = "KayKit-Medieval-Hexagon-Pack-1.0/addons/kaykit_medieval_hexagon_pack/Assets/gltf"
# CC0 models by Quaternius (quaternius.com, Cyberpunk Game Kit and Toon Shooter characters), saved
# as quaternius/<Name>.glb: see CREDITS.md for the source of each.
QUAT = "quaternius"

# Game clip name -> source action. Every character gets these keys (the game asks by key).
RAIDER_CLIPS = {
    "idle": "Idle_Combat",
    "walk": "Walking_D_Skeletons",
    "attack": "1H_Melee_Attack_Chop",
    "held": "Jump_Idle",
    "fly": "Jump_Idle",
    "hit": "Hit_A",
    "die": "Death_C_Skeletons",
    "rise": "Spawn_Ground_Skeletons",
    "taunt": "Taunt",
    "cheer": "Cheer",
}

# Clip map for the Quaternius robots (no hit or rise clips: a hop stands in).
ROBOT = {"idle": "Idle", "walk": "Walk", "attack": "Attack", "held": "Jump", "fly": "Jump", "hit": "Jump",
         "die": "Death", "rise": "Jump", "taunt": "Shoot", "cheer": "Jump"}

CHARACTERS = {
    # name: (pack, file, keep meshes (None = all), weapons [(asset path, bone)], height m, clip overrides)
    # Raiders: rogue machines.
    "Gnawling": (QUAT, "RobotGrunt", None, [], 0.042, dict(ROBOT, walk="Run")),
    "Brute": (QUAT, "RobotLarge", None, [], 0.05, dict(ROBOT)),
    "Digger": (QUAT, "RobotGunner", None, [], 0.044, dict(ROBOT, walk="Run")),
    "KiteRaider": (QUAT, "RobotFlyer", None, [], 0.044,
                   dict(ROBOT, walk="Walk", held="Idle", fly="Run", hit="Shoot", die="Dead", rise="Idle",
                        cheer="Idle")),
    "Warlord": (QUAT, "RobotLargeGun", None, [], 0.05, dict(ROBOT, taunt="Shoot")),
    # Allies
    "Warden": (QUAT, "Swat", None, [], 0.05,
               {"idle": "Idle", "walk": "Run", "attack": "Kick_Right", "held": "Idle_Neutral", "fly": "Roll",
                "hit": "HitRecieve", "die": "Death", "rise": "Interact", "taunt": "Punch_Right", "cheer": "Wave"}),
    "Archer": (QUAT, "Hazmat", ["Character_Hazmat", "Character_Hazmat_Head", "SMG"], [], 0.048,
               {"idle": "Idle", "walk": "Walk", "attack": "Idle_Shoot", "held": "Jump_Idle", "fly": "Jump_Idle",
                "hit": "HitReact", "die": "Death", "rise": "Jump_Land", "taunt": "No", "cheer": "Yes"}),
}

PROPS = {
    # name: (gltf paths under HEX laid side by side along X, target size: ("h", m) height or ("w", m) width)
    # Paths under quaternius/ are Quaternius models (see CREDITS.md).
    "Keep": (["quaternius/ScifiContainer.glb"], ("w", 0.12)),
    "ArcherTower": (["quaternius/ScifiPod.glb"], ("h", 0.075)),
    "Palisade": (["quaternius/BarrierSingle.glb"] * 2, ("w", 0.13)),
    "Bramble": (["quaternius/SpikePlatform.glb"], ("w", 0.066)),
    "Ruins": (["quaternius/ContainerSmall.glb", "quaternius/BarrierFixed.glb", "quaternius/ContainerRed.glb"],
              ("w", 0.2)),
}


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.fps = FPS
    s.unit_settings.system = "METRIC"


def import_gltf(path):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=os.path.join(SRC, path))
    new = [o for o in bpy.data.objects if o not in before]
    # Quaternius files carry a stray helper sphere.
    for o in [o for o in new if o.type == "MESH" and o.name.startswith("Icosphere")]:
        new.remove(o)
        bpy.data.objects.remove(o, do_unlink=True)
    return new


def asset(path):
    """Props live in the hexagon pack unless the path names the Quaternius folder."""
    return path if path.startswith(QUAT + "/") else f"{HEX}/{path}"


def world_bounds(objs):
    deps = bpy.context.evaluated_depsgraph_get()
    lo = Vector((1e9, 1e9, 1e9))
    hi = -lo
    for o in objs:
        if o.type != "MESH":
            continue
        ev = o.evaluated_get(deps)
        m = ev.to_mesh()
        for v in m.vertices:
            w = ev.matrix_world @ v.co
            lo = Vector(map(min, lo, w))
            hi = Vector(map(max, hi, w))
        ev.to_mesh_clear()
    return lo, hi


def skin_to_bone(obj, arm, bone):
    """A mesh riding on one bone becomes a mesh skinned 100% to that bone (one skinned mesh exports cleanly)."""
    mw = obj.matrix_world.copy()
    obj.parent = arm
    obj.parent_type = "OBJECT"
    obj.parent_bone = ""
    obj.matrix_world = mw
    for vg in list(obj.vertex_groups):
        obj.vertex_groups.remove(vg)
    vg = obj.vertex_groups.new(name=bone)
    vg.add(range(len(obj.data.vertices)), 1.0, "REPLACE")
    if not any(m.type == "ARMATURE" for m in obj.modifiers):
        mod = obj.modifiers.new("Armature", "ARMATURE")
        mod.object = arm


# Where KayKit puts a hand-slot item relative to its pose bone, measured on a stock weapon.
HAND_OFFSETS = {}


def measure_hand_offsets():
    """The packs' own characters carry weapons on handslot.r/.l. Measure that placement once."""
    reset()
    objs = import_gltf(f"{ADV}/Characters/gltf/Knight.glb")
    arm = next(o for o in objs if o.type == "ARMATURE")
    arm.animation_data_clear() if arm.animation_data else None
    for o in arm.pose.bones:
        o.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()
    for mesh, bone in (("1H_Sword", "handslot.r"), ("Round_Shield", "handslot.l")):
        o = bpy.data.objects[mesh]
        pb = arm.pose.bones[bone]
        HAND_OFFSETS[bone] = (arm.matrix_world @ pb.matrix).inverted() @ o.matrix_world


def flatten_vertex_colors():
    """Some glTF materials multiply a vertex colour into the base colour; the USD exporter can't
    write that (it crashes). The vertex colours are white, so keep just the material's colour."""
    for m in bpy.data.materials:
        nt = m.node_tree
        if not nt:
            continue
        bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
        mix = next((n for n in nt.nodes if n.type == "MIX" and n.data_type == "RGBA"), None)
        if not bsdf or not mix:
            continue
        a, b = mix.inputs[6], mix.inputs[7]
        bsdf.inputs["Base Color"].default_value = (b if a.is_linked else a).default_value
        for n in [n for n in nt.nodes if n.type in ("MIX", "ATTRIBUTE")]:
            nt.nodes.remove(n)
    for o in bpy.data.objects:
        if o.type == "MESH":
            for c in list(o.data.color_attributes):
                o.data.color_attributes.remove(c)


def build_character(name, spec):
    pack, file, keep, weapons, height, overrides = spec
    reset()
    objs = import_gltf(f"{pack}/{file}.glb" if pack == QUAT else f"{pack}/Characters/gltf/{file}.glb")
    arm = next(o for o in objs if o.type == "ARMATURE")
    if arm.parent:
        # Quaternius rigs hang under a RootNode empty: bake its transform into the rig.
        mw = arm.matrix_world.copy()
        arm.parent = None
        arm.matrix_world = mw
    for o in [o for o in objs if o.type == "MESH"]:
        if o.name.startswith("Icosphere") or (keep is not None and o.name not in keep):
            bpy.data.objects.remove(o, do_unlink=True)
    flatten_vertex_colors()
    # Rest pose for placement.
    if arm.animation_data:
        arm.animation_data.action = None
    for pb in arm.pose.bones:
        pb.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()

    for path, bone in weapons:
        parts = import_gltf(path)
        meshes = [p for p in parts if p.type == "MESH"]
        pb = arm.pose.bones[bone]
        slot = arm.matrix_world @ pb.matrix @ HAND_OFFSETS[bone]
        for p in parts:
            if p.parent is None:
                p.matrix_world = slot @ p.matrix_world
        bpy.context.view_layer.update()
        for m in meshes:
            skin_to_bone(m, arm, bone)
        for p in parts:
            if p.type != "MESH":
                bpy.data.objects.remove(p, do_unlink=True)

    meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    for o in meshes:
        if o.parent == arm and o.parent_type == "BONE":
            skin_to_bone(o, arm, o.parent_bone)
        elif o.parent != arm:
            skin_to_bone(o, arm, "root")
    bpy.context.view_layer.update()
    meshes = [o for o in bpy.data.objects if o.type == "MESH"]
    with bpy.context.temp_override(active_object=meshes[0], object=meshes[0], selected_objects=meshes,
                                   selected_editable_objects=meshes):
        bpy.ops.object.join()
    body = meshes[0]
    body.name = name + "Mesh"
    # Bake the mesh's placement into its points so it sits at the rig's origin with no offset.
    body.data.transform(arm.matrix_world.inverted() @ body.matrix_world)
    body.matrix_parent_inverse = Matrix.Identity(4)
    body.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()
    for m in body.data.materials:
        if m:
            m.name = name + "_" + m.name

    lo, hi = world_bounds([body])
    s = height / (hi.z - lo.z)
    arm.scale = (s * arm.scale.x, s * arm.scale.y, s * arm.scale.z)
    arm.location = (0, 0, 0)
    bpy.context.view_layer.update()

    # Lay the clips end to end on one timeline.
    clips = dict(RAIDER_CLIPS)
    clips.update(overrides)
    ad = arm.animation_data or arm.animation_data_create()
    ad.action = None
    for t in list(ad.nla_tracks):
        ad.nla_tracks.remove(t)
    table = []
    frame = 0
    used = {}
    for key, action_name in clips.items():
        action = bpy.data.actions.get(action_name) or next(
            a for a in bpy.data.actions if a.name.split("|")[-1] == action_name)
        start, end = action.frame_range
        length = max(1.0, end - start)
        if action_name not in used:
            at = math.ceil(frame)
            track = ad.nla_tracks.new()
            track.name = key
            strip = track.strips.new(key, at, action)
            strip.extrapolation = "NOTHING"
            used[action_name] = (at, at + length)
            frame = at + length + 2
        a, b = used[action_name]
        table.append((key, a / FPS, b / FPS))
    sc = bpy.context.scene
    sc.frame_start = 0
    sc.frame_end = int(math.ceil(frame))
    export(name, animated=True)
    CLIP_TABLES[name] = table


def build_prop(name, spec):
    paths, (mode, size) = spec
    reset()
    objs = []
    x = 0.0
    for path in paths:
        part = import_gltf(asset(path))
        lo, hi = world_bounds(part)
        if hi.y - lo.y > hi.x - lo.x:  # long side along Blender Y: turn it to run along X
            for o in part:
                if o.parent is None:
                    o.matrix_world = Matrix.Rotation(math.pi / 2, 4, "Z") @ o.matrix_world
            bpy.context.view_layer.update()
            lo, hi = world_bounds(part)
        for o in part:
            if o.parent is None:
                o.location.x += x - lo.x
        bpy.context.view_layer.update()
        x += hi.x - lo.x
        objs += part
    lo, hi = world_bounds(objs)
    roots = [o for o in objs if o.parent is None]
    pivot = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(pivot)
    for o in roots:
        o.parent = pivot
    extent = (hi.z - lo.z) if mode == "h" else max(hi.x - lo.x, hi.y - lo.y)
    s = size / extent
    center = Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
    for o in roots:
        o.location -= center
    pivot.scale = (s, s, s)
    join_static(name)
    export(name, animated=False)


def join_static(name):
    """Bake every mesh into world space and merge them into one (one draw call per material on device)."""
    bpy.context.view_layer.update()
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    for o in meshes:
        o.data = o.data.copy()
        o.data.transform(o.matrix_world)
        o.parent = None
        o.matrix_world = Matrix.Identity(4)
    with bpy.context.temp_override(active_object=meshes[0], object=meshes[0], selected_objects=meshes,
                                   selected_editable_objects=meshes):
        bpy.ops.object.join()
    meshes[0].name = name + "Mesh"
    for o in [o for o in bpy.context.scene.objects if o.type == "EMPTY"]:
        bpy.data.objects.remove(o, do_unlink=True)


# Board: the play area is 0.70 x 0.45 m (Arena.halfWidth/halfDepth) with burrows and the keep at
# these RealityKit (x, z) spots (Arena.burrows, Arena.keepCenter).
HALF_W, HALF_D = 0.35, 0.225
BURROWS = [(-0.22, -0.195), (0, -0.2), (0.22, -0.195), (-0.315, -0.06), (0.315, -0.06)]
KEEP = (0, 0.06)
HEX_K = 0.025  # KayKit hex tiles are 2 units across: 5 cm tiles


def place_copy(objs, x, z, scale, yaw=0.0, y=0.0):
    """Duplicate imported template objects at RealityKit (x, y, z), scaled and turned about up."""
    out = []
    m = Matrix.Translation((x, -z, y)) @ Matrix.Rotation(yaw, 4, "Z") @ Matrix.Scale(scale, 4)
    for o in objs:
        if o.type != "MESH":
            continue
        c = o.copy()
        c.data = o.data.copy()
        c.data.transform(o.matrix_world)
        c.parent = None
        c.matrix_world = m
        c.hide_render = c.hide_viewport = False
        bpy.context.scene.collection.objects.link(c)
        out.append(c)
    return out


def template(path):
    objs = import_gltf(asset(path))
    for o in objs:
        o.hide_render = True
        o.hide_viewport = True
    return objs


def greener(objs):
    """KayKit's grass samples an olive-lime swatch of the shared gradient atlas (column 0, row 2 from the
    top). Point those UVs at the leaf-green swatch (column 4, row 1) instead: same gradient, greener lawn."""
    for o in objs:
        if o.type != "MESH":
            continue
        for loop in o.data.uv_layers[0].data:
            u, v = loop.uv
            if u < 0.125 and 0.25 <= v < 0.5:
                loop.uv = (u + 0.5, v + 0.25)


def build_board(name="Board"):
    import random
    rng = random.Random(7)
    reset()
    # No ground of its own: the real table is the board, bare like a desk. Only the raiders'
    # teleporter pads sit on it.
    pad = template("quaternius/Teleporter.glb")
    lo, hi = world_bounds(pad)
    k = 0.042 / max(hi.x - lo.x, hi.y - lo.y)
    for bx, bz in BURROWS:
        place_copy(pad, bx, bz, k, yaw=rng.uniform(0, 6.3))

    for o in [o for o in bpy.data.objects if o.hide_render]:
        bpy.data.objects.remove(o, do_unlink=True)
    join_static(name)
    export(name, animated=False)


# The market stall beside the board, standing on the table: the market house at the back and four
# pallets in a row at the front where the miniature defenses stand (Market.slots in Swift).
MARKET_K = 0.03
MARKET_SLOTS = [(-0.066, 0.035), (-0.022, 0.042), (0.022, 0.042), (0.066, 0.035)]


def build_market(name="Market"):
    reset()
    house = template("quaternius/ShippingContainer.glb")
    lo, hi = world_bounds([o for o in house])
    s = 0.11 / (hi.x - lo.x)
    place_copy(house, 0, -0.04, s)
    pallet = template("decoration/props/pallet.gltf")
    ps = 0.04 / 0.3
    for (x, z) in MARKET_SLOTS:
        place_copy(pallet, x, z, ps)
    print(f"MARKET_SLOT_TOP {0.08 * ps:.4f}")
    crate = template("quaternius/ContainerSmall.glb")
    lo, hi = world_bounds(crate)
    k = 0.026 / (hi.x - lo.x)
    place_copy(crate, -0.088, -0.012, k, 0.2)
    place_copy(crate, 0.09, -0.01, k * 0.8, -0.4)
    for o in [o for o in bpy.data.objects if o.hide_render]:
        bpy.data.objects.remove(o, do_unlink=True)
    join_static(name)
    export(name, animated=False)


def export(name, animated):
    path = os.path.join(OUT, f"{name}.usdz")
    bpy.ops.wm.usd_export(
        filepath=path,
        selected_objects_only=False,
        export_materials=True,
        generate_preview_surface=True,
        evaluation_mode="RENDER",
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        export_lights=False,
        export_cameras=False,
        export_animation=animated,
        export_armatures=True,
        only_deform_bones=False,
        root_prim_path="/root",
        triangulate_meshes=True,
        accessibility_label=name,
    )
    tris = 0
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            tris += sum(len(p.vertices) - 2 for p in o.data.polygons)
    print(f"EXPORTED {name}.usdz  ~{tris} tris  {os.path.getsize(path) // 1024} KB")


CLIP_TABLES = {}


def write_clip_swift():
    lines = [
        "// Generated by tools/assets/import_kaykit.py. Do not edit.",
        "// Clip ranges (seconds) on each character's single animation timeline.",
        "",
        "enum ArtClips {",
        "    static let table: [String: [String: (start: Double, end: Double)]] = [",
    ]
    for name in sorted(CLIP_TABLES):
        entries = ", ".join(f'"{k}": ({a:.4f}, {b:.4f})' for k, a, b in CLIP_TABLES[name])
        lines.append(f'        "{name}": [{entries}],')
    lines += ["    ]", "}", ""]
    with open(CLIPS_SWIFT, "w") as f:
        f.write("\n".join(lines))
    print("WROTE", os.path.normpath(CLIPS_SWIFT))


if __name__ == "__main__":
    only = os.environ.get("ONLY")
    wanted = lambda n: not only or n in only.split(",")
    measure_hand_offsets()
    for name, spec in CHARACTERS.items():
        if wanted(name):
            build_character(name, spec)
    for name, spec in PROPS.items():
        if wanted(name):
            build_prop(name, spec)
    if wanted("Board"):
        build_board()
    if wanted("Market"):
        build_market()
    if CLIP_TABLES and not only:
        write_clip_swift()
    print("KAYKIT_DONE")
