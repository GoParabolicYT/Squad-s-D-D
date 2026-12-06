"""env_props models, wave 1: cages, the alarm gong and bell, lantern and lamp posts, torch stands, braziers and
campfire wood. Blender coordinates (z up, front = -y); each build_<name>() returns (objects, flames[, anchors])."""
import math
import random

from mathutils import Vector

import kit
import parts as P


# ------------------------------------------------------------------------------------------------- cages

def _bars_side(name, a, b, z0, z1, n, r, m):
    out = []
    a = Vector(a)
    b = Vector(b)
    for i in range(n):
        t = (i + 0.5) / n
        p = a.lerp(b, t)
        out.append(kit.cyl("%s_%d" % (name, i), r, z1 - z0, m, loc=(p.x, p.y, (z0 + z1) / 2), verts=10, bevel=0.003))
    return out


def build_cage_iron():
    """A square iron cage on a plank floor: flat-bar frame, round bars, a mid band, a hinged door and a padlock."""
    fe = P.iron()
    W, H = 1.42, 1.58
    h = W / 2
    objs = []
    # plank floor inside the bottom frame
    for i in range(6):
        y = -h + 0.06 + i * (W - 0.12) / 5.0
        objs.append(kit.box("floor%d" % i, (W - 0.08, 0.215, 0.035), P.dark_wood(), loc=(0, y * 0.98, 0.04),
                            bevel=0.006, grain="x"))
    for z in (0.03, H - 0.025, 0.82):
        t = 0.05 if z < 0.1 or z > 1 else 0.035
        for s in (-1, 1):
            objs.append(kit.box("bx%.2f%d" % (z, s), (W, 0.05, t), fe, loc=(0, s * (h - 0.025), z), bevel=0.006))
            objs.append(kit.box("by%.2f%d" % (z, s), (0.05, W - 0.1, t), fe, loc=(s * (h - 0.025), 0, z), bevel=0.006))
    for sx in (-1, 1):
        for sy in (-1, 1):
            objs.append(kit.box("post%d%d" % (sx, sy), (0.055, 0.055, H), fe, loc=(sx * (h - 0.028), sy * (h - 0.028), H / 2),
                                bevel=0.006))
    # top cross straps
    objs.append(kit.box("strap1", (W - 0.06, 0.05, 0.02), fe, loc=(0, 0, H - 0.005), bevel=0.004))
    objs.append(kit.box("strap2", (0.05, W - 0.06, 0.02), fe, loc=(0, 0, H - 0.005), bevel=0.004))
    r = 0.016
    # back and sides
    objs += _bars_side("bk", (-h + 0.05, h - 0.025, 0), (h - 0.05, h - 0.025, 0), 0.05, H - 0.04, 10, r, fe)
    objs += _bars_side("lf", (-h + 0.025, -h + 0.05, 0), (-h + 0.025, h - 0.05, 0), 0.05, H - 0.04, 10, r, fe)
    objs += _bars_side("rt", (h - 0.025, -h + 0.05, 0), (h - 0.025, h - 0.05, 0), 0.05, H - 0.04, 10, r, fe)
    # front: fixed bars left of the door, the door (its own frame) on the right
    objs += _bars_side("fr", (-h + 0.05, -h + 0.025, 0), (-0.12, -h + 0.025, 0), 0.05, H - 0.04, 4, r, fe)
    dx0, dx1 = -0.08, h - 0.06
    dz0, dz1 = 0.08, H - 0.09
    for z in (dz0, dz1, (dz0 + dz1) / 2):
        objs.append(kit.box("door_h%.2f" % z, (dx1 - dx0, 0.03, 0.04), fe, loc=((dx0 + dx1) / 2, -h - 0.005, z), bevel=0.005))
    for x in (dx0, dx1):
        objs.append(kit.box("door_v%.2f" % x, (0.04, 0.03, dz1 - dz0), fe, loc=(x, -h - 0.005, (dz0 + dz1) / 2), bevel=0.005))
    objs += _bars_side("door", (dx0 + 0.03, -h - 0.005, 0), (dx1 - 0.03, -h - 0.005, 0), dz0, dz1, 5, r * 0.9, fe)
    for z in (dz0 + 0.12, dz1 - 0.12):
        objs.append(kit.cyl("hinge%.2f" % z, 0.022, 0.09, fe, loc=(dx1 + 0.02, -h - 0.01, z), verts=10))
    # padlock on a hasp
    objs.append(kit.box("lock", (0.07, 0.03, 0.08), P.brass(), loc=(dx0 - 0.04, -h - 0.04, 0.84), bevel=0.01))
    objs.append(kit.torus("shackle", 0.025, 0.006, P.iron(), loc=(dx0 - 0.04, -h - 0.04, 0.9), rot=(90, 0, 0)))
    # a little straw on the floor
    rnd = random.Random(3)
    for i in range(14):
        objs.append(kit.cyl("straw%d" % i, 0.004, rnd.uniform(0.18, 0.32), P.straw(), verts=5, bevel=0,
                            loc=(rnd.uniform(-0.5, 0.5), rnd.uniform(-0.5, 0.5), 0.062),
                            rot=(90, 0, rnd.uniform(0, 180))))
    return objs, []


def build_cage_timber():
    """A goblin-built cage: rough timber corners and rails, iron bars, rope lashings, a plank floor."""
    wd = P.beam()
    fe = P.rust_iron()
    W, H = 1.4, 1.5
    h = W / 2
    objs = []
    for i in range(5):
        objs.append(kit.box("fl%d" % i, (W - 0.1, 0.26, 0.04), P.planks(), loc=(0, -h + 0.17 + i * 0.265, 0.1),
                            bevel=0.008, grain="x"))
    for sx in (-1, 1):
        for sy in (-1, 1):
            objs.append(kit.box("post%d%d" % (sx, sy), (0.11, 0.11, H), wd, loc=(sx * (h - 0.055), sy * (h - 0.055), H / 2),
                                bevel=0.015, grain="z"))
            objs += P.lashing("lash%d%d" % (sx, sy), (sx * (h - 0.055), sy * (h - 0.055), H - 0.1), 0.06, axis="z")
    for z in (0.06, H - 0.06):
        for s in (-1, 1):
            objs.append(kit.box("rx%.2f%d" % (z, s), (W - 0.2, 0.09, 0.09), wd, loc=(0, s * (h - 0.055), z), bevel=0.012,
                                grain="x"))
            objs.append(kit.box("ry%.2f%d" % (z, s), (0.09, W - 0.2, 0.09), wd, loc=(s * (h - 0.055), 0, z), bevel=0.012,
                                grain="y"))
    r = 0.019
    for nm, a, b in (("f", (-h + 0.12, -h + 0.055, 0), (h - 0.12, -h + 0.055, 0)),
                     ("b", (-h + 0.12, h - 0.055, 0), (h - 0.12, h - 0.055, 0)),
                     ("l", (-h + 0.055, -h + 0.12, 0), (-h + 0.055, h - 0.12, 0)),
                     ("r", (h - 0.055, -h + 0.12, 0), (h - 0.055, h - 0.12, 0))):
        objs += _bars_side("bar" + nm, a, b, 0.1, H - 0.1, 7, r, fe)
    # top: a few poles across
    for i in range(4):
        objs.append(kit.cyl("top%d" % i, 0.035, W - 0.05, wd, loc=(-h + 0.25 + i * 0.3, 0, H + 0.03), rot=(90, 0, 0),
                            verts=10))
    objs.append(kit.box("chainbox", (0.06, 0.04, 0.1), fe, loc=(0.1, -h - 0.02, 0.75), bevel=0.01))
    objs += P.chain("ch", (0.13, -h - 0.03, 0.72), (0.4, -h - 0.04, 0.45), fe, link=0.05, thick=0.006)
    return objs, []


def build_cage_round():
    """A round iron cage standing on its base ring: bars curving into a dome, a hanging ring at the top."""
    fe = P.dark_iron()
    R, H = 0.62, 1.25
    objs = []
    objs.append(kit.cyl("base", R + 0.03, 0.05, P.dark_wood(), loc=(0, 0, 0.025), verts=32, bevel=0.01))
    objs.append(kit.torus("ring0", R, 0.02, fe, loc=(0, 0, 0.06)))
    objs.append(kit.torus("ring1", R, 0.016, fe, loc=(0, 0, 0.6)))
    objs.append(kit.torus("ring2", R, 0.02, fe, loc=(0, 0, H)))
    n = 18
    for i in range(n):
        a = 2 * math.pi * i / n
        x, y = R * math.cos(a), R * math.sin(a)
        objs.append(kit.cyl("bar%d" % i, 0.013, H - 0.06, fe, loc=(x, y, (H + 0.06) / 2), verts=8))
    # dome: bars bent from the top ring to the crown
    for i in range(0, n, 2):
        a = 2 * math.pi * i / n
        prof = []
        steps = 6
        prev = None
        for k in range(steps + 1):
            t = k / steps
            rr = R * math.cos(t * math.pi / 2)
            zz = H + 0.42 * math.sin(t * math.pi / 2)
            p = Vector((rr * math.cos(a), rr * math.sin(a), zz))
            if prev is not None:
                objs.append(P.rope_between("dome%d_%d" % (i, k), prev, p, r=0.012, m=fe))
            prev = p
    objs.append(kit.torus("crown", 0.06, 0.016, fe, loc=(0, 0, H + 0.44), rot=(90, 0, 0)))
    # door
    objs.append(kit.box("latch", (0.05, 0.03, 0.06), P.brass(), loc=(R * 0.9, -R * 0.42, 0.62), bevel=0.008))
    return objs, []


# ------------------------------------------------------------------------------------------------- alarms

def build_gong():
    """An alarm gong: a braced two-post timber frame, a brass gong on chains, a padded mallet."""
    wd = P.beam()
    objs = []
    for s in (-1, 1):
        x = s * 0.62
        objs.append(kit.box("post%d" % s, (0.1, 0.1, 1.82), wd, loc=(x, 0, 0.91 + 0.06), grain="z", bevel=0.012))
        objs.append(kit.box("foot%d" % s, (0.12, 0.66, 0.1), wd, loc=(x, 0, 0.05), grain="y", bevel=0.012))
        for t in (-1, 1):
            objs.append(kit.box("brace%d%d" % (s, t), (0.06, 0.36, 0.06), wd, loc=(x, t * 0.15, 0.27), rot=(t * -45, 0, 0),
                                grain="y", bevel=0.008))
    objs.append(kit.box("beam", (1.5, 0.12, 0.12), wd, loc=(0, 0, 1.86), grain="x", bevel=0.015))
    objs.append(kit.box("cap", (1.6, 0.16, 0.05), P.dark_wood(), loc=(0, 0, 1.945), grain="x", bevel=0.012))
    # gong: a dished disc with a rolled rim and a boss
    gong = P.lathe("gong", [(0.0, 0.035), (0.1, 0.03), (0.11, 0.012), (0.36, 0.0), (0.42, 0.0), (0.43, 0.02),
                            (0.43, 0.045), (0.405, 0.05)], P.brass(), loc=(0, 0, 1.18), rot=(90, 0, 0), segments=40,
                   solid=0.008)
    objs.append(gong)
    for s in (-1, 1):
        objs += P.chain("ch%d" % s, (s * 0.24, 0, 1.8), (s * 0.27, -0.02, 1.52), P.iron(), link=0.045, thick=0.006)
        objs.append(kit.torus("eye%d" % s, 0.018, 0.005, P.iron(), loc=(s * 0.24, 0, 1.805), rot=(90, 0, 0), major=12, minor=5))
    # mallet leaning on the right post
    m_h = kit.cyl("mallet_h", 0.014, 0.62, P.pale_wood(), loc=(0, 0, 0.31), verts=10)
    m_k = kit.cyl("mallet_k", 0.055, 0.1, P.sackcloth(), loc=(0, 0, 0.66), rot=(0, 90, 0), r2=0.055, verts=14, bevel=0.025)
    mallet = kit.join([m_h, m_k], "mallet")
    mallet.data.transform(__import__("mathutils").Matrix.Rotation(math.radians(-16), 4, "Y"))
    mallet.data.transform(__import__("mathutils").Matrix.Translation((0.74, -0.16, 0.0)))
    objs.append(mallet)
    return objs, []


def build_alarm_bell():
    """A watch bell: a cast bronze bell under a little gabled hood on a timber frame, with a pull rope."""
    wd = P.beam()
    objs = []
    for s in (-1, 1):
        objs.append(kit.box("post%d" % s, (0.1, 0.1, 1.9), wd, loc=(s * 0.45, 0, 0.95 + 0.05), grain="z", bevel=0.012))
        objs.append(kit.box("foot%d" % s, (0.12, 0.6, 0.1), wd, loc=(s * 0.45, 0, 0.05), grain="y", bevel=0.012))
        for t in (-1, 1):
            objs.append(kit.box("br%d%d" % (s, t), (0.06, 0.32, 0.06), wd, loc=(s * 0.45, t * 0.13, 0.25), rot=(t * -45, 0, 0),
                                grain="y", bevel=0.008))
    objs.append(kit.box("beam", (1.08, 0.12, 0.12), wd, loc=(0, 0, 1.9), grain="x", bevel=0.015))
    # little roof
    for s in (-1, 1):
        objs.append(kit.box("roof%d" % s, (1.2, 0.36, 0.03), P.planks(), loc=(0, s * 0.14, 2.07), rot=(s * 32, 0, 0),
                            grain="x", bevel=0.006))
    objs.append(kit.box("ridge", (1.24, 0.06, 0.06), P.dark_wood(), loc=(0, 0, 2.16), grain="x"))
    for s in (-1, 1):
        objs.append(kit.box("gable%d" % s, (0.05, 0.08, 0.2), wd, loc=(s * 0.45, 0, 2.02), grain="z"))
    bell = P.lathe("bell", [(0.0, 0.0), (0.06, 0.0), (0.1, -0.02), (0.13, -0.08), (0.15, -0.17), (0.2, -0.29),
                            (0.235, -0.33), (0.24, -0.35), (0.215, -0.35)], P.brass(), loc=(0, 0, 1.8), segments=36,
                   solid=0.012, cap_top=False)
    objs.append(bell)
    objs.append(kit.cyl("crown", 0.035, 0.06, P.brass(), loc=(0, 0, 1.83), verts=12))
    objs.append(kit.cyl("clapper", 0.008, 0.25, P.iron(), loc=(0, 0, 1.67), verts=8))
    objs.append(kit.cyl("ball", 0.03, 0.05, P.iron(), loc=(0, 0, 1.53), verts=10, bevel=0.012))
    objs.append(P.rope_between("pull", (0.0, 0.0, 1.52), (0.05, -0.08, 0.75), r=0.009))
    objs.append(kit.box("cleat", (0.04, 0.05, 0.12), P.dark_wood(), loc=(0.42, -0.07, 0.95)))
    return objs, []


# -------------------------------------------------------------------------------------------- light posts

def build_lantern_post_timber():
    """A square timber post with a braced arm and an iron hook (the lantern hangs from the anchor 'hook')."""
    wd = P.beam()
    objs = []
    objs.append(kit.box("post", (0.12, 0.12, 2.25), wd, loc=(0, 0, 1.125 + 0.08), grain="z", bevel=0.015))
    objs.append(kit.box("base", (0.3, 0.3, 0.16), P.block_stone(), loc=(0, 0, 0.08), bevel=0.03, taper=(0.85, 0.85)))
    objs.append(kit.box("arm", (0.6, 0.09, 0.09), wd, loc=(0.27, 0, 2.18), grain="x", bevel=0.012))
    objs.append(kit.box("brace", (0.42, 0.06, 0.06), wd, loc=(0.16, 0, 1.98), rot=(0, 45, 0), grain="x", bevel=0.01))
    objs.append(kit.box("strap", (0.13, 0.13, 0.04), P.iron(), loc=(0, 0, 2.18), bevel=0.006))
    objs.append(kit.cyl("hookbar", 0.008, 0.1, P.iron(), loc=(0.5, 0, 2.085), verts=8))
    hook = kit.torus("hook", 0.025, 0.006, P.iron(), loc=(0.5, 0, 2.02), rot=(90, 0, 0), major=14, minor=6)
    objs.append(hook)
    return objs, [], {"hook": (0.5, 0, 1.995)}


def build_lantern_post_iron():
    """A wrought-iron shepherd's crook post on a stone footing, with a scroll and a hook."""
    fe = P.dark_iron()
    objs = []
    objs.append(kit.box("base", (0.32, 0.32, 0.14), P.block_stone(), loc=(0, 0, 0.07), bevel=0.03, taper=(0.8, 0.8)))
    objs.append(kit.cyl("pole", 0.028, 2.1, fe, loc=(0, 0, 0.14 + 1.05), verts=12))
    objs.append(kit.cyl("collar", 0.045, 0.08, fe, loc=(0, 0, 0.18), verts=12, bevel=0.01))
    # crook: an arc from the top of the pole over to the hook
    prev = Vector((0, 0, 2.24))
    for k in range(1, 9):
        t = k / 8
        a = math.pi * t
        p = Vector((0.22 - 0.22 * math.cos(a), 0, 2.24 + 0.2 * math.sin(a)))
        objs.append(P.rope_between("crook%d" % k, prev, p, r=0.02, m=fe))
        prev = p
    # scroll under the arm
    prev = Vector((0.0, 0, 1.95))
    for k in range(1, 7):
        t = k / 6
        p = Vector((0.2 * math.sin(t * math.pi * 0.8), 0, 1.95 + 0.25 * t))
        objs.append(P.rope_between("scroll%d" % k, prev, p, r=0.009, m=fe))
        prev = p
    objs.append(kit.torus("hook", 0.022, 0.006, fe, loc=(0.44, 0, 2.17), rot=(90, 0, 0), major=14, minor=6))
    return objs, [], {"hook": (0.44, 0, 2.148)}


def build_lamp_post_timber():
    """A street lamp: a tall timber post on a stone plinth, a lantern platform on top with a little roof."""
    wd = P.beam()
    objs = []
    objs.append(kit.box("plinth", (0.4, 0.4, 0.3), P.block_stone(), loc=(0, 0, 0.15), bevel=0.03, taper=(0.82, 0.82)))
    objs.append(kit.box("post", (0.14, 0.14, 2.25), wd, loc=(0, 0, 0.3 + 1.125), grain="z", bevel=0.018))
    objs.append(kit.box("shelf", (0.32, 0.32, 0.04), P.dark_wood(), loc=(0, 0, 2.57), bevel=0.008))
    for sx in (-1, 1):
        for sy in (-1, 1):
            objs.append(kit.box("pin%d%d" % (sx, sy), (0.025, 0.025, 0.42), P.iron(), loc=(sx * 0.14, sy * 0.14, 2.8), bevel=0.003))
    for s in (-1, 1):
        objs.append(kit.box("roof%d" % s, (0.42, 0.25, 0.025), P.planks(), loc=(0, s * 0.1, 3.06), rot=(s * 30, 0, 0),
                            grain="x", bevel=0.005))
    return objs, [], {"seat": (0, 0, 2.59)}


def build_lamp_post_iron():
    """A cast-iron street lamp post with a side bracket and a hook."""
    fe = P.dark_iron()
    objs = []
    objs.append(kit.box("plinth", (0.34, 0.34, 0.22), P.block_stone(), loc=(0, 0, 0.11), bevel=0.03, taper=(0.85, 0.85)))
    objs.append(P.lathe("foot", [(0.12, 0.22), (0.1, 0.28), (0.06, 0.36), (0.045, 0.5)], fe, segments=16))
    objs.append(kit.cyl("pole", 0.04, 2.45, fe, loc=(0, 0, 0.5 + 1.225), verts=14, r2=0.032))
    objs.append(kit.cyl("ring", 0.05, 0.05, fe, loc=(0, 0, 1.4), verts=14, bevel=0.012))
    objs.append(kit.cyl("finial", 0.045, 0.12, fe, loc=(0, 0, 3.0), r2=0.0, verts=12))
    objs.append(kit.box("arm", (0.55, 0.035, 0.035), fe, loc=(0.27, 0, 2.85), bevel=0.006))
    prev = Vector((0.03, 0, 2.55))
    for k in range(1, 7):
        t = k / 6
        p = Vector((0.03 + 0.4 * t, 0, 2.55 + 0.28 * math.sin(t * math.pi / 2)))
        objs.append(P.rope_between("strut%d" % k, prev, p, r=0.012, m=fe))
        prev = p
    objs.append(kit.torus("hook", 0.022, 0.006, fe, loc=(0.5, 0, 2.8), rot=(90, 0, 0), major=14, minor=6))
    return objs, [], {"hook": (0.5, 0, 2.778)}


# -------------------------------------------------------------------------------------------- torch stands

def build_torch_stand_iron():
    """A wrought-iron torch stand: three splayed feet, a twisted shaft, a cup holding a cloth-wrapped torch."""
    fe = P.dark_iron()
    objs = []
    for i in range(3):
        a = 2 * math.pi * i / 3
        foot = P.rope_between("foot%d" % i, (0, 0, 0.32), (0.26 * math.cos(a), 0.26 * math.sin(a), 0.02), r=0.016, m=fe)
        objs.append(foot)
        objs.append(kit.cyl("toe%d" % i, 0.03, 0.02, fe, loc=(0.26 * math.cos(a), 0.26 * math.sin(a), 0.01), verts=10))
    objs.append(kit.cyl("shaft", 0.022, 1.3, fe, loc=(0, 0, 0.3 + 0.65), verts=8))
    for k in range(10):
        objs.append(kit.torus("twist%d" % k, 0.024, 0.005, fe, loc=(0, 0, 0.45 + k * 0.1), rot=(20, 0, k * 36), major=10,
                              minor=4))
    objs.append(P.lathe("cup", [(0.02, 1.55), (0.05, 1.6), (0.075, 1.72), (0.08, 1.74)], fe, segments=16, solid=0.006))
    t, flame = P.torch("torch", (0, 0, 1.6), length=0.42)
    objs += t
    return objs, [flame]


def build_torch_stand_post():
    """A timber post with an iron wall-sconce ring holding a torch, on a stone footing."""
    wd = P.beam()
    fe = P.iron()
    objs = []
    objs.append(kit.box("base", (0.3, 0.3, 0.14), P.block_stone(), loc=(0, 0, 0.07), bevel=0.03, taper=(0.85, 0.85)))
    objs.append(kit.box("post", (0.12, 0.12, 1.7), wd, loc=(0, 0, 0.14 + 0.85), grain="z", bevel=0.015))
    objs.append(kit.box("band", (0.13, 0.13, 0.04), fe, loc=(0, 0, 1.55), bevel=0.006))
    objs.append(kit.box("bracket", (0.16, 0.03, 0.03), fe, loc=(0.13, 0, 1.55), bevel=0.004))
    objs.append(kit.torus("ring", 0.04, 0.008, fe, loc=(0.2, 0, 1.55), major=14, minor=5))
    objs.append(kit.torus("ring2", 0.035, 0.007, fe, loc=(0.2, 0, 1.38), major=14, minor=5))
    objs.append(kit.box("bracket2", (0.16, 0.025, 0.025), fe, loc=(0.13, 0, 1.38), bevel=0.004))
    t, flame = P.torch("torch", (0.2, 0, 1.3), length=0.46, tilt=(0, 8, 0))
    objs += t
    return objs, [flame]


# ----------------------------------------------------------------------------------------------- braziers

def _coals(name, r, z, n=26, seed=2):
    rnd = random.Random(seed)
    out = []
    for i in range(n):
        a = rnd.uniform(0, 2 * math.pi)
        d = rnd.uniform(0, r)
        out.append(P.rock("%s%d" % (name, i), (rnd.uniform(0.05, 0.09), rnd.uniform(0.05, 0.09), rnd.uniform(0.035, 0.06)),
                          loc=(d * math.cos(a), d * math.sin(a), z + rnd.uniform(0, 0.03)), m=P.coal() if i % 3 else P.charred(),
                          seed=seed * 100 + i))
    return out


def build_brazier_tripod():
    """An iron fire bowl on three curved legs, full of glowing coals."""
    fe = P.dark_iron()
    objs = []
    bowl = P.lathe("bowl", [(0.08, 0.62), (0.2, 0.64), (0.33, 0.72), (0.4, 0.84), (0.42, 0.88)], fe, segments=32,
                   solid=0.012)
    objs.append(bowl)
    objs.append(kit.torus("rim", 0.42, 0.014, fe, loc=(0, 0, 0.88)))
    for i in range(3):
        a = 2 * math.pi * i / 3 + 0.3
        prev = None
        for k in range(8):
            t = k / 7
            rr = 0.22 + 0.12 * math.sin(t * math.pi) - 0.02 * t
            p = Vector((rr * math.cos(a), rr * math.sin(a), 0.03 + 0.72 * (1 - t)))
            if prev is not None:
                objs.append(P.rope_between("leg%d_%d" % (i, k), prev, p, r=0.02, m=fe))
            prev = p
        objs.append(kit.cyl("pad%d" % i, 0.035, 0.03, fe, loc=(prev.x, prev.y, 0.015), verts=10))
    objs.append(kit.torus("tie", 0.24, 0.012, fe, loc=(0, 0, 0.36)))
    objs += _coals("coal", 0.3, 0.78)
    return objs, [(0, 0, 0.86)]


def build_brazier_stone():
    """A stone pedestal brazier: a turned stone column carrying an iron fire dish of coals."""
    objs = []
    st = P.block_stone()
    objs.append(kit.box("foot", (0.5, 0.5, 0.12), st, loc=(0, 0, 0.06), bevel=0.02))
    objs.append(P.lathe("column", [(0.17, 0.12), (0.14, 0.2), (0.12, 0.3), (0.11, 0.6), (0.13, 0.7), (0.2, 0.78),
                                   (0.22, 0.82)], st, segments=24, cap_top=True))
    dish = P.lathe("dish", [(0.1, 0.8), (0.3, 0.84), (0.38, 0.95), (0.4, 0.98)], P.dark_iron(), segments=32, solid=0.012)
    objs.append(dish)
    objs.append(kit.torus("rim", 0.4, 0.013, P.dark_iron(), loc=(0, 0, 0.98)))
    objs += _coals("coal", 0.28, 0.9, n=22, seed=5)
    return objs, [(0, 0, 0.98)]


# ----------------------------------------------------------------------------------------------- campfire

def build_campfire_logs():
    """Campfire wood for the stone fire pit: a teepee of split logs over ash and embers (no stones)."""
    objs = []
    rnd = random.Random(7)
    objs.append(P.lathe("ashbed", [(0.36, 0.0), (0.3, 0.018), (0.15, 0.03), (0.0, 0.034)], P.ash(), segments=24))
    for i in range(7):
        a = 2 * math.pi * i / 7 + rnd.uniform(-0.15, 0.15)
        L = rnd.uniform(0.5, 0.62)
        lean = 36 + rnd.uniform(-5, 5)
        r = rnd.uniform(0.035, 0.05)
        cx = math.cos(a) * 0.12
        cy = math.sin(a) * 0.12
        lg = P.log("log%d" % i, r, L, loc=(cx, cy, 0.03 + math.cos(math.radians(lean)) * L / 2 * 0.95),
                   rot=(0, -lean, math.degrees(a)))
        # rotate about z so the log leans in toward the centre
        objs.append(lg)
    objs += _coals("ember", 0.18, 0.025, n=14, seed=11)
    return objs, [(0, 0, 0.12)]


def build_campfire_ring():
    """A campfire ringed with fieldstones, crossed logs and embers."""
    objs = []
    rnd = random.Random(19)
    n = 11
    for i in range(n):
        a = 2 * math.pi * i / n
        s = rnd.uniform(0.16, 0.22)
        objs.append(P.rock("st%d" % i, (s, s * rnd.uniform(0.8, 1.1), s * rnd.uniform(0.6, 0.8)),
                           loc=(0.44 * math.cos(a), 0.44 * math.sin(a), s * 0.25), seed=i + 40))
    objs.append(P.lathe("ashbed", [(0.38, 0.0), (0.32, 0.015), (0.15, 0.025), (0.0, 0.028)], P.ash(), segments=24))
    for i in range(4):
        a = math.pi / 4 * i * 1.1
        objs.append(P.log("log%d" % i, 0.045, 0.62, loc=(0, 0, 0.06 + i * 0.05), rot=(0, 90, math.degrees(a))))
    objs += _coals("ember", 0.2, 0.02, n=16, seed=23)
    return objs, [(0, 0, 0.2)]
