"""Palmkeep's card art and the enemy's portraits: our own robots, posed, lit and photographed in Cycles.

    blender -b --factory-startup -noaudio --python tools/assets/render_cards.py -- <folder> <card>[,<card>] [draft|final] [key=value]

draft writes <folder>/look/<card>.jpg, small and quick. final writes <folder>/out/card-<card>.jpg, 640 x 896 (rendered at
twice that). The models come straight from the scripts that build them, not from the game's files: load() gives them round
outlines and real materials, since a picture gets closer than the game ever does.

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
    import own_props
    import robots_heavy
    import robots_squad
    import robots_swarm
    return {**robots_swarm.ROBOTS, **robots_squad.ROBOTS, **robots_heavy.ROBOTS}, {**own_models.MODELS, **own_props.MODELS, **own_city.MODELS}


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
    glows: [(x, y, across, up, colour[, how ragged])], soft lights in the haze. Things farther off than `start` fade into it."""

    def __init__(self, stops=((0, NIGHT), (1, NIGHT)), glows=(), density=0.0, start=4.0, fill=(0.20, 0.20, 0.42), light=0.10, seed=0.0):
        self.stops, self.glows, self.density, self.start, self.fill, self.light, self.seed = stops, glows, density, start, fill, light, seed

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
        lit = s.add("Background", {"Color": s.mix(s.span(up, -0.3, 0.9), dark, self.fill), "Strength": self.light})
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


def body(size=1.0, dim=1.0, wet=0.0):
    """Painted armour, bare metal, black glass: whatever the face says it is. Worn bright along its edges, dirt in its corners."""
    def build(s):
        at = s.add("VectorMath", {0: s.add("TexCoord", out="Object"), 3: 0.001}, operation="SCALE")   # model space, metres: the bake's own
        paint = s.add("Attribute", attribute_name="tint")
        stuff = s.add("SeparateXYZ", {0: s.add("Attribute", attribute_name="stuff", out="Vector")}, out=0).node.outputs
        chip = s.add("Attribute", attribute_name="chip", out="Fac")
        near = s.add("AmbientOcclusion", {"Distance": 5.0 * K * size}, out="AO", samples=4)
        mottle, fine = s.noise(at, 110, 4), s.noise(at, 700, 4)
        drips = s.noise(at, 330, 3, stretch=(1.0, 1.0, 0.16))
        col = s.mix(s.math("MULTIPLY", s.span(mottle, 0.42, 0.72), 0.16), paint, s.mix(1.0, paint, (0.62, 0.62, 0.68), "MULTIPLY"))
        dirt = s.math("MULTIPLY", s.span(near, 0.80, 0.25), s.span(drips, 0.30, 0.62), clamp=True)
        col = s.mix(s.math("MULTIPLY", dirt, 0.75), col, s.mix(1.0, col, (0.25, 0.23, 0.24), "MULTIPLY"))
        worn = s.math("MULTIPLY", chip, s.span(s.noise(at, 480, 4), 0.42, 0.60), clamp=True)
        col = s.mix(s.math("MULTIPLY", worn, 0.75), col, (0.74, 0.75, 0.77))
        if dim != 1.0:
            col = s.mix(1.0, col, (dim, dim, dim), "MULTIPLY")
        rough = s.math("ADD", stuff[1], s.math("MULTIPLY", s.math("SUBTRACT", fine, 0.5), 0.22))
        rough = s.math("ADD", rough, s.math("MULTIPLY", dirt, 0.25), clamp=True)
        if wet:
            rough = s.math("MULTIPLY", rough, 1 - 0.6 * wet)
        shiny = s.math("ADD", stuff[2], wet, clamp=True)
        return AIR.over(s, s.add("BsdfPrincipled", {"Base Color": col, "Metallic": s.math("MAXIMUM", stuff[0], s.math("MULTIPLY", worn, 0.8)), "Roughness": rough,
                                                     "Coat Weight": shiny, "Coat Roughness": 0.09}))
    return material("Body", build)


def glowing(name, base, glow, strength, rough=0.3, hacked=None):
    """Lit paint. hacked: (height, colour): above that height it has gone over to the other side, one ragged block at a time."""
    def build(s):
        paint, light = (*base, 1), (*glow, 1)
        if hacked:
            level, other = hacked
            cell = s.add("VectorMath", {0: s.add("NewGeometry", out="Position"), 1: (0.05, 0.05, 0.05)}, operation="SNAP")
            stray = s.math("MULTIPLY", s.math("SUBTRACT", s.add("TexWhiteNoise", {"Vector": cell}, out="Value"), 0.5), 0.30)
            over = s.span(s.math("ADD", s.add("SeparateXYZ", {0: cell}, out=2), stray), level - 0.01, level + 0.01)
            paint, light = s.mix(over, base, grown(other, 0.62)), s.mix(over, glow, other)
        return AIR.over(s, s.add("BsdfPrincipled", {"Base Color": paint, "Roughness": rough, "Coat Weight": 0.5, "Coat Roughness": 0.08,
                                                     "Emission Color": light, "Emission Strength": strength}))
    return material(name, build)


def emitter(name, rgb, strength):
    return material(name, lambda s: AIR.over(s, s.add("Emission", {"Color": (*rgb, 1), "Strength": strength})))


def wardrobe(side=CYAN, size=1.0, dim=1.0, glow=1.0, wet=0.0, neon=1.0, hacked=None):
    """A model's materials, in slot_of's order."""
    return [body(size, dim, wet), glowing("Accent", grown(side, 0.62), side, 0.20 * glow, hacked=hacked),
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
    the solved pose. pivot: the point (model space, mm) that goes to `at` and that it is tipped about."""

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
        return self.matrix @ (self.pose.world(bone) @ Vector(self.pose.bones.pivot[bone] if point is None else point) if self.pose else Vector(point))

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

    def __init__(self, eye, aim, mm=45.0, tilt=0.0):
        self.eye = Vector(eye)
        self.data = d = bpy.data.cameras.new("Camera")
        o = bpy.data.objects.new("Camera", d)
        bpy.context.scene.collection.objects.link(o)
        bpy.context.scene.camera = o
        d.sensor_fit, d.sensor_height, d.lens, d.clip_start, d.clip_end = "VERTICAL", 36.0, mm, 0.02, 400.0
        self.turn = (Vector(aim) - self.eye).to_track_quat("-Z", "Y").to_matrix() @ Matrix.Rotation(math.radians(tilt), 3, "Z")
        o.matrix_world = Matrix.Translation(self.eye) @ self.turn.to_4x4()
        self.wide = SIZE[0] / SIZE[1]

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


def flash(at, way, size, seed=1, rgb=(0.35, 0.85, 1.0), strength=60.0, petals=7, spread=48.0):
    """A muzzle flash: tongues of light that fade toward their tips, round a white heart, and the light it throws."""
    rng, way = random.Random(seed), Vector(way).normalized()
    verts, faces, fades = [], [], []
    for i in range(petals):
        d = way if i == 0 else cone(rng, way, spread)
        l = size * (1.35 if i == 0 else rng.uniform(0.35, 0.85))
        w = size * (0.17 if i == 0 else rng.uniform(0.07, 0.13))
        a = d.orthogonal().normalized()
        b, base = d.cross(a), len(verts)
        rows = [(0.0, 0.45, 1.0), (0.22, 1.0, 1.0), (0.5, 0.75, 0.62), (0.78, 0.38, 0.26), (1.0, 0.02, 0.0)]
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
        f = s.math("MULTIPLY", s.math("POWER", facing, 1.3), fade, clamp=True)
        col = s.mix(s.span(fade, 0.35, 1.0), rgb, tuple(0.55 + 0.45 * c for c in rgb))
        return s.add("MixShader", {0: f, 1: s.add("BsdfTransparent"), 2: s.add("Emission", {"Color": col, "Strength": s.math("MULTIPLY", s.math("POWER", fade, 1.2), strength)})})
    me.materials.append(material("Flash", build))
    o = link("Flash", me)
    o.visible_shadow = False
    ball(Vector(at) + way * size * 0.12, size * 0.30, soft("Heart", tuple(0.6 + 0.4 * c for c in rgb), strength * 1.2, 1.6))
    return o


def puff(at, size, density=6.0, rgb=(0.8, 0.8, 0.85), grain=2.2, seed=1.0, hollow=0.0, cut=0.42, forward=0.2, glow=None, turn=(0, 0, 0), sharp=0.22, ring=0.0):
    """A cloud: smoke, dust or weather, thick in the middle of an egg `size` (x, y, z) across. hollow: how empty its middle is.
    ring: a smoke ring instead, this thick, lying flat. glow: (colour, strength), a light of its own in it."""
    def build(s):
        at_ = s.add("TexCoord", out="Object")
        r = s.add("VectorMath", {0: at_}, operation="LENGTH", out="Value")
        big = s.add("VectorMath", {0: at_, 1: (seed * 7.3, seed * 3.1, seed * 5.7)}, operation="ADD")
        n = s.add("TexNoise", {"Vector": big, "Scale": grain, "Detail": 6.0, "Roughness": 0.60, "Distortion": 0.35}, noise_dimensions="3D")
        if ring:
            x, y, z = s.add("SeparateXYZ", {0: at_}, out=0).node.outputs
            out_ = s.math("SUBTRACT", s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", y, y))), 0.95 - ring)
            r = s.math("DIVIDE", s.math("SQRT", s.math("ADD", s.math("MULTIPLY", out_, out_), s.math("MULTIPLY", z, z))), ring)
        shape = s.span(r, 1.0, 0.35)
        if hollow:
            shape = s.math("MULTIPLY", shape, s.span(r, hollow - 0.25, hollow + 0.12))
        d = s.math("SUBTRACT", s.math("ADD", s.math("MULTIPLY", shape, 0.62), s.math("MULTIPLY", s.math("SUBTRACT", n, 0.5), 1.7)), cut - 0.12)
        d = s.math("MULTIPLY", s.math("MULTIPLY", s.span(d, 0.0, sharp), s.span(r, 1.0, 0.86)), density)
        out = s.add("VolumeScatter", {"Color": (*rgb, 1), "Density": d, "Anisotropy": forward})
        if glow:
            out = s.add("AddShader", {0: out, 1: s.add("Emission", {"Color": (*glow[0], 1), "Strength": s.math("MULTIPLY", d, glow[1] / density)})})
        return out
    o = ball(at, 1.0, material("Puff", build, volume=True), squash=size, turn=turn, n=24)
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


def fire(at, way, length, width, seed=1.0, power=60.0, bend=0.0, thick=16.0, start=0.05):
    """Burning fuel on its way out of a nozzle: a jet that opens into rolling flame, white inside, red and torn at its edges.
    bend: how far to the side its far end has been swept."""
    turn = Vector(way).to_track_quat("Z", "X").to_matrix().to_4x4()
    reach = width * 1.15 + abs(bend) * length

    def build(s):
        p = s.add("TexCoord", out="Object")
        x, y, z = s.add("SeparateXYZ", {0: p}, out=0).node.outputs
        u = s.math("DIVIDE", z, length)
        x = s.math("SUBTRACT", x, s.math("MULTIPLY", s.math("MULTIPLY", u, u), bend * length))
        flow = s.add("CombineXYZ", {0: x, 1: y, 2: s.math("ADD", s.math("MULTIPLY", z, 0.42), seed * 9.1)})
        warp = s.add("TexNoise", {"Vector": flow, "Scale": 1.5 / width, "Detail": 3.0}, out="Color", noise_dimensions="3D")
        push = s.add("VectorMath", {0: s.add("VectorMath", {0: warp, 1: (0.5, 0.5, 0.5)}, operation="SUBTRACT"), 3: 1.3 * width}, operation="SCALE")
        curl = s.add("TexNoise", {"Vector": s.add("VectorMath", {0: flow, 1: push}, operation="ADD"), "Scale": 2.6 / width, "Detail": 5.0, "Roughness": 0.60}, noise_dimensions="3D")
        open_ = s.math("POWER", s.math("MAXIMUM", u, 0.0), 0.80)
        radius = s.math("ADD", start, s.math("MULTIPLY", open_, width * 0.5))
        r = s.math("DIVIDE", s.math("SQRT", s.math("ADD", s.math("MULTIPLY", x, x), s.math("MULTIPLY", y, y))), radius)
        rough = s.math("ADD", 0.5, s.math("MULTIPLY", u, 3.0))
        heat = s.math("ADD", s.math("SUBTRACT", 1.0, r), s.math("MULTIPLY", s.math("SUBTRACT", curl, 0.5), rough))
        heat = s.math("SUBTRACT", heat, s.span(u, 0.50, 1.05, 0.0, 1.3))
        body_ = s.math("MULTIPLY", s.span(heat, 0.0, 0.14), s.span(u, 0.0, 0.015))
        hot_ = s.math("SUBTRACT", heat, s.math("MULTIPLY", u, 0.30))
        col = s.mix(s.span(hot_, 0.02, 0.34), (0.55, 0.020, 0.002), (1.0, 0.13, 0.010))
        col = s.mix(s.span(hot_, 0.28, 0.70), col, (1.0, 0.42, 0.06))
        col = s.mix(s.span(hot_, 0.62, 1.05), col, (1.0, 0.86, 0.52))
        bright = s.math("ADD", 0.05, s.math("POWER", s.span(hot_, 0.0, 1.0), 1.5))
        lit = s.add("Emission", {"Color": col, "Strength": s.math("MULTIPLY", s.math("MULTIPLY", bright, body_), power)})
        return s.add("AddShader", {0: lit, 1: s.add("VolumeAbsorption", {"Color": (0.25, 0.12, 0.08, 1), "Density": s.math("MULTIPLY", body_, thick)})})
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
    """A bubble of charge: bright where you look along its skin, with threads of light wandering over it."""
    def build(s):
        p = s.add("TexCoord", out="Object")
        facing = s.add("LayerWeight", {"Blend": 0.5}, out="Facing")
        thread = 0.0
        for scale, wide, k in ((1.6, 0.012, 1.0), (3.4, 0.016, 0.45)):
            n = s.add("TexNoise", {"Vector": p, "Scale": scale, "Detail": 4.0, "Roughness": 0.62, "Distortion": 0.9}, noise_dimensions="3D")
            thread = s.math("ADD", thread, s.math("MULTIPLY", s.span(s.math("ABSOLUTE", s.math("SUBTRACT", n, 0.5)), wide, 0.0), k))
        skin = s.math("ADD", s.math("MULTIPLY", s.math("POWER", facing, 3.4), 1.25), 0.018)
        glow = s.add("Emission", {"Color": s.mix(s.math("POWER", facing, 5.0), rgb, tuple(0.45 + 0.55 * c for c in rgb)), "Strength": s.math("MULTIPLY", skin, strength)})
        lines = s.add("Emission", {"Color": (0.55, 0.86, 1.0, 1), "Strength": s.math("MULTIPLY", thread, strength * 1.1)})
        return s.add("AddShader", {0: s.add("BsdfTransparent"), 1: s.add("AddShader", {0: glow, 1: lines})})
    return ball(at, r, material("Dome", build), n=96)


def squares(path, n, size, look, seed=1, stray=0.10, spread=1.0, face=None):
    """Small square plates pouring along a path, loose at first and scattering as they go: [(point, how wide the stream is)]."""
    rng = random.Random(seed)
    verts, faces, heats = [], [], []
    for _ in range(n):
        t = rng.random() ** 0.8 * (len(path) - 1)
        i = min(int(t), len(path) - 2)
        k = t - i
        (a, wa), (b, wb) = path[i], path[i + 1]
        wide = (wa + (wb - wa) * k) * spread
        p = Vector(a).lerp(Vector(b), k) + Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1))) * wide * 0.5
        far = t / (len(path) - 1)
        r = size * (0.30 + 0.70 * rng.random() ** 2) * (1.15 - 0.5 * far)
        m = (Vector(face) - p).to_track_quat("Z", "Y").to_matrix() if face is not None else Matrix.Identity(3)
        m = m @ turned(rng.gauss(0, 24 + 40 * far), rng.gauss(0, 24 + 40 * far), rng.choice((0, 0, 0, 45)) + rng.gauss(0, 4)).to_3x3()
        base = len(verts)
        for z in (-0.12, 0.12):
            verts += [p + m @ Vector((x * r, y * r, z * r)) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        faces += [(base + 3, base + 2, base + 1, base), (base + 4, base + 5, base + 6, base + 7)]
        faces += [(base + q, base + (q + 1) % 4, base + 4 + (q + 1) % 4, base + 4 + q) for q in range(4)]
        heats += [min(1.0, max(0.0, far + rng.gauss(0, stray)))] * 6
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


def shown(rgb, look="AgX - Medium High Contrast", alpha=None):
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


def save(path, rgb, quality=90):
    """8 bits, every pixel's colour kept (4:4:4)."""
    import OpenImageIO as oiio
    os.makedirs(os.path.dirname(path), exist_ok=True)
    px = np.ascontiguousarray(np.clip(rgb * 255 + 0.5, 0, 255).astype(np.uint8))
    spec = oiio.ImageSpec(px.shape[1], px.shape[0], px.shape[2], "uint8")
    if path.endswith(".jpg"):
        spec.attribute("Compression", f"jpeg:{quality}")
        spec.attribute("jpeg:subsampling", "4:4:4")
    out = oiio.ImageOutput.create(path)
    if not out or not out.open(path, spec) or not out.write_image(px):
        raise RuntimeError(f"couldn't write {path}: {oiio.geterror()}")
    out.close()
    print(f"SAVED {os.path.basename(path)} {px.shape[1]} x {px.shape[0]}, {os.path.getsize(path) // 1024} KB")


# MARK: The cards

def set_air(**kw):
    global AIR
    AIR = Air(**kw)
    AIR.world()


def titan(v):
    """It looks down at you."""
    set_air(stops=((0.0, (0.004, 0.004, 0.014)), (0.24, (0.030, 0.026, 0.085)), (0.60, (0.022, 0.030, 0.090)), (1.0, (0.008, 0.008, 0.032))),
            glows=((0.54, 0.62, 0.30, 0.26, (0.10, 0.52, 0.86), 0.55), (0.50, 0.27, 0.62, 0.10, (0.34, 0.045, 0.30), 0.5)), density=0.055, start=7.0, seed=1.0)
    eye = Vector((0.55, -6.3, 0.34))

    def push(p, a):
        lens = a.inside(eye)
        if v == "b":     # the hammer is up
            nudge(p, "Chest", pitch=8)
        else:            # it stands, hammer planted, one claw open over you
            nudge(p, "Chest", pitch=9, roll=-3, yaw=-10)
            nudge(p, "ArmL", pitch=-34, roll=-16, yaw=10)
            nudge(p, "ForearmL", pitch=-46, roll=6)
            for i, k in enumerate((30, 26, 34)):
                nudge(p, f"Talon{i + 1}", pitch=0)
            nudge(p, "Cape1", roll=-10, pitch=-6)
            nudge(p, "Cape2", roll=-9, pitch=-6)
        gaze(p, "Head", lens, 0.80)
        nudge(p, "Jaw", pitch=9)
    boss = Actor("Overlord", (0.0, 0.0, 0.0), yaw=14 if v != "b" else 24, size=3.05, clip="attack" if v == "b" else "idle", t=0.106 if v == "b" else 0.0, push=push, glow=1.25)
    small = Actor("Trooper", (-0.95, -1.55, 0.0), yaw=196, size=0.80, clip="attack", t=0.62)
    deck(wet=0.62)
    city([(1, -8.5, 17, 5.2, 20), (3, -5.2, 21, 4.2, 40), (4, 6.0, 18, 4.4, -20), (2, 9.2, 22, 5.8, 10), (5, 3.6, 26, 4.4, 30), (1, -2.4, 28, 5.6, 0)], neon=1.3)
    haze(0.020, forward=0.55, high=(14, 14, 14))
    head = boss.spot("Head")
    lamp((0.9, 7.5, 5.2), (0.2, 0, 2.6), 3.2, 1500, (0.20, 0.70, 1.0), haze=True)                    # what it stands against
    lamp((-4.6, 2.6, 4.6), (0, 0, 2.6), 0.5, 900, (0.10, 0.66, 1.0), tall=3.4)                       # rims
    lamp((4.8, 2.4, 3.6), (0, 0, 2.2), 0.5, 760, (0.12, 0.60, 1.0), tall=3.4)
    lamp((-3.6, -5.4, 4.6), (0, 0, 2.3), 2.4, 330, (1.0, 0.93, 0.86))                                # key
    lamp((3.4, -3.8, 0.5), (0.2, 0, 1.8), 2.2, 46, (0.62, 0.22, 0.85))                               # the city's violet from below
    spark_lamp(small.spot("Head") + Vector((0.0, 0.9, 0.5)), 5, (0.2, 0.7, 1.0), 0.2, haze=False)
    embers((-2.4, -3.6, 0.4), (2.6, 1.0, 4.4), 46, seed=5, size=0.010, look=hot(ICE, 14.0, "Ash"))
    camera(eye, (0.10, 0, 1.98), lens=35, focus=head, blur=0.42, tilt=-2.0)


def scrappers(v):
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
    spark_lamp(saw + Vector((0.05, -0.05, -0.16)), 2.6, (1.0, 0.5, 0.15), 0.05)
    embers((-1.2, -1.9, 0.1), (1.3, 1.4, 1.7), 40, seed=8, size=0.006)
    camera(eye, (0.05, 0, 0.66), lens=40, focus=hero.spot("Chest", (0, -10.5, 28)), blur=0.55, tilt=4.0)


def orbital(v):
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
        spark_lamp(hit + Vector((0, 0, z)), power, (0.42, 0.86, 1.0), 0.28)
    ball(hit + Vector((0, 0, 0.12)), 1.0, soft("Splash", (0.75, 0.96, 1.0), 26.0, 1.4), squash=(1.05, 1.05, 0.46))

    def flung(a_):
        def push(p, a):
            for bone, turn in a_.items():
                nudge(p, bone, *turn)
        return push
    for name, at, yaw, pitch, roll, size, t in (("Gunbot", (-1.55, 0.2, 1.75), 40, -48, 38, 1.15, 0.2), ("Scrapper", (2.05, 0.6, 1.45), -60, 36, -52, 1.15, 0.6),
                                                ("Crusher", (1.45, 2.6, 2.65), 200, 30, 42, 1.25, 0.3), ("Scrapper", (-1.00, 2.6, 2.75), 150, 70, 20, 1.05, 0.1),
                                                ("Gunbot", (-2.15, 3.2, 0.85), -120, -20, -64, 1.05, 0.7)):
        Actor(name, at, yaw=yaw, pitch=pitch, roll=roll, size=size, clip="fly", t=t, pivot=(0, 0, 24), side=RED, dim=0.55, glow=0.8, cuts=3)
    chips(hit + Vector((0, 0, 0.1)), (0, -0.25, 1), 78, 120, 3.2, (0.03, 0.20), seed=7, paint="dark")
    sparks(hit + Vector((0, 0, 0.15)), (0, -0.2, 1), 82, 260, 5.4, seed=8, age=(0.08, 0.75), trail=0.05, width=0.010, look=hot(ICE, 40.0, "Blue"))
    for i, (x, y, sx, sz) in enumerate(((-1.35, 0.2, 1.25, 0.55), (1.45, 0.1, 1.35, 0.60), (0.05, -0.9, 1.3, 0.38), (-2.7, 0.6, 1.2, 0.42), (2.9, 0.5, 1.2, 0.45))):
        puff(hit + Vector((x, y, sz * 0.55)), (sx, 0.9, sz), density=3.2, grain=2.4, seed=1.0 + i, rgb=(0.72, 0.80, 0.92))
    haze(0.012, forward=0.2, high=(14, 14, 16))
    lamp((-3.5, -4.0, 4.0), (0, 1, 1.5), 3.0, 60, (0.45, 0.35, 0.95))
    camera(eye, (0.10, 2.2, 2.55), lens=38, focus=(-1.5, 0.2, 1.7), blur=0.55, tilt=-3.0)


CARDS = {"titan": titan, "scrappers": scrappers, "orbital": orbital}
SHOTS = {"draft": (0.5, 1, 28), "half": (0.75, 1, 64), "final": (2.0, 2, 144)}      # how big it's rendered, how much that's shrunk, samples


def make(folder, name, shot):
    card, _, variant = name.partition(":")
    MODELS.clear()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    CARDS[card](variant)
    big, small, samples = SHOTS[shot]
    img = render(round(SIZE[0] * big), round(SIZE[1] * big), samples)
    img = shrunk(img, small) if small > 1 else img
    picture = shown(graded(img))
    grey = picture @ np.array([0.2126, 0.7152, 0.0722])
    h, w = grey.shape
    print(f"VALUES {name}: whole {grey.mean():.2f}, name strip {grey[int(h * 0.8):].mean():.2f}, cost corner {grey[:int(w * 0.2), :int(w * 0.2)].mean():.2f}, brightest {np.percentile(grey, 99):.2f}")
    save(os.path.join(folder, "out", f"card-{card}.jpg") if shot == "final" else os.path.join(folder, "look", f"{card}{variant}.jpg"), picture)


def main():
    folder, names, *rest = sys.argv[sys.argv.index("--") + 1:]
    shot = next((r for r in rest if r in SHOTS), "draft")
    for name in names.split(","):
        make(folder, name, shot)
    print("CARDS_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
