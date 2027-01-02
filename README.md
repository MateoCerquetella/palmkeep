# Palmkeep

A tabletop robot war for Apple Vision Pro. A neon cyberpunk arena lands on your real table. Drop cards on your half and your robots march at the Rogue AI's towers and core, while its robots march at yours. What gets through, you deal with by hand: flick it off the table with your middle finger, shoot it with the slingshot on your core, or bring your fist down on the table and send the lot of them flying.

![The Overlord and its robots round the reactor, rendered in Blender from the game's own models](docs/hero.jpg)

![A battle on the table, in the Apple Vision Pro simulator](docs/battle.jpg)

The thinking behind it: [docs/DESIGN.md](docs/DESIGN.md).

## How it plays

A fight takes 2 to 3 minutes.

1. **The board finds your table.** Look at a table and the board lands on it. Drag a corner to resize it: the corner follows your fingers and the opposite one stays put. The bar moves it, the knob turns it, and with a pinch in each hand you can hold the whole thing. Your next fight's board comes at the size you gave it. Before a fight, **Board** has the rest: **Fit to table** makes the table itself the board again, edge to edge, and **Float in the air** lifts it up, tilted toward you. Lean in as close as you like: near your eyes the board grows, so nothing on it fades out.
2. **Play cards.** Pinch one off the tray and drop it on your half; a robot made of light shows where it will stand. Energy fills at 1 every 2.2 s, up to 10. Troops march on the nearest enemy tower, then the core. Take a tower and that lane's half of their side opens for your cards.
3. **Flick.** Rest your middle finger on your thumb next to an enemy robot, then snap it out. The robot flies the way your finger went. Off the board it pays 1 energy, into its friends is a strike, and a hard landing still hurts. Hold the pose for 0.7 s first to charge it: a charged flick throws harder, breaks shields and stuns whoever is standing where it lands. You have 2 flicks, each back after 6 s. Heavy robots only stagger, unless they're at the edge of a hole.
4. **Slingshot.** It stands on your core with three shockbots a fight, and no more after that. A shockbot is a little ball of a robot: it wakes when your fingers come near. Take it between thumb and index finger, pull it back and let go: it goes off in a burst of lightning where it lands. Dots show its path and a ring where it comes down. Pulled all the way back it hits harder, goes through shields and leaves the board: after a sniper on your shelf or a breach in your wall.
5. **Table slam.** Every robot your own hands hit, or send over the edge, charges the fist beside your cards. Eight of them and it's full: hit your real table next to the board with your fist, and a wave runs over the board and throws every robot of theirs in the air. Flick them while they're up there.
6. **Stars.** One per tower, three for the core. Destroying the core wins at once. At 2:00, more stars wins. A tie goes to a minute of overtime with double energy, then to whoever has more base health left.

When you win, your robots come back to your edge and cheer, and one of them holds its fist out to you. Bump it.

Without hand tracking you can still play: look at a robot and pinch to flick it, look at the slingshot and pinch to shoot it, look at the fist and pinch to slam.

### What the Rogue AI does about you

- **Crawlers** (from level 3). They don't want your base, they want your hands. They climb over the edge of the board, run for the nearest one and leap, right off the board if they have to. Your robots and guns can't hit them: they're yours to deal with. While one holds on, that hand can't flick, shoot or play cards. Shake it off, or swat, crush or flick it with the other hand. It burns out after 10 s.
- **Wall breaches** (from level 2). A hole burns open in one of your real walls and robots come through it to the board. Pinch or touch it to seal it for one flick, or put a shockbot in it.
- **Snipers** (from the second district). One sets up on your own furniture and picks off your troops. Flick it off its perch or shoot it.
- **Climbers** (from the second district). A robot you flick off the table falls to your real floor. Some survive, run back, hook the table's edge and climb up again.
- **Drop pods** (third district). A hatch opens in your ceiling and a pod comes down on the red target. Bosses always arrive this way.
- **Bomb carriers** (from the second district). A blinking red light is a bomb. Flick its carrier and it goes off among its own.
- **Bosses.** The Foreman grabs your robots and throws them at your towers. The Architect builds turrets in the middle of the fight. The Overlord's hammer hurts everything around it. Each shows you what's coming: flick it in time and it doesn't happen. At half health a boss goes into Overdrive, and gets worse.
- **Grid events** (from level 3). **EMP burst**: every tower and turret on the board is off for 6 s. **Gravity glitch**: flicks are free and throw harder for 7 s. **Hover traffic** (from the second district): a lane lights up, then a car comes through it and knocks off whatever is in the way.

Every half minute a **supply crate** drops in the middle. The first robot to reach it gets 3 energy for its side; flick one of theirs into it and it blows up on them.

If ARKit hasn't found a wall, a floor or furniture yet, the game uses stand-ins at a normal distance.

### Arenas

One per district, each with one rule you can see:

| Arena | Missions | Rule |
|---|---|---|
| Neon Docks | 1 to 4 | An open cargo deck. Flick them off the sides |
| Chrome Heights | 5 to 8 | A gap across the middle with two bridges, and the city far below. Knock them in |
| The Core | 9 to 12 | One round shaft with the reactor at the bottom. Drop them in |

### Cards

| Card | Cost | What it does | At level 3 |
|---|---|---|---|
| Scrappers | 2 | Four fast, cheap brawlers | They burst when destroyed |
| Buzzsaw | 2 | A blade rolls down the board and knocks robots back | Wider, and rolls further |
| Bumper | 2 | Goes down anywhere. Throws back whoever touches it; flick a robot into it for a pinball shot and an energy | Throws them twice as far, even off the edge |
| Troopers | 3 | Three riflemen. Hit ground and air | A fourth one |
| Drones | 3 | Two flying gunners. Only ranged units hit them | Drop a bomb when shot down |
| EMP | 3 | Stuns everything in range | Wider, and a second longer |
| Magnet | 3 | Drags their robots into a pile. Then flick the pile | Reaches further, and zaps them as it lets go |
| Hazmat | 4 | Flamethrower. Melts swarms | What it hits keeps burning |
| Turret | 4 | A gun turret for your half. Lasts 35 s | Faster, and lasts 15 s longer |
| Orbital | 4 | A beam from orbit after a short warning | A second beam |
| Hack | 4 | Takes over their biggest robot in range for a few seconds | Hits harder, stays longer |
| Crusher | 5 | Tank. Goes straight for buildings | Triple damage on its first hit |
| Gunship | 5 | Flies over the fight and strafes ground and air | Every third volley hits two more |
| Mech | 6 | Walking cannon with splash damage | Its pilot jumps out and fights on |
| Titan | 8 | Legendary. A fortress on legs | Every third blow stuns |

Cards have five levels, bought with the scrap you win. A deck holds 5 to 8.

### Modes

- **Campaign.** Twelve missions in three districts, a boss at the end of each, and a closing film after the last. Every mission has a bonus goal worth 120 scrap. Stars open the next district, and wins unlock cards.
- **Scrap Ball** (win mission 1). Two goals, a robot for a ball, and five sides to beat. Flick the ball in, as often as you like. Throwing one of their players off the field, or stopping a shot with your hand, costs one of your flicks. First to five goals wins.
- **Boss Rush** (win mission 4). The three warlords come through the gate one after another, tougher than in the campaign, and the clock runs until the last one falls. Silver is under 3:20, gold under 2:30.
- **Gauntlet** (win mission 4). Round after round, each a bit tougher, with a boss every fourth. From round two each round has a protocol (Overcharge, Zero-G, Bomb Rain, Black Ice, Grid Storm or Overclock), and after each win you pick one of three augments to keep. One loss ends the run.
- **Daily Run.** A Gauntlet seeded by the date: the same rounds for everyone today.
- **Last Stand** (win mission 2). No enemy base, only a gate. Eight waves come through it.
- **Room Lab.** Bring in whatever you like and practice on it. Nothing counts.

Twenty-five **feats** count across all of them and pay scrap once each.

### Settings

Difficulty, sound, music, flick and slingshot strength, what becomes of your room in a fight, how much of the board is drawn, its size, and the neon city behind the menu. Your room can stay as it is, dim, go dark, or make way for **the city**: the fight moves out onto the rooftop, the board where your table has it. (The brief and the pause panel have a switch for that.) **Cards on your arm** is off unless you turn it on: raise a forearm like you're checking a watch, and the cards come to it and hold still. **Armored gloves** is off as well: armour up to your elbows that moves with your own hands.

If the headset's own **Reduce Motion** is on, you get a picture instead of each film, the board doesn't shake, portals don't swirl, and nothing drifts behind the menus.

![The campaign menu](docs/launcher.jpg)

## Run it

### No Apple silicon Mac? TestFlight

Building for visionOS needs a Mac with Apple silicon. The `TestFlight` workflow (`.github/workflows/testflight.yml`) builds and signs the app on a GitHub-hosted Mac, then uploads it to TestFlight. You need a paid Apple Developer Program membership.

1. Register the App ID `dev.palmkeep.app`, or your own saved as the repository variable `BUNDLE_ID`. Create a visionOS app with that ID in App Store Connect.
2. In App Store Connect, go to **Users and Access > Integrations > Team Keys**. Create a key with the **Admin** role and download the `.p8` file.
3. Add the repository secrets `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8`. `ASC_KEY_P8` is the output of `base64 -i AuthKey_XXXX.p8`.
4. Start the workflow: **Actions > TestFlight > Run workflow**, or run `gh workflow run TestFlight`.
5. Add yourself under **TestFlight > Internal Testing**. Then install the app from the TestFlight app on the headset.

### With a Mac

1. Run `brew install xcodegen`, then run `xcodegen` in this folder.
2. Run `open Palmkeep.xcodeproj` and pick your team under **Signing & Capabilities**.
3. On the headset, turn on **Settings > Privacy & Security > Developer Mode**. Then pick it as the run destination and press Run.
4. Allow **hand tracking** and **world sensing**. Without them the game falls back to look-and-pinch.

What to try on the headset, and what you should see: [docs/device-checklist.md](docs/device-checklist.md).

## Code map

```
Palmkeep/
  App/        the app and its window: the two films, campaign, modes, deck, feats, settings, the city round it,
              Demo (DEBUG autopilot that plays and stages the screenshots)
  Arena/      ArenaView (RealityView, attachments, gestures), HUDView (scoreboard, tray, popups), BattlePanels (brief, pause, results)
  Tracking/   TrackingService (ARKit hands, planes, head pose), HandPose, RoomWalls
  Game/
    Battle, Cards, Campaign, Gauntlet, Siege, BossRush, Ball, Feats, Map, Settings    the rules and the numbers
    Combatant, EnemyAI                                                units and buildings at runtime, the Rogue AI
    GameController                                                    observed state, frame loop, popups
      +Board      finding a table, moving, resizing, floating, shaking
      +Battle     set-up, clock, stars, overtime, results, upgrades
      +Cards      the hand, the tray, drag to play, the robot of light
      +Combat     spawning, targeting, attacks, damage, spells, what a building does when it falls
      +Hands      the flick, robots in the air, ring-outs
      +Sling      the slingshot and its shockbots
      +Crawlers   the robots that climb on your hands
      +Ball       Scrap Ball: the field, the ball and your hands on it (+BallPlay: what the robots do)
      +Pits       the gap and the shaft
      +Boss +Foreman +Architect                                             the three bosses and their tricks
      +Bombs +Buzzsaw +Drops +DropPod +Events +Hack +Mods +Traffic          one file per feature
      +Room +Breach +Scrapyard +Snipers                                     your room in the fight
      +Forearm +Gloves                                                      the optional arm deck and gloves
      +LeanIn                                                               the board grows as your eyes come near it
      +City                                                                 a fight out on the rooftop in Neon City
      +HealthBars +Trophy +Tutorial +Lab
    Art, ArtClips, Models        the USDZ models, team colours, animation clips, everything built from them
    Slab, Depths, City, Tyrant   the board, what's below it, the city round the menu and the rooftop, and who stands over it
    Effects, Sprites             explosions, smoke, light, debris
    SoundBank, Profile, Math
  Resources/  Models (USDZ), Textures, Sounds, Fonts, Assets.xcassets
```

All gameplay runs in **board-local space**: +Z points at the player and y = 0 is the board's deck. The board is 0.48 × 0.72 m at 100% size.

## Art, sound and music

Every model is Palmkeep's own, built in Blender from code: robots, buildings, ships, arenas, the city, the props. So are the card art, the posters, the explosions and the two films. The scripts are in `tools/assets`, and `.claude/skills/palmkeep-art` says how to change or add something. Blender runs on GitHub's machines (`.github/workflows/blender.yml`).

The city round the menu is rendered from where you stand. What's far off is a picture all round you; the nearest towers, the cars and the roof you're on are models.

Robots carry their side's colour, set when they load: cyan for yours, red for theirs.

Sound effects come from `tools/make_sounds.py`, the bosses' music from `tools/make_boss_music.py`, and the films' sound from `tools/make_intro_sound.py` and `tools/make_ending_sound.py`: all original, made with the Python standard library. The rest of the music and the two typefaces are other people's: see [CREDITS.md](CREDITS.md).

## Tests

### Headless play-through (needs Docker)

`tools/headless/build.sh` compiles the **real** game code against small stand-ins for RealityKit, ARKit and UIKit, then plays it at 90 Hz with simulated hands.

```sh
tools/headless/build.sh                            # every check and the balance report
tools/headless/build.sh --typecheck-only           # type-check all app code, SwiftUI included
ONLY=sling,crawler tools/headless/build.sh         # just some of the checks
BALANCE_ONLY=1 RUNS=8 tools/headless/build.sh      # just the balance report
```

There are over 1,000 checks. They place, resize and float the board; play cards; flick, shoot and charge with a simulated hand; shake off crawlers; let breaches, snipers, pods and bosses happen; run the tutorial, the Gauntlet, Last Stand and Scrap Ball; and look for every model, clip, picture and sound the game asks for.

For balance, bots play every level through the same entry points as your hands. The checks fail if doing nothing ever wins, if a skilled player can't beat every level, or if a casual one doesn't find the late game harder.

The `Headless checks` workflow runs all of it on every push. By hand: `gh workflow run checks.yml --ref <branch> -f only=sling,crawler`.

### Real visionOS build in CI

`.github/workflows/visionos-build.yml` builds for the simulator and for the device (unsigned) on every push, using the newest Xcode on GitHub's macOS runners. Then it plays the DEBUG autopilot (`-demo`) in an Apple Vision Pro simulator and takes the App Store pictures (`-demo showcase`). The app file is the `ipa` artifact; pictures and logs are in `build-logs-and-screenshots`.

`.github/workflows/preview.yml` photographs just one part, which is quicker: `gh workflow run preview.yml --ref <branch> -f stage=fight` (or `menu`, `blasts`, `arenas`, `rooftop`).

### Frame budget

The demo prints `PALMKEEP_PERF` (the game update's cost and late frames) and `PALMKEEP_PROFILE` (the costliest sections, from `Profile.swift`) every 5 s; the CI log has them. The game avoids making assets in a fight: collision shapes, materials and meshes are cached, effects are pooled, and the brief builds every model the fight can bring and puts one of each in the scene (tiny, out of sight) so RealityKit has prepared it.

**What none of this covers:** how the flick, the slingshot and the crawlers *feel* on a headset, and the frame rate on a real Vision Pro. That needs a device; `Instruments` on level 12 in overtime is the test to run.

## Shipping

See [AppStore/README.md](AppStore/README.md).
