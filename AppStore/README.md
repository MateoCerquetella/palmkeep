# Palmkeep: App Store kit

Everything App Store Connect asks for, drafted. Fill in the parts marked **(you)**.

## Listing

**Name (30 max):** Palmkeep
**Subtitle (30 max):** Robot war on your real table
**Category:** Games › Strategy (secondary: Games › Action)
**Age rating:** 9+. Answer: infrequent/mild cartoon or fantasy violence, and "None" for everything else.
**Price:** (you)

**Promotional text (170 max):**
Robots march across your table. Flick them off with your fingers, shoot them with a slingshot, and shake them off when they jump on your hand.

**Description:**

Your table is the battlefield.

Palmkeep puts a neon arena on any real table: two towers and a core a side, three lanes, and a Rogue AI that wants yours. Play cards to send your robots at it. Handle the ones that get through yourself.

FLICK THEM OFF. Middle finger on your thumb, next to a robot. Snap. It flies off the table and breaks on your real floor, or bowls over its friends on the way.

TAKE THE SLINGSHOT. Three shockbots a fight, small, round and furious. Pinch one, pull it back, let go: lightning jumps to everyone near.

HIT THE TABLE. Charge your fist, then bring it down next to the board: every robot of theirs goes up in the air, and the next flick is yours.

PLAY SCRAP BALL. Two goals, and the ball's a robot too. Flick it past their keeper, and put your own hand in the way of their shots.

MIND YOUR HANDS. Crawlers climb over the edge and jump on you. The hand they're on can't do a thing until you shake them off.

YOUR ROOM IS IN IT. Portals burn open in your walls, snipers set up on your furniture, and bosses come through your ceiling.

- 12 missions over three arenas: a cargo deck, a rooftop with a drop to the city below, and a reactor with a hole in the middle
- 15 cards with five levels each, and a deck to build from them
- Three bosses: one throws your robots, one builds turrets, one brings a hammer. A flick in time stops them
- Scrap Ball: five sides to beat, and the last one has the Overlord in goal
- Boss Rush: all three bosses in a row, against the clock
- Gauntlet, a Daily Run that's the same for everyone, and Last Stand: eight waves through one gate
- Room Lab, to bring in whatever you like and practice on it
- A board that fits itself to your table, floats above it, or stands on a rooftop out in Neon City
- Every robot, building and arena modelled for this game
- Works without hand tracking too: look and pinch

Made for Apple Vision Pro. No account, no ads, and nothing leaves your device.

**Keywords (100 max):**
tabletop,cards,mixed reality,lanes,flick,slingshot,spatial,cyberpunk,towers,battle,arcade,hands,mech

**What's new (first version):** leave empty.

**Privacy policy URL (required) and support URL (required):** the pages are written, `docs/privacy.md` and `docs/support.md`. **(you)** Put them online: on GitHub, Settings › Pages › Deploy from a branch › `/docs`. Then they are `https://<your GitHub name>.github.io/palmkeep/privacy` and `/support`.
**Marketing URL:** (you, optional)
**Copyright:** © 2026 (you)

## App Privacy

- **Data collection:** *Data Not Collected.* The groups visionOS adds, **Surroundings** and **Body**, are about data that leaves the device. Here none does.
- Hands, walls and tables are read on the device by ARKit. The game keeps only the current frame's joints and the current room's surfaces, and saves none of it.
- Settings and progress are stored in UserDefaults, declared in `Palmkeep/Resources/PrivacyInfo.xcprivacy` with reason CA92.1.
- No tracking, no third-party SDKs, no network calls.

**Export compliance:** `ITSAppUsesNonExemptEncryption = NO` is already in Info.plist, so uploads skip the encryption question.

## App motion information

App Store Connect asks whether a visionOS app has motion that can make people uncomfortable. The player never moves and the room stays where it is: the game is an object on a table. Two things move round them: the city's hover cars and its train behind the menu, which can be turned off (Settings › City behind the menu), and robots that cross the room. Fights can move out into that city (a switch on each mission's brief, off by default): the rooftop stands still round the player and the board stays on their table. Answer **no**, and check it once on a headset.

## Accessibility labels

App Store Connect asks which accessibility features the app supports. Answering is voluntary for now. What's true today:

- **Reduced Motion:** yes. With Reduce Motion on in the headset's settings the title picture replaces the opening film, the board doesn't shake, portals don't swirl, the robot in the deck doesn't turn round, and nothing drifts or drives past behind the menus.
- **Dark Interface:** yes, the game is always dark.
- **Sufficient Contrast:** yes. Apple asks for 4.5 to 1; the dimmest text measures 7.7 to 1.
- **VoiceOver, Voice Control, Larger Text, Differentiate Without Color Alone:** no. The menus are labelled for VoiceOver, but a fight can't be played without seeing it, and the two sides differ mostly by colour (yours are white and blue, theirs dark and red).
- **Captions, Audio Descriptions:** nothing in the game is spoken.

## App Review notes (paste into "Notes")

> Palmkeep is a mixed-reality game. Please run it in a room with a table.
> 1. Tap PLAY on the first mission and allow Hand Tracking and World Sensing.
> 2. Look at the table: the board lands on it by itself. With no table it appears in front of you after a moment. Drag a corner to resize it.
> 3. Tap FIGHT. The first mission shows what to do: drag a card from the tray onto your half, flick the two robots that walk in (middle finger on the thumb, snap it out), then pull back the slingshot on your core with thumb and index finger and let go.
> 4. To see the rest quickly, open Modes › Room Lab. Its buttons bring in crawlers, a wall breach, a sniper, a drop pod and a boss.
> The game also works without the hand-tracking permission: look at a robot and pinch to flick it, look at a card and pinch, then at the board and pinch, to play it, and look at the slingshot and pinch to shoot.

## Screenshots and preview

Apple takes 1 to 10 screenshots at 3840 × 2160, and one optional preview video. The ten in `AppStore/screenshots/` are straight from the Apple Vision Pro simulator, numbered in the order to upload them.

To take them again, run the `Preview` workflow (`gh workflow run preview.yml -f stage=…`) and get `shots/` from its artifact: `closeups` for 1, 2, 4, 5 and 7, `rooftop` for 3 and 9, `bosses` for 6, `hands` for 8, `city` for 10.

The simulator has no hands, so those in the pictures are posed by the demo. Your own look better: press the Digital Crown and the top button together. Apple wants a real, tidy room behind the app.

### The preview video **(you)**

It has to be recorded on a headset (Apple: "footage captured on device"), so nobody else can make this one. 15 to 30 seconds, 3840 × 2160, no more than 30 frames a second, up to 500 MB.

1. **Settings › General › Captures & Recordings › High Quality**, and turn it on.
2. Start a fight, open Control Center and tap **Record My View**. Keep your head still, the board in the middle, and each take short.
3. Cut these together, straight cuts, one of the game's own tracks under them all (each is CC0 or ours: `CREDITS.md`).

| Seconds | What |
| --- | --- |
| 0-3 | Your empty table, and the board landing on it |
| 3-7 | A card dragged out of the tray, and its robots marching into theirs on the bridge |
| 7-10 | A flick, from the side: the robot goes off the board and onto your floor |
| 10-14 | The slingshot drawn back, let go, and the lightning jumping between them |
| 14-17 | Crawlers climbing over the edge onto your hand, and you shaking them off |
| 17-21 | A boss through the ceiling (mission 4 is the Foreman, who throws your robots) |
| 21-26 | The rooftop in Neon City, and their core going up |
| 26-28 | The title |

The poster frame is the third shot: a finger and a robot in the air says it all.

## Submission checklist

- [ ] Signing: team set, bundle ID registered (`dev.palmkeep.app`, or your own)
- [ ] `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml` (currently 1.0.0 / 1)
- [ ] Built with the visionOS 26 SDK or newer (CI already does)
- [ ] Played start to finish on a Vision Pro in at least two rooms (lighting, table sizes)
- [ ] The flick, the slingshot and shaking off a crawler feel right on a real hand (Settings › Flick and slingshot)
- [ ] Hand tracking and world sensing refused: the game must stay playable
- [ ] Pause works: take the headset off in a fight, put it back on, resume
- [ ] Instruments: steady frame rate in overtime on level 12 with the boss on screen
- [ ] Icon looks right in the Home View (its layers float apart as you look at it)
- [ ] Ten screenshots uploaded (`AppStore/screenshots/`), and the preview video if you made one (above)
- [ ] The privacy policy and support pages are online (above)
- [ ] Privacy and motion answers entered (above)
- [ ] Uploaded: `gh workflow run TestFlight` once the Apple secrets are set (see the README), or Xcode **Product › Archive**
- [ ] Submitted with the review notes above
