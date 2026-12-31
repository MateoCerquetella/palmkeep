"""Paints light into a finished model's lamps.

The lamps and painted panels of our models are materials of their own ("Light" and "Accent"), one even colour each: up
close they looked like stickers. This gives every one of their faces a place in a small picture and paints it from the
model's shape: for the lamps how white-hot they are, only in the middle; for the panels the shade in their corners. A
third one, Resources/Textures/spill_<model>.png, is the light on the armour round the lamps. All are grey: the game has
the side's colour (Art.recolor).

RealityKit adds a material's glowing colour and its glowing picture, it doesn't multiply them. So a lamp's picture is what
comes on top of its colour, a panel's goes to its paint, and the game colours the armour's itself.

It changes nothing else in the file, so it needs no Blender, only Blender's own Python (numpy and pxr). About half a
minute a model:

    <blender>/python/bin/python3.13 -I tools/assets/lamps.py Palmkeep/Resources/Models/Trooper.usdz ...
    blender -b --python tools/assets/lamps.py -- Palmkeep/Resources/Models/Trooper.usdz ...

Run it again after a model is exported again. Running it twice does no harm: it starts from the shape every time.
"""
import math, os, struct, sys, tempfile, zlib
import numpy as np
from pxr import Sdf, Usd, UsdGeom, UsdShade, Vt

ATLAS = {2: 256, 1: 128}   # the lamps' picture and the panels', in pixels a side. One for both would bleed white into the lamps from afar.
FINE = 40            # a lamp of 4 mm is at least so many pixels wide, or the lamps' picture is twice as big
SPILL = (256, 512)   # the light on the armour: a building's or a prop's, and a robot's, whose thousands of faces need the room
GAP = 2              # pixels between two pieces in a picture
RIM = 0.00045        # what you see of a lamp this near to what you don't is its rim (metres)
FIRST = Usd.TimeCode.EarliestTime()


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def lamp_light(h):
    """How white-hot a lamp is, 0 to 1, a share h of the way from its rim to its middle. The game adds it to the side's colour
    (Art.lampHeat): only the middle burns out to white, so a lamp still has its colour from your seat."""
    return smooth(0.5, 1.0, h) ** 2


def panel_light(free):
    """The same for a painted panel: paint, darker in the corners, where it sees little of the room."""
    return 0.12 + 0.88 * smooth(0.1, 0.95, free)


# --- the model ------------------------------------------------------------------------------------------------------

class Part:
    """One mesh: its corners in the model's own space, and which of its faces are armour (0), panel (1) and lamp (2)."""

    def __init__(self, prim, cache, unit):
        self.prim, self.mesh = prim, UsdGeom.Mesh(prim)
        points = self.mesh.GetPointsAttr().Get(FIRST)
        faces = self.mesh.GetFaceVertexIndicesAttr().Get(FIRST)
        self.faces = np.array(faces, dtype=np.int64).reshape(-1, 3) if faces else np.zeros((0, 3), np.int64)
        m = np.array(cache.GetLocalToWorldTransform(prim))
        p = np.array(points, float).reshape(-1, 3) if points else np.zeros((0, 3))
        self.points = (p @ m[:3, :3] + m[3, :3]) * unit
        self.kind = np.zeros(len(self.faces), int)
        self.subsets = {}
        for s in UsdGeom.Subset.GetAllGeomSubsets(self.mesh):
            material = UsdShade.MaterialBindingAPI(s.GetPrim()).GetDirectBinding().GetMaterialPath().name
            sort = 2 if material.startswith("Light") else 1 if material.startswith("Accent") else 0
            self.kind[np.array(s.GetIndicesAttr().Get(FIRST), int)] = sort
        if not UsdGeom.Subset.GetAllGeomSubsets(self.mesh):
            material = UsdShade.MaterialBindingAPI(prim).GetDirectBinding().GetMaterialPath().name
            self.kind[:] = 2 if material.startswith("Light") else 1 if material.startswith("Accent") else 0
        tri = self.points[self.faces]
        n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
        size = np.linalg.norm(n, axis=1)
        self.tri, self.area = tri, size / 2
        self.normal = n / np.maximum(size, 1e-15)[:, None]
        if np.linalg.det(m[:3, :3]) < 0: self.normal = -self.normal
        # As it's shaded: a normal for each corner. Light by the flat ones changes in steps, from facet to facet.
        self.bend = np.repeat(self.normal[:, None], 3, 1)
        soft = np.array(self.mesh.GetNormalsAttr().Get(FIRST) or [], float).reshape(-1, 3) @ m[:3, :3]
        soft = soft.reshape(-1, 3, 3) if len(soft) == 3 * len(self.faces) else soft[self.faces] if len(soft) == len(p) and len(p) else None
        if soft is not None and len(soft):
            soft /= np.maximum(np.linalg.norm(soft, axis=2), 1e-12)[..., None]
            ok = (soft * self.normal[:, None]).sum(2).min(1) > 0.2; self.bend[ok] = soft[ok]

    def uv(self):
        st = UsdGeom.PrimvarsAPI(self.prim).GetPrimvar("st")
        if not st.IsDefined(): return np.zeros((len(self.faces), 3, 2))   # (a lamp that never had a picture was never unwrapped)
        values = np.array(st.Get(FIRST), float).reshape(-1, 2)
        index = st.GetIndices(FIRST) if st.IsIndexed() else None
        if index is not None and len(index): values = values[np.array(index, int)]
        return values.reshape(-1, 3, 2)

    def set_uv(self, uv):
        st = UsdGeom.PrimvarsAPI(self.prim).CreatePrimvar("st", Sdf.ValueTypeNames.TexCoord2fArray, UsdGeom.Tokens.faceVarying)
        flat = np.round(uv.reshape(-1, 2), 6).astype(np.float32)
        values, index = np.unique(flat, axis=0, return_inverse=True)
        st.GetAttr().Clear(); st.GetIndicesAttr().Clear()
        st.Set(Vt.Vec2fArray.FromNumpy(values))
        st.SetIndices(Vt.IntArray.FromNumpy(index.astype(np.int32).reshape(-1)))


def sample(tri, normal, step):
    """Points about `step` apart all over some triangles, with their normals, the area each stands for and the triangle it's on."""
    out, ns, areas, on = [], [], [], []
    for f, (t, n) in enumerate(zip(tri, normal)):
        side = max(np.linalg.norm(t[1] - t[0]), np.linalg.norm(t[2] - t[1]), np.linalg.norm(t[0] - t[2]))
        k = min(max(int(math.ceil(side / step)), 1), 60)
        i, j = np.meshgrid(np.arange(k), np.arange(k)); i, j = i.ravel(), j.ravel()
        up = i + j < k; down = i + j < k - 1
        u = np.concatenate([(i[up] + 1 / 3) / k, (i[down] + 2 / 3) / k]); v = np.concatenate([(j[up] + 1 / 3) / k, (j[down] + 2 / 3) / k])
        out.append(t[0] + u[:, None] * (t[1] - t[0]) + v[:, None] * (t[2] - t[0]))
        ns.append(np.repeat(n[None], len(u), 0))
        areas.append(np.full(len(u), np.linalg.norm(np.cross(t[1] - t[0], t[2] - t[0])) / 2 / len(u))); on.append(np.full(len(u), f))
    return np.concatenate(out), np.concatenate(ns), np.concatenate(areas), np.concatenate(on)


def nearest(a, b, chunk=2048):
    """How far each point of `a` is from the nearest point of `b`."""
    if len(b) == 0: return np.full(len(a), np.inf)
    b2 = (b * b).sum(1); out = np.empty(len(a))
    for s in range(0, len(a), chunk):
        q = a[s:s + chunk]
        out[s:s + chunk] = np.sqrt(np.maximum(((q * q).sum(1)[:, None] + b2[None] - 2 * q @ b.T).min(1), 0))
    return out


def span(p, far, seen, chunk=1024):
    """How far a lamp's rim is from its middle right where each point is: the `far` of the highest spot that a steady climb leads to.
    (Along a strip it's level. If one end stands higher out of the armour, the rest is no cooler for it.)"""
    q, f = p[seen], far[seen]; q2 = (q * q).sum(1); out = far.copy()
    for s in range(0, len(p), chunk):
        a, own = p[s:s + chunk], far[s:s + chunk, None]; d2 = (a * a).sum(1)[:, None] + q2[None] - 2 * a @ q.T
        out[s:s + chunk] = np.where(f[None] - own >= 0.6 * np.sqrt(np.maximum(d2, 0)), f[None], own).max(1)
    return out


def edges(tri, normal, sharp=0.94):
    """A lamp's own edges: where its faces stop (the armour goes on there, or nothing does), and where they bend hard."""
    sides = {}
    for t, n in zip(tri, normal):
        keys = [tuple(k) for k in np.round(t / 2e-6).astype(int)]
        for k in range(3):
            a, b = keys[k], keys[(k + 1) % 3]
            sides.setdefault((min(a, b), max(a, b)), []).append((t[k], t[(k + 1) % 3], n))
    ends = [e[0][:2] for e in sides.values() if len(e) == 1]
    bends = [e[0][:2] for e in sides.values() if len(e) == 2 and e[0][2] @ e[1][2] < sharp]
    return along(ends), along(bends)


def along(lines, step=0.0002):
    out = [np.zeros((0, 3))]
    for a, b in lines:
        k = max(int(np.linalg.norm(b - a) / step), 1); out.append(a + (np.arange(k + 1) / k)[:, None] * (b - a))
    return np.concatenate(out)


def border(p, n, q, m, reach, chunk=1024):
    """Which points of `p` lie within `reach` of one of `q`. (Not counting the back of a thin plate under its front.)"""
    out = np.zeros(len(p), bool); q2 = (q * q).sum(1)
    for s in range(0, len(p), chunk):
        a = p[s:s + chunk]; d2 = (a * a).sum(1)[:, None] + q2[None] - 2 * a @ q.T
        out[s:s + chunk] = ((d2 < reach * reach) & (n[s:s + chunk] @ m.T > -0.3)).any(1)
    return out


def openness(p, n, tri, rays=20, reach=0.012):
    """How much of the room each point can see, 0 to 1: what's left of a fan of rays once the model itself is in the way."""
    if len(tri) == 0: return np.ones(len(p))
    k = np.arange(rays) + 0.5; up = np.sqrt(1 - k / rays * 0.94); turn = k * math.pi * (3 - math.sqrt(5)); out = np.sqrt(1 - up * up)
    fan = np.stack([out * np.cos(turn), out * np.sin(turn), up], 1)
    side = np.where(np.abs(n[:, :1]) < 0.7, [[1.0, 0, 0]], [[0, 1.0, 0]]); u = np.cross(n, side); u /= np.linalg.norm(u, axis=1, keepdims=True); v = np.cross(n, u)
    way = (fan[None, :, :1] * u[:, None] + fan[None, :, 1:2] * v[:, None] + fan[None, :, 2:] * n[:, None]).reshape(-1, 3)
    start = np.repeat(p + n * 3e-5, rays, 0); a, e1, e2 = tri[:, 0], tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]
    free = np.ones(len(start), bool); chunk = max(1500000 // len(tri), 1)
    for s in range(0, len(start), chunk):
        d = way[s:s + chunk]; o = start[s:s + chunk]
        h = np.cross(d[:, None], e2[None]); det = np.einsum("tk,rtk->rt", e1, h)
        with np.errstate(divide="ignore", invalid="ignore"):
            f = 1 / det; w = o[:, None] - a[None]; uu = f * np.einsum("rtk,rtk->rt", w, h)
            q = np.cross(w, e1[None]); vv = f * np.einsum("rk,rtk->rt", d, q); t = f * np.einsum("tk,rtk->rt", e2, q)
            free[s:s + chunk] = ~((np.abs(det) > 1e-18) & (uu >= 0) & (vv >= 0) & (uu + vv <= 1) & (t > 0) & (t < reach)).any(1)
    return free.reshape(-1, rays).mean(1)


def blend(at, points, values, chunk=1024):
    """A value for every place, from the four nearest points that have one."""
    out = np.empty(len(at)); k = min(4, len(points)); p2 = (points * points).sum(1)
    for s in range(0, len(at), chunk):
        q = at[s:s + chunk]; d2 = np.maximum((q * q).sum(1)[:, None] + p2[None] - 2 * q @ points.T, 0)
        near = np.argpartition(d2, k - 1, axis=1)[:, :k] if k < len(points) else np.tile(np.arange(k), (len(q), 1))
        w = 1 / (np.take_along_axis(d2, near, 1) + 1e-9); out[s:s + chunk] = (values[near] * w).sum(1) / w.sum(1)
    return out


def together(part, faces, also=None):
    """Groups of faces that share corners (and have the same `also`)."""
    root = {}
    def find(x):
        while root[x] != x: root[x] = root[root[x]]; x = root[x]
        return x
    spot = np.round(part.points / 2e-6).astype(np.int64); first = {}
    for f in faces:
        ks = [(also[f] if also is not None else 0,) + tuple(spot[v]) for v in part.faces[f]]
        for k in ks: root.setdefault(k, k)
        a = find(ks[0])
        for k in ks[1:]: root[find(k)] = a
        first[f] = ks[0]
    groups = {}
    for f in faces: groups.setdefault(find(first[f]), []).append(f)
    return [np.array(g) for g in groups.values()]


def islands(part):
    """The lamps and panels of a mesh."""
    return together(part, np.nonzero(part.kind)[0], part.kind)


# --- the lamps' picture ---------------------------------------------------------------------------------------------

def charts(part, group):
    """Cuts a lamp into pieces that lie flat: by the side of a box round it that each face looks at, and then what hangs together
    (a band's near side and the inside of its far one look the same way)."""
    n, a = part.normal[group], part.area[group]
    front = n[a.argmax()]; near = n @ front > 0.6
    front = (n[near] * a[near, None]).sum(0); front /= np.linalg.norm(front)
    p = part.tri[group].reshape(-1, 3); p = p - p.mean(0); flat = p - (p @ front)[:, None] * front
    _, _, axes = np.linalg.svd(flat, full_matrices=False)
    right = axes[0] - (axes[0] @ front) * front; right /= np.linalg.norm(right)
    up = np.cross(front, right)
    sides = np.array([front, -front, right, -right, up, -up])
    # A little more than its fair share for the front: a flat lens keeps its bevel.
    look = (n @ sides.T) + np.array([0.18, 0, 0, 0, 0, 0]); best = look.argmax(1)
    out = []
    for k, (u, v) in enumerate([(right, up), (up, right), (up, front), (front, up), (front, right), (right, front)]):
        mine = group[best == k]
        if len(mine): out += [(g, u, v) for g in together(part, mine)]
    return out


def pack(sizes, room):
    """Shelves: where each piece goes in a square of side `room`, or None if they don't fit. The first corner stays black."""
    spots = [None] * len(sizes); x, y, shelf = 4, 0, 4
    for i in sorted(range(len(sizes)), key=lambda i: -sizes[i][1]):
        w, h = sizes[i]
        if w > room: return None
        if x + w > room: x, y, shelf = 0, y + shelf, 0
        if y + h > room: return None
        spots[i] = (x, y); x += w; shelf = max(shelf, h)
    return spots


def raster(uv, size):
    """The pixels whose middle lies in a triangle of pixel coordinates, and where in it."""
    lo = np.maximum(np.floor(uv.min(0) - 0.5).astype(int), 0); hi = np.minimum(np.ceil(uv.max(0) + 0.5).astype(int), size - 1)
    if (hi < lo).any(): return None
    x, y = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1)); x, y = x.ravel(), y.ravel()
    a, b, c = uv; e1, e2 = b - a, c - a; det = e1[0] * e2[1] - e1[1] * e2[0]
    if abs(det) < 1e-12: return None
    px, py = x + 0.5 - a[0], y + 0.5 - a[1]
    u = (px * e2[1] - py * e2[0]) / det; v = (e1[0] * py - e1[1] * px) / det
    inside = (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6)
    return x[inside], y[inside], u[inside], v[inside]


def touched(uv, size, reach=1.0):
    """The pixels whose middle is within `reach` of a triangle of pixel coordinates, the spot in it that's nearest to each, and how
    far off that is. raster() leaves out the pixels a narrow one only grazes, and those are what it's drawn with."""
    lo = np.maximum(np.floor(uv.min(0) - 0.5 - reach).astype(int), 0); hi = np.minimum(np.ceil(uv.max(0) + 0.5 + reach).astype(int), size - 1)
    if (hi < lo).any(): return None
    x, y = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1)); x, y = x.ravel(), y.ravel()
    p = np.stack([x + 0.5, y + 0.5], 1); far = np.full(len(p), np.inf); spot = np.zeros((len(p), 3))
    for i in range(3):
        j = (i + 1) % 3; e = uv[j] - uv[i]; t = np.clip((p - uv[i]) @ e / max(e @ e, 1e-12), 0, 1)
        d = np.linalg.norm(p - uv[i] - t[:, None] * e, axis=1); better = d < far
        far[better] = d[better]; spot[better] = 0; spot[better, i] = 1 - t[better]; spot[better, j] = t[better]
    a, b, c = uv; e1, e2 = b - a, c - a; det = e1[0] * e2[1] - e1[1] * e2[0]
    if abs(det) > 1e-12:
        q = p - a; u = (q[:, 0] * e2[1] - q[:, 1] * e2[0]) / det; v = (e1[0] * q[:, 1] - e1[1] * q[:, 0]) / det
        inside = (u >= 0) & (v >= 0) & (u + v <= 1); far[inside] = 0; spot[inside] = np.stack([1 - u - v, u, v], 1)[inside]
    near = far < reach
    return x[near], y[near], spot[near], far[near]


def spread(value, known, rounds):
    """Carries the edge pixels outwards, so no seam shows when the picture is drawn small."""
    for _ in range(rounds):
        total = np.zeros_like(value); count = np.zeros(value.shape)
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)):
            k = np.roll(np.roll(known, dx, 1), dy, 0); total += np.where(k, np.roll(np.roll(value, dx, 1), dy, 0), 0); count += k
        new = ~known & (count > 0); value[new] = total[new] / count[new]; known = known | new
    return value


def png(path, light):
    """A grey picture, written as colour (one channel alone could come back as red)."""
    byte = np.clip(np.round(255 * np.where(light <= 0.0031308, 12.92 * light, 1.055 * np.maximum(light, 1e-9) ** (1 / 2.4) - 0.055)), 0, 255).astype(np.uint8)
    h, w = byte.shape; rgb = np.repeat(byte[:, :, None], 3, 2)
    left = np.zeros_like(rgb); left[:, 1:] = rgb[:, :-1]
    rows = np.concatenate([np.ones((h, 1), np.uint8), (rgb - left).reshape(h, -1)], 1).tobytes()
    def block(tag, data): return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + block(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + block(b"IDAT", zlib.compress(rows, 9)) + block(b"IEND", b""))


# --- one model ------------------------------------------------------------------------------------------------------

def light(path, out, pictures=None):
    """`pictures`: the folder for the light on the armour. None: there isn't any."""
    work = tempfile.mkdtemp(prefix="lamps-"); name = os.path.splitext(os.path.basename(path))[0]
    package = Sdf.ZipFile.Open(path); files = package.GetFileNames()
    for f in files:
        os.makedirs(os.path.dirname(os.path.join(work, f)) or work, exist_ok=True)
        open(os.path.join(work, f), "wb").write(package.GetFile(f))
    stage = Usd.Stage.Open(os.path.join(work, files[0])); unit = UsdGeom.GetStageMetersPerUnit(stage)
    cache = UsdGeom.XformCache(FIRST)
    parts = [Part(p, cache, unit) for p in stage.Traverse() if p.IsA(UsdGeom.Mesh)]
    parts = [p for p in parts if len(p.faces)]
    if not any((p.kind == 2).any() for p in parts): return print(name, "has no lamps")

    everything = np.concatenate([p.tri for p in parts]); own = np.concatenate([np.full(len(p.tri), i) for i, p in enumerate(parts)]); number = np.concatenate([np.arange(len(p.tri)) for p in parts])
    lid = np.array(["/Lid" in str(p.prim.GetPath()) for p in parts])      # these swing open: what's behind one isn't hidden
    pieces, lamps = [], []   # (part, faces, u, v, lamp), and each lamp's hot points
    dark = []                # what nobody can see: it gets one black corner of the picture between it
    shine = {}               # a lamp's first face -> how to light any place on it
    for i, part in enumerate(parts):
        for group in islands(part):
            lamp = part.kind[group[0]] == 2
            size = math.sqrt(part.area[group].sum()); s, sn, sa, on = sample(part.tri[group], part.normal[group], min(max(size / 30, 0.0002), 0.0008))
            lo, hi = s.min(0) - 0.006, s.max(0) + 0.006
            close = ((everything.max(1) >= lo) & (everything.min(1) <= hi)).all(1) & ~((own == i) & np.isin(number, group)) & ((own == i) | ~lid[own])
            free = openness(s, sn, everything[close]); seen = free > 0.12
            if not seen.any(): seen[:] = True
            if lamp:
                ends, bends = edges(part.tri[group], part.normal[group])
                rim = np.concatenate([s[seen][border(s[seen], sn[seen], s[~seen], sn[~seen], min(RIM, 0.2 * size))], ends]) if (~seen).any() else ends
                # One that hardly touches anything is a crystal: its rim is its edges.
                crystal = len(rim) == 0 or len(ends) == 0 and seen.mean() > 0.85
                if crystal: rim = bends if len(bends) else rim if len(rim) else s[:1]
                far = nearest(s, rim); top = max(np.percentile(far[seen], 98), 1e-5)
                # (Not a small ball or a spike: every speck of a face would be a lamp of its own. It's as hot all over.)
                here = np.full(len(s), top) if crystal else np.clip(span(s, far, seen), 0.3 * top, top)
                def heat(far, here, even=crystal and top < 0.0006): return np.full(len(far), 0.3) if even else lamp_light(np.clip(far / here, 0, 1))
                shine[id(part), group[0]] = lambda at, rim=rim, heat=heat, s=s, here=here: heat(nearest(at, rim), blend(at, s, here))
                lamps.append((s[seen], sn[seen], sa[seen] * (0.08 + 0.9 * heat(far[seen], here[seen]))))
            else:
                shine[id(part), group[0]] = lambda at, s=s, free=free: panel_light(blend(at, s, free))
            shown = set(group[np.unique(on[free > 0.02])])
            for faces, u, v in charts(part, group):
                if shown.isdisjoint(faces): dark.append((part, faces))
                else: pieces.append((part, faces, u, v, group[0]))

    uvs = {id(p): p.uv() for p in parts}; paper, fine = {}, 0
    for sort, size in ATLAS.items():
        mine = [p for p in pieces if p[0].kind[p[4]] == sort]
        if not mine and not any(part.kind[faces[0]] == sort for part, faces in dark): continue
        # As many pixels as fit, and the small ones more than their share.
        flat = []
        for part, faces, u, v, _ in mine:
            q = part.tri[faces].reshape(-1, 3); xy = np.stack([q @ u, q @ v], 1); flat.append((xy - xy.min(0)).reshape(-1, 3, 2))
        keen = [(0.004 / max(f.max(), 1e-6)) ** 0.45 for f in flat]
        def room(scale): return [tuple(int(math.ceil(x)) + 1 + 2 * GAP for x in f.reshape(-1, 2).max(0) * scale * k) for f, k in zip(flat, keen)]
        def fit(size):
            lo, hi = 10.0, 3e5
            for _ in range(40):
                mid = math.sqrt(lo * hi)
                if pack(room(mid), size): lo = mid
                else: hi = mid
            return lo
        lo = fit(size)
        if sort == 2 and lo * 0.004 < FINE: size *= 2; lo = fit(size)
        spots = pack(room(lo), size)
        for part, faces in dark:
            if part.kind[faces[0]] == sort: uvs[id(part)][faces] = (2 / size, 1 - 2 / size)
        value, known = np.zeros((size, size)), np.zeros((size, size), bool)
        for (part, faces, _, _, lamp), xy, k, spot in zip(mine, flat, keen, spots or []):
            pix = xy * lo * k + np.array(spot) + GAP + 0.5
            uvs[id(part)][faces] = np.stack([pix[..., 0] / size, 1 - pix[..., 1] / size], -1)
            where, at = [], []
            for f, t in zip(faces, pix):
                got = raster(t, size)
                if got is None or len(got[0]) == 0: continue
                x, y, u, v = got; tri = part.tri[f]
                where.append(np.stack([x, y], 1)); at.append(tri[0] + u[:, None] * (tri[1] - tri[0]) + v[:, None] * (tri[2] - tri[0]))
            if not where:   # thinner than a pixel
                x, y = np.clip(pix.reshape(-1, 2).astype(int).T, 0, size - 1); where, at = [np.stack([x, y], 1)], [part.tri[faces].reshape(-1, 3)]
            where, at = np.concatenate(where), np.concatenate(at)
            value[where[:, 1], where[:, 0]] = shine[id(part), lamp](at)
            known[where[:, 1], where[:, 0]] = True
        known[:4, :4] = True; paper[sort] = spread(value, known, GAP + 2)
        if sort == 2: fine = lo * 0.004
    for part in parts: part.set_uv(uvs[id(part)]) if part.kind.any() else None

    # The light on the armour round the lamps.
    across = SPILL[int(sum((p.kind == 0).sum() for p in parts) > 3000)]; glow, count = np.zeros((across, across)), np.zeros((across, across))
    lp = np.concatenate([l[0] for l in lamps]); ln = np.concatenate([l[1] for l in lamps]); lw = np.concatenate([l[2] for l in lamps])
    keep = np.arange(len(lp)); step = max(len(keep) // 4000, 1); lp, ln, lw = lp[::step], ln[::step], lw[::step] * step
    for part in parts if pictures else []:
        uv = uvs[id(part)] if part.kind.any() else part.uv()
        body = np.nonzero(part.kind == 0)[0]
        if not len(body): continue
        corners = np.concatenate([part.tri[body], part.tri[body].mean(1, keepdims=True)], 1)
        near = nearest(corners.reshape(-1, 3), lp).reshape(-1, 4).min(1) < 0.0105
        wide = np.stack([uv[body][..., 0] % 1.0000001, 1 - uv[body][..., 1] % 1.0000001], -1) * across
        spotted, at, facing, counts = [], [], [], []
        for f, t, close in zip(body, wide, near):
            got = touched(t, across)
            if got is None: continue
            x, y, spot, far = got; much = np.where(far > 0, 0.02 * (1 - far) ** 2, 1.0) + 1e-9     # a pixel is its own face's first
            np.add.at(count, (y, x), much)
            if not close: continue
            spotted.append(np.stack([x, y], 1)); at.append(spot @ part.tri[f]); facing.append(spot @ part.bend[f]); counts.append(much)
        if not spotted: continue
        spotted, at, facing, counts = (np.concatenate(v) for v in (spotted, at, facing, counts)); got = np.empty(len(at))
        facing /= np.maximum(np.linalg.norm(facing, axis=1), 1e-9)[:, None]
        for s in range(0, len(at), 1024):
            way = lp[None] - at[s:s + 1024, None]; r2 = (way * way).sum(2); r = np.sqrt(np.maximum(r2, 1e-12))
            sees = np.clip((way * facing[s:s + 1024, None]).sum(2) / r * 0.7 + 0.35, 0, 1)     # some of it is haze: flat armour beside a flat lens still gets a little
            shows = np.clip(-(way * ln[None]).sum(2) / r * 0.7 + 0.35, 0, 1)
            got[s:s + 1024] = (lw[None] * sees * shows / (math.pi * (r2 + 0.0005 ** 2)) * np.clip(1 - r / 0.010, 0, 1)).sum(1)
        np.add.at(glow, (spotted[:, 1], spotted[:, 0]), (1 - np.exp(-6 * got)) * counts)
    gknown = count > 0; glow = spread(glow / np.maximum(count, 1e-12), gknown, 4)
    if pictures: png(os.path.join(pictures, f"spill_{name}.png"), glow)

    # Into the materials.
    folder = os.path.join(work, "textures"); os.makedirs(folder, exist_ok=True)
    names = {sort: f"textures/{name}_{what}.png" for sort, what in ((2, "lamps"), (1, "panels")) if sort in paper}
    for sort, file in names.items(): png(os.path.join(work, file), paper[sort])
    for prim in stage.Traverse():
        if not prim.IsA(UsdShade.Material): continue
        sort = 2 if prim.GetName().startswith("Light") else 1 if prim.GetName().startswith("Accent") else 0
        shader = next((UsdShade.Shader(q) for q in Usd.PrimRange(prim) if q.IsA(UsdShade.Shader) and UsdShade.Shader(q).GetIdAttr().Get() == "UsdPreviewSurface"), None)
        if shader is None or sort not in names: continue
        reader = UsdShade.Shader.Define(stage, prim.GetPath().AppendChild("LampUV")); reader.CreateIdAttr("UsdPrimvarReader_float2")
        reader.CreateInput("varname", Sdf.ValueTypeNames.String).Set("st"); reader.CreateOutput("result", Sdf.ValueTypeNames.Float2)
        picture_ = UsdShade.Shader.Define(stage, prim.GetPath().AppendChild("LampPicture")); picture_.CreateIdAttr("UsdUVTexture")
        picture_.CreateInput("file", Sdf.ValueTypeNames.Asset).Set(Sdf.AssetPath("./" + names[sort]))
        picture_.CreateInput("sourceColorSpace", Sdf.ValueTypeNames.Token).Set("sRGB")
        for wrap in ("wrapS", "wrapT"): picture_.CreateInput(wrap, Sdf.ValueTypeNames.Token).Set("clamp")
        picture_.CreateInput("st", Sdf.ValueTypeNames.Float2).ConnectToSource(reader.ConnectableAPI(), "result")
        picture_.CreateOutput("rgb", Sdf.ValueTypeNames.Float3)
        emit = shader.GetInput("emissiveColor") or shader.CreateInput("emissiveColor", Sdf.ValueTypeNames.Color3f)
        emit.GetAttr().Clear(); emit.ConnectToSource(picture_.ConnectableAPI(), "rgb")
    layer = os.path.join(work, "out-" + files[0]); stage.GetRootLayer().Export(layer); os.replace(layer, os.path.join(work, files[0]))
    order = files + [n for n in names.values() if n not in files]
    temp = out + ".part"
    with Sdf.ZipFileWriter.CreateNew(temp) as z:
        for f in order: z.AddFile(os.path.join(work, f), f)
    os.replace(temp, out)
    print(f"{name}: {len(lamps)} lamps, {len(pieces)} pieces, a 4 mm lamp {fine:.0f} px wide, glow on {(glow > 0.02).sum() / max(gknown.sum(), 1) * 100:.1f} % of the armour (most {glow.max():.2f}), {os.path.getsize(out) // 1000} kB")


if __name__ == "__main__":
    # (The gloves light nothing: their armour is a hand's width from your eyes, and the light would only blur it.)
    textures = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Palmkeep", "Resources", "Textures")
    for path in sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]:
        light(path, path, None if os.path.basename(path) == "Glove.usdz" else textures)
