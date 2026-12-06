"""More of Lantern's ambience loops: night meadow, its hush, a hidden creature in the grass, a burning
building, a cottage hearth and a goblin camp.

Same rules as lantern_ambience.py (whose layers this reuses): every layer is circular (noise filtered on
the loop-length buffer, periodic or circular modulation, events wrapping past the end onto the start), so
each loop repeats with no seam. Each function returns a stereo array of exactly `seconds`.
"""
from __future__ import annotations

import math

import numpy as np

import lantern_ambience as amb
import lantern_creatures as cr
import lantern_dsp as d
import lantern_sfx as fx
from lantern_dsp import SR, TAU, n_of, tvec

bed = amb.bed
lvl = amb.lvl
scatter = amb.scatter
verb = amb.verb


def _gate(L: int, rng, rate: float, threshold: float, smooth_hz: float = 1.5) -> np.ndarray:
    """A circular on/off activity curve with soft edges (0..1)."""
    g = (d.smooth_noise(L, rng, rate, loop=True) > threshold).astype(float)
    g = d.spectral(g, lambda f: d.lp(f, smooth_hz, 2), loop=True)
    return np.clip(g, 0, 1)


def tame(x: np.ndarray, crest_db: float = 18.0, knee: float = 0.5) -> np.ndarray:
    """Memoryless soft-knee peak control: samples more than crest_db over the RMS bend smoothly down to that
    ceiling; everything under knee x ceiling is untouched. Each sample is treated on its own, so a loop stays
    seamless. Beds full of sharp snaps (fire, a hearth, a pot lid) need it to reach their loudness target
    under the true-peak ceiling."""
    rms = math.sqrt(float(np.mean(x ** 2))) + 1e-12
    c = rms * 10 ** (crest_db / 20)
    t = knee * c
    a = np.abs(x)
    over = a > t
    y = x.copy()
    y[over] = np.sign(x[over]) * (t + (c - t) * np.tanh((a[over] - t) / (c - t)))
    return y


def muffle(x: np.ndarray, hz: float = 1500.0) -> np.ndarray:
    """Heard through a wall or from far off: the highs gone."""
    return d.fade(d.lowpass(x, hz, 2), 0.002, 0.01)


# ------------------------------------------------------------------------------------------- night meadow

def tawny(rng) -> np.ndarray:
    """A tawny owl's call: a long hoot, a pause, a short 'hu', then a long quavering hoot."""
    f = rng.uniform(380, 450)

    def hoot(dur: float, quaver: float = 0.0, fall: float = 0.06) -> np.ndarray:
        n = n_of(dur)
        t = tvec(n)
        ff = f * (1 + 0.02 * np.sin(np.pi * t / dur) - fall * (t / dur) ** 2)
        tone = d.sine(ff, n) + 0.08 * d.sine(ff * 2, n) + 0.02 * rng.standard_normal(n)
        env = np.sin(np.linspace(0, np.pi, n)) ** 0.7
        if quaver > 0:
            env *= 1 - 0.55 * np.clip((t - dur * 0.3) / (dur * 0.2), 0, 1) * (0.5 + 0.5 * np.sin(TAU * quaver * t))
        return d.lowpass(tone * env, 1300, 2)

    return fx.mix((hoot(0.65), 1.0, 0), (hoot(0.13, 0, 0.0), 0.55, rng.uniform(3.2, 4.2)),
                  (hoot(1.1, rng.uniform(11, 14)), 0.9, rng.uniform(3.7, 4.6)))


def _grass_wind(L: int, rng, dark: bool = False) -> tuple[np.ndarray, np.ndarray]:
    g = amb.gusts(L, rng, 0.06, 0.28, 1.5)
    air = bed(L, rng, 55, 800 if dark else 1000, -5, 0, 0) * (0.45 + 0.55 * g)[:, None]
    hi = 5500 if dark else 8500
    stalks = bed(L, rng, 1600, hi, -2, 0, 0) * (g ** 1.6)[:, None]
    rustle = scatter(L, rng, 260, lambda r: d.band(r.standard_normal(n_of(0.004)), 1800, hi, 1) * r.uniform(0.2, 1.0), 0.9, rate_env=g)
    return lvl(air, -29) + lvl(stalks, -37) + lvl(rustle, -40), g


def meadow_night(rng, seconds=64.0):
    L = n_of(seconds)
    wind_, _g = _grass_wind(L, rng)
    crick = np.zeros((L, 2))
    for c in range(6):  # field crickets: three-pulse chirps, each its own steady rhythm
        carrier = rng.uniform(4200, 5100)
        period = rng.uniform(0.42, 0.8)
        p = rng.uniform(-0.9, 0.9)
        far = rng.uniform(0.15, 0.75)
        chirp_ = amb.distance(amb.cricket(rng, carrier, int(rng.integers(2, 5))), far)
        tpos = rng.uniform(0, period)
        active = _gate(L, rng, 0.05, -0.7, 2.0)
        while tpos < seconds:
            a = active[min(L - 1, int(tpos * SR))]
            if a > 0.05:
                d.place(crick, d.pan(chirp_ * rng.uniform(0.7, 1.0) * a, p), n_of(tpos), 1.0, loop=True)
            tpos += period * rng.uniform(0.97, 1.03)
    # a tree cricket far off: a soft continuous trill
    t = tvec(L)
    car = d.loopf(rng.uniform(2700, 3100), L)
    rate = d.loopf(rng.uniform(38, 48), L)
    trill = np.sin(TAU * car * t) * (0.5 + 0.5 * np.sin(TAU * rate * t)) ** 3
    trill *= 0.6 + 0.4 * d.smooth_noise(L, rng, 0.08, loop=True)
    trill = d.spectral(trill, lambda f: d.lp(f, 5000, 2), loop=True)
    trill = np.stack([trill * 0.8, trill * 1.0], 1)
    owls = scatter(L, rng, 0.03, lambda r: amb.distance(tawny(r), r.uniform(0.55, 0.8)), 0.7)
    x = wind_ + lvl(verb(crick, rng, 0.9, 0.3, L), -31) + lvl(trill, -44) + lvl(verb(owls, rng, 2.6, 0.5, L), -35)
    return x


def meadow_hush(rng, seconds=64.0):
    """Only the wind in the grass: no crickets, no owl. Darker, and a low unease underneath."""
    L = n_of(seconds)
    wind_, g = _grass_wind(L, rng, dark=True)
    low = bed(L, rng, 25, 160, -6, 0.04, 0.5)
    return wind_ + lvl(low, -36)


# ------------------------------------------------------------------------------------- hidden creature

def grass_rustle(rng, seconds=64.0):
    """Something moving through tall grass, on and off: for a positional loop on a hidden creature."""
    L = n_of(seconds)
    gate = _gate(L, rng, 0.12, -0.45, 1.2)
    steps = scatter(L, rng, 2.2, lambda r: cr._rustle_step(r, r.uniform(0.5, 1.0), 0.6), 0.25, rate_env=gate)
    brush = bed(L, rng, 1500, 7500, -2, 0.6, 0.5) * gate[:, None]
    return lvl(steps, -24) + lvl(brush, -36)


# ------------------------------------------------------------------------------------------------- fire

def fire_large(rng, seconds=64.0):
    """A building burning: a deep roar that flares, dense crackle, timbers splitting and groaning."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.12, 0.45, 1.3)
    roar = bed(L, rng, 30, 650, -5, 0.3, 0.45) * g[:, None]
    flicker = bed(L, rng, 300, 2500, -3, 1.6, 0.6) * (0.6 + 0.4 * g)[:, None]
    hiss = bed(L, rng, 2500, 9500, -2, 1.0, 0.5)

    def pop(r):
        k = n_of(r.uniform(0.004, 0.025))
        x = d.band(r.standard_normal(k), 1000, 10000, 1) * d.env_exp(k, k / SR / 4)
        return x * r.lognormal(0, 0.8) * 0.5

    def snap(r):
        return fx.impact(r, 0.15, [r.uniform(700, 1600), r.uniform(1900, 3600)], [1, 0.5], [0.02, 0.01], click=0.7) * r.uniform(0.3, 1.0)

    def timber(r):
        crack = fx.impact(r, 0.6, [r.uniform(160, 260), r.uniform(380, 560), r.uniform(800, 1200)], [1, 0.7, 0.4], [0.09, 0.06, 0.04],
                          click=0.8, click_lo=500, click_hi=7000)
        k = n_of(0.4)
        splinter = fx.crackle(r, 0.4, 3000, 600, 6000, env=d.env_exp(k, 0.1, 0.002), grain_tau=0.0015)
        return fx.mix((crack, 1.0, 0), (fx.norm(splinter), 0.5, 0.0))

    def groan(r):
        dur = r.uniform(0.9, 1.6)
        return fx.stick_slip(r, dur, np.linspace(r.uniform(30, 45), r.uniform(15, 25), n_of(dur)),
                             [(220, 1.0), (480, 0.6), (900, 0.3)], q=8, jitter=0.25) * np.sin(np.linspace(0, np.pi, n_of(dur))) ** 1.5

    def collapse(r):
        m = n_of(1.4)
        rumble = d.lowpass(r.standard_normal(m), 500, 2) * d.env_points(m, [(0, 0), (0.08, 1), (1.4, 0)])
        debris = fx.crackle(r, 1.4, 700, 400, 5000, env=d.env_points(m, [(0, 0), (0.05, 1), (1.4, 0)]), grain_tau=0.003)
        return fx.norm(rumble) + 0.5 * fx.norm(debris)

    crackles = scatter(L, rng, 70, pop, 0.7, rate_env=0.4 + 0.6 * g)
    snaps = scatter(L, rng, 2.2, snap, 0.7)
    timbers = scatter(L, rng, 0.12, timber, 0.7)
    groans = scatter(L, rng, 0.05, groan, 0.6)
    falls = scatter(L, rng, 0.025, collapse, 0.6)
    events = lvl(timbers, -31) + lvl(groans, -38) + lvl(falls, -31)
    return tame(lvl(roar, -22) + lvl(flicker, -31) + lvl(hiss, -38) + lvl(crackles, -27) + lvl(snaps, -31)
                + verb(events, rng, 1.4, 0.3, L), 17.0)


# ----------------------------------------------------------------------------------------------- indoors

def _bubble(r) -> np.ndarray:
    f = math.exp(r.uniform(math.log(170), math.log(420)))
    dur = r.uniform(0.05, 0.09)
    n = n_of(dur)
    b = d.chirp(dur, f, f * r.uniform(1.3, 1.8)) * d.env_exp(n, dur / 3, 0.004)
    return d.fade(d.lowpass(b, 1400, 2), 0.002, dur * 0.4) * r.uniform(0.3, 1.0)


def _lid(r) -> np.ndarray:
    parts = []
    t = 0.0
    for k in range(int(r.integers(3, 7))):
        parts.append((fx.impact(r, 0.12, [r.uniform(1800, 2400), r.uniform(3600, 4400)], [1, 0.4], [0.03, 0.02], click=0.2), r.uniform(0.3, 1.0), t))
        t += r.uniform(0.04, 0.09)
    return fx.mix(*parts)


def cottage(rng, seconds=64.0):
    """A quiet cottage: a low hearth, a pot simmering, birds outside through the walls, the odd creak."""
    L = n_of(seconds)
    hearth = amb.fire_layer(L, rng, 0.4)
    room = bed(L, rng, 40, 420, -5, 0.05, 0.25)
    pot = scatter(L, rng, 7.0, _bubble, 0.15) + scatter(L, rng, 0.06, lambda r: _lid(r) * 0.3, 0.15)
    birds = scatter(L, rng, 0.14, lambda r: muffle(amb.bird_warble(r), 1700), 0.8)
    birds += scatter(L, rng, 0.06, lambda r: muffle(amb.bird_whistle(r), 1700), 0.8)
    creaks = scatter(L, rng, 0.03, lambda r: fx._hinge_creak(r, r.uniform(0.4, 0.8), 20, 45, ((260, 1), (580, 0.6))) * 0.5, 0.7)
    return tame(lvl(hearth, -29) + lvl(room, -38) + lvl(verb(pot, rng, 0.6, 0.25, L), -36) + lvl(verb(birds, rng, 0.5, 0.2, L), -39)
                + lvl(verb(creaks, rng, 0.6, 0.3, L), -46), 16.0)


# ------------------------------------------------------------------------------------------- goblin camp

def hen(rng) -> np.ndarray:
    """A hen: a run of soft clucks, sometimes ending in a 'bwaak'."""
    parts = []
    t = 0.0
    for k in range(int(rng.integers(3, 7))):
        dur = rng.uniform(0.05, 0.08)
        n = n_of(dur)
        f0 = rng.uniform(330, 420) * cr.curve(n, dur, [(0, 1.1), (1, 0.85)], 0)
        c = cr.articulate(cr.source(rng, f0, 0.04, 40, 0.0, 0, 0, 0.3), [(0, "o"), (dur, "u")], 1.6, 0.05, 6000, 250, [(1100, 0.5, 4)])
        parts.append((fx.norm(c) * d.env_points(n, [(0, 0), (0.008, 1), (dur, 0)]), rng.uniform(0.6, 1.0), t))
        t += rng.uniform(0.14, 0.24)
    if rng.uniform() < 0.35:
        dur = rng.uniform(0.35, 0.5)
        n = n_of(dur)
        f0 = rng.uniform(560, 680) * cr.curve(n, dur, [(0, 0.9), (0.3, 1.3), (1, 0.8)], 15)
        b = cr.harsh(cr.articulate(cr.source(rng, f0, 0.05, 50, 0.1, 0, 0, 0.3), [(0, "a"), (dur, "a")], 1.7, 0.05, 7000, 300), 1.6)
        parts.append((b * d.env_points(n, [(0, 0), (0.02, 1), (dur, 0)]), 0.8, t + 0.1))
    return fx.mix(*parts)


def _gob_line(r) -> np.ndarray:
    plan = cr._gob_plan(r, int(r.integers(4, 10)), 7, 0.0, (0.85, 1.25), phrase_break=r.uniform() < 0.5)
    return cr.speak(r, plan, r.uniform(300, 400), cr.GOB_SCALE, 0.05, r.uniform(35, 55), 0.25, 0.3, 0.1, 0.45, 1.2)


def goblin_camp(rng, seconds=64.0):
    """Goblins down a tunnel: muffled chatter and the odd cackle, a cook fire, a few hens, a pot knocked."""
    L = n_of(seconds)
    chatter = scatter(L, rng, 0.32, lambda r: muffle(_gob_line(r), r.uniform(1100, 1600)) * r.uniform(0.4, 1.0), 0.7)
    cackles = scatter(L, rng, 0.04, lambda r: muffle(cr.goblin_cackle(r, 0), 1400) * r.uniform(0.4, 0.8), 0.6)
    fire = amb.fire_layer(L, rng, 0.6)
    hens = scatter(L, rng, 0.1, lambda r: muffle(hen(r), 2500) * r.uniform(0.4, 0.9), 0.6)
    clank = scatter(L, rng, 0.05, lambda r: muffle(fx.impact(r, 0.5, [r.uniform(700, 900), r.uniform(1700, 2100), r.uniform(3000, 3600)],
                                                             [1, 0.6, 0.3], [0.15, 0.1, 0.05], click=0.3), 2200), 0.6)
    voices = verb(chatter + cackles, rng, 2.2, 0.55, L, predelay=0.03)
    return tame(lvl(voices, -31) + lvl(fire, -33) + lvl(verb(hens, rng, 1.5, 0.35, L), -39) + lvl(verb(clank, rng, 1.8, 0.4, L), -42), 18.0)


AMBIENCES = {
    "meadow_night": meadow_night, "meadow_hush": meadow_hush, "grass_rustle": grass_rustle,
    "fire_large": fire_large, "cottage": cottage, "goblin_camp": goblin_camp,
}
