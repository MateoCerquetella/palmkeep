# Palmkeep: the design

## In one line

A lane battle on your real table, where your cards fight for you and your hands deal with whatever gets through.

## What it takes from others

- **Clash Royale**: cards, energy, three lanes, two towers and a core, two minutes and overtime. One bright
  button per screen, everything one step away.
- **Gears & Goo** (Resolution Games, Vision Pro): a board you can lift off the table and tilt toward you, a clear
  marker where a unit will land, one new idea per map, a sandbox to play in.
- What neither has is your hands on the board and your room in the fight. That's what Palmkeep is for.

## Your hands

Four moves, each with its own job:

| Move | How | For | Limit |
|---|---|---|---|
| Flick | Middle finger off your thumb | What has reached you | 2, each back after 6 s |
| Slingshot | Thumb and index finger: pinch, pull, let go | What hasn't, and what's in your room | 3 shockbots a fight, no more |
| Slam | Your fist on the table | When it's all too much | Eight blows of your hands charge one |
| Cards | Pinch and drag | Everything else | Energy |

Two cards are there to set up a flick, and the Rogue AI hasn't got them: the **Bumper** is a pinball bumper to flick robots into, and
the **Magnet** piles them up for you.

And one thing done to your hands: **crawlers** jump on a hand and jam it until you shake them off. It's the only enemy
that attacks you and not your base, so it stays rare: at most three on a hand, ten seconds each, never in the first
two missions.

Rules that came out of playing it on a headset:

- Board robots are flicked, never pinched. A pinch on them does nothing.
- Nothing hangs from your hands unless you ask for it: cards on the arm and gloves are options, both off.
- No gesture belongs to one hand. Either one flicks, shoots and holds the cards.
- A hand that's lost from view lets things down gently. It never fires them.
- Crawlers go for your hands and for nothing else, and only you can stop them. When they bit the base as well, they
  were just one more robot; when your guns could shoot them, one in twelve got as far as a hand.
- What you reach for holds still. The cards on your arm don't follow every tremble of it.
- You can lean in as close as you like. visionOS fades whatever comes near your eyes, so near them the board grows
  instead.
- An enemy ability you can't answer with your hands doesn't belong here. The laser sweep was one, so it's gone.

## The board

- It finds your table by itself. After that every handle follows your fingers one to one.
- One arena per district, one rule per arena, and you can see the rule: open sides, a gap with two bridges, a hole
  in the middle.
- Nothing stands round the board: no signs, no props, no outlines nobody can explain.

## A fight

1. Energy runs from 0 to 10, 1 per 2.2 s. Four cards in hand, the next one shown.
2. At 2:00 more stars wins. A tie goes to a minute of overtime with double energy.
3. A star per tower, all three for the core. Scrap for upgrades, a new card for a first win.

**Counters, one line each:** swarms beat single tanks; splash beats swarms; ranged beats drones; buildings and
flicks beat Crushers; EMP buys time against anything.

What the Rogue AI can do grows with the campaign: breaches at mission 2; crawlers and grid events at 3; a boss at 4;
snipers, bombs, shields, climbers and hover traffic at 5; drop pods at 9.

## Scrap Ball

Table football with your finger: the move you already know, on something that's round. The ball costs nothing, so you never wait for it;
their players and your hand in goal cost a charge, so you choose. Two minutes or five goals, and level means a golden goal without
keepers. Keepers run on a rail, as on a real table: you can see where they'll be. Each of the five sides has one thing the matter with
it, and says so before the match.

## Boss Rush

For whoever has learned the three warlords' tricks: all of them in a row, against the clock. They take and deal more than in the
campaign, so your towers can't win it while you watch. It's the same every time, with no storms and nothing out of your walls, so a
better time is yours and not luck's.

## How it should feel

- **Weight.** A hit is a flash, then fire, then smoke, with light on the deck and a shake of a few millimetres that
  dies out in a quarter of a second. Picture and sound start on the same frame.
- **Answers.** Everything you can take hold of tells you before you do: the shockbot wakes, turns its
  eye to your fingers and chirps, a card lifts, a handle lights up.
- **Words.** Short, and only when something happened: OFF THE BOARD, TOWER DOWN, INTERRUPTED. Real text, never under
  12 pt, never colour alone. What's about one robot stands by it; big news stands over the scoreboard, never over the fight.
- **Colours.** Blue is yours and red is theirs, always. Gold is for what your hands do and what you win. Yellow and black is
  nobody's: keep off. A ring on the floor means a blow is about to land there, and nothing else.
- **Sound.** A synth voice for everything on the board (each robot says something as it lands, flies or falls, never
  quite the same twice), three states of music: menu, battle, overtime.
- **Comfort.** The room only dims. It never disappears unless you ask for the city, and there the rooftop stands still round you:
  only the traffic far off moves. Nothing you need is above your eyes or behind you.

## Out of scope for the first version

- Playing against other people, Game Center.
- Settings for every number. Three difficulties, and a slider for how strong a snap has to be.
