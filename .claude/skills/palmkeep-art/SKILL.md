---
name: palmkeep-art
description: Add or change a 3D model, character, animation, arena, card picture, poster, explosion or the opening film in Palmkeep (visionOS). Use whenever a task touches Palmkeep/Resources/Models or Textures, tools/assets, Art.swift, Puppet clips or ArtClips.swift, or someone asks for a new unit, building, prop or picture. Everything is our own, built in Blender by a script; nothing is downloaded.
---

# Palmkeep art

Everything you see is ours, built by a Python script in `tools/assets` and rebuilt by running it again. No packs, no
downloaded meshes, no picture made by hand. Only the music and the typefaces are other people's (CREDITS.md).

## Which script makes what

| Script | Makes |
|---|---|
| `own_models.py` | Shockbot, crate; and runs `own_buildings`, `own_ships`, `own_props`, `own_city`, `own_depths` by name. Saves `palmkeep_models.blend` |
| `own_robots.py` | The robots: `robots_swarm` (Scrapper, Gunbot, Crawler, Drone), `robots_squad` (Trooper, Hazmat, Gunner), `robots_heavy` (Overlord, Crusher, Mech). Writes `Palmkeep/Game/ArtClips.swift` |
| `own_arena.py` | The boards: `deck_*.jpg` for each floor, `BoardRim.usdz` |
| `own_depths.py` | What's under the Heights and the Core. Lit once, in the bake, and drawn unlit |
| `own_gloves.py` | The gauntlets, cut to the bones of a hand |
| `render_city.py` | Neon City round the menu: `city-*.jpg`, six pictures from where your eyes are, and `CityNear.usdz`, the nearest towers wearing theirs |
| `own_roof.py` | The roof you stand on in it, its steel and its puddles, the traffic, and `city-light.jpg`, what the metal mirrors |
| `render_cards.py` | `card-*.jpg` and `portrait-*.png` |
| `render_key.py` | The menu's pictures and their front layers, the posters, the app icon |
| `render_film.py` | The opening film's frames |
| `render_fx.py` | Fire, smoke, lightning, flashes: the `fx_*` sheets `Sprites.swift` plays |

Kits: `model_kit.py` (Shape, bake, export) and `rig_kit.py` (bones, clips). Each script's docstring has its commands.

## Run Blender on GitHub

    gh workflow run blender.yml --ref <branch> -f script=tools/assets/own_models.py -f vars="ONLY=Core" -f args="@OUT@"
    gh run download <run id> -n out -D <folder>

`ONLY` is needed: without any `vars` the workflow builds one shockbot. The machine has 4 cores and no graphics card, so a
round takes minutes: change several things at once, and run several jobs side by side. GitHub takes 5000 requests an
hour from one account, so ask how a run is doing every 30 seconds at most, once for everybody.

## Conventions the game depends on

- Metres in the file, millimetres in the toolkit. Up is Blender +Z, the front faces Blender -Y (RealityKit +Z).
  The origin is at the base's centre, on the ground.
- One baked JPEG per model (512, 1024 for the biggest). Beside it at most three flat materials: `accent` and `light`
  take the side's colour (cyan yours, red theirs), `gold` never does. The game finds them by colour (saturation over
  0.6), so no other flat colour may be that strong, and no side's colour goes into the bake.
- Parts the game moves are child objects it looks up by name (`CoreSpin`, `TurretHead`, `FanL`). Their axes stay
  Blender's: turn them through `Models.hang`.
- A robot is one skinned mesh with ten clips on one timeline: idle, walk, attack, held, fly, hit, die, rise, taunt,
  cheer. A bone scaled to exactly 0 breaks the export.
- Every random number is seeded: a rebuild gives the same file.
- Budgets: robots 1.5-5k triangles, the boss 9k, props 300-1500, towers 800-3000. Under 400 KB a model.
- The repo is public: no names, no paths of your machine in a file. Look with `strings`, and unzip a USDZ first.

## The look

- Chunky, confident shapes that read at 5 cm from half a metre: a silhouette first, then two or three big forms, then a
  few crisp details where the eye goes. Bevels that catch light. No greebles for their own sake.
- Light armour, mid-grey structure, near-black joints and glass. Accent on 10-15% of the surface, light on 2-4%, where
  it tells you something: eyes, weapon, chest.
- Black glass faces with lit eyes run in the family. They're characters, not machines.
- Never: medieval, military brown, neon outlines, circles or lines nobody can explain, signs.
- Hold it next to a finished commercial game. If it looks like boxes stuck together, it isn't done.

## Adding one

1. Write the function in the script its neighbours are in and add it to that file's `MODELS` or `ROBOTS`.
2. Build it, look at it from the front, the side, behind, and at the size it has in the game (about 200 px tall), in
   both sides' colours. Fix what's weak. Then look again.
3. Copy the file into `Palmkeep/Resources/Models` and add the name to `Art.names` or `Art.propNames`. Pieces the game
   takes out of one file go into `FakeArt.pieces` too.
4. `ONLY=art tools/headless/build.sh`: every model and clip the game asks for is there.
5. Look at it in the real renderer: `gh workflow run preview.yml --ref <branch> -f stage=fight` (or `menu`, `blasts`,
   `arenas`). Blender's pictures don't show what RealityKit does with it. The log says how many clips each robot has.

## In the app

- `Art.swift` loads and tints; `Puppet` cuts the timeline into clips. `Combatant` picks the clip, and a melee hit lands
  at the time in `Combatant.blows`.
- `Pictures.image(name)` finds a picture by name anywhere in `Palmkeep/Resources`, and the screen does without it if
  it's missing.
- `Sprites.swift` plays the `fx_*` sheets. Fire, flashes and arcs add their light to what's behind them, smoke covers it.
- The simulator drops textures nothing has drawn for a few seconds, and they come back black. `Models.textureKeeper()`
  keeps drawing all of them, too small to see.
