#!/usr/bin/env python3
"""The bosses' theme. It grows out of the bass line under the robots' charge in the opening film (make_intro_sound.py): one loop
for the fight, and a faster one for when the boss goes into Overdrive.

    python3 tools/make_boss_music.py [boss] [boss2]     # writes Palmkeep/Resources/Sounds/music_<name>.m4a (needs ffmpeg)
    python3 tools/make_boss_music.py --wav <folder>     # only the sound, as it is before it's encoded

Pure standard library, like the sounds. A loop is a whole number of AAC frames long, so nothing is added at the seam, and what
rings past its end is heard at its start.
"""
import math
import subprocess
import sys
import tempfile
from functools import lru_cache
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from make_intro_sound import sung, write  # noqa: E402
from make_sounds import R, blast, burst, metal, stab, sweep_noise, thump  # noqa: E402
from synth import RATE, band, drive, hz, mix, mul, n, noise, norm, osc, perc, reverb_wet, seg, supersaw, svf, vibrato  # noqa: E402

OUT = Path(__file__).resolve().parent.parent / "Palmkeep" / "Resources" / "Sounds"
AAC_FRAME = 1024

# D minor with a flat second in it. Eight bars: the chord, and the notes it's made of over its root.
CHORDS = [("D", 38, (0, 3, 7)), ("D", 38, (0, 3, 7)), ("Eb", 39, (0, 4, 7)), ("D", 38, (0, 3, 7)),
          ("Bb", 34, (0, 4, 7)), ("C", 36, (0, 4, 7)), ("Eb", 39, (0, 4, 7)), ("A", 33, (0, 4, 7))]
# The film's line, with a turn at the end of the bar; and the plain one for the chords it doesn't fit.
RIFF = (0, 0, 12, 0, 3, 0, 10, 7, 0, 0, 12, 0, 1, 3, 1, -2)
DRIVE = (0, 0, 12, 0, 7, 0, 12, 7, 0, 0, 12, 0, 7, 0, 12, 7)
# The tune: (note, sixteenths) for each bar.
TUNE = [[(62, 6), (63, 2), (65, 4), (62, 4)], [(57, 12), (60, 4)], [(63, 6), (62, 2), (60, 4), (58, 4)], [(57, 8), (62, 8)],
        [(62, 6), (65, 2), (70, 8)], [(67, 6), (64, 2), (60, 8)], [(70, 6), (67, 2), (63, 8)], [(64, 4), (61, 4), (57, 4), (61, 4)]]


class Loop:
    """Two channels that go round. Drums on one bus; all the rest on another, which gives way to the kick."""

    def __init__(self, bars, step):
        self.step, self.size = step, bars * 16 * step
        assert self.size % AAC_FRAME == 0, "not a whole number of AAC frames"
        self.bus = {name: [[0.0] * self.size for _ in range(2)] for name in ("drums", "drums hall", "music", "music hall")}
        self.kicks = []

    def add(self, sound, at, gain=1.0, pan=0.0, hall=0.0, bus="music"):
        """at: in sixteenths. sound: one channel, or two to put left and right."""
        both = sound if isinstance(sound, tuple) else None
        angle = (pan + 1) * math.pi / 4
        for k, side in enumerate((math.cos(angle), math.sin(angle))):
            x, g = (both[k], gain) if both else (sound, gain * side * math.sqrt(2))
            self.put(self.bus[bus][k], x, at, g)
            if hall:
                self.put(self.bus[bus + " hall"][k], x, at, g * hall)

    def put(self, buf, x, at, gain):
        i = round(at * self.step) % self.size
        while x:
            part = x[:self.size - i]
            buf[i:i + len(part)] = [a + b * gain for a, b in zip(buf[i:i + len(part)], part)]
            x, i = x[len(part):], 0

    def kick(self, at, gain=1.0):
        self.kicks.append((at, gain))
        self.add(kick(), at, 0.66 * gain, bus="drums")

    def render(self, warmth):
        duck = [1.0] * self.size
        dip = [1 - 0.72 * min(1, i / 60) * math.exp(-max(0, i - 60) / (0.085 * RATE)) for i in range(n(0.36))]
        for at, gain in self.kicks:
            i = round(at * self.step) % self.size
            for k, v in enumerate(dip):
                j = (i + k) % self.size
                duck[j] = min(duck[j], 1 - (1 - v) * gain)
        out = []
        for k in range(2):
            def ringing(name, size, decay):
                wet, lead = self.bus[name][k], n(3.5)       # the end of it is still in the air at the start
                return reverb_wet(wet[-lead:] + wet, size=size + 0.05 * k, decay=decay, damp=0.4)[lead:]
            music = [a + b for a, b in zip(self.bus["music"][k], ringing("music hall", 0.8, 0.85))]
            drums = [a + b for a, b in zip(self.bus["drums"][k], ringing("drums hall", 0.5, 0.78))]
            x = [d + m * g for d, m, g in zip(drums, music, duck)]
            out.append(svf(x[-4096:] + x, 27, 0.707, "hp")[4096:])
        top = max(sum(abs(v) for v in c) / len(c) for c in out) * 6.2       # by how loud it is, not by its one loudest moment
        return [drive([v / top for v in c], warmth) for c in out]


# ----------------------------------------------------------------------------- instruments

@lru_cache(None)
def kick():
    body = drive(thump(190, 46, 0.40, glide=0.042, decay=0.12, click=0.3), 2.3)
    return norm(mix((body, 1.0), (burst(0.014, 1500, 9500, 0.0002, 0.0034), 0.75), (thump(520, 190, 0.05, glide=0.012, decay=0.012, click=0), 0.35)))


@lru_cache(None)
def snare():
    """A slap, a rattle, and a room that's shut again at once."""
    body = mix((thump(265, 180, 0.2, glide=0.02, decay=0.055, click=0.3), 0.9), (burst(0.25, 1100, 9500, 0.0005, 0.055), 0.9))
    for k, dt in enumerate((0.0, 0.011, 0.021)):
        body = mix((body, 1.0), (burst(0.03, 1300, 6500, 0.0006, 0.006), 0.5 - 0.1 * k, dt))
    room = mul(band(noise(0.2, R), 500, 6000), seg([(0, 0), (0.01, 1), (0.13, 0.5), (0.17, 0.35), (0.2, 0)], 0.2))
    return drive(norm(mix((body, 1.0), (norm(room), 0.4, 0.012))), 1.6)


@lru_cache(None)
def hat(long):
    x = svf(noise(0.03 if not long else 0.16, R), 8200, 0.8, "hp")
    return norm(mul(x, perc(len(x) / RATE, 0.0004, 0.045 if long else 0.010)))


@lru_cache(None)
def anvil(k):
    """What the docks are made of, hit with something heavy."""
    return norm(mix((metal((410, 545, 300)[k], 0.5, decay=(0.06, 0.04, 0.09)[k], ratios=(1, 1.52, 2.34, 3.1, 4.7)), 1.0), (burst(0.02, 1500, 9000, 0.0002, 0.004), 0.5)))


@lru_cache(None)
def bass(note, bright, length=0.135):
    """Its weight in the middle, its teeth on both sides."""
    f = hz(note)
    shape = seg([(0, 0), (0.002, 1), (length * 0.72, 0.75), (length, 0)], length)
    under = osc(f / 2, length)

    def side(out):
        x = mix((osc(f, length, "saw"), 1.0), (osc(f * (1 + out), length, "saw", 0.31), 0.8), (osc(f * 2 * (1 - out), length, "square"), 0.35))
        x = svf(x, seg([(0, bright * 1.5), (0.06, bright * 0.55), (length, 260)], length, "exp"), 2.6)
        return mul(mix((drive(norm(x), 3.0), 0.8), (under, 0.30)), shape)
    return side(0.007), side(-0.009)


@lru_cache(None)
def growl(note, length, turns):
    """The same bass with a mouth: it opens `turns` times."""
    f = hz(note)
    x = drive(norm(mix((osc(f, length, "saw"), 1.0), (osc(f * 1.01, length, "square"), 0.7), (osc(f * 0.5, length, "saw"), 0.6))), 3.0)
    mouth = [300 + 1500 * (0.5 - 0.5 * math.cos(2 * math.pi * turns * i / n(length))) ** 1.5 for i in range(n(length))]
    x = mix((svf(x, mouth, 4.0, "bp"), 1.0), (svf(x, [2.6 * v for v in mouth], 5.0, "bp"), 0.55), (svf(x, 170, 0.8), 0.7))
    return norm(mul(drive(norm(x), 1.8), seg([(0, 0), (0.008, 1), (length * 0.85, 0.9), (length, 0)], length)))


def wide(make):
    """Two of it, each a little out with the other: one for each side."""
    return make(), make()


@lru_cache(None)
def hit(notes, length, bright):
    return wide(lambda: drive(stab(notes, length, [(0, bright * 0.5), (0.012, bright), (length, bright * 0.12)], [(0, 0), (0.004, 1), (length * 0.6, 0.55), (length, 0)], voices=5), 1.5))


@lru_cache(None)
def horn(note, length, bright):
    """Low brass, an octave under itself, that slides up into the note and leans on it."""
    def one():
        f = [hz(note) * p for p in seg([(0, 0.94), (0.045, 1.0), (length, 1.0)], length, "exp")]
        f = vibrato(f, length, 5.2, 0.006, delay=0.22)
        x = mix((supersaw(f, length, R, 5, 0.010), 1.0), (supersaw([v / 2 for v in f], length, R, 3, 0.008), 0.8))
        x = svf(x, seg([(0, bright * 0.22), (0.07, bright), (length, bright * 0.45)], length, "exp"), 1.3)
        return drive(norm(mul(x, seg([(0, 0), (0.018, 1), (max(0.03, length - 0.05), 0.82), (length, 0)], length))), 1.6)
    return wide(one)


@lru_cache(None)
def blip(note, bright):
    x = mix((osc(hz(note), 0.16, "square"), 0.7), (osc(hz(note) * 1.004, 0.16, "saw"), 0.6))
    return norm(mul(svf(x, seg([(0, bright), (0.06, bright * 0.3), (0.16, 500)], 0.16, "exp"), 2.0), perc(0.16, 0.0015, 0.045)))


def choir(notes, length):
    return wide(lambda: sung(notes, length, [(0, 0), (length * 0.12, 1), (length * 0.85, 0.9), (length, 0)]))


def braam(m, at, notes, gain, length=2.2):
    """The whole ship's horn at once, and what it does to the floor."""
    m.add(wide(lambda: drive(stab(notes, length, [(0, 200), (0.06, 2900), (0.6, 900), (length, 150)], [(0, 0), (0.015, 1), (0.5, 0.7), (length, 0)], scoop=2.2, voices=6), 1.8)),
          at, gain, hall=0.35)
    m.add(blast(1.6, scale=1.3, sub=(80, 29), lp=(2600, 140)), at, gain * 0.9, hall=0.15, bus="drums")


def riser(m, at, steps, gain):
    long = steps * m.step / RATE
    m.add(wide(lambda: mul(sweep_noise(long, [(0, 400), (long, 9000)], q=1.1), [v ** 2 for v in seg([(0, 0), (long - 0.02, 1), (long, 0)], long)])), at, gain, hall=0.2)


# ----------------------------------------------------------------------------- the band

def bass_line(m, bar, k, gain=0.5, bright=1500):
    name, root, _ = CHORDS[k % 8]
    line = RIFF if name == "D" else DRIVE
    for s, up in enumerate(line):
        m.add(bass(root + up, bright * (1.35 if s % 4 == 2 else 1.0)), bar * 16 + s, gain * (0.88 if s % 4 else 1.0), hall=0.02)


def tune(m, bar, k, up=0, gain=0.3, bright=2600, third=False):
    at = bar * 16
    for note, long in TUNE[k % 8]:
        length = long * m.step / RATE * 0.96
        m.add(horn(note + up, length, bright), at, gain * 1.5, hall=0.22)
        if third:
            # The note of the chord above it.
            _, root, chord = CHORDS[k % 8]
            tones = sorted(root + o + c for c in chord for o in range(0, 60, 12))
            m.add(horn(next(t for t in tones if t > note + up + 2), length, bright), at, gain * 0.8, hall=0.25)
        at += long


def arp(m, bar, k, gain=0.13, bright=3600, up=36):
    _, root, chord = CHORDS[k % 8]
    tones = [root + up + c for c in chord] + [root + up + 12 + c for c in chord]
    for s, i in enumerate((0, 2, 3, 1, 4, 2, 3, 5, 0, 2, 3, 1, 5, 4, 3, 2)):
        side = 0.75 if s % 2 else -0.75
        x, at = blip(tones[i], bright), bar * 16 + s
        for late, loud in ((0, 1.7 if s % 4 == 0 else 1.3), (3, 0.58), (6, 0.25)):       # and its echo, side to side
            m.add(x, at + late, gain * loud, side if late != 3 else -side, hall=0.14)


def chords(m, bar, k, steps, gain=0.24, bright=3000):
    """The brass section, all on the same beats."""
    _, root, chord = CHORDS[k % 8]
    notes = tuple(sorted(root + 12 + c for c in chord) + [root + 24, root + 24 + chord[1]])
    for s, long in steps:
        m.add(hit(notes, long * m.step / RATE, bright), bar * 16 + s, gain * 1.6, hall=0.2)


def voices(m, bar, k, gain=0.16, bars=1):
    _, root, chord = CHORDS[k % 8]
    m.add(choir([root + 24 + c for c in chord] + [root + 36], bars * 16 * m.step / RATE * 1.05), bar * 16, gain * 1.7, hall=0.5)


def beat(m, bar, kicks=(0, 4, 8, 12), snares=(4, 12), ghosts=(), hats="eighths", clanks=(), loud=1.0):
    at = bar * 16
    for s in kicks:
        m.kick(at + s, loud * (1.0 if s % 4 == 0 else 0.8))
    for s in snares:
        m.add(snare(), at + s, 0.82 * loud, hall=0.16, bus="drums")
    for s in ghosts:
        m.add(snare(), at + s, 0.20 * loud, hall=0.1, bus="drums")
    if hats:
        for s in range(16):
            if s % 4 == 2:
                m.add(hat(True), at + s, 0.21 * loud, 0.25, bus="drums")
            elif hats == "sixteenths" or s % 2 == 0:
                m.add(hat(False), at + s, (0.13 if s % 4 else 0.17) * loud, -0.3 if s % 2 else 0.1, bus="drums")
    for k, s in enumerate(clanks):
        m.add(anvil(k % 3), at + s, 0.22 * loud, (-0.6, 0.6, 0.3)[k % 3], hall=0.25, bus="drums")


def roll(m, bar, start=0.0, end=1.0):
    """A bar of snare that gets louder and faster."""
    at = bar * 16
    steps = [0, 4, 8, 10, 12, 13, 14, 15] if start < 0.3 else [0, 2, 4, 6, 8, 9, 10, 11, 12, 12.5, 13, 13.5, 14, 14.5, 15, 15.5]
    for s in steps:
        m.add(snare(), at + s, 0.5 * (start + (end - start) * s / 16), hall=0.14, bus="drums")


# ----------------------------------------------------------------------------- the two loops

def boss():
    """128 to the minute, 32 bars: it's here; its tune; a breath, with its weight in it; its tune again, with everyone."""
    m = Loop(32, 5168)
    # It's here.
    braam(m, 0, [26, 33, 38, 45, 50], 0.42)
    for bar in range(8):
        bass_line(m, bar, bar, bright=900 + 130 * bar)
        beat(m, bar, snares=(4, 12) if bar >= 4 else (), hats="eighths" if bar >= 2 else None, clanks=(6, 11, 14) if bar % 2 else (3, 6))
        if bar >= 4:
            chords(m, bar, bar, ((0, 2), (3, 2), (6, 3)) if bar % 2 == 0 else ((0, 2), (3, 2), (6, 2), (10, 2), (12, 3)), gain=0.17)
    roll(m, 7, 0.2, 0.9)
    riser(m, 6 * 16, 32, 0.13)
    # Its tune.
    for bar in range(8, 16):
        bass_line(m, bar, bar)
        tune(m, bar, bar, up=-12, gain=0.34, bright=2300)
        beat(m, bar, clanks=(6, 14), ghosts=(7,))
        chords(m, bar, bar, ((0, 3),), gain=0.13)
        if bar >= 12:
            voices(m, bar, bar, 0.09)
    m.add(blast(1.4, scale=1.2, sub=(85, 30), lp=(4200, 160)), 8 * 16, 0.4, hall=0.2, bus="drums")
    # A breath: half as fast, and the floor shakes.
    for k, (bar, low) in enumerate(((16, [26, 38, 45]), (17, [27, 39, 46]), (18, [26, 38, 45]), (19, [33, 37, 45]))):
        braam(m, bar * 16, low, 0.30, length=1.7)
        beat(m, bar, kicks=(0, 3), snares=(8,), hats=None, clanks=(2, 4, 6, 10, 12, 14), loud=0.9)
        m.add(growl(low[0] + 12, 6 * m.step / RATE, 2 + k), bar * 16 + 10, 0.30, hall=0.1)
        voices(m, bar, (0, 2, 3, 7)[k], 0.12)
    for bar in range(20, 24):
        bass_line(m, bar, bar, gain=0.40, bright=500 + 420 * (bar - 20))
        arp(m, bar, bar, gain=0.05 + 0.03 * (bar - 20), bright=1200 + 800 * (bar - 20))
        beat(m, bar, kicks=(0, 4, 8, 12) if bar < 23 else (0, 2, 4, 6, 8, 10), snares=(), hats="sixteenths", loud=0.85)
        voices(m, bar, bar, 0.07 + 0.02 * (bar - 20))
    roll(m, 22, 0.1, 0.5)
    roll(m, 23, 0.4, 1.0)
    riser(m, 21 * 16, 48, 0.20)
    # Its tune, with everyone.
    braam(m, 24 * 16, [26, 38, 45, 50], 0.30, length=1.6)
    for bar in range(24, 32):
        bass_line(m, bar, bar, bright=1800)
        tune(m, bar, bar, gain=0.27, bright=3300, third=True)
        tune(m, bar, bar, up=-12, gain=0.17, bright=1800)
        arp(m, bar, bar, gain=0.10)
        chords(m, bar, bar, ((0, 2), (6, 2), (10, 2)), gain=0.15)
        beat(m, bar, hats="sixteenths", clanks=(6, 14), ghosts=(7, 9))
        voices(m, bar, bar, 0.10)
    roll(m, 31, 0.1, 0.8)
    riser(m, 30 * 16, 32, 0.13)
    return m.render(1.35)


def boss2():
    """Overdrive: 140 to the minute, 24 bars, and no breath."""
    m = Loop(24, 4728)
    braam(m, 0, [26, 33, 38, 45, 50], 0.36, length=1.6)
    for bar in range(24):
        part = bar // 8
        last = bar % 8 == 7
        bass_line(m, bar, bar, bright=2000 if part != 1 else 1500)
        beat(m, bar, kicks=(0, 4, 8, 10, 12, 14) if bar % 2 else (0, 3, 4, 8, 12, 14), ghosts=(2, 7, 9), hats="sixteenths", clanks=(3, 6, 11, 14))
        arp(m, bar, bar, gain=0.11 if part != 1 else 0.08, bright=4200)
        if part != 1:
            tune(m, bar, bar, gain=0.28, bright=3600, third=True)
            tune(m, bar, bar, up=-12, gain=0.18, bright=2000)
            chords(m, bar, bar, ((0, 2), (3, 2), (6, 2), (10, 2), (12, 2)), gain=0.10)
            voices(m, bar, bar, 0.08 if part == 0 else 0.13)
        else:
            # The brass and its growl, one after the other.
            chords(m, bar, bar, ((0, 2), (3, 2), (6, 1), (7, 1)), gain=0.24, bright=3600)
            m.add(growl(CHORDS[bar % 8][1], 7 * m.step / RATE, 3 if bar % 2 else 2), bar * 16 + 9, 0.34, hall=0.08)
            if bar % 2 == 0:
                braam(m, bar * 16, [CHORDS[bar % 8][1] - 12, CHORDS[bar % 8][1], CHORDS[bar % 8][1] + 7], 0.22, length=1.3)
        if last:
            roll(m, bar, 0.3, 1.0)
            riser(m, (bar - 1) * 16, 32, 0.17)
    return m.render(1.45)


LOOPS = {"boss": (boss, -13.0), "boss2": (boss2, -12.0)}


def loudness(path):
    """In LUFS, all of it."""
    said = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-af", "ebur128", "-f", "null", "-"], capture_output=True, text=True).stderr
    return float(said.rsplit("I:", 1)[1].split("LUFS")[0])


if __name__ == "__main__":
    args = sys.argv[1:]
    folder = args.pop(args.index("--wav") + 1) if "--wav" in args else None
    for name in [a for a in args if a in LOOPS] or LOOPS:
        make, level = LOOPS[name]
        R.seed(11)
        with tempfile.TemporaryDirectory() as temporary:
            wav = Path(folder or temporary) / f"music_{name}.wav"
            write(wav, make())
            now = loudness(wav)
            print(f"music_{name}: {now:.1f} LUFS as made")
            if not folder:
                subprocess.run(["ffmpeg", "-nostdin", "-y", "-v", "error", "-i", str(wav), "-af", f"volume={level - now:.2f}dB,alimiter=limit=0.89:level=false",
                                "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", str(OUT / f"music_{name}.m4a")], check=True)
                print(f"music_{name}.m4a: {loudness(OUT / f'music_{name}.m4a'):.1f} LUFS")
