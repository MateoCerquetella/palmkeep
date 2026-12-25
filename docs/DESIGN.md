# Palmkeep 2: design reset

This is the discussion we didn't get to have in person, written down so you can argue with it.

## What was wrong

| Complaint | Root cause |
|---|---|
| "The gameplay is boring" | It was a wave-survival tower defense with no opponent and no decisions that mattered from second to second. You built during a pause, then swatted things. Twelve gestures (slam, ward, longbow, gauntlet, javelins, claws, turning, commanding...) were bolted on, so none of them was deep, and every new one was harder to discover. |
| "The text is super bad" | Every label was an extruded `MeshResource.generateText` in the system font, unlit, with a fake offset shadow. It's jaggy, flat and unreadable over a real room. The HUD was a glass panel full of instruction paragraphs. |
| "I cannot resize the table" | The only resize was a two-handed three-finger pinch grip that you'd never discover. A slider was buried in the launcher. |
| "Not AAA" | No opponent, no meta-progression, no moment-to-moment spectacle, and walls of text instead of feedback. |

## The reference: Gears & Goo (Resolution Games, Vision Pro)

A tabletop real-time strategy game: you send waves of troops down lanes against an enemy base,
man turrets, place spells, and work through a campaign that pays out stars and upgrades. Reviews
praise three things: it's simple to read, the boards are lively and animated, and the controls
feel native to Vision Pro (look and pinch, nothing to learn).

## The new game in one line

**A Clash-style lane battle on your desk, with one tactile superpower: flick enemy robots off
the table with a snap of your finger.**

You (the Palm Guard: troopers and mechs) and the Rogue AI (robots) each have a base at your end
of the board, with two turrets guarding the side lanes and a core in the middle. Energy fills
over time. You drag unit cards from your hand onto your half of the board. Units march down their
lane and fight on their own. The AI does the same. Destroy their core to win; each turret you
take is a star.

Why this is better:
- **An opponent.** Every second is a decision: when to spend, which lane, what counters what.
- **The flick stays the star.** It's the one thing you do with your bare hand, it's instantly
  readable, and it's deep: flick a robot into its friends (bowling), off the edge (instant kill),
  or away from your turret at the last second. It has three charges, so it's a resource, not spam.
- **Native controls.** Cards are dragged with the system pinch-and-drag (direct touch or look
  and pinch), the same way you move windows. No custom pinch heuristics to fight.

## Core loop (2 to 3 minutes a battle)

1. **Battle.** Energy (0 to 10) refills at 1 per 2.2 s. Four cards in hand, the next one
   previewed. Play a card: drag it over your half (spells go anywhere), and a glowing ring shows
   where it lands, then let go. The unit beams in.
2. **Overtime.** At 2:00 the clock hits overtime: 2x energy, faster music, 60 s. If nobody's
   core falls, the side with more structures standing wins, then the side with more core HP.
3. **Results.** Stars (1 per enemy turret destroyed plus 1 for the core; a core kill gives all
   3), scrap to spend on upgrades, and new cards unlocked.

## Cards

| Card | Cost | Role |
|---|---|---|
| Troopers (3 SWAT) | 3 | Ranged squad, all-rounder |
| Scrappers (4 hacked bots) | 2 | Fast, cheap swarm; a distraction |
| Hazmat | 4 | Short-range flamer, splash; shreds swarms |
| Crusher (hacked) | 5 | Tank that only targets buildings |
| Drone | 3 | Flying gunner: only ranged units and turrets can hit it |
| Driller | 4 | Tunnels under everything and surfaces at a turret |
| Titan (hacked Overlord) | 8 | Legendary walking fortress |
| Turret | 4 | Building in your half, 35 s lifetime |
| Orbital Strike | 4 | Area damage after a short warning |
| EMP | 3 | Stuns everything in a radius for 2.5 s |

The AI uses the robot versions (red), plus boss levels with the Overlord.

**Counters, in a sentence each:** swarms beat single tanks; splash beats swarms; ranged beats
drones; buildings and flicks beat Crushers; EMP buys time against anything.

## Campaign and meta

- 12 levels in 3 districts (Neon Docks, Chrome Heights, The Core). Each has its own enemy deck,
  AI personality (rusher, turtler, swarmer, boss) and modifiers.
- Each first clear unlocks a card. Your deck is the 8 cards you choose. Stars gate the next
  district.
- Scrap (earned per battle) buys card levels 1 to 5 (+10% health and damage per level).

## Hands

- **Flick** (the signature): hold your middle finger against your thumb next to an enemy robot,
  then snap it out. Off the table kills it; a hard landing or a collision hurts it; heavy units
  only stagger. Three charges, 4 s each to refill. Without hand tracking: look at a robot and pinch.
- **Rocks** (the flick's sibling): pinch one out of the bin in your base with thumb and index finger,
  line it up with something, and snap your index finger off your thumb. The snap is the flick's (same
  code, same charge, same sensitivity), so there's one move to learn. The flick is for what has reached
  you; a rock is for what hasn't. It kills by hitting rather than by throwing off the table, and you
  have to go back to your base for it: three in the bin, a new one every 8 s.
- **Cards**: the system drag (pinch and move), direct or indirect.
- **Board**: drag the glowing corner handles to resize and turn it; drag the bar along the near
  edge to move it. Size presets live in the pause menu.

That's the whole control scheme. Everything else is gone.

## Feel ("AAA" in practice)

- **Text:** real SwiftUI text in RealityKit attachments: crisp, rounded heavy type with a glow.
  Short words ("+1 STAR", "TURRET DOWN", "2x ENERGY") instead of sentences. Damage numbers only
  for big hits.
- **HUD:** a scoreboard above the enemy base (clock, stars, both cores' health) and an energy
  bar along your card tray. No paragraphs. The tutorial shows you instead of telling you: a ghost
  hand demonstrates the drag and the flick.
- **Spectacle:** teleport beams on deploy, tracers and muzzle flashes, robots breaking into
  debris, turrets collapsing in a fireball, an orbital beam, an EMP shockwave, a moment of
  slow-motion when a structure falls, star bursts flying to the scoreboard.
- **Audio:** layered synth effects and three music states (menu, battle, overtime).

## Out of scope (honest)

- Multiplayer/SharePlay, Game Center: later.
- On-device tuning: gesture thresholds and balance are tested headless by bots, not by hands.
