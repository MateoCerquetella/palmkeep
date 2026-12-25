# Palmkeep: App Store kit

Everything App Store Connect asks for, drafted. Fill in the parts marked **(you)**.

## Listing

**Name:** Palmkeep
**Subtitle (30 max):** Robot war on your real table
**Category:** Games › Strategy (secondary: Games › Action)
**Age rating:** 9+. Answer: infrequent/mild cartoon or fantasy violence, and "None" for everything else.
**Price:** (you)

**Promotional text (170 max):**
A neon robot war lands on your desk. Drag cards to deploy troops, take their turrets, and flick their robots off the table with one finger.

**Description:**

Your desk is the battlefield.

Palmkeep drops a glowing cyberpunk battlefield onto any real table. Two turrets and a core a side, three lanes, and a Rogue AI that wants your core.

DRAG TO DEPLOY: pull a card from the tray in front of you and drop it on your half. Troopers, scrappers, flamethrowers, drones, crushers, mechs and a legendary titan beam in and march.

FLICK THEM OFF: rest your middle finger on your thumb next to an enemy robot and snap. It flies. Off the edge pays energy; into its friends knocks them down like pins.

THROW ROCKS: pinch one out of the bin in your base, line it up, and snap it off your thumb with your index finger. It flies at the robot across the board, the drone above it, or the sniper on your shelf.

CALL IN STRIKES: an orbital beam that flattens a push, an EMP that freezes it.

THREE STARS: each turret is a star, the core is all three. Two minutes, then overtime at double energy.

- A 12-level campaign over three districts, with three bosses
- Flick combos and supply crates to fight over (or flick a robot into)
- Grid events mid-fight: EMP bursts, gravity glitches, laser sweeps
- Bomb-carrying robots to flick back into their own lines
- A bonus goal on every level: ring-outs, strikes, flawless defence, speed runs
- Eleven cards with five levels each (including a Hack that turns their robots against them), and a deck builder
- Four AI personalities: rushers, turtlers, swarmers and the balanced ones
- Resize, move and turn the board with its corner handles to fit any table
- Spatial sound, a synthwave soundtrack, and hand-made animated models
- Cyberpunk gloves over your own hands that show your flick charges
- No hand tracking? Look and pinch works too

Built for Apple Vision Pro. Uses hand tracking and table detection; nothing ever leaves your device.

**Keywords (100 max):**
tabletop,strategy,cards,robots,mixed reality,lanes,flick,spatial,cyberpunk,towers,battle,arcade

**Support URL:** (you): a simple page or a GitHub repo issues page
**Marketing URL:** (you, optional)
**Copyright:** © 2026 (you)

## App Privacy ("nutrition label")

- **Data collection:** *Data Not Collected.*
- Hand and world data are processed on device by ARKit, and the game keeps only joint positions for the current frame.
- Settings and personal bests are stored locally in UserDefaults, which is declared in `Palmkeep/Resources/PrivacyInfo.xcprivacy` with reason CA92.1.
- No tracking, no third-party SDKs, no network calls.

**Export compliance:** `ITSAppUsesNonExemptEncryption = NO` is already in Info.plist, so uploads skip the encryption question.

## App Review notes (paste into "Notes")

> Palmkeep is a mixed-reality game. Please run it in a room with a table.
> 1. Tap Play and allow Hand Tracking and World Sensing.
> 2. Touch the table with a fingertip and hold, or look at it until it glows and pinch (or tap "Put it in front of me").
> 3. Tap FIGHT. Level 1 shows what to do: drag a card from the tray onto the cyan zone, then flick the two robots that walk in (middle finger on thumb, snap it out), then pinch a rock from the bin beside your core and snap it at one (index finger off the thumb).
> The game also works without hand-tracking permission: look at a robot and pinch to flick it; look at a card and pinch, then at the board and pinch, to deploy; look at the rock bin and pinch to throw one.

## Screenshots and preview

CI stages about thirty 3840 × 2160 shots in the Apple Vision Pro simulator on every push with `-demo showcase`: the launcher's campaign, deck, feats and settings tabs, then brief, battle, flick, gloves, a rock pinched and thrown, the cards on your arm, orbital, supply drop, laser sweep, hover traffic, a sniper, a climber, the other board looks, buzzsaw, the maps, turret down, boss, victory, a Gauntlet brief and its augment draft, Last Stand, Neon City, and a second battle. They are in the run's `build-logs-and-screenshots` artifact under `shots/appstore/`. `AppStore/screenshots/` holds a set from December 2026, as JPEG. The simulator has no hands, so a capture from the device is better for the flick.

On device: **Settings › Developer › Capture**. In Xcode: **Debug › Capture visionOS Screenshot**.

## Submission checklist

- [ ] Signing: team set, bundle ID registered (`dev.palmkeep.app`, or your own)
- [ ] `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` (currently 1.0.0 / 1)
- [ ] Played start to finish on a Vision Pro in at least two rooms (lighting, table sizes)
- [ ] Flick threshold tuned on device (`Tuning.flickSpeed`, plus the Flick sensitivity slider)
- [ ] Hand tracking and world sensing denial paths tried: the game must stay playable
- [ ] Pause works: take the headset off mid-battle, put it back on, resume
- [ ] Instruments: steady frame rate in overtime on level 12 with the boss on screen
- [ ] Icon looks right in the Home View (three parallax layers)
- [ ] Screenshots captured (above), optional app preview video
- [ ] Privacy answers entered (Data Not Collected)
- [ ] Archive in Xcode (**Product › Archive**), validate, upload, and submit with the review notes above
