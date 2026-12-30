"""Palmkeep's own robots: every character is built, rigged and animated here, in Blender, from nothing.

Build all:   blender -b --factory-startup -noaudio --python tools/assets/own_robots.py -- <out_dir>
             ONLY=Scrapper,Mech builds a subset. LOOK=<dir> also renders <Name>.jpg (turnaround) and <Name>-clips.jpg
             (a contact sheet of every clip) there. CLIPS=<path> writes the clip table (default: the game's ArtClips.swift).
Then copy the USDZ files into Palmkeep/Resources/Models. How it works: rig_kit.py.
"""
import bpy
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
sys.path.insert(0, HERE)  # Blender doesn't look beside the script

import importlib  # noqa: E402
import rig_kit  # noqa: E402

ROBOTS = {}
for module in ("robots_swarm", "robots_squad", "robots_heavy", "robots_foreman", "robots_architect"):
    if os.path.exists(os.path.join(HERE, module + ".py")):
        ROBOTS.update(importlib.import_module(module).ROBOTS)


def main():
    out = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "/tmp/palmkeep-robots"
    only, look = os.environ.get("ONLY"), os.environ.get("LOOK")
    table_path = os.environ.get("CLIPS", os.path.join(HERE, "..", "..", "Palmkeep", "Game", "ArtClips.swift"))
    tables, gaits, paths = {}, {}, {}
    for name, robot in ROBOTS.items():
        if only and name not in only.split(","):
            continue
        bpy.ops.wm.read_factory_settings(use_empty=True)
        shape, parents, clips, options = robot()
        tables[name], gaits[name], paths[name] = rig_kit.finish_character(name, shape, parents, clips, out, **options)
        if look:
            os.makedirs(look, exist_ok=True)
            rig_kit.beauty(name, os.path.join(look, f"{name}.jpg"), table=tables[name])
            rig_kit.sheet(name, os.path.join(look, f"{name}-clips.jpg"), tables[name])
    rig_kit.clip_table(os.path.normpath(table_path), tables, gaits, paths)
    print("OWN_ROBOTS_DONE")


if __name__ == "__main__" and bpy.app.background:
    main()
