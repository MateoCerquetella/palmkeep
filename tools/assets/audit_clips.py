"""Audit exported characters: the lowest vertex of every frame of every clip (board is y = 0) and a contact
sheet per character (rows = clips, six frames across each, ground plane at y = 0).
    blender -b --factory-startup -noaudio --python tools/assets/audit_clips.py -- \
        <usdz_dir> <out_dir> Palmkeep/Game/ArtClips.swift [--nosheet] Name ...
Prints `MINY <name> <clip> <min> mm ...`; writes <out_dir>/<Name>_sheet.png (needs ImageMagick's montage)."""
import bpy, sys, os, math, re, json, shutil, subprocess
from mathutils import Vector
args = sys.argv[sys.argv.index("--") + 1:]
src, out, swift = args[0], args[1], args[2]
sheet = "--nosheet" not in args
names = [a for a in args[3:] if not a.startswith("--")]
os.makedirs(out, exist_ok=True)
FPS = 24
table = {}
for line in open(swift):
    m = re.match(r'\s+"(\w+)": \[(.*)\],', line)
    if m:
        table[m.group(1)] = {k: (float(a), float(b)) for k, a, b in re.findall(r'"(\w+)": \(([\d.]+), ([\d.]+)\)', m.group(2))}
results = {}
for n in names:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.fps = FPS
    bpy.ops.wm.usd_import(filepath=os.path.join(src, n + ".usdz"))
    meshes = [o for o in sc.objects if o.type == "MESH"]
    deps = bpy.context.evaluated_depsgraph_get()
    def low(frame):
        sc.frame_set(frame)
        dg = bpy.context.evaluated_depsgraph_get()
        lo, hi = 1e9, -1e9
        lox = None
        for o in meshes:
            ev = o.evaluated_get(dg)
            me = ev.to_mesh()
            mw = ev.matrix_world
            for v in me.vertices:
                w = mw @ v.co
                if w.z < lo: lo, lox = w.z, (w.x, w.y)
                hi = max(hi, w.z)
            ev.to_mesh_clear()
        return lo, hi, lox
    res = {}
    sc.frame_set(0)
    dg = bpy.context.evaluated_depsgraph_get()
    pts = []
    for o in meshes:
        ev = o.evaluated_get(dg); me = ev.to_mesh()
        pts += [ev.matrix_world @ v.co for v in me.vertices]; ev.to_mesh_clear()
    blo = Vector([min(p[i] for p in pts) for i in range(3)]); bhi = Vector([max(p[i] for p in pts) for i in range(3)])
    print("BOUNDS %s lo %s hi %s (mm, Blender z-up; -y is front)" % (n, tuple(round(x*1000,1) for x in blo), tuple(round(x*1000,1) for x in bhi)))
    for clip, (a, b) in table.get(n, {}).items():
        fa, fb = round(a * FPS), round(b * FPS)
        vals = [low(f) for f in range(fa, fb + 1)]
        mins = [v[0] for v in vals]
        res[clip] = dict(min=min(mins), max=max(mins), top=max(v[1] for v in vals), first=mins[0], frames=(fa, fb),
                         per=[round(x * 1000, 2) for x in mins])
        print("MINY %s %-7s %8.2f mm (min) %8.2f mm (max of per-frame min) top %.1f mm frames %d-%d" % (n, clip, min(mins)*1000, max(mins)*1000, res[clip]["top"]*1000, fa, fb))
    results[n] = res
    if not sheet:
        continue
    # contact sheet: workbench, fixed ortho camera, ground plane at z=0 (semi-transparent look via wire grid)
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.display.shading.light = "STUDIO"
    sc.display.shading.color_type = "TEXTURE"
    sc.display.shading.show_shadows = False
    sc.render.resolution_x = sc.render.resolution_y = 200
    sc.view_settings.view_transform = "Standard"
    bpy.ops.mesh.primitive_plane_add(size=0.2, location=(0, 0, 0))
    g = bpy.context.object
    gm = bpy.data.materials.new("ground"); gm.diffuse_color = (0.25, 0.6, 0.3, 1); g.data.materials.append(gm)
    # thin red line marking y = 0 seen edge-on from the side view
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam")); sc.collection.objects.link(cam); sc.camera = cam
    cam.data.type = "ORTHO"
    H = max(r["top"] for r in res.values()) if res else 0.05
    W = max(bhi.x - blo.x, bhi.y - blo.y)
    cam.data.ortho_scale = max(H, W) * 1.6
    for view, yaw, pitch in (("front", -30, 8),):
        y, p = math.radians(yaw), math.radians(pitch)
        c = Vector(((blo.x + bhi.x) / 2, (blo.y + bhi.y) / 2, H * 0.45))
        cam.location = c + Vector((math.sin(y) * math.cos(p), -math.cos(y) * math.cos(p), math.sin(p))) * 0.5
        cam.rotation_euler = (c - cam.location).to_track_quat("-Z", "Y").to_euler()
        cam.data.clip_start, cam.data.clip_end = 0.01, 2
        for clip, (a, b) in table.get(n, {}).items():
            fa, fb = round(a * FPS), round(b * FPS)
            k = 6
            for i in range(k):
                f = fa + round((fb - fa) * i / (k - 1))
                sc.frame_set(f)
                sc.render.filepath = os.path.join(out, "frames", n, f"{clip}_{i}.png")
                bpy.ops.render.render(write_still=True)
    if shutil.which("montage"):
        cells = []
        for clip in table.get(n, {}):
            for i in range(6):
                cells += ["-label", f"{clip} {i}", os.path.join(out, "frames", n, f"{clip}_{i}.png")]
        subprocess.run(["montage", *cells, "-tile", "6x", "-geometry", "160x160+2+2", "-pointsize", "12",
                        os.path.join(out, f"{n}_sheet.png")], check=False)
json.dump(results, open(os.path.join(out, "miny_" + "_".join(names) + ".json"), "w"), indent=1)
print("AUDIT_DONE")
