"""Lantern's battle music, part two, in the language of lantern_music.py (the D Dorian motif D - A . G F | E F G A):

  combat_hi, boss_hi      intensity layers for music.combat and music.boss: the same tempo, bars and length to the
                          sample, written over the same chords, to play in sync on top (16th-note strings, brass
                          stabs, war drums) for low HP or the boss's turn.
  combat_undead (+_hi)    a horror ambush: the motif with a flat fifth (D Ab G F | Eb F G Ab), col legno ticks,
                          screeching strings, a chanting choir. 132 bpm, 60 bars.
  combat_beasts (+_hi)    wild beasts: the motif as a hunting-horn call over 3+3+2 tribal drums, string howls.
                          144 bpm, 64 bars.
  combat_brawl (+_hi)     a tavern brawl: a D Dorian reel built on the motif, fiddle, cittern, bodhran, chopping bass.
  combat_goblins (+_hi)   goblins: a skittering xylophone motif, sneaky pizzicato, bassoon, piccolo jeers. 152 bpm.
  combat_bandits (+_hi)   bandits and soldiers: a field-drum march with the motif as the march tune. 120 bpm.
  sting_combat_*          2-4 s openers for each combat track (undead, beasts, goblins, bandits, brawl).
  sting_victory_small     a modest win: harp, horn and strings on D major.
  roll_*                  dice-result stings (mono, under 1.5 s, quiet): success chime, fail thud, natural-20
                          fanfare (the motif's head), natural-1 comic slide.

Each function takes (seed, v) and returns (array, loops). Loops are folded to their exact length.
"""
from __future__ import annotations

import numpy as np

import lantern_dsp as d
import lantern_instruments as ins
import lantern_music as mu
import lantern_music2 as m2
from lantern_dsp import TAU, n_of, tvec
from lantern_instruments import Song, chord, parse_prog, voice_lead

P4 = lambda t: parse_prog(t, 4)  # noqa: E731


# ------------------------------------------------------------------------------------------ instruments

def col_legno(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    """The wood of the bow on the string: a dry tick with a ghost of pitch."""
    n = n_of(0.12)
    t = tvec(n)
    tone = d.saw(f * 2 ** (rng.uniform(-12, 12) / 1200), n, rng.uniform()) * np.exp(-t / 0.016)
    click = d.band(rng.standard_normal(n), 1500, 7500, 1) * np.exp(-t / 0.004)
    click = click / (np.std(click[:200]) + 1e-9) * 0.25
    return d.fade((0.6 * d.lowpass(tone, 3500, 2) + click) * vel, 0.0005, 0.02)


def glide_strings(f: float, dur: float, vel: float, rng: np.random.Generator, start_ratio: float = 0.75,
                  glide: float = 0.6, attack: float = 0.25, release: float = 0.9, voices: int = 3) -> np.ndarray:
    """Section strings sliding up into the note: a howl."""
    n = n_of(dur + release)
    t = tvec(n)
    u = np.clip(t / glide, 0, 1)
    bend = start_ratio ** (1 - (1 - (1 - u) ** 2))
    out = np.zeros(n)
    for v in range(voices):
        fv = d.vibrato(n, f * 2 ** (rng.uniform(-9, 9) / 1200), rng.uniform(4.8, 5.8), 14, delay=glide, rng=rng, drift_cents=3)
        out += d.saw(fv * bend, phase0=rng.uniform())
    env = d.env_adsr(n, attack, 0.5, 0.85, release, hold=dur)
    return out / np.sqrt(voices) * env * vel


def clang(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    """An anvil struck: inharmonic metal partials and a hard click."""
    n = n_of(max(dur, 1.4))
    ratios = [1.0, 2.76, 4.1, 5.4, 6.9]
    x = d.modal(n, [f * r * rng.uniform(0.995, 1.005) for r in ratios], [1, 0.6, 0.45, 0.3, 0.2], [0.55, 0.32, 0.2, 0.14, 0.1])
    click = d.band(rng.standard_normal(n), 2000, 9000, 1) * d.env_exp(n, 0.003)
    click = click / (np.std(click[:300]) + 1e-9) * 0.2
    x[:12] *= np.linspace(0, 1, 12)
    return d.fade((x + click) * vel, 0.0005, 0.25)


def crash(rng: np.random.Generator, dur: float = 2.4) -> np.ndarray:
    return ins.cymbal_swell(dur, rng, rev=False)


def groan(f: float, dur: float, vel: float, rng: np.random.Generator, drop: float = 0.667) -> np.ndarray:
    """A muted brass slide downward with a closing 'wah': unlucky, not unkind."""
    n = n_of(dur + 0.15)
    t = tvec(n)
    u = np.clip(t / dur, 0, 1)
    fv = f * drop ** (u ** 1.6) * (1 + 0.014 * np.sin(TAU * 6.5 * t) * np.clip((t - dur * 0.55) / (dur * 0.3), 0, 1))
    src = 0.6 * d.saw(fv) + 0.4 * d.pulse(fv, 0.35)
    x = d.stft_filter(src, lambda tt, ff: d.lp(ff[None, :], (2000 - 1500 * np.clip(tt / dur, 0, 1) ** 0.8)[:, None], 2), nfft=1024, hop=256)
    env = d.env_adsr(n, 0.035, 0.2, 0.85, 0.15, hold=dur)
    return x * env * vel * 0.5


# --------------------------------------------------------------------------------------------- helpers

def sixteenths(s: Song, bus: str, prog, start: float, base: int, vel: float, pat=(0, 2, 1, 2, 3, 2, 1, 2),
               pan: float = 0.25, step: float = 0.25) -> None:
    """A driving string figure on the chord tones (root, third, fifth, octave)."""
    for b, beats, sym in prog:
        root, ivs = chord(sym)
        r = base + ((root - base) % 12)
        tones = [r, r + ivs[1], r + ivs[2], r + 12]
        k = 0
        while k * step < beats - 1e-6:
            pos = k * step
            acc = 1.0 if pos % 1 == 0 else (0.75 if (pos * 2) % 1 == 0 else 0.6)
            s.note(bus, ins.spiccato, start + b + pos, step * 0.9, tones[pat[k % len(pat)]], vel * acc, pan if k % 2 else -pan)
            k += 1


def stabs(s: Song, bus: str, prog, start: float, lo: int, hi: int, vel: float, rhythm=(0, 1.5, 3), dur: float = 0.45,
          inst=ins.horn, voices: int = 3, **kw) -> None:
    """Short chord hits in a 3+3+2 rhythm, voice-led."""
    prev = None
    for b, beats, sym in prog:
        v = voice_lead(prev, sym, voices, lo, hi)
        prev = v
        for off in range(0, int(round(beats)), 4):
            for k in rhythm:
                if off + k < beats - 1e-6:
                    for i, m in enumerate(v):
                        s.note(bus, inst, start + b + off + k, dur, m, vel * (1.0 if k == 0 else 0.82), (i - (voices - 1) / 2) * 0.3, **kw)


def war_drums(s: Song, bus: str, start: float, bars: int, vel: float, pitch: float = 0.85, roll_every: int = 2,
              offbeats: bool = True) -> None:
    rng = s.rng
    for bar in range(bars):
        st = start + bar * 4
        for beat in range(4):
            s.add(bus, ins.taiko(vel * (1.0 if beat in (0, 2) else 0.72), rng, pitch * (1.0 if beat % 2 == 0 else 1.18)), st + beat, 1, 0.0)
        if offbeats:
            for k in (1, 3, 5, 7):
                s.add(bus, ins.frame_drum("ka", vel * 0.4, rng), st + k * 0.5, 1, -0.3)
        if roll_every and bar % roll_every == roll_every - 1:
            for k in range(4):
                s.add(bus, ins.frame_drum("tak", vel * (0.45 + 0.13 * k), rng), st + 3 + k * 0.25, 1, 0.3)


def tom_run(s: Song, bus: str, at: float, vel: float, count: int = 8, step: float = 0.25, hi: float = 220, lo: float = 75) -> None:
    for j, f in enumerate(np.geomspace(hi, lo, count)):
        s.add(bus, ins.tom(float(f), vel * (0.5 + 0.5 * j / max(1, count - 1)), s.rng), at + j * step, 1, 0.4 - 0.8 * j / max(1, count - 1))


def _midi(name: str, octave: int = 0) -> int:
    return d.note_midi(name) + 12 * octave


# ======================================================================================= intensity layers

def combat_hi(seed: int = 131, v: int = 0):
    """On top of music.combat (138 bpm, 68 bars, the same chords): 16th strings, brass stabs, war drums."""
    s = Song(138, 68, 4, seed, humanize=0.003)
    s.bus("hiost", -21, 0.2, ins.eq_fx(hp=300, lp=7000))
    s.bus("stab", -20, 0.25, ins.eq_fx(hp=90, lp=4000, peaks=[(800, 2, 1.0)]))
    s.bus("hidrums", -17.5, 0.15, ins.eq_fx(hp=35, lp=9000))
    s.bus("trem", -24, 0.35, ins.eq_fx(hp=250, lp=6500))
    s.bus("cym", -27, 0.4, ins.eq_fx(hp=2500))
    sec = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 60}
    A = P4(mu.COMBAT_A + " | " + mu.COMBAT_A)
    plan = [("intro", P4("Dm | Dm | Dm | Dm")), ("A", A), ("B", P4(mu.COMBAT_B)),
            ("brk", P4("Dm | Dm | Bb | Bb | Gm | Gm | A | A")), ("A2", A), ("turn", P4("Bb | C | Dm | Dm | Bb | C | A | A"))]
    for name, prog in plan:
        st = sec[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        if name == "brk":
            # the break builds: tremolo strings climb, the drums thicken bar by bar
            for b, beats, sym in prog:
                root, ivs = chord(sym)
                for i, iv in enumerate(ivs[:3]):
                    s.note("trem", m2.trem_strings, st + b, beats, 62 + ((root - 62) % 12) + iv + 12 * (b >= 16), 0.5 + 0.03 * b / 4,
                           (i - 1) * 0.4, attack=0.3, release=0.5, rate=12.0)
            for bar in range(bars):
                for k in range(2 if bar < 4 else 4):
                    s.add("hidrums", ins.taiko(0.55 + 0.06 * bar, s.rng, 0.8), st + bar * 4 + k * (2 if bar < 4 else 1), 1, 0)
            tom_run(s, "hidrums", st + bars * 4 - 2, 0.9)
            continue
        sixteenths(s, "hiost", prog, st, 74, 0.55 if name == "intro" else 0.7)
        war_drums(s, "hidrums", st, bars, 0.6 if name == "intro" else 0.85)
        if name not in ("intro",):
            stabs(s, "stab", prog, st, 55, 70, 0.85)
            s.add("cym", crash(s.rng), st, 1.0, 0.3)
        if name == "turn":
            tom_run(s, "hidrums", st + bars * 4 - 2, 1.0)
    s.add("cym", ins.cymbal_swell(2.5, s.rng), sec["A"] * 4 - 2.5 / s.beat, 0.8, -0.3, exact=True)
    return s.render(mu.hall(seed, 1.8, predelay=0.015), master_db=-17), True


BOSS_A = "Cm | Ab | Db | Cm | Eb | Ab | Db | Cm | Cm | Ab | Db | Cm | Eb | Ab | Db | Cm"
BOSS_B = "Ab | Bb | Cm | Cm | Ab | Bb | G | G | Ab | Bb | Cm | Eb | Fm | Db | G | G"


def boss_hi(seed: int = 132, v: int = 0):
    """On top of music.boss (126 bpm, 64 bars, C Phrygian): 16th strings, chanted choir hits, anvils, brass rips."""
    s = Song(126, 64, 4, seed, humanize=0.003)
    s.bus("hiost", -21, 0.2, ins.eq_fx(hp=300, lp=7000))
    s.bus("stab", -19.5, 0.25, ins.eq_fx(hp=60, lp=3500, peaks=[(550, 3, 1.0)]))
    s.bus("choir", -20.5, 0.45, ins.vowel_fx("a", 5500, "o", 0.3))
    s.bus("hidrums", -17, 0.15, ins.eq_fx(hp=30, lp=9000))
    s.bus("anvil", -26, 0.35, ins.eq_fx(hp=400, lp=9000))
    s.bus("cym", -27, 0.4, ins.eq_fx(hp=2500))
    sec = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 60}
    plan = [("intro", P4("Cm | Cm | Cm | Db")), ("A", P4(BOSS_A)), ("B", P4(BOSS_B)),
            ("brk", P4("Cm | Cm | Db | Db | Cm | Cm | G | G")), ("A2", P4(BOSS_A)), ("turn", P4("Ab | Bb | G | G"))]
    for name, prog in plan:
        st = sec[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        sixteenths(s, "hiost", prog, st, 72, 0.5 if name in ("intro", "brk") else 0.72, pat=(0, 0, 2, 0, 1, 0, 2, 3))
        war_drums(s, "hidrums", st, bars, 0.65 if name in ("intro", "brk") else 0.9, pitch=0.75)
        if name in ("intro",):
            continue
        prev = None
        for b, beats, sym in prog:  # chanted hits on 1 and the 'and' of 2
            vl = voice_lead(prev, sym, 4, 55, 74)
            prev = vl
            for k in (0, 2.5):
                for i, m in enumerate(vl):
                    s.note("choir", ins.choir_voice, st + b + k, 0.5, m, 0.85, (i - 1.5) * 0.3, attack=0.03, release=0.3)
        if name != "brk":
            stabs(s, "stab", prog, st, 48, 64, 0.9, rhythm=(0, 0.75, 3))
            for bar in range(bars):  # the anvil on 4, every bar
                s.add("anvil", clang(d.note_hz("C5") * (1.0 if bar % 2 == 0 else 1.06), 1.4, 0.8, s.rng), st + bar * 4 + 3, 1, 0.35)
            s.add("cym", crash(s.rng), st, 1.0, -0.3)
        for bar in range(0, bars, 2):  # brass rips up into every other downbeat
            r = ins.chord_bass(prog[min(len(prog) - 1, bar)][2])
            m = 48 + ((r - 48) % 12)
            s.note("stab", glide_strings, st + bar * 4 - 0.5, 0.9, m + 12, 0.7, 0.0, start_ratio=0.7, glide=0.22, attack=0.05,
                   release=0.3)
    tom_run(s, "hidrums", sec["brk"] * 4 - 2, 1.0, 8)
    tom_run(s, "hidrums", sec["A2"] * 4 - 2, 1.0, 8)
    tom_run(s, "hidrums", 64 * 4 - 2, 1.0, 8)
    return s.render(mu.hall(seed, 2.2, predelay=0.02), master_db=-16), True


# ===================================================================================== combat: undead

UNDEAD_MOTIF = "D3:2 Ab3:3 G3:1 F3:2 | Eb3:2 F3:1 G3:1 Ab3:4 | C4:2 Ab3:3 G3:1 F3:2 | Eb3:3 D3:1 D3:4"
UNDEAD_A = "Dm | Bbm | Eb | Fm | Fm | Bbm | Eb | Dm"
UNDEAD_B = "Bbm | Bbm | Fm | Fm | Gb | Gb | A | A | Bbm | Bbm | Fm | Dm | Eb | Eb | A | A"
UNDEAD_B_MEL = ("F5:2 Eb5:1 Db5:1 | C5:4 | Ab5:2 G5:1 F5:1 | F5:4 | Gb5:2 F5:1 Eb5:1 | Db5:4 | E5:2 C#5:2 | A4:4 | "
                "F5:2 Eb5:1 Db5:1 | Bb4:4 | C5:2 Db5:1 Eb5:1 | F5:4 | Eb5:2 G5:2 | Bb5:4 | A5:2 E5:2 | C#5:4")
UNDEAD_SEC = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 56}
UNDEAD_PLAN = [("intro", "Dm | Dm | Dm | Eb"), ("A", UNDEAD_A + " | " + UNDEAD_A), ("B", UNDEAD_B),
               ("brk", "Dm | Dm | Eb | Eb | Dm | Dm | Bbm | A"), ("A2", UNDEAD_A + " | Bbm | Gb | Eb | A"), ("turn", "Dm | Eb | Dm | A")]


def _creep(s: Song, bus: str, prog, start: float, vel: float) -> None:
    """Low strings: the root and the half step above it, in 8ths."""
    pat = [0, 0, 1, 0, 0, 1, 0, 12]
    acc = [1.0, 0.55, 0.8, 0.6, 0.95, 0.75, 0.6, 0.7]
    for b, beats, sym in prog:
        r = 38 + ((ins.chord_bass(sym) - 38) % 12)
        for k in range(int(beats * 2)):
            s.note(bus, ins.spiccato, start + b + k * 0.5, 0.45, r + pat[k % 8], vel * acc[k % 8], -0.25)


def combat_undead(seed: int = 141, v: int = 0):
    """Ghouls out of the grass: a creeping half-step ostinato, the motif with a flat fifth in the brass, screeches."""
    s = Song(132, 60, 4, seed, humanize=0.004)
    rng = s.rng
    s.bus("low", -19.5, 0.15, ins.eq_fx(hp=40, lp=1600))
    s.bus("tick", -24, 0.3, ins.eq_fx(hp=600, lp=8000))
    s.bus("brass", -17.5, 0.3, ins.eq_fx(hp=50, lp=3200, peaks=[(600, 2, 1.0)]))
    s.bus("strlead", -18.5, 0.35, ins.eq_fx(hp=200, lp=7000))
    s.bus("choir", -20, 0.5, ins.vowel_fx("a", 5000, "o", 0.4))
    s.bus("drums", -17, 0.2, ins.eq_fx(hp=30, lp=9000))
    s.bus("drone", -24, 0.3, ins.eq_fx(hp=30, lp=600))
    s.bus("screech", -26, 0.6, ins.eq_fx(hp=900, lp=9000))
    s.bus("cel", -27, 0.7, ins.eq_fx(hp=300, lp=7000))
    for name, txt in UNDEAD_PLAN:
        prog = P4(txt)
        st = UNDEAD_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        if name in ("intro", "brk"):
            s.note("drone", ins.drone, st, bars * 4 + 2, "D2", 0.8)
            s.note("drone", ins.drone, st, bars * 4 + 2, "Eb2" if name == "brk" else "A2", 0.4)
            for k in range(bars * 8):  # col legno ticks, uneven accents
                if rng.uniform() < (0.8 if k % 2 == 0 else 0.45):
                    s.note("tick", col_legno, st + k * 0.5, 0.2, rng.choice([74, 75, 81, 86]), 0.5 + 0.4 * (k % 8 in (0, 3, 6)),
                           rng.uniform(-0.5, 0.5))
            for bar in range(bars):  # a heartbeat
                s.add("drums", ins.taiko(0.7, rng, 0.7), st + bar * 4, 1, 0)
                s.add("drums", ins.taiko(0.45, rng, 0.7), st + bar * 4 + 0.55, 1, 0)
            if name == "brk":
                s.line("cel", ins.bell_note, "D5:1 Ab5:1.5 G5:.5 F5:1 | Eb5:4", st + 8, vel=0.55, pan_pos=0.3, kind="celesta", decay=2.4)
                s.line("cel", ins.bell_note, "D5:1 Ab5:1.5 G5:.5 F5:1 | E5:1 Eb5:3", st + 24, vel=0.5, pan_pos=-0.3, kind="celesta", decay=2.4)
                mu.pad(s, "choir", ins.choir_voice, prog, st, 3, 50, 65, vel=0.45, attack=2.0, release=2.0)
            s.add("screech", m2._screech(3.0, rng, d.note_hz("A5"), d.note_hz("D7"), 2), st + bars * 4 - 6, 0.7, 0.4)
            if name == "intro":
                tom_run(s, "drums", st + bars * 4 - 2, 0.9)
            else:
                mu._drums(s, st + (bars - 2) * 4, 2, 0.8)
            continue
        _creep(s, "low", prog, st, 0.8)
        mu._drums(s, st, bars, 0.9 if name in ("B", "A2") else 0.8)
        for bar in range(bars):
            if bar % 2 == 0:
                s.add("drums", ins.taiko(0.9, rng, 0.8), st + bar * 4 + 2.5, 1, 0.1)
        for bar in range(0, bars, 8):  # a screech every eight bars, pitch climbing through the section
            f0 = d.note_hz("Bb5") * 2 ** (bar / 48)
            s.add("screech", m2._screech(2.4, rng, f0, f0 * 3.2, 2), st + bar * 4 + 3, 0.6, rng.uniform(-0.5, 0.5))
    a = UNDEAD_SEC["A"] * 4
    s.line("brass", ins.horn, UNDEAD_MOTIF, a, vel=0.9)
    s.line("brass", ins.horn, UNDEAD_MOTIF, a, vel=0.6, octave=-1)
    s.line("brass", ins.horn, UNDEAD_MOTIF, a + 32, vel=0.95)
    s.line("strlead", m2.trem_strings, UNDEAD_MOTIF, a + 32, vel=0.7, octave=2, attack=0.05, release=0.3, rate=11.0)
    mu.pad(s, "choir", ins.choir_voice, P4(UNDEAD_A), a + 32, 4, 52, 70, vel=0.5, attack=0.8, release=1.2)
    b = UNDEAD_SEC["B"] * 4
    s.line("strlead", ins.strings, UNDEAD_B_MEL, b, vel=0.78, attack=0.05, release=0.4, voices=4, detune=10)
    prev = None
    for pb, beats, sym in P4(UNDEAD_B):  # chanted stabs, 3+3+2
        vl = voice_lead(prev, sym, 4, 52, 72)
        prev = vl
        for k in (0, 1.5, 3):
            for i, m in enumerate(vl):
                s.note("choir", ins.choir_voice, b + pb + k, 0.9 if k < 3 else 0.7, m, 0.85, (i - 1.5) * 0.3, attack=0.04, release=0.35)
        r = ins.chord_bass(sym)
        s.note("brass", ins.horn, b + pb, beats * 0.95, 38 + ((r - 38) % 12), 0.75, 0)
    a2 = UNDEAD_SEC["A2"] * 4
    s.line("brass", ins.horn, UNDEAD_MOTIF, a2, vel=1.0)
    s.line("brass", ins.horn, UNDEAD_MOTIF, a2, vel=0.7, octave=-1)
    s.line("strlead", m2.trem_strings, UNDEAD_MOTIF, a2, vel=0.75, octave=2, attack=0.05, release=0.3, rate=11.0)
    mu.pad(s, "choir", ins.choir_voice, P4(UNDEAD_A + " | Bbm | Gb | Eb | A"), a2, 4, 52, 72, vel=0.65, attack=0.5, release=1.2)
    s.line("brass", ins.horn, "F3:4 | Gb3:4 | G3:4 | A3:2 C#4:2", a2 + 32, vel=0.9)
    s.line("brass", ins.horn, "D3:2 Ab3:2 | G3:2 Eb3:2 | D3:2 Ab3:2 | A3:2 C#3:2", UNDEAD_SEC["turn"] * 4, vel=0.85)
    tom_run(s, "drums", 60 * 4 - 2, 1.0)
    return s.render(mu.hall(seed, 2.4, predelay=0.02, hf_damp=0.65), master_db=-17), True


def combat_undead_hi(seed: int = 142, v: int = 0):
    s = Song(132, 60, 4, seed, humanize=0.003)
    rng = s.rng
    s.bus("trem", -21, 0.4, ins.eq_fx(hp=250, lp=7000))
    s.bus("stab", -20, 0.3, ins.eq_fx(hp=60, lp=3200))
    s.bus("hidrums", -17, 0.15, ins.eq_fx(hp=30, lp=9000))
    s.bus("screech", -24, 0.55, ins.eq_fx(hp=900, lp=9500))
    s.bus("choir", -22, 0.45, ins.vowel_fx("a", 6000))
    for name, txt in UNDEAD_PLAN:
        prog = P4(txt)
        st = UNDEAD_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        quiet = name in ("intro", "brk")
        for pb, beats, sym in prog:  # tremolo clusters: the chord plus the half step above its root
            root, ivs = chord(sym)
            r = 62 + ((root - 62) % 12)
            notes = [r, r + 1, r + ivs[1], r + ivs[2]] if not quiet else [r + 12, r + 13]
            for i, m in enumerate(notes):
                s.note("trem", m2.trem_strings, st + pb, beats, m, 0.45 if quiet else 0.6, (i - 1.5) * 0.35, attack=0.1, release=0.4,
                       rate=14.0, detune=12)
        war_drums(s, "hidrums", st, bars, 0.6 if quiet else 0.85, pitch=0.8)
        if not quiet:
            stabs(s, "stab", prog, st, 50, 66, 0.9, rhythm=(0, 2.5), dur=0.5)
            for bar in range(2, bars, 4):
                f0 = d.note_hz("D6") * 2 ** (rng.uniform(-2, 2) / 12)
                s.add("screech", m2._screech(1.8, rng, f0, f0 * 2.4, 2), st + bar * 4 + 1, 0.6, rng.uniform(-0.6, 0.6))
            if name == "B":
                for bar in range(bars):  # shouted 'ha!' on the downbeats
                    s.note("choir", ins.choir_voice, st + bar * 4, 0.3, "D4", 0.9, 0, attack=0.02, release=0.2)
                    s.note("choir", ins.choir_voice, st + bar * 4, 0.3, "A3", 0.8, 0, attack=0.02, release=0.2)
        tom_run(s, "hidrums", st + bars * 4 - 2, 0.9)
    return s.render(mu.hall(seed, 2.4, predelay=0.02, hf_damp=0.65), master_db=-17), True


# ===================================================================================== combat: beasts

BEAST_CALL = "D4:1.5 A4:1.5 G4:.5 F4:.5 | E4:1.5 F4:1.5 G4:.5 A4:.5 | A4:4 | r:4 | C5:1.5 A4:1.5 G4:.5 F4:.5 | E4:1.5 D4:1.5 E4:1 | D4:4 | r:4"
BEAST_A = "Dm | C | Dm | Dm | F | C | Bb | A"
BEAST_B = "Dm | F | C | G | Dm | F | Bb | A | Dm | F | C | G | Bb | C | A | A"
BEAST_B_MEL = ("A5:3 F5:1 | C6:2 A5:2 | G5:3 E5:1 | D5:2 B4:2 | A5:3 F5:1 | C6:2 A5:2 | Bb5:2 F5:2 | E5:2 C#5:2 | "
               "D6:3 A5:1 | C6:2 F5:2 | E5:3 G5:1 | B5:2 D6:2 | D6:2 Bb5:1 F5:1 | E5:2 G5:2 | A5:4 | C#6:2 E6:2")
BEAST_SEC = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 60}
BEAST_PLAN = [("intro", "Dm | Dm | Dm | Dm"), ("A", BEAST_A + " | " + BEAST_A), ("B", BEAST_B),
              ("brk", "Dm | Dm | C | C | Bb | Bb | A | A"), ("A2", BEAST_A + " | " + BEAST_A), ("turn", "Bb | C | A | A")]


def _tribal(s: Song, bus: str, start: float, bars: int, vel: float, sparse: bool = False) -> None:
    """3+3+2 on the big drums, toms answering, frame drums filling the 8ths."""
    rng = s.rng
    for bar in range(bars):
        st = start + bar * 4
        for k, g in ((0, 1.0), (1.5, 0.8), (3, 0.85)):
            if not sparse or k == 0:
                s.add(bus, ins.taiko(vel * g, rng, 0.9), st + k, 1, 0.0)
        for k in range(8):
            if k not in (0, 3, 6):
                s.add(bus, ins.frame_drum("tak" if k in (2, 5) else "ka", vel * (0.55 if k in (2, 5) else 0.35), rng), st + k * 0.5, 1,
                      0.25 if k % 2 else -0.25)
        if not sparse:
            s.add(bus, ins.tom(rng.choice([150, 130]), vel * 0.6, rng), st + 2.5, 1, 0.4)
            s.add(bus, ins.tom(rng.choice([110, 95]), vel * 0.6, rng), st + 3.5, 1, -0.4)
        if bar % 4 == 3 and not sparse:
            tom_run(s, bus, st + 2, vel, 8, 0.25, 200, 80)


def _beast_ost(s: Song, bus: str, prog, start: float, vel: float) -> None:
    acc = {0: 1.0, 3: 0.9, 6: 0.85}
    for b, beats, sym in prog:
        r = 38 + ((ins.chord_bass(sym) - 38) % 12)
        for k in range(int(beats * 2)):
            m = r + (12 if k % 8 in (2, 5, 7) else 0)
            s.note(bus, ins.spiccato, start + b + k * 0.5, 0.45, m, vel * acc.get(k % 8, 0.55), -0.2)


def combat_beasts(seed: int = 143, v: int = 0):
    """Wolves and boar: tribal drums in 3+3+2, the motif as a hunting-horn call, string howls."""
    s = Song(144, 64, 4, seed, humanize=0.004)
    rng = s.rng
    s.bus("low", -19.5, 0.15, ins.eq_fx(hp=40, lp=1500))
    s.bus("horn", -17, 0.35, ins.eq_fx(hp=80, lp=3800, peaks=[(900, 2, 1.0)]))
    s.bus("strlead", -18.5, 0.3, ins.eq_fx(hp=200, lp=7000))
    s.bus("pad", -24, 0.4, ins.eq_fx(hp=100, lp=2500))
    s.bus("howl", -24, 0.6, ins.eq_fx(hp=300, lp=6000))
    s.bus("drums", -16.5, 0.18, ins.eq_fx(hp=30, lp=9000))
    s.bus("shaker", -31, 0.1, ins.eq_fx(hp=3500))
    s.bus("drone", -25, 0.25, ins.eq_fx(hp=30, lp=500))
    for name, txt in BEAST_PLAN:
        prog = P4(txt)
        st = BEAST_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        if name in ("intro", "brk"):
            s.note("drone", ins.drone, st, bars * 4 + 2, "D2", 0.8)
            s.note("drone", ins.drone, st, bars * 4 + 2, "A2", 0.45)
            _tribal(s, "drums", st, bars, 0.75, sparse=True)
            if name == "brk":
                for k, nm in enumerate(("A4", "D5", "C5", "A4")):  # howls, answering each other
                    s.note("howl", glide_strings, st + k * 8 + 1, 5, nm, 0.6, (-0.5, 0.5, -0.3, 0.4)[k], start_ratio=0.72, glide=0.9,
                           attack=0.4, release=1.5)
                s.line("horn", ins.horn, "D4:1.5 A4:2.5 | r:4 | r:4 | r:4 | C4:1.5 A3:2.5", st + 4, vel=0.55, pan_pos=-0.4)
                _beast_ost(s, "low", prog[4:], st + 16, 0.65)
            tom_run(s, "drums", st + bars * 4 - 2, 0.95)
            continue
        _beast_ost(s, "low", prog, st, 0.8)
        _tribal(s, "drums", st, bars, 0.85 if name in ("B", "A2") else 0.78)
        mu.pad(s, "pad", ins.strings, prog, st, 4, 50, 70, vel=0.45, attack=0.3, release=0.6)
        for bar in range(bars):
            for k in range(8):
                x = d.noise_burst(0.07, rng, 4000, 12000, attack=0.008, decay=0.02)
                s.add("shaker", x * (1.0 if k % 2 == 0 else 0.6), st + bar * 4 + k * 0.5, 1, 0.5)
        if name in ("A", "A2"):
            for k in range(0, bars, 8):
                s.note("howl", glide_strings, st + k * 4 + 12, 3.5, "A5", 0.5, 0.5, start_ratio=0.75, glide=0.7, attack=0.3, release=1.2)
    for name in ("A", "A2"):
        st = BEAST_SEC[name] * 4
        s.line("horn", ins.horn, BEAST_CALL, st, vel=0.9, pan_pos=-0.15)
        s.line("horn", ins.horn, BEAST_CALL, st + 32, vel=0.95, pan_pos=-0.15)
        s.line("horn", ins.horn, BEAST_CALL, st + 32, vel=0.6, octave=-1, pan_pos=0.15)
        if name == "A2":
            s.line("strlead", ins.strings, BEAST_CALL, st, vel=0.7, octave=1, attack=0.05, release=0.3, voices=4)
            s.line("horn", ins.horn, BEAST_CALL, st, vel=0.6, octave=-1, pan_pos=0.15)
    b = BEAST_SEC["B"] * 4
    s.line("strlead", ins.strings, BEAST_B_MEL, b, vel=0.78, attack=0.05, release=0.4, voices=4)
    for pb, beats, sym in P4(BEAST_B):
        r = ins.chord_bass(sym)
        s.note("horn", ins.horn, b + pb, beats * 0.95, 45 + ((r - 45) % 12), 0.7, -0.1)
        s.note("horn", ins.horn, b + pb, beats * 0.95, 52 + ((r - 45) % 12), 0.55, 0.1)
    s.line("horn", ins.horn, "Bb3:2 F3:2 | C4:2 G3:2 | A3:4 | C#4:2 E4:2", BEAST_SEC["turn"] * 4, vel=0.9)
    return s.render(mu.hall(seed, 2.0, predelay=0.02, hf_damp=0.6), master_db=-17), True


def combat_beasts_hi(seed: int = 144, v: int = 0):
    s = Song(144, 64, 4, seed, humanize=0.003)
    rng = s.rng
    s.bus("hiost", -21.5, 0.2, ins.eq_fx(hp=300, lp=7000))
    s.bus("horn", -19, 0.35, ins.eq_fx(hp=80, lp=4500, peaks=[(1100, 2, 1.0)]))
    s.bus("hidrums", -17, 0.15, ins.eq_fx(hp=30, lp=9000))
    s.bus("rattle", -30.5, 0.15, ins.eq_fx(hp=2500, lp=9000))
    s.bus("howl", -23, 0.55, ins.eq_fx(hp=300, lp=6500))
    for name, txt in BEAST_PLAN:
        prog = P4(txt)
        st = BEAST_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        quiet = name in ("intro", "brk")
        sixteenths(s, "hiost", prog, st, 74, 0.5 if quiet else 0.7, pat=(0, 1, 2, 1, 3, 2, 1, 2))
        for bar in range(bars):
            bs = st + bar * 4
            for k in (0, 0.75, 1.5, 2.25, 3, 3.5):  # big drum pairs on the 3+3+2 grid, doubled
                s.add("hidrums", ins.taiko(0.75 if k in (0, 1.5, 3) else 0.5, rng, 0.78), bs + k, 1, 0)
            for k in range(16):
                x = d.noise_burst(0.05, rng, 3000, 11000, attack=0.004, decay=0.015) + 0.5 * d.noise_burst(0.05, rng, 1500, 5000, 0.004, 0.01)
                s.add("rattle", x * (1.0 if k % 4 == 0 else 0.55), bs + k * 0.25, 1, -0.5)
        if not quiet:
            for k in range(0, bars, 2):  # horn rips into the downbeats, an octave over the call
                r = ins.chord_bass(prog[min(len(prog) - 1, k)][2])
                s.note("horn", glide_strings, st + k * 4 - 0.5, 1.2, 62 + ((r - 62) % 12), 0.75, 0.2, start_ratio=0.66, glide=0.25,
                       attack=0.05, release=0.4)
            for k in range(0, bars, 4):
                s.note("howl", glide_strings, st + k * 4 + 2, 3.0, "E6", 0.45, rng.uniform(-0.6, 0.6), start_ratio=0.7, glide=0.6,
                       attack=0.25, release=1.0)
        tom_run(s, "hidrums", st + bars * 4 - 2, 1.0, 8, 0.25, 240, 80)
    return s.render(mu.hall(seed, 2.0, predelay=0.02, hf_damp=0.6), master_db=-17), True


# ====================================================================================== combat: brawl

BRAWL_A = ("D4:1 A4:1 A4:1 G4:1 F4:1 G4:1 A4:1 F4:1 | E4:1 F4:1 G4:1 E4:1 A4:2 F4:1 A4:1 | "
           "C5:1 A4:1 A4:1 G4:1 F4:1 G4:1 A4:1 C5:1 | D5:1 C5:1 A4:1 G4:1 E4:1 D4:1 C4:1 E4:1 | "
           "D4:1 A4:1 A4:1 G4:1 F4:1 G4:1 A4:1 F4:1 | E4:1 F4:1 G4:1 E4:1 A4:2 B4:1 C5:1 | "
           "D5:1 E5:1 F5:1 D5:1 C5:1 A4:1 G4:1 E4:1 | F4:1 D4:1 E4:1 C4:1 D4:4")
BRAWL_B = ("F5:2 D5:1 F5:1 E5:1 D5:1 C5:1 A4:1 | G4:1 A4:1 B4:1 G4:1 A4:2 D5:1 E5:1 | "
           "F5:1 E5:1 D5:1 C5:1 A4:1 G4:1 A4:1 C5:1 | D5:1 A4:1 G4:1 E4:1 A4:2 G4:1 E4:1 | "
           "F5:2 D5:1 F5:1 E5:1 D5:1 C5:1 A4:1 | G4:1 A4:1 B4:1 G4:1 A4:2 D5:1 E5:1 | "
           "F5:1 A5:1 G5:1 F5:1 E5:1 C5:1 A4:1 G4:1 | E4:1 C4:1 E4:1 G4:1 D4:4")
BRAWL_A_CH = "Dm | C:4 Am:4 | F:4 C:4 | Dm:4 C:4 | Dm | C:4 Am:4 | Dm:4 C:4 | C:4 Dm:4"
BRAWL_B_CH = "Dm | G:4 Am:4 | Dm:4 F:4 | Dm:4 A:4 | Dm | G:4 Am:4 | F:4 C:4 | C:4 Dm:4"
BRAWL_PARTS = [("A", BRAWL_A, BRAWL_A_CH), ("A", BRAWL_A, BRAWL_A_CH), ("B", BRAWL_B, BRAWL_B_CH), ("B", BRAWL_B, BRAWL_B_CH),
               ("A", BRAWL_A, BRAWL_A_CH), ("B", BRAWL_B, BRAWL_B_CH)]
BRAWL_BPB = 8  # the 'beat' is an eighth note
BRAWL_BARS = 4 + 8 * len(BRAWL_PARTS)


def _brawl_song(seed: int) -> Song:
    return Song(232, BRAWL_BARS, BRAWL_BPB, seed, humanize=0.004)


def combat_brawl(seed: int = 145, v: int = 0):
    """A brawl in the common room: a D Dorian reel on the motif, fiddle over cittern, chopping bass and bodhran."""
    s = _brawl_song(seed)
    rng = s.rng
    bpb = BRAWL_BPB
    body = [(280, 4.0, 2.5), (470, 3.5, 3.0), (560, 2.5, 3.0), (1350, -3.0, 1.4), (2600, 5.0, 1.2)]
    s.bus("fiddle", -15.5, 0.2, ins.eq_fx(hp=190, lp=9000, peaks=body))
    s.bus("cittern", -20, 0.18, ins.eq_fx(hp=100, lp=6500, peaks=[(320, 2, 1.4), (2400, 2, 1.0)]))
    s.bus("chop", -21, 0.12, ins.eq_fx(hp=45, lp=1800))
    s.bus("bodhran", -18.5, 0.12, ins.eq_fx(hp=50, lp=7000))
    s.bus("brass", -22, 0.25, ins.eq_fx(hp=80, lp=3500))
    s.bus("whistle", -20, 0.22, ins.eq_fx(hp=300, lp=9000))

    def chords(start, prog, vel):
        for (pb, pbeats, sym) in prog:
            root, ivs = chord(sym)
            bass_m = 38 + ((root - 38) % 12)
            tri = [d.midi_hz(m) for m in sorted(55 + ((root + iv - 55) % 12) for iv in ivs)]
            k = 0
            while k < pbeats - 1e-6:
                if k % 4 == 0:
                    s.note("chop", ins.bowed_bass, start + pb + k, 1.2, bass_m + (7 if k % 8 == 4 else 0), vel, 0.0)
                    s.note("cittern", ins.lute, start + pb + k, 1.6, bass_m + 12, vel * 0.8, -0.25)
                else:
                    s.add("cittern", ins.guitar_strum(tri, s.sec(1.4), vel * 0.5, rng, down=(k % 4 == 2)), start + pb + k, 1, 0.2)
                k += 2

    def bodhran_bar(start, vel, fill=False):
        pat = [("doum", 1.0), ("ka", 0.4), ("tak", 0.65), ("ka", 0.4), ("doum", 0.8), ("ka", 0.4), ("tak", 0.7), ("ka", 0.45)]
        if fill:
            pat = [("doum", 1.0), ("tak", 0.55), ("tak", 0.6), ("tak", 0.65), ("doum", 0.8), ("tak", 0.75), ("tak", 0.85), ("doum", 1.0)]
        for k, (kind, g) in enumerate(pat):
            s.add("bodhran", ins.frame_drum(kind, vel * g, rng), start + k, 1, 0.1 if kind == "doum" else -0.1)

    def fiddle_line(text, start, vel, ornate):
        for b, length, m in ins.parse_line(text):
            if m is None:
                continue
            acc = 0.14 if b % 4 == 0 else (0.04 if b % 2 == 0 else -0.06)
            s.note("fiddle", m2.fiddle, start + b, length * 0.95, m, vel * (1 + acc), 0.05)
            if ornate and length >= 2:
                s.note("fiddle", m2.fiddle, start + b - 0.14, 0.12, m + 2, vel * 0.5, 0.05)
                s.note("fiddle", m2.fiddle, start + b, length * 0.95, 62 if m >= 69 else 57, vel * 0.4, 0.05)

    bar = 0
    for k in range(4):  # intro: the band squares up
        chords(bar * bpb, parse_prog("Dm" if k < 3 else "C:4 A:4", bpb), 0.6)
        bodhran_bar(bar * bpb, 0.7, fill=(k == 3))
        if k == 3:
            for nm in ("A3", "C#4", "E4"):
                s.note("brass", ins.horn, bar * bpb + 4, 1.5, nm, 0.85, 0)
        bar += 1
    for i, (part, mel, chs) in enumerate(BRAWL_PARTS):
        st = bar * bpb
        last = i >= 4
        fiddle_line(mel, st, 0.8 + (0.06 if last else 0), ornate=(i % 2 == 1 or last))
        chords(st, parse_prog(chs, bpb), 0.58 + (0.08 if last else 0))
        for k in range(8):
            bodhran_bar(st + k * bpb, 0.6 + (0.12 if last else 0), fill=(k == 7))
        for k in (0, 4):  # brass punches at the top of each half
            for nm in ("D3", "A3", "D4") if part == "A" else ("F3", "A3", "D4"):
                s.note("brass", ins.horn, st + k * bpb, 0.9, nm, 0.75, 0)
        if last:
            s.line("whistle", ins.flute, mel, st, vel=0.6, octave=1, legato=0.9, breath=0.07, vib_depth=8, pan_pos=0.25)
        bar += 8
    assert bar == BRAWL_BARS
    return s.render(mu.hall(seed, 1.0, predelay=0.008, hf_damp=0.5, early=14, early_gain=0.8), master_db=-17), True


def combat_brawl_hi(seed: int = 146, v: int = 0):
    """On top of the brawl: stamping feet, hand claps, bones and tambourine, a second fiddle on drones and fills."""
    s = _brawl_song(seed)
    rng = s.rng
    bpb = BRAWL_BPB
    body = [(280, 4.0, 2.5), (470, 3.5, 3.0), (560, 2.5, 3.0), (2600, 5.0, 1.2)]
    s.bus("stomp", -17.5, 0.12, ins.eq_fx(hp=35, lp=2500))
    s.bus("clap", -22, 0.2, ins.eq_fx(hp=700, lp=9000))
    s.bus("bones", -23, 0.12, ins.eq_fx(hp=800, lp=9000))
    s.bus("tamb", -27, 0.15, ins.eq_fx(hp=3000))
    s.bus("fiddle2", -20.5, 0.25, ins.eq_fx(hp=190, lp=8000, peaks=body))

    def clap():
        parts = []
        for j in range(3):
            n = n_of(0.08)
            x = d.band(rng.standard_normal(n), 900, 5000, 2) * d.env_exp(n, 0.012, 0.0008)
            parts.append((x, 1.0 - 0.2 * j, j * 0.008 * rng.uniform(0.7, 1.3)))
        return _mix(parts)

    for bar in range(BRAWL_BARS):
        st = bar * bpb
        for k in (0, 4):  # stamps on the beat
            s.add("stomp", ins.taiko(0.6 if k == 0 else 0.45, rng, 1.6), st + k, 1, rng.uniform(-0.2, 0.2))
            s.add("stomp", ins.frame_drum("ka", 0.5, rng), st + k + 0.02, 1, 0)
        for k in (2, 6):
            s.add("clap", clap(), st + k, 1, rng.uniform(-0.4, 0.4))
        for k in range(8):  # bones: the reel's eighths with a triplet flick
            g = 1.0 if k % 2 == 0 else 0.6
            s.add("bones", ins.frame_drum("tak", 0.5 * g, rng), st + k, 1, 0.45)
            if k in (3, 7):
                s.add("bones", ins.frame_drum("tak", 0.3, rng), st + k + 0.33, 1, 0.45)
                s.add("bones", ins.frame_drum("tak", 0.35, rng), st + k + 0.66, 1, 0.45)
            x = d.noise_burst(0.12, rng, 5000, 13000, attack=0.003, decay=0.04)
            s.add("tamb", x * g, st + k, 1, -0.5)
    for i, (part, mel, chs) in enumerate(BRAWL_PARTS):  # second fiddle: chopped double stops in A, the tune an octave down in B
        st = (4 + i * 8) * bpb
        if part == "B":
            s.line("fiddle2", m2.fiddle, mel, st, vel=0.55, octave=-1, legato=0.95, pan_pos=-0.3)
            continue
        for k in range(8):
            for off, length, g in ((0, 1.6, 1.0), (3, 0.8, 0.7), (4, 1.6, 0.9), (7, 0.8, 0.7)):
                for nm in ("D4", "A4"):
                    s.note("fiddle2", m2.fiddle, st + k * bpb + off, length, nm, 0.45 * g, -0.3, vib_depth=0)
    return s.render(mu.hall(seed, 1.0, predelay=0.008, hf_damp=0.5, early=14, early_gain=0.8), master_db=-17), True


def _mix(parts) -> np.ndarray:
    n = max(len(x) + n_of(t) for x, g, t in parts)
    out = np.zeros(n)
    for x, g, t in parts:
        d.place(out, x * g, n_of(t))
    return out


# ============================================================================================= stings

def sting_victory_small(seed: int = 147, v: int = 0):
    """A modest win for a minor fight: a harp run up D major, the horn landing on D, a warm string chord."""
    s = Song(96, 2, 4, seed, loop=False, tail=4.0, humanize=0.0)
    s.bus("harp", -18, 0.35)
    s.bus("horn", -17, 0.3, ins.eq_fx(hp=70, lp=4000))
    s.bus("strings", -19, 0.35, ins.eq_fx(hp=90, lp=5500))
    s.bus("bell", -25, 0.45, ins.eq_fx(hp=600))
    for i, nm in enumerate(("D4", "F#4", "A4", "D5", "F#5", "A5")):
        s.note("harp", ins.harp, 0.02 + i * 0.14, 2, nm, 0.55 + 0.05 * i, -0.4 + i * 0.12)
    s.line("horn", ins.horn, "A3:.5 G3:.25 A3:.25 D4:2", 0.6, vel=0.8)
    for i, nm in enumerate(("D3", "A3", "D4", "F#4", "A4")):
        s.note("strings", ins.strings, 1.6, 2.2, nm, 0.65, (i - 2) * 0.25, attack=0.12, release=1.3)
    s.note("bell", ins.bell_note, 1.6, 2, "D6", 0.6, 0.3, kind="chime", decay=1.2)
    x = s.render(mu.hall(seed, 2.2), master_db=-16)
    return m2._clean_start(d.fade(x[: n_of(4.2)], 0.0, 1.4)), False


def _dice(s: Song, seed: int, keep: float, rt: float = 1.2, fout: float = 0.4) -> np.ndarray:
    x = s.render(mu.hall(seed, rt), master_db=-18)
    return m2._clean_start(d.fade(d.mono(x)[: n_of(keep)], 0.0, fout))


def roll_success(seed: int = 151, v: int = 0):
    """A soft, warm two-note chime rising a fifth (the motif's first step)."""
    a, b = [("D5", "A5"), ("F5", "C6"), ("A4", "E5")][v % 3]
    s = Song(120, 2, 4, seed, loop=False, tail=2.0, humanize=0.0)
    s.bus("bell", -18, 0.35, ins.eq_fx(hp=300, lp=6500))
    s.bus("harp", -21, 0.3, ins.eq_fx(hp=120, lp=5000))
    s.bus("pad", -27, 0.3, ins.eq_fx(hp=150, lp=2400))
    s.note("bell", ins.bell_note, 0.0, 1, a, 0.55, -0.1, kind="celesta", decay=0.8)
    s.note("bell", ins.bell_note, 0.3, 1.5, b, 0.7, 0.1, kind="celesta", decay=1.0)
    s.note("harp", ins.harp, 0.3, 1.5, _midi(b, -1), 0.55, 0.0)
    s.note("pad", ins.warm_pad, 0.0, 1.6, _midi(a, -1), 0.5, 0.0, attack=0.08, release=0.6)
    return _dice(s, seed, 1.35, 1.2, 0.45), False


def roll_fail(seed: int = 152, v: int = 0):
    """A low, muted thud with a soft dark note under it."""
    low = ["D3", "C3", "A2"][v % 3]
    s = Song(100, 2, 4, seed, loop=False, tail=1.5, humanize=0.0)
    s.bus("thud", -16, 0.12, ins.eq_fx(hp=40, lp=800))
    s.bus("low", -22, 0.18, ins.eq_fx(hp=50, lp=650))
    s.add("thud", ins.frame_drum("doum", 0.9, s.rng), 0.0, 1, 0)
    s.add("thud", ins.taiko(0.45, s.rng, 1.35), 0.0, 0.5, 0)
    s.note("low", ins.pizz, 0.0, 1, low, 0.7, 0.0)
    s.note("low", ins.horn, 0.05, 0.4, low, 0.35, 0.0, release=0.3)
    return _dice(s, seed, 0.95, 0.8, 0.35), False


def roll_nat20(seed: int = 153, v: int = 0):
    """A short brass fanfare on the motif's head (D - A . G - A) landing on a bright D major chord."""
    fan = ["D4:.5 A4:.75 G4:.25 A4:1.6", "D4:.5 A4:.5 G4:.25 F#4:.25 A4:1.6"][v % 2]
    s = Song(132, 2, 4, seed, loop=False, tail=2.5, humanize=0.0)
    s.bus("brass", -16, 0.3, ins.eq_fx(hp=90, lp=5000))
    s.bus("strings", -19.5, 0.3, ins.eq_fx(hp=120, lp=6500))
    s.bus("harp", -21, 0.3)
    s.bus("bells", -23, 0.4, ins.eq_fx(hp=600))
    s.bus("perc", -21, 0.2, ins.eq_fx(hp=40))
    s.line("brass", ins.horn, fan, 0.0, vel=0.9)
    for nm in ("D3", "A3", "F#4"):
        s.note("brass", ins.horn, 1.5, 1.6, nm, 0.75, 0.0)
    for i, nm in enumerate(("D5", "F#5", "A5")):
        s.note("strings", ins.strings, 1.5, 1.6, nm, 0.7, (i - 1) * 0.3, attack=0.03, release=0.8)
    for i, m in enumerate(range(62, 86)):
        if m % 12 in (2, 6, 9):
            s.note("harp", ins.harp, 0.7 + i * 0.033, 1.5, m, 0.55, -0.4 + i * 0.03)
    s.note("bells", ins.bell_note, 1.5, 1.5, "D6", 0.7, 0.3, kind="glock", decay=0.8)
    s.add("perc", ins.timpani(d.note_hz("D2"), 0.8, s.rng, 1.5), 1.5, 1, 0)
    return _dice(s, seed, 1.45, 1.6, 0.45), False


def roll_nat1(seed: int = 154, v: int = 0):
    """Unlucky, not unkind: two plucks stepping down, a muted brass slide falling a fifth, a wooden 'tok'."""
    a, b, g = [("A4", "E4", "A3"), ("F4", "C4", "F3")][v % 2]
    s = Song(110, 2, 4, seed, loop=False, tail=1.5, humanize=0.0)
    s.bus("pizz", -19, 0.2, ins.eq_fx(hp=80, lp=5000))
    s.bus("groan", -17, 0.2, ins.eq_fx(hp=60, lp=1600))
    s.bus("wood", -23, 0.15, ins.eq_fx(hp=300, lp=6000))
    s.note("pizz", ins.pizz, 0.0, 1, a, 0.75, -0.1)
    s.note("pizz", ins.pizz, 0.3, 1, b, 0.7, 0.1)
    s.note("groan", groan, 0.6, 1.25, g, 0.8, 0.0)
    s.add("wood", d.fade(d.modal(n_of(0.25), [880, 1900, 3100], [1, 0.5, 0.2], [0.04, 0.025, 0.015]), 0.001, 0.05), 2.1, 0.8, 0)
    return _dice(s, seed, 1.45, 0.9, 0.3), False


# ==================================================================================== combat: goblins

def xylo(f: float, dur: float, vel: float, rng: np.random.Generator) -> np.ndarray:
    """A wooden bar struck hard: the xylophone's tuned overtones (about 1 : 3.9 : 9.2), a short dry ring."""
    n = n_of(0.5)
    x = d.modal(n, [f, f * 3.93, f * 9.2], [1.0, 0.35, 0.08], [0.11, 0.05, 0.02])
    click = d.band(rng.standard_normal(n), 1500, 8000, 1) * d.env_exp(n, 0.002)
    click = click / (np.std(click[:100]) + 1e-9) * 0.08
    x[:10] *= np.linspace(0, 1, 10)
    return d.fade((x + click) * vel, 0.0003, 0.08)


def bassoon(f: float, dur: float, vel: float, rng: np.random.Generator, release: float = 0.08) -> np.ndarray:
    """A reedy low staccato: a narrow pulse through a nasal formant."""
    n = n_of(dur + release)
    fv = d.vibrato(n, f, 5.5, 4.0, delay=0.3, rng=rng)
    src = d.pulse(fv, 0.18, phase0=rng.uniform())
    x = d.spectral(src, lambda fr: (d.bp(fr, 480, 3.0) + 0.6 * d.bp(fr, 1150, 4.0) + 0.15) * d.lp(fr, 3200, 2))
    env = d.env_adsr(n, 0.015, 0.06, 0.75, release, hold=dur)
    return x / (np.std(x) + 1e-9) * env * vel * 0.3


GOB_MOTIF = "D5:.5 r:.5 A5:.5 r:.25 G5:.25 F5:.5 E5:.5 F5:.5 G5:.5 | A5:.5 r:.5 Bb5:.5 A5:.5 Ab5:.5 G5:.5 F5:.5 E5:.5"
GOB_MOTIF2 = "D5:.5 r:.5 A5:.5 r:.25 G5:.25 F5:.5 E5:.5 F5:.5 G5:.5 | C6:.5 Bb5:.5 A5:.5 G5:.5 F5:.5 E5:.5 D5:1"
GOB_A = "Dm | Dm | Bb | A | Dm | Dm | Eb | A"
GOB_B = "Gm | Dm | Gm | A | Gm | Dm | Eb | A"
GOB_PIC = "D6:1 F6:.5 E6:.5 D6:1 r:1 | C#6:.5 D6:.5 E6:.5 F6:.5 E6:2 | D6:1 F6:.5 E6:.5 D6:1 A5:1 | Bb5:.5 A5:.5 G5:.5 Bb5:.5 A5:2"
GOB_SEC = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 60}
GOB_PLAN = [("intro", "Dm | Dm | Dm | A"), ("A", GOB_A + " | " + GOB_A), ("B", GOB_B + " | " + GOB_B), ("brk", "Dm | Dm | Eb | Eb | Dm | Dm | Eb | A"),
            ("A2", GOB_A + " | " + GOB_A), ("turn", "Gm | A | Eb | A")]


def _gob_drums(s: Song, bus: str, start: float, bars: int, vel: float, busy: bool = True) -> None:
    rng = s.rng
    for bar in range(bars):
        st = start + bar * 4
        for k in range(8):
            if k in (0, 3, 6):
                s.add(bus, ins.frame_drum("doum", vel * (1.0 if k == 0 else 0.7), rng), st + k * 0.5, 1, -0.1)
            elif busy or k in (2, 6):
                s.add(bus, ins.frame_drum("tak" if k in (2, 5) else "ka", vel * (0.6 if k in (2, 5) else 0.35), rng), st + k * 0.5, 1, 0.25)
        if bar % 4 == 3:
            tom_run(s, bus, st + 3, vel * 0.9, 4, 0.25, 260, 150)


def combat_goblins(seed: int = 181, v: int = 0):
    """Goblins: a skittering xylophone motif, a sneaky pizzicato bass, a reedy bassoon, piccolo jeers, busy hand drums."""
    s = Song(152, 64, 4, seed, humanize=0.004)
    rng = s.rng
    s.bus("xylo", -17.5, 0.25, ins.eq_fx(hp=300, lp=9000))
    s.bus("pizz", -19.5, 0.2, ins.eq_fx(hp=40, lp=2500))
    s.bus("bassoon", -21, 0.2, ins.eq_fx(hp=60, lp=3000))
    s.bus("pic", -19.5, 0.3, ins.eq_fx(hp=500, lp=10000))
    s.bus("brass", -19, 0.25, ins.eq_fx(hp=60, lp=3500))
    s.bus("strings", -24, 0.35, ins.eq_fx(hp=120, lp=4000))
    s.bus("tick", -24, 0.25, ins.eq_fx(hp=600, lp=8000))
    s.bus("drums", -17.5, 0.15, ins.eq_fx(hp=40, lp=9000))
    for name, txt in GOB_PLAN:
        prog = P4(txt)
        st = GOB_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        for b, beats, sym in prog:  # pizzicato: root on 1, fifth on 3, a chromatic step into the next bar
            r = 38 + ((ins.chord_bass(sym) - 38) % 12)
            s.note("pizz", ins.pizz, st + b, 1, r, 0.8, -0.1)
            s.note("pizz", ins.pizz, st + b + 2, 1, r + 7, 0.65, -0.1)
            if name != "brk":
                s.note("pizz", ins.pizz, st + b + 3.5, 0.5, r + 6, 0.5, -0.1)
        if name == "brk":  # tiptoe: col legno and pizzicato only, then the drums creep back
            for k in range(bars * 8):
                if k % 2 == 0 or rng.uniform() < 0.3:
                    s.note("tick", col_legno, st + k * 0.5, 0.2, rng.choice([74, 77, 81]), 0.5 + 0.3 * (k % 4 == 0), rng.uniform(-0.6, 0.6))
            _gob_drums(s, "drums", st + 16, 4, 0.6, busy=False)
            s.line("xylo", xylo, "D5:.5 r:1.5 A5:.5 r:1.5 | r:4 | Eb5:.5 r:1.5 Bb5:.5 r:1.5 | r:4", st, vel=0.6, pan_pos=0.3)
            s.line("xylo", xylo, "D5:.5 r:1.5 A5:.5 r:1.5 | r:4 | Eb5:.5 D5:.5 Eb5:.5 E5:.5 F5:.5 F#5:.5 G5:.5 G#5:.5 | A5:1 r:3", st + 16, vel=0.65)
            continue
        _gob_drums(s, "drums", st, bars, 0.65 if name == "intro" else 0.8, busy=(name != "intro"))
        if name == "intro":
            s.line("xylo", xylo, "r:4 | D5:.5 r:1.5 A5:.5 r:1.5 | r:4 | C#5:.5 E5:.5 G5:.5 A5:.5 r:2", st, vel=0.6, pan_pos=0.3)
            continue
        for b, beats, sym in prog:  # bassoon 'oom' and brass 'pah'
            r = 38 + ((ins.chord_bass(sym) - 38) % 12)
            s.note("bassoon", bassoon, st + b, 0.45, r + 12, 0.8, 0.1)
            s.note("bassoon", bassoon, st + b + 2, 0.45, r + 19, 0.7, 0.1)
            if name in ("B", "A2"):
                vl = voice_lead(None, sym, 3, 55, 67)
                for k in (1, 3):
                    for i, m in enumerate(vl):
                        s.note("brass", ins.horn, st + b + k, 0.4, m, 0.7, (i - 1) * 0.3, release=0.12)
        if name in ("A", "A2"):
            for k in range(bars // 2):
                s.line("xylo", xylo, GOB_MOTIF if k % 2 == 0 else GOB_MOTIF2, st + k * 8, vel=0.85, pan_pos=0.25)
            if name == "A2":
                for k in range(bars // 2):
                    s.line("pic", ins.flute, GOB_MOTIF if k % 2 == 0 else GOB_MOTIF2, st + k * 8, vel=0.55, octave=1, legato=0.6, breath=0.06,
                           vib_depth=6)
                mu.pad(s, "strings", m2.trem_strings, prog, st, 3, 55, 70, vel=0.45, attack=0.2, release=0.4, rate=12.0)
        if name == "B":
            for k in range(2):
                s.line("pic", ins.flute, GOB_PIC, st + k * 16, vel=0.75, legato=0.7, breath=0.06, vib_depth=6, pan_pos=-0.2)
                s.line("xylo", xylo, "r:4 | r:2 D6:.5 C#6:.5 D6:.5 r:.5 | r:4 | r:2 A5:.5 G#5:.5 A5:.5 r:.5", st + k * 16, vel=0.6, pan_pos=0.35)
    tom_run(s, "drums", 64 * 4 - 2, 0.9, 8, 0.25, 260, 110)
    return s.render(mu.hall(seed, 1.5, predelay=0.012), master_db=-17), True


def combat_goblins_hi(seed: int = 182, v: int = 0):
    s = Song(152, 64, 4, seed, humanize=0.003)
    rng = s.rng
    s.bus("xylo", -20, 0.25, ins.eq_fx(hp=400, lp=9500))
    s.bus("pic", -22, 0.3, ins.eq_fx(hp=700, lp=10000))
    s.bus("stab", -20.5, 0.25, ins.eq_fx(hp=60, lp=3500))
    s.bus("hidrums", -17.5, 0.15, ins.eq_fx(hp=35, lp=9000))
    for name, txt in GOB_PLAN:
        prog = P4(txt)
        st = GOB_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        quiet = name in ("intro", "brk")
        for b, beats, sym in prog:  # 16th-note xylophone runs on the chord, up and down
            root, ivs = chord(sym)
            r = 74 + ((root - 74) % 12)
            run = [r, r + ivs[1], r + ivs[2], r + 12, r + 12 + ivs[1], r + 12, r + ivs[2], r + ivs[1]]
            for k in range(16 if not quiet else 8):
                step = 0.25 if not quiet else 0.5
                s.note("xylo", xylo, st + b + k * step, step, run[k % 8], 0.55 * (1.2 if k % 4 == 0 else 1.0), 0.4 if k % 2 else -0.4)
        war_drums(s, "hidrums", st, bars, 0.6 if quiet else 0.8, pitch=1.1, roll_every=1 if not quiet else 2)
        if not quiet:
            stabs(s, "stab", prog, st, 55, 69, 0.8, rhythm=(0.5, 1.5, 2.5, 3.5), dur=0.3, release=0.1)
            for bar in range(0, bars, 2):  # piccolo trills, a jeer every other bar
                root, ivs = chord(prog[min(len(prog) - 1, bar)][2])
                m = 86 + ((root + ivs[2] - 86) % 12)
                for k in range(8):
                    s.note("pic", ins.flute, st + bar * 4 + 2 + k * 0.125, 0.12, m + (1 if k % 2 else 0), 0.5, -0.3, breath=0.05, vib_depth=0)
        tom_run(s, "hidrums", st + bars * 4 - 1, 0.9, 4, 0.25, 280, 160)
    return s.render(mu.hall(seed, 1.5, predelay=0.012), master_db=-17), True


# ===================================================================================== combat: bandits

BANDIT_MARCH = "D4:1.5 A4:.5 A4:1 G4:.5 F4:.5 | E4:1.5 F4:.5 G4:1 A4:1 | C5:1.5 A4:.5 G4:1 F4:1 | E4:1.5 D4:.5 D4:2"
BANDIT_A = "Dm | C | F | A:2 Dm:2 | Dm | C | Bb | A"
BANDIT_B = "Bb | F | Gm | Dm | Bb | F | Gm | A"
BANDIT_B_MEL = "D5:2 F5:2 | C5:2 A4:2 | Bb4:1.5 C5:.5 D5:1 G5:1 | F5:4 | D5:2 F5:2 | A5:2 F5:2 | G5:1.5 F5:.5 E5:1 D5:1 | C#5:4"
BANDIT_SEC = {"intro": 0, "A": 4, "B": 20, "brk": 36, "A2": 44, "turn": 52}
BANDIT_PLAN = [("intro", "Dm | Dm | Dm | A"), ("A", BANDIT_A + " | " + BANDIT_A), ("B", BANDIT_B + " | " + BANDIT_B),
               ("brk", "Dm | Dm | Bb | Bb | Gm | Gm | A | A"), ("A2", BANDIT_A), ("turn", "Bb | C | A | A")]


def _snare(s: Song, bus: str, start: float, bars: int, vel: float, rolls: bool = True) -> None:
    """A field drum: rim taps on the march rhythm, a press roll into beat 4, the bass drum on 1 and 3."""
    rng = s.rng
    for bar in range(bars):
        st = start + bar * 4
        s.add(bus, ins.taiko(vel * 0.9, rng, 1.15), st, 1, 0)
        s.add(bus, ins.taiko(vel * 0.7, rng, 1.15), st + 2, 1, 0)
        for k, g in ((0, 1.0), (1, 0.6), (1.5, 0.45), (2, 0.9), (3, 0.6)):
            s.add(bus, ins.frame_drum("tak", vel * g, rng), st + k, 1, 0.2)
        if rolls:
            for j in range(8):
                s.add(bus, ins.frame_drum("tak", vel * (0.25 + 0.06 * j), rng), st + 3 + 0.5 + j * 0.0625, 1, 0.2)
        else:
            s.add(bus, ins.frame_drum("tak", vel * 0.5, rng), st + 3.5, 1, 0.2)


def combat_bandits(seed: int = 183, v: int = 0):
    """Bandits and soldiers: a field-drum march, the motif in the brass as a march tune, strings driving underneath."""
    s = Song(120, 56, 4, seed, humanize=0.004)
    rng = s.rng
    s.bus("ost", -20, 0.2, ins.eq_fx(hp=120, lp=5000))
    s.bus("lowstr", -20.5, 0.15, ins.eq_fx(hp=40, lp=1500))
    s.bus("brass", -17, 0.3, ins.eq_fx(hp=60, lp=3800, peaks=[(800, 2, 1.0)]))
    s.bus("strlead", -18.5, 0.32, ins.eq_fx(hp=180, lp=6500))
    s.bus("drums", -17, 0.18, ins.eq_fx(hp=35, lp=9000))
    s.bus("cym", -27, 0.4, ins.eq_fx(hp=2500))
    for name, txt in BANDIT_PLAN:
        prog = P4(txt)
        st = BANDIT_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        if name == "intro":
            _snare(s, "drums", st, bars, 0.75)
            for k in range(bars * 8):
                s.note("lowstr", ins.spiccato, st + k * 0.5, 0.45, "D2" if k < 24 else "A1", 0.75 if k % 4 == 0 else 0.5, -0.2)
            continue
        _snare(s, "drums", st, bars, 0.85 if name in ("A2", "B") else 0.75, rolls=(name != "brk"))
        if name == "brk":
            for b, beats, sym in prog:
                r = 38 + ((ins.chord_bass(sym) - 38) % 12)
                for k in range(int(beats * 2)):
                    s.note("lowstr", ins.spiccato, st + b + k * 0.5, 0.45, r, 0.8 if k % 2 == 0 else 0.5, -0.2)
            mu.pad(s, "strlead", m2.trem_strings, prog, st, 4, 55, 72, vel=0.5, attack=0.5, release=0.6, rate=10.0)
            s.line("brass", ins.horn, "D4:3 A3:1 | D4:4 | r:4 | r:4 | Bb3:3 G3:1 | Bb3:4 | A3:4 | C#4:4", st, vel=0.75, pan_pos=-0.3)
            continue
        mu._ostinato(s, prog, st, 0.7)
        s.add("cym", crash(rng), st, 1, 0.3)
    s.line("brass", ins.horn, BANDIT_MARCH, BANDIT_SEC["A"] * 4, vel=0.9)
    s.line("brass", ins.horn, BANDIT_MARCH, BANDIT_SEC["A"] * 4, vel=0.6, octave=-1)
    s.line("brass", ins.horn, "D4:1.5 A4:.5 A4:1 G4:.5 F4:.5 | E4:1.5 F4:.5 G4:1 A4:1 | Bb4:1.5 A4:.5 G4:1 F4:1 | E4:1.5 C#4:.5 A3:2",
           BANDIT_SEC["A"] * 4 + 16, vel=0.85)
    s.line("brass", ins.horn, BANDIT_MARCH, BANDIT_SEC["A"] * 4 + 32, vel=0.95)
    s.line("strlead", ins.strings, BANDIT_MARCH, BANDIT_SEC["A"] * 4 + 32, vel=0.7, octave=1, attack=0.05, release=0.3, voices=4)
    s.line("brass", ins.horn, "D4:1.5 A4:.5 A4:1 G4:.5 F4:.5 | E4:1.5 F4:.5 G4:1 A4:1 | Bb4:1.5 A4:.5 G4:1 F4:1 | E4:1.5 C#4:.5 A3:2",
           BANDIT_SEC["A"] * 4 + 48, vel=0.9)
    b = BANDIT_SEC["B"] * 4
    for k in range(2):
        s.line("strlead", ins.strings, BANDIT_B_MEL, b + k * 32, vel=0.75 + 0.05 * k, attack=0.06, release=0.4, voices=4)
    for pb, beats, sym in P4(BANDIT_B + " | " + BANDIT_B):
        r = ins.chord_bass(sym)
        s.note("brass", ins.horn, b + pb, beats * 0.95, 45 + ((r - 45) % 12), 0.7, -0.15)
        s.note("brass", ins.horn, b + pb, beats * 0.95, 52 + ((r - 45) % 12), 0.55, 0.15)
    a2 = BANDIT_SEC["A2"] * 4
    s.line("brass", ins.horn, BANDIT_MARCH + " | D4:1.5 A4:.5 A4:1 G4:.5 F4:.5 | E4:1.5 F4:.5 G4:1 A4:1 | Bb4:1.5 A4:.5 G4:1 F4:1 | "
           "E4:1.5 C#4:.5 A3:2", a2, vel=1.0)
    s.line("strlead", ins.strings, BANDIT_MARCH, a2, vel=0.75, octave=1, attack=0.05, release=0.3, voices=4)
    s.line("brass", ins.horn, "Bb3:2 F3:2 | C4:2 G3:2 | A3:4 | C#4:2 E4:2", BANDIT_SEC["turn"] * 4, vel=0.9)
    tom_run(s, "drums", 56 * 4 - 2, 0.9)
    return s.render(mu.hall(seed, 1.9, predelay=0.015), master_db=-17), True


def combat_bandits_hi(seed: int = 184, v: int = 0):
    s = Song(120, 56, 4, seed, humanize=0.003)
    s.bus("hiost", -21, 0.2, ins.eq_fx(hp=300, lp=7000))
    s.bus("stab", -20, 0.25, ins.eq_fx(hp=80, lp=4000))
    s.bus("hidrums", -17.5, 0.15, ins.eq_fx(hp=35, lp=9000))
    s.bus("cym", -27, 0.4, ins.eq_fx(hp=2500))
    for name, txt in BANDIT_PLAN:
        prog = P4(txt)
        st = BANDIT_SEC[name] * 4
        bars = int(mu.prog_len(prog) // 4)
        quiet = name in ("intro", "brk")
        sixteenths(s, "hiost", prog, st, 74, 0.5 if quiet else 0.68)
        for bar in range(bars):  # a second field drum: running 16ths, accents on the march rhythm
            bs = st + bar * 4
            for k in range(16):
                acc = 1.0 if k in (0, 6, 8, 12) else 0.45
                s.add("hidrums", ins.frame_drum("tak", (0.55 if quiet else 0.7) * acc, s.rng), bs + k * 0.25, 1, -0.25)
            s.add("hidrums", ins.taiko(0.7, s.rng, 0.85), bs + 1, 1, 0)
            s.add("hidrums", ins.taiko(0.7, s.rng, 0.85), bs + 3, 1, 0)
        if not quiet:
            stabs(s, "stab", prog, st, 52, 67, 0.85, rhythm=(0, 0.75, 2, 2.75))
            for bar in range(0, bars, 4):
                s.add("cym", crash(s.rng), st + bar * 4, 1, -0.3)
        tom_run(s, "hidrums", st + bars * 4 - 2, 0.9)
    return s.render(mu.hall(seed, 1.9, predelay=0.015), master_db=-17), True


# ============================================================================================ intro stings

def _intro(s: Song, seed: int, keep: float, rt: float = 2.2, fout: float = 1.0) -> np.ndarray:
    x = s.render(mu.hall(seed, rt), master_db=-16)
    return m2._clean_start(d.fade(x[: n_of(keep)], 0.0, fout))


def sting_combat_undead(seed: int = 191, v: int = 0):
    s = Song(132, 2, 4, seed, loop=False, tail=4.0, humanize=0.0)
    rng = s.rng
    s.bus("boom", -14, 0.3, ins.eq_fx(hp=25, lp=2500))
    s.bus("cluster", -18, 0.45, ins.eq_fx(hp=150, lp=7000))
    s.bus("choir", -19, 0.5, ins.vowel_fx("a", 5000))
    s.bus("screech", -22, 0.5, ins.eq_fx(hp=900, lp=9000))
    s.add("boom", ins.taiko(1.0, rng, 0.65), 0, 1, 0)
    s.add("boom", ins.taiko(0.8, rng, 0.65), 1.5, 1, 0)
    for i, nm in enumerate(("D4", "Eb4", "Ab4", "A4")):
        s.note("cluster", m2.trem_strings, 0.0, 3.5, nm, 0.8, (i - 1.5) * 0.3, attack=0.02, release=1.5, rate=14.0, detune=12)
    for nm in ("D4", "Ab3"):
        s.note("choir", ins.choir_voice, 0.0, 0.5, nm, 0.9, 0, attack=0.02, release=0.3)
        s.note("choir", ins.choir_voice, 1.5, 0.5, nm, 0.9, 0, attack=0.02, release=0.3)
    s.add("screech", m2._screech(2.2, rng, d.note_hz("A5"), d.note_hz("E7"), 2), 1.5, 1, 0.3)
    return _intro(s, seed, 3.6), False


def sting_combat_beasts(seed: int = 192, v: int = 0):
    s = Song(144, 2, 4, seed, loop=False, tail=4.0, humanize=0.0)
    rng = s.rng
    s.bus("drums", -14, 0.2, ins.eq_fx(hp=30, lp=8000))
    s.bus("horn", -17, 0.35, ins.eq_fx(hp=80, lp=3800))
    s.bus("howl", -21, 0.55, ins.eq_fx(hp=300, lp=6000))
    for k, g in ((0, 1.0), (1.5, 0.85), (3, 0.9), (4, 1.0)):
        s.add("drums", ins.taiko(g, rng, 0.9), k, 1, 0)
    tom_run(s, "drums", 3.0, 0.8, 4, 0.25, 200, 110)
    s.line("horn", ins.horn, "D4:1.5 A4:2.5", 0.0, vel=0.95)
    s.line("horn", ins.horn, "D3:1.5 A3:2.5", 0.0, vel=0.65)
    s.note("howl", glide_strings, 1.5, 3.0, "A5", 0.7, 0.3, start_ratio=0.72, glide=0.7, attack=0.3, release=1.2)
    return _intro(s, seed, 3.4), False


def sting_combat_goblins(seed: int = 193, v: int = 0):
    s = Song(152, 2, 4, seed, loop=False, tail=3.0, humanize=0.0)
    rng = s.rng
    s.bus("xylo", -16, 0.25, ins.eq_fx(hp=300, lp=9500))
    s.bus("brass", -17, 0.3, ins.eq_fx(hp=60, lp=3500))
    s.bus("drums", -16, 0.2, ins.eq_fx(hp=40, lp=9000))
    s.bus("cym", -22, 0.35, ins.eq_fx(hp=2500))
    for k, m in enumerate([62, 65, 68, 69, 72, 74, 77, 80, 81, 86]):
        s.note("xylo", xylo, k * 0.125, 0.12, m, 0.7 + 0.03 * k, -0.4 + 0.08 * k)
    for nm in ("D3", "Ab3", "D4"):
        s.note("brass", ins.horn, 1.5, 0.35, nm, 0.9, 0, release=0.1)
        s.note("brass", ins.horn, 2.0, 0.9, nm, 0.95, 0, release=0.25)
    s.add("drums", ins.taiko(0.9, rng, 1.1), 1.5, 1, 0)
    s.add("drums", ins.taiko(1.0, rng, 1.1), 2.0, 1, 0)
    s.add("cym", crash(rng, 2.0), 2.0, 1, 0)
    return _intro(s, seed, 2.8, 1.5, 0.8), False


def sting_combat_bandits(seed: int = 194, v: int = 0):
    s = Song(120, 2, 4, seed, loop=False, tail=4.0, humanize=0.0)
    rng = s.rng
    s.bus("drums", -14.5, 0.2, ins.eq_fx(hp=35, lp=9000))
    s.bus("brass", -16, 0.3, ins.eq_fx(hp=60, lp=4000))
    s.bus("cym", -21, 0.35, ins.eq_fx(hp=2500))
    for j in range(24):  # a press roll swelling into the hit
        s.add("drums", ins.frame_drum("tak", 0.25 + 0.03 * j, rng), j * 0.0625, 1, 0.1)
    s.add("drums", ins.taiko(1.0, rng, 1.0), 1.5, 1, 0)
    for nm in ("D2", "A2", "D3", "F3", "A3"):
        s.note("brass", ins.horn, 1.5, 2.0, nm, 1.0, 0, release=0.6)
    s.add("cym", crash(rng, 2.6), 1.5, 1, 0)
    return _intro(s, seed, 3.4), False


def sting_combat_brawl(seed: int = 195, v: int = 0):
    s = Song(232, 2, 8, seed, loop=False, tail=3.0, humanize=0.0)
    rng = s.rng
    body = [(280, 4.0, 2.5), (470, 3.5, 3.0), (560, 2.5, 3.0), (2600, 5.0, 1.2)]
    s.bus("fiddle", -15.5, 0.2, ins.eq_fx(hp=190, lp=9000, peaks=body))
    s.bus("bodhran", -16, 0.12, ins.eq_fx(hp=50, lp=7000))
    s.bus("brass", -19, 0.25, ins.eq_fx(hp=70, lp=3500))
    s.line("fiddle", m2.fiddle, "D4:1 E4:1 F4:1 G4:1 A4:1 B4:1 C5:1 D5:1 | A5:4", 0.0, vel=0.85, legato=0.95)
    for nm in ("D4", "A4"):
        s.note("fiddle", m2.fiddle, 8, 4, nm, 0.5, 0.05)
    for k, kind in enumerate(["doum", "tak", "tak", "doum", "tak", "tak", "doum", "doum"]):
        s.add("bodhran", ins.frame_drum(kind, 0.7 + 0.04 * k, rng), k, 1, 0.1 if kind == "doum" else -0.1)
    s.add("bodhran", ins.frame_drum("doum", 1.0, rng), 8, 1, 0)
    for nm in ("D3", "A3", "D4"):
        s.note("brass", ins.horn, 8, 1.2, nm, 0.9, 0, release=0.2)
    return _intro(s, seed, 3.0, 1.0, 0.9), False


TRACKS = {
    "combat_hi": combat_hi, "boss_hi": boss_hi,
    "combat_undead": combat_undead, "combat_undead_hi": combat_undead_hi,
    "combat_beasts": combat_beasts, "combat_beasts_hi": combat_beasts_hi,
    "combat_brawl": combat_brawl, "combat_brawl_hi": combat_brawl_hi,
    "sting_victory_small": sting_victory_small,
    "roll_success": roll_success, "roll_fail": roll_fail, "roll_nat20": roll_nat20, "roll_nat1": roll_nat1,
    "combat_goblins": combat_goblins, "combat_goblins_hi": combat_goblins_hi,
    "combat_bandits": combat_bandits, "combat_bandits_hi": combat_bandits_hi,
    "sting_combat_undead": sting_combat_undead, "sting_combat_beasts": sting_combat_beasts, "sting_combat_goblins": sting_combat_goblins,
    "sting_combat_bandits": sting_combat_bandits, "sting_combat_brawl": sting_combat_brawl,
}
