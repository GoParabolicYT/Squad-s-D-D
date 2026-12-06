"""Lantern's foley: tavern brawls, fire, alarms, traps and bells, synthesized from physical models.

Same contract as lantern_sfx.py: `name(rng, v, **params) -> mono float array`, normalized afterwards by
build_audio.py. Breaking things are modal impacts (wood, glass, pewter) plus fracture noise and debris
that bounces with shrinking gaps; crowds are many short shouted voices from lantern_creatures' voice
model (no words); fire is band-limited turbulence with crackle grains; metal is modal (gongs, bells).
"""
from __future__ import annotations

import math

import numpy as np

import lantern_creatures as cr
import lantern_dsp as d
import lantern_instruments as ins
import lantern_sfx as fx
from lantern_dsp import SR, TAU, n_of, tvec

norm = fx.norm
mix = fx.mix


def tavern_room(x: np.ndarray, rng, wet: float = 0.18) -> np.ndarray:
    return fx.room(x, rng, 0.8, wet)


# ------------------------------------------------------------------------------------------------ breakage

def _wood_hit(rng, energy: float = 1.0, size: float = 1.0) -> np.ndarray:
    fr = [f / size for f in (150, 245, 390, 610, 900, 1350, 2000)]
    return fx.impact(rng, 0.45, fr, [1, 0.85, 0.65, 0.5, 0.35, 0.2, 0.12], [0.1, 0.08, 0.06, 0.045, 0.035, 0.025, 0.015],
                     click=0.5, click_lo=700, click_hi=7000, click_tau=0.0018, jitter=0.08) * energy


def _bounces(rng, make, start: float, count: int, gap: float, decay: float = 0.6) -> list:
    parts = []
    t = start
    e = 1.0
    for k in range(count):
        parts.append((make(rng, e), 1.0, t))
        t += gap * rng.uniform(0.7, 1.2)
        gap *= decay
        e *= rng.uniform(0.45, 0.7)
    return parts


def chair_smash(rng, v):
    """A chair broken over something: the crack of the frame, splintering, legs and pieces clattering down."""
    main = _wood_hit(rng, 1.0, rng.uniform(0.9, 1.1))
    th = fx.thump(rng, 0.35, 90, 50, 0.07, 600, 0.9)
    k = n_of(0.35)
    splinter = cr.crk(rng, 0.35, 5000, 900, 7000, env=d.env_exp(k, 0.08, 0.001), grain_tau=0.0012, amp_spread=2.4)
    cracks = [(fx.stick_slip(rng, 0.06, np.linspace(900, 300, n_of(0.06)), [(700, 1.0), (1500, 0.7), (2900, 0.4)], q=6, jitter=0.5),
               0.5, rng.uniform(0.0, 0.05)) for _ in range(3)]
    parts = [(main, 1.0, 0), (th, 0.8, 0), (norm(splinter), 0.55, 0.004)]
    parts += [(norm(c), g, t) for c, g, t in cracks]
    for piece in range(int(rng.integers(3, 6))):
        sz = rng.uniform(0.45, 0.8)
        parts += [(p * rng.uniform(0.25, 0.5), 1.0, t) for p, _g, t in
                  _bounces(rng, lambda r, e, sz=sz: _wood_hit(r, e, sz), rng.uniform(0.12, 0.45), int(rng.integers(2, 4)), rng.uniform(0.12, 0.2))]
    return fx._finish(tavern_room(mix(*parts), rng), 0.15)


def _glass_ting(rng, energy: float = 1.0, f=None) -> np.ndarray:
    f = f or math.exp(rng.uniform(math.log(2600), math.log(7500)))
    return fx.impact(rng, 0.25, [f, f * 1.62, f * 2.43], [1, 0.5, 0.25], [0.05, 0.03, 0.02], click=0.35, click_lo=3000,
                     click_hi=14000, click_tau=0.0008, jitter=0.03) * energy


def bottle_break(rng, v):
    """A bottle smashing: the hit, the shatter, shards tinkling down, a splash of what was in it."""
    f = rng.uniform(1300, 1800)
    hit = fx.impact(rng, 0.4, [f, f * 2.32, f * 3.9, f * 5.6], [1, 0.7, 0.45, 0.3], [0.06, 0.04, 0.03, 0.02], click=0.9,
                    click_lo=2000, click_hi=15000, click_tau=0.0012)
    k = n_of(0.5)
    shatter = cr.crk(rng, 0.5, 9000, 2500, 15000, env=d.env_exp(k, 0.06, 0.0005), grain_tau=0.0006, amp_spread=2.5)
    parts = [(hit, 0.8, 0), (norm(shatter), 0.7, 0.002)]
    for _ in range(int(rng.integers(14, 24))):
        t = 0.02 + rng.exponential(0.18)
        parts.append((_glass_ting(rng, rng.uniform(0.15, 0.6) * math.exp(-t / 0.5)), 1.0, t))
    for _ in range(int(rng.integers(3, 6))):
        start = rng.uniform(0.25, 0.6)
        parts += [(p * 0.25, 1.0, t) for p, _g, t in _bounces(rng, lambda r, e: _glass_ting(r, e), start, int(rng.integers(2, 4)), rng.uniform(0.06, 0.1))]
    m = n_of(0.35)
    splash = d.band(rng.standard_normal(m), 300, 5000, 2) * d.env_points(m, [(0, 0), (0.01, 1), (0.35, 0)])
    parts.append((splash / (np.std(splash) + 1e-9), 0.05, 0.01))
    return fx._finish(tavern_room(mix(*parts), rng, 0.15), 0.12)


def _pewter(rng, energy: float = 1.0) -> np.ndarray:
    f = rng.uniform(780, 980)
    return fx.impact(rng, 0.7, [f, f * 2.38, f * 4.05, f * 5.9, f * 8.1], [1, 0.75, 0.5, 0.3, 0.15],
                     [0.22, 0.14, 0.09, 0.06, 0.04], click=0.45, click_lo=1500, click_hi=10000, click_tau=0.001, jitter=0.04) * energy


def _wood_mug(rng, energy: float = 1.0) -> np.ndarray:
    return fx.impact(rng, 0.3, [420, 760, 1250, 2100], [1, 0.7, 0.45, 0.25], [0.04, 0.03, 0.02, 0.012], click=0.5,
                     click_lo=900, click_hi=7000, click_tau=0.0012) * energy


def mug_clank(rng, v):
    """Tankards knocked together for a toast, ale slopping: pewter, wood, then two of each."""
    make = [_pewter, _wood_mug, _pewter][v % 3]
    gap = rng.uniform(0.003, 0.012)
    parts = [(make(rng, 1.0), 1.0, 0), (make(rng, rng.uniform(0.6, 0.9)), 1.0, gap)]
    if v == 2:
        parts.append((_wood_mug(rng, 0.7), 1.0, rng.uniform(0.02, 0.05)))
    k = n_of(0.45)
    slosh = d.stft_filter(rng.standard_normal(k), lambda tt, ff: d.bp(ff[None, :], (350 + 500 * np.sin(np.clip(tt / 0.45, 0, 1) * math.pi))[:, None], 2.5),
                          nfft=512, hop=64) * d.env_points(k, [(0, 0), (0.04, 1), (0.45, 0)])
    parts.append((norm(slosh), 0.18, 0.02))
    return fx._finish(tavern_room(mix(*parts), rng, 0.14), 0.12)


# ---------------------------------------------------------------------------------------------- crowds

def _shout(rng, f0: float, dur: float, vowels, contour, drive: float = 1.6, breath: float = 0.35, scale: float = 1.0) -> np.ndarray:
    n = n_of(dur)
    f = f0 * cr.curve(n, dur, contour, 12)
    src = cr.source(rng, f, 0.03, 30, 0.1, rng.uniform(25, 40), 0.15, breath)
    seq = [(dur * i / max(1, len(vowels) - 1), vw) for i, vw in enumerate(vowels)]
    voc = cr.articulate(src, seq, scale, 0.03, 6000, 110)
    env = d.env_points(n, [(0, 0), (min(0.06, dur * 0.2), 1.0), (dur * 0.7, 0.8), (dur, 0)])
    return cr.harsh(voc, drive) * env


def _voice_scale(rng) -> tuple[float, float]:
    """A random adult: (f0, formant scale); about a third are higher voices."""
    if rng.uniform() < 0.33:
        return rng.uniform(190, 260), rng.uniform(1.12, 1.2)
    return rng.uniform(100, 150), rng.uniform(0.95, 1.05)


def _claps(rng, dur: float, rate: float, start: float = 0.0) -> np.ndarray:
    n = n_of(dur)
    out = np.zeros(n)
    t = start
    while t < dur:
        k = n_of(0.03)
        c = d.band(rng.standard_normal(k), 700, 6000, 2) * d.env_exp(k, 0.005, 0.0004)
        d.place(out, c * rng.uniform(0.3, 1.0), n_of(t))
        t += rng.exponential(1 / rate)
    return out


def crowd_cheer(rng, v):
    """A tavern crowd cheering: a ragged "hey!" that swells, table thumps and claps, a whistle."""
    dur = rng.uniform(2.4, 3.0)
    parts = []
    for _ in range(18):
        f0, sc = _voice_scale(rng)
        du = rng.uniform(0.6, 1.6)
        vw = [str(rng.choice(["e", "a"])), "a", str(rng.choice(["a", "o", "e"]))]
        sh = _shout(rng, f0, du, vw, [(0, 0.8), (0.12, 1.35), (0.6, 1.2), (1, 0.9)], 1.6, 0.35, sc)
        parts.append((sh, rng.uniform(0.3, 0.8), rng.uniform(0.0, 0.35) + (rng.uniform(0.6, 1.2) if rng.uniform() < 0.35 else 0)))
    for _ in range(int(rng.integers(4, 8))):
        parts.append((fx.thump(rng, 0.2, 110, 70, 0.04, 800, 0.8), rng.uniform(0.15, 0.3), rng.uniform(0.05, dur - 0.5)))
    parts.append((_claps(rng, dur * 0.8, 14, 0.2), 0.35, 0.0))
    if v == 1:
        k = n_of(0.5)
        wh = d.sine(rng.uniform(2200, 2600) * cr.curve(k, 0.5, [(0, 0.8), (0.3, 1.1), (1, 1.15)], 20), k) * d.env_points(k, [(0, 0), (0.05, 1), (0.45, 0.8), (0.5, 0)])
        parts.append((wh, 0.25, rng.uniform(0.3, 0.6)))
    x = mix(*parts)
    x = d.fade(x[:n_of(dur + 0.4)], 0, 0.6)
    return fx._finish(tavern_room(x, rng, 0.25), 0.3)


def crowd_jeer(rng, v):
    """A crowd jeering: a long "booo", a few mocking "ooh"s and a sharp two-finger whistle."""
    dur = rng.uniform(2.6, 3.2)
    parts = []
    for _ in range(14):
        f0, sc = _voice_scale(rng)
        du = rng.uniform(1.2, 2.4)
        parts.append((_shout(rng, f0 * 0.95, du, ["u", "u", "o"], [(0, 1.05), (0.2, 1.0), (1, 0.78)], 1.2, 0.3, sc),
                      rng.uniform(0.3, 0.7), rng.uniform(0.0, 0.5)))
    for _ in range(4):
        f0, sc = _voice_scale(rng)
        parts.append((_shout(rng, f0 * 1.3, rng.uniform(0.45, 0.7), ["o", "o", "u"], [(0, 1.3), (0.4, 1.0), (1, 1.15)], 1.3, 0.3, sc),
                      rng.uniform(0.3, 0.6), rng.uniform(0.6, 1.8)))
    for _ in range(int(rng.integers(1, 3))):
        k = n_of(0.35)
        wh = d.sine(rng.uniform(2500, 3100) * cr.curve(k, 0.35, [(0, 1.0), (0.5, 1.12), (1, 0.85)], 25), k)
        wh *= d.env_points(k, [(0, 0), (0.02, 1), (0.3, 0.8), (0.35, 0)])
        parts.append((wh, 0.18, rng.uniform(0.4, 1.6)))
    x = mix(*parts)
    x = d.fade(x[:n_of(dur + 0.4)], 0, 0.7)
    return fx._finish(tavern_room(x, rng, 0.22), 0.3)


def crowd_panic(rng, v):
    """Alarm in a crowd: frightened shouts overlapping, a scream, people running on boards."""
    dur = rng.uniform(3.2, 3.8)
    parts = []
    for _ in range(16):
        f0, sc = _voice_scale(rng)
        du = rng.uniform(0.3, 0.8)
        vw = [str(rng.choice(["e", "a", "o"])), str(rng.choice(["a", "e"]))]
        parts.append((_shout(rng, f0 * rng.uniform(1.25, 1.6), du, vw, [(0, 1.0), (0.2, 1.25), (1, 0.85)], 2.0, 0.4, sc),
                      rng.uniform(0.3, 0.75), rng.uniform(0.0, dur - 0.6)))
    for _ in range(int(rng.integers(1, 3))):
        parts.append((_shout(rng, rng.uniform(520, 720), rng.uniform(0.8, 1.2), ["a", "i", "a"], [(0, 0.8), (0.1, 1.1), (0.7, 1.0), (1, 0.75)], 2.4, 0.45, 1.2),
                      rng.uniform(0.35, 0.55), rng.uniform(0.2, 1.4)))
    t = 0.1
    while t < dur - 0.3:
        parts.append((fx.footstep(rng, 0, "wood"), rng.uniform(0.15, 0.35), t))
        t += rng.uniform(0.1, 0.22)
    x = mix(*parts)
    x = d.fade(x[:n_of(dur + 0.3)], 0.15, 0.7)
    return fx._finish(tavern_room(x, rng, 0.2), 0.3)


# ------------------------------------------------------------------------------------------------- fire

def fire_ignite(rng, v):
    """Fire catching: a soft "whoomph" of flame taking the air, then crackle and a settling roar."""
    dur = rng.uniform(2.3, 2.8)
    n = n_of(dur)
    t = tvec(n)
    nz = d.pink(n, rng)
    fc = 180 + 2400 * (1 - np.exp(-t / 0.12)) * np.exp(-np.maximum(t - 0.25, 0) / 0.6)
    whoomph = d.stft_filter(nz, lambda tt, ff: d.lp(ff[None, :], np.interp(tt, t[::256], fc[::256])[:, None], 2), nfft=1024, hop=256)
    wenv = d.env_points(n, [(0, 0), (0.06, 0.4), (0.18, 1.0), (0.5, 0.55), (dur, 0.3)])
    body = fx.thump(rng, 0.6, 60, 35, 0.18, 300, 0.4)
    k = n_of(dur)
    crk_env = np.clip((t - 0.12) / 0.5, 0, 1) * (0.7 + 0.3 * np.exp(-np.maximum(t - 0.4, 0) / 0.8))
    crackle = cr.crk(rng, dur, 60, 1200, 11000, env=crk_env, grain_tau=0.0015, amp_spread=2.0)
    snaps = mix(*[(fx.impact(rng, 0.1, [rng.uniform(1400, 2600), rng.uniform(3000, 5000)], [1, 0.5], [0.01, 0.006], click=0.6),
                   rng.uniform(0.2, 0.6), rng.uniform(0.2, dur - 0.2)) for _ in range(int(rng.integers(4, 8)))])
    hiss = d.band(rng.standard_normal(k), 2500, 9000, 2) * crk_env
    x = mix((norm(whoomph) * wenv, 1.0, 0), (body, 0.6, 0.02), (norm(crackle), 0.22, 0), (snaps, 0.22, 0),
            (hiss / (np.std(hiss) + 1e-9), 0.015, 0))
    x = d.fade(x[:n], 0.01, 0.8)
    return fx._finish(x, 0.4)


def fire_extinguish(rng, v):
    """Water on fire: the splash, a fierce steam hiss that dies away, sputters and pops."""
    dur = rng.uniform(2.4, 3.0)
    n = n_of(dur)
    t = tvec(n)
    k = n_of(0.4)
    splash = d.stft_filter(rng.standard_normal(k), lambda tt, ff: d.bp(ff[None, :], (500 + 1500 * np.exp(-tt / 0.1))[:, None], 1.2), nfft=512, hop=64)
    splash *= d.env_points(k, [(0, 0), (0.01, 1), (0.12, 0.5), (0.4, 0)])
    hiss_env = d.env_points(n, [(0, 0), (0.06, 0.3), (0.15, 1.0), (0.6, 0.6), (dur, 0)]) * (0.75 + 0.25 * np.abs(d.smooth_noise(n, rng, 12)))
    hiss = d.stft_filter(rng.standard_normal(n), lambda tt, ff: d.hp(ff[None, :], (1500 + 1200 * np.clip(tt / dur, 0, 1))[:, None], 2) * d.lp(ff[None, :], 7000, 2),
                         nfft=1024, hop=256) * hiss_env
    sputter_env = np.clip(1 - t / dur, 0, 1) ** 1.5
    sput = cr.crk(rng, dur, 45, 800, 6000, env=sputter_env, grain_tau=0.002)
    bubbles = cr._gurgle(rng, dur * 0.6, 300, 1100, 14)
    x = mix((norm(splash), 0.8, 0), (norm(hiss), 0.55, 0.03), (norm(sput), 0.25, 0.05), (norm(bubbles), 0.15, 0.1))
    return fx._finish(x, 0.3)


# ------------------------------------------------------------------------------------------------ alarms

def gong(rng, v):
    """An alarm gong beaten again and again (the second take frantic), a little out of true."""
    f = rng.uniform(170, 210) * (1.0 if v == 0 else 1.08)
    strikes = int(rng.integers(5, 7)) if v == 0 else int(rng.integers(8, 11))
    gap = rng.uniform(0.42, 0.5) if v == 0 else rng.uniform(0.24, 0.3)
    parts = []
    for k in range(strikes):
        g = ins.gong(f * rng.uniform(0.995, 1.005), 3.2, rng.uniform(0.75, 1.0), rng)
        rattle = fx.impact(rng, 0.25, [rng.uniform(2500, 3500), rng.uniform(4200, 5200)], [1, 0.6], [0.04, 0.03], click=0.4) * 0.1
        parts += [(g, 1.0, k * gap * rng.uniform(0.95, 1.05)), (rattle, 1.0, k * gap)]
    return fx._finish(fx.room(mix(*parts), rng, 1.4, 0.2), 0.8)


def war_horn(rng, v):
    """A crude war horn blown hard: a scooped, rough blast (two blasts in the second take), echoing off hills."""
    def blast(dur: float, f0: float) -> np.ndarray:
        n = n_of(dur)
        f = f0 * cr.curve(n, dur, [(0, 0.86), (0.08, 1.0), (0.85, 0.99), (1, 0.9)], 15) * (1 + 0.004 * d.smooth_noise(n, rng, 6))
        src = cr.source(rng, f, 0.008, 20, 0.0, rng.uniform(18, 26), 0.12, 0.12, 0.35)
        horn_body = cr.articulate(src, [(0, "o"), (dur * 0.2, "a"), (dur, "o")], 0.9, 0.05, 4500, 70, [(600, 0.6, 3), (1200, 0.4, 4)])
        horn_body = cr.harsh(horn_body, 1.4)
        env = d.env_points(n, [(0, 0), (0.12, 0.85), (0.3, 1.0), (dur * 0.85, 0.9), (dur, 0)])
        return horn_body * env
    f0 = rng.uniform(115, 140)
    if v == 1:
        x = mix((blast(rng.uniform(0.5, 0.7), f0), 0.9, 0), (blast(rng.uniform(1.8, 2.2), f0), 1.0, rng.uniform(0.85, 1.0)))
    else:
        x = blast(rng.uniform(2.0, 2.5), f0)
    return fx._finish(cr.outdoors(x, rng, 2.6, 0.45), 0.6)


def bell_toll(rng, v):
    """One deep bell toll ringing out across the rooftops."""
    f = rng.uniform(176, 196)  # the strike note; the bell's hum sounds an octave below
    bell = d.bell(f, 9.0, rng, kind="church", bright=0.9, decay=3.4)
    strike = fx.impact(rng, 0.2, [f * 6.1, f * 9.2], [1, 0.6], [0.02, 0.015], click=0.5, click_lo=1000, click_hi=6000) * 0.3
    x = mix((bell, 1.0, 0), (strike, 1.0, 0))
    return fx._finish(cr.outdoors(x, rng, 3.0, 0.35), 1.5)


# -------------------------------------------------------------------------------------------------- traps

def pit_collapse(rng, v):
    """A covered pit giving way: sticks cracking, the cover tearing through, earth pouring, a thud below."""
    parts = []
    for k in range(int(rng.integers(4, 7))):
        c = fx.impact(rng, 0.2, [rng.uniform(600, 900), rng.uniform(1400, 2000), rng.uniform(2800, 3800)], [1, 0.6, 0.3],
                      [0.03, 0.02, 0.012], click=0.7, click_lo=1000, click_hi=8000)
        parts.append((c, rng.uniform(0.4, 0.9), k * rng.uniform(0.04, 0.08)))
    k = n_of(0.5)
    tear = cr.crk(rng, 0.5, 2500, 500, 6000, env=d.env_points(k, [(0, 0), (0.05, 1), (0.5, 0)]), grain_tau=0.002, amp_spread=2.0)
    parts.append((norm(tear), 0.55, 0.15))
    m = n_of(1.6)
    earth = d.lowpass(d.brown(m, rng), 700, 2) * d.env_points(m, [(0, 0), (0.15, 1), (0.7, 0.6), (1.6, 0)])
    debris = cr.crk(rng, 1.6, 400, 300, 3500, env=d.env_points(m, [(0, 0), (0.1, 1), (1.6, 0)]), grain_tau=0.004)
    parts += [(norm(earth), 0.6, 0.25), (norm(debris), 0.4, 0.25)]
    parts.append((fx.thump(rng, 0.6, 70, 38, 0.15, 400, 1.0), 0.9, rng.uniform(0.55, 0.7)))
    parts.append((fx.body_fall(rng, 0), 0.35, rng.uniform(0.6, 0.75)))
    return fx._finish(fx.room(mix(*parts), rng, 0.5, 0.15), 0.3)


def snare_snap(rng, v):
    """A snare springing: a trigger click, the bent sapling whipping up, the rope snapping tight, leaves."""
    trig = fx.impact(rng, 0.08, [1800, 3400], [1, 0.5], [0.008, 0.005], click=0.8)
    whip = fx.whoosh(rng, 0.3, 700, rng.uniform(2600, 3400), 900, 0.12, q=2.2, rise_pow=1.5)
    k = n_of(0.08)
    rope = fx.stick_slip(rng, 0.08, np.linspace(1800, 600, k), [(1300, 1.0), (2700, 0.6), (4200, 0.3)], q=8, jitter=0.2)
    tight = fx.impact(rng, 0.35, [220, 410, 690], [1, 0.6, 0.3], [0.05, 0.04, 0.03], click=0.5, click_lo=500, click_hi=4000)
    m = n_of(0.6)
    leaves = cr.crk(rng, 0.6, 1800, 1500, 9000, env=d.env_points(m, [(0, 0), (0.03, 1), (0.6, 0)]), grain_tau=0.0009)
    x = mix((trig, 0.5, 0), (norm(whip), 0.7, 0.02), (norm(rope), 0.45, 0.13), (tight, 0.8, 0.15), (norm(leaves), 0.3, 0.12))
    return fx._finish(fx.room(x, rng, 0.4, 0.08), 0.15)


FOLEY = {
    "chair_smash": chair_smash, "bottle_break": bottle_break, "mug_clank": mug_clank,
    "crowd_cheer": crowd_cheer, "crowd_jeer": crowd_jeer, "crowd_panic": crowd_panic,
    "fire_ignite": fire_ignite, "fire_extinguish": fire_extinguish,
    "gong": gong, "war_horn": war_horn, "bell_toll": bell_toll,
    "pit_collapse": pit_collapse, "snare_snap": snare_snap,
}
