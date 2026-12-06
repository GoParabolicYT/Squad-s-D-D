"""env_props models: armoury, dungeon and trophy dressing. Blender coordinates (z up, front = -y)."""
import math
import random

import bmesh
from mathutils import Matrix, Vector

import kit
import parts as P
from models_camp import skull, blanket, _xf, _deform


def spear(name, loc, length=2.1, lean=0.0, yaw=0.0, head="leaf"):
    out = [kit.cyl(name + "_shaft", 0.016, length, P.beam(), loc=(0, 0, length / 2), verts=8, bevel=0.003)]
    if head == "leaf":
        out.append(P.lathe(name + "_head", [(0.018, length), (0.03, length + 0.05), (0.022, length + 0.14), (0.0, length + 0.22)],
                           P.iron(), segments=8))
    else:  # a halberd: axe blade and spike
        out.append(P.lathe(name + "_head", [(0.018, length), (0.016, length + 0.1), (0.0, length + 0.3)], P.iron(), segments=8))
        out.append(kit.mesh_from(name + "_blade", [(0.0, 0, length - 0.02), (0.2, 0, length - 0.06), (0.24, 0, length + 0.1),
                                                   (0.0, 0, length + 0.16)], [(0, 1, 2, 3)], P.iron(), solid=0.012))
    out.append(kit.cyl(name + "_ferrule", 0.019, 0.05, P.iron(), loc=(0, 0, 0.025), verts=8))
    for o in out:
        _xf(o, Matrix.Rotation(math.radians(lean), 4, "X"))
        _xf(o, Matrix.Rotation(math.radians(yaw), 4, "Z"))
        _xf(o, Matrix.Translation(loc))
    return out


# ------------------------------------------------------------------------------------------------ weapon rack

def build_weapon_rack_frame():
    """A free-standing armoury rack: end posts on feet, a notched foot rail and a top rail; two spears and a
    halberd stand in it, and three slots are left for the Poly Haven weapons (anchors slot0..slot2)."""
    wd = P.beam()
    objs = []
    for s in (-1, 1):
        objs.append(kit.box("post%d" % s, (0.09, 0.09, 1.75), wd, loc=(s * 0.85, 0, 0.875 + 0.06), grain="z", bevel=0.012))
        objs.append(kit.box("foot%d" % s, (0.12, 0.56, 0.08), wd, loc=(s * 0.85, 0, 0.04), grain="y", bevel=0.012))
    objs.append(kit.box("toprail", (1.82, 0.12, 0.08), wd, loc=(0, 0.04, 1.6), grain="x", bevel=0.012))
    objs.append(kit.box("midrail", (1.7, 0.08, 0.06), wd, loc=(0, 0.08, 0.95), grain="x", bevel=0.01))
    objs.append(kit.box("footrail", (1.7, 0.22, 0.07), wd, loc=(0, 0.0, 0.16), grain="x", bevel=0.012))
    for i in range(7):
        x = -0.72 + i * 0.24
        objs.append(kit.cyl("peg%d" % i, 0.012, 0.12, P.dark_wood(), loc=(x, -0.06, 1.6), rot=(90, 0, 0), verts=8))
    objs += spear("sp1", (-0.62, 0.0, 0.2), length=1.95, lean=-4)
    objs += spear("sp2", (-0.38, 0.0, 0.2), length=2.0, lean=-3)
    objs += spear("hal", (0.62, 0.0, 0.2), length=1.85, lean=-4, head="halberd")
    anchors = {"slot0": (-0.12, 0.0, 0.2), "slot1": (0.12, 0.0, 0.2), "slot2": (0.36, 0.0, 0.2)}
    return objs, [], anchors


def build_weapon_rack_wall():
    """A low barracks rack: a plank stand with a shelf of shields' pegs and swords hung by the hilt."""
    wd = P.dark_wood()
    objs = []
    objs.append(kit.box("back", (1.7, 0.05, 1.6), P.planks(), loc=(0, 0.2, 0.86), grain="z", bevel=0.008))
    for s in (-1, 1):
        objs.append(kit.box("side%d" % s, (0.07, 0.45, 1.7), wd, loc=(s * 0.86, 0.0, 0.85), grain="z", bevel=0.01))
    objs.append(kit.box("shelf", (1.66, 0.4, 0.04), wd, loc=(0, 0.0, 0.08), grain="x"))
    objs.append(kit.box("rail", (1.66, 0.06, 0.06), wd, loc=(0, 0.08, 1.45), grain="x"))
    for i in range(5):
        x = -0.6 + i * 0.3
        objs += spear("sp%d" % i, (x, 0.05, 0.1), length=1.55 + (i % 2) * 0.12, lean=-2, head="leaf")
    return objs, [], {"slot0": (-0.45, -0.1, 0.1), "slot1": (0.15, -0.1, 0.1), "slot2": (0.45, -0.1, 0.1)}


# ------------------------------------------------------------------------------------------------ armour stand

def build_armor_stand_plate():
    """A wooden armour stand wearing a breastplate, pauldrons, a mail skirt, a red tabard and a nasal helm."""
    wd = P.beam()
    objs = []
    for a in (0, 90):
        objs.append(kit.box("foot%d" % a, (0.6, 0.08, 0.07), wd, loc=(0, 0, 0.035), rot=(0, 0, a), grain="x", bevel=0.01))
    objs.append(kit.box("post", (0.07, 0.07, 1.45), wd, loc=(0, 0, 0.75), grain="z", bevel=0.01))
    objs.append(kit.box("shoulders", (0.46, 0.06, 0.05), wd, loc=(0, 0, 1.38), grain="x", bevel=0.008))
    fe = P.iron()
    plate = P.lathe("plate", [(0.13, 0.95), (0.165, 1.02), (0.18, 1.15), (0.19, 1.27), (0.17, 1.36), (0.08, 1.42)], fe,
                    segments=28, solid=0.008)
    _deform(plate, lambda c: Vector((c.x, c.y * (0.72 if c.y > 0 else 0.62), c.z)))
    objs.append(plate)
    for s in (-1, 1):
        pa = P.lathe("paul%d" % s, [(0.0, 0.0), (0.06, -0.005), (0.1, -0.03), (0.12, -0.07)], fe, segments=16, solid=0.006)
        _xf(pa, Matrix.Translation((s * 0.22, 0, 1.43)))
        objs.append(pa)
    mail = P.lathe("mail", [(0.17, 0.62), (0.155, 0.8), (0.14, 0.97)], kit.mat("mail", "rusty_metal_sheet", tint=(0.45, 0.43, 0.4),
                   rough=0.5, metal=0.7, use_arm=False, normal=2.0), segments=24, solid=0.006)
    _deform(mail, lambda c: Vector((c.x, c.y * 0.78, c.z)))
    objs.append(mail)
    objs.append(kit.box("tabard", (0.26, 0.012, 0.6), P.red_cloth(), loc=(0, -0.14, 0.78), bevel=0.004))
    objs.append(kit.box("belt", (0.36, 0.25, 0.04), P.leather(), loc=(0, 0, 0.95), bevel=0.01))
    helm = P.lathe("helm", [(0.11, 0.0), (0.115, 0.05), (0.1, 0.12), (0.06, 0.17), (0.0, 0.19)], fe, segments=24, solid=0.006,
                   cap_top=True)
    _xf(helm, Matrix.Translation((0, 0, 1.5)))
    objs.append(helm)
    objs.append(kit.box("nasal", (0.025, 0.012, 0.11), fe, loc=(0, -0.112, 1.51), bevel=0.003))
    objs.append(kit.box("head", (0.12, 0.14, 0.12), wd, loc=(0, 0, 1.52), bevel=0.03))
    return objs, []


def build_armor_stand_leather():
    """A stand wearing a leather jerkin with studs and a fur mantle, a round shield leaning against it."""
    wd = P.dark_wood()
    objs = []
    for a in (0, 90):
        objs.append(kit.box("foot%d" % a, (0.56, 0.08, 0.07), wd, loc=(0, 0, 0.035), rot=(0, 0, a), grain="x", bevel=0.01))
    objs.append(kit.box("post", (0.07, 0.07, 1.42), wd, loc=(0, 0, 0.74), grain="z", bevel=0.01))
    objs.append(kit.box("shoulders", (0.44, 0.06, 0.05), wd, loc=(0, 0, 1.36), grain="x", bevel=0.008))
    jer = P.lathe("jerkin", [(0.16, 0.72), (0.17, 0.9), (0.18, 1.1), (0.19, 1.25), (0.16, 1.36), (0.07, 1.4)], P.leather(),
                  segments=26, solid=0.01)
    _deform(jer, lambda c: Vector((c.x, c.y * 0.7, c.z)))
    objs.append(jer)
    for i in range(10):
        a = (i / 9 - 0.5) * 1.2
        objs.append(kit.cyl("stud%d" % i, 0.008, 0.008, P.brass(), loc=(0.16 * math.sin(a), -0.13 * math.cos(a), 1.0 + (i % 3) * 0.1),
                            rot=(90, 0, 0), verts=8))
    mantle = P.lathe("mantle", [(0.25, 1.28), (0.2, 1.36), (0.1, 1.42)], P.fur(), segments=24, solid=0.03)
    _deform(mantle, lambda c: Vector((c.x, c.y * 0.75, c.z)))
    objs.append(mantle)
    sh = P.lathe("shield", [(0.0, 0.03), (0.3, 0.0), (0.32, 0.0)], P.planks(), segments=28, solid=0.02)
    objs.append(sh)
    objs.append(kit.torus("rim", 0.32, 0.012, P.iron(), major=32))
    objs.append(kit.cyl("boss", 0.07, 0.05, P.iron(), loc=(0, 0, 0.04), r2=0.04, verts=16))
    for o in objs[-3:]:
        _xf(o, Matrix.Rotation(math.radians(78), 4, "X"))
        _xf(o, Matrix.Translation((0.05, -0.27, 0.32)))
    return objs, []


# ---------------------------------------------------------------------------------------------- strongbox

def build_strongbox_oak():
    """An oak strongbox bound in iron: bands, corner brackets, studs, a hasp and a padlock."""
    fe = P.dark_iron()
    W, D, H = 0.78, 0.5, 0.42
    objs = [kit.box("body", (W, D, H * 0.72), P.dark_wood(), loc=(0, 0, H * 0.36), bevel=0.012, grain="x"),
            kit.box("lid", (W + 0.01, D + 0.01, H * 0.26), P.dark_wood(), loc=(0, 0, H * 0.72 + H * 0.13), bevel=0.02, grain="x")]
    for x in (-W * 0.32, 0.0, W * 0.32):
        objs.append(kit.box("band%.2f" % x, (0.05, D + 0.02, H + 0.015), fe, loc=(x, 0, H / 2), bevel=0.005))
        objs.append(kit.box("bandt%.2f" % x, (0.05, D + 0.02, 0.012), fe, loc=(x, 0, H + 0.003), bevel=0.003))
    for sx in (-1, 1):
        for sy in (-1, 1):
            objs.append(kit.box("corner%d%d" % (sx, sy), (0.07, 0.07, H + 0.012), fe, loc=(sx * W / 2, sy * D / 2, H / 2), bevel=0.006))
        objs.append(kit.torus("handle%d" % sx, 0.05, 0.008, fe, loc=(sx * (W / 2 + 0.012), 0, H * 0.55), rot=(0, 90, 0),
                              major=14, minor=5))
    for i in range(8):
        objs.append(kit.cyl("stud%d" % i, 0.009, 0.01, P.iron(), loc=(-W * 0.32 + (i % 3) * W * 0.32, -D / 2 - 0.012, 0.06 + (i // 3) * 0.12),
                            rot=(90, 0, 0), verts=8))
    objs.append(kit.box("hasp", (0.06, 0.012, 0.12), fe, loc=(0.12, -D / 2 - 0.01, H * 0.68), bevel=0.004))
    objs.append(kit.box("lock", (0.07, 0.035, 0.08), P.brass(), loc=(0.12, -D / 2 - 0.035, H * 0.58), bevel=0.01))
    objs.append(kit.torus("shackle", 0.022, 0.006, P.iron(), loc=(0.12, -D / 2 - 0.035, H * 0.65), rot=(90, 0, 0), major=12, minor=5))
    return objs, []


def build_strongbox_iron():
    """An all-iron coffer with riveted seams and a domed lid."""
    fe = P.iron()
    W, D, H = 0.66, 0.42, 0.3
    objs = [kit.box("body", (W, D, H), fe, loc=(0, 0, H / 2), bevel=0.01)]
    lid = P.lathe("lid", [(0.0, 0.0), (1.0, 0.0), (1.0, 0.02), (0.9, 0.08), (0.5, 0.12), (0.0, 0.13)], fe, segments=24)
    _xf(lid, Matrix.Diagonal((W / 2 + 0.01, D / 2 + 0.01, 1.0, 1.0)))
    _xf(lid, Matrix.Translation((0, 0, H)))
    objs.append(lid)
    for sx in (-1, 1):
        for i in range(5):
            objs.append(kit.cyl("riv%d%d" % (sx, i), 0.008, 0.008, P.dark_iron(), loc=(sx * (W / 2 - 0.03), -D / 2 - 0.004, 0.04 + i * 0.055),
                                rot=(90, 0, 0), verts=8))
    objs.append(kit.box("plate", (0.12, 0.012, 0.1), P.brass(), loc=(0, -D / 2 - 0.006, H * 0.7), bevel=0.004))
    objs.append(kit.cyl("keyhole", 0.008, 0.01, P.charred(), loc=(0, -D / 2 - 0.013, H * 0.7), rot=(90, 0, 0), verts=8))
    return objs, []


# ------------------------------------------------------------------------------------------------ arrows

def arrow(name, loc, length=0.75, lean=(0, 0), yaw=0):
    out = [kit.cyl(name + "_s", 0.005, length, P.pale_wood(), loc=(0, 0, length / 2), verts=6, bevel=0)]
    out.append(P.lathe(name + "_h", [(0.006, length), (0.011, length + 0.01), (0.0, length + 0.05)], P.iron(), segments=6))
    for k in range(3):
        a = k * 120
        f = kit.mesh_from(name + "_f%d" % k, [(0.005, 0, 0.03), (0.03, 0, 0.05), (0.03, 0, 0.14), (0.005, 0, 0.15)],
                          [(0, 1, 2, 3)], kit.mat("fletch", "hessian_230", tint=(0.75, 0.72, 0.66), use_diffuse=False,
                                                  double_sided=True), solid=0.002)
        _xf(f, Matrix.Rotation(math.radians(a), 4, "Z"))
        out.append(f)
    for o in out:
        _xf(o, Matrix.Rotation(math.radians(lean[0]), 4, "X"))
        _xf(o, Matrix.Rotation(math.radians(lean[1]), 4, "Y"))
        _xf(o, Matrix.Rotation(math.radians(yaw), 4, "Z"))
        _xf(o, Matrix.Translation(loc))
    return out


def open_barrel(name, r=0.27, h=0.8, loc=(0, 0, 0)):
    prof = [(r * 0.88, 0.0), (r * 0.97, h * 0.2), (r, h * 0.5), (r * 0.97, h * 0.8), (r * 0.88, h)]
    out = [P.lathe(name + "_staves", prof, kit.mat("barrel_wood", "medieval_wood", tint=(0.8, 0.66, 0.5)), segments=24, solid=0.022)]
    out.append(kit.cyl(name + "_bottom", r * 0.86, 0.03, P.dark_wood(), loc=(0, 0, 0.06), verts=24, bevel=0.004))
    for t in (0.06, 0.27, 0.73, 0.94):
        rr = [p for p in prof]
        z = h * t
        # radius at z by the profile
        k = min(range(len(prof) - 1), key=lambda i: abs((prof[i][1] + prof[i + 1][1]) / 2 - z))
        rad = prof[k][0] + (prof[k + 1][0] - prof[k][0]) * ((z - prof[k][1]) / max(prof[k + 1][1] - prof[k][1], 1e-4))
        out.append(kit.torus(name + "_hoop%.2f" % t, rad + 0.004, 0.006, P.dark_iron(), loc=(0, 0, z), major=32, minor=4))
    for o in out:
        _xf(o, Matrix.Translation(loc))
    return out


def build_arrow_barrel():
    """An open barrel bristling with arrows."""
    objs = open_barrel("b")
    rnd = random.Random(81)
    for i in range(26):
        a = rnd.uniform(0, 2 * math.pi)
        d = rnd.uniform(0, 0.17)
        objs += arrow("a%d" % i, (d * math.cos(a), d * math.sin(a), 0.1), length=rnd.uniform(0.72, 0.8),
                      lean=(rnd.uniform(-9, 9), rnd.uniform(-9, 9)), yaw=rnd.uniform(0, 360))
    return objs, []


def build_arrow_bundle():
    """A sheaf of arrows tied with twine, lying in a basket or on a table (kit part)."""
    objs = []
    rnd = random.Random(83)
    for i in range(18):
        a = rnd.uniform(0, 2 * math.pi)
        d = rnd.uniform(0, 0.06)
        objs += arrow("a%d" % i, (d * math.cos(a), d * math.sin(a), 0.0), length=0.75, lean=(rnd.uniform(-4, 4), rnd.uniform(-4, 4)))
    objs.append(kit.torus("tie", 0.07, 0.006, P.rope(), loc=(0, 0, 0.35), major=16, minor=5))
    return objs, []


# ------------------------------------------------------------------------------------------------ junk throne

def build_junk_throne():
    """A goblin chieftain's throne of looted junk: a crate dais, a seat of mismatched planks, a ragged high back
    with a horned skull, nailed-on shields, a fur draped over the seat, a crude standard and spilled coins."""
    objs = []
    rnd = random.Random(91)
    # dais of planks
    objs.append(kit.box("dais", (1.6, 1.3, 0.22), P.planks(), loc=(0, 0.05, 0.11), bevel=0.02, grain="x"))
    for i in range(6):
        objs.append(kit.box("dplank%d" % i, (1.64, 0.2, 0.03), P.beam(), loc=(0, -0.55 + i * 0.22, 0.235),
                            rot=(0, rnd.uniform(-1.5, 1.5), rnd.uniform(-2, 2)), bevel=0.006, grain="x"))
    # seat block: two crates side by side under a plank seat
    for s in (-1, 1):
        objs.append(kit.box("crate%d" % s, (0.48, 0.6, 0.42), kit.mat("crate_wood", "medieval_wood", tint=(0.85, 0.72, 0.56)),
                            loc=(s * 0.25, 0.1, 0.46), rot=(0, 0, s * 3), bevel=0.015))
        objs.append(kit.box("crateband%d" % s, (0.5, 0.62, 0.05), P.dark_iron(), loc=(s * 0.25, 0.1, 0.55), rot=(0, 0, s * 3), bevel=0.005))
    objs.append(kit.box("seat", (1.08, 0.66, 0.06), P.dark_wood(), loc=(0, 0.06, 0.7), bevel=0.012, grain="x"))
    # arms: crooked poles
    for s in (-1, 1):
        objs.append(P.log("armpost%d" % s, 0.045, 0.5, loc=(s * 0.56, -0.18, 0.92)))
        objs.append(P.log("armrest%d" % s, 0.04, 0.68, loc=(s * 0.56, 0.06, 1.15), rot=(90, 0, 0)))
        objs.append(skull("armsk%d" % s, (s * 0.56, -0.3, 1.2), s=0.6, horns=False)[0])
    # high back of uneven planks
    for i in range(7):
        x = -0.48 + i * 0.16
        hgt = rnd.uniform(1.15, 1.55) - abs(x) * 0.5
        objs.append(kit.box("back%d" % i, (0.15, 0.04, hgt), P.beam(), loc=(x, 0.38, 0.73 + hgt / 2),
                            rot=(rnd.uniform(-4, 2), rnd.uniform(-3, 3), 0), bevel=0.008, grain="z"))
    for z in (1.05, 1.55):
        objs.append(kit.box("brace%.2f" % z, (1.1, 0.05, 0.08), P.dark_wood(), loc=(0, 0.33, z), rot=(0, rnd.uniform(-4, 4), 0),
                            grain="x"))
        for i in range(5):
            objs.append(kit.cyl("nail%.2f%d" % (z, i), 0.008, 0.012, P.iron(), loc=(-0.4 + i * 0.2, 0.3, z), rot=(90, 0, 0), verts=6))
    objs += skull("crown", (0, 0.3, 2.12), s=1.7, horns=True)
    # round shields nailed to the back
    for s, (x, z) in ((-1, (-0.42, 1.65)), (1, (0.45, 1.5))):
        sh = [P.lathe("sh%d" % s, [(0.0, 0.025), (0.26, 0.0), (0.27, 0.0)], P.planks(), segments=24, solid=0.018),
              kit.torus("shr%d" % s, 0.27, 0.01, P.iron(), major=28),
              kit.cyl("shb%d" % s, 0.06, 0.04, P.iron(), loc=(0, 0, 0.03), r2=0.035, verts=14)]
        for o in sh:
            _xf(o, Matrix.Rotation(math.radians(90 + s * 8), 4, "X"))
            _xf(o, Matrix.Rotation(math.radians(s * 12), 4, "Y"))
            _xf(o, Matrix.Translation((x, 0.42, z)))
        objs += sh
    # fur over the seat
    fur = blanket("fur", 0.95, 1.1, P.fur(), seed=93, thick=0.04, wav=0.03)
    _deform(fur, lambda c: Vector((c.x, c.y, c.z + (0.0 if c.y > -0.2 else -(c.y + 0.2) * 0.9))))
    _xf(fur, Matrix.Translation((0, 0.05, 0.71)))
    objs.append(fur)
    # a crude standard: pole with a rag banner and a small skull
    objs.append(P.log("stdpole", 0.03, 2.2, loc=(0.72, 0.42, 1.1 + 0.22)))
    objs.append(kit.box("rag", (0.32, 0.01, 0.5), P.red_cloth(), loc=(0.9, 0.42, 1.95), rot=(0, 4, 0), bevel=0))
    # spilled coins and a chest-like crate in front
    objs += P.coin_pile("coins", 0.25, 0.08, loc=(-0.48, -0.42, 0.25), seed=95, coins=24)
    return objs, []


# ------------------------------------------------------------------------------------------------- coffins

def build_coffin_wood():
    """A tapered six-sided wooden coffin with a raised lid and iron handles."""
    L, W, H = 1.95, 0.62, 0.42
    shoulder = 0.52
    pts = [(-W * 0.3, -L / 2), (W * 0.3, -L / 2), (W / 2, -L / 2 + L * (1 - shoulder) * 0.5), (W * 0.38, L / 2),
           (-W * 0.38, L / 2), (-W / 2, -L / 2 + L * (1 - shoulder) * 0.5)]
    # the head is +y (back), the feet narrower at -y? keep the classic outline: wide at the shoulders
    pts = [(x, -y) for (x, y) in pts]
    verts = [(x, y, 0.0) for x, y in pts] + [(x, y, H * 0.78) for x, y in pts]
    n = len(pts)
    faces = [tuple(range(n))[::-1], tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    body = kit.mesh_from("body", verts, faces, kit.mat("coffin_wood", "medieval_wood", tint=(0.62, 0.5, 0.4)), bevel=0.012, grain="y")
    lv = [(x * 1.04, y * 1.02, H * 0.78) for x, y in pts] + [(x * 0.9, y * 0.94, H) for x, y in pts]
    lid = kit.mesh_from("lid", lv, faces, P.dark_wood(), bevel=0.01, grain="y")
    objs = [body, lid]
    for s in (-1, 1):
        for t in (-0.45, 0.25):
            objs.append(kit.torus("hd%d%.2f" % (s, t), 0.04, 0.008, P.dark_iron(), loc=(s * W * 0.47, t, H * 0.45),
                                  rot=(0, 90, 0), major=12, minor=5))
    objs.append(kit.box("cross1", (0.05, 0.6, 0.012), P.iron(), loc=(0, 0.05, H + 0.006)))
    objs.append(kit.box("cross2", (0.3, 0.05, 0.012), P.iron(), loc=(0, -0.08, H + 0.006)))
    return objs, []


def build_coffin_open():
    """A plain plank coffin with its lid slid askew, nails standing proud."""
    L, W, H = 1.9, 0.58, 0.4
    wd = kit.mat("coffin_wood", "medieval_wood", tint=(0.62, 0.5, 0.4))
    objs = [kit.box("floor", (W, L, 0.04), wd, loc=(0, 0, 0.02), grain="y")]
    for s in (-1, 1):
        objs.append(kit.box("side%d" % s, (0.035, L, H), wd, loc=(s * (W / 2 - 0.0175), 0, H / 2), grain="y", bevel=0.006))
        objs.append(kit.box("end%d" % s, (W - 0.07, 0.035, H), wd, loc=(0, s * (L / 2 - 0.0175), H / 2), grain="x", bevel=0.006))
    lid = kit.box("lid", (W + 0.03, L + 0.02, 0.035), P.dark_wood(), loc=(0, 0, 0), grain="y", bevel=0.006)
    _xf(lid, Matrix.Rotation(math.radians(6), 4, "Z"))
    _xf(lid, Matrix.Rotation(math.radians(-6), 4, "Y"))
    _xf(lid, Matrix.Translation((0.12, -0.1, H + 0.03)))
    objs.append(lid)
    return objs, []


def build_sarcophagus():
    """A stone sarcophagus on a plinth, its lid carved with a sword and a border."""
    st = P.block_stone()
    objs = [kit.box("plinth", (1.4, 2.3, 0.14), st, loc=(0, 0, 0.07), bevel=0.02, grain="y"),
            kit.box("chest", (1.12, 2.06, 0.72), st, loc=(0, 0, 0.14 + 0.36), bevel=0.02, grain="y"),
            kit.box("band", (1.18, 2.12, 0.08), st, loc=(0, 0, 0.82), bevel=0.02, grain="y"),
            kit.box("lid", (1.2, 2.16, 0.16), st, loc=(0, 0, 0.94), bevel=0.04, grain="y", taper=(0.9, 0.95))]
    objs.append(kit.box("blade", (0.08, 1.2, 0.03), st, loc=(0, 0.1, 1.035), bevel=0.012, grain="y"))
    objs.append(kit.box("guard", (0.42, 0.07, 0.04), st, loc=(0, -0.52, 1.04), bevel=0.012))
    objs.append(kit.box("grip", (0.06, 0.24, 0.035), st, loc=(0, -0.68, 1.035), bevel=0.012, grain="y"))
    objs.append(kit.cyl("pommel", 0.05, 0.04, st, loc=(0, -0.83, 1.04), verts=12, bevel=0.012))
    for s in (-1, 1):
        for i in range(3):
            objs.append(kit.box("panel%d%d" % (s, i), (0.02, 0.5, 0.42), st, loc=(s * 0.565, -0.62 + i * 0.62, 0.5), bevel=0.01))
    return objs, []


# ---------------------------------------------------------------------------------------------- traps etc.

def build_cell_bars():
    """A wall of iron bars in a timber-and-iron frame, with a barred door, hinges and a lock."""
    fe = P.iron()
    W, H = 2.95, 2.35
    objs = [kit.box("sill", (W, 0.16, 0.08), P.block_stone(), loc=(0, 0, 0.04), bevel=0.01),
            kit.box("lintel", (W, 0.12, 0.1), fe, loc=(0, 0, H - 0.05), bevel=0.01)]
    for s in (-1, 1):
        objs.append(kit.box("jamb%d" % s, (0.1, 0.12, H), fe, loc=(s * (W / 2 - 0.05), 0, H / 2), bevel=0.01))
    for z in (0.12, 1.2):
        objs.append(kit.box("cross%.1f" % z, (W - 0.2, 0.05, 0.04), fe, loc=(0, 0, z), bevel=0.005))
    n = 18
    for i in range(n):
        x = -W / 2 + 0.16 + i * (W - 0.32) / (n - 1)
        if 0.25 < x < 1.15:
            continue
        objs.append(kit.cyl("bar%d" % i, 0.018, H - 0.18, fe, loc=(x, 0, (H - 0.18) / 2 + 0.08), verts=10))
    # door
    for z in (0.14, H - 0.2, 1.2):
        objs.append(kit.box("dh%.1f" % z, (0.86, 0.05, 0.05), fe, loc=(0.7, -0.04, z), bevel=0.006))
    for x in (0.28, 1.12):
        objs.append(kit.box("dv%.2f" % x, (0.05, 0.05, H - 0.32), fe, loc=(x, -0.04, (H - 0.06) / 2), bevel=0.006))
    for i in range(5):
        objs.append(kit.cyl("db%d" % i, 0.016, H - 0.36, fe, loc=(0.38 + i * 0.16, -0.04, (H - 0.06) / 2), verts=10))
    for z in (0.4, 1.8):
        objs.append(kit.cyl("hinge%.1f" % z, 0.025, 0.12, fe, loc=(1.16, -0.03, z), verts=10))
    objs.append(kit.box("lockbox", (0.12, 0.06, 0.16), P.dark_iron(), loc=(0.3, -0.08, 1.1), bevel=0.01))
    return objs, []


def build_spike_trap():
    """A sunken spike trap: an iron-bound frame round a pit floor bristling with spikes."""
    objs = [kit.box("floor", (1.35, 1.35, 0.03), P.charred(), loc=(0, 0, 0.015))]
    for s in (-1, 1):
        objs.append(kit.box("fx%d" % s, (1.45, 0.08, 0.06), P.beam(), loc=(0, s * 0.685, 0.03), grain="x", bevel=0.01))
        objs.append(kit.box("fy%d" % s, (0.08, 1.3, 0.06), P.beam(), loc=(s * 0.685, 0, 0.03), grain="y", bevel=0.01))
    rnd = random.Random(101)
    for i in range(7):
        for j in range(7):
            x = -0.54 + i * 0.18 + rnd.uniform(-0.02, 0.02)
            y = -0.54 + j * 0.18 + rnd.uniform(-0.02, 0.02)
            h = rnd.uniform(0.16, 0.24)
            objs.append(kit.cyl("sp%d%d" % (i, j), 0.016, h, P.rust_iron(), loc=(x, y, 0.03 + h / 2), r2=0.0, verts=6, bevel=0))
    return objs, []


def build_lever():
    """A floor lever: an iron housing on a stone block, a long arm with a wooden grip and a chain to the floor."""
    objs = [kit.box("block", (0.3, 0.3, 0.32), P.block_stone(), loc=(0, 0, 0.16), bevel=0.02),
            kit.box("housing", (0.16, 0.2, 0.16), P.dark_iron(), loc=(0, 0, 0.4), bevel=0.012),
            kit.box("slot", (0.03, 0.16, 0.02), P.charred(), loc=(0, 0, 0.48))]
    arm = [kit.cyl("arm", 0.02, 0.95, P.iron(), loc=(0, 0, 0.475), verts=10),
           kit.cyl("grip", 0.03, 0.2, P.dark_wood(), loc=(0, 0, 0.95), verts=12, bevel=0.01)]
    for o in arm:
        _xf(o, Matrix.Rotation(math.radians(-22), 4, "X"))
        _xf(o, Matrix.Translation((0, 0, 0.44)))
    objs += arm
    objs += P.chain("ch", (0.09, 0.0, 0.36), (0.12, 0.04, 0.33), P.iron(), link=0.045)
    return objs, []


def build_trapdoor():
    """A plank trapdoor flush in a timber frame, with iron straps and a ring pull."""
    objs = []
    for s in (-1, 1):
        objs.append(kit.box("fx%d" % s, (1.4, 0.1, 0.05), P.beam(), loc=(0, s * 0.65, 0.025), grain="x", bevel=0.008))
        objs.append(kit.box("fy%d" % s, (0.1, 1.2, 0.05), P.beam(), loc=(s * 0.65, 0, 0.025), grain="y", bevel=0.008))
    for i in range(6):
        objs.append(kit.box("pl%d" % i, (0.2, 1.18, 0.04), P.planks(), loc=(-0.5 + i * 0.2, 0, 0.02), grain="y", bevel=0.006))
    for y in (-0.35, 0.35):
        objs.append(kit.box("strap%.2f" % y, (1.18, 0.07, 0.012), P.dark_iron(), loc=(0, y, 0.045), bevel=0.003))
        objs.append(kit.cyl("hinge%.2f" % y, 0.022, 0.12, P.dark_iron(), loc=(0.64, y, 0.05), rot=(90, 0, 0), verts=10))
    objs.append(kit.box("plate", (0.1, 0.1, 0.012), P.dark_iron(), loc=(-0.45, 0, 0.045)))
    objs.append(kit.torus("ring", 0.06, 0.009, P.dark_iron(), loc=(-0.45, -0.05, 0.05), rot=(0, 0, 0), major=16, minor=5))
    return objs, []


def build_pit_trap():
    """An open pit: a ragged black hole edged with broken boards and loose earth."""
    objs = [P.lathe("hole", [(0.62, 0.0), (0.5, 0.005), (0.0, 0.006)], kit.mat("pit_dark", None, tint=(0.01, 0.01, 0.01), rough=1.0),
                    segments=24)]
    rnd = random.Random(111)
    for i in range(10):
        a = 2 * math.pi * i / 10 + rnd.uniform(-0.1, 0.1)
        r = 0.6
        objs.append(kit.box("board%d" % i, (rnd.uniform(0.25, 0.4), 0.1, 0.025), P.planks(),
                            loc=(r * math.cos(a), r * math.sin(a), 0.03), rot=(rnd.uniform(-6, 6), rnd.uniform(-8, 8), math.degrees(a) + 90),
                            bevel=0.004, grain="x"))
    for i in range(12):
        a = rnd.uniform(0, 2 * math.pi)
        objs.append(P.rock("dirt%d" % i, (0.08, 0.07, 0.04), loc=(0.72 * math.cos(a), 0.72 * math.sin(a), 0.012),
                           m=kit.mat("earth", "plaster_grey_04", tint=(0.3, 0.24, 0.18), use_arm=False, rough=0.95), seed=i))
    return objs, []


def long_bone(name, length, loc, rot, r=0.016):
    b = P.lathe(name, [(0.0, -length / 2 - 0.01), (r * 1.9, -length / 2 + 0.012), (r * 1.2, -length / 2 + 0.05), (r, 0.0),
                       (r * 1.2, length / 2 - 0.05), (r * 1.9, length / 2 - 0.012), (0.0, length / 2 + 0.01)], P.bone(), segments=10)
    _xf(b, Matrix.Rotation(math.radians(rot[0]), 4, "X"))
    _xf(b, Matrix.Rotation(math.radians(rot[2]), 4, "Z"))
    _xf(b, Matrix.Translation(loc))
    return b


def build_bones_scatter():
    """Scattered remains: a skull, long bones, ribs and a jaw."""
    objs = skull("sk", (0.1, -0.1, 0.07), s=0.9, yaw=30)
    rnd = random.Random(121)
    for i in range(7):
        objs.append(long_bone("lb%d" % i, rnd.uniform(0.3, 0.45), (rnd.uniform(-0.5, 0.45), rnd.uniform(-0.45, 0.45), 0.02),
                              (90, 0, rnd.uniform(0, 180))))
    for i in range(6):
        prev = None
        cx, cy = rnd.uniform(-0.3, 0.1), rnd.uniform(0.05, 0.35)
        for k in range(6):
            t = k / 5
            p = Vector((cx + 0.22 * math.sin(t * 2.2), cy + i * 0.05 + 0.08 * math.cos(t * 2.2), 0.012))
            if prev is not None:
                objs.append(P.rope_between("rib%d_%d" % (i, k), prev, p, r=0.007, m=P.bone()))
            prev = p
    return objs, []


# ------------------------------------------------------------------------------------------------ banners

def banner_cloth(name, w, h, loc, seed=1, swallow=True):
    rnd = random.Random(seed)
    verts = []
    faces = []
    nx, nz = 6, 12
    for i in range(nx + 1):
        for j in range(nz + 1):
            x = -w / 2 + w * i / nx
            z = -h * j / nz
            if swallow and j == nz:
                z += h * 0.18 * (1 - abs(2 * i / nx - 1))
            y = 0.02 * math.sin(i * 1.3 + j * 0.6 + seed) + 0.015 * math.sin(j * 1.7)
            verts.append((x, y, z))
    for i in range(nx):
        for j in range(nz):
            a = i * (nz + 1) + j
            faces.append((a, a + 1, a + nz + 2, a + nz + 1))
    return kit.mesh_from(name, verts, faces, P.red_cloth(), loc=loc, smooth=True, solid=0.006, grain="z")


def build_banner_standard():
    """A war standard: a pole in a cross-footed base, a crossbar and a long swallow-tailed banner."""
    wd = P.dark_wood()
    objs = []
    for a in (0, 90):
        objs.append(kit.box("foot%d" % a, (0.6, 0.08, 0.08), wd, loc=(0, 0, 0.04), rot=(0, 0, a), grain="x", bevel=0.012))
    objs.append(kit.cyl("pole", 0.03, 2.55, wd, loc=(0, 0, 1.3), verts=10))
    objs.append(P.lathe("finial", [(0.03, 2.57), (0.045, 2.6), (0.03, 2.66), (0.0, 2.72)], P.brass(), segments=12))
    objs.append(kit.cyl("bar", 0.018, 0.66, wd, loc=(0, -0.03, 2.42), rot=(0, 90, 0), verts=8))
    objs.append(banner_cloth("cloth", 0.58, 1.3, (0, -0.045, 2.41), seed=3))
    for s in (-1, 1):
        objs.append(kit.cyl("cap%d" % s, 0.025, 0.04, P.brass(), loc=(s * 0.34, -0.03, 2.42), rot=(0, 90, 0), verts=10))
    return objs, []


def build_banner_hanging():
    """A square heraldic banner hung from a T-stand on a weighted base, gold-fringed."""
    wd = P.beam()
    objs = [P.lathe("base", [(0.26, 0.0), (0.24, 0.06), (0.1, 0.09), (0.05, 0.12)], P.block_stone(), segments=20)]
    objs.append(kit.cyl("pole", 0.028, 2.3, wd, loc=(0, 0, 1.2), verts=10))
    objs.append(kit.cyl("bar", 0.02, 0.7, wd, loc=(0, -0.03, 2.25), rot=(0, 90, 0), verts=8))
    objs.append(banner_cloth("cloth", 0.62, 1.0, (0, -0.045, 2.24), seed=5, swallow=False))
    objs.append(kit.box("fringe", (0.64, 0.02, 0.05), P.gold(), loc=(0, -0.05, 1.22), bevel=0.004))
    return objs, []


# ------------------------------------------------------------------------------------------------ ladder

def build_ladder():
    """A heavy wooden ladder: two adzed rails and pegged rungs, leaning slightly back."""
    wd = P.beam()
    objs = []
    H = 2.9
    for s in (-1, 1):
        objs.append(kit.box("rail%d" % s, (0.07, 0.09, H), wd, loc=(s * 0.24, 0, H / 2), grain="z", bevel=0.01))
    for i in range(9):
        z = 0.25 + i * 0.3
        objs.append(kit.cyl("rung%d" % i, 0.022, 0.56, P.pale_wood(), loc=(0, 0, z), rot=(0, 90, 0), verts=10))
    for o in objs:
        _xf(o, Matrix.Rotation(math.radians(-9), 4, "X"))
    return objs, []


def build_ladder_rope():
    """A rope ladder with wooden rungs, coiled at the foot (it hangs from a hatch above)."""
    objs = []
    H = 2.8
    for s in (-1, 1):
        objs.append(P.rope_between("side%d" % s, (s * 0.2, 0, 0.12), (s * 0.2, 0, H), r=0.014))
    for i in range(8):
        objs.append(kit.cyl("rung%d" % i, 0.018, 0.46, P.pale_wood(), loc=(0, 0, 0.45 + i * 0.32), rot=(0, 90, 0), verts=8))
    for i in range(3):
        objs.append(kit.torus("coil%d" % i, 0.18 - i * 0.03, 0.014, P.rope(), loc=(0.05, -0.1, 0.014 + i * 0.026), major=24, minor=5))
    return objs, []


# ------------------------------------------------------------------------------------------------- trophies

def plaque_stand(name, w=0.7, h=0.62, top=1.42):
    """A shield-shaped plaque on a post with a foot and a back strut (the table's trophy stand)."""
    wd = P.dark_wood()
    objs = [kit.box(name + "_foot", (0.55, 0.36, 0.05), wd, loc=(0, 0.06, 0.025), bevel=0.01),
            kit.box(name + "_post", (0.07, 0.07, top - h * 0.5), wd, loc=(0, 0.12, (top - h * 0.5) / 2), grain="z", bevel=0.01),
            kit.box(name + "_strut", (0.05, 0.05, 0.42), wd, loc=(0, 0.25, 0.2), rot=(-35, 0, 0), grain="z")]
    pts = [(-w / 2, top), (w / 2, top), (w / 2, top - h * 0.6), (0.0, top - h), (-w / 2, top - h * 0.6)]
    verts = [(x, 0.0, z) for x, z in pts] + [(x, 0.05, z) for x, z in pts]
    n = len(pts)
    faces = [tuple(range(n)), tuple(range(n, 2 * n))[::-1]] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    objs.append(kit.mesh_from(name + "_plaque", verts, faces, P.dark_wood(), loc=(0, 0.06, 0), bevel=0.012, grain="z"))
    return objs


def build_trophy_plaque():
    """The bare plaque stand that the shield and crossed axes hang on (kit part, anchor 'face')."""
    objs = plaque_stand("pl", w=0.9, h=0.8, top=1.42)
    return objs, [], {"face": (0, 0.04, 1.05)}


def build_skull_trophy():
    """A great horned monster skull on a plaque stand."""
    objs = plaque_stand("pl", w=0.72, h=0.7, top=1.45)
    objs += skull("sk", (0, -0.12, 1.12), s=2.6, horns=True)
    objs.append(kit.box("jaw", (0.2, 0.3, 0.05), P.bone(), loc=(0, -0.34, 0.96), rot=(14, 0, 0), bevel=0.02))
    for s in (-1, 1):
        objs.append(kit.cyl("tusk%d" % s, 0.022, 0.16, P.bone(), loc=(s * 0.08, -0.42, 0.96), r2=0.0, rot=(-160, 0, s * 10), verts=8))
    return objs, []


def antler(name, side, base, s=1.0):
    out = []
    pts = [Vector((0, 0, 0)), Vector((0.08, 0.02, 0.12)), Vector((0.18, 0.06, 0.25)), Vector((0.24, 0.05, 0.42)),
           Vector((0.22, 0.02, 0.58))]
    for i in range(len(pts) - 1):
        a = Vector((side * pts[i].x, pts[i].y, pts[i].z)) * s + base
        b = Vector((side * pts[i + 1].x, pts[i + 1].y, pts[i + 1].z)) * s + base
        out.append(P.rope_between("%s_%d" % (name, i), a, b, r=(0.022 - i * 0.003) * s, m=P.antler() if i < 2 else P.bone()))
    for k, (i, d) in enumerate(((1, (0.02, -0.12, 0.12)), (2, (0.1, -0.06, 0.18)), (3, (-0.06, -0.04, 0.16)), (3, (0.12, 0.0, 0.12)))):
        a = Vector((side * pts[i].x, pts[i].y, pts[i].z)) * s + base
        b = a + Vector((side * d[0], d[1], d[2])) * s
        out.append(P.rope_between("%s_t%d" % (name, k), a, b, r=0.012 * s, m=P.bone()))
    return out


def build_hunting_trophy():
    """A stag's antlers on a carved shield plaque, mounted on a stand."""
    objs = plaque_stand("pl", w=0.55, h=0.62, top=1.3)
    head = P.lathe("skullcap", [(0.0, 0.0), (0.08, 0.02), (0.09, 0.08), (0.05, 0.13), (0.0, 0.14)], P.bone(), segments=14, cap_top=True)
    _xf(head, Matrix.Rotation(math.radians(70), 4, "X"))
    _xf(head, Matrix.Translation((0, -0.0, 1.0)))
    objs.append(head)
    for s in (-1, 1):
        objs += antler("ant%d" % s, s, Vector((s * 0.05, -0.08, 1.08)), s=1.15)
    return objs, []
