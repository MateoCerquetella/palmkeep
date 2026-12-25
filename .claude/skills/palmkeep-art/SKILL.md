---
name: palmkeep-art
description: Add or change a 3D model, character or animation in Palmkeep (visionOS). Use whenever a task touches Palmkeep/Resources/Models, tools/assets, Art.swift, Puppet clips or ArtClips.swift, or someone asks for a new unit, building, prop or animation. Keeps the art bar: our own models built in Blender or hand-made CC0 ones, never primitive placeholders.
---

# Palmkeep art

The bar: every visible model looks hand-made, up close. There are two sources:

- **Ours**, modelled in Blender: both cores, both gun towers and their wreck, both gunships, the turret, the
  rocks and their bin, the arm gauntlet, the hatch rims, the supply crate. The player wants more of these. Take
  this road for buildings, vehicles, props and gear.
- **CC0 packs**: Quaternius (cyberpunk robots, street punks with sci-fi guns, the Toon Shooter hazmat,
  sci-fi and cyberpunk street props, from poly.pizza), Kenney's City Kit towers (the skyline)
  and Space Kit speeder, plus a few KayKit pieces. Take this road for characters: they need a rig and ten clips.

The look is cyberpunk: no medieval or skeleton art. Bare primitives, in Blender or Swift, are only
acceptable for effects (puffs, rings, text) and tiny props with no better match (the kite).

## Our own models

`tools/assets/own_models.py` builds them from code and saves the scene as `tools/assets/palmkeep_models.blend`.
Its docstring has the conventions and every command.

1. Work in the running Blender through its MCP server (`blender` in `claude mcp list`; Blender must be open
   with the MCP add-on on): load the script as a module, call `build(["Core"], "/tmp/out")`, render, look, fix.
   Operators that need a window want `bpy.context.temp_override(window=...)`.
2. Match the robots they stand beside: chunky off-white armour panels with worn edges over dark joints (the
   Rogue AI's own things are black), one baked JPEG per model, bevels everywhere (a bare cube reads as a
   placeholder).
3. The game recolours flat materials only: base colour with saturation over 0.6 becomes the team's, pure red
   becomes its strong light. Keep those apart from the baked body. Parts the game moves are child objects
   (`CoreSpin`, `TurretHead`, `FanL`, `BinLight0`). Their axes stay Blender's, Z up: turn them through `Models.hang`,
   or they tip over.
4. Compare it with its neighbours from the player's view (about 40 cm up, 60 cm away), in both teams' colours.
   Under 7,000 triangles for the biggest; under 1,500 for a prop.
5. Rebuild them all and copy them in:
   `blender -b --factory-startup -noaudio --python tools/assets/own_models.py -- /tmp/out && cp /tmp/out/*.usdz Palmkeep/Resources/Models/`,
   then steps 5 and 6 below.

## CC0 packs

1. Sources: `git clone --depth 1` the KayKit repos listed at the top of
   `tools/assets/import_kaykit.py` into one scratch folder outside the repo, and save the
   Quaternius GLBs as `<folder>/quaternius/<Name>.glb` (CREDITS.md lists each; poly.pizza model
   pages link a static .glb and show the licence: use only CC0; Kenney GLBs go in `<folder>/kenney/`).
   Quaternius' Google Drive links
   are often rate-limited; poly.pizza isn't.
2. Add the model to `CHARACTERS` (skinned, with clips) or `PROPS` (static: options for recoloured
   and glowing materials) in
   `tools/assets/import_kaykit.py`. Characters get every clip key in `RAIDER_CLIPS`; override
   per character. Heights: raiders 0.048 m, allies 0.05 m (the game scales brutes and bosses).
3. Run:
   `KAYKIT=<folder> ~/Developer/tools/blender/blender -b --factory-startup -noaudio --python tools/assets/import_kaykit.py -- /tmp/kk-out`
   (ONLY=Name,Name for a subset, which updates just those rows of `Palmkeep/Game/ArtClips.swift`; a
   full run rewrites it).
4. Look at it before shipping: `blender -b --factory-startup -noaudio --python tools/assets/audit_clips.py --
   /tmp/kk-out /tmp/audit Palmkeep/Game/ArtClips.swift Name ...` re-imports the USDZ, prints the lowest
   vertex of each clip (must be >= 0, airborne clips above) and writes a contact sheet per character
   (/tmp/audit/<Name>_sheet.png). Check the weapon sits in the hand, no T-pose arms, it faces RealityKit
   +Z, and the clips don't pop. The importer grounds and centres characters itself (`ground()`, which
   prints `GROUND` / `MINY` lines) and keys every bone in every clip from the file's still pose (FBX2glTF
   files drop channels that hold still; left alone those bones snap to the bind T-pose).
   Ranged units take a shooting clip for `attack` (Digger, KiteRaider, Soldier, Mech, Archer).
5. Copy the USDZ into `Palmkeep/Resources/Models`, add new names to `Art.names` (board dressing in
   `Art.propNames`, skyline towers in `Art.skylineNames`) and `tools/headless/Harness/FakeArt.swift`, then
   `tools/headless/build.sh` (all checks must pass).
6. Push. CI's simulator run prints `Palmkeep: <Name> clips N/10` per character; all must be
   10/10. The showcase step's App Store screenshots show the models in the real renderer.

## Runtime

- `Puppet` (Art.swift) trims the one-timeline animation into clips with `AnimationView` and
  plays them; `loop` for state clips, `once` for one-shots (hit, die, rise, taunt).
- Enemy clips follow state in `Enemy.animatePuppet`; gait speed comes from `EnemyKind.gaitSpeed`.
- A killed raider's visual is handed to `Effects.corpse`, which lets the death clip play out.
- Textures: the simulator loses one that nothing in view has drawn for a few seconds, and it comes back
  black. `Models.textureKeeper()` draws them all, too small to see (one on the board, one in the launcher),
  and picks up new textured models by itself: one texture per model file. It didn't save the board floor's
  textures, so those are loaded again for every slab (`Slab.loadTextures`), just before it's drawn.
- Fallbacks: a missing USDZ falls back to `Models` primitives so the game never breaks; that's
  a safety net, not an art option.

Credit new packs, and list our own models, in `CREDITS.md`.
