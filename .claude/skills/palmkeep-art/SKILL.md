---
name: palmkeep-art
description: Add or change a 3D model, character or animation in Palmkeep (visionOS). Use whenever a task touches Palmkeep/Resources/Models, tools/assets, Art.swift, Puppet clips or ArtClips.swift, or someone asks for a new unit, building, prop or animation. Keeps the art bar: hand-made CC0 models, never procedural placeholders.
---

# Palmkeep art

The bar: every visible model is hand-made by an artist. Today: CC0 Quaternius models (cyberpunk
robots, street punks with sci-fi guns, the Toon Shooter hazmat, sci-fi props, from poly.pizza) plus a few KayKit pieces. The look
is cyberpunk: no medieval or skeleton art.
Don't model units or buildings from primitives in Blender or Swift. Primitives are only
acceptable for effects (puffs, rings, text) and tiny props with no artist-made match (the kite).

## Pipeline

1. Sources: `git clone --depth 1` the KayKit repos listed at the top of
   `tools/assets/import_kaykit.py` into one scratch folder outside the repo, and save the
   Quaternius GLBs as `<folder>/quaternius/<Name>.glb` (CREDITS.md lists each; poly.pizza model
   pages link a static .glb and show the licence: use only CC0). Quaternius' Google Drive links
   are often rate-limited; poly.pizza isn't.
2. Add the model to `CHARACTERS` (skinned, with clips) or `PROPS` (static) in
   `tools/assets/import_kaykit.py`. Characters get every clip key in `RAIDER_CLIPS`; override
   per character. Heights: raiders 0.048 m, allies 0.05 m (the game scales brutes and bosses).
3. Run:
   `KAYKIT=<folder> ~/Developer/tools/blender/blender -b --factory-startup -noaudio --python tools/assets/import_kaykit.py -- /tmp/kk-out`
   (ONLY=Name,Name for a subset, which updates just those rows of `Palmkeep/Game/ArtClips.swift`; a
   full run rewrites it).
4. Look at it before shipping: re-import the USDZ in Blender and render frames across the
   timeline (a contact sheet of idle, walk, attack, death). Check the weapon sits in the hand,
   the feet touch the ground at y = 0, it faces RealityKit +Z, and the clips don't pop.
5. Copy the USDZ into `Palmkeep/Resources/Models`, add new names to `Art.names` and
   `tools/headless/Harness/FakeArt.swift`, then `tools/headless/build.sh` (all checks must pass).
6. Push. CI's simulator run prints `Palmkeep: <Name> clips N/10` per character; all must be
   10/10. The showcase step's App Store screenshots show the models in the real renderer.

## Runtime

- `Puppet` (Art.swift) trims the one-timeline animation into clips with `AnimationView` and
  plays them; `loop` for state clips, `once` for one-shots (hit, die, rise, taunt).
- Enemy clips follow state in `Enemy.animatePuppet`; gait speed comes from `EnemyKind.gaitSpeed`.
- A killed raider's visual is handed to `Effects.corpse`, which lets the death clip play out.
- Fallbacks: a missing USDZ falls back to `Models` primitives so the game never breaks; that's
  a safety net, not an art option.

Credit new packs in `CREDITS.md`.
