"""Lantern's battle music, part three, in the language of lantern_music.py (the D Dorian motif D - A . G F | E F G A):

  combat_monsters (+_hi)  the big ones (ogres, trolls, giants, owlbears): a lumbering half-time stomp, the motif
                          augmented in the low brass, a crunching 3+3+2 string-and-brass ostinato, choir roars,
                          a lament in the high strings. 108 bpm, 48 bars. The _hi layer has the same tempo, bars
                          and length to the sample (16th strings, anvils, brass rips, doubled stomps).
  sting_combat_monsters   its intro: two stomps, a low brass roar sliding up, the motif's head in the horns.

Each function takes (seed, v) and returns (array, loops). Loops are folded to their exact length.
"""
from __future__ import annotations

import lantern_dsp as d
import lantern_instruments as ins
import lantern_music as mu
from lantern_instruments import Song, voice_lead
from lantern_music3 import P4, _intro, clang, crash, glide_strings, sixteenths, stabs, tom_run, war_drums

BPM, BARS = 108, 48

MON_A = "Dm | Bb | Gm | A | Dm | Bb | C:2 A:2 | Dm"
MON_A_MEL = "D3:3 A3:1 | A3:2 G3:1 F3:1 | E3:2 F3:1 G3:1 | A3:4 | C4:3 A3:1 | A3:2 G3:1 F3:1 | E3:3 D3:1 | D3:4"
MON_B = "Bb | C | Dm | Dm | Gm | A | Dm | Dm | Bb | Gm | A | A"
MON_B_MEL = ("F5:3 E5:1 | D5:2 C5:2 | D5:3 A4:1 | A4:4 | Bb4:2 D5:2 | C#5:2 E5:2 | F5:3 E5:1 | D5:4 | "
             "D5:2 F5:2 | G5:2 Bb5:2 | A5:4 | C#5:2 E5:2")
MON_BRK = "Dm | Dm | Eb | Eb | Dm | Dm | A | A"
MON_SEC = {"intro": 0, "A": 4, "B": 20, "brk": 32, "A2": 40}
MON_PLAN = [("intro", "Dm | Dm | Dm | A"), ("A", MON_A + " | " + MON_A), ("B", MON_B), ("brk", MON_BRK), ("A2", MON_A)]


def _stomp(s: Song, bus: str, start: float, bars: int, vel: float, heavy: bool = True) -> None:
    """Half-time footfalls: the biggest drum on 1 and 3, a lower thud just after, toms dragging into the next bar."""
    rng = s.rng
    for bar in range(bars):
        st = start + bar * 4
        s.add(bus, ins.taiko(vel, rng, 0.62), st, 1, 0.0)
        s.add(bus, ins.taiko(vel * 0.8, rng, 0.58), st + 2, 1, 0.0)
        if heavy:
            s.add(bus, ins.taiko(vel * 0.55, rng, 0.7), st + 0.5, 1, -0.2)
            s.add(bus, ins.taiko(vel * 0.5, rng, 0.7), st + 3.25, 1, 0.2)
            s.add(bus, ins.frame_drum("doum", vel * 0.5, rng), st + 1.5, 1, 0.3)
            s.add(bus, ins.frame_drum("doum", vel * 0.45, rng), st + 3.5, 1, -0.3)
        if bar % 4 == 3:
            tom_run(s, bus, st + 3, vel * 0.9, 4, 0.25, 160, 70)


def _crunch(s: Song, bus: str, prog, start: float, vel: float) -> None:
    """The ostinato: low spiccato strings in 3+3+2 eighths, the accents an octave down."""
    acc = {0: 1.0, 3: 0.9, 6: 0.85}
    for b, beats, sym in prog:
        r = 38 + ((ins.chord_bass(sym) - 38) % 12)
        for k in range(int(beats * 2)):
            m = r - (12 if k % 8 in (0, 3, 6) else 0)
            s.note(bus, ins.spiccato, start + b + k * 0.5, 0.4, m + 12, vel * acc.get(k % 8, 0.5), -0.15)


def combat_monsters(seed: int = 185, v: int = 0):
    """Ogres, trolls, giants: a lumbering stomp, the motif augmented in the low brass, choir roars, a high string lament."""
    s = Song(BPM, BARS, 4, seed, humanize=0.005)
    rng = s.rng
    s.bus("low", -19.5, 0.15, ins.eq_fx(hp=35, lp=1400))
    s.bus("brass", -16.5, 0.3, ins.eq_fx(hp=45, lp=2600, peaks=[(500, 2, 1.0)]))
    s.bus("strlead", -18.5, 0.35, ins.eq_fx(hp=200, lp=7000))
    s.bus("pad", -24, 0.4, ins.eq_fx(hp=90, lp=2400))
    s.bus("choir", -21, 0.5, ins.vowel_fx("a", 4500, "o", 0.35))
    s.bus("drums", -16, 0.2, ins.eq_fx(hp=28, lp=8000))
    s.bus("drone", -25, 0.25, ins.eq_fx(hp=28, lp=450))
    s.bus("roar", -22, 0.5, ins.eq_fx(hp=60, lp=2200))
    s.bus("cym", -28, 0.4, ins.eq_fx(hp=2500))
    for name, txt in MON_PLAN:
        prog = P4(txt)
        st = MON_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        if name in ("intro", "brk"):
            s.note("drone", ins.drone, st, bars * 4 + 2, "D2", 0.8)
            s.note("drone", ins.drone, st, bars * 4 + 2, "A1", 0.5)
            _stomp(s, "drums", st, bars, 0.85, heavy=False)
            for k in range(0, bars, 2):  # a roar: low brass sliding up a fourth, the strings under it
                r = ins.chord_bass(prog[min(len(prog) - 1, k)][2])
                m = 38 + ((r - 38) % 12)
                s.note("roar", glide_strings, st + k * 4 + 1, 2.6, m, 0.8, 0.0, start_ratio=0.75, glide=0.9, attack=0.2, release=1.0,
                       voices=3)
            if name == "brk":
                mu.pad(s, "choir", ins.choir_voice, prog, st, 3, 50, 64, vel=0.5, attack=1.2, release=1.5)
                _crunch(s, "low", prog[4:], st + 16, 0.6)
            continue
        _crunch(s, "low", prog, st, 0.82)
        _stomp(s, "drums", st, bars, 0.95 if name in ("B", "A2") else 0.88)
        mu.pad(s, "pad", ins.strings, prog, st, 4, 48, 66, vel=0.45, attack=0.3, release=0.6)
        prev = None
        for b, beats, sym in prog:  # choir roars on the downbeats
            if int(b) % 8 != 0:
                continue
            vl = voice_lead(prev, sym, 4, 50, 67)
            prev = vl
            for i, m in enumerate(vl):
                s.note("choir", ins.choir_voice, st + b, 1.2, m, 0.85, (i - 1.5) * 0.3, attack=0.04, release=0.8)
        s.add("cym", crash(rng), st, 1.0, -0.3)
    for name in ("A", "A2"):
        st = MON_SEC[name] * 4
        s.line("brass", ins.horn, MON_A_MEL, st, vel=0.85, pan_pos=-0.1)
        s.line("brass", ins.horn, MON_A_MEL, st, vel=0.55, octave=1, pan_pos=0.15)
        if name == "A":
            s.line("brass", ins.horn, MON_A_MEL, st + 32, vel=0.9, pan_pos=-0.1)
            s.line("brass", ins.horn, MON_A_MEL, st + 32, vel=0.6, octave=1, pan_pos=0.15)
            s.line("strlead", ins.strings, MON_A_MEL, st + 32, vel=0.6, octave=2, attack=0.08, release=0.4, voices=4)
        else:
            s.line("strlead", ins.strings, MON_A_MEL, st, vel=0.72, octave=2, attack=0.06, release=0.4, voices=4)
    b = MON_SEC["B"] * 4
    s.line("strlead", ins.strings, MON_B_MEL, b, vel=0.75, attack=0.08, release=0.5, voices=4)
    for pb, beats, sym in P4(MON_B):  # the brass holds the roots under the lament
        r = ins.chord_bass(sym)
        s.note("brass", ins.horn, b + pb, beats * 0.95, 38 + ((r - 38) % 12), 0.7, -0.1)
        s.note("brass", ins.horn, b + pb, beats * 0.95, 45 + ((r - 38) % 12), 0.5, 0.1)
    return s.render(mu.hall(seed, 2.3, predelay=0.025, hf_damp=0.6), master_db=-17), True


def combat_monsters_hi(seed: int = 186, v: int = 0):
    """On top of combat_monsters (108 bpm, 48 bars, the same chords): 16th strings, anvils, brass rips, doubled stomps."""
    s = Song(BPM, BARS, 4, seed, humanize=0.003)
    rng = s.rng
    s.bus("hiost", -21.5, 0.2, ins.eq_fx(hp=300, lp=7000))
    s.bus("stab", -19.5, 0.25, ins.eq_fx(hp=60, lp=3000, peaks=[(500, 3, 1.0)]))
    s.bus("hidrums", -17, 0.15, ins.eq_fx(hp=30, lp=8500))
    s.bus("anvil", -27, 0.35, ins.eq_fx(hp=400, lp=8000))
    for name, txt in MON_PLAN:
        prog = P4(txt)
        st = MON_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        quiet = name in ("intro", "brk")
        sixteenths(s, "hiost", prog, st, 62, 0.5 if quiet else 0.7, pat=(0, 0, 2, 0, 1, 0, 2, 3))
        war_drums(s, "hidrums", st, bars, 0.55 if quiet else 0.8, pitch=0.7, roll_every=4)
        if quiet:
            continue
        stabs(s, "stab", prog, st, 45, 60, 0.85, rhythm=(0, 1.5, 3))
        for bar in range(bars):  # the anvil on 2 and 4
            for k in (1, 3):
                s.add("anvil", clang(d.note_hz("D5") * (1.0 if k == 1 else 0.94), 1.4, 0.7 if k == 1 else 0.85, rng), st + bar * 4 + k, 1,
                      0.3 if k == 1 else -0.3)
        for bar in range(0, bars, 2):  # brass rips up into every other downbeat
            r = ins.chord_bass(prog[min(len(prog) - 1, bar)][2])
            m = 50 + ((r - 50) % 12)
            s.note("stab", glide_strings, st + bar * 4 - 0.5, 0.9, m, 0.7, 0.0, start_ratio=0.7, glide=0.22, attack=0.05, release=0.3)
    return s.render(mu.hall(seed, 2.3, predelay=0.025, hf_damp=0.6), master_db=-17), True


def sting_combat_monsters(seed: int = 196, v: int = 0):
    """Something big steps out: two stomps, a low brass roar sliding up, the motif's head in the horns."""
    s = Song(BPM, 2, 4, seed, loop=False, tail=4.0, humanize=0.0)
    rng = s.rng
    s.bus("drums", -14, 0.2, ins.eq_fx(hp=28, lp=7000))
    s.bus("roar", -17, 0.45, ins.eq_fx(hp=50, lp=2200))
    s.bus("horn", -17, 0.35, ins.eq_fx(hp=60, lp=3000))
    s.add("drums", ins.taiko(1.0, rng, 0.6), 0, 1, 0)
    s.add("drums", ins.taiko(0.95, rng, 0.56), 1.0, 1, 0)
    s.add("drums", ins.taiko(0.8, rng, 0.62), 3.0, 1, 0)
    s.note("roar", glide_strings, 0.0, 2.4, "D2", 0.9, 0.0, start_ratio=0.75, glide=0.9, attack=0.15, release=1.0, voices=3)
    s.note("roar", glide_strings, 0.0, 2.4, "A2", 0.6, 0.0, start_ratio=0.75, glide=0.9, attack=0.15, release=1.0, voices=3)
    s.line("horn", ins.horn, "D3:2 A3:2", 2.0, vel=0.9)
    s.line("horn", ins.horn, "D4:2 A4:2", 2.0, vel=0.6)
    return _intro(s, seed, 3.6), False


TRACKS = {"combat_monsters": combat_monsters, "combat_monsters_hi": combat_monsters_hi, "sting_combat_monsters": sting_combat_monsters}
