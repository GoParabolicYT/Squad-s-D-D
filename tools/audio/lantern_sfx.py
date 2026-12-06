"""Lantern's sound effects, synthesized from physical models.

Every recipe is `name(rng, v, **params) -> mono float array`: `v` is the variant number, `rng` is seeded
per variant by build_audio.py, so each variant differs but rebuilds identically. Levels don't matter
here: build_audio.py normalizes loudness afterwards.

Techniques: modal synthesis for impacts (wood, stone, metal, dice: sums of decaying inharmonic partials
plus a noise transient), stick-slip pulse trains through resonators for creaks, time-varying band-passed
noise for whooshes, granular crackle for paper, snow, fire and ice, FM and additive tones for magic.
"""
from __future__ import annotations

import math

import numpy as np

import lantern_dsp as d
import lantern_instruments as ins
from lantern_dsp import SR, TAU, n_of, tvec

# ----------------------------------------------------------------------------------------------- helpers


def _finish(x: np.ndarray, tail: float = 0.02, head: float = 0.0015, hp_hz: float = 30.0) -> np.ndarray:
    x = d.remove_dc(x)
    if hp_hz > 0:
        x = d.spectral(x, lambda f: d.hp(f, hp_hz, 2), pad=n_of(0.1))
    # trim trailing near-silence, then fade so the file ends exactly at zero
    m = np.abs(x)
    thr = m.max() * 10 ** (-70 / 20)
    idx = np.where(m > thr)[0]
    end = min(len(x), (idx[-1] + n_of(0.02)) if len(idx) else len(x))
    x = x[:end]
    return d.fade(x, head, tail)


def room(x: np.ndarray, rng: np.random.Generator, rt: float = 0.35, wet: float = 0.15, size: float = 1.0) -> np.ndarray:
    ir = d.make_ir(np.random.default_rng(int(rng.integers(1 << 30))), rt60=rt, length=rt * 1.2,
                   predelay=0.004 * size, early=8, early_gain=0.6)
    y = d.convolve(x, ir)
    return d.pad_to(x, len(y)) + d.mono(y) * wet


def impact(rng: np.random.Generator, dur: float, freqs, amps, taus, click: float = 0.3, click_lo: float = 1500,
           click_hi: float = 12000, click_tau: float = 0.002, jitter: float = 0.03) -> np.ndarray:
    n = n_of(dur)
    fr = [f * rng.uniform(1 - jitter, 1 + jitter) for f in freqs]
    am = [a * rng.uniform(0.7, 1.0) for a in amps]
    x = d.modal(n, fr, am, taus)
    if click > 0:
        c = d.band(rng.standard_normal(n), click_lo, click_hi, 2) * d.env_exp(n, click_tau, 0.0003)
        x = x + click * c / (np.abs(c).max() + 1e-9)
    return x


def thump(rng: np.random.Generator, dur: float, f0: float = 70, f1: float = 45, tau: float = 0.08,
          noise_hi: float = 600, noise_amt: float = 0.6) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    f = f1 + (f0 - f1) * np.exp(-t / 0.03)
    body = np.sin(TAU * d.phase_cycles(f)) * np.exp(-t / tau)
    nz = d.lowpass(rng.standard_normal(n), noise_hi, 2) * np.exp(-t / (tau * 0.6))
    nz /= np.abs(nz).max() + 1e-9
    x = body + noise_amt * nz
    x[:10] *= np.linspace(0, 1, 10)
    return d.fade(x, 0, max(0.02, 0.25 * dur))


def whoosh(rng: np.random.Generator, dur: float, f_start: float, f_peak: float, f_end: float, peak_at: float,
           q: float = 2.0, rise_pow: float = 2.0, fall_tau: float | None = None, tone: float = 0.0) -> np.ndarray:
    """Air moved past the ear: band-passed noise whose centre and level swell to a peak and fall away."""
    n = n_of(dur)
    nz = d.pink(n, rng)
    pk = peak_at

    def fc(tt):
        a = np.clip(tt / pk, 0, 1)
        b = np.clip((tt - pk) / max(dur - pk, 1e-3), 0, 1)
        up = f_start * (f_peak / f_start) ** a
        return np.where(tt < pk, up, f_peak * (f_end / f_peak) ** b)

    def g(tt, ff):
        c = fc(tt)[:, None]
        return d.bp(ff[None, :], c, q) + 0.15 * d.bp(ff[None, :], c * 2.1, q * 1.5)

    y = d.stft_filter(nz, g, nfft=1024, hop=128)
    t = tvec(n)
    ft = fall_tau if fall_tau else (dur - pk) / 3.5
    env = np.where(t < pk, (t / pk) ** rise_pow, np.exp(-(t - pk) / ft))
    out = y * env
    if tone > 0:
        f = fc(t) * 0.5
        out = out + tone * np.sin(TAU * d.phase_cycles(f)) * env * (np.std(y) * 2)
    return out


def stick_slip(rng: np.random.Generator, dur: float, rate, resonances, q: float = 12.0, jitter: float = 0.15,
               amp=None, lp_hz: float = 4500.0) -> np.ndarray:
    """Creak: a train of friction pulses (rate in Hz, scalar or (n,) array) through narrow resonances."""
    n = n_of(dur)
    r = np.full(n, rate) if np.isscalar(rate) else np.asarray(rate)
    imp = np.zeros(n)
    tpos = 0.0
    while True:
        i = int(tpos * SR)
        if i >= n:
            break
        imp[i] += rng.uniform(0.5, 1.0) * (amp[i] if amp is not None else 1.0)
        tpos += (1.0 / max(r[i], 1.0)) * (1 + rng.uniform(-jitter, jitter))
    # each slip is a short smooth pulse, not a one-sample spike: a creak, not a buzz of clicks
    k = max(3, n_of(0.0004))
    imp = np.convolve(imp, np.hanning(k + 2)[1:-1], mode="same")
    def g(ff):
        out = np.zeros_like(ff)
        for fc, gain in resonances:
            out += gain * d.bp(ff, fc, q)
        return out * d.lp(ff, lp_hz, 2)
    return d.spectral(imp, g)


def crackle(rng: np.random.Generator, dur: float, rate: float, lo: float, hi: float, env=None,
            grain_tau: float = 0.0015, amp_spread: float = 2.0) -> np.ndarray:
    """Dense tiny impulses (paper, snow, ice, fire, grit), band-limited."""
    n = n_of(dur)
    x = np.zeros(n)
    count = rng.poisson(rate * dur)
    pos = rng.integers(0, n, count)
    amps = rng.lognormal(0, amp_spread * 0.5, count) * rng.choice([-1, 1], count)
    if env is not None:
        amps *= env[pos]
    np.add.at(x, pos, amps)
    k = n_of(grain_tau * 6)
    kern = np.exp(-np.arange(k) / (grain_tau * SR)) * rng.standard_normal(k)
    x = np.convolve(x, kern)[:n]
    return d.band(x, lo, hi, 2)


def sparkle(rng: np.random.Generator, dur: float, rate: float, lo: float = 3000, hi: float = 9000,
            decay: float = 0.25) -> np.ndarray:
    """Glittering high bell grains."""
    n = n_of(dur)
    out = np.zeros(n)
    t = 0.0
    while True:
        t += rng.exponential(1 / rate)
        if t >= dur:
            break
        f = math.exp(rng.uniform(math.log(lo), math.log(hi)))
        g = d.bell(f, decay * 2.5, rng, kind="glock", decay=decay * rng.uniform(0.5, 1.2))
        lvl = rng.uniform(0.2, 1.0) * (1 - t / dur) ** 0.7
        d.place(out, g * lvl, n_of(t))
    return out


def chirp_tone(dur: float, f0: float, f1: float, tau: float, attack: float = 0.002) -> np.ndarray:
    n = n_of(dur)
    return d.fade(d.chirp(dur, f0, f1) * d.env_exp(n, tau, attack), 0, dur * 0.3)


def mix(*parts: tuple[np.ndarray, float, float]) -> np.ndarray:
    """mix((signal, gain, start_seconds), ...)"""
    n = max(n_of(st) + len(x) for x, g, st in parts)
    out = np.zeros(n)
    for x, g, st in parts:
        d.place(out, x, n_of(st), g)
    return out


def norm(x: np.ndarray) -> np.ndarray:
    return x / (np.abs(x).max() + 1e-12)


# ---------------------------------------------------------------------------------------------------- UI


def ui_hover(rng, v):
    f = [2350, 2600, 2150][v % 3]
    x = impact(rng, 0.06, [f, f * 2.3, f * 0.52], [1.0, 0.25, 0.4], [0.006, 0.003, 0.01], click=0.15,
               click_lo=3000, click_tau=0.0008)
    return _finish(x, 0.01)


def ui_click(rng, v):
    base = [880, 960, 820][v % 3]
    wood = impact(rng, 0.12, [base, base * 2.57, base * 4.1, base * 0.37], [1.0, 0.5, 0.2, 0.6],
                  [0.03, 0.012, 0.006, 0.02], click=0.4, click_lo=2000, click_tau=0.001)
    return _finish(room(wood, rng, 0.15, 0.08), 0.02)


def ui_toggle(rng, v):
    up = v == 0
    a, b = (1300, 1850) if up else (1850, 1300)
    t1 = impact(rng, 0.08, [a, a * 2.6], [1, 0.3], [0.012, 0.005], click=0.3, click_tau=0.0008)
    t2 = impact(rng, 0.1, [b, b * 2.6], [1, 0.3], [0.018, 0.006], click=0.3, click_tau=0.0008)
    tone = d.sine(b, n_of(0.12)) * d.env_exp(n_of(0.12), 0.03, 0.003) * 0.25
    return _finish(mix((t1, 0.8, 0), (t2, 1.0, 0.045), (tone, 1.0, 0.045)))


def ui_panel(rng, v):
    opening = v == 0
    sw = whoosh(rng, 0.32, 700 if opening else 2600, 1800, 2600 if opening else 700, 0.2 if opening else 0.1, q=0.9)
    tick = impact(rng, 0.08, [1500, 3400], [1, 0.3], [0.015, 0.006], click=0.2)
    paper = crackle(rng, 0.3, 300, 2500, 9000, env=d.env_points(n_of(0.3), [(0, 0), (0.1, 1), (0.3, 0)])) * 0.3
    if opening:
        return _finish(mix((sw, 1.0, 0), (paper, 0.4, 0), (tick, 0.35, 0.24)))
    return _finish(mix((sw, 1.0, 0), (paper, 0.4, 0), (tick, 0.45, 0.2)))


def ui_tab(rng, v):
    f = [1320, 1480][v % 2]
    tick = impact(rng, 0.05, [2600, 5100], [1, 0.3], [0.004, 0.002], click=0.3)
    blip = d.bell(f, 0.25, rng, kind="glock", decay=0.08)
    return _finish(mix((tick, 0.5, 0), (blip, 0.7, 0.005)))


def ui_toast(rng, v):
    a = d.bell(d.note_hz("A5"), 0.8, rng, kind="glock", decay=0.25)
    b = d.bell(d.note_hz("D6"), 1.0, rng, kind="glock", decay=0.35)
    return _finish(room(mix((a, 0.7, 0), (b, 0.8, 0.09)), rng, 0.5, 0.12), 0.1)


def ui_error(rng, v):
    def dull(f, dur):
        n = n_of(dur)
        x = d.pulse(f, 0.35, n) * 0.6 + d.sine(f, n) * 0.6
        x = d.lowpass(x, 900, 2)
        return x * d.env_adsr(n, 0.004, 0.08, 0.5, 0.06)
    return _finish(room(mix((dull(d.note_hz("E4"), 0.13), 0.9, 0), (dull(d.note_hz("C4"), 0.2), 1.0, 0.12)), rng, 0.3, 0.1), 0.05)


def ui_success(rng, v):
    notes = ["D5", "F#5", "A5"]
    parts = [(d.bell(d.note_hz(nm), 1.0, rng, kind="glock", decay=0.35), 0.7 + 0.1 * i, i * 0.07) for i, nm in enumerate(notes)]
    shimmer = sparkle(rng, 0.6, 18, 5000, 10000, 0.15)
    parts.append((shimmer, 0.12, 0.14))
    return _finish(room(mix(*parts), rng, 0.6, 0.15), 0.15)


def ui_notify(rng, v):
    a = d.bell(d.note_hz("A5"), 1.4, rng, kind="chime", decay=0.5)
    b = d.bell(d.note_hz("E6"), 1.6, rng, kind="chime", decay=0.6)
    c = d.bell(d.note_hz("A6"), 1.6, rng, kind="chime", decay=0.5)
    return _finish(room(mix((a, 0.6, 0), (b, 0.6, 0.12), (c, 0.45, 0.24)), rng, 0.7, 0.15), 0.2)


def ui_type(rng, v):
    f = [2900, 3300, 3100, 3600][v % 4] * rng.uniform(0.97, 1.03)
    x = impact(rng, 0.03, [f, f * 1.9], [1, 0.3], [0.0025, 0.0012], click=0.4, click_lo=3000, click_tau=0.0005)
    return _finish(x, 0.005, 0.0005)


def ui_drag(rng, v):
    if v == 0:  # pick up: a soft lift
        lift = chirp_tone(0.09, 380, 720, 0.03, 0.004)
        cloth = crackle(rng, 0.1, 400, 1500, 7000, env=d.env_exp(n_of(0.1), 0.03)) * 0.2
        tick = impact(rng, 0.04, [1700, 3900], [1, 0.3], [0.006, 0.003], click=0.2)
        return _finish(mix((lift, 0.5, 0), (cloth, 0.6, 0), (tick, 0.5, 0.0)))
    tap = impact(rng, 0.15, [210, 520, 1200, 2600], [1.0, 0.6, 0.3, 0.15], [0.04, 0.025, 0.01, 0.005], click=0.3)
    drop = chirp_tone(0.08, 600, 300, 0.025, 0.003)
    return _finish(mix((tap, 1.0, 0.0), (drop, 0.3, 0)))


# --------------------------------------------------------------------------------------------------- dice

_TRAY = [185, 312, 455, 618, 866, 1174, 1655, 2290]
_TRAY_TAU = [0.10, 0.08, 0.065, 0.05, 0.04, 0.03, 0.02, 0.015]


def _die_hit(rng, energy: float, die_scale: float = 1.0, tray: bool = True) -> np.ndarray:
    n = n_of(0.3)
    base = rng.uniform(2500, 3500) * die_scale
    ratios = [1, 1.47, 1.98, 2.61, 3.3, 4.1]
    die = d.modal(n, [base * r * rng.uniform(0.95, 1.05) for r in ratios],
                  [rng.uniform(0.3, 1.0) / (i + 1) ** 0.5 for i in range(6)],
                  [rng.uniform(0.005, 0.018) for _ in ratios])
    click = d.band(rng.standard_normal(n), 2500, 14000, 2) * d.env_exp(n, 0.0007)
    click /= np.abs(click).max() + 1e-9
    out = energy * (0.55 * die + 0.45 * click)
    if tray:
        tr = d.modal(n, [f * rng.uniform(0.99, 1.01) for f in _TRAY],
                     [rng.uniform(0.4, 1.0) / (i + 1) ** 0.3 for i in range(len(_TRAY))], _TRAY_TAU)
        out = out + (energy ** 1.6) * 0.75 * tr
    out[:6] *= np.linspace(0, 1, 6)
    return out


def _die_events(rng, t0: float = 0.02, energy: float = 1.0, scale: float = 1.0, settle_only: bool = False):
    """A physically plausible schedule: bounces (shrinking gaps), a tumble, then the rocking settle."""
    ev = []
    t = t0
    e = energy
    if not settle_only:
        gap = rng.uniform(0.11, 0.17)
        for _ in range(rng.integers(2, 4)):
            ev.append((t, e))
            t += gap
            gap *= rng.uniform(0.55, 0.72)
            e *= rng.uniform(0.42, 0.6)
        tumble = rng.uniform(0.3, 0.65)
        t_end = t + tumble
        rate = rng.uniform(14, 20)
        while t < t_end:
            frac = 1 - (t_end - t) / tumble
            hit_e = e * rng.uniform(0.35, 0.9) * (1 - 0.6 * frac)
            ev.append((t, hit_e))
            if rng.uniform() < 0.35:
                ev.append((t + rng.uniform(0.006, 0.014), hit_e * 0.5))
            t += 1.0 / (rate * (1 - 0.55 * frac)) * rng.uniform(0.7, 1.3)
        e *= 0.5
    else:
        ev.append((t, 0.35 * energy))
        t += rng.uniform(0.05, 0.08)
        e = 0.3 * energy
    gap = rng.uniform(0.045, 0.065)
    e_w = e * 0.45
    for _ in range(rng.integers(4, 8)):
        ev.append((t, e_w))
        t += gap
        gap *= rng.uniform(0.62, 0.75)
        e_w *= rng.uniform(0.68, 0.8)
    return ev


def _render_events(rng, events, scale: float = 1.0, roll_noise: float = 0.05) -> np.ndarray:
    end = max(t for t, _ in events) + 0.4
    n = n_of(end)
    out = np.zeros(n)
    for t, e in events:
        d.place(out, _die_hit(rng, e, scale), n_of(t))
    if roll_noise > 0:
        first, last = events[0][0], events[-1][0]
        rn = d.band(rng.standard_normal(n), 250, 3500, 2)
        env = np.clip((tvec(n) - first) / 0.05, 0, 1) * np.clip((last - tvec(n)) / 0.3, 0, 1)
        env *= 0.6 + 0.4 * d.smooth_noise(n, rng, 20)
        out += rn / (np.std(rn) + 1e-9) * env * roll_noise * 0.3
    return out


def dice_roll(rng, v):
    ev = _die_events(rng, energy=rng.uniform(0.85, 1.0))
    return _finish(room(_render_events(rng, ev), rng, 0.3, 0.12), 0.05)


def dice_roll_many(rng, v):
    count = [3, 4, 6][v % 3]
    events = []
    for k in range(count):
        events += _die_events(rng, t0=0.02 + rng.uniform(0, 0.06), energy=rng.uniform(0.6, 0.95))
    # dice knocking into each other early on
    for _ in range(rng.integers(3, 7)):
        events.append((rng.uniform(0.05, 0.5), rng.uniform(0.3, 0.6)))
    events.sort()
    x = _render_events(rng, events, roll_noise=0.08)
    return _finish(room(x / math.sqrt(count), rng, 0.3, 0.12), 0.05)


def dice_settle(rng, v):
    ev = _die_events(rng, t0=0.01, energy=0.8, settle_only=True)
    return _finish(room(_render_events(rng, ev, roll_noise=0.0), rng, 0.3, 0.1), 0.05)


def dice_crit(rng, v):
    notes = ["D5", "F#5", "A5", "D6", "F#6", "A6"]
    parts = [(d.bell(d.note_hz(nm), 1.4, rng, kind="glock", decay=0.5), 0.6, i * 0.055) for i, nm in enumerate(notes)]
    chord_n = n_of(1.8)
    swell = np.zeros(chord_n)
    for nm in ("D4", "A4", "D5", "F#5"):
        swell += d.pad_to(ins.horn(d.note_hz(nm), 1.1, 0.85, rng), chord_n)
    parts.append((swell, 0.35, 0.3))
    parts.append((sparkle(rng, 1.4, 40, 4000, 11000, 0.2), 0.25, 0.25))
    parts.append((d.bell(d.note_hz("D7"), 2.0, rng, kind="chime", decay=0.8), 0.25, 0.33))
    return _finish(room(mix(*parts), rng, 1.4, 0.25), 0.3)


def dice_fumble(rng, v):
    th = thump(rng, 0.4, 90, 55, 0.09, 500, 0.7)
    wood = impact(rng, 0.4, _TRAY[:5], [1, 0.8, 0.6, 0.4, 0.3], [0.12, 0.1, 0.08, 0.06, 0.05], click=0.2)
    def sad(f, dur):
        n = n_of(dur)
        x = ins.horn(f, dur, 0.55, rng)
        return d.lowpass(x, 700, 2)
    return _finish(room(mix((th, 1.0, 0), (wood, 0.6, 0), (sad(d.note_hz("A2"), 0.32), 0.7, 0.25),
                            (sad(d.note_hz("G#2"), 0.32), 0.7, 0.6), (sad(d.note_hz("G2"), 0.8), 0.8, 0.95)), rng, 0.6, 0.15), 0.3)


# -------------------------------------------------------------------------------------------------- table

_BOARD = [205, 340, 510, 760, 1080, 1520]
_BOARD_TAU = [0.06, 0.05, 0.04, 0.03, 0.02, 0.015]


def _piece_hit(rng, material: str, energy: float = 1.0, board: bool = True) -> np.ndarray:
    if material == "stone":
        piece = impact(rng, 0.2, [2350, 3720, 5180, 6900], [1.0, 0.7, 0.4, 0.25], [0.012, 0.008, 0.006, 0.004],
                       click=0.6, click_lo=2500, click_tau=0.0006, jitter=0.06)
    else:
        piece = impact(rng, 0.2, [1150, 2700, 4400], [1.0, 0.5, 0.25], [0.02, 0.01, 0.006], click=0.4,
                       click_lo=1500, click_tau=0.0008, jitter=0.06)
    if not board:
        return energy * piece * 0.7
    brd = d.modal(n_of(0.3), [f * rng.uniform(0.98, 1.02) for f in _BOARD], [1, 0.8, 0.6, 0.4, 0.3, 0.2], _BOARD_TAU)
    return energy * d.pad_to(piece, len(brd)) * 0.7 + energy ** 1.4 * brd * (0.9 if material == "stone" else 0.6)


def token_pick(rng, v, material="wood"):
    scrape = d.band(rng.standard_normal(n_of(0.06)), 1200, 7000, 2) * d.env_points(n_of(0.06), [(0, 0), (0.01, 1), (0.06, 0)])
    tick = _piece_hit(rng, material, 0.25, board=False)
    air = whoosh(rng, 0.14, 500, 1200, 900, 0.06, q=1.0) * 0.6
    return _finish(mix((scrape, 0.12, 0), (tick, 1.0, 0.035), (air, 0.15, 0.03)))


def token_place(rng, v, material="wood"):
    first = _piece_hit(rng, material, 1.0)
    second = _piece_hit(rng, material, rng.uniform(0.15, 0.3))
    return _finish(room(mix((first, 1.0, 0), (second, 1.0, rng.uniform(0.018, 0.04))), rng, 0.25, 0.08), 0.03)


def map_ping(rng, v):
    f = d.note_hz(["E6", "B5"][v % 2])
    b = d.bell(f, 1.6, rng, kind="chime", decay=0.55)
    rise = whoosh(rng, 0.35, 1500, 5000, 6000, 0.3, q=1.5) * 0.4
    return _finish(room(mix((rise, 0.25, 0), (b, 1.0, 0.25), (sparkle(rng, 0.6, 20, 6000, 11000, 0.12), 0.1, 0.27)),
                        rng, 0.7, 0.18), 0.2)


def ruler_tick(rng, v):
    f = [3100, 3400, 2900][v % 3]
    x = impact(rng, 0.04, [f, f * 1.7], [1, 0.4], [0.004, 0.002], click=0.5, click_lo=2500, click_tau=0.0004)
    return _finish(x, 0.005, 0.0005)


def _latch(rng, energy=1.0):
    return impact(rng, 0.15, [2100, 3350, 4900, 6700], [1, 0.6, 0.4, 0.2], [0.03, 0.02, 0.015, 0.01],
                  click=0.5, click_lo=2000, click_tau=0.0008, jitter=0.05) * energy


def _hinge_creak(rng, dur, f_lo=40, f_hi=110, res=((620, 1.0), (1350, 0.6), (2250, 0.35), (3400, 0.15))):
    n = n_of(dur)
    t = tvec(n)
    u = t / dur
    rate = f_lo + (f_hi - f_lo) * np.sin(np.pi * u) ** 1.5 + 8 * d.smooth_noise(n, rng, 3)
    amp = np.sin(np.pi * np.clip(u * 1.1, 0, 1)) ** 0.8
    x = stick_slip(rng, dur, np.maximum(rate, 15), [(f * rng.uniform(0.95, 1.05), g) for f, g in res], q=14, amp=amp,
                   jitter=0.05)
    return norm(d.fade(x, 0.01, 0.05))


def door_open(rng, v):
    latch = _latch(rng)
    creak = _hinge_creak(rng, rng.uniform(1.0, 1.4), 35 + 10 * v, 95 + 25 * v)
    air = whoosh(rng, 1.2, 120, 300, 150, 0.5, q=0.7, rise_pow=1.2) * 0.8
    return _finish(room(mix((latch, 0.6, 0), (creak, 1.0, 0.12), (air, 0.3, 0.1)), rng, 0.5, 0.15), 0.1)


def door_close(rng, v):
    air = whoosh(rng, 0.45, 150, 400, 200, 0.38, q=0.8) * 0.8
    slam = impact(rng, 0.9, [88, 152, 236, 390, 610, 930], [1, 0.8, 0.6, 0.4, 0.25, 0.15],
                  [0.28, 0.2, 0.15, 0.1, 0.07, 0.05], click=0.25, click_lo=500, click_hi=5000, click_tau=0.003)
    th = thump(rng, 0.5, 75, 45, 0.1, 400, 0.5)
    latch = _latch(rng, 0.7)
    rattle = _latch(rng, 0.15)
    return _finish(room(mix((air, 0.25, 0), (slam, 1.0, 0.38), (th, 0.8, 0.38), (latch, 0.5, 0.4), (rattle, 0.4, 0.47)),
                        rng, 0.6, 0.18), 0.1)


def door_locked(rng, v):
    parts = []
    t = 0.0
    for k in range(rng.integers(3, 6)):
        parts.append((_latch(rng, rng.uniform(0.5, 1.0)), 0.8, t))
        parts.append((impact(rng, 0.25, [120, 210, 340], [1, 0.6, 0.3], [0.07, 0.05, 0.03], click=0.2,
                             click_lo=400, click_hi=3000), rng.uniform(0.4, 0.8), t + rng.uniform(0.005, 0.02)))
        t += rng.uniform(0.09, 0.16)
    return _finish(room(mix(*parts), rng, 0.4, 0.15), 0.08)


def chest_open(rng, v):
    unclasp = _latch(rng, 1.0)
    clasp2 = _latch(rng, 0.6)
    creak = _hinge_creak(rng, rng.uniform(0.8, 1.1), 22, 60, ((380, 1.0), (820, 0.7), (1500, 0.4), (2600, 0.15)))
    lid = impact(rng, 0.6, [130, 220, 360, 540], [1, 0.7, 0.4, 0.2], [0.15, 0.1, 0.07, 0.05], click=0.2,
                 click_lo=400, click_hi=4000)
    coins = coin_jingle(rng, 0, count=4, shake=0.15) * 0.15
    return _finish(room(mix((unclasp, 0.7, 0), (clasp2, 0.5, 0.12), (creak, 1.0, 0.25), (lid, 0.8, 1.25),
                            (coins, 1.0, 1.3)), rng, 0.45, 0.14), 0.1)


def page_turn(rng, v):
    dur = rng.uniform(0.35, 0.5)
    n = n_of(dur)
    env = d.env_points(n, [(0, 0), (dur * 0.25, 0.6), (dur * 0.6, 1.0), (dur, 0)])
    flutter = 0.6 + 0.4 * np.abs(d.smooth_noise(n, rng, 60))
    swish = d.band(rng.standard_normal(n), 1500, 9000, 2) * env * flutter
    crinkle = crackle(rng, dur, 900, 2000, 10000, env=env)
    flap = thump(rng, 0.15, 160, 110, 0.03, 900, 0.8)
    return _finish(mix((swish / (np.std(swish) + 1e-9), 0.2, 0), (norm(crinkle), 0.35, 0), (flap, 0.25, dur * 0.8)), 0.04)


def map_unfurl(rng, v):
    dur = rng.uniform(1.0, 1.3)
    n = n_of(dur)
    env = d.env_points(n, [(0, 0), (0.08, 0.7), (dur * 0.5, 1.0), (dur * 0.85, 0.6), (dur, 0)])
    crinkle = crackle(rng, dur, 1400, 1200, 9000, env=env * (0.6 + 0.4 * np.abs(d.smooth_noise(n, rng, 12))))
    swish = whoosh(rng, dur, 900, 2600, 1500, dur * 0.45, q=0.8, rise_pow=1.0)
    flap = thump(rng, 0.2, 140, 90, 0.04, 800, 0.8)
    return _finish(mix((norm(crinkle), 0.45, 0), (norm(swish), 0.3, 0), (flap, 0.35, dur - 0.08)), 0.05)


def coin_jingle(rng, v, count: int | None = None, shake: float | None = None):
    count = count or [8, 12, 6][v % 3]
    dur = shake or [0.55, 0.7, 0.4][v % 3]
    parts = []
    for k in range(count * 2):
        f = rng.uniform(2900, 4600)
        ratios = [1, 1.71, 2.34, 2.95, 3.77]
        c = d.modal(n_of(1.3), [f * r * rng.uniform(0.98, 1.02) for r in ratios], [1, 0.6, 0.5, 0.3, 0.2],
                    [rng.uniform(0.12, 0.35), 0.15, 0.1, 0.08, 0.05])
        tk = d.band(rng.standard_normal(n_of(1.3)), 4000, 14000, 2) * d.env_exp(n_of(1.3), 0.0006)
        hit = c * 0.7 + 0.3 * norm(tk)
        tt = abs(rng.normal(dur * 0.35, dur * 0.3))
        parts.append((hit, rng.uniform(0.2, 1.0) * max(0.2, 1 - tt / (dur * 1.5)), tt))
    cloth = d.band(rng.standard_normal(n_of(dur + 0.1)), 300, 3000, 2) * d.env_points(n_of(dur + 0.1), [(0, 0), (0.05, 1), (dur, 0.3), (dur + 0.1, 0)])
    parts.append((cloth / (np.std(cloth) + 1e-9), 0.05, 0))
    return _finish(mix(*parts), 0.1)


def item_equip(rng, v):
    dur = 0.35
    n = n_of(dur)
    leather = d.band(rng.standard_normal(n), 300, 4000, 2) * d.env_points(n, [(0, 0), (0.05, 1), (0.25, 0.5), (dur, 0)])
    leather *= 0.6 + 0.4 * np.abs(d.smooth_noise(n, rng, 25))
    clink = impact(rng, 0.4, [2300, 3700, 5200, 7100], [1, 0.6, 0.35, 0.2], [0.12, 0.08, 0.05, 0.03], click=0.4,
                   click_lo=3000, jitter=0.1)
    th = thump(rng, 0.2, 120, 80, 0.04, 700, 0.6)
    return _finish(room(mix((norm(leather), 0.35, 0), (th, 0.5, 0.2), (clink, [0.5, 0.35, 0.6][v % 3], 0.2 + 0.03 * v)), rng, 0.3, 0.1), 0.05)


# ------------------------------------------------------------------------------------------------- combat

def _blade_ring(rng, energy=1.0, dur=0.9):
    base = rng.uniform(1100, 1450)
    ratios = [1, 1.73, 2.74, 3.82, 4.98, 6.3]
    return d.modal(n_of(dur), [base * r * rng.uniform(0.97, 1.03) for r in ratios], [1, 0.8, 0.6, 0.45, 0.3, 0.2],
                   [0.6, 0.45, 0.35, 0.25, 0.18, 0.12]) * energy


def sword_swing(rng, v):
    dur = rng.uniform(0.32, 0.42)
    x = whoosh(rng, dur, 450, rng.uniform(1700, 2400), 700, dur * 0.42, q=2.4, rise_pow=2.2, tone=0.15)
    return _finish(x, 0.04)


def sword_hit(rng, v):
    sw = whoosh(rng, 0.2, 600, 2000, 1200, 0.17, q=2.2) * 0.8
    meat = thump(rng, 0.35, 110, 60, 0.06, 900, 0.9)
    slice_ = d.band(rng.standard_normal(n_of(0.25)), 1800, 7500, 2) * d.env_exp(n_of(0.25), 0.05, 0.002)
    ring = _blade_ring(rng, 0.15, 0.5)
    crunch = crackle(rng, 0.12, 2500, 800, 5000, env=d.env_exp(n_of(0.12), 0.03))
    return _finish(mix((norm(sw), 0.35, 0), (meat, 1.0, 0.17), (norm(slice_), 0.45, 0.17), (ring, 0.5, 0.17),
                       (norm(crunch), 0.3, 0.17)), 0.05)


def sword_clash(rng, v):
    a = _blade_ring(rng, 1.0, 1.2)
    b = _blade_ring(rng, 0.7, 1.2)
    click = d.band(rng.standard_normal(n_of(0.05)), 2000, 14000, 2) * d.env_exp(n_of(0.05), 0.002)
    scrape_n = n_of(rng.uniform(0.12, 0.22))
    scrape = crackle(rng, scrape_n / SR, 4000, 3000, 11000, env=np.linspace(1, 0.2, scrape_n))
    x = mix((a, 0.6, 0), (b, 0.5, 0.004), (norm(click), 0.8, 0), (norm(scrape), 0.25, 0.01))
    return _finish(room(x, rng, 0.5, 0.15), 0.15)


def axe_chop(rng, v):
    sw = whoosh(rng, 0.3, 300, 1100, 600, 0.26, q=1.8)
    chunk = impact(rng, 0.5, [140, 265, 480, 900, 1500], [1, 0.8, 0.5, 0.3, 0.15], [0.12, 0.08, 0.06, 0.04, 0.02],
                   click=0.5, click_lo=800, click_hi=7000, click_tau=0.002)
    th = thump(rng, 0.35, 95, 50, 0.07, 700, 0.8)
    crunch = crackle(rng, 0.15, 3000, 700, 6000, env=d.env_exp(n_of(0.15), 0.04))
    return _finish(room(mix((norm(sw), 0.3, 0), (chunk, 0.8, 0.26), (th, 1.0, 0.26), (norm(crunch), 0.4, 0.26)), rng, 0.3, 0.08), 0.05)


def mace_thud(rng, v):
    sw = whoosh(rng, 0.32, 200, 700, 350, 0.28, q=1.4)
    th = thump(rng, 0.5, 80, 42, 0.12, 500, 1.0)
    body = impact(rng, 0.4, [180, 310, 520], [1, 0.6, 0.3], [0.08, 0.05, 0.03], click=0.4, click_lo=300, click_hi=3000, click_tau=0.003)
    rattle = sum(impact(rng, 0.2, [2600 * rng.uniform(0.8, 1.2), 4100], [1, 0.4], [0.03, 0.02], click=0.2) for _ in range(3)) * 0.2
    crunch = crackle(rng, 0.1, 2500, 500, 4000, env=d.env_exp(n_of(0.1), 0.03))
    return _finish(room(mix((norm(sw), 0.3, 0), (th, 1.0, 0.28), (body, 0.6, 0.28), (rattle, 0.6, 0.3), (norm(crunch), 0.35, 0.28)),
                        rng, 0.3, 0.08), 0.05)


def bow_draw(rng, v):
    dur = rng.uniform(0.8, 1.05)
    n = n_of(dur)
    creak = _hinge_creak(rng, dur, 25, 70, ((420, 1.0), (980, 0.6), (1900, 0.3)))
    tension = d.chirp(dur, 140, 230) * d.env_points(n, [(0, 0), (dur * 0.7, 0.3), (dur, 0.0)]) * 0.04
    rustle = d.band(rng.standard_normal(n), 800, 6000, 2) * d.env_points(n, [(0, 0), (0.08, 1), (0.3, 0.3), (dur, 0.1)])
    return _finish(mix((creak, 1.0, 0), (tension, 1.0, 0), (rustle / (np.std(rustle) + 1e-9), 0.04, 0)), 0.08)


def bow_release(rng, v):
    f = rng.uniform(105, 140)
    twang = d.pluck(f, 0.5, rng, decay=0.14, bright=0.9, pos=0.5, partials=24, pick_noise=0.1)
    limb = thump(rng, 0.25, 90, 60, 0.05, 600, 0.6)
    slap = d.band(rng.standard_normal(n_of(0.04)), 1500, 8000, 2) * d.env_exp(n_of(0.04), 0.004)
    zip_ = whoosh(rng, 0.25, 2500, 3200, 1500, 0.05, q=2.5)
    return _finish(mix((twang, 1.0, 0), (limb, 0.6, 0), (norm(slap), 0.3, 0), (norm(zip_), 0.2, 0.01)), 0.05)


def arrow_whoosh(rng, v):
    dur = rng.uniform(0.28, 0.38)
    x = whoosh(rng, dur, 2800, 3600, 1100, dur * 0.4, q=3.5, rise_pow=2.5, tone=0.35)
    return _finish(x, 0.04)


def arrow_hit(rng, v):
    thk = impact(rng, 0.4, [310, 640, 1080, 1700], [1, 0.7, 0.4, 0.2], [0.05, 0.035, 0.02, 0.012], click=0.7,
                 click_lo=1500, click_hi=9000, click_tau=0.0012)
    n = n_of(0.45)
    t = tvec(n)
    wobble_rate = rng.uniform(28, 40)
    shaft = d.sine(rng.uniform(190, 260), n) * (0.5 + 0.5 * np.sin(TAU * wobble_rate * t)) * np.exp(-t / 0.12)
    return _finish(mix((thk, 1.0, 0), (shaft, 0.25, 0.005)), 0.05)


def shield_block(rng, v):
    wood = impact(rng, 0.8, [108, 186, 325, 515, 760, 1100], [1, 0.8, 0.6, 0.4, 0.25, 0.15],
                  [0.16, 0.12, 0.09, 0.07, 0.05, 0.03], click=0.4, click_lo=600, click_hi=6000, click_tau=0.002)
    boss = impact(rng, 1.0, [880, 1690, 2620, 3810], [1, 0.7, 0.5, 0.3], [0.35, 0.25, 0.18, 0.12], click=0.0, jitter=0.08)
    th = thump(rng, 0.4, 85, 50, 0.08, 500, 0.7)
    return _finish(room(mix((wood, 0.9, 0), (boss, 0.3, 0), (th, 0.8, 0)), rng, 0.35, 0.1), 0.08)


def punch(rng, v):
    th = thump(rng, 0.3, rng.uniform(85, 105), 55, 0.055, 1100, 1.0)
    slap = d.band(rng.standard_normal(n_of(0.05)), 1000, 5000, 2) * d.env_exp(n_of(0.05), 0.006)
    cloth = d.band(rng.standard_normal(n_of(0.15)), 500, 4000, 2) * d.env_points(n_of(0.15), [(0, 0), (0.02, 1), (0.15, 0)])
    return _finish(mix((th, 1.0, 0.02), (norm(slap), 0.35, 0.02), (cloth / (np.std(cloth) + 1e-9), 0.04, 0)), 0.05)


def crit_impact(rng, v):
    hit = mace_thud(rng, 0) if v == 0 else sword_hit(rng, 0)
    boom = chirp_tone(1.2, 120, 34, 0.35, 0.004)
    metal = _blade_ring(rng, 0.5, 1.2)
    spark = sparkle(rng, 1.0, 30, 4000, 10000, 0.2)
    lvl = norm(hit)
    off = 0.28 if v == 0 else 0.17
    return _finish(room(mix((lvl, 1.0, 0), (boom, 0.8, off), (metal, 0.3, off), (spark, 0.15, off + 0.02)), rng, 1.0, 0.2), 0.2)


def miss_whoosh(rng, v):
    dur = rng.uniform(0.45, 0.6)
    x = whoosh(rng, dur, 350, rng.uniform(1100, 1500), 300, dur * 0.4, q=1.3, rise_pow=1.8)
    return _finish(x, 0.06)


def body_fall(rng, v):
    clatter = mix(*[(_latch(rng, rng.uniform(0.3, 0.7)), 0.5, rng.uniform(0, 0.15)) for _ in range(4)])
    th1 = thump(rng, 0.5, 70, 40, 0.12, 400, 0.9)
    body = impact(rng, 0.4, [140, 240, 380], [1, 0.6, 0.3], [0.08, 0.05, 0.03], click=0.3, click_lo=300, click_hi=2500, click_tau=0.004)
    th2 = thump(rng, 0.4, 60, 40, 0.1, 350, 0.9)
    n = n_of(1.0)
    rustle = d.band(rng.standard_normal(n), 400, 3500, 2) * d.env_points(n, [(0, 0), (0.05, 1), (0.5, 0.4), (1.0, 0)])
    dust = d.band(rng.standard_normal(n), 2000, 8000, 2) * d.env_exp(n, 0.3, 0.05)
    return _finish(room(mix((clatter, 0.6, 0.1), (th1, 1.0, 0.2), (body, 0.6, 0.2), (th2, 0.6, 0.2 + rng.uniform(0.18, 0.3)),
                            (rustle / (np.std(rustle) + 1e-9), 0.05, 0.0), (dust / (np.std(dust) + 1e-9), 0.02, 0.22)), rng, 0.4, 0.1), 0.1)


# ---------------------------------------------------------------------------------------------- footsteps

def footstep(rng, v, surface="stone"):
    if surface == "grass":
        heel = thump(rng, 0.15, 90, 60, 0.03, 500, 1.0)
        n = n_of(0.22)
        env = d.env_points(n, [(0, 0), (0.02, 1), (0.08, 0.5), (0.12, 0.8), (0.22, 0)])
        rustle = crackle(rng, 0.22, 2500, 1500, 8000, env=env, grain_tau=0.0008)
        swish = d.band(rng.standard_normal(n), 2000, 7000, 2) * env
        return _finish(mix((heel, 0.25, 0), (norm(rustle), 0.6, 0), (swish / (np.std(swish) + 1e-9), 0.05, 0)), 0.04, hp_hz=60)
    if surface == "stone":
        heel = impact(rng, 0.12, [1250, 2550, 3900], [1, 0.6, 0.3], [0.015, 0.01, 0.006], click=0.6, click_lo=2000, click_tau=0.0008, jitter=0.08)
        body = thump(rng, 0.12, 120, 80, 0.025, 700, 0.6)
        grit = crackle(rng, 0.08, 3000, 3000, 11000, env=d.env_exp(n_of(0.08), 0.02))
        toe = impact(rng, 0.08, [1500, 3100], [1, 0.4], [0.01, 0.006], click=0.4, click_tau=0.0006, jitter=0.1)
        return _finish(room(mix((heel, 0.8, 0), (body, 0.3, 0), (norm(grit), 0.12, 0.005), (toe, 0.3, rng.uniform(0.07, 0.1))), rng, 0.25, 0.08), 0.03, hp_hz=60)
    if surface == "wood":
        board = impact(rng, 0.35, [115, 182, 268, 420, 690, 1050], [1, 0.8, 0.6, 0.4, 0.25, 0.15],
                       [0.09, 0.07, 0.05, 0.04, 0.03, 0.02], click=0.4, click_lo=800, click_hi=6000, click_tau=0.0015, jitter=0.06)
        toe = impact(rng, 0.15, [220, 450, 900], [1, 0.5, 0.3], [0.04, 0.03, 0.015], click=0.3, jitter=0.08)
        parts = [(board, 1.0, 0), (toe, 0.35, rng.uniform(0.07, 0.1))]
        if rng.uniform() < 0.5:
            parts.append((_hinge_creak(rng, 0.18, 30, 60, ((500, 1), (1100, 0.5))), 0.25, 0.04))
        return _finish(room(mix(*parts), rng, 0.3, 0.1), 0.04)
    if surface == "snow":
        n = n_of(0.3)
        env = d.env_points(n, [(0, 0), (0.015, 1), (0.1, 0.7), (0.16, 0.9), (0.3, 0)])
        crunch = crackle(rng, 0.3, 4500, 500, 5000, env=env, grain_tau=0.002, amp_spread=1.5)
        squeak = d.band(rng.standard_normal(n), 900, 2200, 4) * env * (np.abs(d.smooth_noise(n, rng, 40)) > 0.5)
        th = thump(rng, 0.15, 80, 55, 0.04, 400, 1.0)
        return _finish(mix((norm(crunch), 0.8, 0), (norm(squeak), 0.12, 0), (th, 0.35, 0)), 0.04)
    # mud
    n = n_of(0.4)
    t = tvec(n)
    th = thump(rng, 0.2, 75, 50, 0.05, 350, 1.0)
    slosh = d.lowpass(rng.standard_normal(n), 900, 2) * d.env_points(n, [(0, 0), (0.02, 1), (0.15, 0.4), (0.4, 0)])
    def glorp(f0, f1, dur):
        k = n_of(dur)
        y = d.stft_filter(rng.standard_normal(k), lambda tt, ff: d.bp(ff[None, :], (f0 * (f1 / f0) ** np.clip(tt / dur, 0, 1))[:, None], 6.0),
                          nfft=512, hop=64)
        return y * d.env_points(k, [(0, 0), (0.02, 1), (dur, 0)])
    suck = glorp(rng.uniform(280, 380), rng.uniform(800, 1100), 0.16)
    pops = [(chirp_tone(0.04, f, f * 1.8, 0.01, 0.002), 0.15, 0.12 + rng.uniform(0, 0.15)) for f in rng.uniform(400, 900, 3)]
    return _finish(mix((th, 0.7, 0), (slosh / (np.std(slosh) + 1e-9), 0.08, 0), (norm(suck), 0.5, 0.1), *pops), 0.05)


# --------------------------------------------------------------------------------------------------- magic

def spell_fire(rng, v):
    dur = 1.5
    n = n_of(dur)
    t = tvec(n)
    ign = whoosh(rng, 0.5, 200, 1400, 900, 0.32, q=0.8, rise_pow=1.5)
    roar = d.lowpass(d.pink(n, rng), 1800, 2) * d.env_points(n, [(0, 0), (0.3, 0.2), (0.45, 1.0), (1.0, 0.5), (dur, 0)])
    roar *= 0.7 + 0.3 * d.smooth_noise(n, rng, 12)
    pops = crackle(rng, dur, 60, 1500, 9000, env=d.env_points(n, [(0, 0), (0.35, 1), (dur, 0.2)]), grain_tau=0.0005, amp_spread=3)
    low = thump(rng, 0.6, 70, 40, 0.2, 300, 0.7)
    return _finish(room(mix((norm(ign), 0.6, 0), (norm(roar), 0.55, 0), (norm(pops), 0.35, 0), (low, 0.5, 0.3)), rng, 0.6, 0.12), 0.2)


def spell_cold(rng, v):
    dur = 1.7
    n = n_of(dur)
    hiss = d.band(rng.standard_normal(n), 3000, 12000, 2) * d.env_points(n, [(0, 0), (0.2, 1), (0.8, 0.4), (dur, 0)])
    form = crackle(rng, dur, 900, 2000, 9000, env=d.env_points(n, [(0, 0), (0.25, 1), (0.9, 0.3), (dur, 0)]), grain_tau=0.0004)
    tinkle = sparkle(rng, 1.4, 25, 2500, 9000, 0.3)
    glass = np.zeros(n)
    for f in (d.note_hz("E6"), d.note_hz("B6") * 1.003, d.note_hz("F#7")):
        glass += d.sine(f, n) * d.env_points(n, [(0, 0), (0.3, 0.3), (0.9, 0.2), (dur, 0)])
    sw = whoosh(rng, 0.6, 2000, 6000, 3000, 0.3, q=1.0)
    return _finish(room(mix((hiss / (np.std(hiss) + 1e-9), 0.04, 0), (norm(form), 0.4, 0), (tinkle, 0.35, 0.1), (glass, 0.06, 0),
                            (norm(sw), 0.3, 0)), rng, 1.0, 0.2), 0.25)


def spell_lightning(rng, v):
    dur = 1.1
    n = n_of(dur)
    t = tvec(n)
    crack = d.band(rng.standard_normal(n_of(0.08)), 800, 14000, 1) * d.env_exp(n_of(0.08), 0.008)
    buzz_rate = rng.uniform(70, 120)
    gate = (np.sin(TAU * d.phase_cycles(buzz_rate * (1 + 0.3 * d.smooth_noise(n, rng, 8)))) > 0.3).astype(float)
    flicker = np.clip(0.5 + d.smooth_noise(n, rng, 25), 0, 1)
    arc = d.band(rng.standard_normal(n), 900, 7000, 2) * gate * flicker * d.env_points(n, [(0, 0), (0.02, 1), (0.6, 0.6), (dur, 0)])
    zaps = [(chirp_tone(0.08, f, 200, 0.03, 0.001), 0.3, rng.uniform(0.05, 0.7)) for f in rng.uniform(2000, 5000, 4)]
    th = thump(rng, 0.8, 70, 35, 0.25, 250, 0.8)
    return _finish(room(mix((norm(crack), 1.0, 0), (norm(arc), 0.45, 0), (th, 0.6, 0.01), *zaps), rng, 0.8, 0.2), 0.2)


def spell_thunder(rng, v):
    dur = 2.4
    n = n_of(dur)
    boom = chirp_tone(1.5, 95, 30, 0.5, 0.004)
    rumble = d.lowpass(d.brown(n, rng), 180, 2) * d.env_points(n, [(0, 0), (0.05, 1), (0.6, 0.6), (dur, 0)])
    rumble *= 0.6 + 0.4 * np.abs(d.smooth_noise(n, rng, 5))
    wave = whoosh(rng, 0.9, 150, 900, 300, 0.12, q=0.7, rise_pow=1.0)
    crack = d.band(rng.standard_normal(n_of(0.05)), 300, 6000, 1) * d.env_exp(n_of(0.05), 0.01)
    return _finish(room(mix((boom, 1.0, 0), (norm(rumble), 0.7, 0), (norm(wave), 0.4, 0.02), (norm(crack), 0.4, 0)), rng, 1.5, 0.25), 0.4)


def spell_acid(rng, v):
    dur = 1.5
    n = n_of(dur)
    splat = d.band(rng.standard_normal(n_of(0.15)), 300, 3000, 2) * d.env_exp(n_of(0.15), 0.04, 0.003)
    fizz = crackle(rng, dur, 5000, 3000, 12000, env=d.env_points(n, [(0, 0), (0.08, 1), (0.6, 0.6), (dur, 0)]), grain_tau=0.0003)
    bubbles = [(chirp_tone(0.05, f, f * 2.2, 0.015, 0.002), rng.uniform(0.1, 0.3), rng.uniform(0.05, 1.2))
               for f in rng.uniform(300, 1100, 18)]
    hiss = d.band(rng.standard_normal(n), 4000, 10000, 2) * d.env_points(n, [(0, 0), (0.1, 1), (dur, 0)])
    return _finish(room(mix((norm(splat), 0.6, 0), (norm(fizz), 0.4, 0.03), (hiss / (np.std(hiss) + 1e-9), 0.03, 0), *bubbles), rng, 0.4, 0.1), 0.2)


def spell_poison(rng, v):
    dur = 1.8
    n = n_of(dur)
    gas = d.band(rng.standard_normal(n), 1800, 6500, 2) * d.env_points(n, [(0, 0), (0.4, 1), (1.2, 0.7), (dur, 0)])
    f1, f2 = d.note_hz("E3"), d.note_hz("F3")
    wob = (d.saw(d.vibrato(n, f1, 3.0, 25, rng=rng)) + d.saw(d.vibrato(n, f2, 2.6, 25, rng=rng))) * 0.5
    wob = d.lowpass(wob, 700, 2) * d.env_points(n, [(0, 0), (0.3, 1), (1.3, 0.8), (dur, 0)])
    gurgle = [(chirp_tone(0.08, f, f * 1.6, 0.03, 0.003), rng.uniform(0.2, 0.5), rng.uniform(0.2, 1.4)) for f in rng.uniform(100, 260, 10)]
    return _finish(room(mix((gas / (np.std(gas) + 1e-9), 0.08, 0), (norm(wob), 0.35, 0), *gurgle), rng, 0.7, 0.15), 0.25)


def spell_necrotic(rng, v):
    dur = 2.0
    n = n_of(dur)
    t = tvec(n)
    rev = d.lowpass(d.pink(n, rng), 1200, 2) * d.env_points(n, [(0, 0), (0.9, 1.0), (1.0, 0.25), (dur, 0)])
    drone = np.zeros(n)
    for nm in ("D2", "Eb2", "A2"):
        drone += d.saw(d.vibrato(n, d.note_hz(nm), 0.5, 10, rng=rng))
    drone = d.lowpass(drone, 500, 2) * d.env_points(n, [(0, 0), (0.6, 0.6), (1.0, 1.0), (dur, 0)])
    # whisper-like breath through drifting vowel formants (no words, just texture)
    nz = rng.standard_normal(n)
    whisper = 0.5 * d.spectral(nz, lambda f: d.formants(f, d.VOWELS["o"], 0.01) * d.hp(f, 400)) + \
        0.5 * d.spectral(nz[::-1].copy(), lambda f: d.formants(f, d.VOWELS["e"], 0.01) * d.hp(f, 400))
    whisper *= (0.5 + 0.5 * np.abs(d.smooth_noise(n, rng, 6))) * d.env_points(n, [(0, 0), (0.4, 1), (1.4, 0.6), (dur, 0)])
    sub = chirp_tone(1.0, 60, 30, 0.4, 0.05)
    return _finish(room(mix((norm(rev), 0.5, 0), (norm(drone), 0.4, 0), (norm(whisper), 0.25, 0), (sub, 0.5, 0.95)), rng, 1.2, 0.25), 0.3)


def spell_radiant(rng, v):
    dur = 2.0
    n = n_of(dur)
    choir = np.zeros(n)
    for nm in ("D5", "F#5", "A5", "D6"):
        choir += d.pad_to(ins.choir_voice(d.note_hz(nm), 1.2, 0.8, rng, attack=0.25, release=0.7), n)
    choir = d.spectral(choir, lambda f: d.formants(f, d.VOWELS["a"], 0.03) * d.lp(f, 8000))
    bells = mix(*[(d.bell(d.note_hz(nm), 1.6, rng, kind="chime", decay=0.6), 0.5, 0.05 + i * 0.06)
                  for i, nm in enumerate(("A5", "D6", "F#6", "A6"))])
    rise = whoosh(rng, 0.6, 1500, 7000, 6000, 0.55, q=1.0)
    return _finish(room(mix((norm(choir), 0.6, 0), (bells, 0.4, 0.1), (norm(rise), 0.15, 0), (sparkle(rng, 1.3, 35, 5000, 11000, 0.2), 0.15, 0.15)),
                        rng, 1.5, 0.3), 0.3)


def spell_force(rng, v):
    sub = chirp_tone(0.6, 160, 40, 0.18, 0.003)
    press = whoosh(rng, 0.5, 120, 600, 200, 0.06, q=0.7, rise_pow=1.0)
    ring = np.zeros(n_of(0.8))
    for f in (1180, 1770, 2655):
        ring += d.sine(f * rng.uniform(0.99, 1.01), n_of(0.8)) * d.env_exp(n_of(0.8), 0.18, 0.004)
    x = mix((sub, 1.0, 0), (norm(press), 0.5, 0), (ring, 0.12, 0.01))
    return _finish(room(d.soft_clip(x * 1.2, 1.5), rng, 0.6, 0.15), 0.15)


def spell_psychic(rng, v):
    dur = 1.8
    n = n_of(dur)
    t = tvec(n)
    f = 520 * 2 ** (0.5 * np.sin(TAU * 1.3 * t) + 0.3 * t)
    car = d.sine(f) * d.sine(f * 1.414 + 30 * np.sin(TAU * 7 * t))
    whine = d.sine(d.vibrato(n, 2200, 6.5, 40, rng=rng)) * 0.2
    nz = d.pink(n, rng)
    swirl = d.stft_filter(nz, lambda tt, ff: 0.2 + np.abs(np.sin(TAU * ff[None, :] / (300 + 250 * np.sin(TAU * 0.9 * tt[:, None])))),
                          nfft=1024, hop=256)
    env = d.env_points(n, [(0, 0), (0.3, 1), (1.2, 0.7), (dur, 0)])
    return _finish(room(mix((car * env, 0.5, 0), (whine * env, 1.0, 0), (norm(swirl) * env, 0.25, 0)), rng, 1.2, 0.25), 0.3)


def heal_shimmer(rng, v):
    notes = ["D5", "F#5", "A5", "D6", "F#6"] if v == 0 else ["A4", "C#5", "E5", "A5", "C#6"]
    parts = [(ins.harp(d.note_hz(nm), 1.2, 0.7, rng), 0.5, i * 0.07) for i, nm in enumerate(notes)]
    n = n_of(1.8)
    padx = np.zeros(n)
    for nm in notes[:3]:
        padx += d.pad_to(ins.warm_pad(d.note_hz(nm), 0.8, 0.6, rng, attack=0.3, release=0.8), n)
    parts += [(padx, 0.2, 0.05), (sparkle(rng, 1.3, 30, 4000, 10000, 0.25), 0.2, 0.1)]
    return _finish(room(mix(*parts), rng, 1.3, 0.25), 0.3)


def buff_rise(rng, v):
    dur = 1.0
    n = n_of(dur)
    f0 = [220, 247][v % 2]
    sweep = np.zeros(n)
    for r in (1, 1.25, 1.5):
        sweep += d.saw(f0 * r * 2 ** (np.linspace(0, 1, n)))
    sweep = d.stft_filter(sweep, lambda tt, ff: d.lp(ff[None, :], (400 + 4000 * np.clip(tt / dur, 0, 1) ** 1.5)[:, None], 2), nfft=1024, hop=256)
    sweep *= d.env_points(n, [(0, 0), (0.6, 1), (dur, 0)])
    chime = d.bell(f0 * 8, 1.0, rng, kind="chime", decay=0.4)
    return _finish(room(mix((norm(sweep), 0.5, 0), (chime, 0.4, 0.75)), rng, 0.9, 0.2), 0.25)


def debuff_fall(rng, v):
    dur = 1.1
    n = n_of(dur)
    f0 = [440, 392][v % 2]
    x = np.zeros(n)
    for r in (1, 1.06, 1.414):
        x += d.saw(f0 * r * 2 ** (-1.3 * np.linspace(0, 1, n) ** 0.8))
    x = d.lowpass(x, 1500, 2) * d.env_points(n, [(0, 0), (0.05, 1), (0.7, 0.7), (dur, 0)])
    murk = d.lowpass(d.brown(n, rng), 250, 2) * d.env_points(n, [(0, 0), (0.3, 1), (dur, 0)])
    return _finish(room(mix((norm(x), 0.5, 0), (norm(murk), 0.3, 0)), rng, 0.9, 0.2), 0.25)


def spell_fizzle(rng, v):
    dur = 0.9
    n = n_of(dur)
    sputter = crackle(rng, 0.5, 400, 1500, 8000, env=d.env_points(n_of(0.5), [(0, 1), (0.5, 0.2)]), grain_tau=0.002, amp_spread=3)
    puff = d.stft_filter(rng.standard_normal(n_of(0.6)), lambda tt, ff: d.lp(ff[None, :], (3000 * (0.1 ** np.clip(tt / 0.6, 0, 1)))[:, None], 2),
                         nfft=1024, hop=256) * d.env_points(n_of(0.6), [(0, 0), (0.03, 1), (0.6, 0)])
    tone = d.chirp(0.4, 700, 180) * d.env_exp(n_of(0.4), 0.12, 0.01)
    return _finish(mix((norm(sputter), 0.4, 0), (norm(puff), 0.5, 0.3), (tone, 0.15, 0.3)), 0.1)


def concentration_break(rng, v):
    dur = 1.3
    shards = []
    for k in range(30):
        f = rng.uniform(2500, 9000)
        g = d.modal(n_of(0.5), [f, f * 1.6, f * 2.3], [1, 0.5, 0.3], [rng.uniform(0.05, 0.2), 0.05, 0.03])
        shards.append((g, rng.uniform(0.2, 1.0), abs(rng.normal(0, 0.12))))
    crack = d.band(rng.standard_normal(n_of(0.05)), 2000, 14000, 2) * d.env_exp(n_of(0.05), 0.004)
    whine = d.chirp(dur, 1800, 300) * d.env_points(n_of(dur), [(0, 0), (0.05, 1), (dur, 0)])
    return _finish(room(mix((norm(crack), 0.8, 0), (mix(*shards), 0.25, 0), (whine, 0.12, 0.02)), rng, 0.8, 0.2), 0.2)


# ----------------------------------------------------------------------------------------------- creatures

def _glottal(rng, n, f0_curve, jitter=0.03, subharm=0.3, rough=25.0, rough_depth=0.4) -> np.ndarray:
    f = f0_curve * (1 + jitter * d.smooth_noise(n, rng, 30))
    src = d.saw(f) * 0.6 + d.pulse(f, 0.2) * 0.4
    if subharm > 0:
        src += subharm * d.saw(f * 0.5, phase0=0.25)
    t = tvec(n)
    am = 1 - rough_depth * (0.5 + 0.5 * np.sin(TAU * rough * t + 2 * d.smooth_noise(n, rng, 10)))
    return src * am


def growl(rng, v, size="medium"):
    cfg = {"small": (0.7, 210, 1.35, 0.15, 38, "e"), "medium": (1.4, 95, 0.85, 0.35, 28, "a"), "huge": (2.4, 48, 0.5, 0.5, 18, "o")}[size]
    dur, f0, fscale, sub, rough, vowel = cfg
    dur *= rng.uniform(0.85, 1.15)
    n = n_of(dur)
    t = tvec(n)
    u = t / dur
    contour = f0 * (0.85 + 0.35 * np.sin(np.pi * np.clip(u * 1.2, 0, 1)) ** 0.7 - 0.15 * u) * rng.uniform(0.92, 1.08)
    src = _glottal(rng, n, contour, 0.05, sub, rough * rng.uniform(0.8, 1.2), 0.45)
    breath = rng.standard_normal(n) * 0.35
    s = src + breath
    peaks_a = [(f * fscale, g, q) for f, g, q in d.VOWELS[vowel]]
    peaks_b = [(f * fscale, g, q) for f, g, q in d.VOWELS["u" if vowel != "u" else "o"]]
    a = d.spectral(s, lambda f: d.formants(f, peaks_a, 0.02) * d.lp(f, 5000 * fscale + 1000))
    b = d.spectral(s, lambda f: d.formants(f, peaks_b, 0.02) * d.lp(f, 5000 * fscale + 1000))
    morph = np.clip(u * 1.3 - 0.2, 0, 1)
    voice = a * (1 - morph) + b * morph
    env = d.env_points(n, [(0, 0), (min(0.15, dur * 0.2), 1.0), (dur * 0.6, 0.85), (dur, 0)])
    env *= 0.8 + 0.2 * d.smooth_noise(n, rng, 6)
    out = voice * env
    if size == "huge":
        rumble = d.lowpass(d.brown(n, rng), 90, 2) * env
        out = norm(out) + 0.4 * norm(rumble)
    return _finish(room(out, rng, 0.6 if size != "small" else 0.3, 0.1), 0.1)


def wing_flap(rng, v):
    big = v >= 2
    flaps = [1, 2, 3][v % 3]
    parts = []
    t = 0.0
    for k in range(flaps):
        dur = 0.35 if big else 0.25
        n = n_of(dur)
        whump = d.lowpass(rng.standard_normal(n), 260 if big else 450, 2) * d.env_points(n, [(0, 0), (0.03, 1), (dur, 0)])
        flutter = d.band(rng.standard_normal(n), 400, 2500, 2) * (0.5 + 0.5 * np.sin(TAU * rng.uniform(30, 50) * tvec(n))) \
            * d.env_points(n, [(0, 0), (0.04, 1), (dur * 0.6, 0.3), (dur, 0)])
        air = whoosh(rng, dur + 0.1, 200, 700 if big else 1100, 300, 0.06, q=0.8, rise_pow=1.0)
        parts += [(norm(whump), 1.0, t), (norm(flutter), 0.25, t), (norm(air), 0.3, t)]
        t += rng.uniform(0.32, 0.4) if big else rng.uniform(0.22, 0.28)
    return _finish(room(mix(*parts), rng, 0.5, 0.1), 0.05)


SFX = {
    "ui_hover": ui_hover, "ui_click": ui_click, "ui_toggle": ui_toggle, "ui_panel": ui_panel, "ui_tab": ui_tab,
    "ui_toast": ui_toast, "ui_error": ui_error, "ui_success": ui_success, "ui_notify": ui_notify, "ui_type": ui_type,
    "ui_drag": ui_drag,
    "dice_roll": dice_roll, "dice_roll_many": dice_roll_many, "dice_settle": dice_settle, "dice_crit": dice_crit,
    "dice_fumble": dice_fumble,
    "token_pick": token_pick, "token_place": token_place, "map_ping": map_ping, "ruler_tick": ruler_tick,
    "door_open": door_open, "door_close": door_close, "door_locked": door_locked, "chest_open": chest_open,
    "page_turn": page_turn, "map_unfurl": map_unfurl, "coin_jingle": coin_jingle, "item_equip": item_equip,
    "sword_swing": sword_swing, "sword_hit": sword_hit, "sword_clash": sword_clash, "axe_chop": axe_chop,
    "mace_thud": mace_thud, "bow_draw": bow_draw, "bow_release": bow_release, "arrow_whoosh": arrow_whoosh,
    "arrow_hit": arrow_hit, "shield_block": shield_block, "punch": punch, "crit_impact": crit_impact,
    "miss_whoosh": miss_whoosh, "body_fall": body_fall, "footstep": footstep,
    "spell_fire": spell_fire, "spell_cold": spell_cold, "spell_lightning": spell_lightning, "spell_thunder": spell_thunder,
    "spell_acid": spell_acid, "spell_poison": spell_poison, "spell_necrotic": spell_necrotic, "spell_radiant": spell_radiant,
    "spell_force": spell_force, "spell_psychic": spell_psychic, "heal_shimmer": heal_shimmer, "buff_rise": buff_rise,
    "debuff_fall": debuff_fall, "spell_fizzle": spell_fizzle, "concentration_break": concentration_break,
    "growl": growl, "wing_flap": wing_flap,
}
