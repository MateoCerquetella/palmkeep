"""Palmkeep asset importer: converts hand-made CC0 models by Kay Lousberg (KayKit) to USDZ.

The KayKit packs are CC0 (https://kaylousberg.com). Get them once:
    git clone --depth 1 https://github.com/KayKit-Game-Assets/KayKit-Character-Pack-Skeletons-1.0
    git clone --depth 1 https://github.com/KayKit-Game-Assets/KayKit-Character-Pack-Adventures-1.0
    git clone --depth 1 https://github.com/KayKit-Game-Assets/KayKit-Medieval-Hexagon-Pack-1.0
into one folder, then run headless (Blender 5.x):
    KAYKIT=<that folder> blender -b --factory-startup -noaudio --python tools/assets/import_kaykit.py -- <out_dir>
Optional ONLY=Name,Name builds a subset (its characters' rows are updated in ArtClips.swift, the rest kept).

Characters are exported as one skinned mesh with every clip the game uses laid end to end on a
single timeline (24 fps), every bone keyed on every frame (a bone a clip leaves unkeyed holds the file's
still pose, not the bind T-pose). Each is centred on its idle footprint and grounded: no vertex of any
frame dips below y = 0 (the lift is baked into the top bones). The clip table and each walk's ground speed
are written to Palmkeep/Game/ArtClips.swift; the game trims the timeline per clip. Props are re-scaled,
re-centred and exported static. tools/assets/audit_clips.py checks the result (min y per clip, contact sheets).
Conventions match build_assets.py: meters, origin at the base, facing RealityKit +Z (Blender -Y).
"""
import bpy
import json
import math
import os
import re
import struct
import sys
import tempfile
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
# CC0 models by Quaternius (quaternius.com, Cyberpunk Game Kit, modular punks, Toon Shooter hazmat), saved
# as quaternius/<Name>.glb: see CREDITS.md for the source of each.
QUAT = "quaternius"
# CC0 models by Kenney (kenney.nl), saved as kenney/<Name>.glb: see CREDITS.md.
KENNEY = "kenney"
KIT = "quaternius/ScifiKit.glb"  # Quaternius' Scifi Kit: one file holding every piece, picked by name.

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

# Clip map for the Quaternius modular characters (the punks).
PUNK = {"idle": "Idle_Gun", "walk": "Run_Shoot", "attack": "Idle_Gun_Shoot", "held": "HitRecieve_2", "fly": "Roll",
        "hit": "HitRecieve", "die": "Death", "rise": "Interact", "taunt": "Punch_Right", "cheer": "Wave"}

CHARACTERS = {
    # name: (pack, file, keep meshes (None = all), weapons [(asset path, bone)], height m, clip overrides
    #        [, prep(armature): fix-up run on the imported model before it is joined])
    # Raiders: rogue machines.
    "Gnawling": (QUAT, "RobotGrunt", None, [], 0.042, dict(ROBOT, walk="Run")),
    "Brute": (QUAT, "RobotLarge", None, [], 0.05, dict(ROBOT)),
    # The gunners shoot rather than lunge (Digger is the enemy troopers, KiteRaider the drones: both ranged).
    "Digger": (QUAT, "RobotGunner", None, [], 0.044, dict(ROBOT, walk="Run", attack="Shoot", taunt="Attack")),
    "KiteRaider": (QUAT, "RobotFlyer", None, [], 0.044,
                   dict(ROBOT, walk="Walk", attack="Shoot", held="Idle", fly="Run", hit="Shoot", die="Dead",
                        rise="Idle", taunt="Attack", cheer="Idle")),
    "Warlord": (QUAT, "RobotLargeGun", None, [], 0.05, dict(ROBOT, taunt="Shoot")),
    # Allies
    "Archer": (QUAT, "Hazmat", ["Character_Hazmat", "Character_Hazmat_Head", "SMG"], [], 0.048,
               {"idle": "Idle", "walk": "Walk", "attack": "Idle_Shoot", "held": "Jump_Idle", "fly": "Jump_Idle",
                "hit": "HitReact", "die": "Death", "rise": "Jump_Land", "taunt": "No", "cheer": "Wave"}),
    # Street punks (Quaternius modular characters) with Quaternius sci-fi guns: the riflemen and the gunners.
    "Soldier": (QUAT, "Punk", None, [], 0.05, PUNK, lambda arm: hold_gun(arm, "ScifiSmg", 0.85, (-0.03, 0.0))),
    "Warden": (QUAT, "PunkPink", None, [], 0.05, PUNK, lambda arm: hold_gun(arm, "ScifiPistol", 0.5, (-0.05, -0.05))),
    # The Quaternius mech (Ultimate Space Kit) with the cyan punk seated in place of its frog pilot.
    "Mech": (QUAT, "MechFrog", None, [], 0.06,
             {"idle": "Idle", "walk": "Walk", "attack": "Shoot_Big", "held": "Jump_NoHeight", "fly": "Jump",
              "hit": "HitRecieve_1", "die": "Death", "rise": "Jump_Landing", "taunt": "No", "cheer": "Dance"},
             lambda arm: seat_pilot(arm, "Punk", "Idle_Gun", ("Punk_Body", "Punk_Head"))),
}


# Night city buildings: glass dropped (it's a dark see-through sheet over the lit rooms: costly to
# draw and it dims them), the street slab dropped, the lit rooms glowing, every other texture
# darkened for night and shrunk, and the window-frame detail halved.
DOWNTOWN = {"free": True, "drop": ["MI_Glass", "MI_Asphalt"], "night": 0.32, "decimate": 0.5,
            "glow": {"MI_FakeInterior_1": 1.4, "MI_FakeInterior_2": 1.2, "MI_FakeInterior_3": 0.45,
                     "MI_FakeInterior_4": 0.25}}
DOWNTOWN_FAR = {**DOWNTOWN, "decimate": 0.15, "texture": 512}

PROPS = {
    # name: (gltf paths under HEX laid side by side along X, target size: ("h", m) height or ("w", m) width)
    # Paths under quaternius/ are Quaternius models (see CREDITS.md).
    # Your base: Quaternius' Geodesic Dome, its dark glass panels lit in your cyan (a shield dome).
    "Keep": (["quaternius/GeodesicDome.glb"], ("w", 0.1),
             {"split_dark": {"Atlas": {"name": "DomeGlass", "rgb": (0.05, 0.55, 0.7), "glow": 1.2, "below": 0.3}}}),
    "ArcherTower": (["quaternius/ScifiPod.glb"], ("h", 0.075)),
    "Palisade": (["quaternius/BarrierSingle.glb"] * 2, ("w", 0.13)),
    "Bramble": (["quaternius/SpikePlatform.glb"], ("w", 0.066)),
    "Ruins": (["quaternius/ContainerSmall.glb", "quaternius/BarrierFixed.glb", "quaternius/ContainerRed.glb"],
              ("w", 0.2)),
    # Optional third field: {"apart": {source mesh: node name}} keeps a mesh as its own named node (pivot on
    # its turning axis); {"tint": {material: rgb}} recolours a material; {"yaw": degrees} turns it to face +Z.
    # "file.glb#Object" takes one object out of a kit; (path, (x, y, z)) places a part at that spot in the
    # first part's units (Blender axes, z up) instead of laying it beside the previous one.
    # Turret Gun (Cyberpunk Game Kit): the gun head is its own node, TurretHead, for the game to aim.
    "Turret": (["quaternius/TurretGun2.glb"], ("w", 0.1),
               {"apart": {"Turret_GunDouble_Top": "TurretHead"}, "yaw": -90}),
    # The robots' reactor: Scifi Kit pieces in the robots' black and red.
    "EnemyCore": ([KIT + "#Props_Base", (KIT + "#Props_Statue", (0, 0, 0.3)),
                   (KIT + "#Props_Vessel_Tall", (-0.8, 0.45, 0.3)), (KIT + "#Props_Vessel_Tall", (0.8, 0.45, 0.3))],
                  ("h", 0.11), {"tint": {"Main": (0.16, 0.17, 0.19), "DarkGrey": (0.06, 0.06, 0.07),
                                         "Accent": (0.75, 0.06, 0.04)}}),
    # The launcher's level map: Quaternius' floating cyberpunk platforms, one per level.
    "IslandA": (["quaternius/CyberpunkPlatformA.glb"], ("w", 0.08)),
    "IslandB": (["quaternius/CyberpunkPlatformB.glb"], ("w", 0.08)),
    # Board dressing.
    "PropCrate": ([KIT + "#Props_CrateLong"], ("h", 0.02)),
    "PropCell": ([KIT + "#Props_Capsule"], ("h", 0.03)),
    "PropTerminal": ([KIT + "#Props_Computer"], ("h", 0.042)),
    "PropAntenna": (["quaternius/RoofAntenna.glb"], ("h", 0.048)),
    "PropRadar": (["quaternius/RoofRadar.glb"], ("h", 0.036)),
    "PropShelf": ([KIT + "#Props_Shelf_Tall"], ("h", 0.05)),
    "PropPod": ([KIT + "#Props_Pod"], ("h", 0.04)),
    "PropContainer": ([KIT + "#Props_ContainerFull"], ("h", 0.03)),
    "PropLaser": ([KIT + "#Props_Laser"], ("h", 0.035)),
    # Cyberpunk street dressing (Quaternius sci-fi and cyberpunk props, Kenney's speeder as a parked hover car).
    "PropStreetLamp": (["quaternius/StreetLight.glb"], ("h", 0.075), {"free": True, "glow": {"Light": 3.0}}),
    "PropAirCon": (["quaternius/AirConditioner.glb"], ("h", 0.022)),
    "PropDumpster": (["quaternius/Dumpster.glb"], ("h", 0.034)),
    "PropDish": (["quaternius/AntennaDish.glb"], ("h", 0.03), {"free": True}),
    "PropBarrel": (["quaternius/ExplodingBarrel.glb"], ("h", 0.022)),
    "PropPipes": (["quaternius/Pipes.glb"], ("h", 0.02)),
    "PropTrashcan": (["quaternius/TrashcanLarge.glb"], ("h", 0.024)),
    "PropRelay": (["quaternius/TV.glb"], ("h", 0.045), {"glow": {"Texture_Signs": 1.2}}),
    "PropHoverCar": (["kenney/CraftSpeeder.glb"], ("h", 0.02), {"free": True}),
    "PropNeonSign": (["quaternius/CyberpunkSigns.glb#Sign_4"], ("h", 0.05), {"glow": {"Texture_Signs": 1.6}}),
    "PropHoloSign": (["quaternius/CyberpunkSigns.glb#Sign_1"], ("h", 0.026), {"glow": {"Texture_Signs": 1.6}}),
    # Neon City's buildings: Quaternius' Downtown City MegaKit (standard, CC0), its three whole
    # buildings at night (their fake-interior windows lit, the rest darkened), saved as
    # quaternius/downtown/<Name>.gltf with the kit's textures beside them. Real size (m).
    "CityTowerA": (["quaternius/downtown/Building_Large_2.gltf"], ("h", 28.0), DOWNTOWN),
    "CityTowerB": (["quaternius/downtown/Building_Medium_2_001.gltf"], ("h", 25.0), DOWNTOWN),
    "CityTowerC": (["quaternius/downtown/Building_Small_1.gltf"], ("h", 17.0), DOWNTOWN),
    # The same three for the far rings: a sixth of the triangles, smaller textures.
    "CityTowerAFar": (["quaternius/downtown/Building_Large_2.gltf"], ("h", 28.0), DOWNTOWN_FAR),
    "CityTowerBFar": (["quaternius/downtown/Building_Medium_2_001.gltf"], ("h", 25.0), DOWNTOWN_FAR),
    "CityTowerCFar": (["quaternius/downtown/Building_Small_1.gltf"], ("h", 17.0), DOWNTOWN_FAR),
    # Flying units: spaceships hovering in the air, so centred on their middle; nose to RealityKit +Z, 6 cm long.
    "ShipPlayer": (["quaternius/SpaceshipFighter.glb"], ("l", 0.06), {"free": True, "center": True}),
    # The raider's palette texture becomes flat colours so its rust panels take the team colour.
    "ShipEnemy": (["quaternius/SpaceshipRaider.glb"], ("l", 0.06), {"free": True, "center": True, "flat": True}),
    # The battlefield itself: a deck of Scifi Kit floor tiles in gunmetal and slim pylons at the corners.
    "DeckTile": ([KIT + "#FloorTile_Basic"], ("w", 0.06),
                 {"tint": {"Main": (0.085, 0.095, 0.13), "DarkGrey": (0.045, 0.05, 0.07)}}),
    "DeckPylon": ([KIT + "#Column_Slim"], ("h", 0.07),
                  {"tint": {"Main": (0.13, 0.14, 0.18), "DarkGrey": (0.06, 0.065, 0.085)}}),
}


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.fps = FPS
    s.unit_settings.system = "METRIC"


def import_gltf(path):
    """Import a glTF; "file.glb#Name" keeps just that object of a kit file (unparented, placed as in the kit)."""
    path, _, pick = path.partition("#")
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=os.path.join(SRC, path))
    new = [o for o in bpy.data.objects if o not in before]
    if pick:
        keep = next(o for o in new if o.name.rsplit(".", 1)[0] == pick)  # a second copy gets a .001 suffix
        mw = keep.matrix_world.copy()
        keep.parent = None
        keep.matrix_world = mw
        for o in [o for o in new if o is not keep]:
            bpy.data.objects.remove(o, do_unlink=True)
        new = [keep]
    # Quaternius files carry a stray helper sphere.
    for o in [o for o in new if o.type == "MESH" and o.name.startswith("Icosphere")]:
        new.remove(o)
        bpy.data.objects.remove(o, do_unlink=True)
    return new


def asset(path):
    """Props live in the hexagon pack unless the path names the Quaternius or Kenney folder."""
    return path if path.startswith((QUAT + "/", KENNEY + "/")) else f"{HEX}/{path}"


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
        keep = b if a.is_linked and a.links[0].from_node.type == "ATTRIBUTE" else a
        if keep.is_linked:  # a texture atlas (the Quaternius mechs): wire it straight to the colour
            nt.links.new(keep.links[0].from_socket, bsdf.inputs["Base Color"])
        else:
            bsdf.inputs["Base Color"].default_value = keep.default_value
        for n in [n for n in nt.nodes if n.type in ("MIX", "ATTRIBUTE")]:
            nt.nodes.remove(n)
    for o in bpy.data.objects:
        if o.type == "MESH":
            for c in list(o.data.color_attributes):
                o.data.color_attributes.remove(c)


PILOT_BONES = ("Head", "Neck", "Chest")  # the Quaternius mech rigs carry their animal pilot on these


def seat_pilot(arm, pilot, pose="Idle_Shoot", parts_named=("Body", "Head", "ShoulderPad.L", "ShoulderPad.R")):
    """Swap a Quaternius mech's animal pilot for a character's upper body (the meshes parts_named: head, torso,
    arms in the pose's first frame), riding the old pilot's Chest bone."""
    import bmesh
    mech = next(o for o in bpy.data.objects if o.type == "MESH" and o.parent == arm)
    if arm.animation_data:
        arm.animation_data.action = None
    for pb in arm.pose.bones:
        pb.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()
    names = {g.index: g.name for g in mech.vertex_groups}
    bm = bmesh.new()
    bm.from_mesh(mech.data)
    dl = bm.verts.layers.deform.active
    old = [v for v in bm.verts if v[dl] and names[max(v[dl].items(), key=lambda kv: kv[1])[0]] in PILOT_BONES]
    pts = [mech.matrix_world @ v.co for v in old]
    seat = Vector((sum(p.x for p in pts) / len(pts), sum(p.y for p in pts) / len(pts), min(p.z for p in pts)))
    room = max(p.z for p in pts) - seat.z
    bmesh.ops.delete(bm, geom=old, context="VERTS")
    bm.to_mesh(mech.data)
    bm.free()

    mine = set(bpy.data.objects)
    acts = set(bpy.data.actions)
    parts = import_gltf(f"{QUAT}/{pilot}.glb")
    parm = next(o for o in parts if o.type == "ARMATURE")
    ad = parm.animation_data or parm.animation_data_create()
    ad.action = next(a for a in bpy.data.actions if a not in acts and a.name.split("|")[-1] == pose)
    if ad.action.slots:
        ad.action_slot = ad.action.slots[0]
    bpy.context.scene.frame_set(0)
    deps = bpy.context.evaluated_depsgraph_get()
    hips = (parm.matrix_world @ parm.pose.bones["Hips"].head).z
    body = []
    for o in parts:
        if o.type == "MESH" and o.name in parts_named:
            me = bpy.data.meshes.new_from_object(o.evaluated_get(deps), depsgraph=deps)
            me.transform(o.matrix_world)
            body.append(bpy.data.objects.new("Pilot" + o.name, me))
            bpy.context.scene.collection.objects.link(body[-1])
    top = max(v.co.z for b in body for v in b.data.vertices)
    k = room / (top - hips)
    place = Matrix.Translation(seat) @ Matrix.Scale(k, 4) @ Matrix.Translation((0, 0, -hips))
    for b in body:
        b.data.transform(place)
        bm = bmesh.new()
        bm.from_mesh(b.data)
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < seat.z], context="VERTS")  # legs stay hidden
        bm.to_mesh(b.data)
        bm.free()
        skin_to_bone(b, arm, "Chest")
    for o in parts:
        bpy.data.objects.remove(o, do_unlink=True)
    for a in set(bpy.data.actions) - acts:
        bpy.data.actions.remove(a)
    bpy.context.scene.frame_set(0)


def hold_gun(arm, path, length, grip, pose="Idle_Gun_Pointing", hand="Wrist.R"):
    """Put a gun in a Quaternius modular character's right hand (the rigs carry gun clips but no gun).
    In the aiming pose the gun's grip (gun units, (x, z): its barrel runs along +X, up is +Z) sits in
    the palm with the barrel pointing where the character faces; it then rides the wrist bone."""
    acts = set(bpy.data.actions)
    parts = import_gltf(f"{QUAT}/{path}.glb")
    meshes = [p for p in parts if p.type == "MESH"]
    lo, hi = world_bounds(meshes)
    k = length / (hi.x - lo.x)
    for a in set(bpy.data.actions) - acts:
        bpy.data.actions.remove(a)
    # The palm and the facing in the aiming pose.
    ad = arm.animation_data or arm.animation_data_create()
    ad.action = next(a for a in bpy.data.actions if a.name.split("|")[-1] == pose)
    if ad.action.slots:
        ad.action_slot = ad.action.slots[0]
    bpy.context.scene.frame_set(int(ad.action.frame_range[0]))
    bpy.context.view_layer.update()
    pb = arm.pose.bones
    palm = (pb[hand].head + pb["Middle1.R"].head + pb["Index1.R"].head) / 3
    posed = arm.matrix_world @ pb[hand].matrix
    palm = arm.matrix_world @ palm
    # Gun space -> world: barrel (+X) to the character's front (Blender -Y), up stays up, grip at the palm.
    face = Matrix(((0, 1, 0), (-1, 0, 0), (0, 0, 1))).to_4x4()  # +X -> -Y, +Z -> +Z
    gun = Matrix.Translation(palm) @ face @ Matrix.Scale(k, 4) @ Matrix.Translation((-grip[0], 0, -grip[1]))
    # Back to the rest pose, carrying the gun along with the wrist.
    ad.action = None
    for b in pb:
        b.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()
    rest = arm.matrix_world @ pb[hand].matrix
    for p in parts:
        if p.parent is None:
            p.matrix_world = rest @ posed.inverted() @ gun @ p.matrix_world
    bpy.context.view_layer.update()
    for m in meshes:
        mw = m.matrix_world.copy()
        m.parent = arm
        m.parent_type = "BONE"
        m.parent_bone = hand
        m.matrix_world = mw
    for p in parts:
        if p.type != "MESH":
            bpy.data.objects.remove(p, do_unlink=True)


def fcurves_of(action):
    return [fc for layer in action.layers for strip in layer.strips for bag in strip.channelbags
            for fc in bag.fcurves]


def still_pose(path):
    """The pose of every bone with no clip playing: the file's node transforms, which is what a glTF viewer
    shows for a channel a clip doesn't key. The Quaternius files went through FBX2glTF, which drops channels
    that hold still (the Toon Shooter idle keys no arm at all), so without this those bones fall back to the
    bind T-pose. Read from a copy of the file with its animations stripped."""
    data = open(os.path.join(SRC, path), "rb").read()
    n = struct.unpack("<I", data[12:16])[0]
    gltf = json.loads(data[20:20 + n])
    gltf.pop("animations", None)
    head = json.dumps(gltf).encode()
    head += b" " * (-len(head) % 4)
    tail = data[20 + n:]
    copy = os.path.join(tempfile.mkdtemp(), "still.glb")
    with open(copy, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 20 + len(head) + len(tail)) + struct.pack("<I4s", len(head), b"JSON")
                + head + tail)
    reset()
    arm = next(o for o in import_gltf(copy) if o.type == "ARMATURE")
    return {pb.name: pb.matrix_basis.copy() for pb in arm.pose.bones}


def bake_timeline(arm, clips, still):
    """Lay the clips end to end on one action with every bone keyed on every frame. A channel a clip
    doesn't key holds the still pose (NLA strips would reset it to the bind T-pose)."""
    base = {}
    for pb in arm.pose.bones:
        loc, rot, scale = still[pb.name].decompose()
        pb.rotation_mode = "QUATERNION"
        base[pb.name] = {"location": list(loc), "rotation_quaternion": list(rot), "scale": list(scale)}
    keys = {}  # (bone, property) -> [(frame, values)]
    table, used, frame = [], {}, 0
    for key, action_name in clips.items():
        action = bpy.data.actions.get(action_name) or next(
            a for a in bpy.data.actions if a.name.split("|")[-1] == action_name)
        start, end = action.frame_range
        length = max(1, round(end - start))
        if action_name not in used:
            at = frame
            curves = {}
            for fc in fcurves_of(action):
                m = re.match(r'pose\.bones\["(.+)"\]\.(\w+)$', fc.data_path)
                if m and m.group(1) in base:
                    curves[(m.group(1), m.group(2), fc.array_index)] = fc
            for i in range(length + 1):
                for bone, props in base.items():
                    for prop, values in props.items():
                        v = [curves[(bone, prop, k)].evaluate(start + i) if (bone, prop, k) in curves else values[k]
                             for k in range(len(values))]
                        keys.setdefault((bone, prop), []).append((at + i, v))
            used[action_name] = (at, at + length)
            frame = at + length + 2
        a, b = used[action_name]
        table.append((key, a / FPS, b / FPS))
    ad = arm.animation_data or arm.animation_data_create()
    for t in list(ad.nla_tracks):
        ad.nla_tracks.remove(t)
    timeline = bpy.data.actions.new("Timeline")
    slot = timeline.slots.new(id_type="OBJECT", name=arm.name)
    ad.action = timeline
    ad.action_slot = slot
    from bpy_extras.anim_utils import action_ensure_channelbag_for_slot
    bag = action_ensure_channelbag_for_slot(timeline, slot)
    curves = {}
    for (bone, prop), samples in keys.items():
        for k in range(len(samples[0][1])):
            fc = bag.fcurves.new(f'pose.bones["{bone}"].{prop}', index=k, group_name=bone)
            fc.keyframe_points.add(len(samples))
            fc.keyframe_points.foreach_set("co", [c for f, v in samples for c in (f, v[k])])
            fc.keyframe_points.foreach_set("interpolation", [1] * len(samples))  # LINEAR
            fc.update()
            curves[(bone, prop, k)] = fc
    return table, frame, curves


def world_points(obj, frame):
    import numpy as np
    bpy.context.scene.frame_set(frame)
    ev = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    me = ev.to_mesh()
    co = np.empty(len(me.vertices) * 3)
    me.vertices.foreach_get("co", co)
    ev.to_mesh_clear()
    mw = np.array(ev.matrix_world)
    return co.reshape(-1, 3) @ mw[:3, :3].T + mw[:3, 3]


def ground(name, arm, body, table, curves, frames):
    """Stand the character on the board: centre its idle footprint on the origin with the lowest point of the
    idle at y = 0 (some rigs' clips carry the body well away from where the rest pose stands), then lift any
    frame of any clip that would still dip below the board (a heel strike, a body hitting the floor). The
    shift is baked into the top bones' location keys, so the USDZ needs no runtime correction."""
    import numpy as np
    clips = {k: (round(a * FPS), round(b * FPS)) for k, a, b in table}
    i0, i1 = clips["idle"]
    pts = world_points(body, i0)
    lowz = pts[:, 2].min()
    feet = pts[pts[:, 2] < lowz + 0.4 * (pts[:, 2].max() - lowz)]
    cx = (feet[:, 0].min() + feet[:, 0].max()) / 2
    cy = (feet[:, 1].min() + feet[:, 1].max()) / 2
    floor = min(world_points(body, f)[:, 2].min() for f in range(i0, i1 + 1))
    lows = {f: world_points(body, f)[:, 2].min() - floor for f in frames}
    print(f"GROUND {name}: recentred by ({-cx * 1000:.1f}, {-cy * 1000:.1f}) mm, raised {-floor * 1000:.2f} mm")
    tops = [pb for pb in arm.pose.bones if pb.parent is None]
    to_bone = {pb.name: (arm.matrix_world.to_3x3() @ pb.bone.matrix_local.to_3x3()).inverted() for pb in tops}
    for pb in tops:
        fcs = [curves[(pb.name, "location", k)] for k in range(3)]
        for i, kp in enumerate(fcs[0].keyframe_points):
            f = round(kp.co[0])
            d = to_bone[pb.name] @ Vector((-cx, -cy, -floor + max(0.0, -lows.get(f, 0.0))))
            for k in range(3):
                fcs[k].keyframe_points[i].co[1] += d[k]
        for fc in fcs:
            fc.update()
    # Measure what ships, and how fast the walk's planted feet slide back (the ground speed it was made for).
    for key, (a, b) in clips.items():
        lo = min(world_points(body, f)[:, 2].min() for f in range(a, b + 1))
        print(f"MINY {name} {key:7s} {lo * 1000:7.2f} mm")
    a, b = clips["walk"]
    walk = [world_points(body, f) for f in range(a, b + 1)]
    speeds = []
    for p, q in zip(walk, walk[1:]):
        down = (p[:, 2] < 0.0008) & (q[:, 2] < 0.0008)
        if down.sum():
            speeds.append(float(np.median(q[down, 1] - p[down, 1])) * FPS)
    if speeds and np.median(speeds) > 0.002:
        GAITS[name] = float(np.median(speeds))
        print(f"GAIT {name} {GAITS[name]:.4f} m/s")


def build_character(name, spec):
    pack, file, keep, weapons, height, overrides, prep = (spec + (None,))[:7]
    path = f"{pack}/{file}.glb" if pack == QUAT else f"{pack}/Characters/gltf/{file}.glb"
    still = still_pose(path)
    reset()
    objs = import_gltf(path)
    arm = next(o for o in objs if o.type == "ARMATURE")
    if arm.parent:
        # Quaternius rigs hang under a RootNode empty: bake its transform into the rig.
        mw = arm.matrix_world.copy()
        arm.parent = None
        arm.matrix_world = mw
    for o in [o for o in objs if o.type == "MESH"]:
        if o.name.startswith("Icosphere") or (keep is not None and o.name not in keep):
            bpy.data.objects.remove(o, do_unlink=True)
    if prep:
        prep(arm)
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

    # Lay the clips end to end on one timeline, then stand it on the board.
    clips = dict(RAIDER_CLIPS)
    clips.update(overrides)
    table, frame, curves = bake_timeline(arm, clips, still)
    sc = bpy.context.scene
    sc.frame_start = 0
    sc.frame_end = int(math.ceil(frame))
    ground(name, arm, body, table, curves, range(sc.frame_start, sc.frame_end + 1))
    export(name, animated=True)
    CLIP_TABLES[name] = table


def build_prop(name, spec):
    paths, (mode, size), opts = (spec + ({},))[:3]
    reset()
    objs = []
    x = 0.0
    anchor = None
    for path in paths:
        if isinstance(path, tuple):  # placed by hand: centred on its spot over the first part's base centre
            path, at = path
            part = import_gltf(asset(path))
            lo, hi = world_bounds(part)
            for o in part:
                if o.parent is None:
                    o.location += anchor + Vector(at) - Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
            bpy.context.view_layer.update()
            objs += part
            continue
        part = import_gltf(asset(path))
        lo, hi = world_bounds(part)
        if hi.y - lo.y > hi.x - lo.x and not opts.get("free"):  # long side along Blender Y: turn it to run along X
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
        if anchor is None:
            lo, hi = world_bounds(part)
            anchor = Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
    roots = [o for o in objs if o.parent is None]
    if opts.get("yaw"):  # turn the model to face RealityKit +Z (Blender -Y)
        for o in roots:
            o.matrix_world = Matrix.Rotation(math.radians(opts["yaw"]), 4, "Z") @ o.matrix_world
        bpy.context.view_layer.update()
    lo, hi = world_bounds(objs)
    pivot = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(pivot)
    for o in roots:
        o.parent = pivot
    extent = {"h": hi.z - lo.z, "l": hi.y - lo.y}.get(mode, max(hi.x - lo.x, hi.y - lo.y))
    s = size / extent
    center = (lo + hi) / 2
    if not opts.get("center"):  # stands on its base; "center" keeps it centred on its middle (a hovering ship)
        center.z = lo.z
    for o in roots:
        o.location -= center
    pivot.scale = (s, s, s)
    if opts.get("flat"):
        flatten_atlas(objs)
    drop_faces(objs, opts.get("drop", []))
    if opts.get("night"):
        night(opts["night"], keep=set(opts.get("glow", {})), size=opts.get("texture", 1024))
    split_dark(opts.get("split_dark", {}))
    tint(opts.get("tint", {}))
    glow(opts.get("glow", {}))
    apart = {o.name: opts["apart"][o.name] for o in objs if o.name in opts.get("apart", {})}
    join_static(name, apart)
    if opts.get("decimate"):
        decimate(name + "Mesh", opts["decimate"])
    export(name, animated=False)


def flatten_atlas(objs):
    """Swap a palette-texture material for flat colours, one material per swatch the faces sample (the
    Ultimate Spaceships atlas): Art.tint can then find the saturated panels and recolour them per team."""
    for o in objs:
        if o.type != "MESH" or not o.data.uv_layers:
            continue
        me = o.data
        uv = me.uv_layers.active.data
        slots = {}
        for poly in me.polygons:
            mat = me.materials[poly.material_index] if me.materials else None
            tex = mat and mat.node_tree and next((n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE"), None)
            if not tex or not tex.image:
                continue
            img = tex.image
            w, h = img.size
            px = PIXELS.setdefault(img.name, list(img.pixels))
            u = sum(uv[i].uv[0] for i in poly.loop_indices) / poly.loop_total
            v = sum(uv[i].uv[1] for i in poly.loop_indices) / poly.loop_total
            x, y = int(u % 1.0 * w) % w, int(v % 1.0 * h) % h
            k = (y * w + x) * 4
            srgb = px[k:k + 3]
            lin = tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in srgb)
            key = (mat.name,) + tuple(round(c * 32) for c in lin)
            if key not in slots:
                flat = mat.copy()
                flat.name = f"{mat.name}_{len(slots)}"
                bsdf = next(n for n in flat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
                for link in list(bsdf.inputs["Base Color"].links):
                    flat.node_tree.links.remove(link)
                bsdf.inputs["Base Color"].default_value = (*lin, 1)
                flat.diffuse_color = (*lin, 1)
                for n in [n for n in flat.node_tree.nodes if n.type == "TEX_IMAGE"]:
                    flat.node_tree.nodes.remove(n)
                me.materials.append(flat)
                slots[key] = len(me.materials) - 1
            poly.material_index = slots[key]
        print(f"FLAT {o.name}: {len(slots)} swatches")
    PIXELS.clear()


PIXELS = {}


def drop_faces(objs, materials):
    """Delete the faces drawn with these materials (by name)."""
    if not materials:
        return
    import bmesh
    for o in objs:
        if o.type != "MESH":
            continue
        slots = {i for i, m in enumerate(o.data.materials) if m and m.name.rsplit(".", 1)[0] in materials}
        if not slots:
            continue
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index in slots], context="FACES")
        bm.to_mesh(o.data)
        bm.free()


def night(k, keep=(), size=1024):
    """Night colours: every base-colour texture (but those of the materials in keep, which glow)
    darkened by k and shrunk to at most size px; normal and roughness maps unhooked (too fine to see
    from across a street, and a lot of texture memory)."""
    import numpy as np
    lit = set()
    for m in bpy.data.materials:
        if m.name.rsplit(".", 1)[0] in keep and m.node_tree:
            lit |= {n.image.name for n in m.node_tree.nodes if n.type == "TEX_IMAGE" and n.image}
    for m in bpy.data.materials:
        bsdf = m.node_tree and next((n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if not bsdf:
            continue
        # The kit tints its textures by vertex colour through a Mix node, which USD's preview
        # surface can't carry (the texture would be lost): wire the texture straight in.
        base = bsdf.inputs["Base Color"]
        if base.is_linked and base.links[0].from_node.type == "MIX":
            tex = next((l.from_node for i in base.links[0].from_node.inputs for l in i.links
                        if l.from_node.type == "TEX_IMAGE"), None)
            if tex:
                m.node_tree.links.new(tex.outputs["Color"], base)
        for socket in ("Normal", "Roughness", "Metallic"):
            for link in list(bsdf.inputs[socket].links):
                m.node_tree.links.remove(link)
        bsdf.inputs["Roughness"].default_value = 0.85
        bsdf.inputs["Metallic"].default_value = 0.0
    for img in bpy.data.images:
        if img.size[0] == 0:
            continue
        if max(img.size) > size:
            img.scale(*(max(1, v * size // max(img.size)) for v in img.size))
        if img.name not in lit:
            px = np.empty(len(img.pixels), dtype=np.float32)
            img.pixels.foreach_get(px)
            px = px.reshape(-1, 4)
            px[:, :3] *= k
            img.pixels.foreach_set(px.ravel())
        img.update()
        img.filepath_raw = os.path.join(tempfile.gettempdir(), "pk-night-" + bpy.path.clean_name(img.name) + ".jpg")
        img.file_format = "JPEG"
        bpy.context.scene.render.image_settings.quality = 85
        img.save()
        if img.packed_file:  # the exporter writes packed data (the original) over what's on disk
            img.unpack(method="REMOVE")
        img.reload()


def decimate(obj_name, ratio):
    """Collapse-decimate a mesh to ratio of its triangles (fine trim detail, seen from far off)."""
    o = bpy.data.objects[obj_name]
    mod = o.modifiers.new("decimate", "DECIMATE")
    mod.ratio = ratio
    with bpy.context.temp_override(object=o, active_object=o):
        bpy.ops.object.modifier_apply(modifier=mod.name)
    # The kit's wear colours and spare UV sets aren't used once its textures are wired straight in.
    for a in list(o.data.color_attributes):
        o.data.color_attributes.remove(a)
    while len(o.data.uv_layers) > 1:
        o.data.uv_layers.remove(o.data.uv_layers[-1])


def glow(materials):
    """Light up materials by name ({material: strength}): neon signs, lit windows, a lamp's bulb."""
    for m in bpy.data.materials:
        k = materials.get(m.name.rsplit(".", 1)[0])
        bsdf = k and m.node_tree and next((n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if bsdf:
            base = bsdf.inputs["Base Color"]
            if base.is_linked:
                m.node_tree.links.new(base.links[0].from_socket, bsdf.inputs["Emission Color"])
            else:
                bsdf.inputs["Emission Color"].default_value = base.default_value
            bsdf.inputs["Emission Strength"].default_value = k


def split_dark(spec):
    """Faces whose atlas colour is dark move to a material of their own ({atlas material: {"name", "rgb",
    "glow", "below"}}): a texture-atlas model's glass panels, say, lit in a team's colour."""
    for atlas_name, opt in spec.items():
        src = next((m for m in bpy.data.materials if m.name.rsplit(".", 1)[0] == atlas_name), None)
        if not src or not src.node_tree:
            continue
        tex = next((n for n in src.node_tree.nodes if n.type == "TEX_IMAGE" and n.image), None)
        if not tex:
            continue
        img = tex.image
        w, h = img.size
        px = img.pixels[:]
        new = bpy.data.materials.new(opt["name"])
        new.use_nodes = True
        bsdf = next(n for n in new.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        bsdf.inputs["Base Color"].default_value = (*opt["rgb"], 1)
        bsdf.inputs["Emission Color"].default_value = (*opt["rgb"], 1)
        bsdf.inputs["Emission Strength"].default_value = opt.get("glow", 0)
        bsdf.inputs["Roughness"].default_value = 0.2
        new.diffuse_color = (*opt["rgb"], 1)
        for o in [o for o in bpy.context.scene.objects if o.type == "MESH"]:
            slots = [i for i, sl in enumerate(o.material_slots) if sl.material == src]
            uv = o.data.uv_layers.active
            if not slots or not uv:
                continue
            o.data.materials.append(new)
            target = len(o.data.materials) - 1
            for poly in o.data.polygons:
                if poly.material_index not in slots:
                    continue
                u = sum(uv.data[i].uv[0] for i in poly.loop_indices) / poly.loop_total
                v = sum(uv.data[i].uv[1] for i in poly.loop_indices) / poly.loop_total
                x = min(w - 1, max(0, int((u % 1) * w)))
                y = min(h - 1, max(0, int((v % 1) * h)))
                k = (y * w + x) * 4
                lum = 0.2126 * px[k] + 0.7152 * px[k + 1] + 0.0722 * px[k + 2]
                if lum < opt.get("below", 0.25):
                    poly.material_index = target


def tint(colors):
    """Recolour materials by name (a kit piece in another faction's colours)."""
    for m in bpy.data.materials:
        rgb = colors.get(m.name.rsplit(".", 1)[0])
        bsdf = m.node_tree and next((n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if rgb and bsdf:
            bsdf.inputs["Base Color"].default_value = (*rgb, 1)
            m.diffuse_color = (*rgb, 1)


def join_static(name, apart=None):
    """Bake every mesh into world space and merge them into one (one draw call per material on device).
    Meshes named in apart {source name: node name} stay separate nodes, pivoting on the prop's vertical
    axis (the props are centred on their footprint) at their own base, so the game can turn them."""
    bpy.context.view_layer.update()
    apart = apart or {}
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    for o in meshes:
        o.data = o.data.copy()
        o.data.transform(o.matrix_world)
        o.parent = None
        o.matrix_world = Matrix.Identity(4)
    for o in [o for o in meshes if o.name in apart]:
        meshes.remove(o)
        lo, hi = world_bounds([o])
        axis = Vector((0, 0, lo.z))
        o.data.transform(Matrix.Translation(-axis))
        o.location = axis
        o.name = o.data.name = apart[o.name]
        print(f"NODE {o.name} pivot at y = {axis.z:.4f} m on the prop's axis")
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
    textured = any(i.size[0] for i in bpy.data.images)
    # Blender's USDZ writer leaves textures out: export a .usdc and its textures/ folder, then pack.
    stage = os.path.join(tempfile.mkdtemp(), f"{name}.usdc") if textured else path
    bpy.ops.wm.usd_export(
        filepath=stage,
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
    if textured:
        pack_usdz(stage, path)
    tris = 0
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            tris += sum(len(p.vertices) - 2 for p in o.data.polygons)
    print(f"EXPORTED {name}.usdz  ~{tris} tris  {os.path.getsize(path) // 1024} KB")


def pack_usdz(usdc, out):
    """A USDZ is an uncompressed zip whose files each start on a 64-byte boundary: the .usdc first,
    then everything in its textures/ folder (which it references as ./textures/...)."""
    import zipfile
    root = os.path.dirname(usdc)
    files = [os.path.basename(usdc)]
    tex = os.path.join(root, "textures")
    if os.path.isdir(tex):
        files += ["textures/" + f for f in sorted(os.listdir(tex))]
    with open(out, "wb") as fp, zipfile.ZipFile(fp, "w", zipfile.ZIP_STORED) as z:
        for f in files:
            info = zipfile.ZipInfo(f, date_time=(2026, 1, 1, 0, 0, 0))
            start = fp.tell() + 30 + len(f.encode())
            pad = (-(start + 4)) % 64
            info.extra = b"\x86\x19" + pad.to_bytes(2, "little") + b"\0" * pad
            z.writestr(info, open(os.path.join(root, f), "rb").read())
    print(f"PACKED {os.path.basename(out)}: {files}")


CLIP_TABLES = {}
GAITS = {}  # name -> ground speed (m/s) of the walk clip at 1x, model at its export size


def write_clip_swift(merge):
    """Write the clip table. merge (an ONLY= run) keeps the other characters' rows from the current file."""
    rows, gaits = {}, {}
    if merge and os.path.exists(CLIPS_SWIFT):
        section = None
        for line in open(CLIPS_SWIFT):
            if "static let" in line:
                section = "gait" if "gait" in line else "table"
            elif line.startswith('        "') and section == "table" and line.rstrip().endswith("],"):
                rows[line.split('"')[1]] = line.rstrip("\n")
            elif line.startswith('        "') and section == "gait":
                gaits[line.split('"')[1]] = line.rstrip("\n")
    for name in CLIP_TABLES:
        entries = ", ".join(f'"{k}": ({a:.4f}, {b:.4f})' for k, a, b in CLIP_TABLES[name])
        rows[name] = f'        "{name}": [{entries}],'
        gaits.pop(name, None)
        if name in GAITS:
            gaits[name] = f'        "{name}": {GAITS[name]:.4f},'
    lines = [
        "// Generated by tools/assets/import_kaykit.py. Do not edit.",
        "// Clip ranges (seconds) on each character's single animation timeline.",
        "",
        "enum ArtClips {",
        "    static let table: [String: [String: (start: Double, end: Double)]] = [",
    ]
    lines += [rows[name] for name in sorted(rows)]
    lines += [
        "    ]",
        "",
        "    /// How fast (m/s) the walk clip's planted feet move back at 1x, at the model's export size. Playing",
        "    /// the walk at speed / (gait * model scale) keeps the feet from sliding. Flyers have none.",
    ]
    if gaits:
        lines += ["    static let gait: [String: Double] = ["] + [gaits[name] for name in sorted(gaits)] + ["    ]"]
    else:
        lines += ["    static let gait: [String: Double] = [:]"]
    lines += ["}", ""]
    with open(CLIPS_SWIFT, "w") as f:
        f.write("\n".join(lines))
    print("WROTE", os.path.normpath(CLIPS_SWIFT))


if __name__ == "__main__":
    only = os.environ.get("ONLY")
    wanted = lambda n: not only or n in only.split(",")
    if any(spec[3] for name, spec in CHARACTERS.items() if wanted(name)):
        measure_hand_offsets()  # only characters given KayKit weapons need the KayKit sources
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
    if CLIP_TABLES:
        write_clip_swift(merge=bool(only))
    print("KAYKIT_DONE")
