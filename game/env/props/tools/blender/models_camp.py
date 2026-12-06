"""env_props models: camp and farm dressing (sacks, hay, firewood, bedrolls, packs, straw, furs, log seats, rope,
hide racks, tents, totems). Blender coordinates (z up, front = -y)."""
import math
import random

import bmesh
from mathutils import Matrix, Vector

import kit
import parts as P


def _deform(ob, fn):
    for v in ob.data.vertices:
        v.co = fn(v.co.copy())


def _xf(ob, m):
    ob.data.transform(m)


def sack_shape(name, h=0.62, r=0.24, seed=1, open_top=False):
    rnd = random.Random(seed)
    if open_top:
        prof = [(0.0, 0.0), (r * 0.8, 0.0), (r * 1.05, h * 0.08), (r * 1.12, h * 0.35), (r * 1.08, h * 0.7),
                (r * 1.0, h * 0.88), (r * 1.1, h * 0.95), (r * 1.15, h)]
    else:
        prof = [(0.0, 0.0), (r * 0.8, 0.0), (r * 1.05, h * 0.08), (r * 1.12, h * 0.33), (r * 1.05, h * 0.62),
                (r * 0.75, h * 0.8), (r * 0.25, h * 0.87), (r * 0.2, h * 0.9), (r * 0.3, h * 0.96), (r * 0.18, h)]
    ob = P.lathe(name, prof, P.sackcloth(), segments=28, cap_top=not open_top, solid=0.006 if open_top else 0.0)
    ph = [rnd.uniform(0, 6) for _ in range(4)]

    def f(c):
        a = math.atan2(c.y, c.x)
        k = 1.0 + 0.05 * math.sin(a * 3 + ph[0] + c.z * 9) + 0.035 * math.sin(a * 7 + ph[1] + c.z * 17)
        c.x *= k * 1.06
        c.y *= k * 0.9
        c.x += 0.03 * math.sin(c.z * 4 + ph[2]) * (c.z / h)
        return c
    _deform(ob, f)
    out = [ob]
    if not open_top:
        out.append(kit.torus(name + "_tie", r * 0.22, 0.012, P.rope(), loc=(0, 0, h * 0.885), major=16, minor=6))
    return out


def build_sack_tied():
    """Two tied grain sacks, one leaning on the other."""
    objs = sack_shape("s1", seed=3)
    s2 = sack_shape("s2", h=0.56, r=0.22, seed=8)
    for o in s2:
        _xf(o, Matrix.Rotation(math.radians(-14), 4, "Y"))
        _xf(o, Matrix.Translation((0.4, 0.06, 0.02)))
    return objs + s2, []


def build_sack_open():
    """An open sack of grain with its neck rolled down, and a lying tied sack."""
    objs = sack_shape("open", h=0.5, r=0.24, seed=5, open_top=True)
    objs.append(P.lathe("grain", [(0.27, 0.43), (0.2, 0.47), (0.0, 0.5)], P.straw(), segments=24, cap_top=True))
    lying = sack_shape("lying", h=0.62, r=0.2, seed=9)
    for o in lying:
        _xf(o, Matrix.Diagonal((1.0, 1.0, 1.0, 1.0)))
        _xf(o, Matrix.Rotation(math.radians(86), 4, "Y"))
        _xf(o, Matrix.Diagonal((1.0, 1.0, 0.72, 1.0)))
        _xf(o, Matrix.Translation((0.08, 0.38, 0.19)))
    return objs + lying, []


def build_sack_heap():
    """Three sacks: two lying side by side, one tied sack slumped on top."""
    objs = []
    for i, (x, sd) in enumerate(((-0.2, 11), (0.24, 12))):
        s = sack_shape("l%d" % i, h=0.66, r=0.21, seed=sd)
        for o in s:
            _xf(o, Matrix.Rotation(math.radians(90), 4, "X"))
            _xf(o, Matrix.Diagonal((1.0, 1.0, 0.7, 1.0)))
            _xf(o, Matrix.Translation((x, 0.33, 0.165)))
        objs += s
    top = sack_shape("t", h=0.58, r=0.2, seed=13)
    for o in top:
        _xf(o, Matrix.Rotation(math.radians(80), 4, "Y"))
        _xf(o, Matrix.Diagonal((1.0, 1.0, 0.75, 1.0)))
        _xf(o, Matrix.Translation((0.02, 0.0, 0.41)))
    return objs + top, []


# ---------------------------------------------------------------------------------------------------- hay

def bale(name, size=(1.0, 0.48, 0.42), loc=(0, 0, 0), yaw=0, seed=1, broken=False):
    rnd = random.Random(seed)
    b = kit.box(name, size, P.straw(), bevel=0.05, grain="x", segs=3)
    kit.subdivide_flat(b, cuts=3)
    ph = rnd.uniform(0, 6)

    def f(c):
        k = 0.015 * math.sin(c.x * 13 + ph) + 0.012 * math.sin(c.y * 21 + c.z * 17 + ph)
        n = Vector((c.x / size[0], c.y / size[1], c.z / size[2]))
        return c + n * k * 2.0
    _deform(b, f)
    kit.uv_box(b, P.straw(), "x")
    out = [b]
    if not broken:
        for s in (-1, 1):
            band = kit.box(name + "_tw%d" % s, (0.025, size[1] + 0.012, size[2] + 0.012), P.rope(), bevel=0.008,
                           loc=(s * size[0] * 0.27, 0, 0))
            out.append(band)
    for i in range(22):
        out.append(kit.cyl(name + "_s%d" % i, 0.003, rnd.uniform(0.12, 0.26), P.straw(), verts=4, bevel=0,
                           loc=(rnd.uniform(-0.5, 0.5) * size[0], rnd.choice((-1, 1)) * size[1] * 0.5, rnd.uniform(-0.4, 0.4) * size[2]),
                           rot=(rnd.uniform(-60, 60), rnd.uniform(60, 120), rnd.uniform(0, 180))))
    for o in out:
        _xf(o, Matrix.Rotation(math.radians(yaw), 4, "Z"))
        _xf(o, Matrix.Translation(loc))
    return out


def build_hay_bale():
    return bale("b", loc=(0, 0, 0.21), seed=2), []


def build_hay_bales_stacked():
    return bale("b1", loc=(0, 0.0, 0.21), seed=3) + bale("b2", loc=(0.06, 0.02, 0.62), yaw=7, seed=4), []


def build_hay_loose():
    """A broken bale spilling loose hay."""
    objs = bale("b", size=(0.9, 0.46, 0.36), loc=(-0.18, 0.04, 0.18), yaw=-6, seed=6, broken=True)
    objs.append(P.lathe("heap", [(0.42, 0.0), (0.34, 0.08), (0.18, 0.16), (0.0, 0.2)], P.straw(), loc=(0.42, -0.08, 0),
                        segments=20))
    rnd = random.Random(7)
    for i in range(30):
        objs.append(kit.cyl("st%d" % i, 0.003, rnd.uniform(0.15, 0.3), P.straw(), verts=4, bevel=0,
                            loc=(rnd.uniform(-0.2, 0.9), rnd.uniform(-0.45, 0.35), 0.012), rot=(90, 0, rnd.uniform(0, 180))))
    return objs, []


# ------------------------------------------------------------------------------------------------ firewood

def build_firewood_stack():
    """Split firewood stacked between two stakes, bark ends out."""
    objs = []
    rnd = random.Random(21)
    L = 0.42
    for s in (-1, 1):
        objs.append(kit.box("stake%d" % s, (0.07, 0.07, 1.15), P.beam(), loc=(s * 0.66, 0, 0.575), grain="z", bevel=0.01))
    objs.append(kit.box("sill1", (1.35, 0.08, 0.06), P.beam(), loc=(0, -0.12, 0.03), grain="x"))
    objs.append(kit.box("sill2", (1.35, 0.08, 0.06), P.beam(), loc=(0, 0.12, 0.03), grain="x"))
    z = 0.06
    row = 0
    while z < 0.95:
        n = 9
        r = 0.07
        for i in range(n):
            x = -0.56 + i * (1.12 / (n - 1)) + (0.035 if row % 2 else 0)
            if abs(x) > 0.6:
                continue
            q = rnd.randint(0, 3)
            objs.append(P.split_log("w%d_%d" % (row, i), r * rnd.uniform(1.05, 1.25), L * rnd.uniform(0.92, 1.05),
                                    loc=(x, rnd.uniform(-0.02, 0.02), z + r * 0.62), rot=(90, 0, q * 90 + rnd.uniform(-10, 10))))
        z += r * 1.25
        row += 1
    return objs, []


def build_firewood_heap():
    """A loose heap of split logs and a chopping block with an axe-mark."""
    objs = []
    rnd = random.Random(31)
    for i in range(16):
        a = rnd.uniform(0, math.pi)
        layer = i // 6
        objs.append(P.split_log("w%d" % i, rnd.uniform(0.06, 0.085), rnd.uniform(0.38, 0.46),
                                loc=(rnd.uniform(-0.45, 0.25), rnd.uniform(-0.18, 0.18), 0.06 + layer * 0.1),
                                rot=(90, rnd.uniform(-8, 8), math.degrees(a))))
    objs.append(P.log("block", 0.2, 0.45, loc=(0.52, 0.05, 0.225)))
    return objs, []


# --------------------------------------------------------------------------------------------- bedrolls

def blanket(name, w, l, m, loc=(0, 0, 0), seed=1, thick=0.035, wav=0.025):
    rnd = random.Random(seed)
    bm = bmesh.new()
    nx, ny = 10, 16
    vs = [[bm.verts.new((-w / 2 + w * i / nx, -l / 2 + l * j / ny, 0.0)) for j in range(ny + 1)] for i in range(nx + 1)]
    for i in range(nx):
        for j in range(ny):
            bm.faces.new((vs[i][j], vs[i + 1][j], vs[i + 1][j + 1], vs[i][j + 1]))
    ob = kit._new_obj(name, bm)
    ph = [rnd.uniform(0, 6) for _ in range(3)]

    def f(c):
        edge = min(abs(abs(c.x) - w / 2), 0.1) / 0.1
        c.z = wav * (math.sin(c.x * 9 + ph[0]) * 0.5 + math.sin(c.y * 6 + ph[1]) * 0.5) * edge + wav
        return c
    _deform(ob, f)
    md = ob.modifiers.new("solid", "SOLIDIFY")
    md.thickness = thick
    md.offset = -1
    kit._apply(ob, md)
    kit.uv_box(ob, m, "y")
    kit._place(ob, m, loc, (0, 0, 0), smooth=True)
    return ob


def build_bedroll_laid():
    """A bedroll laid out: a fur under-layer, a wool blanket turned back, a rolled pillow."""
    objs = [blanket("fur", 0.72, 1.85, P.fur(), seed=2, thick=0.04, wav=0.012)]
    top = blanket("wool", 0.66, 1.25, kit.mat("wool_blanket", "wool_boucle", tint=(0.42, 0.33, 0.25), use_diffuse=False),
                  loc=(0, 0.25, 0.04), seed=3, thick=0.025, wav=0.02)
    objs.append(top)
    objs.append(kit.cyl("fold", 0.06, 0.66, kit.mat("wool_blanket", "wool_boucle"), loc=(0, -0.38, 0.1), rot=(0, 90, 0),
                        verts=14, bevel=0.0))
    objs.append(kit.cyl("pillow", 0.09, 0.56, P.canvas(), loc=(0, -0.8, 0.12), rot=(0, 90, 0), verts=16, bevel=0.0))
    return objs, []


def build_bedroll_rolled():
    """A rolled bedroll tied with two leather straps, a folded blanket beside it."""
    objs = [kit.cyl("roll", 0.17, 0.78, P.fur(), loc=(0, 0, 0.17), rot=(90, 0, 0), verts=20, bevel=0.03)]
    objs.append(P.lathe("spiral", [(0.0, -0.392), (0.17, -0.392)], kit.mat("wool_blanket", "wool_boucle"),
                        loc=(0, 0, 0.17), rot=(90, 0, 0), segments=20))
    for s in (-1, 1):
        objs.append(kit.torus("strap%d" % s, 0.175, 0.012, P.leather(), loc=(0, s * 0.22, 0.17), rot=(90, 0, 0),
                              major=24, minor=5))
        objs.append(kit.box("buckle%d" % s, (0.05, 0.03, 0.04), P.iron(), loc=(0, s * 0.22, 0.345), bevel=0.006))
    objs.append(blanket("folded", 0.5, 0.6, kit.mat("wool_blanket", "wool_boucle"), loc=(0.38, 0.1, 0.0), seed=6,
                        thick=0.08, wav=0.01))
    return objs, []


# ---------------------------------------------------------------------------------------------- packs

def backpack(name, loc=(0, 0, 0), yaw=0):
    """A canvas and leather travel pack with a flap, straps and a rolled blanket on top."""
    out = []
    body = kit.box(name + "_body", (0.38, 0.24, 0.48), P.canvas(), bevel=0.07, segs=3, loc=(0, 0, 0.24))
    kit.subdivide_flat(body, cuts=2)

    def f(c):
        c.x *= 1.0 + 0.08 * math.sin(c.z * 6)
        c.y *= 1.0 + 0.12 * math.sin(c.z * 5.5) * (1 if c.y < 0 else 0.4)
        return c
    _deform(body, f)
    kit.uv_box(body, P.canvas(), "z")
    out.append(body)
    out.append(kit.box(name + "_flap", (0.4, 0.26, 0.04), P.leather(), bevel=0.012, loc=(0, -0.01, 0.49)))
    out.append(kit.box(name + "_flapfront", (0.36, 0.03, 0.16), P.leather(), bevel=0.01, loc=(0, -0.135, 0.42)))
    out.append(kit.box(name + "_pocket", (0.22, 0.06, 0.16), P.canvas(), bevel=0.025, loc=(0, -0.14, 0.18)))
    for s in (-1, 1):
        out.append(kit.box(name + "_strap%d" % s, (0.035, 0.012, 0.36), P.leather(), loc=(s * 0.09, -0.152, 0.38), bevel=0.003))
        out.append(kit.box(name + "_bk%d" % s, (0.04, 0.012, 0.03), P.brass(), loc=(s * 0.09, -0.16, 0.3), bevel=0.004))
        out.append(kit.box(name + "_sh%d" % s, (0.05, 0.02, 0.42), P.leather(), loc=(s * 0.11, 0.13, 0.27), bevel=0.004))
    out.append(kit.cyl(name + "_roll", 0.075, 0.46, kit.mat("wool_blanket", "wool_boucle"), loc=(0, 0.0, 0.58),
                       rot=(0, 90, 0), verts=14, bevel=0.0))
    for o in out:
        _xf(o, Matrix.Rotation(math.radians(yaw), 4, "Z"))
        _xf(o, Matrix.Translation(loc))
    return out


def build_supplies_pack():
    """Camp supplies: a travel pack, a tied sack and a coil of rope."""
    objs = backpack("pk", loc=(-0.18, 0.0, 0.0), yaw=12)
    s = sack_shape("sk", h=0.5, r=0.19, seed=17)
    for o in s:
        _xf(o, Matrix.Translation((0.3, 0.12, 0.0)))
    objs += s
    objs += rope_coil("rc", loc=(0.24, -0.25, 0.0), R=0.14)
    return objs, []


def build_pack():
    """A lone travel pack (also used in the camp kits)."""
    return backpack("pk"), []


# ----------------------------------------------------------------------------------------------- straw, furs

def build_straw_pile():
    objs = [P.lathe("heap", [(0.78, 0.0), (0.7, 0.06), (0.5, 0.15), (0.25, 0.22), (0.0, 0.25)], P.straw(), segments=28)]
    _deform(objs[0], lambda c: Vector((c.x * 1.1, c.y * 0.86, c.z * (1 + 0.15 * math.sin(c.x * 7 + c.y * 5)))))
    rnd = random.Random(41)
    for i in range(46):
        a = rnd.uniform(0, 2 * math.pi)
        d = rnd.uniform(0.5, 0.95)
        objs.append(kit.cyl("st%d" % i, 0.003, rnd.uniform(0.15, 0.3), P.straw(), verts=4, bevel=0,
                            loc=(d * math.cos(a) * 1.1, d * math.sin(a) * 0.86, 0.01), rot=(90, 0, rnd.uniform(0, 180))))
    return objs, []


def build_straw_bedding():
    """Straw spread flat as bedding, with a rough blanket thrown over one end."""
    objs = [P.lathe("bed", [(0.72, 0.0), (0.65, 0.05), (0.4, 0.09), (0.0, 0.1)], P.straw(), segments=28)]
    _deform(objs[0], lambda c: Vector((c.x * 1.2, c.y * 0.9, c.z)))
    objs.append(blanket("blanket", 0.8, 0.7, kit.mat("wool_blanket", "wool_boucle"), loc=(0.25, 0.1, 0.07), seed=5,
                        thick=0.02, wav=0.025))
    return objs, []


def build_bedding_furs():
    """A nest of furs and blankets."""
    objs = []
    rnd = random.Random(51)
    for i in range(4):
        b = blanket("fur%d" % i, rnd.uniform(0.7, 0.95), rnd.uniform(0.9, 1.3), P.fur() if i % 2 == 0 else
                    kit.mat("dark_fur", "curly_teddy_natural", tint=(0.3, 0.24, 0.2)), seed=60 + i, thick=0.05, wav=0.03)
        _xf(b, Matrix.Rotation(math.radians(rnd.uniform(-35, 35)), 4, "Z"))
        _xf(b, Matrix.Translation((rnd.uniform(-0.15, 0.15), rnd.uniform(-0.2, 0.2), i * 0.035)))
        objs.append(b)
    objs.append(kit.cyl("roll", 0.1, 0.62, kit.mat("wool_blanket", "wool_boucle"), loc=(0.0, -0.55, 0.22),
                        rot=(0, 90, 10), verts=14, bevel=0.0))
    return objs, []


# ------------------------------------------------------------------------------------------- seats, rope

def build_log_seat():
    """A fallen log with its top adzed flat for sitting."""
    lg = P.log("log", 0.2, 1.7, loc=(0, 0, 0.17), rot=(0, 90, 0))
    _deform(lg, lambda c: Vector((c.x, c.y, min(c.z, 0.3))))
    seat = kit.box("seat", (1.5, 0.24, 0.02), P.pale_wood(), loc=(0, 0, 0.3), bevel=0.004, grain="x")
    return [lg, seat], []


def build_log_bench():
    """A split-log bench on two stumps."""
    objs = [P.log("st1", 0.16, 0.36, loc=(-0.55, 0, 0.18)), P.log("st2", 0.16, 0.36, loc=(0.55, 0, 0.18))]
    plank = kit.box("plank", (1.65, 0.3, 0.08), P.pale_wood(), loc=(0, 0, 0.4), bevel=0.02, grain="x")
    objs.append(plank)
    objs.append(kit.box("bark", (1.6, 0.26, 0.04), P.bark(), loc=(0, 0, 0.345), bevel=0.015, grain="x"))
    return objs, []


def rope_coil(name, loc=(0, 0, 0), R=0.18, turns=5, layers=2):
    out = []
    for layer in range(layers):
        for t in range(turns):
            rr = R - t * 0.026
            if rr < 0.05:
                break
            out.append(kit.torus("%s_%d_%d" % (name, layer, t), rr, 0.013, P.rope(), major=28, minor=6,
                                 loc=(loc[0], loc[1], loc[2] + 0.013 + layer * 0.024)))
    out.append(P.rope_between(name + "_end", (loc[0] + R, loc[1], loc[2] + 0.02), (loc[0] + R + 0.18, loc[1] - 0.12, loc[2] + 0.013),
                              r=0.013))
    return out


def build_rope_coil():
    return rope_coil("rc", R=0.2, turns=6, layers=3), []


def build_rope_coil_hank():
    """A coiled hank of rope tied round its middle, lying on its side."""
    out = []
    for i in range(9):
        o = kit.torus("loop%d" % i, 0.17, 0.012, P.rope(), major=26, minor=6, rot=(90, 0, i * 4 - 16))
        _xf(o, Matrix.Translation((0, (i - 4) * 0.022, 0.18)))
        out.append(o)
    for s in (-1, 1):
        out.append(kit.torus("tie%d" % s, 0.06, 0.012, P.rope(), loc=(0, 0, 0.18 + s * 0.16), rot=(0, 0, 0), major=12, minor=5))
    return out, []


# --------------------------------------------------------------------------------------------- hide rack

def hide(name, w, h, m, loc, seed=1):
    rnd = random.Random(seed)
    bm = bmesh.new()
    n = 18
    pts = []
    for i in range(n):
        a = 2 * math.pi * i / n
        k = 1.0 + 0.18 * math.sin(a * 4 + seed) + rnd.uniform(-0.06, 0.06)
        pts.append(bm.verts.new((math.cos(a) * w / 2 * k, 0.0, math.sin(a) * h / 2 * k)))
    c = bm.verts.new((0, 0.02, 0))
    for i in range(n):
        bm.faces.new((c, pts[i], pts[(i + 1) % n]))
    rim = [p.co.copy() for p in pts]
    ob = kit._new_obj(name, bm)
    md = ob.modifiers.new("solid", "SOLIDIFY")
    md.thickness = 0.012
    kit._apply(ob, md)
    kit.uv_box(ob, m, "z")
    kit._place(ob, m, loc, (0, 0, 0), smooth=True)
    return ob, rim


def build_hide_rack():
    """A hide stretched on a pole frame, laced with rope, on splayed feet."""
    wd = P.beam()
    objs = []
    for s in (-1, 1):
        objs.append(kit.cyl("pole%d" % s, 0.045, 2.5, wd, loc=(s * 0.7, 0, 1.25), verts=10))
        for t in (-1, 1):
            objs.append(P.rope_between("leg%d%d" % (s, t), (s * 0.7, 0, 0.5), (s * 0.7, t * 0.32, 0.02), r=0.03, m=wd))
    for z in (0.35, 2.35):
        objs.append(kit.cyl("bar%.1f" % z, 0.04, 1.6, wd, loc=(0, 0, z), rot=(0, 90, 0), verts=10))
    for s in (-1, 1):
        objs += P.lashing("lash%d" % s, (s * 0.7, 0, 2.35), 0.05, axis="z", turns=2)
    hd, rim = hide("hide", 1.1, 1.7, kit.mat("hide_leather", "fabric_leather_02", tint=(0.75, 0.55, 0.38)),
                   (0, 0, 1.35), seed=4)
    objs.append(hd)
    for i, p in enumerate(rim[::2]):
        w = Vector((p.x, 0, p.z + 1.35))
        tgt = Vector((math.copysign(0.7, p.x) if abs(p.x) > abs(p.z) * 0.55 else p.x, 0,
                      (2.35 if p.z > 0 else 0.35) if abs(p.z) * 0.55 >= abs(p.x) else p.z + 1.35))
        if (tgt - w).length > 0.03:
            objs.append(P.rope_between("lace%d" % i, w, tgt, r=0.006))
    return objs, []


# ------------------------------------------------------------------------------------------------- tents

def build_tent_aframe():
    """An A-frame canvas tent: ridge pole on two uprights, sagging canvas, a tied-back door flap, guy ropes."""
    objs = []
    L, W, H = 2.0, 1.7, 1.4
    wd = P.beam()
    for s in (-1, 1):
        objs.append(kit.cyl("up%d" % s, 0.03, H + 0.08, wd, loc=(0, s * L / 2, (H + 0.08) / 2), verts=8))
    objs.append(kit.cyl("ridge", 0.028, L + 0.16, wd, loc=(0, 0, H), rot=(90, 0, 0), verts=8))
    bm = bmesh.new()
    nx, ny = 8, 12
    rows = []
    for i in range(nx + 1):
        t = i / nx
        row = []
        for j in range(ny + 1):
            u = j / ny
            y = -L / 2 + L * u
            x = -W / 2 + W * t
            sag = 0.07 * math.sin(u * math.pi) * math.sin(t * math.pi * 2) ** 2
            z = H * (1 - abs(2 * t - 1)) - sag
            if abs(2 * t - 1) > 0.98:
                z = 0.0
            row.append(bm.verts.new((x * (1 - 0.0), y, max(z, 0.0))))
        rows.append(row)
    for i in range(nx):
        for j in range(ny):
            bm.faces.new((rows[i][j], rows[i + 1][j], rows[i + 1][j + 1], rows[i][j + 1]))
    canvas = kit._new_obj("canvas", bm)
    md = canvas.modifiers.new("solid", "SOLIDIFY")
    md.thickness = 0.008
    kit._apply(canvas, md)
    kit.uv_box(canvas, P.canvas(), "y")
    kit._place(canvas, P.canvas(), (0, 0, 0), (0, 0, 0), smooth=True)
    objs.append(canvas)
    # back wall (closed) and a door flap rolled to one side at the front
    objs.append(kit.mesh_from("back", [(-W / 2, L / 2, 0), (W / 2, L / 2, 0), (0, L / 2, H)], [(0, 1, 2)], P.canvas(), solid=0.008))
    objs.append(kit.mesh_from("flap", [(-W / 2, -L / 2, 0), (-0.05, -L / 2, 0), (0, -L / 2, H)], [(0, 1, 2)], P.canvas(),
                              solid=0.008))
    objs.append(kit.cyl("rolled", 0.05, 0.9, P.canvas(), loc=(0.28, -L / 2 - 0.03, 0.55), rot=(0, -32, 0), verts=10))
    for s in (-1, 1):
        for e in (-1, 1):
            a = Vector((s * W / 2 * 0.98, e * L / 2 * 0.9, 0.04))
            stake = Vector((s * (W / 2 + 0.32), e * (L / 2 + 0.25), 0.0))
            objs.append(kit.cyl("stake%d%d" % (s, e), 0.014, 0.18, P.pale_wood(), loc=(stake.x, stake.y, 0.07), verts=6,
                                rot=(e * 10, -s * 10, 0)))
        objs.append(P.rope_between("guy%d" % s, (0, s * (L / 2 + 0.05), H), (0, s * (L / 2 + 0.55), 0.05), r=0.006))
        objs.append(kit.cyl("gstake%d" % s, 0.016, 0.2, P.pale_wood(), loc=(0, s * (L / 2 + 0.56), 0.08), verts=6))
    return objs, []


def build_tent_leanto():
    """A lean-to: a canvas tarp slung from a pole on two forked uprights, pegged down at the back."""
    objs = []
    L = 2.1
    wd = P.beam()
    for s in (-1, 1):
        objs.append(kit.cyl("up%d" % s, 0.035, 1.35, wd, loc=(s * L / 2, -0.55, 0.675), verts=8))
    objs.append(kit.cyl("pole", 0.03, L + 0.3, wd, loc=(0, -0.55, 1.33), rot=(0, 90, 0), verts=8))
    verts = []
    faces = []
    nx, ny = 12, 6
    for i in range(nx + 1):
        for j in range(ny + 1):
            x = -L / 2 + L * i / nx
            t = j / ny
            y = -0.55 + 1.3 * t
            z = 1.33 * (1 - t) - 0.08 * math.sin(t * math.pi) * (0.6 + 0.4 * math.sin(i))
            verts.append((x, y, max(z, 0.0)))
    for i in range(nx):
        for j in range(ny):
            a = i * (ny + 1) + j
            faces.append((a, a + ny + 1, a + ny + 2, a + 1))
    objs.append(kit.mesh_from("tarp", verts, faces, P.canvas(), smooth=True, solid=0.008, grain="x"))
    for i in range(4):
        x = -L / 2 + L * i / 3
        objs.append(kit.cyl("peg%d" % i, 0.014, 0.16, P.pale_wood(), loc=(x, 0.78, 0.06), verts=6))
    return objs, []


# ------------------------------------------------------------------------------------------------ totem

def skull(name, loc, s=1.0, yaw=0, horns=False):
    out = []
    b = P.lathe(name + "_cran", [(0.0, -0.06), (0.07, -0.05), (0.09, 0.0), (0.085, 0.05), (0.05, 0.09), (0.0, 0.1)],
                P.bone(), segments=16, cap_top=True)
    _xf(b, Matrix.Diagonal((1.0, 1.25, 1.0, 1.0)))
    out.append(b)
    snout = kit.box(name + "_snout", (0.08, 0.14, 0.06), P.bone(), loc=(0, -0.12, -0.03), bevel=0.02)
    out.append(snout)
    for e in (-1, 1):
        out.append(kit.cyl(name + "_eye%d" % e, 0.022, 0.03, P.charred(), loc=(e * 0.045, -0.085, 0.02), rot=(90, 0, 0), verts=10))
        if horns:
            prev = Vector((e * 0.07, 0.0, 0.06))
            for k in range(1, 6):
                t = k / 5
                p = Vector((e * (0.07 + 0.16 * t), 0.06 * t, 0.06 + 0.12 * math.sin(t * 2.2)))
                out.append(P.rope_between("%s_h%d_%d" % (name, e, k), prev, p, r=0.022 * (1 - 0.7 * t) + 0.004, m=P.bone()))
                prev = p
    for o in out:
        _xf(o, Matrix.Diagonal((s, s, s, 1.0)))
        _xf(o, Matrix.Rotation(math.radians(yaw), 4, "Z"))
        _xf(o, Matrix.Translation(loc))
    return out


def build_trophy_totem():
    """A warning totem: a crooked pole with animal skulls, a horned skull on top, feathers and rag strips."""
    objs = [P.log("pole", 0.06, 2.3, loc=(0, 0, 1.15))]
    objs.append(P.lathe("mound", [(0.3, 0.0), (0.2, 0.08), (0.0, 0.12)], P.stone(), segments=16))
    objs += skull("top", (0, -0.02, 2.36), s=1.5, horns=True)
    objs += skull("mid", (0, -0.12, 1.75), s=1.1, yaw=0)
    objs += skull("low", (0.02, -0.1, 1.3), s=0.9, yaw=10)
    objs.append(kit.box("cross", (0.75, 0.06, 0.06), P.beam(), loc=(0, 0, 1.95), grain="x"))
    objs += P.lashing("lash", (0, 0, 1.95), 0.07, axis="z", turns=2)
    rnd = random.Random(71)
    for s in (-1, 1):
        for i in range(3):
            objs.append(kit.box("rag%d%d" % (s, i), (0.05, 0.004, rnd.uniform(0.25, 0.4)), P.red_cloth(),
                                loc=(s * (0.3 + i * 0.03), 0, 1.75), rot=(rnd.uniform(-8, 8), 0, 0), bevel=0))
    return objs, []
