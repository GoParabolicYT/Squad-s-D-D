"""Lantern audio DSP toolkit: numpy-only building blocks for the procedural sound generator.

Everything works on float64 arrays at 44.1 kHz. Mono signals have shape (n,), stereo (n, 2).
Filters are applied in the frequency domain (zero-phase magnitude responses), which is fast in numpy
and, on a loop-length buffer, circular: a loop filtered with `loop=True` stays seamless.
"""
from __future__ import annotations

import math

import numpy as np

SR = 44100
NYQ = SR / 2
TAU = 2.0 * math.pi


# ----------------------------------------------------------------------------------------------- basics

def n_of(seconds: float) -> int:
    return max(1, int(round(seconds * SR)))


def tvec(n: int) -> np.ndarray:
    return np.arange(n) / SR


def db(x: float) -> float:
    return 10 ** (x / 20.0)


def midi_hz(m: float) -> float:
    return 440.0 * 2 ** ((m - 69) / 12.0)


_NOTE = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def note_midi(name: str) -> int:
    """'C4' = 60, 'Bb3' = 58, 'F#5' = 78."""
    letter = name[0].upper()
    rest = name[1:]
    acc = 0
    while rest and rest[0] in "#b":
        acc += 1 if rest[0] == "#" else -1
        rest = rest[1:]
    return 12 * (int(rest) + 1) + _NOTE[letter] + acc


def note_hz(name: str) -> float:
    return midi_hz(note_midi(name))


def fast_len(n: int) -> int:
    """Smallest 2^a * 3^b * 5^c >= n (FFT-friendly)."""
    best = 1 << (n - 1).bit_length()
    p5 = 1
    while p5 < best:
        p35 = p5
        while p35 < best:
            p = p35
            while p < n:
                p *= 2
            best = min(best, p)
            p35 *= 3
        p5 *= 5
    return best


def mono(x: np.ndarray) -> np.ndarray:
    return x.mean(axis=1) if x.ndim == 2 else x


def stereo(x: np.ndarray) -> np.ndarray:
    return x if x.ndim == 2 else np.stack([x, x], axis=1)


def pan(x: np.ndarray, p: float) -> np.ndarray:
    """Constant-power pan of a mono signal, p in [-1, 1]."""
    th = (np.clip(p, -1, 1) + 1) * math.pi / 4
    return np.stack([x * math.cos(th), x * math.sin(th)], axis=1) * math.sqrt(2)


def place(buf: np.ndarray, x: np.ndarray, at: int, gain: float = 1.0, loop: bool = False) -> None:
    """Mix x into buf starting at sample `at` (wrapping around when loop=True)."""
    n = len(buf)
    if len(x) == 0:
        return
    if buf.ndim == 2 and x.ndim == 1:
        x = stereo(x)
    if loop:
        at %= n
        pos = 0
        while pos < len(x):
            start = (at + pos) % n
            take = min(len(x) - pos, n - start)
            buf[start:start + take] += x[pos:pos + take] * gain
            pos += take
    else:
        if at >= n:
            return
        if at < 0:
            x = x[-at:]
            at = 0
        take = min(len(x), n - at)
        buf[at:at + take] += x[:take] * gain


def fold(x: np.ndarray, length: int) -> np.ndarray:
    """Wrap everything past `length` back onto the start, so the result loops seamlessly."""
    out = np.zeros((length,) + x.shape[1:])
    for i in range(0, len(x), length):
        seg = x[i:i + length]
        out[:len(seg)] += seg
    return out


def fade(x: np.ndarray, fin: float = 0.0, fout: float = 0.0) -> np.ndarray:
    """Raised-cosine fade in/out (seconds)."""
    x = x.copy()
    n = len(x)
    a = min(n, n_of(fin)) if fin > 0 else 0
    b = min(n, n_of(fout)) if fout > 0 else 0
    if a > 1:
        w = 0.5 - 0.5 * np.cos(np.linspace(0, math.pi, a))
        x[:a] *= w if x.ndim == 1 else w[:, None]
    if b > 1:
        w = 0.5 + 0.5 * np.cos(np.linspace(0, math.pi, b))
        x[-b:] *= w if x.ndim == 1 else w[:, None]
    return x


def pad_to(x: np.ndarray, n: int) -> np.ndarray:
    if len(x) >= n:
        return x[:n]
    return np.concatenate([x, np.zeros((n - len(x),) + x.shape[1:])])


def concat(*parts: np.ndarray) -> np.ndarray:
    return np.concatenate(parts)


def normalize_peak(x: np.ndarray, peak: float = 0.9) -> np.ndarray:
    m = np.max(np.abs(x))
    return x * (peak / m) if m > 0 else x


def soft_clip(x: np.ndarray, drive: float = 1.0) -> np.ndarray:
    return np.tanh(x * drive) / math.tanh(drive)


def remove_dc(x: np.ndarray) -> np.ndarray:
    return x - x.mean(axis=0)


# --------------------------------------------------------------------------------------------- envelopes

def env_exp(n: int, tau: float, attack: float = 0.0) -> np.ndarray:
    t = tvec(n)
    e = np.exp(-t / max(tau, 1e-4))
    if attack > 0:
        a = np.clip(t / attack, 0, 1)
        e *= np.sin(a * math.pi / 2) ** 2
    return e


def env_adsr(n: int, a: float, d: float, s: float, r: float, hold: float | None = None) -> np.ndarray:
    """Smooth ADSR; `hold` is the gate length in seconds (default: until the release must start)."""
    t = tvec(n)
    total = n / SR
    gate = total - r if hold is None else hold
    gate = max(gate, 1e-3)
    e = np.where(t < a, np.sin(np.clip(t / max(a, 1e-4), 0, 1) * math.pi / 2) ** 2,
                 s + (1 - s) * np.exp(-(t - a) / max(d, 1e-4)))
    level_at_gate = np.interp(gate, t, e) if gate < total else e[-1]
    rel = np.clip((t - gate) / max(r, 1e-4), 0, 1)
    e = np.where(t < gate, e, level_at_gate * (0.5 + 0.5 * np.cos(rel * math.pi)))
    return e


def env_points(n: int, pts: list[tuple[float, float]]) -> np.ndarray:
    """Piecewise-linear envelope from (seconds, level) points."""
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    return np.interp(tvec(n), xs, ys)


def smooth_noise(n: int, rng: np.random.Generator, rate_hz: float, loop: bool = False) -> np.ndarray:
    """Slow random wobble in [-1, 1]-ish: low-passed noise (circular when loop=True)."""
    w = rng.standard_normal(n)
    y = spectral(w, lambda f: lp(f, rate_hz, 2), loop=loop)
    s = np.std(y)
    return y / (s * 2.5) if s > 0 else y


def periodic_lfo(n: int, cycles: int, phase: float = 0.0) -> np.ndarray:
    """A sine that completes a whole number of cycles over n samples (loop-safe)."""
    return np.sin(TAU * cycles * np.arange(n) / n + phase)


# ------------------------------------------------------------------------------------ magnitude responses

def lp(f: np.ndarray, fc: float, order: float = 2) -> np.ndarray:
    return 1.0 / np.sqrt(1.0 + (f / fc) ** (2 * order))


def hp(f: np.ndarray, fc: float, order: float = 2) -> np.ndarray:
    with np.errstate(divide="ignore"):
        r = np.where(f > 0, fc / np.maximum(f, 1e-9), 1e9)
    return 1.0 / np.sqrt(1.0 + r ** (2 * order))


def bp(f: np.ndarray, fc: float, q: float = 1.0) -> np.ndarray:
    ff = np.maximum(f, 1e-6)
    return 1.0 / np.sqrt(1.0 + (q * (ff / fc - fc / ff)) ** 2)


def peak(f: np.ndarray, fc: float, gain_db: float, q: float = 1.0) -> np.ndarray:
    return 10 ** (gain_db * bp(f, fc, q) ** 2 / 20.0)


def low_shelf(f: np.ndarray, fc: float, gain_db: float) -> np.ndarray:
    return 10 ** (gain_db / (1.0 + (f / fc) ** 2) / 20.0)


def high_shelf(f: np.ndarray, fc: float, gain_db: float) -> np.ndarray:
    ff = np.maximum(f, 1e-6)
    return 10 ** (gain_db / (1.0 + (fc / ff) ** 2) / 20.0)


def tilt(f: np.ndarray, db_per_oct: float, ref: float = 1000.0) -> np.ndarray:
    ff = np.maximum(f, 20.0)
    return 10 ** (db_per_oct * np.log2(ff / ref) / 20.0)


def formants(f: np.ndarray, peaks: list[tuple[float, float, float]], floor: float = 0.02) -> np.ndarray:
    """Sum of resonances [(freq, gain, q), ...] over a small floor: a vowel/body filter."""
    g = np.full_like(f, floor, dtype=float)
    for fc, gain, q in peaks:
        g = g + gain * bp(f, fc, q) ** 2
    return g


VOWELS = {
    # (F1, F2, F3, F4) roughly for an adult "ah", "oh", "oo", "eh", "ee" with relative gains
    "a": [(730, 1.0, 6), (1090, 0.6, 9), (2440, 0.25, 12), (3400, 0.12, 14)],
    "o": [(570, 1.0, 6), (840, 0.55, 8), (2410, 0.15, 12), (3300, 0.08, 14)],
    "u": [(300, 1.0, 5), (870, 0.35, 8), (2240, 0.08, 12), (3300, 0.04, 14)],
    "e": [(530, 1.0, 6), (1840, 0.5, 10), (2480, 0.25, 12), (3500, 0.1, 14)],
    "i": [(270, 1.0, 5), (2290, 0.4, 10), (3010, 0.25, 12), (3700, 0.1, 14)],
}


# --------------------------------------------------------------------------------------- spectral filter

def spectral(x: np.ndarray, gain_fn, loop: bool = False, pad: int | None = None) -> np.ndarray:
    """Apply a zero-phase magnitude response gain_fn(freqs) to x.

    loop=True filters circularly (the result tiles seamlessly). Otherwise x is zero-padded so the
    filter's ring doesn't wrap around; the ring past the end is dropped (callers fade the tail).
    """
    x = np.asarray(x, dtype=float)
    n = len(x)
    if loop:
        size = n
    else:
        size = fast_len(n + (pad if pad is not None else min(n, SR // 2)))
    spec = np.fft.rfft(x, size, axis=0)
    f = np.fft.rfftfreq(size, 1.0 / SR)
    g = np.asarray(gain_fn(f), dtype=float)
    if x.ndim == 2:
        g = g[:, None]
    y = np.fft.irfft(spec * g, size, axis=0)
    return y[:n]


def lowpass(x, fc, order=2, loop=False):
    return spectral(x, lambda f: lp(f, fc, order), loop)


def highpass(x, fc, order=2, loop=False):
    return spectral(x, lambda f: hp(f, fc, order), loop)


def bandpass(x, fc, q=1.0, loop=False):
    return spectral(x, lambda f: bp(f, fc, q), loop)


def band(x, lo, hi, order=2, loop=False):
    return spectral(x, lambda f: hp(f, lo, order) * lp(f, hi, order), loop)


def eq(x, loop=False, **kw):
    """Quick EQ: eq(x, hp=80, lp=6000, peaks=[(fc, db, q)], lowshelf=(fc, db), highshelf=(fc, db))."""
    def g(f):
        out = np.ones_like(f)
        if "hp" in kw:
            out *= hp(f, kw["hp"], kw.get("hp_order", 2))
        if "lp" in kw:
            out *= lp(f, kw["lp"], kw.get("lp_order", 2))
        for fc, gdb, q in kw.get("peaks", []):
            out *= peak(f, fc, gdb, q)
        if "lowshelf" in kw:
            out *= low_shelf(f, *kw["lowshelf"])
        if "highshelf" in kw:
            out *= high_shelf(f, *kw["highshelf"])
        if "tilt" in kw:
            out *= tilt(f, kw["tilt"])
        return out
    return spectral(x, g, loop)


def stft_filter(x: np.ndarray, gain_fn, loop: bool = False, nfft: int = 2048, hop: int = 512,
                chunk: int = 400) -> np.ndarray:
    """Time-varying filter: gain_fn(times[frames], freqs[bins]) -> gains (frames, bins).

    Hann analysis/synthesis windows at 75 % overlap; processed in chunks of frames to cap memory.
    """
    x = np.asarray(x, dtype=float)
    if x.ndim == 2:
        return np.stack([stft_filter(x[:, c], gain_fn, loop, nfft, hop, chunk) for c in range(x.shape[1])], 1)
    n = len(x)
    if loop:
        reps = int(math.ceil(nfft / n)) + 1
        big = np.tile(x, reps * 2 + 1)
        xp = big[reps * n - nfft: reps * n + n + nfft]
    else:
        xp = np.concatenate([np.zeros(nfft), x, np.zeros(nfft)])
    win = 0.5 - 0.5 * np.cos(TAU * np.arange(nfft) / nfft)
    nframes = 1 + (len(xp) - nfft) // hop
    out = np.zeros(len(xp))
    freqs = np.fft.rfftfreq(nfft, 1.0 / SR)
    for c0 in range(0, nframes, chunk):
        c1 = min(nframes, c0 + chunk)
        starts = hop * np.arange(c0, c1)
        idx = starts[:, None] + np.arange(nfft)[None, :]
        frames = xp[idx] * win
        spec = np.fft.rfft(frames, axis=1)
        times = (starts + nfft / 2 - nfft) / SR
        if loop:
            times = np.mod(times, n / SR)
        g = gain_fn(times, freqs)
        y = np.fft.irfft(spec * g, nfft, axis=1) * win
        for i, s in enumerate(starts):
            out[s:s + nfft] += y[i]
    out /= 1.5  # sum of hann^2 at 75 % overlap
    return out[nfft:nfft + n]


# --------------------------------------------------------------------------------------------- oscillators

def phase_cycles(freq, n: int | None = None, phase0: float = 0.0) -> np.ndarray:
    """Running phase in cycles for a constant or per-sample frequency."""
    if np.isscalar(freq):
        return phase0 + np.arange(n) * (freq / SR)
    f = np.asarray(freq, dtype=float)
    return phase0 + np.concatenate([[0.0], np.cumsum(f[:-1])]) / SR


def loopf(freq, n: int | None = None):
    """Scale a frequency (scalar with n, or per-sample array) by a hair so a whole number of cycles fits
    the buffer: an oscillator over a loop then meets its own start with no phase jump."""
    if np.isscalar(freq):
        cycles = freq * n / SR
        return round(cycles) / (n / SR) if cycles >= 0.5 else freq
    f = np.asarray(freq, dtype=float)
    cycles = f.sum() / SR
    return f * (max(1, round(cycles)) / cycles)


def sine(freq, n: int | None = None, phase0: float = 0.0) -> np.ndarray:
    return np.sin(TAU * phase_cycles(freq, n, phase0))


def saw(freq, n: int | None = None, phase0: float = 0.0) -> np.ndarray:
    """Band-limited (polyBLEP) sawtooth in [-1, 1]."""
    ph = phase_cycles(freq, n, phase0)
    inc = (np.full(len(ph), freq / SR) if np.isscalar(freq) else np.asarray(freq) / SR)
    inc = np.maximum(inc, 1e-9)
    p = np.mod(ph, 1.0)
    y = 2.0 * p - 1.0
    m1 = p < inc
    t1 = p[m1] / inc[m1]
    y[m1] -= t1 + t1 - t1 * t1 - 1.0
    m2 = p > 1.0 - inc
    t2 = (p[m2] - 1.0) / inc[m2]
    y[m2] -= t2 * t2 + t2 + t2 + 1.0
    return y


def pulse(freq, width: float = 0.5, n: int | None = None, phase0: float = 0.0) -> np.ndarray:
    a = saw(freq, n, phase0)
    b = saw(freq, n, phase0 + width)
    return (a - b) * 0.5


def triangle(freq, n: int | None = None, phase0: float = 0.0) -> np.ndarray:
    p = np.mod(phase_cycles(freq, n, phase0 + 0.25), 1.0)
    return 4.0 * np.abs(p - 0.5) - 1.0


def white(n: int, rng: np.random.Generator) -> np.ndarray:
    return rng.standard_normal(n)


def colored(n: int, rng: np.random.Generator, slope_db_oct: float, loop: bool = False) -> np.ndarray:
    """Noise with a spectral slope: -3 dB/oct pink, -6 brown, +3 blue. Unit RMS."""
    w = rng.standard_normal(n)
    y = spectral(w, lambda f: tilt(f, slope_db_oct, 500.0) * hp(f, 15, 1), loop=loop)
    return y / (np.std(y) + 1e-12)


def pink(n, rng, loop=False):
    return colored(n, rng, -3.0, loop)


def brown(n, rng, loop=False):
    return colored(n, rng, -6.0, loop)


def vibrato(n: int, f0: float, rate: float, depth_cents: float, delay: float = 0.0,
            rng: np.random.Generator | None = None, drift_cents: float = 0.0) -> np.ndarray:
    t = tvec(n)
    ramp = np.clip((t - delay) / 0.4, 0, 1) if delay > 0 else np.ones(n)
    ph = rng.uniform(0, TAU) if rng is not None else 0.0
    cents = depth_cents * ramp * np.sin(TAU * rate * t + ph)
    if rng is not None and drift_cents > 0:
        cents = cents + drift_cents * smooth_noise(n, rng, 1.5)
    return f0 * 2 ** (cents / 1200.0)


# ------------------------------------------------------------------------------------------ synthesis

def modal(n: int, freqs, amps, taus, phases=None) -> np.ndarray:
    """Sum of exponentially decaying sinusoids (modal synthesis). Partials above ~19 kHz are skipped."""
    t = tvec(n)
    out = np.zeros(n)
    for i, (f, a, tau) in enumerate(zip(freqs, amps, taus)):
        if f <= 0 or f > 19000 or a == 0:
            continue
        ph = 0.0 if phases is None else phases[i]
        out += a * np.sin(TAU * f * t + ph) * np.exp(-t / max(tau, 1e-4))
    return fade(out, 0, max(0.03, 0.25 * n / SR))


def pluck(f0: float, dur: float, rng: np.random.Generator, decay: float = 2.5, bright: float = 0.5,
          pos: float = 0.18, inharm: float = 0.00008, partials: int = 32, pick_noise: float = 0.03,
          damp_hf: float = 1.0) -> np.ndarray:
    """Additive plucked string (harp, lute, guitar): harmonic partials whose decay shortens with
    frequency, a pluck-position comb, slight stiffness, and a tiny pick noise."""
    n = n_of(dur)
    t = tvec(n)
    out = np.zeros(n)
    kmax = int(min(partials, (NYQ * 0.85) / f0))
    for k in range(1, kmax + 1):
        fk = f0 * k * math.sqrt(1 + inharm * k * k)
        comb = abs(math.sin(math.pi * k * pos)) + 0.05
        amp = comb / (k ** (2.0 - bright))
        tau = decay / (1.0 + damp_hf * (k - 1) * 0.35 * (fk / 1200.0 + 0.3))
        ph = rng.uniform(-0.2, 0.2)
        out += amp * np.sin(TAU * fk * t + ph) * np.exp(-t / tau)
    out -= out[0] * np.exp(-t / 0.002)  # start at zero without a step
    if pick_noise > 0:
        m = min(n, n_of(0.012))
        burst = rng.standard_normal(m) * np.exp(-np.arange(m) / (m / 5))
        burst = band(burst, f0 * 2, min(9000, f0 * 16 + 2000), 1)
        out[:m] += burst * pick_noise
    a = min(n, n_of(0.003))
    out[:a] *= np.linspace(0, 1, a)
    return out


def ks_pluck(f0: float, dur: float, rng: np.random.Generator, damping: float = 0.996, bright: float = 0.5) -> np.ndarray:
    """Karplus-Strong plucked string, vectorised one period at a time."""
    n = n_of(dur)
    period = SR / f0
    N = int(period - 0.5)
    frac = period - 0.5 - N
    h = np.convolve([0.5, 0.5], [1 - frac, frac])  # averaging loop filter + fractional delay
    h = h * damping
    y = np.zeros(n + N + 3)
    exc = rng.uniform(-1, 1, N + 3)
    exc = spectral(exc, lambda f: lp(f, 1500 + 8000 * bright, 1), pad=0) if N + 3 > 8 else exc
    y[:N + 3] = exc
    pos = N + 3
    while pos < len(y):
        end = min(len(y), pos + N)
        idx = np.arange(pos, end)
        y[pos:end] = h[0] * y[idx - N] + h[1] * y[idx - N - 1] + h[2] * y[idx - N - 2]
        pos = end
    out = y[N + 3:N + 3 + n]
    out = out - np.mean(out)
    return fade(out, 0.002, 0.01)


def fm(n: int, fc, ratio: float, index, rng: np.random.Generator | None = None) -> np.ndarray:
    """Two-operator FM: carrier fc (scalar/array), modulator fc*ratio, index (scalar/array)."""
    fcarr = np.full(n, fc, dtype=float) if np.isscalar(fc) else np.asarray(fc, dtype=float)
    mod = np.sin(TAU * phase_cycles(fcarr * ratio))
    return np.sin(TAU * phase_cycles(fcarr) + np.asarray(index) * mod)


def bell(f0: float, dur: float, rng: np.random.Generator, kind: str = "chime", bright: float = 1.0,
         decay: float = 2.0) -> np.ndarray:
    """Additive bells: 'chime' (tubular-ish), 'church' (minor-third bell), 'glock' (bar), 'bowl'."""
    tables = {
        "chime": ([1.0, 2.756, 5.404, 8.933, 13.34], [1.0, 0.5, 0.25, 0.12, 0.05], [1.0, 0.6, 0.35, 0.2, 0.12]),
        "church": ([0.5, 1.0, 1.183, 1.506, 2.0, 2.514, 2.662, 3.011, 4.166],
                   [0.6, 1.0, 0.5, 0.35, 0.4, 0.2, 0.18, 0.12, 0.06],
                   [1.6, 1.0, 0.8, 0.7, 0.55, 0.45, 0.4, 0.35, 0.25]),
        "glock": ([1.0, 2.71, 5.15, 8.43], [1.0, 0.12, 0.04, 0.015], [1.0, 0.35, 0.2, 0.12]),
        "bowl": ([1.0, 2.71, 4.95, 7.6], [1.0, 0.45, 0.2, 0.08], [1.0, 0.8, 0.6, 0.4]),
        "celesta": ([1.0, 2.0, 3.98, 6.1], [1.0, 0.08, 0.05, 0.01], [1.0, 0.3, 0.15, 0.1]),
    }
    ratios, amps, taus = tables[kind]
    n = n_of(dur)
    det = [r * (1 + rng.uniform(-0.0015, 0.0015)) for r in ratios]
    freqs = [f0 * r for r in det]
    amps2 = [a * (bright ** i) for i, a in enumerate(amps)]
    taus2 = [decay * tt for tt in taus]
    out = modal(n, freqs, amps2, taus2)
    # a little beating on the main partial makes metal sound alive
    out += 0.25 * amps2[0] * np.sin(TAU * freqs[0] * 1.0021 * tvec(n)) * np.exp(-tvec(n) / taus2[0])
    a = min(n, n_of(0.002))
    out[:a] *= np.linspace(0, 1, a)
    return fade(out, 0, max(0.03, 0.25 * n / SR))


def drum(dur: float, rng: np.random.Generator, f_start: float, f_end: float, sweep: float = 0.05,
         decay: float = 0.4, noise: float = 0.3, noise_lo: float = 200, noise_hi: float = 5000,
         noise_decay: float = 0.04, modes: list[float] | None = None, mode_amp: float = 0.25,
         click: float = 0.0) -> np.ndarray:
    """Membrane drum: pitch-swept fundamental + membrane modes + filtered noise slap."""
    n = n_of(dur)
    t = tvec(n)
    f = f_end + (f_start - f_end) * np.exp(-t / max(sweep, 1e-4))
    body = np.sin(TAU * phase_cycles(f)) * np.exp(-t / decay)
    if modes:
        for i, r in enumerate(modes):
            body += mode_amp / (i + 1) ** 0.6 * np.sin(TAU * phase_cycles(f * r)) * np.exp(-t / (decay * 0.45 / (i + 1) ** 0.5))
    nz = band(rng.standard_normal(n), noise_lo, noise_hi, 2) * np.exp(-t / noise_decay)
    out = body + noise * nz / (np.std(nz[:n_of(noise_decay)]) + 1e-9) * 0.3
    if click > 0:
        m = min(n, 40)
        out[:m] += click * rng.standard_normal(m) * np.linspace(1, 0, m)
    a = min(n, 12)
    out[:a] *= np.linspace(0, 1, a)
    return fade(out, 0, max(0.02, 0.2 * n / SR))


def noise_burst(dur: float, rng: np.random.Generator, lo: float, hi: float, attack: float = 0.002,
                decay: float = 0.05, order: float = 2) -> np.ndarray:
    n = n_of(dur)
    x = band(rng.standard_normal(n), lo, hi, order)
    return x * env_exp(n, decay, attack) / (np.std(x) + 1e-9) * 0.3


def chirp(dur: float, f0: float, f1: float, curve: float = 1.0, shape: str = "exp") -> np.ndarray:
    """Sine sweep from f0 to f1; curve > 1 bends the sweep late, < 1 early."""
    n = n_of(dur)
    u = np.linspace(0, 1, n) ** curve
    if shape == "exp" and f0 > 0 and f1 > 0:
        f = f0 * (f1 / f0) ** u
    else:
        f = f0 + (f1 - f0) * u
    return np.sin(TAU * phase_cycles(f))


def grains(n: int, rng: np.random.Generator, rate: float, make, loop: bool = False,
           rate_env: np.ndarray | None = None, stereo_spread: float = 0.0) -> np.ndarray:
    """Scatter events made by make(rng) -> mono array at a Poisson rate (per second).

    rate_env (n,) scales the rate over time. stereo_spread > 0 returns stereo with random pans.
    """
    out = np.zeros((n, 2)) if stereo_spread > 0 else np.zeros(n)
    tpos = 0.0
    dur = n / SR
    while True:
        tpos += rng.exponential(1.0 / rate)
        if tpos >= dur:
            break
        if rate_env is not None:
            if rng.uniform() > rate_env[min(n - 1, int(tpos * SR))]:
                continue
        g = make(rng)
        # zero-phase filtering inside make() can leave an event starting off zero: ease every edge
        g = fade(g, 0.001, min(0.005, len(g) / SR / 4))
        if stereo_spread > 0:
            g = pan(g, rng.uniform(-stereo_spread, stereo_spread))
        place(out, g, int(tpos * SR), 1.0, loop)
    return out


# ---------------------------------------------------------------------------------------------- reverb

def make_ir(rng: np.random.Generator, rt60: float = 2.0, length: float | None = None, predelay: float = 0.012,
            hf_damp: float = 0.55, lowcut: float = 90.0, highcut: float = 11000.0, early: int = 10,
            early_gain: float = 0.5, width: float = 1.0) -> np.ndarray:
    """Synthetic stereo room/hall impulse response: early reflections + a dense noise tail whose
    decay time shortens with frequency (like air and soft surfaces). Freeverb's character without
    its sample-by-sample loops."""
    length = length or min(rt60 * 1.25, 6.0)
    n = n_of(length)
    t = tvec(n)
    centers = [63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    noise = rng.standard_normal((n, 2))
    if width < 1.0:
        mid = noise.mean(axis=1, keepdims=True)
        noise = mid + (noise - mid) * width
    size = fast_len(n)
    spec = np.fft.rfft(noise, size, axis=0)
    f = np.fft.rfftfreq(size, 1.0 / SR)
    lf = np.log2(np.maximum(f, 1.0))
    tail = np.zeros((n, 2))
    lc = np.log2(centers)
    for i, c in enumerate(centers):
        # triangular weights in log-frequency that sum to one across bands
        lo = lc[i - 1] if i > 0 else lc[i] - 10
        hi = lc[i + 1] if i < len(lc) - 1 else lc[i] + 10
        w = np.where(lf <= lc[i], np.clip((lf - lo) / (lc[i] - lo), 0, 1), np.clip((hi - lf) / (hi - lc[i]), 0, 1))
        octs = math.log2(c / 500.0)
        rt = rt60 * (1.0 - hf_damp * min(1.0, max(0.0, octs / 5.0))) * (1.0 + 0.15 * max(0.0, -octs / 3.0))
        b = np.fft.irfft(spec * w[:, None], size, axis=0)[:n]
        tail += b * np.exp(-6.9078 * t / rt)[:, None]
    tail = spectral(tail, lambda ff: hp(ff, lowcut, 2) * lp(ff, highcut, 2), pad=0)
    onset = np.clip(t / 0.03, 0, 1) ** 1.5
    tail *= onset[:, None]
    ir = np.zeros((n, 2))
    pd = n_of(predelay)
    ir[pd:] += tail[:n - pd]
    for k in range(early):
        d = n_of(predelay + rng.uniform(0.004, 0.075))
        if d < n:
            g = early_gain * rng.uniform(0.3, 1.0) * (1 - k / (early + 1)) * rng.choice([-1, 1])
            ir[d, 0] += g * rng.uniform(0.6, 1.0)
            d2 = min(n - 1, d + rng.integers(0, 40))
            ir[d2, 1] += g * rng.uniform(0.6, 1.0)
    ir /= np.sqrt(np.sum(ir ** 2) / 2) + 1e-12
    return fade(ir, 0, min(0.3, length * 0.2))


def convolve(x: np.ndarray, ir: np.ndarray, loop: bool = False) -> np.ndarray:
    """FFT convolution. Mono or stereo x with stereo ir -> stereo; loop=True is circular (len(ir) <= len(x))."""
    xs = stereo(x)
    n = len(xs)
    m = len(ir)
    if loop:
        if m > n:
            ir = ir[:n]
        size = n
    else:
        size = fast_len(n + m)
    X = np.fft.rfft(xs, size, axis=0)
    H = np.fft.rfft(ir, size, axis=0)
    y = np.fft.irfft(X * H, size, axis=0)
    return y[:n] if loop else y[:n + m - 1]


def reverb(x: np.ndarray, ir: np.ndarray, wet: float = 0.25, dry: float = 1.0, loop: bool = False) -> np.ndarray:
    """Dry + wet mix, stereo out. Not looped: the output is extended by the tail."""
    w = convolve(x, ir, loop)
    d = stereo(x)
    if not loop:
        d = pad_to(d, len(w))
    return d * dry + w * wet


# --------------------------------------------------------------------------------------- loudness (BS.1770)

def _biquad_mag(f: np.ndarray, b, a, fs: float = SR) -> np.ndarray:
    w = TAU * f / fs
    z1 = np.exp(-1j * w)
    z2 = z1 * z1
    return np.abs((b[0] + b[1] * z1 + b[2] * z2) / (a[0] + a[1] * z1 + a[2] * z2))


def k_weight_mag(f: np.ndarray) -> np.ndarray:
    """BS.1770 K-weighting magnitude, from the standard's 48 kHz coefficients at the same physical frequency."""
    shelf = _biquad_mag(f, [1.53512485958697, -2.69169618940638, 1.19839281085285],
                        [1.0, -1.69065929318241, 0.73248077421585], 48000.0)
    hpf = _biquad_mag(f, [1.0, -2.0, 1.0], [1.0, -1.99004745483398, 0.99007225036621], 48000.0)
    return shelf * hpf


def loudness(x: np.ndarray) -> dict:
    """Integrated loudness (LUFS, gated), max momentary (400 ms) and max short-term (3 s), true peak (dBTP)."""
    xs = x if x.ndim == 2 else x[:, None]
    y = spectral(xs, k_weight_mag, pad=n_of(0.5))
    blk = n_of(0.4)
    hop = n_of(0.1)
    n = len(y)
    padded = np.concatenate([y, np.zeros((max(0, blk - n),) + y.shape[1:])]) if n < blk else y
    csum = np.concatenate([np.zeros((1, padded.shape[1])), np.cumsum(padded ** 2, axis=0)])
    starts = np.arange(0, max(1, len(padded) - blk + 1), hop)
    ms = (csum[starts + blk] - csum[starts]) / blk
    zsum = ms.sum(axis=1)
    lk = -0.691 + 10 * np.log10(np.maximum(zsum, 1e-20))
    gated = zsum[lk > -70]
    if len(gated):
        rel = -0.691 + 10 * np.log10(gated.mean()) - 10
        g2 = zsum[(lk > -70) & (lk > rel)]
        integrated = -0.691 + 10 * np.log10(g2.mean()) if len(g2) else -70.0
    else:
        integrated = -70.0
    st = n_of(3.0)
    if len(padded) >= st:
        s_starts = np.arange(0, len(padded) - st + 1, hop)
        sts = ((csum[s_starts + st] - csum[s_starts]) / st).sum(axis=1)
        short_max = float(-0.691 + 10 * np.log10(max(sts.max(), 1e-20)))
    else:
        short_max = float(lk.max())
    return {"integrated": float(integrated), "momentary_max": float(lk.max()), "short_max": short_max,
            "true_peak": true_peak_db(x)}


def true_peak_db(x: np.ndarray) -> float:
    xs = x if x.ndim == 2 else x[:, None]
    n = len(xs)
    size = fast_len(n + 64)
    spec = np.fft.rfft(xs, size, axis=0)
    up = np.fft.irfft(spec, size * 4, axis=0) * 4
    m = float(np.max(np.abs(up)))
    return 20 * math.log10(max(m, 1e-12))


# ------------------------------------------------------------------------------------------------- files

def write_wav(path: str, x: np.ndarray) -> None:
    """32-bit float WAV (mono or stereo) at 44.1 kHz."""
    import struct
    data = np.asarray(x, dtype="<f4")
    ch = 1 if data.ndim == 1 else data.shape[1]
    raw = data.tobytes()
    with open(path, "wb") as fh:
        fh.write(b"RIFF" + struct.pack("<I", 36 + len(raw)) + b"WAVE")
        fh.write(b"fmt " + struct.pack("<IHHIIHH", 16, 3, ch, SR, SR * ch * 4, ch * 4, 32))
        fh.write(b"data" + struct.pack("<I", len(raw)) + raw)


def read_audio(path: str) -> np.ndarray:
    """Decode any audio file to float32 (n, channels) at 44.1 kHz through ffmpeg."""
    import subprocess
    probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=channels",
                            "-of", "csv=p=0", path], capture_output=True, text=True, check=True)
    ch = int(probe.stdout.strip().split(",")[0])
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-acodec", "pcm_f32le", "-ar", str(SR), "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype="<f4").reshape(-1, ch).astype(np.float64)


def limiter(x: np.ndarray, ceiling_db: float = -3.5, lookahead: float = 0.002, release: float = 0.08) -> np.ndarray:
    """Transparent look-ahead peak limiter: the gain dips smoothly just before each peak and recovers over
    `release` seconds, so short impacts can sit as loud as longer sounds without clipping."""
    xs = x if x.ndim == 2 else x[:, None]
    ceil = db(ceiling_db)
    a = np.abs(xs).max(axis=1)
    need = np.minimum(1.0, ceil / (a + 1e-12))
    w = max(2, n_of(lookahead))
    padded = np.concatenate([need, np.ones(w)])
    from numpy.lib.stride_tricks import sliding_window_view
    g = sliding_window_view(padded, w + 1).min(axis=1)[:len(need)]
    # release: rise back towards 1 with a one-pole; falls are immediate (the look-ahead already leads)
    coef = 1.0 - math.exp(-1.0 / (release * SR))
    out = np.empty_like(g)
    cur = 1.0
    gl = g.tolist()
    for i, v in enumerate(gl):
        cur = v if v < cur else cur + (v - cur) * coef
        out[i] = cur
    # smooth the attack corners over the look-ahead window (never above the needed gain at a peak)
    k = np.ones(w) / w
    sm = np.convolve(np.concatenate([np.ones(w - 1) * out[0], out]), k, mode="valid")
    out = np.minimum(out, sm) if len(sm) == len(out) else out
    y = xs * out[:, None]
    y = np.clip(y, -ceil, ceil)
    return y if x.ndim == 2 else y[:, 0]
