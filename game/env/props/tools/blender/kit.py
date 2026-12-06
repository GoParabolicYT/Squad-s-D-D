"""env_props Blender kit: build props from bevelled parts with Poly Haven PBR materials, bake ambient occlusion
into vertex colours, export glTF whose textures point at the shared Poly Haven files (no copies, one GPU copy).

Runs inside a private headless Blender (never the shared MCP instance):
    blender --background --factory-startup --python game/env/props/tools/blender/build.py -- <model> ...
Units are metres, Blender Z up (glTF export turns it to Godot's Y up). Every part is modelled in its own local
frame with its grain along a named local axis, UV-mapped at world scale (1 UV unit = the set's tile_m), then
placed; nothing is scaled after UV mapping.
"""
import math
import os
import json

import bmesh
import bpy
from mathutils import Matrix, Vector

ROOT = os.environ.get("LANTERN_ROOT", "")
PH = os.path.join(ROOT, "assets", "hq", "polyhaven")
OUT = os.path.join(ROOT, "assets", "hq", "envprops")

# Texture sets: Poly Haven id, metres per texture repeat, grain direction in the image ("v" vertical, "u").
SETS = {
    "rough_wood": (1.0, "v"),          # grey weathered beam wood (the table's own "wood" set)
    "fine_grained_wood": (0.6, "v"),   # dark brown board
    "medieval_wood": (1.6, "v"),       # nailed planks
    "dark_planks": (1.6, "u"),
    "weathered_planks": (1.6, "v"),
    "bark_brown_02": (1.0, "v"),
    "pine_bark": (1.2, "v"),
    "stacked_stone_wall": (1.4, "u"),
    "medieval_blocks_02": (2.0, "u"),
    "rock_wall_10": (2.0, "u"),
    "castle_wall_slates": (2.0, "u"),
    "rusty_metal_sheet": (0.6, "u"),
    "green_metal_rust": (0.5, "u"),
    "hessian_230": (0.27, "u"),
    "curly_teddy_natural": (0.33, "u"),
    "fabric_leather_02": (0.5, "u"),
    "plaster_grey_04": (0.4, "u"),
    "beige_wall_001": (0.35, "u"),
    "painted_plaster_wall": (0.5, "u"),
    "reed_roof_04": (1.2, "v"),
    "wool_boucle": (0.35, "u"),
    "brown_leather": (0.4, "u"),
    "brown_planks_04": (0.8, "u"),
}

_mats = {}


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _mats.clear()


def _tex_path(set_id, kind):
    folder = os.path.join(PH, set_id)
    names = {"diff": ("diff", "diffuse"), "nor": ("nor_gl",), "arm": ("arm",)}[kind]
    for res in ("2k", "4k", "1k", "8k"):
        for n in names:
            p = os.path.join(folder, "%s_%s_%s.jpg" % (set_id, n, res))
            if os.path.exists(p):
                return p
    return None


def _img(path, non_color):
    im = bpy.data.images.load(path, check_existing=True)
    if non_color:
        im.colorspace_settings.name = "Non-Color"
    return im


def mat(name, set_id=None, tint=(1, 1, 1), rough=None, metal=0.0, use_arm=True, use_diffuse=True, normal=1.0,
        emission=None, double_sided=False):
    """A Principled material on a Poly Haven set. tint multiplies the albedo (exported as baseColorFactor).
    rough/metal: plain numbers (rough None = from the ARM map). use_diffuse False: flat tint colour + relief."""
    key = name
    if key in _mats:
        return _mats[key]
    if max(tint) > 1.0:
        print("note: glTF clamps colour factors to 1; tint of", name, "clamped")
        tint = tuple(min(t, 1.0) for t in tint)
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.use_backface_culling = not double_sided
    nt = m.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    x = -700
    if set_id:
        diff = _tex_path(set_id, "diff")
        nor = _tex_path(set_id, "nor")
        arm = _tex_path(set_id, "arm")
        if use_diffuse and diff:
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = _img(diff, False)
            t.location = (x, 300)
            if tuple(tint) != (1, 1, 1):
                mix = nt.nodes.new("ShaderNodeMix")
                mix.data_type = "RGBA"
                mix.blend_type = "MULTIPLY"
                mix.inputs[0].default_value = 1.0
                mix.location = (-300, 300)
                nt.links.new(t.outputs["Color"], mix.inputs[6])
                mix.inputs[7].default_value = (tint[0], tint[1], tint[2], 1.0)
                nt.links.new(mix.outputs[2], bsdf.inputs["Base Color"])
            else:
                nt.links.new(t.outputs["Color"], bsdf.inputs["Base Color"])
        else:
            bsdf.inputs["Base Color"].default_value = (tint[0], tint[1], tint[2], 1.0)
        if nor and normal > 0:
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = _img(nor, True)
            t.location = (x, -300)
            nm = nt.nodes.new("ShaderNodeNormalMap")
            nm.inputs["Strength"].default_value = normal
            nm.location = (-300, -300)
            nt.links.new(t.outputs["Color"], nm.inputs["Color"])
            nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
        if use_arm and arm and rough is None:
            t = nt.nodes.new("ShaderNodeTexImage")
            t.image = _img(arm, True)
            t.location = (x, 0)
            sep = nt.nodes.new("ShaderNodeSeparateColor")
            sep.location = (-300, 0)
            nt.links.new(t.outputs["Color"], sep.inputs["Color"])
            nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
            nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
        else:
            bsdf.inputs["Roughness"].default_value = 0.6 if rough is None else rough
            bsdf.inputs["Metallic"].default_value = metal
    else:
        bsdf.inputs["Base Color"].default_value = (tint[0], tint[1], tint[2], 1.0)
        bsdf.inputs["Roughness"].default_value = 0.6 if rough is None else rough
        bsdf.inputs["Metallic"].default_value = metal
    if emission:
        bsdf.inputs["Emission Color"].default_value = (emission[0], emission[1], emission[2], 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission[3] if len(emission) > 3 else 2.0
    m["tile_m"] = SETS.get(set_id, (1.0, "u"))[0] if set_id else 1.0
    m["grain"] = SETS.get(set_id, (1.0, "u"))[1] if set_id else "u"
    _mats[key] = m
    return m


# ---------------------------------------------------------------------------------------------------- shapes

def _new_obj(name, bm):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def _bevel(ob, width, segments=2, angle=50):
    if width <= 0:
        return
    md = ob.modifiers.new("bevel", "BEVEL")
    md.width = width
    md.segments = segments
    md.limit_method = "ANGLE"
    md.angle_limit = math.radians(angle)
    md.harden_normals = False
    _apply(ob, md)


def _apply(ob, md):
    with bpy.context.temp_override(object=ob, active_object=ob, selected_objects=[ob]):
        bpy.ops.object.modifier_apply(modifier=md.name)


def box(name, size, m, loc=(0, 0, 0), rot=(0, 0, 0), bevel=0.01, grain=None, segs=2, taper=None):
    """A bevelled box (size x, y, z in metres, centred). grain: local axis 'x'|'y'|'z' the wood grain runs
    along (default the longest). taper: (sx, sy) scale of the top face, for legs and pedestals."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
        if taper and v.co.z > 0:
            v.co.x *= taper[0]
            v.co.y *= taper[1]
    ob = _new_obj(name, bm)
    _bevel(ob, min(bevel, min(size) * 0.45), segs)
    g = grain or "xyz"[max(range(3), key=lambda i: size[i])]
    uv_box(ob, m, g)
    _place(ob, m, loc, rot)
    return ob


def cyl(name, r, h, m, loc=(0, 0, 0), rot=(0, 0, 0), verts=20, bevel=0.006, r2=None, cap=True, segs=2,
        end_set=None):
    """A cylinder along local Z, base at z = -h/2 (r2 = top radius for a taper)."""
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=cap, cap_tris=False, segments=verts, radius1=r, radius2=(r if r2 is None else r2),
                          depth=h)
    ob = _new_obj(name, bm)
    _bevel(ob, min(bevel, r * 0.4), segs, angle=40)
    uv_cyl(ob, m)
    _place(ob, m, loc, rot, smooth=True)
    return ob


def torus(name, R, r, m, loc=(0, 0, 0), rot=(0, 0, 0), major=32, minor=10):
    bm = bmesh.new()
    verts = []
    for i in range(major):
        a = 2 * math.pi * i / major
        ring = []
        for j in range(minor):
            b = 2 * math.pi * j / minor
            p = Vector(((R + r * math.cos(b)) * math.cos(a), (R + r * math.cos(b)) * math.sin(a), r * math.sin(b)))
            ring.append(bm.verts.new(p))
        verts.append(ring)
    for i in range(major):
        for j in range(minor):
            a = verts[i][j]
            b = verts[(i + 1) % major][j]
            c = verts[(i + 1) % major][(j + 1) % minor]
            d = verts[i][(j + 1) % minor]
            bm.faces.new((a, b, c, d))
    ob = _new_obj(name, bm)
    uv_box(ob, m, "z")
    _place(ob, m, loc, rot, smooth=True)
    return ob


def mesh_from(name, verts, faces, m, loc=(0, 0, 0), rot=(0, 0, 0), smooth=False, grain="z", bevel=0.0, solid=0.0):
    bm = bmesh.new()
    vs = [bm.verts.new(Vector(v)) for v in verts]
    for f in faces:
        try:
            bm.faces.new([vs[i] for i in f])
        except ValueError:
            pass
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    ob = _new_obj(name, bm)
    if solid > 0:
        md = ob.modifiers.new("solid", "SOLIDIFY")
        md.thickness = solid
        md.offset = 0
        _apply(ob, md)
    _bevel(ob, bevel)
    uv_box(ob, m, grain)
    _place(ob, m, loc, rot, smooth=smooth)
    return ob


def _place(ob, m, loc, rot, smooth=False):
    ob.data.materials.append(m)
    me = ob.data
    for p in me.polygons:
        p.use_smooth = True
    try:
        me.set_sharp_from_angle(angle=math.radians(25 if not smooth else 60))
    except Exception:
        pass
    ob.rotation_euler = [math.radians(a) for a in rot]
    ob.location = loc
    bpy.context.view_layer.update()
    me.transform(ob.matrix_world)
    ob.matrix_world = Matrix.Identity(4)


# ------------------------------------------------------------------------------------------------------- UVs

def uv_box(ob, m, grain="z"):
    """World-scale box UVs in the object's local frame: each face projects on its dominant axis; the grain axis
    maps to the texture's grain direction."""
    tile = float(m.get("tile_m", 1.0))
    tex_grain = m.get("grain", "u")
    gi = "xyz".index(grain)
    me = ob.data
    if not me.uv_layers:
        me.uv_layers.new(name="UVMap")
    uv = me.uv_layers.active.data
    for p in me.polygons:
        n = p.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        others = [i for i in range(3) if i != ax]
        if gi in others:
            along = gi
            across = others[0] if others[1] == gi else others[1]
        else:
            along, across = others[1], others[0]
        for li in p.loop_indices:
            co = me.vertices[me.loops[li].vertex_index].co
            a = co[along] / tile
            c = co[across] / tile
            uv[li].uv = (c, a) if tex_grain == "v" else (a, c)


def uv_cyl(ob, m):
    """Cylindrical UVs round local Z (grain along Z); caps get planar UVs."""
    tile = float(m.get("tile_m", 1.0))
    tex_grain = m.get("grain", "u")
    me = ob.data
    if not me.uv_layers:
        me.uv_layers.new(name="UVMap")
    uv = me.uv_layers.active.data
    for p in me.polygons:
        cap = abs(p.normal.z) > 0.7
        angs = []
        for li in p.loop_indices:
            co = me.vertices[me.loops[li].vertex_index].co
            angs.append(math.atan2(co.y, co.x))
        # keep a face from wrapping across the seam
        if max(angs) - min(angs) > math.pi:
            angs = [a + 2 * math.pi if a < 0 else a for a in angs]
        for k, li in enumerate(p.loop_indices):
            co = me.vertices[me.loops[li].vertex_index].co
            if cap:
                a, c = co.x / tile, co.y / tile
            else:
                rr = math.hypot(co.x, co.y)
                a = co.z / tile
                c = angs[k] * max(rr, 0.01) / tile
            uv[li].uv = (c, a) if tex_grain == "v" else (a, c)


# ---------------------------------------------------------------------------------------------- finishing

def join(objs, name):
    objs = [o for o in objs if o is not None]
    if len(objs) == 1:
        objs[0].name = name
        return objs[0]
    with bpy.context.temp_override(active_object=objs[0], selected_editable_objects=objs, selected_objects=objs):
        bpy.ops.object.join()
    objs[0].name = name
    objs[0].data.name = name
    return objs[0]


def bake_ao(objs, samples=48, distance=0.25, strength=1.0):
    """Ambient occlusion into a vertex colour layer (the glTF COLOR_0 Godot multiplies the albedo by)."""
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    try:
        bpy.context.scene.world = bpy.context.scene.world or bpy.data.worlds.new("w")
        sc.world.light_settings.distance = distance
    except Exception:
        pass
    for ob in objs:
        me = ob.data
        # finer AO on big flat faces: the bake samples per vertex
        if not me.color_attributes:
            me.color_attributes.new(name="AO", type="BYTE_COLOR", domain="CORNER")
        me.color_attributes.active_color = me.color_attributes["AO"]
        for o in bpy.context.scene.objects:
            o.select_set(False)
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        try:
            bpy.ops.object.bake(type="AO", target="VERTEX_COLORS")
        except Exception as e:  # keep going without AO rather than fail the model
            print("AO bake failed on", ob.name, e)
            continue
        if strength != 1.0:
            ca = me.color_attributes["AO"]
            for d in ca.data:
                c = d.color
                v = 1.0 - (1.0 - c[0]) * strength
                d.color = (v, v, v, 1.0)
        # lift the floor so AO darkens creases, never whole faces
        ca = me.color_attributes["AO"]
        for d in ca.data:
            v = 0.35 + 0.65 * d.color[0]
            d.color = (v, v, v, 1.0)


def subdivide_flat(ob, cuts=2):
    """Extra edge loops on big flat faces so the vertex AO has somewhere to land."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    edges = [e for e in bm.edges if e.calc_length() > 0.25]
    if edges:
        bmesh.ops.subdivide_edges(bm, edges=edges, cuts=cuts, use_grid_fill=True)
    bm.to_mesh(ob.data)
    bm.free()


def ground(objs):
    """Moves the parts so the lowest vertex sits on z = 0 and the footprint is centred on x = y = 0."""
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for ob in objs:
        for v in ob.data.vertices:
            w = ob.matrix_world @ v.co
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
    off = Vector((-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z))
    for ob in objs:
        ob.data.transform(Matrix.Translation(off))
    return lo + off, hi + off, off


def export(name, objs, flames=(), extra=None):
    """glTF (separate) into assets/hq/envprops/<name>/, textures pointing at the shared Poly Haven files."""
    folder = os.path.join(OUT, name)
    os.makedirs(folder, exist_ok=True)
    for o in bpy.context.scene.objects:
        o.select_set(o in objs)
    path = os.path.join(folder, name + ".gltf")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLTF_SEPARATE", use_selection=True, export_apply=True,
                              export_yup=True, export_texcoords=True, export_normals=True, export_tangents=False,
                              export_materials="EXPORT", export_image_format="AUTO", export_texture_dir="tex",
                              export_vertex_color="ACTIVE", export_all_vertex_colors=False,
                              export_cameras=False, export_lights=False, export_extras=False)
    _relink(path, folder)
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    tris = 0
    for ob in objs:
        for v in ob.data.vertices:
            w = ob.matrix_world @ v.co
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
        for p in ob.data.polygons:
            tris += len(p.vertices) - 2
    info = {"name": name, "size_m": [round(hi.x - lo.x, 4), round(hi.z - lo.z, 4), round(hi.y - lo.y, 4)],
            "tris": tris, "flames": [[round(f[0], 4), round(f[2], 4), round(-f[1], 4)] for f in flames]}
    if extra:
        info.update(extra)
    with open(os.path.join(folder, "build.json"), "w") as f:
        json.dump(info, f, indent=1)
    print("EXPORTED", name, info)
    return info


def _relink(gltf_path, folder):
    """Points the exported images at the Poly Haven originals (../../polyhaven/<set>/<file>) and drops the
    copies, so every model shares one texture in memory."""
    with open(gltf_path, "r", encoding="utf-8") as f:
        g = json.load(f)
    by_name = {}
    for d in os.listdir(PH):
        sub = os.path.join(PH, d)
        if os.path.isdir(sub):
            for fn in os.listdir(sub):
                if fn.endswith(".jpg"):
                    by_name[fn.lower()] = "../../polyhaven/%s/%s" % (d, fn)
    for im in g.get("images", []):
        uri = im.get("uri", "")
        base = os.path.basename(uri).lower()
        if base in by_name:
            local = os.path.join(folder, uri.replace("/", os.sep))
            im["uri"] = by_name[base]
            im.pop("mimeType", None)
            if os.path.exists(local):
                os.remove(local)
    tex_dir = os.path.join(folder, "tex")
    if os.path.isdir(tex_dir) and not os.listdir(tex_dir):
        os.rmdir(tex_dir)
    with open(gltf_path, "w", encoding="utf-8") as f:
        json.dump(g, f, indent=1)


def preview(name, out_dir, size=512):
    """A quick EEVEE render from a three-quarter view at table height, for checking the model by eye."""
    sc = bpy.context.scene
    objs = [o for o in sc.objects if o.type == "MESH"]
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for ob in objs:
        for v in ob.data.vertices:
            w = ob.matrix_world @ v.co
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
    c = (lo + hi) / 2
    rad = max((hi - lo).length / 2, 0.2)
    cam_d = bpy.data.cameras.new("cam")
    cam_d.lens = 50
    cam = bpy.data.objects.new("cam", cam_d)
    sc.collection.objects.link(cam)
    d = Vector((1.0, -1.35, 0.75)).normalized() * rad * 3.2
    cam.location = c + d
    cam.rotation_euler = (c - cam.location).to_track_quat("-Z", "Y").to_euler()
    sun_d = bpy.data.lights.new("sun", "SUN")
    sun_d.energy = 3.5
    sun = bpy.data.objects.new("sun", sun_d)
    sun.rotation_euler = (math.radians(50), 0, math.radians(30))
    sc.collection.objects.link(sun)
    w = sc.world or bpy.data.worlds.new("w")
    sc.world = w
    w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.35, 0.36, 0.4, 1)
    bg.inputs["Strength"].default_value = 0.6
    sc.camera = cam
    try:
        sc.render.engine = "BLENDER_EEVEE_NEXT"
    except TypeError:
        sc.render.engine = "BLENDER_EEVEE"
    sc.render.resolution_x = size
    sc.render.resolution_y = size
    sc.render.film_transparent = False
    sc.render.filepath = os.path.join(out_dir, name + ".png")
    os.makedirs(out_dir, exist_ok=True)
    bpy.ops.render.render(write_still=True)
    for o in (cam, sun):
        bpy.data.objects.remove(o)
