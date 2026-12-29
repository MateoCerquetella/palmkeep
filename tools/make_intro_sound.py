#!/usr/bin/env python3
"""The opening film's sound: rain, boots, forty red eyes coming on, a charge, a shadow, a flick.

Built from the game's own sounds (make_sounds.py), so the film sounds like the game. BEATS are the film's frames
(tools/assets/render_film.py prints them): change one there, change it here.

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
FPS, FRAMES = 24, 216

BEATS = {
    "flicker": 9, "dies": 12, "wakes": 19,
    "boots": [43, 49, 55, 61],
    "rows": [70, 73, 76, 78, 80, 82, 84, 85], "overlord": 89,
    "charge": 97, "muzzle": [101, 104, 107], "freeze": 111, "thaw": 118, "folds": 122,
    "hush": 133, "shadow": 137, "heads": [144, 148, 151, 154], "gun": 157,
    "flick": 167, "smack": 178, "slide": 184, "black": 190,
    "stage": 191, "title": 199,
}
LENGTH = FRAMES / FPS


def at(frame):
    return (frame - 1) / FPS


class Mix:
    """Two channels and a hall they both ring in."""

    def __init__(self):
        self.dry = [[0.0] * n(LENGTH) for _ in range(2)]
        self.wet = [[0.0] * n(LENGTH) for _ in range(2)]

    def add(self, sound, t, gain=1.0, pan=0.0, hall=0.15):
        """pan: -1 left ... 1 right."""
        a = (pan + 1) * math.pi / 4
        for k, g in enumerate((math.cos(a), math.sin(a))):
            place(self.dry[k], sound, n(t), gain * g * 1.2)
            if hall:
                place(self.wet[k], sound, n(t), gain * g * hall)

    def duck(self, start, end, to, fade=0.03):
        """Everything so far goes quiet between two moments."""
        env = seg([(0, 1), (max(0, start - fade), 1), (start, to), (end, to), (min(end + fade, LENGTH), 1), (LENGTH, 1)], LENGTH)
        self.dry = [mul(c, env) for c in self.dry]
        self.wet = [mul(c, env) for c in self.wet]

    def cut(self, t, fade=0.02):
        """Everything so far stops, its ringing too."""
        env = seg([(0, 1), (t, 1), (t + fade, 0), (LENGTH, 0)], LENGTH)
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
        tail = seg([(0, 1), (LENGTH - 0.35, 1), (LENGTH, 0)], LENGTH)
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

    # 7. Black. Then the board, and the name.
    m.cut(at(b["black"]), fade=0.03)
    rest = LENGTH - at(b["stage"])
    for side in (-1, 1):
        m.add(mul(rain(rest, 0.13), seg([(0, 0), (0.4, 1), (rest, 1)], rest)), at(b["stage"]), 1.0, side * 0.8, hall=0.05)
    pad = stab([38, 45, 50, 57, 62, 66], rest, [(0, 220), (rest * 0.6, 1500), (rest, 700)], [(0, 0), (0.35, 0.8), (rest * 0.75, 1), (rest, 0.2)], voices=5)
    m.add(pad, at(b["stage"]), 0.3, hall=0.5)
    title = at(b["title"])
    m.add(drive(thump(74, 32, 0.9, glide=0.08, decay=0.3, click=0.25), 1.6), title, 0.7, hall=0.3)
    for k, note in enumerate((74, 78, 81, 86)):
        m.add(bell(hz(note), 0.9, decay=0.4, bright=0.3), title + 0.03 * k, 0.15, -0.5 + 0.33 * k, hall=0.6)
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
