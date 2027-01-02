"""Palmkeep's card art and the enemy's portraits: our own robots, posed, lit and photographed in Cycles.

    blender -b --factory-startup -noaudio --python tools/assets/render_cards.py -- <folder> <card or model>[,<another>] [draft|half|final]

draft writes <folder>/look/<card>.jpg, small and quick. final writes <folder>/out/card-<card>.jpg, 640 x 896 (rendered at
twice that), or, for a model of theirs (Gunbot, Drone ...), portrait-<model>.png, 288 x 288 on nothing. The models come
straight from the scripts that build them, not from the game's files: load() gives them round outlines and real materials,
since a picture gets closer than the game ever does.

Units: a millimetre of a model is K here, so a Trooper stands 1 tall. The camera looks along +Y; robots face it (-Y).
"""
import bmesh
import bpy
import math
import os
import random
import sys
import tempfile
import time

import numpy as np
from mathutils import Matrix, Vector, noise

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import model_kit  # noqa: E402
from model_kit import ACCENT, GOLD, LIGHT, PAINT, PAINTS, Nodes, Shape  # noqa: E402
from rig_kit import Bones, Pose, turned  # noqa: E402

K = 0.02
SIZE = (640, 896)
CYAN, RED = (0.02, 0.62, 0.95), (0.95, 0.03, 0.05)
NIGHT = (0.010, 0.008, 0.028)
GUNMETAL = (0.205, 0.190, 0.215)    # what's white on yours is this on theirs, as in the game (Art.enemyArmour)
FINE_BEVEL = 0.14   # mm, on the edges the game's models leave sharp to save triangles

# What each paint is made of, close up: metal, roughness, clear coat, and how much brighter it is than in the bake.
STUFF = {"hull": (0.0, 0.34, 0.45, 1.08), "grey": (0.65, 0.36, 0.0, 1.35), "dark": (0.35, 0.42, 0.0, 1.0), "steel": (1.0, 0.24, 0.0, 1.5),
         "rubber": (0.0, 0.62, 0.0, 1.0), "copper": (1.0, 0.28, 0.0, 1.7), "hazard": (0.0, 0.34, 0.45, 1.05), "glass": (0.0, 0.035, 1.0, 0.7),
         "stone": (0.0, 0.50, 0.15, 1.05), "blade": (1.0, 0.20, 0.0, 1.2), "edge": (1.0, 0.12, 0.0, 1.1)}


# MARK: Models, fit for a close-up

def finer(solid):
    """Shape.solid, with a hair of a bevel on parts that have none: an edge only looks real if it catches the light."""
    def wrapped(self, verts, faces, paint, bevel=0.5, **kw):
        return solid(self, verts, faces, paint, bevel=bevel if bevel > 0 else FINE_BEVEL, **kw)
    return wrapped


Shape.solid = finer(Shape.solid)


def corner_normals(shape):
    """{(face, corner): normal}, big faces counting for more, kept apart by sharp edges (the same edges as in finish())."""
    bm = shape.bm
    for e in bm.edges:
        worn = any(f[shape.wear] for f in e.link_faces)
        curved = all(f[shape.curved] for f in e.link_faces)
        e.smooth = e.is_manifold and (worn or math.degrees(e.calc_face_angle(0)) < (52 if curved else 5))
    size = {f.index: max(f.calc_area(), 1e-9) for f in bm.faces}
    out = {}
    for v in bm.verts:
        left = {l.face.index: l for l in v.link_loops}
        while left:
            _, first = left.popitem()
            fan, todo, n = [], [first], Vector()
            while todo:
                l = todo.pop()
                fan.append(l.face.index)
                n += l.face.normal * size[l.face.index]
                for e in (l.edge, l.link_loop_prev.edge):
                    if e.smooth:
                        for g in e.link_faces:
                            if g.index in left:
                                todo.append(left.pop(g.index))
            n = n.normalized() if n.length > 1e-12 else first.face.normal.copy()
            for f in fan:
                out[f, v.index] = n
    return out


def refine(shape, cuts=4):
    """The Shape as (points, normals, polygons, the face each came from). Curved faces are split `cuts` ways and pushed out to
    where their corner normals say the true surface is; both sides of an edge get the same points, so nothing gapes."""
    bm = shape.bm
    bm.normal_update()
    for seq in (bm.verts, bm.edges, bm.faces):
        seq.index_update()
        seq.ensure_lookup_table()
    normal = corner_normals(shape)
    co = np.array([v.co[:] for v in bm.verts])
    ends = np.array([[v.index for v in e.verts] for e in bm.edges])
    pair = np.zeros((len(ends), 2, 2, 3))
    for e in bm.edges:
        a, b = e.verts
        for i, f in enumerate(list(e.link_faces)[:1 if e.smooth else 2]):
            pair[e.index, i] = normal[f.index, a.index][:], normal[f.index, b.index][:]
    t = np.linspace(0, 1, cuts + 1)

    def strength(na, nb):
        """How far toward the tangent planes to go for the edge to come out as an arc."""
        half = np.arccos(np.clip((na * nb).sum(-1), -1, 1)) / 2
        return np.minimum(np.where(half < 0.02, 0.5, np.tan(half / 2) / np.maximum(np.sin(half) * np.cos(half), 1e-6)), 0.95)

    def toward(p, corner, n):
        return n * ((corner - p) * n).sum(-1, keepdims=True)

    a, b = co[ends[:, 0]][:, None], co[ends[:, 1]][:, None]
    line = a + (b - a) * t[None, :, None]
    bulge = np.zeros_like(line)
    for i in (0, 1):
        na, nb = pair[:, i, 0][:, None], pair[:, i, 1][:, None]
        bulge += strength(pair[:, i, 0], pair[:, i, 1])[:, None, None] * ((1 - t)[None, :, None] * toward(line, a, na) + t[None, :, None] * toward(line, b, nb))
    rim = line + bulge                                # (edge, step, xyz), from its first vertex to its second
    far = np.linalg.norm(bulge, axis=2).max(1)

    points, normals, polys, source = [], [], [], []
    base = 0

    def emit(p, n, faces, face):
        nonlocal base
        points.append(p.reshape(-1, 3))
        normals.append(n.reshape(-1, 3))
        polys.extend(tuple(base + i for i in f) for f in faces)
        source.extend([face] * len(faces))
        base += len(points[-1])

    groups = {3: [], 4: []}
    for f in bm.faces:
        loops = list(f.loops)
        v = [l.vert.index for l in loops]
        e = [l.edge.index for l in loops]
        n = np.array([normal[f.index, i][:] for i in v])
        if max(far[i] for i in e) < 0.004 and (n @ n[0]).min() > 0.9995:
            emit(co[v], n, [tuple(range(len(v)))], f.index)
        elif len(v) in groups:
            groups[len(v)].append((f.index, v, e, [ends[i, 0] != k for i, k in zip(e, v)], n))
        else:  # many corners: it stays one flat piece, its outline follows its neighbours
            spots, tilt = [], []
            for i, (k, edge) in enumerate(zip(v, e)):
                along = rim[edge] if ends[edge, 0] == k else rim[edge][::-1]
                steps = range(cuts) if far[edge] >= 0.004 else (0,)
                spots += [along[s] for s in steps]
                tilt += [n[i] + (n[(i + 1) % len(v)] - n[i]) * s / cuts for s in steps]
            emit(np.array(spots), np.array(tilt), [tuple(range(len(spots)))], f.index)

    def gather(rows):
        index = [r[0] for r in rows]
        v, e, flip, n = (np.array([r[i] for r in rows]) for i in (1, 2, 3, 4))
        edge = rim[e]
        edge[flip] = edge[flip][:, ::-1]
        return index, co[v], n, edge                  # edge[:, i] runs from corner i to corner i + 1

    def flat_plus(p, n, w, k):
        """Points at weights w (..., corners) of each face, and how far its own normals push them."""
        flat = np.einsum("...c,qcx->q...x", w, p)
        push = np.zeros_like(flat)
        shape_ = (len(p),) + (1,) * (flat.ndim - 2) + (3,)
        for c in range(p.shape[1]):
            push += w[None, ..., c, None] * toward(flat, p[:, c].reshape(shape_), n[:, c].reshape(shape_))
        return flat + push * k.reshape((len(p),) + (1,) * (flat.ndim - 1))

    if groups[4]:
        index, p, n, edge = gather(groups[4])
        k = np.mean([strength(n[:, i], n[:, (i + 1) % 4]) for i in range(4)], axis=0)
        u, v = np.meshgrid(t, t)                      # [v][u]
        w = np.stack([(1 - u) * (1 - v), u * (1 - v), u * v, (1 - u) * v], -1)
        s = flat_plus(p, n, w, k)
        extra = [edge[:, 0] - s[:, 0, :], edge[:, 1] - s[:, :, -1], edge[:, 2][:, ::-1] - s[:, -1, :], edge[:, 3][:, ::-1] - s[:, :, 0]]
        s = s + (1 - v)[None, ..., None] * extra[0][:, None] + u[None, ..., None] * extra[1][:, :, None] \
            + v[None, ..., None] * extra[2][:, None] + (1 - u)[None, ..., None] * extra[3][:, :, None]
        tilt = np.einsum("...c,qcx->q...x", w, n)
        m = cuts + 1
        cells = [(j * m + i, j * m + i + 1, (j + 1) * m + i + 1, (j + 1) * m + i) for j in range(cuts) for i in range(cuts)]
        for q, face in enumerate(index):
            emit(s[q], tilt[q], cells, face)
    if groups[3]:
        index, p, n, edge = gather(groups[3])
        k = np.mean([strength(n[:, i], n[:, (i + 1) % 3]) for i in range(3)], axis=0)
        grid = [(i, j) for j in range(cuts + 1) for i in range(cuts + 1 - j)]
        spot = {ij: q for q, ij in enumerate(grid)}
        w = np.array([(1 - (i + j) / cuts, i / cuts, j / cuts) for i, j in grid])
        s = flat_plus(p, n, w, k)
        own = [[spot[q, 0] for q in range(cuts + 1)], [spot[cuts - q, q] for q in range(cuts + 1)], [spot[0, cuts - q] for q in range(cuts + 1)]]
        for c in range(3):
            extra = edge[:, c] - flat_plus(p, n, w[own[c]], k)
            x, y = w[:, c], w[:, (c + 1) % 3]
            along = np.where(x + y > 1e-9, y / np.maximum(x + y, 1e-9), 0) * cuts
            low = np.minimum(along.astype(int), cuts - 1)
            part = (along - low)[None, :, None]
            s = s + (x + y)[None, :, None] * (extra[:, low] * (1 - part) + extra[:, low + 1] * part)
        tilt = np.einsum("...c,qcx->q...x", w, n)
        cells = [(spot[i, j], spot[i + 1, j], spot[i, j + 1]) for i, j in grid if i + j < cuts]
        cells += [(spot[i + 1, j], spot[i + 1, j + 1], spot[i, j + 1]) for i, j in grid if i + j < cuts - 1]
        for q, face in enumerate(index):
            emit(s[q], tilt[q], cells, face)
    points, normals = np.vstack(points), np.vstack(normals)
    normals /= np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-9)
    return points, normals, polys, source


NEON = ("cyan", "magenta", "warm")      # own_city's glowing paints


def slot_of(paint):
    """Which of a model's materials a face gets: 0 the painted body, then accent, light, gold and the city's neon."""
    if paint >= ACCENT:
        return {ACCENT: 1, LIGHT: 2, GOLD: 3}[paint]
    return 4 + NEON.index(PAINTS[paint]) if PAINTS[paint] in NEON else 0


def dressed(me, paints, shades, wears):
    """Writes on a mesh's faces what the body material reads: colour, what it's made of, how worn."""
    tint, look, chip = [], [], []
    for paint, shade, wear in zip(paints, shades, wears):
        name = PAINTS[paint] if paint < ACCENT else "hull"
        rgb, edge = PAINT[name]
        metal, rough, coat, k = STUFF.get(name, (0.15, 0.5, 0.0, 1.0))
        tint += [*(min(c * k * shade, 0.92) for c in rgb), 1.0]
        look += [metal, rough, coat]
        chip.append(wear * edge)
    me.attributes.new("tint", "FLOAT_COLOR", "FACE").data.foreach_set("color", tint)
    me.attributes.new("stuff", "FLOAT_VECTOR", "FACE").data.foreach_set("vector", look)
    me.attributes.new("chip", "FLOAT", "FACE").data.foreach_set("value", chip)
    me.polygons.foreach_set("material_index", [slot_of(p) for p in paints])


MODELS = {}


def scripts():
    import own_city
    import own_models
    import own_play
    import own_props
    import robots_architect
    import robots_foreman
    import robots_heavy
    import robots_squad
    import robots_swarm
    robots = {k: v for m in (robots_swarm, robots_squad, robots_heavy, robots_foreman, robots_architect) for k, v in m.ROBOTS.items()}
    return robots, {**own_models.MODELS, **own_props.MODELS, **own_city.MODELS, **own_play.MODELS}


def load(name, cuts=4):
    """A model's parts as meshes in its own space (mm, at rest), its bones and its clips, straight from its script."""
    if name in MODELS:
        return MODELS[name]
    start = time.time()
    robots, things = scripts()
    if name in robots:
        shape, parents, clips, _ = robots[name]()
        bones = Bones(shape, parents)
        clips = clips(bones) if callable(clips) else clips
    else:
        shape, bones, clips = things[name]()[0], None, None
    bm = shape.bm
    bm.faces.ensure_lookup_table()
    points, normals, polys, source = refine(shape, cuts)
    faces = [(f[shape.node], f[shape.paint], f[shape.shade], f[shape.wear]) for f in bm.faces]
    parts = {}
    for k, spec in enumerate(shape.nodes):
        mine = [i for i, f in enumerate(source) if faces[f][0] == k]
        if not mine:
            continue
        used, where = np.unique([v for i in mine for v in polys[i]], return_inverse=True)
        where, at, own = where.tolist(), 0, []
        for i in mine:
            own.append(where[at:at + len(polys[i])])
            at += len(polys[i])
        title = spec[0] if spec else "root"
        me = bpy.data.meshes.new(f"{name}-{title}")
        me.from_pydata(points[used].tolist(), [], own)
        me.polygons.foreach_set("use_smooth", [True] * len(own))
        dressed(me, *zip(*[faces[source[i]][1:] for i in mine]))
        me.normals_split_custom_set_from_vertices(normals[used].tolist())
        me.update()
        parts[title] = me
    low = points.min(0), points.max(0)
    bm.free()
    print(f"LOADED {name}: {len(polys)} faces, {len(parts)} parts, {np.round(low[0]).tolist()} to {np.round(low[1]).tolist()} mm, {time.time() - start:.1f} s")
    MODELS[name] = parts, bones, clips, low
    return MODELS[name]


# MARK: The air: what is behind everything, and what far things fade into

class Air:
    """The picture's backdrop, painted in screen space (0-1 from the bottom left). stops: [(height, colour)] of a gradient.
    glows: [(x, y, across, up, colour[, how ragged])], soft lights in the haze. Things farther off than `start` fade into it.
    fill, light: the dim sky that lights the set; sheen: how much more of it bare metal sees."""

    def __init__(self, stops=((0, NIGHT), (1, NIGHT)), glows=(), density=0.0, start=4.0, fill=(0.20, 0.20, 0.42), light=0.10, seed=0.0, sheen=0.0):
        self.stops, self.glows, self.density, self.start = stops, glows, density, start
        self.fill, self.light, self.seed, self.sheen = fill, light, seed, sheen

    def colour(self, s):
        at = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Window")}, out=0).node.outputs
        x, y = at[0], at[1]
        out = tuple(self.stops[0][1])
        for (h0, _), (h1, c) in zip(self.stops, self.stops[1:]):
            out = s.mix(s.span(y, h0, h1), out, tuple(c))
        if self.glows:
            wide = s.add("CombineXYZ", {0: s.math("MULTIPLY", x, SIZE[0] / SIZE[1]), 1: y, 2: self.seed})
            cloud = s.add("TexNoise", {"Vector": wide, "Scale": 3.4, "Detail": 6.0, "Roughness": 0.58, "Distortion": 0.5}, noise_dimensions="3D")
        for gx, gy, across, up, c, *ragged in self.glows:
            dx = s.math("DIVIDE", s.math("SUBTRACT", x, gx), across)
            dy = s.math("DIVIDE", s.math("SUBTRACT", y, gy), up)
            d = s.math("ADD", s.math("MULTIPLY", dx, dx), s.math("MULTIPLY", dy, dy))
            f = s.math("EXPONENT", s.math("MULTIPLY", s.math("POWER", d, 0.72), -1.0))
            if ragged:
                f = s.math("MULTIPLY", f, s.span(cloud, 0.5 - 0.42 * ragged[0], 0.5 + 0.24, 1 - ragged[0], 1.0 + 0.5 * ragged[0]))
            out = s.mix(1.0, out, s.mix(1.0, tuple(c), s.add("CombineXYZ", {0: f, 1: f, 2: f}), "MULTIPLY"), "ADD")
        return out

    def world(self):
        w = bpy.data.worlds.new("Air")
        bpy.context.scene.world = w
        w.use_nodes = True
        t = w.node_tree
        t.nodes.clear()
        s = Nodes(t)
        seen = s.add("LightPath", out="Is Camera Ray")
        up = s.add("SeparateXYZ", {0: s.add("TexCoord", out="Generated")}, out=2)
        dark = tuple(c * 0.12 for c in self.fill)
        bright = s.math("ADD", self.light, s.math("MULTIPLY", s.add("LightPath", out="Is Glossy Ray"), self.sheen))
        lit = s.add("Background", {"Color": s.mix(s.span(up, -0.3, 0.9), dark, self.fill), "Strength": bright})
        out = t.nodes.new("ShaderNodeOutputWorld")
        t.links.new(s.add("MixShader", {0: seen, 1: lit, 2: s.add("Background", {"Color": self.colour(s), "Strength": 1.0})}), out.inputs[0])

    def over(self, s, shader):
        """A surface with the air between it and the camera."""
        if self.density <= 0:
            return shader
        far = s.math("SUBTRACT", s.add("CameraData", out="View Distance"), self.start)
        clear = s.math("EXPONENT", s.math("MULTIPLY", s.math("MAXIMUM", far, 0.0), -self.density))
        fog = s.math("MULTIPLY", s.math("SUBTRACT", 1.0, clear), s.add("LightPath", out="Is Camera Ray"))
        return s.add("MixShader", {0: fog, 1: shader, 2: s.add("Emission", {"Color": self.colour(s), "Strength": 1.0})})


AIR = Air()


# MARK: Materials

def material(name, build, volume=False):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    t = m.node_tree
    t.nodes.clear()
    s = Nodes(t)
    out = t.nodes.new("ShaderNodeOutputMaterial")
    shader = build(s)
    t.links.new(shader, out.inputs[1 if volume else 0])
    return m


def grown(rgb, k):
    return tuple(c * k for c in rgb)


def taken(s, level):
    """How much of a hacked robot is over to the other side here: all of it above that height, one ragged block at a time."""
    cell = s.add("VectorMath", {0: s.add("NewGeometry", out="Position"), 1: (0.05, 0.05, 0.05)}, operation="SNAP")
    stray = s.math("MULTIPLY", s.math("SUBTRACT", s.add("TexWhiteNoise", {"Vector": cell}, out="Value"), 0.5), 0.30)
    return s.span(s.math("ADD", s.add("SeparateXYZ", {0: cell}, out=2), stray), level - 0.01, level + 0.01)


def body(size=1.0, dim=1.0, wet=0.0, grain=1.0, wear=1.0, armour=None, hacked=None):
    """Painted armour, bare metal, black glass: whatever the face says it is. Worn bright along its edges, dirt in its corners.
    grain: how much finer its marks are (what's huge has small ones); wear: how much of its edges is bare; armour: a metal it's
    all plated in, but for what has been hacked."""
    def build(s):
        at = s.add("VectorMath", {0: s.add("TexCoord", out="Object"), 3: 0.001}, operation="SCALE")   # model space, metres: the bake's own
        paint = s.add("Attribute", attribute_name="tint")
        stuff = s.add("SeparateXYZ", {0: s.add("Attribute", attribute_name="stuff", out="Vector")}, out=0).node.outputs
        metal = stuff[0]
        if armour:
            theirs = s.math("SUBTRACT", 1.0, taken(s, hacked[0])) if hacked else 1.0
            paint = s.mix(theirs, paint, s.mix(1.0, paint, armour, "MULTIPLY"))
            metal = s.math("MAXIMUM", metal, s.math("MULTIPLY", theirs, 0.55))
        chip = s.add("Attribute", attribute_name="chip", out="Fac")
        near = s.add("AmbientOcclusion", {"Distance": 5.0 * K * size}, out="AO", samples=4)
        mottle, fine = s.noise(at, 110 * grain, 4), s.noise(at, 700 * grain, 4)
        drips = s.noise(at, 330 * grain, 3, stretch=(1.0, 1.0, 0.16))
        col = s.mix(s.math("MULTIPLY", s.span(mottle, 0.42, 0.72), 0.16), paint, s.mix(1.0, paint, (0.62, 0.62, 0.68), "MULTIPLY"))
        dirt = s.math("MULTIPLY", s.span(near, 0.80, 0.25), s.span(drips, 0.30, 0.62), clamp=True)
        col = s.mix(s.math("MULTIPLY", dirt, 0.75), col, s.mix(1.0, col, (0.25, 0.23, 0.24), "MULTIPLY"))
        worn = s.math("MULTIPLY", s.math("MULTIPLY", chip, wear), s.span(s.noise(at, 480 * grain, 4), 0.42, 0.60), clamp=True)
        col = s.mix(s.math("MULTIPLY", worn, 0.75), col, (0.74, 0.75, 0.77))
        if dim != 1.0:
            col = s.mix(1.0, col, (dim, dim, dim), "MULTIPLY")
        rough = s.math("ADD", stuff[1], s.math("MULTIPLY", s.math("SUBTRACT", fine, 0.5), 0.22))
        rough = s.math("ADD", rough, s.math("MULTIPLY", dirt, 0.25), clamp=True)
        if wet:
            rough = s.math("MULTIPLY", rough, 1 - 0.6 * wet)
        shiny = s.math("ADD", stuff[2], wet, clamp=True)
        return AIR.over(s, s.add("BsdfPrincipled", {"Base Color": col, "Metallic": s.math("MAXIMUM", metal, s.math("MULTIPLY", worn, 0.8)), "Roughness": rough,
                                                     "Coat Weight": shiny, "Coat Roughness": 0.09}))
    return material("Body", build)


def glowing(name, base, glow, strength, rough=0.3, hacked=None):
    """Lit paint. hacked: (height, colour): what's above that height has gone over to the other side (taken)."""
    def build(s):
        paint, light = (*base, 1), (*glow, 1)
        if hacked:
            level, other = hacked
            over = taken(s, level)
            paint, light = s.mix(over, base, grown(other, 0.62)), s.mix(over, glow, other)
        return AIR.over(s, s.add("BsdfPrincipled", {"Base Color": paint, "Roughness": rough, "Coat Weight": 0.5, "Coat Roughness": 0.08,
                                                     "Emission Color": light, "Emission Strength": strength}))
    return material(name, build)


def emitter(name, rgb, strength):
    return material(name, lambda s: AIR.over(s, s.add("Emission", {"Color": (*rgb, 1), "Strength": strength})))


def wardrobe(side=CYAN, size=1.0, dim=1.0, glow=1.0, wet=0.0, neon=1.0, hacked=None, grain=1.0, wear=1.0, armour=None):
    """A model's materials, in slot_of's order."""
    return [body(size, dim, wet, grain, wear, armour, hacked), glowing("Accent", grown(side, 0.62), side, 0.55 * glow, hacked=hacked),
            glowing("Light", (0.01, 0.01, 0.01), tuple(min(1.0, c * 1.05 + 0.04) for c in side), 7.0 * glow, hacked=hacked),
            glowing("Gold", (0.6, 0.3, 0.05), (1.0, 0.55, 0.10), 3.0 * glow)] \
        + [emitter("Neon" + n, rgb, 2.6 * neon) for n, rgb in zip(NEON, ((0.08, 0.62, 0.90), (0.90, 0.09, 0.58), (1.0, 0.60, 0.24)))]


# MARK: Actors

def link(name, me, matrix=None):
    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    if matrix is not None:
        o.matrix_world = matrix
    return o


def nudge(p, bone, pitch=0.0, roll=0.0, yaw=0.0, move=(0, 0, 0)):
    """On a solved pose: turns a bone, and all that hangs from it, about where its joint is now, on the model's axes."""
    here = p.world(bone)
    joint = here @ p.bones.pivot[bone]
    up = p.world(p.bones.parent[bone]) if bone != "root" else Matrix.Identity(4)
    p.fixed[bone] = up.inverted() @ Matrix.Translation(joint + Vector(move)) @ turned(pitch, roll, yaw) @ Matrix.Translation(-joint) @ here


def gaze(p, bone, target, k=1.0, front=(0, -1, 0)):
    """On a solved pose: turns a bone so its front looks at a point (model space), k of the way."""
    here = p.world(bone)
    joint = here @ p.bones.pivot[bone]
    q = (here.to_3x3() @ Vector(front)).rotation_difference(Vector(target) - joint)
    axis, angle = q.to_axis_angle()
    up = p.world(p.bones.parent[bone]) if bone != "root" else Matrix.Identity(4)
    p.fixed[bone] = up.inverted() @ Matrix.Translation(joint) @ Matrix.Rotation(angle * k, 4, axis) @ Matrix.Translation(-joint) @ here


def swell(p, bone, k):
    """On a solved pose: a bone, and what hangs from it, this much bigger."""
    here, joint = p.local(bone), Matrix.Translation(p.bones.pivot[bone])
    p.fixed[bone] = here @ joint @ Matrix.Scale(k, 4) @ joint.inverted()


class Actor:
    """A model on the set. clip and t: the moment of it to start from; push(p, actor): what this picture asks for on top, on
    the solved pose. pivot: the point (model space, mm) that goes to `at` and that it is tipped about. skip: bones left out."""

    def __init__(self, name, at=(0, 0, 0), yaw=0.0, pitch=0.0, roll=0.0, size=1.0, clip=None, t=0.0, push=None, pivot=(0, 0, 0), cuts=4, skip=(), look=None, floor=None, **dress):
        parts, bones, clips, box = load(name, cuts)
        self.name, self.size, self.box, self.clips = name, size, box, clips
        self.matrix = Matrix.Translation(at) @ turned(pitch, roll, yaw) @ Matrix.Scale(K * size, 4) @ Matrix.Translation(-Vector(pivot))
        self.pose = None
        if bones:
            self.pose = Pose(bones)
            if clip:
                clips[clip][1](self.pose, t)
            self.pose.solve()
            if push:
                push(self.pose, self)
        if dress.get("side") == RED and name not in ("EnemyTower", "ShipEnemy"):     # (Those are black as they come.)
            dress.setdefault("armour", GUNMETAL)
        dress = look or wardrobe(size=size, **dress)
        self.objects = {}
        for title, me in parts.items():
            if title in skip:
                continue
            me = me.copy()
            for m in dress:
                me.materials.append(m)
            bone = self.pose.world(title) if self.pose else Matrix.Identity(4)
            self.objects[title] = link(f"{name}.{title}", me, self.matrix @ bone)
        if floor is not None:   # its lowest point goes there, whatever the pose did
            drop = Matrix.Translation((0, 0, floor - self.points()[:, 2].min()))
            self.matrix = drop @ self.matrix
            for o in self.objects.values():
                o.matrix_world = drop @ o.matrix_world

    def points(self, only=None, every=1):
        """Its corners in the picture's space, all of them or those of some bones."""
        out = []
        for title, o in self.objects.items():
            if only is None or title in only:
                co = np.empty(len(o.data.vertices) * 3, dtype=np.float64)
                o.data.vertices.foreach_get("co", co)
                m = np.array(o.matrix_world)
                out.append(co.reshape(-1, 3)[::every] @ m[:3, :3].T + m[:3, 3])
        return np.vstack(out)

    def moment(self, clip, t):
        """Another moment of its own, solved."""
        p = Pose(self.pose.bones)
        self.clips[clip][1](p, t)
        p.solve()
        return p

    def borrow(self, clip, t, *bones):
        """Before it's built (from push): these bones as they are at another moment, measured from what they hang from."""
        other = self.moment(clip, t)
        for b in bones:
            self.pose.fixed[b] = other.local(b)

    def carried(self, bone, clip, t, point):
        """Where a point that was at `point` in that moment, and moves with this bone, is in the picture."""
        return self.spot(bone, self.moment(clip, t).world(bone).inverted() @ Vector(point))

    def inside(self, point):
        """A point of the picture, in this model's own space."""
        return self.matrix.inverted() @ Vector(point)

    def spot(self, bone, point=None):
        """Where a point of a bone (rest space, mm; its joint if none) is in the picture."""
        if self.pose:
            return self.matrix @ (self.pose.world(bone) @ Vector(self.pose.bones.pivot[bone] if point is None else point))
        return self.matrix @ Vector(point or (0, 0, 0))

    def way(self, bone, direction):
        """A direction of a bone at rest, in the picture."""
        m = self.matrix @ (self.pose.world(bone) if self.pose else Matrix.Identity(4))
        return (m.to_3x3() @ Vector(direction)).normalized()

    def spin(self, bone, axis, degrees):
        """The bone turns this far while the shutter is open."""
        o = self.objects[bone]
        scene = bpy.context.scene
        scene.render.use_motion_blur, scene.render.motion_blur_shutter = True, 1.0
        still, joint = o.matrix_world.copy(), self.spot(bone)
        axis = self.way(bone, axis)
        o.rotation_mode = "QUATERNION"
        for frame, k in ((0, -1), (1, 0), (2, 1)):
            o.matrix_world = Matrix.Translation(joint) @ Matrix.Rotation(math.radians(degrees * k), 4, axis) @ Matrix.Translation(-joint) @ still
            o.keyframe_insert("rotation_quaternion", frame=frame)
            o.keyframe_insert("location", frame=frame)
        scene.frame_set(1)


# MARK: Light and lens

STUDIO = []     # lamps that would show in the floor, so it isn't lit by them


def lamp(at, aim, size, power, colour=(1, 1, 1), tall=None, spread=180.0, haze=False, floor=True):
    """A soft light at `at`, facing `aim`. haze: whether it also lights the air. floor: whether it lights the ground."""
    data = bpy.data.lights.new("Lamp", "AREA")
    data.shape, data.size, data.size_y = "ELLIPSE" if haze else "RECTANGLE", size, tall or size
    data.energy, data.color, data.spread = power, colour, math.radians(spread)
    o = bpy.data.objects.new("Lamp", data)
    bpy.context.scene.collection.objects.link(o)
    o.location = at
    o.rotation_euler = (Vector(aim) - Vector(at)).to_track_quat("-Z", "Y").to_euler()
    o.visible_camera, o.visible_volume_scatter = False, haze
    if not floor:
        STUDIO.append(o)
    return o


def glint(at, power, colour, radius=0.05, haze=True, floor=True):
    """A light with no direction: a flash, a fire."""
    data = bpy.data.lights.new("Point", "POINT")
    data.energy, data.color, data.shadow_soft_size = power, colour, radius
    o = bpy.data.objects.new("Point", data)
    bpy.context.scene.collection.objects.link(o)
    o.location, o.visible_camera, o.visible_volume_scatter = at, False, haze
    if not floor:
        STUDIO.append(o)
    return o


def studio(at, reach, key=1.0, rim=1.0, side=CYAN, low=1.0, under=(0.45, 0.22, 0.90), warm=(1.0, 0.94, 0.87), left=0.5):
    """The same four lamps for every subject: a big soft key high on the left, hard rims of its colour from behind (the right one
    stronger), and a breath of the place's own colour from below. reach: how far off they stand."""
    def put(way, size, tall, k, colour):
        lamp(Vector(at) + Vector(way).normalized() * reach, at, size * reach, k * reach * reach, colour, tall * reach, floor=False)
    put((-0.80, -0.92, 0.85), 0.42, 0.42, 9.0 * key, warm)
    put((1.0, 0.60, 0.42), 0.10, 0.75, 60.0 * rim, side)
    put((-1.0, 0.72, 0.50), 0.08, 0.65, 60.0 * rim * left, side)
    put((0.60, -0.85, -0.40), 0.40, 0.40, 1.1 * low, under)


def finish_lamps():
    """Keeps the studio's lamps off the floor."""
    floor = [o for o in bpy.data.objects if o.name.startswith("Deck")]
    if floor and STUDIO:
        dark = bpy.data.collections.new("Not the floor")
        for o in floor:
            dark.objects.link(o)
        for member in dark.collection_objects:
            member.light_linking.link_state = "EXCLUDE"
        for o in STUDIO:
            o.light_linking.receiver_collection = dark


class Lens:
    """The camera, and the sums between the set and the picture, whose x and y run from 0 to 1 from its bottom left."""

    def __init__(self, eye, aim, mm=45.0, tilt=0.0, wide=SIZE[0] / SIZE[1]):
        self.eye, self.wide = Vector(eye), wide
        self.data = d = bpy.data.cameras.new("Camera")
        o = bpy.data.objects.new("Camera", d)
        bpy.context.scene.collection.objects.link(o)
        bpy.context.scene.camera = o
        d.sensor_fit, d.sensor_height, d.lens, d.clip_start, d.clip_end = "VERTICAL", 36.0, mm, 0.02, 400.0
        self.turn = (Vector(aim) - self.eye).to_track_quat("-Z", "Y").to_matrix() @ Matrix.Rotation(math.radians(tilt), 3, "Z")
        o.matrix_world = Matrix.Translation(self.eye) @ self.turn.to_4x4()

    def seen(self, points):
        """Points as slopes from the lens: right, up, and how far ahead they are."""
        p = (np.atleast_2d(np.array(points, dtype=np.float64)) - np.array(self.eye)) @ np.array(self.turn)
        p = p[p[:, 2] < -0.02]
        return p[:, 0] / -p[:, 2], p[:, 1] / -p[:, 2], -p[:, 2]

    def at(self, point):
        u, v, _ = self.seen(point)
        f = self.data.lens / 36
        return 0.5 + (f * u[0] - self.data.shift_x) / self.wide, 0.5 + f * v[0] - self.data.shift_y

    def frame(self, actors, low, high, middle=None, only=None):
        """Zooms and slides the picture, never the camera, until they reach from low to high in it, centred at middle."""
        u, v, _ = self.seen(np.vstack([a.points(only, 3) for a in actors]))
        f = (high - low) / (v.max() - v.min())
        self.data.lens, self.data.shift_y = 36 * f, 0.5 + f * v.min() - low
        if middle is not None:
            self.data.shift_x = f * (u.max() + u.min()) / 2 - (middle - 0.5) * self.wide
        left, right = (0.5 + (f * q - self.data.shift_x) / self.wide for q in (u.min(), u.max()))
        print(f"FRAMED {self.data.lens:.0f} mm, shift {self.data.shift_x:.2f} {self.data.shift_y:.2f}, from {left:.2f} to {right:.2f} across")
        return self

    def point(self, x, y, far):
        """The place `far` ahead of the camera that shows at x, y."""
        f = self.data.lens / 36
        return self.eye + self.turn @ Vector((((x - 0.5) * self.wide + self.data.shift_x) / f * far, (y - 0.5 + self.data.shift_y) / f * far, -far))

    def put(self, point, x=None, y=None):
        """Slides the picture until that point shows at x, y."""
        now = self.at(point)
        if x is not None:
            self.data.shift_x += (now[0] - x) * self.wide
        if y is not None:
            self.data.shift_y += now[1] - y
        return self

    def ground(self, x, far, z=0.0):
        """The spot on the floor `far` ahead that shows at x across."""
        a, b = self.point(x, 0.0, far), self.point(x, 1.0, far)
        return a.lerp(b, (z - a.z) / (b.z - a.z))

    def focus(self, point, stop=0.6):
        """Sharp there; stop: the f-number, small is shallow."""
        d = self.data.dof
        d.use_dof, d.aperture_fstop, d.aperture_blades = True, stop, 0
        d.focus_distance = max(0.05, (Vector(point) - self.eye).dot(self.turn @ Vector((0, 0, -1))))
        return self


def haze(density=0.03, colour=(0.75, 0.82, 1.0), forward=0.35, low=(-14, -9, -0.5), high=(14, 26, 14)):
    """Air you can see light in, in a box."""
    me = bpy.data.meshes.new("Haze")
    (x0, y0, z0), (x1, y1, z1) = low, high
    me.from_pydata([(x, y, z) for x in (x0, x1) for y in (y0, y1) for z in (z0, z1)], [],
                   [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)])
    me.materials.append(material("Haze", lambda s: s.add("VolumeScatter", {"Color": (*colour, 1), "Density": density, "Anisotropy": forward}), volume=True))
    return link("Haze", me)


# MARK: The set

def deck(seed=5, wet=0.5, tint=(0.050, 0.053, 0.066), x=(-9, 9), y=(-5, 24), plate=(2.6, 1.9)):
    """The arena's floor: dark steel plates, their seams, bolts and grates, with water standing in the low places."""
    s, rng = Shape(seed), random.Random(seed)
    w, d = plate[0] / K, plate[1] / K
    rows = range(math.floor(y[0] / plate[1]), math.ceil(y[1] / plate[1]))
    for j in rows:
        shift = rng.uniform(0, plate[0])
        for i in range(math.floor(x[0] / plate[0]) - 1, math.ceil(x[1] / plate[0]) + 1):
            with s.at((i + 0.5) * w + shift / K, (j + 0.5) * d, -6.0 + rng.uniform(-0.25, 0.0)):
                kind = rng.random()
                if kind < 0.30:
                    s.box(w - 1.3, d - 1.3, 6.0, "dark", bevel=0.7, inset=[(model_kit.facing((0, 0, 1)), 7.0, -0.7, None)])
                elif kind < 0.42 and j * plate[1] < 9:
                    s.box(w - 1.3, d - 1.3, 4.6, "dark", bevel=0.5)
                    for q in range(11):
                        with s.at((q - 5) * (w - 8) / 11, 0, 4.4):
                            s.box((w - 8) / 11 * 0.55, d - 9, 1.5, "dark", bevel=0.25)
                else:
                    s.box(w - 1.3, d - 1.3, 6.0, "dark", bevel=0.7)
                if j * plate[1] < 7:
                    for m in (1, -1):
                        for n in (1, -1):
                            s.bolt(m * (w / 2 - 5), n * (d / 2 - 5), 5.9, r=1.5, h=0.6, paint="dark")
    bm = s.bm
    bm.faces.ensure_lookup_table()
    points, normals, polys, source = refine(s, 2)
    me = bpy.data.meshes.new("Deck")
    me.from_pydata((points * K).tolist(), [], polys)
    me.polygons.foreach_set("use_smooth", [True] * len(polys))
    dressed(me, *zip(*[(bm.faces[f][s.paint], bm.faces[f][s.shade], bm.faces[f][s.wear]) for f in source]))
    me.normals_split_custom_set_from_vertices(normals.tolist())
    bm.free()

    def build(n):
        at = n.add("TexCoord", out="Object")
        chip = n.add("Attribute", attribute_name="chip", out="Fac")
        shade = n.add("SeparateXYZ", {0: n.add("Attribute", attribute_name="tint", out="Vector")}, out=0)
        level = n.math("DIVIDE", shade, PAINT["dark"][0][0])
        broad, fine = n.noise(at, 0.55, 3), n.noise(at, 6.0, 5)
        water = n.span(n.math("ADD", broad, n.math("MULTIPLY", n.math("SUBTRACT", fine, 0.5), 0.10)), 0.60 - 0.24 * wet, 0.64 - 0.24 * wet)
        up = n.add("SeparateXYZ", {0: n.add("NewGeometry", out="Normal")}, out=2)
        water = n.math("MULTIPLY", water, n.span(up, 0.93, 0.99))
        col = n.mix(1.0, tint, n.add("CombineXYZ", {0: level, 1: level, 2: level}), "MULTIPLY")
        col = n.mix(n.math("MULTIPLY", n.span(fine, 0.40, 0.70), 0.45), col, n.mix(1.0, col, (0.45, 0.43, 0.45), "MULTIPLY"))
        col = n.mix(n.math("MULTIPLY", chip, n.span(n.noise(at, 22, 4), 0.42, 0.60)), col, (0.30, 0.31, 0.34))
        col = n.mix(water, col, n.mix(1.0, col, (0.45, 0.45, 0.50), "MULTIPLY"))
        rough = n.math("ADD", 0.24, n.math("MULTIPLY", n.span(n.noise(at, 2.2, 5), 0.3, 0.72), 0.30))
        rough = n.math("ADD", n.math("MULTIPLY", rough, n.math("SUBTRACT", 1.0, water)), n.math("MULTIPLY", water, 0.035))
        return AIR.over(n, n.add("BsdfPrincipled", {"Base Color": col, "Metallic": n.math("MULTIPLY", n.math("SUBTRACT", 1.0, water), 0.55), "Roughness": rough}))
    me.materials.append(material("Deck", build))
    me.polygons.foreach_set("material_index", [0] * len(polys))
    return link("Deck", me)


def city(lens, towers, base=0.0, dim=0.5, neon=1.0):
    """Our own skyline behind the subject: [(which 1-5, x, top, far, yaw)], x and top being where it shows in the picture."""
    dress = wardrobe(dim=dim, neon=neon)
    for which, x, top, far, yaw in towers:
        name, tip = f"Skyline{which}", lens.point(x, top, far)
        low, high = load(name, cuts=1)[3]
        size = (tip.z - base) / ((high[2] - low[2]) * K)
        Actor(name, (tip.x, tip.y, base), yaw=yaw, size=size, pivot=(0, 0, low[2]), cuts=1, look=dress)


# MARK: Things in the air

def ribbons(name, items, look):
    """Thin spindles through points: [(points, width, heat)], in one mesh. heat goes to the material, 0 to 1."""
    verts, faces, heats = [], [], []
    for points, width, heat in items:
        points = [Vector(p) for p in points]
        n, base = len(points), len(verts)
        for i, p in enumerate(points):
            along = (points[min(i + 1, n - 1)] - points[max(i - 1, 0)])
            along = along.normalized() if along.length > 1e-9 else Vector((0, 0, 1))
            a = along.orthogonal().normalized()
            b = along.cross(a)
            r = width * (0.12 + 0.88 * math.sin(math.pi * min(1.0, 0.12 + 0.88 * i / (n - 1))) ** 0.7)
            verts += [p + (a * math.cos(q) + b * math.sin(q)) * r for q in (0, math.pi / 2, math.pi, 3 * math.pi / 2)]
        for i in range(n - 1):
            faces += [(base + 4 * i + q, base + 4 * i + (q + 1) % 4, base + 4 * i + 4 + (q + 1) % 4, base + 4 * i + 4 + q) for q in range(4)]
        heats += [heat] * (4 * (n - 1))
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.attributes.new("heat", "FLOAT", "FACE").data.foreach_set("value", heats)
    me.materials.append(look)
    o = link(name, me)
    o.visible_shadow = False
    return o


FIRE = ((0.75, 0.05, 0.01), (1.0, 0.30, 0.045), (1.0, 0.72, 0.36))
ICE = ((0.02, 0.12, 0.75), (0.05, 0.55, 1.0), (0.70, 0.95, 1.0))


def hot(ramp=FIRE, strength=30.0, name="Hot"):
    """Something burning: its heat picks the colour and how bright."""
    def build(s):
        heat = s.add("Attribute", attribute_name="heat", out="Fac")
        col = s.mix(s.span(heat, 0.5, 1.0), s.mix(s.span(heat, 0.0, 0.5), ramp[0], ramp[1]), ramp[2])
        return s.add("Emission", {"Color": col, "Strength": s.math("MULTIPLY", s.math("POWER", heat, 1.6), strength)})
    return material(name, build)


def cone(rng, way, spread):
    """A direction within `spread` degrees of way, thickest in the middle."""
    way = Vector(way).normalized()
    side = way.orthogonal().normalized()
    a, r = rng.uniform(0, 2 * math.pi), math.radians(spread) * math.sqrt(rng.random())
    return way * math.cos(r) + (side * math.cos(a) + way.cross(side) * math.sin(a)) * math.sin(r)


def sparks(at, way, spread, n, speed, seed=1, age=(0.05, 0.6), fall=3.2, trail=0.05, width=0.007, look=None, drag=1.2):
    """Sparks thrown from a point, each caught `age` seconds into its flight with a trail behind it."""
    rng, items = random.Random(seed), []
    for _ in range(n):
        v = cone(rng, way, spread) * speed * rng.uniform(0.35, 1.0)
        t1 = rng.uniform(*age) ** 1.3 * age[1] ** -0.3
        span = trail * rng.uniform(0.5, 1.6)

        def where(t):
            k = (1 - math.exp(-drag * t)) / drag
            return Vector(at) + v * k - Vector((0, 0, 0.5 * fall * t * t))
        life = 1 - (t1 / age[1]) * 0.75
        items.append(([where(max(0.0, t1 - span * (1 - i / 4))) for i in range(5)], width * rng.uniform(0.5, 1.5) * (0.5 + 0.5 * life), max(0.12, life * rng.uniform(0.6, 1.1))))
    return ribbons("Sparks", items, look or hot())


def embers(low, high, n, seed=2, size=0.012, look=None):
    """Glowing bits adrift in a box of air."""
    rng, items = random.Random(seed), []
    for _ in range(n):
        p = Vector(rng.uniform(a, b) for a, b in zip(low, high))
        d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.2, 1.4))).normalized() * size * rng.uniform(0.8, 2.6)
        items.append(([p - d, p, p + d], size * rng.uniform(0.35, 0.9), rng.uniform(0.25, 1.0) ** 1.3))
    return ribbons("Embers", items, look or hot(strength=22))


def rain(low, high, n, slant=(0.10, 0.02), length=0.5, seed=4, width=0.0028, strength=0.35, colour=(0.60, 0.80, 1.0)):
    """Rain caught by the shutter: long thin streaks."""
    rng, items = random.Random(seed), []
    for _ in range(n):
        p = Vector(rng.uniform(a, b) for a, b in zip(low, high))
        l = length * rng.uniform(0.6, 1.4)
        items.append(([p, p + Vector((slant[0], slant[1], 1.0)) * l * 0.5, p + Vector((slant[0], slant[1], 1.0)) * l], width * rng.uniform(0.6, 1.4), rng.uniform(0.3, 1.0)))

    def build(s):
        heat = s.add("Attribute", attribute_name="heat", out="Fac")
        return s.add("MixShader", {0: s.math("MULTIPLY", heat, 0.5), 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": (*colour, 1), "Strength": strength})})
    return ribbons("Rain", items, material("Rain", build))


def chips(at, way, spread, n, reach, size=(0.02, 0.10), seed=3, paint="hull", dress=None, flat=0.5):
    """Splinters of armour on their way out, big ones lagging behind."""
    rng = random.Random(seed)
    bm = bmesh.new()
    for _ in range(n):
        r = size[0] + (size[1] - size[0]) * rng.random() ** 2.6
        far = reach * rng.uniform(0.12, 1.0) * (1.15 - 0.55 * r / size[1])
        m = Matrix.Translation(Vector(at) + cone(rng, way, spread) * far) @ turned(rng.uniform(0, 360), rng.uniform(0, 360), rng.uniform(0, 360))
        pts = [bm.verts.new(m @ Vector((rng.gauss(0, 0.5) * r, rng.gauss(0, 0.5) * r * 0.8, rng.gauss(0, 0.5) * r * flat))) for _ in range(9)]
        bmesh.ops.convex_hull(bm, input=pts)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    me = bpy.data.meshes.new("Chips")
    bm.to_mesh(me)
    bm.free()
    count = len(me.polygons)
    dressed(me, [PAINTS.index(paint)] * count, [rng.uniform(0.7, 1.1) for _ in range(count)], [0.0] * count)
    me.materials.append((dress or wardrobe())[0])
    return link("Chips", me)


def soft(name, rgb, strength, edge=2.0, fill=1.0):
    """A glow with no edge: solid where it faces you, gone where it turns away."""
    def build(s):
        facing = s.math("SUBTRACT", 1.0, s.add("LayerWeight", {"Blend": 0.5}, out="Facing"))
        f = s.math("MULTIPLY", s.math("POWER", facing, edge), fill, clamp=True)
        return s.add("MixShader", {0: f, 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": (*rgb, 1), "Strength": s.math("MULTIPLY", f, strength)})})
    return material(name, build)


def ball(at, size, look, squash=(1, 1, 1), turn=(0, 0, 0), n=48):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=n, v_segments=n // 2, radius=1.0)
    me = bpy.data.meshes.new("Ball")
    bm.to_mesh(me)
    bm.free()
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.materials.append(look)
    o = link("Ball", me, Matrix.Translation(at) @ turned(*turn) @ Matrix.Diagonal((*(size * q for q in squash), 1)))
    o.visible_shadow = False
    return o


def flash(at, way, size, seed=1, rgb=(0.35, 0.85, 1.0), strength=16.0, petals=7, spread=62.0):
    """A muzzle flash: one long tongue of light and a star of short ones round it, fading to their tips, and a white heart."""
    rng, way = random.Random(seed), Vector(way).normalized()
    side = way.orthogonal().normalized()
    verts, faces, fades = [], [], []
    for i in range(petals):
        round_, lean = 2 * math.pi * (i + rng.uniform(-0.2, 0.2)) / (petals - 1), math.radians(spread * rng.uniform(0.75, 1.12))
        d = way if i == 0 else way * math.cos(lean) + (side * math.cos(round_) + way.cross(side) * math.sin(round_)) * math.sin(lean)
        l = size * (1.25 if i == 0 else 0.30 + 0.62 * rng.random() ** 1.5)
        w = size * (0.15 if i == 0 else rng.uniform(0.075, 0.115))
        a = d.orthogonal().normalized()
        b, base = d.cross(a), len(verts)
        rows = [(0.0, 0.55, 1.0), (0.20, 1.0, 0.95), (0.45, 0.78, 0.60), (0.75, 0.38, 0.24), (1.0, 0.02, 0.0)]
        for along, wide, fade in rows:
            verts += [Vector(at) + d * l * along + (a * math.cos(q * math.pi / 4) + b * math.sin(q * math.pi / 4)) * w * wide for q in range(8)]
            fades += [fade] * 8
        faces += [(base + 8 * r + q, base + 8 * r + (q + 1) % 8, base + 8 * r + 8 + (q + 1) % 8, base + 8 * r + 8 + q) for r in range(4) for q in range(8)]
    me = bpy.data.meshes.new("Flash")
    me.from_pydata(verts, [], faces)
    me.polygons.foreach_set("use_smooth", [True] * len(faces))
    me.attributes.new("fade", "FLOAT", "POINT").data.foreach_set("value", fades)

    def build(s):
        fade = s.add("Attribute", attribute_name="fade", out="Fac")
        facing = s.math("SUBTRACT", 1.0, s.add("LayerWeight", {"Blend": 0.5}, out="Facing"))
        f = s.math("MULTIPLY", s.math("POWER", facing, 1.2), fade, clamp=True)
        col = s.mix(s.span(f, 0.30, 0.95), rgb, tuple(0.45 + 0.55 * c for c in rgb))
        return s.add("AddShader", {0: s.add("BsdfTransparent"), 1: s.add("Emission", {"Color": col, "Strength": s.math("MULTIPLY", s.math("POWER", f, 1.5), strength)})})
    me.materials.append(material("Flash", build))
    o = link("Flash", me)
    o.visible_shadow = False
    ball(Vector(at) + way * size * 0.08, size * 0.15, soft("Heart", tuple(0.5 + 0.5 * c for c in rgb), strength * 2.0, 1.4))
    return o


def puff(at, size, density=6.0, rgb=(0.8, 0.8, 0.85), grain=2.2, seed=1.0, cut=0.42, forward=0.2, sharp=0.22, ring=0.0, fluff=0.0):
    """A cloud: smoke, dust or weather, thick in the middle of an egg `size` (x, y, z) across. cut: how much of it is eaten away.
    ring: a smoke ring instead, this thick, lying flat. fluff: how much it billows, for weather: its grain is then the
    picture's own, not stretched with the egg."""
    def build(s):
        at_ = s.add("TexCoord", out="Object")
        r = s.add("VectorMath", {0: at_}, operation="LENGTH", out="Value")
        true = s.add("VectorMath", {0: at_, 1: tuple(size)}, operation="MULTIPLY") if fluff else at_
        big = s.add("VectorMath", {0: true, 1: (seed * 7.3, seed * 3.1, seed * 5.7)}, operation="ADD")
        n = s.add("TexNoise", {"Vector": big, "Scale": grain, "Detail": 8.0 if fluff else 6.0, "Roughness": 0.60, "Distortion": 0.35}, noise_dimensions="3D")
        if ring:
            x, y, z = s.add("SeparateXYZ", {0: at_}, out=0).node.outputs
            out_ = s.math("SUBTRACT", s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", y, y))), 0.95 - ring)
            r = s.math("DIVIDE", s.math("SQRT", s.math("ADD", s.math("MULTIPLY", out_, out_), s.math("MULTIPLY", z, z))), ring)
        shape = s.span(r, 1.0, 0.35)
        d = s.math("SUBTRACT", s.math("ADD", s.math("MULTIPLY", shape, 0.62), s.math("MULTIPLY", s.math("SUBTRACT", n, 0.5), fluff or 1.7)), cut - 0.12)
        d = s.math("MULTIPLY", s.math("MULTIPLY", s.span(d, 0.0, sharp), s.span(r, 1.0, 0.86)), density)
        return s.add("VolumeScatter", {"Color": (*rgb, 1), "Density": d, "Anisotropy": forward})
    o = ball(at, 1.0, material("Puff", build, volume=True), squash=size, n=24)
    o.visible_shadow = True
    return o


def zigzag(a, b, rough, rng, steps=5):
    """A bolt of lightning from a to b as points: split in half again and again, the middle knocked aside."""
    points, off = [Vector(a), Vector(b)], (Vector(b) - Vector(a)).length * rough
    for _ in range(steps):
        out = [points[0]]
        for p, q in zip(points, points[1:]):
            out += [(p + q) / 2 + Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))) * off * 0.5, q]
        points, off = out, off * 0.54
    return points


def bolts(pairs, width=0.012, rough=0.16, seed=1, forks=2, look=None):
    rng, items = random.Random(seed), []
    for a, b in pairs:
        main = zigzag(a, b, rough, rng)
        items.append((main, width, 1.0))
        for _ in range(forks):
            i = rng.randrange(4, len(main) - 4)
            way = (main[-1] - main[0]) * rng.uniform(0.2, 0.45)
            end = main[i] + way + Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))) * way.length * 0.5
            items.append((zigzag(main[i], end, rough * 1.2, rng, 4), width * 0.5, 0.75))
    return ribbons("Bolts", items, look or hot(ICE, 70.0, "Bolt"))


def fire(at, way, length, width, seed=1.0, power=40.0, bend=0.0, thick=5.0, start=0.05, torn=2.6, stop=(0.62, 1.05)):
    """Burning fuel on its way out of a nozzle: a tight bright jet that rolls out into billows, white inside, red and torn at the
    edges, dark in the creases. bend: how far to the side its far end has been swept. torn: how ragged it gets. stop: where
    along its way it burns out."""
    turn = Vector(way).to_track_quat("Z", "X").to_matrix().to_4x4()
    reach = width * 1.0 + abs(bend) * length

    def build(s):
        p = s.add("TexCoord", out="Object")
        x, y, z = s.add("SeparateXYZ", {0: p}, out=0).node.outputs
        u = s.math("MAXIMUM", s.math("DIVIDE", z, length), 0.0001)
        x = s.math("SUBTRACT", x, s.math("MULTIPLY", s.math("MULTIPLY", u, u), bend * length))
        radius = s.math("ADD", start, s.math("MULTIPLY", s.math("POWER", u, 0.80), width * 0.5))
        x, y = s.math("DIVIDE", x, radius), s.math("DIVIDE", y, radius)
        along = s.math("MULTIPLY", s.math("POWER", u, 0.22), 5.2 * length / width)
        flow = s.add("CombineXYZ", {0: x, 1: y, 2: s.math("ADD", along, seed * 9.1)})
        warp = s.add("TexNoise", {"Vector": flow, "Scale": 0.9, "Detail": 2.0}, out="Color", noise_dimensions="3D")
        push = s.add("VectorMath", {0: s.add("VectorMath", {0: warp, 1: (0.5, 0.5, 0.5)}, operation="SUBTRACT"), 3: 1.7}, operation="SCALE")
        at_ = s.add("VectorMath", {0: flow, 1: push}, operation="ADD")
        curl = s.add("TexNoise", {"Vector": at_, "Scale": 1.15, "Detail": 6.0, "Roughness": 0.58}, noise_dimensions="3D")
        roll = s.add("TexNoise", {"Vector": at_, "Scale": 2.1, "Detail": 3.0, "Roughness": 0.50}, noise_dimensions="3D")
        crease = s.span(s.math("ABSOLUTE", s.math("SUBTRACT", roll, 0.5)), 0.0, 0.13)     # 0 in the folds, 1 on the billows
        r = s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", y, y)))
        rough = s.math("ADD", 0.35, s.math("MULTIPLY", s.span(u, 0.0, 0.45), torn))
        heat = s.math("ADD", s.math("SUBTRACT", 1.0, r), s.math("MULTIPLY", s.math("SUBTRACT", curl, 0.5), rough))
        heat = s.math("SUBTRACT", heat, s.span(u, stop[0], stop[1], 0.0, 1.5))
        there = s.math("MULTIPLY", s.span(heat, 0.0, 0.10), s.span(u, 0.0, 0.01))
        folds = s.math("ADD", s.span(u, 0.30, 0.0), s.math("MULTIPLY", crease, s.span(u, 0.0, 0.30)), clamp=True)
        hot_ = s.math("MULTIPLY", heat, s.math("ADD", 0.45, s.math("MULTIPLY", folds, 0.65)))
        col = s.mix(s.span(hot_, 0.0, 0.34), (0.85, 0.045, 0.003), (1.0, 0.17, 0.014))
        col = s.mix(s.span(hot_, 0.28, 0.80), col, (1.0, 0.44, 0.080))
        bright = s.math("MULTIPLY", s.math("ADD", 0.07, s.math("POWER", s.span(hot_, 0.0, 1.0), 1.5)), s.math("ADD", 0.12, folds))
        lit = s.add("Emission", {"Color": col, "Strength": s.math("MULTIPLY", s.math("MULTIPLY", bright, there), power)})
        soot = s.math("MULTIPLY", there, s.math("MULTIPLY", s.math("SUBTRACT", 1.35, folds), thick))
        return s.add("AddShader", {0: lit, 1: s.add("VolumeAbsorption", {"Color": (0.16, 0.07, 0.05, 1), "Density": soot})})
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=20, radius1=start * 3 + 0.15 * width, radius2=reach, depth=length * 1.05)
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=(0, 0, length * 0.525))
    me = bpy.data.meshes.new("Fire")
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material("Fire", build, volume=True))
    o = link("Fire", me, Matrix.Translation(at) @ turn)
    o.visible_shadow = False
    return o


def beam(at, way, length, wide, rgb=(0.75, 0.92, 1.0), strength=0.9, narrow=0.03, fade=1.4, edge=1.6):
    """A searchlight in the haze: a cone of light that thins out along its way."""
    turn = Vector(way).to_track_quat("Z", "X").to_matrix().to_4x4()
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, segments=64, radius1=narrow, radius2=wide, depth=1.0)
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=(0, 0, 0.5))
    bmesh.ops.subdivide_edges(bm, edges=[e for e in bm.edges if abs(e.verts[0].co.z - e.verts[1].co.z) > 0.5], cuts=6)
    me = bpy.data.meshes.new("Searchlight")
    bm.to_mesh(me)
    bm.free()
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))

    def build(s):
        p = s.add("TexCoord", out="Object")
        z = s.add("SeparateXYZ", {0: p}, out=2)
        facing = s.math("SUBTRACT", 1.0, s.add("LayerWeight", {"Blend": 0.5}, out="Facing"))
        f = s.math("MULTIPLY", s.math("POWER", facing, edge), s.math("POWER", s.math("MAXIMUM", s.math("SUBTRACT", 1.0, z), 0.0), fade))
        f = s.math("MULTIPLY", f, s.span(s.noise(p, 2.2, 4, stretch=(1, 1, 2.6)), 0.25, 0.70, 0.55, 1.1), clamp=True)
        return s.add("AddShader", {0: s.add("BsdfTransparent"), 1: s.add("Emission", {"Color": (*rgb, 1), "Strength": s.math("MULTIPLY", f, strength)})})
    me.materials.append(material("Searchlight", build))
    o = link("Searchlight", me, Matrix.Translation(at) @ turn @ Matrix.Diagonal((1, 1, length, 1)))
    o.visible_shadow = False
    return o


def dome(at, r, rgb=(0.16, 0.55, 1.0), strength=2.6):
    """A bubble of charge: bright where you look along its skin."""
    def build(s):
        facing = s.add("LayerWeight", {"Blend": 0.5}, out="Facing")
        skin = s.math("ADD", s.math("MULTIPLY", s.math("POWER", facing, 3.4), 1.25), 0.018)
        glow = s.add("Emission", {"Color": s.mix(s.math("POWER", facing, 5.0), rgb, tuple(0.45 + 0.55 * c for c in rgb)), "Strength": s.math("MULTIPLY", skin, strength)})
        return s.add("AddShader", {0: s.add("BsdfTransparent"), 1: glow})
    return ball(at, r, material("Dome", build), n=96)


def squares(path, n, size, look, toward, seed=1):
    """Small square plates pouring along a path, [(point, how wide the stream is)], and tumbling more the further they get. They
    start out facing `toward`; their heat is how far along they are."""
    rng = random.Random(seed)
    verts, faces, heats = [], [], []
    for _ in range(n):
        t = rng.random() ** 0.8 * (len(path) - 1)
        i = min(int(t), len(path) - 2)
        k = t - i
        (a, wa), (b, wb) = path[i], path[i + 1]
        wide = wa + (wb - wa) * k
        p = Vector(a).lerp(Vector(b), k) + Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))) * wide * 0.5
        far = t / (len(path) - 1)
        r = size * (0.30 + 0.70 * rng.random() ** 2) * (1.15 - 0.5 * far)
        m = (Vector(toward) - p).to_track_quat("Z", "Y").to_matrix() @ turned(rng.gauss(0, 24 + 40 * far), rng.gauss(0, 24 + 40 * far), rng.choice((0, 0, 0, 45)) + rng.gauss(0, 4)).to_3x3()
        base = len(verts)
        for z in (-0.12, 0.12):
            verts += [p + m @ Vector((x * r, y * r, z * r)) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        faces += [(base + 3, base + 2, base + 1, base), (base + 4, base + 5, base + 6, base + 7)]
        faces += [(base + q, base + (q + 1) % 4, base + 4 + (q + 1) % 4, base + 4 + q) for q in range(4)]
        heats += [min(1.0, max(0.0, far + rng.gauss(0, 0.10)))] * 6
    me = bpy.data.meshes.new("Squares")
    me.from_pydata(verts, [], faces)
    me.attributes.new("heat", "FLOAT", "FACE").data.foreach_set("value", heats)
    me.materials.append(look)
    o = link("Squares", me)
    o.visible_shadow = False
    return o


def brass(at, way, spread, n, speed, seed=1, size=0.05, age=(0.02, 0.5), fall=5.0, floor=0.01):
    """Spent cases on their way out, tumbling."""
    rng = random.Random(seed)
    bm = bmesh.new()
    for _ in range(n):
        v, t = cone(rng, way, spread) * speed * rng.uniform(0.6, 1.0), rng.uniform(*age)
        p = Vector(at) + v * t - Vector((0, 0, 0.5 * fall * t * t))
        p.z = max(p.z, floor)
        m = Matrix.Translation(p) @ turned(rng.uniform(0, 360), rng.uniform(0, 360), rng.uniform(0, 360)) @ Matrix.Scale(size, 4)
        rings = [[bm.verts.new(m @ Vector((r * math.cos(q * math.pi / 6), r * math.sin(q * math.pi / 6), z))) for q in range(12)]
                 for r, z in ((0.20, -1.0), (0.24, -0.97), (0.24, -0.90), (0.19, -0.86), (0.23, -0.80), (0.23, 0.35), (0.17, 0.60), (0.17, 1.0), (0.13, 1.0), (0.13, 0.4))]
        bm.faces.new(rings[0][::-1])
        bm.faces.new(rings[-1])
        for a, b in zip(rings, rings[1:]):
            for q in range(12):
                bm.faces.new((a[q], a[(q + 1) % 12], b[(q + 1) % 12], b[q])).smooth = True
    me = bpy.data.meshes.new("Brass")
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material("Brass", lambda s: AIR.over(s, s.add("BsdfPrincipled", {"Base Color": (0.95, 0.58, 0.20, 1), "Metallic": 1.0, "Roughness": 0.20}))))
    return link("Brass", me)


def snapped(actor, at, normal, tip, away):
    """Breaks a model in two at a plane (picture space) and moves the far piece off: tipped by tip (pitch, roll, yaw) about the
    break, then shoved away."""
    at, normal = Vector(at), Vector(normal).normalized()
    shift = Matrix.Translation(at + Vector(away)) @ turned(*tip) @ Matrix.Translation(-at)
    for title, o in list(actor.objects.items()):
        local = o.matrix_world.inverted()
        co, no = local @ at, (local.to_3x3() @ normal).normalized()
        for far in (False, True):
            bm = bmesh.new()
            bm.from_mesh(o.data)
            bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=co, plane_no=no, clear_outer=not far, clear_inner=far)
            me = o.data.copy()
            bm.to_mesh(me)
            bm.free()
            piece = link(f"{o.name}.{'top' if far else 'stump'}", me, shift @ o.matrix_world if far else o.matrix_world)
            actor.objects[f"{title}.{far}"] = piece
        bpy.data.objects.remove(actor.objects.pop(title))
    return shift


def crawling(actor, n, seed=1, reach=(0.12, 0.45), width=0.006, off=0.02, look=None):
    """Arcs hopping about on a model's skin."""
    rng, points = random.Random(seed), actor.points(every=7)
    middle, pairs = points.mean(0), []
    while len(pairs) < n:
        a = points[rng.randrange(len(points))]
        d = np.linalg.norm(points - a, axis=1)
        near = np.flatnonzero((d > reach[0]) & (d < reach[1]))
        if len(near):
            b = points[near[rng.randrange(len(near))]]
            pairs.append([Vector(q + (q - middle) / np.linalg.norm(q - middle) * off) for q in (a, b)])
    return bolts(pairs, width, 0.20, seed, 1, look)


# MARK: Developing

def render(width, height, samples):
    """The picture as linear light, height x width x 4, from the top."""
    scene = bpy.context.scene
    r, c = scene.render, scene.cycles
    r.engine, c.device = "CYCLES", "CPU"
    r.resolution_x, r.resolution_y, r.resolution_percentage = width, height, 100
    c.samples, c.use_adaptive_sampling, c.adaptive_threshold, c.seed = samples, True, 0.015, 7
    c.use_denoising, c.denoiser, c.denoising_input_passes = True, "OPENIMAGEDENOISE", "RGB_ALBEDO_NORMAL"
    c.max_bounces, c.diffuse_bounces, c.glossy_bounces, c.transmission_bounces, c.volume_bounces, c.transparent_max_bounces = 6, 2, 4, 4, 1, 24
    c.sample_clamp_indirect, c.caustics_reflective, c.caustics_refractive, c.blur_glossy = 5.0, False, False, 0.6
    c.pixel_filter_type, c.filter_width = "BLACKMAN_HARRIS", 1.35
    r.film_transparent = scene.get("cutout", False)
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, "light.exr")
        r.image_settings.file_format, r.image_settings.color_mode, r.image_settings.color_depth = "OPEN_EXR", "RGBA", "32"
        r.filepath = path
        start = time.time()
        bpy.ops.render.render(write_still=True)
        image = bpy.data.images.load(path, check_existing=False)
        px = np.empty(width * height * 4, dtype=np.float32)
        image.pixels.foreach_get(px)
        bpy.data.images.remove(image)
    print(f"RENDERED {width} x {height}, {samples} samples, {time.time() - start:.0f} s")
    return px.reshape(height, width, 4)[::-1].copy()


def blurred(img, sigma):
    """A Gaussian blur, by Fourier, its edges mirrored."""
    pad = int(min(3 * sigma + 2, min(img.shape[:2]) - 1))
    p = np.pad(img, ((pad, pad), (pad, pad), (0, 0)), mode="reflect")
    fy, fx = np.fft.fftfreq(p.shape[0])[:, None], np.fft.rfftfreq(p.shape[1])[None]
    g = np.exp(-2 * (math.pi * sigma) ** 2 * (fx * fx + fy * fy))[..., None]
    out = np.fft.irfft2(np.fft.rfft2(p, axes=(0, 1)) * g, s=p.shape[:2], axes=(0, 1))
    return out[pad:pad + img.shape[0], pad:pad + img.shape[1]].astype(np.float32)


def eased(v, a, b):
    t = np.clip((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def shrunk(img, k):
    h, w = img.shape[0] // k, img.shape[1] // k
    return img[:h * k, :w * k].reshape(h, k, w, k, -1).mean((1, 3))


def graded(img, bloom=0.09, vignette=0.42, foot=0.80, corner=0.45, lift=(0.0016, 0.0010, 0.0042), exposure=1.0):
    """Bloom on the lights, darker toward the edges, darkest where the card's name goes and calm under its cost."""
    h, w = img.shape[:2]
    rgb = np.minimum(img[..., :3] * exposure, 40.0)
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    bright = np.minimum(rgb, 14.0) * eased(lum, 0.7, 2.4)[..., None]
    glow = sum(k * blurred(bright, s * w / 640) for s, k in ((2.0, 0.55), (6.0, 0.60), (18.0, 0.55), (52.0, 0.50)))
    rgb = rgb + bloom * glow
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    x, y = (x + 0.5) / w, (y + 0.5) / h
    r = np.hypot((x - 0.5) * 1.15, (y - 0.46))
    shade = 1 - vignette * eased(r, 0.30, 0.80)
    shade *= 1 - foot * eased(y, 0.74, 0.96)
    shade *= 1 - corner * eased(0.30 - np.hypot(x - 0.10, (y - 0.07) * 1.4), 0.0, 0.26)
    return np.maximum(rgb * shade[..., None], 0) + np.array(lift, dtype=np.float32)


def shown(rgb, look="AgX - Medium High Contrast"):
    """Linear light through the film's view, as 8-bit pixels (Blender's own colour management does it)."""
    scene, (h, w) = bpy.context.scene, rgb.shape[:2]
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = look
    scene.view_settings.exposure, scene.view_settings.gamma = 0.0, 1.0
    image = bpy.data.images.new("Picture", w, h, alpha=True, float_buffer=True)
    px = np.ones((h, w, 4), dtype=np.float32)
    px[..., :3] = rgb
    image.pixels.foreach_set(px[::-1].ravel())
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, "shown.png")
        s = scene.render.image_settings
        s.file_format, s.color_mode, s.color_depth = "PNG", "RGB", "16"
        image.save_render(path, scene=scene)
        bpy.data.images.remove(image)
        back = bpy.data.images.load(path, check_existing=False)
        back.colorspace_settings.name = "Non-Color"
        out = np.empty(w * h * 4, dtype=np.float32)
        back.pixels.foreach_get(out)
        bpy.data.images.remove(back)
    out = out.reshape(h, w, 4)[::-1][..., :3]
    return out


def save(path, rgb, quality=90, most=90_000):
    """8 bits, every pixel's colour kept (4:4:4). A PNG over `most` bytes gives up its colours' last bits, one at a time."""
    import OpenImageIO as oiio
    os.makedirs(os.path.dirname(path), exist_ok=True)
    px = np.ascontiguousarray(np.clip(rgb * 255 + 0.5, 0, 255).astype(np.uint8))
    spec = oiio.ImageSpec(px.shape[1], px.shape[0], px.shape[2], "uint8")
    if path.endswith(".jpg"):
        spec.attribute("Compression", f"jpeg:{quality}")
        spec.attribute("jpeg:subsampling", "4:4:4")
    else:
        spec.attribute("png:compressionLevel", 9)
        spec.attribute("oiio:UnassociatedAlpha", 1)      # or it divides the soft edge by its alpha, and they glow white
    for lost in range(3):
        if lost:
            px[..., :3] = px[..., :3] >> lost << lost
        out = oiio.ImageOutput.create(path)
        if not out or not out.open(path, spec) or not out.write_image(px):
            raise RuntimeError(f"couldn't write {path}: {oiio.geterror()}")
        out.close()
        if path.endswith(".jpg") or os.path.getsize(path) < most:
            break
    print(f"SAVED {os.path.basename(path)} {px.shape[1]} x {px.shape[0]}, {os.path.getsize(path) // 1024} KB")


# MARK: The cards

def set_air(**kw):
    global AIR
    AIR = Air(**kw)
    AIR.world()


def titan():
    """It looks down at you, hammer planted, one claw open."""
    set_air(stops=((0.0, (0.004, 0.004, 0.014)), (0.24, (0.030, 0.026, 0.085)), (0.60, (0.022, 0.030, 0.090)), (1.0, (0.008, 0.008, 0.032))),
            glows=((0.54, 0.62, 0.30, 0.26, (0.10, 0.52, 0.86), 0.55), (0.50, 0.27, 0.62, 0.10, (0.34, 0.045, 0.30), 0.5)), density=0.055, start=7.0, seed=1.0)
    eye = Vector((0.55, -6.3, 0.34))

    def push(p, a):
        lens = a.inside(eye)
        nudge(p, "Chest", pitch=9, roll=-3, yaw=-10)
        nudge(p, "ArmL", pitch=-34, roll=-16, yaw=10)
        nudge(p, "ForearmL", pitch=-46, roll=6)
        nudge(p, "Cape1", roll=-10, pitch=-6)
        nudge(p, "Cape2", roll=-9, pitch=-6)
        gaze(p, "Head", lens, 0.80)
        nudge(p, "Jaw", pitch=9)
    boss = Actor("Overlord", (0.0, 0.0, 0.0), yaw=14, size=3.05, clip="idle", t=0.0, push=push, glow=1.25)
    small = Actor("Trooper", (1.12, -1.05, 0.0), yaw=-16, size=0.74, clip="idle", t=0.12, glow=1.3, floor=0.0)
    deck(wet=0.62)
    haze(0.020, forward=0.55, high=(14, 14, 14))
    head = boss.spot("Head")
    lamp((0.9, 7.5, 5.2), (0.2, 0, 2.6), 3.2, 1500, (0.20, 0.70, 1.0), haze=True)                    # what it stands against
    lamp((-4.6, 2.6, 4.6), (0, 0, 2.6), 0.5, 900, (0.10, 0.66, 1.0), tall=3.4)                       # rims
    lamp((4.8, 2.4, 3.6), (0, 0, 2.2), 0.5, 760, (0.12, 0.60, 1.0), tall=3.4)
    lamp((-3.6, -5.4, 4.6), (0, 0, 2.3), 2.4, 430, (1.0, 0.93, 0.86))                                # key
    lamp((3.4, -3.8, 0.5), (0.2, 0, 1.8), 2.2, 46, (0.62, 0.22, 0.85))                               # the city's violet from below
    glint(small.spot("Head") + Vector((0.45, 0.7, 0.45)), 9, (0.2, 0.7, 1.0), 0.2, haze=False)
    embers((-2.4, -3.6, 0.4), (2.6, 1.0, 4.4), 46, seed=5, size=0.010, look=hot(ICE, 14.0, "Ash"))
    lens = Lens(eye, (0.10, 0, 1.98), 36, tilt=-2.0).focus(head, 0.42)
    lens.data.shift_y = -0.055
    city(lens, [(1, 0.09, 0.49, 24.3, 20), (3, 0.32, 0.43, 27.7, 40), (4, 0.91, 0.48, 24.1, -20), (2, 1.02, 0.52, 28.1, 10), (5, 0.73, 0.43, 32.0, 30), (1, 0.49, 0.46, 34.6, 0)], neon=1.3)


def scrappers():
    """The saw comes at you."""
    set_air(stops=((0.0, (0.003, 0.005, 0.010)), (0.28, (0.010, 0.030, 0.042)), (0.62, (0.008, 0.026, 0.040)), (1.0, (0.004, 0.010, 0.022))),
            glows=((0.66, 0.60, 0.20, 0.17, (1.25, 0.46, 0.085), 0.45), (0.40, 0.34, 0.6, 0.12, (0.05, 0.17, 0.20), 0.5)), density=0.16, start=3.6, seed=4.0)
    eye = Vector((0.10, -2.75, 0.50))

    def leap(p, a):
        lens = a.inside(eye)
        nudge(p, "Chest", pitch=-4)
        nudge(p, "Jaw", pitch=24)
        nudge(p, "ArmR", pitch=-42, roll=20, yaw=6)
        nudge(p, "ForearmR", pitch=-22, yaw=14)
        nudge(p, "ArmL", pitch=-74, roll=-46, yaw=-10)
        nudge(p, "ForearmL", pitch=-18, roll=-20)
        nudge(p, "ThighL", pitch=52, roll=-14)
        nudge(p, "ShinL", pitch=30)
        nudge(p, "ThighR", pitch=-22, roll=14)
        nudge(p, "ShinR", pitch=44)
        gaze(p, "Chest", lens, 0.7)

    def run(p, a):
        nudge(p, "Jaw", pitch=16)
        nudge(p, "ArmR", pitch=-40, roll=14)
        nudge(p, "ArmL", pitch=-50, roll=-20)
    hero = Actor("Scrapper", (0.06, -0.25, 0.70), yaw=-10, pitch=8, roll=-13, size=1.28, clip="fly", t=0.1, push=leap, pivot=(0, 0, 24), glow=1.15)
    hero.spin("Blade", (1, 0, 0), 26)
    Actor("Scrapper", (-1.02, 2.1, 0.0), yaw=14, size=1.15, clip="walk", t=0.22, push=run)
    Actor("Scrapper", (1.34, 2.9, 0.18), yaw=-16, pitch=10, size=1.15, clip="walk", t=0.70, push=run)
    deck(wet=0.75, seed=9)
    haze(0.030, colour=(0.8, 0.85, 0.9), forward=0.5, high=(9, 9, 7))
    lamp((1.6, 6.2, 2.7), (0.1, 0, 0.7), 1.0, 620, (1.0, 0.46, 0.12), haze=True)                     # the dock's lamp
    lamp((-2.4, 1.5, 1.8), (0, -0.2, 0.8), 0.35, 190, (0.08, 0.66, 1.0), tall=1.8)
    lamp((2.5, 1.1, 1.3), (0, -0.2, 0.7), 0.35, 150, (0.08, 0.62, 1.0), tall=1.6)
    lamp((-1.9, -2.9, 2.5), (0, -0.2, 0.75), 1.1, 82, (1.0, 0.95, 0.90))
    lamp((1.6, -2.4, 0.15), (0, -0.3, 0.7), 1.0, 12, (0.20, 0.55, 0.62))
    saw = hero.spot("Blade")
    sparks(saw + Vector((0.0, 0.03, -0.12)), (0.75, 0.25, 0.75), 34, 170, 2.6, seed=6, age=(0.03, 0.62), trail=0.045, width=0.0045)
    glint(saw + Vector((0.05, -0.05, -0.16)), 2.6, (1.0, 0.5, 0.15), 0.05)
    embers((-1.2, -1.9, 0.1), (1.3, 1.4, 1.7), 40, seed=8, size=0.006)
    Lens(eye, (0.05, 0, 0.66), 40, tilt=4.0).focus(hero.spot("Chest", (0, -10.5, 28)), 0.55)


def orbital():
    """Light hammers the deck."""
    set_air(stops=((0.0, (0.003, 0.004, 0.012)), (0.26, (0.022, 0.050, 0.110)), (0.62, (0.014, 0.018, 0.062)), (1.0, (0.012, 0.012, 0.045))),
            glows=((0.56, 0.32, 0.30, 0.13, (0.22, 0.95, 1.35), 0.4), (0.56, 0.62, 0.10, 0.60, (0.10, 0.42, 0.75), 0.3), (0.56, 1.02, 0.36, 0.11, (0.20, 0.62, 1.0), 0.7)),
            density=0.045, start=8.0, seed=9.0)
    eye, hit = Vector((0.0, -8.2, 0.95)), Vector((0.32, 2.2, 0.0))
    deck(wet=0.55, seed=12)

    def column(r, look, tall=30.0):
        bm = bmesh.new()
        bmesh.ops.create_cone(bm, segments=48, radius1=r, radius2=r * 0.92, depth=tall)
        me = bpy.data.meshes.new("Beam")
        bm.to_mesh(me)
        bm.free()
        me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
        me.materials.append(look)
        o = link("Beam", me, Matrix.Translation(hit + Vector((0, 0, tall / 2 - 0.02))))
        o.visible_shadow = False
        return o
    column(0.26, soft("Core", (0.86, 0.98, 1.0), 34.0, 0.8))
    column(0.62, soft("Sheath", (0.16, 0.72, 1.0), 3.4, 2.2, 0.85))
    column(1.15, soft("Halo", (0.05, 0.40, 1.0), 0.75, 2.6, 0.6))
    for z, power in ((0.35, 420), (1.4, 240), (3.0, 200), (5.4, 160)):
        glint(hit + Vector((0, 0, z)), power, (0.42, 0.86, 1.0), 0.28)
    ball(hit + Vector((0, 0, 0.12)), 1.0, soft("Splash", (0.75, 0.96, 1.0), 26.0, 1.4), squash=(1.05, 1.05, 0.46))

    def flung(a_):
        def push(p, a):
            for bone, turn in a_.items():
                nudge(p, bone, *turn)
        return push
    for name, at, yaw, pitch, roll, size, t in (("Gunbot", (-1.12, 0.2, 1.95), 40, -48, 38, 1.42, 0.2), ("Scrapper", (1.62, 0.6, 1.62), -60, 36, -52, 1.42, 0.6),
                                                ("Crusher", (1.24, 2.4, 3.20), 200, 30, 42, 1.52, 0.3), ("Scrapper", (-0.72, 2.6, 3.30), 150, 70, 20, 1.34, 0.1),
                                                ("Gunbot", (-1.95, 3.2, 0.95), -120, -20, -64, 1.10, 0.7)):
        Actor(name, at, yaw=yaw, pitch=pitch, roll=roll, size=size, clip="fly", t=t, pivot=(0, 0, 24), side=RED, glow=0.8, cuts=3)
    chips(hit + Vector((0, 0, 0.1)), (0, -0.25, 1), 78, 120, 3.2, (0.03, 0.20), seed=7, paint="dark")
    sparks(hit + Vector((0, 0, 0.15)), (0, -0.2, 1), 82, 260, 5.4, seed=8, age=(0.08, 0.75), trail=0.05, width=0.010, look=hot(ICE, 40.0, "Blue"))
    for i, (x, y, sx, sz) in enumerate(((-1.35, 0.2, 1.25, 0.55), (1.45, 0.1, 1.35, 0.60), (0.05, -0.9, 1.3, 0.38), (-2.7, 0.6, 1.2, 0.42), (2.9, 0.5, 1.2, 0.45))):
        puff(hit + Vector((x, y, sz * 0.55)), (sx, 0.9, sz), density=3.2, grain=2.4, seed=1.0 + i, rgb=(0.72, 0.80, 0.92))
    haze(0.012, forward=0.2, high=(14, 14, 16))
    lamp((-3.5, -4.0, 4.0), (0, 1, 1.5), 3.0, 60, (0.45, 0.35, 0.95))
    Lens(eye, (0.10, 2.2, 2.55), 38, tilt=-3.0).focus((-1.1, 0.2, 1.95), 0.55)


def troopers():
    """The first one opens fire."""
    set_air(stops=((0.0, (0.004, 0.003, 0.012)), (0.26, (0.045, 0.013, 0.066)), (0.58, (0.026, 0.013, 0.070)), (1.0, (0.006, 0.005, 0.026))),
            glows=((0.60, 0.56, 0.30, 0.18, (0.52, 0.045, 0.40), 0.5), (0.24, 0.62, 0.5, 0.2, (0.02, 0.09, 0.20), 0.5)), density=0.11, start=3.4, seed=2.0)
    eye = Vector((0.55, -2.9, 0.50))

    def fires(p, a):
        a.borrow("attack", 0.0, "Chest", "Head", "ArmL", "ArmR", "ForearmL", "ForearmR", "HandL", "HandR", "PadL", "PadR", "Gun", "Pack")
        nudge(p, "Chest", pitch=6)
        nudge(p, "Head", yaw=17, pitch=-3)
    hero = Actor("Trooper", (0.10, 0.0, 0.0), yaw=-35, size=1.0, clip="walk", t=0.02, push=fires, glow=1.2, floor=0.0)
    muzzle = hero.carried("Gun", "attack", 0.0, (-3.4, -29.6, 31.8))
    way = (muzzle - hero.carried("Gun", "attack", 0.0, (-3.4, -16.0, 31.8))).normalized()
    deck(wet=0.62, seed=21)
    haze(0.018, forward=0.45, high=(14, 14, 14))
    lens = Lens(eye, (0.05, 0, 0.62), 45, tilt=3.0).frame([hero], 0.15, 0.80).put(hero.spot("Eyes"), 0.56).focus(hero.spot("Eyes"), 1.1)
    Actor("Trooper", lens.ground(0.13, 4.7), yaw=-24, size=1.0, clip="walk", t=0.46, glow=1.5, floor=0.03, cuts=3)
    Actor("Trooper", lens.ground(0.90, 4.3), yaw=-40, size=1.0, clip="walk", t=0.80, glow=1.5, floor=0.0, cuts=3)
    city(lens, [(1, 0.06, 0.80, 17, 20), (5, 0.32, 0.68, 22, 40), (3, 0.94, 0.80, 16, -20), (4, 0.74, 0.66, 24, 10), (2, 1.04, 0.64, 22, 0), (4, -0.04, 0.62, 20, 30)], neon=1.4, dim=0.4)
    studio((0, 0, 0.65), 2.5, key=0.80, rim=1.25, under=(0.75, 0.10, 0.62), low=1.2)
    lamp((1.2, 7.0, 3.4), (0, 0, 0.7), 2.4, 560, (0.95, 0.14, 0.72), haze=True, floor=False)
    flash(muzzle, way, 0.36, seed=8, rgb=(0.08, 0.58, 1.0), strength=9, petals=10)
    glint(muzzle + way * 0.08 + Vector((0.03, -0.02, 0.05)), 5.0, (0.40, 0.84, 1.0), 0.05)
    sparks(muzzle, way, 46, 50, 3.0, seed=5, age=(0.02, 0.22), trail=0.03, width=0.004, look=hot(ICE, 30, "Pulse"))
    ribbons("Tracer", [([muzzle + way * a, muzzle + way * (a + 0.2), muzzle + way * (a + 0.4)], 0.007, 1.0) for a in (0.60, 1.25)], hot(ICE, 40, "Tracer"))
    embers((-1.2, -1.8, 0.2), (1.2, 1.6, 1.5), 40, seed=4, size=0.006, look=hot(((0.5, 0.03, 0.4), (0.9, 0.10, 0.7), (1.0, 0.6, 0.95)), 12, "Dust"))


def crusher():
    """One punch, and the tower goes."""
    set_air(stops=((0.0, (0.004, 0.003, 0.010)), (0.24, (0.034, 0.016, 0.050)), (0.60, (0.020, 0.013, 0.058)), (1.0, (0.005, 0.004, 0.022))),
            glows=((0.60, 0.58, 0.28, 0.20, (0.90, 0.27, 0.045), 0.5), (0.16, 0.60, 0.30, 0.24, (0.02, 0.14, 0.28), 0.5)), density=0.08, start=5.5, seed=5.0)
    eye = Vector((0.0, -5.4, 0.72))

    def punch(p, a):
        nudge(p, "Hips", pitch=5, yaw=-4, move=(0, -2.0, -1.0))
        nudge(p, "Chest", pitch=9, yaw=-24)
        nudge(p, "ArmL", pitch=-44, yaw=10)
        nudge(p, "ForearmL", pitch=-62, yaw=-6)
        nudge(p, "ArmR", pitch=34, roll=20)
        nudge(p, "ForearmR", pitch=-52)
        gaze(p, "Head", a.inside((0.5, -3.0, 1.35)), 0.85)
        nudge(p, "Jaw", pitch=16)
        nudge(p, "ThighL", pitch=-20)
        nudge(p, "ShinL", pitch=14)
        nudge(p, "ThighR", pitch=26)
        swell(p, "FistL", 1.12)
    hero = Actor("Crusher", (-0.92, 0.1, 0.0), yaw=54, size=2.05, clip="idle", t=0.0, push=punch, glow=1.2, floor=0.0)
    fist = hero.points(("FistL",))
    hit = Vector(fist[fist[:, 0].argsort()[-200:]].mean(0))
    tower = Actor("EnemyTower", (hit.x + 0.34, hit.y + 0.12, 0.0), yaw=-32, size=1.80, side=RED, glow=1.8)
    snapped(tower, hit + Vector((0.3, 0, 0.04)), (0.22, -0.10, 1.0), (4, 13, -8), (0.10, 0.0, 0.15))
    deck(wet=0.55, seed=31)
    haze(0.016, colour=(0.9, 0.82, 0.8), forward=0.4, high=(14, 14, 14))
    face = hero.spot("Head", (0, -16, 37))
    lens = Lens(eye, (0.0, 0, 1.30), 40, tilt=-4.0).frame([hero], 0.17, 0.672).put(face, 0.285).focus(face, 1.4)
    city(lens, [(2, 0.04, 0.60, 24, 20), (1, 0.22, 0.74, 26, 40), (5, 0.50, 0.58, 30, -20), (3, 0.94, 0.62, 28, 10)], neon=1.1, dim=0.4)
    studio(hero.spot("Chest"), 3.9, key=1.25, rim=1.1, under=(0.95, 0.35, 0.10), low=1.6)
    studio(tower.matrix @ Vector((0, 0, 62)), 2.6, key=0.55, rim=0.9, side=RED, low=0.8, under=(0.95, 0.35, 0.10))
    lamp((1.8, 6.5, 3.6), (0.2, 0, 1.4), 2.4, 620, (1.0, 0.42, 0.12), haze=True, floor=False)
    ball(hit + Vector((0.02, -0.12, 0)), 0.56, soft("Impact", (1.0, 0.46, 0.11), 3.4, 3.0))
    flash(hit + Vector((-0.02, -0.22, 0)), (0.1, -0.75, 0.25), 0.60, seed=9, rgb=(1.0, 0.44, 0.09), strength=11, petals=11, spread=88)
    glint(hit + Vector((-0.05, -0.32, 0.05)), 50, (1.0, 0.56, 0.20), 0.12)
    glint(hit + Vector((0.40, 0.0, 0.10)), 40, (1.0, 0.45, 0.12), 0.12)
    stone = wardrobe(RED, dim=1.5)
    chips(hit + Vector((0.1, -0.05, 0)), (0.10, -0.75, 0.35), 105, 190, 1.55, (0.02, 0.20), seed=7, paint="dark", dress=stone)
    chips(hit + Vector((0.32, 0.05, 0.05)), (0, 0, 1), 180, 60, 0.36, (0.09, 0.26), seed=9, paint="dark", dress=stone, flat=0.8)
    sparks(hit + Vector((0, -0.1, 0)), (0.05, -0.55, 0.30), 112, 420, 4.6, seed=8, age=(0.03, 0.42), trail=0.035, width=0.0065)
    puff(hit + Vector((0.45, 0.45, -0.05)), (0.85, 0.65, 0.75), density=2.2, grain=2.3, seed=2.0, rgb=(0.85, 0.74, 0.66))
    puff((hit.x + 0.35, hit.y + 0.2, 0.12), (1.4, 1.0, 0.34), density=2.0, grain=2.6, seed=4.0, rgb=(0.75, 0.70, 0.70))
    embers((-1.5, -2.6, 0.2), (1.6, 1.0, 2.7), 60, seed=4, size=0.009)


def drones():
    """Two gunners bank over the city."""
    set_air(stops=((0.0, (0.006, 0.004, 0.020)), (0.34, (0.060, 0.014, 0.090)), (0.50, (0.075, 0.020, 0.120)), (0.72, (0.022, 0.016, 0.075)), (1.0, (0.007, 0.007, 0.032))),
            glows=((0.56, 0.47, 0.6, 0.13, (0.85, 0.07, 0.62), 0.5), (0.38, 0.70, 0.32, 0.22, (0.03, 0.22, 0.42), 0.6)), density=0.045, start=5.0, seed=7.0)
    eye = Vector((0.12, -2.25, 5.72))

    def bank(p, a):
        gaze(p, "Eye", a.inside(eye), 0.5)
        nudge(p, "Guns", pitch=6)
        nudge(p, "Tail", pitch=-10, yaw=14)
        nudge(p, "Tail2", pitch=-10, yaw=10)
    near = Actor("Drone", (-0.04, 0.0, 6.0), yaw=-24, pitch=13, roll=23, size=1.42, clip="attack", t=0.06, push=bank, pivot=(0, 0, 38), glow=1.2)
    far = Actor("Drone", (1.02, 2.35, 6.86), yaw=-30, pitch=12, roll=26, size=1.42, clip="attack", t=0.50, push=bank, pivot=(0, 0, 38), glow=1.4, cuts=3)
    for d in (near, far):
        d.spin("RotorL", (0, 0, 1), 34)
        d.spin("RotorR", (0, 0, 1), 34)
    lens = Lens(eye, (0.05, 0, 5.92), 45, tilt=9.0).frame([near], 0.345, 0.80, 0.45).focus(near.spot("Eye", (0, -8, 38)), 1.5)
    city(lens, [(1, 0.05, 0.47, 11, 20), (3, 0.24, 0.36, 9, 40), (5, 0.42, 0.44, 15, 10), (4, 0.60, 0.38, 11, -20), (2, 0.80, 0.42, 10, 10), (1, 0.97, 0.50, 13, 30),
                (4, 0.14, 0.50, 20, 60), (2, 0.34, 0.50, 24, 0), (5, 0.70, 0.50, 22, 30), (3, 0.88, 0.52, 25, 0), (1, 0.52, 0.51, 27, 0), (5, 0.10, 0.26, 7, 0), (1, 0.66, 0.22, 7, 20), (4, 0.93, 0.27, 8, 50)],
         base=-3.0, neon=2.2, dim=0.6)
    haze(0.016, forward=0.4, low=(-16, -8, -3), high=(16, 26, 12))
    studio((0, 0, 6.0), 2.4, key=0.95, rim=1.25, under=(0.85, 0.12, 0.70), low=2.6)
    lamp((1.0, 9, 5.0), (0, 0, 6.0), 3.0, 900, (0.95, 0.12, 0.75), haze=True)
    studio(far.spot("Body"), 2.4, key=0.5, rim=0.8, low=1.2, under=(0.85, 0.12, 0.70))
    shots = []
    for d, power in ((near, 5.0), (far, 3.0)):
        for side, m in (("L", 1), ("R", -1)):
            tip, way = d.spot("Gun" + side, (3.9 * m, -9.0, 27.9)), d.way("Gun" + side, (0, -1, 0))
            flash(tip, way, 0.26, seed=5 + m, rgb=(0.10, 0.62, 1.0), strength=13)
            glint(tip + way * 0.08, power, (0.4, 0.85, 1.0), 0.04)
            shots += [([tip + way * a, tip + way * (a + 0.16), tip + way * (a + 0.32)], 0.0045, 1.0) for a in ((0.45, 1.15) if m > 0 else (0.80,))]
    ribbons("Tracers", shots, hot(ICE, 40, "Tracer"))
    embers((-1.4, -1.6, 5.2), (1.4, 1.6, 7.0), 40, seed=4, size=0.006, look=hot(ICE, 12, "Dust"))


def hazmat():
    """It paints the dark with fire."""
    set_air(stops=((0.0, (0.003, 0.005, 0.010)), (0.28, (0.010, 0.032, 0.046)), (0.62, (0.007, 0.026, 0.044)), (1.0, (0.003, 0.009, 0.022))),
            glows=((0.06, 0.48, 0.34, 0.20, (0.70, 0.20, 0.028), 0.5), (0.74, 0.62, 0.32, 0.25, (0.015, 0.15, 0.19), 0.5)), density=0.12, start=3.8, seed=6.0)
    eye = Vector((-0.10, -3.0, 0.50))

    def spray(p, a):
        nudge(p, "Chest", pitch=-6, yaw=-4)
        nudge(p, "Head", yaw=20, pitch=3)
    hero = Actor("Hazmat", (0.30, 0.0, 0.0), yaw=-40, size=1.12, clip="attack", t=0.22, push=spray, glow=1.3, floor=0.0)
    nozzle = hero.carried("Gun", "attack", 0.0, (-4.8, -27.0, 22.7))
    deck(wet=0.78, seed=41)
    haze(0.020, colour=(0.85, 0.85, 0.85), forward=0.4, high=(9, 10, 8))
    lens = Lens(eye, (0.0, 0, 0.55), 45, tilt=-3.5).frame([hero], 0.18, 0.775).put(hero.spot("Eyes"), 0.695).focus(hero.spot("Eyes"), 2.4)
    end = lens.point(-0.40, 0.50, 2.2)
    jet, reach = (end - nozzle).normalized(), (end - nozzle).length
    fire(nozzle - jet * 0.02, jet, reach, 0.80, seed=3.0, power=70, thick=9.0, torn=3.0, bend=0.16)
    for k, power in ((0.15, 3.0), (0.40, 8), (0.75, 12)):
        glint(nozzle + jet * reach * k + Vector((0, 0, 0.04)), power, (1.0, 0.40, 0.09), 0.14)
    studio(hero.spot("Chest"), 2.5, key=0.60, rim=1.15, under=(1.0, 0.36, 0.08), low=2.0)
    lamp((2.6, 6.0, 2.8), (0.2, 0, 0.7), 1.6, 260, (0.10, 0.60, 0.72), haze=True, floor=False)
    sparks(nozzle + jet * reach * 0.4, jet + Vector((0, 0, 0.5)), 50, 120, 1.9, seed=6, age=(0.05, 0.7), fall=-0.5, trail=0.03, width=0.0032)
    embers((-1.3, -1.9, 0.1), (1.2, 1.2, 1.7), 90, seed=8, size=0.005)


def turret():
    """It holds the trigger down, in the rain."""
    set_air(stops=((0.0, (0.003, 0.004, 0.010)), (0.26, (0.012, 0.032, 0.050)), (0.60, (0.010, 0.026, 0.054)), (1.0, (0.004, 0.009, 0.026))),
            glows=((0.26, 0.58, 0.32, 0.22, (0.02, 0.22, 0.30), 0.5), (0.78, 0.66, 0.20, 0.16, (0.75, 0.23, 0.04), 0.5)), density=0.10, start=3.6, seed=8.0, sheen=0.5)
    eye = Vector((0.30, -3.0, 0.62))
    gun = Actor("Turret", (-0.12, 0.0, 0.0), yaw=40, size=2.0, wet=0.6, glow=1.4)
    head = gun.objects["TurretHead"]
    joint, face = gun.matrix @ Vector((0, 0, 14.0)), gun.matrix.to_3x3().normalized().to_4x4()
    head.matrix_world = Matrix.Translation(joint) @ face @ turned(-21, 0, 0) @ face.inverted() @ Matrix.Translation(-joint) @ head.matrix_world
    tips = [head.matrix_world @ Vector((4.3 * m, -33.4, 17.4)) for m in (1, -1)]
    way = (head.matrix_world.to_3x3() @ Vector((0, -1, 0))).normalized()
    deck(wet=0.95, seed=51)
    haze(0.024, colour=(0.8, 0.88, 0.95), forward=0.4, high=(9, 10, 8))
    Lens(eye, (0.1, 0, 0.66), 45, tilt=4.0).frame([gun], 0.09, 0.69).put(tips[0], 0.765, 0.655).focus(head.matrix_world @ Vector((0, -11, 24)), 1.4)
    studio((0, 0, 0.7), 2.8, key=1.75, rim=1.5, under=(0.05, 0.40, 0.55), low=2.4)
    lamp((-2.6, 6.0, 3.0), (0, 0, 0.6), 1.8, 330, (0.16, 0.66, 0.85), haze=True, floor=False)
    lamp((-0.3, -0.6, 2.6), head.matrix_world @ Vector((0, 0, 20)), 0.8, 34, (0.75, 0.92, 1.0), floor=False)     # the sky on its wet back
    flash(tips[0], way, 0.60, seed=2, rgb=(1.0, 0.40, 0.07), strength=11, petals=9, spread=64)
    flash(tips[1], way, 0.24, seed=4, rgb=(1.0, 0.34, 0.05), strength=8, petals=6, spread=55)
    glint(tips[0] + way * 0.14, 26, (1.0, 0.52, 0.16), 0.08)
    glint(tips[1] + way * 0.08, 7, (1.0, 0.52, 0.16), 0.06)
    shots = [([tips[i] + way * a, tips[i] + way * (a + 0.2), tips[i] + way * (a + 0.4)], 0.009, 1.0) for i, a in ((0, 0.95), (1, 0.55), (1, 1.45))]
    ribbons("Tracers", shots, hot(FIRE, 40, "Tracer"))
    sparks(tips[0], way, 40, 90, 3.6, seed=3, age=(0.02, 0.25), trail=0.03, width=0.005)
    breech = head.matrix_world @ Vector((-8.5, -5.0, 19.0))
    glint(breech + Vector((0.10, -0.45, 0.35)), 3.5, (1.0, 0.62, 0.25), 0.06)
    brass(breech, (0.10, -0.62, 1.0), 26, 24, 2.3, seed=4, size=0.070, age=(0.05, 0.62), fall=5.0)
    rain((-1.7, -2.2, -0.2), (1.8, 3.4, 2.6), 900, seed=4, length=0.34, slant=(0.13, 0.03), strength=0.55, width=0.0022)
    drops, crowns = random.Random(6), []
    top = gun.points(every=9)
    for _ in range(170):   # it breaks on the gun
        p = Vector(top[drops.randrange(len(top))])
        d = Vector((drops.gauss(0, 0.6), drops.gauss(0, 0.6), 1)) * drops.uniform(0.008, 0.026)
        crowns.append(([p, p + d * 0.6, p + d], 0.0020, 0.6))
    ribbons("Splashes", crowns, material("Splash", lambda s: s.add("Emission", {"Color": (0.5, 0.75, 0.9, 1), "Strength": 0.6})))


def buzzsaw():
    """It comes rolling, and they jump."""
    set_air(stops=((0.0, (0.004, 0.003, 0.008)), (0.26, (0.040, 0.018, 0.022)), (0.60, (0.018, 0.016, 0.030)), (1.0, (0.005, 0.007, 0.020))),
            glows=((0.50, 0.50, 0.42, 0.22, (0.90, 0.30, 0.05), 0.5), (0.16, 0.72, 0.34, 0.20, (0.01, 0.10, 0.15), 0.5)), density=0.12, start=4.0, seed=3.0, fill=(0.40, 0.40, 0.52), light=0.06, sheen=1.3)
    eye = Vector((0.24, -3.1, 0.38))
    drum = Actor("Buzzsaw", (-0.10, 0.0, 0.80), yaw=34, roll=-7, size=4.0, glow=1.2)
    drum.spin("root", (1, 0, 0), -3.2)

    def dodge(p, a):
        nudge(p, "ArmL", roll=-46, pitch=-30)
        nudge(p, "ArmR", roll=40, pitch=-40)
        nudge(p, "ThighL", pitch=-46, roll=-12)
        nudge(p, "ThighR", pitch=34)
        nudge(p, "Head", pitch=6, yaw=-24)
    deck(wet=0.60, seed=61)
    haze(0.024, colour=(0.95, 0.86, 0.78), forward=0.45, high=(9, 10, 8))
    lens = Lens(eye, (0.10, 0, 0.78), 45, tilt=-7.0).frame([drum], 0.185, 0.585, 0.46).focus(drum.matrix @ Vector((4, -9, 1)), 1.1)
    prey = Actor("Gunbot", lens.point(0.60, 0.775, 4.0), yaw=-30, pitch=-6, roll=24, size=1.55, clip="fly", t=0.15, push=dodge, pivot=(0, 0, 24), side=RED, glow=1.6, cuts=3)
    studio((0, 0, 0.8), 2.8, key=0.80, rim=1.2, under=(1.0, 0.40, 0.10), low=2.4)
    lamp((0.8, 6.5, 2.6), (0, 0, 0.8), 1.8, 420, (1.0, 0.44, 0.12), haze=True)
    studio(prey.spot("Chest"), 2.0, key=0.75, rim=1.4, side=RED, low=1.6, under=(1.0, 0.40, 0.10))
    for i, x in enumerate((-9.6, 0.0, 9.6)):
        p = drum.matrix @ Vector((x, 0, 0))
        p.z = 0.03
        way = drum.way("root", (0, -1, 0))
        sparks(p, way + Vector((0.55 * (i - 1), 0, 0.42)), 30, 230, 4.2, seed=6 + i, age=(0.02, 0.55), fall=3.6, trail=0.045, width=0.0058)
        sparks(p, Vector((0.9 * (i - 1), 0.5, 0.75)), 40, 110, 3.4, seed=16 + i, age=(0.02, 0.6), fall=3.2, trail=0.045, width=0.0050)
        glint(p + way * 0.10 + Vector((0, 0, 0.06)), 7, (1.0, 0.50, 0.15), 0.05)
    embers((-1.5, -2.3, 0.1), (1.6, 1.4, 1.9), 60, seed=8, size=0.007)


def gunship():
    """It drops out of the clouds at you."""
    set_air(stops=((0.0, (0.012, 0.004, 0.026)), (0.22, (0.055, 0.012, 0.085)), (0.48, (0.020, 0.014, 0.066)), (1.0, (0.004, 0.005, 0.024))),
            glows=((0.55, 0.62, 0.26, 0.17, (0.05, 0.42, 0.78), 0.6), (0.45, 0.20, 0.7, 0.10, (0.50, 0.035, 0.34), 0.5)), density=0.05, start=6.0, seed=4.0)
    eye = Vector((-0.50, -6.4, 9.0))
    ship = Actor("ShipPlayer", (0.0, 0.0, 10.0), yaw=-15, pitch=20, roll=-33, size=2.0, glow=1.3, pivot=(0, 0, 2))
    up = ship.way("root", (0, 0, 1))
    for side in (-1, 1):
        centre = ship.matrix @ Vector((25.2 * side, 2.8, 0.8))
        fan_ = ship.objects["FanL" if side < 0 else "FanR"]
        fan_.matrix_world = Matrix.Translation(centre) @ Matrix.Rotation(0.4 * side, 4, up) @ Matrix.Translation(-centre) @ fan_.matrix_world
        ball(centre - up * 0.14, 0.27, soft("Thrust", (0.04, 0.42, 1.0), 6.0, 3.2), squash=(1, 1, 1.5), turn=(20, -33, -15))
        beam(centre - up * 0.12, -up + Vector((0, 0.08, 0)), 1.5, 0.40, rgb=(0.04, 0.42, 1.0), strength=1.1, narrow=0.25, fade=2.4)
        glint(centre - up * 0.34, 13, (0.12, 0.62, 1.0), 0.18)
    lens = Lens(eye, (0.0, 0, 9.85), 40, tilt=3.0).frame([ship], 0.375, 0.875, 0.50).focus(ship.matrix @ Vector((0, -20, 6)), 2.2)
    nose = ship.matrix @ Vector((0, -28.4, -4.4))
    way = (lens.point(0.20, 0.0, 4.2) - nose).normalized()
    beam(nose, way, 3.6, 0.66, rgb=(0.70, 0.90, 1.0), strength=0.85, narrow=0.03, fade=1.2, edge=1.4)
    ball(nose + way * 0.02, 0.055, soft("Lamp", (0.85, 0.97, 1.0), 40.0, 1.2))
    glint(nose + way * 0.25, 5, (0.7, 0.92, 1.0), 0.06)
    city(lens, [(1, 0.06, 0.33, 26, 20), (3, 0.22, 0.27, 22, 40), (5, 0.38, 0.30, 30, 10), (4, 0.60, 0.28, 24, -20), (2, 0.78, 0.31, 27, 10), (1, 0.95, 0.34, 25, 30)], base=-2.0, neon=1.8, dim=0.5)
    for x, y, far, size, seed in ((0.04, 0.47, 9.4, (2.0, 1.3, 1.05), 1.0), (0.96, 0.41, 9.6, (2.2, 1.4, 1.15), 2.0), (0.48, 0.30, 10.5, (2.8, 1.4, 0.75), 3.0),
                                  (0.02, 0.86, 9.4, (1.7, 1.2, 1.00), 4.0), (0.98, 0.66, 9.2, (1.6, 1.2, 1.00), 5.0), (0.99, 0.16, 4.6, (0.80, 0.6, 0.34), 6.0)):
        puff(lens.point(x, y, far), size, density=2.0, grain=1.05, seed=seed, rgb=(0.80, 0.80, 0.94), cut=0.40, sharp=0.75, forward=0.35, fluff=3.6)
    haze(0.006, forward=0.4, low=(-14, -7, 2), high=(14, 20, 20))
    studio(ship.matrix @ Vector((0, 0, 4)), 3.8, key=0.85, rim=1.35, under=(0.90, 0.12, 0.72), low=2.4)
    lamp((1.0, 7.0, 11.6), (0, 0, 9.8), 2.6, 330, (0.16, 0.62, 1.0), haze=True)
    lamp((-0.4, 3.6, 5.6), (0, 2.5, 9.0), 3.4, 150, (0.95, 0.12, 0.72), haze=True)
    embers((-1.6, -2.6, 8.4), (1.6, 1.4, 11.4), 34, seed=4, size=0.008, look=hot(ICE, 12, "Dust"))


def mech():
    """Thirty tons, and it kicks."""
    set_air(stops=((0.0, (0.004, 0.003, 0.010)), (0.24, (0.034, 0.014, 0.060)), (0.58, (0.022, 0.014, 0.066)), (1.0, (0.006, 0.005, 0.026))),
            glows=((0.66, 0.62, 0.30, 0.22, (0.05, 0.30, 0.58), 0.55), (0.10, 0.50, 0.32, 0.20, (0.70, 0.21, 0.035), 0.5)), density=0.08, start=5.5, seed=10.0)
    eye = Vector((-0.55, -4.6, 2.05))

    def kick(p, a):
        nudge(p, "Pod", pitch=13, roll=-4)
        nudge(p, "GunR", pitch=-1)
        nudge(p, "GunL", pitch=8)
        nudge(p, "Pilot", yaw=10, pitch=4)
    hero = Actor("Mech", (0.16, 0.0, 0.0), yaw=-27, size=1.6, clip="attack", t=0.15, push=kick, glow=1.9, floor=0.0)
    muzzle, back = hero.spot("BarrelR", (-17.2, -20.4, 48.0)), hero.spot("BarrelR", (-17.2, -8.0, 48.0))
    way = (muzzle - back).normalized()
    deck(wet=0.45, seed=71)
    haze(0.016, colour=(0.88, 0.84, 0.86), forward=0.4, high=(12, 12, 12))
    face = hero.spot("Pilot", (0, -8, 50))
    lens = Lens(eye, (0.0, 0, 1.20), 42, tilt=3.0).frame([hero], 0.13, 0.845).put(face, 0.575).focus(face, 1.6)
    city(lens, [(1, 0.92, 0.74, 24, 20), (3, 0.78, 0.62, 28, 40), (5, 0.32, 0.64, 30, 10), (2, 0.08, 0.66, 26, 10), (4, 1.02, 0.60, 22, 0)], neon=1.3, dim=0.4)
    studio(hero.spot("Pod"), 3.7, key=0.85, rim=1.2, under=(0.95, 0.40, 0.12), low=1.6)
    lamp((1.6, 7.0, 3.8), (0, 0, 1.2), 2.4, 560, (0.14, 0.58, 1.0), haze=True, floor=False)
    flash(muzzle, way, 0.52, seed=6, rgb=(1.0, 0.40, 0.07), strength=11, petals=9, spread=58)
    glint(muzzle + way * 0.16, 28, (1.0, 0.54, 0.18), 0.08)
    turn = way.to_track_quat("Z", "Y").to_matrix().to_4x4()
    for k, r, thick, thickness in ((0.80, 0.50, 0.20, 9.0), (0.30, 0.30, 0.26, 5.0)):     # the ring it blows, and the one after it
        o = puff((0, 0, 0), (r, r, r), density=thickness, grain=2.2, seed=2.0 + k, rgb=(0.95, 0.88, 0.82), ring=thick, cut=0.22, sharp=0.25)
        o.matrix_world = Matrix.Translation(muzzle + way * k) @ turn @ Matrix.Scale(r, 4)
    for x, y, sx, sy, sz, seed in ((-0.75, -0.35, 0.95, 0.7, 0.30, 1.0), (0.95, -0.25, 0.95, 0.75, 0.32, 2.0), (0.1, 0.8, 1.6, 0.8, 0.40, 3.0), (0.15, -0.95, 0.9, 0.5, 0.16, 4.0)):
        puff((0.1 + x, y, sz * 0.45), (sx, sy, sz), density=2.6, grain=2.6, seed=seed, rgb=(0.80, 0.74, 0.74))
    sparks(muzzle, way, 44, 90, 4.0, seed=3, age=(0.02, 0.28), trail=0.03, width=0.006)
    chips((0.15, -0.2, 0.05), (0, -0.2, 1), 74, 46, 0.85, (0.012, 0.06), seed=7, paint="dark")
    embers((-1.7, -2.4, 0.1), (1.7, 1.4, 2.6), 46, seed=8, size=0.008)


def emp():
    """Everything in the dome goes dead."""
    set_air(stops=((0.0, (0.004, 0.004, 0.014)), (0.24, (0.022, 0.016, 0.070)), (0.62, (0.016, 0.012, 0.062)), (1.0, (0.006, 0.005, 0.028))),
            glows=((0.50, 0.44, 0.40, 0.26, (0.06, 0.20, 0.62), 0.5), (0.50, 0.24, 0.7, 0.08, (0.05, 0.22, 0.60), 0.4)), density=0.06, start=7.0, seed=12.0)
    eye, centre, r = Vector((0.0, -5.6, 1.15)), Vector((0.0, 0.5, 0.0)), 2.12
    dead = dict(side=RED, glow=0.10)

    def gun_stuck(p, a):
        nudge(p, "Head", pitch=14, roll=16)
        nudge(p, "ArmL", roll=-34, pitch=-26)
        nudge(p, "ForearmL", pitch=-20)

    def saw_stuck(p, a):
        nudge(p, "Jaw", pitch=20)
        nudge(p, "ArmR", roll=26, pitch=-60)
        nudge(p, "ArmL", roll=-36, pitch=-40)
    one = Actor("Gunbot", (-0.70, -0.55, 0.0), yaw=24, roll=-7, size=2.15, clip="attack", t=0.05, push=gun_stuck, floor=0.0, **dead)
    two = Actor("Scrapper", (0.74, -0.35, 0.0), yaw=-24, roll=8, size=2.1, clip="attack", t=0.45, push=saw_stuck, floor=0.0, **dead)
    deck(wet=0.60, seed=81)
    haze(0.014, forward=0.2, high=(12, 12, 12))
    lens = Lens(eye, (0.0, 0, 1.3), 42, tilt=0.0).focus((0.0, 0.2, 1.0), 1.6)
    lens.data.lens = 36 * 1.05
    lens.put(centre, 0.5, 0.315)
    dome(centre, r, strength=1.5)
    rng = random.Random(4)
    skin = []
    for k in range(9):     # over the dome's skin, from near its top to the floor
        turn, drift = 2 * math.pi * (k + 0.5 + rng.uniform(-0.25, 0.25)) / 9, rng.uniform(-0.6, 0.6)
        path = []
        for i in range(9):
            down = math.radians(6 + 84 * i / 8 * rng.uniform(0.9, 1.04))
            a = turn + drift * i / 8 + rng.gauss(0, 0.05)
            path.append(centre + Vector((math.sin(down) * math.cos(a), math.sin(down) * math.sin(a), max(0.0, math.cos(down)))) * r)
        line = []
        for a, b in zip(path, path[1:]):
            line += [centre + (q - centre).normalized() * r * 1.004 for q in zigzag(a, b, 0.20, rng, 3)[:-1]]
        skin.append((line, rng.uniform(0.007, 0.014), rng.uniform(0.7, 1.0)))
    ribbons("Skin", skin, hot(ICE, 34, "Skin"))
    out = []
    for a in (-0.35, -1.1, -2.1, -2.75):      # and out across the floor
        d = Vector((math.cos(a), math.sin(a), 0))
        out.append((centre + d * r + Vector((0, 0, 0.02)), centre + d * (r + rng.uniform(0.5, 1.2)) + Vector((rng.gauss(0, 0.2), 0, 0.03))))
    bolts(out, 0.010, 0.16, 5, 1, hot(ICE, 30, "Floor"))
    top = centre + Vector((0, 0, r))
    bolts([(top, top + Vector((x, 0.0, z))) for x, z in ((-0.75, 0.75), (0.25, 1.0), (0.95, 0.55))], 0.012, 0.20, 6, 3, hot(ICE, 34, "Up"))
    core = centre + Vector((0.02, 0.35, 0.80))
    ball(core, 0.42, soft("Core", (0.35, 0.78, 1.0), 10.0, 2.4))
    ball(core, 0.15, soft("Heart", (0.85, 0.97, 1.0), 50.0, 1.4))
    glint(core, 100, (0.28, 0.66, 1.0), 0.15, haze=False)
    glint(centre + Vector((0, 0.9, 1.5)), 60, (0.25, 0.55, 1.0), 0.3, haze=False)
    bolts([(core, one.spot("Head")), (core, two.spot("Chest")), (core, core - Vector((0.1, 0, 0.8)))], 0.013, 0.16, 8, 1, hot(ICE, 36, "Hit"))
    crawling(one, 5, seed=3, reach=(0.45, 0.95), width=0.0095, look=hot(ICE, 34, "Crawl"))
    crawling(two, 5, seed=4, reach=(0.45, 0.95), width=0.0095, look=hot(ICE, 34, "Crawl"))
    studio((0, 0.2, 1.0), 4.2, key=0.30, rim=0.55, side=(0.20, 0.42, 1.0), low=1.0, under=(0.30, 0.45, 1.0))
    sparks(core, (0, -0.1, 1), 88, 90, 3.0, seed=8, age=(0.05, 0.6), trail=0.03, width=0.006, look=hot(ICE, 26, "Blue"))


def hack():
    """Its mind pours out, and it is yours."""
    set_air(stops=((0.0, (0.005, 0.003, 0.014)), (0.30, (0.036, 0.008, 0.050)), (0.62, (0.018, 0.010, 0.056)), (1.0, (0.005, 0.005, 0.024))),
            glows=((0.70, 0.62, 0.30, 0.24, (0.02, 0.30, 0.48), 0.5), (0.16, 0.44, 0.34, 0.26, (0.50, 0.025, 0.24), 0.5)), density=0.10, start=3.2, seed=14.0)
    eye = Vector((-0.42, -2.6, 0.98))

    def jerk(p, a):
        nudge(p, "Chest", pitch=-9, yaw=6)
        nudge(p, "Neck", pitch=-16, roll=-10)
        nudge(p, "Neck2", pitch=-8, roll=-6)
        nudge(p, "Head", pitch=-20, roll=-14, yaw=4)
        nudge(p, "LidT", pitch=-14)
        nudge(p, "LidB", pitch=12)
        nudge(p, "ArmL", roll=-52, pitch=-22)
        nudge(p, "ForearmL", pitch=-34, roll=-14)
        nudge(p, "HandL", pitch=-20)
        nudge(p, "ArmR", roll=34, pitch=14)
        nudge(p, "Whip", pitch=-16, roll=-18)
    bot = Actor("Gunbot", (0.0, 0.0, 0.0), yaw=-20, size=1.5, clip="idle", t=0.0, push=jerk, side=RED, hacked=(0.86, CYAN), glow=1.25)
    deck(wet=0.5, seed=91)
    haze(0.020, colour=(0.85, 0.8, 1.0), forward=0.35, high=(9, 9, 8))
    face = bot.spot("Eye", (0, -9, 38.2))
    Lens(eye, (0, 0, 0.92), 50, tilt=4.0).frame([bot], 0.27, 0.80, only=("Head", "Chest")).put(face, 0.42, 0.62).focus(face, 1.0)
    studio((0, 0, 0.95), 2.5, key=0.62, rim=0.95, side=RED, low=1.2, under=(0.70, 0.08, 0.60), left=0.4)
    lamp((1.6, 0.9, 1.7), (0, 0, 1.15), 0.35, 60, CYAN, tall=1.2, floor=False)
    lamp((0.8, 6.0, 2.6), (0, 0, 1.0), 1.8, 260, (0.12, 0.60, 0.95), haze=True, floor=False)
    top = bot.spot("Head", (0.0, 0.5, 43.0))
    path = [(top, 0.05), (top + Vector((0.02, 0.0, 0.20)), 0.07), (top + Vector((0.22, -0.12, 0.33)), 0.11), (top + Vector((0.50, -0.36, 0.24)), 0.19), (top + Vector((0.72, -0.72, -0.10)), 0.30), (top + Vector((0.80, -1.1, -0.55)), 0.42)]

    def lit(s):
        heat = s.add("Attribute", attribute_name="heat", out="Fac")
        col = s.mix(s.span(heat, 0.45, 0.75), s.mix(s.span(heat, 0.05, 0.40), (1.0, 0.05, 0.40), (0.60, 0.16, 1.0)), (0.08, 0.72, 1.0))
        return s.add("Emission", {"Color": col, "Strength": 1.9})
    squares(path, 620, 0.024, material("Data", lit), eye, seed=3)
    ball(top, 0.13, soft("Leak", (1.0, 0.25, 0.70), 14.0, 1.8))
    glint(top + Vector((0.08, -0.12, 0.14)), 3.2, (1.0, 0.20, 0.65), 0.06)
    glint(top + Vector((0.45, -0.45, 0.15)), 4.0, (0.25, 0.62, 1.0), 0.10)
    bolts([(top + Vector((0, 0, -0.02)), top + Vector((x, y, z))) for x, y, z in ((-0.26, -0.05, 0.20), (0.18, -0.10, 0.26), (-0.10, -0.10, 0.30))], 0.0045, 0.2, 5, 2, hot(((1.0, 0.05, 0.42), (0.6, 0.3, 1.0), (0.7, 0.9, 1.0)), 26, "Leak arcs"))


def bumper():
    """It ran into the wrong thing."""
    set_air(stops=((0.0, (0.005, 0.003, 0.014)), (0.26, (0.062, 0.010, 0.052)), (0.58, (0.030, 0.012, 0.074)), (1.0, (0.006, 0.006, 0.032))),
            glows=((0.34, 0.42, 0.42, 0.24, (0.80, 0.05, 0.42), 0.5), (0.84, 0.74, 0.30, 0.22, (0.02, 0.26, 0.44), 0.5)), density=0.10, start=3.8, seed=21.0, sheen=1.0)
    eye = Vector((0.16, -3.2, 1.02))
    pad = Actor("Bumper", (0.0, 0.0, 0.0), yaw=12, size=1.55, glow=1.5)
    hit = Vector((0.62, -0.42, 0.0)).normalized()
    # The cap is down on the side it was hit.
    cap, joint = pad.objects["BumperCap"], pad.matrix @ Vector((0, 0, 15.5))
    cap.matrix_world = (Matrix.Translation(joint - Vector((0, 0, 0.05))) @ Matrix.Rotation(math.radians(11), 4, Vector((-hit.y, hit.x, 0)))
                        @ Matrix.Translation(-joint) @ cap.matrix_world)

    def flung(p, a):
        nudge(p, "Jaw", pitch=26)
        nudge(p, "Chest", pitch=-8, yaw=8)
        nudge(p, "ArmL", roll=-58, pitch=-46)
        nudge(p, "ArmR", roll=46, pitch=-62)
        nudge(p, "ForearmL", pitch=-14)
        nudge(p, "ThighL", pitch=-44, roll=-16)
        nudge(p, "ThighR", pitch=36, roll=12)
        nudge(p, "ShinL", pitch=34)
    deck(wet=0.72, seed=71)
    haze(0.022, colour=(0.95, 0.82, 0.95), forward=0.4, high=(9, 10, 8))
    lens = Lens(eye, (0.05, 0, 0.9), 45, tilt=-5.0).frame([pad], 0.150, 0.500, 0.44)
    prey = Actor("Scrapper", lens.point(0.60, 0.685, 2.75), yaw=-20, pitch=-24, roll=34, size=1.30, clip="fly", t=0.12, push=flung, pivot=(0, 0, 20), side=RED, glow=1.6)
    lens.focus(prey.spot("Chest"), 1.6)
    studio((0, 0, 0.5), 2.6, key=0.95, rim=1.35, under=(0.90, 0.12, 0.55), low=2.2)
    studio(prey.spot("Chest"), 2.0, key=0.90, rim=1.5, side=RED, low=1.4, under=(0.10, 0.50, 1.0))
    lamp((-1.2, 6.5, 2.4), (0, 0, 0.8), 2.0, 420, (1.0, 0.16, 0.55), haze=True)
    at = pad.matrix @ Vector((0, 0, 20.5)) + hit * 0.71
    away = (prey.spot("Chest") - at).normalized()
    ball(at, 0.17, soft("Blow", (0.75, 0.95, 1.0), 34.0, 1.6))
    ball(at, 0.40, soft("Halo", (0.20, 0.62, 1.0), 1.9, 3.0))
    glint(at + away * 0.12, 26, (0.55, 0.85, 1.0), 0.06)
    sparks(at, away, 62, 190, 3.6, seed=3, age=(0.02, 0.42), trail=0.04, width=0.0055, look=hot(ICE, 34, "Blue"))
    sparks(at, away + Vector((0, 0, 0.3)), 84, 60, 2.6, seed=5, age=(0.04, 0.5), trail=0.03, width=0.005)
    # The way it came off it: streaks that run along after it.
    rng, trail = random.Random(5), []
    side = away.cross(Vector((0, 1, 0))).normalized()
    for k in range(13):
        off = side * rng.uniform(-0.34, 0.34) + Vector((0, rng.uniform(0.0, 0.4), 0))
        a, b = rng.uniform(0.10, 0.35), rng.uniform(0.55, 0.95)
        trail.append(([at + off * (0.35 + 0.65 * q) + away * (a + (b - a) * q) for q in (0, 0.25, 0.5, 0.75, 1.0)], rng.uniform(0.004, 0.010), rng.uniform(0.35, 0.8)))
    ribbons("Trail", trail, hot(ICE, 15, "Trail"))
    # And a ring of light that runs out from it over the deck.
    ring = [Vector((math.cos(q) * 1.27, math.sin(q) * 1.27, 0.02)) for q in (2 * math.pi * i / 72 for i in range(73))]
    ribbons("Ring", [(ring[i:i + 13], 0.016, 0.85) for i in range(0, 60, 12)], hot(ICE, 24, "Ring"))
    chips(at, away, 60, 26, 1.1, size=(0.02, 0.07), seed=4, dress=wardrobe(side=RED, armour=GUNMETAL))
    embers((-1.5, -2.0, 0.1), (1.6, 1.4, 2.3), 46, seed=8, size=0.006, look=hot(ICE, 12, "Dust"))


def magnet():
    """Nobody walks away from it."""
    set_air(stops=((0.0, (0.004, 0.004, 0.016)), (0.26, (0.026, 0.014, 0.084)), (0.62, (0.016, 0.014, 0.070)), (1.0, (0.005, 0.006, 0.030))),
            glows=((0.50, 0.44, 0.46, 0.28, (0.12, 0.14, 0.72), 0.5), (0.20, 0.74, 0.30, 0.20, (0.34, 0.04, 0.46), 0.5)), density=0.08, start=4.6, seed=23.0, sheen=0.8)
    eye, centre = Vector((0.0, -4.5, 1.55)), Vector((0.0, 0.15, 0.0))
    coil = Actor("Magnet", centre, yaw=14, size=1.55, glow=1.9)
    coil.spin("MagnetRing", (0, 0, 1), 16)
    lamp_at = coil.matrix @ Vector((0, 0, 34))
    dragged = dict(side=RED, glow=1.5)

    def grabs(p, a):
        nudge(p, "ArmL", roll=-50, pitch=-44)
        nudge(p, "ArmR", roll=40, pitch=-66)
        nudge(p, "ForearmL", pitch=-20)
        nudge(p, "Head", pitch=-12, yaw=10)
        nudge(p, "ThighL", pitch=-30)
        nudge(p, "ThighR", pitch=18)

    def snaps(p, a):
        nudge(p, "Jaw", pitch=24)
        nudge(p, "ArmL", roll=-60, pitch=-52)
        nudge(p, "ArmR", roll=52, pitch=-40)
        nudge(p, "ThighL", pitch=-36)
        nudge(p, "ThighR", pitch=22)
    deck(wet=0.66, seed=73)
    haze(0.018, colour=(0.82, 0.84, 1.0), forward=0.3, high=(11, 11, 10))
    lens = Lens(eye, (0.0, 0, 1.15), 42, tilt=3.0).frame([coil], 0.235, 0.545, 0.5).focus(lamp_at, 1.6)
    # All of them on their way in, feet off the floor, leaning to it.
    one = Actor("Gunbot", (-0.90, -0.50, 0.17), yaw=52, pitch=-6, roll=22, size=1.35, clip="held", t=0.1, push=grabs, **dragged)
    two = Actor("Scrapper", (0.90, -0.60, 0.22), yaw=-46, pitch=-8, roll=-24, size=1.35, clip="fly", t=0.3, push=snaps, **dragged)
    three = Actor("Drone", lens.point(0.60, 0.805, 4.7), yaw=-14, pitch=-22, roll=-20, size=1.35, clip="fly", t=0.2, pivot=(0, 0, 38), **dragged)
    studio((0, 0, 0.8), 3.2, key=0.85, rim=1.1, under=(0.30, 0.30, 1.0), low=1.8)
    for bot in (one, two):
        studio(bot.spot("Chest"), 2.0, key=0.55, rim=1.2, side=RED, low=1.2, under=(0.30, 0.40, 1.0))
    studio(three.spot("Body"), 2.0, key=0.55, rim=1.3, side=RED, low=1.6, under=(0.30, 0.40, 1.0))
    lamp((0.4, 7.0, 3.0), (0, 0, 1.0), 2.4, 420, (0.30, 0.26, 1.0), haze=True)
    ball(lamp_at, 0.20, soft("Core", (0.62, 0.88, 1.0), 40.0, 1.5))
    ball(lamp_at, 0.62, soft("Halo", (0.22, 0.40, 1.0), 2.2, 2.8))
    glint(lamp_at + Vector((0, -0.25, 0.25)), 46, (0.45, 0.62, 1.0), 0.10)
    # The field: out of its crown, over, and down to the deck all round.
    rng, field = random.Random(7), []
    for k in range(18):
        a = 2 * math.pi * (k + rng.uniform(-0.3, 0.3)) / 18
        out = Vector((math.cos(a), math.sin(a), 0))
        for reach in (1.15, 1.95, 2.9):
            reach *= rng.uniform(0.9, 1.1)
            line = []
            for i in range(27):
                down = math.radians(7 + 86 * i / 26)
                r = reach * math.sin(down) ** 2
                line.append(centre + Vector((0, 0, 0.62 * (1 - i / 26))) + out * (r * math.sin(down)) + Vector((0, 0, max(0.0, r * math.cos(down)) * 1.15 + 0.01)))
            start = rng.randrange(0, 9)
            field.append((line[start:start + rng.randrange(11, 19)], rng.uniform(0.0035, 0.0085), rng.uniform(0.45, 0.95) * (1.1 - 0.18 * reach)))
    ribbons("Field", field, hot(((0.10, 0.06, 0.80), (0.16, 0.42, 1.0), (0.72, 0.92, 1.0)), 20, "Field"))
    # Loose metal goes the same way.
    chips(centre + Vector((0, 0, 0.55)), (0, 0, 0.15), 170, 54, 2.0, size=(0.02, 0.075), seed=6, paint="steel", flat=0.45)
    bolts([(lamp_at, one.spot("Chest")), (lamp_at, two.spot("Chest")), (lamp_at, three.spot("Body"))], 0.009, 0.15, 9, 2, hot(ICE, 26, "Arc"))
    embers((-1.8, -2.2, 0.1), (1.8, 1.6, 2.6), 50, seed=9, size=0.006, look=hot(ICE, 12, "Dust"))


CARDS = {f.__name__: f for f in (troopers, scrappers, hazmat, drones, gunship, crusher, mech, titan, turret, orbital, emp, hack, buzzsaw, bumper, magnet)}
SHOTS = {"draft": (0.5, 1, 28), "half": (0.75, 1, 64), "final": (2.0, 2, 96)}      # how big it's rendered, how much that's shrunk, samples


# MARK: The portraits

def snarl(p, a):
    nudge(p, "Jaw", pitch=15)
    nudge(p, "ArmR", pitch=-62, roll=16)
    nudge(p, "ForearmR", pitch=-40, yaw=-20)
    nudge(p, "HandR", yaw=38)


def stare(p, a):
    nudge(p, "Head", pitch=7)


def shut(p, a):
    nudge(p, "Head", pitch=4)
    nudge(p, "LidT", pitch=7)


def bay(p, a):
    nudge(p, "Head", pitch=5)
    nudge(p, "Jaw", pitch=12)


# name: (the middle of its picture, how much shows either way of it (mm), clip, moment, what's done to it on top, nose down)
FACES = {"Gunbot": ((0, -2.0, 35.0), 11.6, "idle", 0.0, shut, 0), "Scrapper": ((0, -2.0, 27.5), 16.5, "idle", 0.0, snarl, 0),
         "Hazmat": ((0, -1.0, 36.0), 14.6, "idle", 0.0, stare, 0), "Drone": ((0, 0, 39.6), 14.6, "idle", 0.0, None, 6),
         "ShipEnemy": ((0, -12.0, 3.0), 21.0, None, 0.0, None, 16), "Crusher": ((0, -9.0, 37.0), 17.5, "idle", 0.0, bay, 0),
         "Mech": ((0, -2.0, 49.5), 17.0, "idle", 0.0, None, 0), "Overlord": ((0, -2.0, 41.5), 15.2, "idle", 0.0, bay, 0),
         "Foreman": ((0, -10.0, 37.5), 19.0, "idle", 0.0, None, 0), "Architect": ((0, -2.0, 56.0), 14.0, "idle", 0.0, None, 0),
         "Turret": ((0, -6.0, 17.5), 17.5, None, 0.0, None, 0), "Crawler": ((0, -5.0, 5.0), 10.4, "idle", 0.0, None, 8),
         "Ball": ((0, 0, 0), 14.6, None, 0.0, None, 2)}


def portrait(name):
    """One of theirs, head and shoulders, looking off to the left: the same camera and lamps for all of them."""
    set_air(fill=(0.26, 0.24, 0.46), light=0.10, sheen=0.45)
    middle, half, clip, t, push, down = FACES[name]
    ball = name == "Ball"                              # Scrap Ball's: a shockbot with its eye wide open, and nobody's colour
    who = Actor("Shockbot" if ball else name, yaw=-33, pitch=down, size=0.5 / (half * K), clip=clip, t=t, push=push, pivot=middle,
                side=(1.0, 0.50, 0.06) if ball else RED, glow=1.15)
    if ball:
        for lid, turn in (("LidT", -52), ("LidB", 50)):
            o = who.objects[lid]
            o.matrix_world = o.matrix_world @ Matrix.Rotation(math.radians(turn), 4, "X")
    Lens((0, -2.0, 0.16), (0, 0, 0.0), 72, wide=1.0)
    bright = 0.5 if name == "ShipEnemy" else 1.0       # (Bare steel: it takes less to show it than gunmetal does.)
    lamp((-1.45, -1.75, 1.05), (0, 0, 0), 1.7, 120 * bright, (0.80, 0.88, 1.0))
    lamp((1.35, 1.15, 0.65), (0, 0, 0), 0.22, 330, (1.0, 0.40, 0.05) if ball else (1.0, 0.055, 0.035), tall=1.7)
    lamp((-1.5, 1.1, 0.9), (0, 0, 0), 0.30, 110 * bright, (0.62, 0.70, 1.0), tall=1.6)
    if name == "Foreman":
        # His moustache is a mirror, and it droops: a bright floor for it to look at.
        lamp((0.75, -1.7, -0.45), (0, 0, 0), 1.9, 26, (0.80, 0.86, 1.0))
        lamp((0.55, -0.80, -1.60), (0, 0, 0), 3.0, 55, (0.80, 0.86, 1.0))


def make(folder, name, shot):
    MODELS.clear()
    STUDIO.clear()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    big, small, samples = SHOTS[shot]
    final = shot == "final"
    if name in FACES:
        portrait(name)
        bpy.context.scene["cutout"] = True
        side = 576 if final else 288
        img = render(side, side, samples)
        img = shrunk(img, 2) if final else img
        img[img[..., 3] < 1 / 255] = 0
        light, there = np.minimum(img[..., :3], 40.0), np.clip(img[..., 3:], 0, 1)
        bright = np.minimum(light, 14.0) * eased(light.max(2), 0.9, 2.6)[..., None]
        light = light + 0.06 * there * (blurred(bright, 1.2) + blurred(bright, 4.0))     # it glows, but not past its own edge
        picture = shown(light / np.maximum(there, 1 / 255)) * (there > 0)
        save(os.path.join(folder, "out", f"portrait-{name}.png") if final else os.path.join(folder, "look", f"{name}.png"), np.dstack([picture, there]))
        return
    CARDS[name]()
    finish_lamps()
    img = render(round(SIZE[0] * big), round(SIZE[1] * big), samples)
    img = shrunk(img, small) if small > 1 else img
    picture = shown(graded(img))
    grey = picture @ np.array([0.2126, 0.7152, 0.0722])
    h, w = grey.shape
    print(f"VALUES {name}: whole {grey.mean():.2f}, name strip {grey[int(h * 0.8):].mean():.2f}, cost corner {grey[:int(w * 0.2), :int(w * 0.2)].mean():.2f}, brightest {np.percentile(grey, 99):.2f}")
    save(os.path.join(folder, "out", f"card-{name}.jpg") if final else os.path.join(folder, "look", f"{name}.jpg"), picture)


def main():
    folder, names, *rest = sys.argv[sys.argv.index("--") + 1:]
    shot = next((r for r in rest if r in SHOTS), "draft")
    for name in names.split(","):
        make(folder, name, shot)
    print("CARDS_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
