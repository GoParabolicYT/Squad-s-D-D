"""Triangle-level edits for Lantern's single-mesh skinned character GLBs (Tripo models on the Mixamo rig).

No Blender needed: numpy + Pillow only. The original file is never modified.

Library:
    tri_features(model)            per-triangle centroid, normal, mean base color, bone weights, adjacency
    visible_from(model, ...)       which triangles are the front-most surface seen from a direction
    grow / shrink                  smooth a triangle selection over mesh adjacency
    write_glb(model, out, groups)  rebuild the GLB from triangle groups (each becomes its own primitive and
                                   material); triangles in no group are deleted

Jobs (run with the venv python, isolated):
    python -I tools/glb_edit.py itachi_void "<dark mage 3d model.glb>" assets/characters/itachi/itachi_void.glb
    python -I tools/glb_edit.py brisky_nohair "<Chang.glb>" assets/characters/brisky/brisky_nohair.glb
Each job also writes <out>.preview.png (before/after) so the edit can be checked by eye.
"""
import argparse
import json
import os
import struct
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # our own tools folder (for glbview)
import glbview  # noqa: E402


# ----------------------------------------------------------------------------------------------- features

def tri_features(model, prim_index=0):
    prim = model["prims"][prim_index]
    P, I, UV, J, W = prim["P"], prim["I"], prim["UV"], prim["J"], prim["W"]
    tex, flat, _ = glbview.material_colors(model, prim)
    f = {}
    f["centroid"] = P[I].mean(1)
    n = np.cross(P[I[:, 1]] - P[I[:, 0]], P[I[:, 2]] - P[I[:, 0]])
    f["area"] = np.linalg.norm(n, axis=1) / 2
    f["normal"] = n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-12)
    if tex is not None:
        th, tw = tex.shape[:2]
        # sample the base color at the three corners and the centre, averaged
        pts = [UV[I[:, k]] for k in range(3)] + [UV[I].mean(1)]
        cols = []
        for uv in pts:
            px = np.clip((uv[:, 0] % 1.0) * tw, 0, tw - 1).astype(int)
            py = np.clip((uv[:, 1] % 1.0) * th, 0, th - 1).astype(int)
            cols.append(tex[py, px])
        f["color"] = np.mean(cols, axis=0)
    else:
        f["color"] = np.tile(flat, (len(I), 1))
    # summed skin weight per bone for each triangle (mean over its vertices)
    vb = np.zeros((len(P), len(model["joint_names"])))
    for c in range(4):
        np.add.at(vb, (np.arange(len(P)), J[:, c].astype(int)), W[:, c])
    f["bone"] = vb[I].mean(1)
    f["adjacency"] = tri_adjacency(weld(P)[I])
    return f


def weld(P, tol=1e-5):
    """Map each vertex to a shared id by position. Tripo meshes split vertices at every UV seam
    (114k vertices for 53k triangles), so index-based adjacency would see almost no neighbours."""
    q = np.round(P / tol).astype(np.int64)
    _, wid = np.unique(q, axis=0, return_inverse=True)
    return wid.reshape(-1)


def bone_weight(model, feats, *names):
    idx = [model["joint_names"].index(n) for n in names]
    return feats["bone"][:, idx].sum(1)


def tri_adjacency(I):
    """Neighbouring triangles across shared edges (by vertex index), as an array of (t1, t2) pairs."""
    e = np.concatenate([I[:, [0, 1]], I[:, [1, 2]], I[:, [2, 0]]])
    e.sort(1)
    t = np.tile(np.arange(len(I)), 3)
    key = e[:, 0].astype(np.int64) * (I.max() + 1) + e[:, 1]
    order = np.argsort(key, kind="stable")
    key, t = key[order], t[order]
    same = key[1:] == key[:-1]
    return np.stack([t[:-1][same], t[1:][same]], 1)


def grow(mask, adj, steps=1):
    m = mask.copy()
    for _ in range(steps):
        add = np.zeros_like(m)
        a, b = adj[:, 0], adj[:, 1]
        add[a[m[b]]] = True
        add[b[m[a]]] = True
        m |= add
    return m


def shrink(mask, adj, steps=1):
    return ~grow(~mask, adj, steps)


def neighbour_fraction(mask, adj, n_tris):
    """Fraction of each triangle's edge-neighbours that are in mask."""
    cnt = np.bincount(adj.ravel(), minlength=n_tris).astype(float)
    hit = np.bincount(adj[:, 0], weights=mask[adj[:, 1]], minlength=n_tris) + \
        np.bincount(adj[:, 1], weights=mask[adj[:, 0]], minlength=n_tris)
    return np.where(cnt > 0, hit / np.maximum(cnt, 1), 0)


def components(mask, adj, n_tris):
    """Label connected components of the selected triangles (union-find over shared edges)."""
    parent = np.arange(n_tris)

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x
    for a, b in adj[mask[adj[:, 0]] & mask[adj[:, 1]]]:
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[ra] = rb
    lab = np.array([find(t) for t in range(n_tris)])
    lab[~mask] = -1
    return lab


# --------------------------------------------------------------------------------------------- visibility

def id_buffer(model, look_dir, center, extent, tris, size=900, prim_index=0, return_depth=False):
    """Orthographic render of triangle ids (-1 = nothing) for the selected triangles."""
    prim = model["prims"][prim_index]
    P, I = prim["P"], prim["I"]
    d = np.asarray(look_dir, float)
    d /= np.linalg.norm(d)
    up = np.array([0, 0, 1.0]) if abs(d[2]) < 0.9 else np.array([1.0, 0, 0])
    right = np.cross(d, up)
    right /= np.linalg.norm(right)
    up2 = np.cross(right, d)
    s = size / extent
    rel = P - center
    sx, sy, sz = rel @ right * s + size / 2, size / 2 - rel @ up2 * s, rel @ d
    zbuf = np.full((size, size), np.inf)
    ids = np.full((size, size), -1, np.int64)
    for t in np.nonzero(tris)[0]:
        a, b, c = I[t]
        xa, ya, xb, yb, xc, yc = sx[a], sy[a], sx[b], sy[b], sx[c], sy[c]
        gx0, gx1 = max(int(np.floor(min(xa, xb, xc))), 0), min(int(np.ceil(max(xa, xb, xc))), size - 1)
        gy0, gy1 = max(int(np.floor(min(ya, yb, yc))), 0), min(int(np.ceil(max(ya, yb, yc))), size - 1)
        if gx0 > gx1 or gy0 > gy1:
            continue
        den = (yb - yc) * (xa - xc) + (xc - xb) * (ya - yc)
        if abs(den) < 1e-12:
            continue
        xs, ys = np.meshgrid(np.arange(gx0, gx1 + 1) + 0.5, np.arange(gy0, gy1 + 1) + 0.5)
        w0 = ((yb - yc) * (xs - xc) + (xc - xb) * (ys - yc)) / den
        w1 = ((yc - ya) * (xs - xc) + (xa - xc) * (ys - yc)) / den
        w2 = 1 - w0 - w1
        inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
        z = w0 * sz[a] + w1 * sz[b] + w2 * sz[c]
        yy, xx = ys.astype(int), xs.astype(int)
        win = inside & (z < zbuf[yy, xx])
        zbuf[yy[win], xx[win]] = z[win]
        ids[yy[win], xx[win]] = t
    return (ids, zbuf) if return_depth else ids


def enclosed_in_view(ids, mask):
    """Triangles drawn in pixels that are not `mask` but are completely surrounded by `mask` pixels."""
    from PIL import Image, ImageDraw
    sel = np.zeros(ids.shape, bool)
    has = ids >= 0
    sel[has] = mask[ids[has]]
    im = np.where(sel, 0, 255).astype(np.uint8)
    im = np.pad(im, 1, constant_values=255)
    pil = Image.fromarray(im).copy()  # fromarray() images are read-only; floodfill would silently do nothing
    ImageDraw.floodfill(pil, (0, 0), 128)
    holes = np.asarray(pil)[1:-1, 1:-1] == 255
    return np.unique(ids[holes & has])


def visible_from(model, look_dir, center, extent, occluders, candidates, size=1400, eps=None, prim_index=0):
    """True for candidate triangles whose centroid is the front-most surface when looking along look_dir
    (orthographic). Only `occluders` triangles block the view."""
    prim = model["prims"][prim_index]
    P, I = prim["P"], prim["I"]
    d = np.asarray(look_dir, float)
    d /= np.linalg.norm(d)
    up = np.array([0, 0, 1.0]) if abs(d[2]) < 0.9 else np.array([1.0, 0, 0])
    right = np.cross(d, up)
    right /= np.linalg.norm(right)
    up2 = np.cross(right, d)
    s = size / extent
    rel = P - center
    sx = rel @ right * s + size / 2
    sy = size / 2 - rel @ up2 * s
    sz = rel @ d
    zbuf = np.full((size, size), np.inf)
    for t in np.nonzero(occluders)[0]:
        a, b, c = I[t]
        xa, ya, xb, yb, xc, yc = sx[a], sy[a], sx[b], sy[b], sx[c], sy[c]
        gx0, gx1 = max(int(np.floor(min(xa, xb, xc))), 0), min(int(np.ceil(max(xa, xb, xc))), size - 1)
        gy0, gy1 = max(int(np.floor(min(ya, yb, yc))), 0), min(int(np.ceil(max(ya, yb, yc))), size - 1)
        if gx0 > gx1 or gy0 > gy1:
            continue
        den = (yb - yc) * (xa - xc) + (xc - xb) * (ya - yc)
        if abs(den) < 1e-12:
            continue
        xs, ys = np.meshgrid(np.arange(gx0, gx1 + 1) + 0.5, np.arange(gy0, gy1 + 1) + 0.5)
        w0 = ((yb - yc) * (xs - xc) + (xc - xb) * (ys - yc)) / den
        w1 = ((yc - ya) * (xs - xc) + (xa - xc) * (ys - yc)) / den
        w2 = 1 - w0 - w1
        inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
        if not inside.any():
            continue
        z = w0 * sz[a] + w1 * sz[b] + w2 * sz[c]
        yy, xx = ys.astype(int)[inside], xs.astype(int)[inside]
        np.minimum.at(zbuf, (yy, xx), z[inside])
    cen = P[I].mean(1) - center
    cx = np.clip((cen @ right * s + size / 2).astype(int), 0, size - 1)
    cy = np.clip((size / 2 - cen @ up2 * s).astype(int), 0, size - 1)
    cz = cen @ d
    if eps is None:
        eps = extent / size * 2.5
    vis = cz <= zbuf[cy, cx] + eps
    return vis & candidates


# ------------------------------------------------------------------------------------------------ writing

def _pad4(buf):
    while len(buf) % 4:
        buf.append(0)


def write_glb(model, out_path, groups, new_materials=(), prim_index=0, generator_note="", extra_prims=()):
    """groups: list of (tri_mask, material_index). Material indices >= len(materials) refer to new_materials.
    Triangles in no group are deleted. Vertex data is compacted per group.
    extra_prims: new skinned primitives, dicts with P, N, J, W, I, material and optionally COLOR (linear RGBA)."""
    g = json.loads(json.dumps(model["gltf"]))
    b = model["bytes"]
    clen, = struct.unpack_from("<I", b, 12)
    bin0 = 20 + clen + 8
    prim = model["prims"][prim_index]
    src_mesh = model["gltf"]["meshes"][0]["primitives"][prim_index]
    blob = bytearray()
    views, accessors = [], []

    # keep every bufferView that is not used by the edited primitive (images, inverse bind matrices, ...)
    prim_acc = set(src_mesh["attributes"].values()) | {src_mesh["indices"]}
    prim_views = {g["accessors"][a]["bufferView"] for a in prim_acc}
    view_map = {}
    for vi, v in enumerate(g["bufferViews"]):
        if vi in prim_views:
            continue
        _pad4(blob)
        start = bin0 + v.get("byteOffset", 0)
        nv = {k: val for k, val in v.items() if k != "byteOffset"}
        nv["byteOffset"] = len(blob)
        blob += b[start:start + v["byteLength"]]
        view_map[vi] = len(views)
        views.append(nv)
    acc_map = {}
    for ai, a in enumerate(g["accessors"]):
        if ai in prim_acc:
            continue
        na = dict(a)
        na["bufferView"] = view_map[a["bufferView"]]
        acc_map[ai] = len(accessors)
        accessors.append(na)

    def add(arr, comp, typ, target, minmax=False):
        _pad4(blob)
        raw = np.ascontiguousarray(arr).tobytes()
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(raw), **({"target": target} if target else {})})
        blob.extend(raw)
        acc = {"bufferView": len(views) - 1, "componentType": comp, "count": int(len(arr)), "type": typ}
        if minmax:
            acc["min"] = [float(x) for x in np.asarray(arr).min(0)]
            acc["max"] = [float(x) for x in np.asarray(arr).max(0)]
        accessors.append(acc)
        return len(accessors) - 1

    raw_attr = {k: model["prims"][prim_index][k] for k in ("P", "N", "UV", "J", "W")}
    src_W = glbview_raw(model, src_mesh["attributes"]["WEIGHTS_0"])
    src_J = glbview_raw(model, src_mesh["attributes"]["JOINTS_0"])
    new_prims = []
    for mask, mat in groups:
        if not mask.any():
            continue
        tris = prim["I"][mask]
        used, inv = np.unique(tris.ravel(), return_inverse=True)
        idx = inv.reshape(-1).astype(np.uint32)
        attrs = {
            "POSITION": add(raw_attr["P"][used].astype(np.float32), 5126, "VEC3", 34962, True),
            "NORMAL": add(raw_attr["N"][used].astype(np.float32), 5126, "VEC3", 34962),
            "TEXCOORD_0": add(raw_attr["UV"][used].astype(np.float32), 5126, "VEC2", 34962),
            "JOINTS_0": add(src_J[used], 5123 if src_J.dtype == np.uint16 else 5121, "VEC4", 34962),
            "WEIGHTS_0": add(src_W[used], 5126, "VEC4", 34962),
        }
        ind = add(idx, 5125, "SCALAR", 34963)
        new_prims.append({"attributes": attrs, "indices": ind, "material": mat, "mode": 4})
    for ep in extra_prims:
        attrs = {
            "POSITION": add(ep["P"].astype(np.float32), 5126, "VEC3", 34962, True),
            "NORMAL": add(ep["N"].astype(np.float32), 5126, "VEC3", 34962),
            "JOINTS_0": add(ep["J"].astype(src_J.dtype), 5123 if src_J.dtype == np.uint16 else 5121, "VEC4", 34962),
            "WEIGHTS_0": add(ep["W"].astype(np.float32), 5126, "VEC4", 34962),
        }
        if "COLOR" in ep:
            attrs["COLOR_0"] = add(ep["COLOR"].astype(np.float32), 5126, "VEC4", 34962)
        ind = add(ep["I"].astype(np.uint32).ravel(), 5125, "SCALAR", 34963)
        new_prims.append({"attributes": attrs, "indices": ind, "material": ep["material"], "mode": 4})
    _pad4(blob)

    g["meshes"][0]["primitives"] = new_prims
    g["bufferViews"] = views
    g["accessors"] = accessors
    for s in g.get("skins", []):
        if "inverseBindMatrices" in s:
            s["inverseBindMatrices"] = acc_map[s["inverseBindMatrices"]]
    for im in g.get("images", []):
        if "bufferView" in im:
            im["bufferView"] = view_map[im["bufferView"]]
    g["materials"] = g.get("materials", []) + list(new_materials)
    g["buffers"] = [{"byteLength": len(blob)}]
    used_ext = set()
    for m in g["materials"]:
        used_ext |= set(m.get("extensions", {}))
    g["extensionsUsed"] = sorted(used_ext)
    if not g["extensionsUsed"]:
        g.pop("extensionsUsed")
    g.pop("extensionsRequired", None)
    g["asset"]["generator"] = (g["asset"].get("generator", "") + " + Lantern glb_edit " + generator_note).strip()

    js = json.dumps(g, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    total = 12 + 8 + len(js) + 8 + len(blob)
    out = bytearray(struct.pack("<4sII", b"glTF", 2, total))
    out += struct.pack("<I4s", len(js), b"JSON") + js
    out += struct.pack("<I4s", len(blob), b"BIN\x00") + blob
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    tmp = out_path + ".tmp"
    with open(tmp, "wb") as fh:
        fh.write(out)
    os.replace(tmp, out_path)
    return total


# ------------------------------------------------------------------------------------------------- jobs

VOID_MATERIAL = {
    "name": "itachi_void",
    "pbrMetallicRoughness": {"baseColorFactor": [0.0, 0.0, 0.0, 1.0], "metallicFactor": 0.0, "roughnessFactor": 1.0},
    # Unlit: Godot imports this as an unshaded material, so no light, specular or normal detail can
    # bring the face back. Fog still tints it, so it sits in the scene.
    "extensions": {"KHR_materials_unlit": {}},
}


def itachi_void_mask(model, feats, log=print):
    """Everything inside the hood opening: face, cloth mask, neck and the hood's inner lining.
    Rule: inside the head box and hidden from above, behind and both sides (the hood encloses it).
    Then keep the large pieces only (drops crevices in the brooch and cape folds), and add the hood's
    inner lip plus any sliver seen only from the pure sides, above the collar line."""
    c = feats["centroid"]
    adj = feats["adjacency"]
    neck_z = model["joints"]["Neck"][2]
    center, extent = glbview.head_frame(model)
    region = (c[:, 2] > neck_z - 0.038) & (np.abs(c[:, 1]) < 0.13) & (c[:, 0] > -0.15) & (c[:, 0] < 0.22)
    dirs = {"top": (0, 0, -1), "left": (0, -1, 0), "right": (0, 1, 0), "back": (1, 0, 0),
            "topleft": (0, -0.7, -0.7), "topright": (0, 0.7, -0.7), "topback": (0.7, 0, -0.7)}
    vis = {k: visible_from(model, d, center, extent * 1.2, region, region) for k, d in dirs.items()}
    seen = np.zeros(len(c), bool)
    for v in vis.values():
        seen |= v
    inside = region & ~seen
    lab = components(inside, adj, len(c))
    ids, cnt = np.unique(lab[lab >= 0], return_counts=True)
    keep = ids[cnt >= max(200, 0.1 * cnt.max())]
    void = np.isin(lab, keep)
    log(f"  enclosed pieces: {sorted(cnt.tolist(), reverse=True)[:8]} -> kept {len(keep)} ({void.sum()} triangles)")
    upper = vis["top"] | vis["back"] | vis["topleft"] | vis["topright"] | vis["topback"]
    lip = grow(void, adj, 4) & region & ~void & ~upper & (c[:, 2] > neck_z - 0.018)
    void |= lip
    log(f"  + hood lip and side slivers above the collar: {lip.sum()} -> {void.sum()} triangles")
    # Small flaps of the cloth mask that still show *inside* the opening from the front or at 3/4 get filled
    # too. Only triangles the hood hides from above and behind qualify, so the hood and cape never change.
    views = {"front": (-1, 0, 0), "q34": (-0.8, -0.6, 0), "q34r": (-0.8, 0.6, 0)}
    for rnd in range(3):
        added = 0
        for name, d in views.items():
            ids = id_buffer(model, d, center, extent * 1.2, region)
            fill = enclosed_in_view(ids, void)
            fill = fill[~void[fill] & ~upper[fill] & (c[fill, 2] > neck_z - 0.018)]
            void[fill] = True
            added += len(fill)
        log(f"  + pieces enclosed by the void on screen (round {rnd + 1}): {added} -> {void.sum()} triangles")
        if not added:
            break
    return void


def job_itachi_void(src, out):
    model = glbview.load(src)
    feats = tri_features(model)
    void = itachi_void_mask(model, feats)
    size = write_glb(model, out, [(~void, 0), (void, len(model["gltf"]["materials"]))],
                     new_materials=[VOID_MATERIAL], generator_note="(itachi_void)")
    print(f"wrote {out} ({size/1e6:.1f} MB): {(~void).sum()} textured + {void.sum()} void triangles")
    preview(src, out)


def brisky_hair_mask(model, feats, log=print):
    """The clump of curls hanging behind Brisky's head and neck.
    Seed: clearly dark, grey triangles behind the neck. Grow across welded neighbours that are hair-coloured
    (grey, darker than the skin), staying behind the head. Then drop tiny islands, close pinholes, and take
    any small piece that would be left floating (thin wisps) once the hair is gone."""
    c, col, adj = feats["centroid"], feats["color"], feats["adjacency"]
    n = len(c)
    lum = col @ np.array([0.299, 0.587, 0.114])
    sat = col.max(1) - col.min(1)
    region = (c[:, 0] < 0.0) & (c[:, 2] > 0.10) & (np.abs(c[:, 1]) < 0.16)
    seed = region & (lum < 0.2) & (sat < 0.06) & (c[:, 0] < -0.03)
    hairlike = region & (lum < 0.42) & (sat < 0.08)
    m = seed.copy()
    while True:
        nm = grow(m, adj, 1) & hairlike | m
        if nm.sum() == m.sum():
            break
        m = nm
    lab = components(m, adj, n)
    ids, cnt = np.unique(lab[lab >= 0], return_counts=True)
    hair = np.isin(lab, ids[cnt >= 50])
    hair |= shrink(grow(hair, adj, 2) & region, adj, 2)
    log(f"  hair clump: {hair.sum()} triangles")
    rest = components(~hair, adj, n)
    rid, rcnt = np.unique(rest[rest >= 0], return_counts=True)
    zone = grow(hair, adj, 3) | region
    floating = np.zeros(n, bool)
    for r, k in zip(rid, rcnt):
        if k < 600:
            piece = rest == r
            if (zone[piece]).mean() > 0.9:
                floating |= piece
    log(f"  + small pieces left floating near it (wisps): {floating.sum()} triangles")
    # the edge where hair met skull is ragged; trim a thin band of skin/dark there so the patch meets clean edges
    behind_head = region & (c[:, 0] < model["joints"]["Head"][0] - 0.01) & (c[:, 2] > model["joints"]["Neck"][2] - 0.02)
    edge = grow(hair | floating, adj, 2) & behind_head & (sat < 0.12) & ~(hair | floating)
    log(f"  + ragged skin/dark edge where hair met the skull: {edge.sum()} triangles")
    return hair | floating | edge


def srgb_to_linear(c):
    c = np.asarray(c, float)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def back_patch(model, feats, removed, window_y=(-0.17, 0.17), window_z=(0.05, 0.43), cell=0.003, bulge=12.0,
               log=print):
    """Rebuild the surface that the removed triangles were standing in for, as seen from behind.

    The back of the head/neck/upper back is a height field x = h(y, z) when looked at from behind. Pixels
    where the kept mesh shows its *inside* (back-facing triangles) under the removed part are the hole.
    Depth there = a membrane pinned to the surrounding surface and gently inflated outwards (Poisson), so
    the back of the skull bulges. Colour = bald skin above a smooth collar line and cloth below, each blended
    from the surrounding texture colours; leftover dark hair at the edge is ignored and covered.
    Skin weights = inverse-distance blend of the 4 nearest kept vertices. Returns a primitive dict."""
    prim = model["prims"][0]
    P, N, I, UV = prim["P"], prim["N"], prim["I"], prim["UV"]
    J = glbview_raw(model, model["gltf"]["meshes"][0]["primitives"][0]["attributes"]["JOINTS_0"]).astype(int)
    Wt = glbview_raw(model, model["gltf"]["meshes"][0]["primitives"][0]["attributes"]["WEIGHTS_0"])
    kept = ~removed
    cy, cz = (window_y[0] + window_y[1]) / 2, (window_z[0] + window_z[1]) / 2
    extent = max(window_y[1] - window_y[0], window_z[1] - window_z[0])
    size = int(round(extent / cell))
    center = np.array([0.0, cy, cz])
    ids, depth = id_buffer(model, (1, 0, 0), center, extent, kept, size=size, return_depth=True)
    hair_ids = id_buffer(model, (1, 0, 0), center, extent, removed, size=size)
    has = ids >= 0
    tri_n = N[I].mean(1)
    front = np.zeros_like(has)
    front[has] = tri_n[ids[has], 0] < 0          # facing the camera behind him (-x)
    hair_px = hair_ids >= 0

    def dil(m, k=1):
        o = m.copy()
        for _ in range(k):
            p = np.pad(o, 1)
            o = p[1:-1, 1:-1] | p[:-2, 1:-1] | p[2:, 1:-1] | p[1:-1, :-2] | p[1:-1, 2:]
        return o
    hole = has & ~front & dil(hair_px, 2)

    # world coordinates of each pixel centre (camera looks +x; screen right = -y, screen up = +z)
    s = size / extent
    px = np.arange(size) + 0.5
    Ygrid = cy - (px[None, :] - size / 2) / s + np.zeros((size, 1))
    Zgrid = cz + (size / 2 - px[:, None]) / s + np.zeros((1, size))
    Xknown = depth + center[0]

    # colour of the kept surface at each pixel (texture at the triangle's UV centroid is enough here)
    tex, _, _ = glbview.material_colors(model, prim)
    th, tw = tex.shape[:2]
    uvc = UV[I].mean(1)
    srgb = np.zeros((size, size, 3))
    t = ids[has]
    srgb[has] = tex[np.clip((uvc[t, 1] % 1) * th, 0, th - 1).astype(int),
                    np.clip((uvc[t, 0] % 1) * tw, 0, tw - 1).astype(int)]
    lum = srgb @ np.array([0.299, 0.587, 0.114])
    sat = srgb.max(2) - srgb.min(2)
    solid = has & front
    remnant = solid & (lum < 0.25) & (sat < 0.07) & dil(hair_px, 3)   # leftover dark hair at the edge
    r_, g_, b_ = srgb[..., 0], srgb[..., 1], srgb[..., 2]
    skin_px = solid & ~remnant & (lum > 0.42) & (sat < 0.12)
    shirt_px = solid & ~remnant & ~skin_px & (g_ > r_ + 0.02) & (g_ > b_)     # the green shirt
    # anything else at the edge (leather straps and collar lying on top, dark folds) is not pinned: the new
    # surface passes underneath it, and it stays drawn on top

    # pinholes: anything that is neither hole nor solid surface but is enclosed by the hole joins it
    from PIL import Image, ImageDraw
    passable = ~hole & ~(solid & ~remnant)
    im = Image.fromarray(np.pad(np.where(passable, 255, 0).astype(np.uint8), 1, constant_values=255)).copy()
    ImageDraw.floodfill(im, (0, 0), 128)
    enclosed = np.asarray(im)[1:-1, 1:-1] == 255
    hole |= enclosed | (remnant & dil(hole, 3))
    known = solid & ~hole & ~remnant
    pinned = known & (skin_px | shirt_px)
    under = known & ~pinned & dil(hole, 4)            # straps/collar edges the patch slides under
    area = hole | under
    log(f"  hole seen from behind: {hole.sum()} cells ({cell:.3f} units each)")

    def harmonic(values, fixed, free, iters=4000, source=0.0):
        """Jacobi relaxation: free cells become the mean of their fixed/free 4-neighbours (+ a source term)."""
        v = values.astype(float).copy()
        if v.ndim == 2:
            v = v[..., None]
        valid = (fixed | free).astype(float)
        pv = np.pad(valid, 1)
        cnt = pv[:-2, 1:-1] + pv[2:, 1:-1] + pv[1:-1, :-2] + pv[1:-1, 2:]
        w = [pv[:-2, 1:-1, None], pv[2:, 1:-1, None], pv[1:-1, :-2, None], pv[1:-1, 2:, None]]
        for _ in range(iters):
            p = np.pad(v, ((1, 1), (1, 1), (0, 0)))
            acc = p[:-2, 1:-1] * w[0] + p[2:, 1:-1] * w[1] + p[1:-1, :-2] * w[2] + p[1:-1, 2:] * w[3]
            v[free] = ((acc - source) / np.maximum(cnt, 1)[..., None])[free]
        return v[..., 0] if values.ndim == 2 else v

    # depth: a membrane across the gap, gently inflated outwards (towards -x) like the back of a skull
    ring = dil(area, 6) & pinned
    H = np.where(pinned, Xknown, Xknown[ring].mean())
    H = harmonic(H, pinned, area, iters=6000, source=bulge * cell * cell)

    # colour: bald skin above a smooth collar line, cloth below; each blended from its own edge colours
    lin = srgb_to_linear(srgb)
    skinness = harmonic(np.where(skin_px, 1.0, 0.0), pinned, area, iters=4000)
    skin_ring = skin_px & ring
    skin_col = harmonic(np.where(skin_px[..., None], lin, lin[skin_ring].mean(0)), skin_ring, area, 3000)
    shirt_ring = shirt_px & ring
    cloth_col = (harmonic(np.where(shirt_px[..., None], lin, lin[shirt_ring].mean(0)), shirt_ring, area, 3000)
                 if shirt_ring.any() else skin_col)
    tt = np.clip((skinness - 0.4) / 0.2, 0, 1)[..., None]
    tt = tt * tt * (3 - 2 * tt)
    C = tt * skin_col + (1 - tt) * cloth_col
    log(f"  colour: {int((skinness[area] > 0.5).sum())} skin cells, {int((skinness[area] <= 0.5).sum())} shirt cells"
        f" ({under.sum()} of them slide under straps/collar)")

    # mesh: hole cells plus a 1-cell skirt tucked just under the kept surface so no crack can show
    skirt = dil(area, 2) & pinned
    use = area | skirt
    Hs = np.where(skirt, Xknown + 0.0012, H)       # skirt sits just inside the kept surface
    vid = -np.ones((size, size), int)
    vid[use] = np.arange(use.sum())
    Pp = np.stack([Hs[use], Ygrid[use], Zgrid[use]], 1)
    Cp = np.concatenate([np.clip(C[use], 0, 1), np.ones((use.sum(), 1))], 1)
    a, b, c_, d = vid[:-1, :-1], vid[:-1, 1:], vid[1:, :-1], vid[1:, 1:]
    q = (a >= 0) & (b >= 0) & (c_ >= 0) & (d >= 0)
    tris = np.concatenate([np.stack([a[q], c_[q], b[q]], 1), np.stack([b[q], c_[q], d[q]], 1)])
    # outward = towards -x
    fn = np.cross(Pp[tris[:, 1]] - Pp[tris[:, 0]], Pp[tris[:, 2]] - Pp[tris[:, 0]])
    flip = fn[:, 0] > 0
    tris[flip] = tris[flip][:, [0, 2, 1]]
    fn[flip] *= -1
    Np = np.zeros_like(Pp)
    for k in range(3):
        np.add.at(Np, tris[:, k], fn)
    Np /= np.linalg.norm(Np, axis=1, keepdims=True) + 1e-12

    # skin weights from the nearest kept vertices
    cand = np.unique(I[kept].ravel())
    cand = cand[(P[cand, 1] > window_y[0] - 0.03) & (P[cand, 1] < window_y[1] + 0.03) &
                (P[cand, 2] > window_z[0] - 0.03) & (P[cand, 2] < window_z[1] + 0.03)]
    nj = len(model["joint_names"])
    Jp = np.zeros((len(Pp), 4), np.uint16)
    Wp = np.zeros((len(Pp), 4), np.float32)
    for s0 in range(0, len(Pp), 400):
        pp = Pp[s0:s0 + 400]
        d2 = ((pp[:, None, :] - P[cand][None, :, :]) ** 2).sum(2)
        nn = np.argsort(d2, 1)[:, :4]
        dense = np.zeros((len(pp), nj))
        w_inv = 1.0 / (np.sqrt(np.take_along_axis(d2, nn, 1)) + 1e-4)
        for k in range(4):
            vi = cand[nn[:, k]]
            for ch in range(4):
                np.add.at(dense, (np.arange(len(pp)), J[vi, ch]), Wt[vi, ch] * w_inv[:, k])
        top = np.argsort(-dense, 1)[:, :4]
        tw_ = np.take_along_axis(dense, top, 1)
        tw_ /= tw_.sum(1, keepdims=True)
        Jp[s0:s0 + 400] = top
        Wp[s0:s0 + 400] = tw_
    log(f"  patch: {len(Pp)} vertices, {len(tris)} triangles")
    return {"P": Pp.astype(np.float32), "N": Np.astype(np.float32), "COLOR": Cp.astype(np.float32),
            "J": Jp, "W": Wp, "I": tris.astype(np.uint32)}


PATCH_MATERIAL = {
    "name": "brisky_back_patch",
    "pbrMetallicRoughness": {"baseColorFactor": [1.0, 1.0, 1.0, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.75},
}


def job_brisky_nohair(src, out):
    model = glbview.load(src)
    feats = tri_features(model)
    hair = brisky_hair_mask(model, feats)
    patch = back_patch(model, feats, hair)
    patch["material"] = len(model["gltf"]["materials"])
    size = write_glb(model, out, [(~hair, 0)], new_materials=[PATCH_MATERIAL], extra_prims=[patch],
                     generator_note="(brisky_nohair)")
    print(f"wrote {out} ({size/1e6:.1f} MB): removed {hair.sum()} of {len(hair)} triangles, "
          f"rebuilt the surface under them with {len(patch['I'])} triangles")
    preview(src, out, views="back,side,q34r,front")


def preview(src, out, views="front,q34,low,side"):
    from PIL import Image
    before, after = glbview.load(src), glbview.load(out)
    c, e = glbview.head_frame(before)
    rows = []
    for mdl in (before, after):
        tiles = [glbview.render(mdl, v, 420, c, e) for v in views.split(",")]
        row = Image.new("RGB", (420 * len(tiles), 420))
        for k, t in enumerate(tiles):
            row.paste(t, (k * 420, 0))
        rows.append(row)
    sheet = Image.new("RGB", (rows[0].width, 840))
    sheet.paste(rows[0], (0, 0))
    sheet.paste(rows[1], (0, 420))
    sheet.save(out + ".preview.png")
    print("preview (top: original, bottom: edited):", out + ".preview.png")


def glbview_raw(model, acc_index):
    """Accessor data in its stored dtype (JOINTS stay integer, WEIGHTS stay float32)."""
    g, b = model["gltf"], model["bytes"]
    clen, = struct.unpack_from("<I", b, 12)
    bin0 = 20 + clen + 8
    a = g["accessors"][acc_index]
    bv = g["bufferViews"][a["bufferView"]]
    dt = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}[a["componentType"]]
    n = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[a["type"]]
    off = bin0 + bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    return np.frombuffer(b, dt, a["count"] * n, off).reshape(a["count"], n)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("job", choices=["itachi_void", "brisky_nohair"])
    ap.add_argument("src")
    ap.add_argument("out")
    a = ap.parse_args()
    if os.path.abspath(a.src) == os.path.abspath(a.out):
        sys.exit("Refusing to overwrite the original model; pick a different output path.")
    {"itachi_void": job_itachi_void, "brisky_nohair": lambda s, o: job_brisky_nohair(s, o)}[a.job](a.src, a.out)
