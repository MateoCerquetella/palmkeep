#!/usr/bin/env python3
"""The opening film's sound: rain, boots, forty red eyes coming on, a charge, a shadow, a flick; a small voice in the dark, the
worst idea four robots ever had, and a steel hand that opens.

Built from the game's own sounds (make_sounds.py), so the film sounds like the game. BEATS are the film's frames
(tools/assets/render_film.py writes them beside its last frames): change one there, change it here.

    python3 tools/make_intro_sound.py <film.mp4>      # writes Palmkeep/Resources/Film/intro.mp4: the film with its sound
    python3 tools/make_intro_sound.py --wav <out.wav>  # only the sound
"""
import math
import subprocess
import sys
import tempfile
import wave
from array import array
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import make_sounds as game  # noqa: E402
from make_sounds import R, bell, burst, debris, kit_kick, kit_snare, metal, stab, sweep_noise, thump  # noqa: E402
from synth import (RATE, band, drive, fm, hz, mix, modal, mul, n, noise, norm, osc, perc, place, reverb_wet, seg,  # noqa: E402
                   slow_random, supersaw, svf, vibrato)

OUT = Path(__file__).resolve().parent.parent / "Palmkeep" / "Resources" / "Film" / "intro.mp4"
FPS, FRAMES, HOLD = 24, 322, 40                # the last picture stays while the last chord rings

BEATS = {
    "flicker": 8, "dies": 10, "wakes": 18,
    "boots": [38, 43, 47, 52],
    "rows": [70, 72, 74, 76, 78, 80, 82, 84], "overlord": 90,
    "charge": 97, "muzzle": [99, 103, 105], "freeze": 111, "thaw": 118, "folds": 121,
    "hush": 133, "shadow": 138, "heads": [141, 144, 146, 149], "gun": 154,
    "flick": 167, "smack": 177, "slide": 184, "black": 190,
    "opens": 195, "looks": [196, 200], "grab": 204, "gold": 207, "magenta": 213, "release": 220,
    "clank": [229, 233, 235], "peek": 241, "blink": 252, "boom": 254,
    "white": 260, "thumb": 268, "fingers": [272, 274, 276, 278], "lands": [286, 290, 293, 296], "drone": 295, "ball": [300, 303, 305], "title": 306,
}
LENGTH = (FRAMES + HOLD) / FPS


def at(frame):
    return (frame - 1) / FPS


class Mix:
    """Two channels and a hall they both ring in."""

    def __init__(self, length=LENGTH):
        self.length = length
        self.dry = [[0.0] * n(length) for _ in range(2)]
        self.wet = [[0.0] * n(length) for _ in range(2)]

    def add(self, sound, t, gain=1.0, pan=0.0, hall=0.15):
        """pan: -1 left ... 1 right."""
        a = (pan + 1) * math.pi / 4
        for k, g in enumerate((math.cos(a), math.sin(a))):
            place(self.dry[k], sound, n(t), gain * g * 1.2)
            if hall:
                place(self.wet[k], sound, n(t), gain * g * hall)

    def duck(self, start, end, to, fade=0.03):
        """Everything so far goes quiet between two moments."""
        env = seg([(0, 1), (max(0, start - fade), 1), (start, to), (end, to), (min(end + fade, self.length), 1), (self.length, 1)], self.length)
        self.dry = [mul(c, env) for c in self.dry]
        self.wet = [mul(c, env) for c in self.wet]

    def cut(self, t, fade=0.02):
        """Everything so far stops, its ringing too."""
        env = seg([(0, 1), (t, 1), (t + fade, 0), (self.length, 0)], self.length)
        self.duck_all(env)

    def duck_all(self, env):
        self.dry = [mul(c, env) for c in self.dry]
        self.wet = [mul(c, env) for c in self.wet]

    def render(self):
        out = []
        for k in range(2):
            ring = reverb_wet(self.wet[k], size=0.82 + 0.05 * k, decay=0.86, damp=0.35)
            out.append([a + b for a, b in zip(self.dry[k], ring)])
        # Gentle glue, then to -2 dBFS, both sides alike: the film's AAC adds up to 1 dB.
        out = [drive(mul(svf(c, 26, 0.707, "hp"), 0.62), 1.25) for c in out]
        top = max(max(abs(v) for v in c) for c in out)
        out = [mul(c, 0.79 / top) for c in out]
        tail = seg([(0, 1), (self.length - 0.8, 1), (self.length, 0)], self.length)
        return [mul(c, tail) for c in out]


def servo(f0, f1, dur, index=1.6):
    x = fm(seg([(0, f0), (dur, f1)], dur, "exp"), 1.51, index, dur)
    return norm(mul(svf(x, 3200, 0.8), seg([(0, 0), (0.02, 1), (dur * 0.7, 0.8), (dur, 0)], dur)))


def rain(dur, strength):
    bed = norm(svf(svf(noise(dur, R), 1700, 0.6, "hp"), 7600, 0.6))
    drops = [0.0] * n(dur)
    for _ in range(int(dur * 42)):
        f = R.uniform(1800, 5200)
        place(drops, mul(modal([(f, 1.0, 0.006), (f * 1.6, 0.4, 0.004)], 0.04), R.uniform(0.1, 1) ** 2), n(R.random() * (dur - 0.05)))
    x = mix((bed, 0.45), (drops, 0.5))
    return mul(x, strength)


def splash(size):
    water = mul(svf(noise(0.42, R), seg([(0, 5200), (0.4, 900)], 0.42, "exp"), 0.9, "bp"), perc(0.42, 0.004, 0.09 * size))
    drops = [0.0] * n(0.6)
    for _ in range(14):
        f = R.uniform(900, 3400)
        place(drops, mul(osc(seg([(0, f), (0.03, f * 1.7)], 0.03, "exp"), 0.03), perc(0.03, 0.001, 0.008)), n(0.05 + 0.4 * R.random()))
    return norm(mix((norm(water), 1.0), (norm(drops), 0.3)))


def boot():
    return norm(mix((thump(120, 40, 0.4, glide=0.05, decay=0.1, click=0.2), 1.0),
                    (metal(210, 0.3, decay=0.05, ratios=(1, 1.7, 2.9, 4.3)), 0.35),
                    (burst(0.09, 180, 2200, 0.001, 0.02), 0.5)))


def lamp_on():
    """One row of eyes: a relay the size of a car."""
    return norm(mix((thump(96, 36, 0.5, glide=0.03, decay=0.12, click=0.5), 1.0),
                    (metal(330, 0.3, decay=0.04), 0.35),
                    (mul(osc(110, 0.45, "saw"), perc(0.45, 0.002, 0.1)), 0.22)))


def pluck(note, bright=1800, dur=0.24):
    """A short note on a synth bass."""
    x = mix((supersaw(hz(note), dur, R, 3), 1.0), (osc(hz(note - 12), dur, "square"), 0.5))
    x = svf(x, seg([(0, bright), (0.09, bright * 0.25), (dur, 160)], dur, "exp"), 1.8)
    return drive(norm(mul(x, perc(dur, 0.002, 0.10))), 1.5)


def brass(m, notes, start, dur, cutoffs, swell, gain, scoop=0.0):
    """A chord across the whole width: two of it, each a little out with the other."""
    for side in (-1, 1):
        m.add(stab(notes, dur, cutoffs, swell, scoop=scoop, voices=5), start, gain, side * 0.75, hall=0.35)


def sung(notes, dur, swell):
    """Voices that aren't there: the same chord through a throat saying ah."""
    x = stab(notes, dur, [(0, 5000), (dur, 5000)], [(0, 1), (dur, 1)], voices=4, detune=0.016)
    x = mix((norm(svf(x, 640, 5.0, "bp")), 1.0), (norm(svf(x, 1080, 6.0, "bp")), 0.6), (norm(svf(x, 2500, 7.0, "bp")), 0.22))
    return norm(mul(x, seg(swell, dur)))


def knuckle(k, dur=0.37):
    """A finger as tall as a house unfolds: a motor you feel, a joint that groans, and the stop."""
    f = vibrato(seg([(0, 56 + 6 * k), (dur * 0.5, 104 + 10 * k), (dur, 78 + 7 * k)], dur, "exp"), dur, rate=24, depth=0.02)
    motor = svf(osc(f, dur, "saw"), seg([(0, 260), (dur * 0.5, 1700), (dur, 500)], dur, "exp"), 1.4)
    groan = svf(fm(seg([(0, 215 + 24 * k), (dur, 150 + 17 * k)], dur, "exp"), 1.41, 3.2, dur), 900, 1.2)
    body = mul(mix((norm(motor), 1.0), (norm(groan), 0.35)), seg([(0, 0), (0.04, 1), (dur * 0.85, 0.7), (dur, 0)], dur))
    stop = mix((thump(105, 38, 0.5, glide=0.05, decay=0.12, click=0.3), 1.0), (metal(150 + 20 * k, 0.5, decay=0.09, ratios=(1, 1.52, 2.34, 3.1, 4.7)), 0.5), (burst(0.06, 300, 3000, 0.001, 0.015), 0.3))
    out = [0.0] * n(dur + 0.5)
    place(out, norm(body), 0, 0.5)
    place(out, norm(stop), n(dur), 1.0)
    return out


def landing(size):
    """A robot from a long way up, on steel."""
    return norm(mix((drive(thump(130 - 45 * size, 44 - 14 * size, 0.7, glide=0.06, decay=0.11 + 0.11 * size, click=0.4), 1.8), 1.0),
                    (metal(260 - 120 * size, 0.6, decay=0.08 + 0.05 * size, ratios=(1, 1.47, 2.2, 3.4, 5.1)), 0.35),
                    (burst(0.10, 160, 3800, 0.001, 0.022 + 0.02 * size), 0.5)))


def clank(base, loud=1.0):
    """The ball, on the deck."""
    return norm(mix((thump(260, 90, 0.16, glide=0.02, decay=0.035, click=0.4), 1.0), (metal(base, 0.5, decay=0.09, ratios=(1, 1.52, 2.61, 3.9)), 0.7 * loud), (burst(0.02, 1200, 9000, 0.0002, 0.004), 0.5)))


def compose():
    m = Mix()
    b = BEATS

    # 1. Rain on a helmet. An eye that won't start, then does.
    for side in (-1, 1):
        wet = mul(rain(at(b["rows"][0]), 0.20), seg([(0, 0), (0.5, 1), (at(b["rows"][0]) - 0.35, 1), (at(b["rows"][0]), 0)], at(b["rows"][0])))
        m.add(wet, 0, 1.0, side * 0.8, hall=0.05)
    dur = at(b["overlord"])
    low = mix((osc(41.2, dur), 1.0), (svf(supersaw(82.4, dur, R, 3), seg([(0, 90), (dur, 420)], dur, "exp"), 0.8), 0.5))
    m.add(mul(norm(low), seg([(0, 0), (1.2, 0.35), (dur - 0.05, 1), (dur, 0)], dur)), 0, 0.42, hall=0.1)
    spark = norm(mix((burst(0.05, 2500, 12000, 0.0003, 0.01), 1.0), (mul(osc(120, 0.09, "square"), perc(0.09, 0.001, 0.03)), 0.4)))
    m.add(spark, at(b["flicker"]), 0.5, -0.15, hall=0.3)
    m.add(spark, at(b["dies"]), 0.3, -0.1, hall=0.3)
    m.add(spark, at(b["wakes"]), 0.55, -0.15, hall=0.3)
    m.add(servo(210, 860, 0.5), at(b["wakes"]), 0.15, hall=0.35)
    m.add(bell(hz(81), 0.9, decay=0.35, bright=0.3), at(b["wakes"]) + 0.32, 0.22, hall=0.5)

    # 2. Boots, nearer each time, and the puddle.
    for k, f in enumerate(b["boots"]):
        m.add(boot(), at(f), 0.5 + 0.14 * k, -0.45 + 0.3 * k, hall=0.3)
        m.add(splash(0.7 + 0.2 * k), at(f) + 0.015, 0.26 + 0.09 * k, -0.45 + 0.3 * k, hall=0.15)
        m.add(servo(420 - 30 * k, 300 - 20 * k, 0.16), at(f) - 0.17, 0.09, -0.45 + 0.3 * k, hall=0.2)

    # 3. Row after row of red eyes. Then his.
    for k, f in enumerate(b["rows"]):
        m.add(lamp_on(), at(f), 0.32 + 0.05 * k, (-1) ** k * (0.85 - 0.08 * k), hall=0.5)
    braam = stab([26, 33, 38, 45], 1.5, [(0, 160), (0.09, 2300), (0.5, 900), (1.5, 160)], [(0, 0), (0.02, 1), (0.35, 0.8), (1.5, 0)], scoop=2.5, voices=6)
    sub = mul(osc(seg([(0, 62), (0.7, 31), (1.5, 29)], 1.5, "exp"), 1.5), perc(1.5, 0.004, 0.55))
    m.add(drive(mix((braam, 0.85), (sub, 0.8)), 1.7), at(b["overlord"]), 0.62, hall=0.45)
    m.add(game.s_roar(), at(b["overlord"]) + 0.05, 0.34, 0.1, hall=0.5)

    # 4. The charge, on the drums. Time stops at the top of the leap, and snaps back.
    go = at(b["charge"])
    for k in range(9):
        t = go + k * 3 / FPS
        if t < at(b["freeze"]):
            m.add(kit_kick() if k % 2 == 0 else kit_snare(), t, 0.62, hall=0.12)
    run = (38, 38, 50, 38, 41, 38, 48, 45, 38, 38, 50, 38)
    for k in range(12):
        t = go + k * 3 / FPS
        if not at(b["freeze"]) <= t < at(b["thaw"]):
            m.add(pluck(run[k], 1500 + 260 * k), t, 0.42, 0.25 * (-1) ** k, hall=0.08)
    whine = mul(fm(seg([(0, 420), (0.6, 780)], 0.62, "exp"), 2.01, 3.0, 0.62), seg([(0, 0), (0.08, 1), (0.55, 1), (0.62, 0)], 0.62))
    m.add(norm(svf(whine, 1500, 1.1, "bp")), go, 0.26, 0.2, hall=0.1)
    for k, f in enumerate(b["muzzle"]):
        m.add(game.s_cannon(), at(f), 0.5, (-0.6, 0.5, -0.2)[k], hall=0.2)
    m.add(game.s_whoosh(), go + 0.02, 0.5, -0.3, hall=0.1)
    freeze, thaw = at(b["freeze"]), at(b["thaw"])
    m.duck(freeze, thaw, 0.10)
    held = thaw - freeze + 0.05
    m.add(mul(norm(svf(supersaw(110, held, R, 5), 520, 1.4)), seg([(0, 0.9), (held * 0.6, 0.35), (held, 1)], held)), freeze, 0.22, hall=0.4)
    m.add(thump(70, 34, 0.4, decay=0.14, click=0), freeze + 0.02, 0.8, hall=0.3)
    m.add(list(reversed(sweep_noise(held, [(0, 5200), (held, 500)], q=1.1))), freeze, 0.10, hall=0.1)
    m.add(game.s_whoosh(), thaw - 0.05, 0.6, 0.3, hall=0.1)
    m.add(game.s_punch(), thaw + 0.05, 0.9, 0.1, hall=0.2)
    m.add(game.s_explode(), at(b["folds"]), 0.75, 0.2, hall=0.3)
    m.add(debris(0.5, 12, start=0.02, span=0.35), at(b["folds"]) + 0.06, 0.25, 0.4, hall=0.3)

    # 5. Something is above them. Nothing but its weight in the air, and necks that turn.
    m.cut(at(b["hush"]), fade=0.12)
    over = at(b["flick"]) - at(b["hush"]) - 0.12
    air = mix((osc(33, over), 1.0), (norm(svf(noise(over, R), 90, 0.9)), 0.8))
    m.add(mul(norm(air), seg([(0, 0), (at(b["shadow"]) - at(b["hush"]) + 0.35, 1), (over * 0.8, 0.8), (over, 0)], over)), at(b["hush"]), 0.55, hall=0.1)
    for k, f in enumerate(b["heads"]):
        m.add(servo(330 + 70 * k, 520 + 90 * k, 0.17), at(f), 0.17, (-0.7, 0.6, -0.2, 0.25)[k], hall=0.35)
    for k, (dt, g) in enumerate(((0, 1), (0.13, 0.55), (0.21, 0.3))):
        m.add(norm(mix((metal(640 + 90 * k, 0.3, decay=0.05), 1.0), (burst(0.03, 900, 6000, 0.0004, 0.006), 0.5))), at(b["gun"]) + dt, 0.3 * g, 0.35, hall=0.4)

    # 6. The flick. It comes at us, screaming, and meets the glass.
    flick, smack = at(b["flick"]), at(b["smack"])
    skin = mul(svf(noise(0.22, R), seg([(0, 380), (0.22, 900)], 0.22, "exp"), 3.0, "bp"), seg([(0, 0), (0.16, 1), (0.22, 0)], 0.22))
    m.add(norm(skin), flick - 0.24, 0.12, hall=0.1)
    m.add(game.s_flick(), flick, 2.4, hall=0.35)
    m.add(thump(150, 38, 0.5, glide=0.03, decay=0.12, click=0.6), flick, 1.15, hall=0.2)
    fly = smack - flick
    grow = [((i / max(1, n(fly) - 1)) ** 2.2) for i in range(n(fly))]
    f = vibrato(seg([(0, 520), (fly, 1500)], fly, "exp"), fly, rate=13, depth=0.05)
    yell = svf(mix((osc(f, fly, "square"), 0.5), (osc([v * 1.5 for v in f], fly, "saw"), 0.25)), 2600, 1.0)
    m.add(mul(norm(yell), grow), flick, 0.34, -0.1, hall=0.1)
    m.add(mul(sweep_noise(fly, [(0, 300), (fly, 4200)], q=0.9), grow), flick, 0.5, hall=0.05)
    glass = modal([(1870, 1.0, 0.05), (2790, 0.7, 0.04), (4130, 0.5, 0.03), (6200, 0.3, 0.02)], 0.3)
    m.add(norm(mix((thump(165, 48, 0.4, glide=0.03, decay=0.08, click=0.7), 1.0), (norm(glass), 0.45), (burst(0.05, 700, 8000, 0.0003, 0.012), 0.6))),
          smack, 1.6, hall=0.12)
    slip = at(b["black"]) - at(b["slide"])
    stick = [0.55 + 0.45 * math.copysign(1, math.sin(2 * math.pi * 27 * i / RATE)) for i in range(n(slip))]
    rub = svf(osc(vibrato(seg([(0, 1150), (slip, 640)], slip, "exp"), slip, rate=9, depth=0.03), slip, "saw"), 1900, 2.2, "bp")
    m.add(mul(mul(norm(rub), svf(stick, 260, 0.7)), seg([(0, 0), (0.03, 1), (slip * 0.8, 0.7), (slip, 0)], slip)), at(b["slide"]), 0.2, hall=0.1)

    # 7. The dark again. Something small wakes up in it, and is pulled back.
    m.cut(at(b["black"]), fade=0.03)
    opens, grab, let_go = at(b["opens"]), at(b["grab"]), at(b["release"])
    start, there = at(191), at(226)
    dark = there - start
    for side in (-1, 1):
        m.add(mul(rain(dark, 0.06), seg([(0, 0), (0.25, 1), (dark - 0.1, 1), (dark, 0)], dark)), start, 1.0, side * 0.8, hall=0.05)
    m.add(mul(osc(36.7, dark), seg([(0, 0), (0.3, 0.5), (dark - 0.2, 1), (dark, 0)], dark)), start, 0.22, hall=0)
    m.add(game.s_shockWake(), opens - 0.06, 1.5, hall=0.25)
    for k, f in enumerate(b["looks"]):
        m.add(servo((520, 700)[k], (760, 480)[k], 0.09), at(f), 0.10, (-0.35, 0.35)[k], hall=0.25)
    m.add(game.say((0.0, 0.05, [(0, 900), (0.05, 1240)], 0.8), (0.07, 0.09, [(0, 1180), (0.09, 1020)], 0.7), dur=0.2), at(b["looks"][1]) + 0.03, 0.17, 0.3, hall=0.25)
    for dt in (0.0, 0.035):
        m.add(game.tick(1900), at(202) + dt, 0.16, hall=0.2)
    m.add(game.s_shockGrab(), grab, 1.5, hall=0.2)
    # Each change of colour is a change of gear, and the bass climbs along.
    for f, note, loud in ((196, 38, 0.6), (200, 38, 0.6), (204, 41, 0.8), (207, 43, 1.0), (210, 43, 0.8), (213, 45, 1.1), (215, 45, 0.8), (217, 48, 1.0), (218.5, 49, 1.05)):
        m.add(pluck(note, 700 + 60 * (f - 195)), at(f), 0.30 * loud, hall=0.12)
    m.add(game.s_shockCharge2(), at(b["gold"]) - 0.02, 1.7, -0.1, hall=0.2)
    m.add(game.s_shockCharge3(), at(b["magenta"]) - 0.02, 1.5, 0.1, hall=0.25)
    for k in range(5):
        m.add(game.s_shockCrackle(), at(214.5 + 1.2 * k), 0.7 + 0.12 * k, R.uniform(-0.6, 0.6), hall=0.2)
    pull = let_go - grab
    creak = svf(osc(vibrato(seg([(0, 190), (pull, 410)], pull, "exp"), pull, rate=21, depth=0.035), pull, "saw"), 1300, 3.0, "bp")
    m.add(mul(norm(creak), seg([(0, 0), (0.1, 0.5), (pull - 0.02, 1), (pull, 0)], pull)), grab, 0.09, hall=0.1)
    climb = seg([(0, 0), (pull * 0.5, 0.25), (pull - 0.02, 1), (pull, 0)], pull)
    m.add(mul(sweep_noise(pull, [(0, 400), (pull, 7000)], q=1.4), climb), grab, 0.24, hall=0.15)
    m.add(mul(norm(svf(supersaw([hz(50) * 2 ** (i / n(pull)) for i in range(n(pull))], pull, R, 5), seg([(0, 300), (pull, 4200)], pull, "exp"), 1.2)), climb), grab, 0.20, hall=0.2)
    m.add(game.s_shockLaunch(), let_go, 1.75, hall=0.3)
    m.add(thump(120, 36, 0.5, glide=0.04, decay=0.13, click=0.4), let_go, 0.8, hall=0.2)

    # 8. Four robots and a pair of boots. A whistle; it lands. It has a look, they have a look.
    m.duck(there, LENGTH, 0.22, fade=0.05)
    drop, boom = at(b["clank"][0]), at(b["boom"])
    fall = drop - there + 0.12
    m.add(mul(osc(vibrato(seg([(0, 2300), (fall, 980)], fall, "exp"), fall, rate=17, depth=0.02), fall), seg([(0, 0), (fall * 0.8, 1), (fall, 0)], fall)), there - 0.12, 0.15, -0.5, hall=0.3)
    low = boom - there
    m.add(mul(norm(svf(noise(low, R), 160, 0.8)), seg([(0, 0), (0.2, 1), (low - 0.02, 1), (low, 0)], low)), there, 0.10, hall=0.1)
    for k, (f, g) in enumerate(zip(b["clank"], (0.85, 0.46, 0.26))):
        m.add(clank(520 + 90 * k), at(f), g, (-0.45, -0.15, 0.0)[k], hall=0.35)
    roll = 0.22
    m.add(mul(svf(noise(roll, R), 620, 2.4, "bp"), seg([(0, 0.6), (roll, 0)], roll)), at(b["clank"][2]) + 0.02, 0.30, 0.05, hall=0.15)
    m.add(game.say((0.0, 0.09, [(0, 310), (0.09, 430)], 1.0), dur=0.12), at(237.5), 0.16, -0.55, hall=0.35)                 # one of them: hm?
    peek = at(b["peek"])
    m.add(game.servo(300, 1000, 0.05), peek - 0.01, 0.14, 0.05, hall=0.2)
    m.add(game.say((0.0, 0.07, [(0, 760), (0.07, 1180)], 0.9), (0.10, 0.12, [(0, 1050), (0.05, 1500), (0.12, 1420)], 1.0), dur=0.26), peek + 0.02, 0.34, 0.05, hall=0.3)
    for k, (f, note) in enumerate(((241.8, 520), (242.6, 380), (243.1, 610))):                                                # and they jump
        m.add(game.say((0.0, 0.06, [(0, note), (0.03, note * 1.7), (0.06, note * 1.3)], 1.0), dur=0.08), at(f), 0.13, (-0.7, 0.6, 0.75)[k], hall=0.35)
    for f, a, z, pan in ((242.2, 560, 820, -0.2), (246.0, 820, 520, 0.2), (249.8, 560, 640, 0.05)):
        m.add(servo(a, z, 0.08), at(f), 0.10, pan, hall=0.25)
    m.add(game.say((0.0, 0.06, [(0, 1500), (0.06, 1500)], 0.9), (0.08, 0.10, [(0, 1120), (0.10, 1160)], 1.0), dur=0.2), at(247.6), 0.26, 0.1, hall=0.3)   # hel-lo
    for dt in (0.0, 0.03):
        m.add(game.tick(1700), at(b["blink"]) - 0.01 + dt, 0.30, hall=0.25)
    m.cut(boom - 0.015, fade=0.012)
    m.add(game.s_shockHit(), boom, 1.9, hall=0.35)
    m.add(game.s_bigExplode(), boom, 0.9, hall=0.35)
    m.add(drive(mul(osc(seg([(0, 95), (0.5, 30), (1.4, 26)], 1.4, "exp"), 1.4), perc(1.4, 0.003, 0.42)), 1.8), boom, 0.85, hall=0.1)
    for side in (-1, 1):
        m.add(mul(game.arcing(0.45), seg([(0, 1), (0.2, 0.6), (0.45, 0)], 0.45)), boom + 0.01, 0.30, side * 0.8, hall=0.25)
    for k, yelp in enumerate((game.s_botYelp1, game.s_botYelp2, game.s_botYelp3)):
        m.add(yelp(), boom + 0.05 + 0.04 * k, 0.55, (-0.8, 0.7, -0.3)[k], hall=0.4)

    # 9. White: ears ringing. Then light, and a hand that opens. Bb, C, and home to D.
    white, thumb, title = at(b["white"]), at(b["thumb"]), at(b["title"])
    ringing = mix((osc(3520, 1.1), 1.0), (osc(3533, 1.1), 0.7))
    m.add(mul(norm(ringing), seg([(0, 0), (0.12, 1), (1.1, 0)], 1.1)), white - 0.1, 0.045, hall=0.2)
    first, turn = white - 0.05, at(b["fingers"][3])
    long = turn - first + 0.25
    brass(m, [34, 46, 53, 58, 62, 65], first, long, [(0, 180), (long * 0.8, 1500), (long, 1100)], [(0, 0), (long * 0.75, 1), (long - 0.2, 0.9), (long, 0)], 0.20)
    m.add(sung([58, 62, 65, 70], long, [(0, 0), (long * 0.8, 1), (long, 0)]), first, 0.16, hall=0.6)
    long = title - turn + 0.12
    brass(m, [36, 48, 55, 60, 64, 67], turn, long, [(0, 700), (long * 0.9, 3400), (long, 2600)], [(0, 0), (0.12, 0.75), (long - 0.12, 1), (long, 0)], 0.26)
    m.add(sung([60, 64, 67, 72], long, [(0, 0), (0.2, 0.7), (long - 0.1, 1), (long, 0)]), turn, 0.20, hall=0.6)
    for k, f in enumerate([b["thumb"]] + b["fingers"]):
        m.add(knuckle(k), at(f) - 0.04, 0.42 + (0.12 if k == 0 else 0.0), (0.6, -0.1, 0.05, -0.3, -0.5)[k], hall=0.3)
    shine = title - at(262)
    m.add(mul(list(reversed(sweep_noise(shine, [(0, 9000), (shine, 1500)], q=0.8))), seg([(0, 0), (shine * 0.85, 0.7), (shine, 0)], shine)), at(262), 0.07, hall=0.4)
    for f, size, pan in zip(b["lands"], (1.0, 0.25, 0.4, 0.55), (0.5, -0.6, 0.25, -0.3)):
        m.add(game.s_whoosh(), at(f) - 0.17, 0.30 + 0.2 * size, pan, hall=0.1)
        m.add(landing(size), at(f), 0.62 + 0.36 * size, pan, hall=0.35)
        m.add(debris(0.4, round(5 + 9 * size), start=0.02, span=0.3), at(f) + 0.03, 0.16, pan, hall=0.3)
    m.add(game.s_botHeavy(), at(b["lands"][0]) + 0.22, 0.75, 0.55, hall=0.3)
    m.add(game.s_botReady(), at(b["lands"][3]) + 0.14, 0.8, -0.35, hall=0.3)
    buzz = 0.62
    rotor = svf(osc(seg([(0, 190), (buzz * 0.6, 128), (buzz, 132)], buzz, "exp"), buzz, "saw"), 1500, 1.0)
    m.add(mul(mul(norm(rotor), osc(31, buzz)), seg([(0, 0), (buzz * 0.35, 1), (buzz, 0.15)], buzz)), at(b["drone"]), 0.17, -0.8, hall=0.2)
    # The little one bounces up to the front, in tune, and the chord lands with it.
    for f, note, g in zip(b["ball"], (81, 86, 90), (0.34, 0.30, 0.27)):
        m.add(clank(640), at(f), 0.6 * g, 0.05, hall=0.3)
        m.add(bell(hz(note), 0.7, decay=0.22, bright=0.35), at(f), g, 0.05, hall=0.5)
    rest = LENGTH - title
    brass(m, [38, 45, 50, 57, 62, 66, 69], title, rest, [(0, 600), (0.05, 5200), (0.6, 2400), (rest, 380)], [(0, 0), (0.012, 1), (0.5, 0.72), (rest * 0.7, 0.35), (rest, 0)], 0.40, scoop=1.0)
    m.add(sung([62, 66, 69, 74], rest, [(0, 0), (0.1, 1), (rest * 0.6, 0.6), (rest, 0)]), title, 0.22, hall=0.6)
    m.add(drive(thump(74, 32, 1.4, glide=0.08, decay=0.42, click=0.3), 1.6), title, 0.95, hall=0.3)
    m.add(norm(mul(svf(noise(1.6, R), 5200, 0.6, "hp"), perc(1.6, 0.002, 0.34))), title, 0.12, hall=0.4)
    for k, note in enumerate((86, 90, 93, 98)):
        m.add(bell(hz(note), 1.5, decay=0.55, bright=0.3), title + 0.02 + 0.055 * k, 0.17, -0.5 + 0.33 * k, hall=0.6)
    m.add(game.say((0.0, 0.07, [(0, 980), (0.07, 1480)], 0.9), (0.10, 0.15, [(0, 1320), (0.07, 2100), (0.15, 1960)], 1.0), dur=0.3), title + 0.26, 0.20, 0.05, hall=0.4)
    return m.render()


def write(path, channels):
    pcm = array("h", (int(max(-1, min(1, v)) * 32767) for pair in zip(*channels) for v in pair))
    if sys.byteorder == "big":
        pcm.byteswap()
    with wave.open(str(path), "wb") as f:
        f.setnchannels(2)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(pcm.tobytes())


if __name__ == "__main__":
    R.seed(7)
    if sys.argv[1] == "--wav":
        write(sys.argv[2], compose())
    else:
        with tempfile.TemporaryDirectory() as folder:
            write(Path(folder) / "intro.wav", compose())
            OUT.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", sys.argv[1], "-i", f"{folder}/intro.wav", "-map", "0:v", "-map", "1:a",
                            "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-t", str(LENGTH), "-movflags", "+faststart", str(OUT)], check=True)
        print(OUT, OUT.stat().st_size // 1024, "KB")
