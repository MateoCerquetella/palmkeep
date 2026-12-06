"""Paints the Back layer of the visionOS icon (opaque sky) and writes the three layers into the
asset catalog, plus a circle-masked preview. Needs Pillow.
    python tools/assets/compose_icon.py /tmp/palmkeep-icon Palmkeep/Resources/Assets.xcassets"""
import json, math, os, random, sys
from PIL import Image, ImageDraw, ImageFilter

src, catalog = sys.argv[1], sys.argv[2]
S = 1024
rng = random.Random(5)

# Back: dusk-to-day sky with a warm sun glow and soft clouds. Must be fully opaque.
back = Image.new("RGB", (S, S))
px = back.load()
top, bottom = (58, 104, 190), (250, 196, 128)
for y in range(S):
    t = (y / (S - 1)) ** 1.2
    row = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    for x in range(S):
        px[x, y] = row
glow = Image.new("L", (S, S), 0)
ImageDraw.Draw(glow).ellipse((S * 0.18, S * 0.42, S * 0.82, S * 1.06), fill=255)
glow = glow.filter(ImageFilter.GaussianBlur(120))
back = Image.composite(Image.new("RGB", (S, S), (255, 226, 160)), back, glow.point(lambda v: int(v * 0.65)))
clouds = Image.new("L", (S, S), 0)
d = ImageDraw.Draw(clouds)
for cx, cy, w in ((0.22, 0.24, 0.30), (0.78, 0.18, 0.26), (0.62, 0.36, 0.2)):
    for _ in range(7):
        r = S * w * rng.uniform(0.22, 0.4)
        x = S * cx + rng.uniform(-1, 1) * S * w * 0.5
        y = S * cy + rng.uniform(-0.3, 0.3) * S * w * 0.4
        d.ellipse((x - r, y - r * 0.6, x + r, y + r * 0.6), fill=255)
clouds = clouds.filter(ImageFilter.GaussianBlur(18))
back = Image.composite(Image.new("RGB", (S, S), (255, 250, 242)), back, clouds.point(lambda v: int(v * 0.55)))

middle = Image.open(os.path.join(src, "middle.png")).convert("RGBA")
front = Image.open(os.path.join(src, "front.png")).convert("RGBA")

# Front layer: the gnawling flying in from the upper right, with motion streaks, kept well inside
# the circular mask (visionOS crops the icon to a circle).
f = front.crop(front.getbbox())
scale = 330 / max(f.size)
f = f.resize((int(f.width * scale), int(f.height * scale)), Image.LANCZOS)
cx, cy = int(S * 0.70), int(S * 0.29)
front_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
streaks = Image.new("RGBA", (S, S), (0, 0, 0, 0))
sd = ImageDraw.Draw(streaks)
for i, (dx, dy) in enumerate(((0, 0), (-30, 55), (35, -40))):
    x0, y0 = cx + 90 + dx, cy - 40 + dy
    sd.line((x0, y0, x0 + 120, y0 - 75), fill=(255, 255, 255, 170 - i * 35), width=12 - i * 3)
front_layer.alpha_composite(streaks.filter(ImageFilter.GaussianBlur(2.5)))
front_layer.alpha_composite(f, (cx - f.width // 2, cy - f.height // 2))

# Middle: keep centered, slightly low so the front layer has room above.
m = middle.resize((int(S * 0.86), int(S * 0.86)), Image.LANCZOS)
middle_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
middle_layer.alpha_composite(m, (int(S * 0.07), int(S * 0.13)))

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
