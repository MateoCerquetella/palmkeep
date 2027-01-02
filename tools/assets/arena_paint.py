"""Paint for the arenas' floors. own_arena.py models a floor and measures it from straight above: which way every spot faces,
how deep and how sheltered it lies, which part it belongs to. This gives it metal, wear, water and shine, and saves the
pictures the game wants. Only numpy and OpenImageIO, so trying another paint needs no Blender:

    <Blender's python> tools/assets/arena_paint.py <folder with heights.npz> <out folder> heights [size]
"""
import json
import math
import os
import sys

import numpy as np

SPAN = 720.0  # mm across the picture, both ways

# What a floor is made of: colour (linear), roughness, how readily its edges wear bright, and its grain.
PAINTS = {
    "pit": ((0.016, 0.017, 0.020), 0.72, 0.0, None),          # what you see down a gap
    "screw": ((0.210, 0.212, 0.218), 0.26, 0.2, "turned"),
    # Chrome Heights
    "satin": ((0.108, 0.113, 0.123), 0.31, 0.7, "brushed"),
    "pale": ((0.176, 0.170, 0.162), 0.27, 0.7, "brushed"),    # a warmer metal, next to all that blue
    "anodised": ((0.040, 0.043, 0.051), 0.37, 0.8, "blasted"),
    "grip": ((0.060, 0.063, 0.071), 0.46, 0.8, "blasted"),
    "inlay": ((0.262, 0.243, 0.212), 0.14, 0.0, "polished"),
    "pane": ((0.007, 0.009, 0.013), 0.045, 0.0, None),
    "fin": ((0.092, 0.095, 0.102), 0.34, 0.9, "blasted"),
    # Neon Docks
    "deck": ((0.078, 0.094, 0.108), 0.50, 0.9, "blasted"),    # paint on heavy plate
    "patch": ((0.070, 0.080, 0.089), 0.50, 0.9, "blasted"),
    "treadplate": ((0.128, 0.132, 0.138), 0.40, 0.9, "blasted"),
    "worn": ((0.094, 0.096, 0.101), 0.40, 0.8, "blasted"),    # steel with hardly any paint left
    "bead": ((0.080, 0.094, 0.106), 0.46, 0.45, None),        # weld, painted over
    # The Core
    "armour": ((0.276, 0.146, 0.094), 0.26, 0.9, "ringed"),   # bronze (redder than it looks: your side's light is blue)
    "scorched": ((0.088, 0.078, 0.088), 0.32, 0.9, "ringed"),  # steel burnt blue-black
    "ribbed": ((0.064, 0.056, 0.061), 0.40, 0.9, "ringed"),
    "rail": ((0.176, 0.146, 0.140), 0.27, 0.9, "blasted"),
    "bolt": ((0.214, 0.182, 0.170), 0.25, 0.6, "turned"),
    "cable": ((0.030, 0.029, 0.030), 0.55, 0.0, None),
    "ember": ((0.060, 0.034, 0.016), 0.45, 0.0, None),        # the cable that glows
}
BARE = np.array((0.285, 0.285, 0.290), np.float32)  # metal with nothing left on it
# The enamel each half is painted in: yours the one near you (the lower half of the picture), and theirs.
YOURS, THEIRS = np.array(((0.013, 0.078, 0.215), (0.205, 0.0125, 0.0175)), np.float32)


# MARK: Tools

def span(v, a, b):
    """0 at a, 1 at b, smooth at both ends (a may be the larger)."""
    t = np.clip((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def enlarge(a, k):
    """k times as many pixels each way, blended."""
    if k == 1:
        return a
    for axis in (0, 1):
        n = a.shape[axis]
        at = np.clip((np.arange(n * k, dtype=np.float32) + 0.5) / k - 0.5, 0, n - 1)
        i = np.minimum(at.astype(np.int32), n - 2)
        f = (at - i).astype(np.float32)
        f = f[:, None] if axis == 0 else f[None]
        a = np.take(a, i, axis) * (1 - f) + np.take(a, i + 1, axis) * f
    return a


def shrink(a, k):
    """The mean of every k x k pixels."""
    h, w = a.shape[0] // k, a.shape[1] // k
    return a.reshape(h, k, w, k, *a.shape[2:]).mean((1, 3), dtype=np.float32)


def blur(a, r):
    """Softened over about r pixels."""
    r = max(1, int(round(r)))
    for axis in (0, 1):
        for _ in range(2):
            wide = np.pad(a, [(r + 1, r) if k == axis else (0, 0) for k in (0, 1)], mode="edge")
            c = np.cumsum(wide, axis=axis, dtype=np.float64)
            n = c.shape[axis]
            a = ((np.take(c, np.arange(2 * r + 1, n), axis) - np.take(c, np.arange(0, n - 2 * r - 1), axis)) / (2 * r + 1)).astype(np.float32)
    return a


def clouds(u, v, seed, wrap=256):
    """Smooth random values (0-1) over a plane, one per unit cell, blended."""
    table = np.random.default_rng(seed).random((wrap, wrap), np.float32)
    iu, iv = np.floor(u), np.floor(v)
    fu, fv = (u - iu).astype(np.float32), (v - iv).astype(np.float32)
    iu, iv = iu.astype(np.int32) % wrap, iv.astype(np.int32) % wrap
    fu, fv = fu * fu * (3 - 2 * fu), fv * fv * (3 - 2 * fv)
    ju, jv = (iu + 1) % wrap, (iv + 1) % wrap
    low = table[iv, iu] * (1 - fu) + table[iv, ju] * fu
    return low * (1 - fv) + (table[jv, iu] * (1 - fu) + table[jv, ju] * fu) * fv


def write(path, a, quality=(94,), most=1500):
    """A picture out of values 0-1, as it stands: no colour space, no chroma lost. quality: the first of these that gives
    a file under so many KB (a JPEG's ripples round fine lines show as bumps in a normal map)."""
    import OpenImageIO as oiio
    a = (np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8)
    a = a[..., None] if a.ndim == 2 else a
    for q in quality:
        spec = oiio.ImageSpec(a.shape[1], a.shape[0], a.shape[2], "uint8")
        spec.attribute("Compression", f"jpeg:{q}")
        spec.attribute("jpeg:subsampling", "4:4:4")
        f = oiio.ImageOutput.create(path)
        if not (f and f.open(path, spec) and f.write_image(np.ascontiguousarray(a)) and f.close()):
            raise RuntimeError(f"can't write {path}: {oiio.geterror()}")
        if os.path.getsize(path) < most * 1024:
            break
    print(f"WROTE {os.path.basename(path)}  {a.shape[1]} x {a.shape[0]}  {os.path.getsize(path) // 1024} KB (quality {q})")


def srgb(v):
    v = np.clip(v, 0, 1)
    return np.where(v <= 0.0031308, v * 12.92, 1.055 * v ** (1 / 2.4) - 0.055)


# MARK: The measured floor

class Ground:
    """What own_arena.measure found, twice as fine as the finished picture. x to the right, y up the picture (mm)."""

    def __init__(self, path, size):
        d = np.load(path)
        self.part, self.paint = d["part"], d["paint"]
        k = max(1, self.part.shape[0] // (2 * size))  # a small try-out of a big measurement
        self.part, self.paint = self.part[::k, ::k], self.paint[::k, ::k]
        self.nx, self.ny = (d[a][::k, ::k].astype(np.float32) / 32767 for a in ("nx", "ny"))
        self.z = d["z"][::k, ::k].astype(np.float32) / 1000
        n = self.n = self.part.shape[0]
        self.size, self.mm = n // 2, SPAN / n
        about = json.loads(str(d["about"]))
        self.names, self.parts = about["paints"], about["parts"]
        ao = d["ao"].astype(np.float32) / 255
        while ao.shape[0] > n:
            ao = shrink(ao, 2)
        ao = np.stack([enlarge(ao[..., i], n // ao.shape[0]) for i in range(3)], -1)
        self.open, self.tight, self.edge = ao[..., 0], ao[..., 1], 1 - ao[..., 2]
        line = ((np.arange(n, dtype=np.float32) + 0.5) * self.mm - SPAN / 2)
        self.x, self.y = np.broadcast_to(line[None], (n, n)), np.broadcast_to(-line[:, None], (n, n))
        self.rng = np.random.default_rng(5)
        self.borders()

    def of(self, key, other=0.0):
        """A number every part has (or other), spread over its pixels."""
        return np.array([p.get(key, other) for p in self.parts], np.float32)[self.part]

    def each(self, seed, spread=1.0):
        """A random number for every part, spread over its pixels."""
        return (np.random.default_rng(seed).normal(0, spread, len(self.parts)).clip(-2 * spread, 2 * spread).astype(np.float32))[self.part]

    def noise(self, cell, octaves=4, seed=0, along=None, stretch=1.0, keep=0.5):
        """Clouds within clouds round 0.5, the biggest cell mm across. Drawn out stretch times along an angle
        (degrees: a number, or one for every pixel)."""
        k = 1
        if not isinstance(along, np.ndarray):
            k = int(np.clip(2 ** math.floor(math.log2(max(1.0, cell / 2 ** (octaves - 1) / self.mm / 3))), 1, 8))
        x, y = (self.x[::k, ::k] + (k - 1) / 2 * self.mm, self.y[::k, ::k] - (k - 1) / 2 * self.mm)
        if along is not None:
            a = np.radians(along)
            c, s = np.cos(a), np.sin(a)
            x, y = (x * c + y * s) / stretch, y * c - x * s
        out, weight, total = 0.0, 1.0, 0.0
        for o in range(octaves):
            f = 2 ** o / cell
            out = out + weight * clouds(x * f + 17.3 * o + 0.37 * seed, y * f - 9.1 * o + 0.71 * seed, 1000 * seed + o)
            total, weight = total + weight, weight * keep
        return enlarge((out / total).astype(np.float32), k)

    def borders(self):
        """How far it is to a plate's edge (mm, 99 for what isn't one), and which way."""
        n = self.n
        self.rim, self.ex, self.ey = np.full((n, n), 99, np.float32), np.zeros((n, n), np.float32), np.zeros((n, n), np.float32)
        for i, p in enumerate(self.parts):
            if "loops" not in p:
                continue
            outer = np.array(p["loops"][0])
            lo, hi = outer.min(0), outer.max(0)
            a, b = (int(np.clip((v + SPAN / 2) / self.mm, 0, n)) for v in (lo[0], hi[0] + self.mm))
            c, d = (int(np.clip((SPAN / 2 - v) / self.mm, 0, n)) for v in (hi[1], lo[1] - self.mm))
            mine = self.part[c:d, a:b] == i
            if not mine.any():
                continue
            x, y = self.x[c:d, a:b][mine], self.y[c:d, a:b][mine]
            best, bx, by = np.full(x.shape, 99.0 ** 2, np.float32), np.zeros_like(x), np.zeros_like(x)
            for loop in p["loops"]:
                loop = np.array(loop, np.float32)
                for p0, p1 in zip(loop, np.roll(loop, -1, 0)):
                    e = p1 - p0
                    t = np.clip(((x - p0[0]) * e[0] + (y - p0[1]) * e[1]) / max(1e-6, float(e @ e)), 0, 1)
                    dx, dy = p0[0] + t * e[0] - x, p0[1] + t * e[1] - y
                    q = dx * dx + dy * dy
                    near = q < best
                    best[near], bx[near], by[near] = q[near], dx[near], dy[near]
            r = np.sqrt(best)
            self.rim[c:d, a:b][mine] = r
            self.ex[c:d, a:b][mine], self.ey[c:d, a:b][mine] = bx / np.maximum(r, 1e-3), by / np.maximum(r, 1e-3)

    def lines(self, n, seed, length, width, bend=0.0, where=None):
        """Scratches: n thin strokes of random length (mm, from and to) thrown over the floor."""
        rng, out = np.random.default_rng(seed), np.zeros((self.n, self.n), np.float32)
        for _ in range(n):
            x0, y0, a = rng.uniform(-SPAN / 2, SPAN / 2), rng.uniform(-SPAN / 2, SPAN / 2), rng.uniform(0, 2 * math.pi)
            long, wide, hard, curve = rng.uniform(*length), rng.uniform(*width), rng.uniform(0.35, 1), rng.normal(0, 1) * bend
            half = long / 2 + 2 + abs(curve) * long ** 2 / 4
            i, j = (int(np.clip((v + SPAN / 2) / self.mm, 0, self.n)) for v in (x0 - half, x0 + half))
            k, m = (int(np.clip((SPAN / 2 - v) / self.mm, 0, self.n)) for v in (y0 + half, y0 - half))
            if i >= j or k >= m:
                continue
            x, y = self.x[k:m, i:j] - x0, self.y[k:m, i:j] - y0
            t, s = x * math.cos(a) + y * math.sin(a), y * math.cos(a) - x * math.sin(a)
            s = s - curve * t * t
            on = np.clip(1.2 - np.abs(s) / wide, 0, 1) * np.clip((long / 2 - np.abs(t)) / (long * 0.2), 0, 1)
            np.maximum(out[k:m, i:j], on * hard, out=out[k:m, i:j])
        return out if where is None else out * where


class Skin:
    """The pictures in the making: colour (linear), roughness, and how far every spot leans to the right (p) and up (q)."""

    def __init__(self, g):
        self.g = g
        look = [PAINTS.get(n, PAINTS["pit"]) for n in g.names]
        self.rgb = np.array([p[0] for p in look], np.float32)[g.paint]
        self.rough = np.array([p[1] for p in look], np.float32)[g.paint]
        self.chip = np.array([p[2] for p in look], np.float32)[g.paint]
        self.grain = {k: np.isin(g.paint, [i for i, p in enumerate(look) if p[3] == k]) for k in ("brushed", "blasted", "polished", "turned", "ringed")}
        up = np.sqrt(np.clip(1 - g.nx ** 2 - g.ny ** 2, 0.06, 1))
        self.p, self.q = g.nx / up, g.ny / up
        self.glow = None

    def shade(self, k):
        self.rgb *= k[..., None]

    def mix(self, m, colour, rough=None):
        """Another colour (and shine) as far as m says."""
        self.rgb += (np.asarray(colour, np.float32) - self.rgb) * m[..., None]
        if rough is not None:
            self.rough += (rough - self.rough) * m

    def lean(self, p, q):
        self.p += p
        self.q += q

    def enamel(self, m, rough=0.30):
        """Painted in the side's colour as far as m says, over whatever grain, ribs and dents the plate has."""
        tone = self.rgb @ np.array((0.2126, 0.7152, 0.0722), np.float32)
        own = np.array([max(0.01, sum(k * c for k, c in zip((0.2126, 0.7152, 0.0722), PAINTS.get(n, PAINTS["pit"])[0]))) for n in self.g.names], np.float32)
        tone = np.clip(0.45 + 0.55 * tone / own[self.g.paint], 0.35, 1.5)
        side = np.where((self.g.y < 0)[..., None], YOURS, THEIRS)
        self.rgb += (side * tone[..., None] - self.rgb) * m[..., None]
        self.rough += (rough - self.rough) * m

    def light(self, paint, strength, spill=1.6):
        """Lit from behind in the side's colour: the glass itself, and a little of it on the metal round it."""
        g = self.g
        lit = self.is_(paint).astype(np.float32)
        near = lit * (0.72 + 0.28 * g.noise(26, 2, 80)) + 0.16 * blur(lit, spill / g.mm) * (1 - lit)
        side = np.where((g.y < 0)[..., None], np.float32((0.09, 0.46, 1.0)), np.float32((1.0, 0.070, 0.055)))
        glow = (strength * near)[..., None] * side
        self.glow = glow if self.glow is None else self.glow + glow

    def is_(self, *paints):
        return np.isin(self.g.paint, [i for i, n in enumerate(self.g.names) if n in paints])

    # What every floor goes through

    def metal(self, tilt=0.011, roll=0.030, wave=0.0, tone=0.07):
        """Plates as they are when people have made them: each its own shade and leaning its own way by a fraction of a
        degree, rolled off a little at the edges, with the grain of whatever finished them. The grain is colour and shine
        only: leaning less than half a degree falls between two steps of an 8-bit picture and comes out as blocks."""
        g = self.g
        self.shade(1 + g.each(1, tone))
        self.rough *= 1 + g.each(2, 0.07)
        soft = np.exp(-g.rim / 4.5) * roll
        self.lean(g.each(3, tilt) + g.ex * soft, g.each(4, tilt) + g.ey * soft)
        if wave:
            sheet = g.noise(120, 2, 21)
            self.lean(np.gradient(sheet, axis=1) / g.mm * 120 * wave, -np.gradient(sheet, axis=0) / g.mm * 120 * wave)
        angle = g.of("angle")
        lines = g.noise(0.72, 1, 22, along=angle, stretch=60) - 0.5
        on = self.grain["brushed"].astype(np.float32) + 0.35 * self.grain["polished"]
        self.shade(1 + on * 0.17 * lines)
        self.rough += on * 0.05 * lines
        grit, more = g.noise(0.8, 2, 24) - 0.5, g.noise(0.8, 2, 25) - 0.5
        on = self.grain["blasted"].astype(np.float32)
        self.shade(1 + on * 0.18 * grit)
        self.lean(on * 0.05 * grit, on * 0.05 * more)

    def grooves(self):
        """A fine line milled along a plate's outline, as far in as the plate says (groove, mm)."""
        g = self.g
        deep = g.of("groove")
        d = np.where(deep > 0, g.rim - deep, 99)
        steep = 0.46 * np.sign(d) * span(np.abs(d), 0.10, 0.35) * span(np.abs(d), 0.95, 0.70)
        self.lean(g.ex * steep, g.ey * steep)
        self.shade(1 - 0.55 * (1 - span(np.abs(d), 0.20, 0.90)))

    def tread(self):
        """Raised patterns underfoot, in the fields made for them (a part says which, how far apart and which way)."""
        g = self.g
        field = self.is_("grip", "treadplate", "ribbed")
        pitch, a = g.of("pitch", 3.0), np.radians(g.of("angle"))
        u, v = (g.x * np.cos(a) + g.y * np.sin(a)) / pitch, (g.y * np.cos(a) - g.x * np.sin(a)) / pitch
        rib = field & (g.of("kind") == 0)
        # Ribs: flat on top, a flank either side.
        t = np.abs((v % 1) - 0.5) * 2
        side = np.sign((v % 1) - 0.5)
        flank = ((t > 0.42) & (t < 0.68)).astype(np.float32)
        top = 1 - span(t, 0.42, 0.68)
        steep = rib * flank * side * 0.55
        self.lean(-np.sin(a) * steep, np.cos(a) * steep)
        self.shade(1 + rib * (0.42 * top - 0.30))
        self.rough -= rib * top * 0.10
        # Studs: round, every other row shifted.
        stud = field & (g.of("kind") == 1)
        row = np.floor(v)
        du, dv = ((u + 0.5 * (row % 2)) % 1) - 0.5, (v % 1) - 0.5
        r = np.sqrt(du * du + dv * dv) + 1e-4
        flank = ((r > 0.17) & (r < 0.30)).astype(np.float32) * stud * 0.6
        lu, lv = du / r * flank, dv / r * flank
        self.lean(np.cos(a) * lu - np.sin(a) * lv, np.sin(a) * lu + np.cos(a) * lv)
        top = 1 - span(r, 0.17, 0.30)
        self.shade(1 + stud * (0.55 * top - 0.16))
        self.rough -= stud * top * 0.12
        # Tread plate: short bars, each at right angles to the next.
        bar = field & (g.of("kind") == 2)
        i, j = np.floor(u), np.floor(v)
        du, dv = (u % 1) - 0.5, (v % 1) - 0.5
        turn = np.where((i + j) % 2 == 0, 1.0, -1.0).astype(np.float32) * 0.7071
        s, t = (du + turn / 0.7071 * dv) * 0.7071, (dv - turn / 0.7071 * du) * 0.7071
        r = np.sqrt((s / 0.46) ** 2 + (t / 0.15) ** 2) + 1e-4
        flank = ((r > 0.62) & (r < 1.0)).astype(np.float32) * bar * 0.5
        lt = np.sign(t) * flank
        self.lean((np.cos(a) * -turn - np.sin(a) * 0.7071) * lt, (np.sin(a) * -turn + np.cos(a) * 0.7071) * lt)
        top = 1 - span(r, 0.6, 1.0)
        self.shade(1 + bar * (0.50 * top - 0.12))
        self.rough -= bar * top * 0.10
        # Weld: ripples, one behind the other.
        bead = self.is_("bead")
        t = (u * pitch) / 1.25 + 1.1 * ((g.y * np.cos(a) - g.x * np.sin(a) - self.middle()) / 1.7) ** 2
        ripple = ((t % 1) - 0.35) * bead * 0.42
        self.lean(np.cos(a) * ripple, np.sin(a) * ripple)
        self.shade(1 + ripple * 0.7)

    def middle(self):
        """How far across its own direction every part's middle lies (mm)."""
        g = self.g
        a = np.radians(np.array([p.get("angle", 0) for p in g.parts], np.float32))
        x, y = (np.array([p.get(k, 0) for p in g.parts], np.float32) for k in ("x", "y"))
        return (y * np.cos(a) - x * np.sin(a))[g.part]

    def worn(self, amount=1.0, grime=1.0):
        """Edges rubbed bright, dirt in the corners."""
        g = self.g
        chips = span(g.noise(6.5, 4, 31), 0.40, 0.62)
        long = span(g.noise(46, 3, 32), 0.36, 0.60)
        m = np.clip(g.edge * 2.3, 0, 1) * self.chip * (0.30 + 0.45 * chips + 0.45 * long * chips) * amount
        self.mix(np.clip(m, 0, 0.95), BARE, 0.24)
        dirt = np.clip((1 - g.tight) * 1.1, 0, 1) * (0.55 + 0.45 * span(g.noise(20, 4, 33), 0.35, 0.65)) * grime
        self.mix(np.clip(dirt, 0, 0.9) * 0.75, (0.020, 0.019, 0.019), 0.72)

    def step(self, m, high):
        """An edge where m begins: it lies high mm above what's round it (below, if less than 0)."""
        g = self.g
        h = blur(m, 0.12 / g.mm) * high
        self.lean(-np.gradient(h, axis=1) / g.mm, np.gradient(h, axis=0) / g.mm)

    def shelter(self):
        """Contact shading: what the sky can't reach is darker, never black."""
        g = self.g
        self.shade((0.30 + 0.70 * span(g.open, 0.10, 0.98)) * (0.52 + 0.48 * span(g.tight, 0.15, 0.96)))

    def save(self, name, out):
        g = self.g
        os.makedirs(out, exist_ok=True)
        rgb, rough = shrink(self.rgb, 2), shrink(self.rough, 2)
        k = 1 / np.sqrt(1 + self.p ** 2 + self.q ** 2)
        n = np.stack([shrink(self.p * k, 2), shrink(self.q * k, 2), shrink(k, 2)], -1)
        # Where the surface turns within a millimetre its glints would crawl as the player moves: rougher there, by as much
        # as the directions spread.
        mean = np.sqrt(sum(blur(n[..., i], 0.45 / (2 * g.mm)) ** 2 for i in range(3)))
        spread = np.clip((1 - mean) / np.maximum(mean, 0.2) - 0.0015, 0, 0.12)
        rough = np.clip((np.clip(rough, 0.03, 1) ** 4 + 1.2 * spread) ** 0.25, 0.03, 0.9)
        n /= np.linalg.norm(n, axis=-1, keepdims=True)
        light = rgb @ np.array((0.2126, 0.7152, 0.0722), np.float32)
        middle = light[:, g.size // 6: -g.size // 6]
        print(f"LIGHT {name}: albedo {light.mean():.3f} on average ({middle.mean():.3f} on the usual board), 1% darker than "
              f"{np.quantile(light, 0.01):.3f}, 1% lighter than {np.quantile(light, 0.99):.3f}, brightest {light.max():.3f}; "
              f"roughness {rough.mean():.2f} ({np.quantile(rough, 0.02):.2f} to {np.quantile(rough, 0.98):.2f})")
        write(os.path.join(out, f"deck_{name}_albedo.jpg"), srgb(rgb))
        write(os.path.join(out, f"deck_{name}_normal.jpg"), n * 0.5 + 0.5, (98, 97, 96, 95, 94, 93, 92, 90), 1560)
        write(os.path.join(out, f"deck_{name}_rough.jpg"), shrink(rough, 2))
        if self.glow is not None:
            write(os.path.join(out, f"deck_{name}_glow.jpg"), srgb(shrink(self.glow, 4)))


# MARK: The floors

def heights(g):
    """Clean and expensive: enamelled plates round a pad of satin metal, polished inlays, lit glass."""
    s = Skin(g)
    s.metal(tilt=0.012, roll=0.030, tone=0.055)
    s.grooves()
    s.tread()
    s.enamel(0.94 * s.is_("satin"))
    # Where feet and wheels go it's rubbed smoother; elsewhere a breath of dust.
    walked = span(g.noise(170, 2, 41), 0.40, 0.62)
    s.rough += (0.035 - 0.06 * walked) * (s.chip > 0)
    s.worn(0.7, 0.8)
    s.mix(g.lines(170, 42, (6, 40), (0.09, 0.20), 0.0015) * 0.28 * (s.chip > 0.3), BARE, 0.30)
    s.shelter()
    s.light("pane", 0.34)
    return s


def docks(g):
    """A cargo deck that's looked after: heavy plates, most of them in the side's paint, scuffed along their edges."""
    s = Skin(g)
    s.metal(tilt=0.009, roll=0.022, wave=0.012, tone=0.09)
    s.tread()
    coat = s.is_("deck", "patch", "treadplate").astype(np.float32)
    # Two in three are in the side's colour, the others dark primer.
    plates = s.is_("deck").astype(np.float32)
    picked = np.array([0.0 if "row" not in p else float((p["row"] * 2 + p["col"]) % 3 != 1) for p in g.parts], np.float32)[g.part]
    s.mix(plates * (1 - picked) * 0.9, (0.046, 0.049, 0.056), 0.44)
    s.enamel(0.94 * plates * picked, 0.36)
    # The paint has faded and been touched up.
    s.shade(1 + coat * 0.30 * (g.noise(150, 4, 51) - 0.5))
    # Things get dragged over it, mostly the way the plates lie: long rubs of dark rubber.
    drag = span(g.noise(9, 3, 53, along=3.0, stretch=11), 0.58, 0.80) * span(g.noise(95, 2, 54), 0.46, 0.70)
    s.mix(0.16 * drag * coat, (0.034, 0.035, 0.038), 0.50)
    # Paint gone, down to the primer or to the steel: along edges and round what stands up, in small flakes.
    near = np.exp(-g.rim / 2.6) + 0.8 * span(blur(g.edge, 2.0 / g.mm), 0.02, 0.20)
    flake, busy = g.noise(7.5, 4, 55, keep=0.6), span(g.noise(120, 4, 56, keep=0.6), 0.47, 0.66)
    gone = flake + 0.15 * near + 0.06 * busy - 0.075
    s.mix(coat * span(gone, 0.715, 0.735) * 0.75, (0.046, 0.038, 0.036), 0.55)
    bare = coat * span(gone + 0.05 * (g.noise(3.2, 2, 60) - 0.5), 0.745, 0.765)
    s.mix(bare, (0.136, 0.134, 0.133), 0.36)
    s.step(bare, -0.075)
    s.worn(0.8, 1.0)
    marks = g.lines(130, 57, (4, 46), (0.12, 0.30), 0.0012)
    s.mix(marks * (0.20 + 0.35 * busy) * s.chip, BARE, 0.34)
    # A little rust round the bolts.
    spots = np.clip(blur(s.is_("screw").astype(np.float32), 1.5 / g.mm) * 1.8, 0, 1)
    s.mix(0.30 * spots * span(g.noise(21, 4, 58), 0.56, 0.74), (0.090, 0.041, 0.021), 0.66)
    s.shelter()
    return s


def core(g):
    """The floor over a reactor: old bronze and burnt steel that has been hot for years, blue near the shaft, soot blown outward."""
    s = Skin(g)
    s.metal(tilt=0.011, roll=0.028, tone=0.08)
    s.grooves()
    s.tread()
    r, way = np.hypot(g.x, g.y), np.degrees(np.arctan2(g.y, g.x))
    # Turned on a very big lathe: the grain runs round the shaft.
    ring = s.grain["ringed"].astype(np.float32)
    lines = 0.6 * clouds(r / 0.75, way / 7 + 64, 69, 1024) + 0.4 * clouds(r / 2.6, way / 13 + 64, 70, 512) - 0.5
    s.shade(1 + ring * 0.34 * lines)
    s.rough += ring * (0.13 * lines + 0.14 * (g.noise(85, 4, 71) - 0.5))
    s.worn(1.0, 1.0)
    steel = (s.chip > 0).astype(np.float32)
    # Age: bronze goes brown but where it's rubbed, burnt steel rusts from its edges in. Along the plates' borders, never in
    # blots across them: those look like camouflage.
    bronze, burnt = s.is_("armour").astype(np.float32), s.is_("scorched", "ribbed").astype(np.float32)
    near = np.exp(-g.rim / 6.0)
    old = 0.34 * span(g.noise(75, 4, 72), 0.30, 0.75) + 0.75 * near * span(g.noise(14, 4, 73), 0.28, 0.66)
    s.mix(np.clip(0.66 * bronze * old, 0, 1), (0.074, 0.043, 0.034), 0.44)
    rust = near ** 0.8 * span(g.noise(5.5, 4, 74, keep=0.62), 0.42, 0.66) * span(g.noise(60, 2, 75), 0.34, 0.60)
    s.mix(0.62 * burnt * rust, (0.150, 0.056, 0.028), 0.56)
    # Heat: what steel turns as it gets hot, straw, bronze, violet, blue, the hottest inside. The ducts carry some of it out.
    heat = 1 - span(r + 54 * (g.noise(70, 4, 61) - 0.5) + 9 * g.each(62), 58, 262)
    duct = r * np.abs(np.sin(np.radians(way % 60 - 30)))  # mm to the nearest one's middle (they lie at 30, 90, 150 ...)
    heat = np.maximum(heat, 0.46 * span(duct + 40 * (g.noise(48, 5, 76) - 0.5) + 14 * span(r, 180, 400), 36, 8) * (1 - 0.72 * span(r, 170, 400)))
    # What isn't bronze is in the side's paint, out where it's cool enough for it to last. It went in blisters, not in a line.
    lasts = span(heat + 0.34 * (g.noise(13, 4, 81, keep=0.6) - 0.5), 0.30, 0.16)
    s.enamel(0.92 * burnt * lasts * (1 - 0.85 * near * rust), 0.34)
    for at, wide, colour in ((0.20, 0.17, (0.325, 0.164, 0.078)), (0.46, 0.18, (0.306, 0.115, 0.062)), (0.72, 0.11, (0.190, 0.100, 0.156)), (0.96, 0.19, (0.092, 0.146, 0.268))):
        s.mix(steel * np.exp(-((heat - at) / wide) ** 2) * 0.74, colour, None)
    s.shade(1 + ring * 0.30 * lines * heat)
    s.rough -= steel * 0.07 * heat
    # Soot, in long tongues away from the shaft.
    polar = clouds(way / 5.5 + 64, r / 95, 63) * 0.5 + clouds(way / 2.1 + 171, r / 48 + 7, 64) * 0.3 + clouds(way / 0.9 + 400, r / 26 + 3, 65, 512) * 0.2
    soot = span(polar + 0.20 * (1 - span(r, 60, 250)) - 0.10, 0.44, 0.78) * (1 - span(r, 110, 350))
    s.mix(0.62 * soot, (0.018, 0.016, 0.016), 0.52)
    stain = span(g.noise(64, 4, 66), 0.50, 0.72)
    s.shade(1 - 0.20 * stain * steel)
    s.rough += 0.06 * stain * steel
    s.mix(g.lines(420, 67, (5, 44), (0.10, 0.26), 0.0015) * 0.36 * s.chip, BARE, 0.32)
    s.shelter()
    # The light under the grates: a hot cable down in the duct and what it throws on the walls. Strongest by the shaft; a
    # third of the way out it's only a warmth, and it never makes a line.
    ember = s.is_("ember").astype(np.float32)
    deep = span(g.z, -0.35, -1.1)
    glow = 0.42 * ember + 0.34 * blur(ember, 1.8 / g.mm) * deep + 0.07 * blur(ember, 3.4 / g.mm)
    fade = 0.05 + 0.95 * (1 - span(r, 64, 225)) ** 1.6
    s.glow = (glow * fade * (0.6 + 0.8 * g.noise(19, 2, 68)))[..., None] * np.array((1.0, 0.36, 0.070), np.float32)
    # Next to the shaft the blocks themselves are hot enough to show it, some more than others, never as a ring.
    dull = span(r, 92, 58) ** 2 * span(g.noise(24, 3, 78) + 0.10 * g.each(79), 0.42, 0.74) * steel * (1 - 0.7 * soot)
    s.glow += 0.15 * dull[..., None] * np.array((1.0, 0.17, 0.026), np.float32)
    return s


FLOORS = {"heights": heights, "docks": docks, "core": core}


# MARK: The docks' painted edge

def edge(out, length=120.0, width=12.0, pixels=1280):
    """The strip along the docks' open sides: black and yellow stripes, chipped, scraped and driven over. It repeats along
    its length. The picture's bottom is the outer edge; at its top the paint ends and the deck's own begins."""
    k = 2
    n, h = pixels * k, round(pixels * width / length) * k
    mm = length / n
    u, v = np.meshgrid((np.arange(n, dtype=np.float32) + 0.5) * mm, width - (np.arange(h, dtype=np.float32) + 0.5) * mm)

    def noise(cell, octaves, seed, stretch=1.0, keep=0.55):
        """Skin's clouds, but meeting themselves after one length."""
        out, weight, total = 0.0, 1.0, 0.0
        for o in range(octaves):
            nu, nv = max(2, round(length / (cell * stretch))) * 2 ** o, max(1, round(width / cell * 2 ** o))
            table = np.random.default_rng(seed * 100 + o).random((nv + 2, nu), np.float32)
            a, b = u / length * nu, v / width * nv
            i, j = np.floor(a).astype(np.int32), np.floor(b).astype(np.int32)
            f, g = a - i, b - j
            f, g = f * f * (3 - 2 * f), g * g * (3 - 2 * g)
            i, i1 = i % nu, (i + 1) % nu
            out = out + weight * ((table[j, i] * (1 - f) + table[j, i1] * f) * (1 - g) + (table[j + 1, i] * (1 - f) + table[j + 1, i1] * f) * g)
            total, weight = total + weight, weight * keep
        return out / total

    def scratches(count, seed, long, wide, slant):
        rng, on = np.random.default_rng(seed), np.zeros_like(u)
        for _ in range(count):
            x, y, a = rng.uniform(0, length), rng.uniform(0, width), rng.normal(0, slant)
            l, w, hard = rng.uniform(*long) / 2, rng.uniform(*wide), rng.uniform(0.4, 1)
            du, dv = (u - x + length / 2) % length - length / 2, v - y
            t, s = du * math.cos(a) + dv * math.sin(a), dv * math.cos(a) - du * math.sin(a)
            np.maximum(on, np.clip(1.2 - np.abs(s) / w, 0, 1) * np.clip((l - np.abs(t)) / (l * 0.3), 0, 1) * hard, out=on)
        return on

    def lay(m, colour, shine):
        nonlocal rgb, rough
        rgb = rgb + (np.asarray(colour, np.float32) - rgb) * m[..., None]
        rough = rough + (shine - rough) * m
    # The deck's own paint, then the stripes on it.
    deck, shine = PAINTS["deck"][0], PAINTS["deck"][1]
    rgb, rough = np.broadcast_to(np.array(deck, np.float32), (*u.shape, 3)).copy(), np.full_like(u, shine)
    rgb *= (1 + 0.16 * (noise(0.8, 2, 1) - 0.5))[..., None]
    wobble = 0.35 * (noise(5, 3, 2) - 0.5)
    painted = span(v + wobble, 11.05, 10.93)
    stripe = np.abs(((u + v + 0.5 * wobble) / 24 % 1) - 0.5) * 24  # 0 in a yellow stripe's middle, 12 in a black one's
    yellow = span(stripe, 6.06, 5.94)
    lay(painted, (0.021, 0.021, 0.023), 0.46)
    fade = 0.80 + 0.40 * noise(14, 4, 3)
    rgb += (np.array((0.45, 0.26, 0.022), np.float32) * fade[..., None] - rgb) * (painted * yellow)[..., None]
    # Tyres and boots: dark along it, most where things turn.
    drive = span(noise(2.6, 3, 4, stretch=9), 0.50, 0.76) * span(noise(20, 2, 5), 0.28, 0.60)
    lay(0.62 * drive * painted, (0.026, 0.025, 0.025), 0.58)
    # Chips: the outer edge and the paint's own border first; primer round them, then steel.
    border = np.exp(-v / 1.3) + 0.75 * np.exp(-np.abs(v - 11) / 0.7) + 0.25 * np.exp(-np.abs(stripe - 6) / 0.5)
    gone = noise(1.9, 4, 6, keep=0.62) + 0.17 * border + 0.05 * noise(17, 2, 7)
    lay(painted * span(gone, 0.695, 0.715) * 0.85, (0.070, 0.048, 0.036), 0.60)
    bare = span(gone + 0.05 * (noise(0.7, 2, 8) - 0.5), 0.725, 0.745)
    lay(bare, (0.165, 0.162, 0.160), 0.34)
    cuts = scratches(150, 9, (3, 26), (0.05, 0.13), 0.10) + 0.8 * scratches(60, 10, (2, 9), (0.05, 0.11), 1.2)
    lay(np.clip(cuts, 0, 1) * 0.55, (0.175, 0.172, 0.168), 0.36)
    rust = bare * span(noise(3.4, 3, 11), 0.52, 0.70) * 0.55
    lay(rust, (0.095, 0.042, 0.020), 0.72)
    # Dirt lies against the rim, and the rim keeps the light off it.
    dirt = np.exp(-v / 1.5) * (0.5 + 0.5 * span(noise(5, 3, 12), 0.35, 0.65)) + 0.35 * span(noise(9, 4, 13), 0.54, 0.76)
    lay(np.clip(dirt, 0, 1) * 0.66, (0.022, 0.020, 0.019), 0.74)
    rgb *= (1 - 0.45 * np.exp(-v / 1.1))[..., None]
    # The paint is a layer with an edge of its own.
    high = blur(np.pad(0.055 * painted * (1 - bare) - 0.04 * np.clip(cuts, 0, 1), ((0, 0), (n // 8, n // 8)), mode="wrap"), 1.4)[:, n // 8: -(n // 8)]
    p, q = -(np.roll(high, -1, 1) - np.roll(high, 1, 1)) / (2 * mm), np.gradient(high, axis=0) / mm
    p, q = p + 0.05 * (noise(0.7, 2, 14) - 0.5), q + 0.05 * (noise(0.7, 2, 15) - 0.5)
    up = 1 / np.sqrt(1 + p * p + q * q)
    normal = np.stack([shrink(a, k) for a in (p * up, q * up, up)], -1)
    normal /= np.linalg.norm(normal, axis=-1, keepdims=True)
    os.makedirs(out, exist_ok=True)
    rgb = shrink(rgb, k)
    print(f"LIGHT edge: albedo {float((rgb @ np.array((0.2126, 0.7152, 0.0722), np.float32)).mean()):.3f} on average")
    write(os.path.join(out, "deck_edge_albedo.jpg"), srgb(rgb))
    write(os.path.join(out, "deck_edge_normal.jpg"), normal * 0.5 + 0.5)
    write(os.path.join(out, "deck_edge_rough.jpg"), np.clip(shrink(rough, k), 0.03, 0.9))


def paint(name, measured, out, size):
    g = Ground(os.path.join(measured, f"{name}.npz"), size)
    FLOORS[name](g).save(name, out)


if __name__ == "__main__":
    folder, out, names = sys.argv[1:4]
    for name in names.split(","):
        if name == "edge":
            edge(out)
        else:
            paint(name, folder, out, int(sys.argv[4]) if len(sys.argv) > 4 else 2048)
