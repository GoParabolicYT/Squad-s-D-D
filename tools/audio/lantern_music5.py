"""Lantern's themes for places, part three: one small arranger (`place`) and, per place, a hand-written tune and
chords on the D Dorian motif (D - A . G F | E F G A), coloured for the place:

  aranthor_day     the harbour kingdom by day: a stately horn tune over harp and strings, timpani in the return.
  aranthor_night   the harbour at night: a 6/8 barcarolle, harp rocking like the swell, a far horn, a flute.
  aranthor_town    the harbour market: a hornpipe in D Mixolydian, fiddle and whistle, lute and bodhran.
  house_quiet      any quiet room: a lute picking gently, a soft recorder, almost nothing else.
  cave             a great cave (not a dungeon): a low drone, celesta drops echoing, glassy harmonics, a hum.
  frosthaven_day   cold peaks in bright sun: high strings and celesta in 3/4, a choir 'oo', a far horn.
  zephyrcliff_day  the ruined heights at dusk: a flute lament in D Phrygian over a low drone, a far bell.
  drakonia_day     the forge empire: the motif in the low brass, anvils and big drums, a pulsing string bass.
  xanthe_day       the scholars' nation: the motif in D Lydian, harp and celesta shimmer, a soft choir.
  emberwood_day    the dark amber woods: a 6/8 alto flute over harp and low strings, a heartbeat drum.
  mirefen_day      the misty marsh: a bassoon tune, pizzicato, a low drone, whole-tone glints.
  sunreach_day     bright and open: the motif in D major on flute and strings, harp, a light tambourine.

All loop (folded to their exact length, 100-120 s). Each function takes (seed, v) and returns (array, True).
"""
from __future__ import annotations

import numpy as np

import lantern_dsp as d
import lantern_instruments as ins
import lantern_music as mu
import lantern_music2 as m2
from lantern_instruments import Song, chord, parse_prog, voice_lead

BODY = [(280, 4.0, 2.5), (470, 3.5, 3.0), (560, 2.5, 3.0), (1350, -3.0, 1.4), (2600, 5.0, 1.2)]


def bassoon(f: float, dur: float, vel: float, rng: np.random.Generator, release: float = 0.12) -> np.ndarray:
    """A reed in the low register: a narrow pulse through a nasal formant, a little vibrato on long notes."""
    n = d.n_of(dur + release)
    fv = d.vibrato(n, f, 5.2, 7.0 if dur > 0.5 else 0.0, delay=0.3, rng=rng)
    src = d.pulse(fv, 0.18, phase0=rng.uniform())
    x = d.spectral(src, lambda fr: (d.bp(fr, 480, 3.0) + 0.6 * d.bp(fr, 1150, 4.0) + 0.15) * d.lp(fr, 3200, 2))
    env = d.env_adsr(n, 0.03, 0.1, 0.85, release, hold=dur)
    return x / (np.std(x) + 1e-9) * env * vel * 0.3


INST = {
    "horn": (ins.horn, {}, dict(hp=70, lp=3500, peaks=[(700, 2, 1.0)])),
    "horn_low": (ins.horn, {}, dict(hp=55, lp=2200, peaks=[(600, 2, 1.0)])),  # low brass: rounder, no buzz at the saw edges
    "pulse": (ins.spiccato, {}, dict(hp=110, lp=2400)),  # a low string pulse: dark, so the saw edges do not tick
    "flute": (ins.flute, {"breath": 0.12}, dict(hp=180, lp=8000)),
    "alto": (ins.flute, {"breath": 0.16, "vib_depth": 10}, dict(hp=120, lp=5000)),
    "strings": (ins.strings, {"attack": 0.12, "release": 0.6, "voices": 4}, dict(hp=150, lp=6000)),
    "strings_dark": (ins.strings, {"attack": 0.15, "release": 0.7, "voices": 4}, dict(hp=90, lp=3200)),  # low strings at night
    "celesta": (ins.bell_note, {"kind": "celesta", "decay": 1.8}, dict(hp=300, lp=8500)),
    "harp": (ins.harp, {}, dict(hp=80, lp=7000)),
    "fiddle": (m2.fiddle, {}, dict(hp=190, lp=9000, peaks=BODY)),
    "whistle": (ins.flute, {"breath": 0.07, "vib_depth": 8}, dict(hp=300, lp=9000)),
    "lute": (ins.lute, {}, dict(hp=100, lp=6500, peaks=[(300, 2, 1.4)])),
    "bassoon": (bassoon, {}, dict(hp=50, lp=3000)),
    "choir": (ins.choir_voice, {"attack": 0.5, "release": 1.2}, None),
}


def _bus(s: Song, name: str, kind: str, level: float, send: float) -> None:
    eqkw = INST[kind][2]
    s.bus(name, level, send, ins.vowel_fx("u", 3000, "o", 0.3) if kind == "choir" else ins.eq_fx(**eqkw))


def place(seed: int, bpm: float, bpb: int, plan, *, leads: dict, acc: str = "harp", acc_level: float = -21.0, pad: str | None = "strings",
          pad_level: float = -23.5, bass: str | None = "bowed", bass_level: float = -25.0, drone: tuple | None = None,
          perc: str | None = None, perc_level: float = -24.0, bells: float = 0.0, rt: float = 2.6, master: float = -20.0,
          beat_unit: float = 1.0, humanize: float = 0.007, extra=None):
    """Arrange a looping piece for a place.

    plan: [(prog_text, {"lead": key or None, "mel": text, "oct": n, "vel": v, "acc": 0..1, "pad": 0..1, "perc": bool}), ...]
    leads: {key: (instrument kind, bus level dB, reverb send)}. acc: 'harp', 'lute', 'pizz', 'strum', 'pulse', 'none'.
    beat_unit: the length of one counted beat in quarter notes (0.5 when bpb counts eighths)."""
    total_bars = sum(len({int(b // bpb) for b, _, _ in parse_prog(p, bpb)}) for p, _ in plan)
    s = Song(bpm, total_bars, bpb, seed, humanize=humanize)
    rng = s.rng
    for key, (kind, level, send) in leads.items():
        _bus(s, key, kind, level, send)
    if acc != "none":
        _bus(s, "acc", {"harp": "harp", "lute": "lute", "pizz": "harp", "strum": "lute", "pulse": "pulse"}[acc], acc_level, 0.35)
    if pad:
        s.bus("pad", pad_level, 0.45, ins.vowel_fx("u", 2600, "o", 0.3) if pad == "choir" else ins.eq_fx(hp=60, lp=2600 if pad == "strings" else 1600))
    if bass:
        s.bus("bass", bass_level, 0.15, ins.eq_fx(hp=30, lp=700))
    if drone:
        s.bus("drone", -25, 0.3, ins.eq_fx(hp=30, lp=600))
    if perc:
        s.bus("perc", perc_level, 0.2, ins.eq_fx(hp=35, lp=8000))
    if bells:
        s.bus("bells", -27, 0.55, ins.eq_fx(hp=500, lp=9000))
    bar = 0
    prev = None
    q = beat_unit  # quarter notes per counted beat
    for prog_text, opt in plan:
        prog = parse_prog(prog_text, bpb)
        st = bar * bpb
        nb = len({int(b // bpb) for b, _, _ in prog})
        av = opt.get("acc", 1.0)
        if acc != "none" and av > 0:
            if acc == "harp":
                pat = [0, 1, 2, 3, 2, 1] if bpb in (3, 6) else [0, 1, 2, 3, 4, 3, 2, 1]
                mu.arp(s, "acc", ins.harp, prog, st, pat, base=43, step=0.5 / q if bpb != 6 else 1, vel=0.45 * av, pan_spread=0.3, accent=0.2)
            elif acc in ("lute", "strum"):
                for b, beats, sym in prog:
                    root, ivs = chord(sym)
                    low = 43 + ((ins.chord_bass(sym) - 43) % 12)
                    ups = sorted(55 + ((root + iv - 55) % 12) for iv in ivs)
                    if acc == "lute":
                        seq = [low, ups[0], ups[1], low + 7 if 7 in ivs else low + 12, ups[-1], ups[1]]
                        step = 1 if bpb == 6 else 0.5 / q
                        k = 0
                        while k * step < beats - 1e-6:
                            s.note("acc", ins.lute, st + b + k * step, 1.2, seq[k % 6], (0.5 if k % 3 == 0 else 0.38) * av, -0.2 + 0.08 * (k % 3))
                            k += 1
                    else:
                        tri = [d.midi_hz(m) for m in ups]
                        for k in range(int(beats)):
                            if k % (3 if bpb == 6 else 1) == 0 and (bpb != 4 or k % 2 == 1 or True):
                                if k == 0:
                                    s.note("acc", ins.lute, st + b, 1.0, low, 0.55 * av, -0.2)
                                else:
                                    s.add("acc", ins.guitar_strum(tri, s.sec(0.9), 0.32 * av, rng, down=(k % 2 == 1)), st + b + k, 1, 0.2)
            elif acc == "pizz":
                for b, beats, sym in prog:
                    r = 38 + ((ins.chord_bass(sym) - 38) % 12)
                    root, ivs = chord(sym)
                    for k in range(int(beats)):
                        m = r if k == 0 else (r + 7 if k % 2 == 0 else 50 + ((root + ivs[1] - 50) % 12))
                        s.note("acc", ins.pizz, st + b + k, 1, m, (0.7 if k == 0 else 0.45) * av, -0.15 + 0.1 * (k % 2))
            elif acc == "pulse":
                for b, beats, sym in prog:
                    r = 38 + ((ins.chord_bass(sym) - 38) % 12)
                    for k in range(int(beats * 2)):
                        s.note("acc", ins.spiccato, st + b + k * 0.5, 0.45, r + (12 if k % 4 == 2 else 0), (0.75 if k % 2 == 0 else 0.5) * av, -0.2)
        pv = opt.get("pad", 1.0)
        if pad and pv > 0:
            for b, beats, sym in prog:
                vl = voice_lead(prev, sym, 3 if pad != "choir" else 4, 50, 70)
                prev = vl
                for i, m in enumerate(vl):
                    if pad == "strings":
                        s.note("pad", ins.strings, st + b, beats + 0.4, m, 0.42 * pv, (i - 1) * 0.4, attack=0.9, release=1.4)
                    elif pad == "choir":
                        s.note("pad", ins.choir_voice, st + b, beats + 0.4, m, 0.45 * pv, (i - 1.5) * 0.3, attack=1.2, release=1.6)
                    else:
                        s.note("pad", ins.warm_pad, st + b, beats + 0.6, m, 0.45 * pv, (i - 1) * 0.4, attack=1.2, release=1.8)
        if bass:
            for b, beats, sym in prog:
                r = 38 + ((ins.chord_bass(sym) - 38) % 12)
                s.note("bass", ins.bowed_bass if bass == "bowed" else ins.pizz, st + b, beats * 0.95, r, 0.5 * opt.get("bassv", 1.0), 0)
        if perc and opt.get("perc", True):
            for k in range(nb):
                bs = st + k * bpb
                if perc == "frame":
                    for j in range(bpb):
                        s.add("perc", ins.frame_drum("doum" if j == 0 else "ka", 0.55 if j == 0 else 0.25, rng), bs + j, 1, 0.05)
                elif perc == "heart":
                    s.add("perc", ins.taiko(0.6, rng, 0.75), bs, 1, 0)
                    s.add("perc", ins.taiko(0.4, rng, 0.75), bs + 0.55 / q, 1, 0)
                elif perc == "forge":
                    s.add("perc", ins.taiko(0.9, rng, 0.85), bs, 1, 0)
                    s.add("perc", ins.taiko(0.6, rng, 0.85), bs + 1.5, 1, 0)
                    s.add("perc", _anvil(rng), bs + 2, 0.5, 0.35)
                elif perc == "tamb":
                    for j in range(bpb * 2):
                        x = d.noise_burst(0.1, rng, 5000, 13000, attack=0.003, decay=0.035)
                        s.add("perc", x * (1.0 if j % 2 == 0 else 0.5), bs + j * 0.5, 1, -0.4)
                    s.add("perc", ins.frame_drum("doum", 0.6, rng), bs, 1, 0.1)
                elif perc == "timp":
                    if k % 2 == 0:
                        sym = [p for p in prog if int(p[0] // bpb) == k][0][2]
                        s.add("perc", ins.timpani(d.midi_hz(38 + ((ins.chord_bass(sym) - 38) % 12)), 0.6, rng), bs, 1, 0)
        if bells:
            for b, beats, sym in prog:
                if rng.uniform() < bells:
                    root, ivs = chord(sym)
                    m = 76 + ((root + ivs[min(2, len(ivs) - 1)] - 76) % 12)
                    s.note("bells", ins.bell_note, st + b + rng.choice([0, 1, 2]) % max(1, int(beats)), 2, m, 0.5, rng.uniform(-0.6, 0.6),
                           kind="celesta", decay=2.0)
        if opt.get("lead") and opt.get("mel"):
            key = opt["lead"]
            kind = leads[key][0]
            s.line(key, INST[kind][0], opt["mel"], st, vel=opt.get("vel", 0.75), octave=opt.get("oct", 0), legato=opt.get("legato", 0.96),
                   pan_pos=opt.get("pan", 0.1), **INST[kind][1])
        if opt.get("lead2") and opt.get("mel2"):
            key = opt["lead2"]
            kind = leads[key][0]
            s.line(key, INST[kind][0], opt["mel2"], st, vel=opt.get("vel2", 0.6), octave=opt.get("oct2", 0), legato=0.96,
                   pan_pos=opt.get("pan2", -0.2), **INST[kind][1])
        bar += nb
    if drone:
        for nm in drone:
            s.note("drone", ins.drone, 0, total_bars * bpb + bpb, nm, 0.7 if nm == drone[0] else 0.4)
    if extra:
        extra(s)
    return s.render(mu.hall(seed, rt, predelay=0.025), master_db=master), True


def _anvil(rng) -> np.ndarray:
    f = rng.uniform(1100, 1300)
    n = d.n_of(1.2)
    x = d.modal(n, [f, f * 2.76, f * 4.1, f * 5.4], [1, 0.6, 0.4, 0.25], [0.5, 0.3, 0.2, 0.12])
    x[:10] *= np.linspace(0, 1, 10)
    return d.fade(x, 0.0005, 0.2)


# ============================================================================================ Aranthor

AR_A = "Dm | Bb | C | F | Dm | Bb | Gm:2 A:2 | Dm"
AR_A_MEL = "D4:2 A4:2 | A4:1 G4:1 F4:2 | E4:2 F4:1 G4:1 | A4:4 | C5:2 A4:2 | A4:1 G4:1 F4:2 | E4:3 D4:1 | D4:4"
AR_B = "Bb | F | C | Dm | Bb | F | Gm | A"
AR_B_MEL = "D5:2 F5:2 | C5:2 A4:2 | E5:2 G5:2 | F5:4 | D5:2 F5:2 | A5:2 F5:2 | G5:2 Bb5:2 | A5:2 C#5:2"


def aranthor_day(seed: int = 201, v: int = 0):
    def extra(s):
        s.add("perc", ins.timpani_roll(d.note_hz("A2"), s.sec(4), 0.15, 0.7, s.rng), 17 * 4, 1, 0)
    plan = [("Dm | Bb", {"perc": False}),
            (AR_A, {"lead": "horn", "mel": AR_A_MEL, "vel": 0.8, "perc": False}),
            (AR_B, {"lead": "str", "mel": AR_B_MEL, "vel": 0.7, "perc": False}),
            (AR_A, {"lead": "horn", "mel": AR_A_MEL, "vel": 0.9, "lead2": "str", "mel2": AR_A_MEL, "oct2": 1, "vel2": 0.55}),
            ("Dm | Bb | F | C | Dm | Bb | Gm | A", {"lead": "fl", "mel": "r:4 | D5:2 A5:2 | r:4 | C5:2 G5:2 | r:4 | D5:2 F5:2 | r:4 | E5:4",
                                                   "vel": 0.6, "perc": False, "pad": 0.7})]
    return place(seed, 80, 4, plan, leads={"horn": ("horn", -17, 0.35), "str": ("strings", -18.5, 0.4), "fl": ("flute", -19, 0.45)},
                 acc="harp", perc="timp", perc_level=-24, bells=0.25, rt=2.8, extra=extra)


AN_A = "Dm | Dm | Bb | F | Am | A | Dm | Dm"
AN_A_MEL = "D4:3 A4:3 | G4:2 F4:1 E4:3 | F4:3 G4:2 A4:1 | A4:6 | C5:3 A4:2 G4:1 | E4:3 C#4:3 | D4:6 | r:6"
AN_B = "Bb | F | Gm | Dm | Bb | F | Gm:3 A:3 | Dm"
AN_B_MEL = "D5:3 F5:3 | C5:6 | Bb4:3 D5:3 | A4:6 | D5:3 F5:3 | A5:3 F5:3 | G5:3 E5:3 | D5:6"


def aranthor_night(seed: int = 202, v: int = 0):
    plan = [("Dm | Bb", {}),
            (AN_A, {"lead": "horn", "mel": AN_A_MEL, "vel": 0.6}),
            (AN_B, {"lead": "fl", "mel": AN_B_MEL, "vel": 0.62}),
            (AN_A, {"lead": "str", "mel": AN_A_MEL, "vel": 0.55, "oct": 1}),
            ("Dm | Bb | F | Am | Gm | A | Dm | Bb | Gm | A | Dm | Dm", {"pad": 0.8})]
    return place(seed, 132, 6, plan, leads={"horn": ("horn", -19, 0.5), "fl": ("alto", -18, 0.45), "str": ("strings", -20, 0.45)},
                 acc="harp", acc_level=-20, pad="warm", bells=0.2, rt=3.2, beat_unit=0.5)


AT_A = "D | C | D | A | D | C | G:2 A:2 | D"
AT_A_MEL = ("D4:.5 A4:1 G4:.5 F#4:1 E4:.5 F#4:.5 | C5:.5 B4:.5 A4:.5 G4:.5 E4:1 C4:1 | D4:.5 F#4:.5 A4:.5 D5:.5 F#5:1 E5:1 | "
            "E5:.5 D5:.5 C#5:.5 B4:.5 A4:2 | D4:.5 A4:1 G4:.5 F#4:1 E4:.5 F#4:.5 | C5:.5 B4:.5 A4:.5 G4:.5 E4:1 G4:1 | "
            "B4:.5 A4:.5 G4:.5 B4:.5 A4:.5 G4:.5 F#4:.5 E4:.5 | D4:1 A3:1 D4:2")
AT_B = "G | D | C | A | G | D | Em:2 A:2 | D"
AT_B_MEL = ("B4:.5 D5:.5 G5:.5 D5:.5 B4:1 G4:1 | A4:.5 F#4:.5 D4:.5 F#4:.5 A4:1 D5:1 | C5:.5 E5:.5 G5:.5 E5:.5 C5:1 G4:1 | "
            "C#5:.5 E5:.5 A5:.5 E5:.5 C#5:2 | B4:.5 D5:.5 G5:.5 D5:.5 B4:1 G4:1 | A4:.5 F#4:.5 D4:.5 F#4:.5 A4:1 D5:1 | "
            "E5:.5 G5:.5 B4:.5 E5:.5 A4:.5 C#5:.5 E5:.5 G5:.5 | F#5:1 E5:1 D5:2")


def aranthor_town(seed: int = 203, v: int = 0):
    plan = [("D | C | G | A", {}),
            (AT_A, {"lead": "fid", "mel": AT_A_MEL, "vel": 0.8}),
            (AT_A, {"lead": "fid", "mel": AT_A_MEL, "vel": 0.82, "lead2": "wh", "mel2": AT_A_MEL, "oct2": 1, "vel2": 0.5}),
            (AT_B, {"lead": "wh", "mel": AT_B_MEL, "vel": 0.75, "oct": 1}),
            (AT_B, {"lead": "fid", "mel": AT_B_MEL, "vel": 0.8, "lead2": "wh", "mel2": AT_B_MEL, "oct2": 1, "vel2": 0.5}),
            (AT_A, {"lead": "fid", "mel": AT_A_MEL, "vel": 0.85})]
    return place(seed, 104, 4, plan, leads={"fid": ("fiddle", -16, 0.22), "wh": ("whistle", -18.5, 0.25)}, acc="strum", acc_level=-20,
                 pad=None, bass="pizz", bass_level=-21, perc="frame", perc_level=-22, rt=1.3, master=-18, humanize=0.006)


# ======================================================================================== house, cave

HQ_A = "Dm | C | Bb | C | Dm | Am | Bb | A"
HQ_A_MEL = "D4:1 A4:1.5 G4:.5 | F4:2 E4:1 | D4:1 F4:1 G4:1 | E4:3 | D4:1 A4:1.5 G4:.5 | E4:2 C4:1 | D4:1 F4:1 E4:1 | C#4:3"
HQ_B = "F | C | Dm | Am | Bb | F | Gm | A"
HQ_B_MEL = "F4:1 A4:1 C5:1 | E4:2 G4:1 | F4:1 A4:1 D5:1 | C5:2 E4:1 | D4:1 F4:1 Bb4:1 | A4:2 F4:1 | G4:1 Bb4:1 D5:1 | C#5:3"


def house_quiet(seed: int = 204, v: int = 0):
    plan = [("Dm | C | Bb | A", {"pad": 0.0}),
            (HQ_A, {"lead": "harp", "mel": HQ_A_MEL, "vel": 0.6, "oct": 1, "pad": 0.6}),
            (HQ_B, {"lead": "rec", "mel": HQ_B_MEL, "vel": 0.5, "oct": 1, "pad": 0.6}),
            (HQ_A, {"lead": "rec", "mel": HQ_A_MEL, "vel": 0.45, "oct": 1, "pad": 0.5}),
            ("Dm | C | Bb | C | Dm | Bb | Gm | A", {"pad": 0.0})]
    return place(seed, 63, 3, plan, leads={"harp": ("harp", -19, 0.4), "rec": ("alto", -19, 0.4)}, acc="lute", acc_level=-19.5,
                 pad="warm", pad_level=-26, bass=None, rt=1.6, master=-20)


def cave(seed: int = 205, v: int = 0):
    """A great cave: echoing celesta drops on the motif, glassy harmonics, a low hum, no drums."""
    def extra(s):
        rng = s.rng
        for bar, txt in [(2, "D5:1 r:1 A5:2 | r:4"), (6, "G5:1 r:1 F5:2 | r:4"), (10, "E5:1 r:1 F5:1 G5:1 | A5:4"),
                         (16, "D6:1 r:1 A5:2 | r:4"), (20, "C6:1 r:1 Bb5:1 A5:1 | G5:4")]:
            for echo, (delay, g) in enumerate([(0, 1.0), (0.75, 0.45), (1.5, 0.22)]):
                s.line("cel", ins.bell_note, txt, bar * 4 + delay, vel=0.55 * g, pan_pos=(0.3, -0.4, 0.5)[echo], kind="celesta", decay=2.6)
        for bar, nm in [(4, "A5"), (12, "D6"), (18, "E6"), (23, "A5")]:
            s.note("harm", m2.harmonic, bar * 4, 7, nm, 0.55, rng.uniform(-0.5, 0.5))
    plan = [("Dm | Dm | Bb | Bb | Gm | Gm | A | A", {}), ("Dm | Dm | F | F | C | C | Bb | A", {}),
            ("Gm | Gm | Dm | Dm | Bb | Bb | A | A", {}), ("Dm | Dm", {})]
    return place(seed, 56, 4, plan, leads={"cel": ("celesta", -21, 0.7), "harm": ("strings", -30, 0.7)}, acc="none", pad="choir",
                 pad_level=-25, bass="bowed", bass_level=-26, drone=("D2", "A2"), rt=4.6, master=-21, extra=extra)


# ================================================================================ the other kingdoms

def frosthaven_day(seed: int = 211, v: int = 0):
    a = "Dm | Dm | Bb | F | C | Dm | Bb | A"
    a_mel = "A5:3 | D6:2 C6:1 | Bb5:3 | A5:3 | G5:2 A5:1 | F5:2 E5:1 | D5:3 | E5:3"
    b = "Bb | F | C | Am | Bb | F | Gm | A"
    b_mel = "D5:1 F5:1 Bb5:1 | A5:3 | G5:1 E5:1 C5:1 | E5:3 | F5:1 D5:1 Bb4:1 | C5:2 A4:1 | Bb4:1 D5:1 G5:1 | E5:3"
    plan = [("Dm | Bb | Gm | A", {"pad": 0.7}),
            (a, {"lead": "str", "mel": a_mel, "vel": 0.62}),
            (b, {"lead": "cel", "mel": b_mel, "vel": 0.7, "oct": 1}),
            (a, {"lead": "horn", "mel": a_mel, "vel": 0.6, "oct": -1, "lead2": "cel", "mel2": a_mel, "vel2": 0.4}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.6, "oct": 1}),
            ("Dm | Bb | F | C | Gm | A", {"pad": 0.8})]
    return place(seed, 72, 3, plan, leads={"str": ("strings", -18.5, 0.5), "cel": ("celesta", -19, 0.6), "horn": ("horn", -20, 0.55)},
                 acc="harp", acc_level=-21.5, pad="choir", pad_level=-24, bells=0.35, rt=3.6)


def zephyrcliff_day(seed: int = 212, v: int = 0):
    a = "Dm | Eb | Dm | Bb | Gm | Eb | A | Dm"
    a_mel = "A4:3 Bb4:1 | A4:2 G4:2 | F4:4 | D4:2 F4:2 | G4:3 A4:1 | Bb4:2 G4:2 | A4:2 C#4:2 | D4:4"
    b = "Bb | Bb | Eb | Eb | Gm | Gm | A | A"
    b_mel = "D5:3 C5:1 | Bb4:4 | Bb4:2 G4:2 | Eb4:4 | G4:3 A4:1 | Bb4:2 D5:2 | C#5:3 A4:1 | A4:4"

    def extra(s):
        for bar in (3, 11, 19, 27):
            s.add("bell", d.bell(d.note_hz("D3"), 6.0, s.rng, kind="church", decay=2.4), bar * 4 + 2, 0.7, -0.3)
    plan = [("Dm | Dm | Eb | Dm", {"pad": 0.6}),
            (a, {"lead": "fl", "mel": a_mel, "vel": 0.68}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.55}),
            (a, {"lead": "fl", "mel": a_mel, "vel": 0.6, "oct": 1}),
            ("Dm | Eb | Dm | Dm", {"pad": 0.7})]
    out = place(seed, 60, 4, plan, leads={"fl": ("alto", -17.5, 0.5), "str": ("strings", -20, 0.5), "bell": ("celesta", -27, 0.6)},
                acc="none", pad="strings", pad_level=-23, drone=("D2", "A2"), rt=3.6, extra=extra)
    return out


def drakonia_day(seed: int = 213, v: int = 0):
    a = "Dm | Gm | Dm | C | Bb | Eb | Dm:3 C:1 | Dm"
    a_mel = "D3:2 A3:2 | Bb3:1 A3:1 G3:2 | A3:4 | G3:2 F3:2 | F3:2 Bb3:2 | G3:2 Eb3:2 | D3:3 C3:1 | D3:4"
    b = "Bb | Bb | Eb | Eb | Gm | C | A | A"
    b_mel = "F4:2 D4:2 | Bb4:4 | G4:2 Eb4:2 | Bb4:4 | D5:2 Bb4:2 | C5:2 E4:2 | C#5:2 A4:2 | E5:4"
    plan = [("Dm | Dm | Eb | Dm", {"perc": True}),
            (a, {"lead": "brass", "mel": a_mel, "vel": 0.8}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.7, "lead2": "choir", "mel2": b_mel, "oct2": -1, "vel2": 0.5}),
            (a, {"lead": "brass", "mel": a_mel, "vel": 0.9, "lead2": "str", "mel2": a_mel, "oct2": 2, "vel2": 0.55}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.75, "oct": 1, "acc": 0.8}),
            ("Dm | Eb | Dm | A", {"perc": True})]
    return place(seed, 92, 4, plan, leads={"brass": ("horn_low", -16.5, 0.35), "str": ("strings", -19, 0.4), "choir": ("choir", -21, 0.5)},
                 acc="pulse", acc_level=-20.5, pad="strings", pad_level=-24, perc="forge", perc_level=-19.5, rt=2.4, master=-18)


def xanthe_day(seed: int = 214, v: int = 0):
    a = "Dmaj7 | E | Dmaj7 | E | Bm | C#m | Dmaj7 | E"
    a_mel = "D5:1 A5:1.5 G#5:.5 | F#5:2 E5:1 | F#5:1 G#5:1 A5:1 | B5:3 | D6:1 A5:1.5 G#5:.5 | F#5:2 E5:1 | F#5:3 | E5:3"
    b = "Bm | F#m | Gmaj7 | Dmaj7 | Bm | C#m | Dmaj7 | E"
    b_mel = "B4:1 D5:1 F#5:1 | C#5:3 | D5:1 B4:1 G4:1 | A4:3 | F#5:1 D5:1 B4:1 | E5:1 G#5:1 C#6:1 | A5:3 | G#5:3"
    plan = [("Dmaj7 | E | Dmaj7 | E", {}),
            (a, {"lead": "fl", "mel": a_mel, "vel": 0.68}),
            (b, {"lead": "cel", "mel": b_mel, "vel": 0.7, "oct": 1}),
            (a, {"lead": "cel", "mel": a_mel, "vel": 0.55, "lead2": "fl", "mel2": a_mel, "oct2": -1, "vel2": 0.5}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.6, "oct": 1}),
            (a, {"lead": "fl", "mel": a_mel, "vel": 0.62, "oct": 1, "lead2": "str", "mel2": a_mel, "vel2": 0.4}),
            ("Dmaj7 | E | Bm | E", {})]
    return place(seed, 80, 3, plan, leads={"fl": ("flute", -17.5, 0.5), "cel": ("celesta", -18.5, 0.6), "str": ("strings", -19, 0.5)},
                 acc="harp", acc_level=-20.5, pad="choir", pad_level=-24, bells=0.4, rt=3.4)


def emberwood_day(seed: int = 215, v: int = 0):
    a = "Dm | G | Dm | G | F | C | Gm | A"
    a_mel = "D4:3 A4:3 | B4:2 A4:1 G4:3 | F4:2 E4:1 D4:3 | G4:6 | A4:3 C5:3 | G4:2 E4:1 C4:3 | D4:2 F4:1 G4:3 | A4:6"
    b = "Bb | F | C | G | Bb | F | Gm | A"
    b_mel = "D5:3 F5:3 | C5:6 | E5:3 G5:3 | D5:3 B4:3 | D5:3 Bb4:3 | A4:6 | G4:2 A4:1 Bb4:3 | A4:6"
    plan = [("Dm | G | Dm | A", {"perc": False}),
            (a, {"lead": "alto", "mel": a_mel, "vel": 0.68}),
            (b, {"lead": "horn", "mel": b_mel, "vel": 0.6, "oct": -1}),
            (a, {"lead": "alto", "mel": a_mel, "vel": 0.62, "lead2": "str", "mel2": a_mel, "oct2": 1, "vel2": 0.45}),
            ("Dm | G | F | C | Gm | A", {"perc": False})]
    return place(seed, 120, 6, plan, leads={"alto": ("alto", -17.5, 0.45), "horn": ("horn", -19.5, 0.5), "str": ("strings", -20, 0.45)},
                 acc="harp", acc_level=-21, pad="strings", pad_level=-24, perc="heart", perc_level=-27, rt=3.0, beat_unit=0.5)


def mirefen_day(seed: int = 216, v: int = 0):
    a = "Dm | Dm | Bb | C | Dm | Gm | Bb | A"
    a_mel = "D3:2 F3:1 E3:1 | D3:4 | F3:2 A3:1 G3:1 | E3:4 | D3:2 A3:2 | G3:2 Bb3:2 | A3:2 F3:2 | E3:2 C#3:2"

    def extra(s):
        rng = s.rng
        for bar in range(2, 28, 3):  # whole-tone glints on the harp, like light on water
            base = 74 + int(rng.integers(0, 2)) * 2
            for k in range(4):
                s.note("glint", ins.harp, bar * 4 + 2 + k * 0.25, 1.5, base + 2 * k, 0.35, 0.4)
    plan = [("Dm | Dm | Bb | A", {}),
            (a, {"lead": "bsn", "mel": a_mel, "vel": 0.75}),
            (a, {"lead": "alto", "mel": a_mel, "vel": 0.55, "oct": 1}),
            (a, {"lead": "bsn", "mel": a_mel, "vel": 0.7, "lead2": "alto", "mel2": a_mel, "oct2": 2, "vel2": 0.35}),
            ("Dm | Bb | Gm | A", {})]
    return place(seed, 66, 4, plan, leads={"bsn": ("bassoon", -17.5, 0.35), "alto": ("alto", -19, 0.5), "glint": ("harp", -25, 0.6)},
                 acc="pizz", acc_level=-21, pad="warm", pad_level=-24, bass=None, drone=("D2",), rt=3.0, extra=extra)


def sunreach_day(seed: int = 217, v: int = 0):
    a = "D | A | G | A | D | G | Em:2 A:2 | D"
    a_mel = ("D5:1 A5:1.5 G5:.5 F#5:1 | E5:1 F#5:.5 G5:.5 A5:2 | B5:1 A5:1.5 G5:.5 F#5:1 | E5:1.5 D5:.5 E5:2 | "
             "D5:1 A5:1.5 G5:.5 F#5:1 | G5:1 A5:.5 B5:.5 D6:2 | B5:1 G5:1 E5:1 C#5:1 | D5:4")
    b = "G | D | A | Bm | G | D | Em | A"
    b_mel = "B4:2 D5:2 | F#5:2 A5:2 | E5:2 C#5:2 | D5:2 F#5:2 | G5:2 B5:2 | A5:2 F#5:2 | G5:2 E5:2 | C#5:4"
    plan = [("D | G | D | A", {"perc": False}),
            (a, {"lead": "fl", "mel": a_mel, "vel": 0.75, "oct": -1}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.65}),
            (a, {"lead": "fl", "mel": a_mel, "vel": 0.75, "lead2": "str", "mel2": a_mel, "oct2": -1, "vel2": 0.5}),
            (b, {"lead": "str", "mel": b_mel, "vel": 0.65, "lead2": "fl", "mel2": b_mel, "oct2": 1, "vel2": 0.45}),
            ("D | G | A | D", {"perc": False})]
    return place(seed, 92, 4, plan, leads={"fl": ("flute", -17, 0.4), "str": ("strings", -18.5, 0.4)}, acc="harp", acc_level=-21,
                 pad="strings", pad_level=-24, perc="tamb", perc_level=-26, bells=0.2, rt=2.4)


TRACKS = {
    "aranthor_day": aranthor_day, "aranthor_night": aranthor_night, "aranthor_town": aranthor_town, "house_quiet": house_quiet, "cave": cave,
    "frosthaven_day": frosthaven_day, "zephyrcliff_day": zephyrcliff_day, "drakonia_day": drakonia_day, "xanthe_day": xanthe_day,
    "emberwood_day": emberwood_day, "mirefen_day": mirefen_day, "sunreach_day": sunreach_day,
}
