# Palmkeep

A mixed-reality tabletop defense game for Apple Vision Pro, in a neon cyberpunk style. Your real desk becomes the battlefield: touch two of its corners and rogue robots beam in on teleporter pads, drones fly in from your real walls, and the Overlord marches on your power core. You defend it with your bare hands: grab and throw, flick with a finger, slash with neon claws, draw a neon longbow.

![A battle on the table](docs/hero.png)

## No Apple silicon Mac? Install it with TestFlight

Building for visionOS needs a Mac with Apple silicon. Intel Macs can't do it. The `TestFlight` workflow (`.github/workflows/testflight.yml`) builds and signs the app on a GitHub-hosted Apple silicon Mac and uploads it to TestFlight. You then install it on the Vision Pro from the TestFlight app. You need a paid Apple Developer Program membership.

1. In the developer portal, register the App ID `dev.palmkeep.app` (or your own, saved as the repository variable `BUNDLE_ID`). In App Store Connect, create a visionOS app with that bundle ID.
2. In App Store Connect, go to **Users and Access > Integrations > Team Keys** and create a key with the **Admin** role (Xcode needs Admin to create a distribution certificate). Download the `.p8` file.
3. Add the repository secrets `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8`. For `ASC_KEY_P8`, use the output of `base64 -i AuthKey_XXXX.p8`.
4. Run the workflow: **Actions > TestFlight > Run workflow**, or `gh workflow run TestFlight`. Each run uploads a new build number.
5. After processing (5 to 30 minutes), go to App Store Connect **TestFlight > Internal Testing** and add yourself. On the Vision Pro, install **TestFlight** from the App Store, open it and install Palmkeep.

## First run on your Vision Pro

1. On the Mac: `brew install xcodegen`, then in this folder run `xcodegen` (or `tools/mac-build.sh` to also run a simulator build that shows any compile errors).
2. `open Palmkeep.xcodeproj`. Under **Signing & Capabilities**, pick your team. If `dev.palmkeep.app` is taken, change the bundle ID.
3. On the headset: **Settings > Privacy & Security > Developer Mode** on. Pair it with Xcode: **Window > Devices and Simulators**, with both on the same network.
4. Pick the Vision Pro as the run destination and press Run.
5. In the app, tap **Enter the table** and allow **hand tracking** and **world sensing**. Both prompts are needed: without them the game falls back to look-and-pinch controls.
6. Look at a table until it glows, then pinch to drop the board. No table? Use "Place it in front of me".
7. Play the 3-step training, then the 5 waves. Things to check on the device:
   - Grab, fling and slam feel right. If they don't, open **Hand feel** in the launcher and adjust it while you play. The defaults are under [Tuning knobs](#tuning-knobs).
   - The board sits flat on the table and faces you.
   - Kites come in from your walls.
   - Grounding shadows under the raiders.
   - Music switches from calm to battle when a wave starts.
   - Pause and resume. Also take the headset off mid-wave: it should pause by itself.
   - The HUD panel behind the board clears the keep from where you sit or stand (its lower edge is `Arena.hudFloor`, 0.2 m above the board).
   - Wave 3 brings Diggers: the mound is easy to spot, and a fist slam on it digs the raider out.
   - Feats: throw a raider off the table and the HUD should announce "Over the Edge". The launcher shows the feat grid.
   - The build-phase wave preview chips fit on one or two lines and read clearly.

> The **visionOS simulator** has no hand tracking or plane detection. The app still runs there in fallback mode: use "Place it in front of me", look at a raider and pinch to flick it, or look at the board and pinch to slam (or ward, while the slam recharges).

## How it plays

1. **Setup.** Hold a fingertip still on your table for a moment: the board lands right there, flush with the top (it snaps to the scanned tabletop when there is one). Or look at a glowing table and pinch. The board turns to face you.
2. **Training (3 steps).** Fling a raider, slam the board, cast a ward. A gold arrow and ring show where to act. You can skip it.
3. **Build phase.** A market stall stands beside the board with a miniature of each defense and its price. Pinch one, carry it over the board (a green marker shows where it lands, red where it can't) and let go to build it. Drop it on one of yours of the same kind to rank that up. Without hand tracking, look at a miniature and pinch, then look at the board and pinch:
   - **Palisade (60):** blocks a lane until raiders chew through it.
   - **Archer Tower (120):** its archer, standing on the battlements, turns and shoots the nearest raider, kites included.
   - **Warden (90):** a knight who strikes anything that gets close.

   New defenses grow up out of the table with a puff of dust.
   - **Bramble Patch (50):** a thorny thicket. Raiders wade through it at half pace and get scratched, and a raider you throw into it takes a big bite on landing. The Warlord isn't slowed. Ranks make the patch wider, slower and thornier.
   - **Mend keep (50):** restores 120 HP.

   Each extra copy of a defense costs 60% more, and the board holds at most 4 of each.

   **Ranks:** pinch one of your own defenses (with nothing selected, or the same kind selected) to rank it up. Rank 2 costs 2× its base price and rank 3 costs 3.5×. A pennant beside it shows the rank: blue for 2, gold for 3.
   - Towers fire faster and reach further; at rank 3 their arrows also hit harder.
   - Wardens thrust harder, faster and further.
   - Palisades are rebuilt with 200 HP at rank 2 and 300 HP at rank 3.

   Ranks are where late-game embers go once the shop sells out.
4. **Waves 1 to 5.**
   The raiders are rogue robots. They beam in on teleporter pads, flinch when hit, struggle when you pick them up, and break down when they fall. (Older names in the notes below: gnawling = scrapper, brute = crusher, digger = driller, kite raider = drone, Warlord = Overlord, keep = core, embers = credits.)
   - **Gnawlings:** small and fast, sometimes in packs of three.
   - **Brutes:** big and heavy, with a health bar. Too heavy to yank or toss far.
   - **Kite raiders:** come from your walls and drop rocks.
   - **Diggers** (from wave 3): tunnel under the board, palisades included, as a moving mound of dark earth with a hard hat and lamp poking out. Arrows, spears and pinches can't reach them underground. Slam the mound with a Stone Fist (or Ward it) to dig them out. Left alone, they burst out beside the keep.
   - **The Warlord:** marches in partway through wave 5, then returns every fifth endless wave.
     - It's too mighty to lift, and it roars to rally gnawlings to its side.
     - Crush it, shoot it, spear it, or bowl raiders into it. A Ward burns 22% of its health.

   Clearing a wave pays a bonus. Kills within 1.5 s build a chain (DOUBLE, TRIPLE, MAYHEM, ROUT), and each chain step adds embers.
5. **Win or lose.** Beat wave 5 to win, then optionally keep going in **endless mode**, where every wave grows. Each endless wave also brings a twist, in rotation: Swift raiders, Swarm, Armored, Kite storm or Deep dig. The build phase previews it. If the keep falls, it crumbles into the table and leaves smoking ruins, with gnawlings dancing on the rubble. Big titles like WAVE CLEARED hold for about two seconds, and a new one replaces the last. Your best wave and best chain are saved.
6. **Feats.** Thirteen goals reward playing with flair: throw a raider off the table, bowl one thrown raider into three others, dig out a Digger, banish five with one Ward, chain eight, max a defense, clear wave 3 or later without the keep taking a hit, fell a Warlord, win, win on Warlord, clear endless wave 10, shoot a kite raider down with the longbow, and turn a raider to your side. Each is earned once (never in training), announced in the HUD and over the keep, and shown as a grid in the launcher.

**Difficulty** (launcher window):
- **Squire:** fewer raiders, a sturdier keep and more embers.
- **Knight:** the intended challenge.
- **Warlord:** bigger hordes and tougher raiders.

The launcher also has sound and music toggles and a reset for your records. **Pause** is in the HUD during waves and training. The game also pauses itself when the app leaves the foreground.

### Hand powers

| Power | Gesture | Effect |
|---|---|---|
| Pinch and fling | Thumb and index pinch near a raider, move, release | Physics throw. Hard landings, tosses off the board, and bowling into other raiders all do damage |
| Stone Fist | Make a fist and bring it down fast onto the board | Shockwave: crushes nearby raiders and knocks them flying. 5 s cooldown |
| Longbow | Pinch both hands together, pull one back (the bow appears in the other), aim along the gold arc, open the drawing hand | An arrow on a visible arc. A longer draw shoots harder and flatter. It pierces raiders it kills (SKEWERED), pays extra for LONG SHOTs and SKY SHOTs on kites. 0.45 s to nock the next |
| Gauntlet ring | A ring on the back of your left hand; touch it with your right index finger | Shows the Stone Fist (red dots) and Ward (blue dots) charging. Switches your pinch weapon: bare hands (grab and fling) or javelins (pinch the air to conjure one, throw it; pinching a raider still grabs it) |
| Turn a raider | Cup a raider between your open palms (one each side) and hold 0.9 s | It stops and struggles, then switches sides: it marches on the nearest raider and fights for 25 s, then crumbles. No reward, no chain. Up to 3 at once, 6 s cooldown. Brutes and the Warlord can't be turned |
| Command a tower | During a wave: touch an archer on its tower with a fingertip, then point at raiders | For 8 s that tower fires every 0.3 s, 1.5x damage, at any range, at the raider you point to (a gold reticle shows where). 15 s before you can command again |
| Market stall | Build phase: pinch a miniature, carry it, let go over the board | Builds it there, or ranks up the matching defense under it. Let go off the board to put it back |
| Touch the table | While choosing where to play: point and hold your fingertip on the table for 0.8 s | Sets the board where you touched |
| Thumbs up / down | End screen, hold 0.7 s | Thumbs up plays again; thumbs down goes back to picking a table |
| Ward | Thumbs touching, index fingers touching (a triangle), held over the board for 1 s | Banishes everything inside the circle, including hovering kites. 8 s cooldown |

Your hands get a thin glowing outline (gold with bare hands, blue with javelins, brighter while you pinch or make a fist). It is drawn a centimetre toward your eyes so your real hands don't hide it. Turn it off in the launcher. Drag the bar under the game panel to move it anywhere; it then turns to face you.

Winning the campaign earns stars: one for holding the keep, two with half of it standing, three with 85%. The launcher shows your best per difficulty.

## Art, sound and music

The characters and buildings are hand-made CC0 models by Quaternius (plus KayKit pallets by Kay
Lousberg), converted for RealityKit by `tools/assets/import_kaykit.py`. See [CREDITS.md](CREDITS.md). Everything else is
original and generated by scripts in this repo.

| Asset | Made by | Output |
|---|---|---|
| Raiders (skeletons), warden knight, tower archer, keep, tower, palisade, ruins, hex board with trees, rocks and props | KayKit packs, converted by `tools/assets/import_kaykit.py` (Blender, headless; tested with 5.3) | `Palmkeep/Resources/Models/*.usdz`, `Palmkeep/Game/ArtClips.swift` |
| Bramble patch, arrow, longbow | `tools/assets/build_assets.py` (Blender) | `Palmkeep/Resources/Models/*.usdz` |
| App icon (3 parallax layers) | `tools/assets/render_icon.py` (Blender) + `tools/assets/compose_icon.py` (Pillow) | `Palmkeep/Resources/Assets.xcassets/AppIcon.solidimagestack` |
| Sound effects (22) | `tools/make_sounds.py` (Python stdlib) | `Palmkeep/Resources/Sounds/*.wav` |
| Music loops (calm, battle) | `tools/make_music.py` (Python stdlib) | `Palmkeep/Resources/Sounds/music_*.wav` |
| Hero shot | `tools/assets/render_hero.py` (Blender) | `docs/hero.png` |

```sh
# KayKit sources: clone the three repos named at the top of import_kaykit.py into one folder
KAYKIT=<folder> blender -b --factory-startup --python tools/assets/import_kaykit.py -- Palmkeep/Resources/Models
blender -b --factory-startup --python tools/assets/build_assets.py -- Palmkeep/Resources/Models   # bramble, arrow, bow
```

How the characters work:
- **One skinned mesh each**, weapons skinned to the hand bone, scaled to 4.8 cm (raiders) and 5 cm (allies), facing +Z.
- **Clips on one timeline.** The importer lays idle, walk, attack, held, fly, hit, die, rise, taunt and cheer end to end and writes their time ranges to `ArtClips.swift`. `Puppet` (in `Art.swift`) trims them with `AnimationView` and plays them; enemy state picks the clip, and gait and attack clips run at the speed the game moves them.
- **The project skill** `.claude/skills/palmkeep-art` describes the pipeline and the bar: hand-made models only.

The older procedural models (the gnawlings and so on) can still be built with `LEGACY=1` for comparison.

Loading and fallback: `Art.swift` loads every model at launch and clones it per use. If a model
is missing, `Models.swift` builds a primitive stand-in so the game always runs.

## Code map

```
Palmkeep/
  App/        PalmkeepApp (window + mixed ImmersiveSpace), AppModel, ContentView (launcher, settings, help)
  Arena/      ArenaView (RealityView, frame + collision subscriptions, tap gesture, auto-pause), HUDView (shop, status, boss bar, pause)
  Tracking/   TrackingService (ARKitSession: hands, planes, head pose), HandPose (joint extraction, curl/pinch metrics)
  Game/
    GameController.swift            phases, placement, frame loop, keep HP, pause, settings, music, training cues
    GameController+Hands.swift      pinch-grab/throw, Stone Fist, Ward gesture detection
    GameController+Enemies.swift    spawning, walking/flying AI, Warlord rallies, landing, impact damage, bowling, kill chains
    GameController+Defenses.swift   shop placement, palisades, towers (aiming archers), wardens, arrows
    Arena.swift                     board layout, tuning numbers, shop items, enemy stats, wave tables
    Settings.swift                  difficulty levels, UserDefaults keys
    Units.swift                     Enemy (with limb animation) / Wall / Tower / Warden / Arrow runtime objects
    Art.swift                       USDZ loading + cloning, grounding shadows, Rig (joint posing)
    Models.swift                    builds every object: authored model if loaded, primitives otherwise
    Effects.swift                   puffs, shockwaves, ward bursts, floating combat text
    SoundBank.swift                 spatial one-shots, ambient music with crossfades
  Resources/  Models (USDZ), Sounds (WAV), Assets.xcassets (icon), PrivacyInfo.xcprivacy
```

All gameplay runs in **board-local space** (+Z points at the player, y = 0 is the table top). Hand joints arrive in world space and are converted to board space with `board.convert(position:from:)`.

## Tuning knobs

Gesture thresholds are first guesses and need tuning on the device. You don't have to rebuild for most of it: the launcher's **Hand feel** section has sliders for pinch sensitivity, grab reach, throw power, Stone Fist sensitivity and the HUD panel's height. They apply at once and are saved (`HandFeel` in `Settings.swift`). The defaults are below:

- `GameController+Hands.swift`:
  - Pinch is on below 1.8 cm and off above 3.5 cm.
  - A fist is an average fingertip-to-knuckle distance under 4.6 cm.
  - A slam needs downward speed over 0.45 m/s.
  - A Ward needs both the thumb gap and the index gap under 3.5 cm.
- `GameController+Enemies.swift`: an impact counts as damage above a 1.1 m/s change in velocity.
- `Arena.swift`:
  - `Tuning`: cooldowns, damage, tower and warden stats, per-wave HP growth, `crowd`, the defense cap, and the Warlord's HP, rally timing and Ward share.
  - `EnemyKind` stats, and `Waves.groups(for:)`.
- `Settings.swift`: what each difficulty multiplies.

## Tools

### Real visionOS build in CI

`.github/workflows/visionos-build.yml` runs on every push on a GitHub-hosted Mac. It generates the project with XcodeGen and builds it with the newest Xcode there (26.3, visionOS 26.2 SDK as of Dec 2026): a simulator Debug build and an unsigned device Release build. Logs are uploaded as an artifact. Both builds pass with zero compiler warnings.

The same job then boots an **Apple Vision Pro simulator**, installs the Debug build and launches it with `-demo`. That is a DEBUG-only autopilot in `Palmkeep/App/Demo.swift`: it enters the table, places the board (lifted into the simulator camera's view), builds, ranks a tower and starts wave 1. The job takes screenshots at 6 to 70 s and fails if the app is no longer running. Screenshots and logs are in the run's `build-logs-and-screenshots` artifact. `docs/simulator.png` is one of them.

![Palmkeep in the visionOS simulator](docs/simulator.png)


### Headless play-through (Linux or macOS, needs Docker)

`tools/headless/build.sh` compiles the **real** game code (`Palmkeep/Game`, `Palmkeep/Tracking`) against small stand-ins for RealityKit, ARKit and UIKit (`tools/headless/Stubs`). Then it runs a bot that plays the game at 90 Hz using simulated hand poses: pinch-and-fling, Stone Fist and Ward. A minimal physics integrator stands in for RealityKit's. The authored models are replaced by stand-ins with the same joint structure as the USDZ files, Z-up frames included, so the rig math is tested too.

```sh
tools/headless/build.sh                          # full play-through + balance report
tools/headless/build.sh --typecheck-only         # type-check ALL app code, SwiftUI files included
NO_ART=1 tools/headless/build.sh                 # same, using only the primitive fallback models
BALANCE_ONLY=1 RUNS=10 DIFFICULTY=easy tools/headless/build.sh
TUNE="crowd=2,bossHP=600" BALANCE_ONLY=1 BOSS_LOG=1 tools/headless/build.sh   # try new numbers
FRAMES=1 tools/headless/build.sh                 # also dump top-down frames of wave 5
ECON_LOG=1 BALANCE_ONLY=1 tools/headless/build.sh # embers and defenses after each wave
```

### Simulated screenshots

`tools/screenshots/run.sh` plays the game headless with `SHOTS=1`, which snapshots the scene at 14 key moments:
- training
- the build phase
- waves 2 to 5, including mid-fling, mid-slam, the kites and the Warlord
- victory
- the siege and the defeat

Each snapshot records every visible entity, the joint poses of the authored models, both hands, and the HUD's state. `tools/screenshots/render_shot.py` then rebuilds each moment in Blender with the real USDZ models, on a table in a room, from the player's seat. `tools/screenshots/hud_mock.py` paints a stand-in HUD panel from the state. Output goes to `tools/headless/out/screens/`.

```sh
tools/screenshots/run.sh                                   # play + render all (Cycles CPU, ~1 min per shot)
SAMPLES=40 RES=1920x1080 tools/screenshots/run.sh --render-only 08-wave5-warlord
```

These are design-review renders, not device captures. The HUD is an approximation of the SwiftUI panel, and the hands are simple stand-ins.

The checks cover:
- **Setup and training:** placement, the training cues, all three training steps done with gestures.
- **Shop rules:** the keep, edge, burrow and stacking checks, rising prices, and the cap of 4 per defense.
- **Ranks:** costs, the same-kind and nothing-selected rank-ups, the rank 3 cap, sturdier palisades, and the pennants.
- **Text:** kill labels stack instead of overlapping, titles hold and replace each other.
- **Feats:** none in training; the bot's campaign earns Victory and Warlord Felled; each is earned once, saved, and cleared with records.
- **HUD layout:** the panel's lower edge stays above the keep whatever its height.
- **The Digger:** it's underground, it can't be grabbed, a slam digs it out, and left alone it tunnels under a palisade to the keep.
- **Regression checks from code review:**
  - Practice raiders come back if you slam them during the Ward lesson.
  - Chains reset between waves.
  - Records survive moving the board mid-run.
- **Campaign and endless:** waves 1 to 5 through victory, records, endless mode, then defeat with the crumbling keep, the ruins and dancers, and a restart that sweeps them away.
- **Physics:** impact damage from a drop.
- **Fallback and re-entry:** the simulator fallback controls, and leaving and re-entering.
- **Authored models:**
  - Every character has all ten clips; raiders climb out of the burrow, then walk with the walk clip.
  - A hit flinches; a killed raider collapses where it stood and is cleared away.
  - The archer turns to face its target and shoots; the warden knight faces a raider in reach and strikes.
  - The keep casts grounding shadows, and a missing model falls back to primitives.
- **Longbow:** nock, draw (the bow sits in the other hand, the arc shows), loose; a full draw pierces two raiders; a short twitch doesn't fire; kites can be shot down; it's never mistaken for a Ward.
- **Rising defenses:** a new defense starts flat and grows to full height.
- **Gauntlet:** the ring follows the left hand and switches weapons on a touch (not on a held touch); javelins conjure, throw, kill and drop; a cupped raider is held, turns, fights its old horde and crumbles; brutes can't be turned; thumbs up plays again and thumbs down returns to placement.
- **The Warlord:** it can't be lifted, it rallies, the Ward burns a share of its health, the slam can't knock it over, and its defeat ends with a fanfare.
- **Pause:** thrown raiders freeze mid-air and pick up again on resume.
- **Settings:** difficulty, the music and sound toggles, and resetting records.
- **Sound:** every sound effect fires.

Balance, 10 runs per cell. The bots buy defenses, then spend spare embers on ranks:

| Player | Squire | Knight | Warlord |
|---|---|---|---|
| Defenses only, never uses hands | loses | loses | loses |
| Casual: slow reach, 1.2 s reactions, fumbles 30% of grabs, sloppy aim, no Ward | 10/10 | 7/10, losses at the Warlord | 0/10 |
| Skilled bot | 10/10 | 10/10 | 10/10 |

**What this does not cover:** it can't tell you how the gestures *feel* on a headset, and the stubs model the Apple APIs as documented, not as compiled against the real SDK. The project file itself was checked by generating it with XcodeGen 2.44.1, and every resource lands in the bundle. Build in Xcode, then tune on the device.

## Shipping

See [AppStore/README.md](AppStore/README.md) for the listing text, privacy answers, review notes and the submission checklist.

## Next steps

- Occlusion: use scene reconstruction so real objects on the table block raiders
- Persist the board spot with a `WorldAnchor`
- Game Center leaderboards for endless mode
