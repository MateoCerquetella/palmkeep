"""What's cut into two of the arenas' decks, and what lies below them: the reactor under the Core, the gap through
Chrome Heights and the city under it. own_models.py has the conventions: millimetres here, metres in the file, up is
+Z, you sit at -Y, and z = 0 is the top of the deck.

What's below is a world of its own, seen through a portal and shown unlit. So world() lights those pieces here, once:
the texture it bakes is the finished picture, lamps, shadows, dust and all, and it's in the file as base colour and
as emission both.
"""
import bmesh
import bpy
import math
import os
import random
import tempfile

import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

import model_kit
import own_city
from model_kit import FRONT, MM, PAINT, PAINTS, SIDE, Shape, facing, select_only, window
from own_city import SITTERS, add_faces, bay, blob, cowl, decal, dock, panes, parked, sitter, square, stroke
from own_props import talon

own_city.add_paints({
    "iron": ((0.150, 0.158, 0.180), 0.70),    # the hall's structure
    "ash": ((0.330, 0.340, 0.365), 0.75),     # armour plates and rings
    "soot": ((0.042, 0.042, 0.050), 0.30),    # walls, recesses
    "bronze": ((0.270, 0.155, 0.080), 0.75),
    "scorched": ((0.150, 0.128, 0.125), 0.85),  # the collar: metal that has been hot too often
    "signal": ((0.850, 0.370, 0.018), 0.75),  # its painted edge
}, {})
# Paints that glow in a baked piece: the light they give (linear, 1 is as bright as a screen gets), and for what's
# molten the light of its cooler patches.
HOT = {
    "heart": ((8.0, 6.2, 3.4), (2.6, 0.80, 0.10)),
    "melt": ((3.4, 1.10, 0.16), (1.1, 0.20, 0.02)),
    "ember": ((1.5, 0.36, 0.04), (0.60, 0.08, 0.01)),
    "coal": ((0.36, 0.060, 0.008), (0.09, 0.010, 0.002)),
    "lamp": ((1.9, 0.86, 0.18),),
}
own_city.add_paints({k: ((0, 0, 0), 0.0) for k in HOT}, {})

UP = ((1, 0, 0), (0, 0, -1), (0, 1, 0))  # inside a FRONT frame: own Z up again, own Y into the wall


# MARK: Lighting a world

def unseen(bm, holes, turns=1, low=20.0):
    """The faces nobody sees through the opening: no line from them passes one of its points (mm) on the way up to an
    eye at least low degrees above the deck."""
    bm.verts.index_update()
    verts, polys = [], []
    for k in range(turns):
        turn, first = Matrix.Rotation(2 * math.pi * k / turns, 3, "Z"), len(verts)
        verts += [turn @ v.co for v in bm.verts]
        polys += [[first + v.index for v in f.verts] for f in bm.faces]
    tree = BVHTree.FromPolygons(verts, polys, epsilon=0)
    steep = math.sin(math.radians(low))

    def open_from(p, n):
        for h in holes:
            d = h - p
            far = d.length
            d /= far
            if d.dot(n) > 0.01 and d.z > steep and tree.ray_cast(p, d, far)[0] is None:
                return True
        return False

    gone = []
    for f in bm.faces:
        n, c, loop = f.normal, f.calc_center_median(), [v.co for v in f.verts]
        if n.length < 0.5:
            continue
        probes = [c] + [c.lerp(v, 0.93) for v in loop]
        steps = min(9, int(math.sqrt(f.calc_area()) / 5))
        for a, b in zip(loop, loop[1:] + loop[:1]):
            probes.append(c.lerp((a + b) / 2, 0.93))
            for i in range(1, steps):
                for j in range(1, steps - i):
                    probes.append(c + (a - c) * i / steps + (b - c) * j / steps)
        if not any(open_from(p + n * 0.04, n) for p in probes):
            gone.append(f)
    return gone


def settle(shape):
    """Its faces triangulated, its edges marked soft or sharp, as model_kit.finish does it."""
    bm = shape.bm
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4], quad_method="BEAUTY", ngon_method="BEAUTY")
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        worn = any(f[shape.wear] for f in e.link_faces)
        curved = all(f[shape.curved] for f in e.link_faces)
        e.smooth = worn or not e.is_manifold or math.degrees(e.calc_face_angle(0)) < (52 if curved else 5)


def colour(me):
    """What the shaders read: a face's paint, how it chips, and the light it gives (two of them, see HOT)."""
    n = len(me.polygons)
    paint, shade, wear = [0] * n, [0.0] * n, [0.0] * n
    for title, values in (("paint", paint), ("shade", shade), ("wear", wear)):
        me.attributes[title].data.foreach_get("value", values)
    rgb = me.attributes.new("paint_rgb", "FLOAT_COLOR", "CORNER")
    chip = me.attributes.new("paint_wear", "FLOAT", "CORNER")
    glow = [me.attributes.new(title, "FLOAT_COLOR", "CORNER") for title in ("glow_hot", "glow_cool")]
    neon = {k: (tuple(c * v[2] for c in v[1]),) for k, v in own_city.GLOW.items()}
    for p in me.polygons:
        title = PAINTS[paint[p.index]]
        base, chips = ((0, 0, 0), 0) if title in neon else PAINT[title]
        shine = HOT.get(title) or neon.get(title) or ((0, 0, 0),)
        for i in p.loop_indices:
            rgb.data[i].color = (*(c * shade[p.index] for c in base), 1)
            chip.data[i].value = wear[p.index] * chips
            for layer, light in zip(glow, (shine[0], shine[-1])):
                layer.data[i].color = (*light, 1)


def pixels(image):
    px = np.empty(image.size[0] * image.size[1] * 4, np.float32)
    image.pixels.foreach_get(px)
    return px.reshape(image.size[1], image.size[0], 4)[:, :, :3]


def develop(light, title, quality=88):
    """A picture in linear light as a packed JPEG."""
    h, w, _ = light.shape
    c = np.where(light <= 0.0031308, light * 12.92, 1.055 * np.maximum(light, 1e-6) ** (1 / 2.4) - 0.055)
    px = np.ones((h, w, 4), np.float32)
    px[:, :, :3] = np.clip(c + np.random.default_rng(3).uniform(-0.5, 0.5, c.shape) / 255, 0, 1)
    flat = bpy.data.images.new(title, w, h, alpha=False)
    flat.pixels.foreach_set(px.ravel())
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, title + ".jpg")
        flat.file_format = "JPEG"
        flat.save(filepath=path, quality=quality)
        bpy.data.images.remove(flat)
        image = bpy.data.images.load(path, check_existing=False)
        image.name = title
        image.pack()
    image.filepath_raw = image.packed_files[0].filepath = f"//{title}.jpg"
    return image


def graded(name, layers, where, edge, gains, reach=(), rim=0.0, dust=None, dusk=(1, 1, 1)):
    """The finished picture. layers: each lamp's light, and last what glows by itself with the light it throws; where:
    the place every pixel is at (metres); edge: how much it is an edge (0-1). gains: how bright each lamp makes the
    tenth of the surfaces it lights best. reach: per lamp (height in mm, power) or None: it fades even faster with the
    distance from that point of the axis. rim: how much brighter an edge is. dust: (colour, how thick above and below,
    their heights in mm). dusk: a tint for what's dark."""
    there = np.any(where != 0, axis=2)
    light = layers[-1] * gains[-1]
    for i, (layer, gain) in enumerate(zip(layers, gains[:-1])):
        if i < len(reach) and reach[i]:
            far = np.sqrt(where[:, :, 0] ** 2 + where[:, :, 1] ** 2 + (where[:, :, 2] - reach[i][0] * MM) ** 2)
            layer = layer * (np.clip(0.05 / np.maximum(far, 0.01), 0, 1) ** reach[i][1])[:, :, None]
        light = light + layer * gain / max(float(np.percentile(layer[there].mean(1), 90)), 1e-9)
    light = light * (1 + rim * edge[:, :, None])
    if dust:
        tint, thin, thick, top, bottom = dust
        k = np.clip((top * MM - where[:, :, 2]) / ((top - bottom) * MM), 0, 1)[:, :, None]
        k = thin + (thick - thin) * k * k * (3 - 2 * k)
        light = light * (1 - k) + np.array(tint, np.float32) * k
    # Light the way hot metal is seen: it burns out to white, and what's dark leans to dusk.
    dusk = np.array(dusk, np.float32)
    full = np.clip(light @ np.array((0.2126, 0.7152, 0.0722), np.float32) / 0.25, 0, 1)[:, :, None]
    return (1 - np.exp(-light)) * (dusk + (1 - dusk) * full)


def printed(name, image):
    """The material of a piece of the world: its picture, as its paint and as its light."""
    body = model_kit.body_material(f"{name}Body", image, 1.0, 0.0)
    shader = own_city.shader(body)
    body.node_tree.links.new(next(n for n in body.node_tree.nodes if n.type == "TEX_IMAGE").outputs["Color"], shader.inputs["Emission Color"])
    shader.inputs["Emission Strength"].default_value = 1.0
    return body


def collection(name):
    old = bpy.data.collections.get(name)
    if old:
        for o in list(old.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        bpy.data.collections.remove(old)
    home = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(home)
    return home


def world(name, shape, texture=2048, ao=9.0, samples=256, turns=1, stretch=1.0, holes=None, lamps=(), eye=(0, -566, 566), **mood):
    """A finished piece of the world below. turns: the shape is one of so many equal parts round the axis. holes:
    points in the opening it's seen through; what none of them sees is left out of the model, though its shadow
    stays. stretch: how many times longer (along X) it is when it's lit, for what the game will stretch. lamps:
    ("ball", "sky" or "sun", (x, y, z), radius, colour), in mm; a sky is a round opening overhead, a sun shines from
    there on everything alike, as wide as its radius seen from here. Metal shines as it does from the eye (mm), a
    chair in front of the board. mood: see graded()."""
    dropped = model_kit.drop_buried(shape, floor=False)
    settle(shape)
    bm = shape.bm
    bm.faces.index_update()
    away = {f.index for f in unseen(bm, holes, turns)} if holes else set()
    bmesh.ops.scale(bm, verts=bm.verts[:], vec=(MM, MM, MM))

    scene = bpy.context.scene
    home = collection(name)

    def split(title, keep):
        part = bm.copy()
        bmesh.ops.delete(part, geom=[f for f in part.faces if (f.index in away) == keep], context="FACES")
        me = bpy.data.meshes.new(title)
        part.to_mesh(me)
        part.free()
        return me

    me, rest = split(name, True), split(name + "Rest", False)
    colour(me)
    whole = bpy.data.objects.new(name, me)
    whole.modifiers.new("Weighted normals", "WEIGHTED_NORMAL").keep_sharp = True
    crowd = [whole]
    for k in range(turns):
        for data in [rest] + ([me] if k else []):
            o = bpy.data.objects.new("part", data)
            o.rotation_euler.z = 2 * math.pi * k / turns
            crowd.append(o)
    for kind, at, r, tint in lamps:
        lamp = bpy.data.lights.new("lamp", {"ball": "POINT", "sky": "AREA", "sun": "SUN"}[kind])
        lamp.energy, lamp.color = 1.0, tint
        o = bpy.data.objects.new("lamp", lamp)
        o.location, o.hide_render = Vector(at) * MM, True
        if kind == "sky":
            lamp.shape, lamp.size = "DISK", 2 * r * MM
        elif kind == "sun":
            lamp.angle = 2 * math.atan(r / Vector(at).length)
            o.rotation_euler = Vector(at).to_track_quat("Z", "Y").to_euler()
        else:
            lamp.shadow_soft_size = r * MM
        crowd.append(o)
    lit = crowd[-len(lamps):] if lamps else []
    lens = bpy.data.objects.new("eye", bpy.data.cameras.new("eye"))
    lens.location = Vector(eye) * MM
    lens.rotation_euler = (-Vector(eye)).to_track_quat("-Z", "Y").to_euler()
    crowd.append(lens)
    for o in crowd:
        home.objects.link(o)
    hidden = [o for o in scene.objects if o.type in ("MESH", "LIGHT") and o not in crowd and not o.hide_render]
    for o in hidden:
        o.hide_render = True

    day = bpy.data.images.new("day", texture, texture, alpha=False)
    film = bpy.data.images.new("film", texture, texture, alpha=False, float_buffer=True)
    me.materials.append(model_kit.bake_shader(day, {"ao": ao, "ground": False}))
    rest.materials.append(model_kit.flat_material("dull", (0.05, 0.045, 0.043), roughness=1.0))
    select_only([whole])
    scene.render.engine = "CYCLES"
    scene.cycles.device, scene.cycles.seed = "CPU", 7
    scene.cycles.max_bounces = scene.cycles.diffuse_bounces = scene.cycles.glossy_bounces = 2
    scene.render.bake.view_from = "ACTIVE_CAMERA"
    sky, world_before, eye_before = bpy.data.worlds.new("black"), scene.world, scene.camera
    sky.use_nodes = True
    next(n for n in sky.node_tree.nodes if n.type == "BACKGROUND").inputs[1].default_value = 0
    scene.world, scene.camera = sky, lens

    def shoot(kind, count):
        with window():
            select_only([whole])
            scene.cycles.samples = count
            bpy.ops.object.bake(type=kind, margin=6, use_clear=True)
        return pixels(film)

    with window():
        me.uv_layers.new(name="UVMap", do_init=False)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.uv.smart_project(angle_limit=math.radians(62), island_margin=4.0 / texture, area_weight=0.6, correct_aspect=False, scale_to_bounds=False)
        bpy.ops.object.mode_set(mode="OBJECT")
        for o in crowd:
            if o.type == "MESH":
                o.scale.x = stretch
        scene.cycles.samples = 24
        bpy.ops.object.bake(type="EMIT", margin=6, use_clear=True)
    me.materials[0], own = night(day, film)
    layers = []
    for o in lit:
        o.hide_render = False
        layers.append(shoot("COMBINED", samples))
        o.hide_render = True
    own.default_value = 1.0
    layers.append(shoot("COMBINED", samples))
    me.materials[0] = places(film)
    where = shoot("EMIT", 1)
    where = np.where(where > 0, where - 0.5, 0)
    me.materials[0] = edges(film)
    edge = shoot("EMIT", 16)[:, :, 0]

    for o in hidden:
        o.hide_render = False
    scene.world, scene.camera = world_before, eye_before
    scene.render.bake.view_from = "ABOVE_SURFACE"
    bpy.data.worlds.remove(sky)
    body = printed(name, develop(graded(name, layers, where, edge, **mood), f"{name}_body"))
    for extra in ("paint", "shade", "wear", "node", "curved", "paint_rgb", "paint_wear", "glow_hot", "glow_cool"):
        me.attributes.remove(me.attributes[extra])
    me.materials.clear()
    me.materials.append(body)
    whole.modifiers.clear()  # nothing lights it any more: its normals don't matter
    whole.scale.x = 1
    for o in crowd[1:]:
        bpy.data.objects.remove(o)
    bpy.data.meshes.remove(rest)
    for image in (day, film):
        bpy.data.images.remove(image)
    if turns > 1:
        b = bmesh.new()
        for k in range(turns):
            first = len(b.verts)
            b.from_mesh(me)
            b.verts.ensure_lookup_table()
            bmesh.ops.rotate(b, verts=b.verts[first:], cent=(0, 0, 0), matrix=Matrix.Rotation(2 * math.pi * k / turns, 3, "Z"))
        b.to_mesh(me)
        b.free()
    bm.free()
    print(f"BUILT {name}: {model_kit.tris(whole)} tris, {dropped} buried and {len(away)} unseen faces dropped")
    return home


def aimed(m, film):
    """A material whose bake goes to the film."""
    aim = m.node_tree.nodes.new("ShaderNodeTexImage")
    aim.image, aim.select = film, True
    m.node_tree.nodes.active = aim
    return m


def night(day, film):
    """Paint and steel under a lamp, and their own glow, which is off until its socket (also returned) says 1."""
    m = bpy.data.materials.new("night")
    m.use_nodes = True
    t = m.node_tree
    t.nodes.clear()
    s = model_kit.Nodes(t)
    out = t.nodes.new("ShaderNodeOutputMaterial")
    steel = s.add("BsdfPrincipled", {"Base Color": s.add("TexImage", image=day), "Metallic": 0.5, "Roughness": 0.4})
    at = s.add("NewGeometry", out="Position")
    hot, cool = (s.add("Attribute", attribute_name=title) for title in ("glow_hot", "glow_cool"))
    # What's molten has a skin: cooler clouds in it, and thin veins.
    vein = s.span(s.math("ABSOLUTE", s.math("SUBTRACT", s.noise(at, 95, 3), 0.5)), 0.004, 0.05)
    own = s.add("Emission", {"Color": s.mix(s.math("MULTIPLY", vein, s.span(s.noise(at, 60, 4), 0.34, 0.56)), cool, hot), "Strength": 0.0})
    t.links.new(s.add("AddShader", {0: steel, 1: own}), out.inputs[0])
    return aimed(m, film), next(n for n in t.nodes if n.type == "EMISSION").inputs["Strength"]


def places(film):
    """Every pixel says where it is, half a metre up on every axis: light can't be negative."""
    m = bpy.data.materials.new("places")
    m.use_nodes = True
    t = m.node_tree
    t.nodes.clear()
    s = model_kit.Nodes(t)
    out = t.nodes.new("ShaderNodeOutputMaterial")
    t.links.new(s.add("Emission", {"Color": s.add("VectorMath", {0: s.add("NewGeometry", out="Position"), 1: (0.5, 0.5, 0.5)}, operation="ADD")}), out.inputs[0])
    return aimed(m, film)


def edges(film):
    """Every pixel says how sharp an outer edge it's on: where a rounding of a millimetre would turn the surface."""
    m = bpy.data.materials.new("edges")
    m.use_nodes = True
    t = m.node_tree
    t.nodes.clear()
    s = model_kit.Nodes(t)
    out = t.nodes.new("ShaderNodeOutputMaterial")
    turn = s.add("VectorMath", {0: s.add("Bevel", {"Radius": 1.1 * MM}, samples=8), 1: s.add("NewGeometry", out="Normal")}, out="Value", operation="DOT_PRODUCT")
    open_ = s.span(s.add("AmbientOcclusion", {"Distance": 2.0 * MM}, out="AO", samples=8), 0.45, 0.80)
    t.links.new(s.add("Emission", {"Color": s.math("MULTIPLY", s.span(turn, 0.985, 0.80), open_)}), out.inputs[0])
    return aimed(m, film)


def together(name, pieces):
    """Finished pieces as the children of one model: {collection: where the origins of what's in it are (mm)}."""
    home = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(home)
    root = bpy.data.objects.new(name, None)
    home.objects.link(root)
    for title, at in pieces.items():
        own = bpy.data.collections[title]
        for o in list(own.objects):
            if not o.data.polygons:  # only there to hold its children
                bpy.data.objects.remove(o)
        for o in list(own.objects):
            own.objects.unlink(o)
            home.objects.link(o)
            o.parent, o.location = root, Vector(at) * MM
        bpy.data.collections.remove(own)
    return home


# MARK: The Core

HOLE, HALL, FLOOR = 45.0, 170.0, -210.0        # the shaft's radius, the hall's, and how deep it goes
WALL = HALL * math.cos(math.radians(15))       # it has twelve sides: from the axis to the middle of one
HEART = -60.0                                  # where the reactor hangs
HALL_MOOD = dict(gains=(0.30, 0.10, 0.012, 0.9), reach=((FLOOR + 15, 1.5), (HEART + 13, 2.5)), rim=2.5, dust=((0.060, 0.010, 0.003), 0.0, 0.25, -110, FLOOR), dusk=(1.0, 0.55, 0.45))
WALL_MOOD = dict(gains=(0.07, 0.05, 0.6), rim=0.6, dusk=(0.8, 0.7, 1.0))
CORE_MOOD = dict(gains=(0.03, 0.02, 0.02, 0.02, 1.0), rim=1.2, dusk=(1.0, 0.8, 0.8))


def arc(s, n, r0, r1, paint, z=0.0, start=45.0, sweep=90.0, shade=1):
    """A flat piece of a ring, facing up."""
    a = [math.radians(start + sweep * i / n) for i in range(n + 1)]
    add_faces(s, [[(r * math.cos(t), r * math.sin(t), z) for r, t in ((r0, p), (r1, p), (r1, q), (r0, q))] for p, q in zip(a, a[1:])], paint, shade)


def spokes(s, n, r0, r1, wide, paint, z=0.0, start=45.0, sweep=90.0):
    """Flat bars across a piece of a ring, facing up: a grate's."""
    faces = []
    for i in range(n):
        t = math.radians(start + sweep * (i + 0.5) / n)
        x, y = math.cos(t), math.sin(t)
        faces.append([(r * x - k * y * wide / 2, r * y + k * x * wide / 2, z) for r, k in ((r0, -1), (r1, -1), (r1, 1), (r0, 1))])
    add_faces(s, faces, paint, 1)


def liner(s, profile, paints, n, start=45.0, sweep=90.0):
    """A wall round the axis seen from inside: [(radius, z)] from the top down, a paint per band."""
    a = [math.radians(start + sweep * i / n) for i in range(n + 1)]
    for (r0, z0), (r1, z1), paint in zip(profile, profile[1:], paints):
        add_faces(s, [[(r0 * math.cos(q), r0 * math.sin(q), z0), (r1 * math.cos(q), r1 * math.sin(q), z1),
                       (r1 * math.cos(p), r1 * math.sin(p), z1), (r0 * math.cos(p), r0 * math.sin(p), z0)] for p, q in zip(a, a[1:])], paint, 1)


def reactor_hall():
    """A quarter of the hall under the shaft, the far one; world() makes four of it. Three of its twelve walls: a
    turbine in the middle, pipes to its left, coils to its right. Ribs between them, a catwalk round them, and from
    every third rib an arm whose electrode feeds the reactor."""
    s = Shape(51)
    rng = random.Random(23)

    # The cut through the deck: a lip, a groove with lamps between its blocks, and a steel ring that the heat has got at.
    liner(s, [(45.0, 0), (45.0, -2.4), (47.8, -3.0), (47.8, -7.0), (45.0, -7.6), (45.0, -10.4), (46.4, -11.0), (47.6, -14)], ["iron", "soot", "soot", "iron", "iron", "soot", "iron"], 12)
    for i in range(6):
        with s.at(yaw=15 * i - 37.5), s.at(0, 47.9, -5.0), s.frame(*FRONT):
            s.box(4.4, 4.4, 2.5, "iron", bevel=0)
        if i < 3:
            with s.at(yaw=30 * i - 30), s.at(0, 47.3, -5.0), s.frame(*FRONT):
                panes(s, [(-2.1, -0.55, 2.1, 0.55)], "lamp", 0)
    arc(s, 6, 47.6, 172, "soot", -13.9)  # the roof: nobody sees it, but it keeps the light in
    arc(s, 6, 172, 47.6, "soot", -14.0)

    for side, bay in ((-30, coils), (0, turbine), (30, pipework)):
        with s.at(yaw=side), s.at(0, WALL, FLOOR), s.frame(*FRONT):
            add_faces(s, [[(-46, 0, 0), (46, 0, 0), (46, 197, 0), (-46, 197, 0)]], "soot")
            bay(s, rng)

    # Ribs.
    for side in (-45, -15, 15):
        with s.at(yaw=side), s.at(0, HALL, FLOOR):
            with s.frame((0, -1, 0), (0, 0, 1), (-1, 0, 0)), s.at(z=-8.5):
                s.extrude([(-4, 0), (32, 0), (32, 11), (18, 40), (15, 132), (21, 156), (38, 180), (66, 197), (-4, 197)], 17, "iron", bevel=1.6)
            with s.at(0, -15.2, 0), s.frame(*FRONT):
                with s.at(0, 104):
                    s.box(12, 52, 3.2, "ash", bevel=1.1)
                    for y in (-19, 19):
                        s.bolt(0, y, 3.0, r=2.4, h=1.3, paint="soot")
                with s.at(0, 66):
                    s.box(20, 9, 6.5, "bronze", top=0.86, bevel=0)
                with s.at(0, 71.5, 4.0):
                    s.box(4.2, 2.0, 2.6, "lamp", bevel=0)

    # An arm: a beam from the rib, its ram, the cable that feeds it, and the electrode, ribbed like an insulator.
    with s.at(yaw=-45), s.at(0, HALL, FLOOR), s.frame((0, -1, 0), (0, 0, 1), (-1, 0, 0)):
        with s.at(z=-6.5):
            s.extrude([(12, 130), (12, 86), (46, 97), (88, 119), (80, 142), (46, 129)], 13, "iron", bevel=1.8)
        with s.at(44, 113, -8.5, yaw=27):
            s.extrude(square(10, 1.5, 36), 17, "ash", bevel=0)
        s.bar((16, 58, 0), (60, 104, 0), 7, 7, "steel", up=(0, 0, 1), sink=3.5, bevel=0)
        s.bar((16, 58, 0), (40, 83, 0), 10, 10, "bronze", up=(0, 0, 1), sink=5.0, bevel=0)
        s.tube([(8, 136, 0), (30, 135, 2), (54, 142, -2), (80, 147, 0), (92, 141, 0)], 2.5, "rubber", sides=5, smooth=2)
        c, k = math.cos(math.radians(25)), math.sin(math.radians(25))
        with s.at(82, 129.5, 0), s.frame((-k, c, 0), (0, 0, 1), (c, k, 0)):
            profile = [(13, -4), (13, 6), (8, 8.5), (8, 11), (11.5, 12.5), (11.5, 16), (6.5, 18.5), (6.5, 21), (9.5, 22.5), (9.5, 25.5), (4.5, 28), (4.0, 36), (5.2, 38), (0.8, 49)]
            s.lathe(profile, 8, ["iron", "ash", "soot", "iron", "ash", "ash", "soot", "iron", "ash", "ash", "bronze", "bronze", "melt"], bevel=0)

    # The catwalk.
    with s.at(z=FLOOR + 62):
        s.ring(6, 135, 150, 2.6, "iron", start=45, sweep=90, bevel=0)
        spokes(s, 24, 137.0, 148.6, 4.6, "soot", 2.66)
        for z in (13.2, 8.0):
            with s.at(z=z):
                s.ring(6, 135.1, 136.5, 1.3, "hazard", start=45, sweep=90, bevel=0)
        for i in s.around(12, start=45, sweep=90):
            with s.at(135.8 if i % 2 == 0 else 134.7, 0, 2):
                s.box(1.5, 1.5, 12, "iron", bevel=0)
        for _ in s.around(6, start=52.5, sweep=90):
            with s.at(133.7, 0, 0.5):
                s.box(1.0, 3.6, 1.1, "lamp", bevel=0)
        worker(s)

    # The floor: a pool of what the reactor burns, a wall round it, plates, and channels out to the machines.
    with s.at(z=FLOOR):
        arc(s, 6, 0.01, 48, "melt", 5)
        s.ring(6, 47, 58, 15, "iron", top0=50, top1=55.5, start=45, sweep=90, bevel=0)
        arc(s, 6, 56, 166, "soot", 0)
        for k in range(3):
            for r0, r1, z, paint, trim in ((61, 93, 3.0, "soot", 0), (65.5, 88.5, 4.6, "iron", 3.4), (109, 145, 3.4, "iron", 0.4), (114, 140, 5.4, "scorched", 3.2)):
                s.ring(2, r0, r1, z, paint, top0=r0 + 1.2, top1=r1 - 1.2, start=46.2 + 30 * k + trim, sweep=27.6 - 2 * trim, bevel=0)
        arc(s, 12, 96.5, 106, "melt", 0.4)
        spokes(s, 18, 94, 108, 5.4, "soot", 2.4)
        arc(s, 9, 152, 170, "melt", 3.0)  # a gutter of it along the foot of the walls: what stands there stands before fire
        s.ring(9, 147.5, 152, 7.5, "iron", top0=148.5, start=45, sweep=90, bevel=0)
        for k in range(3):
            for off, r, paint in ((-4.6, 2.8, "rubber"), (1.2, 3.6, "bronze")):
                a = [math.radians(60 + 30 * k + off * g + rng.uniform(-0.8, 0.8)) for g in (1.6, 1.0, 0.8, 0.6)]
                s.tube([(q * math.cos(t), q * math.sin(t), z) for q, t, z in zip((55, 72, 112, 152), a, (9, 6.0, 5.6, 9.5))], r, paint, sides=6, smooth=1)
    return s, dict(texture=2048, ao=11.0, turns=4)


def turbine(s, rng):
    """The wall you look at: a turbine as wide as two men, coals behind its blades, and its valves below."""
    with s.at(0, 98):
        s.extrude(square(80, 17), 6, "iron", bevel=1.6, foot=True)
        with s.at(z=5.6):
            s.ring(20, 26, 35, 12, "ash", top0=28.5, top1=32, bevel=0)
            s.prism(20, 26.6, 0.8, "coal", bevel=0)
            blades = []
            for i in range(13):  # swept back, each one's leading edge proud of the one before it
                at = lambda r, k: (r * math.cos(2 * math.pi * i / 13 + 0.0011 * (r - 7) ** 2 + 0.30 * k), r * math.sin(2 * math.pi * i / 13 + 0.0011 * (r - 7) ** 2 + 0.30 * k), 3.0 + 6.0 * k)
                blades += [[at(r0, 0), at(r1, 0), at(r1, 1), at(r0, 1)] for r0, r1 in ((7, 17), (17, 26.2))]
            add_faces(s, blades, "soot", 1)
            s.prism(10, 9.0, 10, "iron", top=0.6, bevel=0)
        for i in range(4):
            a = math.radians(45 + 90 * i)
            s.bolt(39.6 * math.cos(a), 39.6 * math.sin(a), 5.6, r=3.0, h=2.4, paint="ash")
    for x in (-1, 1):
        s.tube([(x * 27, 76, 12), (x * 33, 62, 12), (x * 34, 44, 12), (x * 34, 0, 12)], 5.4, "bronze", sides=8, smooth=1)
        with s.at(x * 34, 40, 12), s.frame(*UP):
            s.prism(8, 7.6, 5, "ash", bevel=0)
    with s.at(0, 27):
        s.box(46, 50, 17, "iron", bevel=1.8, inset=[(facing((0, 0, 1)), 3.6, -1.8, "soot")])
        with s.at(z=15.2):
            panes(s, [(-17, y, 17, y + 2.8) for y in (-13, -3.6, 5.8)], "ember", 0.15)
            for y in (-15.4, -6.0, 3.4, 12.8):
                with s.at(0, y, 0):
                    s.box(37, 4.6, 2.6, "iron", top=(1, 0.5, 0, 0), bevel=0)


def pipework(s, rng):
    """A wall of pipes, no two alike."""
    for x, r, paint, bands in ((-29, 7.5, "bronze", (34, 92)), (-14, 5.0, "iron", (58, 112)), (-3, 3.6, "copper", (84,)), (8, 5.6, "ash", (46, 104)), (24, 8.4, "iron", (70, 118))):
        with s.at(x, 0, r + 2.0), s.frame(*UP):
            s.prism(8, r, 197, paint, bevel=0, curved=True, turn=22.5)
            for z in bands:
                with s.at(z=z):
                    s.prism(8, r + 2.2, 5.5, "ash" if paint != "ash" else "bronze", bevel=0, turn=22.5)
    with s.at(8, 80, 13.4):
        s.prism(6, 1.8, 5, "soot", bevel=0)
        with s.at(z=4):
            s.ring(8, 5.8, 8.2, 1.8, "hazard", bevel=0)
            for turn in (0, 90):
                with s.at(z=0.3, yaw=turn):
                    s.box(13, 1.7, 1.2, "hazard", bevel=0)
    with s.at(-8, 128, 0):
        s.box(66, 5, 5, "soot", bevel=0)
    s.tube([(-40, 112, 6), (-26, 104, 17.5), (-8, 101, 13), (6, 112, 14.5), (18, 116, 20), (40, 106, 8)], 2.0, "rubber", sides=5, smooth=2)


def coils(s, rng):
    """Transformers: a cabinet that glows through its louvres, and a stack of coils."""
    with s.at(-16, 0):
        with s.at(0, 64):
            s.box(42, 128, 20, "iron", bevel=2.0, inset=[(facing((0, 0, 1)), 4.0, -2.2, "soot")])
            with s.at(z=17.8):
                rows = [-46 + 12.5 * i for i in range(8)]
                panes(s, [(-14.6, y + 3.0, 14.6, y + 6.4) for i, y in enumerate(rows) if i % 4 != 2], "ember", 0.15)
                for y in rows + [rows[-1] + 12.5]:
                    with s.at(0, y - 1.4, 0):
                        s.box(33, 7.0, 3.0, "iron", top=(1, 0.45, 0, 0.8), bevel=0)
        with s.at(0, 128, 2):
            s.box(34, 16, 14, "bronze", bevel=1.6)
        panes(s, [(-12.5, 124.4, -8.0, 127.6), (-5.5, 124.4, -1.0, 127.6)], "lamp", 16.2)
    with s.at(25, 0, 15), s.frame(*UP):
        profile, paints = [(9.5, 0), (9.5, 24)], ["soot"]
        for i in range(3):
            z = 26 + 34 * i
            profile += [(13.5, z), (13.5, z + 21), (8.5, z + 24), (8.5, z + 32)]
            paints += ["iron", "copper", "iron", "soot"]
        s.lathe(profile + [(12, 130), (7, 142)], 8, paints + ["ash", "ash"], turn=22.5, bevel=0)
    s.tube([(25, 140, 15), (24, 152, 15), (12, 158, 13), (-10, 152, 11), (-14, 138, 9)], 2.6, "rubber", sides=5, smooth=2)


def worker(s):
    """Somebody who looks after it all, elbows on the rail."""
    with s.at(yaw=21), s.at(0, 139.5, 2.6):
        with s.at(0, 0.4):
            s.box(4.6, 2.2, 5, "soot", bevel=0)
        with s.at(0, 0, 4.6, pitch=14):
            s.box(6.0, 4.2, 6.0, "hazard", top=1.12, bevel=0)
            with s.at(0, -0.6, 6.4, pitch=8):
                s.box(6.4, 5.4, 5.2, "ash", bevel=0.9)
                with s.at(0, -2.75, 2.7), s.frame(*FRONT):
                    panes(s, [(-2.4, -1.5, 2.4, 1.5)], "soot", 0.05)
                    panes(s, [(-1.7, -0.7, -0.5, 0.7), (0.5, -0.7, 1.7, 0.7)], "lamp", 0.12)


def seam(s, path, paint, wide):
    """A line of light down the back of a talon (its path, as talon() has it), a hair proud of it."""
    spine = []
    for i, (x, y, thick, _) in enumerate(path):
        (x0, y0), (x1, y1) = path[max(i - 1, 0)][:2], path[min(i + 1, len(path) - 1)][:2]
        far, k = math.hypot(x1 - x0, y1 - y0), thick / 2 + 0.2
        spine.append((x + (y1 - y0) / far * k, y - (x1 - x0) / far * k))
    add_faces(s, [[(*p, wide / 2), (*p, -wide / 2), (*q, -wide / 2), (*q, wide / 2)] for p, q in zip(spine, spine[1:])], paint)


def reactor_core():
    """THE thing down there: a small sun in the grip of five claws, a ring round its waist. Its origin is its middle;
    the sun sits well above that, where the deck's edge hides less of it."""
    s = Shape(52)
    with s.at(z=13.5):
        s.pod(19.5, 19.5, 19.5, "heart", n=20, rings=12, bevel=0)
    s.lathe([(0, -38), (6, -36), (8, -30), (15, -28.5), (18, -23), (24.5, -20), (27.5, -14), (27.0, -8), (21.5, -5.5), (16.5, -9)], 15,
            ["bronze", "soot", "iron", "soot", "iron", "ash", "iron", "iron", "soot"], bevel=0)
    with s.at(z=4):
        s.ring(20, 22.8, 27.4, 6.4, "iron", top0=23.6, top1=26.4, bevel=0)
    claw = [(21.0, -16, 7, 10), (25.2, -8, 7.6, 12.5), (26.0, 4, 6.8, 12), (25.4, 15, 6.4, 10.4), (21.6, 26, 5.6, 8.4), (14.8, 34, 4.2, 5.6), (8.4, 37.6, 0.9, 1.2)]
    plate = [(26.4, -9, 5.4, 7.6), (27.2, 0, 4.8, 8.2), (26.8, 11, 4.6, 7.4), (23.4, 21.5, 3.4, 5.0)]
    for i in s.around(5, start=54):
        with s.frame((1, 0, 0), (0, 0, 1), (0, -1, 0)):
            talon(s, claw, "iron")
            talon(s, plate, "ash")
            seam(s, plate[1:], "ember", 1.7)
            seam(s, claw[4:], "ember", 1.5)
    return s, dict(texture=512, ao=8.0)


def shaft_collar():
    """The ring round the shaft: twelve plates of armour bolted down, four clamps over their joints, and an edge that
    was painted to be seen and has been burnt since."""
    s = Shape(53)
    s.ring(64, HOLE, 50.6, 1.0, "rubber", bevel=0)
    for i in range(32):
        a, lean = 360 / 32 * i, 3.4
        rim = [(45.35, 0), (45.35, 5.4), (50.2, 5.4 + lean), (50.2, lean)]
        with s.at(z=0.8):
            s.extrude([(r * math.cos(math.radians(a + t)), r * math.sin(math.radians(a + t))) for r, t in rim], 0.42, "signal", bevel=0)
    for i in range(12):
        s.ring(5, 51.4, 62, 1.05, "scorched", start=30 * i + 0.9, sweep=28.2, top0=52.0, top1=61.2, bevel=0.28)
        s.ring(3, 53.6, 58.8, 1.5, "grey", start=30 * i + 6.4, sweep=17.2, bevel=0.3)
        for t in (3.6, 26.4):
            a = math.radians(30 * i + t)
            s.bolt(56.8 * math.cos(a), 56.8 * math.sin(a), 0.95, r=1.1, h=0.45, paint="steel")
    for i in s.around(12):
        if i % 3 == 0:  # a clamp
            with s.at(56.6):
                s.box(10.4, 6.4, 1.36, "grey", top=(0.96, 0.8, 0, 0), bevel=0.35)
                with s.at(0, 0, 1.3):
                    s.box(5.4, 2.0, 0.3, "gold", bevel=0)
        else:
            with s.at(58.2, 0, 0):
                s.box(3.4, 1.2, 1.2, "gold", bevel=0)
    return s, dict(texture=1024, ao=5.0, roughness=0.42, metallic=0.35)


def arena_core(draft=False):
    """ArenaCore.usdz: ShaftCollar, ReactorHall and ReactorCore."""
    fire, sky = (1.0, 0.40, 0.095), (0.24, 0.52, 1.0)
    ring = [Vector((r * math.cos(t), r * math.sin(t), 0)) for r, n in ((44, 16), (30, 9), (14, 5)) for t in (2 * math.pi * i / n for i in range(n))] + [Vector((0, 0, 0))]
    shape, look = shaft_collar()
    model_kit.finish("ShaftCollar", shape, **look)
    shape, look = reactor_hall()
    if draft:
        look["texture"] = 1024
    world("ReactorHall", shape, samples=64 if draft else 256, holes=ring, lamps=[("ball", (0, 0, FLOOR + 24), 26, fire), ("ball", (0, 0, HEART + 13), 14, fire), ("sky", (0, 0, -1), 44, sky)], **HALL_MOOD, **look)
    shape, look = reactor_core()
    world("ReactorCore", shape, samples=96 if draft else 512, eye=(0, -566, 626), lamps=[("sky", (0, 0, 60), 44, sky)] + [("ball", (120 * math.cos(a), 120 * math.sin(a), -90), 30, fire) for a in (0.5, 2.6, 4.7)],
          **CORE_MOOD, **look)
    return together("ArenaCore", {"ShaftCollar": (0, 0, 0), "ReactorHall": (0, 0, 0), "ReactorCore": (0, 0, HEART)})


# MARK: Chrome Heights

def bridge(s):
    """The way over the gap: plates of grating between two low beams with lights along them, and a lock at each corner
    that bites into the deck. Its middle at the origin, the gap from y -28 to 28."""
    s.box(51, 63, 0.4, "rubber", bevel=0)  # what shows between the plates
    for side in (-1, 1):  # its ends come down to the deck
        with s.at(-25.5, 0, 0), s.frame((0, side, 0), (0, 0, 1), (side, 0, 0)), s.at(z=0 if side > 0 else -51):
            s.extrude([(28.6, 0), (36, 0), (36, 0.12), (33.4, 1.0), (28.6, 1.0)], 51, "steel", bevel=0.2)
    for i in range(5):
        with s.at(0, -22.8 + 11.4 * i):
            s.box(51, 10.7, 1.0, "grey", bevel=0.25)
            slots = [(x - 1.75, y - 0.75, x + 1.75, y + 0.75) for y in (-3.3, 0, 3.3) for x in (-17.5, -12.5, -7.5, -2.5, 2.5, 7.5, 12.5, 17.5)]
            panes(s, slots, "rubber", 1.02)
            for x in (-22.2, 22.2):
                s.bolt(x, 0, 0.95, r=1.2, h=0.45)
    for side in (-1, 1):
        with s.at(side * 27.6, -25), s.frame((-side, 0, 0), (0, 0, 1), (0, 1, 0)):  # a beam, its inner side sloping
            s.extrude([(-2.4, 0), (2.6, 0), (2.6, 0.9), (1.1, 2.5), (-1.7, 2.5), (-2.4, 1.9)], 50, "trim", bevel=0.3)
        for i in range(5):
            with s.at(side * 27.6, -22.8 + 11.4 * i, 2.45):
                s.box(1.5, 5.2, 0.3, "gold", bevel=0)
        for end in (-1, 1):  # a lock
            with s.at(side * 26.0, end * 30.2):
                s.box(8.0, 11.6, 2.6, "steel", top=(0.90, 0.90, side * 0.3, 0), bevel=0.55)
                with s.at(side * 0.3, 0, 2.5):
                    s.box(4.8, 8.2, 0.45, "trim", bevel=0.18)
                    s.bolt(0, 0, 0.35, r=1.7, h=0.12, paint="steel")


def gap_lip(s):
    """The edge of the drop: a steel nosing, a light behind it, a ribbed strip to stop on, and a ramp down to the deck.
    Everything runs along it, for the game stretches it."""
    def run(paint, outline, bevel=0.0):
        with s.frame(*SIDE), s.at(z=-50):
            s.extrude(outline, 100, paint, bevel=bevel)
    run("steel", [(0, 0), (0, 0.5), (-0.35, 0.8), (-2.2, 0.8), (-2.5, 0.5), (-2.5, 0)], 0.12)
    run("gold", [(-2.5, 0), (-2.5, 0.42), (-3.2, 0.42), (-3.2, 0)])
    run("rubber", [(-3.2, 0), (-3.2, 0.5), (-6.4, 0.5), (-6.4, 0)])
    for y in (-3.6, -4.6, -5.6):
        run("dark", [(y, 0.4), (y, 0.76), (y - 0.5, 0.76), (y - 0.5, 0.4)])
    run("grey", [(-6.3, 0), (-6.3, 0.76), (-6.7, 0.76), (-8, 0.08), (-8, 0)])


def gap_wall():
    """The deck's cut edge as you see it across the gap: its plate, a bumper, then a bay of pipes over a strip of light."""
    s = Shape(55)

    def run(paint, outline, bevel=0.0):
        with s.frame(*SIDE), s.at(z=-50):
            s.extrude(outline, 100, paint, bevel=bevel, foot=True)

    def pipe(paint, y, z, r, n=8):
        run(paint, [(y + r * math.cos(math.radians(22.5 + 360 / n * i)), z + r * math.sin(math.radians(22.5 + 360 / n * i))) for i in range(n)])
    run("soot", [(7.6, 0), (10, 0), (10, -14), (7.6, -14)])
    run("steel", [(0, 0), (0, -1.5), (0.5, -2.1), (9, -2.1), (9, 0)], 0.2)
    run("iron", [(2.6, -2.0), (9, -2.0), (9, -3.4), (2.6, -3.4)])
    run("trim", [(0.8, -3.2), (0.25, -3.8), (0.25, -5.9), (1.2, -7.0), (9, -7.0), (9, -3.2)], 0.25)
    run("shade", [(0.05, -4.5), (0.05, -5.1), (0.6, -5.1), (0.6, -4.5)])
    pipe("copper", 3.7, -9.0, 1.7, 10)
    pipe("ash", 1.7, -10.7, 0.95)
    pipe("rubber", 5.9, -8.0, 0.8, 6)
    pipe("plum", 5.6, -10.9, 0.9, 6)
    run("iron", [(0.7, -12.0), (0.1, -12.4), (0.1, -13.2), (1.3, -14), (9, -14), (9, -12.6), (1.3, -12.6), (1.3, -12.0)])
    run("lamp", [(1.6, -12.6), (2.5, -12.6), (2.5, -12.2), (1.6, -12.2)])
    return s


def arena_heights(draft=False):
    """ArenaHeights.usdz: Bridge and GapLip, which share a picture, and GapWall."""
    s = Shape(54)
    with s.child("Bridge"):
        bridge(s)
    with s.child("GapLip", (0, 120, 0)), s.at(0, 120):
        gap_lip(s)
    model_kit.finish("HeightsDeck", s, texture=512 if draft else 1024, ao=6.0, roughness=0.36, metallic=0.5, jointed=True)
    across = [Vector((x, -y, 0)) for x in (-40, 0, 40) for y in (3, 12, 25, 40, 54)]
    world("GapWall", gap_wall(), texture=512, ao=5.0, samples=64 if draft else 256, stretch=4.8, holes=across, lamps=[("sun", (0, -90, -50), 40, (1.0, 0.20, 0.70)), ("sun", (-30, -60, 100), 12, (0.45, 0.70, 1.0))], **WALL_MOOD)
    return together("ArenaHeights", {"HeightsDeck": (0, 0, 0), "GapWall": (0, 0, 0)})


# MARK: The city under Chrome Heights
#
# A hundred and fifty towers can't each have a piece of one texture to themselves. So their walls are built once, sixty
# storeys of each kind, laid out on a board with roofs, streets and a few faces, and photographed from straight above.
# The haze thickens down that photograph, and a tower takes its walls from as far down as it stands in the haze: the
# deeper and the further ahead, the lower. That way every wall is lit, sharp and hazy enough.

STREET = -950.0                      # how far down the streets are
CLEAR, FOG = 440.0, 1650.0           # how much air (see murk) before haze begins, and before it's all there is
HAZE, THICK = (0.10, 0.03, 0.16), 1.6  # its colour, and how late it closes in
SIDES = 2600.0                       # how far the town goes to the left and right before there's only haze
STOREY, STOREYS = 20.0, 60
TALL = STOREY * STOREYS
PHOTO, DENSE = 2048, 1.25            # its size, and its pixels per mm
own_city.add_paints({
    "cap": ((0.290, 0.300, 0.420), 0.4),   # what the moon lies on
    "shade": ((0.120, 0.125, 0.180), 0.4),
    "alley": ((0.085, 0.030, 0.085), 0.0),
    "leaf": ((0.050, 0.300, 0.160), 0.0),
    "blossom": ((0.620, 0.110, 0.330), 0.0),
}, {})

LOOKS = ("fins", "ribbons", "swirl", "homes", "braces")
FLATS = ("cap", "trim", "shade", "wall", "deep", "plum", "cyan", "magenta", "warm", "alley")
SPOT = {}    # what hangs from the photograph's top edge: how far from its left it starts, how wide it is (mm)
PATCH = {}   # what lies at its foot: x, y from its top left corner, width, height (mm), the air before it


def lay_out():
    x = 4 / DENSE
    for kinds, wide, gap in (([("front", k) for k in LOOKS], 136, 5), ([("side", k) for k in LOOKS], 104, 5), ([("roof", 0), ("roof", 1)], 112, 5), (FLATS, 12, 4)):
        for k in kinds:
            SPOT[k] = (x, wide)
            x += wide + gap / DENSE
    y = TALL + 14
    PATCH["cross"] = (0, y, PHOTO / DENSE, 100, None)
    y += 106
    PATCH["main"] = (0, y, 560, 120, 1200)
    PATCH["shops"] = (566, y, 420, 64, 1180)
    for i, deep in enumerate((580, 780, 1000)):
        PATCH["gallery", i] = (566 + 142 * i, y + 72, 136, 34, deep)
        PATCH["face", i] = (994 + 142 * i, y, 136, 112, deep)
        PATCH["skylight", i] = (100 * i, y + 126, 94, 72, deep)
        PATCH["lantern", i] = (306 + 76 * i, y + 126, 70, 56, deep)


lay_out()


def murk(z, ahead):
    """How much air there is before something: its depth, and half of how far ahead of you it is."""
    return min(max(-z + max(ahead, 0) / 2, CLEAR), FOG - 6)


def beyond(x, y):
    """How far ahead something at x, y counts as being, for the air before it: what's far to the side is as hazy as what's far ahead."""
    return max(y, (abs(x) - 700) * 1.2)


# Walls, sixty storeys hung from the origin, w wide, facing up at the camera. share: how much of it is lit.

def backing(s, w, paint):
    add_faces(s, [[(-w / 2, -TALL, 0), (w / 2, -TALL, 0), (w / 2, 0, 0), (-w / 2, 0, 0)]], paint, 1)


def fins(s, w, rng, share):
    """Skyline1's: blades between tall windows, a line of light up one of them."""
    backing(s, w, "pane")
    cols = round(w / 27)

    def pick(c, r):
        k = rng.random() / share
        return "cyan" if k < 0.36 else "magenta" if k < 0.50 else "warm" if k < 0.57 else None
    with s.at(0, -TALL):
        bay(s, w, TALL, cols, STOREYS, pick, post=5.4, sill=5.0, proud=2.0, stand=7.0)
    for side in (-1, 1):
        with s.at(side * (w / 2 - 2.6), -TALL / 2):
            s.box(5.2, TALL, 7.0, "trim", bevel=0)
    for r in range(8, STOREYS, 12):
        with s.at(0, -r * STOREY):
            s.box(w, 9, 9, "trim", bevel=1.4)
        if r + 11 < STOREYS:
            with s.at(w / cols * (cols // 2) - w / 2, -(r + 6) * STOREY):
                s.box(2.0, 8 * STOREY, 8.2, "magenta", bevel=0)


def ribbons(s, w, rng, share):
    """Skyline2's: long panes between deep ledges, and garages."""
    backing(s, w, "pane")
    for r in range(STOREYS):
        y, x = -(r + 1) * STOREY, 5 - w / 2
        while x < w / 2 - 12:
            run = min(rng.choice((10, 18, 26, 36)), w / 2 - 5 - x)
            k = rng.random() / share
            if k < 0.58:
                panes(s, [(x, y + 7.2, x + run - 2.4, y + 18.8)], "magenta" if k < 0.29 else "cyan" if k < 0.48 else "warm")
            x += run
        with s.at(0, y + 3.2):
            s.box(w, 7.0, 5.0, "trim" if r % 4 == 3 else "plum", bevel=0)
    for side in (-1, 1):
        with s.at(side * (w / 2 - 2.4), -TALL / 2):
            s.box(4.8, TALL, 5.6, "plum", bevel=0)
    for i, r in enumerate(range(3, STOREYS - 1, 8)):
        with s.at((1 if i % 2 else -1) * w * 0.2, -(r + 0.5) * STOREY):
            dock(s, 40, 31, 11, light="warm", car=("cab", "trim", "rust")[i % 3])


def swirl(s, w, rng, share):
    """Skyline3's: small windows, lit in bands that wind round it."""
    backing(s, w, "pane")
    cols = round(w / 17)

    def pick(c, r):
        turn, k = (r + c) % 9, rng.random() / share
        return "cyan" if turn < 3 and k < 0.95 else "warm" if turn == 4 and k < 0.8 else "magenta" if turn == 6 and k < 0.8 else None
    with s.at(0, -TALL):
        bay(s, w, TALL, cols, STOREYS, pick, post=3.6, sill=5.0, proud=1.6, stand=2.2, paint="teal", posts="teal")
    for c in range(0, cols + 1, 3):
        with s.at(min(max(c * w / cols - w / 2, 2.4 - w / 2), w / 2 - 2.4), -TALL / 2):
            s.box(4.8, TALL, 5.4, "trim", bevel=0)


def homes(s, w, rng, share):
    """Skyline4's: capsules with one big window each, and whoever lives there."""
    backing(s, w, "deep")
    for k in range(STOREYS // 2):
        for x, wide in ((-w * 0.25, w * 0.47), (w * 0.25, w * 0.47)) if k % 3 else ((0, w * 0.97),):
            deep, hw, hh = rng.uniform(7, 12), wide / 2 - 7.5, 12.0
            with s.at(x, -(k + 0.5) * 2 * STOREY):
                s.box(wide, 37, deep, rng.choice(("wall", "plum", "teal", "trim", "wall")), bevel=3.4, segments=2)
                paint = rng.choice(("cyan", "cyan", "magenta", "warm")) if rng.random() < share * 0.86 else "pane"
                pane = [(-hw + 4, -hh), (hw - 4, -hh), (hw, -hh + 4), (hw, hh - 4), (hw - 4, hh), (-hw + 4, hh), (-hw, hh - 4), (-hw, -hh + 4)]
                decal(s, [[(a * (1 + 2.4 / hw), b * (1 + 2.4 / hh)) for a, b in pane]], "trim", deep + 0.2)
                decal(s, [pane], paint, deep + 0.5)
                if paint != "pane" and rng.random() < 0.34:
                    sitter(s, rng.choice(tuple(SITTERS)), 19, rng.uniform(-hw * 0.5, hw * 0.5), -hh, deep + 0.7, eyes="warm" if paint == "cyan" else "cyan")


def braces(s, w, rng, share):
    """Skyline5's: a harness over small square windows."""
    backing(s, w, "wall")
    cols = round(w / 27)
    lit = {}
    for r in range(STOREYS):
        for c in range(cols):
            k, x = rng.random() / share, (c + 0.5) * w / cols - w / 2
            paint = "cyan" if k < 0.32 else "magenta" if k < 0.48 else "warm" if k < 0.53 else "pane"
            lit.setdefault(paint, []).append((x - 8, -(r + 1) * STOREY + 4.0, x + 8, -r * STOREY - 3.0))
    for paint, boxes in lit.items():
        panes(s, boxes, paint)
    step = 6 * STOREY
    for k in range(STOREYS // 6):
        for d in (-1, 1):
            s.bar((-d * w / 2, -k * step - 5, 1), (d * w / 2, -(k + 1) * step + 5, 1), 9, 6 + 0.5 * d, "trim", up=(0, 0, 1), bevel=1.4)
        with s.at(0, -k * step - 4.5):
            s.box(w, 9, 9, "trim", bevel=1.4)
    for side in (-1, 1):
        with s.at(side * (w / 2 - 3), -TALL / 2):
            s.box(6, TALL, 8.2, "trim", bevel=0)


def roof(s, kind, rng):
    """A roof 112 square, its middle at the origin."""
    floor = ("wall", "shade", "leaf", "trim", "plum", "teal", "wall", "shade")[kind]
    s.box(112, 112, 7, "trim", bevel=1.6, inset=[(facing((0, 0, 1)), 5.5, -4.0, floor)])
    with s.at(z=3):
        if kind == 0:    # somewhere to land, and somebody has
            for q in s.around(4):
                decal(s, [[(-43, -43), (-22, -43), (-22, -37), (-37, -37), (-37, -22), (-43, -22)]], "hazard", 0.2)
                with s.at(-48, -48):
                    s.box(4, 4, 3, "cyan", bevel=0)
            with s.at(rng.uniform(-4, 4), rng.uniform(-4, 4), 3, yaw=rng.uniform(0, 360)):
                s.box(26, 40, 0.8, "cyan", bevel=0)
                parked(s, 30, rng.choice(("cab", "rust")))
        elif kind == 1:  # cooling
            for x, y, w, d in ((-24, 20, 44, 36), (26, 24, 34, 30), (-6, -28, 60, 26)):
                with s.at(x, y):
                    s.box(w, d, 13, "trim", bevel=2.0)
                    n = 2 if w > 40 else 1
                    for i in range(n):
                        with s.at((i - (n - 1) / 2) * w / n, 0, 12.8):
                            s.prism(14, 10, 0.8, "deep", bevel=0)
                            for turn in (20, 80, 140):
                                with s.at(z=0.6, yaw=turn):
                                    s.box(18, 3.2, 1.0, "wall", bevel=0)
            with s.at(38, -30):
                cowl(s, 9, 14)
        elif kind == 2:  # a garden
            s.bar((-48, -30, 0), (48, 14, 0), 10, 1.0, "cap", bevel=0)
            for i in range(17):
                x, y, r = rng.uniform(-42, 42), rng.uniform(-42, 42), rng.uniform(7, 12)
                if abs(y + 8 - x * 0.46) > r + 6:
                    with s.at(x, y, r * 0.5):
                        s.pod(r, r, r * 0.9, "blossom" if i % 3 == 0 else "leaf", n=9, rings=5, bevel=0)
            for x in (-30, 0, 30):
                with s.at(x, x * 0.46 - 1):
                    s.box(3, 3, 4, "warm", bevel=0)
        elif kind == 3:  # a pool
            s.box(74, 44, 2.6, "cap", bevel=0.8, inset=[(facing((0, 0, 1)), 4.0, -1.6, "cyan")])
            for x in (-28, -10, 8, 26):
                with s.at(x, -37):
                    s.box(9, 17, 2.4, "plum", bevel=0.6)
            for x, y, paint in ((-19, -34, "magenta"), (17, 36, "warm"), (-24, 37, "magenta")):
                with s.at(x, y, 6):
                    s.prism(8, 9.5, 3.2, paint, top=0.2, bevel=0)
        elif kind == 4:  # a hall under glass
            for x in (-31, 0, 31):
                for y in (-23, 23):
                    with s.at(x, y):
                        s.box(27, 42, 5, "trim", bevel=1.0, inset=[(facing((0, 0, 1)), 3.0, -1.0, "warm" if (x + y) % 2 else "magenta")])
        elif kind == 5:  # tanks
            for x, y, r in ((-22, 14, 23), (25, -16, 19)):
                with s.at(x, y):
                    s.lathe([(r, 0), (r, 12), (r * 1.06, 12.4), (r * 1.06, 15), (r * 0.3, 21), (0, 21.4)], 16, ["teal", "trim", "trim", "trim", "trim"], bevel=0)
            s.tube([(-40, -40, 3), (-10, -40, 3), (-8, -20, 3), (-8, -6, 3)], 3.2, "copper", sides=6, smooth=2)
            s.tube([(44, 40, 3), (20, 38, 3), (14, 24, 3), (22, 0, 3)], 3.2, "copper", sides=6, smooth=2)
        elif kind == 6:  # sun for the night shift
            for y in (-34, -11, 12, 35):
                with s.at(-6, y, 1, pitch=16):
                    s.box(78, 19, 1.8, "trim", bevel=0, inset=[(facing((0, 0, 1), 0.8), 1.4, -0.4, "pane")])
            with s.at(43, 34):
                cowl(s, 8, 12, "magenta")
        else:            # stairs, and a light left on
            with s.at(-16, 18):
                s.box(52, 42, 18, "trim", bevel=2.0, inset=[(facing((0, 0, 1)), 6.0, -2.0, "wall")])
                with s.at(0, 0, 16):
                    s.box(24, 14, 1.4, "warm", bevel=0)
            for x, y, r in ((32, -26, 9), (12, -34, 6.5), (36, 30, 7)):
                with s.at(x, y):
                    cowl(s, r, r * 1.4, "cyan" if r < 8 else "magenta")
            s.tube([(20, 24, 3), (34, 14, 3), (32, -12, 3)], 2.6, "copper", sides=6, smooth=2)


def traffic(s, long, wide, rng, gap):
    """A street from above, along X, its middle at the origin: shop light on the pavements, headlights going one way, tail
    lights the other."""
    add_faces(s, [[(-long / 2, -wide / 2, 0), (long / 2, -wide / 2, 0), (long / 2, wide / 2, 0), (-long / 2, wide / 2, 0)]], "deep", 1)
    edge = wide * 0.13
    for side in (-1, 1):
        with s.at(0, side * (wide - edge) / 2):
            s.box(long, edge, 1.6, "shade", bevel=0)
        x = -long / 2
        while x < long / 2 - 20:
            run = min(rng.uniform(24, 70), long / 2 - x)
            with s.at(x + run / 2, side * (wide / 2 - 1.2), 0):
                s.box(run - 7, 2.4, 3.2, rng.choice(("magenta", "cyan", "warm", "warm")), bevel=0)
            x += run
        for lane in (0.30, 0.74):
            x = -long / 2 + rng.uniform(0, gap)
            while x < long / 2 - 26:
                run = rng.uniform(9, 24)
                for d in (-1, 1):
                    with s.at(x + run / 2, side * (wide / 2 - edge) * lane + d * 3.2):
                        s.box(run, 2.8, 1.0, "warm" if side < 0 else "magenta", bevel=0)
                x += run + rng.uniform(0.3, 1.0) * gap


def face(s, w, h, mood):
    """Skyline4's head: black glass, two eyes and a mouth. Another one wears a visor, the third is asleep."""
    s.box(w, h, 5, "wall", bevel=2.0)
    with s.at(0, -1, 4.6):
        s.box(w * 0.82, h * 0.70, 2.4, "pane", bevel=2.0)
        if mood == 1:
            decal(s, [stroke(-w * 0.30, h * 0.06, w * 0.30, h * 0.06, w * 0.17)], "warm", 2.7)
            decal(s, [blob(x * w * 0.15, h * 0.06, w * 0.055, 8, math.pi / 8) for x in (-1, 1)], "pane", 2.9)
        for x in (-1, 1):
            if mood == 0:
                decal(s, [blob(x * w * 0.19, h * 0.05, w * 0.105, 8, math.pi / 8)], "cyan", 2.7)
            elif mood == 2:
                decal(s, [stroke(x * w * 0.19 - w * 0.09, h * 0.02, x * w * 0.19 + w * 0.09, h * 0.02, w * 0.04)], "cyan", 2.7)
        decal(s, [stroke(-w * 0.12, -h * 0.21, w * 0.12, -h * 0.21, w * 0.04) if mood < 2 else blob(0, -h * 0.20, w * 0.04, 8, math.pi / 8)], "magenta", 2.7)


def board(rng):
    """Everything that's on the photograph, x from its left edge, y down from its top."""
    s = Shape(60)
    side = PHOTO / DENSE
    add_faces(s, [[(-9, -side - 9, -3), (side + 9, -side - 9, -3), (side + 9, 9, -3), (-9, 9, -3)]], "wall", 1)
    walls = {"fins": fins, "ribbons": ribbons, "swirl": swirl, "homes": homes, "braces": braces}
    for k, (x, w) in SPOT.items():
        with s.at(x + w / 2, 0):
            if k in FLATS:
                add_faces(s, [[(-w / 2, -TALL - 10, 0), (w / 2, -TALL - 10, 0), (w / 2, 4, 0), (-w / 2, 4, 0)]], k, 1)
            elif k[0] == "roof":
                for i in range(10):
                    with s.at(0, -60 - 120 * i):
                        roof(s, (i * 3 + 5 * k[1]) % 8, rng)
            else:
                walls[k[1]](s, w, rng, 1.0 if k[0] == "front" else 0.62)
    for k, (x, y, w, h, _) in PATCH.items():
        with s.at(x + w / 2, -y - h / 2):
            if k == "cross":
                traffic(s, w, h, rng, 44)
            elif k == "main":
                traffic(s, w, h, rng, 24)
            elif k == "shops":
                backing_box(s, w, h, "wall")
                for i in range(9):
                    with s.at((i - 4) * w / 9, -4):
                        paint = ("warm", "cyan", "magenta", "warm", "warm", "magenta", "cyan", "warm", "magenta")[i]
                        panes(s, [(-18, -h / 2 + 8, 18, h / 2 - 16)], paint, 0.3)
                        sitter(s, ("robot", "plant", "cat")[i % 3], 24, (-8, 6, 2)[i % 3], -h / 2 + 8, 0.6, eyes="cyan" if paint != "cyan" else "warm")
                        with s.at(0, h / 2 - 11):
                            s.box(43, 9, 12, ("plum", "teal", "trim")[i % 3], bevel=1.6)
            elif k[0] == "gallery":
                backing_box(s, w, h, "pane")
                panes(s, [(x - 13, -10, x + 13, 10) for x in (-51, -17, 17, 51)], "warm", 0.3)
                for x in (-68, -34, 0, 34, 68):
                    with s.at(x, 0):
                        s.box(5, h, 6, "trim", bevel=0)
                for y in (-1, 1):
                    with s.at(0, y * (h / 2 - 3)):
                        s.box(w, 6, 7, "trim", bevel=0)
            elif k[0] == "face":
                face(s, w, h, k[1])
            elif k[0] == "skylight":
                s.box(w, h, 5, "trim", bevel=1.0)
                panes(s, [(x - 12, y - 15, x + 12, y + 15) for x in (-29, 0, 29) for y in (-17, 17)], "magenta" if k[1] != 1 else "cyan", 5.2)
            else:  # lantern
                backing_box(s, w, h, "deep")
                panes(s, [(x - 8, y - 10, x + 8, y + 10) for x in (-22.5, 0, 22.5) for y in (-13, 13)], "cyan", 0.3)
                for x in (-33, -11.2, 11.2, 33):
                    with s.at(x, 0):
                        s.box(4, h, 4, "trim", bevel=0)
                for y in (-26, 0, 26):
                    with s.at(0, y):
                        s.box(w, 4, 3, "trim", bevel=0)
    return s


def backing_box(s, w, h, paint):
    add_faces(s, [[(-w / 2, -h / 2, 0), (w / 2, -h / 2, 0), (w / 2, h / 2, 0), (-w / 2, h / 2, 0)]], paint, 1)


def photograph(s, wide, size, samples):
    """A Shape that lies flat, wide mm of it down and to the right of the origin, photographed from straight above under
    a night sky, a street's magenta on its lower edges: linear light, the top row first."""
    scene = bpy.context.scene
    settle(s)
    bmesh.ops.scale(s.bm, verts=s.bm.verts[:], vec=(MM, MM, MM))
    me = bpy.data.meshes.new("board")
    s.bm.to_mesh(me)
    s.bm.free()
    colour(me)
    blank = bpy.data.images.new("blank", 8, 8)
    look = model_kit.bake_shader(blank, {"ao": 9.0, "ground": False})
    tree = look.node_tree
    n = model_kit.Nodes(tree)
    paint = next(x for x in tree.nodes if x.type == "EMISSION").inputs["Color"].links[0].from_socket
    # Its lights are brighter than they look, so they reach the walls round them.
    bright = n.math("SUBTRACT", 5.0, n.math("MULTIPLY", n.add("LightPath", out="Is Camera Ray"), 4.0))
    lamps = n.add("Emission", {"Color": n.add("Attribute", attribute_name="glow_hot"), "Strength": bright})
    tree.links.new(n.add("AddShader", {0: n.add("BsdfDiffuse", {"Color": paint}), 1: lamps}), next(x for x in tree.nodes if x.type == "OUTPUT_MATERIAL").inputs[0])
    me.materials.append(look)
    crowd = [bpy.data.objects.new("board", me)]
    crowd[0].modifiers.new("Weighted normals", "WEIGHTED_NORMAL").keep_sharp = True
    for to, tint, power in (((-0.45, 0.45, 0.77), (0.50, 0.72, 1.0), 1.3), ((0.70, 0.25, 0.66), (0.62, 0.40, 1.0), 0.6), ((0.10, -0.90, 0.42), (1.0, 0.16, 0.62), 1.3)):
        lamp = bpy.data.lights.new("moon", "SUN")
        lamp.energy, lamp.color, lamp.angle = power, tint, math.radians(20)
        crowd.append(bpy.data.objects.new("moon", lamp))
        crowd[-1].rotation_euler = Vector(to).to_track_quat("Z", "Y").to_euler()
    lens = bpy.data.cameras.new("above")
    lens.type, lens.ortho_scale, lens.clip_start, lens.clip_end = "ORTHO", wide * MM, 0.01, 5
    crowd.append(bpy.data.objects.new("above", lens))
    crowd[-1].location = (wide / 2 * MM, -wide / 2 * MM, 1)
    hidden = [o for o in scene.objects if o.type in ("MESH", "LIGHT") and not o.hide_render]
    for o in hidden:
        o.hide_render = True
    for o in crowd:
        scene.collection.objects.link(o)
    sky, world_before, camera_before = bpy.data.worlds.new("night"), scene.world, scene.camera
    sky.use_nodes = True
    air = next(x for x in sky.node_tree.nodes if x.type == "BACKGROUND")
    air.inputs[0].default_value, air.inputs[1].default_value = (0.20, 0.16, 0.42, 1), 0.28
    scene.world, scene.camera = sky, crowd[-1]
    r = scene.render
    r.engine, r.resolution_x, r.resolution_y, r.resolution_percentage, r.film_transparent = "CYCLES", size, size, 100, False
    c = scene.cycles
    c.device, c.seed, c.samples, c.max_bounces, c.diffuse_bounces = "CPU", 7, samples, 2, 2
    c.use_denoising, c.denoiser = True, "OPENIMAGEDENOISE"
    with tempfile.TemporaryDirectory() as work:
        r.image_settings.file_format, r.image_settings.color_depth = "OPEN_EXR", "16"
        r.filepath = os.path.join(work, "photo.exr")
        bpy.ops.render.render(write_still=True)
        film = bpy.data.images.load(r.filepath, check_existing=False)
        light = pixels(film)[::-1].copy()
        bpy.data.images.remove(film)
    c.use_denoising = False
    scene.world, scene.camera = world_before, camera_before
    for o in crowd:
        bpy.data.objects.remove(o)
    for o in hidden:
        o.hide_render = False
    bpy.data.meshes.remove(me)
    bpy.data.images.remove(blank)
    return light


def blurred(light, r):
    """Smeared about r pixels each way."""
    for axis in (0, 1, 0, 1):
        pad = [(r + 1, r) if k == axis else (0, 0) for k in range(3)]
        run = np.cumsum(np.pad(light, pad, mode="edge"), axis=axis, dtype=np.float64)
        n = light.shape[axis]
        light = ((np.take(run, range(2 * r + 1, n + 2 * r + 1), axis) - np.take(run, range(n), axis)) / (2 * r + 1)).astype(np.float32)
    return light


def hazed(light):
    """The photograph with the city's air in front of it: the more of it, the more it spreads the lights."""
    air = np.repeat((CLEAR + np.arange(PHOTO) / DENSE)[:, None], PHOTO, axis=1)
    for x, y, w, h, deep in PATCH.values():
        a, b, c, d = (int(round(v * DENSE)) for v in (y - 3, y + h + 3, x - 3, x + w + 3))
        a, c = max(a, 0), max(c, 0)
        # The street that runs away from you starts 250 mm behind you.
        air[a:b, c:d] = deep if deep else -STREET + np.maximum(np.arange(c, min(d, PHOTO)) / PHOTO * 2850 - 250, 0) / 2
    thick = 0.96 * np.clip((air - CLEAR) / (FOG - CLEAR), 0, 1)[:, :, None] ** THICK
    return (light + blurred(light, 7) * 1.5 * thick) * (1 - thick) + np.array(HAZE, np.float32) * thick


class Town:
    """The city as one mesh, every face of it wearing some piece of the photograph. y is how far ahead of you."""

    def __init__(self, seed):
        self.points, self.spots, self.rng = [], [], random.Random(seed)

    def face(self, points, spots):
        """points in mm, spots in mm from the photograph's top left; counter-clockwise from where you look at it."""
        if max(p[2] for p in points) < STREET:
            return
        self.points.append(points)
        self.spots.append(spots)

    def flat(self, points, paint, ahead):
        x = SPOT[paint][0] + SPOT[paint][1] / 2
        self.face(points, [(x, murk(p[2], ahead) - CLEAR) for p in points])

    def sides(self, x):
        """Which flanks of something at x can be seen from a chair in front of the middle."""
        return ([1] if x < 260 else []) + ([-1] if x > -260 else [])

    def storey(self, z, ahead, step=STOREY):
        """The nearest height at which a storey ends."""
        return ahead / 2 - CLEAR - round((-z + ahead / 2 - CLEAR) / step) * step

    def wall(self, a, b, z0, z1, ahead, spot, left=0.0, wide=None):
        """An upright wall from a to b (left to right as you face it). z1: its top, or (left, right)."""
        x, w = SPOT[spot]
        wide = wide or w
        za, zb = z1 if isinstance(z1, tuple) else (z1, z1)
        end = max(z0, ahead / 2 - FOG + 6)  # below that there's only haze
        if end > z0:
            self.flat([(*a, z0), (*b, z0), (*b, end), (*a, end)], "wall", ahead)
        self.face([(*a, end), (*b, end), (*b, zb), (*a, za)],
                  [(x + left, murk(end, ahead) - CLEAR), (x + left + wide, murk(end, ahead) - CLEAR), (x + left + wide, murk(zb, ahead) - CLEAR), (x + left, murk(za, ahead) - CLEAR)])

    def patch(self, points, name, crop=(0, 0, 1, 1)):
        """A piece from the foot of the photograph; crop: from the left, the bottom, to the right, the top."""
        x, y, w, h, _ = PATCH[name]
        a, b, c, d = crop
        self.face(points, [(x + a * w, y + (1 - b) * h), (x + c * w, y + (1 - b) * h), (x + c * w, y + (1 - d) * h), (x + a * w, y + (1 - d) * h)])

    def near(self, z, ahead):
        """Which of a patch's three copies has the right air before it."""
        return min(range(3), key=lambda i: abs(PATCH["face", i][4] - murk(z, ahead)))

    def slab(self, x, y, w, d, z0, z1, ahead, front="trim", side="shade", top="cap"):
        """A plain box: its front, the flanks you see, its top."""
        a, b, c, e = x - w / 2, x + w / 2, y - d / 2, y + d / 2
        self.flat([(a, c, z0), (b, c, z0), (b, c, z1), (a, c, z1)], front, ahead)
        for k in self.sides(x):
            q = [(b, c), (b, e)] if k > 0 else [(a, e), (a, c)]
            self.flat([(*q[0], z0), (*q[1], z0), (*q[1], z1), (*q[0], z1)], side, ahead)
        if top:
            self.flat([(a, c, z1), (b, c, z1), (b, e, z1), (a, e, z1)], top, ahead)

    def cover(self, x, y, w, d, z, ahead):
        """A roof with something on it: one of the pictures with the right air before it. A narrow one gets a part."""
        i = min(max(round((murk(z, ahead) - CLEAR - 60) / 120 + self.rng.uniform(-0.5, 0.5)), 0), 9)
        left, _ = SPOT["roof", self.rng.randrange(2)]
        k = 0
        u, v = min(1, w / d), min(1, d / w)
        if min(u, v) > 0.8:
            u, v, k = 1, 1, self.rng.randrange(4)
        a, b = (self.rng.choice((0, 1 - e)) for e in (u, v))
        spots = [(left + 112 * (a + u * p), 60 + 120 * i - 56 + 112 * (b + v * q)) for p, q in ((0, 1), (1, 1), (1, 0), (0, 0))]
        a, b, c, e = x - w / 2, x + w / 2, y - d / 2, y + d / 2
        self.face([(a, c, z), (b, c, z), (b, e, z), (a, e, z)], spots[k:] + spots[:k])

    def spike(self, x, y, r, z0, z1, ahead, paint="trim", lean=(0, 0)):
        """A mast, a claw: a thin pyramid."""
        tip = (x + lean[0], y + lean[1], z1)
        for p, q, c in (((x - r, y), (x, y - r), paint), ((x, y - r), (x + r, y), "shade" if paint == "trim" else paint)):
            self.flat([(*p, z0), (*q, z0), tip], c, ahead)

    def block(self, x, y, w, d, z0, z1, ahead, look, roof=True):
        """A storeyed piece of a tower, with a ledge round its top."""
        a, b, c, e = x - w / 2, x + w / 2, y - d / 2, y + d / 2
        def crop(wide, whole, pitch):
            if look in ("homes", "braces"):
                return 0.0, whole
            n, most = max(2, round(wide / pitch)), round(whole / pitch)
            n = min(n, most)
            return self.rng.randint(0, most - n) * pitch, n * pitch
        pitch = {"fins": 27.2, "ribbons": 8.5, "swirl": 17.0}.get(look, 1)
        self.wall((a, c), (b, c), z0, z1, ahead, ("front", look), *crop(w, 136, pitch))
        pitch = {"fins": 26.0, "ribbons": 8.0, "swirl": 17.333}.get(look, 1)
        for k in self.sides(x):
            self.wall(*(((b, c), (b, e)) if k > 0 else ((a, e), (a, c))), z0, z1, ahead, ("side", look), *crop(d, 104, pitch))
        self.slab(x, y, w + 7, d + 7, z1 - 8, z1 + 2, ahead, top=None)
        if roof:
            self.cover(x, y, w + 7, d + 7, z1 + 2, ahead)
        else:
            self.flat([(a - 3.5, c - 3.5, z1 + 2), (b + 3.5, c - 3.5, z1 + 2), (b + 3.5, e + 3.5, z1 + 2), (a - 3.5, e + 3.5, z1 + 2)], "shade", ahead)

    def drum(self, x, y, r0, r1, z0, z1, ahead, spot, lid=None):
        """The eight-sided wall of a round piece: r0 at its foot, r1 at its top. spot: a paint, a wall, or a gallery."""
        t = [math.radians(-112.5 + 45 * i) for i in range(-2, 5)]
        for i, (p, q) in enumerate(zip(t, t[1:])):
            if i == 0 and -1 not in self.sides(x) or i == 5 and 1 not in self.sides(x):
                continue
            a, b = (x + r0 * math.cos(p), y + r0 * math.sin(p)), (x + r0 * math.cos(q), y + r0 * math.sin(q))
            c, d = (x + r1 * math.cos(q), y + r1 * math.sin(q)), (x + r1 * math.cos(p), y + r1 * math.sin(p))
            if spot == "gallery":
                self.patch([(*a, z0), (*b, z0), (*c, z1), (*d, z1)], ("gallery", self.near(z0, ahead)), (0.25 * (i % 4), 0, 0.25 * (i % 4) + 0.25, 1))
            elif isinstance(spot, str):
                self.flat([(*a, z0), (*b, z0), (*c, z1), (*d, z1)], spot if 0 < i < 5 or spot != "trim" else "shade", ahead)
            else:
                far = i in (0, 1, 5)
                self.wall(a, b, z0, z1, ahead, ("side" if far else "front", spot[1]), 17.0 * (i % 2) * 3, 51.0)
        if lid:
            t = [math.radians(22.5 + 45 * i) for i in range(8)]
            ring = [(x + r1 * math.cos(p), y + r1 * math.sin(p), z1) for p in t]
            self.flat([ring[0], ring[1], ring[2], ring[3]], lid, ahead)
            self.flat([ring[0], ring[3], ring[4], ring[7]], lid, ahead)
            self.flat([ring[4], ring[5], ring[6], ring[7]], lid, ahead)

    # The five towers, and the crowd

    def spire(self, x, y, w, top):
        a = beyond(x, y - w / 2)
        z1, z2 = self.storey(top - 230, a), self.storey(top - 110, a)
        self.block(x, y, w, w, STREET, z1, a, "fins")
        for k in (-1, 1):
            for e in (-1, 1):
                if e < 0 or k * x < 0:
                    self.slab(x + k * w * 0.48, y + e * w * 0.48, 11, 11, z1 - 160, z1 + 34, a, top="cap")
        self.block(x, y, w * 0.72, w * 0.72, z1, z2, a, "fins", roof=False)
        r, z3 = w * 0.23, z2 + 52
        i = self.near(z3, a)
        self.patch([(x - r, y - r, z2), (x + r, y - r, z2), (x + r, y - r, z3), (x - r, y - r, z3)], ("lantern", i))
        for k in self.sides(x):
            q = [(x + r, y - r), (x + r, y + r)] if k > 0 else [(x - r, y + r), (x - r, y - r)]
            self.patch([(*q[0], z2), (*q[1], z2), (*q[1], z3), (*q[0], z3)], ("lantern", i))
        self.slab(x, y, 2 * r + 7, 2 * r + 7, z3, z3 + 9, a)
        for k in (-1, 1):
            for e in (-1, 1):
                self.spike(x + k * w * 0.33, y + e * w * 0.33, 7, z2 - 14, z3 + 42, a, lean=(-k * w * 0.06, -e * w * 0.06))
        self.slab(x, y, r, r, z3 + 9, z3 + 20, a)
        self.spike(x, y, 4, z3 + 20, top, a, "trim")
        self.slab(x, y, 7, 7, z3 + 27, z3 + 31, a, "magenta", "magenta", "magenta")

    def twins(self, x, y, w, top):
        a, d = beyond(x, y - w / 2), w
        for k, high in ((-1, top), (1, top - 60)):
            high = self.storey(high, a)
            low, wide, cx = high - 34, w * 0.46, x + k * w * 0.27
            l, r, f, b = cx - wide / 2, cx + wide / 2, y - d / 2, y + d / 2
            zl, zr = (low, high) if k < 0 else (high, low)
            self.wall((l, f), (r, f), STREET, (zl, zr), a, ("front", "ribbons"), self.rng.choice((0.0, 34.0, 68.0)), 62.0)
            for e in self.sides(x):
                if e == k or e < 0 and k > 0 or e > 0 and k < 0:
                    q, z = ([(r, f), (r, b)], zr) if e > 0 else ([(l, b), (l, f)], zl)
                    foot = STREET if e == k else self.storey(top - 200, a)
                    self.wall(*q, foot, z, a, ("side", "ribbons"))
            i = self.near(high, a)
            self.patch([(l - 2, f - 3, zl), (r + 2, f - 3, zr), (r + 2, b + 2, zr), (l - 2, b + 2, zl)], ("skylight", i))
            self.flat([(l - 2, f - 3, zl - 7), (r + 2, f - 3, zr - 7), (r + 2, f - 3, zr), (l - 2, f - 3, zl)], "trim", a)
        z = top - 80
        self.flat([(x - w * 0.045, y - d / 2 + 6, STREET), (x + w * 0.045, y - d / 2 + 6, STREET), (x + w * 0.045, y - d / 2 + 6, z), (x - w * 0.045, y - d / 2 + 6, z)], "deep", a)
        self.flat([(x - 2, y - d / 2 + 4, z - 420), (x + 2, y - d / 2 + 4, z - 420), (x + 2, y - d / 2 + 4, z), (x - 2, y - d / 2 + 4, z)], "magenta", a)
        self.slab(x, y, w * 0.18, w * 0.5, z, z + 24, a)
        self.spike(x, y - 8, 3, z + 24, top + 40, a, "magenta")

    def globe(self, x, y, w, top):
        a, r = beyond(x, y - w / 2), w * 0.5
        z = self.storey(top - 118, a)
        self.drum(x, y, r, r, STREET, z, a, ("front", "swirl"))
        for k in (1, 2):
            deck = z - 130 * k
            self.drum(x, y, r * 1.3, r * 1.3, deck - 6, deck, a, "cyan", lid="cap")
        self.drum(x, y, r * 1.05, r * 1.4, z, z + 14, a, "trim")
        self.drum(x, y, r * 1.34, r * 1.34, z + 14, z + 44, a, "gallery")
        self.drum(x, y, r * 1.46, r * 1.46, z + 44, z + 52, a, "trim")
        self.drum(x, y, r * 1.46, r * 1.08, z + 52, z + 59, a, "shade")
        self.drum(x, y, r * 1.08, r * 0.62, z + 59, z + 68, a, "gallery", lid="shade")
        c, g = z + 92, r * 0.62
        for t0, t1, paint in ((-60, -14, "plum"), (-14, 14, "magenta"), (14, 60, "plum")):
            t0, t1 = math.radians(t0), math.radians(t1)
            self.drum(x, y, g * math.cos(t0), g * math.cos(t1), c + g * math.sin(t0), c + g * math.sin(t1), a, paint, lid="plum" if t1 > 0.5 else None)
        n = 14
        for i in range(n):  # the planet's ring, tipped toward you
            p, q = 2 * math.pi * i / n, 2 * math.pi * (i + 1) / n
            tip = lambda f, t: (x + f * math.cos(t), y + f * math.sin(t), c + f * (0.30 * math.sin(t) + 0.16 * math.cos(t)))
            self.flat([tip(g * 1.42, p), tip(g * 1.74, p), tip(g * 1.74, q), tip(g * 1.42, q)], "trim", a)
            self.flat([tip(g * 1.74, p), tip(g * 1.84, p), tip(g * 1.84, q), tip(g * 1.74, q)], "cyan", a)
        self.spike(x, y, 2.5, c + g * 0.8, top + 26, a)

    def capsules(self, x, y, w, top):
        a = beyond(x, y - w / 2)
        neck = self.storey(top - 124, a, 2 * STOREY)
        for k in range(9):
            z, dx, dy = neck - 40 * k, self.rng.uniform(-5, 5), self.rng.uniform(-5, 5)
            f, l, r, b = y - w / 2 + dy, x - w / 2 + dx, x + w / 2 + dx, y + w / 2 + dy
            self.wall((l, f), (r, f), z - 38, z, a, ("front", "homes"))
            for e in self.sides(x):
                self.wall(*(((r, f), (r, b)) if e > 0 else ((l, b), (l, f))), z - 38, z, a, ("side", "homes"))
            self.flat([(l, f, z), (r, f, z), (r, b, z), (l, b, z)], "shade", a)
        self.block(x, y, w * 0.94, w * 0.94, STREET, neck - 360, a, "homes", roof=False)
        hw, hd, z0, z1 = w * 1.12, w * 0.92, neck + 6, neck + 6 + w * 0.92
        i = self.near(z1, a)
        self.slab(x, y, w * 0.8, w * 0.7, neck, z0, a, "deep", "deep")
        self.patch([(x - hw / 2, y - hd / 2, z0), (x + hw / 2, y - hd / 2, z0), (x + hw / 2, y - hd / 2, z1), (x - hw / 2, y - hd / 2, z1)], ("face", i))
        self.slab(x, y + 1, hw, hd - 2, z0, z1, a, "wall", "wall", None)
        self.cover(x, y, hw, hd, z1, a)
        for e in self.sides(x):  # an ear
            q, m = x + e * (hw / 2 + 7), (z0 + z1) / 2
            for r, off, paint in ((w * 0.25, 0, "trim"), (w * 0.15, 0.8, "magenta")):
                ring = [(q + e * off, y + e * r * math.cos(t), m + r * math.sin(t)) for t in (math.radians(22.5 + 45 * j) for j in range(8))]
                self.flat([ring[0], ring[1], ring[2], ring[3]], paint, a)
                self.flat([ring[0], ring[3], ring[4], ring[7]], paint, a)
                self.flat([ring[4], ring[5], ring[6], ring[7]], paint, a)
            t = w * 0.25
            self.flat([(x + e * hw / 2 - 1, y - t, m + t * 0.4), (q, y - t, m + t * 0.4), (q, y - t * 0.4, m + t), (x + e * hw / 2 - 1, y - t * 0.4, m + t)][::1 if e > 0 else -1], "cap", a)
            self.flat([(x + e * hw / 2 - 1, y - t, m - t * 0.4), (q, y - t, m - t * 0.4), (q, y - t, m + t * 0.4), (x + e * hw / 2 - 1, y - t, m + t * 0.4)][::1 if e > 0 else -1], "trim", a)
        self.spike(x - w * 0.28, y, 3, z1, z1 + 52, a)
        self.slab(x - w * 0.28, y, 8, 8, z1 + 46, z1 + 54, a, "magenta", "magenta", "magenta")
        self.tank(x + w * 0.25, y + 6, w * 0.15, z1, a)

    def gate(self, x, y, w, top):
        a = beyond(x, y - w / 2)
        z = self.storey(top - 170, a)
        self.block(x, y, w, w, STREET, z, a, "braces", roof=False)
        for k, high in ((-1, top), (1, top - 40)):
            high = self.storey(high, a)
            self.block(x + k * w * 0.35, y, w * 0.30, w * 0.92, z, high, a, "fins")
            q = x + k * w * 0.185
            self.flat([(q - 1.6, y - w * 0.47, z + 4), (q + 1.6, y - w * 0.47, z + 4), (q + 1.6, y - w * 0.47, high - 8), (q - 1.6, y - w * 0.47, high - 8)], "cyan", a)
            self.spike(x + k * w * 0.35, y, 3, high + 2, high + 34, a, "magenta")
        self.slab(x, y, w * 0.42, w * 0.86, z + 76, z + 100, a)
        self.flat([(x - w * 0.18, y - w * 0.436, z + 84), (x + w * 0.18, y - w * 0.436, z + 84), (x + w * 0.18, y - w * 0.436, z + 91), (x - w * 0.18, y - w * 0.436, z + 91)], "warm", a)

    def tank(self, x, y, r, z, ahead):
        self.drum(x, y, r, r, z, z + r * 1.1, ahead, "plum")
        self.drum(x, y, r * 1.1, 0.5, z + r * 1.1, z + r * 1.7, ahead, "trim")

    def plain(self, x, y, w, d, top):
        """One of the crowd: a block, stepped or not, a pair of slabs or a drum, in one of the five coats."""
        rng, a, look = self.rng, beyond(x, y - d / 2), self.rng.choice(LOOKS)
        z, k = self.storey(top, a), rng.random()
        if k < 0.34:  # two or three steps
            steps = [z - 20 * rng.randint(4, 9)]
            if rng.random() < 0.5:
                steps.insert(0, steps[0] - 20 * rng.randint(5, 9))
            foot = STREET
            for high in steps:
                self.block(x, y, w, d, foot, high, a, look)
                foot, x, y = high, x + rng.uniform(-0.1, 0.1) * w, y + rng.uniform(-0.05, 0.1) * d
                w, d = w * rng.uniform(0.66, 0.76), d * rng.uniform(0.66, 0.76)
            self.block(x, y, w, d, foot, z, a, look)
        elif k < 0.52:  # two slabs, a lit slit between them
            side, low = rng.choice((-1, 1)), z - 20 * rng.randint(3, 8)
            self.block(x + side * w * 0.26, y, w * 0.46, d, STREET, z, a, look)
            self.block(x - side * w * 0.26, y, w * 0.46, d * 0.9, STREET, low, a, rng.choice(LOOKS))
            f = y - d / 2 + 5
            self.flat([(x - 2.4, f, low - 260), (x + 2.4, f, low - 260), (x + 2.4, f, low), (x - 2.4, f, low)], rng.choice(("cyan", "magenta", "warm")), a)
            x, w = x + side * w * 0.26, w * 0.46
        elif k < 0.64:  # a drum
            r = min(w, d) * 0.52
            self.drum(x, y, r, r, STREET, z, a, ("front", rng.choice(("swirl", "ribbons", "fins"))))
            self.drum(x, y, r * 1.1, r * 1.1, z - 6, z + 3, a, "trim")
            self.cover(x, y, r * 1.5, r * 1.5, z + 4, a)
            self.drum(x, y, r * 1.1, r * 1.1, z + 2.9, z + 3, a, "trim", lid="shade")
            w = d = r * 1.3
            z += 3
        else:
            self.block(x, y, w, d, STREET, z, a, look)
        self.top_off(x, y, w, d, z + 2, a)

    def top_off(self, x, y, w, d, z, ahead):
        """What stands on a roof: a hut, a tank, vents, a mast with a light."""
        rng = self.rng
        spots = [(-0.27, 0.24), (0.27, 0.24), (0.29, -0.22), (-0.29, -0.22)]
        rng.shuffle(spots)
        for u, v in spots[:rng.choice((0, 1, 1, 2, 2, 3))]:
            px, py, k = x + u * w, y + v * d, rng.random()
            if k < 0.30:
                self.slab(px, py, w * 0.26, d * 0.24, z, z + rng.uniform(12, 24), ahead)
            elif k < 0.55:
                self.tank(px, py, min(w, d) * 0.12, z, ahead)
            elif k < 0.75:
                high = z + rng.uniform(34, 70)
                self.spike(px, py, 3, z, high, ahead)
                self.slab(px, py, 6, 6, high - 5, high, ahead, "magenta", "magenta", "magenta")
            else:
                for off in (-0.07, 0.07):
                    self.slab(px + off * w, py, w * 0.10, d * 0.16, z, z + 9, ahead)

    def walkway(self, a, b, y, z, ahead):
        """A lit passage from tower to tower, from x = a to b."""
        n = max(1, round((b - a) / 68))
        i = self.near(z, ahead)
        for k in range(n):
            p, q = a + (b - a) * k / n, a + (b - a) * (k + 1) / n
            self.patch([(p, y - 9, z), (q, y - 9, z), (q, y - 9, z + 20), (p, y - 9, z + 20)], ("gallery", i), (0, 0, 0.5, 1))
        self.flat([(a, y - 9, z + 20), (b, y - 9, z + 20), (b, y + 9, z + 20), (a, y + 9, z + 20)], "cap", ahead)


def lay_streets(t):
    """The ground, the two streets the cars fly over, the shops along one of them, lanes between the rows."""
    for y0, y1 in ((-260, 0), (0, 1380), (1380, 2670)):
        t.face([(-1230, y0, STREET), (1230, y0, STREET), (1230, y1, STREET), (-1230, y1, STREET)],
               [(SPOT["alley"][0] + 6, murk(STREET, y) - CLEAR) for y in (y0, y0, y1, y1)])
    x = -1200
    for k in range(5):
        a, b = (0, 1) if k % 2 == 0 else (1, 0)
        t.patch([(x, 440, STREET + 1), (min(x + 560, 1230), 440, STREET + 1), (min(x + 560, 1230), 560, STREET + 1), (x, 560, STREET + 1)], "main", (a, 0, b, 1))
        x += 560
    left, top, long, wide, _ = PATCH["cross"]
    t.face([(-50, -250, STREET + 2), (50, -250, STREET + 2), (50, 2600, STREET + 2), (-50, 2600, STREET + 2)], [(left, top), (left, top + wide), (left + long, top + wide), (left + long, top)])
    for y in LANES:
        u = (y + 250) / 2850 * long
        for i in range(8):
            a, b = (u - 55, u + 55) if i % 2 else (u + 55, u - 55)
            for side in (-1, 1):
                x0, x1 = sorted((side * (50 + 145 * i), side * (50 + 145 * (i + 1))))
                t.face([(x0, y - 21, STREET + 1.5), (x1, y - 21, STREET + 1.5), (x1, y + 21, STREET + 1.5), (x0, y + 21, STREET + 1.5)], [(a, top + wide), (b, top + wide), (b, top), (a, top)])
    for side in (-1, 1):
        # Out to the sides: the ground in pieces, so the haze can thicken along it, and the street that runs away from you once
        # more for the ones that run off to the left and right.
        for a, b in ((1230, 1900), (1900, SIDES)):
            for y0, y1 in ((-260, 0), (0, 1380), (1380, 2670)):
                x0, x1 = sorted((side * a, side * b))
                loop = ((x0, y0), (x1, y0), (x1, y1), (x0, y1))
                t.face([(x, y, STREET) for x, y in loop], [(SPOT["alley"][0] + 6, murk(STREET, beyond(x, y)) - CLEAR) for x, y in loop])
        for y, half, xs in [(500, 60, (1230, SIDES))] + [(y, 21, (1210, SIDES)) for y in LANES]:
            x0, x1 = sorted(side * x for x in xs)
            u, v = (left + (beyond(x, y) + 250) / 2850 * long for x in (x0, x1))
            t.face([(x0, y - half, STREET + 1.5), (x1, y - half, STREET + 1.5), (x1, y + half, STREET + 1.5), (x0, y + half, STREET + 1.5)],
                   [(u, top + wide), (v, top + wide), (v, top), (u, top)])
    for i in range(-1, 7):
        x = -1230 + 410 * i
        if abs(x + 205) > 255:
            t.patch([(x, 572, STREET), (x + 410, 572, STREET), (x + 410, 572, STREET + 62), (x, 572, STREET + 62)], "shops")
    end = FOG - CLEAR - 8
    for a, b in (((-SIDES, 2670), (SIDES, 2670)), ((SIDES, 2670), (SIDES, -260)), ((-SIDES, -260), (-SIDES, 2670))):
        u = SPOT["wall"][0] + 6
        t.face([(*a, STREET), (*b, STREET), (*b, -120), (*a, -120)], [(u, end)] * 4)


# Rows of towers: how far ahead, how deep, widths, gaps, tops, how far out to the sides. The first two behind the wide
# street are the ones you look at.
ROWS = [(-165, 118, (100, 140), (26, 50), (-720, -620), 640), (5, 118, (100, 140), (26, 50), (-710, -580), 680), (175, 118, (100, 140), (26, 50), (-700, -560), 720),
        (355, 118, (100, 140), (26, 50), (-690, -520), 780), (640, 126, (112, 132), (26, 44), (-640, -330), 900), (832, 126, (112, 136), (26, 46), (-640, -300), 980),
        (1026, 130, (110, 150), (26, 50), (-620, -280), 1060), (1236, 140, (120, 165), (28, 54), (-600, -270), 1150), (1462, 150, (130, 180), (28, 58), (-580, -260), 1200),
        (1705, 160, (140, 190), (28, 60), (-540, -250), 1200), (1970, 170, (150, 200), (28, 60), (-500, -245), 1200), (2250, 180, (150, 210), (28, 60), (-460, -240), 1200), (2520, 170, (150, 220), (28, 60), (-420, -235), 1200)]
LANES = (736, 929, 1131, 1349, 1583)


def settle_town(t):
    """Streets, and a tower on every plot. The five you know stand where you look, two of a kind as far apart as can be."""
    lay_streets(t)
    known, ends = {build: [] for build in (t.spire, t.twins, t.globe, t.capsules, t.gate)}, []
    for row, (y, d, widths, gaps, tops, out) in enumerate(ROWS):
        for side in (-1, 1):
            x, before = 58.0, None
            while x < out:
                w, (low, high) = t.rng.uniform(*widths), tops
                top = t.rng.uniform(high - 0.35 * (high - low), high) if t.rng.random() < 0.4 else t.rng.uniform(low, low + 0.45 * (high - low))
                at = side * (x + w / 2)
                if before and 3 < row < 9 and t.rng.random() < 0.45:
                    y0 = y - d / 2
                    a, b = sorted((side * (before[0] - 12), side * (x + 12)))
                    t.walkway(a, b, y, t.storey(min(top, before[1]) - t.rng.uniform(110, 230), y0), y0)
                before = (x + w, top)
                x += w + t.rng.uniform(*gaps)
                if row in (4, 5) and abs(at) < 760 or row == 6 and abs(at) < 420:
                    build = max(known, key=lambda k: min((math.hypot(at - u, y - v) for u, v in known[k]), default=2000 + t.rng.random()) - 60 * len(known[k]))
                    known[build].append((at, y))
                    build(at, y, w * (0.86 if row == 6 else 0.94), top)
                else:
                    t.plain(at, y, w, d, top)
            ends.append((row, side, x))
    # The rest of town, which you see from beside the board: wider spread, and tall enough to be seen from there.
    for row, side, x in ends:
        y, d, widths, gaps, (low, high), _ = ROWS[row]
        while x < SIDES - 180:
            w = t.rng.uniform(*widths) * 1.2
            top = t.rng.uniform(low, high) + (130 if row < 4 else 0)
            build = t.rng.choice(list(known)) if 1 < row < 6 and t.rng.random() < 0.3 else None
            if build:
                build(side * (x + w / 2), y, w * 0.8, top)
            else:
                t.plain(side * (x + w / 2), y, w, d, top)
            x += w + t.rng.uniform(*gaps) * 1.5


def city_below(draft=False):
    """CityBelow.usdz. It takes a draft as long as the real thing: nearly all of that is the photograph."""
    light = photograph(board(random.Random(61)), PHOTO / DENSE, PHOTO, 24 if draft else 96)
    t = Town(62)
    settle_town(t)
    verts, index, faces = [], {}, []
    for points in t.points:
        loop = []
        for q in points:
            q = tuple(round(c * MM, 6) for c in q)
            if q not in index:
                index[q] = len(verts)
                verts.append(q)
            loop.append(index[q])
        faces.append(loop)
    me = bpy.data.meshes.new("CityBelow")
    me.from_pydata(verts, [], faces)
    side = PHOTO / DENSE
    uv = me.uv_layers.new(name="UVMap")
    for p, spots in zip(me.polygons, t.spots):
        for i, (u, v) in zip(p.loop_indices, spots):
            uv.data[i].uv = (u / side, 1 - v / side)
    me.materials.append(printed("CityBelow", develop(hazed(light)[::-1], "CityBelow_body", quality=86)))
    home = collection("CityBelow")
    o = bpy.data.objects.new("CityBelow", me)
    home.objects.link(o)
    print(f"BUILT CityBelow: {model_kit.tris(o)} tris, {len(faces)} faces")
    return home


MODELS = {"ArenaCore": arena_core, "ArenaHeights": arena_heights, "CityBelow": city_below}
