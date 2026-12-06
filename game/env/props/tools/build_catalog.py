"""Builds the env_props catalog (game/env/data/props.json) and its wrapper scenes (game/env/props/scenes/) from
the variant spec (spec.py) and exact model measurements taken in Godot.

    python -I build_catalog.py list <out.txt>             model scenes to measure (one res:// path per line)
    python -I build_catalog.py build <measure.json>       wrapper scenes + catalog
    python -I build_catalog.py measure <list> <out.json>  glTF bounds without Godot (the Godot tool
                                                          demo/env_props_measure.tscn gives the exact ones)
    python -I build_catalog.py sidecars                   asset.json for every Blender-built model folder

Every wrapper stands on y = 0 by its lowest point, is centred on its footprint, faces +z (the table's front) and
is at its final size; the catalog gives scale 1, y_offset 0 and the kind's footprint (cells * 1.524 m), so
EnvLibrary.build(kind, {"footprint_m": cells * 1.524}) keeps it as built.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
sys.path.insert(0, HERE)

import spec  # noqa: E402

MPC = 1.524
TABLE = os.path.join(ROOT, "game", "table", "data", "props.json")
CATALOG = os.path.join(ROOT, "game", "env", "data", "props.json")
SCENES = os.path.join(ROOT, "game", "env", "props", "scenes")
OVERFLOW = 1.08   # a variant may spill this much past its footprint before it is scaled down


def res_of(model):
    """'polyhaven/<id>' or 'envprops/<name>' -> the model's res:// path (the largest texture set on disk)."""
    src, name = model.split("/", 1)
    folder = os.path.join(ROOT, "assets", "hq", src, name)
    if src == "envprops":
        return "res://assets/hq/envprops/%s/%s.gltf" % (name, name)
    for res in ("2k", "4k", "1k"):
        f = "%s_%s.gltf" % (name, res)
        if os.path.exists(os.path.join(folder, f)):
            return "res://assets/hq/polyhaven/%s/%s" % (name, f)
    return "res://assets/hq/polyhaven/%s/%s_2k.gltf" % (name, name)


def build_info(model):
    src, name = model.split("/", 1)
    if src != "envprops":
        return {}
    p = os.path.join(ROOT, "assets", "hq", "envprops", name, "build.json")
    return json.load(open(p)) if os.path.exists(p) else {}


# ------------------------------------------------------------------------------------------------ 3x3 math

def mmul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def mvec(m, v):
    return [sum(m[i][k] * v[k] for k in range(3)) for i in range(3)]


def rot_x(d):
    c, s = math.cos(math.radians(d)), math.sin(math.radians(d))
    return [[1, 0, 0], [0, c, -s], [0, s, c]]


def rot_y(d):
    c, s = math.cos(math.radians(d)), math.sin(math.radians(d))
    return [[c, 0, s], [0, 1, 0], [-s, 0, c]]


def rot_z(d):
    c, s = math.cos(math.radians(d)), math.sin(math.radians(d))
    return [[c, -s, 0], [s, c, 0], [0, 0, 1]]


def scl(s):
    return [[s, 0, 0], [0, s, 0], [0, 0, s]]


def corners(lo, hi):
    return [[x, y, z] for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])]


def box_of(points):
    lo = [min(p[i] for p in points) for i in range(3)]
    hi = [max(p[i] for p in points) for i in range(3)]
    return lo, hi


# ---------------------------------------------------------------------------------------------- assembly

def assemble(kind, v, meas, fp, overhang=False):
    """Places a variant's parts: returns (parts [(res, basis, origin)], flames [xyz], lo, hi)."""
    placed = []   # dicts: res, m, o, lo, hi, info, model
    for p in v["parts"]:
        res = res_of(p["model"])
        mm = meas.get(res)
        if not mm or "lo" not in mm:
            raise KeyError("not measured: " + res)
        lo, hi = mm["lo"], mm["hi"]
        r = mmul(rot_y(p.get("yaw", 0)), mmul(rot_z(p.get("roll", 0)), rot_x(p.get("pitch", 0))))
        size = [hi[i] - lo[i] for i in range(3)]
        s = p.get("scale", 1.0)
        if "height" in p:
            s = p["height"] / max(size[1], 1e-4)
        elif "width" in p:
            s = p["width"] / max(size[0], 1e-4)
        elif "length" in p:
            s = p["length"] / max(max(size[0], size[2]), 1e-4)
        m = mmul(r, scl(s))
        clo, chi = box_of([mvec(m, c) for c in corners(lo, hi)])
        at = p.get("at", [0, 0])
        cx, cz = at[0], at[1]
        if "hang" in p or "sit" in p:
            anchor, idx = p.get("hang", p.get("sit"))
            q = placed[idx]
            a = q["info"].get("anchors", {}).get(anchor)
            if a is None:
                raise KeyError("no anchor %s on part %d" % (anchor, idx))
            aw = [sum(q["m"][i][k] * a[k] for k in range(3)) + q["o"][i] for i in range(3)]
            y = aw[1] - chi[1] - p.get("drop", 0.0) if "hang" in p else aw[1] - clo[1]
            o = [aw[0] - (clo[0] + chi[0]) / 2 + p.get("dx", 0.0), y + p.get("dy", 0.0),
                 aw[2] - (clo[2] + chi[2]) / 2 + p.get("dz", 0.0)]
        else:
            base = p.get("y", 0.0)
            if "on" in p:
                q = placed[p["on"]]
                base = q["hi"][1] + p.get("y", 0.0)
            o = [cx - (clo[0] + chi[0]) / 2, base - clo[1], cz - (clo[2] + chi[2]) / 2]
        wlo = [clo[i] + o[i] for i in range(3)]
        whi = [chi[i] + o[i] for i in range(3)]
        placed.append({"res": res, "m": m, "o": o, "lo": wlo, "hi": whi, "info": build_info(p["model"]),
                       "model": p["model"], "tris": mm.get("tris", 0)})
    flames = []
    for q in placed:
        for f in q["info"].get("flames", []):
            flames.append([sum(q["m"][i][k] * f[k] for k in range(3)) + q["o"][i] for i in range(3)])
    for f in v.get("flames", []):
        q = placed[f["part"]]
        c = [(q["lo"][i] + q["hi"][i]) / 2 for i in range(3)]
        flames.append([c[0] + f.get("dx", 0.0), q["lo"][1] + (q["hi"][1] - q["lo"][1]) * f.get("h", 0.5), c[2] + f.get("dz", 0.0)])
    lo, hi = box_of([q["lo"] for q in placed] + [q["hi"] for q in placed])
    # centre on the footprint, stand on y = 0
    shift = [-(lo[0] + hi[0]) / 2, -lo[1], -(lo[2] + hi[2]) / 2]
    k = 1.0
    size = [hi[i] - lo[i] for i in range(3)]
    if v.get("fit") == "footprint":
        k = min(fp[0] / max(size[0], 1e-4), fp[1] / max(size[2], 1e-4))
    elif not overhang and (size[0] > fp[0] * OVERFLOW or size[2] > fp[1] * OVERFLOW):
        k = min(fp[0] * OVERFLOW / max(size[0], 1e-4), fp[1] * OVERFLOW / max(size[2], 1e-4))
    if "max_h" in v and size[1] * k > v["max_h"]:
        k = v["max_h"] / size[1]
    k *= v.get("scale", 1.0)
    out = []
    for q in placed:
        o = [(q["o"][i] + shift[i]) * k for i in range(3)]
        out.append((q["res"], mmul(scl(k), q["m"]), o))
    flames = [[(f[i] + shift[i]) * k for i in range(3)] for f in flames]
    lo2 = [(lo[i] + shift[i]) * k for i in range(3)]
    hi2 = [(hi[i] + shift[i]) * k for i in range(3)]
    tris = sum(q["tris"] for q in placed)
    return out, flames, lo2, hi2, tris, k


def tscn(name, parts, flames):
    ext = []
    ids = {}
    for res, _, _ in parts:
        if res not in ids:
            ids[res] = "%d_m" % (len(ids) + 1)
            ext.append('[ext_resource type="PackedScene" path="%s" id="%s"]' % (res, ids[res]))
    lines = ["[gd_scene load_steps=%d format=3]" % (len(ids) + 1), ""]
    lines += ext
    lines += ["", '[node name="%s" type="Node3D"]' % name]
    for i, (res, m, o) in enumerate(parts):
        vals = [m[r][c] for r in range(3) for c in range(3)] + o
        lines += ["", '[node name="Part%d" parent="." instance=ExtResource("%s")]' % (i, ids[res]),
                  "transform = Transform3D(%s)" % ", ".join("%.6g" % x for x in vals)]
    for i, f in enumerate(flames):
        lines += ["", '[node name="Flame%d" type="Marker3D" parent="."]' % i,
                  "transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, %.4f, %.4f, %.4f)" % tuple(f),
                  "metadata/flame = true"]
    return "\n".join(lines) + "\n"


def table_defs():
    return json.load(open(TABLE, encoding="utf-8"))["props"]


def cmd_list(out):
    paths = set()
    for kind, kd in spec.KINDS.items():
        for v in kd["variants"]:
            for p in v["parts"]:
                paths.add(res_of(p["model"]))
    with open(out, "w") as f:
        f.write("\n".join(sorted(paths)) + "\n")
    print(len(paths), "models to measure ->", out)


def cmd_build(meas_path):
    meas = json.load(open(meas_path))
    defs = table_defs()
    cat = json.load(open(CATALOG, encoding="utf-8"))
    kinds = {}
    problems = []
    for kind, kd in spec.KINDS.items():
        d = defs.get(kind)
        if d is None:
            problems.append("%s: not a table prop kind" % kind)
            continue
        fp = [d["size"][0] * MPC, d["size"][1] * MPC]
        folder = os.path.join(SCENES, kind)
        os.makedirs(folder, exist_ok=True)
        variants = []
        for v in kd["variants"]:
            try:
                parts, flames, lo, hi, tris, k = assemble(kind, v, meas, fp, kd.get("overhang", False))
            except KeyError as e:
                problems.append("%s/%s: %s" % (kind, v["id"], e))
                continue
            name = "%s_%s" % (kind, v["id"])
            with open(os.path.join(folder, name + ".tscn"), "w", encoding="utf-8", newline="\n") as f:
                f.write(tscn(name, parts, flames))
            size = [round(hi[i] - lo[i], 3) for i in range(3)]
            entry = {"id": v["id"], "scene": "res://game/env/props/scenes/%s/%s.tscn" % (kind, name), "scale": 1.0,
                     "footprint_m": [round(fp[0], 3), round(fp[1], 3)], "y_offset": 0.0,
                     "collision": "box" if d.get("blocks_move") else "none",
                     "lod": v.get("lod", {"bias": 1.0}),
                     "size_m": size, "tris": tris,
                     "sources": sorted(set(p["model"] for p in v["parts"]))}
            if flames:
                entry["flames"] = [[round(x, 4) for x in f] for f in flames]
            if abs(k - 1.0) > 0.005:
                entry["fitted_scale"] = round(k, 3)
            if "weight" in v:
                entry["weight"] = v["weight"]
            variants.append(entry)
        if not variants:
            continue
        kinds[kind] = {"category": d.get("category", "props"), "label": d.get("label", kind), "variants": variants,
                       "yaw": kd.get("yaw", "none")}
        if kd.get("tint"):
            kinds[kind]["tint"] = kd["tint"]
        if kd.get("overhang"):
            kinds[kind]["overhang"] = True
        if d.get("light"):
            kinds[kind]["light"] = True
    cat["kinds"] = kinds
    cat["procedural"] = spec.PROCEDURAL
    with open(CATALOG, "w", encoding="utf-8", newline="\n") as f:
        json.dump(cat, f, indent=1)
    print("kinds:", len(kinds), "variants:", sum(len(k["variants"]) for k in kinds.values()))
    for p in problems:
        print("PROBLEM", p)


def _qmat(t, r, sc):
    """4x4 (row-major lists) from glTF translation, rotation (x, y, z, w) and scale."""
    x, y, z, w = r
    rm = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
          [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
          [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    return [[rm[i][0] * sc[0], rm[i][1] * sc[1], rm[i][2] * sc[2], t[i]] for i in range(3)] + [[0, 0, 0, 1]]


def _m4(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def gltf_bounds(path):
    """(lo, hi, tris) of a glTF scene in its own frame (node transforms applied to each primitive's box)."""
    g = json.load(open(path, encoding="utf-8"))
    lo, hi, tris = [1e9] * 3, [-1e9] * 3, 0
    nodes = g.get("nodes", [])

    def walk(i, parent):
        nonlocal tris
        n = nodes[i]
        if "matrix" in n:
            m = n["matrix"]
            local = [[m[0], m[4], m[8], m[12]], [m[1], m[5], m[9], m[13]], [m[2], m[6], m[10], m[14]], [0, 0, 0, 1]]
        else:
            local = _qmat(n.get("translation", [0, 0, 0]), n.get("rotation", [0, 0, 0, 1]), n.get("scale", [1, 1, 1]))
        world = _m4(parent, local)
        if "mesh" in n:
            for prim in g["meshes"][n["mesh"]]["primitives"]:
                acc = g["accessors"][prim["attributes"]["POSITION"]]
                for c in corners(acc["min"], acc["max"]):
                    v = [sum(world[r][k] * c[k] for k in range(3)) + world[r][3] for r in range(3)]
                    for k in range(3):
                        lo[k] = min(lo[k], v[k])
                        hi[k] = max(hi[k], v[k])
                if "indices" in prim:
                    tris += g["accessors"][prim["indices"]]["count"] // 3
                else:
                    tris += acc["count"] // 3
        for ch in n.get("children", []):
            walk(ch, world)

    ident = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]]
    for root in g["scenes"][g.get("scene", 0)]["nodes"]:
        walk(root, ident)
    return lo, hi, tris


def cmd_measure(list_path, out):
    res = {}
    for line in open(list_path):
        rp = line.strip()
        if not rp:
            continue
        f = os.path.join(ROOT, rp[len("res://"):])
        if not os.path.exists(f):
            print("MISSING", rp)
            continue
        lo, hi, tris = gltf_bounds(f)
        res[rp] = {"lo": lo, "hi": hi, "size": [hi[i] - lo[i] for i in range(3)], "tris": tris, "by": "python"}
    with open(out, "w") as fo:
        json.dump(res, fo, indent=1)
    print(len(res), "measured ->", out)


def cmd_sidecars():
    """assets/hq/envprops/<name>/asset.json: our own Blender builds, textured with shared CC0 Poly Haven sets."""
    import datetime
    import hashlib
    base = os.path.join(ROOT, "assets", "hq", "envprops")
    n = 0
    for name in sorted(os.listdir(base)):
        folder = os.path.join(base, name)
        if not os.path.exists(os.path.join(folder, "build.json")):
            continue
        g = json.load(open(os.path.join(folder, name + ".gltf")))
        sets = sorted(set(im["uri"].split("/")[2] for im in g.get("images", []) if im.get("uri", "").startswith("../../polyhaven/")))
        files = sorted(f for f in os.listdir(folder) if f != "asset.json")
        side = {
            # the QA merge (tools/qa/hq_manifest_merge.py) needs source and id to match the folder envprops/<name>
            "source": "envprops",
            "id": name,
            "name": name.replace("_", " ").capitalize() + " (env_props Blender build)",
            "type": "model",
            "licence": "CC0",
            "licence_note": "own work; its textures are the CC0 Poly Haven sets in assets/hq/polyhaven, shared, not copied",
            "author": "LANTERN env_props (game/env/props/tools/blender)",
            "resolution": "2k",
            "built_with": "Blender 4.5 headless: game/env/props/tools/blender/build.py %s" % name,
            "texture_sets": sets,
            "files": ["assets/hq/envprops/%s/%s" % (name, f) for f in files],
            "sha256": {f: hashlib.sha256(open(os.path.join(folder, f), "rb").read()).hexdigest() for f in files},
            "built_by": "env_props",
            "built_at": datetime.datetime.fromtimestamp(os.path.getmtime(os.path.join(folder, name + ".gltf"))).strftime("%Y-%m-%d %H:%M"),
            "used_in": ["game/env/props"],
        }
        with open(os.path.join(folder, "asset.json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump(side, f, indent=1)
        n += 1
    print(n, "sidecars")


if __name__ == "__main__":
    if sys.argv[1] == "list":
        cmd_list(sys.argv[2])
    elif sys.argv[1] == "build":
        cmd_build(sys.argv[2])
    elif sys.argv[1] == "measure":
        cmd_measure(sys.argv[2], sys.argv[3])
    elif sys.argv[1] == "sidecars":
        cmd_sidecars()
