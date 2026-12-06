"""Soft contact shadow: a unit disc (radius 1, flat on the ground) with a radial alpha falloff.

The board is the real table, which can't receive RealityKit's grounding shadows, so every unit
gets one of these under its feet. Run:
  blender -b --factory-startup -noaudio --python tools/assets/build_shadow.py -- <out dir>
"""
import os
import sys

import bpy
import numpy as np

out = sys.argv[sys.argv.index("--") + 1]
bpy.ops.wm.read_factory_settings(use_empty=True)

n = 128
y, x = np.mgrid[0:n, 0:n]
r = np.hypot(x - (n - 1) / 2, y - (n - 1) / 2) / ((n - 1) / 2)
alpha = np.clip(1 - r, 0, 1) ** 1.6 * 0.75
pixels = np.zeros((n, n, 4), dtype=np.float32)
pixels[..., 0:3] = 0.02
pixels[..., 3] = alpha
img = bpy.data.images.new("ContactShadow", n, n, alpha=True)
img.pixels = pixels.ravel()
png = os.path.join(out, "ContactShadow.png")
img.filepath_raw = png
img.file_format = "PNG"
img.save()

bpy.ops.mesh.primitive_plane_add(size=2)
plane = bpy.context.object
plane.name = "Shadow"
mat = bpy.data.materials.new("ContactShadow")
mat.use_nodes = True
nodes = mat.node_tree.nodes
bsdf = nodes["Principled BSDF"]
tex = nodes.new("ShaderNodeTexImage")
tex.image = bpy.data.images.load(png)
mat.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
mat.node_tree.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
bsdf.inputs["Roughness"].default_value = 1
mat.surface_render_method = "BLENDED"
plane.data.materials.append(mat)

bpy.ops.wm.usd_export(filepath=os.path.join(out, "Shadow.usdz"), export_materials=True,
                      generate_preview_surface=True, convert_orientation=True,
                      export_global_forward_selection="NEGATIVE_Z", export_global_up_selection="Y",
                      root_prim_path="/root", triangulate_meshes=True)
print("EXPORTED Shadow.usdz")
