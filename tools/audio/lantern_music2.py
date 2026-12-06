"""More of Lantern's music, in the same world as lantern_music.py (the D Dorian motif D - A . G F | E F G A):

  tension        dread for the approach: a D drone, Phrygian string swells, a distant heartbeat, the motif
                 slowed to a crawl in a low harp, glassy high harmonics. 56 bpm, 28 bars, 2:00, loops.
  tavern         a reel in G Mixolydian led by a bowed fiddle, with cittern and bodhran. AABB twice, the
                 second time with cuts, double stops and the cittern doubling the tune. 110 bpm, 2:20, loops.
  sting_horror   the ghouls breaking cover: a low boom, a tremolo string cluster, a screeching glissando.
  sting_dramatic a heavy hit with a brass and string swell that leaves the question open.

Each function returns (stereo float array, loops: bool). Loops are folded to their exact length.
"""
from __future__ import annotations

import math

import numpy as np

import lantern_dsp as d
import lantern_instruments as ins
import lantern_music as mu
from lantern_dsp import SR, TAU, n_of, tvec
from lantern_instruments import Song, chord, parse_prog

# ------------------------------------------------------------------------------------------ instruments


def fiddle(f: float, dur: float, vel: float, rng: np.random.Generator, vib_depth: float = 16.0) -> np.ndarray:
    """A bowed fiddle note: Helmholtz-like saw whose brightness follows the bow, a little scoop into the
    pitch, vibrato on held notes only, bow hair noise and a rosin scratch on the attack. The bus gives it the
    violin body (resonances near 280, 470, 550 Hz and the bridge hill around 2.6 kHz)."""
    rel = 0.09
    n = n_of(dur + rel)
    t = tvec(n)
    depth = vib_depth if dur > 0.34 else 0.0
    fv = d.vibrato(n, f, rng.uniform(5.6, 6.4), depth, delay=min(0.22, dur * 0.45), rng=rng, drift_cents=2.0)
    fv = fv * (1 - 0.008 * np.exp(-t / 0.025))
    saw = d.saw(fv, phase0=rng.uniform())
    tone = d.lowpass(saw, 2400 + 4200 * vel, 1)
    env = d.env_adsr(n, 0.022, 0.07, 0.82, rel, hold=dur)
    press = 1 + 0.12 * np.sin(np.pi * np.clip(t / max(dur, 1e-3), 0, 1))
    hair = d.band(rng.standard_normal(n), 2500, 9000, 1)
    hair = hair / (np.std(hair) + 1e-9)
    scratch = hair * d.env_exp(n, 0.018, 0.002) * 0.09
    return (tone * env * press + hair * env * 0.018 + scratch) * vel


def harmonic(f: float, dur: float, vel: float, rng: np.random.Generator, attack: float = 1.6, release: float = 2.0) -> np.ndarray:
    """A glassy string harmonic: near-sine, a slow uneasy tremolo."""
    n = n_of(dur + release)
    t = tvec(n)
    fv = d.vibrato(n, f, rng.uniform(4.0, 5.0), 6.0, delay=0.5, rng=rng, drift_cents=4)
    ph = TAU * d.phase_cycles(fv)
    x = np.sin(ph) + 0.12 * np.sin(2 * ph + 0.5)
    trem = 1 - 0.35 * (0.5 + 0.5 * np.sin(TAU * rng.uniform(2.5, 4.0) * t + rng.uniform(0, 6)))
    env = d.env_adsr(n, attack, 0.5, 0.9, release, hold=dur)
    return x * trem * env * vel


def trem_strings(f: float, dur: float, vel: float, rng: np.random.Generator, rate: float = 13.0, **kw) -> np.ndarray:
    x = ins.strings(f, dur, vel, rng, **kw)
    t = tvec(len(x))
    return x * (1 - 0.45 * (0.5 + 0.5 * np.sin(TAU * rate * rng.uniform(0.92, 1.08) * t + rng.uniform(0, 6))))


def loop_drone(L: int, rng, f: float, partials=((1, 1.0), (2, 0.4), (3, 0.15), (1.5, 0.22))) -> np.ndarray:
    """A drone that is exactly L samples and meets its own start: whole cycles, periodic swells."""
    out = np.zeros(L)
    t = np.arange(L) / SR
    for mult, amp in partials:
        fr = d.loopf(f * mult, L)
        cyc = max(1, int(round(L / SR * rng.uniform(0.04, 0.09))))
        wob = 1 + 0.0015 * d.periodic_lfo(L, cyc, rng.uniform(0, 6))
        ph = TAU * np.cumsum(np.full(L, fr) * wob) / SR
        ph -= ph[0]
        # correct the tiny drift the wobble adds so the phase still closes on whole cycles
        total = ph[-1] + TAU * fr * wob[-1] / SR
        ph *= (round(total / TAU) * TAU) / total
        out += amp * np.sin(ph + rng.uniform(0, TAU))
    swell = 0.8 + 0.2 * d.periodic_lfo(L, max(1, int(round(L / SR / 24))), rng.uniform(0, 6))
    return out * swell


# ---------------------------------------------------------------------------------------------- tension

def tension(seed: int = 111):
    """Dread for the approach: low, sparse, never resolving; the motif slowed to a crawl."""
    bars = 28
    s = Song(56, bars, 4, seed, humanize=0.0)
    rng = s.rng
    s.bus("drone", -21, 0.35, ins.eq_fx(hp=30, lp=700))
    s.bus("swell", -25, 0.55, ins.eq_fx(hp=60, lp=2600))
    s.bus("harp", -24, 0.6, ins.eq_fx(hp=50, lp=4500))
    s.bus("heart", -27, 0.3, ins.eq_fx(hp=28, lp=220))
    s.bus("harm", -31, 0.7, ins.eq_fx(hp=700, lp=7000))
    s.bus("air", -34, 0.6, ins.eq_fx(hp=40, lp=500))
    L = s.length
    drone = loop_drone(L, rng, d.note_hz("D2")) + 0.55 * loop_drone(L, rng, d.note_hz("A2"), ((1, 1.0), (2, 0.3)))
    s.add("drone", drone, 0, exact=True)
    # low rumble that breathes
    air = d.colored(L, rng, -6.0, loop=True) * (0.6 + 0.4 * d.smooth_noise(L, rng, 0.06, loop=True))
    s.add("air", air, 0, exact=True)
    # Phrygian swells: the flat second rubbing against the drone, a tritone later on
    for bar, notes in [(2, ["D3", "Eb3"]), (7, ["A2", "Bb2"]), (12, ["D3", "Eb3", "Ab3"]), (17, ["F3", "Gb3"]),
                       (21, ["C3", "Db3", "G3"]), (25, ["D3", "Eb3"])]:
        for i, nm in enumerate(notes):
            s.note("swell", ins.strings, bar * 4, 10, nm, 0.55, (i - 1) * 0.45, attack=4.5, release=4.5, vib=3, detune=9)
    # the motif, slowed to a crawl in the low harp (D Phrygian), then fragments
    s.line("harp", ins.harp, "D3:4 A3:6 G3:2 F3:4 | Eb3:8", 4 * 4, vel=0.6, pan_pos=-0.2)
    s.line("harp", ins.harp, "D3:4 A3:6 G3:2 Ab3:4 | G3:8", 14 * 4, vel=0.55, pan_pos=0.2)
    for bar, nm in [(1, "D2"), (10, "Eb2"), (12, "D2"), (20, "D2"), (23, "Bb1"), (26, "D2")]:
        s.note("harp", ins.harp, bar * 4 + 0.0, 6, nm, 0.7, 0.0)
    # a distant heartbeat, there and gone
    for beat in range(bars * 4):
        bar = beat // 4
        if 5 <= bar < 12 or 18 <= bar < 25:
            v = 0.6 * (0.6 + 0.4 * math.sin(math.pi * ((bar - 5) % 13) / 7))
            s.add("heart", ins.taiko(v, rng, 0.55), beat, 1, 0)
            s.add("heart", ins.taiko(v * 0.6, rng, 0.55), beat + 0.28, 1, 0)
    # glassy harmonics high above
    for bar, nm in [(3, "A5"), (9, "D6"), (15, "Eb6"), (19, "A5"), (24, "D6")]:
        s.note("harm", harmonic, bar * 4, 7, nm, 0.6, rng.uniform(-0.6, 0.6))
    return s.render(mu.hall(seed, 4.5, predelay=0.04, hf_damp=0.7), master_db=-21), True


# ----------------------------------------------------------------------------------------------- tavern

REEL_A1 = ("G4:1 B4:1 D5:1 B4:1 A4:1 G4:1 E4:1 G4:1 | D4:1 G4:1 B4:1 G4:1 A4:2 B4:1 C5:1 | "
           "D5:1 A5:1 G5:1 F5:1 E5:1 D5:1 C5:1 A4:1 | B4:1 G4:1 A4:1 F#4:1 G4:2 D4:2")
REEL_A2 = ("G4:1 B4:1 D5:1 B4:1 A4:1 G4:1 E4:1 G4:1 | D4:1 G4:1 B4:1 G4:1 A4:2 B4:1 C5:1 | "
           "D5:1 E5:1 F5:1 D5:1 E5:1 C5:1 A4:1 C5:1 | B4:1 G4:1 A4:1 F#4:1 G4:4")
REEL_B1 = ("D5:2 G5:1 A5:1 B5:1 A5:1 G5:1 E5:1 | D5:1 B4:1 G4:1 B4:1 D5:2 E5:1 F5:1 | "
           "G5:1 F5:1 E5:1 D5:1 C5:1 E5:1 D5:1 C5:1 | B4:1 A4:1 G4:1 A4:1 B4:2 A4:2")
REEL_B2 = ("D5:2 G5:1 A5:1 B5:1 A5:1 G5:1 E5:1 | D5:1 B4:1 G4:1 B4:1 D5:2 E5:1 F5:1 | "
           "G5:1 A5:1 G5:1 F5:1 E5:1 C5:1 A4:1 F#4:1 | G4:2 B4:1 A4:1 G4:4")
REEL_A = REEL_A1 + " | " + REEL_A2
REEL_B = REEL_B1 + " | " + REEL_B2
REEL_A_CH = "G | G:4 D:4 | F:4 C:4 | G:4 D:4 | G | G:4 D:4 | F:4 C:4 | D:4 G:4"
REEL_B_CH = "G | G:4 D:4 | C:4 F:4 | G:4 D:4 | G | G:4 F:4 | C:4 D:4 | G"


def tavern(seed: int = 112):
    """A reel for a busy common room: fiddle lead, cittern boom-chick, bodhran, a low drone the second time."""
    bpb = 8  # the 'beat' is an eighth note
    s = Song(220, 64, bpb, seed, humanize=0.005)
    rng = s.rng
    body = [(280, 4.0, 2.5), (470, 3.5, 3.0), (560, 2.5, 3.0), (1350, -3.0, 1.4), (2600, 5.0, 1.2)]
    s.bus("fiddle", -15.5, 0.2, ins.eq_fx(hp=190, lp=9000, peaks=body))
    s.bus("cittern", -20.5, 0.18, ins.eq_fx(hp=100, lp=6500, peaks=[(320, 2, 1.4), (2400, 2, 1.0)]))
    s.bus("melody2", -23, 0.18, ins.eq_fx(hp=120, lp=6000, peaks=[(320, 2, 1.4)]))
    s.bus("bodhran", -21, 0.12, ins.eq_fx(hp=50, lp=7000))
    s.bus("drone", -26, 0.15, ins.eq_fx(hp=50, lp=900))

    def fiddle_line(text: str, start: float, vel: float, ornate: bool) -> None:
        notes = ins.parse_line(text)
        for i, (b, length, m) in enumerate(notes):
            if m is None:
                continue
            accent = 0.12 if b % 4 == 0 else (0.05 if b % 2 == 0 else -0.05)
            s.note("fiddle", fiddle, start + b, length * 0.96, m, vel * (1 + accent), 0.05)
            if ornate and length >= 2 and rng.uniform() < 0.6:  # a cut: a flick to the note above
                s.note("fiddle", fiddle, start + b - 0.14, 0.12, m + 2, vel * 0.55, 0.05)
            if ornate and length >= 4:  # a double stop on the open D or G string
                s.note("fiddle", fiddle, start + b, length * 0.96, 62 if m >= 69 else 55, vel * 0.45, 0.05)

    def boom_chick(start: float, prog, vel: float) -> None:
        for (pb, pbeats, sym) in prog:
            root, ivs = chord(sym)
            bass_m = 43 + ((root - 43) % 12)
            tri = sorted(55 + ((root + iv - 55) % 12) for iv in ivs)
            freqs = [d.midi_hz(m) for m in tri]
            k = 0.0
            while k < pbeats - 1e-6:
                if k % 4 == 0:
                    s.note("cittern", ins.lute, start + pb + k, 1.8, bass_m if k == 0 else bass_m + 7, vel, -0.25)
                else:
                    s.add("cittern", ins.guitar_strum(freqs, s.sec(1.5), vel * 0.5, rng, down=(k % 4 == 2)), start + pb + k, 1, 0.2)
                k += 2

    def bodhran_bar(start: float, vel: float, fill: bool = False) -> None:
        pat = [("doum", 1.0), ("ka", 0.4), ("tak", 0.6), ("ka", 0.4), ("doum", 0.8), ("ka", 0.4), ("tak", 0.6), ("ka", 0.45)]
        if fill:
            pat = [("doum", 1.0), ("tak", 0.5), ("tak", 0.55), ("tak", 0.6), ("tak", 0.7), ("tak", 0.75), ("doum", 0.85), ("tak", 0.6)]
        for k, (kind, v) in enumerate(pat):
            s.add("bodhran", ins.frame_drum(kind, vel * v, rng), start + k, 1, 0.1 if kind == "doum" else -0.1)

    bar = 0
    for rnd in range(2):
        for part, (mel, chs) in enumerate([(REEL_A, REEL_A_CH), (REEL_A, REEL_A_CH), (REEL_B, REEL_B_CH), (REEL_B, REEL_B_CH)]):
            st = bar * bpb
            fiddle_line(mel, st, 0.78 + 0.06 * rnd, ornate=(rnd == 1 or part % 2 == 1))
            boom_chick(st, parse_prog(chs, bpb), 0.55 + 0.08 * rnd)
            if rnd == 1 and part < 2:
                s.line("melody2", ins.lute, mel, st, vel=0.6, octave=-1, legato=1.0, pan_pos=-0.35)
            for k in range(8):
                bodhran_bar(st + k * bpb, 0.45 + 0.15 * rnd + (0.08 if part >= 2 else 0), fill=(k == 7 and part == 3))
            if rnd == 1:
                s.note("drone", ins.bowed_bass, st, 8 * bpb, "G2", 0.45)
                s.note("drone", ins.bowed_bass, st, 8 * bpb, "D3", 0.3)
            bar += 8
    assert bar == 64
    return s.render(mu.hall(seed, 1.0, predelay=0.008, hf_damp=0.5, early=14, early_gain=0.8), master_db=-18), True


# ------------------------------------------------------------------------------------------------ stings

def _screech(dur: float, rng, f_from: float, f_to: float, voices: int = 3) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    glide = np.clip(t / 1.1, 0, 1) ** 0.7
    out = np.zeros(n)
    for v in range(voices):
        f = f_from * (f_to / f_from) ** glide * 2 ** (rng.uniform(-25, 25) / 1200)
        f = f * (1 + 0.025 * np.sin(TAU * rng.uniform(7, 9) * t + rng.uniform(0, 6)))
        out += d.saw(f, phase0=rng.uniform())
    out = d.lowpass(out, 8500, 2)
    env = d.env_points(n, [(0, 0), (0.08, 0.6), (0.9, 1.0), (dur * 0.7, 0.6), (dur, 0)])
    return np.tanh(1.6 * out / (np.abs(out).max() + 1e-9)) * env


def _clean_start(x: np.ndarray) -> np.ndarray:
    """A hit on the downbeat starts at full level: give the file 8 ms of silence and a 2 ms ramp into it."""
    return d.fade(np.concatenate([np.zeros((n_of(0.008),) + x.shape[1:]), x]), 0.01, 0)


def sting_horror(seed: int = 113):
    s = Song(60, 2, 4, seed, loop=False, tail=6.0, humanize=0.0)
    rng = s.rng
    s.bus("boom", -14, 0.3, ins.eq_fx(hp=25, lp=2500))
    s.bus("cluster", -17, 0.45, ins.eq_fx(hp=120, lp=7000))
    s.bus("brass", -18, 0.35, ins.eq_fx(hp=40, lp=3000))
    s.bus("screech", -21, 0.55, ins.eq_fx(hp=900, lp=9000))
    s.add("boom", ins.taiko(1.0, rng, 0.62), 0, 1, 0)
    s.add("boom", ins.timpani(d.note_hz("D2"), 1.0, rng, 3.5), 0, 1, 0)
    sub = d.chirp(2.2, 72, 27) * d.env_points(n_of(2.2), [(0, 0), (0.01, 1), (2.2, 0)])
    s.add("boom", sub, 0, 0.9, 0)
    for i, nm in enumerate(("D4", "Eb4", "E4", "F4", "Ab4", "A4")):
        s.note("cluster", trem_strings, 0.0, 2.4, nm, 0.85, (i - 2.5) * 0.25, attack=0.015, release=2.5, vib=14, detune=14)
    for nm in ("D2", "Eb2", "A2"):
        s.note("brass", ins.horn, 0.0, 1.4, nm, 1.0, 0.0, release=1.2)
    s.add("screech", _screech(3.4, rng, d.note_hz("Bb5"), d.note_hz("E7")), 0.05, 1, 0.3)
    s.add("screech", _screech(3.0, rng, d.note_hz("A5"), d.note_hz("D7"), 2), 0.15, 0.8, -0.3)
    x = s.render(mu.hall(seed, 3.0), master_db=-16)
    return _clean_start(d.fade(x[: n_of(5.5)], 0.0, 1.6)), False


def sting_dramatic(seed: int = 114):
    s = Song(70, 2, 4, seed, loop=False, tail=5.0, humanize=0.0)
    rng = s.rng
    s.bus("perc", -14, 0.3, ins.eq_fx(hp=28, lp=6000))
    s.bus("brass", -16, 0.35, ins.eq_fx(hp=50, lp=4500))
    s.bus("strings", -18, 0.4, ins.eq_fx(hp=70, lp=6500))
    s.add("perc", ins.taiko(1.0, rng, 0.8), 0, 1, -0.1)
    s.add("perc", ins.taiko(0.9, rng, 1.0), 0.01, 1, 0.1)
    s.add("perc", ins.timpani(d.note_hz("D2"), 1.0, rng, 3.5), 0, 1, 0)
    s.add("perc", ins.cymbal_swell(2.5, rng, rev=False), 0, 0.7, 0)
    for nm in ("D2", "A2", "D3", "F3", "A3"):
        s.note("brass", ins.horn, 0.0, 2.2, nm, 1.0, 0.0, release=0.8)
    for i, nm in enumerate(("D3", "A3", "D4", "F4", "A4")):
        s.note("strings", ins.strings, 0.0, 2.0, nm, 0.85, (i - 2) * 0.3, attack=0.02, release=0.8)
    # the swell: up to an open dominant, left hanging
    for nm in ("A2", "E3", "A3"):
        s.note("brass", ins.horn, 1.6, 3.2, nm, 0.75, 0.0, release=1.5)
    for i, nm in enumerate(("A3", "C#4", "E4", "A4", "E5")):
        s.note("strings", trem_strings, 1.6, 3.4, nm, 0.75, (i - 2) * 0.3, attack=1.8, release=1.6, rate=9.0)
    s.add("perc", ins.timpani_roll(d.note_hz("A1") * 2, s.sec(2.6), 0.15, 0.6, rng), 1.8, 1, 0)
    x = s.render(mu.hall(seed, 2.8), master_db=-16)
    return _clean_start(d.fade(x[: n_of(6.5)], 0.0, 1.6)), False


TRACKS = {"tension": tension, "tavern": tavern, "sting_horror": sting_horror, "sting_dramatic": sting_dramatic}
