#!/usr/bin/env python3
"""Synthesizes every Palmkeep sound effect into Palmkeep/Resources/Sounds/*.wav.

Pure standard library, deterministic (fixed seed). Re-run after tweaking:
    python3 tools/make_sounds.py
"""
import math
import random
import struct
import sys
import wave
from pathlib import Path

RATE = 44100
random.seed(7)
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "Palmkeep" / "Resources" / "Sounds"


def n(seconds):
    return int(seconds * RATE)


def silence(seconds):
    return [0.0] * n(seconds)


def osc(freq_fn, seconds, shape="sine"):
    out, phase = [], 0.0
    for i in range(n(seconds)):
        t = i / RATE
        phase += 2 * math.pi * freq_fn(t) / RATE
        if shape == "sine":
            v = math.sin(phase)
        elif shape == "saw":
            v = 2 * ((phase / (2 * math.pi)) % 1) - 1
        elif shape == "square":
            v = 1.0 if math.sin(phase) >= 0 else -1.0
        elif shape == "tri":
            v = 2 * abs(2 * ((phase / (2 * math.pi)) % 1) - 1) - 1
        out.append(v)
    return out


def noise(seconds):
    return [random.uniform(-1, 1) for _ in range(n(seconds))]


def lowpass(x, cutoff):
    a = 1 - math.exp(-2 * math.pi * cutoff / RATE)
    y, out = 0.0, []
    for v in x:
        y += a * (v - y)
        out.append(y)
    return out


def highpass(x, cutoff):
    low = lowpass(x, cutoff)
    return [a - b for a, b in zip(x, low)]


def env(x, attack=0.005, decay=None, curve=4.0):
    total = len(x) / RATE
    decay = total - attack if decay is None else decay
    out = []
    for i, v in enumerate(x):
        t = i / RATE
        if t < attack:
            g = t / attack
        else:
            g = math.exp(-curve * (t - attack) / max(decay, 1e-4))
        out.append(v * g)
    return out


def mix(*tracks, gains=None):
    length = max(len(t) for t in tracks)
    gains = gains or [1.0] * len(tracks)
    out = [0.0] * length
    for track, g in zip(tracks, gains):
        for i, v in enumerate(track):
            out[i] += v * g
    return out


def delay(x, seconds):
    return silence(seconds) + x


def pluck(freq, seconds, damping=0.996):
    period = max(2, int(RATE / freq))
    buf = [random.uniform(-1, 1) for _ in range(period)]
    out = []
    for i in range(n(seconds)):
        v = buf[i % period]
        nxt = buf[(i + 1) % period]
        buf[i % period] = damping * 0.5 * (v + nxt)
        out.append(v)
    return out


def note(freq, seconds, shape="tri", curve=3.0, attack=0.004):
    return env(osc(lambda t: freq, seconds, shape), attack=attack, curve=curve)


def glide(f0, f1, seconds):
    return lambda t: f0 + (f1 - f0) * min(t / seconds, 1)


def write(name, x, peak=0.85):
    top = max(1e-9, max(abs(v) for v in x))
    fade = min(len(x), n(0.006))
    data = bytearray()
    for i, v in enumerate(x):
        g = peak / top
        if i >= len(x) - fade:
            g *= (len(x) - i) / fade
        data += struct.pack("<h", int(max(-1, min(1, v * g)) * 32767))
    OUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(bytes(data))


def C(semitones_from_a4):
    return 440 * 2 ** (semitones_from_a4 / 12)


sounds = {
    # A raider gets picked up: little rising squeak with wobble.
    "grab": env(osc(lambda t: 950 + 700 * t / 0.13 + 60 * math.sin(t * 2 * math.pi * 38), 0.13, "sine"), 0.004, curve=2.5),
    # Throw release: short airy whoosh.
    "whoosh": env(highpass(lowpass(noise(0.26), 2600), 500), attack=0.08, curve=5),
    # Soft landing / body hits table.
    "thud": mix(env(osc(glide(140, 55, 0.16), 0.16), 0.002, curve=6),
                env(lowpass(noise(0.05), 1800), 0.001, curve=8), gains=[1, 0.4]),
    # Hard impact that does damage.
    "smash": mix(env(osc(glide(180, 60, 0.22), 0.22, "tri"), 0.001, curve=5),
                 env(lowpass(noise(0.18), 3200), 0.001, curve=6), gains=[0.9, 0.7]),
    # Stone Fist shockwave: deep boom plus rumble.
    "slam": mix(env(osc(glide(90, 32, 0.7), 0.7), 0.003, curve=4),
                env(lowpass(noise(0.7), 420), 0.002, curve=3.5),
                env(highpass(noise(0.08), 1500), 0.001, curve=9), gains=[1, 0.8, 0.25]),
    # Ward charge complete: bright rising shimmer.
    "ward": mix(*[delay(env(osc(glide(f * 0.97, f, 0.3), 1.1, "sine"), 0.02, curve=3.2), i * 0.06)
                  for i, f in enumerate([C(3), C(7), C(10), C(15), C(19)])]),
    # Archer tower shot.
    "arrow": mix(env(pluck(330, 0.28, 0.993), 0.001, curve=5),
                 env(highpass(noise(0.12), 2500), attack=0.03, curve=6), gains=[1, 0.25]),
    # Warden spear jab.
    "stab": env(highpass(noise(0.09), 1800), 0.002, curve=7),
    # A raider is defeated: cartoon pop.
    "pop": mix(env(osc(glide(1300, 260, 0.09), 0.1, "sine"), 0.001, curve=5),
               env(highpass(noise(0.03), 3000), 0.001, curve=10), gains=[1, 0.3]),
    # Ember payout.
    "coin": mix(note(C(14), 0.08, "square", 6), delay(note(C(19), 0.22, "square", 5), 0.06), gains=[0.4, 0.4]),
    # Chain stinger (pitched up in code per chain level).
    "chain": mix(note(C(12), 0.1, "tri", 5), delay(note(C(16), 0.1, "tri", 5), 0.05),
                 delay(note(C(19), 0.1, "tri", 5), 0.1), delay(note(C(24), 0.3, "tri", 4), 0.15)),
    # Raider hits the keep.
    "keepHit": mix(env(osc(glide(230, 120, 0.12), 0.14, "square"), 0.001, curve=7),
                   env(lowpass(noise(0.1), 2200), 0.001, curve=7), gains=[0.35, 0.8]),
    # Defense placed: two wooden knocks.
    "build": mix(env(lowpass(pluck(180, 0.12, 0.95), 2000), 0.001, curve=6),
                 delay(env(lowpass(pluck(220, 0.12, 0.95), 2000), 0.001, curve=6), 0.09)),
    # Palisade destroyed: splintering.
    "crack": mix(env(highpass(noise(0.35), 700), 0.002, curve=4),
                 env(osc(glide(160, 60, 0.3), 0.3, "tri"), 0.002, curve=5), gains=[0.8, 0.6]),
    # Burrow spawn: dirt crumble.
    "dig": env(lowpass(noise(0.22), 900), attack=0.03, curve=4),
    # Kite raider arrives: sliding whistle.
    "kite": env(osc(lambda t: 1400 - 500 * t / 0.5 + 40 * math.sin(t * 2 * math.pi * 6), 0.5, "sine"), attack=0.06, curve=2.5),
    # Wave start: horn.
    "horn": env(lowpass(mix(osc(lambda t: 147 + 2 * math.sin(t * 30), 1.3, "saw"),
                            osc(lambda t: 220 + 2 * math.sin(t * 27), 1.3, "saw"), gains=[0.6, 0.4]), 1100),
                attack=0.18, curve=2.2),
    # Wave cleared.
    "clear": mix(*[delay(note(f, 0.45, "tri", 3.5), i * 0.11) for i, f in enumerate([C(3), C(7), C(10), C(15)])]),
    # Victory fanfare.
    "victory": mix(*[delay(note(f, d, "saw" if i < 6 else "tri", 2.5), s) for i, (f, s, d) in enumerate([
        (C(3), 0.0, 0.2), (C(3), 0.15, 0.2), (C(3), 0.3, 0.2), (C(7), 0.45, 0.35),
        (C(5), 0.8, 0.2), (C(7), 0.95, 0.2), (C(10), 1.1, 1.0), (C(15), 1.1, 1.0)])]),
    # Defeat.
    "defeat": mix(*[delay(note(f, 0.6, "saw", 2.5), i * 0.35) for i, f in enumerate([C(-2), C(-5), C(-9), C(-14)])]),
    # Warlord roar: growling saw with a rough, shaking amplitude, plus breath.
    "roar": mix(env(lowpass([v * (0.6 + 0.4 * math.sin(i / RATE * 2 * math.pi * 23) * random.uniform(0.6, 1.0))
                             for i, v in enumerate(osc(lambda t: 95 - 35 * t / 1.3 + 8 * math.sin(t * 2 * math.pi * 7), 1.3, "saw"))], 900),
                    attack=0.12, curve=2.4),
                env(lowpass(highpass(noise(1.3), 300), 1400), attack=0.2, curve=2.8),
                env(osc(glide(62, 40, 1.3), 1.3), attack=0.1, curve=3), gains=[1, 0.35, 0.6]),
    # UI tick for errors (can't place here).
    "nope": mix(note(C(-12), 0.09, "square", 5), delay(note(C(-15), 0.14, "square", 5), 0.08), gains=[0.4, 0.4]),
}

if __name__ == "__main__":
    for name, samples in sounds.items():
        write(name, lowpass(samples, 9000) if name not in ("stab", "pop", "whoosh") else samples)
        print(f"{name:8s} {len(samples) / RATE:5.2f}s")
