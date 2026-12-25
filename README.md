# Palmkeep

A tabletop robot war for Apple Vision Pro, in a neon cyberpunk style. Your real table becomes the battlefield, a hologram fitted edge to edge. Drag cards onto your half and your troops march down three lanes at the Rogue AI's turrets and core while its robots march at yours. Robots that reach your side get flicked off the table with your middle finger, or hit with a rock you pick out of your base and snap off your thumb.

![A battle on the table, in the Apple Vision Pro simulator](docs/battle.jpg)

Why it changed, and the full design: [docs/DESIGN.md](docs/DESIGN.md).

## How it plays

A battle takes 2 to 3 minutes.

1. **Put the board down.** Touch your table with a fingertip and hold it still: your edge of the board lands under your finger. Or look at a glowing table and pinch, or use "Put it in front of me".
2. **Size it.** Drag a glowing corner to resize the board and swing it around. Drag the bar on your edge to slide it. The brief also has − / + and turn buttons, and Settings has a size slider. The size is remembered.
3. **Fight.** Two turrets and a core a side. Energy fills at 1 every 2.2 s, up to 10.
   - **Drag a card** onto your half (the cyan zone). Troops beam in and march on the nearest enemy turret, then the core. Your 4 cards ride on your left forearm: raise it in front of you and they stand up above a cyberpunk gauntlet, with your energy under them; pinch one off with your right hand. Lower the arm and they fold into the gauntlet's wrist screen, whose four lights show which you can afford. Without hand tracking (or with Settings > Cards on your arm off) they sit on a tray past your edge of the board.
   - **Take a turret** and that lane's half of their side opens up for your deploys.
   - **Flick.** Rest your middle finger on your thumb next to an enemy robot, then snap it out. The nearest robot flies the way your finger went, as far as your snap is sharp and the robot is light: off the edge is a RING OUT (+1 energy), into its friends is a bowling strike, and a landing on the board still hurts. **Hold** the pose for 0.7 s first to charge it: a charged flick throws harder, breaks shields and stuns the robots where it lands. You have 2 charges, each recharging in 6 s. Heavy robots only stagger. From Chrome Heights on, some of their robots carry an energy shield that takes the first flick. Robots on the board are flick-only; without hand tracking, look at one and pinch instead.
   - **Throw a rock.** A bin beside your core holds three. Pinch one between thumb and index finger, line it up with a robot until brackets close on it, then snap your index finger off your thumb: the same move as the flick, charged the same way by holding it. Light robots break, heavy ones are hurt and stagger, and it goes where your fingers can't: after drones, a sniper on your shelf, a breach in your wall, or a supply crate with their robots beside it. A charged rock hits half again as hard, goes through shields and stuns whoever stands nearby. Let go gently and it slides back into the bin. A new one comes up every 8 s, and rocks don't use up flicks. If the bin is out of reach, look at it and pinch: a rock jumps to your fingers. Without hand tracking, look at the bin and tap: one goes at the robot nearest your core.
   - **Gloves.** Your tracked hands wear cyberpunk gloves: armour plates and neon along each finger, lights on the back of the hand for your flick charges, and fingertips that go gold when a flick is loaded and pulse magenta once it's charged (Settings turns them off).
4. **Stars.** One per turret, three for the core. Destroying the core wins at once. At 2:00, more stars wins. A tie goes to 1:00 of overtime with double energy, then to whoever has more base health left.
5. **Combos and supply drops.** Ring-outs within 4 s of each other chain: the second pays 2 energy, the third 3, and from the third on each gives a flick back. Every 30 s from 0:25 a supply crate drops on the midline: the first robot to reach it takes +3 energy for its side (the Rogue AI sends runners), and flicking one of theirs into it blows it up on top of them.
6. **Bonus goal.** Every level has one on top of winning: flick N robots off the table, bowl a strike, don't lose a turret, win before overtime, or win on a few cards. It shows live on the scoreboard and pays 120 scrap the first time; the level tile gets a gold seal.
7. **Grid events.** From level 3, about every 36 s from 0:40, the city's grid glitches for a few seconds and the scoreboard says so. **EMP burst**: every turret on the board, yours and theirs, goes offline for 6 s (cores don't): push. **Gravity glitch**: for 7 s flicks are free and throw 30% harder. **Laser sweep** (from the second district): a 2.5 s warning, then a laser wall crosses the board and burns every robot on the ground for 140, both sides', once each; drones fly over it. Time your deploys around it.
8. **Bomb carriers.** From the second district some of their light robots carry a bomb with a blinking red light (faster when it's about to go). Let one reach your turret and it blows up on it (220). Flick it and it blows up where it lands, among its own side: 150 to every robot of theirs in 6 cm, a **BOMB TOSS**.
9. **Boss fights.** Bosses stomp: a red ring grows under them for 1.3 s, then everything of yours on the ground inside it is hurt, knocked back and stunned. Flick the boss while the ring grows to cancel the stomp (**INTERRUPTED!**) and stun it. At half health a boss goes into **Overdrive**: faster, stomping more often, and from the second district it calls in escorts. The first boss stomps less often.
10. **Maps.** Each level has its own map with one rule, shown over the board as the fight starts. Neon Plaza (levels 1-4) is open. The Canal puts a coolant channel across the middle with a bridge on each outer lane: walkers go round by a bridge, and a robot knocked into the coolant is gone. Twin Shafts and Side Drops have holes with hazard-striped rims; Shutter Row (holes that swap) and The Grinder (a belt that reverses) are saved for the bosses. Anything that comes down in a hole or the coolant drops through: a ring-out without reaching the edge.

### The room joins the fight

The battle doesn't stay on the table. The game reads your room from ARKit: walls, floor, ceiling, and other surfaces such as a couch, a shelf or a side table. If ARKit hasn't found something (or you're in the simulator), it uses a stand-in at a typical distance. The Rogue AI pays energy for each of these attacks, just as it does for a card.

- **Wall breaches** (from level 2): a magenta hole cracks open in one of your real walls. After 2 s, robots come through in three waves: scrapper pairs leap across the room and, from level 3, a drone flies in. They land on the board edge nearest the wall. To seal it early, look at the breach and pinch, or touch it: that costs one flick. A rock seals it for free.
- **The floor is the scrapyard:** a robot you flick off the table falls all the way to your real floor and breaks apart there. If your real table is bigger than the board, a robot that comes down on the tabletop breaks there instead. From the second district a tough one sometimes survives (elites always do). It runs across the floor, climbs your real table's edge, and walks back to the board. Flick it again near the top, or look at it and pinch. A second fall always finishes it.
- **Sniper nests** (second district on): a gunbot sets up on your furniture. If ARKit found none, it stands on a hovering platform beside the board. A red laser shows which of your troops it's aiming at for about a second, then it fires. Flick it off its perch, look at it and pinch, or hit it with a rock.
- **Drop pods:** bosses come through your ceiling. A hatch glows overhead, a red target grows on the board, and the pod slams down. Your troops under it are hurt and knocked back. From the third district, ordinary pods also bring pairs of gunbots onto their half.
- **Palm lift** (from level 2): lay an open hand palm-up on your troops and hold it there for a moment. Up to four climb on. Carry them anywhere over the board, then tip your hand over to set them down; they also hop off on their own after 8 s. You get one lift, then it takes 40 s to recharge. The open-hand light on the tray shows when it's ready. It needs hand tracking.

**Room Lab** (the launcher, under the campaign): a sandbox for trying all of this on the headset. A panel beside the board has buttons for Breach, Sniper, Pod, Boss pod, Robots (three to flick) and Refill (energy, flicks, rocks and the lift), plus switches for the Rogue AI and for fallen robots climbing back. The clock never runs out and nothing is saved.

### Cards

| Card | Cost | What it does |
|---|---|---|
| Troopers | 3 | Three riflemen. Hit ground and air |
| Scrappers | 2 | Four fast, cheap brawlers |
| Hazmat | 4 | Flamethrower. Melts swarms |
| Drones | 3 | Two flying gunners. Only ranged units hit them |
| Crusher | 5 | Tank. Goes straight for buildings |
| Mech | 6 | Walking cannon with splash damage |
| Titan | 8 | Legendary. A fortress on legs |
| Turret | 4 | A gun turret for your half. Lasts 35 s |
| Orbital Strike | 4 | A beam from orbit, after a short warning. Knocks troops back |
| EMP | 3 | Stuns everything in range and zaps it |
| Hack | 4 | Takes over their biggest robot in range (not a boss) for 7 s, +1 s per card level. It turns round and fights for you; a hacked bomb carrier walks its bomb to their turret. Unlocked on level 9 |

Each card has five levels (+10% health and damage per level), bought with scrap won in battle.

### Campaign

There are 12 levels in three districts: Neon Docks, Chrome Heights and The Core. Each level has its own enemy deck and AI personality: balanced, rusher, turtler or swarmer. Levels 4, 8 and 12 bring a boss partway through. Stars open the next district. Wins unlock new cards: Drones, EMP, Crusher, Mech and Titan. The deck holds 5 to 8 cards.

![The launcher: campaign map](docs/launcher.jpg)

### Feats

Seventeen lifetime goals, in the launcher's Feats tab, count across the campaign and the Gauntlet: ring-outs (1, 50, 250), robots finished off with rocks (1, 50), strikes, bomb tosses, hacks, elite bounties, a 4-chain, supply drops, 25 wins, Gauntlet runs of 5 and 10 rounds, three stars everywhere, three boss stomps cancelled, and ten robots down the pits. Each pays scrap once, and the results panel says when one lands.

Level 1 teaches by showing. A ghost fingertip drags a card onto the board, then two robots walk in to be flicked, and one more to throw a rock at.

### Gauntlet

Beat level 4 and the endless **Gauntlet** opens under the campaign map. Each round is a battle against a random enemy deck and AI, a bit tougher than the last, with a boss every fourth round. From round two every round runs one **protocol**, never the same twice running:

| Protocol | What it does |
| --- | --- |
| Overcharge | Three flicks, recharging twice as fast |
| Zero-G | Flicks are free and hit harder all round |
| Bomb Rain | Half their robots carry bombs |
| Black Ice | Most of their robots spawn shielded |
| Grid Storm | A grid event every ten seconds or so |
| Overclock | Energy flows 60% faster, for both sides |

After each round you win, you draft one of three **augments**, and it stays for the rest of the run. Repeats stack. Spare Cell (+1 flick charge, up to three), Fast Charge (flicks recharge 30% faster), Iron Knuckles (flicks and rocks hit 60% harder), Bulwark (turrets and core +30%), Hot Start (+3 starting energy), Generator (+15% energy), Hardware (your robots +12% health and damage), Payload (spells +25%).

From round 3 some of their robots come **elite**: a gold ring and crest, 1.8× health and 1.3× damage. Flick one off the table for a 3-energy bounty (and 10 scrap at the end of the round).

One loss ends the run. The launcher keeps your best round count. **Daily** plays today's run: it's seeded by the date, so everyone gets the same rounds that day, and it keeps its own best for the day. A run's rounds come from a seed, so restarting a round deals the same one again.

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

Things to check on the device:
- The flick fires on a real snap, but not when you just move your hand. Its sensitivity (and the rock throw's) is in Settings.
- A rock comes out of the bin on the first pinch, stays between your fingertips, and the brackets land on the robot you meant.
- Labels are readable from your seat. They are SwiftUI attachments at about 1360 pt per metre, scaled with the board.
- The corner handles are easy to grab.
- The tray sits within reach.
- The board sits flat on the table.

## Code map

```
Palmkeep/
  App/        PalmkeepApp, ContentView (launcher: campaign map, deck, settings, how to play), Demo (DEBUG autopilot)
  Arena/      ArenaView (RealityView, attachments, tap and drag gestures), HUDView (scoreboard, tray, brief, results, popups)
  Tracking/   TrackingService (ARKit hands, planes, head pose), HandPose
  Game/
    Battle.swift                   phases, teams, palette, board layout, tuning numbers
    Cards.swift                    the ten cards: stats, costs, names, art
    Campaign.swift                 levels, AI profiles, saved progress
    Combatant.swift                units, buildings, turrets and cores at runtime; projectiles
    EnemyAI.swift                  the Rogue AI: defend, counter, push
    GameController.swift           observed state, frame loop, popups, attachment layout
    GameController+Board.swift     placing, moving, resizing and turning the board
    GameController+Battle.swift    level setup, clock, stars, overtime, results, upgrades
    GameController+Cards.swift     the hand, the tray, drag to deploy, ghost previews
    GameController+Combat.swift    spawning, targeting, attacks, damage, spells
    GameController+Hands.swift     the flick, airborne physics, ring-outs, input routing
    GameController+Rocks.swift     the rock throw: the bin, picking one up, aiming, its flight
    GameController+Tutorial.swift  level 1's guided start
    GameController+Room.swift      the room from ARKit (walls, floor, ceiling, perches) in board space, with stand-ins
    GameController+Breach.swift    wall breaches and robots crossing the room to the board
    GameController+Scrapyard.swift falls to the floor, survivors climbing back up the table
    GameController+Snipers.swift   sniper nests on your furniture
    GameController+DropPod.swift   drop pods through the ceiling (bosses arrive this way)
    GameController+Lift.swift      the palm lift
    GameController+Lab.swift       the Room Lab sandbox
    Art.swift, ArtClips.swift      USDZ loading, team tinting, skinned animation clips
    Models.swift                   every entity: authored models with primitive fallbacks
    Effects.swift                  explosions, beams, sparks, debris, trails
    SoundBank.swift, Settings.swift
  Resources/  Models (USDZ), Sounds (WAV), Assets.xcassets
```

All gameplay runs in **board-local space**: +Z points at the player and y = 0 is the table top. The board is 0.48 × 0.72 m at 100% size.

## Art, sound and music

The buildings are Palmkeep's own: both cores, each side's gun towers and the wreck they leave, the turret, the rock bin and its rocks, the armour on your arm, the supply crate, the hatch rims and both gunships are modelled in Blender by `tools/assets/own_models.py`, which also writes `tools/assets/palmkeep_models.blend` to open and edit by hand. The robots, the troops and the rest are hand-made CC0 models by Quaternius, Kenney and KayKit, converted for RealityKit by `tools/assets/import_kaykit.py`. See [CREDITS.md](CREDITS.md) and the project skill `.claude/skills/palmkeep-art`. Units are tinted per team at load time: cyan for yours, red for theirs. Sound effects come from `tools/make_sounds.py` (original, made with the Python standard library). The music is CC0 synthwave from OpenGameArt (Electric City by Tsorthan Grove, Cyber Runner by ansimuz), fetched and encoded by `tools/fetch_music.sh`.

## Tests

### Headless play-through (needs Docker)

`tools/headless/build.sh` compiles the **real** game code against small stand-ins for RealityKit, ARKit and UIKit, then plays it at 90 Hz with simulated hands.

```sh
tools/headless/build.sh                         # every check + balance report
tools/headless/build.sh --typecheck-only        # type-check all app code, SwiftUI included
BALANCE_ONLY=1 RUNS=8 BATTLE_LOG=1 tools/headless/build.sh
```

Pictures of the room features without a Mac: `SHOTS=1 SHOT_SET=room tools/headless/build.sh` stages a breach, a sniper, a boss pod, a climber and the palm lift, and `tools/screenshots/render_shot.py` renders them in Blender with the real models (`GLOW=2.2 SAMPLES=32 RES=1280x720 blender -b --python tools/screenshots/render_shot.py -- Palmkeep/Resources/Models tools/headless/out/shots tools/headless/out/screens`). It's a stand-in room and lighting, not the visionOS renderer.

The checks:
- **The board:** placement, corner resize and turn, the move bar, and touch-to-place.
- **Labels:** popups rise, expire, stack and stay capped.
- **Deploying:** drag to deploy, the zone and energy rules, push lanes opening.
- **Combat:** spells, the turret's lifetime, Crusher targeting.
- **The battle:** win, loss, overtime and the time-up decision.
- **The flick:** a simulated middle-finger snap, ring-out energy, landing damage, bowling, heavy stagger, charges and look-and-pinch.
- **Rocks:** picked out of the bin with a simulated pinch, held, lined up, charged, thrown, dropped back; what a hit does to light, heavy, shielded, flying and bomb-carrying robots, a sniper, a breach and a crate.
- **The room:** stand-in and scanned rooms, breaches opening, landing and sealing, falls to the floor and climbing back, a sniper aiming and being knocked off, a boss pod landing, and the palm lift picking up, carrying and setting down.
- **The rest:** the tutorial flow, the AI playing and defending, bosses, progress and upgrades, every model and clip, and every sound file.

Balance, 12 runs per level. The bots drag cards, flick and throw rocks through the same entry points as your hands:

| Player | Result |
|---|---|
| Does nothing | Loses every level |
| Casual: random cards every 2 to 4 s, now and then a flick or a rock | Wins 116 of 144: all of levels 1 to 3, about half to two thirds of the hardest (4, 7, 8 and 12) |
| Skilled: counters threats, saves up to push, flicks the leaders, throws a rock at what has come furthest | Wins 142 of 144 |

### Real visionOS build in CI

`.github/workflows/visionos-build.yml` runs on every push. It builds for the visionOS simulator and for the device (unsigned), using the newest Xcode on GitHub's macOS runners. Then it plays the DEBUG autopilot (`-demo`) in an Apple Vision Pro simulator and takes screenshots. With `-demo showcase` it also stages the App Store shots: brief, battle, flick, gloves, a rock in hand and thrown, orbital, supply drop, laser sweep, turret down, boss, victory, a Gauntlet brief and its augment draft. Everything is uploaded as the `build-logs-and-screenshots` artifact.

### Frame budget

The demo prints `PALMKEEP_PERF` (the game update's cost and late frames) and `PALMKEEP_PROFILE` (the costliest sections, from `Profile.swift`) every 5 s; the CI log has them. The game avoids making assets mid-battle: collision shapes, materials and meshes are cached, effect particles are pooled, and the brief builds every model the battle can spawn and puts one of each in the scene (shrunk, under the table) so RealityKit has prepared it. A card that spawns a squad still clones a skinned model per robot, 30–90 ms the first time on a CI runner. Measured December 2026:

| | Game update, average | Worst frame | Late frames |
|---|---|---|---|
| Headless, level 12 overtime, boss + 79 on the board | 0.26 ms | 1.2 ms | 0 |
| Simulator demo on a CI runner, before the asset fixes | 1.0–4.8 ms | 84 ms | 8–20% |
| Simulator demo on a CI runner, after | 0.6–2.2 ms | 15–60 ms | 0.2–10% (varies by runner) |

**What none of this covers:** how the flick and drags *feel* on a headset, and the frame rate on a real Vision Pro (render cost included). That needs a device; `Instruments` on level 12 in overtime is the test to run.

## Shipping

See [AppStore/README.md](AppStore/README.md).
