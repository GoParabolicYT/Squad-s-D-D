"""Lantern's creature voices: undead, beasts, goblins and spirits, synthesized from a small voice model.

Every recipe is `name(rng, v, **params) -> mono float array`, like lantern_sfx.py (build_audio.py
normalizes loudness afterwards). The voice model is a glottal source (band-limited saw and pulse with
jitter, roughness, period doubling and breath) through formant resonances that move over time (an STFT
filter), plus consonant noises. Sizes come from the vocal tract: formants scale up for small throats
(goblins, yelps) and down for big ones (boars, big cats). Wolf howls are near-pure tones that glide, as
real howls are; ghouls are human throats pushed past breaking (distortion, biphonation, vocal fry).
"""
from __future__ import annotations

import math

import numpy as np

import lantern_dsp as d
import lantern_sfx as fx
from lantern_dsp import SR, TAU, n_of, tvec

norm = fx.norm
mix = fx.mix


# ------------------------------------------------------------------------------------------- voice model

def source(rng, f0: np.ndarray, jitter: float = 0.02, jrate: float = 30.0, sub: float = 0.0, rough: float = 0.0,
           rough_depth: float = 0.0, breath: float = 0.1, pulse_w: float = 0.25) -> np.ndarray:
    """Glottal-ish source for a pitch curve f0 (Hz per sample): unit-level voice plus breath noise."""
    n = len(f0)
    f = np.maximum(f0 * (1 + jitter * d.smooth_noise(n, rng, jrate)), 18.0)
    src = 0.6 * d.saw(f, phase0=rng.uniform()) + 0.4 * d.pulse(f, pulse_w, phase0=rng.uniform())
    if sub > 0:  # period doubling: the rasp of a strained or broken voice
        src = src + sub * d.saw(f * 0.5, phase0=rng.uniform())
    if rough > 0 and rough_depth > 0:
        t = tvec(n)
        src = src * (1 - rough_depth * (0.5 + 0.5 * np.sin(TAU * rough * t + 2 * d.smooth_noise(n, rng, 10))))
    src = src / (np.std(src) + 1e-9)
    if breath > 0:
        src = src + breath * rng.standard_normal(n)
    return src


def _tables(seq, scale: float):
    ts = [float(s[0]) for s in seq]
    tabs = [d.VOWELS[s[1]] if isinstance(s[1], str) else s[1] for s in seq]
    out = []
    for k in range(4):
        out.append((ts, [tab[k][0] * scale for tab in tabs], [tab[k][1] for tab in tabs], tabs[0][k][2]))
    return out


def articulate(x: np.ndarray, seq, scale: float = 1.0, floor: float = 0.02, lp_hz: float | None = None,
               hp_hz: float | None = None, extra=(), nfft: int = 1024, hop: int = 256) -> np.ndarray:
    """Formants that move: seq = [(seconds, vowel or 4-formant table), ...], interpolated over time and
    scaled by `scale` (vocal-tract size). extra = fixed resonances [(fc, gain, q)] (nasal, teeth, body)."""
    tracks = _tables(seq, scale)

    def g(tt, ff):
        G = np.full((len(tt), len(ff)), floor)
        fr = ff[None, :]
        for ts, fs, gs, q in tracks:
            fc = np.interp(tt, ts, fs)[:, None]
            gg = np.interp(tt, ts, gs)[:, None]
            G += gg * d.bp(fr, fc, q) ** 2
        for fc, gain, q in extra:
            G += gain * d.bp(fr, fc, q) ** 2
        if lp_hz:
            G *= d.lp(ff, lp_hz, 2)[None, :]
        if hp_hz:
            G *= d.hp(ff, hp_hz, 2)[None, :]
        return G
    return d.stft_filter(x, g, nfft=nfft, hop=hop)


def curve(n: int, dur: float, pts, smooth_hz: float = 12.0) -> np.ndarray:
    """A smooth contour from (fraction of dur, value) points."""
    u = tvec(n) / dur
    y = np.interp(u, [p[0] for p in pts], [p[1] for p in pts])
    if smooth_hz > 0 and n > 64:
        pad = n_of(0.05)
        yp = np.concatenate([np.full(pad, y[0]), y, np.full(pad, y[-1])])
        yp = d.spectral(yp - yp.mean(), lambda f: d.lp(f, smooth_hz, 2), pad=pad) + yp.mean()
        y = yp[pad:pad + n]
    return y


def crk(*args, **kw) -> np.ndarray:
    """fx.crackle, eased in and out: its zero-phase band filter can leave the first sample off zero, which
    clicks when the crackle is dropped into a quiet moment."""
    return d.fade(fx.crackle(*args, **kw), 0.002, 0.01)


def harsh(x: np.ndarray, drive: float = 2.5) -> np.ndarray:
    return np.tanh(drive * norm(x)) / math.tanh(drive)


def outdoors(x: np.ndarray, rng, rt: float = 1.8, wet: float = 0.3) -> np.ndarray:
    """An open-air tail: sparse early reflections, a long thin decay."""
    ir = d.make_ir(np.random.default_rng(int(rng.integers(1 << 30))), rt60=rt, length=rt * 1.1, predelay=0.03,
                   early=4, early_gain=0.35, hf_damp=0.75, highcut=7000)
    y = d.convolve(x, ir)
    return d.pad_to(x, len(y)) + d.mono(y) * wet


def consonant(rng, kind: str, scale: float = 1.0) -> np.ndarray:
    """Short unvoiced noises for gibberish speech: h, k, t, s, sh, ch, f."""
    if kind == "h":
        k = n_of(0.05)
        return d.band(rng.standard_normal(k), 500 * scale, 6000, 1) * d.env_points(k, [(0, 0), (0.02, 1), (0.05, 0.3)]) * 0.35
    if kind in ("k", "t", "p"):
        k = n_of(0.035)
        lo, hi = {"k": (1200, 4000), "t": (3000, 8000), "p": (300, 2500)}[kind]
        burst = d.band(rng.standard_normal(k), lo * scale ** 0.5, hi, 2) * d.env_exp(k, 0.006, 0.0005)
        return burst * 0.9
    if kind in ("s", "sh", "f", "ch"):
        k = n_of(rng.uniform(0.05, 0.09))
        lo, hi = {"s": (4500, 10000), "sh": (2200, 6000), "f": (1500, 8000), "ch": (2500, 7000)}[kind]
        fr = d.band(rng.standard_normal(k), lo, hi, 3) * d.env_points(k, [(0, 0), (k / SR * 0.3, 1), (k / SR, 0)])
        if kind == "ch":
            fr[:n_of(0.008)] += d.band(rng.standard_normal(n_of(0.008)), 2000, 6000, 2) * 2
        return fr * 0.45
    return np.zeros(1)


def speak(rng, plan, f0: float, scale: float, jitter: float = 0.04, rough: float = 0.0, rough_depth: float = 0.0,
          breath: float = 0.25, sub: float = 0.0, nasal: float = 0.0, drive: float = 0.0, lp_hz: float = 8000) -> np.ndarray:
    """Gibberish (no words): plan = [(start_s, dur_s, vowel, consonant_before, pitch_mult, amp), ...]."""
    total = max(p[0] + p[1] for p in plan) + 0.15
    n = n_of(total)
    t = tvec(n)
    # pitch: each syllable's target, smoothed across the phrase
    pts_t = [0.0]
    pts_f = [plan[0][4]]
    for st, du, *_rest in plan:
        pm = _rest[2]
        pts_t += [st + 0.01, st + du * 0.9]
        pts_f += [pm, pm * 0.95]
    pts_t.append(total)
    pts_f.append(plan[-1][4] * 0.9)
    order = np.argsort(pts_t)
    contour = np.interp(t, np.array(pts_t)[order], np.array(pts_f)[order])
    contour = d.spectral(contour - contour.mean(), lambda f: d.lp(f, 18, 2), pad=n_of(0.1)) + contour.mean()
    src = source(rng, f0 * contour, jitter, 35, sub, rough, rough_depth, breath)
    seq = [(0.0, plan[0][2])] + [(st + du * 0.5, vw) for st, du, vw, *_ in plan] + [(total, plan[-1][2])]
    extra = [(250 * scale, nasal, 4), (2300 * scale, nasal * 0.5, 6)] if nasal > 0 else ()
    voiced = articulate(src, seq, scale, 0.02, lp_hz, 120, extra)
    env = np.zeros(n)
    for st, du, vw, cons, pm, amp in plan:
        k = n_of(du)
        a = min(n_of(0.015), k // 3)
        e = np.ones(k)
        e[:a] = np.linspace(0, 1, a)
        r = min(n_of(0.04), k // 2)
        e[-r:] *= np.linspace(1, 0, r)
        d.place(env, e * amp, n_of(st))
    out = voiced * np.clip(env, 0, 1.2)
    if drive > 0:
        out = harsh(out, drive) * (np.abs(env) > 1e-4)
    out = norm(out)
    for st, du, vw, cons, pm, amp in plan:
        if cons:
            c = consonant(rng, cons, scale)
            if cons == "h":
                c = articulate(np.pad(c, (0, 64)), [(0, vw), (1, vw)], scale, 0.1, lp_hz)[:len(c)] * 3
            d.place(out, c * amp, max(0, n_of(st) - len(c) + n_of(0.012)))
    return out


# ------------------------------------------------------------------------------------------------ ghouls

def ghoul_hiss(rng, v):
    """Idle: a long throaty hiss over a rattling vocal fry, with a wet click of the tongue."""
    dur = rng.uniform(1.4, 2.1)
    n = n_of(dur)
    hiss = articulate(rng.standard_normal(n), [(0, "a"), (dur * 0.45, "e"), (dur, "i")], 1.05, 0.06, 9000, 700,
                      [(3100, 0.9, 3), (5200, 0.45, 3)])
    f0 = rng.uniform(34, 50) * curve(n, dur, [(0, 0.9), (0.3, 1.15), (1, 0.85)])
    fry = source(rng, f0, 0.3, 18, 0.6, 0, 0, 0.35)
    fry = articulate(fry, [(0, "a"), (dur, "o")], 0.95, 0.03, 3500, 60)
    env = d.env_points(n, [(0, 0), (0.15, 0.75), (0.35, 1.0), (dur * 0.7, 0.8), (dur, 0)])
    rattle = env * (0.55 + 0.45 * np.abs(d.smooth_noise(n, rng, 9)))
    x = norm(hiss) * env + norm(fry) * rattle * 0.6
    for _ in range(int(rng.integers(1, 3))):
        k = n_of(0.014)
        c = d.band(rng.standard_normal(k), 1400, 6500, 2) * d.env_exp(k, 0.0025, 0.0004)
        d.place(x, norm(c) * 0.45, n_of(rng.uniform(0.1, dur * 0.6)))
    return fx._finish(fx.room(x, rng, 0.45, 0.12), 0.12)


def ghoul_screech(rng, v):
    """Attack: a harsh, split-voiced screech (two pitches at once), distorted, rising then breaking."""
    dur = rng.uniform(0.95, 1.4)
    n = n_of(dur)
    base = rng.uniform(430, 580)
    f0 = base * curve(n, dur, [(0, 0.62), (0.1, 1.12), (0.4, 1.04), (0.8, 0.86), (1, 0.6)], 20)
    a = source(rng, f0, 0.06, 45, 0.45, rng.uniform(55, 75), 0.45, 0.45)
    b = source(rng, f0 * rng.uniform(1.07, 1.12), 0.08, 55, 0.2, 0, 0, 0.2)  # the second, wrong pitch
    voc = articulate(a + 0.55 * b, [(0, "e"), (dur * 0.2, "a"), (dur * 0.75, "a"), (dur, "o")], 1.15, 0.03, 9500, 260,
                     [(3000, 0.5, 4)])
    voc = harsh(voc, 3.0)
    env = d.env_points(n, [(0, 0), (0.035, 1.0), (dur * 0.55, 0.85), (dur * 0.85, 0.5), (dur, 0)])
    k = n_of(0.12)
    onset = articulate(rng.standard_normal(k), [(0, "a"), (0.12, "a")], 1.1, 0.05, 9000, 900) * d.env_exp(k, 0.03, 0.002)
    x = mix((voc * env, 1.0, 0.03), (norm(onset), 0.6, 0.0))
    return fx._finish(fx.room(x, rng, 0.7, 0.16), 0.15)


def ghoul_hurt(rng, v):
    """A pained, gritty snarl-yelp."""
    dur = rng.uniform(0.42, 0.62)
    n = n_of(dur)
    f0 = rng.uniform(300, 380) * curve(n, dur, [(0, 1.0), (0.15, 1.12), (0.5, 0.75), (1, 0.5)], 25)
    src = source(rng, f0, 0.1, 50, 0.5, rng.uniform(45, 60), 0.5, 0.5)
    voc = harsh(articulate(src, [(0, "a"), (dur * 0.4, "a"), (dur, "u")], 1.05, 0.03, 8000, 200), 2.2)
    env = d.env_points(n, [(0, 0), (0.02, 1.0), (dur * 0.35, 0.8), (dur, 0)])
    return fx._finish(fx.room(voc * env, rng, 0.5, 0.14), 0.08)


def _gurgle(rng, dur: float, lo: float = 160, hi: float = 520, rate: float = 18) -> np.ndarray:
    n = n_of(dur)
    out = np.zeros(n + n_of(0.08))  # room for the last bubble to ring out (a cut-off bubble clicks)
    tpos = 0.0
    while True:
        tpos += rng.exponential(1 / rate)
        if tpos >= dur:
            break
        f = math.exp(rng.uniform(math.log(lo), math.log(hi)))
        b = fx.chirp_tone(rng.uniform(0.03, 0.07), f, f * rng.uniform(1.3, 1.9), 0.02, 0.003)
        d.place(out, b * rng.uniform(0.3, 1.0), n_of(tpos))
    return out


def ghoul_death(rng, v):
    """A falling, breaking wail into a death rattle and a wet gurgle."""
    wail = rng.uniform(1.0, 1.4)
    rattle = rng.uniform(0.6, 0.85)
    dur = wail + rattle
    n = n_of(wail)
    f0 = rng.uniform(300, 360) * curve(n, wail, [(0, 1.0), (0.12, 1.08), (0.6, 0.55), (1, 0.28)], 10)
    jit = 0.04 + 0.25 * np.linspace(0, 1, n) ** 2
    src = source(rng, f0 * (1 + jit * d.smooth_noise(n, rng, 40)), 0.02, 30, 0.5, rng.uniform(30, 45), 0.4, 0.4)
    voc = harsh(articulate(src, [(0, "a"), (wail * 0.5, "o"), (wail, "u")], 1.0, 0.03, 7000, 90), 1.8)
    env = d.env_points(n, [(0, 0), (0.05, 1.0), (wail * 0.6, 0.7), (wail, 0.25)])
    k = n_of(rattle + 0.2)
    am = (0.5 + 0.5 * np.sin(TAU * rng.uniform(8, 11) * tvec(k))) ** 2
    breath = articulate(rng.standard_normal(k), [(0, "o"), (rattle, "u")], 0.95, 0.05, 4000, 120) * am
    breath *= d.env_points(k, [(0, 0.0), (0.06, 1.0), (rattle * 0.7, 0.6), (rattle + 0.2, 0)])
    gur = _gurgle(rng, rattle, 150, 480, 16)
    x = mix((voc * env, 1.0, 0), (norm(breath), 0.35, wail - 0.08), (norm(gur), 0.25, wail))
    return fx._finish(fx.room(x, rng, 0.55, 0.13), 0.15)


def ghoul_feed(rng, v):
    """Wet gnawing and tearing: chewing cycles of squelch and crunch, sinew ripping, a low pleased growl."""
    dur = rng.uniform(2.8, 3.4)
    n = n_of(dur)
    out = np.zeros(n + n_of(0.6))
    tpos = rng.uniform(0.02, 0.1)
    cycle = 0
    while tpos < dur - 0.25:
        k = n_of(rng.uniform(0.08, 0.13))
        squelch = d.stft_filter(rng.standard_normal(k), lambda tt, ff: d.bp(ff[None, :], (300 + 700 * np.clip(tt / (k / SR), 0, 1))[:, None], 3.0),
                                nfft=512, hop=64) * d.env_points(k, [(0, 0), (0.01, 1), (k / SR, 0)])
        d.place(out, norm(squelch) * rng.uniform(0.5, 0.9), n_of(tpos))
        crunch = crk(rng, 0.07, rng.uniform(1500, 3000), 700, 4500, env=d.env_exp(n_of(0.07), 0.02))
        bone = fx.impact(rng, 0.08, [rng.uniform(1100, 1700), rng.uniform(2300, 3200)], [1, 0.5], [0.012, 0.007], click=0.4)
        if rng.uniform() < 0.7:
            d.place(out, norm(crunch) * rng.uniform(0.3, 0.6) + 0, n_of(tpos + 0.05))
            d.place(out, norm(bone) * rng.uniform(0.15, 0.35), n_of(tpos + 0.055))
        if cycle % 3 == 2:
            td = rng.uniform(0.2, 0.34)
            m = n_of(td)
            rate = np.linspace(rng.uniform(500, 700), rng.uniform(140, 220), m)
            tear = fx.stick_slip(rng, td, rate, [(900, 1.0), (1800, 0.7), (3100, 0.4)], q=5.0, jitter=0.4)
            tear *= d.env_points(m, [(0, 0), (0.03, 1), (td, 0.2)])
            d.place(out, norm(tear) * 0.45, n_of(tpos + 0.12))
        if rng.uniform() < 0.35:
            d.place(out, norm(_gurgle(rng, 0.25, 220, 700, 24)) * 0.2, n_of(tpos + 0.1))
        tpos += rng.uniform(0.32, 0.5)
        cycle += 1
    growl_n = n_of(dur)
    f0 = rng.uniform(62, 78) * curve(growl_n, dur, [(0, 0.9), (0.5, 1.05), (1, 0.95)])
    g = articulate(source(rng, f0, 0.2, 20, 0.5, 22, 0.5, 0.4), [(0, "u"), (dur, "o")], 1.0, 0.02, 2500, 60)
    genv = np.clip(0.2 + 0.8 * d.smooth_noise(growl_n, rng, 0.8), 0, 1) * d.env_points(growl_n, [(0, 0), (0.3, 1), (dur - 0.3, 1), (dur, 0)])
    d.place(out, norm(g) * genv * 0.18, 0)
    return fx._finish(fx.room(out, rng, 0.35, 0.1), 0.12)


def claw_hit(rng, v):
    """Claws raking flesh and leather: a swipe, three parallel tearing streaks and the meat of the blow."""
    sw = fx.whoosh(rng, 0.22, 500, rng.uniform(1900, 2500), 900, 0.17, q=1.6)
    rakes = np.zeros(n_of(0.2))
    for c in range(3):
        k = n_of(rng.uniform(0.06, 0.09))
        f_hi = rng.uniform(5000, 7000)
        streak = d.stft_filter(rng.standard_normal(k), lambda tt, ff, f_hi=f_hi: d.bp(ff[None, :], (f_hi * (0.35 ** np.clip(tt / (k / SR), 0, 1)))[:, None], 2.0),
                               nfft=256, hop=32)
        streak *= d.env_points(k, [(0, 0), (0.004, 1), (k / SR, 0)])
        d.place(rakes, norm(streak) * rng.uniform(0.7, 1.0), n_of(c * rng.uniform(0.006, 0.014)))
    tex = crk(rng, 0.11, 3500, 1500, 8000, env=d.env_exp(n_of(0.11), 0.03))
    rip = fx.stick_slip(rng, 0.09, np.linspace(1000, 350, n_of(0.09)), [(1100, 1.0), (2300, 0.6), (4000, 0.3)], q=4.0, jitter=0.35)
    th = fx.thump(rng, 0.28, rng.uniform(95, 115), 60, 0.05, 900, 0.9)
    x = mix((norm(sw), 0.3, 0), (norm(rakes), 0.85, 0.17), (norm(tex), 0.35, 0.17), (norm(rip), 0.3, 0.18), (th, 0.9, 0.175))
    return fx._finish(fx.room(x, rng, 0.3, 0.08), 0.05)


def _rustle_step(rng, energy: float = 1.0, near: float = 1.0) -> np.ndarray:
    dur = rng.uniform(0.22, 0.34)
    k = n_of(dur)
    env = d.env_points(k, [(0, 0), (0.02, 1), (dur * 0.45, 0.55), (dur, 0)])
    grit = crk(rng, dur, 2600, 1400, 9000, env=env, grain_tau=0.0008)
    swish = d.band(rng.standard_normal(k), 1800, 8000, 2) * env
    th = fx.thump(rng, 0.14, 80, 55, 0.03, 400, 1.0)
    x = mix((norm(grit), 0.7, 0), (swish / (np.std(swish) + 1e-9), 0.06, 0), (th, 0.18 * near, 0.01))
    return x * energy


def rustle_approach(rng, v):
    """Something pushing through tall grass toward the listener, hurrying as it closes."""
    dur = rng.uniform(5.2, 6.6)
    n = n_of(dur)
    out = np.zeros(n + n_of(0.5))
    tpos = rng.uniform(0.0, 0.2)
    while tpos < dur - 0.2:
        u = tpos / dur
        near = u ** 1.4
        d.place(out, _rustle_step(rng, 0.15 + 0.85 * near * rng.uniform(0.8, 1.0), near), n_of(tpos))
        tpos += rng.uniform(0.45, 0.75) * (1.0 - 0.45 * u) * (1.6 if rng.uniform() < 0.12 else 1.0)
    out = out[:n]
    brush = d.band(rng.standard_normal(n), 1500, 7000, 2) * (0.5 + 0.5 * np.abs(d.smooth_noise(n, rng, 3)))
    brush *= (tvec(n) / dur) ** 1.4
    x = out + 0.05 * brush / (np.std(brush) + 1e-9)
    # distance: highs open up as it comes near
    x = d.stft_filter(x, lambda tt, ff: d.lp(ff[None, :], (1800 + 8000 * np.clip(tt / dur, 0, 1) ** 1.5)[:, None], 2), nfft=1024, hop=256)
    x = d.fade(x, 0.4, 0.25)
    return fx._finish(x, 0.25, hp_hz=60)


# ------------------------------------------------------------------------------------------------- wolves

def _howl_voice(rng, dur: float, lo: float, hi: float) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    contour = curve(n, dur, [(0, lo * 0.86), (0.07, lo * 1.08), (0.32, hi), (0.72, hi * 0.97), (0.9, hi * 0.84), (1, hi * 0.62)], 5)
    vib = 1 + 0.007 * np.sin(TAU * rng.uniform(5, 6) * t) * np.clip((t - dur * 0.4) / 0.6, 0, 1)
    f = contour * vib * (1 + 0.004 * d.smooth_noise(n, rng, 7))
    ph = TAU * d.phase_cycles(f)
    tone = np.sin(ph) + 0.28 * np.sin(2 * ph + 0.4) + 0.09 * np.sin(3 * ph + 1.0) + 0.035 * np.sin(4 * ph + 2.0)
    # a little voice break at the start and the end
    rasp = source(rng, f, 0.03, 40, 0.3, 0, 0, 0.3)
    rasp_env = np.exp(-t / 0.18) + np.clip((t - dur * 0.85) / (dur * 0.15), 0, 1)
    x = tone + 0.12 * norm(rasp) * rasp_env
    x = articulate(x, [(0, "u"), (dur * 0.3, "o"), (dur * 0.8, "o"), (dur, "u")], 1.3, 0.35, 5000, 150)
    breath = d.band(rng.standard_normal(n), 400, 3500, 2)
    x = norm(x) + 0.025 * breath / (np.std(breath) + 1e-9)
    env = d.env_points(n, [(0, 0), (0.18, 0.75), (dur * 0.35, 1.0), (dur * 0.85, 0.85), (dur, 0)])
    return x * env


def wolf_howl(rng, v):
    """A long rising howl, near-pure in tone, over a night valley; the third take is two wolves."""
    dur = rng.uniform(3.2, 4.4)
    lo = rng.uniform(340, 420)
    hi = lo * rng.uniform(1.45, 1.75)
    x = _howl_voice(rng, dur, lo, hi)
    if v == 2:
        dur2 = rng.uniform(3.0, 3.8)
        lo2 = lo * rng.uniform(1.18, 1.3)
        x = mix((x, 1.0, 0), (_howl_voice(rng, dur2, lo2, lo2 * rng.uniform(1.35, 1.55)), 0.7, rng.uniform(0.9, 1.4)))
    return fx._finish(outdoors(x, rng, 2.4, 0.4), 0.4)


def wolf_snarl(rng, v):
    """A low, rough snarl with bared-teeth hiss and snapping peaks; the third take ends in a jaw snap."""
    dur = rng.uniform(1.3, 1.9)
    n = n_of(dur)
    t = tvec(n)
    f0 = rng.uniform(88, 118) * curve(n, dur, [(0, 0.85), (0.2, 1.12), (0.6, 1.0), (1, 0.82)])
    for _ in range(int(rng.integers(1, 3))):
        tk = rng.uniform(0.25, 0.75) * dur
        f0 = f0 * (1 + rng.uniform(1.2, 1.9) * np.exp(-((t - tk) / 0.06) ** 2))
    src = source(rng, f0, 0.08, 35, 0.3, rng.uniform(28, 40), 0.5, 0.55)
    voc = articulate(src, [(0, "u"), (dur * 0.3, "a"), (dur, "a")], 1.25, 0.03, 6000, 70)
    teeth = articulate(rng.standard_normal(n), [(0, "e"), (dur, "e")], 1.4, 0.05, 9000, 1500, [(3600, 1.0, 3)])
    env = d.env_points(n, [(0, 0), (0.12, 0.8), (dur * 0.4, 1.0), (dur * 0.8, 0.85), (dur, 0)])
    env *= 0.8 + 0.2 * d.smooth_noise(n, rng, 7)
    x = harsh(voc, 1.6) * env + norm(teeth) * env * 0.3
    if v == 2:
        snap = fx.impact(rng, 0.12, [1900, 3300, 5200], [1, 0.6, 0.3], [0.012, 0.008, 0.005], click=0.8)
        x = mix((x, 1.0, 0), (snap, 0.55, dur - 0.05))
    return fx._finish(fx.room(x, rng, 0.5, 0.12), 0.1)


def wolf_yelp(rng, v):
    """Pained yelps, each lower and softer: a hurt wolf."""
    parts = []
    tpos = 0.0
    count = int(rng.integers(2, 4))
    for k in range(count):
        dur = rng.uniform(0.12, 0.2)
        n = n_of(dur)
        f0 = rng.uniform(850, 1050) * (0.86 ** k) * curve(n, dur, [(0, 1.0), (0.25, 1.06), (1, 0.62)], 30)
        src = source(rng, f0, 0.03, 50, 0.1, 0, 0, 0.2)
        y = articulate(src, [(0, "i"), (dur, "u")], 1.55, 0.04, 9000, 300)
        y *= d.env_points(n, [(0, 0), (0.008, 1), (dur * 0.4, 0.8), (dur, 0)])
        parts.append((norm(y), 0.75 ** k, tpos))
        tpos += dur + rng.uniform(0.14, 0.28)
    return fx._finish(outdoors(mix(*parts), rng, 1.4, 0.25), 0.2)


# ------------------------------------------------------------------------------------------- boar, big cat

def _squeal(rng, dur: float, base: float) -> np.ndarray:
    n = n_of(dur)
    f0 = base * curve(n, dur, [(0, 0.72), (0.1, 1.05), (0.33, 0.97), (0.38, 1.08), (0.85, 0.9), (1, 0.7)], 25)
    src = source(rng, f0, 0.05, 60, 0.25, rng.uniform(70, 110), 0.4, 0.35)
    voc = articulate(src, [(0, "e"), (dur * 0.5, "i"), (dur, "e")], 1.2, 0.05, 10000, 400, [(1400, 0.8, 6), (2700, 0.6, 5)])
    env = d.env_points(n, [(0, 0), (0.03, 1.0), (dur * 0.33, 0.85), (dur * 0.36, 0.45), (dur * 0.4, 1.0), (dur * 0.85, 0.8), (dur, 0)])
    return harsh(voc, 2.4) * env


def boar_squeal(rng, v):
    """A boar's harsh, high squeal in two pushes ("ree-EE")."""
    x = _squeal(rng, rng.uniform(0.8, 1.15), rng.uniform(880, 1150))
    return fx._finish(fx.room(x, rng, 0.4, 0.1), 0.08)


def _grunt(rng, energy: float = 1.0) -> np.ndarray:
    dur = rng.uniform(0.1, 0.17)
    n = n_of(dur)
    f0 = rng.uniform(85, 125) * curve(n, dur, [(0, 1.1), (1, 0.85)], 0)
    src = source(rng, f0, 0.12, 40, 0.4, 0, 0, 0.6)
    voc = articulate(src, [(0, "u"), (dur, "o")], 1.0, 0.03, 3500, 70, [(260, 1.2, 4), (2100, 0.3, 5)])
    voc = harsh(voc, 1.8) * d.env_points(n, [(0, 0), (0.012, 1), (dur * 0.6, 0.7), (dur, 0)])
    return voc * energy


def _hoof(rng, energy: float) -> np.ndarray:
    th = fx.thump(rng, 0.12, rng.uniform(80, 100), 55, 0.025, 650, 0.8)
    dirt = crk(rng, 0.05, 2500, 500, 4000, env=d.env_exp(n_of(0.05), 0.012))
    return mix((th, 1.0, 0), (norm(dirt), 0.3, 0.002)) * energy


def boar_charge(rng, v):
    """Grunting and snorting, hooves thundering in fast, a squeal at the end of the rush."""
    dur = rng.uniform(3.0, 3.6)
    n = n_of(dur)
    out = np.zeros(n + n_of(1.0))
    tpos = 0.05
    while tpos < dur - 0.3:
        u = tpos / dur
        e = 0.12 + 0.88 * u ** 1.3
        for j, off in enumerate((0.0, 0.07, 0.19, 0.25)):  # a gallop: one-two ... three-four
            d.place(out, _hoof(rng, e * rng.uniform(0.75, 1.0)), n_of(tpos + off + rng.uniform(-0.006, 0.006)))
        tpos += rng.uniform(0.36, 0.42) * (1 - 0.15 * u)
    tpos = rng.uniform(0.1, 0.3)
    while tpos < dur - 0.5:
        u = tpos / dur
        d.place(out, norm(_grunt(rng)) * (0.15 + 0.6 * u ** 1.2), n_of(tpos))
        if rng.uniform() < 0.35:
            k = n_of(0.16)
            snort = d.band(rng.standard_normal(k), 250, 1600, 2) * d.env_points(k, [(0, 0), (0.02, 1), (0.16, 0)])
            d.place(out, norm(snort) * 0.3 * (0.2 + u), n_of(tpos + 0.15))
        tpos += rng.uniform(0.3, 0.5)
    d.place(out, norm(_squeal(rng, rng.uniform(0.45, 0.6), rng.uniform(800, 1000))) * 0.75, n_of(dur - 0.45))
    x = d.stft_filter(out, lambda tt, ff: d.lp(ff[None, :], (1500 + 9000 * np.clip(tt / dur, 0, 1) ** 1.5)[:, None], 2), nfft=1024, hop=256)
    return fx._finish(fx.room(d.fade(x, 0.3, 0), rng, 0.6, 0.12), 0.15)


def cat_snarl(rng, v):
    """A big cat: an open-mouthed hiss into a deep growl that rears up into a snarl."""
    dur = rng.uniform(1.4, 1.9)
    n = n_of(dur)
    t = tvec(n)
    f0 = rng.uniform(58, 72) * curve(n, dur, [(0, 0.9), (0.35, 1.0), (0.6, 2.4), (0.75, 1.9), (1, 1.0)], 10)
    src = source(rng, f0, 0.07, 30, 0.45, rng.uniform(18, 24), 0.55, 0.5)
    voc = articulate(src, [(0, "o"), (dur * 0.55, "a"), (dur * 0.8, "a"), (dur, "o")], 0.75, 0.03, 5500, 50)
    voc = harsh(voc, 2.0)
    venv = d.env_points(n, [(0, 0), (0.25, 0.35), (dur * 0.55, 0.8), (dur * 0.65, 1.0), (dur * 0.85, 0.7), (dur, 0)])
    hiss = articulate(rng.standard_normal(n), [(0, "a"), (dur, "a")], 0.85, 0.06, 9000, 900, [(2600, 1.0, 2.5)])
    henv = d.env_points(n, [(0, 0), (0.05, 1.0), (0.35, 0.6), (dur * 0.6, 0.35), (dur, 0)])
    x = voc * venv + norm(hiss) * henv * 0.45
    return fx._finish(fx.room(x, rng, 0.55, 0.12), 0.12)


# ------------------------------------------------------------------------------------------------ goblins

GOB_SCALE = 1.42
GOB_VOWELS = ["a", "e", "i", "o", "u"]
GOB_CONS = ["k", "t", "g", "s", "sh", "h", "ch", "", "", "k", "t"]


def _gob_plan(rng, syllables: int, rate: float, start: float = 0.0, pitch=(0.85, 1.25), phrase_break: bool = True):
    plan = []
    tpos = start
    rise = rng.uniform() < 0.4
    for k in range(syllables):
        du = rng.uniform(0.06, 0.14)
        u = k / max(1, syllables - 1)
        pm = np.interp(u, [0, 0.3, 0.8, 1], [pitch[0] + 0.1, pitch[1], pitch[0] + 0.05, pitch[1] if rise else pitch[0]])
        pm *= rng.uniform(0.92, 1.08)
        cons = str(rng.choice(GOB_CONS))
        plan.append((tpos, du, str(rng.choice(GOB_VOWELS)), cons if cons != "g" else "k", float(pm), rng.uniform(0.6, 1.0)))
        tpos += du + rng.uniform(0.02, 0.06) + (rng.uniform(0.15, 0.3) if phrase_break and k == syllables // 2 else 0.0)
    return plan


def goblin_cackle(rng, v):
    """Nasty, breathy laughter: "heh-heh-heh-hee", falling in pitch."""
    count = int(rng.integers(7, 12))
    plan = [(0.0, rng.uniform(0.12, 0.18), "i", "h", 1.35, 0.9)]
    tpos = plan[0][1] + rng.uniform(0.04, 0.07)
    period = rng.uniform(0.11, 0.135)
    for k in range(count):
        u = k / count
        pm = 1.22 - 0.42 * u + (0.06 if k % 2 == 0 else -0.04)
        plan.append((tpos, rng.uniform(0.065, 0.085), "e" if rng.uniform() < 0.7 else "a", "h", pm, 1.0 - 0.45 * u))
        tpos += period * rng.uniform(0.94, 1.06)
    x = speak(rng, plan, rng.uniform(340, 420), GOB_SCALE, 0.05, rng.uniform(40, 60), 0.25, 0.45, 0.1, 0.4, 1.4)
    return fx._finish(fx.room(x, rng, 0.45, 0.14), 0.12)


def goblin_chatter(rng, v):
    """Gibberish goblin talk; the third take is two goblins arguing."""
    if v == 2:
        a = speak(rng, _gob_plan(rng, int(rng.integers(6, 9)), 7), rng.uniform(320, 360), GOB_SCALE, 0.05, 45, 0.25, 0.3, 0.1, 0.4, 1.2)
        b = speak(rng, _gob_plan(rng, int(rng.integers(5, 8)), 7, 0.0, (0.9, 1.35)), rng.uniform(390, 440), GOB_SCALE * 1.06, 0.05, 55, 0.2, 0.3, 0.05, 0.5, 1.6)
        c = speak(rng, _gob_plan(rng, int(rng.integers(4, 6)), 7, 0.0, (0.95, 1.3)), rng.uniform(320, 360), GOB_SCALE, 0.05, 45, 0.25, 0.3, 0.1, 0.4, 1.4)
        x = mix((a, 1.0, 0), (b, 0.9, len(a) / SR + 0.05), (c, 1.0, (len(a) + len(b)) / SR + 0.02))
    else:
        x = speak(rng, _gob_plan(rng, int(rng.integers(12, 18)), 7), rng.uniform(310, 370), GOB_SCALE, 0.05,
                  rng.uniform(35, 55), 0.25, 0.3, 0.1, 0.45, 1.2)
    return fx._finish(fx.room(x, rng, 0.45, 0.12), 0.1)


def _cry(rng, f0: float, dur: float, drive: float = 2.4) -> np.ndarray:
    plan = [(0.0, 0.07, "i", "", 0.9, 0.8), (0.06, dur, "a", "", 1.25, 1.0)]
    x = speak(rng, plan, f0, GOB_SCALE, 0.06, rng.uniform(50, 70), 0.3, 0.35, 0.2, 0.3, drive)
    n = len(x)
    tail = d.env_points(n, [(0, 1), (dur * 0.7, 1), (n / SR, 0.0)])
    return x * tail


def goblin_warcry(rng, v):
    """A shrill war cry ("YAAAH!"); take 2 is "ya-ya-YAAAH", take 3 a handful of goblins at once."""
    if v == 1:
        x = mix((_cry(rng, rng.uniform(380, 430), 0.14), 0.8, 0), (_cry(rng, rng.uniform(400, 450), 0.14), 0.85, 0.24),
                (_cry(rng, rng.uniform(420, 470), rng.uniform(0.7, 0.9)), 1.0, 0.5))
    elif v == 2:
        parts = [(_cry(rng, rng.uniform(330, 480), rng.uniform(0.6, 0.95)), rng.uniform(0.6, 1.0), rng.uniform(0, 0.25)) for _ in range(4)]
        x = mix(*parts)
    else:
        x = _cry(rng, rng.uniform(390, 450), rng.uniform(0.75, 1.0))
    return fx._finish(outdoors(x, rng, 1.3, 0.22), 0.15)


def goblin_hurt(rng, v):
    """A sharp pained squawk: "ack!", "eek!" or a winded "oof"."""
    vowel, cons_after = [("a", "k"), ("i", "k"), ("u", "f")][v % 3]
    du = rng.uniform(0.14, 0.24)
    plan = [(0.0, du, vowel, "h" if v == 2 else "", 1.2, 1.0)]
    x = speak(rng, plan, rng.uniform(420, 520), GOB_SCALE, 0.07, 55, 0.3, 0.4, 0.15, 0.3, 2.0)
    c = consonant(rng, cons_after, GOB_SCALE)
    x = mix((x, 1.0, 0), (norm(c), 0.35, du * 0.85))
    return fx._finish(fx.room(x, rng, 0.4, 0.12), 0.08)


def goblin_death(rng, v):
    """A whining, falling death cry that chokes off into a gurgle."""
    dur = rng.uniform(0.75, 1.0)
    n = n_of(dur)
    f0 = rng.uniform(470, 540) * curve(n, dur, [(0, 1.0), (0.15, 1.1), (1, 0.4)], 10)
    src = source(rng, f0, 0.06, 45, 0.25, 50, 0.3, 0.4)
    voc = articulate(src, [(0, "i"), (dur * 0.3, "a"), (dur, "u")], GOB_SCALE, 0.03, 8000, 150, [(250 * GOB_SCALE, 0.4, 4)])
    voc = harsh(voc, 1.8) * d.env_points(n, [(0, 0), (0.03, 1), (dur * 0.6, 0.7), (dur, 0)])
    gur = _gurgle(rng, 0.35, 250, 700, 20)
    x = mix((voc, 1.0, 0), (norm(gur), 0.2, dur - 0.1))
    return fx._finish(fx.room(x, rng, 0.45, 0.12), 0.1)


# ------------------------------------------------------------------------------------------------ spirits

def _rev_swell(x: np.ndarray, rng, rt: float = 2.0) -> np.ndarray:
    """A reverse-reverb lead-in: the sound's own tail, backwards, swelling into it."""
    ir = d.make_ir(np.random.default_rng(int(rng.integers(1 << 30))), rt60=rt, length=rt)
    w = d.mono(d.convolve(x[::-1], ir))[::-1]
    return w[-(len(x) + n_of(rt)):] if len(w) >= len(x) + n_of(rt) else w


def specter_shriek(rng, v):
    """A ghostly shriek: thin detuned voices gliding up and down, airy breath, a long spectral tail."""
    dur = rng.uniform(2.2, 2.9)
    n = n_of(dur)
    t = tvec(n)
    base = rng.uniform(820, 1050)
    shape = curve(n, dur, [(0, 0.62), (0.35, 1.25), (0.6, 1.12), (1, 0.7)], 4)
    x = np.zeros(n)
    for k in range(4):
        cents = rng.uniform(-28, 28)
        f = base * shape * 2 ** (cents / 1200) * (1 + 0.02 * np.sin(TAU * rng.uniform(4, 6) * t + rng.uniform(0, 6)))
        ph = TAU * d.phase_cycles(f)
        x += np.sin(ph) + 0.18 * np.sin(2 * ph) + 0.05 * np.sin(3 * ph)
    air = articulate(rng.standard_normal(n), [(0, "u"), (dur * 0.4, "i"), (dur, "u")], 1.3, 0.04, 9000, 600)
    env = d.env_points(n, [(0, 0), (dur * 0.3, 1.0), (dur * 0.6, 0.85), (dur, 0)])
    voice = (norm(x) + norm(air) * 0.35) * env
    lead = _rev_swell(voice, rng, 1.6)
    body = mix((norm(lead), 0.35, 0), (voice, 1.0, 1.6))
    return fx._finish(outdoors(body, rng, 3.2, 0.45), 0.5)


def specter_moan(rng, v):
    """A low, hollow moan ("oooOOOooo") drifting in pitch, in a cold, long space."""
    dur = rng.uniform(2.8, 3.6)
    n = n_of(dur)
    t = tvec(n)
    base = rng.uniform(165, 220)
    shape = curve(n, dur, [(0, 0.85), (0.4, 1.12), (0.7, 1.0), (1, 0.8)], 3)
    x = np.zeros(n)
    for k in range(3):
        f = base * shape * 2 ** (rng.uniform(-18, 18) / 1200) * (1 + 0.012 * np.sin(TAU * rng.uniform(3, 5) * t))
        x += source(rng, f, 0.01, 10, 0.0, 0, 0, 0.05)
    voc = articulate(x, [(0, "u"), (dur * 0.45, "o"), (dur, "u")], 1.0, 0.02, 3500, 90)
    air = articulate(rng.standard_normal(n), [(0, "u"), (dur, "o")], 1.0, 0.05, 4000, 200)
    env = d.env_points(n, [(0, 0), (dur * 0.35, 1.0), (dur * 0.75, 0.8), (dur, 0)])
    body = (norm(voc) + norm(air) * 0.3) * env
    return fx._finish(outdoors(body, rng, 3.6, 0.5), 0.6)


CREATURES = {
    "ghoul_hiss": ghoul_hiss, "ghoul_screech": ghoul_screech, "ghoul_hurt": ghoul_hurt, "ghoul_death": ghoul_death,
    "ghoul_feed": ghoul_feed, "claw_hit": claw_hit, "rustle_approach": rustle_approach,
    "wolf_howl": wolf_howl, "wolf_snarl": wolf_snarl, "wolf_yelp": wolf_yelp,
    "boar_squeal": boar_squeal, "boar_charge": boar_charge, "cat_snarl": cat_snarl,
    "goblin_cackle": goblin_cackle, "goblin_chatter": goblin_chatter, "goblin_warcry": goblin_warcry,
    "goblin_hurt": goblin_hurt, "goblin_death": goblin_death,
    "specter_shriek": specter_shriek, "specter_moan": specter_moan,
}
