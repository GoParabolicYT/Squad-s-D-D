"""Tiny software renderer for single-mesh skinned GLBs (Tripo/Mixamo), for checking edits without Blender.

Usage: python -I glbview.py <model.glb> <out_prefix> [--mask mask.npy] [--views front,side,back,q34] [--head]
Mesh space of the Tripo models: +z up, +y = character's left, +x = character's front (checked on the dark mage).
"""
import argparse
import io
import json
import struct

import numpy as np
from PIL import Image


def load(path):
    b = open(path, "rb").read()
    clen, = struct.unpack_from("<I", b, 12)
    g = json.loads(b[20:20 + clen])
    bin0 = 20 + clen + 8

    def acc(i):
        a = g["accessors"][i]
        bv = g["bufferViews"][a["bufferView"]]
        dt = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}[a["componentType"]]
        n = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        off = bin0 + bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        arr = np.frombuffer(b, dt, a["count"] * n, off)
        return arr.reshape(a["count"], n) if n > 1 else arr

    prims = []
    for m in g["meshes"]:
        for p in m["primitives"]:
            at = p["attributes"]
            P = acc(at["POSITION"]).astype(np.float64)
            prims.append(dict(P=P, N=acc(at["NORMAL"]).astype(np.float64),
                              UV=acc(at["TEXCOORD_0"]).astype(np.float64) if "TEXCOORD_0" in at else np.zeros((len(P), 2)),
                              C=acc(at["COLOR_0"]).astype(np.float64)[:, :3] if "COLOR_0" in at else None,
                              J=acc(at["JOINTS_0"]), W=acc(at["WEIGHTS_0"]),
                              I=acc(p["indices"]).reshape(-1, 3).astype(np.int64), material=p.get("material", 0)))
    imgs = []
    for im in g.get("images", []):
        bv = g["bufferViews"][im["bufferView"]]
        raw = b[bin0 + bv.get("byteOffset", 0): bin0 + bv.get("byteOffset", 0) + bv["byteLength"]]
        imgs.append(Image.open(io.BytesIO(raw)))
    skin = g["skins"][0]
    names = [g["nodes"][j]["name"].split(":")[-1] for j in skin["joints"]]
    ibm = acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4)
    joints = {nm: np.linalg.inv(ibm[k].T)[:3, 3] for k, nm in enumerate(names)}
    return dict(gltf=g, bytes=b, prims=prims, images=imgs, joint_names=names, joints=joints)


VIEWS = {  # (direction the camera looks, up)
    "front": ((-1, 0, 0), (0, 0, 1)),
    "back": ((1, 0, 0), (0, 0, 1)),
    "side": ((0, -1, 0), (0, 0, 1)),   # from the character's left
    "q34": ((-0.8, -0.6, 0), (0, 0, 1)),
    "q34r": ((-0.8, 0.6, 0), (0, 0, 1)),
    "low": ((-0.85, 0, 0.53), (0, 0, 1)),  # from below the chin, looking up under the hood
    "high": ((-0.8, 0, -0.6), (0, 0, 1)),
}


def material_colors(model, prim):
    """Per-material texture (as float array) or a flat color."""
    g = model["gltf"]
    mat = g["materials"][prim["material"]]
    if mat.get("extensions", {}).get("KHR_materials_unlit") is not None:
        f = mat["pbrMetallicRoughness"].get("baseColorFactor", [1, 1, 1, 1])
        return None, np.array(f[:3]), True
    tex = mat.get("pbrMetallicRoughness", {}).get("baseColorTexture")
    if tex is None:
        f = mat.get("pbrMetallicRoughness", {}).get("baseColorFactor", [1, 1, 1, 1])
        return None, np.array(f[:3]), False
    img = model["images"][g["textures"][tex["index"]]["source"]].convert("RGB")
    return np.asarray(img, dtype=np.float32) / 255.0, None, False


def render(model, view, size=900, center=None, extent=None, masks=None, mask_color=(1.0, 0.1, 0.1)):
    d, up = (np.array(v, float) for v in VIEWS[view])
    d /= np.linalg.norm(d)
    right = np.cross(d, up)
    right /= np.linalg.norm(right)
    up2 = np.cross(right, d)
    light = -d * 0.6 + up2 * 0.6 + right * 0.3
    light /= np.linalg.norm(light)
    allP = np.concatenate([p["P"] for p in model["prims"]])
    if center is None:
        center = (allP.min(0) + allP.max(0)) / 2
    if extent is None:
        extent = (allP.max(0) - allP.min(0)).max() * 1.05
    s = size / extent
    img = np.full((size, size, 3), 0.18, np.float32)
    img[:, :, 2] = 0.24
    zbuf = np.full((size, size), np.inf)
    for pi, prim in enumerate(model["prims"]):
        tex, flat, unlit = material_colors(model, prim)
        P, N, UV, I = prim["P"], prim["N"], prim["UV"], prim["I"]
        rel = P - center
        sx = rel @ right * s + size / 2
        sy = size / 2 - rel @ up2 * s
        sz = rel @ d
        mask = None if masks is None else masks[pi]
        tx, ty = sx[I], sy[I]
        x0 = np.floor(tx.min(1)).astype(int)
        x1 = np.ceil(tx.max(1)).astype(int)
        y0 = np.floor(ty.min(1)).astype(int)
        y1 = np.ceil(ty.max(1)).astype(int)
        vis = (x1 >= 0) & (x0 < size) & (y1 >= 0) & (y0 < size)
        for t in np.nonzero(vis)[0]:
            a, bb, c = I[t]
            xa, ya, xb, yb, xc, yc = sx[a], sy[a], sx[bb], sy[bb], sx[c], sy[c]
            den = (yb - yc) * (xa - xc) + (xc - xb) * (ya - yc)
            if abs(den) < 1e-12:
                continue
            gx0, gx1 = max(x0[t], 0), min(x1[t], size - 1)
            gy0, gy1 = max(y0[t], 0), min(y1[t], size - 1)
            xs, ys = np.meshgrid(np.arange(gx0, gx1 + 1) + 0.5, np.arange(gy0, gy1 + 1) + 0.5)
            w0 = ((yb - yc) * (xs - xc) + (xc - xb) * (ys - yc)) / den
            w1 = ((yc - ya) * (xs - xc) + (xa - xc) * (ys - yc)) / den
            w2 = 1 - w0 - w1
            inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
            if not inside.any():
                continue
            z = w0 * sz[a] + w1 * sz[bb] + w2 * sz[c]
            yy, xx = ys.astype(int), xs.astype(int)
            zb = zbuf[yy, xx]
            win = inside & (z < zb)
            if not win.any():
                continue
            yy, xx, z = yy[win], xx[win], z[win]
            u0, u1, u2 = w0[win], w1[win], w2[win]
            zbuf[yy, xx] = z
            if mask is not None and mask[t]:
                col = np.broadcast_to(np.array(mask_color, np.float32), (len(z), 3))
                shade = 1.0
            elif unlit:
                col = np.broadcast_to(flat.astype(np.float32), (len(z), 3))
                shade = 1.0
            else:
                if tex is not None:
                    uv = u0[:, None] * UV[a] + u1[:, None] * UV[bb] + u2[:, None] * UV[c]
                    th, tw = tex.shape[:2]
                    px = np.clip((uv[:, 0] % 1.0) * tw, 0, tw - 1).astype(int)
                    py = np.clip((uv[:, 1] % 1.0) * th, 0, th - 1).astype(int)
                    col = tex[py, px]
                elif prim.get("C") is not None:  # linear vertex colour x factor, shown in sRGB
                    lin = (u0[:, None] * prim["C"][a] + u1[:, None] * prim["C"][bb] + u2[:, None] * prim["C"][c]) * flat
                    col = np.where(lin <= 0.0031308, lin * 12.92, 1.055 * np.clip(lin, 0, 1) ** (1 / 2.4) - 0.055)
                else:
                    col = np.broadcast_to(flat.astype(np.float32), (len(z), 3))
                n = u0[:, None] * N[a] + u1[:, None] * N[bb] + u2[:, None] * N[c]
                n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
                shade = (0.35 + 0.75 * np.clip(np.abs(n @ light), 0, 1))[:, None]
            img[yy, xx] = np.clip(col * shade, 0, 1)
    return Image.fromarray((img * 255).astype(np.uint8))


def head_frame(model):
    j = model["joints"]
    c = (j["Neck"] + j["HeadTop_End"]) / 2
    ext = np.linalg.norm(j["HeadTop_End"] - j["Neck"]) * 1.9
    return c, ext


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("glb")
    ap.add_argument("out")
    ap.add_argument("--views", default="front,side,back,q34")
    ap.add_argument("--head", action="store_true", help="frame the head instead of the whole body")
    ap.add_argument("--mask", help=".npy bool array per triangle (primitive 0) to paint red")
    ap.add_argument("--size", type=int, default=700)
    a = ap.parse_args()
    model = load(a.glb)
    masks = None
    if a.mask:
        masks = [np.load(a.mask)] + [None] * (len(model["prims"]) - 1)
    center = extent = None
    if a.head:
        center, extent = head_frame(model)
    tiles = [render(model, v, a.size, center, extent, masks) for v in a.views.split(",")]
    sheet = Image.new("RGB", (a.size * len(tiles), a.size))
    for k, t in enumerate(tiles):
        sheet.paste(t, (k * a.size, 0))
    sheet.save(a.out)
    print("wrote", a.out, sheet.size)
