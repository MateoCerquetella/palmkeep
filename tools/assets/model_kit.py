"""The toolkit behind Palmkeep's own models (own_models.py, own_buildings.py, own_ships.py): Shape puts
bevelled parts together, finish() turns one into baked, tintable objects, and export() writes the USDZ.
"""
import bmesh
import bpy
import math
import os
import random
import re
import tempfile
from contextlib import contextmanager
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from pxr import Usd

MM = 0.001

# Paint: linear colour, how readily its edges wear bright (0-1).
PAINT = {
    "hull": ((0.60, 0.61, 0.60), 0.55),    # off-white panels, like the robots' shells
    "grey": ((0.235, 0.245, 0.265), 0.75),  # structure
    "dark": ((0.085, 0.09, 0.105), 0.6),   # recesses, joints
    "steel": ((0.36, 0.365, 0.375), 0.9),  # bare metal
    "rubber": ((0.045, 0.045, 0.05), 0.25),
    "copper": ((0.34, 0.165, 0.08), 0.8),
    "hazard": ((0.62, 0.40, 0.045), 0.7),
    "glass": ((0.012, 0.014, 0.02), 0.0),
    "stone": ((0.36, 0.325, 0.28), 1.0),
}
PAINTS = list(PAINT)
# Flat materials, not baked. The game finds Accent and Light by their colour and gives them the side's; Gold
# (the supply crate's lamps) is nobody's.
ACCENT, LIGHT, GOLD = 100, 101, 102


def code(paint):
    return {"accent": ACCENT, "light": LIGHT, "gold": GOLD}.get(paint) or PAINTS.index(paint)


# MARK: Toolkit

class Shape:
    """A model being put together, in millimetres. Parts are closed shells that may run into each other."""

    def __init__(self, seed=1):
        self.bm = bmesh.new()
        layers = self.bm.faces.layers
        self.paint = layers.int.new("paint")
        self.shade = layers.float.new("shade")
        self.wear = layers.float.new("wear")
        self.node = layers.int.new("node")
        self.curved = layers.int.new("curved")
        self.rng = random.Random(seed)
        self.matrix = Matrix.Identity(4)
        self.bend = None        # (cut step, function, axes it cuts along: Y) for parts wrapped onto a curved shell
        self.nodes = [None]     # child objects: (name, pivot); index 0 is the model itself
        self.current = 0

    # Where things go

    @contextmanager
    def at(self, x=0.0, y=0.0, z=0.0, yaw=0.0, pitch=0.0, roll=0.0, scale=None):
        """Parts made inside are moved, then turned: pitch about X, roll about Y, yaw about Z (degrees)."""
        before = self.matrix
        m = Matrix.Translation((x, y, z)) @ Matrix.Rotation(math.radians(yaw), 4, "Z") \
            @ Matrix.Rotation(math.radians(pitch), 4, "X") @ Matrix.Rotation(math.radians(roll), 4, "Y")
        if scale:
            m = m @ Matrix.Diagonal((*scale, 1))
        self.matrix = before @ m
        yield
        self.matrix = before

    @contextmanager
    def frame(self, x, y, z):
        """Parts made inside have their own X, Y, Z along these directions: FRONT draws outlines in the
        front view (x, z) and extrudes them toward the viewer, SIDE draws (y, z) and extrudes along +X."""
        before = self.matrix
        self.matrix = before @ Matrix((x, y, z)).transposed().to_4x4()
        yield
        self.matrix = before

    def around(self, n, start=0.0, sweep=360.0):
        """for i in s.around(4): the same part, n times round the vertical axis."""
        before = self.matrix
        for i in range(n):
            self.matrix = before @ Matrix.Rotation(math.radians(start + sweep * i / n), 4, "Z")
            yield i
        self.matrix = before

    @contextmanager
    def child(self, name, pivot=(0, 0, 0)):
        """Parts made inside become a child object of their own, turning about pivot (model space, mm). A name
        used before carries on with that child."""
        known = next((i for i, n in enumerate(self.nodes) if n and n[0] == name), None)
        if known is None:
            self.nodes.append((name, Vector(pivot)))
            known = len(self.nodes) - 1
        before, self.current = self.current, known
        yield
        self.current = before

    # Adding geometry

    def solid(self, verts, faces, paint, bevel=0.5, segments=1, inset=None, shade=None, sharp=28, foot=False,
              curved=False):
        """A closed shell. paint: a name, or one per face. bevel: width in mm on its convex edges (0 for
        none); the edges it stands on (its own z = 0) are left alone unless foot, since they meet whatever
        is under it. curved: its sides shade as one curve however few they are. inset: a list of (face test,
        border, depth, paint) recesses (depth < 0) or raised panels (depth > 0)."""
        t = bmesh.new()
        vs = [t.verts.new(v) for v in verts]
        paint_l = t.faces.layers.int.new("paint")
        wear_l = t.faces.layers.float.new("wear")
        for f, colour in zip(faces, paint if isinstance(paint, list) else [paint] * len(faces)):
            t.faces.new([vs[i] for i in f])[paint_l] = code(colour)
        bmesh.ops.recalc_face_normals(t, faces=t.faces[:])
        for test, border, depth, colour in inset or []:
            hit = [f for f in t.faces if test(f)]
            for f in hit:
                bmesh.ops.inset_region(t, faces=[f], thickness=border, depth=0, use_even_offset=True)
                walls = bmesh.ops.inset_region(t, faces=[f], thickness=min(0.25, abs(depth) * 0.5), depth=depth,
                                               use_even_offset=True)
                if colour:
                    f[paint_l] = code(colour)
                for w in walls["faces"]:
                    w[paint_l] = f[paint_l]
        t.normal_update()
        if bevel > 0:
            edges = [e for e in t.edges if e.is_manifold and e.is_convex and math.degrees(e.calc_face_angle(0)) > sharp
                     and (foot or max(v.co.z for v in e.verts) > 1e-4)]
            made = bmesh.ops.bevel(t, geom=edges, offset=bevel, offset_type="OFFSET", segments=segments, profile=0.7,
                                   affect="EDGES", clamp_overlap=True, material=-1, loop_slide=True)
            for f in made["faces"]:
                f[wear_l] = 1
        self.take(t, paint_l, wear_l, shade, curved)

    def take(self, t, paint_l, wear_l, shade=None, curved=False):
        """Moves a part's bmesh into the model, bent and placed."""
        if self.matrix.determinant() < 0:  # mirrored: turn it the right way out
            bmesh.ops.reverse_faces(t, faces=t.faces[:])
        if self.bend:
            step, fn, *axes = self.bend
            for v in t.verts:
                v.co = self.matrix @ v.co
            for axis in axes or (1,):
                way = Vector([float(i == axis) for i in range(3)])
                spread = [v.co[axis] for v in t.verts]
                k = math.ceil((min(spread) + 1e-3) / step)
                while k * step < max(spread) - 1e-3:
                    bmesh.ops.bisect_plane(t, geom=t.verts[:] + t.edges[:] + t.faces[:], dist=1e-5, plane_co=way * (k * step), plane_no=way)
                    k += 1
            for v in t.verts:
                v.co = fn(v.co)
        else:
            for v in t.verts:
                v.co = self.matrix @ v.co
        shade = self.rng.uniform(0.93, 1.07) if shade is None else shade
        # In a fixed order: bmesh's bevel hands its faces back in a different one every run, and the
        # texture's layout follows it.
        def spot(v):
            return tuple(round(c, 4) for c in v.co)

        faces = []
        for f in t.faces:
            loop = list(f.verts)
            first = min(range(len(loop)), key=lambda i: spot(loop[i]))
            loop = loop[first:] + loop[:first]
            faces.append(([spot(v) for v in loop], loop, f))
        new = {}
        for _, loop, f in sorted(faces, key=lambda item: item[0]):
            for v in loop:
                if v not in new:
                    new[v] = self.bm.verts.new(v.co)
            try:
                g = self.bm.faces.new([new[v] for v in loop])
            except ValueError:
                continue
            g[self.paint], g[self.wear], g[self.shade], g[self.node] = f[paint_l], f[wear_l], shade, self.current
            g[self.curved] = curved or self.bend is not None
        t.free()

    def extrude(self, outline, height, paint, top=None, **kw):
        """A flat outline [(x, y)] stood up along +Z. top: scale of the upper outline (taper), or (sx, sy, dx, dy)."""
        n = len(outline)
        if sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(outline, outline[1:] + outline[:1])) < 0:
            outline = outline[::-1]
        sx, sy, dx, dy = (1, 1, 0, 0) if top is None else (top, top, 0, 0) if isinstance(top, (int, float)) else top
        verts = [(x, y, 0) for x, y in outline] + [(x * sx + dx, y * sy + dy, height) for x, y in outline]
        faces = [tuple(range(n))[::-1], tuple(range(n, 2 * n))]
        faces += [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
        self.solid(verts, faces, paint, **kw)

    def box(self, x, y, z, paint, top=None, **kw):
        """A box standing on its base's centre."""
        self.extrude([(-x / 2, -y / 2), (x / 2, -y / 2), (x / 2, y / 2), (-x / 2, y / 2)], z, paint, top=top, **kw)

    def prism(self, n, r, height, paint, top=None, turn=0.0, **kw):
        """An n-sided column (r is to the corners). Many sides shade round, few shade flat."""
        a = [2 * math.pi * i / n + math.radians(turn) for i in range(n)]
        self.extrude([(r * math.cos(t), r * math.sin(t)) for t in a], height, paint, top=top,
                     **({"sharp": 50, "curved": True} | kw if n >= 10 else kw))

    def ring(self, n, r0, r1, height, paint, turn=0.0, start=0.0, sweep=360.0, top0=None, top1=None, **kw):
        """A band from radius r0 to r1 (or a piece of one: start and sweep in degrees)."""
        whole = sweep >= 360
        t = [math.radians(turn + start + sweep * i / n) for i in range(n if whole else n + 1)]
        r2, r3 = r0 if top0 is None else top0, r1 if top1 is None else top1
        verts = []
        for r, z in ((r0, 0), (r1, 0), (r3, height), (r2, height)):
            verts += [(r * math.cos(a), r * math.sin(a), z) for a in t]
        m = len(t)
        faces = []
        for i in range(m if whole else m - 1):
            j = (i + 1) % m
            faces += [(a * m + i, a * m + j, b * m + j, b * m + i) for a, b in ((0, 1), (1, 2), (2, 3), (3, 0))]
        if not whole:
            faces += [tuple(k * m for k in range(4)), tuple(k * m + m - 1 for k in range(4))[::-1]]
        self.solid(verts, faces, paint, **({"sharp": 50, "curved": True} | kw if n >= 10 else kw))

    def lathe(self, profile, n, paint, turn=0.0, **kw):
        """[(radius, z)] from the bottom up, spun round Z. A radius of 0 closes to a point. paint: a name, or
        one per band (one fewer than the profile's points)."""
        bands = paint if isinstance(paint, list) else [paint] * (len(profile) - 1)
        verts, rows, paints = [], [], []
        for r, z in profile:
            if r <= 1e-6:
                rows.append([len(verts)] * n)
                verts.append((0, 0, z))
            else:
                rows.append(list(range(len(verts), len(verts) + n)))
                verts += [(r * math.cos(2 * math.pi * i / n + math.radians(turn)),
                           r * math.sin(2 * math.pi * i / n + math.radians(turn)), z) for i in range(n)]
        faces = []
        for a, b, colour in zip(rows, rows[1:], bands):
            for i in range(n):
                j = (i + 1) % n
                f = []
                for v in (a[i], a[j], b[j], b[i]):
                    if v not in f:
                        f.append(v)
                if len(f) > 2:
                    faces.append(tuple(f))
                    paints.append(colour)
        for row, flip, colour in ((rows[0], True, bands[0]), (rows[-1], False, bands[-1])):
            if len(set(row)) > 2:
                faces.append(tuple(row[::-1] if flip else row))
                paints.append(colour)
        self.solid(verts, faces, paints, **({"sharp": 50, "curved": True} | kw))

    def pod(self, rx, ry, rz, paint, n=16, rings=8, square=0.0, low=-90.0, high=90.0, turn=0.0, **kw):
        """A rounded body round the current origin: an egg (square 0) to a soft-cornered box (0.7), cut flat at
        the latitudes low and high (degrees). paint: a name, or one per ring from the bottom up."""
        sides = [2 * math.pi * i / n + math.radians(turn) for i in range(n)]
        verts, rows = [], []
        for k in range(rings + 1):
            tilt = math.radians(low + (high - low) * k / rings)
            if abs(math.cos(tilt)) < 1e-4:
                rows.append([len(verts)] * n)
                verts.append((0, 0, rz * math.copysign(1, tilt)))
            else:
                rows.append(list(range(len(verts), len(verts) + n)))
                verts += [egg(rx, ry, rz, a, tilt, square) for a in sides]
        bands = paint if isinstance(paint, list) else [paint] * rings
        faces, paints = [], []
        for a, b, colour in zip(rows, rows[1:], bands):
            for i in range(n):
                f = list(dict.fromkeys((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i])))
                if len(f) > 2:
                    faces.append(tuple(f))
                    paints.append(colour)
        for row, flip, colour in ((rows[0], True, bands[0]), (rows[-1], False, bands[-1])):
            if len(set(row)) > 2:
                faces.append(tuple(row[::-1] if flip else row))
                paints.append(colour)
        self.solid(verts, faces, paints, **({"sharp": 50, "curved": True, "foot": True, "bevel": 0.4} | kw))

    def plate(self, rx, ry, rz, thick, paint, across=(-150.0, -30.0), up=(-20.0, 45.0), n=8, rings=4, square=0.0, **kw):
        """A piece of a pod's shell with a thickness, for armour, visors and lids. across: from and to round the
        vertical axis (degrees; -90 is the front, 0 is +X), up: from and to in latitude. It grows inward."""
        verts = []
        for t in (0.0, thick):
            for k in range(rings + 1):
                tilt = math.radians(up[0] + (up[1] - up[0]) * k / rings)
                verts += [egg(rx - t, ry - t, rz - t, math.radians(across[0] + (across[1] - across[0]) * i / n), tilt, square)
                          for i in range(n + 1)]
        w, layer = n + 1, (n + 1) * (rings + 1)
        faces = []
        for k in range(rings):
            for i in range(n):
                a = k * w + i
                faces += [(a, a + 1, a + w + 1, a + w), (layer + a, layer + a + w, layer + a + w + 1, layer + a + 1)]
        for i in range(n):
            for a, b in ((i, i + 1), (rings * w + i + 1, rings * w + i)):
                faces.append((b, a, layer + a, layer + b))
        for k in range(rings):
            for a, b in ((k * w + w, k * w), (k * w + n, k * w + w + n)):
                faces.append((b, a, layer + a, layer + b))
        self.solid(verts, faces, paint, **({"sharp": 50, "curved": True, "foot": True, "bevel": min(0.4, thick * 0.35)} | kw))

    def tube(self, points, r, paint, sides=6, smooth=4, **kw):
        """A pipe or cable through points; smooth: how many pieces each bend is drawn in."""
        p = [Vector(q) for q in points]
        path = []
        if smooth > 1 and len(p) > 2:
            ext = [2 * p[0] - p[1]] + p + [2 * p[-1] - p[-2]]
            for i in range(1, len(ext) - 2):
                a, b, c, d = ext[i - 1:i + 3]
                for k in range(smooth):
                    t = k / smooth
                    path.append(0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t
                                       + (3 * b - a - 3 * c + d) * t ** 3))
            path.append(p[-1])
        else:
            path = p
        verts = []
        side = None
        for i, q in enumerate(path):
            along = (path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]).normalized()
            if side is None:
                side = along.orthogonal().normalized()
            side = (side - along * side.dot(along)).normalized()
            up = along.cross(side)
            verts += [q + (side * math.cos(2 * math.pi * k / sides) + up * math.sin(2 * math.pi * k / sides)) * r
                      for k in range(sides)]
        faces = [tuple(range(sides))[::-1], tuple(range(len(verts) - sides, len(verts)))]
        for i in range(len(path) - 1):
            faces += [(i * sides + k, i * sides + (k + 1) % sides, (i + 1) * sides + (k + 1) % sides, (i + 1) * sides + k)
                      for k in range(sides)]
        self.solid(verts, faces, paint, **({"bevel": 0, "curved": True} | kw))

    def bar(self, a, b, width, height, paint, up=(0, 0, 1), sink=0.0, **kw):
        """A box running from a to b, its thickness (height) rising along up from that line."""
        a, b = Vector(a), Vector(b)
        x = (b - a).normalized()
        y = Vector(up).cross(x).normalized()
        z = x.cross(y)
        with self.at(*((a + b) / 2 - z * sink)), self.frame(x, y, z):
            self.box((b - a).length, width, height, paint, **kw)

    # Small detail

    def bolt(self, x, y, z, r=0.8, h=0.45, paint="steel"):
        """A hex bolt head standing on +Z of the current frame."""
        with self.at(x, y, z):
            self.prism(6, r, h, paint, top=0.82, bevel=0, turn=15)

    def vent(self, x, z, slats, depth=1.4, frame="grey", blade="steel", rim=0.9):
        """A louvred opening, x by z, in a wall that faces -Y at y = 0, centred on the current origin."""
        with self.at(0, 0.3), self.frame(*FRONT):
            with self.at(0, -z / 2 - rim):
                self.extrude([(-x / 2 - rim, 0), (x / 2 + rim, 0), (x / 2 + rim, z + 2 * rim), (-x / 2 - rim, z + 2 * rim)], depth,
                             frame, bevel=0.3, inset=[(facing((0, 0, 1)), rim, -depth * 0.8, "dark")])
            for i in range(slats):
                with self.at(0, -z / 2 + z * (i + 0.5) / slats, depth * 0.45, pitch=35):
                    self.box(x, z / slats * 0.8, 0.3, blade, bevel=0)


FRONT = ((1, 0, 0), (0, 0, 1), (0, -1, 0))
SIDE = ((0, 1, 0), (0, 0, 1), (1, 0, 0))


def egg(rx, ry, rz, a, tilt, square):
    """A point on a pod: longitude a, latitude tilt (radians)."""
    def soft(v):
        return math.copysign(abs(v) ** (1 - square), v)
    c = soft(math.cos(tilt))
    return (rx * c * soft(math.cos(a)), ry * c * soft(math.sin(a)), rz * soft(math.sin(tilt)))


def facing(axis, least=0.9):
    """A face test for inset: faces that look along axis."""
    a = Vector(axis).normalized()
    return lambda f: f.normal.dot(a) > least


# MARK: From shape to finished model

def drop_buried(shape, floor=True, jointed=False):
    """Removes faces nobody can see: wholly inside another part, or lying on the board. jointed: the children
    move about, so a part only hides what moves with it."""
    bm = shape.bm
    bm.normal_update()
    if jointed:
        trees = {}
        for k in range(len(shape.nodes)):
            own = [f for f in bm.faces if f[shape.node] == k]
            verts = {}
            polys = [tuple(verts.setdefault(v, len(verts)) for v in f.verts) for f in own]
            trees[k] = BVHTree.FromPolygons([v.co for v in verts], polys, epsilon=0)
    else:
        whole = BVHTree.FromBMesh(bm, epsilon=0)
    rays = [Vector(v).normalized() for v in ((0.31, 0.22, 0.92), (-0.73, 0.41, 0.55), (0.52, -0.80, 0.30))]
    gone = []
    for f in bm.faces:
        n = f.normal
        if n.length < 0.5:
            continue
        c = f.calc_center_median()
        if floor and n.z < -0.99 and c.z < 0.02:
            gone.append(f)
            continue
        tree = trees[f[shape.node]] if jointed else whole
        probes = [c] + [c + (v.co - c) * 0.94 for v in f.verts] + \
            [c + ((a.co + b.co) / 2 - c) * 0.94 for a, b in zip(f.verts, f.verts[1:] + f.verts[:1])]
        for p in probes:
            p = p + n * 0.03
            inside = 0
            for ray in rays:
                d = ray if ray.dot(n) > 0 else -ray
                hit = tree.ray_cast(p, d)
                inside += hit[0] is not None and hit[1].dot(d) > 0
            if inside < 2:
                break
        else:
            gone.append(f)
    bmesh.ops.delete(bm, geom=gone, context="FACES")
    return len(gone)


def flat_material(name, rgb, glow=0.0, roughness=0.45, metallic=0.0):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*rgb, 1)
    b.inputs["Roughness"].default_value = roughness
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Emission Color"].default_value = (*rgb, 1)
    b.inputs["Emission Strength"].default_value = glow
    m.diffuse_color = (*rgb, 1)
    return m


class Nodes:
    """Just enough shorthand to write a shader as an expression."""

    def __init__(self, tree):
        self.tree = tree

    def add(self, kind, inputs=(), out=0, **attrs):
        n = self.tree.nodes.new("ShaderNode" + kind)
        for k, v in attrs.items():
            setattr(n, k, v)
        for k, v in dict(inputs).items():
            if isinstance(v, bpy.types.NodeSocket):
                self.tree.links.new(v, n.inputs[k])
            else:
                n.inputs[k].default_value = v
        return n.outputs[out]

    def math(self, op, a, b=0.0, clamp=False):
        return self.add("Math", {0: a, 1: b}, operation=op, use_clamp=clamp)

    def span(self, v, a, b, c=0.0, d=1.0):
        """v from a..b to c..d, smooth at both ends."""
        return self.add("MapRange", {0: v, 1: a, 2: b, 3: c, 4: d}, interpolation_type="SMOOTHSTEP")

    def mix(self, fac, a, b, blend="MIX"):
        n = self.tree.nodes.new("ShaderNodeMix")
        n.data_type, n.blend_type, n.clamp_factor = "RGBA", blend, True
        for i, v in ((0, fac), (6, a), (7, b)):
            if isinstance(v, bpy.types.NodeSocket):
                self.tree.links.new(v, n.inputs[i])
            else:
                n.inputs[i].default_value = v if i == 0 else (*v, 1)
        return n.outputs[2]

    def noise(self, at, scale, detail=3.0, stretch=None):
        if stretch:
            at = self.add("Mapping", {"Vector": at, "Scale": stretch})
        return self.add("TexNoise", {"Vector": at, "Scale": scale, "Detail": detail}, noise_dimensions="3D")


def bake_shader(image, look):
    """The painted look, written as light so it can be baked: paint, then grime in the corners, bright
    worn edges, and ambient occlusion (small models under room light have none of their own)."""
    m = bpy.data.materials.new("Bake")
    m.use_nodes = True
    t = m.node_tree
    t.nodes.clear()
    s = Nodes(t)
    paint = s.add("Attribute", attribute_name="paint_rgb")
    wear = s.add("Attribute", attribute_name="paint_wear", out="Fac")
    at = s.add("NewGeometry", out="Position")
    wide = s.add("AmbientOcclusion", {"Distance": look["ao"] * MM}, out="AO", samples=16)
    tight = s.add("AmbientOcclusion", {"Distance": 1.8 * MM}, out="AO", samples=8)
    mottle = s.noise(at, 110, 4)
    fine = s.noise(at, 620, 3)
    drips = s.noise(at, 330, 3, stretch=(1.0, 1.0, 0.16))
    if look.get("pattern"):
        paint = look["pattern"](s, at, paint)
    col = s.mix(s.math("MULTIPLY", s.span(mottle, 0.42, 0.72), 0.22), paint, s.mix(1.0, paint, (0.62, 0.62, 0.66), "MULTIPLY"))
    col = s.mix(s.math("MULTIPLY", s.span(fine, 0.60, 0.74), 0.22), col, s.mix(1.0, paint, (0.55, 0.53, 0.5), "MULTIPLY"))
    low = s.span(s.add("SeparateXYZ", {0: at}, out=2), 0.012 if look["ground"] else -1, 0.0 if look["ground"] else -2)
    dirt = s.math("MULTIPLY", s.span(wide, 0.85, 0.25), s.span(drips, 0.36, 0.62))
    dirt = s.math("ADD", s.math("MULTIPLY", dirt, 0.55), s.math("MULTIPLY", low, 0.25), clamp=True)
    col = s.mix(dirt, col, s.mix(1.0, col, (0.36, 0.32, 0.29), "MULTIPLY"))
    chips = s.span(s.noise(at, 480, 4), 0.40, 0.60)
    bright = s.mix(1.0, s.mix(0.35, col, (0.62, 0.62, 0.61)), (1.35, 1.35, 1.35), "MULTIPLY")
    col = s.mix(s.math("MULTIPLY", wear, s.math("ADD", s.math("MULTIPLY", chips, 0.7), 0.25)), col, bright)
    # Shadow where the sky can't reach: a touch cool, never black.
    col = s.mix(s.span(wide, 0.05, 0.95), s.mix(1.0, col, (0.26, 0.28, 0.33), "MULTIPLY"), col)
    col = s.mix(s.span(tight, 0.15, 0.95), s.mix(1.0, col, (0.48, 0.48, 0.52), "MULTIPLY"), col)
    onto(s, col, image)
    return m


def onto(s, colour, image):
    """The end of a shader that's baked into a picture."""
    t = s.tree
    t.links.new(s.add("Emission", {"Color": colour}), t.nodes.new("ShaderNodeOutputMaterial").inputs[0])
    target = t.nodes.new("ShaderNodeTexImage")
    target.image = image
    t.nodes.active = target
    target.select = True


def feel_shader(image, look):
    """How rough (green) and how metallic (blue) the surface is: its paint's own, duller where dirt sits, a little uneven."""
    m = bpy.data.materials.new("BakeFeel")
    m.use_nodes = True
    m.node_tree.nodes.clear()
    s = Nodes(m.node_tree)
    parts = s.add("SeparateColor", {0: s.add("Attribute", attribute_name="paint_feel")})
    rough, metal = parts.node.outputs[1], parts.node.outputs[2]
    at = s.add("NewGeometry", out="Position")
    smudge = s.math("MULTIPLY", s.math("SUBTRACT", s.noise(at, 90, 4), 0.5), 0.34)
    grime = s.math("MULTIPLY", s.span(s.add("AmbientOcclusion", {"Distance": look["ao"] * MM}, out="AO", samples=16), 0.8, 0.2), 0.30)
    wear = s.math("MULTIPLY", s.add("Attribute", attribute_name="paint_wear", out="Fac"), 0.35)
    rough = s.math("ADD", s.math("ADD", rough, smudge), grime, clamp=True)
    onto(s, s.add("CombineColor", {0: 1.0, 1: rough, 2: s.math("ADD", metal, wear, clamp=True)}), image)
    return m


def body_material(name, image, roughness, metallic, feel=None):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    t = m.node_tree
    b = next(n for n in t.nodes if n.type == "BSDF_PRINCIPLED")
    tex = t.nodes.new("ShaderNodeTexImage")
    tex.image = image
    tex.location = (-320, 300)
    t.links.new(tex.outputs["Color"], b.inputs["Base Color"])
    b.inputs["Roughness"].default_value = roughness
    b.inputs["Metallic"].default_value = metallic
    if feel:
        tex = t.nodes.new("ShaderNodeTexImage")
        tex.image, tex.location = feel, (-620, -100)
        parts = t.nodes.new("ShaderNodeSeparateColor")
        parts.location = (-320, -100)
        t.links.new(tex.outputs["Color"], parts.inputs[0])
        t.links.new(parts.outputs[1], b.inputs["Roughness"])
        t.links.new(parts.outputs[2], b.inputs["Metallic"])
    return m


@contextmanager
def window():
    """Operators need a window; there is one when run through the MCP, none headless."""
    wins = bpy.context.window_manager.windows
    if bpy.context.window or not wins:
        yield
    else:
        with bpy.context.temp_override(window=wins[0]):
            yield


def select_only(objects):
    layer = bpy.context.view_layer
    layer.update()
    for o in layer.objects:
        if o:
            o.select_set(o in objects)
    layer.objects.active = objects[0]


def finish(name, shape, texture=512, ao=14.0, roughness=0.42, metallic=0.25, floor=True, jointed=False, feel=None, pattern=None):
    """Turns a Shape into objects in a collection called name: an unwrapped, baked body plus flat accents.
    feel: {paint: (roughness, metallic)} for a body whose paints differ, baked into a second picture (the others take roughness
    and metallic). pattern: f(nodes, position, paint) -> paint, printed on before the dirt."""
    dropped = drop_buried(shape, floor, jointed)
    bm = shape.bm
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4], quad_method="BEAUTY", ngon_method="BEAUTY")
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        # Bevels and round parts blend into their neighbours; two flat plates keep the crease between them.
        worn = any(f[shape.wear] for f in e.link_faces)
        curved = all(f[shape.curved] for f in e.link_faces)
        e.smooth = worn or not e.is_manifold or math.degrees(e.calc_face_angle(0)) < (52 if curved else 5)
    bmesh.ops.scale(bm, verts=bm.verts[:], vec=(MM, MM, MM))
    old = bpy.data.collections.get(name)
    if old:
        for o in list(old.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        bpy.data.collections.remove(old)
    home = bpy.data.collections.new(name)
    scene = bpy.context.scene
    scene.collection.children.link(home)

    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    n = len(me.polygons)
    paint = [0] * n
    shade, wear, node = [0.0] * n, [0.0] * n, [0] * n
    me.attributes["paint"].data.foreach_get("value", paint)
    me.attributes["shade"].data.foreach_get("value", shade)
    me.attributes["wear"].data.foreach_get("value", wear)
    me.attributes["node"].data.foreach_get("value", node)
    rgb = me.attributes.new("paint_rgb", "FLOAT_COLOR", "CORNER")
    amount = me.attributes.new("paint_wear", "FLOAT", "CORNER")
    touch = me.attributes.new("paint_feel", "FLOAT_COLOR", "CORNER") if feel else None
    for p in me.polygons:
        colour, chip = PAINT[PAINTS[paint[p.index]]] if paint[p.index] < ACCENT else ((0.5, 0.5, 0.5), 0)
        k = shade[p.index]
        for i in p.loop_indices:
            rgb.data[i].color = (*(c * k for c in colour), 1)
            amount.data[i].value = wear[p.index] * chip
            if feel:
                own = feel.get(PAINTS[paint[p.index]] if paint[p.index] < ACCENT else None, (roughness, metallic))
                touch.data[i].color = (1, *own, 1)
        p.material_index = {ACCENT: 1, LIGHT: 2, GOLD: 3}.get(paint[p.index], 0)
    whole = bpy.data.objects.new(name + "Bake", me)
    home.objects.link(whole)

    def blank(part, **how):
        return bpy.data.images.new(f"{name}_{part}", texture, texture, alpha=False, **how)

    image = blank("body")
    baker = bake_shader(image, {"ao": ao, "ground": floor, "pattern": pattern})
    for _ in range(4):
        me.materials.append(baker)
    select_only([whole])
    with window():
        me.uv_layers.new(name="UVMap", do_init=False)  # flat-coloured faces stay at (0, 0), off the texture
        bpy.ops.object.mode_set(mode="EDIT")
        edit = bmesh.from_edit_mesh(me)
        for f in edit.faces:
            f.select_set(f.material_index == 0)
        bmesh.update_edit_mesh(me)
        bpy.ops.uv.smart_project(angle_limit=math.radians(62), island_margin=5.0 / texture, area_weight=0.6,
                                 correct_aspect=False, scale_to_bounds=False)
        bpy.ops.object.mode_set(mode="OBJECT")
        # Only this model may shade itself.
        hidden = [o for o in scene.objects if o.type == "MESH" and o is not whole and not o.hide_render]
        for o in hidden:
            o.hide_render = True
        scene.render.engine = "CYCLES"
        scene.cycles.device = "CPU"
        scene.cycles.samples = 24
        scene.cycles.seed = 7
        bpy.ops.object.bake(type="EMIT", margin=6, use_clear=True)
        if feel:
            second = blank("feel", is_data=True)
            feeler = feel_shader(second, {"ao": ao})
            for i in range(4):
                me.materials[i] = feeler
            bpy.ops.object.bake(type="EMIT", margin=6, use_clear=True)
        for o in hidden:
            o.hide_render = False

    def packed(image, part, quality):
        """A baked picture as the JPEG that goes into the file."""
        data = image.colorspace_settings.name
        with tempfile.TemporaryDirectory() as work:
            path = os.path.join(work, f"{name}_{part}.jpg")
            image.file_format = "JPEG"
            image.save(filepath=path, quality=quality)
            bpy.data.images.remove(image)
            image = bpy.data.images.load(path, check_existing=False)
            image.name = f"{name}_{part}"
            image.colorspace_settings.name = data
            image.pack()
        image.filepath_raw = image.packed_files[0].filepath = f"//{name}_{part}.jpg"  # raw: the other one reloads it
        return image

    image = packed(image, "body", 86)
    second = packed(second, "feel", 80) if feel else None
    slots = [p.material_index for p in me.polygons]  # clearing the materials forgets these
    me.materials.clear()
    bpy.data.materials.remove(baker)
    if feel:
        bpy.data.materials.remove(feeler)
    for extra in ("paint", "shade", "wear", "node", "curved", "paint_rgb", "paint_wear") + (("paint_feel",) if feel else ()):
        me.attributes.remove(me.attributes[extra])
    for m in (body_material(f"{name}Body", image, roughness, metallic, second),
              flat_material("Accent", (0.90, 0.35, 0.05), roughness=0.4),
              flat_material("Light", (1.0, 0.0, 0.0), glow=1.0, roughness=0.3),
              flat_material("Gold", (1.0, 0.55, 0.10), glow=1.6, roughness=0.3)):
        me.materials.append(m)

    # One object per moving part.
    bpy.data.objects.remove(whole)
    root = None
    for k, spec in enumerate(shape.nodes):
        part = me.copy()
        part.materials.clear()
        used = sorted({slot for slot, owner in zip(slots, node) if owner == k})
        for i in used:
            part.materials.append(me.materials[i])
        b = bmesh.new()
        b.from_mesh(part)
        for f in b.faces:
            f.material_index = used.index(slots[f.index]) if node[f.index] == k else 0
        bmesh.ops.delete(b, geom=[f for f in b.faces if node[f.index] != k], context="FACES")
        pivot = spec[1] * MM if spec else Vector()
        bmesh.ops.translate(b, verts=b.verts[:], vec=-pivot)
        b.to_mesh(part)
        b.free()
        if used and used[0] != 0:
            part.uv_layers.remove(part.uv_layers[0])  # nothing on it is textured
        title = spec[0] if spec else name
        part.name = title + "Mesh"
        o = bpy.data.objects.new(title, part)
        home.objects.link(o)
        o.modifiers.new("Weighted normals", "WEIGHTED_NORMAL").keep_sharp = True
        if spec:
            o.parent = root
            o.location = pivot
        else:
            root = o
    bpy.data.meshes.remove(me)
    bm.free()
    print(f"BUILT {name}: {sum(tris(o) for o in home.objects)} tris, {dropped} buried faces dropped")
    return home


def tris(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons) if o.type == "MESH" else 0


@contextmanager
def plain_names(objects):
    """The names the game looks parts up by. Blender numbers one that another model has too (CoreSpin.001)."""
    plain = {o: re.sub(r"\.\d+$", "", o.name) for o in objects}
    before = {o: o.name for o in bpy.data.objects if o in plain or o.name in plain.values()}

    def rename(names):
        for o in before:
            o.name = "away"  # a name has to be free before another object can have it
        for o, title in names.items():
            o.name = title
    rename(plain)
    yield set(plain.values())
    rename(before)


def export(name, out):
    """<out>/<name>.usdz (just this model's objects)."""
    path = os.path.join(out, f"{name}.usdz")
    home = bpy.data.collections[name]
    select_only(list(home.objects))
    root = next(o for o in home.objects if not o.parent)
    stand, root.location = root.location.copy(), (0, 0, 0)  # the .blend stands them side by side
    with window(), plain_names(list(home.objects)) as names:
        bpy.ops.wm.usd_export(
            filepath=path,
            selected_objects_only=True,
            export_materials=True,
            generate_preview_surface=True,
            evaluation_mode="RENDER",
            convert_orientation=True,
            export_global_forward_selection="NEGATIVE_Z",
            export_global_up_selection="Y",
            export_lights=False,
            export_cameras=False,
            export_animation=False,
            export_armatures=True,
            only_deform_bones=False,
            root_prim_path="/root",
            triangulate_meshes=True,
            accessibility_label=name,
        )
    root.location = stand
    stage = Usd.Stage.Open(path)
    missing = names - {prim.GetName() for prim in stage.Traverse()}
    if missing:
        raise RuntimeError(f"{name}.usdz has no {sorted(missing)}, the names the game looks for")
    print(f"EXPORTED {name}.usdz  {sum(tris(o) for o in home.objects)} tris  {os.path.getsize(path) // 1024} KB")
