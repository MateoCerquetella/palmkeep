"""The pictures explosions, smoke and sparks are made of. Effects.swift plays them on small cards that face you.

    blender -b --factory-startup -noaudio --python tools/assets/render_fx.py -- <out>

  fx_blast_color.jpg, fx_blast_alpha.png   8 x 8 frames: a fireball that rolls up and turns to smoke (a fluid simulation)
  fx_smoke_color.jpg, fx_smoke_alpha.png   4 x 4 frames: one pale puff coming apart, for the game to tint
  fx_arcs.jpg                              4 x 4 frames: electricity (light on black: the game adds it to what's behind)
  fx_flash.jpg                             2 x 2 muzzle flashes, fx_glow.jpg a soft light (both light on black)
  fx_beam.jpg                              a shaft of light standing on the deck (light on black)
  fx_streak.jpg                            a stretch of the light behind something that flies (light on black)
  fx_line.jpg                              light all along something thin and straight (light on black)
  fx_mark.jpg                              a target drawn on the deck in light (light on black)
  fx_bubble.jpg, fx_vortex.jpg             an energy shield, and the storm round a hole in your wall (light on black)
  fx_whirl.jpg                             what turns inside their gate (light on black)
  fx_ring.png, fx_scorch.png               a wave racing outward and a burn mark, seen from above (how solid they are)
  fx_crack.jpg                             your table under your fist, with light in the cracks, seen from above (light on black)
  fx_shade.png                             the dark round the foot of a building (how solid it is)
  fx_stand_color.jpg / fx_stand_alpha.png  the dark under a robot's feet, in a ring of light: colour (white, to be tinted) and how solid
  fx_lit_color.jpg, fx_lit_alpha.png       the same in a strong light

ONLY=blast,ring makes a few of them. DRAFT=1 renders every fourth frame of a coarse simulation, for a look at it.
Every picture with frames also gets a sheet on dark steel in <out>/look.
"""
import math
import os
import random
import sys
import time

import bpy
import numpy as np
from mathutils import Vector

OUT = os.path.abspath(sys.argv[sys.argv.index("--") + 1])
ONLY = [n for n in os.environ.get("ONLY", "").split(",") if n]
DRAFT = os.environ.get("DRAFT", "") not in ("", "0")
CELL = 256
STEEL = np.array([0.085, 0.1, 0.115])


# ---------------------------------------------------------------- pictures


def save(name, pixels, folder=""):
    """`pixels`: rows from the top, 1 to 3 channels, 0...1."""
    if pixels.ndim == 2:
        pixels = pixels[..., None]
    h, w, n = pixels.shape
    flat = np.ones((h, w, 4), np.float32)
    flat[..., :3] = np.clip(pixels, 0, 1)
    image = bpy.data.images.new(name, w, h, alpha=False)
    image.colorspace_settings.name = "Non-Color"
    image.pixels.foreach_set(flat[::-1].ravel())
    path = os.path.join(OUT, folder, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    settings = bpy.context.scene.render.image_settings
    settings.file_format = "PNG" if name.endswith(".png") else "JPEG"
    # How solid something is: one channel. Light has a colour, even white light.
    settings.color_mode = "BW" if name.endswith(".png") else "RGB"
    settings.color_depth, settings.quality, settings.compression = "8", 92, 100
    view = bpy.context.scene.view_settings
    was = view.view_transform
    view.view_transform = "Raw"
    image.save_render(path)
    view.view_transform = was
    bpy.data.images.remove(image)
    print(f"SAVED {name} {w} x {h}, {os.path.getsize(path) // 1024} KB")


def shot(path):
    """A rendered PNG as straight colour and opacity, rows from the top."""
    image = bpy.data.images.load(path)
    image.colorspace_settings.name = "Non-Color"
    image.alpha_mode = "CHANNEL_PACKED"
    w, h = image.size
    flat = np.empty(w * h * 4, np.float32)
    image.pixels.foreach_get(flat)
    bpy.data.images.remove(image)
    flat = flat.reshape(h, w, 4)[::-1]
    return flat[..., :3].copy(), flat[..., 3].copy()


def fill(color, alpha):
    """Carries the colour out under what's see-through, or the edges would go dark when the game blends them."""
    out, solid = color * alpha[..., None], alpha.copy()
    levels = []
    while min(solid.shape) > 1:
        levels.append((out, solid))
        h, w = solid.shape[0] // 2 * 2, solid.shape[1] // 2 * 2
        out = out[:h, :w].reshape(h // 2, 2, w // 2, 2, 3).mean((1, 3))
        solid = solid[:h, :w].reshape(h // 2, 2, w // 2, 2).mean((1, 3))
    under = out / np.maximum(solid, 1e-6)[..., None]
    for out, solid in reversed(levels):
        under = np.repeat(np.repeat(under, 2, 0), 2, 1)
        under = np.pad(under, ((0, out.shape[0] - under.shape[0]), (0, out.shape[1] - under.shape[1]), (0, 0)), mode="edge")
        k = np.clip(solid * 4, 0, 1)[..., None]
        under = under * (1 - k) + k * out / np.maximum(solid, 1e-6)[..., None]
    return under


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def border(size, soft=0.05):
    """1 inside, 0 at the very edge: neighbouring frames must not bleed into each other."""
    x = np.abs(np.linspace(-1, 1, size))
    edge = 1 - smooth(1 - 2 * soft, 1 - 4.0 / size, x)
    return edge[None, :] * edge[:, None]


# Fire by how hot it is: an ember, deep red, orange, yellow, nearly white.
HEAT = [(0.0, 0x2A0701), (0.1, 0x5C1002), (0.3, 0xC93204), (0.53, 0xFF7A0E), (0.77, 0xFFC23C), (1.0, 0xFFF3C4)]


def gauss(x, sigma):
    r = int(3 * sigma + 0.5)
    k = np.exp(-np.arange(-r, r + 1) ** 2 / (2 * sigma ** 2))
    for axis in (0, 1):
        x = np.apply_along_axis(lambda line: np.convolve(np.pad(line, r, mode="edge"), k / k.sum(), "valid"), axis, x)
    return x


def ignite(color):
    """Rendered fire clips to one flat orange. The green in it still has the billows: draws them out and colours them by
    heat. Smoke, which is grey, stays as it is."""
    red, green, blue = np.moveaxis(color, -1, 0)
    fire = gauss(np.clip((red - blue - 0.14) / 0.26, 0, 1), 0.8)
    heat = gauss(np.clip((green + 3.2 * (green - gauss(green, 9)) - 0.3) / 0.56, 0, 1), 0.6)
    at, colors = zip(*HEAT)
    hot = np.stack([np.interp(heat, at, [(c >> shift & 255) / 255 for c in colors]) for shift in (16, 8, 0)], -1)
    return color + (hot - color) * fire[..., None]


def sheet(name, frames, across, grade=lambda color: color):
    """Frames (colour, opacity) into one picture each, and a look at them on dark steel."""
    colors = [grade(fill(c, a)) for c, a in frames]
    rows = lambda cells: np.concatenate([np.concatenate(cells[k:k + across], 1) for k in range(0, len(cells), across)], 0)
    color, alpha = rows(colors), rows([a for _, a in frames])
    save(f"fx_{name}_color.jpg", color)
    save(f"fx_{name}_alpha.png", alpha)
    save(f"{name}.jpg", color * alpha[..., None] + STEEL * (1 - alpha[..., None]), "look")


def noise(size, cells, seed, wrap=False):
    """Smooth value noise, 0...1."""
    grid = np.random.default_rng(seed).random((cells + 1, cells + 1))
    if wrap:
        grid[-1], grid[:, -1] = grid[0], grid[:, 0]
    x = np.linspace(0, cells, size, endpoint=False)
    i, f = x.astype(int), x % 1
    f = f * f * (3 - 2 * f)
    a = grid[i][:, i] * (1 - f)[None] + grid[i][:, i + 1] * f[None]
    b = grid[i + 1][:, i] * (1 - f)[None] + grid[i + 1][:, i + 1] * f[None]
    return a * (1 - f)[:, None] + b * f[:, None]


def fbm(size, cells, seed, octaves=5):
    total, weight = np.zeros((size, size)), 0
    for o in range(octaves):
        total += noise(size, cells * 2 ** o, seed + o) * 0.5 ** o
        weight += 0.5 ** o
    return total / weight


def polar(size):
    x = np.linspace(-1, 1, size)
    return np.hypot(x[None, :], x[:, None]), np.arctan2(x[:, None], x[None, :])


def around(values, angle):
    """A closed random curve, read at every angle."""
    t = (angle / (2 * math.pi) % 1) * len(values)
    i, f = t.astype(int) % len(values), t % 1
    f = f * f * (3 - 2 * f)
    return values[i] * (1 - f) + values[(i + 1) % len(values)] * f


# ---------------------------------------------------------------- drawn


def glow():
    r, _ = polar(256)
    save("fx_glow.jpg", np.clip(1 - r, 0, 1) ** 2.6)


def beam():
    x, y = np.linspace(-1, 1, 128)[None, :], np.linspace(1, 0, 512)[:, None]
    light = 0.8 * np.exp(-(x / 0.2) ** 2) + 0.4 * np.exp(-(x / 0.5) ** 2)
    streaks = np.interp(np.linspace(0, 23, 128), np.arange(24), np.random.default_rng(21).uniform(0.6, 1, 24))[None, :]
    save("fx_beam.jpg", np.clip(light * streaks * (1 - smooth(0.3, 1, y)) * (1 - smooth(0.8, 1, np.abs(x))), 0, 1))


def streak():
    # Along it the light rises and falls so that pieces laid half a length apart add up to one even line.
    x, y = np.linspace(-1, 1, 64)[None, :], np.linspace(-1, 1, 128)[:, None]
    light = 0.6 * np.exp(-(x / 0.13) ** 2) + 0.4 * np.exp(-(x / 0.4) ** 2)
    save("fx_streak.jpg", (light * (1 - smooth(0.7, 1, np.abs(x))) * (0.5 + 0.5 * np.cos(math.pi * y))) ** (1 / 2.2))


def line():
    x = np.linspace(-1, 1, 64)[None, :]
    light = 0.8 * np.exp(-(x / 0.11) ** 2) + 0.24 * np.exp(-(x / 0.42) ** 2)
    save("fx_line.jpg", np.repeat((light * (1 - smooth(0.7, 1, np.abs(x)))) ** (1 / 2.2), 16, 0))


def mark():
    # A fine circle with four heavier arcs on it, a tick at each quarter and a dashed circle inside. Its crest is at nine tenths, like the dust's.
    size = 1024
    r, a = polar(size)
    soft = 2.5 / size
    band = lambda low, high: smooth(low - soft, low + soft, r) * (1 - smooth(high - soft, high + soft, r))
    # Degrees from the nearest corner: 45 on the axes.
    off = np.abs(((a - math.pi / 4) / (math.pi / 2) + 0.5) % 1 - 0.5) * 90
    drawn = band(0.893, 0.907)
    drawn = np.maximum(drawn, band(0.893, 0.945) * (1 - smooth(15, 15.4, off)))
    drawn = np.maximum(drawn, band(0.81, 0.893) * smooth(44.2, 44.5, off))
    drawn = np.maximum(drawn, 0.55 * band(0.786, 0.794) * ((a * 30 / math.pi) % 1 < 0.5))
    glow = 0.34 * np.exp(-((r - 0.905) / 0.04) ** 2) + 0.14 * np.exp(-((r - 0.9) / 0.13) ** 2)
    save("fx_mark.jpg", np.clip(drawn + glow, 0, 1) * (1 - smooth(0.96, 1, r)))


def fill():
    # What fills a warning up: thickest at its edge, which runs outward to the ring.
    r, _ = polar(256)
    soft = 3 / 256
    save("fx_fill.png", (0.3 + 0.5 * np.clip(r / 0.94, 0, 1) ** 5) * (1 - smooth(0.94 - soft, 0.94 + soft, r)))


def flash():
    cells = []
    for v in range(4):
        rng = np.random.default_rng(40 + v)
        r, a = polar(CELL)
        light = 1.4 * np.exp(-(r / 0.16) ** 2) + 0.5 * np.exp(-(r / 0.34) ** 2)
        n = int(rng.integers(7, 11))
        for k in range(n):
            at = (k + rng.uniform(-0.3, 0.3)) / n * 2 * math.pi
            off = np.abs((a - at + math.pi) % (2 * math.pi) - math.pi)
            long, wide = rng.uniform(0.45, 0.95), rng.uniform(0.05, 0.1)
            light += np.exp(-(off * r / (wide * (1.02 - np.clip(r / long, 0, 1)) + 1e-3)) ** 2) * np.clip(1 - r / long, 0, 1) ** 0.7
        light *= 0.75 + 0.5 * fbm(CELL, 6, 70 + v)
        cells.append(np.clip(light, 0, 1) * border(CELL))
    save("fx_flash.jpg", np.concatenate([np.concatenate(cells[:2], 1), np.concatenate(cells[2:], 1)], 0))


def bolt(rng, a, b, rough):
    """A jagged path between two points."""
    points = [np.array(a, float), np.array(b, float)]
    while len(points) < 33:
        longer = []
        for p, q in zip(points, points[1:]):
            way = q - p
            longer += [p, (p + q) / 2 + np.array([-way[1], way[0]]) * rng.normal(0, rough)]
        points = longer + [points[-1]]
    return points


def arcs():
    x = np.linspace(-1, 1, CELL)
    grid = np.stack(np.meshgrid(x, x), -1)
    cells = []
    for frame in range(16):
        rng = np.random.default_rng(500 + frame)
        near = np.full((CELL, CELL), 9.0)
        light = np.zeros((CELL, CELL))
        for k in range(4):
            start, turn = rng.uniform(0, 2 * math.pi), rng.uniform(0.9, 2.4) * rng.choice([-1, 1])
            ra, rb = rng.uniform(0.3, 0.8), rng.uniform(0.3, 0.85)
            path = bolt(rng, (ra * math.cos(start), ra * math.sin(start)), (rb * math.cos(start + turn), rb * math.sin(start + turn)), 0.2)
            paths = [(path, 1.0)]
            for _ in range(2):
                at = path[int(rng.integers(6, 26))]
                way = rng.normal(0, 0.2, 2)
                paths.append((bolt(rng, at, at + way, 0.25), 0.5))
            for points, strong in paths:
                away = np.full((CELL, CELL), 9.0)
                for p, q in zip(points, points[1:]):
                    way = q - p
                    t = np.clip(((grid - p) @ way) / max(way @ way, 1e-9), 0, 1)
                    away = np.minimum(away, np.linalg.norm(grid - p - t[..., None] * way, axis=-1))
                light = np.maximum(light, strong * (np.exp(-(away / 0.011) ** 2) + 0.42 * np.exp(-(away / 0.05) ** 1.3)))
                near = np.minimum(near, away)
        cells.append(np.clip(light, 0, 1) * border(CELL))
    save("fx_arcs.jpg", np.concatenate([np.concatenate(cells[k:k + 4], 1) for k in range(0, 16, 4)], 0))


def bubble():
    """A shell of energy from outside: hardly there in the middle, bright where you look along it. Its edge is at 0.94."""
    size = 512
    r, a = polar(size)
    q = np.clip(r / 0.94, 0, 1)
    rim = (1 - np.sqrt(1 - q ** 2)) ** 1.7
    # A honeycomb, laid out over the ball rather than over the picture.
    turn, cell = np.arcsin(q), 0.27
    u, v = turn * np.cos(a), turn * np.sin(a)
    wide = np.array([cell, cell * math.sqrt(3)])
    near = lambda du, dv: (np.mod(u + du, wide[0]) - wide[0] / 2, np.mod(v + dv, wide[1]) - wide[1] / 2)
    (au, av), (bu, bv) = near(0, 0), near(wide[0] / 2, wide[1] / 2)
    first = au ** 2 + av ** 2 < bu ** 2 + bv ** 2
    gu, gv = np.abs(np.where(first, au, bu)), np.abs(np.where(first, av, bv))
    edge = 1 - np.maximum(gu, gu * 0.5 + gv * math.sqrt(3) / 2) / (cell / 2)
    comb = 1 - smooth(0.02, 0.13, edge)
    x, y = r * np.cos(a), -r * np.sin(a)
    shine = 0.55 * np.exp(-((x + 0.36) ** 2 + (y - 0.5) ** 2) / 0.018)
    light = rim * 0.9 + comb * (0.07 + 0.5 * rim) + shine + 0.03
    save("fx_bubble.jpg", np.clip(light, 0, 1) * (1 - smooth(0.93, 0.96, r)))


def vortex():
    """What's torn round a hole in the world: white-hot at its edge, at half the picture's half width, and streaming into it."""
    size = 768
    r, a = polar(size)
    rng = np.random.default_rng(23)
    way = np.log(np.maximum(r, 0.05) / 0.5)
    streams = np.zeros_like(r)
    for n, bend, weight in ((7, 2.4, 0.5), (19, 2.9, 0.32), (47, 3.3, 0.18)):
        # Each octave winds in a little tighter and breaks up on its way.
        curl = a + bend * way + 0.25 * fbm(size, 4, n)
        streams += weight * around(rng.uniform(0, 1, n), curl) * (0.55 + 0.9 * fbm(size, 6, 60 + n))
    streams = smooth(0.24, 0.72, streams)
    away = np.clip((r - 0.5) / 0.48, 0, 1)
    hot = np.exp(-((r - 0.505) / 0.012) ** 2) + 0.55 * np.exp(-np.abs(r - 0.5) / 0.035)
    light = hot + streams * (1 - away) ** 1.6 * 0.95 + 0.12 * (1 - away) ** 2.5
    save("fx_vortex.jpg", np.clip(light, 0, 1) * smooth(0.47, 0.5, r) * (1 - smooth(0.9, 1, r)))


def whirl():
    """What turns inside their gate: white-hot in the middle, its arms winding out to nothing."""
    size = 768
    r, a = polar(size)
    rng = np.random.default_rng(41)
    way = np.log(np.maximum(r, 0.02))
    arms = np.zeros_like(r)
    for n, bend, weight in ((5, 1.7, 0.5), (13, 2.0, 0.32), (37, 2.3, 0.18)):
        curl = a + bend * way + 0.22 * fbm(size, 4, n)
        arms += weight * around(rng.uniform(0, 1, n), curl) * (0.55 + 0.9 * fbm(size, 6, 70 + n))
    arms = smooth(0.34, 0.8, arms) ** 1.4
    light = arms * (1 - r) ** 0.8 * 1.25 + 1.1 * np.exp(-(r / 0.13) ** 2) + 0.32 * np.exp(-r / 0.2)
    save("fx_whirl.jpg", np.clip(light, 0, 1) * (1 - smooth(0.8, 1, r)))


def ring():
    """A wave racing outward: a thin clean crest, at nine tenths of the picture, and a little of what it drags after it."""
    r, _ = polar(512)
    crest = np.exp(-((r - 0.9) / 0.013) ** 2)
    after = 0.3 * smooth(0.55, 0.9, r) ** 2 * (r < 0.9)
    save("fx_ring.png", np.clip(crest + after, 0, 1) * (1 - smooth(0.95, 1, r)))


def scorch():
    size = 512
    r, a = polar(size)
    rng = np.random.default_rng(11)
    reach = 0.6 + 0.12 * around(rng.uniform(-1, 1, 11), a) + 0.1 * around(rng.uniform(-1, 1, 34), a)
    burn = 1 - smooth(reach - 0.38, reach + 0.12, r + 0.22 * (fbm(size, 7, 90) - 0.5))
    rays = around(rng.uniform(0, 1, 60), a) ** 3 * (1 - smooth(0.35, 0.95, r)) * smooth(0.2, 0.5, r)
    grain = 0.72 + 0.28 * fbm(size, 40, 95, 3)
    save("fx_scorch.png", np.clip((0.9 * burn + 0.45 * rays) * grain, 0, 1) * (1 - smooth(0.92, 1, r)))


def crack():
    """It breaks where your fist was: a crushed middle, cracks that run out from it, fork and get thinner, and light that comes up through
    them."""
    size = 1024
    rng = np.random.default_rng(23)
    y, x = np.mgrid[0:size, 0:size]
    at = np.stack([(x + 0.5) / size * 2 - 1, (y + 0.5) / size * 2 - 1], -1).astype(np.float32)
    core, glow = np.zeros((size, size), np.float32), np.zeros((size, size), np.float32)

    def line(a, b, wide, strong):
        # Only the part of the picture it can light.
        reach = 0.09
        lo, hi = np.minimum(a, b) - reach, np.maximum(a, b) + reach
        i0, i1 = np.clip(((np.array([lo[1], hi[1]]) + 1) / 2 * size).astype(int), 0, size)
        j0, j1 = np.clip(((np.array([lo[0], hi[0]]) + 1) / 2 * size).astype(int), 0, size)
        if i1 <= i0 or j1 <= j0:
            return
        p = at[i0:i1, j0:j1] - a
        way = b - a
        k = np.clip((p @ way) / max(way @ way, 1e-9), 0, 1)
        off = np.linalg.norm(p - k[..., None] * way, axis=-1)
        w = wide[0] + (wide[1] - wide[0]) * k
        s = strong[0] + (strong[1] - strong[0]) * k
        core[i0:i1, j0:j1] = np.maximum(core[i0:i1, j0:j1], s * np.clip(1.6 - off / w, 0, 1))
        glow[i0:i1, j0:j1] = np.maximum(glow[i0:i1, j0:j1], s * np.exp(-off / (0.008 + 3.2 * w)))

    webs = {0.1: [], 0.19: [], 0.31: []}       # where the cracks cross these circles

    def run(p, angle, far, wide, depth=0):
        """One crack from `p`, out to `far` from the middle."""
        start = np.linalg.norm(p)
        while np.linalg.norm(p) < far:
            step = rng.uniform(0.05, 0.13)
            angle += rng.uniform(-0.55, 0.55) * (0.6 if depth == 0 else 1)
            out = math.atan2(p[1], p[0]) if np.linalg.norm(p) > 0.05 else angle
            angle += 0.35 * math.atan2(math.sin(out - angle), math.cos(out - angle))
            q = p + step * np.array([math.cos(angle), math.sin(angle)])
            a, b = (min(max((np.linalg.norm(v) - start) / (far - start), 0), 1) for v in (p, q))
            line(p, q, (wide * (1 - 0.85 * a), wide * (1 - 0.85 * b)), (1 - 0.75 * a, 1 - 0.75 * b))
            for r, knots in webs.items():
                if depth == 0 and np.linalg.norm(p) < r <= np.linalg.norm(q):
                    knots.append(p + (q - p) * (r - np.linalg.norm(p)) / (np.linalg.norm(q) - np.linalg.norm(p)))
            if depth < 2 and rng.random() < (0.42 if depth == 0 else 0.25):
                run(q, angle + rng.choice((-1, 1)) * rng.uniform(0.5, 1.0), min(far, np.linalg.norm(q) + rng.uniform(0.12, 0.34)),
                    wide * (1 - 0.85 * b) * 0.7, depth + 1)
            p = q

    spokes = 14
    for k in range(spokes):
        a = (k + rng.uniform(-0.3, 0.3)) / spokes * 2 * math.pi
        run(np.array([math.cos(a), math.sin(a)]) * 0.004, a, rng.uniform(0.5, 0.94), rng.uniform(0.0035, 0.008))
    # Pieces that broke off between them: from one crack across to the next.
    for (r, knots), share in zip(webs.items(), (1, 0.75, 0.45)):
        knots.sort(key=lambda v: math.atan2(v[1], v[0]))
        for a, b in zip(knots, knots[1:] + knots[:1]):
            if rng.random() < share and np.linalg.norm(a - b) < 1.1 * r:
                bend = (a + b) / 2 * rng.uniform(0.98, 1.2)
                line(a, bend, (0.0026, 0.0026), (0.75, 0.7))
                line(bend, b, (0.0026, 0.0026), (0.7, 0.75))
    r, _ = polar(size)
    light = np.clip(core + 0.5 * glow + 0.5 * np.exp(-(r / 0.16) ** 2) * (0.4 + 0.6 * fbm(size, 24, 61, 3)), 0, 1)
    light *= (1 - 0.55 * smooth(0.3, 0.95, r)) * (1 - smooth(0.9, 1, r))
    # White-hot where it's strongest: the game tints it.
    save("fx_crack.jpg", np.stack([light, light, light], -1))


def shade():
    # The foot itself ends at 0.72 of it.
    r, _ = polar(256)
    save("fx_shade.png", 0.85 * (1 - smooth(0.62, 1, r)))


def stand(name="stand", reach=1, strong=0):
    # `reach`: how far out the dark and its ring go. `strong`: how much of fx_glow's light lies over the two.
    r, _ = polar(256)
    out = r / reach
    dark = 0.85 * (1 - smooth(0.24, 0.66, out))
    light = 0.08 * smooth(0.3, 0.6, out) * np.clip((1 - out) / 0.4, 0, 1) ** 1.6
    solid = 1 - (1 - dark) * (1 - light)
    light = np.clip(light + strong * np.clip(1 - r, 0, 1) ** (2.6 * 2.2), 0, 1)
    solid = np.maximum(solid, light)
    save(f"fx_{name}_color.jpg", (light / np.maximum(solid, 1e-4)) ** (1 / 2.2) * (r < 1))
    save(f"fx_{name}_alpha.png", solid)


def lit():
    stand("lit", 0.88, 1)


# ---------------------------------------------------------------- simulated


def fresh(frames):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end = 1, frames
    scene.render.fps = 24
    return scene


def fluid(name, frames, size, res, emitters, **settings):
    """Bakes a gas simulation in a box standing on the ground. Emitters: (place, radius, first and last frame, way, settings)."""
    scene = bpy.context.scene
    for at, radius, first, last, way, own in emitters:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=radius, location=at)
        ball = bpy.context.object
        ball.hide_render = True
        mod = ball.modifiers.new("Fluid", "FLUID")
        mod.fluid_type = "FLOW"
        flow = mod.flow_settings
        flow.flow_behavior = "INFLOW"
        flow.surface_distance, flow.volume_density, flow.subframes = 0.5, 1, 2
        flow.use_initial_velocity, flow.velocity_coord = True, way
        for key, value in own.items():
            setattr(flow, key, value)
        for frame, on in ((1, first <= 1), (first, True), (last + 1, False)):
            flow.use_inflow = on
            flow.keyframe_insert("use_inflow", frame=frame)
    # Air that's never still: it breaks the ball up into billows.
    bpy.ops.object.effector_add(type="TURBULENCE", location=(0, 0, size / 2))
    wind = bpy.context.object.field
    wind.strength, wind.size, wind.noise, wind.seed = settings.pop("wind", 6), 0.7, 1.5, 5

    bpy.ops.mesh.primitive_cube_add(size=size, location=(0, 0, size / 2))
    box = bpy.context.object
    mod = box.modifiers.new("Fluid", "FLUID")
    mod.fluid_type = "DOMAIN"
    d = mod.domain_settings
    d.domain_type = "GAS"
    d.resolution_max = res
    d.cache_directory = os.path.join(bpy.app.tempdir, name)
    d.cache_frame_start, d.cache_frame_end = 1, frames
    d.cache_type = "ALL"
    for side in ("front", "back", "left", "right", "top"):
        setattr(d, f"use_collision_border_{side}", False)
    d.use_collision_border_bottom = True
    for key, value in settings.items():
        setattr(d, key, value)
    bpy.context.view_layer.objects.active = box
    start = time.time()
    print(f"BAKING {name}: {res} across, {frames} frames", bpy.ops.fluid.bake_all())
    print(f"BAKED {name} in {time.time() - start:.0f} s")
    return box


def gas(box, density, color, fire=None):
    """What it looks like: how thick, what colour, and the fire's colours by how hot it burns."""
    material = bpy.data.materials.new("gas")
    material.use_nodes = True
    tree = material.node_tree
    tree.nodes.clear()
    body = tree.nodes.new("ShaderNodeVolumePrincipled")
    body.inputs["Color"].default_value = (*color, 1)
    body.inputs["Density"].default_value = density
    body.inputs["Anisotropy"].default_value = 0.2
    if fire:
        flame = tree.nodes.new("ShaderNodeAttribute")
        flame.attribute_name = "flame"
        ramp = tree.nodes.new("ShaderNodeValToRGB")
        stops = ramp.color_ramp.elements
        while len(stops) > 1:
            stops.remove(stops[-1])
        for k, (at, (r, g, b), _) in enumerate(fire):
            stop = stops[0] if k == 0 else stops.new(at)
            stop.position, stop.color = at, (r, g, b, 1)
        power = tree.nodes.new("ShaderNodeFloatCurve")
        top = max(p for *_, p in fire)
        curve = power.mapping.curves[0]
        while len(curve.points) < len(fire):
            curve.points.new(0.5, 0.5)
        for point, (at, _, p) in zip(curve.points, fire):
            point.location = (at, p / top)
        power.mapping.update()
        strong = tree.nodes.new("ShaderNodeMath")
        strong.operation = "MULTIPLY"
        strong.inputs[1].default_value = top
        tree.links.new(flame.outputs["Fac"], ramp.inputs["Fac"])
        tree.links.new(flame.outputs["Fac"], power.inputs["Value"])
        tree.links.new(power.outputs["Value"], strong.inputs[0])
        tree.links.new(ramp.outputs["Color"], body.inputs["Emission Color"])
        tree.links.new(strong.outputs["Value"], body.inputs["Emission Strength"])
    end = tree.nodes.new("ShaderNodeOutputMaterial")
    tree.links.new(body.outputs["Volume"], end.inputs["Volume"])
    box.data.materials.clear()
    box.data.materials.append(material)


def stage(view, middle, tilt, key, rim, sky, look, transform):
    """The camera looks down at it the way you look at the table; one light from over your left shoulder, a cool one behind."""
    scene = bpy.context.scene
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    camera.data.type, camera.data.ortho_scale = "ORTHO", view
    way = Vector((0, -math.cos(tilt), math.sin(tilt)))
    camera.location = Vector((0, 0, middle)) + way * 12
    camera.rotation_euler = (-way).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(camera)
    scene.camera = camera
    for (power, color, at) in (key, rim):
        sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
        sun.data.energy, sun.data.color, sun.data.angle = power, color, 0.3
        sun.rotation_euler = (-Vector(at)).to_track_quat("-Z", "Y").to_euler()
        scene.collection.objects.link(sun)
    world = bpy.data.worlds.new("sky")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (*sky, 1)
    scene.world = world
    r, c = scene.render, scene.cycles
    r.engine, r.film_transparent = "CYCLES", True
    r.resolution_x = r.resolution_y = CELL
    c.samples, c.use_adaptive_sampling, c.adaptive_threshold = 20 if DRAFT else 90, True, 0.015
    c.use_denoising, c.denoiser = True, "OPENIMAGEDENOISE"
    c.max_bounces, c.volume_bounces = 6, 3
    scene.view_settings.view_transform = transform
    scene.view_settings.look = look


def film(name, numbers):
    """Renders those frames of the simulation."""
    scene = bpy.context.scene
    settings = scene.render.image_settings
    settings.file_format, settings.color_mode, settings.color_depth = "PNG", "RGBA", "8"
    got, start = [], time.time()
    for n in numbers:
        scene.frame_set(n)
        scene.render.filepath = os.path.join(bpy.app.tempdir, f"{name}{n:03}.png")
        bpy.ops.render.render(write_still=True)
        got.append(shot(scene.render.filepath))
    print(f"FILMED {name}: {len(got)} frames in {time.time() - start:.0f} s")
    return got


def soften(x):
    """The denoiser leaves the opacity's grain alone: this evens it out."""
    p = np.pad(x, 1, mode="edge")
    rows = (p[:-2] + 2 * p[1:-1] + p[2:]) / 4
    return (rows[:, :-2] + 2 * rows[:, 1:-1] + rows[:, 2:]) / 4


def finish(frames, going):
    """Rounds the frames off (a cloud must never show it's a square card), and lets the last `going` share fade to nothing."""
    r, _ = polar(CELL)
    keep, out = border(CELL) * (1 - smooth(0.82, 1.08, r)), []
    for k, (color, alpha) in enumerate(frames):
        left = (len(frames) - 1 - k) / max(1, going * len(frames))
        out.append((color, np.clip(soften(alpha), 0, 1) * keep * min(1, left)))
    return out


def blast():
    frames = 68
    fresh(frames)
    rng = random.Random(3)
    burn = dict(flow_type="BOTH", density=1.0, fuel_amount=1.8, temperature=2.0, velocity_normal=1.3, velocity_random=0.3)
    middle = Vector((0, 0, 0.85))
    balls = [(tuple(middle), 0.34, 1, 3, (0, 0, 0.6), burn)]
    for k in range(10):
        # All round it, more of them upward.
        up, a = rng.uniform(-0.45, 1), k / 10 * 4 * math.pi + rng.uniform(-0.3, 0.3)
        flat = math.sqrt(max(0, 1 - up * up))
        way = Vector((math.cos(a) * flat, math.sin(a) * flat, up))
        first = rng.choice((1, 1, 1, 2, 3))
        balls.append((tuple(middle + way * rng.uniform(0.3, 0.42)), rng.uniform(0.14, 0.24), first, first + 2,
                      tuple(way * rng.uniform(2.8, 5.4)), burn))
    box = fluid("blast", frames, 4.8, 72 if DRAFT else 168, balls, time_scale=1.0, vorticity=0.16, alpha=0.1, beta=0.9,
                burning_rate=0.55, flame_smoke=1.0, flame_vorticity=0.6, flame_ignition=1.4, flame_max_temp=2.6,
                use_dissolve_smoke=True, dissolve_speed=32, use_dissolve_smoke_log=True,
                use_noise=not DRAFT, noise_scale=2, noise_strength=1.2, wind=1.6)
    gas(box, 10, (0.42, 0.39, 0.38), fire=[
        (0.0, (0, 0, 0), 0), (0.07, (1, 0.05, 0.0), 0.5), (0.25, (1, 0.16, 0.01), 2.2), (0.55, (1, 0.36, 0.05), 5), (1.0, (1, 0.62, 0.22), 9)])
    stage(4.3, 1.35, math.radians(30), (4.4, (1, 0.94, 0.86), (-0.6, -0.7, 1)), (1.4, (0.55, 0.78, 1), (0.7, 0.8, 0.45)), (0.16, 0.17, 0.2),
          "None", "Standard")
    numbers = range(2, 66, 4 if DRAFT else 1)
    sheet("blast", finish(film("blast", numbers), 0.3), 4 if DRAFT else 8, ignite)


def smoke():
    frames = 52
    fresh(frames)
    rng = random.Random(9)
    puff = dict(flow_type="SMOKE", density=1.0, temperature=0.3, velocity_normal=0.5, velocity_random=0.3)
    middle = Vector((0, 0, 1.2))
    balls = [(tuple(middle), 0.3, 1, 3, (0, 0, 0.2), puff)]
    for k in range(7):
        a = k / 7 * 2 * math.pi + rng.uniform(-0.3, 0.3)
        way = Vector((math.cos(a), math.sin(a), rng.uniform(-0.8, 0.9))).normalized()
        balls.append((tuple(middle + way * 0.27), rng.uniform(0.15, 0.24), 1, 3, tuple(way * rng.uniform(0.35, 0.9)), puff))
    box = fluid("smoke", frames, 3.2, 60 if DRAFT else 120, balls, time_scale=1.0, vorticity=0.14, alpha=0.0, beta=0.35,
                use_dissolve_smoke=True, dissolve_speed=44, use_dissolve_smoke_log=True, use_noise=not DRAFT, noise_scale=2, noise_strength=1.0,
                wind=0.7)
    gas(box, 9, (0.86, 0.86, 0.87))
    stage(2.6, 1.35, math.radians(30), (3.4, (1, 1, 1), (-0.6, -0.6, 1)), (1.6, (0.85, 0.92, 1), (0.7, 0.8, 0.45)), (0.42, 0.44, 0.48), "None", "AgX")
    sheet("smoke", finish(film("smoke", range(4, 52, 3)), 0.55), 4)


MAKERS = dict(glow=glow, beam=beam, streak=streak, line=line, mark=mark, fill=fill, flash=flash, arcs=arcs, bubble=bubble, vortex=vortex, whirl=whirl, ring=ring, scorch=scorch, crack=crack, shade=shade, stand=stand, lit=lit, smoke=smoke, blast=blast)

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for name, make in MAKERS.items():
        if not ONLY or name in ONLY:
            make()
