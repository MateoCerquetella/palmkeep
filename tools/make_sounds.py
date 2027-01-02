#!/usr/bin/env python3
"""Synthesizes every Palmkeep sound effect into Palmkeep/Resources/Sounds/<name>.wav.

Neon cyberpunk tabletop battler: layered synthesis (noise transients + pitched bodies + sub
thumps + modal metal), short reverb/echo tails, gentle saturation, every file mono 44.1 kHz
16-bit, peak-normalised to -1 dBFS (very frequent sounds get a fixed trim below that).

Pure standard library (DSP lives in tools/synth.py), deterministic (each sound seeds its own RNG
from its name). Re-run after tweaking:
    python3 tools/make_sounds.py            # all sounds
    python3 tools/make_sounds.py laser hit  # just these
    python3 tools/make_sounds.py --out DIR  # somewhere else
"""
import math
import random
import sys
import zlib
from pathlib import Path

sys.dont_write_bytecode = True  # no __pycache__ in tools/
sys.path.insert(0, str(Path(__file__).resolve().parent))
from synth import (RATE, TAU, adsr, band, db, loudness, drive, echo, fit, fm, hz, mix, modal, mul, n, noise,  # noqa: E402
                   norm, osc, perc, place, reverb, seg, slow_random, supersaw, svf, vibrato, write_wav)

OUT = Path(__file__).resolve().parent.parent / "Palmkeep" / "Resources" / "Sounds"
R = random.Random(0)  # reseeded per sound
LOUD = -10.0  # default short-term loudness target (dB, see synth.loudness); frequent sounds sit lower

# ----------------------------------------------------------------------------- building blocks


def thump(f0, f1, dur, glide=0.04, decay=0.1, click=0.25):
    """Pitched-down sine kick: the sub/body layer of impacts."""
    f = seg([(0, f0), (glide, f1), (dur, f1 * 0.85)], dur, "exp")
    body = mul(osc(f, dur), perc(dur, 0.0008, decay))
    tick = mul(svf(noise(0.008, R), 2500, 0.7, "hp"), perc(0.008, 0.0002, 0.0015))
    return norm(mix((body, 1.0), (tick, click)))


def burst(dur, lo, hi, attack=0.0005, decay=0.03):
    """Band-limited noise burst."""
    return norm(mul(band(noise(dur, R), lo, hi), perc(dur, attack, decay)))


def sweep_noise(dur, cutoffs, q=1.2, kind="exp"):
    return norm(svf(noise(dur, R), seg(cutoffs, dur, kind), q, "bp"))


def metal(base, dur, decay=0.05, ratios=(1.0, 1.59, 2.14, 2.65, 3.16, 3.98), spread=0.02):
    parts = [(base * r * (1 + R.uniform(-spread, spread)), 1.0 / (1 + 0.6 * k), decay / (1 + 0.35 * k))
             for k, r in enumerate(ratios)]
    return norm(modal(parts, dur))


def debris(dur, count, start=0.05, span=0.8, lo=1500, hi=5500, gain_decay=0.5):
    """Scattered metal tinks and grit, thinning out over time."""
    out = [0.0] * n(dur)
    for _ in range(count):
        t = start + span * R.random() ** 1.6
        if t > dur - 0.03:
            continue
        f = R.uniform(lo, hi)
        g = math.exp(-(t - start) / gain_decay) * R.uniform(0.3, 1.0)
        ping = modal([(f, 1.0, R.uniform(0.006, 0.02)), (f * 1.47, 0.5, 0.008)], 0.12)
        grit = mul(band(noise(0.03, R), 1200, 7000), perc(0.03, 0.0003, 0.004))
        s = mix((ping, 0.6), (grit, 0.5))
        i0 = n(t)
        for i, v in enumerate(s):
            if i0 + i < len(out):
                out[i0 + i] += v * g
    return out


def blast(dur, scale=1.0, sub=(95, 30), lp=(7000, 220)):
    """Crack + sub boom + darkening noise body."""
    crack = burst(0.03, 1500, 12000, 0.0003, 0.008)
    boom = drive(thump(sub[0], sub[1], dur, glide=0.09, decay=0.22 * scale, click=0.1), 2.2)
    body = norm(mul(svf(noise(dur, R), seg([(0, lp[0]), (0.5 * scale, lp[1])], dur, "exp"), 0.8),
                    perc(dur, 0.002, 0.12 * scale)))
    return mix((crack, 0.7), (boom, 1.0), (body, 0.9))


def bell(freq, dur, decay=0.25, ratio=3.5, index=2.0, bright=0.2):
    ix = mul(perc(dur, 0.0005, decay * 0.4), index)
    tone = fm(freq, ratio, ix, dur)
    shine = osc(freq * 2.0, dur)
    return norm(mul(mix((tone, 1.0), (shine, bright)), perc(dur, 0.001, decay)))


def stab(midis, dur, cutoffs, amp_pts, scoop=0.0, voices=5, detune=0.012):
    """Detuned-saw synth brass chord with filter envelope."""
    count = n(dur)
    acc = [0.0] * count
    for m in midis:
        f = hz(m)
        if scoop:
            pitch = seg([(0, 2 ** (-scoop / 12)), (0.07, 1.0)], dur, "exp")
            f = [f * p for p in pitch]
        acc = [a + b for a, b in zip(acc, supersaw(f, dur, R, voices, detune))]
    acc = svf(acc, seg(cutoffs, dur, "exp"), 1.1, "lp")
    return norm(mul(acc, seg(amp_pts, dur)))


def finish(x, dur, loud=LOUD, sat=0.0, peak_db=-1.0, fade=0.012):
    """Fit to length, DC-block, optional soft saturation, fades, then level-match: bring the
    short-term loudness to `loud` dB, never letting the peak exceed `peak_db` dBFS."""
    x = fit(x, dur)
    x = svf(x, 22, 0.707, "hp")
    if sat:
        x = drive(norm(x), sat)
    fi, fo = n(0.0008), n(fade)
    for i in range(min(fi, len(x))):
        x[i] *= i / fi
    for i in range(min(fo, len(x))):
        x[len(x) - 1 - i] *= 0.5 - 0.5 * math.cos(math.pi * i / fo)
    x = norm(x, 10 ** (peak_db / 20))
    return mul(x, min(1.0, 10 ** ((loud - loudness(x)) / 20)))


# ----------------------------------------------------------------------------- sounds

def s_deploy():
    D = 0.6
    land = 0.36
    shimmer = [0.0] * n(D)
    for k, (f0, f1) in enumerate([(330, 880), (495, 1320), (660, 1760), (990, 2640), (1320, 3520)]):
        f = vibrato(seg([(0, f0), (land, f1), (D, f1)], D, "exp"), D, rate=11 + 3 * k, depth=0.006)
        tone = mul(osc(f, D, "sine" if k % 2 == 0 else "tri", R.random()), 1.0 / (1 + 0.4 * k))
        shimmer = [a + b for a, b in zip(shimmer, tone)]
    trem = [0.65 + 0.35 * math.sin(TAU * 26 * i / RATE) for i in range(n(D))]
    shimmer = mul(mul(norm(shimmer), trem), seg([(0, 0), (0.3, 1), (land, 0.8), (0.5, 0.12), (D, 0)], D))
    beam = mul(sweep_noise(D, [(0, 900), (land, 7500), (D, 7500)], q=3.5),
               seg([(0, 0), (0.32, 1), (land + 0.02, 0.2), (D, 0)], D))
    sparkle = mul(svf(mul(noise(D, R), [1.0 if R.random() < 0.002 else 0.0 for _ in range(n(D))]), 6000, 0.7, "hp"),
                  seg([(0, 0.2), (land, 1), (D, 0)], D))
    hit = thump(150, 46, 0.24, glide=0.05, decay=0.07, click=0.3)
    dust = burst(0.12, 200, 1800, 0.002, 0.03)
    x = mix((shimmer, 0.55), (beam, 0.32), (norm(sparkle), 0.25), (hit, 1.0, land), (dust, 0.3, land))
    return finish(reverb(x, wet=0.22, size=0.45, decay=0.78, tail=0.1), D, sat=1.3)


def s_cardLift():
    D = 0.15
    tick = mix((mul(osc(3400, 0.02), perc(0.02, 0.0003, 0.003)), 0.6),
               (burst(0.01, 4000, 12000, 0.0002, 0.0015), 0.5))
    swish = mul(sweep_noise(D, [(0, 1300), (D, 5200)], q=1.1), seg([(0, 0), (0.045, 1), (D, 0)], D))
    return finish(mix((tick, 1.0), (swish, 0.55)), D, loud=-19)


def s_cardDrop():
    D = 0.2
    body = thump(230, 85, D, glide=0.025, decay=0.035, click=0.2)
    shell = metal(410, D, decay=0.025, ratios=(1.0, 2.12, 3.56), spread=0.0)
    knock = burst(0.05, 150, 2500, 0.0004, 0.008)
    lock = burst(0.02, 2500, 9000, 0.0002, 0.0025)
    x = mix((body, 1.0), (shell, 0.3), (knock, 0.6), (lock, 0.35, 0.03))
    return finish(reverb(x, wet=0.12, size=0.25, decay=0.7, tail=0.05), D, sat=1.4)


def s_nope():
    D = 0.25

    def buzz(f, dur=0.085):
        tone = mix((osc(f, dur, "saw"), 1.0), (osc(f * 1.012, dur, "square"), 0.6))
        tone = svf(tone, 750, 1.6, "lp")
        return norm(mul(drive(norm(tone), 1.8), adsr(dur, 0.003, 0.05, 0.7, 0.015)))

    x = mix((buzz(150), 1.0), (buzz(120, 0.1), 0.95, 0.12))
    return finish(reverb(x, wet=0.08, size=0.2, decay=0.6, tail=0.04), D, loud=-13)


def s_laser():
    D = 0.15
    f = seg([(0, 2900), (0.11, 380), (D, 330)], D, "exp")
    core = mix((osc(f, D, "saw"), 0.6), (osc([v * 1.01 for v in f], D, "saw", 0.3), 0.6), (osc(f, D), 0.8))
    core = svf(core, [min(9000, v * 3) for v in f], 1.4, "lp")
    core = mul(norm(core), perc(D, 0.0008, 0.035))
    tss = burst(0.03, 5000, 14000, 0.0002, 0.006)
    kick = thump(220, 90, 0.04, glide=0.02, decay=0.012, click=0)
    x = mix((core, 1.0), (tss, 0.3), (kick, 0.3))
    return finish(echo(x, 0.045, fb=0.2, wet=0.18, lp=3000, tail=0.05), D, loud=-18)


def s_cannon():
    D = 0.35
    boom = drive(thump(125, 40, D, glide=0.06, decay=0.1, click=0.15), 2.2)
    body = norm(mul(svf(noise(D, R), seg([(0, 6000), (0.15, 450), (D, 300)], D, "exp"), 0.8), perc(D, 0.001, 0.045)))
    crack = burst(0.02, 2500, 14000, 0.0002, 0.005)
    clank = metal(300, D, decay=0.045)
    x = mix((boom, 1.0), (body, 0.8), (crack, 0.55), (clank, 0.2))
    return finish(reverb(x, wet=0.2, size=0.5, decay=0.8, tail=0.1), D, sat=1.6)


def s_flame():
    D = 0.5
    shape = seg([(0, 0), (0.035, 1), (0.3, 0.75), (D, 0)], D)
    flutter = [0.75 + 0.25 * v for v in slow_random(D, 22, R)]
    roar = norm(svf(noise(D, R), seg([(0, 600), (0.06, 1800), (D, 700)], D, "exp"), 0.9))
    mid = norm(svf(noise(D, R), 800, 1.8, "bp"))
    hiss = norm(svf(noise(D, R), 4500, 0.7, "hp"))
    spikes = [R.uniform(-1, 1) if R.random() < 0.006 else 0.0 for _ in range(n(D))]
    crackle = norm(svf(spikes, 1800, 0.7, "hp"))
    whoomp = mix((thump(95, 45, 0.25, glide=0.05, decay=0.08, click=0), 1.0),
                 (norm(mul(svf(noise(0.25, R), 280, 0.7), perc(0.25, 0.01, 0.06))), 0.8))
    body = mul(mul(mix((roar, 1.0), (mid, 0.45), (hiss, 0.12)), flutter), shape)
    x = mix((norm(body), 1.0), (mul(crackle, shape), 0.35), (norm(whoomp), 0.6))
    return finish(reverb(x, wet=0.15, size=0.4, decay=0.75, tail=0.08), D, sat=1.5)


def s_zap():
    D = 0.7
    f = seg([(0, 2200), (0.5, 65), (D, 55)], D, "exp")
    sweep = svf(mix((osc(f, D, "saw"), 1.0), (osc([v * 1.5 for v in f], D, "square"), 0.4)),
                [min(12000, v * 5) for v in f], 2.0, "lp")
    sweep = mul(norm(sweep), perc(D, 0.002, 0.22))
    # Electric arcs: high noise chopped by a random gate, ring-modulated with a mains buzz.
    gate, state, left = [], 0.0, 0
    for _ in range(n(D)):
        if left <= 0:
            state = 1.0 if R.random() < 0.55 else 0.0
            left = R.randint(int(0.002 * RATE), int(0.012 * RATE))
        left -= 1
        gate.append(state)
    gate = svf(gate, 900, 0.7, "lp")
    arcs = mul(svf(noise(D, R), 2600, 0.7, "hp"), gate)
    hum = osc(95, D, "square")
    arcs = mul(mix((arcs, 1.0), (mul(arcs, hum), 0.8)), perc(D, 0.001, 0.16))
    sub = thump(90, 34, D, glide=0.08, decay=0.16, click=0.2)
    x = mix((sweep, 0.9), (norm(arcs), 0.6), (sub, 0.9))
    return finish(reverb(x, wet=0.22, size=0.55, decay=0.8, tail=0.15), D, sat=1.7)


def s_orbitalCharge():
    D = 0.7
    base = seg([(0, 220), (0.66, 1900), (D, 1900)], D, "exp")
    lfo_rate = seg([(0, 5), (D, 32)], D)
    ph, f = 0.0, []
    for i, v in enumerate(base):
        ph += lfo_rate[i] / RATE
        f.append(v * (1 + 0.012 * math.sin(TAU * ph)))
    whine = mix((osc(f, D), 1.0), (osc([v * 1.006 for v in f], D, "sine", 0.4), 0.7),
                (svf(osc([v * 0.5 for v in f], D, "saw"), 2500, 0.8), 0.35))
    riser = sweep_noise(D, [(0, 500), (D, 9000)], q=3.0)
    hum = osc(55, D)
    amp = seg([(0, 0), (0.62, 1), (0.67, 1), (D, 0)], D)
    x = mix((norm(whine), 1.0), (riser, 0.35), (hum, 0.3))
    x = mul(x, [a ** 1.5 for a in amp])
    return finish(reverb(x, wet=0.18, size=0.5, decay=0.75, tail=0.05), D)


def s_orbitalBoom():
    D = 1.2
    main = blast(D, scale=1.6, sub=(90, 27), lp=(8000, 180))
    rumble = norm(mul(svf(noise(D, R), 160, 0.8), perc(D, 0.03, 0.45)))
    rumble = mul(rumble, [0.8 + 0.2 * v for v in slow_random(D, 9, R)])
    bits = debris(D, 34, start=0.07, span=0.9)
    sizzle = mul(norm(svf(noise(D, R), 5000, 0.7, "hp")), perc(D, 0.01, 0.12))
    x = mix((main, 1.0), (rumble, 0.6), (norm(bits), 0.3), (sizzle, 0.12))
    return finish(reverb(x, wet=0.28, size=0.85, decay=0.86, tail=0.3), D, sat=2.0)


def s_explode():
    D = 0.4
    pop = mul(osc(seg([(0, 750), (0.06, 110), (D, 90)], D, "exp"), D), perc(D, 0.0008, 0.035))
    sub = thump(115, 44, D, glide=0.05, decay=0.07, click=0.2)
    grains = []
    for i in range(n(D)):
        if i % n(0.007) == 0:
            g = R.uniform(0.2, 1.0) * math.exp(-i / RATE / 0.09)
        grains.append(g)
    crunch = mul(band(noise(D, R), 1400, 7000), svf(grains, 300, 0.7))
    clank = metal(720, D, decay=0.06)
    bits = debris(D, 8, start=0.04, span=0.25, gain_decay=0.12)
    x = mix((norm(pop), 0.7), (sub, 0.9), (norm(crunch), 0.7), (clank, 0.35), (norm(bits), 0.25))
    return finish(reverb(x, wet=0.15, size=0.35, decay=0.75, tail=0.08), D, sat=1.7)


def s_bigExplode():
    D = 1.8
    a = blast(D, scale=1.5, sub=(85, 26), lp=(8000, 200))
    b = blast(1.2, scale=1.0, sub=(110, 40), lp=(6000, 300))
    c = blast(1.0, scale=0.8, sub=(120, 45), lp=(5000, 400))
    rumble = norm(mul(svf(noise(D, R), 120, 0.9), seg([(0, 0), (0.08, 1), (0.6, 0.7), (D, 0)], D)))
    rumble = mul(rumble, [0.75 + 0.25 * v for v in slow_random(D, 7, R)])
    crunch = metal(520, 0.6, decay=0.09)
    bits = debris(D, 60, start=0.06, span=1.3, gain_decay=0.6)
    x = mix((a, 1.0), (b, 0.6, 0.15), (c, 0.45, 0.34), (rumble, 0.7), (crunch, 0.3, 0.02), (norm(bits), 0.3))
    return finish(reverb(x, wet=0.3, size=0.9, decay=0.87, tail=0.4), D, sat=2.2, fade=0.05)


def s_hit():
    D = 0.1
    ping = norm(modal([(2650, 1.0, 0.022), (3910, 0.7, 0.016), (5340, 0.45, 0.011), (1780, 0.4, 0.028)], D))
    tick = burst(0.015, 3000, 12000, 0.0002, 0.003)
    knock = thump(420, 180, 0.05, glide=0.015, decay=0.01, click=0)
    x = mix((ping, 0.55), (tick, 0.8), (knock, 0.35))
    return finish(reverb(x, wet=0.07, size=0.2, decay=0.6, tail=0.03), D, loud=-24)


def s_punch():
    D = 0.15
    clank = metal(523, D, decay=0.05, ratios=(1.0, 1.6, 2.47, 3.57, 5.18))
    body = thump(190, 70, D, glide=0.03, decay=0.035, click=0.3)
    grit = burst(0.04, 800, 6000, 0.0004, 0.008)
    x = mix((clank, 0.75), (body, 1.0), (grit, 0.55))
    return finish(reverb(x, wet=0.1, size=0.3, decay=0.7, tail=0.04), D, sat=1.6)


def s_flick():
    D = 0.3
    snap = mix((norm(mul(svf(noise(0.03, R), 2300, 1.3, "bp"), perc(0.03, 0.0002, 0.005))), 1.0),
               (burst(0.01, 6000, 15000, 0.0001, 0.0015), 0.5),
               (mul(osc(1700, 0.02), perc(0.02, 0.0003, 0.004)), 0.4))
    swoosh = mul(sweep_noise(D, [(0, 700), (0.12, 3400), (D, 1000)], q=1.6),
                 seg([(0, 0), (0.015, 0.1), (0.09, 1), (D, 0)], D))
    air = mul(norm(svf(noise(D, R), 450, 0.7)), seg([(0, 0), (0.08, 1), (D, 0)], D))
    return finish(mix((snap, 1.0), (swoosh, 0.55), (air, 0.25)), D, loud=-13, sat=1.5)


def s_fall():
    D = 0.9
    f = vibrato(seg([(0, 1900), (0.85, 360), (D, 340)], D, "exp"), D, rate=7, depth=0.015, delay=0.05)
    tone = mix((osc(f, D), 1.0), (osc([v * 2 for v in f], D), 0.1))
    breath = norm(svf(noise(D, R), f, 9, "bp"))
    x = mix((norm(tone), 1.0), (breath, 0.15))
    x = svf(x, seg([(0, 9000), (D, 1600)], D, "exp"), 0.7)
    x = mul(x, seg([(0, 0), (0.03, 1), (0.45, 0.6), (D, 0)], D))
    return finish(echo(x, 0.11, fb=0.3, wet=0.25, lp=3000, tail=0.1), D, loud=-12, fade=0.05)


def s_thud():
    D = 0.2
    body = thump(150, 52, D, glide=0.04, decay=0.055, click=0.15)
    knock = norm(modal([(245, 1.0, 0.03), (410, 0.5, 0.018), (690, 0.25, 0.01)], D))
    grit = burst(0.04, 120, 900, 0.0005, 0.012)
    x = mix((body, 1.0), (knock, 0.4), (grit, 0.5))
    return finish(reverb(x, wet=0.08, size=0.25, decay=0.65, tail=0.04), D, sat=1.4)


def s_star():
    D = 0.8
    a = bell(hz(88), D, decay=0.3, ratio=3.5, index=1.8)       # E6
    b = bell(hz(95), D, decay=0.4, ratio=3.5, index=1.6)       # B6
    warm = mul(osc(hz(76), D), perc(D, 0.002, 0.15))           # E5 body
    shine = mul(osc(seg([(0, 2000), (0.4, 4200)], D, "exp"), D), seg([(0, 0), (0.08, 1), (0.5, 0)], D))
    glit = mul(svf(mul(noise(D, R), [1.0 if R.random() < 0.003 else 0.0 for _ in range(n(D))]), 7000, 0.7, "hp"),
               perc(D, 0.05, 0.2))
    x = mix((a, 0.8), (b, 0.9, 0.075), (warm, 0.3), (shine, 0.06), (norm(glit), 0.25))
    return finish(reverb(x, wet=0.3, size=0.6, decay=0.82, tail=0.3), D, loud=-12, fade=0.06)


def s_horn():
    D = 1.2
    chord = stab([45, 52, 57, 64], D, [(0, 350), (0.05, 4200), (0.35, 1700), (D, 650)],
                 [(0, 0), (0.012, 1), (0.25, 0.75), (0.9, 0.4), (D, 0)], scoop=1.2, voices=7)
    sub = mul(osc(hz(33), D), seg([(0, 0), (0.01, 1), (0.6, 0.6), (D, 0)], D))
    hit = thump(110, 40, 0.5, glide=0.06, decay=0.14, click=0.2)
    crash = mul(norm(svf(noise(D, R), 5000, 0.7, "hp")), perc(D, 0.002, 0.25))
    x = mix((drive(chord, 1.4), 1.0), (sub, 0.45), (hit, 0.7), (crash, 0.12))
    return finish(reverb(x, wet=0.28, size=0.8, decay=0.84, tail=0.4), D, sat=1.3, fade=0.08)


def s_countdown():
    D = 0.12
    tone = mix((osc(880, D), 1.0), (osc(1760, D), 0.35), (osc(2640, D), 0.08))
    x = mul(tone, perc(D, 0.002, 0.03))
    return finish(reverb(x, wet=0.1, size=0.2, decay=0.6, tail=0.03), D, loud=-15)


def s_overtime():
    D = 1.2
    alarm = [0.0] * n(D)
    for k in range(4):
        m = 81 if k % 2 == 0 else 76
        dur = 0.15
        tone = mix((osc(hz(m), dur, "saw"), 1.0), (osc(hz(m) * 1.007, dur, "square"), 0.5))
        tone = mul(svf(tone, 3200, 1.2), adsr(dur, 0.004, 0.08, 0.7, 0.02))
        i0 = n(k * 0.18)
        g = 1.0 - 0.15 * k
        for i, v in enumerate(tone):
            alarm[i0 + i] += v * g
    rf = seg([(0, 110), (1.12, 880), (D, 880)], D, "exp")
    riser = svf(supersaw(rf, D, R, 5, 0.015), [v * 4 for v in rf], 1.3)
    hiss = sweep_noise(D, [(0, 500), (D, 9000)], q=2.0)
    ramp = seg([(0, 0), (1.12, 1), (D, 0)], D)
    ramp = [v * v for v in ramp]
    x = mix((norm(alarm), 0.8), (mul(norm(riser), ramp), 0.7), (mul(hiss, ramp), 0.35))
    return finish(reverb(x, wet=0.2, size=0.5, decay=0.78, tail=0.1), D, sat=1.3, fade=0.04)


def s_alarm():
    D = 0.5

    def chirp(dur=0.17):
        f = seg([(0, 880), (0.09, 1480), (dur, 1480)], dur, "exp")
        tone = mix((osc(f, dur, "saw"), 1.0), (osc(f, dur, "square", 0.25), 0.5), (osc([v / 2 for v in f], dur), 0.6))
        return norm(mul(svf(tone, 3400, 1.0), adsr(dur, 0.004, 0.1, 0.8, 0.04)))

    x = mix((chirp(), 1.0), (chirp(), 1.0, 0.22))
    return finish(reverb(x, wet=0.18, size=0.4, decay=0.75, tail=0.1), D, sat=1.2, loud=-12, fade=0.03)


def kit_kick(dur=0.4):
    return drive(thump(170, 48, dur, glide=0.035, decay=0.13, click=0.3), 1.6)


def kit_snare(dur=0.35):
    body = mul(osc(seg([(0, 230), (0.03, 185)], dur, "exp"), dur), perc(dur, 0.0005, 0.05))
    rattle = norm(mul(svf(noise(dur, R), 2400, 0.6, "bp"), perc(dur, 0.0005, 0.1)))
    sizzle = norm(mul(svf(noise(dur, R), 6000, 0.7, "hp"), perc(dur, 0.0005, 0.06)))
    return norm(mix((body, 0.7), (rattle, 0.9), (sizzle, 0.4)))


def s_victory():
    D = 3.0
    hits = [  # (time, midis, length)
        (0.00, [57, 61, 64, 69, 76], 0.13), (0.15, [57, 61, 64, 69, 76], 0.13), (0.30, [57, 61, 64, 69, 76], 0.13),
        (0.45, [53, 57, 60, 65, 77], 0.36), (0.85, [55, 59, 62, 67, 79], 0.36), (1.25, [57, 61, 64, 69, 76, 81], 1.75),
    ]
    bass = {0.0: 33, 0.15: 33, 0.30: 33, 0.45: 29, 0.85: 31, 1.25: 33}
    layers = []
    for t, chord, length in hits:
        rel = 0.06 if length < 0.5 else 1.2
        pts = [(0, 0), (0.008, 1), (length * 0.6, 0.8), (length, 0.6 if length > 0.5 else 0.5), (length + rel, 0)]
        dur = length + rel
        cut = [(0, 500), (0.04, 5000), (dur * 0.5, 2000), (dur, 900)]
        layers.append((stab(chord, dur, cut, pts, scoop=0.6 if length > 0.3 else 0.0, voices=5), 1.0, t))
        b = mul(mix((osc(hz(bass[t]), dur), 1.0), (osc(hz(bass[t] + 12), dur, "saw"), 0.25)), seg(pts, dur))
        layers.append((norm(b), 0.4, t))
        layers.append((kit_kick(), 0.55 if t < 1.2 else 0.8, t))
        if t < 1.2:
            layers.append((kit_snare(), 0.3 + 0.1 * (t > 0.4), t))
    crash = mul(norm(mix((svf(noise(D, R), 4500, 0.7, "hp"), 1.0), (osc(531, D, "square"), 0.05))), perc(D, 0.001, 0.6))
    layers.append((crash, 0.18, 1.25))
    for k, m in enumerate([81, 85, 88, 93, 97, 100]):
        layers.append((bell(hz(m), 0.9, decay=0.25, ratio=2.0, index=1.0), 0.16, 1.32 + k * 0.075))
    x = mix(*layers)
    x = reverb(x, wet=0.25, size=0.85, decay=0.85, tail=0.6)
    return finish(x, D, sat=1.3, fade=0.3)


def s_defeat():
    D = 2.5
    steps = [(0.0, 76, [57, 60, 64], 33), (0.45, 74, [55, 59, 62], 31), (0.9, 72, [53, 57, 60], 29), (1.35, 71, [52, 56, 59], 28)]
    layers = []
    for k, (t, lead, chord, root) in enumerate(steps):
        last = k == len(steps) - 1
        dur = (D - t) if last else 0.55
        droop = seg([(0, 1.0), (0.35, 1.0), (dur, 2 ** (-1.2 / 12))], dur, "exp") if last else [1.0] * n(dur)
        amp = seg([(0, 0), (0.02, 1), (dur * 0.5, 0.7), (dur, 0)], dur)
        lf = vibrato([hz(lead) * d for d in droop], dur, rate=4.5, depth=0.006, delay=0.12)
        ld = mix((supersaw(lf, dur, R, 3, 0.006), 1.0), (osc(lf, dur, "square"), 0.3))
        ld = mul(norm(svf(ld, seg([(0, 2600), (dur, 700)], dur, "exp"), 0.9)), amp)
        pad = [0.0] * n(dur)
        for m in chord:
            pf = [hz(m) * d for d in droop]
            pad = [a + b for a, b in zip(pad, supersaw(pf, dur, R, 4, 0.01))]
        pad = mul(norm(svf(pad, 1100 if not last else seg([(0, 1100), (dur, 300)], dur, "exp"), 0.7)), amp)
        sub = mul(osc([hz(root) * d for d in droop], dur), amp)
        layers += [(ld, 0.6, t), (pad, 0.45, t), (sub, 0.4, t)]
    x = mix(*layers)
    return finish(reverb(x, wet=0.3, size=0.8, decay=0.85, tail=0.5), D, loud=-12, fade=0.2)


def s_coin():
    D = 0.2
    a = bell(hz(83), 0.1, decay=0.03, ratio=2.0, index=1.2, bright=0.3)   # B5
    b = bell(hz(88), 0.18, decay=0.07, ratio=2.0, index=1.2, bright=0.3)  # E6
    x = mix((a, 0.7), (b, 1.0, 0.05))
    return finish(reverb(x, wet=0.15, size=0.3, decay=0.7, tail=0.05), D, loud=-13, fade=0.03)


def s_upgrade():
    """Scrap spent, the card powers up: two scrap clinks, a rising synth arpeggio and a bright lock-in."""
    D = 0.85
    layers = [(metal(2300, 0.12, decay=0.025), 0.35), (metal(2900, 0.12, decay=0.02), 0.3, 0.05)]
    for k, m in enumerate([64, 68, 71, 76, 80]):          # E4 major, climbing
        dur = 0.16
        tone = mix((osc(hz(m), dur, "square"), 0.45), (osc(hz(m) * 1.004, dur, "saw"), 0.55))
        tone = svf(tone, seg([(0, 8000), (0.08, 1800)], dur, "exp"), 1.6)
        layers.append((norm(mul(tone, perc(dur, 0.001, 0.05))), 0.32 + 0.05 * k, 0.1 + k * 0.05))
    rise = mul(sweep_noise(0.34, [(0, 600), (0.32, 9000)], q=3.0), seg([(0, 0), (0.3, 1), (0.34, 0)], 0.34))
    layers.append((rise, 0.22, 0.06))
    lock = 0.38
    layers.append((thump(150, 55, 0.22, glide=0.03, decay=0.05, click=0.35), 0.8, lock))
    layers.append((bell(hz(88), 0.45, decay=0.16, ratio=3.5, index=1.6, bright=0.3), 0.6, lock))
    layers.append((bell(hz(95), 0.4, decay=0.2, ratio=3.5, index=1.4, bright=0.3), 0.45, lock + 0.06))
    x = mix(*layers)
    return finish(reverb(x, wet=0.22, size=0.5, decay=0.78, tail=0.2), D, loud=-11, sat=1.2, fade=0.08)


def voice(notes, dur, buzz=0.12, wobble=0.012, lp=4600):
    """A small robot talking: a whistle gliding through (time, Hz) points, out of a speaker the size of a coin."""
    f = vibrato(seg(notes, dur, "exp"), dur, 31, wobble)
    tone = mix((osc(f, dur), 1.0), (osc(f, dur, "square"), buzz), (osc([2.003 * v for v in f], dur), 0.22))
    return norm(svf(svf(tone, 380, 0.8, "hp"), lp, 1.2, "lp"))


def say(*syllables, dur):
    """Syllables one after another: (start, length, notes, loud)."""
    out = [0.0] * n(dur)
    for start, length, notes, loud in syllables:
        x = mul(voice(notes, length), seg([(0, 0), (0.008, 1), (length * 0.7, 0.85), (length, 0)], length))
        place(out, x, n(start), loud)
    return out


def arcing(dur, rate=0.55, lo=2600, shortest=0.002, longest=0.012):
    """Electricity: high noise that jumps on and off, with the mains in it."""
    gate, state, left = [], 0.0, 0
    for _ in range(n(dur)):
        if left <= 0:
            state = 1.0 if R.random() < rate else 0.0
            left = R.randint(int(shortest * RATE), int(longest * RATE))
        left -= 1
        gate.append(state)
    x = mul(svf(noise(dur, R), lo, 0.7, "hp"), svf(gate, 1200, 0.7, "lp"))
    return norm(mix((x, 1.0), (mul(x, osc(95, dur, "square")), 0.8)))


def servo(f0, f1, dur):
    """A lid's little motor."""
    x = svf(osc(seg([(0, f0), (dur, f1)], dur, "exp"), dur, "saw"), 2200, 1.6, "bp")
    return norm(mul(x, seg([(0, 0), (0.006, 1), (dur * 0.8, 0.8), (dur, 0)], dur)))


def tick(base=2400, dur=0.05):
    return norm(mix((metal(base, dur, decay=0.007, ratios=(1.0, 1.71, 2.6)), 1.0), (burst(0.01, 3000, 11000, 0.0002, 0.0014), 0.6)))


def s_shockWake():
    """Your fingers are close: its lids snap open and it asks who's there."""
    D = 0.42
    talk = say((0.05, 0.075, [(0, 640), (0.075, 980)], 0.8), (0.155, 0.17, [(0, 900), (0.06, 1020), (0.17, 1880)], 1.0), dur=D)
    x = mix((talk, 1.0), (servo(320, 980, 0.05), 0.35), (tick(2100), 0.5, 0.045))
    return finish(reverb(x, wet=0.1, size=0.2, decay=0.6, tail=0.04), D, loud=-17, fade=0.03)


def s_shockGrab():
    """You have it: a clamp of magnets, and a squeak it didn't mean to make."""
    D = 0.3
    clamp = mix((thump(300, 105, 0.14, glide=0.02, decay=0.03, click=0.3), 1.0), (tick(1500, 0.08), 0.7), (tick(2300), 0.4, 0.014))
    yip = say((0.03, 0.07, [(0, 1500), (0.03, 2100), (0.07, 1750)], 1.0), dur=D)
    hum = mul(svf(osc(110, 0.26, "saw"), 700, 1.0, "lp"), seg([(0, 0), (0.03, 1), (0.26, 0)], 0.26))
    x = mix((norm(clamp), 1.0), (yip, 0.55), (norm(hum), 0.28, 0.02))
    return finish(reverb(x, wet=0.08, size=0.2, decay=0.6, tail=0.03), D, loud=-15, sat=1.3, fade=0.03)


def s_shockHop():
    """The next one rolls over the fork, delighted, and drops into the pouch."""
    D = 0.5
    glee = say((0.0, 0.10, [(0, 700), (0.1, 1150)], 0.8), (0.11, 0.17, [(0, 980), (0.09, 1700), (0.17, 1350)], 1.0), dur=D)
    roll = mul(sweep_noise(0.32, [(0, 700), (0.16, 2100), (0.32, 900)], q=2.2), seg([(0, 0), (0.12, 1), (0.32, 0)], 0.32))
    land = mix((thump(240, 95, 0.12, glide=0.02, decay=0.03, click=0.25), 1.0), (tick(1700, 0.07), 0.6))
    x = mix((glee, 0.8), (roll, 0.22), (norm(land), 0.9, 0.335))
    return finish(reverb(x, wet=0.1, size=0.22, decay=0.6, tail=0.03), D, loud=-17, fade=0.03)


def charge(k, dur, loud):
    """The coil winding up through its k-th third: two clicks of a ratchet, and a whine that ends higher than it began."""
    low, high = 150 * 1.55 ** k, 150 * 1.55 ** (k + 1.15)
    f = seg([(0, low), (dur * 0.55, high), (dur, high * 0.985)], dur, "exp")
    coil = mix((osc(f, dur, "saw"), 1.0), (osc([2.004 * v for v in f], dur, "saw"), 0.5), (osc([4.01 * v for v in f], dur), 0.25))
    coil = svf(coil, [min(9000, v * (5 + 2.5 * k)) for v in f], 2.2, "lp")
    beat = [0.8 + 0.2 * math.sin(TAU * (17 + 9 * k) * i / RATE) for i in range(n(dur))]
    coil = mul(mul(norm(coil), beat), seg([(0, 0), (0.04, 0.7), (dur * 0.5, 1), (dur, 0)], dur))
    layers = [(coil, 0.75), (tick(1250 + 330 * k, 0.07), 0.8), (tick(1500 + 380 * k, 0.07), 0.6, 0.045)]
    return layers, loud


def s_shockCharge1():
    layers, loud = charge(0, 0.34, -20)
    return finish(reverb(mix(*layers), wet=0.06, size=0.2, decay=0.6, tail=0.03), 0.34, loud=loud, sat=1.3, fade=0.05)


def s_shockCharge2():
    layers, loud = charge(1, 0.38, -18.5)
    return finish(reverb(mix(*layers), wet=0.07, size=0.2, decay=0.6, tail=0.03), 0.38, loud=loud, sat=1.4, fade=0.05)


def s_shockCharge3():
    """Full: it can't take any more, and says so."""
    D = 0.62
    layers, loud = charge(2, 0.55, -16)
    layers += [(mul(arcing(0.45), seg([(0, 0), (0.05, 1), (0.45, 0)], 0.45)), 0.4, 0.08), (bell(hz(88), 0.4, decay=0.1), 0.32, 0.10), (bell(hz(95), 0.4, decay=0.12), 0.36, 0.17)]
    return finish(reverb(mix(*layers), wet=0.1, size=0.25, decay=0.65, tail=0.05), D, loud=loud, sat=1.5, fade=0.06)


def s_shockCrackle():
    """A spark jumping off it while it's held at full."""
    D = 0.16
    x = mix((mul(arcing(D, rate=0.45, shortest=0.001, longest=0.007), perc(D, 0.001, 0.045)), 1.0), (mul(osc(seg([(0, 3100), (0.05, 900), (D, 700)], D, "exp"), D, "saw"), perc(D, 0.0005, 0.012)), 0.35))
    return finish(x, D, loud=-18, sat=1.3, fade=0.03)


def s_shockLaunch():
    """The bands and the coil let go at once: a hard magnetic slap, a streak of current, and the bot, having the time of its life."""
    D = 0.8
    slap = mix((thump(420, 62, 0.26, glide=0.035, decay=0.06, click=0.3), 1.0), (burst(0.02, 1500, 12000, 0.0002, 0.004), 0.8), (metal(410, 0.2, decay=0.03), 0.3))
    f = seg([(0, 3400), (0.09, 950), (0.3, 420), (D, 300)], D, "exp")
    streak = svf(mix((osc(f, D, "saw"), 1.0), (osc([v * 1.51 for v in f], D, "square"), 0.35)), [min(12000, v * 4) for v in f], 2.0, "lp")
    streak = mul(norm(streak), perc(D, 0.001, 0.07))
    arcs = mul(arcing(0.3), perc(0.3, 0.001, 0.06))
    whee = mul(voice([(0, 900), (0.10, 1850), (0.55, 1250), (0.66, 1180)], 0.66, wobble=0.03), seg([(0, 0), (0.05, 1), (0.25, 0.6), (0.66, 0)], 0.66))
    rush = mul(sweep_noise(0.45, [(0, 900), (0.1, 3800), (0.45, 1100)], q=1.4), seg([(0, 0), (0.02, 0.3), (0.09, 1), (0.45, 0)], 0.45))
    x = mix((norm(slap), 1.0), (streak, 0.5), (arcs, 0.4), (whee, 0.34, 0.05), (rush, 0.28))
    return finish(reverb(x, wet=0.12, size=0.35, decay=0.7, tail=0.08), D, loud=-11.5, sat=1.6, fade=0.06)


def s_shockHit():
    """It goes off: the crack of a bolt, a body blow under it, current crawling away over the deck, bits of shell coming down."""
    D = 1.15
    crack = mix((burst(0.018, 1800, 15000, 0.0001, 0.003), 1.0), (burst(0.02, 2500, 14000, 0.0001, 0.004), 0.75, 0.013), (burst(0.03, 1200, 9000, 0.0002, 0.006), 0.5, 0.034))
    f = seg([(0, 5200), (0.05, 1300), (0.28, 120), (0.5, 70)], 0.5, "exp")
    rip = mul(svf(mix((osc(f, 0.5, "saw"), 1.0), (osc([v * 1.498 for v in f], 0.5, "square"), 0.45)), [min(14000, v * 4.5) for v in f], 1.8, "lp"), perc(0.5, 0.0006, 0.10))
    boom = drive(thump(150, 36, 0.8, glide=0.07, decay=0.17, click=0.15), 2.2)
    air = norm(mul(svf(noise(0.7, R), seg([(0, 9000), (0.12, 1500), (0.7, 260)], 0.7, "exp"), 0.8), perc(0.7, 0.001, 0.10)))
    crawl = mul(arcing(D, rate=0.5), seg([(0, 0), (0.01, 1), (0.16, 0.55), (0.5, 0.28), (0.95, 0)], D))
    late = [0.0] * n(D)                    # a few last jumps, further and further apart
    for t in (0.36, 0.50, 0.68, 0.88):
        place(late, mul(arcing(0.06, rate=0.6, shortest=0.001, longest=0.005), perc(0.06, 0.001, 0.016)), n(t), 1.25 - t)
    bits = debris(D, 12, start=0.12, span=0.7, gain_decay=0.3)
    x = mix((norm(crack), 0.9), (norm(rip), 0.6), (boom, 1.0), (air, 0.55), (crawl, 0.42), (late, 0.4), (norm(bits), 0.2))
    return finish(reverb(x, wet=0.2, size=0.6, decay=0.8, tail=0.15), D, sat=1.9, fade=0.08)


def s_botReady():
    """A light robot of yours reporting in."""
    D = 0.34
    talk = say((0.02, 0.07, [(0, 760), (0.07, 1050)], 0.8), (0.105, 0.06, [(0, 1240), (0.06, 1180)], 0.7), (0.18, 0.11, [(0, 1080), (0.05, 1620), (0.11, 1560)], 1.0), dur=D)
    squelch = mul(band(noise(0.03, R), 1500, 6000), perc(0.03, 0.001, 0.008))
    x = mix((talk, 1.0), (norm(squelch), 0.18), (norm(squelch), 0.14, 0.295))
    return finish(reverb(x, wet=0.1, size=0.22, decay=0.6, tail=0.03), D, loud=-18, fade=0.03)


def s_botHeavy():
    """A big one: two words from the bottom of its chest, and its hydraulics settling."""
    D = 0.62
    def word(notes, length):
        f = vibrato(seg(notes, length, "exp"), length, 38, 0.02)
        buzz = drive(norm(mix((osc(f, length, "saw"), 1.0), (osc([v * 0.5 for v in f], length, "square"), 0.7))), 1.8)
        x = mix((svf(buzz, 430, 3.0, "bp"), 1.0), (svf(buzz, 980, 4.0, "bp"), 0.6), (svf(buzz, 2100, 5.0, "bp"), 0.25))
        return mul(norm(x), seg([(0, 0), (0.015, 1), (length * 0.7, 0.8), (length, 0)], length))
    hiss = mul(band(noise(0.26, R), 2200, 9000), seg([(0, 0), (0.02, 1), (0.26, 0)], 0.26))
    x = mix((word([(0, 98), (0.14, 128)], 0.14), 0.9, 0.02), (word([(0, 146), (0.09, 118), (0.22, 104)], 0.22), 1.0, 0.18), (norm(hiss), 0.13, 0.35), (thump(120, 50, 0.16, glide=0.03, decay=0.04, click=0.1), 0.4, 0.36))
    return finish(reverb(x, wet=0.12, size=0.35, decay=0.7, tail=0.05), D, loud=-15, sat=1.4, fade=0.04)


def s_foeReady():
    """One of theirs: a threat through a broken speaker."""
    D = 0.42
    f = vibrato(seg([(0, 430), (0.10, 300), (0.12, 520), (0.30, 210), (D, 190)], D, "exp"), D, 53, 0.05)
    x = mul(mix((osc(f, D, "square"), 1.0), (osc([v * 1.414 for v in f], D, "saw"), 0.6)), osc(71, D))
    stutter = [0.0 if 0.10 < i / RATE < 0.125 or 0.215 < i / RATE < 0.235 else 1.0 for i in range(n(D))]
    x = mul(mul(svf(norm(x), 1500, 1.6, "bp"), svf(stutter, 500, 0.7, "lp")), seg([(0, 0), (0.01, 1), (0.28, 0.8), (D, 0)], D))
    return finish(reverb(x, wet=0.12, size=0.3, decay=0.65, tail=0.04), D, loud=-18, sat=1.8, fade=0.04)


def s_glitch():
    """A finger through a hologram: the picture tears, and its voice with it."""
    D = 0.32
    steps = [620, 155, 930, 124, 1480, 310, 207, 98]
    f = [steps[min(int(i / RATE / D * len(steps)), len(steps) - 1)] for i in range(n(D))]
    x = mul(mix((osc(f, D, "square"), 1.0), (osc([v * 1.507 for v in f], D, "saw"), 0.6)), osc(71, D))
    chop = svf([1.0 if (i / RATE * 41) % 1 < 0.62 else 0.0 for i in range(n(D))], 900, 0.7, "lp")
    x = mix((mul(svf(norm(x), 1700, 1.4, "bp"), chop), 1.0), (mul(arcing(D, rate=0.5, shortest=0.001, longest=0.006), perc(D, 0.001, 0.07)), 0.5))
    return finish(reverb(mul(x, seg([(0, 1), (0.16, 0.8), (D, 0)], D)), wet=0.1, size=0.25, decay=0.6, tail=0.03), D, loud=-18, sat=1.6, fade=0.05)


def s_botYelp1():
    """Flicked into the air: up it goes, and its voice with it."""
    D = 0.36
    x = mul(voice([(0, 780), (0.05, 1250), (0.22, 2350), (D, 2050)], D, wobble=0.045), seg([(0, 0), (0.012, 1), (0.2, 0.9), (D, 0)], D))
    return finish(reverb(x, wet=0.1, size=0.25, decay=0.6, tail=0.04), D, loud=-17, fade=0.04)


def s_botYelp2():
    D = 0.38
    x = say((0.0, 0.08, [(0, 1450), (0.03, 1980), (0.08, 1600)], 0.9), (0.10, 0.08, [(0, 1600), (0.03, 2200), (0.08, 1780)], 1.0), (0.20, 0.16, [(0, 1900), (0.04, 2450), (0.16, 1150)], 0.9), dur=D)
    return finish(reverb(x, wet=0.1, size=0.25, decay=0.6, tail=0.04), D, loud=-17, fade=0.04)


def s_botYelp3():
    D = 0.46
    x = mul(voice([(0, 1150), (0.05, 1900), (0.16, 1500), (D, 620)], D, buzz=0.2, wobble=0.07), seg([(0, 0), (0.012, 1), (0.25, 0.8), (D, 0)], D))
    return finish(reverb(x, wet=0.1, size=0.25, decay=0.6, tail=0.04), D, loud=-17, fade=0.05)


def s_botDown():
    """Its power goes: a voice running down in steps, and a relay letting go."""
    D = 0.75
    f = vibrato(seg([(0, 920), (0.10, 760), (0.11, 560), (0.24, 470), (0.25, 330), (0.42, 250), (0.62, 82), (D, 70)], D, "exp"), D, 19, 0.02)
    x = mix((osc(f, D), 1.0), (osc(f, D, "square"), 0.3), (osc([v * 1.5 for v in f], D), 0.2))
    x = mul(svf(x, seg([(0, 4200), (0.6, 500), (D, 300)], D, "exp"), 1.2, "lp"), seg([(0, 0), (0.01, 1), (0.4, 0.7), (0.66, 0.3), (D, 0)], D))
    x = mix((norm(x), 1.0), (tick(1300, 0.07), 0.35, 0.64))
    return finish(reverb(x, wet=0.12, size=0.3, decay=0.65, tail=0.05), D, loud=-17, sat=1.2, fade=0.05)


def s_whoosh():
    D = 0.3
    air = mul(sweep_noise(D, [(0, 500), (0.15, 2600), (D, 800)], q=1.3), seg([(0, 0), (0.13, 1), (D, 0)], D))
    low = mul(norm(svf(noise(D, R), 380, 0.7)), seg([(0, 0), (0.12, 1), (D, 0)], D))
    return finish(mix((air, 1.0), (low, 0.35)), D, loud=-13)


def s_crawlerSkitter():
    """Eight steel feet in a hurry: a quick uneven patter, a servo whining under it."""
    D = 0.34
    feet = [0.0] * n(D)
    t = 0.006
    while t < 0.27:
        f = R.uniform(2600, 5200)
        foot = mix((modal([(f, 1.0, R.uniform(0.004, 0.008)), (f * 1.62, 0.5, 0.004)], 0.05), 1.0),
                   (burst(0.012, 2200, 9000, 0.0002, 0.0018), 0.7))
        i0, g = n(t), R.uniform(0.45, 1.0) * (0.55 + 0.45 * math.sin(math.pi * t / 0.27))
        for i, v in enumerate(foot):
            if i0 + i < len(feet):
                feet[i0 + i] += v * g
        t += R.choice((0.013, 0.018, 0.026)) * R.uniform(0.85, 1.2)
    whine = mul(osc(vibrato(seg([(0, 880), (0.16, 1320), (D, 990)], D, "exp"), D, 21, 0.03), D, "saw"), seg([(0, 0), (0.05, 1), (0.24, 0.8), (D, 0)], D))
    whine = svf(whine, 2400, 1.8, "bp")
    x = mix((norm(feet), 1.0), (norm(whine), 0.16))
    return finish(reverb(x, wet=0.07, size=0.2, decay=0.6, tail=0.03), D, loud=-18, fade=0.03)


def s_crawlerLatch():
    """It clamps on: a ratchet of claws, a hard little bite of metal, and the current coming on."""
    D = 0.36
    claws = [0.0] * n(D)
    for k in range(4):
        click = mix((metal(1500 + 260 * k, 0.06, decay=0.008, ratios=(1.0, 1.71, 2.6)), 1.0), (burst(0.012, 2500, 11000, 0.0002, 0.0016), 0.7))
        i0 = n(0.004 + 0.019 * k)
        for i, v in enumerate(click):
            if i0 + i < len(claws):
                claws[i0 + i] += v * (0.55 + 0.15 * k)
    clamp = mix((thump(340, 120, 0.12, glide=0.018, decay=0.028, click=0.3), 1.0), (metal(690, 0.2, decay=0.03, ratios=(1.0, 1.6, 2.47, 3.9)), 0.6))
    hum = mul(mix((osc(118, 0.26, "saw"), 1.0), (osc(236.8, 0.26, "square"), 0.4)), seg([(0, 0), (0.02, 1), (0.14, 0.7), (0.26, 0)], 0.26))
    arcs = mul(svf(noise(0.26, R), 3200, 0.8, "hp"), [1.0 if math.sin(TAU * 59 * i / RATE) > 0.35 else 0.05 for i in range(n(0.26))])
    arcs = mul(arcs, perc(0.26, 0.002, 0.07))
    x = mix((norm(claws), 0.75), (norm(clamp), 1.0, 0.078), (norm(svf(hum, 1500, 1.0, "lp")), 0.4, 0.09), (norm(arcs), 0.32, 0.09))
    return finish(reverb(x, wet=0.08, size=0.25, decay=0.65, tail=0.04), D, sat=1.6, loud=-13)


def s_crawlerBite():
    """Digging in: a short electric nip."""
    D = 0.16
    buzz = mul(mix((osc(132, D, "saw"), 1.0), (osc(265, D, "square"), 0.5)), perc(D, 0.002, 0.045))
    arcs = mul(svf(noise(D, R), 2800, 0.8, "hp"), [1.0 if R.random() < 0.5 else 0.1 for _ in range(n(D) // 90 + 1) for _ in range(90)][:n(D)])
    arcs = mul(arcs, perc(D, 0.0008, 0.03))
    nip = metal(2300, 0.06, decay=0.006, ratios=(1.0, 1.7, 2.9))
    x = mix((norm(svf(buzz, 2100, 1.2, "lp")), 0.8), (norm(arcs), 0.7), (nip, 0.5))
    return finish(reverb(x, wet=0.05, size=0.2, decay=0.6, tail=0.02), D, loud=-19, sat=1.4, fade=0.02)


def s_bombBeep():
    """A bomb on somebody's back, close to your turret: a hard little beep out of a cheap buzzer, with the relay of its lamp in front."""
    D = 0.16
    on = seg([(0, 0), (0.002, 1), (0.07, 0.9), (0.078, 0), (D, 0)], D)
    tone = mul(mix((osc(2093, D, "square"), 1.0), (osc(3136, D), 0.55), (osc(1046.5, D), 0.3)), on)
    x = mix((norm(svf(svf(tone, 900, 0.8, "hp"), 5200, 0.9, "lp")), 1.0), (tick(2900, 0.03), 0.35))
    return finish(reverb(x, wet=0.08, size=0.25, decay=0.6, tail=0.05), D, loud=-17, sat=1.2, fade=0.02)


def s_click():
    D = 0.06
    x = mix((mul(osc(1900, D), perc(D, 0.0004, 0.006)), 1.0),
            (burst(0.01, 3000, 12000, 0.0001, 0.0012), 0.6),
            (mul(osc(620, D), perc(D, 0.0005, 0.007)), 0.45))
    return finish(x, D, loud=-20, fade=0.01)


def s_drill():
    D = 0.6
    env = seg([(0, 0), (0.04, 1), (0.48, 0.9), (D, 0)], D)
    chatter = [0.55 + 0.45 * abs(math.sin(math.pi * 46 * i / RATE)) for i in range(n(D))]
    f = [v + 14 * math.sin(TAU * 9 * i / RATE) for i, v in enumerate(seg([(0, 85), (0.08, 165), (D, 150)], D, "exp"))]
    motor = svf(mix((osc(f, D, "saw"), 1.0), (osc([v * 2.01 for v in f], D, "square"), 0.3)), 1600, 1.2)
    grind = mul(svf(noise(D, R), 2600, 0.9, "bp"), [c * c for c in chatter])
    dirt = norm(svf(mul(noise(D, R), [0.3 + 0.7 * (R.random() < 0.02) for _ in range(n(D))]), 700, 0.7))
    rumble = osc(55, D)
    x = mix((mul(norm(motor), chatter), 0.8), (norm(grind), 0.55), (dirt, 0.35), (rumble, 0.25))
    return finish(reverb(mul(x, env), wet=0.12, size=0.35, decay=0.7, tail=0.05), D, sat=1.8, fade=0.03)


def s_build():
    D = 0.5
    layers = []
    for k, m in enumerate([69, 72, 76, 81, 84, 88]):
        dur = 0.14
        tone = mix((osc(hz(m), dur, "square"), 0.5), (osc(hz(m), dur, "saw", 0.2), 0.5))
        tone = svf(tone, seg([(0, 7000), (0.06, 1500)], dur, "exp"), 1.5)
        layers.append((norm(mul(tone, perc(dur, 0.001, 0.035))), 0.3 + 0.04 * k, k * 0.042))
    scan = mul(sweep_noise(0.32, [(0, 800), (0.3, 7000)], q=2.5), seg([(0, 0), (0.28, 1), (0.32, 0)], 0.32))
    layers.append((scan, 0.3))
    lock = 0.3
    layers.append((thump(170, 60, 0.2, glide=0.03, decay=0.045, click=0.3), 0.9, lock))
    layers.append((metal(1200, 0.15, decay=0.03), 0.3, lock))
    layers.append((mul(osc(hz(93), 0.2), perc(0.2, 0.002, 0.06)), 0.15, lock))
    x = mix(*layers)
    return finish(reverb(x, wet=0.18, size=0.4, decay=0.75, tail=0.08), D, sat=1.3, fade=0.04)


def s_roar():
    D = 1.2
    f0 = seg([(0, 58), (0.15, 80), (0.8, 70), (D, 48)], D, "exp")
    jit = slow_random(D, 14, R)
    f0 = [v * (1 + 0.03 * math.sin(TAU * 7 * i / RATE) + 0.025 * jit[i]) for i, v in enumerate(f0)]
    src = mix((osc(f0, D, "saw"), 1.0), (osc([v * 1.012 for v in f0], D, "saw", 0.3), 0.8),
              (osc([v * 0.5 for v in f0], D, "square"), 0.5))
    src = drive(norm(src), 2.5)
    vox = mix((svf(src, 520, 4, "bp"), 1.0), (svf(src, 1150, 5, "bp"), 0.7),
              (svf(src, 2450, 6, "bp"), 0.35), (svf(src, 1600, 0.7), 0.4))
    vox = mul(norm(vox), [0.7 + 0.3 * math.sin(TAU * 33 * i / RATE) for i in range(n(D))])
    vox = drive(norm(vox), 2.0)
    servo = mul(osc(vibrato(seg([(0, 1150), (D, 700)], D, "exp"), D, 9, 0.02), D), 1.0)
    grind = mul(svf(noise(D, R), 3200, 2.0, "bp"), [0.5 + 0.5 * abs(math.sin(math.pi * 33 * i / RATE)) for i in range(n(D))])
    sub = osc([v * 0.5 for v in f0], D)
    env = seg([(0, 0), (0.07, 1), (0.8, 0.85), (D, 0)], D)
    x = mix((vox, 1.0), (servo, 0.06), (norm(grind), 0.15), (sub, 0.45))
    return finish(reverb(mul(x, env), wet=0.22, size=0.7, decay=0.82, tail=0.3), D, sat=1.4, fade=0.08)


def s_foremanHorn():
    """The Foreman: the horn of something that moves ships, one short and one long, and its diesel after it."""
    D = 1.5
    def blow(length, sag):
        notes = []
        for f0, g in ((116.5, 1.0), (146.8, 0.85), (174.6, 0.6)):         # three trumpets, not quite in tune
            f = vibrato(seg([(0, f0 * 0.86), (0.05, f0), (length * 0.8, f0), (length, f0 * sag)], length, "exp"), length, 5.5, 0.004)
            notes.append((mix((osc(f, length, "saw"), 1.0), (osc([v * 1.006 for v in f], length, "square", 0.32), 0.7)), g))
        x = drive(norm(mix(*notes)), 2.4)
        x = mix((svf(x, 640, 2.2, "bp"), 1.0), (svf(x, 1500, 2.6, "bp"), 0.7), (svf(x, 3100, 0.8), 0.35))
        return mul(norm(x), seg([(0, 0), (0.022, 1), (length * 0.82, 0.9), (length, 0)], length))
    air = mul(band(noise(0.2, R), 1800, 9000), seg([(0, 0), (0.012, 1), (0.2, 0)], 0.2))
    rev = seg([(0, 31), (0.35, 58), (0.8, 40), (1.0, 36)], 1.0, "exp")
    diesel = mul(svf(osc(rev, 1.0, "saw"), 420, 1.4), [0.55 + 0.45 * abs(math.sin(math.pi * 19 * i / RATE)) for i in range(n(1.0))])
    diesel = mul(norm(diesel), seg([(0, 0), (0.12, 1), (0.6, 0.7), (1.0, 0)], 1.0))
    x = mix((blow(0.19, 0.95), 0.85), (blow(0.82, 0.88), 1.0, 0.27), (norm(air), 0.22), (norm(air), 0.3, 1.06), (diesel, 0.5, 0.45),
            (thump(90, 38, 0.4, glide=0.05, decay=0.1, click=0.1), 0.5, 0.27))
    return finish(reverb(x, wet=0.24, size=0.8, decay=0.84, tail=0.3), D, sat=1.4, fade=0.1)


def s_architectVoice():
    """The Architect: its compasses tick open, and it finds your fortress interesting. "Hm. Hm-mm." """
    D = 1.45
    def hum(notes, length, open_to):
        f = vibrato(seg(notes, length, "exp"), length, 4.6, 0.006)
        src = mix((osc(f, length, "saw"), 1.0), (osc([v * 1.004 for v in f], length, "saw"), 0.7))
        x = mix((svf(src, 330, 5, "bp"), 1.0), (svf(src, seg([(0, 760), (length * 0.6, open_to), (length, 820)], length, "exp"), 6, "bp"), 0.75), (svf(src, 2600, 6, "bp"), 0.2))
        # Through a machine: the same voice again, ringing.
        x = mix((norm(x), 1.0), (mul(norm(x), osc(233.1, length)), 0.5))
        return mul(norm(x), seg([(0, 0), (0.05, 1), (length * 0.7, 0.85), (length, 0)], length))
    ticks = [0.0] * n(D)
    for k in range(6):
        place(ticks, tick(2100 + 190 * k, 0.05), n(0.01 + 0.036 * k), 0.5 + 0.1 * k)
    glass = mix((bell(hz(86), 1.0, decay=0.34, ratio=2.76, index=1.1, bright=0.3), 1.0), (bell(hz(92), 1.0, decay=0.4, ratio=2.76, index=0.9, bright=0.3), 0.8, 0.11))
    x = mix((hum([(0, 118), (0.2, 104)], 0.22, 900), 0.8, 0.24), (hum([(0, 104), (0.16, 156), (0.62, 139)], 0.66, 1450), 1.0, 0.54),
            (norm(ticks), 0.4), (norm(glass), 0.2, 0.22), (mul(osc(55, 0.9), perc(0.9, 0.05, 0.3)), 0.35, 0.5))
    return finish(reverb(x, wet=0.3, size=0.75, decay=0.84, tail=0.3), D, sat=1.2, fade=0.1)


def s_clawGrab():
    """A claw as big as a truck snaps shut: the hiss of its ram, the clang, and the magnet humming with something in it."""
    D = 0.85
    ram = mul(sweep_noise(0.16, [(0, 900), (0.16, 4200)], q=1.0), [v * v for v in seg([(0, 0.1), (0.15, 1), (0.16, 0)], 0.16)])
    shut = 0.13
    clang = mix((thump(230, 52, 0.4, glide=0.03, decay=0.085, click=0.35), 1.0), (metal(196, 0.65, decay=0.14, ratios=(1.0, 1.48, 2.23, 2.94, 4.1, 5.35)), 0.75),
                (burst(0.02, 1500, 11000, 0.0002, 0.003), 0.7))
    teeth = mix((metal(1350, 0.09, decay=0.012, ratios=(1.0, 1.71, 2.6)), 1.0), (metal(1720, 0.09, decay=0.012, ratios=(1.0, 1.71, 2.6)), 0.8, 0.028))
    hum = mul(svf(mix((osc(100, 0.6, "saw"), 1.0), (osc(200.7, 0.6, "square"), 0.4)), 900, 1.0), seg([(0, 0), (0.03, 1), (0.3, 0.6), (0.6, 0)], 0.6))
    x = mix((ram, 0.4), (norm(clang), 1.0, shut), (norm(teeth), 0.4, shut + 0.018), (norm(hum), 0.32, shut + 0.02))
    return finish(reverb(x, wet=0.18, size=0.5, decay=0.78, tail=0.12), D, loud=-11, sat=1.7, fade=0.06)


def s_clawThrow():
    """And lets go of it: the arm comes round with all that weight, the valve cracks open, and the chain runs out after it."""
    D = 0.8
    swing = mul(sweep_noise(0.5, [(0, 260), (0.16, 1900), (0.5, 380)], q=0.9), seg([(0, 0), (0.05, 0.35), (0.15, 1), (0.5, 0)], 0.5))
    ram = svf(osc(seg([(0, 62), (0.13, 132), (0.4, 55)], 0.4, "exp"), 0.4, "saw"), 700, 1.8)
    ram = mul(norm(ram), seg([(0, 0), (0.02, 0.8), (0.13, 1), (0.4, 0)], 0.4))
    valve = mix((burst(0.05, 2200, 12000, 0.0003, 0.012), 1.0), (thump(260, 58, 0.3, glide=0.03, decay=0.07, click=0.3), 0.9))
    chain = [0.0] * n(D)
    t = 0.18
    while t < 0.56:
        place(chain, metal(R.uniform(1500, 2500), 0.05, decay=0.007, ratios=(1.0, 1.66, 2.4)), n(t), R.uniform(0.5, 1.0) * (1.1 - t))
        t += 0.021 + 0.05 * (t - 0.18)
    x = mix((swing, 0.85), (ram, 0.55), (norm(valve), 0.9, 0.12), (norm(chain), 0.32))
    return finish(reverb(x, wet=0.14, size=0.45, decay=0.75, tail=0.08), D, loud=-11, sat=1.5, fade=0.05)


def s_weld():
    """Two torches at it: an arc that spits and catches. It's played over and over, so it comes and goes softly."""
    D = 0.66
    arc = mix((arcing(D, rate=0.72, lo=1900, shortest=0.001, longest=0.007), 1.0), (arcing(D, rate=0.45, lo=5200, shortest=0.0006, longest=0.003), 0.6))
    mains = mul(svf(mix((osc(100, D, "square"), 1.0), (osc(300.9, D, "saw"), 0.4)), 1250, 1.3), [0.5 + 0.5 * R.random() for _ in range(n(D) // 220 + 1) for _ in range(220)][:n(D)])
    spits = [0.0] * n(D)
    for _ in range(7):
        t = R.uniform(0.03, 0.55)
        place(spits, burst(0.02, 2600, 12000, 0.0002, R.uniform(0.002, 0.005)), n(t), R.uniform(0.5, 1.0))
    x = mul(mix((norm(arc), 1.0), (norm(mains), 0.2), (norm(spits), 0.7)), seg([(0, 0), (0.04, 1), (0.5, 0.85), (D, 0)], D))
    return finish(reverb(x, wet=0.08, size=0.25, decay=0.6, tail=0.03), D, loud=-17, sat=1.2, fade=0.06)


def low_city(x, L):
    """The streets far below your rooftop, and the mains in everything up here."""
    low = norm(svf(svf(noise(L, R), 170, 0.6), 240, 0.6))
    place(x, mul(low, [0.8 + 0.2 * g for g in slow_random(L, 0.3, R)]), 0, 0.42)
    for f, g in ((55.0, 0.030), (82.7, 0.020), (110.6, 0.011)):
        place(x, osc(f, L), 0, g)


def hover_cars(x, passes):
    """Going by, each (from when, for how long, its motor's pitch)."""
    for at, long, f in passes:
        pass_by = [math.exp(-((i / RATE - long / 2) / (long * 0.17)) ** 2) for i in range(n(long))]
        glide = seg([(0, f * 1.07), (long * 0.42, f * 1.06), (long * 0.58, f * 0.95), (long, f * 0.94)], long)
        motor = svf(mix((osc(glide, long, "saw"), 1.0), (osc([v * 1.503 for v in glide], long, "saw"), 0.5)), 420, 0.8)
        air = svf(noise(long, R), 700, 0.9, "bp")
        place(x, mul(mix((norm(motor), 0.10), (norm(air), 0.16)), pass_by), n(at))


def looped(x, D, loud):
    """The first `D` seconds of `x`, round and round: what comes after them runs into their start."""
    out, k = x[:n(D)], len(x) - n(D)
    for i in range(k):
        w = math.pi / 2 * i / k
        out[i] = out[i] * math.sin(w) + x[n(D) + i] * math.cos(w)
    g = 10 ** ((loud - loudness(out)) / 20)
    return [v * g for v in out]


def s_cityRain():
    """Your rooftop in Neon City, round and round: rain, the drops that ring on the steel near you, two hover cars going by
    and the streets far below. Its end runs into its start."""
    D, X = 14.0, 1.5
    L = D + X
    gusts = slow_random(L, 0.5, R)
    x = mul(norm(band(noise(L, R), 1100, 7000)), [0.75 + 0.25 * g for g in gusts])
    x = [v * 0.30 for v in x]
    low_city(x, L)
    t = 0.0
    while t < L - 0.1:                      # most of them small and far, a few right beside you
        near, f = R.random() ** 7, R.uniform(1100, 3900)
        ping = modal([(f, 1.0, R.uniform(0.004, 0.011)), (f * 1.58, 0.45, 0.004), (f * 0.52, 0.5 * near, 0.014)], 0.09)
        place(x, mix((ping, 1.0), (burst(0.006, 2500, 11000, 0.0001, 0.0009), 0.5)), n(t), 0.035 + 0.30 * near)
        t += R.expovariate(17)
    hover_cars(x, ((1.2, 5.2, 104), (8.1, 5.6, 78)))
    return looped(x, D, -24)


def s_cityAir():
    """The same rooftop while you fight on it: no rain, but wind across the deck, that finds the masts when it gusts."""
    D, X = 20.0, 1.5
    L = D + X
    gusts = [0.5 + 0.5 * g for g in slow_random(L, 0.35, R)]
    x = mul(norm(svf(noise(L, R), [170 + 430 * g for g in gusts], 0.7)), [0.45 * (0.35 + 0.65 * g) for g in gusts])
    masts = norm(svf(noise(L, R), [560 + 240 * g for g in gusts], 7.0, "bp"))
    place(x, mul(masts, [g ** 3 for g in gusts]), 0, 0.045)
    low_city(x, L)
    hover_cars(x, ((1.6, 5.4, 92), (8.2, 4.6, 118), (14.0, 5.8, 74)))
    return looped(x, D, -26)


def s_trainPass():
    """The sky-train going by in front of that rooftop, from behind one tower to behind another: its motors sing their way up a scale as
    it pulls out, then the rush of six cars, a little lower once they are past you. (Where it is when: rail, run and trainPace in
    City.swift.)"""
    ahead, start, end, pace, car = 62.0, -105.0, 113.0, 17.0, 11.2
    D = (end - start) / pace + 0.5
    at = [start + pace * i / RATE for i in range(n(D))]                  # where its middle is (m)
    far = [math.hypot(x, ahead) for x in at]
    clear = seg([(0, 0), (1.4, 0.18), (3.2, 1), (D - 2.6, 1), (D - 0.9, 0.12), (D, 0)], D)      # of the towers
    near = [c * (ahead / d) ** 1.7 for c, d in zip(clear, far)]
    pitch = [1 / (1 + pace * x / d / 343) for x, d in zip(at, far)]      # higher as it comes, lower as it goes
    motor = mix((osc([98 * v for v in pitch], D, "saw"), 1.0), (osc([147.6 * v for v in pitch], D, "saw"), 0.55), (osc([49 * v for v in pitch], D), 0.8))
    motor = norm(svf(motor, [160 + 420 * v for v in near], 0.9))
    whine = osc([1176 * v for v in vibrato(pitch, D, 5.0, 0.0015)], D)
    air = norm(svf(svf(noise(D, R), [260 + 1500 * v for v in near], 0.8), 150, 0.7, "hp"))
    # Each time the gap between two cars goes by, the rush of it breaks.
    cars = [1 - 0.42 * sum(math.exp(-((x + car * k) / 1.7) ** 2) for k in range(-2, 3)) for x in at]
    x = mix((mul(motor, near), 0.34), (mul(whine, [v * v for v in near]), 0.035), (mul(mul(air, cars), near), 0.62))
    t = 0.10
    for k, note in enumerate((50, 53, 55, 57, 60, 62, 65)):              # heard round the corner of the tower
        long = 0.21 if k < 6 else 0.9
        glide = [hz(note)] * n(long) if k < 6 else seg([(0, hz(note)), (long, hz(note) * 1.32)], long, "exp")
        tone = svf(mix((osc(glide, long, "square"), 0.6), (osc([v * 2 for v in glide], long, "saw"), 0.4)), 900, 1.1)
        place(x, mul(norm(tone), adsr(long, 0.02, 0.05, 0.8, 0.06 if k < 6 else 0.7)), n(t), 0.075)
        t += 0.20
    return finish(reverb(x, wet=0.30, size=0.95, decay=0.86, tail=0.3), D, loud=-24, fade=0.5)


def s_cityRise():
    """Your room goes dark and Neon City comes up round you: the lights go out, the air opens up, and there's a deck under you,
    where the neon catches. (The picture's times: Tuning.cityWait and cityRise.)"""
    D, there = 3.1, 1.25
    relay = mix((burst(0.02, 900, 6500, 0.0002, 0.004), 0.8), (thump(150, 50, 0.3, decay=0.06), 1.0))
    mains = svf(osc(seg([(0, 196), (0.6, 38)], 0.65, "exp"), 0.65, "saw"), seg([(0, 2400), (0.6, 140)], 0.65, "exp"), 1.2)
    mains = mul(norm(mains), seg([(0, 0.9), (0.4, 0.4), (0.65, 0)], 0.65))
    opening = mul(sweep_noise(there - 0.25, [(0, 220), (there - 0.25, 3600)], q=0.9), [v ** 2.4 for v in seg([(0, 0), (there - 0.27, 1), (there - 0.25, 0)], there - 0.25)])
    under = mul(mix((osc(55.0, D), 1.0), (osc(82.5, D), 0.6), (svf(osc(110.0, D, "saw"), 420, 0.8), 0.35)),
                [v ** 1.5 for v in seg([(0, 0), (0.4, 0), (there, 1), (there + 0.5, 0.6), (D, 0)], D)])
    x = mix((relay, 0.7), (mains, 0.55), (opening, 0.8, 0.25), (norm(under), 0.5), (blast(1.6, scale=1.5, sub=(78, 28), lp=(2400, 130)), 0.9, there))
    for at, long, f in ((0.02, 0.07, 1650), (0.13, 0.05, 2300), (0.21, 0.16, 1480), (0.52, 0.05, 2900), (0.61, 0.12, 2050)):   # tubes
        glass = modal([(f, 1.0, 0.03), (f * 2.76, 0.4, 0.018)], 0.2)
        x = mix((x, 1.0), (mul(arcing(long, rate=0.7), perc(long, 0.001, long)), 0.16, there + at), (norm(glass), 0.07, there + at))
    return finish(reverb(x, wet=0.3, size=0.9, decay=0.88, tail=0.4), D, sat=1.5, loud=-13, fade=0.7)


def s_powerOut():
    """A core has gone, and all that ran on it goes with it: a base's turbines run down while the fight hangs in slow motion, and its
    breakers let go one after the other. Then nothing for a breath, before the last blast at 1.4 s (topple in GameController+Combat)."""
    D = 1.5
    f = vibrato(seg([(0, 310), (0.14, 300), (1.3, 27), (D, 25)], D, "exp"), D, 7, 0.006)
    hum = mix((osc(f, D, "saw"), 1.0), (osc([v * 1.009 for v in f], D, "saw"), 0.8), (osc([v * 2.01 for v in f], D), 0.6))
    hum = svf(hum, seg([(0, 2800), (0.5, 1100), (1.3, 130), (D, 110)], D, "exp"), 1.3)
    whine = osc([v * 6.03 for v in f], D)
    amp = seg([(0, 0), (0.1, 1), (0.85, 0.8), (1.3, 0), (D, 0)], D)
    x = mix((mul(norm(hum), amp), 0.9), (mul(whine, [v * v for v in amp]), 0.13))
    for k, at in enumerate((0.40, 0.63, 0.83, 1.00, 1.14)):
        let_go = mix((burst(0.018, 700, 5200, 0.0002, 0.004), 0.7), (thump(180 - 14 * k, 60 - 3 * k, 0.26, decay=0.055), 1.0),
                     (metal(265 - 17 * k, 0.3, decay=0.05), 0.4))
        x = mix((x, 1.0), (norm(let_go), 1.5 * 0.88 ** k, at))
    return finish(reverb(x, wet=0.22, size=0.75, decay=0.8, tail=0.2), D, sat=1.4, loud=-9, fade=0.18)


def s_tyrantFalls():
    """Their tyrant goes up on the skyline, on the other side of the city: explosions (Tyrant.finale has the same times), then
    the power runs down in something as tall as a hill, and its steel settles."""
    D = 6.5
    x = [0.0] * n(D)
    for at, size in ((0.8, 0.5), (1.35, 0.4), (1.8, 0.38), (2.3, 1.0), (2.9, 0.45)):
        place(x, blast(2.0, scale=1.2 + size, sub=(58 + 14 * (1 - size), 23), lp=(2200, 110)), n(at), 0.25 + 0.75 * size)
    down = 2.4
    f = seg([(0, 128), (down, 20)], down, "exp")
    power = svf(mix((osc(f, down, "saw"), 1.0), (osc([v * 1.011 for v in f], down, "saw"), 0.8)), seg([(0, 1100), (down, 90)], down, "exp"), 1.5)
    place(x, mul(norm(power), seg([(0, 0), (0.06, 1), (down * 0.6, 0.7), (down, 0)], down)), n(2.35), 0.42)
    for at, base, long in ((3.35, 83, 1.5), (4.3, 61, 1.8)):       # plates that lean on each other
        bend = vibrato(seg([(0, base), (long * 0.5, base * 0.84), (long, base * 0.9)], long), long, rate=3.1, depth=0.02)
        groan = fm(bend, 1.414, mul(seg([(0, 0.4), (long * 0.4, 3.2), (long, 0.3)], long), 1.0), long)
        place(x, mul(norm(svf(groan, 620, 1.1)), seg([(0, 0), (long * 0.35, 1), (long, 0)], long)), n(at), 0.20)
    return finish(reverb(svf(x, 2600, 0.7), wet=0.42, size=1.0, decay=0.9, tail=0.4), D, sat=1.5, loud=-11, fade=1.4)


def s_tyrantHit():
    """One explosion on him, a long way off (Tyrant.hit has the same time). His lights stutter: the power catches, twice, and holds."""
    D = 3.6
    x = [0.0] * n(D)
    place(x, blast(2.0, scale=1.9, sub=(62, 24), lp=(2200, 110)), n(0.8), 1.0)
    for at, long, low in ((1.15, 0.34, 58), (1.7, 0.5, 74)):
        f = seg([(0, 30), (long * 0.4, low), (long, low * 0.7)], long, "exp")
        power = svf(mix((osc(f, long, "saw"), 1.0), (osc([v * 1.011 for v in f], long, "saw"), 0.8)), 640, 1.4)
        place(x, mul(norm(power), seg([(0, 0), (0.05, 1), (long * 0.5, 0.6), (long, 0)], long)), n(at), 0.3)
    return finish(reverb(svf(x, 2600, 0.7), wet=0.42, size=1.0, decay=0.9, tail=0.4), D, sat=1.5, loud=-13, fade=1.0)


def s_fistReady():
    """Your fist is charged: steel fingers close one after the other, and something heavy behind them locks."""
    D = 0.95
    wind = mul(norm(svf(osc(seg([(0, 70), (0.34, 210), (D, 214)], D, "exp"), D, "saw"), seg([(0, 300), (0.34, 2600), (D, 500)], D, "exp"), 1.5)),
               seg([(0, 0), (0.05, 0.5), (0.33, 1), (0.42, 0.25), (D, 0)], D))
    x = mix((wind, 0.5))
    for k, at in enumerate((0.05, 0.12, 0.19, 0.26)):
        x = mix((x, 1.0), (metal(640 + 130 * k, 0.16, decay=0.022), 0.45, at), (burst(0.02, 1800, 8000, 0.0002, 0.003), 0.3, at))
    lock = mix((thump(150, 58, 0.4, decay=0.09, click=0.4), 1.0), (metal(392, 0.5, decay=0.11), 0.55), (bell(hz(69), 0.55, decay=0.2, index=1.4), 0.35),
               (bell(hz(76), 0.55, decay=0.22, index=1.4), 0.3))
    x = mix((x, 1.0), (norm(lock), 1.1, 0.35))
    return finish(reverb(x, wet=0.18, size=0.5, decay=0.75, tail=0.12), D, sat=1.5, fade=0.1)


def s_fistOut():
    """A robot of yours with its fist out: hm? Well?"""
    D = 0.52
    talk = say((0.02, 0.10, [(0, 820), (0.10, 1180)], 0.8), (0.20, 0.20, [(0, 1180), (0.07, 1080), (0.20, 1980)], 1.0), dur=D)
    servo = mul(osc(seg([(0, 190), (0.16, 340)], 0.16, "exp"), 0.16, "saw"), perc(0.16, 0.02, 0.05))
    x = mix((talk, 1.0), (norm(svf(servo, 1500, 1.2)), 0.12))
    return finish(reverb(x, wet=0.12, size=0.25, decay=0.6, tail=0.04), D, loud=-17, fade=0.04)


def s_bump():
    """Knuckles on steel knuckles, a shower of sparks, and somebody small who's very pleased."""
    D = 1.15
    clank = mix((thump(190, 70, 0.3, decay=0.06, click=0.6), 1.0), (metal(588, 0.5, decay=0.09), 0.75), (burst(0.014, 1500, 9000, 0.0002, 0.003), 0.6))
    shine = mix((bell(hz(81), 0.8, decay=0.28, index=1.5), 0.6), (bell(hz(88), 0.8, decay=0.34, index=1.4), 0.5, 0.06))
    glee = say((0.20, 0.08, [(0, 1180), (0.08, 1560)], 0.8), (0.31, 0.08, [(0, 1560), (0.08, 1980)], 0.9), (0.42, 0.09, [(0, 1480), (0.09, 1760)], 0.7),
               (0.55, 0.24, [(0, 1760), (0.08, 2640), (0.24, 2340)], 1.0), dur=D)
    x = mix((norm(clank), 1.0), (norm(shine), 0.34, 0.01), (glee, 0.42), (mul(arcing(0.35, rate=0.6), seg([(0, 1), (0.35, 0)], 0.35)), 0.12, 0.01))
    return finish(reverb(x, wet=0.18, size=0.4, decay=0.72, tail=0.1), D, loud=-12, sat=1.3, fade=0.08)


def s_slam():
    """Your fist on the table: the whole top of it booms, a wave runs off over the deck, and a moment later everything that stood on it
    comes down again."""
    D = 2.1
    top = norm(modal([(74, 1.0, 0.16), (121, 0.8, 0.1), (196, 0.55, 0.07), (317, 0.35, 0.045), (545, 0.2, 0.025)], 0.8))
    hit = mix((blast(1.5, scale=1.15, sub=(88, 27), lp=(5200, 180)), 1.0), (top, 0.9), (burst(0.012, 900, 9000, 0.0002, 0.003), 0.8))
    run = mul(sweep_noise(0.75, [(0, 240), (0.16, 2300), (0.75, 300)], q=1.3), seg([(0, 0), (0.12, 1), (0.4, 0.5), (0.75, 0)], 0.75))
    spark = mul(arcing(0.5, rate=0.5), seg([(0, 1), (0.5, 0)], 0.5))
    x = mix((norm(hit), 1.0), (run, 0.5, 0.03), (spark, 0.16, 0.04))
    rumble = norm(mul(svf(noise(D, R), 105, 0.9), seg([(0, 0), (0.06, 1), (0.5, 0.55), (D, 0)], D)))
    x = mix((x, 1.0), (mul(rumble, [0.72 + 0.28 * v for v in slow_random(D, 9, R)]), 0.5))
    for _ in range(11):       # feet, and worse than feet
        at = R.uniform(0.5, 1.15)
        x = mix((x, 1.0), (metal(R.uniform(330, 780), 0.2, decay=0.03), R.uniform(0.07, 0.16), at),
                (thump(R.uniform(150, 230), 70, 0.14, decay=0.03), R.uniform(0.1, 0.2), at))
    x = mix((x, 1.0), (norm(debris(D, 34, start=0.45, span=1.1, gain_decay=0.5)), 0.16))
    return finish(reverb(x, wet=0.24, size=0.8, decay=0.84, tail=0.3), D, sat=2.0, loud=-8.5, fade=0.2)


def s_bonk():
    """A pinball bumper: the coil fires, the rubber gives, and the bell under it rings."""
    D = 0.62
    coil = mix((thump(260, 92, 0.22, glide=0.02, decay=0.04, click=0.9), 1.0), (burst(0.012, 900, 7000, 0.0001, 0.002), 0.7),
               (mul(osc(seg([(0, 410), (0.05, 190), (0.14, 170)], 0.14, "exp"), 0.14, "square"), perc(0.14, 0.0006, 0.022)), 0.28))
    boing = mul(osc([v * (1 + 0.05 * math.sin(TAU * 31 * i / RATE)) for i, v in enumerate(seg([(0, 620), (0.05, 330), (0.34, 300)], 0.34, "exp"))], 0.34, "tri"),
                perc(0.34, 0.001, 0.07))
    ring = mix((bell(hz(86), 0.55, decay=0.16, ratio=2.76, index=1.2, bright=0.3), 1.0), (bell(hz(93), 0.5, decay=0.11, ratio=3.1, index=0.9), 0.5))
    x = mix((norm(coil), 1.0), (norm(boing), 0.42, 0.004), (norm(ring), 0.5, 0.006))
    return finish(reverb(x, wet=0.1, size=0.3, decay=0.6, tail=0.05), D, sat=1.5, loud=-13, fade=0.08)


def s_magnet():
    """A breaker goes in, the coil winds up and holds, beating slower than your heart, and lets go. As long as the card lasts."""
    on, off, D = 0.35, 2.95, 3.5
    breaker = mix((thump(150, 52, 0.4, decay=0.08, click=0.6), 1.0), (metal(310, 0.4, decay=0.06), 0.7), (burst(0.016, 1200, 8000, 0.0002, 0.003), 0.5))
    power = seg([(0, 0), (0.1, 0.05), (on, 0.55), (on + 0.5, 1), (off - 0.05, 1), (off + 0.28, 0), (D, 0)], D)
    pitch = seg([(0, 48), (on, 62), (on + 0.55, 98), (off - 0.05, 104), (off + 0.35, 40), (D, 38)], D, "exp")
    beat = [0.62 + 0.38 * (0.5 - 0.5 * math.cos(TAU * 2.5 * max(0.0, i / RATE - on))) for i in range(n(D))]
    coil = mix((osc(pitch, D, "saw"), 0.8), (osc([v * 1.007 for v in pitch], D, "saw"), 0.8), (osc([v * 2 for v in pitch], D, "square", 0.3), 0.25))
    coil = svf(norm(coil), [260 + 1500 * p * b for p, b in zip(power, beat)], 2.0, "lp")
    hoop = mul(osc([v * 9.02 for v in pitch], D), [0.5 * p * b for p, b in zip(power, beat)])
    air = mul(norm(svf(noise(D, R), [500 + 2600 * b for b in beat], 2.4, "bp")), [p * b * b for p, b in zip(power, beat)])
    x = mix((mul(norm(coil), [p * b for p, b in zip(power, beat)]), 1.0), (hoop, 0.2), (air, 0.24),
            (mul(arcing(D, rate=0.16), power), 0.16), (norm(breaker), 0.85),
            (norm(mix((thump(170, 44, 0.45, decay=0.1, click=0.5), 1.0), (metal(262, 0.45, decay=0.07), 0.6))), 0.7, off))
    return finish(reverb(x, wet=0.14, size=0.5, decay=0.72, tail=0.12), D, sat=1.5, loud=-14, fade=0.2)


def s_clang():
    """Steel on steel: a robot stuck to it."""
    D = 0.42
    x = mix((thump(240, 95, 0.16, decay=0.025, click=0.5), 0.8), (metal(470, 0.4, decay=0.075, ratios=(1.0, 1.51, 2.32, 2.97, 4.1)), 1.0),
            (burst(0.01, 1800, 9000, 0.0001, 0.002), 0.5), (mul(debris(0.3, 5, start=0.03, span=0.2), [1.0] * n(0.3)), 0.12))
    return finish(reverb(x, wet=0.12, size=0.35, decay=0.65, tail=0.05), D, sat=1.3, loud=-16, fade=0.06)


def s_ballKick():
    """A steel boot through a steel ball, and the ball's opinion of it."""
    D = 0.5
    boot = mix((thump(235, 62, 0.26, glide=0.025, decay=0.055, click=0.8), 1.0), (metal(655, 0.4, decay=0.055, ratios=(1.0, 1.47, 2.09, 2.9)), 0.6),
               (burst(0.012, 1400, 9000, 0.0001, 0.0025), 0.7))
    ow = say((0.035, 0.15, [(0, 1350), (0.05, 2350), (0.15, 1500)], 1.0), dur=D)
    air = mul(sweep_noise(0.3, [(0, 2600), (0.3, 700)], q=1.6), seg([(0, 0), (0.02, 1), (0.3, 0)], 0.3))
    x = mix((norm(boot), 1.0), (ow, 0.34), (air, 0.2, 0.01))
    return finish(reverb(x, wet=0.12, size=0.35, decay=0.64, tail=0.05), D, sat=1.5, loud=-12, fade=0.06)


def s_ballTap():
    """Only the toe of it."""
    D = 0.2
    x = mix((thump(310, 125, 0.12, glide=0.015, decay=0.022, click=0.4), 1.0), (tick(1450, 0.09), 0.7), (metal(880, 0.16, decay=0.02, ratios=(1.0, 1.62, 2.4)), 0.3))
    return finish(reverb(x, wet=0.08, size=0.2, decay=0.6, tail=0.03), D, sat=1.2, loud=-18, fade=0.03)


def s_whistle():
    """The referee has no lungs, but a very good valve: one short, one long."""
    D = 0.95
    out = [0.0] * n(D)
    for start, length, loud in ((0.0, 0.11, 0.8), (0.17, 0.5, 1.0)):
        # The pea goes round: louder and quieter, sharper and flatter, thirty-odd times a second.
        pea = [0.5 - 0.5 * math.cos(TAU * 36 * i / RATE) for i in range(n(length))]
        f = [v * (1 + 0.035 * q) for v, q in zip(seg([(0, 2050), (0.02, 2420), (length * 0.8, 2440), (length, 2150)], length, "exp"), pea)]
        tone = mix((osc(f, length), 1.0), (osc([2.01 * v for v in f], length), 0.3), (osc([1.335 * v for v in f], length), 0.18))
        breath = norm(svf(noise(length, R), f, 5.0, "bp"))
        x = mul(mix((norm(tone), 1.0), (breath, 0.45)), [e * (0.45 + 0.55 * q) for e, q in zip(seg([(0, 0), (0.008, 1), (length - 0.03, 0.9), (length, 0)], length), pea)])
        place(out, x, n(start), loud)
    return finish(reverb(out, wet=0.24, size=0.75, decay=0.8, tail=0.3), D, sat=1.2, loud=-14, fade=0.1)


def crew(D, count, start, over, sing, loud=1.0):
    """So many small robots at once, no two alike: sing(k) gives one's syllable as (length, notes)."""
    out = [0.0] * n(D)
    for k in range(count):
        length, notes = sing(k)
        t = start + over * R.random()
        x = mul(voice(notes, length, buzz=R.uniform(0.08, 0.3), wobble=R.uniform(0.008, 0.03), lp=R.uniform(3200, 5200)),
                seg([(0, 0), (0.012, 1), (length * 0.7, 0.85), (length, 0)], length))
        place(out, x, n(t), loud * R.uniform(0.45, 1.0))
    return norm(out)


def s_goalFor():
    """In! The horn on the roof goes off twice, and your whole crew goes wild."""
    D = 2.5
    def blare(length):
        return stab([57, 61, 64, 69], length, [(0, 900), (0.03, 5200), (length, 2400)], [(0, 0), (0.01, 1), (length - 0.05, 0.9), (length, 0)], scoop=0.7, voices=5, detune=0.018)

    def yay(k):
        low = R.uniform(620, 1250)
        a = R.uniform(0.34, 0.75)
        return a, [(0, low), (a * 0.3, low * R.uniform(1.5, 1.9)), (a * 0.75, low * R.uniform(1.7, 2.1)), (a, low * R.uniform(1.2, 1.6))]
    first, second = crew(D, 16, 0.10, 0.35, yay), crew(D, 15, 0.75, 0.7, yay)
    hit = mix((kit_kick(), 1.0), (kit_snare(), 0.5))
    crash = mul(norm(svf(noise(D, R), 4800, 0.7, "hp")), perc(D, 0.001, 0.5))
    claps = [0.0] * n(D)
    for k in range(26):
        place(claps, tick(R.uniform(1300, 2900), 0.06), n(0.5 + 1.6 * R.random()), R.uniform(0.3, 1.0))
    x = mix((drive(blare(0.3), 1.5), 0.85), (drive(blare(0.95), 1.5), 0.95, 0.38), (norm(hit), 0.9), (norm(hit), 0.9, 0.38), (crash, 0.16, 0.38),
            (first, 0.55), (second, 0.5), (norm(claps), 0.3))
    return finish(reverb(x, wet=0.26, size=0.85, decay=0.82, tail=0.5), D, sat=1.3, fade=0.35)


def s_goalAgainst():
    """Oh. Your crew lets its shoulders hang, and something falls off somebody."""
    D = 1.7
    def aww(k):
        high = R.uniform(820, 1350)
        a = R.uniform(0.7, 1.05)
        return a, [(0, high * 0.94), (0.09, high), (a * 0.45, high * 0.86), (a, high * R.uniform(0.42, 0.55))]
    sag = stab([45, 52], 0.9, [(0, 1700), (0.9, 260)], [(0, 0), (0.02, 1), (0.5, 0.6), (0.9, 0)], voices=5)
    low = mul(osc(seg([(0, 116), (0.9, 62)], 0.9, "exp"), 0.9, "saw"), seg([(0, 0), (0.02, 1), (0.5, 0.6), (0.9, 0)], 0.9))
    nut = mix((tick(2100, 0.09), 1.0), (tick(2500, 0.07), 0.6, 0.11), (tick(2700, 0.06), 0.4, 0.18), (tick(2800, 0.06), 0.25, 0.225))
    x = mix((crew(D, 13, 0.0, 0.16, aww), 1.0), (sag, 0.35), (norm(svf(low, 700, 0.9, "lp")), 0.5), (thump(120, 48, 0.4, decay=0.1, click=0.1), 0.6), (norm(nut), 0.4, 1.12))
    return finish(reverb(x, wet=0.2, size=0.7, decay=0.76, tail=0.25), D, sat=1.2, loud=-12, fade=0.15)


SOUNDS = {
    "cityRain": s_cityRain, "cityAir": s_cityAir, "trainPass": s_trainPass, "cityRise": s_cityRise, "tyrantFalls": s_tyrantFalls,
    "tyrantHit": s_tyrantHit,
    "powerOut": s_powerOut,
    "deploy": s_deploy, "cardLift": s_cardLift, "cardDrop": s_cardDrop, "nope": s_nope, "laser": s_laser,
    "cannon": s_cannon, "flame": s_flame, "zap": s_zap, "orbitalCharge": s_orbitalCharge,
    "orbitalBoom": s_orbitalBoom, "explode": s_explode, "bigExplode": s_bigExplode, "hit": s_hit,
    "punch": s_punch, "flick": s_flick, "fall": s_fall, "thud": s_thud, "star": s_star, "horn": s_horn,
    "countdown": s_countdown, "overtime": s_overtime, "alarm": s_alarm, "victory": s_victory,
    "defeat": s_defeat, "coin": s_coin, "whoosh": s_whoosh, "click": s_click, "drill": s_drill,
    "build": s_build, "roar": s_roar, "upgrade": s_upgrade,
    "foremanHorn": s_foremanHorn, "architectVoice": s_architectVoice, "clawGrab": s_clawGrab, "clawThrow": s_clawThrow, "weld": s_weld,
    "shockWake": s_shockWake, "shockGrab": s_shockGrab, "shockHop": s_shockHop, "shockCharge1": s_shockCharge1, "shockCharge2": s_shockCharge2,
    "shockCharge3": s_shockCharge3, "shockCrackle": s_shockCrackle, "shockLaunch": s_shockLaunch, "shockHit": s_shockHit,
    "botReady": s_botReady, "botHeavy": s_botHeavy, "foeReady": s_foeReady, "botYelp1": s_botYelp1, "botYelp2": s_botYelp2,
    "botYelp3": s_botYelp3, "botDown": s_botDown, "glitch": s_glitch,
    "crawlerSkitter": s_crawlerSkitter, "crawlerLatch": s_crawlerLatch, "crawlerBite": s_crawlerBite, "bombBeep": s_bombBeep,
    "fistReady": s_fistReady, "slam": s_slam, "fistOut": s_fistOut, "bump": s_bump,
    "bonk": s_bonk, "magnet": s_magnet, "clang": s_clang,
    "ballKick": s_ballKick, "ballTap": s_ballTap, "whistle": s_whistle, "goalFor": s_goalFor, "goalAgainst": s_goalAgainst,
}

if __name__ == "__main__":
    args = sys.argv[1:]
    if "--out" in args:
        i = args.index("--out")
        OUT = Path(args[i + 1])
        del args[i:i + 2]
    for name in args or SOUNDS:
        R.seed(zlib.crc32(name.encode()))
        x = SOUNDS[name]()
        write_wav(OUT / f"{name}.wav", x)
        print(f"{name:14s} {len(x) / RATE:5.2f}s  peak {db(max(abs(v) for v in x)):6.1f} dBFS")
