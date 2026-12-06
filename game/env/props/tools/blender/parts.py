"""Shared sub-assemblies and materials for env_props models (Blender coordinates: z up, the front faces -y)."""
import math

import bmesh
import bpy
from mathutils import Matrix, Vector

import kit


# ------------------------------------------------------------------------------------------------ materials

def iron():
    return kit.mat("iron", "rusty_metal_sheet", tint=(0.36, 0.34, 0.32), rough=0.62, metal=0.65, use_arm=False)


def dark_iron():
    return kit.mat("dark_iron", "rusty_metal_sheet", tint=(0.2, 0.19, 0.18), rough=0.7, metal=0.55, use_arm=False)


def rust_iron():
    return kit.mat("rust_iron", "rusty_metal_sheet", tint=(0.62, 0.44, 0.32), rough=0.82, metal=0.3, use_arm=False)


def brass():
    return kit.mat("brass", "green_metal_rust", tint=(0.8, 0.58, 0.26), rough=0.32, metal=1.0, use_arm=False,
                   use_diffuse=False, normal=0.5)


def gold():
    return kit.mat("gold", "green_metal_rust", tint=(1.0, 0.76, 0.33), rough=0.22, metal=1.0, use_arm=False,
                   use_diffuse=False, normal=0.35)


def beam():
    return kit.mat("beam_wood", "rough_wood", tint=(0.78, 0.68, 0.56))


def dark_wood():
    return kit.mat("dark_wood", "fine_grained_wood")


def pale_wood():
    return kit.mat("pale_wood", "brown_planks_04", tint=(1.0, 0.9, 0.76))


def planks():
    return kit.mat("planks", "medieval_wood")


def bark():
    return kit.mat("bark", "bark_brown_02")


def end_grain():
    return kit.mat("end_grain", "brown_planks_04", tint=(1.0, 0.86, 0.66))


def charred():
    return kit.mat("charred", "fine_grained_wood", tint=(0.16, 0.13, 0.11), rough=0.95, use_arm=False)


def stone():
    return kit.mat("stone", "stacked_stone_wall")


def block_stone():
    return kit.mat("block_stone", "medieval_blocks_02", tint=(0.62, 0.75, 0.88))


def slate_stone():
    return kit.mat("slate_stone", "castle_wall_slates")


def canvas():
    return kit.mat("canvas_cloth", "hessian_230", tint=(1.0, 0.97, 0.9), double_sided=True)


def sackcloth():
    return kit.mat("sack_cloth", "hessian_230")


def rope():
    return kit.mat("rope", "hessian_230", tint=(0.95, 0.8, 0.6), normal=1.5)


def fur():
    return kit.mat("fur_cloth", "curly_teddy_natural", tint=(0.55, 0.42, 0.3))


def leather():
    return kit.mat("leather", "fabric_leather_02", tint=(0.6, 0.45, 0.32))


def bone():
    return kit.mat("bone", "plaster_grey_04", tint=(0.74, 0.68, 0.56), rough=0.55, use_arm=False, use_diffuse=False)


def antler():
    return kit.mat("antler", "plaster_grey_04", tint=(0.5, 0.4, 0.3), rough=0.6, use_arm=False, use_diffuse=False)


def paper():
    return kit.mat("paper", "beige_wall_001", tint=(0.88, 0.82, 0.68), use_diffuse=False, double_sided=True)


def wax():
    return kit.mat("wax", "painted_plaster_wall", tint=(0.92, 0.88, 0.76), rough=0.45, use_arm=False, normal=0.3,
                   use_diffuse=False)


def straw():
    return kit.mat("straw", "reed_roof_04", tint=(1.0, 0.9, 0.62))


def coal():
    return kit.mat("coal_glow", "fine_grained_wood", tint=(0.08, 0.06, 0.05), rough=0.9, use_arm=False,
                   emission=(1.0, 0.32, 0.08, 1.5))


def ash():
    return kit.mat("ash", "plaster_grey_04", tint=(0.42, 0.4, 0.38), rough=0.95, use_arm=False)


def red_cloth():
    return kit.mat("banner_cloth", "wool_boucle", tint=(0.55, 0.12, 0.1), use_diffuse=False, double_sided=True)


# ---------------------------------------------------------------------------------------------- sub-parts

def chain(name, a, b, m, link=0.05, thick=0.007):
    """Iron chain from a to b: alternating links."""
    a = Vector(a)
    b = Vector(b)
    d = b - a
    n = max(int(d.length / (link * 0.72)), 1)
    out = []
    rot_to = d.normalized().to_track_quat("Z", "Y")
    for i in range(n):
        c = a + d * ((i + 0.5) / n)
        ob = kit.torus("%s_%d" % (name, i), link * 0.36, thick, m, major=12, minor=6)
        sx = Matrix.Diagonal((1.0, 1.0, 1.0, 1.0))
        # stretch the ring into a link along its local Y, then point Y along the chain
        ob.data.transform(Matrix.Diagonal((1.0, 1.55, 1.0, 1.0)))
        ob.data.transform(Matrix.Rotation(math.radians(90), 4, "X"))
        ob.data.transform(Matrix.Rotation(math.radians(90 if i % 2 else 0), 4, "Z"))
        ob.data.transform(rot_to.to_matrix().to_4x4())
        ob.data.transform(Matrix.Translation(c))
        out.append(ob)
    return out


def rope_between(name, a, b, r=0.012, m=None):
    a = Vector(a)
    b = Vector(b)
    d = b - a
    ob = kit.cyl(name, r, d.length, m or rope(), verts=8, bevel=0)
    q = d.normalized().to_track_quat("Z", "Y")
    ob.data.transform(q.to_matrix().to_4x4())
    ob.data.transform(Matrix.Translation((a + b) / 2))
    return ob


def lashing(name, at, r, m=None, turns=3, axis="z"):
    """A few turns of rope round a post or joint."""
    out = []
    for i in range(turns):
        rot = {"z": (0, 0, 0), "x": (0, 90, 0), "y": (90, 0, 0)}[axis]
        off = Vector((0, 0, 0))
        off["xyz".index(axis)] = (i - (turns - 1) / 2) * 0.022
        out.append(kit.torus("%s_%d" % (name, i), r + 0.008, 0.009, m or rope(), loc=Vector(at) + off, rot=rot,
                             major=16, minor=5))
    return out


def lathe(name, profile, m, loc=(0, 0, 0), rot=(0, 0, 0), segments=32, solid=0.0, smooth=True, cap_top=False):
    """A turned shape: profile is [(radius, z), ...] from bottom to top, spun round Z."""
    bm = bmesh.new()
    rings = []
    for (r, z) in profile:
        ring = []
        for i in range(segments):
            a = 2 * math.pi * i / segments
            ring.append(bm.verts.new((r * math.cos(a), r * math.sin(a), z)))
        rings.append(ring)
    for k in range(len(rings) - 1):
        for i in range(segments):
            j = (i + 1) % segments
            bm.faces.new((rings[k][i], rings[k][j], rings[k + 1][j], rings[k + 1][i]))
    if profile[0][0] > 0.001:
        bm.faces.new(list(reversed(rings[0])))
    if cap_top and profile[-1][0] > 0.001:
        bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    ob = kit._new_obj(name, bm)
    if solid > 0:
        md = ob.modifiers.new("solid", "SOLIDIFY")
        md.thickness = solid
        md.offset = -1
        kit._apply(ob, md)
    kit.uv_cyl(ob, m)
    kit._place(ob, m, loc, rot, smooth=smooth)
    return ob


def log(name, r, length, loc=(0, 0, 0), rot=(0, 0, 0), knots=True, split=False):
    """A firewood log or a fallen-branch length: bark round the side, end grain on the cut ends."""
    out = []
    side = kit.cyl(name, r, length, bark(), verts=14, bevel=0.0, cap=False)
    # roughen the silhouette a little
    me = side.data
    for v in me.vertices:
        k = 1.0 + 0.06 * math.sin(v.co.z * 23.0 + v.co.x * 41.0) + 0.04 * math.sin(v.co.y * 37.0)
        v.co.x *= k
        v.co.y *= k
    out.append(side)
    for s in (-1, 1):
        cap = kit.cyl(name + "_end%d" % (s + 1), r * 0.98, 0.01, end_grain(), verts=14, bevel=0.0,
                      loc=(0, 0, s * (length / 2 - 0.005)))
        out.append(cap)
    ob = kit.join(out, name)
    ob.rotation_euler = [math.radians(a) for a in rot]
    ob.location = loc
    bpy.context.view_layer.update()
    ob.data.transform(ob.matrix_world)
    ob.matrix_world = Matrix.Identity(4)
    return ob


def split_log(name, r, length, loc=(0, 0, 0), rot=(0, 0, 0)):
    """A quartered firewood piece: bark on the round, pale split wood on the two flat faces."""
    bm = bmesh.new()
    seg = 6
    pts = [(0.0, 0.0)] + [(r * math.cos(a), r * math.sin(a)) for a in [math.pi / 2 * i / seg for i in range(seg + 1)]]
    vb = [bm.verts.new((x, y, -length / 2)) for x, y in pts]
    vt = [bm.verts.new((x, y, length / 2)) for x, y in pts]
    n = len(pts)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((vb[i], vb[j], vt[j], vt[i]))
    bm.faces.new(list(reversed(vb)))
    bm.faces.new(vt)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    ob = kit._new_obj(name, bm)
    ob.data.materials.append(bark())
    ob.data.materials.append(pale_wood())
    for p in ob.data.polygons:
        c = p.center
        flat = abs(p.normal.z) > 0.7 or (abs(c.x) < 0.002 or abs(c.y) < 0.002) or (
            abs(p.normal.x) > 0.99 or abs(p.normal.y) > 0.99)
        p.material_index = 1 if flat else 0
    kit.uv_box(ob, pale_wood(), "z")
    kit._place(ob, bark(), loc, rot)
    # _place appended bark again as slot 2; keep slots 0/1 only
    while len(ob.data.materials) > 2:
        ob.data.materials.pop()
    return ob


def torch(name, at, length=0.5, tilt=(0, 0, 0)):
    """A hand torch: wooden haft, cloth-wrapped head, charred top. Returns (objs, flame position)."""
    x, y, z = at
    haft = kit.cyl(name + "_haft", 0.022, length, beam(), loc=(0, 0, length / 2), r2=0.028, verts=10, bevel=0.004)
    head = kit.cyl(name + "_head", 0.045, 0.13, sackcloth(), loc=(0, 0, length + 0.02), r2=0.05, verts=12, bevel=0.01)
    wraps = [kit.torus(name + "_wrap%d" % i, 0.047, 0.007, rope(), loc=(0, 0, length - 0.03 + i * 0.05), major=14,
                       minor=5) for i in range(3)]
    top = kit.cyl(name + "_char", 0.04, 0.03, charred(), loc=(0, 0, length + 0.09), r2=0.025, verts=12, bevel=0.008)
    objs = [haft, head, top] + wraps
    ob = kit.join(objs, name)
    ob.rotation_euler = [math.radians(a) for a in tilt]
    ob.location = (x, y, z)
    bpy.context.view_layer.update()
    flame = ob.matrix_world @ Vector((0, 0, length + 0.12))
    ob.data.transform(ob.matrix_world)
    ob.matrix_world = Matrix.Identity(4)
    return [ob], tuple(flame)


def rock(name, size, loc=(0, 0, 0), m=None, seed=0):
    """A rounded fieldstone: an icosphere pushed about, flattened at the bottom."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=2, radius=0.5)
    import random
    rnd = random.Random(seed)
    for v in bm.verts:
        k = 1.0 + rnd.uniform(-0.12, 0.12)
        v.co *= k
        v.co.x *= size[0]
        v.co.y *= size[1]
        v.co.z *= size[2]
        if v.co.z < -size[2] * 0.3:
            v.co.z = -size[2] * 0.3 + (v.co.z + size[2] * 0.3) * 0.2
    ob = kit._new_obj(name, bm)
    m = m or stone()
    kit.uv_box(ob, m, "z")
    kit._place(ob, m, loc, (0, 0, rnd.uniform(0, 360)), smooth=True)
    return ob


def coin_pile(name, r, h, loc=(0, 0, 0), seed=1, coins=40, coin_r=0.022):
    """A heap of gold coins: a low mound shingled with tilted coins, and loose coins round its foot."""
    import random
    rnd = random.Random(seed)
    prof = [(r, 0.0), (r * 0.85, h * 0.35), (r * 0.5, h * 0.8), (0.0, h)]
    out = [lathe(name + "_mound", prof, gold(), loc=loc, segments=24)]

    def height(d):
        for (r0, z0), (r1, z1) in zip(prof, prof[1:]):
            if r1 <= d <= r0:
                return z0 + (z1 - z0) * (r0 - d) / max(r0 - r1, 1e-6)
        return 0.0

    for i in range(coins):
        a = rnd.uniform(0, 2 * math.pi)
        d = r * math.sqrt(rnd.uniform(0, 1)) * (1.3 if i % 5 == 0 else 1.0)
        hz = height(d)
        slope = math.degrees(math.atan2(height(max(d - 0.02, 0.0)) - height(d + 0.02), 0.04)) if d < r else 0.0
        tilt = Matrix.Rotation(math.radians(slope + rnd.uniform(-20, 20)), 4, "X")
        spin = Matrix.Rotation(a + math.pi / 2, 4, "Z")
        c = kit.cyl("%s_c%d" % (name, i), coin_r, 0.004, gold(), verts=10, bevel=0.0)
        c.data.transform(Matrix.Translation((loc[0] + d * math.cos(a), loc[1] + d * math.sin(a),
                                             loc[2] + hz + 0.003)) @ spin @ tilt)
        out.append(c)
    return out
