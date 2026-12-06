"""Lantern's themes for places, part four: the realms by night. Each takes its realm's day tune (lantern_music5.py, all
on the D Dorian motif) and sets it for the dark: slower, softer leads (alto flute, celesta, low strings), no drums, a
choir or a warm pad, bells.

  frosthaven_night   3/4 at 60: the celesta carries the tune over a hummed choir, harp, bells like frost.
  zephyrcliff_night  56 bpm, D Phrygian: low strings and alto flute over the drone, a far bell twice.
  drakonia_night     72 bpm: the forge banked for the night, a smouldering string pulse, the motif in low brass, a heartbeat.
  xanthe_night       3/4 at 66, D Lydian: celesta and alto flute under the stars, a soft choir.
  emberwood_night    6/8 at 104: the alto flute in the dark wood, strings, a horn far off.
  mirefen_night      60 bpm: the bassoon and alto flute over a drone, harp glints like will-o'-the-wisps.
  sunreach_night     72 bpm: a warm night after a hot day, alto flute and celesta, harp.

All loop, folded to their exact length (100-112 s).
"""
from __future__ import annotations

import lantern_dsp as d
import lantern_instruments as ins
from lantern_music5 import place


def frosthaven_night(seed: int = 221, v: int = 0):
    a = "Dm | Dm | Bb | F | C | Dm | Bb | A"
    a_mel = "A5:3 | D6:2 C6:1 | Bb5:3 | A5:3 | G5:2 A5:1 | F5:2 E5:1 | D5:3 | E5:3"
    b = "Bb | F | C | Am | Bb | F | Gm | A"
    b_mel = "D5:1 F5:1 Bb5:1 | A5:3 | G5:1 E5:1 C5:1 | E5:3 | F5:1 D5:1 Bb4:1 | C5:2 A4:1 | Bb4:1 D5:1 G5:1 | E5:3"
    plan = [("Dm | Bb | Gm | A", {"pad": 0.7}),
            (a, {"lead": "cel", "mel": a_mel, "vel": 0.55, "oct": -1}),
            (b, {"lead": "alto", "mel": b_mel, "vel": 0.55, "oct": -1}),
            (a, {"lead": "str", "mel": a_mel, "vel": 0.45, "oct": -1, "lead2": "cel", "mel2": a_mel, "vel2": 0.3}),
            ("Dm | Bb | F | C | Gm | A", {"pad": 0.8})]
    return place(seed, 60, 3, plan, leads={"cel": ("celesta", -18.5, 0.6), "alto": ("alto", -18.5, 0.5), "str": ("strings", -20, 0.5)},
                 acc="harp", acc_level=-23, pad="choir", pad_level=-24, bass_level=-27, bells=0.5, rt=4.0)


def zephyrcliff_night(seed: int = 222, v: int = 0):
    a = "Dm | Eb | Dm | Bb | Gm | Eb | A | Dm"
    a_mel = "A4:3 Bb4:1 | A4:2 G4:2 | F4:4 | D4:2 F4:2 | G4:3 A4:1 | Bb4:2 G4:2 | A4:2 C#4:2 | D4:4"
    b = "Bb | Bb | Eb | Eb | Gm | Gm | A | A"
    b_mel = "D5:3 C5:1 | Bb4:4 | Bb4:2 G4:2 | Eb4:4 | G4:3 A4:1 | Bb4:2 D5:2 | C#5:3 A4:1 | A4:4"

    def extra(s):
        for bar in (3, 15):
            s.add("bell", d.bell(d.note_hz("D3"), 6.0, s.rng, kind="church", decay=2.6), bar * 4 + 2, 0.6, -0.3)
    plan = [("Dm | Dm | Eb | Dm", {"pad": 0.6}),
            (a, {"lead": "str", "mel": a_mel, "vel": 0.5, "oct": -1}),
            (b, {"lead": "fl", "mel": b_mel, "vel": 0.55, "oct": -1}),
            ("Dm | Eb | Dm | Dm", {"pad": 0.7})]
    return place(seed, 56, 4, plan, leads={"str": ("strings_dark", -19.5, 0.5), "fl": ("alto", -18, 0.5), "bell": ("celesta", -27, 0.6)},
                 acc="none", pad="warm", pad_level=-23, drone=("D2", "A2"), rt=4.0, extra=extra)


def drakonia_night(seed: int = 223, v: int = 0):
    a = "Dm | Gm | Dm | C | Bb | Eb | Dm:3 C:1 | Dm"
    a_mel = "D3:2 A3:2 | Bb3:1 A3:1 G3:2 | A3:4 | G3:2 F3:2 | F3:2 Bb3:2 | G3:2 Eb3:2 | D3:3 C3:1 | D3:4"
    b = "Bb | Bb | Eb | Eb | Gm | C | A | A"
    b_mel = "F4:2 D4:2 | Bb4:4 | G4:2 Eb4:2 | Bb4:4 | D5:2 Bb4:2 | C5:2 E4:2 | C#5:2 A4:2 | E5:4"
    plan = [("Dm | Dm | Eb | Dm", {"acc": 0.5}),
            (a, {"lead": "brass", "mel": a_mel, "vel": 0.6, "acc": 0.6}),
            (b, {"lead": "alto", "mel": b_mel, "vel": 0.55, "oct": -1, "acc": 0.5}),
            (a, {"lead": "brass", "mel": a_mel, "vel": 0.65, "lead2": "str", "mel2": a_mel, "oct2": 2, "vel2": 0.35, "acc": 0.6}),
            ("Dm | Eb | Dm | A", {"acc": 0.5})]
    return place(seed, 72, 4, plan, leads={"brass": ("horn_low", -18, 0.4), "alto": ("alto", -18.5, 0.5), "str": ("strings", -20, 0.5)},
                 acc="pulse", acc_level=-24, pad="strings", pad_level=-24, perc="heart", perc_level=-28, rt=3.0)


def xanthe_night(seed: int = 224, v: int = 0):
    a = "Dmaj7 | E | Dmaj7 | E | Bm | C#m | Dmaj7 | E"
    a_mel = "D5:1 A5:1.5 G#5:.5 | F#5:2 E5:1 | F#5:1 G#5:1 A5:1 | B5:3 | D6:1 A5:1.5 G#5:.5 | F#5:2 E5:1 | F#5:3 | E5:3"
    b = "Bm | F#m | Gmaj7 | Dmaj7 | Bm | C#m | Dmaj7 | E"
    b_mel = "B4:1 D5:1 F#5:1 | C#5:3 | D5:1 B4:1 G4:1 | A4:3 | F#5:1 D5:1 B4:1 | E5:1 G#5:1 C#6:1 | A5:3 | G#5:3"
    plan = [("Dmaj7 | E | Dmaj7 | E", {}),
            (a, {"lead": "cel", "mel": a_mel, "vel": 0.5}),
            (b, {"lead": "alto", "mel": b_mel, "vel": 0.55}),
            (a, {"lead": "str", "mel": a_mel, "vel": 0.42, "oct": -1, "lead2": "cel", "mel2": a_mel, "vel2": 0.3}),
            (b, {"lead": "cel", "mel": b_mel, "vel": 0.45, "oct": 1}),
            ("Dmaj7 | E | Bm | E", {})]
    return place(seed, 66, 3, plan, leads={"cel": ("celesta", -18.5, 0.6), "alto": ("alto", -18.5, 0.5), "str": ("strings", -20, 0.5)},
                 acc="harp", acc_level=-22, pad="choir", pad_level=-24, bass_level=-27, bells=0.5, rt=4.0)


def emberwood_night(seed: int = 225, v: int = 0):
    a = "Dm | G | Dm | G | F | C | Gm | A"
    a_mel = "D4:3 A4:3 | B4:2 A4:1 G4:3 | F4:2 E4:1 D4:3 | G4:6 | A4:3 C5:3 | G4:2 E4:1 C4:3 | D4:2 F4:1 G4:3 | A4:6"
    b = "Bb | F | C | G | Bb | F | Gm | A"
    b_mel = "D5:3 F5:3 | C5:6 | E5:3 G5:3 | D5:3 B4:3 | D5:3 Bb4:3 | A4:6 | G4:2 A4:1 Bb4:3 | A4:6"
    plan = [("Dm | G | Dm | A", {"pad": 0.7}),
            (a, {"lead": "alto", "mel": a_mel, "vel": 0.55}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.5, "oct": -1}),
            (a, {"lead": "horn", "mel": a_mel, "vel": 0.42, "oct": -1, "lead2": "alto", "mel2": a_mel, "oct2": 1, "vel2": 0.35}),
            ("Dm | G | Gm | A", {"pad": 0.8})]
    return place(seed, 104, 6, plan, leads={"alto": ("alto", -18, 0.5), "str": ("strings", -19.5, 0.5), "horn": ("horn", -21, 0.6)},
                 acc="harp", acc_level=-22, pad="warm", pad_level=-24, bass_level=-27, rt=3.4, beat_unit=0.5)


def mirefen_night(seed: int = 226, v: int = 0):
    a = "Dm | Dm | Bb | C | Dm | Gm | Bb | A"
    a_mel = "D3:2 F3:1 E3:1 | D3:4 | F3:2 A3:1 G3:1 | E3:4 | D3:2 A3:2 | G3:2 Bb3:2 | A3:2 F3:2 | E3:2 C#3:2"

    def extra(s):
        rng = s.rng
        for bar in range(3, 28, 5):  # a few whole-tone glints: lights over the bog
            base = 76 + int(rng.integers(0, 2)) * 2
            for k in range(4):
                s.note("glint", ins.harp, bar * 4 + 2 + k * 0.33, 1.8, base + 2 * k, 0.3, 0.5)
    plan = [("Dm | Dm | Bb | A", {}),
            (a, {"lead": "bsn", "mel": a_mel, "vel": 0.6}),
            (a, {"lead": "alto", "mel": a_mel, "vel": 0.45, "oct": 1}),
            (a, {"lead": "cel", "mel": a_mel, "vel": 0.35, "oct": 2, "lead2": "bsn", "mel2": a_mel, "vel2": 0.4})]
    return place(seed, 60, 4, plan, leads={"bsn": ("bassoon", -18, 0.4), "alto": ("alto", -19, 0.5), "cel": ("celesta", -21, 0.6),
                                           "glint": ("harp", -26, 0.6)},
                 acc="pizz", acc_level=-23, pad="warm", pad_level=-24, bass=None, drone=("D2",), rt=3.4, extra=extra)


def sunreach_night(seed: int = 227, v: int = 0):
    a = "D | A | G | A | D | G | Em:2 A:2 | D"
    a_mel = ("D5:1 A5:1.5 G5:.5 F#5:1 | E5:1 F#5:.5 G5:.5 A5:2 | B5:1 A5:1.5 G5:.5 F#5:1 | E5:1.5 D5:.5 E5:2 | "
             "D5:1 A5:1.5 G5:.5 F#5:1 | G5:1 A5:.5 B5:.5 D6:2 | B5:1 G5:1 E5:1 C#5:1 | D5:4")
    b = "G | D | A | Bm | G | D | Em | A"
    b_mel = "B4:2 D5:2 | F#5:2 A5:2 | E5:2 C#5:2 | D5:2 F#5:2 | G5:2 B5:2 | A5:2 F#5:2 | G5:2 E5:2 | C#5:4"
    plan = [("D | G | D | A", {}),
            (a, {"lead": "alto", "mel": a_mel, "vel": 0.55, "oct": -1}),
            (b, {"lead": "cel", "mel": b_mel, "vel": 0.5}),
            (a, {"lead": "str", "mel": a_mel, "vel": 0.42, "oct": -1, "lead2": "cel", "mel2": a_mel, "vel2": 0.3}),
            ("D | G | A | D", {})]
    return place(seed, 72, 4, plan, leads={"alto": ("alto", -18, 0.5), "cel": ("celesta", -19, 0.6), "str": ("strings", -20, 0.5)},
                 acc="harp", acc_level=-22, pad="strings", pad_level=-24, bass_level=-27, bells=0.3, rt=3.2)


TRACKS = {
    "frosthaven_night": frosthaven_night, "zephyrcliff_night": zephyrcliff_night, "drakonia_night": drakonia_night,
    "xanthe_night": xanthe_night, "emberwood_night": emberwood_night, "mirefen_night": mirefen_night, "sunreach_night": sunreach_night,
}
