#!/usr/bin/env python3
"""The closing film's sound: a tyrant that won't fall, a poke, a switch as tall as a house and a city coming on, the sun, a fist
the size of a bolt; and the music under the credits.

The music is the bosses' tune (make_boss_music.py): the same notes in D major, half as fast, over a bass that walks down the
stairs. A credit is two bars of it. Both the fist and the last bar land on the opening film's last three chords.

    python3 tools/make_ending_sound.py <film.mp4>        # writes Palmkeep/Resources/Film/ending.mp4: the film with its sound
    python3 tools/make_ending_sound.py --wav <out.wav>   # only the sound
    python3 tools/make_ending_sound.py --song <out.wav>  # only the music under the credits
"""
import math
import subprocess
import sys
import tempfile
from functools import lru_cache
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import make_boss_music as band_kit  # noqa: E402
import make_sounds as game  # noqa: E402
from make_boss_music import bass, blip, choir, hat, horn, kick, snare, wide  # noqa: E402
from make_intro_sound import Mix, brass, lamp_on, servo, sung, write  # noqa: E402
from make_sounds import R, arcing, bell, blast, burst, debris, metal, say, stab, sweep_noise, thump, tick  # noqa: E402
from synth import (RATE, band, drive, fm, hz, mix, modal, mul, n, noise, norm, osc, perc, place, seg, slow_random,  # noqa: E402
                   supersaw, svf, vibrato)

OUT = Path(__file__).resolve().parent.parent / "Palmkeep" / "Resources" / "Film" / "ending.mp4"
FPS, FRAMES = 24, 288
FILM = FRAMES / FPS                           # EndingScreen.film
CARD, CARDS = 4.5, 8                          # EndingScreen.each, and how many there are

# The frame you first see each of them on (render_ending.py's beats.json).
BEATS = {
    "flicker": [3, 5], "out": 7, "sags": 10, "half": 12, "sways": [17, 21], "reaches_in": 33, "notices": 40, "poke": 45, "tips": 47, "slams": 53, "black": 59,
    "grabs": 70, "pulls": 73, "hangs": 78, "throws": 84, "lands": 86, "hat": 89, "letsgo": 89, "turns_away": 90, "claw_down": 94, "looks_down": 96, "looks_up": 98,
    "coughs": [74, 80, 81, 82, 84, 95, 118, 120], "blocks": [101, 103, 104, 107, 108, 108, 110, 110, 111, 113, 113, 115, 115, 115, 116, 120], "startled": 102,
    "turns_back": 118, "all_on": 124,
    "steps": [142, 144, 146, 148, 150, 151, 154, 157, 159, 162, 164], "climbs": 152, "rises": 161, "settles": 166, "sinks": 169, "head_up": 178, "scrapper_looks": [168, 184],
    "turns": 213, "looks": [212, 219, 224, 228, 244, 250, 259], "looks_end": [216, 222, 227, 233, 248, 253, 262], "scrapper_turns": 220, "finger": 227, "hop": 227,
    "hop_lands": [230, 233], "stops": 240, "fist": 250, "bump": 257, "eyes": 261, "leg": 262,
}


def at(frame):
    return (frame - 1) / FPS


# ----------------------------------------------------------------------------- the film

def tok():
    """A steel fingertip, very gently."""
    return norm(mix((modal([(690, 1.0, 0.060), (1385, 0.45, 0.035), (2310, 0.25, 0.018), (3900, 0.12, 0.008)], 0.5), 1.0), (thump(210, 92, 0.2, glide=0.02, decay=0.035, click=0.35), 0.8)))


def grunt(notes, dur, open_to=900):
    """A voice out of a chest you could park in."""
    f = vibrato(seg(notes, dur, "exp"), dur, rate=27, depth=0.012)
    src = mix((osc(f, dur, "saw"), 1.0), (osc([v * 1.006 for v in f], dur, "square", 0.3), 0.6))
    x = mix((svf(src, 300, 4.0, "bp"), 1.0), (svf(src, seg([(0, 520), (dur * 0.5, open_to), (dur, 480)], dur, "exp"), 5.0, "bp"), 0.8), (svf(src, 140, 0.8), 0.6))
    return norm(mul(drive(norm(x), 1.6), seg([(0, 0), (0.03, 1), (dur * 0.7, 0.8), (dur, 0)], dur)))


def creak(f0, f1, dur, rough=19):
    """Steel leaning on steel: it sticks, it slips."""
    f = vibrato(seg([(0, f0), (dur, f1)], dur, "exp"), dur, rate=rough, depth=0.05)
    x = mix((svf(osc(f, dur, "saw"), 950, 3.0, "bp"), 1.0), (svf(fm(f, 1.41, 2.6, dur), 620, 1.2), 0.7))
    return norm(mul(x, seg([(0, 0), (dur * 0.3, 1), (dur * 0.8, 0.7), (dur, 0)], dur)))


def lower(x, semitones):
    """The same thing, bigger."""
    k = 2 ** (-semitones / 12)
    return [x[int(i * k)] * (1 - i * k % 1) + x[min(len(x) - 1, int(i * k) + 1)] * (i * k % 1) for i in range(int((len(x) - 1) / k))]


def cough():
    """A puff out of a cold exhaust."""
    return norm(mix((thump(120, 60, 0.12, glide=0.02, decay=0.03, click=0.1), 1.0), (mul(svf(noise(0.16, R), 780, 1.0, "bp"), perc(0.16, 0.006, 0.04)), 0.9)))


def film():
    m, b = Mix(FILM + 3), BEATS

    # 1. It's beaten, and it won't lie down. Its dread goes out with its lights, and comes back at half.
    out, half, poke, gone = at(b["out"]), at(b["half"]), at(b["poke"]), at(b["slams"])
    dread = mix((osc(36.7, gone), 1.0), (osc(38.9, gone), 0.8), (svf(supersaw(73.4, gone, R, 3), 210, 0.8), 0.7))
    m.add(mul(norm(dread), seg([(0, 0), (0.15, 1), (out, 0.9), (out + 0.12, 0.06), (half, 0.06), (half + 0.15, 0.34), (poke - 0.6, 0.14), (poke - 0.4, 0), (gone, 0)], gone)), 0, 0.55, hall=0.06)
    steam = svf(noise(gone, R), 3800, 0.7, "bp")
    m.add(mul(norm(steam), mul(seg([(0, 0.6), (poke - 0.6, 0.45), (poke - 0.35, 0.12), (gone, 0)], gone), [0.7 + 0.3 * g for g in slow_random(gone, 5, R)])), 0, 0.055, -0.3, hall=0.1)
    for k, f in enumerate(b["flicker"]):
        m.add(norm(mix((burst(0.05, 2500, 12000, 0.0003, 0.01), 1.0), (mul(osc(120, 0.09, "square"), perc(0.09, 0.001, 0.03)), 0.5))), at(f), 0.34, 0.1 - 0.1 * k, hall=0.3)
        m.add(mul(arcing(0.12), perc(0.12, 0.002, 0.04)), at(f) + 0.01, 0.13, 0.3, hall=0.2)
    down = 0.55
    dying = svf(fm(seg([(0, 330), (down, 34)], down, "exp"), 1.51, 2.2, down), seg([(0, 1800), (down, 120)], down, "exp"), 1.2)
    m.add(mul(norm(dying), seg([(0, 0), (0.01, 1), (down, 0)], down)), out - 0.03, 0.40, hall=0.18)
    m.add(creak(170, 88, 0.22), at(b["sags"]), 0.13, 0.1, hall=0.1)
    m.add(lamp_on(), half, 0.24, hall=0.12)
    wait = poke - 0.40 - half
    m.add(mul(norm(svf(osc(vibrato(55, wait, 7, 0.02), wait, "saw"), 330, 1.2)), mul(seg([(0, 0), (0.1, 1), (wait * 0.6, 0.5), (wait, 0)], wait), [0.6 + 0.4 * g for g in slow_random(wait, 9, R)])), half, 0.17, hall=0.05)
    m.add(grunt([(0, 92), (0.18, 108), (0.42, 74)], 0.42), half + 0.08, 0.26, hall=0.12)
    for k, f in enumerate(b["sways"]):
        m.add(creak(150 + 40 * k, 118 + 60 * k, 0.24), at(f) - 0.06, 0.16, (-0.3, 0.3)[k], hall=0.08)
        m.add(thump(88, 34, 0.4, glide=0.04, decay=0.1, click=0.2), at(f) + 0.13, 0.42, (-0.3, 0.3)[k], hall=0.05)
    # Something hums its way in, and stops when it's seen. Nothing. Then the smallest sound in the film.
    come = at(b["notices"]) - at(b["reaches_in"])
    m.add(mul(norm(svf(osc(vibrato(seg([(0, 92), (come, 64)], come, "exp"), come, 24, 0.02), come, "saw"), 420, 1.2)), seg([(0, 0), (come * 0.5, 1), (come, 0)], come)), at(b["reaches_in"]), 0.085, 0.6, hall=0.1)
    m.add(tok(), poke, 0.52, 0.05, hall=0.20)
    tips = at(b["tips"])
    tip = gone - tips
    m.add(grunt([(0, 100), (0.08, 110), (tip, 78)], tip, 700), tips, 0.24, hall=0.4)
    m.add(mul(creak(92, 205, tip, 15), [v ** 1.5 for v in seg([(0, 0.05), (tip, 1)], tip)]), tips, 0.30, hall=0.3)
    m.add(mul(sweep_noise(tip, [(0, 160), (tip, 1500)], q=0.8), [v ** 3 for v in seg([(0, 0), (tip - 0.02, 1), (tip, 0)], tip)]), tips, 0.42, hall=0.1)
    down = gone
    m.add(blast(2.2, scale=1.5, sub=(66, 24), lp=(3400, 120)), down, 0.72, hall=0.35)
    m.add(drive(thump(58, 25, 1.5, glide=0.1, decay=0.40, click=0.1), 1.8), down, 0.80, hall=0.15)
    m.add(metal(88, 1.5, decay=0.30, ratios=(1, 1.47, 2.09, 2.9, 3.7, 5.2)), down, 0.34, hall=0.45)
    m.add(debris(1.3, 34, start=0.05, span=0.9), down, 0.24, 0.3, hall=0.35)
    for k, dt in enumerate((0.0, 0.17, 0.29, 0.37, 0.42)):       # the last bolt
        m.add(norm(metal(2050 + 60 * k, 0.3, decay=0.035, ratios=(1, 1.71, 2.6))), at(b["black"]) + 0.12 + dt, 0.13 * 0.8 ** k, 0.5 - 0.1 * k, hall=0.4)

    # 2. He takes hold of it, pulls, hangs off it with all he weighs, and for half a second nothing whatever happens.
    night, grab, pulls, lands = at(63), at(b["grabs"]), at(b["pulls"]), at(b["lands"])
    dark = at(133) - night
    m.add(mul(norm(svf(svf(noise(dark, R), 420, 0.6), 90, 0.7, "hp")), mul(seg([(0, 0), (0.3, 1), (dark - 0.1, 0.8), (dark, 0)], dark), [0.75 + 0.25 * g for g in slow_random(dark, 1.3, R)])), night, 0.085, hall=0.2)
    m.add(servo(170, 330, grab - night - 0.03), night, 0.17, -0.2, hall=0.25)
    m.add(game.s_clawGrab(), grab - 0.13, 0.85, 0.1, hall=0.25)
    pull, hang = at(b["throws"]) - pulls, at(b["hangs"]) - pulls
    m.add(mul(norm(svf(osc(vibrato(seg([(0, 88), (pull, 57)], pull, "exp"), pull, 17, 0.03), pull, "saw"), 520, 1.4)), seg([(0, 0), (0.05, 0.6), (pull - 0.03, 1), (pull, 0)], pull)), pulls, 0.30, 0.1, hall=0.15)
    m.add(mul(creak(120, 330, pull, 23), seg([(0, 0.2), (pull, 1)], pull)), pulls, 0.22, 0.1, hall=0.3)
    m.add(grunt([(0, 104), (hang, 118), (hang + 0.02, 150), (pull, 196)], pull, 1100), pulls, 0.16, -0.2, hall=0.3)
    m.add(norm(metal(640, 0.2, decay=0.03, ratios=(1, 1.7, 2.6))), at(b["hangs"]), 0.10, -0.2, hall=0.3)
    m.add(mul(sweep_noise(lands - at(b["throws"]), [(0, 300), (lands - at(b["throws"]), 2400)], q=0.8), seg([(0, 0), (lands - at(b["throws"]), 1)], lands - at(b["throws"]))), at(b["throws"]), 0.30, 0.1, hall=0.1)
    for k, f in enumerate(b["coughs"]):
        m.add(cough(), at(f), 0.15 - 0.012 * k, -0.35, hall=0.25)
    m.add(norm(mix((drive(thump(150, 33, 0.9, glide=0.05, decay=0.20, click=0.5), 1.8), 1.0), (metal(112, 1.4, decay=0.22, ratios=(1, 1.5, 2.23, 3.1, 4.6)), 0.55), (burst(0.08, 300, 6000, 0.0004, 0.02), 0.5))), lands, 0.92, 0.05, hall=0.4)
    m.add(mul(blast(1.1, scale=1.1, sub=(84, 30), lp=(4200, 160)), seg([(0, 1), (0.12, 1), (0.34, 0), (1.1, 0)], 1.1)), lands, 0.55, 0.05, hall=0.25)
    m.add(mul(arcing(0.42), seg([(0, 1), (0.15, 0.6), (0.42, 0)], 0.42)), lands + 0.02, 0.26, 0.1, hall=0.25)
    m.add(debris(0.5, 9, start=0.03, span=0.35, lo=2400, hi=7000), lands + 0.05, 0.13, 0.2, hall=0.3)
    # His hat comes down after him. He lets go, turns round. Did that do anything? The lever's down. The city isn't up. Hm.
    m.add(norm(modal([(510, 1.0, 0.055), (1190, 0.5, 0.030), (2050, 0.25, 0.015)], 0.3)), at(b["hat"]), 0.26, -0.2, hall=0.25)
    m.add(servo(300, 170, 0.20), at(b["letsgo"]) + 0.03, 0.10, 0.0, hall=0.25)
    m.add(servo(120, 165, 0.26), at(b["turns_away"]), 0.12, -0.25, hall=0.25)
    m.add(thump(120, 48, 0.3, glide=0.03, decay=0.07, click=0.3), at(b["claw_down"]), 0.26, -0.4, hall=0.25)
    m.add(servo(380, 260, 0.08), at(b["looks_down"]), 0.07, -0.2, hall=0.3)
    m.add(servo(260, 420, 0.09), at(b["looks_up"]), 0.07, -0.2, hall=0.3)
    m.add(grunt([(0, 132), (0.07, 136), (0.13, 178)], 0.13, 1000), at(b["looks_up"]) - 0.02, 0.13, -0.2, hall=0.3)      # hm?
    m.add(grunt([(0, 178), (0.12, 262)], 0.12, 1400), at(b["startled"]), 0.12, -0.2, hall=0.3)                          # !
    # Then the city, a block at a time, from the middle outwards. Each is a note; all of them are the fourth chord of the key.
    lit, blocks = at(133), sorted(set(b["blocks"]))
    for k, (f, note) in enumerate(zip(blocks, (43, 50, 55, 59, 62, 66, 69, 71, 74, 78, 81))):
        t, up = at(f), k / (len(blocks) - 1)
        side, rest = (-1) ** k * 0.75 * up, lit - t + 0.5
        m.add(lamp_on(), t, 0.18 + 0.05 * b["blocks"].count(f) + 0.22 * up, side, hall=0.4)
        for s in (-1, 1):
            m.add(stab([note, note + 12], rest, [(0, 700), (0.03, 1900 + 1900 * up), (max(0.04, rest - 0.6), 3400), (rest, 900)], [(0, 0), (0.01, 0.8), (rest - 0.5, 1), (rest, 0)], voices=5), t, 0.062 + 0.085 * up, max(-1, min(1, side + 0.7 * s)), hall=0.35)
        m.add(bell(hz(note + (24 if note < 74 else 12)), 1.2, decay=0.4, bright=0.3), t, 0.06 + 0.07 * up, side, hall=0.6)
    first = at(blocks[0])
    rest = lit - first + 0.35
    m.add(mul(norm(mix((osc(49, rest), 1.0), (osc(98, rest), 0.5))), seg([(0, 0), (rest - 0.35, 1), (rest, 0)], rest)), first, 0.50, hall=0.1)
    m.add(sung([62, 66, 69, 74], rest, [(0, 0), (rest * 0.7, 1), (rest, 0)]), first, 0.24, hall=0.6)
    m.add(servo(165, 110, 0.24), at(b["turns_back"]), 0.10, -0.25, hall=0.25)
    m.add(svf(lower(game.s_foremanHorn(), 3), 1700, 0.7), at(b["all_on"]) - 0.02, 0.42, -0.35, hall=0.8)

    # 3. The sun. The bosses' tune on a music box; wind; and something with a lot of legs.
    box, turn = at(133) + 0.25, at(b["turns"])
    m.duck(lit + 0.05, m.length, 0.55, fade=0.3)
    quiet = turn - lit
    m.add(mul(norm(band(noise(quiet, R), 200, 1100)), mul(seg([(0, 0), (0.5, 1), (quiet - 0.3, 0.8), (quiet, 0)], quiet), [0.65 + 0.35 * g for g in slow_random(quiet, 0.9, R)])), lit, 0.045, hall=0.2)
    cars = [0.0] * n(quiet)
    game.hover_cars(cars, ((0.2, quiet - 0.2, 88),))
    m.add(cars, lit, 0.55, -0.5, hall=0.4)
    second = box + CARD / 2
    for start, end, notes in ((lit - 0.1, second, [43, 50, 59, 62, 66]), (second, turn + 0.35, [42, 50, 57, 62, 66])):
        long = end - start + 0.3
        brass(m, notes, start, long, [(0, 420), (long * 0.6, 950), (long, 500)], [(0, 0), (0.35, 1), (long - 0.35, 0.9), (long, 0)], 0.12)
    s = 0
    for note, long in FIRST[0] + FIRST[1][:1]:
        m.add(chime(note + 12), box + s * CARD / 32, 0.20, 0.1, hall=0.6)
        s += long
    # Eleven small steel feet: over the edge, up his back, onto his helmet. Then there's more of him to hold up.
    for k, f in enumerate(b["steps"]):
        m.add(tick(2650 - 60 * k), at(f), 0.13 + 0.02 * (k % 2), 0.55 - 0.02 * k, hall=0.25)
    m.add(game.s_crawlerSkitter(), at(b["steps"][0]) - 0.04, 0.50, 0.55, hall=0.2)
    m.add(game.s_crawlerSkitter(), at(b["climbs"]), 0.42, 0.42, hall=0.2)
    m.add(say((0.0, 0.05, [(0, 1500), (0.05, 2100)], 0.8), dur=0.07), at(b["rises"]), 0.08, 0.35, hall=0.3)
    settles, sinks = at(b["settles"]), at(b["sinks"])
    for k in range(4):
        m.add(tick(2500 - 170 * k), settles - 0.02 + 0.05 * k, 0.16 - 0.02 * k, 0.35 + 0.05 * (-1) ** k, hall=0.25)
    m.add(servo(430, 290, 0.22), sinks, 0.10, 0.35, hall=0.25)
    m.add(servo(290, 450, 0.24), at(b["head_up"]), 0.09, 0.35, hall=0.25)
    for k, f in enumerate(b["scrapper_looks"]):
        m.add(servo((210, 260)[k], (300, 200)[k], 0.16), at(f), 0.06, 0.1, hall=0.25)
    purr = 1.0
    m.add(mul(norm(svf(osc(vibrato(121, purr, 5, 0.03), purr, "saw"), 760, 1.0)), mul(seg([(0, 0), (0.15, 1), (purr - 0.25, 0.8), (purr, 0)], purr), [0.5 + 0.5 * math.sin(2 * math.pi * 23 * i / RATE) for i in range(n(purr))])), sinks + 0.12, 0.085, 0.35, hall=0.2)

    # 4. You. Three chords, the same as when the squad landed in your palm; the last one is the size of a bolt.
    finger, stops, bump = at(b["finger"]), at(b["stops"]), at(b["bump"])
    for k, (f, end) in enumerate(zip(b["looks"], b["looks_end"])):
        m.add(servo((380, 620)[k % 2], (600, 430)[k % 2], (end - f) / FPS), at(f), 0.10 if k == 0 else 0.075, 0.0, hall=0.25)
    m.add(say((0.0, 0.07, [(0, 620), (0.07, 860)], 0.9), dur=0.1), turn + 0.12, 0.13, 0.0, hall=0.3)
    # The Scrapper sees it first, and makes room.
    m.add(servo(230, 330, 0.12), at(b["scrapper_turns"]), 0.09, 0.55, hall=0.25)
    m.add(say((0.0, 0.09, [(0, 520), (0.05, 900), (0.09, 760)], 1.0), dur=0.11), at(b["hop"]) - 0.02, 0.17, 0.6, hall=0.3)
    for k, f in enumerate(b["hop_lands"]):
        m.add(thump(190, 80, 0.14, glide=0.02, decay=0.03, click=0.5), at(f), 0.20 - 0.06 * k, 0.7, hall=0.25)
        m.add(tick(1500 + 300 * k), at(f), 0.12 - 0.03 * k, 0.7, hall=0.25)
    first, long = turn + 0.1, stops - turn - 0.1 + 0.15
    brass(m, [34, 46, 53, 58, 62, 65], first, long, [(0, 200), (long * 0.8, 1300), (long, 1100)], [(0, 0), (long * 0.7, 1), (long - 0.15, 0.9), (long, 0)], 0.17)
    m.add(sung([58, 62, 65, 70], long, [(0, 0), (long * 0.8, 1), (long, 0)]), first, 0.13, hall=0.6)
    long = bump - stops + 0.10
    brass(m, [36, 48, 55, 60, 64, 67], stops, long, [(0, 700), (long * 0.9, 2700), (long, 2200)], [(0, 0), (0.10, 0.75), (long - 0.10, 1), (long, 0)], 0.21)
    m.add(sung([60, 64, 67, 72], long, [(0, 0), (0.2, 0.7), (long - 0.08, 1), (long, 0)]), stops, 0.16, hall=0.6)
    come = stops - finger
    m.add(mul(norm(svf(osc(vibrato(seg([(0, 82), (come, 46)], come, "exp"), come, 24, 0.02), come, "saw"), seg([(0, 700), (come, 240)], come, "exp"), 1.4)), seg([(0, 0), (come * 0.3, 1), (come - 0.1, 0.7), (come, 0)], come)), finger, 0.26, 0.5, hall=0.25)
    m.add(mul(norm(svf(noise(come, R), 420, 0.8)), seg([(0, 0), (come * 0.5, 1), (come, 0)], come)), finger, 0.12, 0.5, hall=0.1)
    m.add(thump(78, 36, 0.4, glide=0.05, decay=0.1, click=0), stops - 0.02, 0.32, 0.4, hall=0.25)
    m.add(mul(svf(noise(0.32, R), 4200, 0.7, "bp"), perc(0.32, 0.012, 0.07)), stops, 0.22, 0.4, hall=0.3)
    m.add(servo(420, 820, 0.12), at(b["fist"]) - 0.02, 0.11, 0.2, hall=0.2)
    for k in range(3):
        m.add(tick(1900 + 140 * k), at(b["fist"]) + 0.03 * k, 0.15, 0.2, hall=0.2)
    m.add(tok(), bump, 0.60, 0.2, hall=0.35)
    rest = FILM + 1.3 - bump
    brass(m, [38, 45, 50, 57, 62, 66, 69], bump, rest, [(0, 600), (0.05, 4600), (0.6, 2000), (rest, 340)], [(0, 0), (0.012, 1), (0.4, 0.66), (FILM - bump, 0.22), (rest, 0)], 0.32, scoop=1.0)
    m.add(sung([62, 66, 69, 74], rest, [(0, 0), (0.1, 1), (rest * 0.5, 0.5), (rest, 0)]), bump, 0.19, hall=0.6)
    m.add(drive(thump(74, 34, 1.2, glide=0.07, decay=0.32, click=0.2), 1.5), bump, 0.62, hall=0.3)
    m.add(norm(mul(svf(noise(1.4, R), 5600, 0.6, "hp"), perc(1.4, 0.004, 0.3))), bump, 0.09, hall=0.4)
    for k, note in enumerate((86, 90, 93, 98)):
        m.add(bell(hz(note), 1.5, decay=0.5, bright=0.3), bump + 0.015 + 0.055 * k, 0.15, -0.4 + 0.33 * k, hall=0.6)
    m.add(say((0.0, 0.06, [(0, 940), (0.06, 1260)], 0.9), (0.08, 0.14, [(0, 1240), (0.07, 1880), (0.14, 1800)], 1.0), dur=0.26), at(b["eyes"]), 0.20, 0.2, hall=0.35)
    m.add(tick(2900), at(b["leg"]), 0.12, -0.05, hall=0.25)
    m.add(say((0.0, 0.05, [(0, 1750), (0.05, 2450)], 0.8), dur=0.07), at(b["leg"]) + 0.27, 0.10, -0.05, hall=0.3)
    m.add(list(reversed(chime(86, 0.9))), FILM - 0.9, 0.13, 0.1, hall=0.4)
    return m.render()


# ----------------------------------------------------------------------------- the music under the credits

# Two bars a credit, sixteen in all: what the bass plays, and the chord over it. The fifteenth has two.
D, A, BM, G, EM, BB, C = (57, 62, 66), (57, 61, 64), (59, 62, 66), (59, 62, 67), (59, 64, 67), (58, 62, 65), (60, 64, 67)
WALK = [(38, D), (37, A), (35, BM), (33, D), (43, G), (42, D), (40, EM), (45, A)]
SONG = [[(16, low, chord)] for low, chord in WALK + WALK[:4] + [(43, G), (45, A)]] + [[(8, 34, BB), (8, 36, C)], [(16, 38, D)]]
# The tune: (note, sixteenths) for each bar.
FIRST = [[(74, 6), (76, 2), (78, 4), (74, 4)], [(69, 12), (73, 4)], [(76, 6), (74, 2), (73, 4), (71, 4)], [(69, 8), (74, 8)]]
TUNE = (FIRST + [[(74, 6), (78, 2), (83, 8)], [(81, 6), (78, 2), (74, 8)], [(83, 6), (79, 2), (76, 8)], [(76, 4), (73, 4), (69, 4), (73, 4)]]
        + FIRST + [[(74, 6), (78, 2), (83, 8)], [(81, 4), (85, 4), (88, 8)], [(86, 8), (88, 8)], [(90, 16)]])


class Song(band_kit.Loop):
    """The bosses' band, playing something with an end."""

    def __init__(self):
        self.step = CARD * RATE / 32
        # Two bars more than there are, with nothing in them: Loop lets what's in its last seconds ring into its first.
        self.size = round((len(SONG) + 2) * 16 * self.step)
        self.bus = {name: [[0.0] * self.size for _ in range(2)] for name in ("drums", "drums hall", "music", "music hall")}
        self.kicks = []

    def long(self, sixteenths):
        return sixteenths * self.step / RATE


@lru_cache(None)
def pad(notes, length, start, end):
    """The chord, held across the whole width, opening a little."""
    return wide(lambda: stab(notes, length + 0.35, [(0, start), (length, end), (length + 0.35, start)],
                             [(0, 0), (0.09, 1), (length, 0.9), (length + 0.35, 0)], voices=5, detune=0.010))


@lru_cache(None)
def chime(note, dur=1.6):
    """A tooth of a music box."""
    f = hz(note)
    return norm(mix((modal([(f, 1.0, 0.42), (f * 2.0, 0.35, 0.22), (f * 3.01, 0.16, 0.10), (f * 5.4, 0.12, 0.03)], dur), 1.0), (tick(3100, 0.04), 0.10)))


@lru_cache(None)
def crash():
    return wide(lambda: norm(mul(svf(noise(2.2, R), 4600, 0.6, "hp"), perc(2.2, 0.002, 0.5))))


@lru_cache(None)
def tom(note):
    f = hz(note)
    return norm(mix((thump(f * 1.9, f, 0.5, glide=0.05, decay=0.16, click=0.25), 1.0), (burst(0.06, 250, 2600, 0.0005, 0.016), 0.25)))


def lead(m, at, note, long, gain, bright, under=0.0):
    """A note of the tune, and its echo going from side to side."""
    x = horn(note, m.long(long) * 0.98, bright)
    m.add(x, at, gain, hall=0.30)
    for late, loud, side in ((3, 0.30, -0.8), (6, 0.15, 0.8), (9, 0.07, -0.8)):
        m.add(x[0], at + late, gain * loud, side, hall=0.30)
    if under:
        m.add(horn(note - 12, m.long(long) * 0.98, bright * 0.7), at, gain * under, hall=0.15)


def below(note, chord):
    """The note of the chord a third or more under it."""
    return max(t for t in (c + o for c in chord for o in (0, 12, 24)) if t <= note - 3)


def credits_music():
    """Four bars for you, on the roof. Four with a pulse. Six for everybody. Then two steps up, and home."""
    m = Song()
    last = len(SONG) - 1
    for bar, chords in enumerate(SONG[:last]):
        at, size, home = bar * 16, 0 if bar < 4 else 1 if bar < 8 else 2, bar == last - 1
        s = 0
        for long, low, chord in chords:
            m.add(pad(tuple([low + 12] + list(chord)), m.long(long), (420, 620, 1100)[size], (900 + 60 * bar, 1300 + 90 * bar, 2000 + 130 * bar)[size]),
                  at + s, (0.20, 0.26, 0.34)[size], hall=0.28)
            m.add(choir([c + 12 for c in chord], m.long(long) * 1.06), at + s, (0.05, 0.10, 0.24)[size], hall=0.5)
            if size == 0:
                m.add(bass(low, 420, m.long(long) * 0.98), at + s, 0.24, hall=0.03)
            else:
                for k in range(0, long, 2):
                    up = 12 if size == 2 and k % 8 == 6 else 0
                    m.add(bass(low + up, (450 + 90 * bar if size == 1 else 1300) * (1.25 if k % 4 == 2 else 1.0), 0.25), at + s + k, (0.30 if size == 1 else 0.40) * (1.0 if k % 4 == 0 else 0.8), hall=0.03)
                tones, every = sorted(c + o for c in chord for o in (12, 24)), 2 if size == 1 else 1
                for k in range(0, long, every):
                    x, side = blip(tones[(0, 2, 4, 1, 3, 5, 4, 2)[k % 8] % len(tones)], 1500 + 180 * bar), 0.75 if (k // every) % 2 else -0.75
                    m.add(x, at + s + k, (0.055 if size == 1 else 0.10) * (1.25 if k % 4 == 0 else 1.0), side, hall=0.22)
                    m.add(x, at + s + k + 3, 0.035, -side, hall=0.3)
            s += long
        # The tune: a music box; then one voice with it; then everybody.
        s = 0
        for note, long in TUNE[bar]:
            chord = chords[0][2] if s < chords[0][0] else chords[1][2]
            m.add(chime(note + 12), at + s, (0.27, 0.20, 0.13)[size], 0.15, hall=0.45)
            if size < 2:
                lead(m, at + s, note, long, (0.10, 0.24)[size], (1100, 1300 + 110 * bar)[size])
            else:
                lead(m, at + s, note, long, 0.34, 3300, under=0.55)
                m.add(horn(below(note, chord), m.long(long) * 0.98, 2400), at + s, 0.17, hall=0.25)
            s += long
        # The drums, half as fast as all the rest.
        if home:
            # Two great steps up, and the door opens.
            for s in (0, 8):
                m.kick(at + s, 1.0)
                m.add(crash(), at + s, 0.14, hall=0.3, bus="drums")
                m.add(snare(), at + s + 4, 0.55, hall=0.34, bus="drums")
            for k, s in enumerate((10, 11, 12, 13, 14, 15)):
                m.add(tom((45, 45, 50, 50, 57, 57)[k]), at + s, 0.36 + 0.07 * k, (-0.5, -0.3, 0.0, 0.2, 0.4, 0.5)[k], hall=0.25, bus="drums")
        else:
            for k, loud in (((0, 0.55),), ((0, 0.9), (10, 0.6)), ((0, 1.0), (6, 0.7), (10, 0.85)))[size]:
                m.kick(at + k, loud)
            if size:
                m.add(snare(), at + 8, (0, 0.55, 0.82)[size], hall=0.34, bus="drums")
                m.add(burst(0.3, 700, 5200, 0.002, 0.09), at + 8, (0, 0.14, 0.22)[size], hall=0.3, bus="drums")
        for k in range((8, 2, 1)[size], 16, (8, 2, 1)[size]):
            m.add(hat(k % 4 == 2 or size == 0), at + k, (0.07, 0.13 if k % 4 == 2 else 0.08, 0.16 if k % 4 == 2 else 0.10)[size], 0.3 if k % 4 == 2 else -0.3, hall=0.1, bus="drums")
        if bar in (4, 8):
            m.add(crash(), at, 0.10 * size, hall=0.3, bus="drums")
        if bar == 7:
            for k, (s, note) in enumerate(((10, 50), (12, 50), (13, 45), (14, 45), (15, 38))):
                m.add(tom(note), at + s, 0.38 + 0.06 * k, (0.5, 0.3, 0.0, -0.3, -0.5)[k], hall=0.25, bus="drums")
    band_kit.riser(m, 7 * 16, 16, 0.12)
    band_kit.riser(m, (last - 1) * 16, 16, 0.16)

    # Home. It has two seconds to ring, and the smallest of them has the last word.
    at, rest = last * 16, 2.7
    voicing = [26, 38, 45, 50, 57, 62, 66, 69, 74, 78]
    m.add(wide(lambda: stab(voicing, rest, [(0, 700), (0.04, 5400), (0.6, 2600), (rest, 420)], [(0, 0), (0.012, 1), (0.5, 0.78), (rest * 0.75, 0.34), (rest, 0)], scoop=1.0, voices=5)), at, 0.70, hall=0.35)
    m.add(wide(lambda: sung([62, 66, 69, 74, 78], rest, [(0, 0), (0.06, 1), (rest * 0.6, 0.6), (rest, 0)])), at, 0.34, hall=0.6)
    m.add(horn(90, rest * 0.85, 3000), at, 0.22, hall=0.4)
    m.add(drive(thump(74, 32, 1.4, glide=0.08, decay=0.42, click=0.3), 1.6), at, 0.75, hall=0.25, bus="drums")
    m.kick(at, 1.0)
    m.add(crash(), at, 0.26, hall=0.4, bus="drums")
    for k, note in enumerate((86, 90, 93, 98, 102)):
        m.add(bell(hz(note), 1.5, decay=0.55, bright=0.3), at + (0.02 + 0.06 * k) * RATE / m.step, 0.14, -0.6 + 0.3 * k, hall=0.6)
    m.add(say((0.0, 0.07, [(0, 980), (0.07, 1480)], 0.9), (0.10, 0.15, [(0, 1320), (0.07, 2100), (0.15, 1960)], 1.0), dur=0.3),
          at + 1.05 * RATE / m.step, 0.15, 0.35, hall=0.4)
    return m.render(1.15)


SONG_LEVEL = 0.40                             # as loud as the film


def compose():
    picture, song = film(), credits_music()
    length = n(FILM + CARD * CARDS + 0.5)
    out = []
    for a, b in zip(picture, song):
        x = [0.0] * length
        place(x, a, 0)
        place(x, b, n(FILM), SONG_LEVEL)
        # The credits are over a moment before the last of it.
        out.append(mul(x, seg([(0, 1), (FILM + CARD * CARDS - 0.6, 1), (length / RATE - 0.4, 0), (length / RATE, 0)], length / RATE)))
    top = max(max(abs(v) for v in c) for c in out)
    return [mul(c, min(1, 0.79 / top)) for c in out]


if __name__ == "__main__":
    R.seed(5)
    if sys.argv[1] == "--song":
        write(sys.argv[2], credits_music())
    elif sys.argv[1] == "--wav":
        write(sys.argv[2], compose())
    else:
        with tempfile.TemporaryDirectory() as folder:
            write(Path(folder) / "ending.wav", compose())
            subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", sys.argv[1], "-i", f"{folder}/ending.wav", "-map", "0:v", "-map", "1:a",
                            "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", str(OUT)], check=True)
        print(OUT, OUT.stat().st_size // 1024, "KB")
