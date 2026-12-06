#!/usr/bin/env python3
"""Synthesizes Palmkeep's two music loops into Palmkeep/Resources/Sounds/:

  music_calm.wav    build phase: plucked lute arpeggios over a soft pad, light hand drum (D dorian, 84 bpm)
  music_battle.wav  waves: driving drums, bass ostinato, fiddle-ish lead (D minor, 126 bpm)

Original compositions, pure standard library, deterministic. Each loop renders one extra bar
and folds the tail back onto the start, so it loops without a click or a gap.
    python3 tools/make_music.py
"""
import math
import random
import struct
import sys
import wave
from pathlib import Path

RATE = 32000  # music only needs this much bandwidth; keeps the bundle small
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "Palmkeep" / "Resources" / "Sounds"
rng = random.Random(11)


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def add(buf, start_s, samples, gain=1.0):
    i0 = int(start_s * RATE)
    for i, v in enumerate(samples):
        j = i0 + i
        if j >= len(buf):
            break
        buf[j] += v * gain


def pluck(freq, dur, bright=0.5, damping=0.996):
    period = max(2, int(RATE / freq))
    buf = [rng.uniform(-1, 1) for _ in range(period)]
    # brightness: pre-filter the excitation
    for _ in range(int((1 - bright) * 4)):
        buf = [(buf[i] + buf[i - 1]) * 0.5 for i in range(period)]
    out = []
    n = int(dur * RATE)
    for i in range(n):
        k = i % period
        v = buf[k]
        buf[k] = damping * 0.5 * (v + buf[(k + 1) % period])
        out.append(v)
    fade = min(n, int(0.02 * RATE))
    for i in range(fade):
        out[n - 1 - i] *= i / fade
    return out


def tone(freq, dur, shape="sine", attack=0.01, release=0.1, vibrato=0.0, level=1.0):
    out, phase = [], 0.0
    n = int(dur * RATE)
    for i in range(n):
        t = i / RATE
        f = freq * (1 + vibrato * math.sin(2 * math.pi * 5.2 * t))
        phase += 2 * math.pi * f / RATE
        if shape == "sine":
            v = math.sin(phase)
        elif shape == "tri":
            v = 2 * abs(2 * ((phase / (2 * math.pi)) % 1) - 1) - 1
        else:  # soft saw: a few harmonics
            v = sum(math.sin(phase * k) / k for k in range(1, 6)) * 0.6
        g = min(1.0, t / attack) if attack > 0 else 1.0
        if t > dur - release:
            g *= max(0.0, (dur - t) / release)
        out.append(v * g * level)
    return out


def drum(freq0, freq1, dur, noise_amt=0.3, decay=18.0):
    out, phase = [], 0.0
    n = int(dur * RATE)
    lp = 0.0
    for i in range(n):
        t = i / RATE
        f = freq1 + (freq0 - freq1) * math.exp(-t * 30)
        phase += 2 * math.pi * f / RATE
        lp += 0.25 * (rng.uniform(-1, 1) - lp)
        out.append((math.sin(phase) + noise_amt * lp) * math.exp(-t * decay))
    return out


def shaker(dur):
    n = int(dur * RATE)
    prev = 0.0
    out = []
    for i in range(n):
        x = rng.uniform(-1, 1)
        out.append((x - prev) * math.exp(-i / RATE * 60))
        prev = x
    return out


def lowpass(x, cutoff):
    a = 1 - math.exp(-2 * math.pi * cutoff / RATE)
    y, out = 0.0, []
    for v in x:
        y += a * (v - y)
        out.append(y)
    return out


def render(bars, beats_per_bar, bpm, fill):
    beat = 60.0 / bpm
    loop_len = bars * beats_per_bar * beat
    buf = [0.0] * int((loop_len + beats_per_bar * beat * 1.5) * RATE)
    fill(buf, beat)
    n = int(loop_len * RATE)
    # Fold the tail (notes ringing past the loop point) back onto the start.
    out = buf[:n]
    for i in range(n, len(buf)):
        out[i - n] += buf[i]
    return out


def write(name, x, peak=0.7):
    # gentle soft-clip then normalize
    x = [math.tanh(v * 1.2) for v in x]
    top = max(1e-9, max(abs(v) for v in x))
    data = bytearray()
    for v in x:
        data += struct.pack("<h", int(max(-1, min(1, v * peak / top)) * 32767))
    OUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(bytes(data))
    print(f"{name:14s} {len(x) / RATE:5.1f}s")


# ----------------------------------------------------------------------------- calm (build phase)

def calm(buf, beat):
    # D dorian: Dm7 - G7(sus) - Fmaj7 - Am7 / Dm7 - Cmaj7 - Bbmaj7 - Asus4
    chords = [
        [50, 57, 60, 65], [43, 55, 59, 62], [41, 57, 60, 64], [45, 57, 60, 64],
        [50, 57, 60, 65], [48, 55, 59, 64], [46, 53, 57, 62], [45, 52, 57, 62],
    ]
    pattern = [0, 1, 2, 3, 2, 1, 2, 3]  # eighth-note arpeggio indices into the chord's upper voices
    melody = {  # (bar, eighth) -> midi : a slow, singable top line
        (0, 0): 74, (0, 4): 72, (0, 6): 69, (1, 0): 71, (1, 4): 67, (2, 0): 69, (2, 3): 72, (2, 6): 76,
        (3, 0): 74, (3, 4): 72, (4, 0): 74, (4, 4): 77, (4, 6): 76, (5, 0): 74, (5, 4): 72,
        (6, 0): 70, (6, 4): 69, (6, 6): 67, (7, 0): 69,
    }
    for bar, chord in enumerate(chords):
        t0 = bar * 4 * beat
        # pad
        for m in chord[1:]:
            add(buf, t0, lowpass(tone(hz(m), 4 * beat + 0.3, "saw", attack=0.6, release=0.8, vibrato=0.002), 1400), 0.045)
        # bass on 1 and 3
        add(buf, t0, pluck(hz(chord[0]), 2 * beat, bright=0.2, damping=0.998), 0.5)
        add(buf, t0 + 2 * beat, pluck(hz(chord[0] + (7 if bar % 2 else 12)), 2 * beat, bright=0.2, damping=0.998), 0.35)
        # lute arpeggio
        upper = chord[1:] + [chord[1] + 12]
        for e in range(8):
            m = upper[pattern[e] % len(upper)]
            add(buf, t0 + e * beat / 2 + rng.uniform(0, 0.008), pluck(hz(m), 1.2, bright=0.55), 0.22)
        # melody (soft recorder-like)
        for e in range(8):
            m = melody.get((bar, e))
            if m:
                add(buf, t0 + e * beat / 2, tone(hz(m), 1.4 * beat, "tri", attack=0.05, release=0.3, vibrato=0.004), 0.12)
        # hand drum: low on 1, light taps on the "and"s
        add(buf, t0, drum(140, 90, 0.4, 0.2, 10), 0.22)
        add(buf, t0 + 2.5 * beat, drum(220, 160, 0.2, 0.4, 22), 0.1)
        for e in (1, 3, 5, 7):
            add(buf, t0 + e * beat / 2, shaker(0.1), 0.035)


# ----------------------------------------------------------------------------- battle (waves)

def battle(buf, beat):
    # D minor: Dm - Bb - C - Dm / Dm - Bb - Gm - A
    roots = [38, 34, 36, 38, 38, 34, 31, 33]
    triads = [[62, 65, 69], [62, 65, 70], [64, 67, 72], [62, 65, 69], [62, 65, 69], [62, 65, 70], [62, 67, 70], [61, 64, 69]]
    lead = [  # one bar each: 8 eighths, None = rest
        [74, None, 74, 76, 77, None, 76, 74], [74, None, 72, 70, 69, None, 70, 72],
        [72, None, 72, 74, 76, None, 74, 72], [74, None, None, None, 69, None, 72, None],
        [77, None, 77, 79, 81, None, 79, 77], [77, None, 76, 74, 74, None, 72, 70],
        [70, None, 72, 74, 74, None, 72, 70], [69, None, 73, None, 76, None, 73, None],
    ]
    for bar in range(8):
        t0 = bar * 4 * beat
        r = roots[bar]
        # bass ostinato: root-root-fifth-root in eighths with octave pops
        for e, step in enumerate([0, 0, 12, 0, 7, 0, 12, 7]):
            add(buf, t0 + e * beat / 2, lowpass(tone(hz(r + step), beat / 2 * 0.9, "saw", attack=0.004, release=0.05), 900), 0.22)
        # strummed chord stabs on beats 2 and 4 (off-beat drive)
        for b in (1, 3):
            for k, m in enumerate(triads[bar]):
                add(buf, t0 + b * beat + k * 0.012, pluck(hz(m - 12), 0.5, bright=0.7, damping=0.993), 0.16)
        # lead (bowed: saw with vibrato, lowpassed)
        for e, m in enumerate(lead[bar]):
            if m is None:
                continue
            length = beat / 2 * (2 if e + 1 < 8 and lead[bar][e + 1] is None else 1) * 0.95
            add(buf, t0 + e * beat / 2, lowpass(tone(hz(m), length, "saw", attack=0.02, release=0.06, vibrato=0.006), 2600), 0.1)
        # drums: big low drum on 1 and the "and" of 2, snare-ish frame drum on 2 and 4, shaker eighths
        for b in (0.0, 1.5, 2.0):
            add(buf, t0 + b * beat, drum(110, 50, 0.5, 0.25, 9), 0.42)
        for b in (1.0, 3.0):
            add(buf, t0 + b * beat, drum(260, 180, 0.25, 1.4, 16), 0.2)
        if bar % 4 == 3:  # fill
            for k in range(4):
                add(buf, t0 + (3 + k * 0.25) * beat, drum(200 - k * 20, 120, 0.2, 0.9, 18), 0.18)
        for e in range(8):
            add(buf, t0 + e * beat / 2, shaker(0.09), 0.05 if e % 2 else 0.03)


if __name__ == "__main__":
    write("music_calm", render(8, 4, 84, calm))
    write("music_battle", render(8, 4, 126, battle))
