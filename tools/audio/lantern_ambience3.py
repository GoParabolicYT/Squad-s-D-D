"""Lantern's ambience, part three: more beds for days and nights in the country, villages, houses and rain, and the
'spot' one-shots that the game scatters on top of the beds (an owl, a far wolf, a dog, a creak, a drip, thunder).

Beds follow lantern_ambience.py's rules (everything circular, so each loop repeats with no seam) and run 64-96 s,
mostly at lengths other than 64 s so stacked beds don't line up. Spots are mono and start and end in silence.
"""
from __future__ import annotations

import math

import numpy as np

import lantern_ambience as amb
import lantern_ambience2 as amb2
import lantern_creatures as cr
import lantern_dsp as d
import lantern_sfx as fx
from lantern_dsp import SR, TAU, n_of, tvec

bed = amb.bed
lvl = amb.lvl
scatter = amb.scatter
verb = amb.verb
distance = amb.distance
mix = fx.mix
norm = fx.norm


# ---------------------------------------------------------------------------------------------- helpers

def settle(x: np.ndarray, crest_db: float = 16.0, lp_hz: float = 14000.0) -> np.ndarray:
    """Soft peak control for a bed (see lantern_ambience2.tame), then the top octave rolled off so the bent peaks
    leave no near-Nyquist edge (which would read as true-peak overs). Circular, so the loop stays seamless."""
    return d.spectral(amb2.tame(x, crest_db), lambda f: d.lp(f, lp_hz, 2), loop=True)


def far(x: np.ndarray, lp_hz: float = 2200.0, gain: float = 1.0) -> np.ndarray:
    """Heard across fields: the highs gone, quieter, eased at both ends."""
    return d.fade(d.lowpass(x, lp_hz, 2), 0.002, 0.02) * gain


def cave_tail(x: np.ndarray, rng, rt: float = 3.5, wet: float = 0.6) -> np.ndarray:
    ir = d.make_ir(np.random.default_rng(int(rng.integers(1 << 30))), rt60=rt, predelay=0.035, early=14, early_gain=0.75,
                   hf_damp=0.5, highcut=9000)
    y = d.mono(d.convolve(x, ir))
    return d.pad_to(x, len(y)) + y * wet


def every(L: int, rng, period: float, make, jitter: float = 0.15, gain_rng=(0.7, 1.0), p: float | None = None,
          active=None) -> np.ndarray:
    """A steady caller: one event every `period` seconds (a little uneven), placed circularly at one pan."""
    out = np.zeros((L, 2))
    pan = rng.uniform(-0.9, 0.9) if p is None else p
    seconds = L / SR
    tpos = rng.uniform(0, period)
    while tpos < seconds:
        a = 1.0 if active is None else active[min(L - 1, int(tpos * SR))]
        if a > 0.05:
            d.place(out, d.pan(make(rng) * rng.uniform(*gain_rng) * a, pan), n_of(tpos), 1.0, loop=True)
        tpos += period * rng.uniform(1 - jitter, 1 + jitter)
    return out


def trill(L: int, rng, carrier: float, rate: float, sharp: float = 3.0, wobble: float = 0.08) -> np.ndarray:
    """A continuous insect trill, loop-exact."""
    t = tvec(L)
    car = d.loopf(carrier, L)
    rt = d.loopf(rate, L)
    x = np.sin(TAU * car * t) * (0.5 + 0.5 * np.sin(TAU * rt * t)) ** sharp
    x *= 0.6 + 0.4 * d.smooth_noise(L, rng, wobble, loop=True)
    return d.spectral(x, lambda f: d.lp(f, carrier * 1.6, 2) * d.hp(f, carrier * 0.6, 2), loop=True)


# ---------------------------------------------------------------------------------------------- critters

def embers(L: int, rng) -> np.ndarray:
    """A low hearth across the room: a soft breathing roar and small, even ticks and pops (no big spikes)."""
    roar = bed(L, rng, 50, 700, -5, 0.3, 0.4)

    def tick(r):
        k = n_of(r.uniform(0.003, 0.012))
        x = d.band(r.standard_normal(k), 900, 6500, 1) * d.env_exp(k, k / SR / 4)
        return x * r.lognormal(0, 0.35)

    def pop(r):
        return fx.impact(r, 0.1, [r.uniform(900, 1800), r.uniform(2400, 3600)], [1, 0.4], [0.008, 0.005], click=0.1) * r.uniform(0.3, 0.8)
    return lvl(roar, -30) + lvl(scatter(L, rng, 14, tick, 0.4), -38) + lvl(scatter(L, rng, 0.5, pop, 0.4), -41)


def katydid(rng, pulses: int | None = None) -> np.ndarray:
    """'Ka-ty-did': two or three short rasps of broadband buzz, each a run of wing-teeth clicks."""
    parts = []
    gap = rng.uniform(0.11, 0.14)
    for j in range(pulses or int(rng.integers(2, 4))):
        dur = rng.uniform(0.035, 0.05)
        n = n_of(dur)
        t = tvec(n)
        teeth = (0.5 + 0.5 * np.sin(TAU * rng.uniform(330, 420) * t)) ** 4
        x = d.band(rng.standard_normal(n), 5500, 11000, 2) * teeth * np.sin(np.linspace(0, np.pi, n)) ** 0.8
        parts.append((x, 1.0, j * gap))
    return mix(*parts)


def toad_trill(rng) -> np.ndarray:
    """A toad's long, even trill."""
    dur = rng.uniform(3.0, 6.0)
    n = n_of(dur)
    t = tvec(n)
    f = rng.uniform(1500, 1900)
    pulses = (0.5 + 0.5 * np.sin(TAU * rng.uniform(34, 42) * t)) ** 2
    x = (np.sin(TAU * f * t) + 0.3 * np.sin(TAU * 2 * f * t)) * pulses
    return x * d.env_points(n, [(0, 0), (0.25, 1), (dur - 0.4, 0.9), (dur, 0)])


def bullfrog(rng) -> np.ndarray:
    """'Jug-o-rum': a deep, resonant drone-croak, two or three in a row."""
    parts = []
    t0 = 0.0
    for k in range(int(rng.integers(2, 4))):
        dur = rng.uniform(0.45, 0.7)
        n = n_of(dur)
        f0 = rng.uniform(85, 110) * cr.curve(n, dur, [(0, 0.9), (0.2, 1.05), (1, 0.95)], 0)
        src = cr.source(rng, f0, 0.04, 25, 0.2, rng.uniform(18, 26), 0.3, 0.15, 0.2)
        v = cr.articulate(src, [(0, "o"), (dur * 0.3, "u"), (dur, "u")], 0.75, 0.02, 2200, 60, [(240, 1.2, 4)])
        v *= d.env_points(n, [(0, 0), (0.04, 1), (dur * 0.75, 0.85), (dur, 0)])
        parts.append((norm(v), 1.0, t0))
        t0 += dur + rng.uniform(0.25, 0.45)
    return mix(*parts)


def dog_bark(rng, size: float = 1.0, count: int | None = None) -> np.ndarray:
    """A run of barks: a voiced 'wuf' with a hard onset and a falling pitch."""
    parts = []
    t0 = 0.0
    base = rng.uniform(360, 480) / size
    for k in range(count or int(rng.integers(2, 5))):
        dur = rng.uniform(0.12, 0.2)
        n = n_of(dur)
        f0 = base * rng.uniform(0.92, 1.08) * cr.curve(n, dur, [(0, 0.8), (0.15, 1.15), (1, 0.72)], 30)
        src = cr.source(rng, f0, 0.06, 40, 0.25, 0, 0, 0.5)
        voc = cr.articulate(src, [(0, "a"), (dur * 0.5, "o"), (dur, "u")], 1.1 / size ** 0.5, 0.03, 6000, 150)
        voc = cr.harsh(voc, 2.0) * d.env_points(n, [(0, 0), (0.008, 1), (dur * 0.5, 0.7), (dur, 0)])
        parts.append((voc, rng.uniform(0.75, 1.0), t0))
        t0 += dur + rng.uniform(0.2, 0.5)
    return mix(*parts)


def hoot(rng, f: float, dur: float, fall: float = 0.06, quaver: float = 0.0) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    ff = f * (1 + 0.02 * np.sin(np.pi * t / dur) - fall * (t / dur) ** 2)
    tone = d.sine(ff, n) + 0.08 * d.sine(ff * 2, n) + 0.02 * rng.standard_normal(n)
    env = np.sin(np.linspace(0, np.pi, n)) ** 0.7
    if quaver > 0:
        env *= 1 - 0.5 * np.clip((t - dur * 0.3) / (dur * 0.2), 0, 1) * (0.5 + 0.5 * np.sin(TAU * quaver * t))
    return d.lowpass(tone * env, 1300, 2)


def kewick(rng) -> np.ndarray:
    """The tawny owl's other call: a sharp 'ke-WICK'."""
    f = rng.uniform(1300, 1600)
    parts = []
    for dur, pts, g, t0 in [(0.08, [(0, 0.9), (1, 1.0)], 0.6, 0.0), (0.2, [(0, 0.85), (0.3, 1.15), (1, 0.8)], 1.0, 0.13)]:
        n = n_of(dur)
        f0 = f * cr.curve(n, dur, pts, 25)
        src = cr.source(rng, f0, 0.02, 40, 0.0, 0, 0, 0.25)
        v = cr.articulate(src, [(0, "i"), (dur, "e")], 1.6, 0.04, 7000, 500)
        parts.append((cr.harsh(v, 1.3) * d.env_points(n, [(0, 0), (0.01, 1), (dur * 0.6, 0.8), (dur, 0)]), g, t0))
    return mix(*parts)


def eagle_owl(rng) -> np.ndarray:
    """A deep 'hoo-HOO', felt more than heard."""
    f = rng.uniform(260, 300)
    return mix((hoot(rng, f, 0.22, 0.03), 0.6, 0.0), (hoot(rng, f * 1.04, 0.5, 0.08), 1.0, 0.32))


def sparrow(rng) -> np.ndarray:
    parts = []
    for k in range(int(rng.integers(2, 6))):
        dur = rng.uniform(0.05, 0.09)
        f = rng.uniform(3200, 4400)
        n = n_of(dur)
        x = d.chirp(dur, f * 1.15, f * 0.85) * np.sin(np.linspace(0, np.pi, n)) ** 1.3
        x += 0.2 * d.chirp(dur, f * 2.3, f * 1.7) * np.sin(np.linspace(0, np.pi, n)) ** 2
        parts.append((x, rng.uniform(0.6, 1.0), k * rng.uniform(0.14, 0.3)))
    return mix(*parts)


def blackbird(rng) -> np.ndarray:
    """A fluty phrase that slides between notes, ending in a soft twitter."""
    parts = []
    t0 = 0.0
    for k in range(int(rng.integers(4, 8))):
        dur = rng.uniform(0.07, 0.18)
        n = n_of(dur)
        f0 = rng.uniform(1500, 2900)
        f = f0 * cr.curve(n, dur, [(0, rng.uniform(0.85, 1.1)), (0.5, 1.0), (1, rng.uniform(0.85, 1.15))], 40)
        ph = TAU * d.phase_cycles(f)
        x = (np.sin(ph) + 0.12 * np.sin(2 * ph)) * np.sin(np.linspace(0, np.pi, n)) ** 1.2
        parts.append((x, rng.uniform(0.6, 1.0), t0))
        t0 += dur + rng.uniform(0.02, 0.08)
    for k in range(int(rng.integers(3, 7))):
        dur = rng.uniform(0.02, 0.04)
        f = rng.uniform(5000, 7000)
        parts.append((d.chirp(dur, f, f * rng.uniform(0.7, 1.3)) * np.sin(np.linspace(0, np.pi, n_of(dur))), 0.35, t0))
        t0 += dur + 0.02
    return mix(*parts)


def cuckoo(rng) -> np.ndarray:
    parts = []
    f = rng.uniform(640, 720)
    t0 = 0.0
    for k in range(int(rng.integers(2, 4))):
        for ff, dur, g, gap in ((f, 0.2, 1.0, 0.08), (f * 0.8, 0.3, 0.85, 0.0)):
            n = n_of(dur)
            tone = d.sine(ff * (1 - 0.02 * np.linspace(0, 1, n)), n) + 0.1 * d.sine(ff * 2, n)
            tone *= np.sin(np.linspace(0, np.pi, n)) ** 0.9
            parts.append((d.lowpass(tone, 2000, 2), g, t0))
            t0 += dur + gap
        t0 += rng.uniform(0.5, 0.7)
    return mix(*parts)


def smith_strikes(rng) -> np.ndarray:
    """A smith at the anvil: a run of ringing strikes with the odd light tap between them."""
    parts = []
    t0 = 0.0
    f = rng.uniform(1800, 2300)
    for k in range(int(rng.integers(3, 7))):
        parts.append((fx.impact(rng, 0.7, [f, f * 2.6, f * 4.1], [1, 0.6, 0.3], [0.22, 0.1, 0.05], click=0.4), 1.0, t0))
        if rng.uniform() < 0.5:
            parts.append((fx.impact(rng, 0.4, [f * 1.03, f * 2.7], [1, 0.4], [0.12, 0.06], click=0.3), 0.35, t0 + 0.28))
        t0 += rng.uniform(0.55, 0.75)
    return mix(*parts)


def cart(rng) -> np.ndarray:
    dur = rng.uniform(3.5, 5.5)
    n = n_of(dur)
    shape = np.sin(np.linspace(0, np.pi, n)) ** 2
    rumble = d.band(rng.standard_normal(n), 60, 500, 2) * shape
    clacks = fx.crackle(rng, dur, 30, 400, 3000, env=shape, grain_tau=0.004)
    squeak = fx.stick_slip(rng, dur, rng.uniform(3, 5), [(900, 1.0), (1700, 0.5)], q=10, jitter=0.3) * shape
    hooves = np.zeros(n)
    tp = rng.uniform(0, 0.3)
    while tp < dur - 0.2:
        for j in range(2):
            d.place(hooves, fx.impact(rng, 0.1, [600, 1300, 2400], [1, 0.5, 0.3], [0.02, 0.012, 0.008], click=0.5) * shape[min(n - 1, n_of(tp))],
                    n_of(tp + j * 0.1))
        tp += rng.uniform(0.5, 0.6)
    return norm(rumble) + 0.4 * norm(clacks) + 0.12 * norm(squeak) + 0.35 * norm(hooves)


def door_far(rng) -> np.ndarray:
    creak = fx._hinge_creak(rng, rng.uniform(0.6, 1.1), 25, 70, ((520, 1.0), (1150, 0.6), (2100, 0.3)))
    latch = fx._latch(rng, 0.8)
    thud = fx.thump(rng, 0.3, 90, 55, 0.06, 500, 0.8)
    return mix((norm(creak), 0.6, 0.0), (thud, 0.9, len(creak) / SR + 0.15), (latch, 0.5, len(creak) / SR + 0.17))


def timber_creak(rng, dur: float | None = None, low: bool = False) -> np.ndarray:
    dur = dur or rng.uniform(0.6, 1.4)
    n = n_of(dur)
    rate = np.linspace(rng.uniform(14, 22), rng.uniform(25, 40), n) if not low else np.linspace(rng.uniform(8, 12), rng.uniform(12, 18), n)
    res = [(rng.uniform(250, 340), 1.0), (rng.uniform(620, 760), 0.6), (rng.uniform(1300, 1600), 0.3)] if not low else \
        [(rng.uniform(130, 180), 1.0), (rng.uniform(360, 440), 0.5), (rng.uniform(800, 950), 0.2)]
    x = d.lowpass(fx.stick_slip(rng, dur, rate, res, q=7, jitter=0.3), 2600, 2)
    return cr.harsh(x, 1.8) * np.sin(np.linspace(0, np.pi, n)) ** 1.4  # the slips rounded off: wood, not clicks


# ===================================================================================================== beds

def field_night(rng, seconds=76.0):
    """Open fields at night: katydids answering each other, a fine ground-cricket trill, toads and peepers far off,
    a soft wind."""
    L = n_of(seconds)
    air = bed(L, rng, 60, 900, -5, 0.07, 0.5)
    g = amb.gusts(L, rng, 0.05, 0.3, 1.5)
    grass = bed(L, rng, 1800, 7000, -2, 0, 0) * (g ** 1.5)[:, None]
    kd = np.zeros((L, 2))
    for c in range(4):  # pairs answering: each caller steady, its partner half a period later
        period = rng.uniform(0.95, 1.3)
        far_ = rng.uniform(0.1, 0.7)
        gate = amb2._gate(L, rng, 0.04, -0.6, 1.5)
        kd += every(L, rng, period, lambda r, f=far_: distance(katydid(r), f), 0.04, (0.7, 1.0), active=gate)
    ground = trill(L, rng, rng.uniform(6200, 6800), rng.uniform(26, 32), 2.5)
    ground = np.stack([ground, np.roll(ground, n_of(0.37))], 1)
    toads = scatter(L, rng, 0.07, lambda r: distance(toad_trill(r), r.uniform(0.6, 0.85)), 0.8)
    peepers = scatter(L, rng, 0.5, lambda r: distance(amb.frog(r, "peeper"), r.uniform(0.7, 0.9)), 0.9)
    return lvl(air, -31) + lvl(grass, -41) + lvl(verb(kd, rng, 0.8, 0.25, L), -32) + lvl(ground, -45) \
        + lvl(verb(toads + peepers, rng, 1.8, 0.5, L), -38)


def forest_night_2(rng, seconds=88.0):
    """Deep woods at night: tree crickets, two kinds of owl call, leaves stirring, and wolves very far away."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.05, 0.25, 1.6)
    air = bed(L, rng, 70, 1000, -5, 0.05, 0.4)
    leaves = bed(L, rng, 1500, 6500, -2.5, 0, 0) * g[:, None]
    crick = np.zeros((L, 2))
    for c in range(4):
        carrier = rng.uniform(3300, 4100)
        f_ = rng.uniform(0.3, 0.8)
        crick += every(L, rng, rng.uniform(0.9, 1.4), lambda r, cc=carrier, ff=f_: distance(amb.cricket(r, cc, int(r.integers(2, 4))), ff),
                       0.03, (0.7, 1.0), active=amb2._gate(L, rng, 0.04, -0.5, 1.5))
    owls = scatter(L, rng, 0.022, lambda r: distance(amb2.tawny(r), r.uniform(0.45, 0.75)), 0.8)
    owls += scatter(L, rng, 0.02, lambda r: distance(kewick(r), r.uniform(0.4, 0.75)) * 0.7, 0.8)

    def wolves(r):
        x = cr._howl_voice(r, r.uniform(3.0, 4.2), r.uniform(330, 400), r.uniform(520, 640))
        if r.uniform() < 0.5:
            x = mix((x, 1.0, 0), (cr._howl_voice(r, r.uniform(2.6, 3.4), r.uniform(420, 480), r.uniform(620, 700)), 0.7, r.uniform(0.8, 1.6)))
        return far(x, 1300, 0.6)
    howls = scatter(L, rng, 1 / 48.0, wolves, 0.7)
    twigs = scatter(L, rng, 0.04, lambda r: distance(fx.impact(r, 0.1, [1800, 3300], [1, 0.5], [0.01, 0.005], click=0.8), r.uniform(0.4, 0.8)), 0.8)
    return lvl(air, -30) + lvl(leaves, -40) + lvl(verb(crick, rng, 1.2, 0.35, L), -33) + lvl(verb(owls, rng, 2.6, 0.5, L), -34) \
        + lvl(verb(howls, rng, 3.8, 0.9, L, predelay=0.05), -40) + lvl(twigs, -45)


def village_day(rng, seconds=80.0):
    """A village by day: murmur in the lane, sparrows and hens, a cart going by, a dog somewhere, the smithy far off."""
    L = n_of(seconds)
    crowd = amb.babble(L, rng, 8, (100, 230), 2400)
    crowd = d.spectral(crowd, lambda f: d.lp(f, 1900, 2) * d.hp(f, 130, 2), loop=True)
    crowd *= (0.55 + 0.45 * amb2._gate(L, rng, 0.06, -0.3, 0.8))[:, None]
    air = bed(L, rng, 100, 3000, -4, 0.08, 0.3)
    birds = scatter(L, rng, 0.35, lambda r: distance(sparrow(r), r.uniform(0.2, 0.6)), 0.9)
    birds += scatter(L, rng, 0.08, lambda r: distance(amb.bird_warble(r), r.uniform(0.4, 0.8)), 0.9)
    hens = scatter(L, rng, 0.07, lambda r: distance(amb2.hen(r), r.uniform(0.3, 0.6)), 0.8)
    dogs = scatter(L, rng, 0.022, lambda r: far(dog_bark(r, r.uniform(0.8, 1.3)), 2200, 0.7), 0.8)
    smith = scatter(L, rng, 0.03, lambda r: far(smith_strikes(r), 3500, 0.5), 0.5)
    carts = scatter(L, rng, 0.02, lambda r: distance(cart(r), r.uniform(0.4, 0.7)), 0.8)
    return lvl(verb(crowd, rng, 0.8, 0.25, L), -33) + lvl(air, -36) + lvl(verb(birds, rng, 0.9, 0.25, L), -32) \
        + lvl(verb(hens, rng, 0.7, 0.2, L), -39) + lvl(verb(dogs, rng, 1.6, 0.45, L), -39) + lvl(verb(smith, rng, 1.6, 0.4, L), -40) \
        + lvl(verb(carts, rng, 1.0, 0.3, L), -37)


def village_night(rng, seconds=70.0):
    """A village asleep: a dog far off, a few crickets, a door shutting somewhere, light wind, the odd owl."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.06, 0.3, 1.5)
    wind_ = bed(L, rng, 60, 1100, -5, 0, 0) * (0.4 + 0.6 * g)[:, None]
    leaves = bed(L, rng, 1800, 6000, -2, 0, 0) * (g ** 1.8)[:, None]
    crick = np.zeros((L, 2))
    for c in range(3):
        carrier = rng.uniform(4300, 5000)
        f_ = rng.uniform(0.3, 0.7)
        crick += every(L, rng, rng.uniform(0.55, 0.85), lambda r, cc=carrier, ff=f_: distance(amb.cricket(r, cc, 3), ff), 0.03,
                       active=amb2._gate(L, rng, 0.05, -0.4, 1.5))
    dogs = scatter(L, rng, 1 / 22.0, lambda r: far(dog_bark(r, r.uniform(0.9, 1.3)), 1600, 0.6), 0.8)
    doors = scatter(L, rng, 1 / 30.0, lambda r: far(door_far(r), 1800, 0.6), 0.8)
    owls = scatter(L, rng, 1 / 34.0, lambda r: distance(amb2.tawny(r), 0.7), 0.7)
    return lvl(wind_, -31) + lvl(leaves, -42) + lvl(verb(crick, rng, 0.8, 0.3, L), -35) + lvl(verb(dogs, rng, 2.0, 0.5, L), -38) \
        + lvl(verb(doors, rng, 1.5, 0.4, L), -42) + lvl(verb(owls, rng, 2.4, 0.5, L), -39)


def house_night(rng, seconds=74.0):
    """Indoors at night: embers in the hearth, the house's timbers settling, the wind working at the shutters outside."""
    L = n_of(seconds)
    hearth = d.lowpass(embers(L, rng), 4000, 2, loop=True)  # across the room: its ticks lose their edge
    room = bed(L, rng, 35, 380, -5, 0.05, 0.25)
    w = amb.wind(L, rng, 50, 700, (260, 700), 10.0, 0.5, 0.05)
    w = d.spectral(w, lambda f: d.lp(f, 900, 2), loop=True)
    creaks = scatter(L, rng, 0.05, lambda r: timber_creak(r, low=r.uniform() < 0.5) * r.uniform(0.4, 1.0), 0.7)

    def shutter(r):
        parts = [(fx.impact(r, 0.2, [r.uniform(180, 260), r.uniform(500, 700)], [1, 0.5], [0.04, 0.03], click=0.3, click_lo=400, click_hi=3000), 1.0, 0.0)]
        if r.uniform() < 0.6:
            parts.append((fx.impact(r, 0.2, [r.uniform(180, 260), r.uniform(500, 700)], [1, 0.5], [0.04, 0.03], click=0.3, click_lo=400,
                                    click_hi=3000), 0.6, r.uniform(0.15, 0.3)))
        return mix(*parts)
    shutters = scatter(L, rng, 0.02, shutter, 0.6)
    return settle(lvl(hearth, -31) + lvl(room, -38) + lvl(w, -31) + lvl(verb(creaks, rng, 0.6, 0.3, L), -39)
                     + lvl(verb(shutters, rng, 0.6, 0.3, L), -42), 16.0, 9000.0)  # indoors: nothing above 9 kHz


def rain_heavy(rng, seconds=84.0):
    """A downpour: a dense hiss, heavy drops and splashes, water running in the gutters, a low roar under it all."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.07, 0.6, 1.2)
    hiss = bed(L, rng, 400, 12000, -1.5, 0, 0) * (0.75 + 0.25 * g)[:, None]
    drops = scatter(L, rng, 2400, lambda r: amb.droplet(r, 1500, 8000, 0.003), 0.95)
    splash = scatter(L, rng, 16, lambda r: amb.plink(r, r.uniform(900, 2600)) * r.uniform(0.2, 0.7), 0.9)

    def bubble(r):
        f = math.exp(r.uniform(math.log(300), math.log(1400)))
        dur = r.uniform(0.02, 0.06)
        return d.fade(d.chirp(dur, f, f * r.uniform(1.2, 1.8)) * d.env_exp(n_of(dur), dur / 3, 0.002), 0, dur * 0.4) * r.uniform(0.2, 1.0)
    gutter = scatter(L, rng, 140, bubble, 0.6)
    low = bed(L, rng, 50, 500, -4, 0.06, 0.3)
    return lvl(hiss, -21) + lvl(drops, -25) + lvl(splash, -30) + lvl(verb(gutter, rng, 0.5, 0.2, L), -32) + lvl(low, -29)


def rain_roof(rng, seconds=78.0):
    """Rain on the roof, heard from inside: a muffled hiss, the patter on the shingles, the eaves dripping outside,
    and a drip into a pail in the corner."""
    L = n_of(seconds)
    hiss = bed(L, rng, 150, 2600, -3, 0.05, 0.2)

    def tap(r):
        return fx.impact(r, 0.05, [r.uniform(280, 900), r.uniform(1100, 2000)], [1, 0.35], [0.007, 0.004], click=0.15, click_lo=300,
                         click_hi=2500) * r.uniform(0.15, 1.0)
    patter = scatter(L, rng, 300, tap, 0.9)
    patter = d.spectral(patter, lambda f: d.lp(f, 2400, 2), loop=True)
    eaves = np.zeros((L, 2))
    for k in range(3):
        f = rng.uniform(800, 1400)
        eaves += every(L, rng, rng.uniform(0.45, 1.2), lambda r, ff=f: amb2.muffle(amb.plink(r, ff * r.uniform(0.95, 1.05)), 1800), 0.2)
    pail = every(L, rng, rng.uniform(3.2, 4.4), lambda r: d.bell(r.uniform(2300, 2600), 0.8, r, kind="glock", decay=0.25) * 0.6, 0.12,
                 p=rng.uniform(-0.5, 0.5))
    room = bed(L, rng, 35, 300, -5, 0.05, 0.25)
    return lvl(hiss, -28) + lvl(patter, -28) + lvl(verb(eaves, rng, 0.7, 0.3, L), -36) + lvl(verb(pail, rng, 0.6, 0.35, L), -41) \
        + lvl(room, -37)


AMBIENCES = {
    "field_night": field_night, "forest_night_2": forest_night_2, "village_day": village_day, "village_night": village_night,
    "house_night": house_night, "rain_heavy": rain_heavy, "rain_roof": rain_roof,
}


# ===================================================================================================== spots

def spot_owl(rng, v):
    kind = v % 4
    if kind == 0:
        x = amb2.tawny(rng)
    elif kind == 1:
        x = mix((kewick(rng), 1.0, 0.0), (kewick(rng), 0.8, rng.uniform(1.4, 2.2)))
    elif kind == 2:
        x = mix((eagle_owl(rng), 1.0, 0.0), (eagle_owl(rng), 0.85, rng.uniform(2.2, 3.0)))
    else:
        x = amb.owl(rng)
    return fx._finish(cr.outdoors(distance(x, rng.uniform(0.3, 0.5)), rng, 2.6, 0.45), 0.4)


def spot_wolf_far(rng, v):
    if v % 4 == 3:  # a pack, scattered
        parts = [(cr._howl_voice(rng, rng.uniform(2.2, 3.2), lo, lo * rng.uniform(1.35, 1.6)), rng.uniform(0.6, 1.0), k * rng.uniform(0.5, 0.9))
                 for k, lo in enumerate(rng.uniform(330, 520, 3))]
        x = mix(*parts)
    else:
        x = cr._howl_voice(rng, rng.uniform(3.2, 4.4), rng.uniform(340, 420), rng.uniform(540, 680))
        if v % 4 == 2:
            x = mix((x, 1.0, 0), (cr._howl_voice(rng, rng.uniform(3.0, 3.6), rng.uniform(430, 480), rng.uniform(640, 720)), 0.7, rng.uniform(0.9, 1.5)))
    return fx._finish(cr.outdoors(far(x, 1500), rng, 3.8, 0.8), 0.8)


def spot_bird_call(rng, v):
    x = [blackbird, cuckoo, amb.dove, lambda r: mix((amb.bird_trill(r), 1.0, 0), (amb.bird_warble(r), 0.8, 1.0))][v % 4](rng)
    return fx._finish(cr.outdoors(distance(x, rng.uniform(0.2, 0.45)), rng, 1.4, 0.3), 0.3)


def spot_frog(rng, v):
    # the ratchet croak is impulses through formants: low-passed here so its pulses do not read as clicks
    x = [lambda r: amb.frog(r, "deep"), lambda r: d.lowpass(amb.frog(r, "ratchet"), 2800, 2), bullfrog, toad_trill][v % 4](rng)
    return fx._finish(cr.outdoors(distance(x, rng.uniform(0.2, 0.45)), rng, 1.2, 0.25), 0.3)


def spot_dog_bark_far(rng, v):
    x = dog_bark(rng, [1.0, 0.8, 1.3][v % 3])
    return fx._finish(cr.outdoors(far(x, rng.uniform(1600, 2400)), rng, 2.2, 0.55), 0.5)


def spot_wood_creak(rng, v):
    kind = v % 4
    if kind == 0:
        x = timber_creak(rng)
    elif kind == 1:
        x = norm(fx._hinge_creak(rng, rng.uniform(0.8, 1.4), 18, 55, ((480, 1.0), (1050, 0.6), (2000, 0.3))))
    elif kind == 2:
        x = timber_creak(rng, rng.uniform(1.2, 2.0), low=True)
    else:
        x = mix((timber_creak(rng, rng.uniform(0.3, 0.5)), 1.0, 0.0), (timber_creak(rng, rng.uniform(0.4, 0.7)), 0.8, rng.uniform(0.6, 1.0)))
    return fx._finish(fx.room(x, rng, 0.5, 0.15), 0.15)


def spot_drip_echo(rng, v):
    f = rng.uniform(700, 1500)
    parts = [(amb.plink(rng, f * rng.uniform(0.97, 1.03)), rng.uniform(0.6, 1.0), k * rng.uniform(0.7, 1.4)) for k in range(1 + v % 3)]
    return fx._finish(cave_tail(mix(*parts), rng, rng.uniform(3.0, 4.2), 0.7), 0.8)


def spot_thunder_far(rng, v):
    x = amb.thunder_roll(rng, rng.uniform(6.0, 9.0), False)
    x = d.lowpass(x, rng.uniform(500, 750), 2)
    return fx._finish(cr.outdoors(x, rng, 3.5, 0.6), 1.2, hp_hz=25)


def spot_log_shift(rng, v):
    """A log settling in the hearth: it rolls and knocks against the others, scrapes, and a shower of sparks flares up."""
    knock = fx.impact(rng, 0.5, [rng.uniform(110, 160), rng.uniform(300, 420), rng.uniform(700, 900)], [1, 0.6, 0.3], [0.07, 0.05, 0.03],
                      click=0.4, click_lo=300, click_hi=4000)
    knock2 = fx.impact(rng, 0.4, [rng.uniform(140, 190), rng.uniform(380, 480)], [1, 0.5], [0.05, 0.035], click=0.3, click_lo=300, click_hi=3500)
    sd = rng.uniform(0.25, 0.45)
    scrape = d.lowpass(fx.stick_slip(rng, sd, rng.uniform(30, 50), [(260, 1.0), (620, 0.5), (1300, 0.25)], q=5, jitter=0.4), 2500, 2)
    scrape = norm(scrape) * np.sin(np.linspace(0, np.pi, n_of(sd))) ** 1.2
    fd = rng.uniform(1.4, 2.0)
    m = n_of(fd)
    sparks = cr.crk(rng, fd, 90, 1500, 9000, env=d.env_points(m, [(0, 0), (0.05, 1), (fd, 0)]), grain_tau=0.0012)
    flare = d.band(rng.standard_normal(m), 150, 2500, 2) * d.env_points(m, [(0, 0), (0.25, 1), (fd, 0)])
    x = mix((knock, 1.0, 0.0), (scrape, 0.35, 0.05), (knock2, 0.6, 0.05 + sd), (norm(sparks), 0.35, 0.12), (norm(flare), 0.25, 0.1))
    return fx._finish(fx.room(x, rng, 0.5, 0.15), 0.4)


def spot_chair_creak(rng, v):
    """A wooden chair taking someone's weight: a creak of the joints, sometimes a second one as they settle."""
    def creak(dur):
        n = n_of(dur)
        rate = np.linspace(rng.uniform(25, 40), rng.uniform(45, 70), n)
        res = [(rng.uniform(380, 520), 1.0), (rng.uniform(900, 1150), 0.6), (rng.uniform(1800, 2300), 0.3)]
        x = d.lowpass(fx.stick_slip(rng, dur, rate, res, q=9, jitter=0.25), 4000, 2)
        return cr.harsh(x, 1.6) * np.sin(np.linspace(0, np.pi, n)) ** 1.2
    parts = [(creak(rng.uniform(0.3, 0.55)), 1.0, 0.0)]
    if v % 3 != 0:
        parts.append((creak(rng.uniform(0.2, 0.4)), 0.6, rng.uniform(0.5, 0.8)))
    if v % 3 == 2:
        parts.append((fx.impact(rng, 0.2, [rng.uniform(180, 240), rng.uniform(450, 600)], [1, 0.5], [0.04, 0.03], click=0.2, click_lo=300,
                                click_hi=3000), 0.5, rng.uniform(0.05, 0.15)))
    return fx._finish(fx.room(mix(*parts), rng, 0.45, 0.15), 0.15)


def spot_mug_set(rng, v):
    """A mug set down softly on a wooden table: the table's low knock, the mug's short ring (clay, pewter or wood)."""
    table = fx.impact(rng, 0.25, [rng.uniform(170, 230), rng.uniform(420, 520), rng.uniform(900, 1100)], [1, 0.5, 0.25], [0.035, 0.025, 0.015],
                      click=0.15, click_lo=400, click_hi=4000)
    kind = v % 3
    if kind == 0:  # glazed clay
        f = rng.uniform(950, 1250)
        mug = fx.impact(rng, 0.4, [f, f * 2.35, f * 3.9], [1, 0.45, 0.2], [0.06, 0.035, 0.02], click=0.1)
    elif kind == 1:  # pewter
        f = rng.uniform(1400, 1800)
        mug = fx.impact(rng, 0.7, [f, f * 2.2, f * 3.7], [1, 0.5, 0.25], [0.18, 0.1, 0.05], click=0.1)
    else:  # a wooden tankard: almost all table
        f = rng.uniform(500, 700)
        mug = fx.impact(rng, 0.2, [f, f * 2.6], [1, 0.4], [0.025, 0.015], click=0.1)
    slosh = d.band(rng.standard_normal(n_of(0.25)), 300, 2500, 2) * d.env_points(n_of(0.25), [(0, 0), (0.04, 1), (0.25, 0)])
    x = mix((table, 1.0, 0.0), (mug, 0.35, 0.002), (norm(slosh), 0.06, 0.02))
    return fx._finish(fx.room(x, rng, 0.4, 0.12), 0.2) * 0.8


# ================================================================================================ P1 beds

def rat(rng) -> np.ndarray:
    """A rat: a few thin squeaks and the patter of claws on stone."""
    parts = []
    t0 = 0.0
    for k in range(int(rng.integers(1, 4))):
        dur = rng.uniform(0.04, 0.09)
        n = n_of(dur)
        f = rng.uniform(3000, 5200) * cr.curve(n, dur, [(0, 0.9), (0.4, 1.1), (1, 0.85)], 60)
        x = d.fm(n, f, 2.0, 0.6) * np.sin(np.linspace(0, np.pi, n)) ** 1.5
        parts.append((x, rng.uniform(0.5, 1.0), t0))
        t0 += dur + rng.uniform(0.04, 0.12)
    for k in range(int(rng.integers(6, 16))):
        parts.append((fx.impact(rng, 0.02, [rng.uniform(2500, 5000)], [1], [0.002], click=0.6) * rng.uniform(0.1, 0.35), 1.0,
                      t0 + k * rng.uniform(0.03, 0.06)))
    return mix(*parts)


def chains(rng) -> np.ndarray:
    parts = []
    for k in range(int(rng.integers(4, 10))):
        f = rng.uniform(1500, 3200)
        parts.append((fx.impact(rng, 0.3, [f, f * 1.9, f * 3.1], [1, 0.5, 0.3], [0.08, 0.05, 0.03], click=0.4), rng.uniform(0.3, 1.0),
                      k * rng.uniform(0.04, 0.12)))
    return mix(*parts)


def pebbles(rng) -> np.ndarray:
    parts = []
    t0 = 0.0
    for k in range(int(rng.integers(3, 9))):
        parts.append((fx._piece_hit(rng, "stone", rng.uniform(0.2, 0.9), board=False), rng.uniform(0.4, 1.0), t0))
        t0 += rng.uniform(0.05, 0.25)
    return mix(*parts)


def lark(rng) -> np.ndarray:
    """A skylark: a long, rapid, never-repeating warble high up."""
    dur = rng.uniform(3.0, 6.0)
    parts = []
    t0 = 0.0
    while t0 < dur:
        nd = rng.uniform(0.025, 0.08)
        f0 = rng.uniform(2800, 6000)
        n = n_of(nd)
        x = d.chirp(nd, f0, f0 * rng.uniform(0.75, 1.35)) * np.sin(np.linspace(0, np.pi, n)) ** 1.3
        if rng.uniform() < 0.3:  # a buzzy trill note
            x *= 0.6 + 0.4 * np.sin(2 * np.pi * rng.uniform(60, 120) * tvec(n))
        parts.append((x, rng.uniform(0.4, 1.0), t0))
        t0 += nd + rng.uniform(0.005, 0.04)
    return mix(*parts)


def grasshopper(rng) -> np.ndarray:
    """Stridulation: a run of rasping pulses."""
    parts = []
    for k in range(int(rng.integers(4, 12))):
        dur = rng.uniform(0.06, 0.12)
        n = n_of(dur)
        teeth = (0.5 + 0.5 * np.sin(2 * np.pi * rng.uniform(180, 260) * tvec(n))) ** 3
        x = d.band(rng.standard_normal(n), 6000, 13000, 2) * teeth * np.sin(np.linspace(0, np.pi, n))
        parts.append((x, 1.0, k * rng.uniform(0.14, 0.2)))
    return mix(*parts)


def chaffinch(rng) -> np.ndarray:
    """A descending run of chips ending in a flourish."""
    parts = []
    f = rng.uniform(4500, 5500)
    t0 = 0.0
    for k in range(int(rng.integers(8, 14))):
        nd = 0.035
        parts.append((d.chirp(nd, f, f * 0.85) * np.sin(np.linspace(0, np.pi, n_of(nd))) ** 1.5, 1.0, t0))
        t0 += 0.06 - 0.002 * k
        f *= 0.975
    nd = 0.22
    parts.append((d.chirp(nd, f * 1.2, f * 0.6) * np.sin(np.linspace(0, np.pi, n_of(nd))), 0.9, t0 + 0.02))
    return mix(*parts)


def crow_caw(rng, count: int | None = None) -> np.ndarray:
    parts = []
    t0 = 0.0
    for k in range(count or int(rng.integers(2, 5))):
        dur = rng.uniform(0.22, 0.35)
        n = n_of(dur)
        f0 = rng.uniform(520, 720) * cr.curve(n, dur, [(0, 0.9), (0.2, 1.05), (1, 0.85)], 20)
        src = cr.source(rng, f0, 0.06, 50, 0.35, rng.uniform(40, 70), 0.5, 0.4)
        v = cr.articulate(src, [(0, "a"), (dur * 0.6, "a"), (dur, "o")], 1.35, 0.03, 7000, 300, [(1600, 0.6, 5)])
        v = cr.harsh(v, 2.2) * d.env_points(n, [(0, 0), (0.02, 1), (dur * 0.7, 0.8), (dur, 0)])
        parts.append((v, rng.uniform(0.75, 1.0), t0))
        t0 += dur + rng.uniform(0.15, 0.35)
    return mix(*parts)


def bard_line(L: int, rng, start: float, bpm: float = 96.0) -> np.ndarray:
    """A bard in the corner: the menu theme picked slowly on a lute, with a strummed chord on each bar, placed circularly."""
    import lantern_instruments as ins
    import lantern_music as mu
    out = np.zeros(L)
    beat = 60.0 / bpm
    for b, length, m in ins.parse_line(mu.THEME_A):
        if m is None:
            continue
        x = ins.lute(d.midi_hz(m), length * beat, 0.7, rng)
        d.place(out, x, n_of(start + b * beat + rng.normal(0, 0.012)), 1.0, loop=True)
    for b, beats, sym in ins.parse_prog(mu.CHORDS_A, 4):
        root, ivs = ins.chord(sym)
        tri = [d.midi_hz(55 + ((root + iv - 55) % 12)) for iv in ivs]
        d.place(out, ins.guitar_strum(tri, beats * beat, 0.35, rng), n_of(start + b * beat), 1.0, loop=True)
        d.place(out, ins.lute(d.midi_hz(43 + ((ins.chord_bass(sym) - 43) % 12)), beats * beat, 0.5, rng), n_of(start + b * beat), 1.0, loop=True)
    return out


def dungeon_deep(rng, seconds=92.0):
    """Far below: distant drips in a huge dark, a low moan of air, chains stirring, rats in the walls, a far iron boom."""
    L = n_of(seconds)
    rumble = bed(L, rng, 22, 140, -6, 0.04, 0.5)
    moan = amb.wind(L, rng, 50, 420, (150, 360), 13.0, 0.6, 0.035)
    drips = np.zeros((L, 2))
    for k in range(4):
        f = rng.uniform(500, 1200)
        drips += every(L, rng, rng.uniform(3.0, 8.0), lambda r, ff=f: distance(amb.plink(r, ff * r.uniform(0.97, 1.03)), r.uniform(0.3, 0.7)), 0.2)
    chain = scatter(L, rng, 0.03, lambda r: distance(chains(r), r.uniform(0.5, 0.8)), 0.8)
    rats = scatter(L, rng, 0.05, lambda r: distance(rat(r), r.uniform(0.3, 0.7)), 0.9)
    boom = scatter(L, rng, 0.012, lambda r: distance(fx.thump(r, 2.0, 60, 35, 0.5, 200, 0.8), 0.6), 0.5)
    return settle(lvl(rumble, -31) + lvl(moan, -31) + lvl(verb(drips, rng, 4.0, 0.7, L, predelay=0.04), -33)
                  + lvl(verb(chain + boom, rng, 3.5, 0.6, L), -39) + lvl(verb(rats, rng, 1.5, 0.3, L), -41), 18.0)


def cave_deep(rng, seconds=86.0):
    """A great cavern: a low rumble, slow air, drips falling a long way, a pebble slide now and then."""
    L = n_of(seconds)
    rumble = bed(L, rng, 18, 110, -6, 0.03, 0.5)
    air = bed(L, rng, 80, 900, -4, 0.04, 0.4)
    drips = np.zeros((L, 2))
    for k in range(5):
        f = rng.uniform(450, 1100)
        drips += every(L, rng, rng.uniform(4.0, 11.0), lambda r, ff=f: distance(amb.plink(r, ff * r.uniform(0.97, 1.03)), r.uniform(0.4, 0.8)), 0.2)
    slides = scatter(L, rng, 0.02, lambda r: distance(pebbles(r), r.uniform(0.4, 0.7)), 0.8)
    return settle(lvl(rumble, -29) + lvl(air, -38) + lvl(verb(drips, rng, 5.5, 0.9, L, predelay=0.06), -33)
                  + lvl(verb(slides, rng, 5.0, 0.8, L, predelay=0.05), -41), 18.0)


def forest_day_2(rng, seconds=82.0):
    """A different wood by day: blackbirds, chaffinches, a cuckoo far off, a woodpecker drumming, the canopy moving."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.05, 0.3)
    canopy = bed(L, rng, 400, 7000, -2.5, 0, 0) * g[:, None]
    low = bed(L, rng, 60, 400, -5, 0.05, 0.4)
    birds = scatter(L, rng, 0.09, lambda r: distance(blackbird(r), r.uniform(0.2, 0.6)), 0.9)
    birds += scatter(L, rng, 0.08, lambda r: distance(chaffinch(r), r.uniform(0.3, 0.7)), 0.9)
    birds += scatter(L, rng, 0.02, lambda r: distance(cuckoo(r), 0.75), 0.7)
    birds += scatter(L, rng, 0.04, lambda r: distance(amb.woodpecker(r), r.uniform(0.5, 0.8)), 0.8)
    return lvl(canopy, -29) + lvl(low, -33) + lvl(verb(birds, rng, 1.6, 0.35, L), -28)


def field_day(rng, seconds=78.0):
    """Open fields by day: wind in the grass, grasshoppers, a bee going past, larks singing high overhead."""
    L = n_of(seconds)
    wind_, g = amb2._grass_wind(L, rng)
    hoppers = scatter(L, rng, 0.25, lambda r: distance(grasshopper(r), r.uniform(0.2, 0.6)), 0.9)
    larks = scatter(L, rng, 0.07, lambda r: distance(lark(r), r.uniform(0.4, 0.7)), 0.6)

    def bee(r):
        dur = r.uniform(1.5, 2.5)
        n = n_of(dur)
        f = r.uniform(190, 240) * (1 + 0.03 * np.linspace(1, -1, n))
        b = d.lowpass(d.saw(f) * (0.7 + 0.3 * np.sin(2 * np.pi * 13 * tvec(n))), 2500)
        return b * np.sin(np.linspace(0, np.pi, n)) ** 2 * 0.5
    bees = scatter(L, rng, 0.03, bee, 0.9)
    return wind_ + lvl(hoppers, -36) + lvl(verb(larks, rng, 1.2, 0.3, L), -33) + lvl(bees, -41)


def river_night(rng, seconds=84.0):
    """A river at night: the flow and its babble, frogs along the bank, crickets in the grass."""
    L = n_of(seconds)
    flow = bed(L, rng, 200, 6000, -3, 0.2, 0.25)
    low = bed(L, rng, 40, 300, -5, 0.1, 0.3)

    def bubble(r):
        f = math.exp(r.uniform(math.log(350), math.log(1600)))
        dur = r.uniform(0.02, 0.06)
        return d.fade(d.chirp(dur, f, f * r.uniform(1.2, 1.8)) * d.env_exp(n_of(dur), dur / 3, 0.002), 0, dur * 0.4) * r.uniform(0.2, 1.0)
    babble_ = scatter(L, rng, 160, bubble, 0.9)
    frogs = scatter(L, rng, 0.1, lambda r: distance(amb.frog(r, "deep"), r.uniform(0.2, 0.6)), 0.9)
    frogs += scatter(L, rng, 0.12, lambda r: distance(amb.frog(r, "ratchet"), r.uniform(0.3, 0.7)), 0.9)
    frogs += scatter(L, rng, 0.03, lambda r: distance(bullfrog(r), r.uniform(0.4, 0.7)), 0.8)
    crick = np.zeros((L, 2))
    for c in range(3):
        carrier = rng.uniform(4300, 5000)
        crick += every(L, rng, rng.uniform(0.5, 0.85), lambda r, cc=carrier: distance(amb.cricket(r, cc, 3), 0.5), 0.03,
                       active=amb2._gate(L, rng, 0.05, -0.4, 1.5))
    return settle(lvl(flow, -30) + lvl(low, -33) + lvl(verb(babble_, rng, 0.5, 0.2, L), -32) + lvl(verb(frogs, rng, 1.2, 0.3, L), -34)
                  + lvl(crick, -40), 19.0)


def tavern_bard(rng, seconds=90.0):
    """A full common room: talk, mugs, the hearth, and a bard in the far corner picking the old tune on a lute."""
    L = n_of(seconds)
    crowd = amb.babble(L, rng, 12, (95, 230), 3500)
    crowd = d.spectral(crowd, lambda f: d.lp(f, 3200, 2) * d.hp(f, 110, 2), loop=True)
    mugs = scatter(L, rng, 0.55, amb.clinks, 0.8)
    hearth = embers(L, rng)
    tune_len = 32 * 60 / 96.0  # THEME_A is eight bars of 4/4
    bard = bard_line(L, rng, rng.uniform(2, 6)) + bard_line(L, rng, rng.uniform(2, 6) + tune_len + rng.uniform(8, 14))
    bard = amb2.muffle(bard, 2600)
    bard = d.pan(bard, 0.55)
    return settle(lvl(verb(crowd, rng, 0.9, 0.35, L, early=14, early_gain=0.8), -26) + lvl(verb(mugs, rng, 0.9, 0.3, L), -34)
                  + lvl(hearth, -36) + lvl(verb(bard, rng, 1.0, 0.45, L, early=12, early_gain=0.7), -33), 18.0)


def graveyard_night(rng, seconds=80.0):
    """A churchyard at night: wind keening between the stones, dry leaves, an owl, a gate swinging, a bell far away."""
    L = n_of(seconds)
    w = amb.wind(L, rng, 70, 1300, (500, 1150), 15.0, 0.6, 0.06)
    leaves = scatter(L, rng, 60, lambda r: d.band(r.standard_normal(n_of(0.006)), 1500, 7000, 1) * r.uniform(0.1, 1.0), 0.9,
                     rate_env=amb.gusts(L, rng, 0.08, 0.1, 2.0))
    low = bed(L, rng, 25, 150, -6, 0.04, 0.5)
    owls = scatter(L, rng, 1 / 26.0, lambda r: distance(amb2.tawny(r), r.uniform(0.5, 0.75)), 0.8)
    gate = scatter(L, rng, 1 / 30.0, lambda r: distance(gate_creak(r), r.uniform(0.4, 0.7)), 0.7)
    bell = scatter(L, rng, 1 / 40.0, lambda r: far(d.bell(r.uniform(170, 200), 7.0, r, kind="church", decay=2.5), 1500, 0.8), 0.4)
    crick = every(L, rng, rng.uniform(0.7, 1.0), lambda r: distance(amb.cricket(r, 4600, 3), 0.6), 0.04, active=amb2._gate(L, rng, 0.04, 0.0, 1.0))
    return settle(lvl(w, -30) + lvl(leaves, -42) + lvl(low, -35) + lvl(verb(owls, rng, 2.6, 0.5, L), -36)
                  + lvl(verb(gate, rng, 1.6, 0.4, L), -40) + lvl(verb(bell, rng, 3.0, 0.6, L), -40) + lvl(crick, -44), 18.0)


def ruins_day(rng, seconds=74.0):
    """Old ruins in the sun: a warm wind over broken walls, cicadas in the heat, a kestrel crying, stones shifting."""
    L = n_of(seconds)
    w = amb.wind(L, rng, 90, 1600, (600, 1300), 12.0, 0.35, 0.06)
    grass = bed(L, rng, 2500, 8000, -2, 0.1, 0.7)
    cic = trill(L, rng, rng.uniform(4600, 5400), rng.uniform(90, 120), 1.5, 0.05) * (0.4 + 0.6 * amb2._gate(L, rng, 0.03, -0.2, 0.4))
    cic = np.stack([cic, np.roll(cic, n_of(0.21)) * 0.8], 1)

    def kestrel(r):
        parts = []
        for k in range(int(r.integers(4, 9))):
            dur = 0.07
            f = r.uniform(2600, 3000)
            parts.append((d.chirp(dur, f, f * 0.9) * np.sin(np.linspace(0, np.pi, n_of(dur))), 1.0, k * 0.11))
        return distance(mix(*parts), r.uniform(0.5, 0.8))
    birds = scatter(L, rng, 0.03, kestrel, 0.8) + scatter(L, rng, 0.06, lambda r: distance(sparrow(r), 0.5), 0.8)
    stones = scatter(L, rng, 0.05, lambda r: distance(pebbles(r), r.uniform(0.3, 0.7)), 0.9)
    return lvl(w, -28) + lvl(grass, -40) + lvl(cic, -40) + lvl(verb(birds, rng, 1.4, 0.35, L), -36) + lvl(verb(stones, rng, 1.4, 0.4, L), -40)


def wind_storm(rng, seconds=88.0):
    """A gale without rain: roaring gusts, high whistles, branches thrashing and creaking, debris rattling past."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.13, 0.3, 1.3)
    w = amb.wind(L, rng, 50, 1600, (350, 1400), 7.0, 0.6, 0.12)
    roar = bed(L, rng, 25, 220, -6, 0, 0) * g[:, None]
    thrash = bed(L, rng, 1200, 8000, -2, 0, 0) * (g ** 2)[:, None]
    creaks = scatter(L, rng, 0.08, lambda r: distance(timber_creak(r, low=True), r.uniform(0.2, 0.6)), 0.8, rate_env=g)
    debris = scatter(L, rng, 0.15, lambda r: distance(pebbles(r), r.uniform(0.2, 0.6)), 0.9, rate_env=g)
    return settle(lvl(w, -21) + lvl(roar, -26) + lvl(thrash, -31) + lvl(verb(creaks, rng, 1.2, 0.3, L), -35)
                  + lvl(verb(debris, rng, 1.0, 0.3, L), -37), 17.0)


def snow_hush(rng, seconds=70.0):
    """A snowy stillness: the faintest wind, snow sifting, a branch letting its load fall, a cold tree creaking."""
    L = n_of(seconds)
    air = bed(L, rng, 50, 600, -5, 0.04, 0.4)
    sift = bed(L, rng, 3000, 9000, -2, 0.08, 0.5)

    def slide(r):
        dur = r.uniform(0.8, 1.6)
        n = n_of(dur)
        hiss = d.band(r.standard_normal(n), 800, 6000, 2) * d.env_points(n, [(0, 0), (0.1, 1), (dur, 0)])
        thump = fx.thump(r, 0.4, 90, 50, 0.06, 300, 0.6)
        return mix((norm(hiss), 0.6, 0.0), (thump, 1.0, dur * 0.6))
    slides = scatter(L, rng, 0.03, lambda r: distance(slide(r), r.uniform(0.3, 0.7)), 0.8)
    creaks = scatter(L, rng, 0.02, lambda r: distance(timber_creak(r, low=True), r.uniform(0.4, 0.7)), 0.8)
    return lvl(air, -31) + lvl(sift, -44) + lvl(verb(slides, rng, 1.0, 0.3, L), -40) + lvl(verb(creaks, rng, 1.0, 0.3, L), -44)


# ================================================================================================ P1 spots

def gate_creak(rng) -> np.ndarray:
    """An iron gate: a high, rusty hinge whine and the clank of the latch bar."""
    creak = fx._hinge_creak(rng, rng.uniform(0.8, 1.5), 20, 60, ((900, 1.0), (1700, 0.7), (2600, 0.4), (3900, 0.2)))
    f = rng.uniform(700, 950)
    clank = fx.impact(rng, 0.6, [f, f * 2.3, f * 3.9], [1, 0.6, 0.3], [0.15, 0.08, 0.05], click=0.5)
    return mix((norm(creak), 0.7, 0.0), (clank, 0.8, len(creak) / SR - 0.05))


def spot_chain_rattle(rng, v):
    return fx._finish(cave_tail(chains(rng), rng, 2.5, 0.5), 0.6)


def spot_rat_squeak(rng, v):
    return fx._finish(fx.room(rat(rng), rng, 0.6, 0.2), 0.2)


def spot_cart_pass(rng, v):
    return fx._finish(distance(cart(rng), rng.uniform(0.2, 0.4)), 0.4)


def spot_smith_hammer(rng, v):
    return fx._finish(cr.outdoors(far(smith_strikes(rng), 5000, 1.0), rng, 1.4, 0.35), 0.5)


def spot_crow(rng, v):
    return fx._finish(cr.outdoors(distance(crow_caw(rng), rng.uniform(0.2, 0.45)), rng, 1.8, 0.35), 0.4)


def spot_gate_creak(rng, v):
    return fx._finish(cr.outdoors(gate_creak(rng), rng, 1.2, 0.3), 0.4)


def spot_stone_settle(rng, v):
    x = pebbles(rng)
    if v % 3 == 2:  # a bigger block shifting first
        x = mix((fx.thump(rng, 0.5, 70, 40, 0.1, 400, 0.8), 1.0, 0.0), (x, 0.8, 0.15))
    return fx._finish(cave_tail(x, rng, 2.0, 0.4), 0.5)


def spot_lark(rng, v):
    return fx._finish(cr.outdoors(distance(lark(rng), rng.uniform(0.3, 0.5)), rng, 1.2, 0.25), 0.3)


SPOTS = {
    "owl": spot_owl, "wolf_far": spot_wolf_far, "bird_call": spot_bird_call, "frog": spot_frog,
    "dog_bark_far": spot_dog_bark_far, "wood_creak": spot_wood_creak, "drip_echo": spot_drip_echo, "thunder_far": spot_thunder_far,
    "log_shift": spot_log_shift, "chair_creak": spot_chair_creak, "mug_set": spot_mug_set,
    "chain_rattle": spot_chain_rattle, "rat_squeak": spot_rat_squeak, "cart_pass": spot_cart_pass, "smith_hammer": spot_smith_hammer,
    "crow": spot_crow, "gate_creak": spot_gate_creak, "stone_settle": spot_stone_settle, "lark": spot_lark,
}

AMBIENCES.update({
    "dungeon_deep": dungeon_deep, "cave_deep": cave_deep, "forest_day_2": forest_day_2, "field_day": field_day, "river_night": river_night,
    "tavern_bard": tavern_bard, "graveyard_night": graveyard_night, "ruins_day": ruins_day, "wind_storm": wind_storm, "snow_hush": snow_hush,
})


# ===================================================================== night takes for the places that only had one bed

def swamp_night(rng, seconds=82.0):
    """A marsh at night: a chorus of peepers swelling and falling back, toads trilling, bullfrogs, mud bubbling, a far owl."""
    L = n_of(seconds)
    water = bed(L, rng, 50, 700, -5, 0.1, 0.4)
    swell = 0.3 + 0.7 * amb2._gate(L, rng, 0.03, -0.2, 0.6)  # the whole chorus rises and drops back together
    peep = np.zeros((L, 2))
    for c in range(5):
        f_ = rng.uniform(0.3, 0.8)
        peep += every(L, rng, rng.uniform(0.6, 1.1), lambda r, ff=f_: distance(amb.frog(r, "peeper"), ff), 0.05, (0.6, 1.0), active=swell)
    toads = scatter(L, rng, 0.06, lambda r: distance(toad_trill(r), r.uniform(0.4, 0.8)), 0.8)
    bulls = scatter(L, rng, 1 / 14.0, lambda r: distance(bullfrog(r), r.uniform(0.2, 0.6)), 0.8)

    def blorp(r):
        f = r.uniform(70, 180)
        dur = r.uniform(0.08, 0.16)
        return d.fade(d.chirp(dur, f, f * 1.7) * d.env_exp(n_of(dur), dur / 3, 0.006), 0.004, dur * 0.4) * r.uniform(0.3, 1.0)
    bubbles = scatter(L, rng, 0.5, blorp, 0.7)
    owls = scatter(L, rng, 1 / 40.0, lambda r: distance(eagle_owl(r) if r.uniform() < 0.5 else amb2.tawny(r), r.uniform(0.6, 0.8)), 0.8)
    ins = trill(L, rng, rng.uniform(5200, 5800), rng.uniform(40, 48), 2.0)
    ins = np.stack([ins, np.roll(ins, n_of(0.41))], 1)
    return settle(lvl(water, -32) + lvl(verb(peep, rng, 1.4, 0.4, L), -34) + lvl(verb(toads, rng, 1.6, 0.4, L), -37)
                  + lvl(verb(bulls, rng, 1.4, 0.35, L), -35) + lvl(bubbles, -38) + lvl(verb(owls, rng, 2.4, 0.5, L), -40)
                  + lvl(ins, -46), 18.0)


def coast_night(rng, seconds=86.0):
    """The shore at night: slow waves breaking and drawing back over shingle, a light sea wind, crickets in the dune grass,
    a moored boat creaking, a bell buoy far out."""
    L = n_of(seconds)
    surf = bed(L, rng, 40, 450, -5, 0.04, 0.35)
    waves = np.zeros((L, 2))
    tpos = rng.uniform(0, 2)
    while tpos < seconds:
        dur = rng.uniform(8.0, 11.0)
        n = n_of(dur)
        t = tvec(n)
        swell_t = rng.uniform(2.4, 3.4)
        crash = d.band(d.pink(n, rng), 120, 5000, 2)
        env = np.where(t < swell_t, (t / swell_t) ** 2.2, np.exp(-(t - swell_t) / rng.uniform(1.6, 2.4)))
        back = np.clip((t - swell_t - 0.8) / 0.6, 0, 1) * np.exp(-np.maximum(t - swell_t - 0.8, 0) / 1.8)  # the backwash
        drag = fx.crackle(rng, dur, 900, 1500, 7000, env=back, grain_tau=0.001)
        wv = fx.norm(crash * env) + 0.35 * fx.norm(drag)
        d.place(waves, d.pan(d.fade(wv, 0.5, 1.5), rng.uniform(-0.5, 0.5)), n_of(tpos), rng.uniform(0.5, 0.9), loop=True)
        tpos += rng.uniform(9.0, 12.5)
    wind_ = amb.wind(L, rng, 60, 900, (300, 700), 8.0, 0.2, 0.05)
    crick = np.zeros((L, 2))
    for c in range(2):
        carrier = rng.uniform(4400, 5000)
        crick += every(L, rng, rng.uniform(0.6, 0.9), lambda r, cc=carrier: distance(amb.cricket(r, cc, 3), 0.6), 0.03,
                       active=amb2._gate(L, rng, 0.05, -0.3, 1.5))
    boat = scatter(L, rng, 1 / 9.0, lambda r: distance(timber_creak(r, r.uniform(0.6, 1.2), low=True), r.uniform(0.3, 0.6)), 0.6)

    def buoy(r):  # the buoy rocks: one strike, sometimes two
        f = r.uniform(520, 600)
        parts = [(d.bell(f, 5.0, r, kind="church", decay=2.0), 1.0, 0.0)]
        if r.uniform() < 0.5:
            parts.append((d.bell(f, 5.0, r, kind="church", decay=2.0), 0.6, r.uniform(1.2, 2.2)))
        return far(mix(*parts), 2500, 0.8)
    buoys = scatter(L, rng, 1 / 16.0, buoy, 0.5)
    return settle(lvl(surf, -33) + lvl(verb(waves, rng, 1.2, 0.25, L), -28) + lvl(wind_, -35) + lvl(verb(crick, rng, 0.8, 0.3, L), -41)
                  + lvl(verb(boat, rng, 1.0, 0.3, L), -42) + lvl(verb(buoys, rng, 3.0, 0.6, L), -42), 18.0)


def mountains_night(rng, seconds=90.0):
    """High ground at night: a cold wind moaning over the ridges and whistling in the rocks, scree settling, a wolf answered
    far down the valley, and otherwise a huge stillness."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.04, 0.2, 1.8)
    w = amb.wind(L, rng, 55, 900, (330, 800), 12.0, 0.5, 0.05)
    rumble = bed(L, rng, 22, 120, -6, 0.03, 0.5)
    hiss = bed(L, rng, 2000, 8000, -2, 0, 0) * (g ** 2)[:, None]
    scree = scatter(L, rng, 1 / 18.0, lambda r: distance(pebbles(r), r.uniform(0.4, 0.8)), 0.7)

    def wolves(r):
        x = cr._howl_voice(r, r.uniform(3.2, 4.4), r.uniform(320, 390), r.uniform(500, 620))
        if r.uniform() < 0.6:
            x = mix((x, 1.0, 0), (cr._howl_voice(r, r.uniform(2.6, 3.6), r.uniform(400, 470), r.uniform(600, 700)), 0.6, r.uniform(1.5, 3.0)))
        return far(x, 1100, 0.6)
    howls = scatter(L, rng, 1 / 40.0, wolves, 0.8)
    return settle(lvl(w, -29) + lvl(rumble, -33) + lvl(hiss, -43) + lvl(verb(scree, rng, 1.8, 0.4, L), -42)
                  + lvl(verb(howls, rng, 4.2, 1.0, L, predelay=0.06), -41), 17.0)


def town_night(rng, seconds=76.0):
    """A walled town after dark: an empty stone street, a tavern's noise through its walls down the lane, the watch's
    slow steps, a bell telling the hour far off, a dog, a door, the wind in the chimneys."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.05, 0.3, 1.5)
    air = bed(L, rng, 70, 1200, -5, 0, 0) * (0.5 + 0.5 * g)[:, None]
    tav = amb.babble(L, rng, 10, (100, 230), 2000)
    tav = d.spectral(tav, lambda f: d.lp(f, 700, 2) * d.hp(f, 120, 2), loop=True)  # through the walls
    tav *= (0.5 + 0.5 * amb2._gate(L, rng, 0.05, -0.2, 0.8))[:, None]

    def watch(r):  # a few slow steps on the cobbles, passing
        parts = []
        k = int(r.integers(5, 9))
        t0 = 0.0
        for j in range(k):
            parts.append((fx.footstep(r, j, "stone"), 0.4 + 0.6 * math.sin(math.pi * (j + 0.5) / k), t0))
            t0 += r.uniform(0.62, 0.72)
        return far(mix(*parts), 3000, 0.7)
    steps = scatter(L, rng, 1 / 24.0, watch, 0.8)
    bell = scatter(L, rng, 1 / 50.0, lambda r: far(d.bell(r.uniform(150, 175), 8.0, r, kind="church", decay=3.0), 1400, 0.9), 0.4)
    dogs = scatter(L, rng, 1 / 30.0, lambda r: far(dog_bark(r, r.uniform(0.9, 1.3)), 1500, 0.6), 0.8)
    doors = scatter(L, rng, 1 / 26.0, lambda r: far(door_far(r), 1800, 0.6), 0.8)
    return settle(lvl(air, -32) + lvl(verb(tav, rng, 1.0, 0.3, L), -37) + lvl(verb(steps, rng, 1.2, 0.45, L), -40)
                  + lvl(verb(bell, rng, 3.2, 0.6, L), -40) + lvl(verb(dogs, rng, 2.0, 0.5, L), -40)
                  + lvl(verb(doors, rng, 1.5, 0.4, L), -43), 18.0)


def cellar(rng, seconds=68.0):
    """A cellar under a lived-in house: muffled steps and voices on the boards overhead, a drip, a rat, the joists
    creaking, the still, close air."""
    L = n_of(seconds)
    air = bed(L, rng, 30, 300, -6, 0.03, 0.3)
    above = amb.babble(L, rng, 5, (100, 200), 1500)
    above = d.spectral(above, lambda f: d.lp(f, 450, 2) * d.hp(f, 90, 2), loop=True)
    above *= amb2._gate(L, rng, 0.07, 0.0, 0.8)[:, None]

    def boards(r):  # steps overhead, heard through the floor
        parts = []
        t0 = 0.0
        for j in range(int(r.integers(3, 7))):
            parts.append((fx.footstep(r, j, "wood"), r.uniform(0.6, 1.0), t0))
            t0 += r.uniform(0.5, 0.65)
        return d.lowpass(mix(*parts), 700, 2)
    steps = scatter(L, rng, 1 / 12.0, boards, 0.5)
    drips = scatter(L, rng, 1 / 7.0, lambda r: amb.plink(r, r.uniform(900, 1600)) * r.uniform(0.4, 1.0), 0.5)
    rats = scatter(L, rng, 1 / 25.0, lambda r: distance(rat(r), r.uniform(0.3, 0.6)), 0.8)
    creak = scatter(L, rng, 1 / 20.0, lambda r: timber_creak(r, r.uniform(0.4, 0.9), low=True) * r.uniform(0.4, 0.9), 0.6)
    return settle(lvl(air, -36) + lvl(verb(above, rng, 0.4, 0.2, L), -39) + lvl(verb(steps, rng, 0.5, 0.25, L), -40)
                  + lvl(verb(drips, rng, 0.9, 0.4, L), -40) + lvl(verb(rats, rng, 0.6, 0.3, L), -43)
                  + lvl(verb(creak, rng, 0.6, 0.3, L), -43), 16.0, 9000.0)


AMBIENCES.update({
    "swamp_night": swamp_night, "coast_night": coast_night, "mountains_night": mountains_night, "town_night": town_night,
    "cellar": cellar,
})


def mountains_day(rng, seconds=84.0):
    """High ground by day: a clean wind over the ridges, an eagle's thin scream far up, goat bells clanking on a slope
    below, scree trickling."""
    L = n_of(seconds)
    g = amb.gusts(L, rng, 0.05, 0.25, 1.6)
    w = amb.wind(L, rng, 70, 1300, (420, 1000), 10.0, 0.4, 0.06)
    rumble = bed(L, rng, 25, 140, -6, 0.04, 0.5)
    grass = bed(L, rng, 2200, 7500, -2, 0, 0) * (g ** 1.6)[:, None]

    def eagle(r):  # a thin falling scream, two or three times
        parts = []
        t0 = 0.0
        for k in range(int(r.integers(2, 4))):
            dur = r.uniform(0.5, 0.8)
            f = r.uniform(2200, 2600)
            n = n_of(dur)
            x = d.chirp(dur, f, f * 0.7) * np.sin(np.linspace(0, np.pi, n)) ** 1.5
            x = x + 0.3 * d.chirp(dur, 2 * f, 1.4 * f) * np.sin(np.linspace(0, np.pi, n)) ** 2
            parts.append((d.band(x, 1200, 7000), 1.0, t0))
            t0 += dur + r.uniform(0.3, 0.6)
        return far(mix(*parts), 5000, 0.7)

    def goat(r):  # a goat bell: a dull clank, a few times as the animal moves
        f = r.uniform(700, 1100)
        parts = []
        t0 = 0.0
        for k in range(int(r.integers(2, 6))):
            parts.append((fx.impact(r, 0.5, [f, f * 2.3, f * 3.7], [1, 0.45, 0.25], [0.18, 0.1, 0.06], click=0.15), r.uniform(0.4, 1.0), t0))
            t0 += r.uniform(0.2, 0.6)
        return far(mix(*parts), 3500, 0.6)
    eagles = scatter(L, rng, 1 / 30.0, eagle, 0.8)
    goats = scatter(L, rng, 1 / 12.0, goat, 0.8)
    scree = scatter(L, rng, 1 / 20.0, lambda r: distance(pebbles(r), r.uniform(0.4, 0.8)), 0.8)
    return settle(lvl(w, -28) + lvl(rumble, -34) + lvl(grass, -41) + lvl(verb(eagles, rng, 2.0, 0.45, L), -39)
                  + lvl(verb(goats, rng, 1.2, 0.35, L), -40) + lvl(verb(scree, rng, 1.6, 0.4, L), -42), 17.0)


AMBIENCES["mountains_day"] = mountains_day
