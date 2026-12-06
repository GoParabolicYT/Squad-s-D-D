"""Lantern's themes, part two: reprises of the menu theme and the music of places, all on the D Dorian motif
(D - A . G F | E F G A) and the menu theme's chords (lantern_music.THEME_A / CHORDS_A).

  reprise_solo     the menu theme on a lone harp, with a rolled final chord. One pass, ~85 s.
  reprise_night    slow flute over a dark pad, a few celesta glints. One pass, ~85 s.
  reprise_travel   walking tempo: pizzicato bass, strings, the flute and then the strings carrying the theme.
  reprise_fiddle   the tavern's fiddle plays the theme with cittern and bodhran, ornamented the second time.
  greenhaven_day   fields and woods by day: a 6/8 lute pattern, recorder and strings, the motif in compound time.
  greenhaven_night a 3/4 nocturne: celesta like a music box, harp, pizzicato, a flute answering low.
  greenhaven_town  a 3/4 village dance (Meadowbrook): fiddle, whistle, lute 'oom-pah-pah', bodhran.

Reprises (loops=False) end on their own, with a ring-out tail. The others loop, folded to their exact length.
Each function takes (seed, v) and returns (array, loops).
"""
from __future__ import annotations

import numpy as np

import lantern_dsp as d
import lantern_instruments as ins
import lantern_music as mu
import lantern_music2 as m2
from lantern_dsp import n_of
from lantern_instruments import Song, chord, parse_prog, voice_lead

THEME_A = mu.THEME_A
CHORDS_A = mu.CHORDS_A
THEME_A_CLOSE = "D4:1 A4:1.5 G4:.5 F4:1 | E4:1 F4:.5 G4:.5 A4:1 B4:1 | C5:1.5 D5:.5 C5:1 A4:1 | G4:1 F4:.5 E4:.5 D4:2"
CHORDS_A_CLOSE = "Dm | G | F | A7:2 Dm:2"
MELODY_B = ("F4:3 D4:1 | C4:2 A3:1 C4:1 | E4:1 D4:1 C4:2 | D4:3 A3:1 | F4:3 G4:1 | A4:2 G4:1 F4:1 | G4:1.5 F4:.5 E4:1 D4:1 | "
            "E4:2 C#4:1 A3:1")
CHORDS_B = "Bb | F | C | Dm | Bb | F | Gm:2 C:2 | A"


def _end(x: np.ndarray, keep: float, fout: float) -> np.ndarray:
    """A one-pass piece: cut where the last ring has died away, with a long fade over the very end."""
    return m2._clean_start(d.fade(x[: n_of(keep)], 0.0, fout))


def _roll(s: Song, bus: str, inst, notes, at: float, gap: float = 0.09, vel: float = 0.6, hold: float = 6.0, **kw) -> None:
    for i, m in enumerate(notes):
        s.note(bus, inst, at + i * gap, hold, m, vel * (0.85 + 0.15 * i / max(1, len(notes) - 1)), -0.5 + i / max(1, len(notes) - 1), **kw)


# ============================================================================================= reprises

def reprise_solo(seed: int = 161, v: int = 0):
    """The menu theme on one harp: broken chords in the left hand, the tune high in the right."""
    bpm = 72
    s = Song(bpm, 24, 4, seed, loop=False, tail=7.0, humanize=0.012)
    s.bus("lh", -21, 0.4, ins.eq_fx(hp=60, lp=5000))
    s.bus("rh", -16.5, 0.38, ins.eq_fx(hp=150, lp=8000))
    P = lambda t: parse_prog(t, 4)  # noqa: E731
    sec = [("intro", 0, P("Dm | Bb")), ("A", 2, P(CHORDS_A)), ("B", 10, P(CHORDS_B)), ("close", 18, P(CHORDS_A_CLOSE))]
    pat = [0, 1, 2, 3, 2, 1, 2, 1]
    for name, bar, prog in sec:
        mu.arp(s, "lh", ins.harp, prog, bar * 4, pat, base=43, vel=0.42 if name != "B" else 0.48, pan_spread=0.25, accent=0.2)
    s.line("rh", ins.harp, THEME_A, 2 * 4, vel=0.82, octave=1, pan_pos=0.2)
    s.line("rh", ins.harp, MELODY_B, 10 * 4, vel=0.85, octave=1, pan_pos=0.2)
    s.line("rh", ins.harp, MELODY_B, 10 * 4, vel=0.4, octave=2, pan_pos=0.35)  # octaves in the B part
    s.line("rh", ins.harp, THEME_A_CLOSE, 18 * 4, vel=0.75, octave=1, pan_pos=0.2)
    # the last chord, rolled from the bass up, and a high D to ring over it
    _roll(s, "lh", ins.harp, [38, 45, 50, 53, 57, 62, 65, 69], 22 * 4, 0.11, 0.6, 8)
    s.note("rh", ins.harp, 22 * 4 + 1.2, 8, "D6", 0.5, 0.3)
    x = s.render(mu.hall(seed, 2.8, predelay=0.02), master_db=-18)
    return _end(x, 24 * 4 * 60 / bpm + 5.5, 4.0), False


def reprise_night(seed: int = 162, v: int = 0):
    """Slow flute over a dark pad; celesta glints between the phrases; it settles on D."""
    bpm = 60
    s = Song(bpm, 21, 4, seed, loop=False, tail=8.0, humanize=0.0)
    s.bus("pad", -21, 0.5, ins.eq_fx(hp=50, lp=1500))
    s.bus("flute", -16.5, 0.45, ins.eq_fx(hp=180, lp=6500))
    s.bus("cel", -25, 0.6, ins.eq_fx(hp=300, lp=8000))
    s.bus("bass", -25, 0.25, ins.eq_fx(hp=30, lp=300))
    prog = parse_prog("Dm9 | Dm9 | Bbmaj7 | Bbmaj7 | Gm7 | Gm7 | Asus4 | Am7 | Dm9 | Dm9 | Fmaj7 | C | Bbmaj7 | Gm7 | "
                      "Asus4 | A | Dm9 | Bbmaj7 | Gm7 | Asus4:2 A:2 | Dm9", 4)
    merged = []
    for b, beats, sym in prog:
        if merged and merged[-1][2] == sym:
            merged[-1] = (merged[-1][0], merged[-1][1] + beats, sym)
        else:
            merged.append((b, beats, sym))
    mu.pad(s, "pad", ins.warm_pad, merged, 0, 4, 50, 70, vel=0.5, overlap=1.0, attack=2.0, release=3.0)
    mu.bass(s, "bass", ins.drone, merged, 0, 38, vel=0.45)
    s.line("flute", ins.flute, "D4:2 A4:3 G4:1 F4:2 | E4:2 F4:1 G4:1 A4:4", 2 * 4, vel=0.62, octave=1, breath=0.16)
    s.line("flute", ins.flute, "C5:2 A4:3 G4:1 F4:2 | E4:3 D4:1 D4:4", 6 * 4, vel=0.58, octave=1, breath=0.16)
    s.line("flute", ins.flute, "F4:3 G4:1 A4:2 C5:2 | Bb4:3 A4:1 G4:4 | E4:4 C#4:2 A3:2", 10 * 4, vel=0.6,
           octave=1, breath=0.16)
    s.line("flute", ins.flute, "D4:2 A4:3 G4:1 F4:2 | E4:2 F4:1 E4:1 D4:8", 16 * 4, vel=0.5, octave=1, breath=0.18)
    for bar, nm in [(1, "A5"), (5, "F5"), (9, "D6"), (13, "C6"), (15, "E6"), (19, "A5"), (20, "D6")]:
        s.note("cel", ins.bell_note, bar * 4 + 2, 3, nm, 0.5, 0.3 if bar % 2 else -0.3, kind="celesta", decay=2.2)
    x = s.render(mu.hall(seed, 3.6, predelay=0.03, hf_damp=0.65), master_db=-20)
    return _end(x, 21 * 4 * 60 / bpm + 6.0, 5.0), False


def reprise_travel(seed: int = 163, v: int = 0):
    """On the road: a walking pizzicato bass, strings on the beat, the flute and then the strings carrying the theme."""
    bpm = 100
    bars = 28
    s = Song(bpm, bars, 4, seed, loop=False, tail=6.0, humanize=0.006)
    s.bus("pizz", -20, 0.25, ins.eq_fx(hp=40, lp=2500))
    s.bus("strings", -22, 0.35, ins.eq_fx(hp=90, lp=4500, peaks=[(1200, 2, 1.0)]))
    s.bus("lead", -16.5, 0.32, ins.eq_fx(hp=180, lp=9000))
    s.bus("strlead", -18, 0.35, ins.eq_fx(hp=150, lp=5500))
    s.bus("perc", -25, 0.2, ins.eq_fx(hp=60, lp=6000))
    P = lambda t: parse_prog(t, 4)  # noqa: E731
    sec = [("intro", 0, P("Dm | C")), ("A", 2, P(CHORDS_A)), ("A2", 10, P(CHORDS_A)), ("B", 18, P(CHORDS_B)),
           ("end", 26, P("Gm:2 A:2 | Dm"))]
    prev = None
    for name, bar, prog in sec:
        st = bar * 4
        for b, beats, sym in prog:  # walking bass: root, fifth, octave, a step toward the next chord
            root, ivs = chord(sym)
            r = 38 + ((ins.chord_bass(sym) - 38) % 12)
            walk = [r, r + ivs[2], r + 12, r + ivs[2]] if beats >= 4 else [r, r + ivs[2]]
            for k, m in enumerate(walk[: int(beats)]):
                s.note("pizz", ins.pizz, st + b + k, 1, m, 0.7 if k == 0 else 0.55, -0.1)
            v4 = voice_lead(prev, sym, 4, 52, 70)
            prev = v4
            for k in range(0, int(beats), 2):
                for i, m in enumerate(v4):
                    s.note("strings", ins.strings, st + b + k, 1.6, m, 0.45 if name != "intro" else 0.38, (i - 1.5) * 0.3, attack=0.08,
                           release=0.5)
        for k in range(int(mu.prog_len(prog))):
            s.add("perc", ins.frame_drum("doum" if k % 2 == 0 else "ka", 0.5 if k % 2 == 0 else 0.3, s.rng), st + k, 1, 0.1)
    s.line("lead", ins.flute, THEME_A, 2 * 4, vel=0.8, octave=1, legato=0.95)
    s.line("strlead", ins.strings, THEME_A, 10 * 4, vel=0.72, octave=0, attack=0.08, release=0.5, voices=4)
    s.line("lead", ins.flute, "A4:4 | G4:4 | A4:4 | B4:4 | A4:4 | G4:4 | A4:4 | A4:4", 10 * 4, vel=0.5, octave=1, legato=0.98)
    s.line("lead", ins.flute, MELODY_B, 18 * 4, vel=0.82, octave=1, legato=0.95)
    s.line("lead", ins.flute, "Bb4:2 C#5:2 | D5:4", 26 * 4, vel=0.75, octave=0)
    for i, nm in enumerate(("D3", "A3", "D4", "F4", "A4")):
        s.note("strings", ins.strings, 27 * 4, 6, nm, 0.5, (i - 2) * 0.25, attack=0.2, release=2.5)
    s.note("pizz", ins.pizz, 27 * 4, 1, "D2", 0.8, 0)
    x = s.render(mu.hall(seed, 2.2, predelay=0.015), master_db=-18)
    return _end(x, bars * 4 * 60 / bpm + 4.0, 3.0), False


def reprise_fiddle(seed: int = 164, v: int = 0):
    """The tavern fiddler takes up the menu theme: cittern and bodhran under it, cuts and double stops the second time."""
    bpm = 108
    bars = 28
    s = Song(bpm, bars, 4, seed, loop=False, tail=5.0, humanize=0.006)
    rng = s.rng
    body = [(280, 4.0, 2.5), (470, 3.5, 3.0), (560, 2.5, 3.0), (1350, -3.0, 1.4), (2600, 5.0, 1.2)]
    s.bus("fiddle", -15.5, 0.22, ins.eq_fx(hp=190, lp=9000, peaks=body))
    s.bus("cittern", -20, 0.2, ins.eq_fx(hp=100, lp=6500, peaks=[(320, 2, 1.4), (2400, 2, 1.0)]))
    s.bus("bodhran", -21, 0.12, ins.eq_fx(hp=50, lp=7000))
    s.bus("drone", -26, 0.15, ins.eq_fx(hp=50, lp=900))
    P = lambda t: parse_prog(t, 4)  # noqa: E731
    sec = [("intro", 0, P("Dm | C:2 A:2")), ("A", 2, P(CHORDS_A)), ("B", 10, P(CHORDS_B)), ("A2", 18, P(CHORDS_A)),
           ("end", 26, P("Dm | Dm"))]
    for name, bar, prog in sec:
        st = bar * 4
        for b, beats, sym in prog:
            root, ivs = chord(sym)
            bass_m = 43 + ((root - 43) % 12)
            tri = [d.midi_hz(m) for m in sorted(55 + ((root + iv - 55) % 12) for iv in ivs)]
            for k in range(int(beats)):
                if k % 2 == 0:
                    s.note("cittern", ins.lute, st + b + k, 0.9, bass_m if k == 0 else bass_m + 7, 0.6, -0.25)
                else:
                    s.add("cittern", ins.guitar_strum(tri, s.sec(0.9), 0.32, rng, down=True), st + b + k, 1, 0.2)
                    s.add("cittern", ins.guitar_strum(tri, s.sec(0.4), 0.2, rng, down=False), st + b + k + 0.5, 1, 0.2)
        if name in ("A", "B", "A2"):
            for k in range(int(mu.prog_len(prog))):
                kind, g = [("doum", 0.9), ("ka", 0.4), ("tak", 0.6), ("ka", 0.4)][k % 4]
                s.add("bodhran", ins.frame_drum(kind, g * (0.6 if name == "A" else 0.75), rng), st + k, 1, 0.1)
                s.add("bodhran", ins.frame_drum("ka", 0.25, rng), st + k + 0.5, 1, -0.1)
        if name == "A2":
            s.note("drone", ins.bowed_bass, st, 32, "D2", 0.45)
            s.note("drone", ins.bowed_bass, st, 32, "A2", 0.3)

    def fiddle_line(text, start, vel, ornate):
        for b, length, m in ins.parse_line(text):
            if m is None:
                continue
            s.note("fiddle", m2.fiddle, start + b, length * 0.95, m, vel * (1.1 if b % 4 == 0 else 1.0), 0.05)
            if ornate and length >= 1 and rng.uniform() < 0.5:
                s.note("fiddle", m2.fiddle, start + b - 0.12, 0.1, m + 2, vel * 0.5, 0.05)
            if ornate and length >= 2:
                s.note("fiddle", m2.fiddle, start + b, length * 0.95, 62 if m >= 69 else 57, vel * 0.4, 0.05)
    fiddle_line(THEME_A, 2 * 4, 0.8, False)
    fiddle_line(ins.transpose_line(MELODY_B, 12), 10 * 4, 0.82, False)
    fiddle_line(THEME_A, 18 * 4, 0.85, True)
    fiddle_line("D5:4 | A4:2 D5:2", 26 * 4, 0.8, True)
    s.add("bodhran", ins.frame_drum("doum", 1.0, rng), 27 * 4 + 2, 1, 0)
    x = s.render(mu.hall(seed, 1.1, predelay=0.008, hf_damp=0.5, early=14, early_gain=0.8), master_db=-18)
    return _end(x, bars * 4 * 60 / bpm + 3.0, 2.5), False


# ========================================================================================== Greenhaven

GH_DAY_A = "D4:2 A4:3 G4:1 | F4:2 E4:1 F4:1 G4:1 A4:1 | A4:6 | C5:2 A4:3 G4:1 | F4:2 E4:1 D4:3 | E4:2 F4:1 G4:3 | A4:3 G4:2 E4:1 | D4:6"
GH_DAY_A_CH = "Dm | C | F | F | Bb | C | Am | Dm"
GH_DAY_B = ("F4:2 A4:1 C5:3 | D5:2 C5:1 A4:3 | G4:2 A4:1 Bb4:2 A4:1 | A4:6 | F4:2 A4:1 C5:2 D5:1 | E5:2 D5:1 C5:3 | "
            "Bb4:2 A4:1 G4:2 E4:1 | F4:2 E4:1 D4:3")
GH_DAY_B_CH = "F | Dm | Gm | Dm | F | C | Gm | A:3 Dm:3"


def greenhaven_day(seed: int = 171, v: int = 0):
    """Fields and woods by day: a fingerpicked 6/8 lute, the motif in compound time on a recorder, strings under it."""
    bpb = 6  # eighth notes
    s = Song(168, 48, bpb, seed, humanize=0.006)
    s.bus("lute", -19, 0.25, ins.eq_fx(hp=90, lp=6500, peaks=[(280, 3, 1.4), (2600, 2, 1.0)]))
    s.bus("rec", -16.5, 0.35, ins.eq_fx(hp=250, lp=8000))
    s.bus("strings", -22.5, 0.4, ins.eq_fx(hp=80, lp=3500))
    s.bus("strlead", -18.5, 0.38, ins.eq_fx(hp=150, lp=5500))
    s.bus("harp", -22, 0.45)
    s.bus("bass", -24, 0.15, ins.eq_fx(hp=35, lp=600))
    s.bus("perc", -27, 0.2, ins.eq_fx(hp=60, lp=5000))
    P = lambda t: parse_prog(t, bpb)  # noqa: E731
    plan = [("intro", P("Dm | C | Dm | C")), ("A", P(GH_DAY_A_CH)), ("A2", P(GH_DAY_A_CH)), ("B", P(GH_DAY_B_CH)),
            ("B2", P(GH_DAY_B_CH)), ("A3", P(GH_DAY_A_CH)), ("out", P("Dm | C | Bb | A"))]
    bar = 0
    prev = None
    for name, prog in plan:
        st = bar * bpb
        for b, beats, sym in prog:  # lute: bass, then the chord picked upward and back
            root, ivs = chord(sym)
            low = 43 + ((ins.chord_bass(sym) - 43) % 12)
            ups = [55 + ((root + iv - 55) % 12) for iv in ivs]
            ups = sorted(ups) + [sorted(ups)[0] + 12]
            seq = [low, ups[0], ups[1], low + (7 if 7 in ivs else 12), ups[2], ups[1]]
            for k in range(int(beats)):
                s.note("lute", ins.lute, st + b + k, 1.4 if k % 3 == 0 else 1.0, seq[k % 6], 0.55 if k % 3 == 0 else 0.4, -0.2 + 0.08 * (k % 3))
            s.note("bass", ins.bowed_bass, st + b, beats * 0.95, 38 + ((ins.chord_bass(sym) - 38) % 12), 0.45, 0)
            if name not in ("intro", "out"):
                vl = voice_lead(prev, sym, 3, 52, 69)
                prev = vl
                for i, m in enumerate(vl):
                    s.note("strings", ins.strings, st + b, beats + 0.5, m, 0.42, (i - 1) * 0.4, attack=0.8, release=1.2)
            if name in ("B", "B2", "A3"):
                s.add("perc", ins.frame_drum("doum", 0.45, s.rng), st + b, 1, 0.0)
                s.add("perc", ins.frame_drum("ka", 0.22, s.rng), st + b + 3, 1, 0.1)
        if name in ("A", "A3"):
            s.line("rec", ins.flute, GH_DAY_A, st, vel=0.75, octave=1, legato=0.95, breath=0.12, vib_depth=7, pan_pos=0.15)
        if name == "A2":
            s.line("strlead", ins.strings, GH_DAY_A, st, vel=0.6, octave=0, attack=0.15, release=0.7, voices=4)
            for b, beats, sym in prog:
                root, ivs = chord(sym)
                s.note("harp", ins.harp, st + b + 3, 2, 74 + ((root + ivs[1] - 74) % 12), 0.5, 0.4)
        if name == "B":
            s.line("rec", ins.flute, GH_DAY_B, st, vel=0.75, octave=1, legato=0.95, breath=0.12, vib_depth=7, pan_pos=0.15)
        if name == "B2":
            s.line("strlead", ins.strings, GH_DAY_B, st, vel=0.65, octave=0, attack=0.12, release=0.7, voices=4)
            s.line("rec", ins.flute, "A4:6 | F4:6 | D5:6 | C#5:6 | A4:6 | G4:6 | D5:6 | C#5:3 A4:3", st, vel=0.45, octave=1, legato=0.98,
                   breath=0.12, vib_depth=7, pan_pos=0.3)
        if name == "A3":
            mu.arp(s, "harp", ins.harp, prog, st, [0, 2, 4, 5, 4, 2], base=62, step=1, vel=0.35, pan_spread=0.5, accent=0.1)
        bar += len({int(p[0] // bpb) for p in prog})
    assert bar == 48, bar
    return s.render(mu.hall(seed, 2.4, predelay=0.02), master_db=-20), True


GH_NIGHT_A = "D5:1 A5:1.5 G5:.5 | F5:2 E5:1 | F5:1 G5:1 A5:1 | A5:3 | C6:1 A5:1.5 G5:.5 | F5:2 E5:1 | D5:3 | r:3"
GH_NIGHT_A_CH = "Dm | Bbmaj7 | F | F | Am | C | Dm | Dm"
GH_NIGHT_B = "F5:1.5 E5:.5 D5:1 | C5:3 | Bb4:1 C5:1 D5:1 | A4:3 | G4:1 A4:1 Bb4:1 | C5:1.5 Bb4:.5 A4:1 | G4:3 | A4:3"
GH_NIGHT_B_CH = "Bb | F | Gm | Dm | Gm | C | Gm | A"


def greenhaven_night(seed: int = 172, v: int = 0):
    """A 3/4 nocturne for the meadows at night: celesta like a music box, harp, pizzicato, a low flute answering."""
    s = Song(60, 36, 3, seed, humanize=0.008)
    s.bus("cel", -18, 0.55, ins.eq_fx(hp=300, lp=8000))
    s.bus("harp", -22, 0.5, ins.eq_fx(hp=60, lp=5000))
    s.bus("pizz", -24, 0.3, ins.eq_fx(hp=40, lp=2000))
    s.bus("pad", -24, 0.55, ins.eq_fx(hp=60, lp=1400))
    s.bus("flute", -18, 0.5, ins.eq_fx(hp=150, lp=5000))
    P = lambda t: parse_prog(t, 3)  # noqa: E731
    plan = [("intro", P("Dm | Bbmaj7 | Gm7 | A")), ("A", P(GH_NIGHT_A_CH)), ("B", P(GH_NIGHT_B_CH)), ("A2", P(GH_NIGHT_A_CH)),
            ("out", P("Dm | Bbmaj7 | F | C | Gm | Bbmaj7 | Asus4 | A"))]
    bar = 0
    for name, prog in plan:
        st = bar * 3
        mu.pad(s, "pad", ins.warm_pad, prog, st, 3, 50, 67, vel=0.45, overlap=0.8, attack=1.5, release=2.0)
        for b, beats, sym in prog:
            r = 38 + ((ins.chord_bass(sym) - 38) % 12)
            s.note("pizz", ins.pizz, st + b, 1, r, 0.6, -0.1)
            root, ivs = chord(sym)
            tones = sorted(57 + ((root + iv - 57) % 12) for iv in ivs[:3])
            s.note("harp", ins.harp, st + b + 1, 2, tones[0], 0.4, 0.2)
            s.note("harp", ins.harp, st + b + 1.5, 1.5, tones[1], 0.35, 0.3)
            s.note("harp", ins.harp, st + b + 2, 1, tones[2], 0.35, 0.4)
        bar += len(prog)
    s.line("cel", ins.bell_note, GH_NIGHT_A, 4 * 3, vel=0.7, pan_pos=-0.1, kind="celesta", decay=1.6)
    s.line("cel", ins.bell_note, GH_NIGHT_B, 12 * 3, vel=0.68, octave=1, pan_pos=-0.1, kind="celesta", decay=1.6)
    s.line("flute", ins.flute, GH_NIGHT_A, 20 * 3, vel=0.6, octave=-1, legato=0.97, breath=0.15)
    s.line("cel", ins.bell_note, "r:3 | r:3 | r:3 | A5:3 | r:3 | r:3 | D6:3 | r:3", 20 * 3, vel=0.45, kind="celesta", decay=2.0, pan_pos=0.4)
    s.line("cel", ins.bell_note, "D5:1 A5:2 | F5:3 | r:3 | r:3 | C5:1 G5:2 | E5:3 | r:3 | r:3", 28 * 3, vel=0.45, kind="celesta",
           decay=2.0, pan_pos=0.2)
    return s.render(mu.hall(seed, 3.4, predelay=0.03, hf_damp=0.65), master_db=-20), True


GH_TOWN_A = ("D4:1 A4:1 G4:1 | F4:1.5 E4:.5 F4:1 | G4:1 A4:2 | A4:3 | C5:1 A4:1 G4:1 | F4:1.5 E4:.5 D4:1 | E4:1 F4:1 E4:1 | D4:3 | "
             "D4:1 A4:1 G4:1 | F4:1.5 E4:.5 F4:1 | G4:1 A4:1 Bb4:1 | C5:3 | D5:1 C5:1 A4:1 | G4:1.5 F4:.5 E4:1 | F4:1 E4:1 C#4:1 | D4:3")
GH_TOWN_A_CH = "Dm | Dm | C | F | F | Dm | C | Dm | Dm | Dm | Gm | F | Dm | C | A | Dm"
GH_TOWN_B = ("F4:1 A4:1 C5:1 | F5:2 E5:1 | D5:1 C5:1 Bb4:1 | A4:3 | G4:1 Bb4:1 D5:1 | C5:2 A4:1 | G4:1 A4:1 G4:1 | F4:3 | "
             "F4:1 A4:1 C5:1 | F5:2 G5:1 | A5:1 G5:1 F5:1 | E5:2 D5:1 | C5:1 D5:1 E5:1 | F5:1.5 E5:.5 D5:1 | C#5:1 D5:1 E5:1 | D5:3")
GH_TOWN_B_CH = "F | F | Bb | F | Gm | F | C | F | F | Dm | Dm | C | C | Dm | A | Dm"


def greenhaven_town(seed: int = 173, v: int = 0):
    """Meadowbrook's village dance in 3/4: fiddle and whistle on the tune, lute 'oom-pah-pah', a bodhran on the one."""
    s = Song(132, 76, 3, seed, humanize=0.006)
    rng = s.rng
    body = [(280, 4.0, 2.5), (470, 3.5, 3.0), (560, 2.5, 3.0), (1350, -3.0, 1.4), (2600, 5.0, 1.2)]
    s.bus("fiddle", -16, 0.22, ins.eq_fx(hp=190, lp=9000, peaks=body))
    s.bus("whistle", -18, 0.25, ins.eq_fx(hp=300, lp=9000))
    s.bus("lute", -20, 0.2, ins.eq_fx(hp=100, lp=6500, peaks=[(300, 2, 1.4)]))
    s.bus("bass", -21, 0.15, ins.eq_fx(hp=40, lp=1500))
    s.bus("drum", -22, 0.12, ins.eq_fx(hp=50, lp=7000))
    P = lambda t: parse_prog(t, 3)  # noqa: E731
    plan = [("intro", P("Dm | C | Dm | A")), ("A", P(GH_TOWN_A_CH)), ("B", P(GH_TOWN_B_CH)), ("A2", P(GH_TOWN_A_CH)),
            ("B2", P(GH_TOWN_B_CH)), ("out", P("Dm | C | Bb | A | Dm | C | Dm | A"))]
    bar = 0
    for name, prog in plan:
        st = bar * 3
        for b, beats, sym in prog:
            root, ivs = chord(sym)
            r = 38 + ((ins.chord_bass(sym) - 38) % 12)
            s.note("bass", ins.pizz, st + b, 1, r if (bar + int(b // 3)) % 2 == 0 else r + 7, 0.7, 0.0)
            tri = [d.midi_hz(m) for m in sorted(57 + ((root + iv - 57) % 12) for iv in ivs)]
            for k in (1, 2):
                s.add("lute", ins.guitar_strum(tri, s.sec(0.8), 0.4 if k == 1 else 0.33, rng, down=(k == 1)), st + b + k, 1, 0.2)
            s.add("drum", ins.frame_drum("doum", 0.7, rng), st + b, 1, 0.05)
            s.add("drum", ins.frame_drum("ka", 0.3, rng), st + b + 1, 1, -0.1)
            s.add("drum", ins.frame_drum("ka", 0.3, rng), st + b + 2, 1, -0.1)
        if name in ("A", "A2"):
            s.line("fiddle", m2.fiddle, GH_TOWN_A, st, vel=0.8, legato=0.95, pan_pos=0.05)
            if name == "A2":
                s.line("whistle", ins.flute, GH_TOWN_A, st, vel=0.55, octave=1, legato=0.9, breath=0.07, vib_depth=8, pan_pos=0.3)
        if name in ("B", "B2"):
            s.line("whistle", ins.flute, GH_TOWN_B, st, vel=0.75, octave=1 if name == "B" else 0, legato=0.9, breath=0.07, vib_depth=8,
                   pan_pos=0.3)
            if name == "B2":
                s.line("fiddle", m2.fiddle, GH_TOWN_B, st, vel=0.75, octave=0, legato=0.95, pan_pos=0.05)
            else:
                for b, beats, sym in prog:  # the fiddle holds the harmony under the whistle
                    root, ivs = chord(sym)
                    s.note("fiddle", m2.fiddle, st + b, beats * 0.95, 62 + ((root + ivs[1] - 62) % 12), 0.45, 0.05, vib_depth=10)
        bar += len(prog)
    assert bar == 76, bar
    return s.render(mu.hall(seed, 1.4, predelay=0.01, hf_damp=0.5, early=12, early_gain=0.6), master_db=-18), True


TRACKS = {
    "reprise_solo": reprise_solo, "reprise_night": reprise_night, "reprise_travel": reprise_travel, "reprise_fiddle": reprise_fiddle,
    "greenhaven_day": greenhaven_day, "greenhaven_night": greenhaven_night, "greenhaven_town": greenhaven_town,
}
