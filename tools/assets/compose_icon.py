"""Paints the Back layer of the visionOS icon (a night wall with a magenta breach torn in it, a
neon grid floor) and writes the three layers into the asset catalog. Needs Pillow.
    python tools/assets/compose_icon.py /tmp/palmkeep-icon Palmkeep/Resources/Assets.xcassets"""
import json, math, os, random, sys
from PIL import Image, ImageDraw, ImageFilter

src, catalog = sys.argv[1], sys.argv[2]
S = 1024
rng = random.Random(7)
CYAN, MAGENTA, GOLD = (51, 230, 255), (255, 77, 217), (255, 204, 77)


def glow_layer(draw, blur, strength=1.0):
    """Draws on a transparent layer with `draw(d)`, returns it blurred into a glow plus the sharp lines."""
    sharp = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw(ImageDraw.Draw(sharp))
    soft = sharp.filter(ImageFilter.GaussianBlur(blur))
    if strength != 1.0:
        soft.putalpha(soft.getchannel("A").point(lambda v: min(255, int(v * strength))))
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.alpha_composite(soft)
    out.alpha_composite(soft)
    out.alpha_composite(sharp)
    return out


# Back: a dark wall at night, deep blue to violet. Must be fully opaque.
back = Image.new("RGBA", (S, S))
px = back.load()
top, bottom = (8, 10, 28), (46, 14, 64)
for y in range(S):
    t = (y / (S - 1)) ** 1.1
    row = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
    for x in range(S):
        px[x, y] = row

# A neon grid floor running away below the horizon.
horizon = int(S * 0.66)
def grid(d):
    for k in range(-12, 13):
        d.line((S / 2 + k * 36, horizon, S / 2 + k * 260, S), fill=CYAN + (110,), width=3)
    y, gap = horizon, 10.0
    while y < S:
        d.line((0, y, S, y), fill=CYAN + (110,), width=3)
        y += gap
        gap *= 1.32
back.alpha_composite(glow_layer(grid, 6))

# The breach: a ragged hole of dark light with a hot magenta rim, cracks running out into the wall.
cx, cy, r = S * 0.5, S * 0.43, S * 0.30
def rim_points(radius, wobble):
    pts = []
    for i in range(72):
        a = i / 72 * 2 * math.pi
        rr = radius * (1 + rng.uniform(-wobble, wobble))
        pts.append((cx + math.cos(a) * rr, cy + math.sin(a) * rr * 0.92))
    return pts
aura = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(aura).ellipse((cx - r * 1.45, cy - r * 1.35, cx + r * 1.45, cy + r * 1.35), fill=MAGENTA + (150,))
back.alpha_composite(aura.filter(ImageFilter.GaussianBlur(90)))
def cracks(d):
    for i in range(11):
        a = i / 11 * 2 * math.pi + rng.uniform(-0.2, 0.2)
        x, y = cx + math.cos(a) * r * 1.02, cy + math.sin(a) * r * 0.94
        for _ in range(4):
            a += rng.uniform(-0.5, 0.5)
            step = rng.uniform(30, 60)
            nx, ny = x + math.cos(a) * step, y + math.sin(a) * step
            d.line((x, y, nx, ny), fill=MAGENTA + (230,), width=5)
            x, y = nx, ny
back.alpha_composite(glow_layer(cracks, 8))
hole = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(hole).polygon(rim_points(r, 0.05), fill=(14, 2, 26, 255))
back.alpha_composite(hole)
inner = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(inner).ellipse((cx - r * 0.75, cy - r * 0.7, cx + r * 0.75, cy + r * 0.7), fill=(120, 30, 160, 140))
back.alpha_composite(inner.filter(ImageFilter.GaussianBlur(60)))
back.alpha_composite(glow_layer(lambda d: d.line(rim_points(r, 0.05) + [rim_points(r, 0.05)[0]], fill=MAGENTA + (255,), width=12), 14, 1.4))
# Sparks flying off the rim.
def sparks(d):
    for _ in range(26):
        a = rng.uniform(0, 2 * math.pi)
        x, y = cx + math.cos(a) * r * rng.uniform(1.0, 1.35), cy + math.sin(a) * r * rng.uniform(0.95, 1.25)
        s = rng.uniform(3, 7)
        d.ellipse((x - s, y - s, x + s, y + s), fill=(255, 200, 245, 255))
back.alpha_composite(glow_layer(sparks, 5))
back = back.convert("RGB")

middle = Image.open(os.path.join(src, "middle.png")).convert("RGBA")
front = Image.open(os.path.join(src, "front.png")).convert("RGBA")

# Middle: the Overlord stepping out of the breach, centred and a little low.
m = middle.crop(middle.getbbox())
scale = S * 0.5 / max(m.size)
m = m.resize((int(m.width * scale), int(m.height * scale)), Image.LANCZOS)
middle_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(shadow).ellipse((S * 0.31, S * 0.80, S * 0.69, S * 0.86), fill=(0, 0, 0, 150))
middle_layer.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(18)))
middle_layer.alpha_composite(m, (S // 2 - m.width // 2, int(S * 0.83) - m.height))

# Front: a flicked scrapper flying out at the upper right, gold streaks behind it, well inside
# the circular mask (visionOS crops the icon to a circle).
f = front.crop(front.getbbox())
scale = 250 / max(f.size)
f = f.resize((int(f.width * scale), int(f.height * scale)), Image.LANCZOS)
fx, fy = int(S * 0.73), int(S * 0.24)
def streaks(d):
    # Trailing down and to the right, away from the Overlord.
    for i, (dx, dy) in enumerate(((0, 0), (-28, 22), (22, -26))):
        x0, y0 = fx + 60 + dx, fy + 55 + dy
        d.line((x0, y0, x0 + 95 - i * 20, y0 + 75 - i * 15), fill=GOLD + (230 - i * 50,), width=11 - i * 3)
front_layer = glow_layer(streaks, 6)
front_layer.alpha_composite(f, (fx - f.width // 2, fy - f.height // 2))

# Asset catalog: AppIcon.solidimagestack with Front / Middle / Back layers.
def write_json(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as fh:
        json.dump(obj, fh, indent=2)
        fh.write("\n")

info = {"author": "xcode", "version": 1}
write_json(os.path.join(catalog, "Contents.json"), {"info": info})
stack = os.path.join(catalog, "AppIcon.solidimagestack")
write_json(os.path.join(stack, "Contents.json"), {
    "info": info,
    "layers": [{"filename": "Front.solidimagestacklayer"}, {"filename": "Middle.solidimagestacklayer"},
               {"filename": "Back.solidimagestacklayer"}]})
for name, img in (("Front", front_layer), ("Middle", middle_layer), ("Back", back)):
    layer = os.path.join(stack, f"{name}.solidimagestacklayer")
    write_json(os.path.join(layer, "Contents.json"), {"info": info})
    imageset = os.path.join(layer, "Content.imageset")
    fname = f"{name.lower()}.png"
    write_json(os.path.join(imageset, "Contents.json"), {
        "images": [{"filename": fname, "idiom": "vision", "scale": "2x"}], "info": info})
    img.save(os.path.join(imageset, fname))

# Preview: layers flattened under the circular mask visionOS applies.
flat = back.convert("RGBA")
flat.alpha_composite(middle_layer)
flat.alpha_composite(front_layer)
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).ellipse((0, 0, S - 1, S - 1), fill=255)
preview = Image.new("RGBA", (S, S), (30, 30, 34, 255))
preview.paste(flat, (0, 0), mask)
preview.save(os.path.join(src, "icon_preview.png"))
print("icon written to", stack)
