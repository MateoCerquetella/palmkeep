#!/usr/bin/env python3
"""Synthesizes Palmkeep's three music loops into Palmkeep/Resources/Sounds/ (mono, 44.1 kHz, 16-bit):

  music_menu.wav      chill atmospheric synthwave: warm pads, sub bass, echoing 16th arpeggio,
                      a soft keys melody in the second half (A minor, 76 bpm, 16 bars, ~50 s)
  music_battle.wav    driving darksynth: four-on-the-floor kick, snare/clap, hats, pumping
                      16th bass, pads, arpeggio and a lead hook (A minor, 120 bpm, 24 bars, 48 s)
  music_overtime.wav  the battle's key and hook, faster and denser: offbeat chord stabs,
                      harder bass, doubled lead (A minor, 140 bpm, 16 bars, ~27 s)

Original compositions, pure standard library (DSP in tools/synth.py), deterministic. Every loop
is bar-exact: notes, echoes and reverb ringing past the loop end are folded back onto the start
(the circular equivalent of playing the loop forever), and the sidechain pump is periodic in the
loop, so the end joins the start without a click or a gap. Takes a couple of minutes:
    python3 tools/make_music.py                 # all three
    python3 tools/make_music.py battle          # just one
    python3 tools/make_music.py --out DIR
"""
import math
import random
import sys
from functools import lru_cache
from pathlib import Path

sys.dont_write_bytecode = True  # no __pycache__ in tools/
sys.path.insert(0, str(Path(__file__).resolve().parent))
from synth import (RATE, adsr, db, drive, echo_wet, fm, hz, loudness, mix, mul, n, noise, norm, osc,  # noqa: E402
                   perc, place, reverb_wet, seg, supersaw, svf, vibrato, write_wav)

OUT = Path(__file__).resolve().parent.parent / "Palmkeep" / "Resources" / "Sounds"
R = random.Random(11)

# ----------------------------------------------------------------------------- instruments
# Cached: a loop reuses the same few notes many times.


@lru_cache(maxsize=None)
def kick(weight=1.0):
    d = 0.42
    f = seg([(0, 185), (0.03, 58), (d, 44)], d, "exp")
    body = drive(mul(osc(f, d), perc(d, 0.0008, 0.11 * weight)), 1.8)
    click = mul(svf(noise(0.01, R), 3500, 0.7, "hp"), perc(0.01, 0.0002, 0.0018))
    return norm(mix((body, 1.0), (click, 0.3)))


@lru_cache(maxsize=None)
def snare():
    d = 0.32
    body = mul(osc(seg([(0, 240), (0.03, 190)], d, "exp"), d), perc(d, 0.0005, 0.045))
    rattle = norm(mul(svf(noise(d, R), 2200, 0.6, "bp"), perc(d, 0.0005, 0.09)))
    sizzle = norm(mul(svf(noise(d, R), 6500, 0.7, "hp"), perc(d, 0.0005, 0.05)))
    return norm(mix((body, 0.8), (rattle, 0.9), (sizzle, 0.35)))


@lru_cache(maxsize=None)
def clap():
    d = 0.25
    src = svf(noise(d, R), 1300, 1.4, "bp")
    env = [0.0] * n(d)
    for k, t0 in enumerate((0.0, 0.011, 0.022)):
        for i, v in enumerate(perc(0.012, 0.0003, 0.004)):
            env[n(t0) + i] += v
    tail = perc(d, 0.0003, 0.06)
    env = [a + 0.7 * b * (i > n(0.022)) for i, (a, b) in enumerate(zip(env, tail))]
    return norm(mul(src, env))


@lru_cache(maxsize=None)
def hat(open_=False):
    d = 0.3 if open_ else 0.06
    metal = [0.0] * n(d)
    for f in (317, 465, 540, 805, 1050, 1487):
        metal = [a + b for a, b in zip(metal, osc(f * 1.7, d, "square", R.random()))]
    src = mix((norm(metal), 0.5), (noise(d, R), 1.0))
    src = svf(svf(src, 7500, 0.8, "hp"), 13000, 0.7)
    return norm(mul(src, perc(d, 0.0004, 0.09 if open_ else 0.014)))


@lru_cache(maxsize=None)
def crash():
    d = 2.4
    src = svf(svf(noise(d, R), 3500, 0.7, "hp"), 11000, 0.7)
    return norm(mul(src, perc(d, 0.001, 0.7)))


@lru_cache(maxsize=None)
def riser(d):
    src = svf(noise(d, R), seg([(0, 400), (d, 9000)], d, "exp"), 2.2, "bp")
    amp = [v * v for v in seg([(0, 0), (d * 0.97, 1), (d, 0)], d)]
    return norm(mul(src, amp))


@lru_cache(maxsize=None)
def bass(midi, d, cut=1800.0, sub=0.8):
    f = hz(midi)
    src = mix((osc(f, d, "saw"), 1.0), (osc(f * 1.006, d, "saw", 0.37), 0.7))
    src = svf(src, seg([(0, cut), (0.07, cut * 0.3), (d, cut * 0.25)], d, "exp"), 1.5)
    src = mix((drive(norm(src), 1.6), 1.0), (osc(f, d), sub))
    return norm(mul(src, adsr(d, 0.003, 0.08, 0.75, 0.02)))


@lru_cache(maxsize=None)
def sub_bass(midi, d):
    f = hz(midi)
    src = mix((osc(f, d), 1.0), (svf(osc(f, d, "tri"), 400, 0.7), 0.4))
    return norm(mul(src, adsr(d, 0.08, 0.5, 0.85, 0.3)))


@lru_cache(maxsize=None)
def pad(chord, d, cut=1500.0, attack=0.5, release=0.8, voices=4):
    acc = [0.0] * n(d)
    for m in chord:
        acc = [a + b for a, b in zip(acc, supersaw(hz(m), d, R, voices, 0.011))]
    acc = svf(acc, cut, 0.8)
    return norm(mul(acc, adsr(d, attack, 1.0, 0.9, release)))


@lru_cache(maxsize=None)
def chord_stab(chord, d, cut=3000.0):
    acc = [0.0] * n(d)
    for m in chord:
        acc = [a + b for a, b in zip(acc, supersaw(hz(m), d, R, 5, 0.014))]
    acc = svf(acc, seg([(0, cut * 2), (d, cut * 0.4)], d, "exp"), 1.2)
    return norm(mul(acc, adsr(d, 0.002, 0.05, 0.5, 0.03)))


@lru_cache(maxsize=None)
def pluck(midi, cut, d=0.3):
    f = hz(midi)
    src = mix((osc(f, d, "saw"), 1.0), (osc(f * 1.004, d, "square", 0.2), 0.5))
    src = svf(src, seg([(0, cut * 4), (0.06, cut), (d, cut * 0.7)], d, "exp"), 1.8)
    return norm(mul(src, mul(perc(d, 0.002, 0.08), adsr(d, 0.001, 1, 1, 0.03))))


@lru_cache(maxsize=None)
def lead(midi, d, cut=3200.0):
    f = vibrato(hz(midi), d, rate=5.6, depth=0.0045, delay=0.18)
    src = mix((supersaw(f, d, R, 3, 0.007), 1.0), (osc(f, d, "square", 0.1), 0.35))
    src = svf(src, cut, 1.0)
    return norm(mul(src, adsr(d, 0.012, 0.25, 0.75, min(0.08, d * 0.3))))


@lru_cache(maxsize=None)
def keys(midi, d):
    """Soft FM electric-piano / glass lead for the menu melody."""
    f = vibrato(hz(midi), d, rate=5.0, depth=0.003, delay=0.25)
    ix = [0.25 + 1.2 * v for v in perc(d, 0.002, 0.25)]
    src = mix((fm(f, 1.0, ix, d), 1.0), (osc([v * 2 for v in f], d), 0.12))
    return norm(mul(src, adsr(d, 0.01, 0.4, 0.6, min(0.25, d * 0.4))))


# ----------------------------------------------------------------------------- arrangement

class Song:
    def __init__(self, bpm, bars, tail=6.0):
        self.beat = 60.0 / bpm
        self.bar = 4 * self.beat
        self.bars = bars
        self.N = n(bars * self.bar)
        self.size = self.N + n(tail)
        self.bus = {k: [0.0] * self.size for k in ("drums", "bass", "synth", "rev", "echo")}

    def at(self, bar, beat=0.0):
        return n(bar * self.bar + beat * self.beat)

    def add(self, bus, pos, sig, gain=1.0, rev=0.0, dly=0.0):
        place(self.bus[bus], sig, pos, gain)
        if rev:
            place(self.bus["rev"], sig, pos, gain * rev)
        if dly:
            place(self.bus["echo"], sig, pos, gain * dly)

    def render(self, kicks, duck=0.5, release=0.16, rev=(0.75, 0.86, 0.35), rev_gain=1.0, echo_time=0.75,
               echo_fb=0.4, echo_gain=0.5, glue=1.4, lufs=-14.0):
        """Mix the buses, fold the tail onto the start, master to about `lufs` (ungated K-weighted
        loudness), never above -1 dBFS peak."""
        # Sidechain pump, periodic over the loop so the seam stays continuous.
        g = [1.0] * self.N
        shape = [1.0 - duck * (min(1.0, i / n(0.004)) * math.exp(-i / (release * RATE))) for i in range(n(0.6))]
        for k in kicks:
            for i, s in enumerate(shape):
                j = (k + i) % self.N
                g[j] *= s
        pump = [g[i % self.N] for i in range(self.size)]
        ew = echo_wet(self.bus["echo"], echo_time * self.beat, echo_fb, 3200)
        rsrc = [a + 0.35 * b for a, b in zip(self.bus["rev"], ew)]
        rw = reverb_wet(rsrc, *rev)
        x = [d + p * (b + s + 0.8 * r * rev_gain) + e * echo_gain
             for d, b, s, r, e, p in zip(self.bus["drums"], self.bus["bass"], self.bus["synth"], rw, ew, pump)]
        x = svf(x, 28, 0.707, "hp")  # linear, so safe before the fold
        out = x[:self.N]
        for i in range(self.N, self.size):
            out[i % self.N] += x[i]
        out = drive(norm(out), glue)  # stateless glue saturation keeps the seam intact
        out = norm(out, 10 ** (-1 / 20))
        return mul(out, min(1.0, 10 ** ((lufs - loudness(out, len(out) / RATE)) / 20)))


A_MINOR = {  # bass root, pad voicing, arp tones
    "Am": (33, (57, 60, 64), (69, 72, 76, 81)),
    "F": (29, (57, 60, 65), (65, 69, 72, 77)),
    "C": (36, (55, 60, 64), (67, 72, 76, 79)),
    "G": (31, (55, 59, 62), (67, 71, 74, 79)),
    "Dm": (38, (57, 62, 65), (69, 74, 77, 81)),
    "E": (28, (56, 59, 64), (68, 71, 76, 80)),
}


def menu():
    s = Song(76, 16)
    prog = [  # two bars each: bass, pad voicing (lush 7ths/9ths)
        (33, (60, 64, 67, 71)), (29, (53, 57, 60, 64)), (36, (52, 55, 59, 64)), (31, (55, 59, 62, 64)),
        (33, (60, 64, 67, 71)), (29, (53, 57, 60, 64)), (38, (53, 57, 60, 64)), (28, (52, 57, 59, 64)),
    ]
    arp_order = [0, 1, 2, 3, 4, 3, 2, 1]
    for c, (root, voicing) in enumerate(prog):
        s.add("synth", s.at(2 * c), pad(voicing, 2 * s.bar + 0.8, 1300, 0.9, 1.0), 0.32, rev=0.9)
        s.add("bass", s.at(2 * c), sub_bass(root + 12, 2 * s.bar), 0.2)
    s.add("synth", s.at(15), pad((52, 56, 59, 62), s.bar + 0.8, 1300, 0.4, 1.0), 0.24, rev=0.9)  # Esus4 -> E7
    for bar in range(16):
        chord = (52, 56, 59, 62) if bar == 15 else prog[bar // 2][1]
        arp = [t + 12 for t in chord] + [chord[0] + 24]
        # the arp's filter breathes once per loop: closed at the seam, open in the middle
        cut = round(900 + 1700 * (0.5 - 0.5 * math.cos(2 * math.pi * bar / 16)), -2)
        for k in range(16):
            s.add("synth", s.at(bar, k * 0.25), pluck(arp[arp_order[k % 8]], cut, 0.35), 0.14 if k % 4 == 0 else 0.11,
                  rev=0.3, dly=0.9)
    # Drums: none for the first four bars, then a soft half-time groove.
    for bar in range(4, 16):
        s.add("drums", s.at(bar, 0), kick(1.3), 0.5)
        s.add("drums", s.at(bar, 2.5), kick(1.3), 0.3)
        if bar >= 8:
            s.add("drums", s.at(bar, 2), snare(), 0.22, rev=1.2)
        for e in range(8):
            s.add("drums", s.at(bar, e * 0.5), hat(), 0.05 if e % 2 else 0.025)
    s.add("drums", s.at(4), crash(), 0.06, rev=0.5)
    s.add("drums", s.at(15, 2), riser(2 * s.beat), 0.05, rev=0.6)
    melody = [  # (bar, beat, midi, beats)
        (8, 0, 76, 1.5), (8, 1.5, 74, 0.5), (8, 2, 72, 1), (8, 3, 74, 1), (9, 0, 76, 3), (9, 3, 79, 1),
        (10, 0, 81, 2), (10, 2, 79, 1), (10, 3, 76, 1), (11, 0, 72, 4),
        (12, 0, 74, 1.5), (12, 1.5, 76, 0.5), (12, 2, 77, 1), (12, 3, 76, 1), (13, 0, 74, 2), (13, 2, 72, 1),
        (13, 3, 69, 1), (14, 0, 71, 3), (14, 3, 72, 1), (15, 0, 71, 2), (15, 2, 68, 2),
    ]
    for bar, beat, m, length in melody:
        s.add("synth", s.at(bar, beat), keys(m, length * s.beat * 0.95), 0.2, rev=0.6, dly=0.6)
    kicks = [s.at(bar, b) for bar in range(4, 16) for b in (0, 2.5)]
    return s.render(kicks, duck=0.3, release=0.25, rev=(0.95, 0.9, 0.4), echo_time=0.75, echo_fb=0.45, echo_gain=0.45,
                    glue=1.1, lufs=-16.0)


def battle_hook(phrase):
    """Four bars of lead, in eighths: (start, midi, length)."""
    first = [(0, 76, 3), (3, 74, 1), (4, 72, 2), (6, 74, 2), (8, 76, 3), (11, 77, 1), (12, 76, 2), (14, 72, 2),
             (16, 79, 3), (19, 76, 1), (20, 74, 2), (22, 72, 2), (24, 74, 4), (28, 71, 2), (30, 67, 2)]
    second = [(0, 76, 3), (3, 74, 1), (4, 72, 2), (6, 74, 2), (8, 76, 3), (11, 77, 1), (12, 81, 2), (14, 79, 2),
              (16, 77, 3), (19, 76, 1), (20, 74, 2), (22, 77, 2), (24, 76, 4), (28, 71, 2), (30, 68, 2)]
    return first if phrase == 0 else second


def battle():
    s = Song(120, 24)
    prog = ["Am", "F", "C", "G", "Am", "F", "Dm", "E"] * 3
    bass_steps = [0, 0, 12, 0] * 4
    for bar, name in enumerate(prog):
        root, voicing, tones = A_MINOR[name]
        section = bar // 8
        s.add("synth", s.at(bar), pad(voicing, s.bar + 0.4, 1700, 0.15, 0.4), 0.2, rev=0.5)
        for k in range(16):
            accent = k % 4 == 2
            cut = 1500.0 if accent else 1000.0
            s.add("bass", s.at(bar, k * 0.25), bass(root + 12 + bass_steps[k], 0.115, cut), 0.36 if accent else 0.3)
        arp = [tones[i] for i in (0, 1, 2, 3, 2, 1, 2, 3, 0, 1, 2, 3, 2, 3, 1, 2)]
        cut = (1400.0, 900.0, 2200.0)[section]
        for k in range(16):
            s.add("synth", s.at(bar, k * 0.25), pluck(arp[k], cut, 0.22), 0.1 if section != 1 else 0.07, rev=0.2, dly=0.5)
        # drums
        for b in range(4):
            s.add("drums", s.at(bar, b), kick(), 0.7)
        for b in (1, 3):
            s.add("drums", s.at(bar, b), snare(), 0.42, rev=0.5)
            s.add("drums", s.at(bar, b), clap(), 0.25, rev=0.4)
        for k in range(16):
            s.add("drums", s.at(bar, k * 0.25), hat(), (0.09, 0.04, 0.12, 0.05)[k % 4])
        if section > 0:
            for b in range(4):
                s.add("drums", s.at(bar, b + 0.5), hat(True), 0.07)
        if bar % 8 == 7:  # fill into the next section
            for k in range(8):
                s.add("drums", s.at(bar, 2 + k * 0.25), snare(), 0.12 + 0.03 * k, rev=0.3)
            s.add("drums", s.at(bar), riser(s.bar), 0.12, rev=0.4)
        if bar % 8 == 0:
            s.add("drums", s.at(bar), crash(), 0.22, rev=0.4)
    for section in (1, 2):
        for phrase in (0, 1):
            bar0 = section * 8 + phrase * 4
            for start, m, length in battle_hook(phrase):
                pos = s.at(bar0, start * 0.5)
                d = length * 0.5 * s.beat * 0.92
                s.add("synth", pos, lead(m, d), 0.24, rev=0.35, dly=0.35)
                if section == 2:
                    s.add("synth", pos, lead(m + 12, d, 4200.0), 0.09, rev=0.4, dly=0.3)
    kicks = [s.at(bar, b) for bar in range(24) for b in range(4)]
    return s.render(kicks, duck=0.55, release=0.14, rev=(0.7, 0.84, 0.4), echo_time=0.75, echo_fb=0.35, echo_gain=0.35,
                    glue=1.8, lufs=-13.0)


def overtime():
    s = Song(140, 16)
    prog = ["Am", "F", "G", "E"] * 4
    hook = [(0, 76, 3), (3, 74, 1), (4, 72, 2), (6, 74, 2), (8, 76, 3), (11, 77, 1), (12, 76, 2), (14, 72, 2),
            (16, 74, 3), (19, 71, 1), (20, 74, 2), (22, 79, 2), (24, 76, 4), (28, 71, 2), (30, 68, 2)]
    for bar, name in enumerate(prog):
        root, voicing, tones = A_MINOR[name]
        half = bar // 8
        s.add("synth", s.at(bar), pad(voicing, s.bar + 0.3, 1400, 0.1, 0.3), 0.12, rev=0.4)
        for b in range(4):
            s.add("synth", s.at(bar, b + 0.5), chord_stab(voicing, 0.16, 3200.0), 0.2, rev=0.3, dly=0.2)
        for k in range(16):
            step = (0, 12, 0, 12, 0, 0, 12, 0, 0, 12, 0, 12, 0, 0, 12, 7)[k]
            s.add("bass", s.at(bar, k * 0.25), bass(root + 12 + step, 0.098, 2200.0), 0.33 if k % 2 else 0.3)
        arp = [tones[i] for i in (0, 2, 1, 3, 2, 0, 3, 1) * 2]
        for k in range(16):
            s.add("synth", s.at(bar, k * 0.25), pluck(arp[k] + 12 * (k % 8 == 7), 2400.0, 0.18), 0.08, rev=0.2, dly=0.4)
        for b in range(4):
            s.add("drums", s.at(bar, b), kick(0.9), 0.7)
        s.add("drums", s.at(bar, 2.75 if bar % 2 else 3.75), kick(0.9), 0.45)
        for b in (1, 3):
            s.add("drums", s.at(bar, b), snare(), 0.45, rev=0.45)
            s.add("drums", s.at(bar, b), clap(), 0.3, rev=0.35)
        for k in range(16):
            s.add("drums", s.at(bar, k * 0.25), hat(), (0.09, 0.05, 0.12, 0.06)[k % 4])
        for b in range(4):
            s.add("drums", s.at(bar, b + 0.5), hat(True), 0.06 + 0.02 * half)
        if bar % 4 == 0:
            s.add("drums", s.at(bar), crash(), 0.2 if bar % 8 == 0 else 0.1, rev=0.4)
        if bar % 8 == 7:
            for k in range(8):
                s.add("drums", s.at(bar, 2 + k * 0.25), snare(), 0.12 + 0.035 * k, rev=0.3)
            s.add("drums", s.at(bar), riser(s.bar), 0.14, rev=0.4)
    for phrase in (0, 1):
        bar0 = 8 + phrase * 4
        for start, m, length in hook:
            pos = s.at(bar0, start * 0.5)
            d = length * 0.5 * s.beat * 0.92
            s.add("synth", pos, lead(m, d, 3800.0), 0.24, rev=0.3, dly=0.3)
            s.add("synth", pos, lead(m + 12, d, 4500.0), 0.08 + 0.04 * phrase, rev=0.35, dly=0.25)
    kicks = [s.at(bar, b) for bar in range(16) for b in range(4)]
    return s.render(kicks, duck=0.55, release=0.12, rev=(0.6, 0.82, 0.4), echo_time=0.75, echo_fb=0.3, echo_gain=0.3,
                    glue=2.3, lufs=-12.5)


SONGS = {"menu": menu, "battle": battle, "overtime": overtime}

if __name__ == "__main__":
    args = sys.argv[1:]
    if "--out" in args:
        i = args.index("--out")
        OUT = Path(args[i + 1])
        del args[i:i + 2]
    for name in args or SONGS:
        R.seed(11)  # fresh RNG and note caches per song: each file renders the same whether alone or not
        for f in (kick, snare, clap, hat, crash, riser, bass, sub_bass, pad, chord_stab, pluck, lead, keys):
            f.cache_clear()
        x = SONGS[name]()
        write_wav(OUT / f"music_{name}.wav", x)
        print(f"music_{name:10s} {len(x) / RATE:5.1f}s  peak {db(max(abs(v) for v in x)):5.1f} dBFS"
              f"  seam step {abs(x[0] - x[-1]):.4f}")
