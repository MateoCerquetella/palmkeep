"""Small DSP toolkit shared by make_sounds.py and make_music.py.

Pure Python standard library, so both generators stay re-runnable anywhere with no dependencies.
Signals are plain lists of floats at RATE. Oscillators are band-limited (PolyBLEP) so nothing
sounds like an aliased 8-bit beeper; filters are a topology-preserving state-variable filter
(cutoff may vary per sample); the reverb is a mono Freeverb.
"""
import math
import struct
import wave
from pathlib import Path

RATE = 44100
TAU = 2 * math.pi


def n(seconds):
    return max(0, int(round(seconds * RATE)))


def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def curve(spec, count):
    """A constant, a callable of time, or a list, as a list of `count` values."""
    if isinstance(spec, (int, float)):
        return [float(spec)] * count
    if callable(spec):
        return [spec(i / RATE) for i in range(count)]
    if len(spec) >= count:
        return list(spec[:count])
    return list(spec) + [spec[-1]] * (count - len(spec))


def seg(points, dur, kind="lin"):
    """Piecewise envelope through (time, value) points. kind='exp' glides geometrically (values > 0)."""
    pts = sorted(points)
    count = n(dur)
    out = [0.0] * count
    j = 0
    last = len(pts) - 1
    for i in range(count):
        t = i / RATE
        while j < last and t >= pts[j + 1][0]:
            j += 1
        if j == last or t <= pts[j][0]:
            out[i] = pts[j][1]
            continue
        (t0, v0), (t1, v1) = pts[j], pts[j + 1]
        u = (t - t0) / (t1 - t0)
        out[i] = v0 * (v1 / v0) ** u if kind == "exp" else v0 + (v1 - v0) * u
    return out


def perc(dur, attack=0.001, decay=0.1, hold=0.0):
    """Linear attack, optional hold, then exponential decay with time constant `decay`."""
    out = [0.0] * n(dur)
    a = max(attack, 1e-5)
    exp = math.exp
    for i in range(len(out)):
        t = i / RATE
        if t < a:
            out[i] = t / a
        elif t < a + hold:
            out[i] = 1.0
        else:
            out[i] = exp(-(t - a - hold) / decay)
    return out


def adsr(dur, a=0.005, d=0.1, s=0.8, r=0.05):
    """Gate held for dur - r, then released; reaches exactly zero at `dur`."""
    count = n(dur)
    gate = max(0.0, dur - r)
    out = [0.0] * count
    exp = math.exp
    level = 0.0
    for i in range(count):
        t = i / RATE
        if t < gate:
            if t < a:
                level = t / a
            else:
                level = s + (1 - s) * exp(-(t - a) / max(d, 1e-4))
            out[i] = level
        else:
            out[i] = level * max(0.0, 1 - (t - gate) / max(r, 1e-4))
    return out


# ----------------------------------------------------------------------------- sources

def noise(dur, rng):
    u = rng.uniform
    return [u(-1, 1) for _ in range(n(dur))]


def _blep(t, dt):
    if t < dt:
        t /= dt
        return t + t - t * t - 1.0
    if t > 1.0 - dt:
        t = (t - 1.0) / dt
        return t * t + t + t + 1.0
    return 0.0


def osc(freq, dur, shape="sine", phase=0.0):
    """Band-limited oscillator. freq: constant, callable of time, or per-sample list."""
    count = n(dur)
    f = curve(freq, count)
    out = [0.0] * count
    p = phase % 1.0
    inv = 1.0 / RATE
    if shape == "sine":
        sin = math.sin
        for i in range(count):
            out[i] = sin(TAU * p)
            p += f[i] * inv
            if p >= 1.0:
                p -= 1.0
    elif shape == "saw":
        for i in range(count):
            dt = f[i] * inv
            out[i] = 2.0 * p - 1.0 - _blep(p, dt)
            p += dt
            if p >= 1.0:
                p -= 1.0
    elif shape == "square":
        for i in range(count):
            dt = f[i] * inv
            q = p + 0.5
            if q >= 1.0:
                q -= 1.0
            out[i] = (1.0 if p < 0.5 else -1.0) + _blep(p, dt) - _blep(q, dt)
            p += dt
            if p >= 1.0:
                p -= 1.0
    elif shape == "tri":
        for i in range(count):
            out[i] = 4.0 * abs(p - 0.5) - 1.0
            p += f[i] * inv
            if p >= 1.0:
                p -= 1.0
    else:
        raise ValueError(shape)
    return out


def supersaw(freq, dur, rng, voices=5, detune=0.012, shape="saw"):
    count = n(dur)
    f = curve(freq, count)
    acc = [0.0] * count
    for k in range(voices):
        d = 1.0 + detune * ((2.0 * k / (voices - 1)) - 1.0) if voices > 1 else 1.0
        s = osc([v * d for v in f], dur, shape, rng.random())
        acc = [a + b for a, b in zip(acc, s)]
    g = 1.0 / math.sqrt(voices)
    return [v * g for v in acc]


def fm(carrier, ratio, index, dur, phase=0.0):
    """Two-operator FM: sin(carrier + index(t) * sin(ratio * carrier)). index may be a list."""
    count = n(dur)
    fc = curve(carrier, count)
    ix = curve(index, count)
    out = [0.0] * count
    pc = phase
    pm = 0.0
    sin = math.sin
    inv = 1.0 / RATE
    for i in range(count):
        out[i] = sin(TAU * pc + ix[i] * sin(TAU * pm))
        pc += fc[i] * inv
        pm += fc[i] * ratio * inv
    return out


def modal(partials, dur, phase=0.0):
    """Sum of exponentially decaying sines [(freq, amp, tau), ...]: metal, glass, bells."""
    out = [0.0] * n(dur)
    sin, exp = math.sin, math.exp
    for f, amp, tau in partials:
        w = TAU * f / RATE
        for i in range(min(len(out), n(tau * 8))):
            out[i] += amp * sin(w * i + phase) * exp(-i / (tau * RATE))
    return out


def vibrato(freq, dur, rate=5.5, depth=0.005, delay=0.0):
    count = n(dur)
    f = curve(freq, count)
    sin = math.sin
    out = [0.0] * count
    for i in range(count):
        t = i / RATE
        amt = depth * min(1.0, max(0.0, (t - delay) / 0.15)) if delay else depth
        out[i] = f[i] * (1.0 + amt * sin(TAU * rate * t))
    return out


def slow_random(dur, rate, rng):
    """Smooth random LFO in [-1, 1] (filtered random steps)."""
    count = n(dur)
    out = [0.0] * count
    step = max(1, int(RATE / rate))
    a = 1 - math.exp(-TAU * rate / RATE)
    y, target = 0.0, rng.uniform(-1, 1)
    for i in range(count):
        if i % step == 0:
            target = rng.uniform(-1, 1)
        y += a * (target - y)
        out[i] = y
    top = max(1e-9, max(abs(v) for v in out))
    return [v / top for v in out]


# ----------------------------------------------------------------------------- filters

def lp1(x, cutoff):
    a = 1 - math.exp(-TAU * cutoff / RATE)
    y = 0.0
    out = [0.0] * len(x)
    for i, v in enumerate(x):
        y += a * (v - y)
        out[i] = y
    return out


def hp1(x, cutoff):
    return [a - b for a, b in zip(x, lp1(x, cutoff))]


def svf(x, cutoff, q=0.707, mode="lp"):
    """TPT state-variable filter; `cutoff` constant or per-sample list. mode: lp, bp, hp."""
    count = len(x)
    k = 1.0 / q
    tan, pi = math.tan, math.pi
    limit = RATE * 0.45
    out = [0.0] * count
    s1 = s2 = 0.0
    varying = not isinstance(cutoff, (int, float))
    fc = curve(cutoff, count) if varying else None
    g = tan(pi * min(cutoff, limit) / RATE) if not varying else 0.0
    m = {"lp": 0, "bp": 1, "hp": 2}[mode]
    for i in range(count):
        if varying:
            c = fc[i]
            g = tan(pi * (limit if c > limit else (20.0 if c < 20.0 else c)) / RATE)
        a1 = 1.0 / (1.0 + g * (g + k))
        v0 = x[i]
        v3 = v0 - s2
        v1 = a1 * s1 + g * a1 * v3
        v2 = s2 + g * v1
        s1 = 2.0 * v1 - s1
        s2 = 2.0 * v2 - s2
        out[i] = v2 if m == 0 else (v1 if m == 1 else v0 - k * v1 - v2)
    return out


def band(x, lo, hi):
    return svf(svf(x, lo, 0.707, "hp"), hi, 0.707, "lp")


# ----------------------------------------------------------------------------- utilities

def mul(x, y):
    if isinstance(y, (int, float)):
        return [v * y for v in x]
    return [a * b for a, b in zip(x, y)]


def norm(x, peak=1.0):
    top = max(1e-12, max(abs(v) for v in x)) if x else 1.0
    g = peak / top
    return [v * g for v in x]


def place(buf, sig, start, gain=1.0):
    """Add `sig` into `buf` at sample `start` (clipped to the buffer)."""
    if start < 0:
        sig = sig[-start:]
        start = 0
    end = min(len(buf), start + len(sig))
    if end <= start:
        return
    buf[start:end] = [a + b * gain for a, b in zip(buf[start:end], sig)]


def mix(*layers):
    """layers: (signal, gain[, offset_seconds]). Returns a list long enough for all of them."""
    length = max(n(l[2]) + len(l[0]) if len(l) > 2 else len(l[0]) for l in layers)
    out = [0.0] * length
    for l in layers:
        place(out, l[0], n(l[2]) if len(l) > 2 else 0, l[1])
    return out


def drive(x, amount):
    t = math.tanh
    k = 1.0 / math.tanh(amount)
    return [t(v * amount) * k for v in x]


def fit(x, dur):
    count = n(dur)
    return x[:count] + [0.0] * max(0, count - len(x))


# ----------------------------------------------------------------------------- space

_COMBS = (1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617)
_ALLPASSES = (556, 441, 341, 225)


def _comb(x, length, fb, damp):
    buf = [0.0] * length
    out = [0.0] * len(x)
    idx = 0
    store = 0.0
    d2 = 1.0 - damp
    for i, v in enumerate(x):
        o = buf[idx]
        store = o * d2 + store * damp
        buf[idx] = v + store * fb
        out[i] = o
        idx += 1
        if idx == length:
            idx = 0
    return out


def _allpass(x, length, g=0.5):
    buf = [0.0] * length
    out = [0.0] * len(x)
    idx = 0
    for i, v in enumerate(x):
        b = buf[idx]
        out[i] = b - v
        buf[idx] = v + b * g
        idx += 1
        if idx == length:
            idx = 0
    return out


def reverb_wet(x, size=0.6, decay=0.84, damp=0.3, combs=8):
    """Wet-only mono Freeverb. size scales the delay lengths (small room ... hall)."""
    scale = 0.35 + 0.9 * size
    total = [0.0] * len(x)
    for c in _COMBS[:combs]:
        y = _comb(x, max(8, int(c * scale)), decay, damp)
        total = [a + b for a, b in zip(total, y)]
    for ap in _ALLPASSES:
        total = _allpass(total, max(4, int(ap * scale)))
    g = 0.25 / combs
    return [v * g for v in total]


def reverb(x, wet=0.2, size=0.5, decay=0.8, damp=0.35, tail=0.5, predelay=0.0):
    src = [0.0] * n(predelay) + x + [0.0] * n(tail)
    w = reverb_wet(src, size, decay, damp)
    w = norm(w, 1.0) if w else w
    dry_peak = max(abs(v) for v in x)
    out = x + [0.0] * (len(w) - len(x))
    return [a + b * wet * dry_peak for a, b in zip(out, w)]


def echo_wet(x, time, fb=0.35, lp=3500.0, tail=0.0):
    """Feedback delay with a darkening loop. Returns wet only, len(x) + tail."""
    d = max(1, n(time))
    src = x + [0.0] * n(tail)
    buf = [0.0] * d
    a = 1 - math.exp(-TAU * lp / RATE)
    y = 0.0
    out = [0.0] * len(src)
    idx = 0
    for i, v in enumerate(src):
        o = buf[idx]
        y += a * (o - y)
        buf[idx] = v + y * fb
        out[i] = o
        idx += 1
        if idx == d:
            idx = 0
    return out


def echo(x, time, fb=0.3, wet=0.25, lp=3500.0, tail=0.3):
    w = echo_wet(x, time, fb, lp, tail)
    out = x + [0.0] * (len(w) - len(x))
    return [a + b * wet for a, b in zip(out, w)]


# ----------------------------------------------------------------------------- output

def db(v):
    return 20 * math.log10(max(v, 1e-12))


def loudness(x, window=0.1):
    """Max short-term loudness in dB: roughly K-weighted (HP 100 Hz, +4 dB above 2 kHz) RMS over `window`."""
    k = hp1(x, 100)
    k = [v + 0.58 * h for v, h in zip(k, hp1(k, 2000))]
    sq = [v * v for v in k]
    w = max(1, min(len(sq), n(window)))
    acc = best = sum(sq[:w])
    for i in range(w, len(sq)):
        acc += sq[i] - sq[i - w]
        if acc > best:
            best = acc
    return 10 * math.log10(max(best / w, 1e-12))


def write_wav(path, x, rate=RATE):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    data = bytearray()
    pack = struct.pack
    for v in x:
        s = int(round(v * 32767))
        data += pack("<h", 32767 if s > 32767 else (-32768 if s < -32768 else s))
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(bytes(data))
