"""env_props models: town, dock, workshop and ruin dressing. Blender coordinates (z up, front = -y)."""
import math
import random

from mathutils import Matrix, Vector

import kit
import parts as P
from models_camp import _xf, _deform, sack_shape, blanket
from models_dungeon import long_bone


# --------------------------------------------------------------------------------------------------- boats

def build_rowboat():
    """A clinker-built rowing boat: a lofted hull with a pointed bow and a transom stern, gunwales, ribs,
    two thwarts and a pair of oars laid along the seats."""
    L, W, D = 3.1, 1.2, 0.42
    ns, nu = 18, 12
    verts, faces = [], []

    def hw(t):
        bow = max(0.0, (t - 0.5) / 0.5)
        return W / 2 * (0.78 + 0.22 * math.sin(math.pi * min(t / 0.5, 1.0) * 0.5)) * (1 - bow ** 1.7)

    for i in range(ns + 1):
        t = i / ns
        y = -L / 2 + L * t
        top = D + 0.14 * t * t
        keel = 0.04 * t * t
        h = hw(t)
        for j in range(nu + 1):
            u = -1 + 2 * j / nu
            x = h * u
            z = keel + (top - keel) * abs(u) ** 1.7
            verts.append((x, y, z))
    for i in range(ns):
        for j in range(nu):
            a = i * (nu + 1) + j
            faces.append((a, a + 1, a + nu + 2, a + nu + 1))
    hull_m = kit.mat("hull_wood", "dark_planks", tint=(0.72, 0.6, 0.48))
    hull = kit.mesh_from("hull", verts, faces, hull_m, smooth=True, solid=0.03, grain="y")
    objs = [hull]
    # transom
    tv = [verts[j] for j in range(nu + 1)]
    objs.append(kit.mesh_from("transom", tv, [tuple(range(nu + 1))], P.dark_wood(), solid=0.035, grain="x"))
    # gunwales: a rail along each side's top edge
    for s in (-1, 1):
        prev = None
        for i in range(0, ns + 1, 2):
            t = i / ns
            p = Vector((s * hw(t), -L / 2 + L * t, D + 0.14 * t * t + 0.015))
            if prev is not None:
                objs.append(P.rope_between("gun%d_%d" % (s, i), prev, p, r=0.022, m=P.dark_wood()))
            prev = p
    # ribs and thwarts
    for k, t in enumerate((0.2, 0.35, 0.5, 0.65, 0.78)):
        y = -L / 2 + L * t
        objs.append(kit.box("rib%d" % k, (hw(t) * 1.75, 0.04, 0.03), P.beam(), loc=(0, y, 0.05 + 0.04 * t * t), grain="x"))
    for k, t in enumerate((0.3, 0.6)):
        y = -L / 2 + L * t
        objs.append(kit.box("thwart%d" % k, (hw(t) * 1.9, 0.24, 0.035), P.beam(), loc=(0, y, D * 0.72), grain="x", bevel=0.006))
    objs.append(kit.box("stern_seat", (hw(0.06) * 1.8, 0.3, 0.035), P.beam(), loc=(0, -L / 2 + 0.2, D * 0.75), grain="x"))
    # oars
    for s in (-1, 1):
        shaft = kit.cyl("oar%d" % s, 0.02, 2.2, P.pale_wood(), loc=(0, 0, 0), rot=(90, 0, 0), verts=8)
        blade = kit.box("blade%d" % s, (0.14, 0.5, 0.015), P.pale_wood(), loc=(0, 1.2, 0), grain="y", bevel=0.005)
        for o in (shaft, blade):
            _xf(o, Matrix.Rotation(math.radians(s * 4), 4, "Z"))
            _xf(o, Matrix.Translation((s * 0.22, -0.1, D * 0.72 + 0.04)))
        objs += [shaft, blade]
    objs.append(P.rope_between("painter", (0, L / 2 - 0.02, D + 0.12), (0.1, L / 2 + 0.25, 0.02), r=0.01))
    return objs, []


# ---------------------------------------------------------------------------------------------------- carts

def wheel(name, r=0.55, w=0.08, loc=(0, 0, 0), spokes=10):
    out = [P.lathe(name + "_rim", [(r - 0.05, -w / 2), (r, -w / 2), (r, w / 2), (r - 0.05, w / 2), (r - 0.05, -w / 2)],
                   P.dark_wood(), segments=36),
           kit.torus(name + "_tyre", r + 0.004, 0.012, P.dark_iron(), major=40, minor=5),
           kit.cyl(name + "_hub", 0.09, w * 1.8, P.dark_wood(), verts=14, bevel=0.015),
           kit.cyl(name + "_cap", 0.05, w * 2.2, P.dark_iron(), verts=12)]
    for i in range(spokes):
        a = 2 * math.pi * i / spokes
        out.append(P.rope_between(name + "_sp%d" % i, (0.08 * math.cos(a), 0.08 * math.sin(a), 0), ((r - 0.04) * math.cos(a), (r - 0.04) * math.sin(a), 0),
                                  r=0.018, m=P.beam()))
    for o in out:
        _xf(o, Matrix.Rotation(math.radians(90), 4, "Y"))
        _xf(o, Matrix.Translation(loc))
    return out


def cart_body(load=None):
    """A two-wheeled farm cart, shafts resting on the ground ahead."""
    objs = []
    R = 0.55
    bed_z = R + 0.1
    L, W = 1.7, 1.05
    tilt = -9.0
    body = []
    body.append(kit.box("bed", (W, L, 0.05), P.planks(), loc=(0, 0, bed_z), grain="y", bevel=0.006))
    for s in (-1, 1):
        body.append(kit.box("side%d" % s, (0.04, L, 0.28), P.planks(), loc=(s * (W / 2 - 0.02), 0, bed_z + 0.16), grain="y", bevel=0.006))
        body.append(kit.box("rail%d" % s, (0.07, L + 0.04, 0.06), P.beam(), loc=(s * (W / 2 - 0.02), 0, bed_z + 0.32), grain="y"))
        for y in (-0.6, 0.0, 0.6):
            body.append(kit.box("stake%d%.1f" % (s, y), (0.06, 0.06, 0.36), P.beam(), loc=(s * (W / 2 + 0.02), y, bed_z + 0.14), grain="z"))
    body.append(kit.box("back", (W, 0.04, 0.28), P.planks(), loc=(0, L / 2 - 0.02, bed_z + 0.16), grain="x"))
    body.append(kit.box("front", (W, 0.04, 0.22), P.planks(), loc=(0, -L / 2 + 0.02, bed_z + 0.13), grain="x"))
    for s in (-1, 1):
        body.append(kit.box("frame%d" % s, (0.09, L + 1.5, 0.09), P.beam(), loc=(s * 0.4, -0.75, bed_z - 0.07), grain="y", bevel=0.01))
    body.append(kit.box("cross", (W - 0.1, 0.08, 0.06), P.beam(), loc=(0, -L / 2 - 1.2, bed_z - 0.07), grain="x"))
    if load == "hay":
        mound = P.lathe("hay", [(0.55, 0.0), (0.5, 0.15), (0.35, 0.3), (0.0, 0.38)], P.straw(), segments=20)
        _xf(mound, Matrix.Diagonal((0.95, 1.55, 1.0, 1.0)))
        _xf(mound, Matrix.Translation((0, 0.0, bed_z + 0.03)))
        body.append(mound)
    elif load == "sacks":
        for i, (x, y) in enumerate(((-0.22, -0.4), (0.22, -0.35), (-0.18, 0.3), (0.25, 0.35))):
            s = sack_shape("sk%d" % i, h=0.55, r=0.17, seed=200 + i)
            for o in s:
                _xf(o, Matrix.Rotation(math.radians(90), 4, "X"))
                _xf(o, Matrix.Diagonal((1.0, 1.0, 0.7, 1.0)))
                _xf(o, Matrix.Translation((x, y + 0.27, bed_z + 0.15)))
            body += s
    for o in body:
        _xf(o, Matrix.Rotation(math.radians(tilt), 4, "X"))
    objs += body
    objs.append(kit.cyl("axle", 0.04, W + 0.35, P.dark_iron(), loc=(0, 0, R), rot=(0, 90, 0), verts=10))
    for s in (-1, 1):
        objs += wheel("w%d" % s, R, loc=(s * (W / 2 + 0.12), 0.0, R))
    return objs


def build_cart_empty():
    return cart_body(), []


def build_cart_hay():
    return cart_body("hay"), []


def build_cart_sacks():
    return cart_body("sacks"), []


# --------------------------------------------------------------------------------------------- market stall

def build_market_stall():
    """A market stall: a plank counter on trestles, four posts, a striped canvas awning, crates beneath; the
    goods on the counter come from Poly Haven in the wrapper (anchors top0..top2)."""
    wd = P.beam()
    objs = []
    W, D = 2.2, 1.1
    for sx in (-1, 1):
        for sy in (-1, 1):
            h = 2.25 if sy < 0 else 2.0
            objs.append(kit.box("post%d%d" % (sx, sy), (0.08, 0.08, h), wd, loc=(sx * (W / 2 - 0.05), sy * (D / 2 - 0.05), h / 2), grain="z", bevel=0.01))
    objs.append(kit.box("counter", (W - 0.1, 0.6, 0.05), P.planks(), loc=(0, -D / 2 + 0.36, 0.9), grain="x", bevel=0.008))
    objs.append(kit.box("apron", (W - 0.12, 0.03, 0.4), P.planks(), loc=(0, -D / 2 + 0.07, 0.68), grain="x"))
    for s in (-1, 1):
        objs.append(kit.box("trestle%d" % s, (0.06, 0.55, 0.85), wd, loc=(s * 0.8, -D / 2 + 0.36, 0.45), grain="z"))
    # awning: alternating stripes, pitched from the front posts to the back posts
    n = 8
    for i in range(n):
        x0 = -W / 2 + W * i / n
        m = P.canvas() if i % 2 == 0 else kit.mat("stripe_cloth", "hessian_230", tint=(0.55, 0.16, 0.12), double_sided=True)
        verts = [(x0, -D / 2 - 0.25, 2.12), (x0 + W / n, -D / 2 - 0.25, 2.12), (x0 + W / n, D / 2, 2.02), (x0, D / 2, 2.02)]
        mid = [((verts[0][0] + verts[1][0]) / 2, 0.0, 2.02 + 0.06)]
        objs.append(kit.mesh_from("aw%d" % i, verts, [(0, 1, 2, 3)], m, solid=0.006, grain="y"))
        flap = [(x0, -D / 2 - 0.25, 2.12), (x0 + W / n, -D / 2 - 0.25, 2.12), (x0 + W / n * 0.5, -D / 2 - 0.26, 1.95)]
        objs.append(kit.mesh_from("fl%d" % i, flap, [(0, 1, 2)], m, solid=0.006))
    # crates and a sack under the counter
    objs.append(kit.box("crate1", (0.45, 0.4, 0.38), kit.mat("crate_wood", "medieval_wood", tint=(0.85, 0.72, 0.56)), loc=(-0.6, 0.2, 0.19), bevel=0.015))
    objs.append(kit.box("crate2", (0.42, 0.38, 0.34), kit.mat("crate_wood", "medieval_wood"), loc=(0.55, 0.25, 0.17), rot=(0, 0, 8), bevel=0.015))
    objs += sack_shape("sk", h=0.5, r=0.17, seed=301)
    for o in objs[-2:]:
        _xf(o, Matrix.Translation((0.0, 0.25, 0.0)))
    return objs, [], {"top0": (-0.6, -D / 2 + 0.36, 0.925), "top1": (0.0, -D / 2 + 0.36, 0.925), "top2": (0.62, -D / 2 + 0.36, 0.925)}


# ---------------------------------------------------------------------------------------------- town boards

def paper_note(name, w, h, loc, rot_z=0.0, seed=1):
    rnd = random.Random(seed)
    verts = []
    faces = []
    nx, nz = 3, 4
    for i in range(nx + 1):
        for j in range(nz + 1):
            x = -w / 2 + w * i / nx
            z = -h / 2 + h * j / nz
            y = -0.004 - 0.012 * ((j / nz) ** 3 if rnd.random() < 0.6 else 0) - 0.004 * math.sin(i * 1.7 + seed)
            verts.append((x, y, z))
    for i in range(nx):
        for j in range(nz):
            a = i * (nz + 1) + j
            faces.append((a, a + 1, a + nz + 2, a + nz + 1))
    ob = kit.mesh_from(name, verts, faces, P.paper(), smooth=True, grain="z")
    _xf(ob, Matrix.Rotation(math.radians(rot_z), 4, "Y"))
    _xf(ob, Matrix.Translation(loc))
    return ob


def flat_paper(name, w, d, loc, seed=1):
    """A sheet lying flat (its edges curling up a little)."""
    ob = paper_note(name, w, d, (0, 0, 0), seed=seed)
    _xf(ob, Matrix.Rotation(math.radians(-90), 4, "X"))
    _xf(ob, Matrix.Translation(loc))
    return ob


def build_notice_board():
    """A village notice board: two posts, a plank board under a little roof, notices pinned up."""
    wd = P.beam()
    objs = []
    for s in (-1, 1):
        objs.append(kit.box("post%d" % s, (0.1, 0.1, 2.0), wd, loc=(s * 0.68, 0, 1.0), grain="z", bevel=0.012))
    objs.append(kit.box("board", (1.3, 0.04, 0.9), P.planks(), loc=(0, 0, 1.3), grain="x", bevel=0.006))
    for z in (0.83, 1.77):
        objs.append(kit.box("trim%.2f" % z, (1.42, 0.06, 0.06), P.dark_wood(), loc=(0, -0.01, z), grain="x"))
    for s in (-1, 1):
        objs.append(kit.box("roof%d" % s, (1.6, 0.26, 0.025), P.planks(), loc=(0, s * 0.1, 2.06), rot=(s * 28, 0, 0), grain="x", bevel=0.005))
    rnd = random.Random(311)
    for i in range(7):
        w, h = rnd.uniform(0.18, 0.28), rnd.uniform(0.22, 0.34)
        x = -0.48 + (i % 4) * 0.32 + rnd.uniform(-0.04, 0.04)
        z = 1.53 - (i // 4) * 0.4 + rnd.uniform(-0.05, 0.05)
        objs.append(paper_note("note%d" % i, w, h, (x, -0.022, z), rot_z=rnd.uniform(-6, 6), seed=i))
        objs.append(kit.cyl("nail%d" % i, 0.006, 0.02, P.iron(), loc=(x, -0.035, z + h / 2 - 0.02), rot=(90, 0, 0), verts=6))
    return objs, []


def build_hanging_sign():
    """An inn sign: a post with a braced arm, the signboard hung on two chains."""
    wd = P.beam()
    objs = [kit.box("base", (0.3, 0.3, 0.12), P.block_stone(), loc=(0, 0, 0.06), bevel=0.02),
            kit.box("post", (0.12, 0.12, 2.3), wd, loc=(-0.3, 0, 1.15 + 0.05), grain="z", bevel=0.012),
            kit.box("arm", (0.85, 0.08, 0.08), wd, loc=(0.06, 0, 2.2), grain="x", bevel=0.01),
            kit.box("brace", (0.45, 0.05, 0.05), wd, loc=(-0.15, 0, 2.0), rot=(0, 45, 0), grain="x")]
    objs[1].data.transform(Matrix.Translation((0.3, 0, 0)))
    objs[2].data.transform(Matrix.Translation((0.3, 0, 0)))
    objs[3].data.transform(Matrix.Translation((0.3, 0, 0)))
    for s in (-1, 1):
        objs += P.chain("ch%d" % s, (0.5 + s * 0.22, 0, 2.16), (0.5 + s * 0.22, 0, 1.92), P.iron(), link=0.045)
    objs.append(kit.box("sign", (0.6, 0.04, 0.42), P.dark_wood(), loc=(0.5, 0, 1.7), grain="x", bevel=0.01))
    objs.append(kit.box("frame", (0.64, 0.03, 0.46), P.dark_iron(), loc=(0.5, 0, 1.7), bevel=0.006))
    objs.append(kit.cyl("emblem", 0.11, 0.012, P.gold(), loc=(0.5, -0.03, 1.7), rot=(90, 0, 0), verts=20, bevel=0.004))
    objs.append(kit.cyl("emblem2", 0.11, 0.012, P.gold(), loc=(0.5, 0.03, 1.7), rot=(90, 0, 0), verts=20, bevel=0.004))
    return objs, []


def build_signpost():
    """A crossroads signpost: a post with three pointed boards."""
    wd = P.beam()
    objs = [kit.box("post", (0.1, 0.1, 2.1), wd, loc=(0, 0, 1.05), grain="z", bevel=0.012),
            kit.cyl("cap", 0.07, 0.06, P.dark_wood(), loc=(0, 0, 2.12), r2=0.0, verts=4, rot=(0, 0, 45))]
    for i, (z, yaw) in enumerate(((1.85, 20), (1.62, 160), (1.4, 75))):
        board = kit.mesh_from("b%d" % i, [(0.05, -0.012, -0.07), (0.62, -0.012, -0.07), (0.72, -0.012, 0.0), (0.62, -0.012, 0.07), (0.05, -0.012, 0.07)],
                              [(0, 1, 2, 3, 4)], P.pale_wood(), solid=0.025, grain="x")
        _xf(board, Matrix.Rotation(math.radians(yaw), 4, "Z"))
        _xf(board, Matrix.Translation((0, 0, z)))
        objs.append(board)
    return objs, []


# ------------------------------------------------------------------------------------------------ workshop

def build_lumber_stack():
    """Sawn planks stacked in layers on bearers, with spacer sticks."""
    objs = []
    rnd = random.Random(321)
    for s in (-1, 0, 1):
        objs.append(kit.box("bearer%d" % s, (0.1, 0.8, 0.1), P.beam(), loc=(s * 0.9, 0, 0.05), grain="y"))
    z = 0.1
    for layer in range(5):
        for i in range(4):
            objs.append(kit.box("pl%d_%d" % (layer, i), (2.3 + rnd.uniform(-0.1, 0.05), 0.18, 0.04),
                                kit.mat("lumber", "brown_planks_04", tint=(1.0, 0.9, 0.75)),
                                loc=(rnd.uniform(-0.04, 0.04), -0.3 + i * 0.2, z + 0.02), grain="x", bevel=0.004))
        z += 0.04
        if layer < 4:
            for s in (-1, 0, 1):
                objs.append(kit.box("st%d%d" % (layer, s), (0.03, 0.8, 0.03), P.beam(), loc=(s * 0.9, 0, z + 0.015), grain="y"))
            z += 0.03
    return objs, []


def build_sawhorse():
    """A carpenter's sawhorse with a plank across it (the saw is a Poly Haven model in the wrapper, anchor 'top')."""
    wd = P.beam()
    objs = [kit.box("beam", (1.2, 0.1, 0.1), wd, loc=(0, 0, 0.72), grain="x", bevel=0.01)]
    for sx in (-1, 1):
        for sy in (-1, 1):
            objs.append(kit.box("leg%d%d" % (sx, sy), (0.07, 0.07, 0.8), wd, loc=(sx * 0.48, sy * 0.13, 0.38), rot=(sy * -12, sx * 6, 0),
                                grain="z", bevel=0.008))
        objs.append(kit.box("brace%d" % sx, (0.05, 0.32, 0.05), wd, loc=(sx * 0.48, 0, 0.3), grain="y"))
    objs.append(kit.box("plank", (1.45, 0.24, 0.035), kit.mat("lumber", "brown_planks_04"), loc=(0.1, 0, 0.79), rot=(0, 0, 4),
                        grain="x", bevel=0.004))
    return objs, [], {"top": (0.25, -0.02, 0.81)}


def build_anvil():
    """A blacksmith's anvil on an iron-hooped stump, a hammer resting on its face."""
    objs = [P.log("stump", 0.26, 0.5, loc=(0, 0, 0.25))]
    for z in (0.08, 0.42):
        objs.append(kit.torus("hoop%.2f" % z, 0.265, 0.01, P.dark_iron(), loc=(0, 0, z)))
    fe = kit.mat("anvil_iron", "rusty_metal_sheet", tint=(0.22, 0.21, 0.2), rough=0.4, metal=0.85, use_arm=False)
    objs.append(kit.box("foot", (0.36, 0.26, 0.08), fe, loc=(0, 0, 0.54), bevel=0.015, taper=(0.8, 0.8)))
    objs.append(kit.box("waist", (0.2, 0.14, 0.14), fe, loc=(0, 0, 0.65), bevel=0.02, taper=(1.3, 1.25)))
    objs.append(kit.box("body", (0.5, 0.17, 0.12), fe, loc=(0.02, 0, 0.78), bevel=0.012))
    objs.append(kit.box("heel", (0.12, 0.15, 0.08), fe, loc=(-0.29, 0, 0.8), bevel=0.01, taper=(0.6, 0.8)))
    horn = P.lathe("horn", [(0.075, 0.0), (0.06, 0.08), (0.035, 0.18), (0.0, 0.26)], fe, segments=14)
    _xf(horn, Matrix.Rotation(math.radians(90), 4, "Y"))
    _xf(horn, Matrix.Translation((0.27, 0, 0.8)))
    objs.append(horn)
    objs.append(kit.box("hardy", (0.025, 0.025, 0.01), P.charred(), loc=(-0.2, 0, 0.845)))
    hh = kit.cyl("hammer_h", 0.014, 0.36, P.pale_wood(), loc=(0, 0, 0), rot=(0, 90, 0), verts=8)
    hd = kit.box("hammer_head", (0.05, 0.05, 0.12), fe, loc=(0.16, 0, 0), bevel=0.008)
    for o in (hh, hd):
        _xf(o, Matrix.Rotation(math.radians(-25), 4, "Z"))
        _xf(o, Matrix.Translation((0.02, -0.02, 0.87)))
    objs += [hh, hd]
    return objs, []


def build_throne():
    """A lord's throne: a carved oak seat on a step, a tall back with a gilt crest, a red cushion, lion-paw feet."""
    wd = P.dark_wood()
    objs = [kit.box("step", (1.15, 1.1, 0.12), P.block_stone(), loc=(0, 0, 0.06), bevel=0.02)]
    objs.append(kit.box("seatbox", (0.86, 0.72, 0.36), wd, loc=(0, 0.02, 0.12 + 0.18), bevel=0.02, grain="x"))
    objs.append(kit.box("seat", (0.9, 0.76, 0.06), wd, loc=(0, 0.02, 0.51), bevel=0.015, grain="x"))
    objs.append(kit.box("cushion", (0.74, 0.62, 0.08), P.red_cloth(), loc=(0, -0.01, 0.58), bevel=0.035, segs=3))
    objs.append(kit.box("back", (0.86, 0.12, 1.35), wd, loc=(0, 0.36, 0.54 + 0.675), bevel=0.02, grain="z"))
    objs.append(kit.box("backpanel", (0.62, 0.03, 0.95), P.red_cloth(), loc=(0, 0.29, 1.12), bevel=0.01))
    crest = P.lathe("crest", [(0.0, 0.0), (0.16, 0.0), (0.2, 0.06), (0.12, 0.2), (0.0, 0.26)], P.gold(), segments=4)
    _xf(crest, Matrix.Rotation(math.radians(45), 4, "Z"))
    _xf(crest, Matrix.Diagonal((1.0, 0.25, 1.0, 1.0)))
    _xf(crest, Matrix.Translation((0, 0.36, 1.89)))
    objs.append(crest)
    for s in (-1, 1):
        objs.append(kit.box("arm%d" % s, (0.12, 0.72, 0.08), wd, loc=(s * 0.47, 0.0, 0.84), bevel=0.02, grain="y"))
        objs.append(kit.box("armpost%d" % s, (0.1, 0.1, 0.32), wd, loc=(s * 0.47, -0.3, 0.66), grain="z", bevel=0.015))
        objs.append(kit.cyl("knob%d" % s, 0.06, 0.08, P.gold(), loc=(s * 0.47, -0.34, 0.9), verts=14, bevel=0.03))
        objs.append(kit.cyl("finial%d" % s, 0.05, 0.16, P.gold(), loc=(s * 0.4, 0.36, 1.97), r2=0.0, verts=12))
        for t in (-1, 1):
            objs.append(kit.cyl("paw%d%d" % (s, t), 0.06, 0.1, wd, loc=(s * 0.38, t * 0.3, 0.17), verts=12, bevel=0.03))
    return objs, []


def build_signal_horn():
    """A great signal horn of bound horn on a timber tripod, brass-banded, with a carrying cord."""
    objs = []
    wd = P.beam()
    for i in range(3):
        a = 2 * math.pi * i / 3
        objs.append(P.rope_between("leg%d" % i, (0, 0, 1.05), (0.32 * math.cos(a), 0.32 * math.sin(a), 0.0), r=0.025, m=wd))
    objs += P.lashing("lash", (0, 0, 1.0), 0.05, axis="z", turns=2)
    hornm = kit.mat("horn", "fabric_leather_02", tint=(0.6, 0.5, 0.36), rough=0.4, use_arm=False)
    prev = None
    pts = []
    for k in range(13):
        t = k / 12
        p = Vector((-0.45 + 0.9 * t, 0.0, 1.05 + 0.22 * math.sin(t * math.pi * 0.9) - 0.1 * t))
        pts.append(p)
    for k in range(12):
        r0 = 0.02 + 0.11 * (k / 12) ** 2.2
        seg = P.rope_between("h%d" % k, pts[k], pts[k + 1], r=r0, m=hornm)
        objs.append(seg)
        if k in (2, 6, 10):
            d = (pts[k + 1] - pts[k]).normalized()
            band = kit.torus("band%d" % k, r0 + 0.006, 0.008, P.brass(), major=18, minor=4)
            band.data.transform(d.to_track_quat("Z", "Y").to_matrix().to_4x4())
            band.data.transform(Matrix.Translation(pts[k]))
            objs.append(band)
    bell = P.lathe("bell", [(0.13, 0.0), (0.17, 0.05), (0.19, 0.07)], hornm, segments=20, solid=0.006)
    d = (pts[12] - pts[11]).normalized()
    bell.data.transform(d.to_track_quat("Z", "Y").to_matrix().to_4x4())
    bell.data.transform(Matrix.Translation(pts[12]))
    objs.append(bell)
    objs.append(P.rope_between("cord", pts[2], pts[9] + Vector((0, 0, -0.3)), r=0.006, m=P.leather()))
    return objs, []


# --------------------------------------------------------------------------------------------------- statues

def build_plinth():
    """A dressed stone plinth for a statue or a bust (kit part, anchor 'top')."""
    st = P.block_stone()
    objs = [kit.box("base", (0.78, 0.78, 0.14), st, loc=(0, 0, 0.07), bevel=0.02),
            kit.box("die", (0.6, 0.6, 0.62), st, loc=(0, 0, 0.14 + 0.31), bevel=0.02),
            kit.box("cap", (0.74, 0.74, 0.1), st, loc=(0, 0, 0.76 + 0.05), bevel=0.025)]
    return objs, [], {"top": (0, 0, 0.86)}


def build_plinth_low():
    st = P.slate_stone()
    objs = [kit.box("base", (0.9, 0.9, 0.12), st, loc=(0, 0, 0.06), bevel=0.02),
            kit.box("die", (0.76, 0.76, 0.3), st, loc=(0, 0, 0.12 + 0.15), bevel=0.02)]
    return objs, [], {"top": (0, 0, 0.42)}


# ------------------------------------------------------------------------------------------------- debris

def build_rubble_stone():
    """Fallen masonry: broken dressed blocks, rubble stones and grit."""
    objs = []
    rnd = random.Random(401)
    for i in range(6):
        sx, sy, sz = rnd.uniform(0.25, 0.45), rnd.uniform(0.2, 0.3), rnd.uniform(0.15, 0.22)
        b = kit.box("blk%d" % i, (sx, sy, sz), P.block_stone(), bevel=0.03)
        _deform(b, lambda c, k=i: Vector((c.x, c.y, c.z * (1 + 0.25 * math.sin(c.x * 9 + k)))))
        kit.uv_box(b, P.block_stone(), "x")
        _xf(b, Matrix.Rotation(math.radians(rnd.uniform(-20, 20)), 4, "X"))
        _xf(b, Matrix.Rotation(math.radians(rnd.uniform(0, 180)), 4, "Z"))
        _xf(b, Matrix.Translation((rnd.uniform(-0.55, 0.55), rnd.uniform(-0.55, 0.55), sz * 0.4)))
        objs.append(b)
    for i in range(18):
        s = rnd.uniform(0.06, 0.16)
        objs.append(P.rock("r%d" % i, (s, s * rnd.uniform(0.7, 1.1), s * 0.6), loc=(rnd.uniform(-0.75, 0.75), rnd.uniform(-0.75, 0.75), s * 0.18),
                           seed=i + 500))
    return objs, []


def build_rubble_timber():
    """A burnt-out heap: charred planks, a broken beam, stones and ash."""
    objs = [P.lathe("ash", [(0.8, 0.0), (0.6, 0.03), (0.0, 0.05)], P.ash(), segments=24)]
    rnd = random.Random(411)
    for i in range(9):
        objs.append(kit.box("pl%d" % i, (rnd.uniform(0.5, 1.1), 0.16, 0.035), P.charred(),
                            loc=(rnd.uniform(-0.4, 0.4), rnd.uniform(-0.4, 0.4), 0.06 + i * 0.03),
                            rot=(rnd.uniform(-10, 10), rnd.uniform(-12, 12), rnd.uniform(0, 180)), bevel=0.006, grain="x"))
    for i in range(8):
        s = rnd.uniform(0.08, 0.15)
        objs.append(P.rock("r%d" % i, (s, s, s * 0.6), loc=(rnd.uniform(-0.7, 0.7), rnd.uniform(-0.7, 0.7), s * 0.18), seed=i + 600))
    return objs, []


def build_charred_beam():
    """A fallen roof beam, burnt black and split, lying in ash."""
    objs = [P.lathe("ash", [(0.5, 0.0), (0.4, 0.02), (0.0, 0.03)], P.ash(), segments=20)]
    _xf(objs[0], Matrix.Diagonal((3.0, 0.9, 1.0, 1.0)))
    b = kit.box("beam", (2.8, 0.24, 0.22), P.charred(), loc=(0, 0, 0.13), bevel=0.04, segs=3, grain="x")
    kit.subdivide_flat(b, cuts=3)
    _deform(b, lambda c: Vector((c.x, c.y + 0.02 * math.sin(c.x * 7), c.z + 0.025 * math.sin(c.x * 5 + c.y * 9))))
    kit.uv_box(b, P.charred(), "x")
    _xf(b, Matrix.Rotation(math.radians(4), 4, "Z"))
    objs.append(b)
    objs.append(kit.box("split", (0.9, 0.1, 0.06), P.charred(), loc=(0.9, -0.2, 0.04), rot=(0, 0, -12), bevel=0.02, grain="x"))
    return objs, []


def build_broken_crate():
    """A smashed crate: a broken corner still standing, split boards and splinters strewn round it."""
    wdm = kit.mat("crate_wood", "medieval_wood", tint=(0.85, 0.72, 0.56))
    objs = [kit.box("floor", (0.55, 0.55, 0.03), wdm, loc=(0, 0, 0.015), grain="x"),
            kit.box("side1", (0.55, 0.03, 0.32), wdm, loc=(0, 0.26, 0.17), grain="x", bevel=0.004),
            kit.box("side2", (0.03, 0.4, 0.22), wdm, loc=(-0.26, 0.06, 0.12), rot=(0, -8, 0), grain="y", bevel=0.004),
            kit.box("post", (0.05, 0.05, 0.36), P.beam(), loc=(-0.25, 0.25, 0.18), grain="z")]
    rnd = random.Random(421)
    for i in range(9):
        objs.append(kit.box("bd%d" % i, (rnd.uniform(0.2, 0.55), rnd.uniform(0.06, 0.12), 0.025), wdm,
                            loc=(rnd.uniform(-0.6, 0.6), rnd.uniform(-0.6, 0.6), 0.03 + (i % 3) * 0.025),
                            rot=(rnd.uniform(-6, 6), rnd.uniform(-6, 6), rnd.uniform(0, 180)), grain="x", bevel=0.003))
    return objs, []


# -------------------------------------------------------------------------------------------- tables, stools

def rustic_table(name, L=1.6, W=0.85, H=0.78):
    wd = P.beam()
    out = [kit.box(name + "_top", (L, W, 0.06), P.planks(), loc=(0, 0, H - 0.03), grain="x", bevel=0.01)]
    for sx in (-1, 1):
        for sy in (-1, 1):
            out.append(kit.box(name + "_leg%d%d" % (sx, sy), (0.08, 0.08, H - 0.06), wd, loc=(sx * (L / 2 - 0.1), sy * (W / 2 - 0.09), (H - 0.06) / 2),
                               grain="z", bevel=0.01))
        out.append(kit.box(name + "_ap%d" % sx, (0.05, W - 0.22, 0.1), wd, loc=(sx * (L / 2 - 0.1), 0, H - 0.12), grain="y"))
    out.append(kit.box(name + "_stretch", (L - 0.25, 0.06, 0.06), wd, loc=(0, 0, 0.18), grain="x"))
    for sx in (-1, 1):
        out.append(kit.box(name + "_foot%d" % sx, (0.06, W - 0.2, 0.06), wd, loc=(sx * (L / 2 - 0.1), 0, 0.18), grain="y"))
    return out


def rustic_stool(name):
    out = [P.lathe(name + "_seat", [(0.0, 0.42), (0.17, 0.42), (0.18, 0.44), (0.17, 0.47), (0.0, 0.47)], P.pale_wood(), segments=18)]
    for i in range(3):
        a = 2 * math.pi * i / 3
        out.append(P.rope_between(name + "_leg%d" % i, (0.1 * math.cos(a), 0.1 * math.sin(a), 0.43), (0.18 * math.cos(a), 0.18 * math.sin(a), 0.0),
                                  r=0.022, m=P.beam()))
    return out


def build_overturned_table():
    """A trestle table knocked onto its side, as cover in a brawl."""
    objs = rustic_table("t", L=1.6, W=0.8, H=0.76)
    for o in objs:
        _xf(o, Matrix.Rotation(math.radians(-90), 4, "X"))
    return objs, []


def build_overturned_table_b():
    """A table tipped up on two legs against a fallen bench."""
    objs = rustic_table("t", L=1.5, W=0.8, H=0.76)
    for o in objs:
        _xf(o, Matrix.Rotation(math.radians(-62), 4, "X"))
    objs.append(kit.box("bench", (1.4, 0.3, 0.06), P.planks(), loc=(0, -0.35, 0.03), grain="x"))
    return objs, []


def build_toppled_stool():
    objs = rustic_stool("s")
    for o in objs:
        _xf(o, Matrix.Rotation(math.radians(78), 4, "X"))
    return objs, []


def build_toppled_stool_b():
    """A four-legged stool on its side with a broken leg beside it."""
    wd = P.beam()
    objs = [kit.box("seat", (0.36, 0.36, 0.04), P.planks(), loc=(0, 0, 0.46), bevel=0.008)]
    for sx in (-1, 1):
        for sy in (-1, 1):
            if sx == 1 and sy == 1:
                continue
            objs.append(kit.box("leg%d%d" % (sx, sy), (0.04, 0.04, 0.44), wd, loc=(sx * 0.14, sy * 0.14, 0.22), grain="z"))
    for o in objs:
        _xf(o, Matrix.Rotation(math.radians(90), 4, "Y"))
    objs.append(kit.box("broken", (0.04, 0.04, 0.3), wd, loc=(0.35, -0.15, 0.02), rot=(90, 0, 30), grain="z"))
    return objs, []


def build_map_table():
    """A war table: a heavy table spread with a map, weighted by a dagger, candles and markers."""
    objs = rustic_table("t", L=1.9, W=1.2, H=0.82)
    objs.append(flat_paper("map", 1.2, 0.8, (0, 0, 0.822), seed=7))
    for i in range(6):
        objs.append(kit.cyl("mk%d" % i, 0.018, 0.04, P.red_cloth() if i % 2 else P.brass(), loc=(-0.4 + i * 0.16, -0.1 + (i % 3) * 0.1, 0.845),
                            verts=10, bevel=0.005))
    for s in (-1, 1):
        objs.append(kit.cyl("candle%d" % s, 0.025, 0.14, P.wax(), loc=(s * 0.75, 0.45, 0.89), verts=12))
        objs.append(kit.cyl("holder%d" % s, 0.05, 0.015, P.brass(), loc=(s * 0.75, 0.45, 0.83), verts=14))
    return objs, []


def build_ledger_desk():
    """A clerk's desk: a sloped writing top, ledgers stacked, an inkpot and quill, a candle."""
    wd = P.dark_wood()
    objs = rustic_table("t", L=1.4, W=0.75, H=0.76)
    objs.append(kit.box("slope", (1.0, 0.45, 0.05), wd, loc=(0.1, -0.02, 0.83), rot=(12, 0, 0), grain="x", bevel=0.008))
    rnd = random.Random(431)
    for i in range(4):
        objs.append(kit.box("ledger%d" % i, (0.26, 0.34, 0.05), kit.mat("ledger_leather", "fabric_leather_02",
                            tint=(0.45, 0.2, 0.12) if i % 2 else (0.2, 0.25, 0.18)), loc=(-0.5, 0.05, 0.79 + i * 0.05),
                            rot=(0, 0, rnd.uniform(-8, 8)), bevel=0.01))
    objs.append(P.lathe("ink", [(0.035, 0.0), (0.04, 0.03), (0.02, 0.05), (0.012, 0.06)], kit.mat("inkglass", None, tint=(0.05, 0.06, 0.08), rough=0.1),
                        loc=(0.45, 0.22, 0.86), segments=12))
    objs.append(P.rope_between("quill", (0.45, 0.22, 0.9), (0.5, 0.3, 1.1), r=0.004, m=P.paper()))
    page = flat_paper("page", 0.3, 0.4, (0.0, 0.0, 0.0), seed=3)
    _xf(page, Matrix.Rotation(math.radians(12), 4, "X"))
    _xf(page, Matrix.Translation((0.1, -0.02, 0.86)))
    objs.append(page)
    return objs, []


def bottle(name, loc, h=0.22, r=0.05, m=None, seed=0):
    prof = [(0.0, 0.0), (r, 0.0), (r, h * 0.55), (r * 0.4, h * 0.75), (r * 0.3, h * 0.92), (r * 0.36, h), (0.0, h)]
    m = m or kit.mat("bottle_glass", None, tint=(0.12, 0.2, 0.14), rough=0.08, metal=0.0)
    return P.lathe(name, prof, m, loc=loc, segments=12, cap_top=True)


def build_potion_shelf():
    """An apothecary's shelves: bottles, stoppered jars, bundles and a skull."""
    wd = P.dark_wood()
    objs = []
    for s in (-1, 1):
        objs.append(kit.box("side%d" % s, (0.05, 0.4, 1.85), wd, loc=(s * 0.7, 0, 0.925), grain="z", bevel=0.008))
    objs.append(kit.box("back", (1.36, 0.02, 1.8), P.planks(), loc=(0, 0.19, 0.92), grain="z"))
    rnd = random.Random(441)
    glass = [kit.mat("glass_green", None, tint=(0.12, 0.25, 0.14), rough=0.06), kit.mat("glass_brown", None, tint=(0.25, 0.14, 0.06), rough=0.06),
             kit.mat("glass_blue", None, tint=(0.08, 0.12, 0.3), rough=0.06)]
    for k, z in enumerate((0.05, 0.5, 0.95, 1.4)):
        objs.append(kit.box("shelf%d" % k, (1.36, 0.38, 0.035), wd, loc=(0, 0, z), grain="x"))
        x = -0.6
        while x < 0.58:
            kind = rnd.random()
            if kind < 0.55:
                h = rnd.uniform(0.15, 0.28)
                objs.append(bottle("b%d_%.2f" % (k, x), (x, rnd.uniform(-0.08, 0.06), z + 0.018), h=h, r=rnd.uniform(0.03, 0.05), m=rnd.choice(glass)))
                x += rnd.uniform(0.09, 0.13)
            elif kind < 0.85:
                jr = rnd.uniform(0.05, 0.07)
                objs.append(P.lathe("j%d_%.2f" % (k, x), [(0.0, 0.0), (jr, 0.0), (jr * 1.05, 0.08), (jr * 0.8, 0.14), (jr * 0.8, 0.16), (0.0, 0.16)],
                                    kit.mat("jar_clay", "painted_plaster_wall", tint=(0.6, 0.45, 0.32), rough=0.7, use_arm=False),
                                    loc=(x, 0.0, z + 0.018), segments=14, cap_top=True))
                x += jr * 2 + 0.04
            else:
                objs.append(kit.cyl("bundle%d_%.2f" % (k, x), 0.035, 0.22, kit.mat("herb", "forest_leaves_02", tint=(0.4, 0.5, 0.25)),
                                    loc=(x + 0.05, 0, z + 0.05), rot=(0, 90, rnd.uniform(-20, 20)), r2=0.015, verts=8))
                x += 0.16
    return objs, []


def build_herb_rack():
    """A drying rack: a tall frame with three rails hung with bundles of herbs, a basket at its foot."""
    wd = P.beam()
    objs = []
    for s in (-1, 1):
        objs.append(kit.box("post%d" % s, (0.07, 0.07, 2.3), wd, loc=(s * 0.8, 0, 1.15), grain="z", bevel=0.01))
        objs.append(kit.box("foot%d" % s, (0.1, 0.6, 0.07), wd, loc=(s * 0.8, 0, 0.035), grain="y"))
    rnd = random.Random(451)
    herb = [kit.mat("herb", "forest_leaves_02", tint=(0.3, 0.42, 0.17), use_diffuse=False), kit.mat("herb_dry", "forest_leaves_02", tint=(0.5, 0.46, 0.26), use_diffuse=False)]
    for z in (1.2, 1.7, 2.2):
        objs.append(kit.cyl("rail%.1f" % z, 0.022, 1.7, wd, loc=(0, 0, z), rot=(0, 90, 0), verts=8))
        x = -0.68
        while x < 0.7:
            L = rnd.uniform(0.25, 0.38)
            objs.append(P.rope_between("tie%.1f%.2f" % (z, x), (x, 0, z), (x, 0, z - 0.06), r=0.004))
            objs.append(kit.cyl("bunch%.1f%.2f" % (z, x), 0.05, L, rnd.choice(herb), loc=(x, 0, z - 0.06 - L / 2), r2=0.015, verts=8))
            x += rnd.uniform(0.12, 0.18)
    return objs, []


def build_loot_coins():
    """A spill of gold coins round a heap (the goblets, vases and chest are Poly Haven models in the wrapper:
    anchors a, b, c on the floor round the heap)."""
    objs = P.coin_pile("heap", 0.32, 0.12, loc=(0, 0, 0), seed=501, coins=200)
    objs += P.coin_pile("heap2", 0.16, 0.06, loc=(0.42, -0.18, 0), seed=502, coins=50)
    return objs, [], {"a": (-0.45, 0.25, 0.0), "b": (0.35, 0.3, 0.0), "c": (-0.2, -0.42, 0.0)}
