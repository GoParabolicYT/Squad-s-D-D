"""Lantern's music: every track is composed here, in code, around one motif.

THE LANTERN MOTIF (D Dorian):  D  A . G  F | E  F G  A  -- a rising fifth that falls back by step and
climbs again. Menu: flute, as written. Exploration: slow fragments. Town: a jig. Dungeon: Phrygian
fragments. Combat: augmented in the low brass, in D minor. Boss: C Phrygian. Stings: major (victory,
level-up) and minor (defeat).

Each function returns (stereo float array, loops: bool). Loops are folded to their exact length, so
the end flows into the start (reverb tails and released notes wrap around).
"""
from __future__ import annotations

import numpy as np

import lantern_dsp as d
import lantern_instruments as ins
from lantern_instruments import Song, chord, parse_prog, voice_lead

MOTIF = "D4:1 A4:1.5 G4:.5 F4:1 | E4:1 F4:.5 G4:.5 A4:2"
ANSWER = "C5:1 A4:1.5 G4:.5 F4:1 | E4:1.5 D4:.5 D4:2"
THEME_A = (MOTIF + " | " + ANSWER + " | D4:1 A4:1.5 G4:.5 F4:1 | E4:1 F4:.5 G4:.5 A4:1 B4:1 | "
           "C5:1.5 D5:.5 C5:1 A4:1 | G4:1 F4:.5 E4:.5 D4:2")
CHORDS_A = "Dm | C | F | G | Dm | G | F | A7:2 Dm:2"


# -------------------------------------------------------------------------------------------- helpers

def arp(song: Song, bus: str, inst, prog, start: float, pattern: list[int], base: int = 50, step: float = 0.5,
        vel: float = 0.6, pan_spread: float = 0.35, accent: float = 0.25, hold: float = 2.0) -> None:
    for b, beats, sym in prog:
        root, ivs = chord(sym)
        r = base + ((root - base) % 12)
        up = [i for i in ivs if i not in (0, 12)]
        fifth = 7 if 7 in ivs else up[-1]
        third = up[0]
        ladder = [r, r + fifth, r + 12, r + 12 + third, r + 12 + fifth, r + 24, r + 24 + third, r + 24 + fifth]
        k = 0
        t = 0.0
        while t < beats - 1e-6:
            idx = pattern[k % len(pattern)]
            m = ladder[min(idx, len(ladder) - 1)]
            v = vel * (1 + accent if k % len(pattern) == 0 else 1)
            p = np.clip((m - 62) / 24.0, -1, 1) * pan_spread
            song.note(bus, inst, start + b + t, hold, m, v, p)
            t += step
            k += 1


def pad(song: Song, bus: str, inst, prog, start: float, voices: int = 4, lo: int = 50, hi: int = 74,
        vel: float = 0.55, overlap: float = 0.25, spread: float = 0.5, **kw) -> None:
    prev = None
    for b, beats, sym in prog:
        v = voice_lead(prev, sym, voices, lo, hi)
        prev = v
        for i, m in enumerate(v):
            p = (i / max(1, voices - 1) - 0.5) * 2 * spread
            song.note(bus, inst, start + b, beats + overlap, m, vel, p, **kw)


def bass(song: Song, bus: str, inst, prog, start: float, base: int = 38, vel: float = 0.6,
         rhythm: list[tuple[float, float]] | None = None, fifth_on: tuple = ()) -> None:
    for b, beats, sym in prog:
        root = ins.chord_bass(sym)
        m = base + ((root - base) % 12)
        if rhythm is None:
            song.note(bus, inst, start + b, beats, m, vel, 0.0)
        else:
            for i, (off, length) in enumerate(rhythm):
                if off < beats - 1e-6:
                    mm = m + 7 if i in fifth_on else m
                    song.note(bus, inst, start + b + off, min(length, beats - off), mm, vel, 0.0)


def hall(seed: int, rt60: float = 2.6, **kw) -> np.ndarray:
    return d.make_ir(np.random.default_rng(seed), rt60=rt60, **kw)


def prog_len(prog) -> float:
    return sum(p[1] for p in prog)


# ------------------------------------------------------------------------------------------- main menu

def menu(seed: int = 101):
    """Main menu: warm, heroic-yet-wistful. Harp, strings, flute melody, soft choir. 56 bars of 4/4 at 76."""
    s = Song(76, 56, 4, seed)
    s.bus("harp", -19, 0.32)
    s.bus("strings", -21, 0.38, ins.eq_fx(hp=70, lp=3200, peaks=[(300, 2, 1.0), (1100, 1.5, 1.2)]))
    s.bus("lead", -15.5, 0.32, ins.eq_fx(hp=180, lp=9000))
    s.bus("strlead", -18, 0.38, ins.eq_fx(hp=120, lp=4200, peaks=[(1200, 2, 1.0)]))
    s.bus("choir", -22, 0.55, ins.vowel_fx("a", 5200, "o", 0.35))
    s.bus("bass", -22.5, 0.12, ins.eq_fx(hp=35, lp=700))
    s.bus("horn", -23, 0.35, ins.eq_fx(hp=80, lp=2600))
    s.bus("perc", -24, 0.25, ins.eq_fx(hp=50, lp=8000))
    s.bus("bells", -28, 0.5, ins.eq_fx(hp=400))
    bpb = 4
    sec = {"intro": 0, "A": 4, "A2": 12, "B": 20, "B2": 28, "brk": 36, "A3": 44, "out": 52}
    P = lambda txt: parse_prog(txt, bpb)
    intro = P("Dm | Bb | F | C")
    A = P(CHORDS_A)
    A2 = P("Dm | C | F | G | Bb | G | F | A7:2 Dm:2")
    B = P("Bb | F | C | Dm | Bb | F | Gm:2 C:2 | A")
    B2 = P("Dm | C | F | G | Bb | F | Gm:2 A:2 | Dm")
    brk = P("Dm | Bb | Gm | A | Dm | Bb | Gm | A7sus4:2 A:2")
    out = P("Bb | F | Gm | A")
    arp_pat = [0, 1, 2, 3, 4, 3, 2, 1]
    plan = [("intro", intro), ("A", A), ("A2", A2), ("B", B), ("B2", B2), ("brk", brk), ("A3", A), ("out", out)]
    for name, prog in plan:
        st = sec[name] * bpb
        quiet = name in ("intro", "out", "brk")
        arp(s, "harp", ins.harp, prog, st, arp_pat, base=50, vel=0.5 if quiet else 0.6)
        pad(s, "strings", ins.strings, prog, st, 4, 50, 72, vel=0.38 if quiet else (0.62 if name == "B2" else 0.5),
            attack=0.9, release=1.4)
        bass(s, "bass", ins.bowed_bass, prog, st, 38, vel=0.45 if quiet else 0.6)
    # melody
    s.line("lead", ins.flute, THEME_A, sec["A"] * bpb, vel=0.78, octave=1, legato=0.97)
    s.line("lead", ins.flute, THEME_A, sec["A2"] * bpb, vel=0.82, octave=1, legato=0.97)
    melody_b = "F4:3 D4:1 | C4:2 A3:1 C4:1 | E4:1 D4:1 C4:2 | D4:3 A3:1 | F4:3 G4:1 | A4:2 G4:1 F4:1 | G4:1.5 F4:.5 E4:1 D4:1 | E4:2 C#4:1 A3:1"
    s.line("lead", ins.flute, melody_b, sec["B"] * bpb, vel=0.85, octave=1, legato=0.97)
    climax = ("D5:1 A5:1.5 G5:.5 F5:1 | E5:1 F5:.5 G5:.5 A5:2 | C6:1 A5:1.5 G5:.5 F5:1 | E5:1.5 D5:.5 D5:2 | "
              "F5:1 D5:1.5 C5:.5 Bb4:1 | A4:1 C5:.5 D5:.5 C5:2 | Bb4:1 D5:1 C#5:1 E5:1 | D5:4")
    s.line("strlead", ins.strings, climax, sec["B2"] * bpb, vel=0.75, octave=-1, legato=1.0, attack=0.12, release=0.6, voices=4)
    s.line("lead", ins.flute, climax, sec["B2"] * bpb, vel=0.8, octave=0, legato=0.97)
    s.line("lead", ins.flute, THEME_A, sec["A3"] * bpb, vel=0.72, octave=1, legato=0.97)
    s.line("lead", ins.flute, "D4:4 | C4:4 | Bb3:4 | A3:4", sec["out"] * bpb, vel=0.55, octave=1)
    # harp solo in the break, high and clear
    harp_solo = ("D5:1 A5:1.5 G5:.5 F5:1 | D5:4 | Bb4:1 G5:1.5 F5:.5 E5:1 | E5:2 C#5:2 | "
                 "D5:1 A5:1.5 G5:.5 F5:1 | F5:1 E5:.5 D5:.5 D5:2 | Bb4:1 D5:1 G5:1 F5:1 | E5:4")
    s.line("strlead", ins.harp, harp_solo, sec["brk"] * bpb, vel=0.9)
    # choir: B and B2 sing the harmony, A2/A3 hum softly
    pad(s, "choir", ins.choir_voice, B, sec["B"] * bpb, 4, 55, 74, vel=0.6, attack=1.0, release=1.5)
    pad(s, "choir", ins.choir_voice, B2, sec["B2"] * bpb, 4, 55, 76, vel=0.8, attack=0.6, release=1.5)
    pad(s, "choir", ins.choir_voice, A2, sec["A2"] * bpb, 3, 57, 72, vel=0.32, attack=1.5, release=2.0)
    # horns hold the bass line in the climax
    for b, beats, sym in B2:
        r = ins.chord_bass(sym)
        s.note("horn", ins.horn, sec["B2"] * bpb + b, beats, 50 + ((r - 50) % 12), 0.6, -0.2)
        s.note("horn", ins.horn, sec["B2"] * bpb + b, beats, 50 + ((r - 50) % 12) + 7, 0.5, 0.2)
    # percussion: a heartbeat in B, timpani + frame drum drive in B2
    for bar in range(8):
        st = (sec["B"] + bar) * bpb
        s.add("perc", ins.frame_drum("doum", 0.5, s.rng), st, 1, -0.1)
        s.add("perc", ins.frame_drum("doum", 0.3, s.rng), st + 2.5, 1, -0.1)
    for bar in range(8):
        st = (sec["B2"] + bar) * bpb
        s.add("perc", ins.frame_drum("doum", 0.75, s.rng), st, 1, -0.1)
        s.add("perc", ins.frame_drum("tak", 0.35, s.rng), st + 1, 1, 0.25)
        s.add("perc", ins.frame_drum("doum", 0.5, s.rng), st + 2.5, 1, -0.1)
        s.add("perc", ins.frame_drum("tak", 0.4, s.rng), st + 3, 1, 0.25)
        if bar % 4 == 0:
            s.add("perc", ins.timpani(d.note_hz("D2"), 0.9, s.rng), st, 1, 0)
    s.add("perc", ins.cymbal_swell(3.0, s.rng), sec["B2"] * bpb - s.sec(0) - 3.0 / s.beat, 1.0, 0.0, exact=True)
    s.add("perc", ins.timpani_roll(d.note_hz("A2"), s.sec(4), 0.2, 0.8, s.rng), (sec["B2"] - 1) * bpb, 1, 0)
    # bells sparkle on the downbeats of A2 and A3
    for name in ("A2", "A3"):
        prog = A2 if name == "A2" else A
        for b, beats, sym in prog:
            root, ivs = chord(sym)
            m = 74 + ((root + ivs[1] - 74) % 12)
            s.note("bells", ins.bell_note, sec[name] * bpb + b, 2, m, 0.6, 0.4, kind="celesta")
    return s.render(hall(seed, 2.8, predelay=0.02)), True


# -------------------------------------------------------------------------------------------- exploration

def explore_1(seed: int = 102):
    """A very quiet bed: slow pad, sparse harp, one far-off statement of the motif. 66 bpm."""
    s = Song(66, 44, 4, seed)
    s.bus("pad", -22, 0.45, ins.eq_fx(hp=60, lp=1600))
    s.bus("harp", -25, 0.5)
    s.bus("flute", -23, 0.5, ins.eq_fx(hp=200, lp=6000))
    s.bus("bass", -26, 0.2, ins.eq_fx(hp=30, lp=300))
    cyc = "Dm9 | Dm9 | Cmaj7 | Cmaj7 | Bbmaj7 | Bbmaj7 | Am7 | Am7 | Dm9 | Dm9 | Gm7 | Gm7 | Bbmaj7 | Bbmaj7 | Asus4 | Am7"
    full = parse_prog(" | ".join([cyc] * 3), 4)[:44]
    merged = []
    for b, beats, sym in full:
        if merged and merged[-1][2] == sym:
            merged[-1] = (merged[-1][0], merged[-1][1] + beats, sym)
        else:
            merged.append((b, beats, sym))
    pad(s, "pad", ins.warm_pad, merged, 0, 4, 50, 70, vel=0.5, overlap=1.0, attack=2.5, release=3.0)
    bass(s, "bass", ins.drone, merged, 0, 38, vel=0.5)
    rng = s.rng
    for b, beats, sym in full:
        root, ivs = chord(sym)
        n_notes = rng.choice([0, 1, 1, 2, 2, 3])
        for k in range(n_notes):
            iv = ivs[rng.integers(len(ivs))]
            m = 62 + ((root + iv - 62) % 12) + 12 * rng.integers(0, 2)
            s.note("harp", ins.harp, b + rng.choice([0, 1, 1.5, 2, 2.5, 3]), 3, m, rng.uniform(0.35, 0.6), rng.uniform(-0.6, 0.6))
    slow = "D4:2 A4:3 G4:1 F4:2 | E4:2 F4:1 G4:1 A4:4"
    s.line("flute", ins.flute, slow, 16 * 4, vel=0.55, octave=1, breath=0.16)
    s.line("flute", ins.flute, "C5:2 A4:3 G4:1 F4:2 | E4:3 D4:1 D4:4", 20 * 4, vel=0.5, octave=1, breath=0.16)
    s.line("flute", ins.flute, "A4:3 G4:1 F4:2 E4:2 | D4:8", 34 * 4, vel=0.45, octave=1, breath=0.16)
    return s.render(hall(seed, 3.4, predelay=0.03, hf_damp=0.65), master_db=-20), True


def explore_2(seed: int = 103):
    """Pastoral and open: G Mixolydian in 3/4, celesta arpeggios, a hummed choir, the motif on alto flute."""
    s = Song(72, 64, 3, seed)
    s.bus("cel", -25, 0.5, ins.eq_fx(hp=300, lp=9000))
    s.bus("choir", -25, 0.55, ins.vowel_fx("u", 3000, "o", 0.4))
    s.bus("pad", -24, 0.35, ins.eq_fx(hp=50, lp=1200))
    s.bus("pluck", -26, 0.3, ins.eq_fx(hp=60, lp=2500))
    s.bus("flute", -22.5, 0.5, ins.eq_fx(hp=180, lp=6000))
    cyc = "G | G | F | F | C | C | G | G | Em | Em | F | F | Am | Am | Dsus4 | D"
    full = parse_prog(" | ".join([cyc] * 4), 3)
    merged = []
    for b, beats, sym in full:
        if merged and merged[-1][2] == sym:
            merged[-1] = (merged[-1][0], merged[-1][1] + beats, sym)
        else:
            merged.append((b, beats, sym))
    pad(s, "pad", ins.warm_pad, merged, 0, 3, 43, 62, vel=0.5, overlap=1.0, attack=2.0, release=2.5)
    pad(s, "choir", ins.choir_voice, merged, 0, 3, 55, 72, vel=0.4, overlap=1.0, attack=2.5, release=2.5)
    rng = s.rng
    for i, (b, beats, sym) in enumerate(full):
        root, ivs = chord(sym)
        ladder = [67 + ((root - 67) % 12) + iv for iv in ivs] + [79 + ((root - 67) % 12)]
        pattern = [0, 1, 2] if i % 2 == 0 else [3, 2, 1]
        for k, idx in enumerate(pattern):
            if rng.uniform() < 0.82:
                s.note("cel", ins.bell_note, b + k, 1.5, ladder[min(idx, len(ladder) - 1)], 0.5 if k else 0.62,
                       0.35 * (k - 1), kind="celesta")
        s.note("pluck", ins.pizz, b, 1, 43 + ((ins.chord_bass(sym) - 43) % 12), 0.6, 0)
    motif3 = "G4:1 D5:1.5 C5:.5 | B4:1.5 A4:.5 B4:1 | C5:1 D5:2 | r:3 | F5:1 D5:1.5 C5:.5 | B4:1 A4:1 G4:1 | A4:3 | r:3"
    s.line("flute", ins.flute, motif3, 16 * 3, vel=0.55, octave=-1, breath=0.14)
    s.line("flute", ins.flute, motif3, 48 * 3, vel=0.5, octave=-1, breath=0.14)
    return s.render(hall(seed, 3.0, predelay=0.025), master_db=-20), True


# ----------------------------------------------------------------------------------------- town / tavern

JIG_A = ("D4:2 A4:1 A4:1 G4:1 F#4:1 | E4:1 F#4:1 G4:1 A4:3 | C5:2 A4:1 G4:1 A4:1 F#4:1 | E4:2 D4:1 E4:1 F#4:1 E4:1 | "
         "D4:2 A4:1 A4:1 G4:1 F#4:1 | E4:1 F#4:1 G4:1 A4:1 B4:1 C5:1 | D5:2 C5:1 A4:1 G4:1 F#4:1 | E4:1 F#4:1 E4:1 D4:3")
JIG_B = ("A4:1 D5:1 E5:1 F#5:2 E5:1 | D5:1 C5:1 A4:1 C5:3 | G4:1 C5:1 D5:1 E5:2 D5:1 | C5:1 A4:1 G4:1 A4:3 | "
         "A4:1 D5:1 E5:1 F#5:2 A5:1 | G5:1 F#5:1 E5:1 D5:1 C5:1 A4:1 | C5:2 A4:1 G4:1 A4:1 F#4:1 | E4:1 F#4:1 E4:1 D4:3")
JIG_A_CH = "D | D | C | D | D | G | C:3 D:3 | D"
JIG_B_CH = "D | C | C | Am | D | Em:3 Am:3 | C:3 D:3 | D"


def town(seed: int = 104):
    """A lute jig in D Mixolydian (6/8, dotted quarter = 104): AABB three times with growing arrangement."""
    s = Song(312, 104, 6, seed, humanize=0.006)  # the 'beat' is an eighth note
    s.bus("lute", -16, 0.18, ins.eq_fx(hp=90, lp=7000, peaks=[(280, 3, 1.4), (520, 2, 1.6), (2600, 2, 1.0)]))
    s.bus("strum", -21, 0.18, ins.eq_fx(hp=110, lp=6000, peaks=[(300, 2, 1.4)]))
    s.bus("whistle", -18.5, 0.22, ins.eq_fx(hp=300, lp=9000))
    s.bus("drone", -25, 0.15, ins.eq_fx(hp=50, lp=900))
    s.bus("bodhran", -20, 0.12, ins.eq_fx(hp=50, lp=7000))
    s.bus("shaker", -30, 0.1, ins.eq_fx(hp=3000))
    bpb = 6
    tune = [(JIG_A, JIG_A_CH), (JIG_A, JIG_A_CH), (JIG_B, JIG_B_CH), (JIG_B, JIG_B_CH)]
    rng = s.rng

    def strum_bar(start: float, sym: str, vel: float) -> None:
        root, ivs = chord(sym)
        bass_m = 45 + ((root - 45) % 12)
        tri = [57 + ((root + iv - 57) % 12) for iv in ivs]
        tri = sorted(tri)
        s.note("strum", ins.lute, start, 2.5, bass_m, vel, -0.2)
        s.add("strum", ins.guitar_strum([d.midi_hz(m) for m in tri], s.sec(1.6), vel * 0.55, rng, down=True), start + 1, 1, 0.15)
        s.add("strum", ins.guitar_strum([d.midi_hz(m) for m in tri], s.sec(0.9), vel * 0.4, rng, down=False), start + 2, 1, 0.15)
        s.note("strum", ins.lute, start + 3, 2.5, bass_m + 7 if 7 in ivs else bass_m, vel * 0.85, -0.2)
        s.add("strum", ins.guitar_strum([d.midi_hz(m) for m in tri], s.sec(1.6), vel * 0.5, rng, down=True), start + 4, 1, 0.15)
        s.add("strum", ins.guitar_strum([d.midi_hz(m) for m in tri], s.sec(0.9), vel * 0.4, rng, down=False), start + 5, 1, 0.15)

    def bodhran_bar(start: float, vel: float, fill: bool = False) -> None:
        pattern = [("doum", 1.0), ("ka", 0.45), ("ka", 0.5), ("doum", 0.7), ("ka", 0.45), ("ka", 0.55)]
        if fill:
            pattern = [("doum", 1.0), ("tak", 0.5), ("tak", 0.6), ("tak", 0.7), ("tak", 0.8), ("doum", 0.9)]
        for k, (kind, v) in enumerate(pattern):
            s.add("bodhran", ins.frame_drum(kind, vel * v, rng), start + k, 1, 0.1 if kind == "doum" else -0.1)

    def shaker_bar(start: float, vel: float) -> None:
        for k in range(6):
            x = d.noise_burst(0.09, rng, 4000, 12000, attack=0.012, decay=0.025)
            s.add("shaker", x * vel * (1.0 if k in (0, 3) else 0.6), start + k, 1, 0.45)

    bar = 0
    for b in range(4):  # intro: strum + drum
        strum_bar(bar * bpb, "D", 0.65)
        bodhran_bar(bar * bpb, 0.7, fill=(b == 3))
        bar += 1
    for rnd in range(3):
        for part, (mel, chs) in enumerate(tune):
            st = bar * bpb
            s.line("lute", ins.lute, mel, st, vel=0.85, legato=1.0, accent_first=0.15, pan_pos=-0.1)
            prog = parse_prog(chs, bpb)
            for k in range(8):
                syms = [p for p in prog if p[0] // bpb == k]
                if len(syms) == 1:
                    strum_bar(st + k * bpb, syms[0][2], 0.6 + 0.08 * rnd)
                else:
                    for (pb, pbeats, psym) in syms:
                        root, ivs = chord(psym)
                        s.note("strum", ins.lute, st + pb, 2.5, 45 + ((root - 45) % 12), 0.6, -0.2)
                        tri = sorted(57 + ((root + iv - 57) % 12) for iv in ivs)
                        s.add("strum", ins.guitar_strum([d.midi_hz(m) for m in tri], s.sec(1.6), 0.35, rng), st + pb + 1, 1, 0.15)
                bodhran_bar(st + k * bpb, 0.55 + 0.15 * rnd, fill=(k == 7 and part == 3))
                if rnd == 2:
                    shaker_bar(st + k * bpb, 0.7)
            if rnd >= 1:
                s.line("whistle", ins.flute, mel, st, vel=0.6 if rnd == 1 else 0.7, octave=1, legato=0.9,
                       breath=0.07, vib_depth=8, pan_pos=0.25)
                s.note("drone", ins.bowed_bass, st, 8 * bpb, "D2", 0.5)
                s.note("drone", ins.bowed_bass, st, 8 * bpb, "A2", 0.35)
            bar += 8
    for b in range(4):  # outro: back into the intro
        strum_bar(bar * bpb, "D" if b < 3 else "C", 0.6)
        bodhran_bar(bar * bpb, 0.6, fill=(b == 3))
        bar += 1
    assert bar == 104
    return s.render(hall(seed, 1.1, predelay=0.008, hf_damp=0.5, early=14, early_gain=0.8), master_db=-18), True


# --------------------------------------------------------------------------------------------- dungeon

def dungeon(seed: int = 105):
    """Tension: a low A drone, dissonant string swells, a slow heartbeat and Phrygian motif fragments."""
    s = Song(60, 38, 4, seed)
    s.bus("drone", -21, 0.3, ins.eq_fx(hp=30, lp=600))
    s.bus("cluster", -25, 0.6, ins.eq_fx(hp=200, lp=3500))
    s.bus("low", -22, 0.3, ins.eq_fx(hp=35, lp=900))
    s.bus("drum", -22, 0.35, ins.eq_fx(hp=30, lp=3000))
    s.bus("cel", -26, 0.7, ins.eq_fx(hp=300, lp=7000))
    s.bus("choir", -27, 0.7, ins.vowel_fx("u", 2500))
    s.bus("fx", -30, 0.6, ins.eq_fx(hp=500))
    total_beats = 38 * 4
    s.note("drone", ins.drone, 0, total_beats + 4, "A1", 0.8)
    s.note("drone", ins.drone, 0, total_beats + 4, "E2", 0.5)
    rng = s.rng
    # slow heartbeat: two soft low hits every two bars, absent in the quiet stretches
    for bar in range(0, 38, 2):
        if bar in (12, 14, 26):
            continue
        s.add("drum", ins.taiko(0.7, rng, 0.8), bar * 4, 1, -0.05)
        s.add("drum", ins.taiko(0.45, rng, 0.8), bar * 4 + 0.6, 1, -0.05)
    # dissonant cluster swells
    for bar, notes in [(2, ["A4", "Bb4"]), (8, ["E5", "F5"]), (16, ["C5", "Db5", "G4"]), (22, ["Bb4", "A4", "Eb5"]),
                       (30, ["E5", "F5", "B4"]), (34, ["A4", "Bb4"])]:
        for i, nm in enumerate(notes):
            s.note("cluster", ins.strings, bar * 4, 12, nm, 0.55, (i - 1) * 0.5, attack=4.0, release=4.0, vib=4)
    # low strings: a creeping half-step figure in the second half
    for bar in range(18, 34):
        fig = ["A2", "A2", "Bb2", "A2"] if bar % 4 < 2 else ["A2", "C3", "Bb2", "A2"]
        for k, nm in enumerate(fig):
            s.note("low", ins.spiccato, bar * 4 + k, 0.7, nm, 0.5 if k else 0.7, -0.15)
    # motif fragments, A Phrygian, on celesta, far away
    frag = "A4:1 E5:1.5 D5:.5 C5:1 | Bb4:4"
    for bar in (4, 12, 20, 28):
        s.line("cel", ins.bell_note, frag if bar != 20 else "A4:1 E5:1.5 D5:.5 C5:1 | B4:1 Bb4:3", bar * 4, vel=0.55,
               pan_pos=0.3, kind="celesta", decay=2.5)
    pad(s, "choir", ins.choir_voice, parse_prog("Am | Am | Bb | Bb | Am | Am | Fmaj7 | E", 4), 8 * 4, 3, 52, 67,
        vel=0.5, overlap=2, attack=3, release=3)
    for bar in (6, 18, 31):
        s.add("fx", ins.cymbal_swell(5.0, rng), bar * 4, 0.8, rng.uniform(-0.5, 0.5))
    return s.render(hall(seed, 4.2, predelay=0.04, hf_damp=0.7), master_db=-20), True


# ---------------------------------------------------------------------------------------------- combat

COMBAT_BRASS = "D3:2 A3:3 G3:1 F3:2 | E3:2 F3:1 G3:1 A3:4 | C4:2 A3:3 G3:1 F3:2 | E3:3 D3:1 D3:4"
COMBAT_A = "Dm | Bb | C | F | F | Bb | A | Dm"
COMBAT_B_MEL = ("F5:2 E5:1 D5:1 | E5:2 G5:2 | A5:3 F5:1 | D5:4 | F5:2 E5:1 D5:1 | E5:2 G5:2 | E5:2 C#5:2 | A4:4 | "
                "F5:2 E5:1 D5:1 | E5:2 G5:2 | A5:2 D6:2 | C6:2 A5:2 | Bb5:2 A5:1 G5:1 | F5:2 D5:2 | E5:3 C#5:1 | A4:4")
COMBAT_B = "Bb | C | Dm | Dm | Bb | C | A | A | Bb | C | Dm | F | Gm | Bb | A | A"


def _ostinato(s: Song, prog, start: float, vel: float, low: bool = True) -> None:
    for b, beats, sym in prog:
        root, ivs = chord(sym)
        r = 62 + ((root - 62) % 12)
        third, fifth = r + ivs[1], r + ivs[2]
        pat = [r, r, fifth, r, third, r, fifth, third]
        acc = [1.0, 0.55, 0.7, 0.95, 0.6, 0.55, 0.9, 0.6]
        for k in range(int(beats * 2)):
            s.note("ost", ins.spiccato, start + b + k * 0.5, 0.45, pat[k % 8], vel * acc[k % 8], 0.3 if k % 2 else 0.2)
            if low:
                lr = 38 + ((root - 38) % 12)
                s.note("lowstr", ins.spiccato, start + b + k * 0.5, 0.45, lr + (12 if k % 2 else 0), vel * acc[k % 8] * 0.9, -0.3)


def _drums(s: Song, start: float, bars: int, vel: float, fill_every: int = 4, taiko_every: int = 2, sparse: bool = False) -> None:
    rng = s.rng
    for bar in range(bars):
        st = start + bar * 4
        if bar % taiko_every == 0:
            s.add("drums", ins.taiko(vel, rng), st, 1, 0)
        for k in range(8):
            t = st + k * 0.5
            if k in (0, 3, 6):
                s.add("drums", ins.frame_drum("doum", vel * (0.9 if k == 0 else 0.7), rng), t, 1, -0.15)
            if not sparse:
                if k in (2, 6):
                    s.add("drums", ins.frame_drum("tak", vel * 0.75, rng), t, 1, 0.2)
                elif k in (1, 5, 7):
                    s.add("drums", ins.frame_drum("ka", vel * 0.35, rng), t, 1, 0.3)
        if (bar + 1) % fill_every == 0:
            for j, f in enumerate([220, 190, 160, 130, 110, 95, 80, 70]):
                s.add("drums", ins.tom(f, vel * (0.5 + j * 0.06), rng), st + 2 + j * 0.25, 1, 0.4 - j * 0.1)


def combat(seed: int = 106):
    """Driving frame drums and a string ostinato; the motif in D minor in the low brass. 138 bpm."""
    s = Song(138, 68, 4, seed, humanize=0.004)
    s.bus("ost", -20, 0.2, ins.eq_fx(hp=150, lp=5000))
    s.bus("lowstr", -21, 0.15, ins.eq_fx(hp=40, lp=1500))
    s.bus("brass", -17.5, 0.28, ins.eq_fx(hp=60, lp=3500, peaks=[(700, 2, 1.0)]))
    s.bus("strlead", -18, 0.3, ins.eq_fx(hp=200, lp=6500))
    s.bus("drums", -17, 0.18, ins.eq_fx(hp=35, lp=9000))
    s.bus("pad", -25, 0.35, ins.eq_fx(hp=100, lp=2500))
    P = lambda t: parse_prog(t, 4)
    sec = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 60}
    intro = P("Dm | Dm | Dm | Dm")
    A = P(COMBAT_A + " | " + COMBAT_A)
    B = P(COMBAT_B)
    brk = P("Dm | Dm | Bb | Bb | Gm | Gm | A | A")
    turn = P("Bb | C | Dm | Dm | Bb | C | A | A")
    for name, prog in [("intro", intro), ("A", A), ("B", B), ("brk", brk), ("A2", A), ("turn", turn)]:
        st = sec[name] * 4
        n_bars = int(prog_len(prog) // 4)
        if name != "brk":
            _ostinato(s, prog, st, 0.75 if name != "intro" else 0.6)
        else:
            for k in range(n_bars * 8):
                s.note("lowstr", ins.spiccato, st + k * 0.5, 0.45, "D2" if k < 32 else "A1", 0.8 if k % 8 in (0, 3, 6) else 0.5, -0.3)
        _drums(s, st, n_bars, 0.85 if name in ("A2", "B") else 0.7, sparse=(name == "intro"))
        if name not in ("intro", "brk"):
            pad(s, "pad", ins.strings, prog, st, 4, 52, 72, vel=0.45, attack=0.3, release=0.6)
    s.line("brass", ins.horn, COMBAT_BRASS, sec["A"] * 4, vel=0.9)
    s.line("brass", ins.horn, COMBAT_BRASS, sec["A"] * 4, vel=0.6, octave=-1)
    s.line("brass", ins.horn, COMBAT_BRASS, sec["A"] * 4 + 32, vel=0.95)
    s.line("strlead", ins.strings, COMBAT_BRASS, sec["A"] * 4 + 32, vel=0.7, octave=2, attack=0.05, release=0.3, voices=4)
    s.line("strlead", ins.strings, COMBAT_B_MEL, sec["B"] * 4, vel=0.75, attack=0.06, release=0.4, voices=4)
    for b, beats, sym in B:
        r = ins.chord_bass(sym)
        s.note("brass", ins.horn, sec["B"] * 4 + b, beats * 0.95, 45 + ((r - 45) % 12), 0.7, -0.15)
    for bar in (0, 4):
        for nm in ("D3", "A3", "D4", "F4"):
            s.note("brass", ins.horn, sec["brk"] * 4 + bar * 4, 0.9, nm, 0.95, 0)
    s.line("brass", ins.horn, COMBAT_BRASS, sec["A2"] * 4, vel=1.0)
    s.line("brass", ins.horn, COMBAT_BRASS, sec["A2"] * 4, vel=0.7, octave=-1)
    s.line("strlead", ins.strings, COMBAT_BRASS, sec["A2"] * 4, vel=0.7, octave=2, attack=0.05, release=0.3, voices=4)
    s.line("strlead", ins.strings, COMBAT_BRASS, sec["A2"] * 4 + 32, vel=0.75, octave=2, attack=0.05, release=0.3, voices=4)
    s.line("brass", ins.horn, "F3:2 E3:1 D3:1 | E3:2 G3:2 | A3:4 | A3:4 | F3:2 E3:1 D3:1 | E3:2 G3:2 | E3:2 C#3:2 | A2:4",
           sec["turn"] * 4, vel=0.8)
    return s.render(hall(seed, 1.8, predelay=0.015), master_db=-17), True


def boss(seed: int = 107):
    """Heavier: C Phrygian, taiko and toms, chanting choir, the motif in the lowest brass. 126 bpm."""
    s = Song(126, 64, 4, seed, humanize=0.004)
    s.bus("ost", -20, 0.2, ins.eq_fx(hp=60, lp=4500))
    s.bus("brass", -16.5, 0.3, ins.eq_fx(hp=45, lp=3000, peaks=[(500, 3, 1.0)]))
    s.bus("choir", -18.5, 0.45, ins.vowel_fx("o", 5000, "a", 0.5))
    s.bus("strlead", -19, 0.3, ins.eq_fx(hp=200, lp=6500))
    s.bus("drums", -15.5, 0.2, ins.eq_fx(hp=30, lp=9000))
    P = lambda t: parse_prog(t, 4)
    motif = "C3:2 G3:3 F3:1 Eb3:2 | Db3:2 Eb3:1 F3:1 G3:4 | Bb3:2 G3:3 F3:1 Eb3:2 | Db3:3 C3:1 C3:4"
    A = P("Cm | Ab | Db | Cm | Eb | Ab | Db | Cm | Cm | Ab | Db | Cm | Eb | Ab | Db | Cm")
    B = P("Ab | Bb | Cm | Cm | Ab | Bb | G | G | Ab | Bb | Cm | Eb | Fm | Db | G | G")
    brk = P("Cm | Cm | Db | Db | Cm | Cm | G | G")
    intro = P("Cm | Cm | Cm | Db")
    sec = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 60}
    turn = P("Ab | Bb | G | G")
    rng = s.rng
    for name, prog in [("intro", intro), ("A", A), ("B", B), ("brk", brk), ("A2", A), ("turn", turn)]:
        st = sec[name] * 4
        n_bars = int(prog_len(prog) // 4)
        for b, beats, sym in prog:
            root, ivs = chord(sym)
            lr = 36 + ((root - 36) % 12)
            for k in range(int(beats * 2)):
                acc = 1.0 if k % 8 in (0, 3, 6) else 0.55
                s.note("ost", ins.spiccato, st + b + k * 0.5, 0.45, lr + (12 if k % 8 in (2, 5) else 0), 0.8 * acc, -0.2)
                if name != "brk":
                    hi = 60 + ((root - 60) % 12) + ivs[[0, 0, 2, 0, 1, 0, 2, 1][k % 8]]
                    s.note("ost", ins.spiccato, st + b + k * 0.5, 0.4, hi, 0.55 * acc, 0.3)
        for bar in range(n_bars):
            bs = st + bar * 4
            s.add("drums", ins.taiko(1.0, rng, 0.85), bs, 1, 0)
            s.add("drums", ins.taiko(0.7, rng, 0.85), bs + 1.5, 1, 0)
            if name != "intro":
                s.add("drums", ins.taiko(0.8, rng, 1.05), bs + 3, 1, 0.1)
                for k in (2, 6):
                    s.add("drums", ins.frame_drum("tak", 0.8, rng), bs + k * 0.5, 1, 0.25)
                for k in (1, 3, 5, 7):
                    s.add("drums", ins.frame_drum("doum", 0.5, rng), bs + k * 0.5, 1, -0.2)
            if (bar + 1) % 4 == 0 and name != "intro":
                for j, f in enumerate([180, 150, 125, 105, 90, 78]):
                    s.add("drums", ins.tom(f, 0.6 + j * 0.06, rng), bs + 2.5 + j * 0.25, 1, 0.3 - j * 0.12)
    s.line("brass", ins.horn, motif, sec["A"] * 4, vel=1.0)
    s.line("brass", ins.horn, motif, sec["A"] * 4, vel=0.75, octave=-1)
    s.line("brass", ins.horn, motif, sec["A"] * 4 + 32, vel=1.0)
    s.line("brass", ins.horn, motif, sec["A"] * 4 + 32, vel=0.8, octave=-1)
    s.line("strlead", ins.strings, motif, sec["A"] * 4 + 32, vel=0.7, octave=2, attack=0.05, release=0.3, voices=4)
    for name in ("A2",):
        s.line("brass", ins.horn, motif, sec[name] * 4, vel=1.0)
        s.line("brass", ins.horn, motif, sec[name] * 4, vel=0.8, octave=-1)
        s.line("brass", ins.horn, motif, sec[name] * 4 + 32, vel=1.0)
        s.line("strlead", ins.strings, motif, sec[name] * 4, vel=0.75, octave=2, attack=0.05, release=0.3, voices=4)
    # choir: sustained in A, chanted stabs in B (3+3+2)
    pad(s, "choir", ins.choir_voice, A, sec["A"] * 4, 4, 55, 72, vel=0.6, attack=0.8, release=1.0)
    pad(s, "choir", ins.choir_voice, A, sec["A2"] * 4, 4, 55, 74, vel=0.75, attack=0.5, release=1.0)
    prev = None
    for b, beats, sym in B:
        v = voice_lead(prev, sym, 4, 55, 74)
        prev = v
        for k in (0, 1.5, 3):
            if k < beats:
                for i, m in enumerate(v):
                    s.note("choir", ins.choir_voice, sec["B"] * 4 + b + k, 1.0 if k < 3 else 0.8, m, 0.85, (i - 1.5) * 0.3,
                           attack=0.04, release=0.35)
    bmel = ("Eb5:2 F5:1 G5:1 | Ab5:2 F5:2 | G5:3 Eb5:1 | C5:4 | Eb5:2 F5:1 G5:1 | Ab5:2 Bb5:2 | G5:2 D5:2 | B4:4 | "
            "C5:2 Eb5:1 Ab5:1 | G5:2 F5:2 | Eb5:3 C5:1 | G5:4 | Ab5:2 G5:1 F5:1 | F5:2 Ab5:2 | G5:3 F5:.5 D5:.5 | B4:4")
    s.line("strlead", ins.strings, bmel, sec["B"] * 4, vel=0.8, attack=0.06, release=0.4, voices=4)
    for b, beats, sym in B:
        r = ins.chord_bass(sym)
        s.note("brass", ins.horn, sec["B"] * 4 + b, beats * 0.95, 36 + ((r - 36) % 12), 0.85, -0.1)
        s.note("brass", ins.horn, sec["B"] * 4 + b, beats * 0.95, 43 + ((r - 36) % 12), 0.65, 0.1)
    for bar in (0, 2, 4, 6):
        for nm in ("C2", "G2", "C3", "Eb3"):
            s.note("brass", ins.horn, sec["brk"] * 4 + bar * 4, 1.2, nm, 1.0, 0)
    pad(s, "choir", ins.choir_voice, turn, sec["turn"] * 4, 4, 55, 74, vel=0.8, attack=0.3, release=1.0)
    s.add("drums", ins.cymbal_swell(4.0, rng), sec["A2"] * 4 - 4.0 / s.beat, 0.8, 0, exact=True)
    return s.render(hall(seed, 2.2, predelay=0.02), master_db=-16), True


# ------------------------------------------------------------------------------------------------ stings

def sting_victory(seed: int = 108):
    s = Song(100, 3, 4, seed, loop=False, tail=4.0)
    s.bus("brass", -15, 0.3, ins.eq_fx(hp=70, lp=4500))
    s.bus("strings", -18, 0.35, ins.eq_fx(hp=80, lp=5000))
    s.bus("choir", -20, 0.5, ins.vowel_fx("a", 6000))
    s.bus("harp", -20, 0.4)
    s.bus("perc", -18, 0.3)
    fan = "D4:.5 A4:.75 G4:.25 F#4:.5 E4:.5 F#4:.25 G4:.25 A4:1"
    s.line("brass", ins.horn, fan, 0, vel=0.95)
    s.line("strings", ins.strings, fan, 0, vel=0.7, octave=1, attack=0.03, release=0.3)
    for nm in ("D3", "A3", "D4", "F#4", "A4", "D5"):
        s.note("brass" if nm[-1] in "34" else "strings", ins.horn if nm[-1] in "34" else ins.strings, 4, 4.5, nm, 0.9,
               0.0, **({} if nm[-1] in "34" else {"attack": 0.05, "release": 1.2}))
    for i, nm in enumerate(("D4", "F#4", "A4", "D5")):
        s.note("choir", ins.choir_voice, 4, 4.2, nm, 0.75, (i - 1.5) * 0.3, attack=0.15, release=1.5)
    for i, m in enumerate(range(62, 62 + 26, 1)):
        if m % 12 in (2, 6, 9):
            s.note("harp", ins.harp, 3.2 + i * 0.03, 2, m, 0.6, -0.4 + i * 0.03)
    s.add("perc", ins.timpani_roll(d.note_hz("A2"), s.sec(1.0), 0.3, 0.8, s.rng), 3, 1, 0)
    s.add("perc", ins.timpani(d.note_hz("D2"), 1.0, s.rng), 4, 1, 0)
    s.add("perc", ins.cymbal_swell(1.2, s.rng), 4 - 1.2 / s.beat, 0.8, 0, exact=True)
    x = s.render(hall(seed, 2.4), master_db=-16)
    return d.fade(x[: d.n_of(8.0)], 0, 1.5), False


def sting_defeat(seed: int = 109):
    s = Song(58, 3, 4, seed, loop=False, tail=4.0)
    s.bus("low", -17, 0.4, ins.eq_fx(hp=40, lp=2000))
    s.bus("horn", -19, 0.4, ins.eq_fx(hp=60, lp=1800))
    s.bus("choir", -22, 0.6, ins.vowel_fx("u", 3000))
    s.bus("perc", -20, 0.4)
    s.line("horn", ins.horn, "A3:1 G3:.5 F3:.5 E3:1 D3:1 | Bb2:1.5 A2:.5 A2:2", 0, vel=0.6)
    pad(s, "low", ins.strings, parse_prog("Dm:2 Bb:2 | Gm:2 A:1 Dm:1", 4), 0, 4, 45, 62, vel=0.6, attack=0.6, release=2.0)
    pad(s, "choir", ins.choir_voice, parse_prog("Dm:2 Bb:2 | Gm:2 A:1 Dm:1", 4), 0, 3, 55, 67, vel=0.5, attack=1.0, release=2.5)
    s.note("low", ins.bowed_bass, 0, 8, "D2", 0.7)
    s.add("perc", ins.taiko(0.7, s.rng, 0.7), 7, 1, 0)
    s.add("perc", ins.gong(d.note_hz("D3"), 5.0, 0.4, s.rng), 7, 1, 0)
    x = s.render(hall(seed, 3.2), master_db=-18)
    return d.fade(x[: d.n_of(11.0)], 0, 2.5), False


def sting_level_up(seed: int = 110):
    s = Song(120, 2, 4, seed, loop=False, tail=4.0)
    s.bus("harp", -19, 0.4)
    s.bus("bells", -19, 0.5, ins.eq_fx(hp=500))
    s.bus("brass", -17, 0.3, ins.eq_fx(hp=80, lp=5000))
    s.bus("choir", -21, 0.5, ins.vowel_fx("a", 6500))
    for i, m in enumerate(range(50, 88)):
        if m % 12 in (2, 6, 9):
            s.note("harp", ins.harp, i * 0.06, 2, m, 0.55 + i * 0.008, -0.5 + i * 0.025)
    for i, nm in enumerate(("D5", "F#5", "A5", "D6", "F#6", "A6")):
        s.note("bells", ins.bell_note, 1.5 + i * 0.25, 2, nm, 0.7, -0.3 + i * 0.12, kind="chime", decay=1.4)
    for nm in ("D3", "A3", "D4", "F#4", "A4"):
        s.note("brass", ins.horn, 3.0, 3, nm, 0.85, 0)
    for i, nm in enumerate(("D5", "F#5", "A5")):
        s.note("choir", ins.choir_voice, 3.0, 3, nm, 0.7, (i - 1) * 0.4, attack=0.2, release=1.2)
    x = s.render(hall(seed, 2.2), master_db=-16)
    return d.fade(x[: d.n_of(6.5)], 0, 1.2), False


# -------------------------------------------------------------------------------- musical moment SFX (mono)

def moment_initiative(seed: int = 120, v: int = 0):
    rng = np.random.default_rng(seed + v)
    s = Song(90, 2, 4, seed + v, loop=False, tail=2.5, humanize=0)
    s.bus("drums", -14, 0.25)
    s.bus("brass", -18, 0.3, ins.eq_fx(hp=60, lp=3000))
    s.add("drums", ins.taiko(1.0, rng, 0.9 if v == 0 else 0.8), 0, 1, 0)
    s.add("drums", ins.tom(110, 0.6, rng), 0.02, 1, 0)
    root = ["D2", "C2"][v % 2]
    for nm in (root, root.replace("2", "3")):
        s.note("brass", ins.horn, 0.02, 0.5, nm, 1.0, 0)
    x = s.render(hall(seed, 1.6), master_db=-16)
    return d.fade(d.mono(x)[: d.n_of(2.2)], 0, 0.6), False


def moment_your_turn(seed: int = 121, v: int = 0):
    s = Song(100, 2, 4, seed + v, loop=False, tail=2.5, humanize=0)
    s.bus("bells", -16, 0.4)
    s.bus("pad", -26, 0.4, ins.eq_fx(hp=200, lp=3000))
    a, b = [("D5", "A5"), ("A4", "E5")][v % 2]
    s.note("bells", ins.bell_note, 0, 2, a, 0.75, 0, kind="chime", decay=1.2)
    s.note("bells", ins.bell_note, 0.5, 2, b, 0.85, 0, kind="chime", decay=1.4)
    s.note("pad", ins.warm_pad, 0, 1.5, a, 0.6, 0, attack=0.2, release=0.8)
    x = s.render(hall(seed, 1.8), master_db=-16)
    return d.fade(d.mono(x)[: d.n_of(2.4)], 0, 0.6), False


def moment_round_start(seed: int = 122, v: int = 0):
    rng = np.random.default_rng(seed + v)
    s = Song(110, 2, 4, seed + v, loop=False, tail=3.0, humanize=0)
    s.bus("drums", -14, 0.25)
    s.bus("gong", -22, 0.35)
    s.add("drums", ins.frame_drum("tak", 0.7, rng), 0, 1, 0)
    s.add("drums", ins.frame_drum("doum", 1.0, rng), 0.5, 1, 0)
    s.add("gong", ins.gong(d.note_hz("D3") * (1.0 if v == 0 else 0.9), 3.0, 0.8, rng), 0.5, 1, 0)
    x = s.render(hall(seed, 1.8), master_db=-16)
    return d.fade(d.mono(x)[: d.n_of(2.6)], 0, 0.8), False


TRACKS = {
    "menu": menu, "explore_1": explore_1, "explore_2": explore_2, "town": town, "dungeon": dungeon,
    "combat": combat, "boss": boss, "sting_victory": sting_victory, "sting_defeat": sting_defeat,
    "sting_level_up": sting_level_up,
}
