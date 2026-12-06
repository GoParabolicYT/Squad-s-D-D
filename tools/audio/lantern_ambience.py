"""Lantern's ambience loops: layered, quiet, seamless.

Every layer is built to be circular: noise is filtered on the loop-length buffer (FFT filtering is
circular), modulations are periodic or circular low-passed noise, and one-shot events (birds, drips,
thunder) wrap past the end back onto the start. So every loop repeats with no seam and no crossfade.
Each function returns a stereo array of exactly `seconds`.
"""
from __future__ import annotations

import math

import numpy as np

import lantern_dsp as d
import lantern_instruments as ins
import lantern_sfx as fx
from lantern_dsp import SR, TAU, n_of, tvec


# ---------------------------------------------------------------------------------------------- layers

def lvl(x: np.ndarray, rms_db: float) -> np.ndarray:
    r = math.sqrt(np.mean(x ** 2)) + 1e-12
    return x * (d.db(rms_db) / r)


def bed(L: int, rng, lo: float, hi: float, slope: float = -3.0, mod_rate: float = 0.1, mod_depth: float = 0.4,
        width: float = 1.0, order: float = 2) -> np.ndarray:
    """Stereo noise bed, band-limited, with a slow shared swell (all circular)."""
    chans = []
    for c in range(2):
        nz = d.colored(L, rng, slope, loop=True)
        chans.append(d.spectral(nz, lambda f: d.hp(f, lo, order) * d.lp(f, hi, order), loop=True))
    x = np.stack(chans, 1)
    if width < 1:
        m = x.mean(1, keepdims=True)
        x = m + (x - m) * width
    if mod_depth > 0:
        mod = 1.0 + mod_depth * d.smooth_noise(L, rng, mod_rate, loop=True)
        x *= np.clip(mod, 0.05, None)[:, None]
    return x


def gusts(L: int, rng, rate: float = 0.08, floor: float = 0.35, sharp: float = 1.6) -> np.ndarray:
    g = d.smooth_noise(L, rng, rate, loop=True)
    g = (g - g.min()) / (g.max() - g.min() + 1e-9)
    return floor + (1 - floor) * g ** sharp


def wind(L: int, rng, base_lo=80, base_hi=900, whistle=(450, 1100), whistle_q=9.0, whistle_amt=0.35,
         gust_rate=0.07) -> np.ndarray:
    """Wind: a broadband body plus resonant whistles whose pitch rides the gusts (crossfaded static filters)."""
    g = gusts(L, rng, gust_rate)
    body = bed(L, rng, base_lo, base_hi, -4.5, 0, 0) * g[:, None]
    out = lvl(body, -20)
    if whistle_amt > 0:
        centers = np.geomspace(whistle[0], whistle[1], 5)
        pos = g * (len(centers) - 1)
        w = np.zeros((L, 2))
        src = bed(L, rng, 100, 6000, -2, 0, 0)
        for i, c in enumerate(centers):
            band_i = d.spectral(src, lambda f, c=c: d.bp(f, c, whistle_q), loop=True)
            weight = np.clip(1 - np.abs(pos - i), 0, 1)
            w += band_i * weight[:, None]
        w *= (g ** 2)[:, None]
        out = out + lvl(w, -20) * whistle_amt
    return out


def scatter(L: int, rng, rate: float, make, spread: float = 0.8, rate_env=None) -> np.ndarray:
    return d.grains(L, rng, rate, make, loop=True, rate_env=rate_env, stereo_spread=spread)


def distance(x: np.ndarray, far: float) -> np.ndarray:
    """Push a mono event away: softer highs and lower level as far -> 1."""
    return d.fade(d.lowpass(x, 12000 * (1 - far) + 1500, 1), 0.001, 0.005) * (1 - 0.8 * far)


def verb(x: np.ndarray, rng, rt: float, wet: float, L: int, **kw) -> np.ndarray:
    ir = d.make_ir(np.random.default_rng(int(rng.integers(1 << 30))), rt60=rt, **kw)
    return d.stereo(x) + d.convolve(x, ir, loop=True) * wet


# ---------------------------------------------------------------------------------------------- critters

def bird_warble(rng) -> np.ndarray:
    parts = []
    t = 0.0
    base = rng.uniform(2600, 4200)
    for k in range(rng.integers(5, 12)):
        dur = rng.uniform(0.03, 0.09)
        f0 = base * rng.uniform(0.8, 1.25)
        f1 = f0 * rng.uniform(0.7, 1.4)
        n = n_of(dur)
        tone = d.chirp(dur, f0, f1) * np.sin(np.linspace(0, np.pi, n)) ** 1.5
        tone += 0.15 * d.chirp(dur, f0 * 2, f1 * 2) * np.sin(np.linspace(0, np.pi, n)) ** 2
        parts.append((tone, rng.uniform(0.5, 1.0), t))
        t += dur + rng.uniform(0.01, 0.05)
    return fx.mix(*parts)


def bird_whistle(rng) -> np.ndarray:
    f = rng.uniform(2800, 3800)
    a = d.chirp(0.22, f, f * 0.93) * np.sin(np.linspace(0, np.pi, n_of(0.22))) ** 0.8
    b = d.chirp(0.3, f * 0.84, f * 0.8) * np.sin(np.linspace(0, np.pi, n_of(0.3))) ** 0.8
    return fx.mix((a, 1.0, 0), (b, 0.9, 0.3))


def bird_trill(rng) -> np.ndarray:
    dur = rng.uniform(0.5, 1.0)
    n = n_of(dur)
    f = rng.uniform(3500, 5000)
    t = tvec(n)
    pulses = (0.5 + 0.5 * np.sin(TAU * rng.uniform(18, 26) * t)) ** 3
    tone = d.sine(f * (1 + 0.04 * np.sin(TAU * 22 * t)), n) * pulses
    return tone * d.env_points(n, [(0, 0), (0.05, 1), (dur * 0.8, 0.7), (dur, 0)])


def dove(rng) -> np.ndarray:
    parts = []
    t = 0.0
    f = rng.uniform(480, 560)
    for k, (dur, gain) in enumerate([(0.25, 0.7), (0.45, 1.0), (0.3, 0.8), (0.3, 0.8)]):
        n = n_of(dur)
        tone = d.sine(f * (1 + 0.06 * np.sin(np.linspace(0, np.pi, n))), n) + 0.2 * d.sine(f * 2, n)
        tone *= np.sin(np.linspace(0, np.pi, n)) ** 1.2
        parts.append((d.lowpass(tone, 1500), gain, t))
        t += dur + 0.08
    return fx.mix(*parts)


def woodpecker(rng) -> np.ndarray:
    parts = []
    rate = rng.uniform(14, 19)
    for k in range(rng.integers(10, 18)):
        hit = fx.impact(rng, 0.08, [900, 1700, 2600], [1, 0.5, 0.3], [0.015, 0.01, 0.006], click=0.3)
        parts.append((hit, 1 - 0.03 * k, k / rate))
    return fx.mix(*parts)


def cricket(rng, carrier: float, n_pulses: int = 3) -> np.ndarray:
    parts = []
    for k in range(n_pulses):
        n = n_of(0.016)
        p = d.sine(carrier, n) * np.sin(np.linspace(0, np.pi, n)) ** 2
        parts.append((p, 1.0, k * 0.032))
    return fx.mix(*parts)


def owl(rng) -> np.ndarray:
    parts = []
    f = rng.uniform(330, 400)
    t = 0.0
    for dur, g in [(0.35, 1.0), (0.18, 0.6), (0.6, 0.9)]:
        n = n_of(dur)
        tone = d.sine(f * (1 - 0.05 * np.linspace(0, 1, n)), n) + 0.1 * d.sine(f * 2, n)
        tone += 0.03 * rng.standard_normal(n)
        tone *= np.sin(np.linspace(0, np.pi, n)) ** 0.8
        parts.append((d.lowpass(tone, 1200), g, t))
        t += dur + 0.12
    return fx.mix(*parts)


def frog(rng, kind: str) -> np.ndarray:
    if kind == "deep":
        parts = []
        for k in range(rng.integers(2, 5)):
            dur = rng.uniform(0.25, 0.4)
            n = n_of(dur)
            f0 = rng.uniform(70, 110)
            src = d.pulse(f0 * (1 + 0.1 * np.linspace(0, 1, n)), 0.15)
            v = d.spectral(src, lambda f: d.formants(f, [(220, 1, 4), (480, 0.6, 5), (900, 0.2, 6)], 0.01))
            v *= d.env_points(n, [(0, 0), (0.03, 1), (dur * 0.7, 0.8), (dur, 0)])
            parts.append((v, 1.0, k * rng.uniform(0.5, 0.7)))
        return fx.mix(*parts)
    if kind == "peeper":
        parts = []
        f = rng.uniform(2600, 3200)
        for k in range(rng.integers(3, 7)):
            parts.append((d.chirp(0.07, f * 0.9, f) * np.sin(np.linspace(0, np.pi, n_of(0.07))) ** 2, 1.0, k * rng.uniform(0.25, 0.35)))
        return fx.mix(*parts)
    parts = []  # ratchet croak
    for k in range(rng.integers(2, 4)):
        dur = rng.uniform(0.3, 0.5)
        n = n_of(dur)
        rate = rng.uniform(25, 40)
        src = np.zeros(n)
        idx = (np.arange(0, dur, 1 / rate) * SR).astype(int)
        src[idx[idx < n]] = 1.0
        v = d.spectral(src, lambda f: d.formants(f, [(700, 1, 6), (1500, 0.6, 8), (2600, 0.3, 10)], 0.01))
        v *= d.env_points(n, [(0, 0), (0.02, 1), (dur, 0.3)])
        parts.append((v, 1.0, k * rng.uniform(0.6, 0.9)))
    return fx.mix(*parts)


def droplet(rng, lo=2500, hi=8000, tau=0.006) -> np.ndarray:
    f = math.exp(rng.uniform(math.log(lo), math.log(hi)))
    dur = tau * 6
    n = n_of(dur)
    return d.chirp(dur, f, f * rng.uniform(1.1, 1.6)) * d.env_exp(n, tau, 0.0005) * rng.uniform(0.2, 1.0)


def plink(rng, f=None) -> np.ndarray:
    """A water drop: a resonant bubble whose pitch rises quickly."""
    f = f or rng.uniform(700, 1500)
    dur = 0.18
    n = n_of(dur)
    t = tvec(n)
    tone = np.sin(TAU * d.phase_cycles(f * (1 + 0.9 * (1 - np.exp(-t / 0.012))))) * np.exp(-t / 0.045)
    splash = d.band(rng.standard_normal(n), 2000, 9000, 2) * d.env_exp(n, 0.004, 0.001)
    tone[:20] *= np.linspace(0, 1, 20)
    return d.fade(tone * 0.8 + 0.15 * splash, 0, 0.03)


def fire_layer(L: int, rng, intensity: float = 1.0) -> np.ndarray:
    roar = bed(L, rng, 60, 900, -5, 0.4, 0.5)
    hiss = bed(L, rng, 2500, 9000, -2, 1.2, 0.6)
    def pop(r):
        k = n_of(r.uniform(0.004, 0.03))
        x = d.band(r.standard_normal(k), 1200, 11000, 1) * d.env_exp(k, k / SR / 4)
        return x * r.lognormal(0, 0.8) * 0.5
    def snap(r):
        return fx.impact(r, 0.12, [r.uniform(1200, 2500), r.uniform(3000, 5000)], [1, 0.5], [0.01, 0.006], click=0.6) * r.uniform(0.3, 1.0)
    crackles = scatter(L, rng, 35 * intensity, pop, 0.4)
    snaps = scatter(L, rng, 0.8 * intensity, snap, 0.4)
    return lvl(roar, -24) + lvl(hiss, -38) + lvl(crackles, -27) + lvl(snaps, -33)


def babble(L: int, rng, voices: int = 14, pitch=(95, 230), bright: float = 3200) -> np.ndarray:
    """Crowd murmur without words: glottal sources gated by syllables through drifting vowel formants."""
    out = np.zeros((L, 2))
    vowels = ["a", "e", "o", "u", "i"]
    t = tvec(L)
    for v in range(voices):
        f0 = rng.uniform(*pitch)
        contour = d.loopf(f0 * (1 + 0.2 * d.smooth_noise(L, rng, 0.9, loop=True) + 0.1 * d.smooth_noise(L, rng, 5, loop=True)))
        src = d.saw(contour) * 0.7 + 0.3 * d.pulse(contour, 0.2)
        src += 0.15 * rng.standard_normal(L)
        # syllables: 3-6 per second; utterances separated by pauses
        syl_rate = d.loopf(rng.uniform(3.5, 5.5) * (1 + 0.3 * d.smooth_noise(L, rng, 1.0, loop=True)))
        syl = np.clip(np.sin(TAU * d.phase_cycles(syl_rate, phase0=rng.uniform())), 0, 1) ** 0.7  # voices out of step
        talk = (d.smooth_noise(L, rng, 0.25, loop=True) > rng.uniform(-0.3, 0.2)).astype(float)
        talk = d.spectral(talk, lambda f: d.lp(f, 3, 2), loop=True)
        env = syl * np.clip(talk, 0, 1)
        chosen = rng.choice(vowels, 3, replace=False)
        filt = [d.spectral(src, lambda f, vw=vw: d.formants(f, d.VOWELS[vw], 0.02) * d.lp(f, bright, 2), loop=True) for vw in chosen]
        wts = [np.clip(0.5 + d.smooth_noise(L, rng, 4, loop=True), 0, None) for _ in chosen]
        tot = sum(wts) + 1e-6
        voice = sum(fl * w / tot for fl, w in zip(filt, wts)) * env
        out += d.pan(lvl(voice, -20), rng.uniform(-0.8, 0.8)) * rng.uniform(0.4, 1.0)
    return out


def clinks(rng) -> np.ndarray:
    kind = rng.uniform()
    if kind < 0.5:  # ceramic mug knock
        return fx.impact(rng, 0.4, [1100, 2600, 4300], [1, 0.6, 0.3], [0.06, 0.04, 0.02], click=0.4) * rng.uniform(0.3, 1)
    if kind < 0.8:  # glass/pewter clink
        f = rng.uniform(2200, 3500)
        return fx.impact(rng, 0.8, [f, f * 2.32, f * 4.25], [1, 0.5, 0.25], [0.25, 0.12, 0.06], click=0.3) * rng.uniform(0.2, 0.7)
    return fx.impact(rng, 0.4, [180, 320, 540], [1, 0.6, 0.3], [0.06, 0.05, 0.03], click=0.3, click_lo=500, click_hi=4000) * rng.uniform(0.3, 0.8)


# ----------------------------------------------------------------------------------------------- scenes

def meadow_day(rng, seconds=64.0):
    L = n_of(seconds)
    breeze = bed(L, rng, 150, 2500, -4, 0.12, 0.6)
    grass = bed(L, rng, 2500, 9000, -2, 0.12, 0.7)
    birds = scatter(L, rng, 0.18, lambda r: distance(bird_warble(r), r.uniform(0.2, 0.7)), 0.8)
    birds += scatter(L, rng, 0.08, lambda r: distance(bird_whistle(r), r.uniform(0.3, 0.8)), 0.8)
    birds += scatter(L, rng, 0.06, lambda r: distance(bird_trill(r), r.uniform(0.3, 0.8)), 0.8)
    birds += scatter(L, rng, 0.03, lambda r: distance(dove(r), 0.5), 0.6)
    def bee(r):
        dur = r.uniform(1.5, 2.5)
        n = n_of(dur)
        f = r.uniform(190, 240) * (1 + 0.03 * np.linspace(1, -1, n))
        b = d.lowpass(d.saw(f) * (0.7 + 0.3 * np.sin(TAU * 13 * tvec(n))), 2500)
        return b * np.sin(np.linspace(0, np.pi, n)) ** 2 * 0.5
    bees = scatter(L, rng, 0.025, bee, 0.9)
    x = lvl(breeze, -27) + lvl(grass, -38) + lvl(verb(birds, rng, 1.2, 0.25, L), -26) + lvl(bees, -40)
    return x


def forest_day(rng, seconds=64.0):
    L = n_of(seconds)
    g = gusts(L, rng, 0.06, 0.25)
    canopy = bed(L, rng, 500, 7000, -2.5, 0, 0) * g[:, None]
    leaves = scatter(L, rng, 400, lambda r: d.band(r.standard_normal(n_of(0.004)), 2500, 9000, 1) * r.uniform(0.2, 1), 0.9, rate_env=g)
    low = bed(L, rng, 60, 400, -5, 0.05, 0.5)
    birds = scatter(L, rng, 0.25, lambda r: distance(bird_warble(r), r.uniform(0.3, 0.8)), 0.9)
    birds += scatter(L, rng, 0.1, lambda r: distance(bird_whistle(r), r.uniform(0.4, 0.8)), 0.9)
    birds += scatter(L, rng, 0.05, lambda r: distance(bird_trill(r), r.uniform(0.4, 0.9)), 0.9)
    birds += scatter(L, rng, 0.03, lambda r: distance(woodpecker(r), r.uniform(0.6, 0.85)), 0.7)
    creak = scatter(L, rng, 0.03, lambda r: distance(fx._hinge_creak(r, r.uniform(0.6, 1.2), 15, 40, ((300, 1), (700, 0.5))), 0.6) * 0.5, 0.7)
    x = lvl(canopy, -28) + lvl(leaves, -36) + lvl(low, -32) + lvl(verb(birds, rng, 1.8, 0.4, L), -26) + lvl(creak, -42)
    return x


def forest_night(rng, seconds=64.0):
    L = n_of(seconds)
    air = bed(L, rng, 80, 1200, -5, 0.06, 0.4)
    leaves = bed(L, rng, 1500, 6000, -2, 0.1, 0.6)
    crick = np.zeros((L, 2))
    for c in range(5):
        carrier = rng.uniform(3900, 5200)
        period = rng.uniform(0.45, 0.9)
        p = rng.uniform(-0.9, 0.9)
        far = rng.uniform(0.2, 0.8)
        chirp_ = distance(cricket(rng, carrier, rng.integers(2, 5)), far)
        tpos = rng.uniform(0, period)
        active = d.smooth_noise(L, rng, 0.05, loop=True) > -0.6
        while tpos < seconds:
            if active[min(L - 1, int(tpos * SR))]:
                d.place(crick, d.pan(chirp_ * rng.uniform(0.7, 1.0), p), n_of(tpos), 1.0, loop=True)
            tpos += period * rng.uniform(0.97, 1.03)
    owls = scatter(L, rng, 0.035, lambda r: distance(owl(r), r.uniform(0.5, 0.8)), 0.8)
    twigs = scatter(L, rng, 0.05, lambda r: distance(fx.impact(r, 0.1, [1800, 3300], [1, 0.5], [0.01, 0.005], click=0.8), r.uniform(0.4, 0.8)), 0.8)
    x = lvl(air, -30) + lvl(leaves, -40) + lvl(verb(crick, rng, 1.0, 0.3, L), -31) + lvl(verb(owls, rng, 2.5, 0.5, L), -34) + lvl(twigs, -44)
    return x


def mountain_wind(rng, seconds=72.0):
    L = n_of(seconds)
    w = wind(L, rng, 70, 1100, (380, 950), 10.0, 0.45, 0.06)
    rumble = bed(L, rng, 25, 140, -6, 0.04, 0.5)
    x = lvl(w, -24) + lvl(rumble, -30)
    return x


def blizzard(rng, seconds=72.0):
    L = n_of(seconds)
    g = gusts(L, rng, 0.12, 0.3, 1.3)
    w = wind(L, rng, 60, 1500, (300, 1300), 7.0, 0.55, 0.11)
    hiss = bed(L, rng, 3000, 11000, -1.5, 0, 0) * g[:, None]
    pellets = scatter(L, rng, 600, lambda r: d.band(r.standard_normal(n_of(0.003)), 4000, 12000, 1) * r.uniform(0.2, 1), 0.9, rate_env=g)
    rumble = bed(L, rng, 25, 160, -6, 0.1, 0.6)
    x = lvl(w, -19) + lvl(hiss, -29) + lvl(pellets, -33) + lvl(rumble, -26)
    return x


def rain_light(rng, seconds=64.0):
    L = n_of(seconds)
    hiss = bed(L, rng, 800, 10000, -2, 0.05, 0.25)
    drops = scatter(L, rng, 350, lambda r: droplet(r, 2500, 9000, 0.004), 0.9)
    near = scatter(L, rng, 3.0, lambda r: plink(r, r.uniform(1500, 3500)) * r.uniform(0.2, 0.8), 0.8)
    patter = scatter(L, rng, 25, lambda r: fx.impact(r, 0.05, [r.uniform(900, 2000)], [1], [0.006], click=0.5) * r.uniform(0.1, 0.6), 0.9)
    low = bed(L, rng, 80, 600, -4, 0.05, 0.3)
    x = lvl(hiss, -31) + lvl(drops, -33) + lvl(near, -38) + lvl(patter, -37) + lvl(low, -36)
    return x


def thunder_roll(rng, dur: float, close: bool = False) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    body = d.lowpass(d.brown(n, rng), 260 if close else 160, 2)
    env = np.zeros(n)
    tp = 0.0
    while tp < dur * 0.7:
        onset = np.clip((t - tp) / 0.04, 0, 1)  # each rumble swells in over 40 ms (a hard step would click)
        env += np.exp(-np.maximum(t - tp, 0) / rng.uniform(0.4, 1.2)) * onset * rng.uniform(0.4, 1.0)
        tp += rng.uniform(0.15, 0.6)
    env *= np.clip(t / 0.08, 0, 1)
    x = body * env
    if close:
        crack = d.band(rng.standard_normal(n_of(0.3)), 300, 7000, 1) * d.env_exp(n_of(0.3), 0.05, 0.002)
        x = fx.mix((fx.norm(x), 1.0, 0.0), (fx.norm(crack), 0.6, 0.0))
    return d.fade(x, 0.01, dur * 0.3)


def storm(rng, seconds=72.0):
    L = n_of(seconds)
    g = gusts(L, rng, 0.08, 0.4)
    rain = bed(L, rng, 400, 12000, -1.5, 0, 0) * (0.7 + 0.3 * g)[:, None]
    drops = scatter(L, rng, 1800, lambda r: droplet(r, 1500, 8000, 0.003), 0.95)
    splash = scatter(L, rng, 12, lambda r: plink(r, r.uniform(900, 2500)) * r.uniform(0.2, 0.7), 0.9)
    w = wind(L, rng, 60, 1000, (300, 800), 6.0, 0.3, 0.08)
    thunder = np.zeros((L, 2))
    times = np.sort(rng.uniform(0, seconds, 5))
    for k, tt in enumerate(times):
        close = k == 2
        roll = thunder_roll(rng, rng.uniform(5, 9), close)
        d.place(thunder, d.pan(roll, rng.uniform(-0.6, 0.6)), n_of(tt), 1.0 if close else rng.uniform(0.4, 0.8), loop=True)
    x = lvl(rain, -21) + lvl(drops, -26) + lvl(splash, -31) + lvl(w, -24) + lvl(verb(thunder, rng, 3.0, 0.4, L), -21)
    return x


def sea_shore(rng, seconds=72.0):
    L = n_of(seconds)
    surf = bed(L, rng, 40, 500, -5, 0.05, 0.4)
    waves = np.zeros((L, 2))
    tpos = rng.uniform(0, 2)
    while tpos < seconds:
        dur = rng.uniform(6.5, 9.0)
        n = n_of(dur)
        t = tvec(n)
        swell_t = rng.uniform(1.8, 2.6)
        crash = d.band(d.pink(n, rng), 150, 9000, 2)
        env = np.where(t < swell_t, (t / swell_t) ** 2.5, np.exp(-(t - swell_t) / rng.uniform(1.2, 1.8)))
        foam = d.band(rng.standard_normal(n), 2500, 11000, 2) * np.where(t < swell_t, 0, np.exp(-(t - swell_t) / 2.5)) \
            * (0.6 + 0.4 * np.abs(d.smooth_noise(n, rng, 30)))
        fizz = fx.crackle(rng, dur, 2500, 3000, 11000, env=np.where(t < swell_t + 0.3, 0, np.exp(-(t - swell_t) / 2.0)))
        wv = fx.norm(crash * env) + 0.3 * fx.norm(foam) + 0.25 * fx.norm(fizz)
        d.place(waves, d.pan(d.fade(wv, 0.5, 1.5), rng.uniform(-0.4, 0.4)), n_of(tpos), rng.uniform(0.6, 1.0), loop=True)
        tpos += rng.uniform(7.5, 10.0)
    def gull(r):
        parts = []
        for k in range(r.integers(2, 4)):
            dur = r.uniform(0.25, 0.4)
            f = r.uniform(1100, 1400)
            n = n_of(dur)
            tone = d.fm(n, np.linspace(f, f * 0.75, n), 1.0, 1.2) * np.sin(np.linspace(0, np.pi, n)) ** 1.5
            parts.append((d.band(tone, 600, 5000), 1.0, k * (dur + 0.08)))
        return distance(fx.mix(*parts), r.uniform(0.6, 0.85))
    gulls = scatter(L, rng, 0.03, gull, 0.8)
    x = lvl(surf, -29) + lvl(waves, -25) + lvl(verb(gulls, rng, 1.5, 0.4, L), -40)
    return x


def river(rng, seconds=64.0):
    L = n_of(seconds)
    flow = bed(L, rng, 200, 6000, -3, 0.2, 0.25)
    low = bed(L, rng, 40, 300, -5, 0.1, 0.3)
    def bubble(r):
        f = math.exp(r.uniform(math.log(350), math.log(1600)))
        dur = r.uniform(0.02, 0.06)
        n = n_of(dur)
        return d.fade(d.chirp(dur, f, f * r.uniform(1.2, 1.8)) * d.env_exp(n, dur / 3, 0.002), 0, dur * 0.4) * r.uniform(0.2, 1.0)
    babble_ = scatter(L, rng, 180, bubble, 0.9)
    x = lvl(flow, -29) + lvl(low, -32) + lvl(verb(babble_, rng, 0.5, 0.2, L), -30)
    return x


def town_crowd(rng, seconds=64.0):
    L = n_of(seconds)
    crowd = babble(L, rng, 16, (95, 240), 3000)
    crowd = d.spectral(crowd, lambda f: d.lp(f, 2600, 2) * d.hp(f, 120, 2), loop=True)
    air = bed(L, rng, 100, 3000, -4, 0.08, 0.3)
    def hooves(r):
        parts = []
        t = 0.0
        for k in range(r.integers(8, 16)):
            for j in range(2):
                parts.append((fx.impact(r, 0.1, [600, 1300, 2400], [1, 0.5, 0.3], [0.02, 0.012, 0.008], click=0.5), 1.0, t + j * 0.09))
            t += r.uniform(0.38, 0.45)
        x = fx.mix(*parts)
        return distance(x * np.sin(np.linspace(0, np.pi, len(x))) ** 1.5, r.uniform(0.4, 0.7))
    def smith(r):
        parts = []
        for k in range(r.integers(3, 6)):
            f = r.uniform(1800, 2300)
            parts.append((fx.impact(r, 0.6, [f, f * 2.6, f * 4.1], [1, 0.6, 0.3], [0.2, 0.1, 0.05], click=0.4), 1.0, k * r.uniform(0.55, 0.7)))
        return distance(fx.mix(*parts), 0.75)
    def cart(r):
        dur = r.uniform(3, 5)
        n = n_of(dur)
        rumble = d.band(r.standard_normal(n), 60, 500, 2) * np.sin(np.linspace(0, np.pi, n)) ** 2
        clacks = fx.crackle(r, dur, 30, 400, 3000, env=np.sin(np.linspace(0, np.pi, n)) ** 2, grain_tau=0.004)
        return distance(fx.norm(rumble) + 0.4 * fx.norm(clacks), 0.6)
    events = scatter(L, rng, 0.04, hooves, 0.8) + scatter(L, rng, 0.03, smith, 0.6) + scatter(L, rng, 0.025, cart, 0.8)
    x = lvl(verb(crowd, rng, 1.0, 0.25, L), -27) + lvl(air, -36) + lvl(verb(events, rng, 1.2, 0.3, L), -33)
    return x


def tavern(rng, seconds=64.0):
    L = n_of(seconds)
    crowd = babble(L, rng, 12, (95, 230), 3500)
    crowd = d.spectral(crowd, lambda f: d.lp(f, 3200, 2) * d.hp(f, 110, 2), loop=True)
    mugs = scatter(L, rng, 0.55, clinks, 0.8)
    fire = fire_layer(L, rng, 0.5)
    scrape = scatter(L, rng, 0.04, lambda r: fx._hinge_creak(r, r.uniform(0.3, 0.6), 60, 120, ((300, 1), (650, 0.6), (1200, 0.3))) * 0.6, 0.8)
    creaks = scatter(L, rng, 0.05, lambda r: fx._hinge_creak(r, r.uniform(0.4, 0.8), 20, 45, ((250, 1), (560, 0.6))) * 0.4, 0.8)
    x = lvl(verb(crowd, rng, 0.9, 0.35, L, early=14, early_gain=0.8), -25) + lvl(verb(mugs, rng, 0.9, 0.3, L), -33) \
        + lvl(fire, -36) + lvl(verb(scrape + creaks, rng, 0.9, 0.3, L), -42)
    return x


def campfire(rng, seconds=64.0):
    L = n_of(seconds)
    fire = fire_layer(L, rng, 1.0)
    crick = np.zeros((L, 2))
    for c in range(2):
        carrier = rng.uniform(4200, 5000)
        period = rng.uniform(0.6, 0.9)
        chirp_ = distance(cricket(rng, carrier, 3), 0.7)
        tpos = rng.uniform(0, period)
        p = rng.uniform(-0.8, 0.8)
        while tpos < seconds:
            d.place(crick, d.pan(chirp_, p), n_of(tpos), 1.0, loop=True)
            tpos += period * rng.uniform(0.97, 1.03)
    breeze = bed(L, rng, 100, 1500, -4, 0.08, 0.5)
    x = lvl(fire, -24) + lvl(crick, -42) + lvl(breeze, -36)
    return x


def cave_drips(rng, seconds=64.0):
    L = n_of(seconds)
    air = bed(L, rng, 30, 250, -6, 0.05, 0.4)
    hum = bed(L, rng, 200, 1200, -4, 0.03, 0.3)
    drips = np.zeros((L, 2))
    for src in range(6):
        f = rng.uniform(600, 1700)
        period = rng.uniform(1.8, 6.0)
        p = rng.uniform(-0.9, 0.9)
        far = rng.uniform(0.0, 0.6)
        tpos = rng.uniform(0, period)
        while tpos < seconds:
            dr = distance(plink(rng, f * rng.uniform(0.97, 1.03)), far) * rng.uniform(0.5, 1.0)
            d.place(drips, d.pan(dr, p), n_of(tpos), 1.0, loop=True)
            tpos += period * rng.uniform(0.85, 1.2)
    trickle = scatter(L, rng, 30, lambda r: droplet(r, 600, 2500, 0.01) * 0.3, 0.3)
    rumble = scatter(L, rng, 0.02, lambda r: thunder_roll(r, 4.0) * 0.5, 0.5)
    x = lvl(air, -32) + lvl(hum, -42) + lvl(verb(drips, rng, 3.5, 0.6, L, predelay=0.03), -28) + lvl(verb(trickle, rng, 3, 0.5, L), -44) \
        + lvl(rumble, -38)
    return x


def dungeon(rng, seconds=72.0):
    L = n_of(seconds)
    drone = np.zeros((L, 2))
    for f in (55.0, 82.4, 110.3):
        tone = d.sine(d.loopf(f * (1 + 0.002 * d.smooth_noise(L, rng, 0.05, loop=True))))
        drone += d.stereo(tone * (0.6 + 0.4 * d.smooth_noise(L, rng, 0.04, loop=True)))
    moan = wind(L, rng, 60, 500, (180, 420), 12.0, 0.6, 0.04)
    drips = np.zeros((L, 2))
    for src in range(3):
        f = rng.uniform(500, 1100)
        period = rng.uniform(4, 9)
        p = rng.uniform(-0.9, 0.9)
        tpos = rng.uniform(0, period)
        while tpos < seconds:
            d.place(drips, d.pan(distance(plink(rng, f), 0.5), p), n_of(tpos), 1.0, loop=True)
            tpos += period * rng.uniform(0.8, 1.25)
    def chains(r):
        parts = []
        for k in range(r.integers(4, 9)):
            f = r.uniform(1500, 3000)
            parts.append((fx.impact(r, 0.3, [f, f * 1.9, f * 3.1], [1, 0.5, 0.3], [0.08, 0.05, 0.03], click=0.4), r.uniform(0.3, 1.0), k * r.uniform(0.04, 0.12)))
        return distance(fx.mix(*parts), 0.7)
    def grind(r):
        dur = r.uniform(1.5, 3.0)
        g = fx.stick_slip(r, dur, r.uniform(25, 45), [(180, 1.0), (420, 0.6), (900, 0.3)], q=4, jitter=0.4, lp_hz=1800)
        n = len(g)
        return distance(fx.norm(g) * np.sin(np.linspace(0, np.pi, n)) ** 1.5, 0.6)
    def boom(r):
        return distance(fx.thump(r, 2.0, 60, 35, 0.5, 200, 0.8), 0.5)
    events = scatter(L, rng, 0.035, chains, 0.8) + scatter(L, rng, 0.02, grind, 0.8) + scatter(L, rng, 0.015, boom, 0.5)
    torch = fire_layer(L, rng, 0.3)
    x = lvl(drone, -34) + lvl(moan, -30) + lvl(verb(drips, rng, 3.0, 0.5, L), -33) + lvl(verb(events, rng, 3.0, 0.6, L), -33) + lvl(torch, -40)
    return x


def swamp(rng, seconds=64.0):
    L = n_of(seconds)
    water = bed(L, rng, 60, 900, -4, 0.15, 0.5)
    frogs = scatter(L, rng, 0.12, lambda r: distance(frog(r, "deep"), r.uniform(0.2, 0.7)), 0.9)
    frogs += scatter(L, rng, 0.2, lambda r: distance(frog(r, "ratchet"), r.uniform(0.2, 0.7)), 0.9)
    frogs += scatter(L, rng, 0.15, lambda r: distance(frog(r, "peeper"), r.uniform(0.4, 0.8)), 0.9)
    def blorp(r):
        f = r.uniform(80, 200)
        dur = r.uniform(0.08, 0.15)
        n = n_of(dur)
        return d.fade(d.chirp(dur, f, f * 1.8) * d.env_exp(n, dur / 3, 0.005), 0, dur * 0.4) * r.uniform(0.3, 1.0)
    bubbles = scatter(L, rng, 0.8, blorp, 0.7)
    insects = bed(L, rng, 3000, 7000, 0, 0.3, 0.6)
    def whine(r):
        dur = r.uniform(1.0, 2.0)
        n = n_of(dur)
        return d.sine(r.uniform(520, 680) * (1 + 0.04 * np.sin(TAU * 6 * tvec(n))), n) * np.sin(np.linspace(0, np.pi, n)) ** 2 * 0.3
    mosq = scatter(L, rng, 0.05, whine, 0.9)
    x = lvl(water, -32) + lvl(verb(frogs, rng, 1.2, 0.3, L), -28) + lvl(bubbles, -36) + lvl(insects, -44) + lvl(mosq, -46)
    return x


def lava(rng, seconds=64.0):
    L = n_of(seconds)
    rumble = bed(L, rng, 20, 120, -6, 0.06, 0.6)
    roar = bed(L, rng, 60, 700, -5, 0.1, 0.5)
    def blorp(r):
        f = r.uniform(50, 140)
        dur = r.uniform(0.2, 0.45)
        n = n_of(dur)
        body = d.chirp(dur, f, f * 2.2) * d.env_exp(n, dur / 3, 0.01)
        thick = d.lowpass(r.standard_normal(n), 400) * d.env_exp(n, dur / 4, 0.01) * 0.3
        return d.fade(body + thick, 0, dur * 0.4) * r.uniform(0.4, 1.0)
    bubbles = scatter(L, rng, 1.2, blorp, 0.7)
    def steam(r):
        dur = r.uniform(1.0, 2.5)
        n = n_of(dur)
        return d.band(r.standard_normal(n), 2000, 9000, 2) * d.env_points(n, [(0, 0), (dur * 0.2, 1), (dur, 0)]) * 0.3
    hiss = scatter(L, rng, 0.08, steam, 0.8)
    crack = scatter(L, rng, 3, lambda r: d.lowpass(fx.impact(r, 0.06, [r.uniform(1500, 4000)], [1], [0.006], click=0.3), 5000) * r.uniform(0.1, 0.5), 0.8)
    booms = scatter(L, rng, 0.02, lambda r: thunder_roll(r, 3.0) * 0.8, 0.4)
    x = lvl(rumble, -25) + lvl(roar, -30) + lvl(bubbles, -31) + lvl(hiss, -40) + lvl(crack, -44) + lvl(booms, -32)
    return x


def arcane_hum(rng, seconds=64.0):
    L = n_of(seconds)
    t = tvec(L)
    hum = np.zeros((L, 2))
    for f, a in [(73.42, 1.0), (110.0, 0.6), (146.8, 0.5), (220.0, 0.25), (293.7, 0.15), (369.99, 0.08)]:
        for c in range(2):
            ff = f * (1 + 0.0015 * (c - 0.5)) * (1 + 0.001 * d.smooth_noise(L, rng, 0.05, loop=True))
            hum[:, c] += a * d.sine(d.loopf(ff))
    pulse = 0.75 + 0.25 * d.periodic_lfo(L, int(round(seconds / 4)))
    hum *= pulse[:, None]
    shimmer = scatter(L, rng, 1.2, lambda r: d.bell(math.exp(r.uniform(math.log(1500), math.log(6000))), 3.0, r, kind="glock", decay=1.0) * r.uniform(0.2, 1.0), 0.9)
    air = bed(L, rng, 1500, 9000, -2, 0.05, 0.6)
    swells = np.zeros((L, 2))
    for k in range(4):
        tt = rng.uniform(0, seconds)
        nm = rng.choice([d.note_hz("D5"), d.note_hz("A4"), d.note_hz("F#5"), d.note_hz("E5")])
        sw = ins.choir_voice(nm, 4.0, 0.6, rng, attack=2.0, release=2.0)
        sw = d.spectral(sw, lambda f: d.formants(f, d.VOWELS["u"], 0.02))
        d.place(swells, d.pan(sw, rng.uniform(-0.6, 0.6)), n_of(tt), 1.0, loop=True)
    x = lvl(hum, -29) + lvl(verb(shimmer, rng, 3.0, 0.6, L), -38) + lvl(air, -44) + lvl(verb(swells, rng, 3.0, 0.5, L), -38)
    return x


def ruins_wind(rng, seconds=72.0):
    L = n_of(seconds)
    w = wind(L, rng, 80, 1400, (550, 1200), 14.0, 0.55, 0.07)
    def stones(r):
        parts = []
        for k in range(r.integers(2, 6)):
            parts.append((fx._piece_hit(r, "stone", r.uniform(0.3, 1.0), board=False), 1.0, k * r.uniform(0.05, 0.2)))
        return distance(fx.mix(*parts), r.uniform(0.3, 0.7))
    rattles = scatter(L, rng, 0.08, stones, 0.9)
    creak = scatter(L, rng, 0.03, lambda r: distance(fx._hinge_creak(r, r.uniform(0.8, 1.4), 20, 50, ((350, 1), (800, 0.5))), 0.6), 0.8)
    grass = bed(L, rng, 2500, 8000, -2, 0.1, 0.7)
    x = lvl(w, -25) + lvl(verb(rattles, rng, 1.5, 0.4, L), -38) + lvl(creak, -44) + lvl(grass, -40)
    return x


AMBIENCES = {
    "meadow_day": meadow_day, "forest_day": forest_day, "forest_night": forest_night, "mountain_wind": mountain_wind,
    "blizzard": blizzard, "rain_light": rain_light, "storm": storm, "sea_shore": sea_shore, "river": river,
    "town_crowd": town_crowd, "tavern": tavern, "campfire": campfire, "cave_drips": cave_drips, "dungeon": dungeon,
    "swamp": swamp, "lava": lava, "arcane_hum": arcane_hum, "ruins_wind": ruins_wind,
}
