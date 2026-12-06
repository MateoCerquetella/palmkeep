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

CHARACTERS = {
    # name: (pack, file, keep meshes (None = all), weapons [(asset path, bone)], height m, clip overrides)
    "Gnawling": (SKEL, "Skeleton_Minion", None,
                 [(f"{SKEL}/Assets/gltf/Skeleton_Blade.gltf", "handslot.r")], 0.048,
                 {"walk": "Running_C"}),
    "Brute": (SKEL, "Skeleton_Warrior", None,
              [(f"{SKEL}/Assets/gltf/Skeleton_Axe.gltf", "handslot.r"),
               (f"{SKEL}/Assets/gltf/Skeleton_Shield_Large_A.gltf", "handslot.l")], 0.048,
              {}),
    "Digger": (SKEL, "Skeleton_Rogue", None,
               [(f"{SKEL}/Assets/gltf/Skeleton_Blade.gltf", "handslot.r")], 0.048,
               {"walk": "Running_A"}),
    "KiteRaider": (SKEL, "Skeleton_Mage", None,
                   [(f"{SKEL}/Assets/gltf/Skeleton_Staff.gltf", "handslot.r")], 0.048,
                   {"attack": "Spellcast_Shoot", "fly": "Jump_Idle"}),
    "Warlord": (SKEL, "Skeleton_Warrior", None,
                [(f"{SKEL}/Assets/gltf/Skeleton_Axe.gltf", "handslot.r"),
                 (f"{SKEL}/Assets/gltf/Skeleton_Shield_Small_B.gltf", "handslot.l")], 0.048,
                {"walk": "Walking_A", "attack": "2H_Melee_Attack_Chop"}),
    # Allies
    "Warden": (ADV, "Knight", ["Knight_ArmLeft", "Knight_ArmRight", "Knight_Body", "Knight_Cape", "Knight_Head",
                               "Knight_Helmet", "Knight_LegLeft", "Knight_LegRight", "1H_Sword", "Round_Shield"],
               [], 0.05,
               {"idle": "Idle", "walk": "Walking_A", "attack": "1H_Melee_Attack_Stab", "die": "Death_A",
                "rise": "Jump_Land", "taunt": "Block"}),
    "Archer": (ADV, "Rogue", ["Rogue_ArmLeft", "Rogue_ArmRight", "Rogue_Body", "Rogue_Cape", "Rogue_Head",
                              "Rogue_LegLeft", "Rogue_LegRight", "1H_Crossbow"],
               [], 0.048,
               {"idle": "1H_Ranged_Aiming", "walk": "Walking_A", "attack": "1H_Ranged_Shoot", "die": "Death_A",
                "rise": "Jump_Land", "taunt": "1H_Ranged_Reload"}),
}

PROPS = {
    # name: (gltf paths under HEX laid side by side along X, target size: ("h", m) height or ("w", m) width)
    "Keep": (["buildings/blue/building_castle_blue.gltf"], ("w", 0.12)),
    "ArcherTower": (["buildings/blue/building_tower_base_blue.gltf"], ("h", 0.075)),
    "Palisade": (["buildings/neutral/fence_wood_straight.gltf"] * 2, ("w", 0.13)),
    "Ruins": (["buildings/neutral/building_destroyed.gltf"], ("w", 0.2)),
}


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.fps = FPS
    s.unit_settings.system = "METRIC"


def import_gltf(path):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=os.path.join(SRC, path))
    return [o for o in bpy.data.objects if o not in before]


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


def build_character(name, spec):
    pack, file, keep, weapons, height, overrides = spec
    reset()
    objs = import_gltf(f"{pack}/Characters/gltf/{file}.glb")
    arm = next(o for o in objs if o.type == "ARMATURE")
    for o in [o for o in objs if o.type == "MESH"]:
        if o.name.startswith("Icosphere") or (keep is not None and o.name not in keep):
            bpy.data.objects.remove(o, do_unlink=True)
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
        action = bpy.data.actions[action_name]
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
        part = import_gltf(f"{HEX}/{path}")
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
    objs = import_gltf(f"{HEX}/{path}")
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
    grass = template("tiles/base/hex_grass.gltf")
    greener(grass)
    w, row = 2 * HEX_K, 1.5 * 1.1547 * HEX_K  # flat-to-flat width, row pitch for pointy-top hexes
    r = 0
    z = -HALF_D
    while z <= HALF_D + 1e-6:
        x = -HALF_W + (w / 2 if r % 2 else 0)
        while x <= HALF_W + 1e-6:
            place_copy(grass, x, z, HEX_K)
            x += w
        z += row
        r += 1

    # Burrows: a dug-out dirt patch with a dark hole and a ring of stones.
    dirt = template("buildings/neutral/building_dirt.gltf")
    rocks = [template(f"decoration/nature/rock_single_{c}.gltf") for c in "ABCDE"]
    hole_mat = bpy.data.materials.new("BurrowHole")
    hole_mat.use_nodes = True
    hole_mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.05, 0.035, 0.025, 1)
    hole_mat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 1
    for bx, bz in BURROWS:
        place_copy(dirt, bx, bz, 0.028, yaw=rng.uniform(0, 6.3), y=0.0003)
        bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.0135, depth=0.002, location=(bx, -bz, 0.0012))
        bpy.context.object.data.materials.append(hole_mat)
        for k in range(7):
            a = rng.uniform(0, 6.3)
            d = rng.uniform(0.017, 0.022)
            place_copy(rng.choice(rocks), bx + math.cos(a) * d, bz + math.sin(a) * d, rng.uniform(0.018, 0.028),
                       yaw=rng.uniform(0, 6.3))

    # Dressing near the borders only, so the lanes stay clear.
    def spot(edge=0.27, edge_d=0.17):
        while True:
            x, z = rng.uniform(-0.33, 0.33), rng.uniform(-0.205, 0.205)
            near_edge = abs(x) > edge or abs(z) > edge_d
            clear = all((x - bx) ** 2 + (z - bz) ** 2 > 0.05 ** 2 for bx, bz in BURROWS)
            clear_keep = (x - KEEP[0]) ** 2 + (z - KEEP[1]) ** 2 > 0.13 ** 2
            if near_edge and clear and clear_keep:
                return x, z

    trees = [template(f"decoration/nature/{n}.gltf") for n in
             ("tree_single_A", "tree_single_B", "trees_A_small", "trees_B_small")]
    for i in range(9):
        x, z = spot(0.29, 0.185)
        place_copy(rng.choice(trees), x, z, rng.uniform(0.028, 0.036), yaw=rng.uniform(0, 6.3))
    for i in range(16):
        x, z = spot()
        place_copy(rng.choice(rocks), x, z, rng.uniform(0.03, 0.05), yaw=rng.uniform(0, 6.3))
    hill = template("decoration/nature/hill_single_A.gltf")
    greener(hill)
    for (x, z) in ((-0.31, 0.19), (0.31, 0.19)):
        place_copy(hill, x, z, 0.05, yaw=rng.uniform(0, 6.3))
    # The keep's yard: a few supplies and banners.
    props = [("decoration/props/barrel.gltf", 0.08), ("decoration/props/crate_A_small.gltf", 0.08),
             ("decoration/props/flag_blue.gltf", 0.1), ("decoration/props/bucket_arrows.gltf", 0.08),
             ("decoration/props/resource_lumber.gltf", 0.06), ("decoration/props/weaponrack.gltf", 0.08)]
    for i, (path, sc) in enumerate(props):
        a = math.pi * (0.15 + 0.7 * i / (len(props) - 1))  # an arc in front of the keep
        place_copy(template(path), KEEP[0] + math.cos(a) * 0.095, KEEP[1] + math.sin(a) * 0.09, sc,
                   yaw=-a + math.pi / 2)

    for o in [o for o in bpy.data.objects if o.hide_render]:
        bpy.data.objects.remove(o, do_unlink=True)
    join_static(name)
    export(name, animated=False)


# The market stall beside the board: a grass island with the market house at the back and four
# pallets in a row at the front where the miniature defenses stand (Market.slots in Swift).
MARKET_K = 0.03
MARKET_SLOTS = [(-0.066, 0.035), (-0.022, 0.042), (0.022, 0.042), (0.066, 0.035)]


def build_market(name="Market"):
    reset()
    grass = template("tiles/base/hex_grass.gltf")
    greener(grass)
    w, row = 2 * MARKET_K, 1.5 * 1.1547 * MARKET_K
    for (q, r) in [(0, 0), (1, 0), (-1, 0), (0.5, 1), (-0.5, 1), (0.5, -1), (-0.5, -1)]:
        place_copy(grass, q * w, r * row, MARKET_K)
    house = template("buildings/blue/building_market_blue.gltf")
    lo, hi = world_bounds([o for o in house])
    s = 0.11 / (hi.x - lo.x)
    place_copy(house, 0, -0.04, s)
    pallet = template("decoration/props/pallet.gltf")
    ps = 0.04 / 0.3
    for (x, z) in MARKET_SLOTS:
        place_copy(pallet, x, z, ps)
    print(f"MARKET_SLOT_TOP {0.08 * ps:.4f}")
    for path, x, z, k, yaw in [("decoration/props/barrel.gltf", -0.085, -0.01, 0.1, 0),
                               ("decoration/props/sack.gltf", 0.088, -0.005, 0.16, 0.6),
                               ("decoration/props/crate_A_small.gltf", 0.072, -0.04, 0.12, 0.3),
                               ("decoration/props/flag_blue.gltf", -0.07, -0.055, 0.14, 0)]:
        place_copy(template(path), x, z, k, yaw)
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
