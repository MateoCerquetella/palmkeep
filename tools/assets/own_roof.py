"""The roof you stand on while the menu is open, and the traffic between the towers.

    ONLY=steel,water,mirror,roof,traffic,light,studio WALLS=<folder> LOOK=<folder> blender -b --factory-startup -noaudio --python tools/assets/own_roof.py -- <out>

  steel    roof_albedo.jpg, roof_normal.jpg, roof_rough.jpg: worn steel, a tile TILE metres across that goes on for ever.
  water    roof_water.png: how much of what they mirror the puddles hide, all of the roof in one picture; roof_damp.png: the wet steel round them;
           roof_ripple.png: the rings a drop leaves on them.
  mirror   city-wet.jpg: the wall ahead (<out>'s, or else the game's) as wet steel shows it.
  roof     CityRoof.usdz: the landing pad of Chrome Heights (own_arena.py) as big as life, you in the middle of it. Every metal
           is a part of its own (Roof…); City.swift gives each its colour and shine, so the real city can be seen in them.
  traffic  CityTraffic.usdz: rings of hover cars round you, two ways, each with its lights as soft cards to be added.
  light    city-light.jpg: the finished walls (render_city.py) as one picture all the way round, for the roof to mirror.
  studio   city-studio.jpg: that one (<out>'s, or else the game's) with a photo studio's lamps hung in it, for a board out there to mirror.

Metres. In Blender +Y is ahead of you (the app's -Z).
"""
import bmesh
import bpy
import math
import os
import random
import sys

import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import model_kit  # noqa: E402
import own_arena  # noqa: E402
import own_city  # noqa: E402
import own_depths  # noqa: E402
import render_cards as rc  # noqa: E402
from model_kit import MM, PAINTS, flat_material  # noqa: E402

BIG = 24.0          # how many times the board's own pad
PAD = 196.0         # how far the pad's middle is from the drop, on the board (mm)
TILE = 1.2          # metres of steel in one picture
CAR = 4.2           # metres of car


# MARK: Steel

def waves(n, slope, seed, along=1.0, across=1.0, least=0.0):
    """Clouds that go on where they left off on the other side: 0 on average, 1 their spread. along, across: how drawn out.
    least: nothing bigger than that part of the picture (in waves across it)."""
    rng = np.random.default_rng(seed)
    fy, fx = np.fft.fftfreq(n)[:, None] * n * across, np.fft.rfftfreq(n)[None] * n * along
    f = np.maximum(np.hypot(fy, fx), max(least, 1e-9))
    k = np.fft.rfft2(rng.standard_normal((n, n))) * f ** -slope
    k[0, 0] = 0
    a = np.fft.irfft2(k, s=(n, n))
    return (a / a.std()).astype(np.float32)


def scratched(n, count, seed, long=(0.03, 0.35)):
    """Fine scratches, each its own depth, that also run over the edge."""
    rng, out = np.random.default_rng(seed), np.zeros((n, n), np.float32)
    for _ in range(count):
        x, y, a = rng.random() * n, rng.random() * n, rng.normal(0, 0.5) + (math.pi / 2 if rng.random() < 0.3 else 0)
        size = rng.uniform(*long) ** 1.5 * n
        t = np.linspace(0, 1, int(size * 2) + 2)
        bend = rng.normal(0, 0.03) * size
        px, py = x + t * size * math.cos(a) + bend * t * t, y + t * size * math.sin(a) + bend * t
        depth = rng.uniform(0.25, 1.0) * np.sin(math.pi * t) ** 0.5
        i, j = np.floor(py).astype(int), np.floor(px).astype(int)
        for di in (0, 1):
            for dj in (0, 1):
                w = np.abs(1 - di - (py - i)) * np.abs(1 - dj - (px - j)) * depth
                np.maximum.at(out, ((i + di) % n, (j + dj) % n), w.astype(np.float32))
    return out


def steel(out, n=1024):
    """Colour (white is the metal's own), which way it faces, how rough it is."""
    brushed = waves(n, 0.35, 1, along=0.035)
    mottled, broad = waves(n, 1.25, 2), waves(n, 2.2, 3)
    stains = rc.eased(waves(n, 1.7, 4), 0.55, 1.7)
    marks = scratched(n, 210, 5)
    chips = rc.eased(waves(n, 0.9, 6) + 0.5 * broad, 2.1, 2.5)
    grey = 0.80 + 0.055 * brushed + 0.045 * mottled + 0.05 * broad - 0.13 * stains + 0.30 * marks - 0.25 * chips
    rgb = np.clip(grey, 0.12, 1.0)[..., None] * (1 + stains[..., None] * np.array((0.05, 0.0, -0.06), np.float32))
    # Still wet in places: there it shines.
    rough = np.clip(0.46 + 0.04 * brushed + 0.05 * mottled + 0.13 * broad + 0.12 * stains - 0.12 * marks + 0.18 * chips, 0.16, 0.95)
    high = 0.05 * brushed + 0.10 * waves(n, 1.5, 8) - 0.55 * marks - 0.9 * chips
    dx, dy = (np.roll(high, 1, 1) - np.roll(high, -1, 1)) * 0.5, (np.roll(high, -1, 0) - np.roll(high, 1, 0)) * 0.5
    way = np.dstack([dx * 0.55, dy * 0.55, np.ones_like(high)])
    way /= np.linalg.norm(way, axis=2, keepdims=True)
    rc.save(os.path.join(out, "roof_albedo.jpg"), np.clip(rgb, 0, 1), 86)
    rc.save(os.path.join(out, "roof_normal.jpg"), way * 0.5 + 0.5, 90)
    rc.save(os.path.join(out, "roof_rough.jpg"), np.repeat(rough[..., None], 3, 2), 84)


# MARK: The roof

# Which part each paint goes to, and what that part looks like: colour, how rough the steel's own 0.46 becomes, how much of a metal.
PARTS = {
    "RoofSatin": ((0.300, 0.310, 0.350), 0.80, 0.90, ("satin",)),
    "RoofPale": ((0.440, 0.420, 0.410), 0.70, 0.90, ("pale", "steel", "screw", "trim", "worn")),
    "RoofDark": ((0.125, 0.135, 0.165), 0.85, 0.85, ("anodised", "grey", "wall")),
    "RoofGrip": ((0.170, 0.175, 0.200), 1.25, 0.80, ("grip", "fin")),
    "RoofInlay": ((0.560, 0.500, 0.430), 0.45, 1.00, ("inlay",)),
    "RoofBlack": ((0.020, 0.021, 0.026), 1.30, 0.10, ("pit", "dark", "rubber", "black", "deep", "glass")),
    "RoofGlass": ((0.012, 0.016, 0.024), 0.12, 0.00, ("pane",)),
    "RoofHazard": ((0.620, 0.330, 0.030), 1.10, 0.10, ("hazard",)),
}
# Puddles (metres: x, y, how far they reach each way), and the roof they're on.
WATER = ((-2.6, 2.55, 1.15, 0.55), (1.25, 2.95, 1.55, 0.42), (2.9, 2.3, 0.7, 0.5), (5.2, 1.1, 1.0, 1.1), (-5.9, 0.9, 1.4, 0.8), (0.35, 1.55, 0.42, 0.26),
         (-1.2, -2.6, 1.4, 0.6), (7.2, -1.7, 0.8, 1.1), (-6.6, -2.6, 1.1, 0.7), (3.6, -3.1, 0.9, 0.5))
WIDE, AHEAD, BEHIND = 9.0, 3.85, -4.30
DEPTH = 0.42        # how much of what a puddle mirrors is lost in it
SKY = 2.0           # nearer than this (metres) a puddle would mirror nothing but the sky overhead: there the steel is only wet
WET = 5            # which of the noise it follows: this one has water where the moon and their tyrant are mirrored


def lip(s, long):
    """The raised edge of the roof, its outside toward +Y: a steel kerb, low enough to look over, a small lamp every metre or so."""
    def run(paint, outline, bevel=0.0):
        with s.frame(*own_depths.SIDE), s.at(z=-long / 2):
            s.extrude(outline, long, paint, bevel=bevel, foot=True)
    run("steel", [(0, -16), (0, 2.6), (-0.8, 3.4), (-6.4, 3.4), (-7.4, 2.4), (-7.4, -1)], 0.3)
    run("dark", [(0.8, -16), (0.8, -4), (0, -3.2), (0, -16)])
    n = round(long / 47)
    for i in range(n):
        with s.at((i + 0.5 - n / 2) * long / n, -7.3, 1.0):
            s.box(5.2, 1.2, 1.5, "dark", bevel=0.25)
            with s.at(0, -0.35, 0.35):
                s.box(3.6, 0.9, 0.7, "warm", bevel=0)


def roof():
    """The pad, a kerb round it, stripes where you shouldn't step, and what a roof needs, at the back."""
    s = own_arena.Deck(11)
    with s.at(0, PAD):
        own_arena.landing(s)
    front, back, side = PAD - 28.0, PAD - 380.0, 380.0
    with s.at(0, (front + back) / 2, -34):
        s.box(2 * side - 4, front - back - 4, 31, "dark", bevel=0)
    with s.at(0, front):
        lip(s, 2 * side)
    with s.at(0, back, yaw=180):
        lip(s, 2 * side)
    for m in (-1, 1):
        with s.at(m * side, (front + back) / 2, yaw=-90 * m):
            lip(s, front - back)
        for i in range(9):          # stripes, where the roof ends
            x = m * (290 + 9.4 * i)
            s.slab([(x, front - 9.5), (x + 4.4, front - 9.5), (x + 9.4, front - 19.5), (x + 5.0, front - 19.5)], "hazard", top=0.10, thick=0.2, gap=0, edge=0.02)
    for x, y, r, h in ((262, -92, 11, 30), (290, -118, 8, 22), (254, -132, 7, 17)):
        with s.at(x, y):
            own_city.cowl(s, r, h, "warm")
    return s


def wet(across=2048):
    """How much water stands where, 0 to 1: the first row is the far edge. (At another size the clouds in it are others.)"""
    k = across / (2 * WIDE)                      # pixels a metre
    down = round((AHEAD - BEHIND) * k)
    x = (np.arange(across) + 0.5)[None] / k - WIDE
    y = AHEAD - (np.arange(down) + 0.5)[:, None] / k
    deep = np.full((down, across), -1.0, np.float32)
    for px, py, a, b in WATER:
        deep = np.maximum(deep, (1 - ((x - px) / a) ** 2 - ((y - py) / b) ** 2).astype(np.float32).clip(-1, 1))
    shape = waves(across, 3.0, WET, least=9)[:down] + 0.06 * waves(across, 1.6, 22, least=30)[:down]
    edge = rc.eased(np.abs(x), WIDE - 0.1, WIDE - 0.5) * rc.eased(y, BEHIND + 0.05, BEHIND + 0.4) * rc.eased(-y, -AHEAD + 0.02, -AHEAD + 0.25)
    # A shore some centimetres wide, not a cut.
    return rc.eased(0.62 * deep + 0.75 * shape, 0.20, 0.56) * edge


def spots(img):
    """Where each pixel of a picture of the whole roof is, in metres."""
    down, across = img.shape
    return (np.arange(across) + 0.5)[None] * 2 * WIDE / across - WIDE, AHEAD - (np.arange(down) + 0.5)[:, None] * (AHEAD - BEHIND) / down


def pools():
    """The puddles that mirror the city: all but the ones at your feet."""
    deep, k = wet(), 4
    some, core = deep[::k, ::k] > 0.02, spread(deep, 6)[::k, ::k] > 0.9
    far = np.hypot(*spots(some))

    def reached(img):
        return np.max([img, *(np.roll(img, by, ax) for ax in (0, 1) for by in (-1, 1))], 0)
    # Each gets a name, the same all over the middle of it, and takes it out to its shores.
    name = np.where(core, np.arange(core.size).reshape(core.shape) + 1, 0)
    while ((grown := reached(name) * core) != name).any():
        name = grown
    for _ in range(30):
        name = np.where(name == 0, reached(name) * some, name)
    gone = np.isin(name, [n for n in np.unique(name[name > 0]) if np.median(far[name == n]) < SKY])
    return deep * (1 - spread(np.repeat(np.repeat(gone * 1.0, k, 0), k, 1)[:deep.shape[0], :deep.shape[1]], 2))


def spread(img, r, times=1):
    """Every pixel the mean of those round it, r each way."""
    for _ in range(times):
        for ax in (0, 1):
            img = np.lib.stride_tricks.sliding_window_view(np.pad(img, [(r, r) if k == ax else (0, 0) for k in (0, 1)], mode="edge"), 2 * r + 1, axis=ax).mean(-1)
    return img


def damp():
    """How wet the steel is: soaked at the water's edge, dry a hand's breadth or two away."""
    return rc.eased(spread(rc.eased(wet(), 0.05, 0.35), 12, 3), 0.04, 0.60)


def water(out):
    """How much of a puddle's floor covers what it mirrors: all of it at the shore, and out in the water no more than DEPTH."""
    rc.save(os.path.join(out, "roof_water.png"), np.repeat(1 - (1 - DEPTH) * rc.eased(pools(), 0.10, 0.55)[..., None], 3, 2), most=10 ** 9)
    rc.save(os.path.join(out, "roof_damp.png"), np.repeat(damp()[::2, ::2, None], 3, 2), most=10 ** 9)
    at = (np.arange(128) + 0.5) / 64 - 1
    r = np.hypot(at[None], at[:, None])
    rings = sum(strong * np.exp(-((r - far) / 0.055) ** 2) for far, strong in ((0.86, 1.0), (0.60, 0.55), (0.36, 0.28)))
    rc.save(os.path.join(out, "roof_ripple.png"), np.repeat(np.clip(rings, 0, 1)[..., None], 3, 2), most=10 ** 9)


def bumps(shape, wide, high, seed):
    """Smooth noise, 1 its spread, one bump so many pixels wide and high."""
    g = np.random.default_rng(seed).standard_normal((int(shape[0] / high) + 3, int(shape[1] / wide) + 3)).astype(np.float32)
    x, y = np.arange(shape[1]) / wide, np.arange(shape[0]) / high
    i, j = x.astype(int), y.astype(int)
    fx, fy = rc.eased(x - i, 0, 1), rc.eased(y - j, 0, 1)[:, None]
    return (g[j][:, i] * (1 - fx) + g[j][:, i + 1] * fx) * (1 - fy) + (g[j + 1][:, i] * (1 - fx) + g[j + 1][:, i + 1] * fx) * fy


def mirror(out, wide=1200):
    """The wall ahead as the puddles show it. All they'd have of it from where you stand is the empty sky over the towers; on any wet road
    a light is drawn out toward you, and so are these: every lit window and sign, in streaks with the water's shiver in them."""
    path = os.path.join(out, "city-front.jpg")
    img = read(path if os.path.exists(path) else os.path.join(HERE, "../../Palmkeep/Resources/Pictures/city-front.jpg"))
    k = img.shape[1] // wide
    h, w = img.shape[0] // k, img.shape[1] // k
    img = img[:h * k, :w * k].reshape(h, k, w, k, 3).mean((1, 3))
    img = np.where(img <= 0.04045, img / 12.92, ((img + 0.055) / 1.055) ** 2.4).astype(np.float32)
    metre = w / 2.02                                                    # of the wall at a metre off, which is a little too big all round
    up = (UP + 0.01) - (np.arange(h) + 0.5)[:, None] / metre
    x = ((np.arange(w) + 0.5) / metre - 1.01)[None]
    band = img[int((UP - 0.25) * metre):int((UP + 0.11) * metre)]
    lit = (band * rc.eased(band @ np.array([0.2126, 0.7152, 0.0722], np.float32), 0.10, 0.34)[..., None]).mean(0)

    def smeared(a, far):
        n = np.arange(-math.ceil(3 * far), math.ceil(3 * far) + 1)
        soft = np.exp(-0.5 * (n / far) ** 2)
        return np.stack([np.convolve(np.pad(a[:, c], len(n) // 2, mode="edge"), soft / soft.sum(), "valid") for c in range(3)], 1)
    # A soft column for each thing that's lit, and dark water between them: a thread for every window is a cloth. The giant's heart
    # doesn't drown the rest.
    lit = np.maximum(smeared(lit, 0.0075 * metre) - 0.55 * smeared(lit, 0.045 * metre), 0)
    strong = lit @ np.array([0.2126, 0.7152, 0.0722], np.float32)
    strong /= np.percentile(strong, 95)
    lit = (lit / lit.max(1, keepdims=True).clip(1e-6)) ** 1.8 * (strong / (1 + 0.55 * strong))[:, None]
    q = metre / 974                                                     # (the numbers below were tuned at that size)
    # Ripples shake a column's edges, and break it up the more the nearer it comes to you. Each by itself: bands right across are a weave.
    far = rc.eased(up, 0.05, 0.60)
    sway = (5.5 * bumps((h, w), 300 * q, 30 * q, 3) + 3.2 * bumps((h, w), 90 * q, 7 * q, 4)) * q * (0.35 + 1.5 * far)
    streak = lit[np.clip(np.arange(w)[None] + sway, 0, w - 1).astype(int)]
    broken = np.clip(0.80 + (0.10 + 0.42 * far) * bumps((h, w), 24 * q, 5 * q, 5) + (0.06 + 0.22 * far) * bumps((h, w), 40 * q, 17 * q, 6), 0.05, 1.8)
    # Brightest just over the skyline, gone before the wall ends, and none across the moon, nor where the next wall has none.
    near = rc.eased(up, -0.02, 0.06) * np.exp(-np.maximum(up - 0.06, 0) / 0.42) * rc.eased(-up, -0.90, -0.55)
    img += streak * (0.52 * broken * near * rc.eased(x, -0.64, -0.34) * rc.eased(-x, -0.98, -0.80))[..., None]
    # The moon's own path across the water: gold, all in glints.
    glints = np.clip(0.30 + 0.62 * bumps((h, w), 44 * q, 5 * q, 7) + 0.42 * bumps((h, w), 120 * q, 14 * q, 8), 0, 2.2)
    path = rc.eased(-np.abs(x + 0.672 + 0.02 * bumps((h, w), w, 60 * q, 9)), -0.25, -0.05) * rc.eased(up, 0.34, 0.54) * rc.eased(-up, -0.90, -0.50)
    img += (0.55 * glints * path)[..., None] * np.array([1.0, 0.47, 0.20], np.float32)
    img = np.clip(img, 0, 1)
    rc.save(os.path.join(out, "city-wet.jpg"), np.where(img <= 0.0031308, img * 12.92, 1.055 * np.maximum(img, 1e-7) ** (1 / 2.4) - 0.055), 86)


def sheet(mask, shore, high, cell=0.05, but=None):
    """A sheet over the roof, cut to where the mask is over `shore` and, if there's another, where that one isn't: (corners, faces, where each
    corner is in the picture). In the app what's see-through still mirrors at a slant, so nothing of the water may stick out past its shore."""
    across, down = math.ceil(2 * WIDE / cell), math.ceil((AHEAD - BEHIND) / cell)
    xs = np.minimum(WIDE, -WIDE + cell * np.arange(across + 1))
    ys = np.maximum(BEHIND, AHEAD - cell * np.arange(down + 1))

    def at_corners(img, r=3):
        k = img.shape[1] / (2 * WIDE)
        img = spread(img, r)
        return img[np.clip(((AHEAD - ys) * k).astype(int), 0, img.shape[0] - 1)][:, np.clip(((xs + WIDE) * k).astype(int), 0, img.shape[1] - 1)]
    deep, under = at_corners(mask), at_corners(but) >= shore if but is not None else None
    verts, faces, uvs, known = [], [], [], {}

    def corner(p, q):
        """The corner p of the grid, or where the shore crosses the side from p to q."""
        key = (p, q) if q is None or p < q else (q, p)
        if key not in known:
            x, y = xs[p[0]], ys[p[1]]
            if q is not None:
                t = (shore - deep[p[1], p[0]]) / (deep[q[1], q[0]] - deep[p[1], p[0]])
                x, y = x + (xs[q[0]] - x) * t, y + (ys[q[1]] - y) * t
            known[key] = len(verts)
            verts.append((float(x), float(y), high))
            uvs.append((float((x + WIDE) / (2 * WIDE)), float((y - BEHIND) / (AHEAD - BEHIND))))
        return known[key]

    for i in range(across):
        for j in range(down):
            ring, part = [(i, j + 1), (i + 1, j + 1), (i + 1, j), (i, j)], []
            if under is not None and all(under[q, p] for p, q in ring):
                continue
            for p, q in zip(ring, ring[1:] + ring[:1]):
                here, there = deep[p[1], p[0]] >= shore, deep[q[1], q[0]] >= shore
                if here:
                    part.append(corner(p, None))
                if here != there:
                    part.append(corner(p, q))
            faces += [tuple(part)] if len(part) in (3, 4) else [(part[0], *part[n:n + 2]) for n in range(1, len(part) - 1)]
    return verts, faces, uvs


def roof_parts():
    """The collection CityRoof: one object for each of PARTS, the lamps, the water."""
    s = roof()
    bm = s.bm
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4], quad_method="BEAUTY", ngon_method="BEAUTY")
    bm.normal_update()
    for e in bm.edges:
        e.smooth = not e.is_manifold or math.degrees(e.calc_face_angle(0)) < 30
    for f in bm.faces:
        f.smooth = True
    where = {paint: part for part, look in PARTS.items() for paint in look[3]}
    layer = bm.loops.layers.uv.new("UVMap")
    owner, rng = {}, random.Random(4)
    loose = {}
    for f in bm.faces:
        name = PAINTS[f[s.paint]] if f[s.paint] < len(PAINTS) else "steel"
        owner[f.index] = where[name] if name in where else "Roof" + name.capitalize()
        # Each plate is cut from its own piece of steel, brushed its own way.
        part = round(f[s.shade])
        turn = math.radians(s.parts[part].get("angle", 0.0)) if 0 <= part < len(s.parts) else 0.0
        shift = loose.setdefault(part, (rng.random(), rng.random()))
        n = f.normal
        for c in f.loops:
            x, y, z = (q * MM * BIG / TILE for q in c.vert.co)
            u, v = (x, y) if abs(n.z) > 0.5 else (y, z) if abs(n.x) > abs(n.y) else (x, z)
            c[layer].uv = (u * math.cos(turn) + v * math.sin(turn) + shift[0], v * math.cos(turn) - u * math.sin(turn) + shift[1])
    bmesh.ops.scale(bm, verts=bm.verts[:], vec=(MM * BIG,) * 3)
    whole = bpy.data.meshes.new("Roof")
    bm.to_mesh(whole)
    home = own_depths.collection("CityRoof")
    root = bpy.data.objects.new("CityRoof", None)
    home.objects.link(root)

    def add(name, me, look):
        me.materials.clear()
        me.materials.append(look)
        o = bpy.data.objects.new(name, me)
        o.parent = root
        home.objects.link(o)
        return o
    for part in sorted(set(owner.values())):
        b = bmesh.new()
        b.from_mesh(whole)
        b.faces.ensure_lookup_table()
        bmesh.ops.delete(b, geom=[f for f in b.faces if owner[f.index] != part], context="FACES")
        me = bpy.data.meshes.new(part + "Mesh")
        b.to_mesh(me)
        b.free()
        for extra in [a.name for a in me.attributes if a.name in ("paint", "shade", "wear", "node", "curved")]:
            me.attributes.remove(me.attributes[extra])
        me.polygons.foreach_set("material_index", [0] * len(me.polygons))
        if part in PARTS:
            rgb, rough, metal, _ = PARTS[part]
            look = flat_material(part, rgb, roughness=min(1.0, rough * 0.46), metallic=metal)
        else:
            look = own_city.glow_material(part[4:].lower())
        add(part, me, look).modifiers.new("Weighted normals", "WEIGHTED_NORMAL").keep_sharp = True
    bm.free()
    # (High enough over the steel, and over each other, for the headset to tell them apart from where you stand.)
    for name, (verts, faces, uvs), rgb, rough in (("RoofDamp", sheet(damp(), 0.05, 0.0025, but=pools()), (0.01, 0.01, 0.012), 0.6),
                                                  ("RoofWater", sheet(pools(), 0.10, 0.0060), (0.14, 0.15, 0.18), 0.05)):
        me = bpy.data.meshes.new(name + "Mesh")
        me.from_pydata(verts, [], faces)
        layer = me.uv_layers.new(name="UVMap")
        for c in me.loops:
            layer.data[c.index].uv = uvs[c.vertex_index]
        # Flat as it is: with every face flat the file has one normal a face, which RealityKit can't read, and water without any mirrors nothing.
        me.shade_smooth()
        add(name, me, flat_material(name, rgb, roughness=rough, metallic=1.0))
    print(f"BUILT CityRoof: {sum(model_kit.tris(o) for o in home.objects if o.type == 'MESH')} tris in {len(home.objects) - 1} parts")
    return home


# MARK: Traffic

# (name, how far off (m), cars, their way: 1 to your right, how much of the car's mesh is kept, how far they stray up and sideways)
RINGS = (("Close", 31.0, 6, 1, 1.0, 0.9), ("Low", 78.0, 30, 1, 0.45, 2.2), ("High", 81.0, 26, -1, 0.45, 2.2), ("Top", 93.0, 24, 1, 0.36, 2.8))


def traffic():
    """Each ring in one piece: nothing is there that can't be seen from its middle. Cabs, and cars of three other paints."""
    fleet, looks = [], []       # each car, with its materials' places in the ring's own list
    for title, paint in (("PropHoverCar", "cab"), ("CarInk", "ink"), ("CarIce", "ice"), ("CarWine", "wine")):
        shape, look = own_city.hover_car(paint)
        own_city.finish(title, shape, **look)
        car = next(o for o in bpy.data.collections[title].objects if not o.parent)
        own = [next((k for k, m in enumerate(looks) if m.name.split(".")[0] == mine.name.split(".")[0]), None) for mine in car.data.materials]
        for k, mine in enumerate(car.data.materials):
            if own[k] is None:
                own[k] = len(looks)
                looks.append(mine)
        fleet.append((car, own))
    long = fleet[0][0].dimensions.y
    home = own_depths.collection("CityTraffic")
    root = bpy.data.objects.new("CityTraffic", None)
    home.objects.link(root)
    glow = flat_material("Glow", (1, 1, 1))
    for name, far, count, way, kept, stray in RINGS:
        models = []
        for car, own in fleet:
            o = bpy.data.objects.new("light", car.data.copy())
            bpy.context.scene.collection.objects.link(o)
            if kept < 1:
                o.modifiers.new("Fewer", "DECIMATE").ratio = kept
            models.append(bpy.data.meshes.new_from_object(o.evaluated_get(bpy.context.evaluated_depsgraph_get())))
            models[-1].polygons.foreach_set("material_index", [own[p.material_index] for p in models[-1].polygons])
            bpy.data.objects.remove(o)
        rng = random.Random(len(name) * 31 + count)
        # As many of each as there's room for, in no order.
        paints = [k % len(models) for k in range(count)]
        rng.shuffle(paints)
        ring = bmesh.new()
        cards = {"Heads": ([], []), "Tails": ([], [])}
        for i in range(count):
            a = (i + rng.uniform(-0.36, 0.36)) / count * 2 * math.pi
            r, z = far + rng.uniform(-stray, stray), rng.uniform(-stray, stray) * 0.6
            at = Vector((math.sin(a) * r, math.cos(a) * r, z))
            ahead = Vector((math.cos(a), -math.sin(a), 0)) * way
            turn = math.atan2(ahead.x, -ahead.y)          # its nose is -Y
            size = CAR / long * rng.uniform(0.92, 1.12)
            m = Matrix.Translation(at) @ Matrix.Rotation(turn, 4, "Z") @ Matrix.Scale(size, 4)
            one = models[paints[i]].copy()
            one.transform(m)
            ring.from_mesh(one)
            bpy.data.meshes.remove(one)
            inward = -at.normalized() * 1.3
            for kind, off, half, tall in (("Heads", CAR * 0.55, 1.35, 1.35), ("Tails", -CAR * 0.52, 1.0, 1.0), ("Tails", -CAR * 0.52 - 3.4, 4.0, 0.30)):
                verts, uvs = cards[kind]
                middle = at + ahead * off + Vector((0, 0, 0.50 * size * long / CAR)) + inward
                right = Vector((math.cos(a), -math.sin(a), 0))
                for u, v in ((0, 0), (1, 0), (1, 1), (0, 1)):
                    verts.append(middle + right * (u * 2 - 1) * half + Vector((0, 0, (v * 2 - 1) * tall)))
                    uvs.append((u, v))
        ring.normal_update()
        hidden = [f for f in ring.faces if f.normal.dot(-f.calc_center_median().normalized()) < -0.30]
        bmesh.ops.delete(ring, geom=hidden, context="FACES")
        me = bpy.data.meshes.new(name + "Mesh")
        ring.to_mesh(me)
        ring.free()
        for m in looks:
            me.materials.append(m)
        o = bpy.data.objects.new(name, me)
        o.parent = root
        home.objects.link(o)
        for kind, (verts, uvs) in cards.items():
            me = bpy.data.meshes.new(name + kind + "Mesh")
            me.from_pydata(verts, [], [tuple(range(i, i + 4)) for i in range(0, len(verts), 4)])
            layer = me.uv_layers.new(name="UVMap")
            for c, q in zip(layer.data, uvs):
                c.uv = q
            me.materials.append(glow)
            q = bpy.data.objects.new(name + kind, me)
            q.parent = root
            home.objects.link(q)
        print(f"BUILT ring {name}: {count} cars, {model_kit.tris(o)} tris")
    return home


# MARK: What the roof mirrors

UP, DOWN = 0.92, 0.62       # render_city.py's


def read(path):
    import OpenImageIO as oiio
    i = oiio.ImageInput.open(path)
    if not i:
        raise FileNotFoundError(path)
    a = i.read_image("float")
    i.close()
    return a[..., :3]


def light(walls, out, wide=2048):
    """The walls as one picture: straight ahead (+Y) in its middle, up at the top."""
    high = wide // 2
    az, el = np.meshgrid(((np.arange(wide) + 0.5) / wide * 2 - 1) * math.pi, (0.5 - (np.arange(high) + 0.5) / high) * math.pi)
    x, y, z = np.sin(az) * np.cos(el), np.cos(az) * np.cos(el), np.sin(el)
    big = np.maximum(np.maximum(np.abs(x), np.abs(y)), np.maximum(z / UP, -z / DOWN))
    pic = np.full((high, wide, 3), (0.115, 0.030, 0.125), np.float32)        # the haze over the streets
    for name, on, a, b in (("front", y == big, x / big, z / big), ("right", x == big, -y / big, z / big), ("back", y == -big, -x / big, z / big),
                           ("left", x == -big, y / big, z / big), ("up", z / UP == big, x / big, None)):
        path = os.path.join(walls, f"city-{name}.jpg")
        if not os.path.exists(path):
            print(f"no {name} wall")
            continue
        img = read(path)
        h, w, _ = img.shape
        u, v = (a + 1) / 2, ((UP - b) / (UP + DOWN) if b is not None else (y / big + 1) / 2)      # overhead, the wall ahead is at the foot
        # From many pixels to few: the mean of what's in each, near enough.
        k = max(1, round(w / (wide / 4)))
        img = img[:h // k * k, :w // k * k].reshape(h // k, k, w // k, k, 3).mean((1, 3))
        h, w, _ = img.shape
        pic[on] = img[np.clip((v[on] * h).astype(int), 0, h - 1), np.clip((u[on] * w).astype(int), 0, w - 1)]
    rc.save(os.path.join(out, "city-light.jpg"), pic, 90)
    return pic


def studio(out, wide=1024):
    """A board of steel under a night sky is black. These are what it mirrors instead: one big soft lamp over your left shoulder, a dim
    sheen high up ahead of you, which is what the deck shows you, and a cold strip behind their base for a bright edge on every shape."""
    path = os.path.join(out, "city-light.jpg")
    pic = read(path if os.path.exists(path) else os.path.join(HERE, "../../Palmkeep/Resources/Pictures/city-light.jpg"))
    k, high = pic.shape[1] // wide, wide // 2
    pic = pic[:high * k, :wide * k].reshape(high, k, wide, k, 3).mean((1, 3))
    lit = np.where(pic <= 0.04045, pic / 12.92, ((pic + 0.055) / 1.055) ** 2.4)
    az, el = np.meshgrid(((np.arange(wide) + 0.5) / wide * 2 - 1) * math.pi, (0.5 - (np.arange(high) + 0.5) / high) * math.pi)
    ahead = np.stack([np.sin(az) * np.cos(el), np.cos(az) * np.cos(el), np.sin(el)], -1)

    def smooth(a, b, v):
        t = np.clip((v - a) / (b - a), 0, 1)
        return t * t * (3 - 2 * t)

    def soft(way, inner, outer):
        way = np.array(way) / np.linalg.norm(way)
        return 1 - smooth(inner, outer, np.degrees(np.arccos(np.clip(ahead @ way, -1, 1))))

    strip = (1 - smooth(38, 62, np.abs(np.degrees(az) - 22))) * smooth(9, 14, np.degrees(el)) * (1 - smooth(24, 31, np.degrees(el)))
    for where, color, strength in ((soft((-0.7, -0.8, 1.2), 20, 34), (1, 0.985, 0.96), 0.7), (soft((0, 0.55, 0.85), 5, 62), (0.62, 0.74, 0.95), 0.15),
                                   (strip, (0.62, 0.86, 1), 0.7)):
        lit = np.maximum(lit, (where * strength)[..., None] * np.array(color))
    rc.save(os.path.join(out, "city-studio.jpg"), np.where(lit <= 0.0031308, lit * 12.92, 1.055 * lit ** (1 / 2.4) - 0.055), 92)


# MARK: The lamps that flash

def lamps(walls):
    """Where the red lamps on the masts are in the finished walls, for City.swift, which has them flash: degrees to the right of
    straight ahead, degrees up, and how far across. A lamp: a small red spot with nothing lit over it."""
    found = []
    for name, turn in (("front", 0), ("right", 90), ("back", 180), ("left", -90)):
        img = read(os.path.join(walls, f"city-{name}.jpg"))
        h, w, _ = img.shape
        red = img[..., 0] - np.maximum(img[..., 1], img[..., 2])
        todo = set(zip(*(k.tolist() for k in np.nonzero(red > 0.24))))
        while todo:
            spot = [todo.pop()]
            for y, x in spot:
                for q in [(y + j, x + i) for j in (-1, 0, 1) for i in (-1, 0, 1)]:
                    if q in todo:
                        todo.remove(q)
                        spot.append(q)
            at = np.array(spot)
            (y0, x0), (y1, x1) = at.min(0), at.max(0)
            tall, wide = y1 - y0 + 1, x1 - x0 + 1
            m = max(tall, wide)
            over = img[max(0, y0 - 6 * m):max(1, y0 - m), max(0, x0 - m):x1 + m + 1]
            if len(spot) < 3 or m > w * 0.0042 or m > 2.2 * min(tall, wide) or (over.size and over.max() > 0.42):
                continue
            y, x = at.mean(0) + 0.5
            u, v = x / w * 2 - 1, UP - y / h * (UP + DOWN)
            found.append((turn + math.degrees(math.atan(u)), math.degrees(math.atan2(v, math.hypot(1, u))), m / w * 90))
    return sorted((round((az + 180) % 360 - 180, 1), round(el, 1), round(size, 2)) for az, el, size in found if el > 5)


# MARK: A look at it

def look_at(folder, walls):
    """The roof under that sky, from where you stand. Without walls: under the city-light.jpg already in the folder."""
    if walls:
        light(walls, folder)
    scene = bpy.context.scene
    world = bpy.data.worlds.new("City")
    world.use_nodes = True
    scene.world = world
    t = world.node_tree
    s = model_kit.Nodes(t)
    image = bpy.data.images.load(os.path.join(folder, "city-light.jpg"))
    ground = next(n for n in t.nodes if n.type == "BACKGROUND")
    # Blender puts +X in the middle of such a picture; ours has +Y there.
    way = s.add("Mapping", {"Vector": s.add("TexCoord", out="Generated"), "Rotation": (0, 0, math.radians(-90))})
    t.links.new(s.add("TexEnvironment", {"Vector": way}, image=image), ground.inputs[0])
    ground.inputs[1].default_value = 3.0
    sun = bpy.data.lights.new("Moon", "SUN")
    sun.energy, sun.angle, sun.color = 0.9, math.radians(8), (1.0, 0.70, 0.48)
    o = bpy.data.objects.new("Moon", sun)
    scene.collection.objects.link(o)
    o.rotation_euler = (math.radians(90 - 17), 0, math.radians(180 + 33))
    m = bpy.data.materials["RoofWater"]
    mask = bpy.data.images.load(os.path.join(folder, "roof_water.png"))
    mask.colorspace_settings.name = "Non-Color"
    s2 = model_kit.Nodes(m.node_tree)
    # (Here the water itself mirrors: it's as strong as the picture is thin.)
    m.node_tree.links.new(s2.math("SUBTRACT", 1.0, s2.add("TexImage", image=mask)), own_city.shader(m).inputs["Alpha"])
    pictures = {k: bpy.data.images.load(os.path.join(folder, f"roof_{k}.jpg")) for k in ("albedo", "normal", "rough")}
    for k in ("normal", "rough"):
        pictures[k].colorspace_settings.name = "Non-Color"
    for part, (rgb, rough, metal, _) in PARTS.items():
        m = bpy.data.materials.get(part)
        if not m:
            continue
        s, body = model_kit.Nodes(m.node_tree), own_city.shader(m)
        links = m.node_tree.links
        links.new(s.mix(1.0, s.add("TexImage", image=pictures["albedo"]), rgb, "MULTIPLY"), body.inputs["Base Color"])
        links.new(s.math("MULTIPLY", s.add("TexImage", image=pictures["rough"]), rough, clamp=True), body.inputs["Roughness"])
        links.new(s.add("NormalMap", {"Color": s.add("TexImage", image=pictures["normal"]), "Strength": 1.0}), body.inputs["Normal"])
    for name, yaw, pitch in (("ahead", 0, -22), ("left", -62, -16), ("right", 62, -16), ("back", 180, -14)):
        d = bpy.data.cameras.new(name)
        d.angle = math.radians(80)
        d.clip_start = 0.05
        o = bpy.data.objects.new(name, d)
        scene.collection.objects.link(o)
        o.location = (0, 0, 1.45)
        o.rotation_euler = (math.radians(90 + pitch), 0, math.radians(-yaw))
        scene.camera = o
        img = rc.render(1200, 760, 48)
        rgb = np.clip(img[..., :3], 0, 1)
        rgb = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * np.maximum(rgb, 1e-6) ** (1 / 2.4) - 0.055)
        rc.save(os.path.join(folder, f"roof-{name}.jpg"), rgb, 88)


def main():
    out = sys.argv[sys.argv.index("--") + 1]
    only = os.environ.get("ONLY", "steel,water,mirror,roof,traffic").split(",")
    look, walls = os.environ.get("LOOK"), os.environ.get("WALLS")
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    os.makedirs(out, exist_ok=True)
    if "steel" in only:
        steel(out)
    if "water" in only:
        water(out)
    if "mirror" in only:
        mirror(out)
    if "light" in only:
        light(walls, out)
    if "studio" in only:
        studio(out)
    if "traffic" in only:
        traffic()
        model_kit.export("CityTraffic", out)
        for o in [o for n in ("CityTraffic", "PropHoverCar") for o in bpy.data.collections[n].objects]:
            bpy.data.objects.remove(o, do_unlink=True)
    if "roof" in only:
        roof_parts()
        model_kit.export("CityRoof", out)
        if look:
            steel(look)
            water(look)
            look_at(look, walls)
    print("OWN_ROOF_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
