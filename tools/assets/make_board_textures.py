"""Bakes the board's deck-plate textures: one seamless tile (a 12 cm square of the board at 1x).

A heavy composite plate with a recessed seam all round (so tiled plates meet in a groove), a
shallow inner panel line, four bolts, fine brushed grain and a little wear along the edges.

    python3 tools/assets/make_board_textures.py Palmkeep/Resources/Textures

Writes board_albedo.png (neutral graphite; the game tints each half), board_normal.png
(tangent space, +Y up / OpenGL) and board_rough.png. Needs numpy and Pillow.
"""
import sys
import numpy as np
from PIL import Image

N = 1024
rng = np.random.default_rng(7)


def tileable_noise(n, scale, octaves=4):
    """Value noise that wraps at the edges, summed over octaves, in 0..1."""
    out = np.zeros((n, n))
    amp, total = 1.0, 0.0
    for o in range(octaves):
        cells = scale * 2 ** o
        grid = rng.random((cells, cells))
        x = np.linspace(0, cells, n, endpoint=False)
        i0 = np.floor(x).astype(int)
        f = x - i0
        f = f * f * (3 - 2 * f)
        i1 = (i0 + 1) % cells
        a = grid[np.ix_(i0, i0)]
        b = grid[np.ix_(i0, i1)]
        c = grid[np.ix_(i1, i0)]
        d = grid[np.ix_(i1, i1)]
        fy = f[:, None]
        fx = f[None, :]
        out += amp * ((a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy)
        total += amp
        amp *= 0.5
    return out / total


u = (np.arange(N) + 0.5) / N
X, Y = np.meshgrid(u, u)
# Distance to the tile's edge (0 at the edge, 0.5 in the middle), in tile units.
edge = np.minimum(np.minimum(X, 1 - X), np.minimum(Y, 1 - Y))
mm = 1 / 120.0  # one millimetre at 1x (the tile is 120 mm)

# Height: the seam groove at the edge, a bevel up to the plate face, a shallow inner panel line.
seam_half = 1.0 * mm
bevel = 2.2 * mm
h = np.clip((edge - seam_half) / bevel, 0, 1)
h = h * h * (3 - 2 * h)
inner = 0.16
d_inner = np.abs(np.minimum(np.minimum(X, 1 - X), np.minimum(Y, 1 - Y)) - inner)
h -= 0.18 * np.exp(-(d_inner / (0.45 * mm)) ** 2)
# Bolts in the corners of the inner panel.
bolts = np.zeros_like(h)
for cx in (inner * 0.55, 1 - inner * 0.55):
    for cy in (inner * 0.55, 1 - inner * 0.55):
        r = np.hypot(X - cx, Y - cy)
        dome = np.clip(1 - (r / (2.6 * mm)) ** 2, 0, 1)
        bolts = np.maximum(bolts, np.sqrt(dome))
        # the hex socket
        h -= 0.12 * (r < 0.9 * mm)
h += 0.35 * bolts
# Brushed grain along x and a faint wobble.
grain = tileable_noise(N, 4, 3)
brushed = np.roll(tileable_noise(N, 64, 2), 0, axis=1)
brushed = (brushed + np.roll(brushed, 3, axis=1) + np.roll(brushed, -3, axis=1)) / 3
h += 0.015 * (brushed - 0.5) + 0.02 * (grain - 0.5)

# Normal map from the height field (wrapping).
strength = 2.4
dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * N / 2 * mm * strength
dy = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * N / 2 * mm * strength
nrm = np.stack([-dx, dy, np.ones_like(h)], axis=-1)
nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True)
normal = ((nrm * 0.5 + 0.5) * 255).astype(np.uint8)

# Albedo: graphite, darker in the seam (baked occlusion), lighter worn edges, faint blotches.
blotch = tileable_noise(N, 3, 4)
wear_noise = tileable_noise(N, 24, 3)
occl = 0.35 + 0.65 * np.clip((edge - seam_half * 0.4) / (bevel * 1.4), 0, 1)
occl *= 1 - 0.25 * np.exp(-(d_inner / (0.8 * mm)) ** 2)
lip = np.exp(-((edge - seam_half - bevel) / (0.7 * mm)) ** 2)
wear = np.clip(lip * (wear_noise - 0.35) * 3, 0, 1)
base = 0.062 + 0.02 * (blotch - 0.5) + 0.008 * (brushed - 0.5)
v = base * occl + 0.07 * wear + 0.06 * bolts
albedo = np.stack([v * 0.96, v * 0.98, v * 1.04], axis=-1)
albedo = (np.clip(albedo, 0, 1) ** (1 / 2.2) * 255).astype(np.uint8)

# Roughness: satin plate, rougher in the seams, polished where worn and on bolt heads.
rough = 0.52 + 0.12 * (blotch - 0.5) + 0.25 * (1 - occl) - 0.2 * wear - 0.2 * bolts
rough = (np.clip(rough, 0.05, 1) * 255).astype(np.uint8)

out = sys.argv[1] if len(sys.argv) > 1 else "."
Image.fromarray(albedo, "RGB").save(f"{out}/board_albedo.png", optimize=True)
Image.fromarray(normal, "RGB").save(f"{out}/board_normal.png", optimize=True)
Image.fromarray(rough, "L").resize((512, 512), Image.LANCZOS).save(f"{out}/board_rough.png", optimize=True)
print("wrote", out)
