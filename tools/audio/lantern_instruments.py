"""Lantern's synthesized instruments, plus the small sequencer the music and stings are written with.

Each instrument renders one note to a mono array (the note plus its natural release). The Song class
places notes on buses, applies per-bus colour (EQ, vowel formants), auto-balances the buses to target
levels, sends them to a synthetic hall, and folds the result to the loop length so it repeats seamlessly.
"""
from __future__ import annotations

import math

import numpy as np

import lantern_dsp as d
from lantern_dsp import SR, TAU

# ------------------------------------------------------------------------------------------ instruments


def harp(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    ring = max(dur + 1.5, 3.2 * (220.0 / f) ** 0.35)
    x = d.pluck(f, ring, rng, decay=2.0 * (220.0 / f) ** 0.4, bright=0.3 + 0.35 * vel, pos=0.28,
                inharm=0.00004, partials=22, pick_noise=0.012, damp_hf=1.1)
    return d.fade(x, 0, 0.25) * vel


def lute(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    ring = max(dur + 0.25, 0.9 * (196.0 / f) ** 0.3)
    x = d.pluck(f, ring, rng, decay=0.75 * (196.0 / f) ** 0.35, bright=0.55 + 0.3 * vel, pos=0.13,
                inharm=0.00015, partials=30, pick_noise=0.05, damp_hf=1.4)
    # the player damps the course at the end of the note
    n = len(x)
    stop = min(n, d.n_of(dur + 0.04))
    rel = np.ones(n)
    tail = n - stop
    if tail > 0:
        rel[stop:] = np.exp(-np.arange(tail) / (0.05 * SR))
    return d.fade(x * rel, 0, 0.05) * vel


def guitar_strum(freqs: list[float], dur: float, vel: float, rng: np.random.Generator, down: bool = True,
                 spread: float = 0.018) -> np.ndarray:
    order = freqs if down else list(reversed(freqs))
    parts = [lute(f, dur, vel * rng.uniform(0.75, 1.0), rng) for f in order]
    n = max(len(p) for p in parts) + d.n_of(spread * len(parts))
    out = np.zeros(n)
    for i, p in enumerate(parts):
        d.place(out, p, d.n_of(i * spread * rng.uniform(0.7, 1.3)))
    return out / math.sqrt(len(parts))


def strings(f: float, dur: float, vel: float, rng: np.random.Generator, attack: float = 0.35,
            release: float = 0.8, voices: int = 3, detune: float = 7.0, vib: float = 9.0) -> np.ndarray:
    """Section strings: detuned band-limited saws with independent slow vibrato (chorus)."""
    n = d.n_of(dur + release)
    out = np.zeros(n)
    for v in range(voices):
        cents = detune * (v - (voices - 1) / 2) / max(1, (voices - 1) / 2) + rng.uniform(-2, 2)
        fv = d.vibrato(n, f * 2 ** (cents / 1200), rng.uniform(4.6, 5.8), vib, delay=0.25, rng=rng, drift_cents=3)
        out += d.saw(fv, phase0=rng.uniform())
    out /= math.sqrt(voices)
    env = d.env_adsr(n, attack, 0.5, 0.85, release, hold=dur)
    # bow noise rides on the attack
    bow = d.band(rng.standard_normal(n), 1500, 6000, 1) * d.env_exp(n, 0.12, 0.02) * 0.06
    return (out * env + bow) * vel


def spiccato(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    """Short bounced-bow string note for ostinatos."""
    n = d.n_of(max(dur, 0.08) + 0.15)
    out = np.zeros(n)
    for v in range(2):
        out += d.saw(f * 2 ** (rng.uniform(-6, 6) / 1200), n, rng.uniform())
    env = d.env_exp(n, 0.09 + 0.25 * min(dur, 0.4), attack=0.006)
    scratch = d.band(rng.standard_normal(n), 2000, 7000, 1) * d.env_exp(n, 0.015) * 0.25
    return (out * env * 0.7 + scratch) * vel


def flute(f: float, dur: float, vel: float, rng: np.random.Generator, breath: float = 0.11,
          vib_depth: float = 14.0) -> np.ndarray:
    """Breathy flute: near-sine tone with weak harmonics, delayed vibrato, breath noise and a soft chiff."""
    rel = 0.16
    n = d.n_of(dur + rel)
    fv = d.vibrato(n, f, rng.uniform(4.8, 5.4), vib_depth, delay=min(0.35, dur * 0.4), rng=rng, drift_cents=2.5)
    ph = TAU * d.phase_cycles(fv)
    tone = np.sin(ph) + 0.22 * np.sin(2 * ph + 0.3) + 0.07 * np.sin(3 * ph + 0.9) + 0.025 * np.sin(4 * ph)
    env = d.env_adsr(n, 0.07, 0.25, 0.88, rel, hold=dur)
    swell = 1.0 + 0.06 * np.sin(TAU * 0.7 * d.tvec(n))
    nz = rng.standard_normal(n)
    air = d.spectral(nz, lambda fr: (d.bp(fr, f, 4.0) + 0.5 * d.bp(fr, f * 2, 3.0) + 0.15 * d.bp(fr, f * 3, 2.0))
                     * d.lp(fr, 4500, 3))
    air = air / (np.std(air) + 1e-9) * breath * 0.6
    chiff = d.spectral(nz, lambda fr: d.bp(fr, f * 3, 1.5) * d.lp(fr, 6000, 2)) * d.env_exp(n, 0.03, 0.004) * 0.08
    return (tone * env * swell + air * env + chiff) * vel * 0.6


def choir_voice(f: float, dur: float, vel: float, rng: np.random.Generator, attack: float = 0.6,
                release: float = 1.0, voices: int = 4) -> np.ndarray:
    """Raw choir source (glottal-ish pulse ensemble); the bus applies vowel formants."""
    n = d.n_of(dur + release)
    out = np.zeros(n)
    for v in range(voices):
        cents = rng.uniform(-12, 12)
        fv = d.vibrato(n, f * 2 ** (cents / 1200), rng.uniform(4.5, 5.6), rng.uniform(10, 22), delay=0.3, rng=rng, drift_cents=5)
        src = 0.65 * d.saw(fv, phase0=rng.uniform()) + 0.35 * d.pulse(fv, 0.3, phase0=rng.uniform())
        amp = 1.0 + 0.08 * d.smooth_noise(n, rng, 3.0)
        out += src * amp
    out /= math.sqrt(voices)
    breath = d.band(rng.standard_normal(n), 800, 6000, 1) * 0.05
    env = d.env_adsr(n, attack, 0.8, 0.9, release, hold=dur)
    return (out + breath) * env * vel


def horn(f: float, dur: float, vel: float, rng: np.random.Generator, release: float = 0.35) -> np.ndarray:
    """Warm brass: saws with a brightness that opens on the attack and with velocity."""
    n = d.n_of(dur + release)
    t = d.tvec(n)
    scoop = 1.0 - 0.012 * np.exp(-t / 0.04)
    out = np.zeros(n)
    for v in range(2):
        fv = d.vibrato(n, f * scoop * 2 ** (rng.uniform(-5, 5) / 1200), 5.0, 6.0, delay=0.4, rng=rng, drift_cents=2)
        out += d.saw(fv, phase0=rng.uniform())
    dark = d.lowpass(out, 350 + 250 * vel, 2)
    bright = d.lowpass(out, 900 + 2200 * vel, 2)
    att = d.env_exp(n, 0.25, 0.03)
    mixc = np.clip(0.35 + 0.65 * att * vel, 0, 1)
    env = d.env_adsr(n, 0.05, 0.4, 0.8, release, hold=dur)
    return (dark * (1 - mixc) + bright * mixc) * env * vel * 0.5


def bowed_bass(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    return d.lowpass(strings(f, dur, vel, rng, attack=0.12, release=0.4, voices=2, detune=4, vib=5), 900, 2)


def pizz(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    x = d.pluck(f, 0.9, rng, decay=0.35, bright=0.3, pos=0.4, partials=16, pick_noise=0.02)
    return d.fade(x, 0, 0.1) * vel


def warm_pad(f: float, dur: float, vel: float, rng: np.random.Generator, attack: float = 1.2,
             release: float = 1.8) -> np.ndarray:
    """Soft triangle/sine pad for the exploration beds."""
    n = d.n_of(dur + release)
    out = np.zeros(n)
    for v in range(3):
        fv = d.vibrato(n, f * 2 ** (rng.uniform(-6, 6) / 1200), rng.uniform(0.15, 0.35), 4, rng=rng)
        out += 0.6 * d.triangle(fv, phase0=rng.uniform()) + 0.4 * d.sine(fv, phase0=rng.uniform())
    env = d.env_adsr(n, attack, 1.0, 0.9, release, hold=dur)
    return out / math.sqrt(3) * env * vel


def bell_note(f: float, dur: float, vel: float, rng: np.random.Generator, kind: str = "celesta",
              decay: float = 1.6) -> np.ndarray:
    x = d.bell(f, max(dur, decay * 2.2), rng, kind=kind, bright=0.6 + 0.4 * vel, decay=decay * (440 / f) ** 0.3)
    mallet = d.band(rng.standard_normal(len(x)), 2000, 9000, 1) * d.env_exp(len(x), 0.004) * 0.08
    return d.fade((x + mallet) * vel, 0.001, 0.2)


def drone(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    n = d.n_of(dur)
    out = np.zeros(n)
    for v, (mult, amp) in enumerate([(1, 1.0), (2, 0.35), (3, 0.12), (1.5, 0.2)]):
        fv = d.vibrato(n, f * mult * 2 ** (rng.uniform(-4, 4) / 1200), rng.uniform(0.05, 0.2), 3, rng=rng)
        out += amp * d.sine(fv, phase0=rng.uniform())
    swell = 0.8 + 0.2 * d.smooth_noise(n, rng, 0.2)
    return d.fade(out * swell * vel, min(2.0, dur / 3), min(2.0, dur / 3))


# ---------------------------------------------------------------------------------------------- drums

def frame_drum(kind: str, vel: float, rng: np.random.Generator) -> np.ndarray:
    """Bodhran / frame drum: 'doum' (open low), 'tak' (rim), 'ka' (muted slap)."""
    if kind == "doum":
        x = d.drum(0.9, rng, 170 * rng.uniform(0.97, 1.03), 82, sweep=0.03, decay=0.32, noise=0.35,
                   noise_lo=100, noise_hi=2500, noise_decay=0.03, modes=[1.59, 2.14, 2.65], mode_amp=0.2)
    elif kind == "tak":
        x = d.drum(0.3, rng, 520 * rng.uniform(0.95, 1.05), 430, sweep=0.01, decay=0.06, noise=0.9,
                   noise_lo=900, noise_hi=8000, noise_decay=0.018, modes=[1.59, 2.3], mode_amp=0.4, click=0.3)
    else:
        x = d.drum(0.25, rng, 260, 200, sweep=0.01, decay=0.05, noise=0.6, noise_lo=400, noise_hi=5000,
                   noise_decay=0.02)
    return x * vel


def taiko(vel: float, rng: np.random.Generator, pitch: float = 1.0) -> np.ndarray:
    x = d.drum(2.2, rng, 95 * pitch, 48 * pitch, sweep=0.06, decay=0.75, noise=0.5, noise_lo=60, noise_hi=1800,
               noise_decay=0.06, modes=[1.59, 2.14, 2.3, 2.65, 2.92], mode_amp=0.25, click=0.2)
    return d.fade(x, 0, 0.4) * vel


def tom(f: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    x = d.drum(1.0, rng, f * 1.6, f, sweep=0.03, decay=0.3, noise=0.35, noise_lo=150, noise_hi=4000,
               noise_decay=0.03, modes=[1.59, 2.14], mode_amp=0.25)
    return d.fade(x, 0, 0.15) * vel


def timpani(f: float, vel: float, rng: np.random.Generator, dur: float = 2.5) -> np.ndarray:
    n = d.n_of(dur)
    t = d.tvec(n)
    x = d.modal(n, [f, f * 1.5, f * 1.98, f * 2.44, f * 2.9], [1.0, 0.6, 0.35, 0.2, 0.1],
                [1.2, 0.9, 0.6, 0.4, 0.3])
    thump = d.lowpass(rng.standard_normal(n), 300, 2) * np.exp(-t / 0.05) * 0.5
    x = x + thump
    x[:20] *= np.linspace(0, 1, 20)
    return d.fade(x, 0, 0.3) * vel


def timpani_roll(f: float, dur: float, vel_from: float, vel_to: float, rng: np.random.Generator) -> np.ndarray:
    n = d.n_of(dur + 2.0)
    out = np.zeros(n)
    tpos = 0.0
    while tpos < dur:
        v = vel_from + (vel_to - vel_from) * (tpos / dur)
        d.place(out, timpani(f, v * rng.uniform(0.8, 1.0) * 0.35, rng, 1.6), d.n_of(tpos))
        tpos += rng.uniform(0.055, 0.07)
    return out


def cymbal_swell(dur: float, rng: np.random.Generator, rev: bool = True) -> np.ndarray:
    n = d.n_of(dur)
    nz = d.band(rng.standard_normal(n), 3000, 14000, 2)
    sh = d.modal(n, [3150, 4420, 5310, 6870, 8120], [0.3] * 5, [3] * 5)
    x = nz / (np.std(nz) + 1e-9) * 0.2 + sh * 0.03
    t = d.tvec(n)
    env = (t / (n / SR)) ** 2.5 if rev else np.exp(-t / 1.2)
    return d.fade(x * env, 0.01, 0.02)


def gong(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    n = d.n_of(dur)
    ratios = [1.0, 1.52, 2.03, 2.48, 2.98, 3.62, 4.4, 5.2]
    freqs = [f * r * rng.uniform(0.99, 1.01) for r in ratios]
    x = d.modal(n, freqs, [1.0, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2, 0.15], [3.0, 2.6, 2.2, 1.8, 1.5, 1.2, 1.0, 0.8])
    shimmer = d.band(rng.standard_normal(n), 2000, 9000, 1) * d.env_exp(n, 1.2, 0.3) * 0.08
    mallet = d.lowpass(rng.standard_normal(n), 400, 2) * d.env_exp(n, 0.03) * 0.3
    return d.fade((x + shimmer + mallet) * vel, 0.002, 0.5)


# --------------------------------------------------------------------------------------------- harmony

_PC = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
_QUAL = {
    "": [0, 4, 7], "m": [0, 3, 7], "dim": [0, 3, 6], "aug": [0, 4, 8], "sus2": [0, 2, 7], "sus4": [0, 5, 7],
    "7": [0, 4, 7, 10], "m7": [0, 3, 7, 10], "maj7": [0, 4, 7, 11], "add9": [0, 4, 7, 14], "madd9": [0, 3, 7, 14],
    "m9": [0, 3, 7, 10, 14], "maj9": [0, 4, 7, 11, 14], "7sus4": [0, 5, 7, 10], "5": [0, 7], "m6": [0, 3, 7, 9],
    "6": [0, 4, 7, 9],
}


def chord(sym: str) -> tuple[int, list[int]]:
    """'Dm' -> (2, [0, 3, 7]); 'Bbmaj7' -> (10, [0, 4, 7, 11]); 'C/G' keeps the root C (bass handled by caller)."""
    sym = sym.split("/")[0]
    root = _PC[sym[0]]
    rest = sym[1:]
    while rest and rest[0] in "#b":
        root += 1 if rest[0] == "#" else -1
        rest = rest[1:]
    return root % 12, _QUAL[rest]


def chord_bass(sym: str) -> int:
    if "/" in sym:
        b = sym.split("/")[1]
        pc = _PC[b[0]] + sum(1 if c == "#" else -1 for c in b[1:] if c in "#b")
        return pc % 12
    return chord(sym)[0]


def voice_lead(prev: list[int] | None, sym: str, voices: int = 4, lo: int = 52, hi: int = 76) -> list[int]:
    """Choose a close voicing of the chord that moves as little as possible from the previous one."""
    root, ivs = chord(sym)
    pcs = sorted({(root + i) % 12 for i in ivs})
    cands = [m for m in range(lo, hi + 1) if m % 12 in pcs]
    best, best_cost = None, 1e9
    import itertools
    for combo in itertools.combinations(cands, voices):
        got = {m % 12 for m in combo}
        need = min(len(pcs), voices)
        if len(got) < need:
            continue
        if any(combo[i + 1] - combo[i] > 9 for i in range(len(combo) - 1)):
            continue
        if any(combo[i + 1] - combo[i] < 2 for i in range(len(combo) - 1)):
            continue
        if prev:
            cost = sum(abs(a - b) for a, b in zip(combo, prev))
        else:
            cost = abs(sum(combo) / voices - (lo + hi) / 2) * voices * 0.5
        if (root % 12) not in got:
            cost += 6
        if cost < best_cost:
            best, best_cost = list(combo), cost
    return best or [lo + p for p in pcs][:voices]


def parse_line(text: str) -> list[tuple[float, float, int | None]]:
    """'D4:1 A4:1.5 G4:.5 r:1 | E4:2' -> [(start_beat, beats, midi|None), ...]. Bars ('|') are cosmetic."""
    out = []
    pos = 0.0
    for tok in text.replace("|", " ").split():
        name, _, beats = tok.partition(":")
        b = float(beats) if beats else 1.0
        if name.lower() not in ("r", "-"):
            out.append((pos, b, d.note_midi(name)))
        pos += b
    return out


def line_length(text: str) -> float:
    return sum(float(tok.partition(":")[2] or 1) for tok in text.replace("|", " ").split())


def parse_prog(text: str, beats_per_bar: float) -> list[tuple[float, float, str]]:
    """'Dm | C | A7:2 Dm:2' -> [(start_beat, beats, symbol), ...]. A bar without durations splits evenly."""
    out = []
    pos = 0.0
    for bar in text.split("|"):
        toks = bar.split()
        if not toks:
            continue
        explicit = [t for t in toks if ":" in t]
        if explicit:
            for t in toks:
                sym, _, b = t.partition(":")
                beats = float(b) if b else beats_per_bar / len(toks)
                out.append((pos, beats, sym))
                pos += beats
        else:
            each = beats_per_bar / len(toks)
            for t in toks:
                out.append((pos, each, t))
                pos += each
    return out


def transpose_line(text: str, semis: int) -> str:
    """Shift every note in a line by semitones (spelled with flats where needed)."""
    names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    out = []
    for tok in text.split():
        if tok == "|":
            out.append(tok)
            continue
        name, sep, beats = tok.partition(":")
        if name.lower() in ("r", "-"):
            out.append(tok)
            continue
        m = d.note_midi(name) + semis
        out.append(f"{names[m % 12]}{m // 12 - 1}{sep}{beats}")
    return " ".join(out)


# ------------------------------------------------------------------------------------------------ song


class Song:
    """A tiny multitrack sequencer. Times are in beats; notes go onto named buses."""

    def __init__(self, bpm: float, bars: int, beats_per_bar: float = 4, seed: int = 1, loop: bool = True,
                 tail: float = 9.0, swing: float = 0.0, humanize: float = 0.007):
        self.bpm = bpm
        self.beat = 60.0 / bpm
        self.bpb = beats_per_bar
        self.bars = bars
        self.loop = loop
        self.length = d.n_of(bars * beats_per_bar * self.beat)
        self.total = self.length + d.n_of(tail)
        self.rng = np.random.default_rng(seed)
        self.buses: dict[str, np.ndarray] = {}
        self.bus_cfg: dict[str, dict] = {}
        self.humanize = humanize
        self.swing = swing

    def bus(self, name: str, level_db: float = -18.0, send: float = 0.25, fx=None, width: float = 1.0) -> None:
        """level_db: the bus's RMS while it plays (auto-balance). send: reverb amount. fx(x)->x on the bus."""
        self.buses[name] = np.zeros((self.total, 2))
        self.bus_cfg[name] = {"level": level_db, "send": send, "fx": fx}

    def sec(self, beats: float) -> float:
        return beats * self.beat

    def at(self, beats: float) -> int:
        b = beats
        if self.swing and (b * 2) % 2 == 1:  # swung off-beat eighths
            b += self.swing * 0.5
        jitter = self.rng.normal(0, self.humanize) if self.humanize else 0.0
        return max(0, d.n_of(b * self.beat + jitter))

    def add(self, bus: str, x: np.ndarray, beats: float, gain: float = 1.0, pan_pos: float = 0.0, exact: bool = False) -> None:
        y = d.pan(x, pan_pos) if x.ndim == 1 else x
        pos = d.n_of(beats * self.beat) if exact else self.at(beats)
        d.place(self.buses[bus], y, pos, gain, loop=False)

    def note(self, bus: str, inst, beats: float, dur_beats: float, pitch, vel: float = 0.8, pan_pos: float = 0.0,
             **kw) -> None:
        if isinstance(pitch, str):
            f = d.note_hz(pitch)
        elif pitch < 140:
            f = d.midi_hz(pitch)
        else:
            f = float(pitch)
        v = float(np.clip(vel * self.rng.uniform(0.92, 1.06), 0.05, 1.2))
        x = inst(f, self.sec(dur_beats), v, self.rng, **kw)
        self.add(bus, x, beats, 1.0, pan_pos)

    def line(self, bus: str, inst, text: str, start: float, vel: float = 0.8, pan_pos: float = 0.0,
             octave: int = 0, legato: float = 1.0, accent_first: float = 0.0, **kw) -> None:
        for i, (b, length, m) in enumerate(parse_line(text)):
            if m is None:
                continue
            v = vel * (1 + (accent_first if b % self.bpb == 0 else 0))
            self.note(bus, inst, start + b, length * legato, m + 12 * octave, v, pan_pos, **kw)

    def render(self, ir: np.ndarray | None = None, master_db: float = -16.0) -> np.ndarray:
        """Mix the buses. Loop songs fold to the exact loop length (everything circular)."""
        mix = None
        send_sum = None
        for name, buf in self.buses.items():
            cfg = self.bus_cfg[name]
            x = d.fold(buf, self.length) if self.loop else buf
            if cfg["fx"] is not None:
                x = cfg["fx"](x, self.loop)
            act = _active_rms(x)
            if act <= 0:
                continue
            x = x * (d.db(cfg["level"]) / act)
            mix = x if mix is None else mix + x
            if cfg["send"] > 0:
                s = x * cfg["send"]
                send_sum = s if send_sum is None else send_sum + s
        assert mix is not None
        if ir is not None and send_sum is not None:
            wet = d.convolve(send_sum, ir, loop=self.loop)
            if not self.loop:
                mix = d.pad_to(mix, len(wet))
            mix = mix + wet[:len(mix)]
        mix = d.remove_dc(mix)
        rms = math.sqrt(np.mean(mix ** 2))
        return mix * (d.db(master_db) / rms)


def _active_rms(x: np.ndarray) -> float:
    """RMS over the parts where the bus actually plays (100 ms frames within 30 dB of its loudest)."""
    m = d.mono(x)
    hop = d.n_of(0.1)
    k = len(m) // hop
    if k == 0:
        return float(np.sqrt(np.mean(m ** 2)))
    fr = np.sqrt(np.mean(m[:k * hop].reshape(k, hop) ** 2, axis=1))
    top = fr.max()
    if top <= 0:
        return 0.0
    act = fr[fr > top * 10 ** (-30 / 20)]
    return float(np.sqrt(np.mean(act ** 2)))


def vowel_fx(vowel: str = "a", lp_hz: float = 6000.0, mix_vowel: str | None = None, mix: float = 0.0):
    def fx(x: np.ndarray, loop: bool) -> np.ndarray:
        def g(f):
            a = d.formants(f, d.VOWELS[vowel], 0.03)
            if mix_vowel:
                a = (1 - mix) * a + mix * d.formants(f, d.VOWELS[mix_vowel], 0.03)
            return a * d.lp(f, lp_hz, 2) * d.hp(f, 90, 2)
        return d.spectral(x, g, loop)
    return fx


def eq_fx(**kw):
    def fx(x: np.ndarray, loop: bool) -> np.ndarray:
        return d.eq(x, loop=loop, **kw)
    return fx
