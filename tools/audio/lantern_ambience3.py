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

def settle(x: np.ndarray, crest_db: float = 16.0) -> np.ndarray:
    """Soft peak control for a bed (see lantern_ambience2.tame), then the top octave rolled off so the bent peaks
    leave no near-Nyquist edge (which would read as true-peak overs). Circular, so the loop stays seamless."""
    return d.spectral(amb2.tame(x, crest_db), lambda f: d.lp(f, 14000, 2), loop=True)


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
    hearth = embers(L, rng)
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
                     + lvl(verb(shutters, rng, 0.6, 0.3, L), -42), 16.0)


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
    x = [lambda r: amb.frog(r, "deep"), lambda r: amb.frog(r, "ratchet"), bullfrog, toad_trill][v % 4](rng)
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


SPOTS = {
    "owl": spot_owl, "wolf_far": spot_wolf_far, "bird_call": spot_bird_call, "frog": spot_frog,
    "dog_bark_far": spot_dog_bark_far, "wood_creak": spot_wood_creak, "drip_echo": spot_drip_echo, "thunder_far": spot_thunder_far,
}
