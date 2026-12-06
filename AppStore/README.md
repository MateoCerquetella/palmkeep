# Palmkeep: App Store kit

Everything App Store Connect asks for, drafted. Fill in the parts marked **(you)**.

## Listing

**Name:** Palmkeep
**Subtitle (30 max):** Defend your table with your hands
**Category:** Games › Action (secondary: Games › Strategy)
**Age rating:** 9+. Answer: infrequent/mild cartoon or fantasy violence, and "None" for everything else.
**Price:** (you)

**Promotional text (170 max):**
The Warlord is marching on your kitchen table. Pinch, fling, smash and ward off tiny raiders with your bare hands, in your own room.

**Description:**

Your table is the battlefield.

Palmkeep turns any real table into a tiny storybook kingdom. An army of skeletons claws its way out of burrows, diggers tunnel under your walls, kite riders glide in from your actual walls, and they're all after your keep. Your weapons are your own two hands.

PINCH AND FLING: grab a raider between thumb and finger and hurl it off the board. Hard landings hurt. Bowling it into its friends hurts more.

STONE FIST: make a fist and slam the table. The shockwave crushes everything nearby and sends the survivors flying.

LONGBOW: pinch both hands together, pull one back and aim along the glowing arc. Let go and the arrow skewers everything in its path, kites included.

TURN THEM: cup a raider between your palms and hold. It switches sides and fights its own horde. A ring on the back of your hand shows your powers charging and swaps bare hands for javelins.

WARD: touch your thumbs and index fingers into a triangle over the board and hold. Everything inside the glowing circle is banished.

BUILD BETWEEN WAVES: palisades to block lanes, archer towers that turn and shoot, warden knights with swords, and bramble patches that snag raiders (throw one in for extra pain). Pinch a defense to rank it up. Mend the keep when it gets rough.

FACE THE WARLORD: too mighty to lift, it roars and rallies its horde as it marches. Crush it, shoot it, or burn it down with Wards.

- Five campaign waves, then endless mode for high scores
- Kill chains: DOUBLE, TRIPLE, MAYHEM, ROUT
- Three difficulties, from Squire to Warlord
- Spatial sound, an original score, and a hand-made diorama world with animated characters (models by Kay Lousberg, CC0)
- Plays on any table. No table? Place the board in front of you.

Built for Apple Vision Pro. Uses hand tracking and table detection; nothing ever leaves your device.

**Keywords (100 max):**
tabletop,tower defense,mixed reality,hands,castle,strategy,fling,spatial,arcade,keep,raiders,siege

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
> 1. Tap "Enter the table" and allow Hand Tracking and World Sensing.
> 2. Look at a table until it glows and pinch to place the board (or tap "No table? Place it in front of me").
> 3. Training shows the three gestures: pinch-and-fling a raider, slam a fist on the board, and make a thumb/index triangle to cast a Ward. "Skip training" is available.
> 4. Choose "Squire" difficulty in the launcher window for a quick run through all five waves.
> The game also works without hand-tracking permission: look at a raider and pinch to flick it; look at the board and pinch to slam.

## Screenshots and preview

**Ready to upload:** `AppStore/screenshots/` holds six 3840 × 2160 captures from the Apple Vision Pro simulator: build phase, battle, Stone Fist, Ward, Warlord and victory. CI stages them on every push with `-demo showcase` (a DEBUG autopilot that freezes each moment). Fresh copies are in the run's `build-logs-and-screenshots` artifact under `shots/appstore/`. The simulator has no hands, so none of them show a hand mid-fling. Captures from the device are better for that one.


visionOS screenshots are 3840 × 2160 and must be captured on the device or in the simulator. More shots worth taking on the device:
1. A wave in full swing: raiders on the paths, a tower firing, your hand mid-fling.
2. The Stone Fist shockwave hitting a crowd.
3. The Ward circle filling between your hands.
4. The Warlord at the keep, with its health bar, rallying gnawlings.
5. The build phase with the shop panel and the board on a real table.

On device: **Settings › Developer › Capture** or Reality Composer Pro's capture. In Xcode: **Debug › Capture visionOS Screenshot**.

`docs/hero.png` is a rendered key art image for a website or press kit. It is not an App Store screenshot.

## Submission checklist

- [ ] Signing: team set, bundle ID registered (`dev.palmkeep.app`, or your own)
- [ ] `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` (currently 1.0.0 / 1)
- [ ] Played start to finish on a Vision Pro in at least two rooms (lighting, table sizes)
- [ ] Gesture thresholds tuned on device (see README › Tuning knobs)
- [ ] Hand tracking and world sensing denial paths tried: the game must stay playable
- [ ] Pause works: take the headset off mid-wave, put it back on, resume
- [ ] Instruments: steady frame rate with a full wave 5 plus the Warlord on screen
- [ ] Icon looks right in the Home View (three parallax layers)
- [ ] Screenshots captured (above), optional app preview video
- [ ] Privacy answers entered (Data Not Collected)
- [ ] Archive in Xcode (**Product › Archive**), validate, upload, and submit with the review notes above
