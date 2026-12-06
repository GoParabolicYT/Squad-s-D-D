"""Builds Lantern's world assets from a painted map and its data file (world/iknoxia.json).

    python -I tools/world/build_world.py overlay   # draw the data over the map, to check the tracing
    python -I tools/world/build_world.py all       # everything below, in order
    python -I tools/world/build_world.py clean     # paint over labels and decorations (for the 3D terrain)
    python -I tools/world/build_world.py upscale   # 4x with Real-ESRGAN on the GPU (atlas + clean albedo)
    python -I tools/world/build_world.py terrain   # land/sea, biomes, height field (sites flattened), region ids
    python -I tools/world/build_world.py detail    # 3D extras: detail noise tile, ruggedness/calm map, region accents

Needs numpy and Pillow. Upscaling needs realesrgan-ncnn-vulkan: --esrgan DIR or the LANTERN_ESRGAN
environment variable (see tools/upscale_textures.py). Without it, upscale falls back to Lanczos.

Places only the DM knows (campaign/iknoxia_secrets.json) are never read here: every output of this
tool is safe to commit to the public repo.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "world" / "iknoxia.json"
SITES = ROOT / "world" / "data" / "sites.json"
STYLES = ROOT / "world" / "data" / "region_styles.json"
OUT_ATLAS = ROOT / "world" / "atlas"
OUT_TERRAIN = ROOT / "world" / "terrain"
PREVIEW = ROOT / "world" / "previews"


def long_path(p: Path | str) -> str:
    """Windows: the session folder is deep enough to pass MAX_PATH, so use the \\\\?\\ form."""
    s = str(Path(p).resolve())
    if os.name == "nt" and not s.startswith("\\\\?\\"):
        return "\\\\?\\" + s
    return s


def load_data() -> dict:
    with open(long_path(DATA), encoding="utf-8") as f:
        return json.load(f)


def reference(data: dict) -> Image.Image:
    rel = data["reference"].replace("res://", "")
    return Image.open(long_path(ROOT / rel)).convert("RGB")


def save(img: Image.Image, path: Path, **kw) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(long_path(path), **kw)
    print(f"  wrote {path.relative_to(ROOT)} ({img.size[0]}x{img.size[1]})")


def font(size: int) -> ImageFont.FreeTypeFont:
    for name in ("C:/Windows/Fonts/georgiab.ttf", "C:/Windows/Fonts/arialbd.ttf"):
        if os.path.exists(name):
            return ImageFont.truetype(name, size)
    return ImageFont.load_default()


# ---------------------------------------------------------------------------------------------- overlay

def cmd_overlay(data: dict, _args) -> None:
    """The traced data drawn over the reference, 2x, so mistakes in the tracing are easy to see."""
    base = reference(data).resize((data["size"][0] * 2, data["size"][1] * 2), Image.LANCZOS)
    over = Image.new("RGBA", base.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    f = font(22)
    for r in data["regions"]:
        rgb = tuple(int(r["color"][i:i + 2], 16) for i in (1, 3, 5))
        pts = [(x * 2, y * 2) for x, y in r["polygon"]]
        d.polygon(pts, fill=rgb + (40,), outline=rgb + (255,), width=4)
        lx, ly = r["label_at"]
        d.text((lx * 2, ly * 2), r["id"], fill=(255, 255, 255, 255), font=f, anchor="mm", stroke_width=3, stroke_fill=(0, 0, 0, 255))
    for b in data["banners"]:
        x0, y0, x1, y1 = b["box"]
        d.rectangle((x0 * 2, y0 * 2, x1 * 2, y1 * 2), outline=(255, 0, 255, 255), width=3)
    for dec in data["decorations"]:
        x0, y0, x1, y1 = dec["box"]
        d.rectangle((x0 * 2, y0 * 2, x1 * 2, y1 * 2), outline=(0, 255, 255, 255), width=3)
    for p in data["places"]:
        x, y = p["pos"]
        if "label_box" in p:
            x0, y0, x1, y1 = p["label_box"]
            d.rectangle((x0 * 2, y0 * 2, x1 * 2, y1 * 2), outline=(255, 255, 0, 255), width=2)
        d.ellipse((x * 2 - 9, y * 2 - 9, x * 2 + 9, y * 2 + 9), fill=(255, 40, 40, 255), outline=(0, 0, 0, 255), width=3)
    out = Image.alpha_composite(base.convert("RGBA"), over).convert("RGB")
    save(out, PREVIEW / "trace_overlay.jpg", quality=88)


# ---------------------------------------------------------------------------------------------- clean

def _boxes_to_clean(data: dict) -> list[tuple[list[int], list[int] | None]]:
    """Every painted-on label, banner, icon and decoration, with an optional hint for where to copy from."""
    pad = 3
    boxes: list[tuple[list[int], list[int] | None]] = []
    for dec in data["decorations"]:
        boxes.append((dec["box"], dec.get("fill_from")))
    for b in data["banners"]:
        x0, y0, x1, y1 = b["box"]
        boxes.append(([x0 - pad, y0 - pad, x1 + pad, y1 + pad], None))
    for p in data["places"]:
        if "label_box" in p:
            x0, y0, x1, y1 = p["label_box"]
            boxes.append(([x0 - pad, y0 - pad, x1 + pad, y1 + pad], None))
        x, y = p["pos"]
        if p["kind"] in ("capital", "notable", "pass"):
            boxes.append(([x - 11, y - 11, x + 11, y + 11], None))  # the star / diamond / X icon
    return boxes


def _feather_mask(w: int, h: int, feather: int) -> np.ndarray:
    yy = np.minimum(np.arange(h), np.arange(h)[::-1])[:, None]
    xx = np.minimum(np.arange(w), np.arange(w)[::-1])[None, :]
    edge = np.minimum(xx, yy).astype(np.float32)
    return np.clip(edge / max(1, feather), 0.0, 1.0)


def _ring(img: np.ndarray, box: list[int], width: int) -> np.ndarray:
    H, W = img.shape[:2]
    x0, y0, x1, y1 = box
    X0, Y0, X1, Y1 = max(0, x0 - width), max(0, y0 - width), min(W, x1 + width), min(H, y1 + width)
    patch = img[Y0:Y1, X0:X1].astype(np.float32)
    m = np.ones(patch.shape[:2], bool)
    m[max(0, y0 - Y0):max(0, y1 - Y0), max(0, x0 - X0):max(0, x1 - X0)] = False
    return patch[m]


def cmd_clean(data: dict, _args) -> Image.Image:
    """Paints over labels, banners and decorations by copying nearby terrain with soft edges, so the 3D
    terrain shows land, not text. Lantern draws its own labels on top."""
    img = np.asarray(reference(data)).copy()
    H, W = img.shape[:2]
    fpx = int(data.get("frame_px", 0))
    dirty = np.zeros((H, W), bool)  # text and decorations not painted over yet: never copy from these
    boxes = _boxes_to_clean(data)
    for box, _ in boxes:
        x0, y0, x1, y1 = [int(v) for v in box]
        dirty[max(0, y0):min(H, y1), max(0, x0):min(W, x1)] = True
    if fpx:
        dirty[:fpx], dirty[-fpx:], dirty[:, :fpx], dirty[:, -fpx:] = True, True, True, True
    # Smallest first, so the big decorations can copy from areas whose labels are already gone.
    boxes.sort(key=lambda b: (b[0][2] - b[0][0]) * (b[0][3] - b[0][1]))
    for box, hint in boxes:
        x0, y0, x1, y1 = [int(max(0, v)) for v in box]
        x1, y1 = min(W, x1), min(H, y1)
        w, h = x1 - x0, y1 - y0
        if w <= 2 or h <= 2:
            continue
        feather = max(3, min(w, h) // 5)
        # Grow the patch by the feather so the soft edge blends into real surroundings.
        gx0, gy0 = max(0, x0 - feather), max(0, y0 - feather)
        gx1, gy1 = min(W, x1 + feather), min(H, y1 + feather)
        gw, gh = gx1 - gx0, gy1 - gy0
        target_ring = _ring(img, [x0, y0, x1, y1], 6)
        candidates: list[tuple[int, int]] = []
        if hint:
            candidates.append((hint[0], hint[1]))
        step_x, step_y = w + 2 * feather + 4, h + 2 * feather + 4
        for k in (1, 2):
            candidates += [(step_x * k, 0), (-step_x * k, 0), (0, step_y * k), (0, -step_y * k)]
        candidates += [(step_x, step_y), (-step_x, step_y), (step_x, -step_y), (-step_x, -step_y)]
        best, best_score = None, math.inf
        for dx, dy in candidates:
            sx0, sy0 = gx0 + dx, gy0 + dy
            if sx0 < 0 or sy0 < 0 or sx0 + gw > W or sy0 + gh > H:
                continue
            overlap = dirty[sy0:sy0 + gh, sx0:sx0 + gw].mean()
            src_ring = _ring(img, [x0 + dx, y0 + dy, x1 + dx, y1 + dy], 6)
            n = min(len(src_ring), len(target_ring))
            score = float(np.mean((src_ring[:n] - target_ring[:n]) ** 2)) + overlap * 40000.0
            if hint and (dx, dy) == (hint[0], hint[1]):
                score *= 0.5  # trust the hand-picked source unless it's clearly worse
            if score < best_score:
                best, best_score = (dx, dy), score
        if best is None:
            continue
        dx, dy = best
        src = img[gy0 + dy:gy1 + dy, gx0 + dx:gx1 + dx].astype(np.float32)
        dst = img[gy0:gy1, gx0:gx1].astype(np.float32)
        # Match the source's average colour to the surroundings, then blend with a soft edge.
        src += (target_ring.mean(0) - _ring(img, [x0 + dx, y0 + dy, x1 + dx, y1 + dy], 6).mean(0)) * 0.6
        a = _feather_mask(gw, gh, feather)[..., None]
        img[gy0:gy1, gx0:gx1] = np.clip(dst * (1 - a) + src * a, 0, 255).astype(np.uint8)
        dirty[y0:y1, x0:x1] = False
    # The thin painted frame round the edge: stretch the pixels just inside it outwards.
    if fpx:
        img[:fpx] = img[fpx:fpx + 1]
        img[-fpx:] = img[-fpx - 1:-fpx]
        img[:, :fpx] = img[:, fpx:fpx + 1]
        img[:, -fpx:] = img[:, -fpx - 1:-fpx]
    out = Image.fromarray(img)
    save(out, PREVIEW / "clean_1x.png")
    return out


# ---------------------------------------------------------------------------------------------- upscale

def _esrgan_dir(args) -> Path | None:
    d = args.esrgan or os.environ.get("LANTERN_ESRGAN", "")
    if d and (Path(d) / "realesrgan-ncnn-vulkan.exe").exists():
        return Path(d)
    return None


def upscale4(img: Image.Image, args) -> Image.Image:
    exe_dir = _esrgan_dir(args)
    if exe_dir is None:
        print("  Real-ESRGAN not found: using Lanczos (pass --esrgan DIR for the GPU upscaler)")
        return img.resize((img.width * 4, img.height * 4), Image.LANCZOS)
    with tempfile.TemporaryDirectory() as tmp:
        src, dst = Path(tmp) / "in.png", Path(tmp) / "out.png"
        img.save(src)
        cmd = [str(exe_dir / "realesrgan-ncnn-vulkan.exe"), "-i", str(src), "-o", str(dst), "-n", "realesrgan-x4plus",
               "-m", str(exe_dir / "models"), "-s", "4", "-g", str(args.gpu), "-f", "png"]
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return Image.open(dst).convert("RGB").copy()


def cmd_upscale(data: dict, args) -> None:
    atlas = upscale4(reference(data), args)
    save(atlas, OUT_ATLAS / "iknoxia_atlas.jpg", quality=92, subsampling=0)
    clean_path = PREVIEW / "clean_1x.png"
    clean = Image.open(long_path(clean_path)).convert("RGB") if clean_path.exists() else cmd_clean(data, args)
    albedo = upscale4(clean, args)
    save(albedo, OUT_TERRAIN / "iknoxia_albedo.jpg", quality=92, subsampling=0)


# ---------------------------------------------------------------------------------------------- terrain

def blur(a: np.ndarray, sigma: float) -> np.ndarray:
    """Separable Gaussian blur with edge clamping (no SciPy needed)."""
    if sigma <= 0:
        return a
    r = int(math.ceil(sigma * 3))
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2).astype(np.float32)
    k /= k.sum()
    out = a.astype(np.float32)
    for axis in (0, 1):
        pad = [(0, 0)] * out.ndim
        pad[axis] = (r, r)
        p = np.pad(out, pad, mode="edge")
        acc = np.zeros_like(out)
        for i, w in enumerate(k):
            sl = [slice(None)] * out.ndim
            sl[axis] = slice(i, i + out.shape[axis])
            acc += w * p[tuple(sl)]
        out = acc
    return out


def value_noise(shape: tuple[int, int], cell: float, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    gh, gw = int(shape[0] / cell) + 3, int(shape[1] / cell) + 3
    grid = rng.random((gh, gw)).astype(np.float32)
    ys = np.arange(shape[0]) / cell
    xs = np.arange(shape[1]) / cell
    y0, x0 = ys.astype(int), xs.astype(int)
    ty, tx = ys - y0, xs - x0
    ty, tx = ty * ty * (3 - 2 * ty), tx * tx * (3 - 2 * tx)
    a = grid[y0][:, x0]
    b = grid[y0][:, x0 + 1]
    c = grid[y0 + 1][:, x0]
    d = grid[y0 + 1][:, x0 + 1]
    top = a + (b - a) * tx[None, :]
    bot = c + (d - c) * tx[None, :]
    return top + (bot - top) * ty[:, None]


def fbm(shape: tuple[int, int], cell: float, octaves: int, seed: int, ridged: bool = False) -> np.ndarray:
    total = np.zeros(shape, np.float32)
    amp, norm = 1.0, 0.0
    for o in range(octaves):
        n = value_noise(shape, cell / (2 ** o), seed + o * 17)
        if ridged:
            n = 1.0 - np.abs(n * 2.0 - 1.0)
            n = n * n
        total += n * amp
        norm += amp
        amp *= 0.5
    return total / norm


def hsv(rgb: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    f = rgb.astype(np.float32) / 255.0
    r, g, b = f[..., 0], f[..., 1], f[..., 2]
    mx, mn = f.max(-1), f.min(-1)
    d = mx - mn
    h = np.zeros_like(mx)
    m = d > 1e-5
    rm = m & (mx == r)
    gm = m & (mx == g) & ~rm
    bm = m & ~rm & ~gm
    h[rm] = ((g - b)[rm] / d[rm]) % 6
    h[gm] = (b - r)[gm] / d[gm] + 2
    h[bm] = (r - g)[bm] / d[bm] + 4
    h *= 60.0
    s = np.where(mx > 1e-5, d / np.maximum(mx, 1e-5), 0)
    return h, s, mx


def polygon_mask(shape: tuple[int, int], polygon: list[list[float]], scale: float = 1.0) -> np.ndarray:
    m = Image.new("L", (shape[1], shape[0]), 0)
    ImageDraw.Draw(m).polygon([(x * scale, y * scale) for x, y in polygon], fill=255)
    return np.asarray(m) > 127


def flood_from_edges(mask: np.ndarray, band: int = 1, min_size: int = 2000) -> np.ndarray:
    """The parts of `mask` connected to a band along the map's edge (the open sea). Big components only:
    a puddle that touches the edge isn't an ocean. Plain breadth-first search over 4-neighbours."""
    from collections import deque
    H, W = mask.shape
    flat = mask.ravel()
    label = np.zeros(H * W, np.int32)
    keep = np.zeros(H * W, bool)
    edge = np.zeros((H, W), bool)
    edge[:band], edge[-band:], edge[:, :band], edge[:, -band:] = True, True, True, True
    next_label = 1
    for start in np.flatnonzero(edge.ravel() & flat):
        if label[start]:
            continue
        q = deque([start])
        label[start] = next_label
        members = [start]
        while q:
            i = q.popleft()
            y, x = divmod(i, W)
            for j in ((i - W) if y > 0 else -1, (i + W) if y < H - 1 else -1, (i - 1) if x > 0 else -1, (i + 1) if x < W - 1 else -1):
                if j >= 0 and flat[j] and not label[j]:
                    label[j] = next_label
                    members.append(j)
                    q.append(j)
        if len(members) >= min_size:
            keep[np.asarray(members)] = True
        next_label += 1
    return keep.reshape(H, W)


def cmd_terrain(data: dict, args) -> None:
    clean_path = PREVIEW / "clean_1x.png"
    clean = Image.open(long_path(clean_path)).convert("RGB") if clean_path.exists() else cmd_clean(data, args)
    W, H = clean.size
    rgb = np.asarray(clean)
    h, s, v = hsv(rgb)
    lum = (rgb.astype(np.float32) @ np.array([0.299, 0.587, 0.114], np.float32)) / 255.0
    yy, xx = np.mgrid[0:H, 0:W]

    # --- water: blue-teal, saturated enough; the open sea is the part connected to the map's edge.
    blue = (h > 175) & (h < 240) & (s > 0.38) & (v > 0.12) & (v < 0.78)
    navy = (h > 190) & (h < 250) & (s > 0.35) & (v <= 0.45)
    water = blur((blue | navy).astype(np.float32), 1.2) > 0.5
    # Painted clouds: pale and grey, in the margins. Decide what's under them from their surroundings.
    cloud = (s < 0.12) & (v > 0.62) & ((yy > 820) | (xx < 90) | (xx > 1420))
    for hint in data.get("terrain_hints", []):
        if hint.get("kind") == "sea":
            water |= polygon_mask((H, W), hint["polygon"])
        elif hint.get("kind") == "land":
            water &= ~polygon_mask((H, W), hint["polygon"])
    opened = blur(water.astype(np.float32), 2.5) > 0.75  # thin rivers drop out here...
    sea = flood_from_edges(opened | (cloud & (blur(water.astype(np.float32), 25) > 0.45)), band=24)
    sea = blur(sea.astype(np.float32), 1.5) > 0.5
    thin = blur(water.astype(np.float32), 4.0) < 0.55  # rivers are thin lines; wide blue patches are shadow
    river = water & ~sea & thin  # ...and come back as inland water

    # --- biomes from colour
    snow = (s < 0.2) & (v > 0.72) & (yy < 420) & ~sea
    rock = (s < 0.32) & (v > 0.22) & (v < 0.8) & ~sea & ~snow
    forest = (h > 60) & (h < 170) & (s > 0.25) & (v < 0.42) & ~sea
    lava = ((h < 22) | (h > 340)) & (s > 0.5) & (v > 0.4) & ~sea
    crystal = (h > 255) & (h < 310) & (s > 0.25) & ~sea

    # --- mountain ranges: drawn peaks are bright-and-dark texture on grey rock; find them by local contrast.
    local_mean = blur(lum, 3.0)
    contrast = blur(np.abs(lum - local_mean), 4.0)
    rocky = blur((rock | snow).astype(np.float32), 6.0)
    mountain = np.clip((rocky - 0.35) * 2.2, 0, 1) * np.clip((contrast - 0.035) * 14.0, 0, 1)
    for hint in data.get("terrain_hints", []):
        if hint.get("kind") == "range":
            m = blur(polygon_mask((H, W), hint["polygon"]).astype(np.float32), 10.0)
            mountain = np.maximum(mountain, m * float(hint.get("strength", 0.8)))
        elif hint.get("kind") == "lowland":
            m = blur(polygon_mask((H, W), hint["polygon"]).astype(np.float32), 10.0)
            mountain *= 1.0 - m
    mountain = blur(mountain, 4.0) * (~sea)

    # --- height (0 = sea level, 1 = highest peak)
    shape = (H, W)
    hills = fbm(shape, 90.0, 4, 11)
    ridges = fbm(shape, 46.0, 5, 23, ridged=True)
    land = (~sea).astype(np.float32)
    coast_dist = blur(land, 6.0)  # 0.5 at the coast, rising inland
    height = 0.012 + 0.045 * hills
    height += 0.020 * blur(forest.astype(np.float32), 3.0)
    height += mountain * (0.18 + 0.62 * ridges)
    height += mountain * 0.22 * np.clip((lum - local_mean) * 3.0, -1, 1)  # the painted light and shade of each peak
    height += 0.10 * blur(snow.astype(np.float32), 5.0)
    height *= np.clip((coast_dist - 0.45) * 6.0, 0, 1) ** 0.7  # meet the sea gently
    # Rivers: a little below the land around them.
    height -= 0.012 * blur(river.astype(np.float32), 1.5)
    depth = blur(sea.astype(np.float32), 18.0)
    height = np.where(sea, -0.015 - 0.12 * depth, height)
    height = flatten_sites(height, data)
    height = blur(height, 0.8)

    # --- region ids (land only): 0 = sea / unclaimed
    region_id = np.zeros(shape, np.uint8)
    for i, r in enumerate(data["regions"], start=1):
        region_id[polygon_mask(shape, r["polygon"])] = i
    region_id[sea] = 0

    # --- write: height as raw float16, deflated; normals and masks as PNG
    OUT_TERRAIN.mkdir(parents=True, exist_ok=True)
    scale = int(args.terrain_scale)
    big = Image.fromarray(height.astype(np.float32), mode="F").resize((W * scale, H * scale), Image.BICUBIC)
    hbig = blur(np.asarray(big, dtype=np.float32), 0.6 * scale)
    raw = hbig.astype("<f2").tobytes()
    with open(long_path(OUT_TERRAIN / "iknoxia_height.bin"), "wb") as f:
        f.write(zlib.compress(raw, 9))
    print(f"  wrote world/terrain/iknoxia_height.bin ({hbig.shape[1]}x{hbig.shape[0]} float16, deflate)")
    # (No normal map: the 3D terrain computes its own normals from the height; see world/scripts/world_data.gd.)
    masks = np.stack([
        sea.astype(np.float32),
        blur(river.astype(np.float32), 1.0),
        blur(snow.astype(np.float32), 2.0),
    ], -1)
    save(Image.fromarray((np.clip(masks, 0, 1) * 255).astype(np.uint8)), OUT_TERRAIN / "iknoxia_masks.png")
    # Biomes for scattering trees and choosing ground: forest density, mountain factor, open fields.
    fields = (h > 32) & (h < 62) & (s > 0.35) & (v > 0.5) & ~sea
    biomes = np.stack([
        np.clip(blur(forest.astype(np.float32), 2.5) * 1.6, 0, 1),
        np.clip(mountain, 0, 1),
        np.clip(blur(fields.astype(np.float32), 2.5) * 1.6, 0, 1),
    ], -1) * (~sea)[..., None]
    save(Image.fromarray((biomes * 255).astype(np.uint8)), OUT_TERRAIN / "iknoxia_biomes.png")
    save(Image.fromarray(region_id, mode="L"), OUT_ATLAS / "iknoxia_regions.png")

    # --- previews for checking by eye
    hs = hillshade(height, 1.0 / data["scale"]["px_per_mile"], float(args.height_miles))
    col = np.asarray(clean).astype(np.float32) / 255.0
    shaded = np.clip(col * (0.35 + 0.85 * hs[..., None]), 0, 1)
    save(Image.fromarray((shaded * 255).astype(np.uint8)), PREVIEW / "terrain_shaded.jpg", quality=88)
    hv = np.clip((height + 0.15) / 1.15, 0, 1)
    save(Image.fromarray((hv * 255).astype(np.uint8)), PREVIEW / "terrain_height.png")
    classes = np.zeros((H, W, 3), np.uint8)
    classes[~sea] = (120, 160, 90)
    classes[forest] = (40, 90, 40)
    classes[mountain > 0.35] = (130, 120, 110)
    classes[snow] = (240, 240, 250)
    classes[lava] = (220, 70, 30)
    classes[crystal] = (170, 90, 220)
    classes[river] = (60, 140, 230)
    classes[sea] = (20, 50, 110)
    save(Image.fromarray(classes), PREVIEW / "terrain_classes.png")
    stats = {
        "land_fraction": float(land.mean()),
        "max_height": float(height.max()),
        "min_height": float(height.min()),
        "mountain_fraction": float((mountain > 0.35).mean()),
    }
    print("  " + json.dumps(stats))


def metres_per_px(data: dict) -> float:
    return 1609.344 / float(data["scale"]["px_per_mile"])


def load_sites() -> dict:
    if not SITES.exists():
        return {"sites": [], "lines": []}
    with open(long_path(SITES), encoding="utf-8") as f:
        return json.load(f)


def flatten_sites(height: np.ndarray, data: dict) -> np.ndarray:
    """Settlements and keeps stand on level ground: within flatten_m of a site the base height eases to the
    average height there (never below dry land), fading out over the same distance again."""
    H, W = height.shape
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    mpp = metres_per_px(data)
    out = height.copy()
    for site in load_sites().get("sites", []):
        r = float(site.get("flatten_m", 0)) / mpp
        if r <= 0:
            continue
        cx, cy = site["pos_px"]
        d = np.hypot(xx - cx, yy - cy)
        inner = d <= max(r, 1.0)
        target = max(float(out[inner].mean()), 0.02)
        t = np.clip((d - r) / r, 0, 1)
        w = 1.0 - t * t * (3 - 2 * t)
        out = out * (1 - w) + target * w
    return out


def write_grid(path: Path, arr: np.ndarray, dtype: str) -> None:
    """A small self-describing grid: b"LWB1", u32 width, u32 height, u16 channels, u16 type (1 = float16,
    2 = uint8), then the zlib-deflated little-endian samples, row by row, channels interleaved."""
    h, w = arr.shape[:2]
    c = 1 if arr.ndim == 2 else arr.shape[2]
    kind = {"f2": 1, "u1": 2}[dtype]
    raw = arr.astype("<" + dtype).tobytes()
    head = b"LWB1" + np.array([w, h], "<u4").tobytes() + np.array([c, kind], "<u2").tobytes()
    with open(long_path(path), "wb") as f:
        f.write(head + zlib.compress(raw, 9))
    print(f"  wrote {path.relative_to(ROOT)} ({w}x{h}x{c} {dtype}, {path.stat().st_size // 1024} KB)")


def periodic_perlin(size: int, cells: int, rng: np.random.Generator) -> np.ndarray:
    """Gradient noise that tiles over `size` pixels, with `cells` lattice cells across."""
    ang = rng.random((cells, cells)) * math.tau
    gx, gy = np.cos(ang), np.sin(ang)
    c = np.arange(size, dtype=np.float64) / size * cells
    i0 = np.floor(c).astype(int)
    f = c - i0
    i1 = (i0 + 1) % cells
    fade = f * f * f * (f * (f * 6 - 15) + 10)
    X0, Y0 = np.meshgrid(i0, i0)
    X1, Y1 = np.meshgrid(i1, i1)
    FX, FY = np.meshgrid(f, f)
    UX, UY = np.meshgrid(fade, fade)

    def corner(ix: np.ndarray, iy: np.ndarray, ox: np.ndarray, oy: np.ndarray) -> np.ndarray:
        return gx[iy, ix] * ox + gy[iy, ix] * oy
    n00 = corner(X0, Y0, FX, FY)
    n10 = corner(X1, Y0, FX - 1, FY)
    n01 = corner(X0, Y1, FX, FY - 1)
    n11 = corner(X1, Y1, FX - 1, FY - 1)
    top = n00 + (n10 - n00) * UX
    bot = n01 + (n11 - n01) * UX
    return top + (bot - top) * UY


def cmd_detail(data: dict, _args) -> None:
    """The 3D world's runtime maps (world/scripts/world_data.gd reads them; all deterministic):
    - iknoxia_detail.bin   512 x 512 x 2 float16: a tile of noise (smooth fbm, ridged), both about -1..1. The
      terrain adds it at four scales (world/data/streaming.json "detail") on the GPU and in height_at.
    - iknoxia_ground.bin   1536 x 1024 RGBA8: sea, river, snow, forest density.
    - iknoxia_shape.bin    1536 x 1024 RGBA8: mountain factor, open fields, ruggedness (scales the detail),
      calm (0 where settlements need level streets, 1 elsewhere).
    - iknoxia_accent_a.bin / _b.bin  1536 x 1024 RGBA8: region accents (region_styles.json accent_channels):
      lava, crystal, autumn leaves, wet marsh / ash, farm fields, frost, sand; softened at region borders.
    - iknoxia_region_ids.bin 1536 x 1024 x 1: region index + 1 (0 = sea).
    - iknoxia_tint.bin     1536 x 1024 RGBA8: each region's grass colour (sRGB) and flower density / 2.
    The game reads these instead of the PNGs, so the CPU sees exactly the bytes the GPU gets."""
    rng = np.random.default_rng(20261205)
    size = 512
    smooth = np.zeros((size, size))
    ridged = np.zeros((size, size))
    amp = 1.0
    for o, cells in enumerate((4, 8, 16, 32, 64, 128)):
        smooth += periodic_perlin(size, cells, rng) * amp
        if o < 5:
            n = 1.0 - np.abs(periodic_perlin(size, cells, rng)) * 1.6
            ridged += np.clip(n, 0, 1) ** 2 * amp
        amp *= 0.5
    smooth = (smooth - smooth.mean()) / (np.abs(smooth - smooth.mean()).max())
    ridged = ridged - ridged.mean()
    ridged = ridged / np.abs(ridged).max()
    write_grid(OUT_TERRAIN / "iknoxia_detail.bin", np.stack([smooth, ridged], -1).astype(np.float32), "f2")

    W, H = data["size"]
    masks = np.asarray(Image.open(long_path(OUT_TERRAIN / "iknoxia_masks.png")).convert("RGB")).astype(np.float32) / 255.0
    biomes = np.asarray(Image.open(long_path(OUT_TERRAIN / "iknoxia_biomes.png")).convert("RGB")).astype(np.float32) / 255.0
    rugged = np.clip(blur(biomes[..., 1], 2.0) * 1.25, 0, 1)
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    mpp = metres_per_px(data)
    calm = np.ones((H, W), np.float32)
    for site in load_sites().get("sites", []):
        r = float(site.get("calm_m", 0)) / mpp
        if r <= 0:
            continue
        cx, cy = site["pos_px"]
        d = np.hypot(xx - cx, yy - cy)
        t = np.clip((d - r * 0.55) / (r * 0.45 + 1e-6), 0, 1)
        calm = np.minimum(calm, 0.04 + 0.96 * t * t * (3 - 2 * t))

    def u8(a: np.ndarray) -> np.ndarray:
        return np.clip(a * 255.0 + 0.5, 0, 255).astype(np.uint8)
    write_grid(OUT_TERRAIN / "iknoxia_ground.bin", u8(np.stack([masks[..., 0], masks[..., 1], masks[..., 2], biomes[..., 0]], -1)), "u1")
    write_grid(OUT_TERRAIN / "iknoxia_shape.bin", u8(np.stack([biomes[..., 1], biomes[..., 2], rugged, calm], -1)), "u1")

    with open(long_path(STYLES), encoding="utf-8") as f:
        styles = json.load(f)
    chans = styles["accent_channels"]
    acc = np.zeros((H, W, len(chans)), np.float32)
    for r in data["regions"]:
        st = styles["regions"].get(r["id"], {})
        m = polygon_mask((H, W), r["polygon"]).astype(np.float32)
        for name, v in st.get("accents", {}).items():
            acc[..., chans.index(name)] = np.maximum(acc[..., chans.index(name)], m * float(v))
    hints = {h_.get("name"): h_ for h_ in data.get("terrain_hints", [])}
    for name, v in styles.get("farm_hints", []):
        if name in hints:
            m = polygon_mask((H, W), hints[name]["polygon"]).astype(np.float32)
            acc[..., chans.index("farm")] = np.maximum(acc[..., chans.index("farm")], m * float(v))
    sigma = float(styles.get("accent_blur_px", 3.0))
    for c in range(len(chans)):
        acc[..., c] = blur(acc[..., c], sigma)
    write_grid(OUT_TERRAIN / "iknoxia_accent_a.bin", u8(acc[..., 0:4]), "u1")
    write_grid(OUT_TERRAIN / "iknoxia_accent_b.bin", u8(acc[..., 4:8]), "u1")
    region_id = np.asarray(Image.open(long_path(OUT_ATLAS / "iknoxia_regions.png")).convert("L"))
    write_grid(OUT_TERRAIN / "iknoxia_region_ids.bin", region_id.astype(np.uint8), "u1")
    # Region grass colour (rgb, sRGB) and flower density (a), soft at borders: the near ground's palette.
    default = styles["regions"][styles.get("default_region", "greenhaven")]
    tint = np.zeros((H, W, 4), np.float32)
    tint[...] = list(_hex(default["grass"])) + [float(default.get("flower_density", 1.0)) / 2.0]
    for r in data["regions"]:
        st = styles["regions"].get(r["id"])
        if not st:
            continue
        m = polygon_mask((H, W), r["polygon"])
        tint[m] = list(_hex(st["grass"])) + [float(st.get("flower_density", 1.0)) / 2.0]
    sigma = float(styles.get("tint_blur_px", 5.0))
    for c in range(4):
        tint[..., c] = blur(tint[..., c], sigma)
    write_grid(OUT_TERRAIN / "iknoxia_tint.bin", u8(np.clip(tint, 0, 1)), "u1")


def _hex(h: str) -> tuple[float, float, float]:
    return tuple(int(h[i:i + 2], 16) / 255.0 for i in (1, 3, 5))


def hillshade(height: np.ndarray, px_miles: float, vert: float) -> np.ndarray:
    gy, gx = np.gradient(height * vert, px_miles)
    n = np.stack([-gx, -gy, np.ones_like(gx)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    light = np.array([-0.6, -0.5, 0.62], np.float32)
    light /= np.linalg.norm(light)
    return np.clip(n @ light, 0, 1)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("step", choices=["overlay", "clean", "upscale", "terrain", "detail", "all"])
    ap.add_argument("--esrgan", default="", help="folder holding realesrgan-ncnn-vulkan.exe and models/")
    ap.add_argument("--gpu", type=int, default=0)
    ap.add_argument("--terrain-scale", type=int, default=2, help="height field resolution, x the reference")
    ap.add_argument("--height-miles", type=float, default=30.0, help="height of 1.0 in miles (exaggerated)")
    args = ap.parse_args()
    data = load_data()
    steps = {"overlay": [cmd_overlay], "clean": [cmd_clean], "upscale": [cmd_upscale], "terrain": [cmd_terrain],
             "detail": [cmd_detail], "all": [cmd_overlay, cmd_clean, cmd_terrain, cmd_detail, cmd_upscale]}[args.step]
    for fn in steps:
        print(fn.__name__.replace("cmd_", "") + ":")
        fn(data, args)


if __name__ == "__main__":
    main()
