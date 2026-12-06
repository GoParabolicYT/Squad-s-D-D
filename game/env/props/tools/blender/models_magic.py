"""env_props models, wave 5: rugs, lectern, counter, altar, runestone, orb and ward, spyglass, exam and herb tables,
fishing gear and the wine press (Blender coordinates: z up, the front faces -y)."""
import math
import random

from mathutils import Matrix, Vector

import kit
import parts as P
from models_camp import _xf, blanket
from models_town import rustic_table, bottle, flat_paper


def rune_glow():
    return kit.mat("rune_glow", "castle_wall_slates", tint=(0.2, 0.55, 0.75), rough=0.4, use_arm=False,
                   use_diffuse=False, emission=(0.35, 0.8, 1.0, 2.5))


def orb_glass():
    return kit.mat("orb_glass", None, tint=(0.35, 0.6, 0.85), rough=0.05, emission=(0.4, 0.75, 1.0, 1.6))


# ------------------------------------------------------------------------------------------------------ rugs

def _rug(name, w, l, field, border, seed):
    objs = [blanket(name + "_field", w, l, field, seed=seed, thick=0.012, wav=0.004)]
    for s in (-1, 1):
        objs.append(kit.box(name + "_bx%d" % s, (0.09, l, 0.014), border, loc=(s * (w / 2 - 0.045), 0, 0.012), bevel=0.004,
                            grain="y"))
        objs.append(kit.box(name + "_by%d" % s, (w - 0.18, 0.09, 0.014), border, loc=(0, s * (l / 2 - 0.045), 0.012),
                            bevel=0.004, grain="x"))
    rnd = random.Random(seed)
    for s in (-1, 1):
        for i in range(22):
            x = -w / 2 + 0.06 + (w - 0.12) * i / 21
            objs.append(kit.box("%s_fr%d_%d" % (name, s, i), (0.012, 0.08, 0.006), P.rope(),
                                loc=(x, s * (l / 2 + 0.035), 0.004), rot=(0, 0, rnd.uniform(-12, 12)), bevel=0.0))
    return objs


def build_rug_woven():
    """A woven wool rug with a dark border and a knotted fringe at both ends (its field takes the record's colour)."""
    # glTF colour factors are linear: (0.3, 0.05, 0.035) shows as a brick red
    field = kit.mat("rug_cloth", "wool_boucle", tint=(0.3, 0.05, 0.035), use_diffuse=False)
    border = kit.mat("rug_border", "wool_boucle", tint=(0.06, 0.035, 0.025), use_diffuse=False)
    return _rug("rug", 1.9, 2.8, field, border, 7), []


def build_rug_runner():
    """A long narrow runner rug, faded blue with an ochre border."""
    field = kit.mat("rug_cloth_blue", "wool_boucle", tint=(0.06, 0.1, 0.2), use_diffuse=False)
    border = kit.mat("rug_border_ochre", "wool_boucle", tint=(0.35, 0.2, 0.05), use_diffuse=False)
    return _rug("runner", 1.0, 2.9, field, border, 9), []


def build_rug_hide():
    """A bear-hide rug: an irregular fur pelt lying flat."""
    rnd = random.Random(12)
    verts = [(0.0, 0.0, 0.006)]
    n = 28
    for i in range(n):
        a = 2 * math.pi * i / n
        k = 1.0 + 0.16 * math.sin(a * 5 + 1.3) + 0.1 * math.sin(a * 2) + rnd.uniform(-0.04, 0.04)
        verts.append((math.cos(a) * 0.95 * k, math.sin(a) * 1.35 * k, 0.004 + rnd.uniform(0.0, 0.006)))
    faces = [(0, 1 + i, 1 + (i + 1) % n) for i in range(n)]
    ob = kit.mesh_from("pelt", verts, faces, kit.mat("bear_fur", "curly_teddy_natural", tint=(0.16, 0.1, 0.06)), smooth=True,
                       grain="y", solid=0.02)
    return [ob], []


# -------------------------------------------------------------------------------------------------- lectern

def _open_book(name, loc, tilt):
    cover = P.leather()
    out = []
    for s in (-1, 1):
        out.append(kit.box("%s_cover%d" % (name, s), (0.2, 0.3, 0.012), cover, loc=(s * 0.1, 0, 0.006), bevel=0.003,
                           rot=(0, s * -4, 0)))
        out.append(kit.box("%s_pages%d" % (name, s), (0.185, 0.28, 0.025), P.paper(), loc=(s * 0.095, 0, 0.024),
                           bevel=0.006, rot=(0, s * -6, 0)))
    for o in out:
        _xf(o, Matrix.Rotation(math.radians(tilt), 4, "X"))
        _xf(o, Matrix.Translation(loc))
    return out


def build_lectern():
    """A carved oak lectern on a cross foot, its sloped desk holding an open book."""
    wd = P.dark_wood()
    objs = [kit.box("foot_a", (0.62, 0.1, 0.08), wd, loc=(0, 0, 0.04), bevel=0.015, grain="x"),
            kit.box("foot_b", (0.1, 0.5, 0.08), wd, loc=(0, 0, 0.04), bevel=0.015, grain="y"),
            P.lathe("column", [(0.07, 0.08), (0.06, 0.2), (0.045, 0.3), (0.05, 0.6), (0.04, 0.85), (0.065, 0.92), (0.06, 0.98)],
                    wd, segments=16)]
    desk = kit.box("desk", (0.6, 0.45, 0.04), wd, bevel=0.01, grain="x")
    lip = kit.box("lip", (0.6, 0.03, 0.05), wd, loc=(0, -0.24, 0.02), bevel=0.006, grain="x")
    for o in (desk, lip):
        _xf(o, Matrix.Rotation(math.radians(-24), 4, "X"))
        _xf(o, Matrix.Translation((0, 0, 1.06)))
    objs += [desk, lip]
    objs += _open_book("book", (0, 0.0, 1.085), -24)
    return objs, []


def build_lectern_iron():
    """A plain iron reading stand on three feet with a chained book."""
    ir = P.dark_iron()
    objs = []
    for i in range(3):
        a = 2 * math.pi * i / 3 + math.pi / 2
        objs.append(P.rope_between("leg%d" % i, (0, 0, 0.5), (0.26 * math.cos(a), 0.26 * math.sin(a), 0.0), r=0.016, m=ir))
    objs.append(kit.cyl("stem", 0.02, 0.55, ir, loc=(0, 0, 0.75), verts=10))
    desk = kit.box("desk", (0.5, 0.38, 0.015), ir, bevel=0.004)
    _xf(desk, Matrix.Rotation(math.radians(-26), 4, "X"))
    _xf(desk, Matrix.Translation((0, 0, 1.04)))
    objs.append(desk)
    objs += _open_book("book", (0, 0.0, 1.06), -26)
    objs.append(P.chain("chain", (0.2, 0.05, 1.06), (0.05, 0.02, 0.6), ir, link=0.03, thick=0.004))
    return objs, []


# -------------------------------------------------------------------------------------------- service counter

def build_service_counter():
    """A shop or tavern counter: a plank front on posts, a thick top board, a brass bell and a ledger."""
    wd = P.beam()
    L, D, H = 2.7, 0.62, 1.04
    objs = [kit.box("top", (L + 0.08, D + 0.08, 0.06), P.dark_wood(), loc=(0, 0, H - 0.03), bevel=0.012, grain="x")]
    for i in range(14):
        x = -L / 2 + L * (i + 0.5) / 14
        objs.append(kit.box("plank%d" % i, (L / 14 - 0.006, 0.03, H - 0.12), P.planks(), loc=(x, -D / 2 + 0.015, (H - 0.12) / 2 + 0.04),
                            bevel=0.004, grain="z"))
    for sx in (-1, 0, 1):
        objs.append(kit.box("post%d" % sx, (0.09, 0.09, H - 0.06), wd, loc=(sx * (L / 2 - 0.05), -D / 2 + 0.05, (H - 0.06) / 2),
                            bevel=0.01, grain="z"))
    for s in (-1, 1):
        objs.append(kit.box("end%d" % s, (0.03, D, H - 0.06), P.planks(), loc=(s * (L / 2 - 0.015), 0, (H - 0.06) / 2), grain="z"))
    objs.append(kit.box("kick", (L, 0.05, 0.08), P.dark_wood(), loc=(0, -D / 2 + 0.005, 0.04), grain="x"))
    objs.append(kit.box("shelf", (L - 0.1, D - 0.1, 0.03), P.planks(), loc=(0, 0.02, 0.45), grain="x"))
    # a bell and a closed ledger on the top
    objs.append(P.lathe("bell", [(0.05, 0.0), (0.045, 0.03), (0.03, 0.06), (0.0, 0.07)], P.brass(), loc=(0.85, -0.05, H), segments=16))
    objs.append(kit.box("ledger", (0.26, 0.34, 0.05), P.leather(), loc=(-0.6, 0.02, H + 0.025), rot=(0, 0, 8), bevel=0.008))
    return objs, []


# ------------------------------------------------------------------------------------------------------ altar

def _candle(name, x, y, z, h, r=0.03):
    """A wax candle in a brass dish; returns (objects, flame point)."""
    out = [P.lathe(name + "_dish", [(0.0, 0.0), (0.06, 0.0), (0.065, 0.012), (0.05, 0.014)], P.brass(), loc=(x, y, z), segments=14),
           kit.cyl(name + "_wax", r, h, P.wax(), loc=(x, y, z + 0.012 + h / 2), verts=12, bevel=0.004),
           kit.cyl(name + "_wick", 0.003, 0.02, P.charred(), loc=(x, y, z + 0.012 + h + 0.008), verts=4, bevel=0.0)]
    return out, (x, y, z + 0.012 + h + 0.03)


def build_altar_stone():
    """A stone altar: a carved block on a step, a red cloth runner over its top and down the front."""
    st = P.block_stone()
    objs = [kit.box("step", (1.75, 1.0, 0.12), st, loc=(0, 0, 0.06), bevel=0.02),
            kit.box("body", (1.5, 0.78, 0.8), st, loc=(0, 0, 0.12 + 0.4), bevel=0.02, taper=(0.97, 0.97)),
            kit.box("slab", (1.62, 0.88, 0.1), st, loc=(0, 0, 0.97), bevel=0.025)]
    for x in (-0.45, 0.0, 0.45):
        objs.append(kit.box("panel%.2f" % x, (0.32, 0.02, 0.5), st, loc=(x, -0.39, 0.52), bevel=0.01))
    cloth = P.red_cloth()
    objs.append(kit.box("runner_top", (0.5, 0.9, 0.008), cloth, loc=(0, 0, 1.024), bevel=0.0))
    objs.append(kit.box("runner_front", (0.5, 0.008, 0.42), cloth, loc=(0, -0.452, 0.81), bevel=0.0))
    objs.append(kit.box("runner_hem", (0.52, 0.016, 0.03), P.brass(), loc=(0, -0.455, 0.6), bevel=0.003))
    flames = []
    for i, (x, h) in enumerate(((-0.6, 0.22), (-0.48, 0.15), (0.6, 0.18), (0.5, 0.12))):
        c, f = _candle("c%d" % i, x, -0.15 + 0.08 * (i % 2), 1.02, h)
        objs += c
        flames.append(f)
    return objs, flames


def build_altar_bone():
    """A dark shrine altar of stacked slates with skulls in its niches and old wax runs down the front."""
    st = P.slate_stone()
    objs = [kit.box("base", (1.6, 0.85, 0.2), st, loc=(0, 0, 0.1), bevel=0.02),
            kit.box("body", (1.4, 0.7, 0.7), st, loc=(0, 0, 0.55), bevel=0.02),
            kit.box("top", (1.55, 0.82, 0.12), st, loc=(0, 0, 0.96), bevel=0.02)]
    from models_camp import skull
    for x in (-0.42, 0.42):
        objs.append(kit.box("niche%.1f" % x, (0.34, 0.006, 0.3), kit.mat("niche_dark", None, tint=(0.03, 0.03, 0.03), rough=1.0),
                            loc=(x, -0.352, 0.55), bevel=0.0))
        objs.append(kit.box("ledge%.1f" % x, (0.36, 0.1, 0.03), st, loc=(x, -0.39, 0.415), bevel=0.008))
        objs += skull("sk%.1f" % x, (x, -0.4, 0.49), s=0.75)
    for i, x in enumerate((-0.6, -0.1, 0.3, 0.62)):
        objs.append(kit.cyl("wax%d" % i, 0.018, 0.12 + 0.05 * (i % 2), P.wax(), loc=(x, -0.41, 0.93 - 0.05 * (i % 2)), verts=8, bevel=0.0))
    flames = []
    for i, (x, h) in enumerate(((-0.55, 0.2), (0.0, 0.1), (0.55, 0.16))):
        c, f = _candle("c%d" % i, x, -0.12, 1.02, h, r=0.035)
        objs += c
        flames.append(f)
    return objs, flames


# ------------------------------------------------------------------------------------------------- runestone

def _rune_strokes(name, x0, z0, z1, seed, depth):
    rnd = random.Random(seed)
    out = []
    z = z1
    while z > z0:
        kind = rnd.randint(0, 3)
        h = rnd.uniform(0.09, 0.14)
        y = depth * (1.0 - 0.2 * (z - h / 2) / 1.6) - 0.004   # the slab's front tapers towards the top
        stem = kit.box("%s_s%.2f" % (name, z), (0.018, 0.012, h), rune_glow(), loc=(x0 * (1.0 - 0.28 * z / 1.6), y, z - h / 2), bevel=0.0)
        out.append(stem)
        if kind != 3:
            sgn = 1 if kind == 0 else -1
            br = kit.box("%s_b%.2f" % (name, z), (0.016, 0.01, h * 0.6), rune_glow(),
                         loc=(x0 * (1.0 - 0.28 * z / 1.6) + sgn * 0.025, y, z - h * 0.35), rot=(0, sgn * 40, 0), bevel=0.0)
            out.append(br)
        z -= h + 0.04
    return out


def build_runestone():
    """A standing runestone: a tall weathered slab, its face cut with two columns of faintly glowing runes."""
    st = P.slate_stone()
    rs = kit.box("slab", (0.7, 0.32, 1.6), st, loc=(0, 0, 0.8), bevel=0.06, segs=3, taper=(0.72, 0.8))
    cap = kit.box("cap", (0.5, 0.26, 0.16), st, loc=(0.04, 0, 1.62), rot=(0, 14, 0), bevel=0.05, segs=3, taper=(0.6, 0.7))
    objs = [rs, cap]
    mound = P.lathe("mound", [(0.55, 0.0), (0.44, 0.06), (0.28, 0.1)], P.stone(), segments=20)
    _xf(mound, Matrix.Diagonal((1.0, 0.7, 1.0, 1.0)))
    objs.append(mound)
    for k, x in enumerate((-0.13, 0.13)):
        objs += _rune_strokes("r%d" % k, x, 0.45, 1.45, 30 + k, -0.16)
    return objs, []


# ------------------------------------------------------------------------------------------------ orb, ward

def build_orb():
    """A glowing crystal orb in a three-pronged brass cradle (to sit on a plinth)."""
    objs = [P.lathe("cradle", [(0.11, 0.0), (0.1, 0.02), (0.05, 0.05), (0.04, 0.08)], P.brass(), segments=18)]
    for i in range(3):
        a = 2 * math.pi * i / 3
        objs.append(P.rope_between("prong%d" % i, (0.04 * math.cos(a), 0.04 * math.sin(a), 0.07),
                                   (0.12 * math.cos(a), 0.12 * math.sin(a), 0.2), r=0.008, m=P.brass()))
    sph = P.lathe("orb", [(0.0, 0.07)] + [(0.14 * math.sin(math.pi * k / 12), 0.21 - 0.14 * math.cos(math.pi * k / 12))
                                          for k in range(1, 12)] + [(0.0, 0.35)], orb_glass(), segments=24)
    objs.append(sph)
    return objs, [], {}


def build_ward_ring():
    """A warding circle of rune plates set in the floor round a pedestal (the pedestal is a separate part)."""
    objs = []
    for i in range(16):
        a = 2 * math.pi * i / 16
        plate = kit.box("plate%d" % i, (0.16, 0.1, 0.02), P.slate_stone(), bevel=0.006)
        _xf(plate, Matrix.Rotation(a, 4, "Z"))
        _xf(plate, Matrix.Translation((0.62 * math.cos(a), 0.62 * math.sin(a), 0.01)))
        objs.append(plate)
        glyph = kit.box("glyph%d" % i, (0.08, 0.02, 0.006), rune_glow(), bevel=0.0, rot=(0, 0, 30 * (i % 3) - 30))
        _xf(glyph, Matrix.Rotation(a, 4, "Z"))
        _xf(glyph, Matrix.Translation((0.62 * math.cos(a), 0.62 * math.sin(a), 0.022)))
        objs.append(glyph)
    objs.append(kit.torus("ring", 0.62, 0.008, rune_glow(), major=48, minor=4))
    _xf(objs[-1], Matrix.Translation((0, 0, 0.004)))
    return objs, []


# -------------------------------------------------------------------------------------------------- spyglass

def build_spyglass_stand():
    """A brass spyglass on a timber tripod with a brass yoke."""
    wd = P.dark_wood()
    objs = []
    for i in range(3):
        a = 2 * math.pi * i / 3 + 0.3
        objs.append(P.rope_between("leg%d" % i, (0, 0, 1.15), (0.3 * math.cos(a), 0.3 * math.sin(a), 0.0), r=0.018, m=wd))
    objs.append(P.lathe("head", [(0.05, 1.12), (0.045, 1.18), (0.02, 1.2)], P.brass(), segments=14))
    tube = P.lathe("tube", [(0.0, -0.45), (0.022, -0.45), (0.022, -0.2), (0.03, -0.2), (0.03, 0.05), (0.038, 0.05), (0.038, 0.3),
                            (0.046, 0.32), (0.046, 0.4), (0.0, 0.4)], P.brass(), segments=18)
    _xf(tube, Matrix.Rotation(math.radians(-78), 4, "X"))
    _xf(tube, Matrix.Translation((0, 0, 1.26)))
    objs.append(tube)
    for s in (-1, 1):
        objs.append(kit.box("yoke%d" % s, (0.012, 0.03, 0.1), P.brass(), loc=(s * 0.05, 0, 1.23), bevel=0.003))
    return objs, []


# ----------------------------------------------------------------------------------------------- work tables

def build_exam_table():
    """A healer's or surgeon's table: a sheet half-pulled back, leather straps, bottles and a bowl."""
    objs = rustic_table("tb", L=1.9, W=0.8, H=0.82)
    objs.append(blanket("sheet", 0.84, 1.3, P.canvas(), loc=(0, 0, 0.82), seed=21, thick=0.01, wav=0.012))
    _xf(objs[-1], Matrix.Rotation(math.radians(90), 4, "Z"))
    _xf(objs[-1], Matrix.Translation((0.27, 0, 0)))
    for x in (-0.55, 0.05, 0.6):
        objs.append(kit.box("strap%.2f" % x, (0.06, 0.86, 0.008), P.leather(), loc=(x, 0, 0.855), bevel=0.0))
        objs.append(kit.box("buckle%.2f" % x, (0.05, 0.012, 0.04), P.iron(), loc=(x, -0.43, 0.83), bevel=0.002))
    objs.append(bottle("b1", (-0.82, 0.25, 0.82), h=0.2, r=0.04))
    objs.append(bottle("b2", (-0.72, 0.3, 0.82), h=0.16, r=0.035,
                       m=kit.mat("glass_brown", None, tint=(0.25, 0.14, 0.06), rough=0.06)))
    objs.append(P.lathe("bowl", [(0.0, 0.0), (0.07, 0.0), (0.11, 0.05), (0.12, 0.07)], P.brass(), loc=(-0.78, -0.18, 0.82),
                        segments=18, solid=0.004))
    return objs, []


def build_herb_table():
    """An herbalist's table: bundles of herbs, a stone mortar and pestle, a cutting board and a knife."""
    objs = rustic_table("tb", L=1.6, W=0.85, H=0.8)
    herb = [kit.mat("herb", "forest_leaves_02", tint=(0.3, 0.42, 0.17), use_diffuse=False),
            kit.mat("herb_dry", "forest_leaves_02", tint=(0.5, 0.46, 0.26), use_diffuse=False)]
    rnd = random.Random(77)
    for i in range(6):
        x = -0.6 + i * 0.12 + rnd.uniform(-0.02, 0.02)
        b = kit.cyl("bunch%d" % i, 0.035, 0.26, herb[i % 2], verts=8, r2=0.012, bevel=0.0)
        _xf(b, Matrix.Rotation(math.radians(90), 4, "X"))
        _xf(b, Matrix.Rotation(math.radians(rnd.uniform(-15, 15)), 4, "Z"))
        _xf(b, Matrix.Translation((x, 0.12, 0.835)))
        objs.append(b)
    objs.append(P.lathe("mortar", [(0.0, 0.0), (0.08, 0.0), (0.1, 0.04), (0.1, 0.1), (0.085, 0.11), (0.06, 0.06), (0.0, 0.05)],
                        P.block_stone(), loc=(0.45, -0.1, 0.8), segments=18))
    objs.append(P.rope_between("pestle", (0.45, -0.1, 0.86), (0.53, -0.02, 1.02), r=0.016, m=P.block_stone()))
    objs.append(kit.box("board", (0.36, 0.24, 0.025), P.pale_wood(), loc=(0.05, -0.18, 0.8125), bevel=0.006))
    objs.append(kit.box("blade", (0.16, 0.025, 0.004), P.iron(), loc=(0.05, -0.18, 0.828), rot=(0, 0, 18), bevel=0.0))
    return objs, []


# ---------------------------------------------------------------------------------------------- fishing gear

def _fish(name, loc, length, seed):
    rnd = random.Random(seed)
    m = kit.mat("fish_skin", "rusty_metal_sheet", tint=(0.55, 0.58, 0.6), rough=0.35, metal=0.2, use_diffuse=False, normal=0.4)
    body = P.lathe(name, [(0.0, 0.0), (0.03, 0.06), (0.05, 0.2), (0.045, 0.35), (0.02, 0.5), (0.005, 0.56)], m, segments=10)
    _xf(body, Matrix.Diagonal((0.45, 1.0, length / 0.56, 1.0)))
    tail = kit.box(name + "_tail", (0.004, 0.09, 0.07), m, loc=(0, 0, -0.03 * length / 0.56), bevel=0.0)
    out = [body, tail]
    for o in out:
        _xf(o, Matrix.Rotation(math.radians(180), 4, "X"))
        _xf(o, Matrix.Rotation(math.radians(rnd.uniform(-10, 10)), 4, "Z"))
        _xf(o, Matrix.Translation(loc))
    return out


def build_fish_rack():
    """A fish-drying rack: two A-frames, two poles, split fish hanging in rows."""
    wd = P.beam()
    objs = []
    for s in (-1, 1):
        for t in (-1, 1):
            objs.append(P.rope_between("a%d%d" % (s, t), (s * 0.85, t * 0.28, 0.0), (s * 0.85, 0.0, 1.55), r=0.03, m=wd))
        objs += P.lashing("lash%d" % s, (s * 0.85, 0, 1.5), 0.05, axis="y", turns=2)
    for z in (1.45, 1.05):
        objs.append(kit.cyl("pole%.2f" % z, 0.025, 1.85, wd, loc=(0, 0, z), rot=(0, 90, 0), verts=10))
    for row, z in enumerate((1.45, 1.05)):
        for i in range(8):
            x = -0.68 + i * 0.195
            objs.append(P.rope_between("cord%d_%d" % (row, i), (x, 0, z), (x, 0, z - 0.06), r=0.004, m=P.rope()))
            objs += _fish("f%d_%d" % (row, i), (x, 0, z - 0.06), 0.32 + 0.06 * ((i + row) % 3), 100 + i + 10 * row)
    return objs, []


def build_fishing_nets():
    """A heap of fishing net with cork floats, a coil of line and a basket-trap."""
    net = kit.mat("net_rope", "hessian_230", tint=(0.55, 0.48, 0.36), normal=1.5, double_sided=True)
    objs = []
    for k, (w, l, x, y, z) in enumerate(((1.1, 0.9, 0.0, 0.0, 0.0), (0.8, 0.6, 0.15, -0.1, 0.07), (0.5, 0.45, -0.1, 0.05, 0.14))):
        b = blanket("net%d" % k, w, l, net, loc=(x, y, z), seed=40 + k, thick=0.02, wav=0.05)
        objs.append(b)
    cork = kit.mat("cork", "bark_brown_02", tint=(0.75, 0.6, 0.42))
    rnd = random.Random(52)
    for i in range(9):
        a = rnd.uniform(0, 2 * math.pi)
        d = rnd.uniform(0.2, 0.5)
        objs.append(kit.cyl("float%d" % i, 0.04, 0.06, cork, loc=(d * math.cos(a), d * math.sin(a) * 0.8, 0.07 + rnd.uniform(0, 0.08)),
                            rot=(rnd.uniform(0, 90), rnd.uniform(0, 90), 0), verts=10, bevel=0.01))
    trap = P.lathe("trap", [(0.0, 0.0), (0.14, 0.0), (0.16, 0.2), (0.12, 0.42), (0.06, 0.46)], kit.mat("wicker", "bark_brown_02", tint=(0.8, 0.66, 0.45)),
                   segments=14, solid=0.008)
    _xf(trap, Matrix.Rotation(math.radians(80), 4, "Y"))
    _xf(trap, Matrix.Translation((0.62, 0.25, 0.16)))
    objs.append(trap)
    return objs, []


# ------------------------------------------------------------------------------------------------ wine press

def build_wine_press():
    """A screw wine press: a staved tub on a stone, two posts and a beam, a great wooden screw and a pressing board."""
    wd = P.dark_wood()
    objs = [P.lathe("stone", [(0.62, 0.0), (0.6, 0.12), (0.0, 0.14)], P.block_stone(), segments=28)]
    staves = P.lathe("tub", [(0.42, 0.14), (0.44, 0.6), (0.0, 0.6)], P.planks(), segments=24)
    objs.append(P.lathe("tub_wall", [(0.42, 0.14), (0.45, 0.62)], P.planks(), segments=24, solid=0.04))
    for z in (0.24, 0.52):
        objs.append(kit.torus("hoop%.2f" % z, 0.44 + (z - 0.14) * 0.06, 0.012, P.dark_iron(), major=28, minor=5))
        _xf(objs[-1], Matrix.Translation((0, 0, z)))
    objs.append(kit.cyl("must", 0.41, 0.02, kit.mat("must", None, tint=(0.22, 0.04, 0.08), rough=0.2), loc=(0, 0, 0.5), verts=24, bevel=0.0))
    del staves
    objs.append(kit.cyl("board", 0.38, 0.06, P.planks(), loc=(0, 0, 0.58), verts=24, bevel=0.01))
    for s in (-1, 1):
        objs.append(kit.box("post%d" % s, (0.14, 0.14, 1.85), wd, loc=(s * 0.7, 0, 0.925), bevel=0.015, grain="z"))
    objs.append(kit.box("beam", (1.65, 0.18, 0.2), wd, loc=(0, 0, 1.75), bevel=0.02, grain="x"))
    objs.append(kit.cyl("screw", 0.06, 1.15, P.pale_wood(), loc=(0, 0, 1.18), verts=14))
    for i in range(10):
        z = 0.7 + i * 0.1
        t = kit.torus("thread%d" % i, 0.065, 0.012, P.pale_wood(), major=16, minor=4)
        _xf(t, Matrix.Rotation(math.radians(8), 4, "X"))
        _xf(t, Matrix.Translation((0, 0, z)))
        objs.append(t)
    objs.append(kit.cyl("bar", 0.025, 0.9, wd, loc=(0, 0, 1.45), rot=(0, 90, 20), verts=10))
    objs.append(kit.cyl("spout", 0.03, 0.18, P.planks(), loc=(0, -0.5, 0.18), rot=(80, 0, 0), verts=10))
    return objs, []
