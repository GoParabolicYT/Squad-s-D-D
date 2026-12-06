"""Texture import policy (stream perf): make every surface texture import VRAM-compressed, per docs/data/asset_quality.json.

A texture with no .import file imports with Godot's defaults: Lossless, with "detect 3D" flipping it to VRAM-compressed
only when the EDITOR sees it used by a 3D material. Textures that code loads at run time (interiors, props) are never seen
there, so they stay Lossless: RGBA8, 4 bytes a pixel, ~85 MB of GPU memory for one 4K map with mipmaps instead of ~11-21 MB.
This script writes or fixes the .import file of every image under the given roots:

  compress/mode=2 (VRAM compressed), mipmaps on, detect_3d off (nothing left to flip);
  world textures   compress/high_quality=false (BC1 albedo/data, BC3 with alpha, BC5 normals), per asset_quality.json;
                   an existing VRAM-compressed file that already chose high_quality=true (BC7, the cabin's close-ups) keeps it;
  hero textures    (assets/characters/, --characters) albedo and packed roughness/metal BC7 (high_quality=true, allowed for
                   player characters), normal maps BC5;
  normal maps      (_nor_gl, _normal, ...) compress/normal_map=1; DirectX-style (_nor_dx) also normal_map_invert_y=true;
  albedo           compress/channel_pack=0 (sRGB friendly); data maps (arm, roughness, ao, disp, metal, rm) channel_pack=1
                   (optimized, linear: single-channel maps may use BC4). Godot picks sRGB or linear when a material samples
                   the texture (source_color), so the import has no sRGB switch of its own.

Never touches the image files. Never changes images the code reads as data (world biome/mask/region maps: role "data" in
tools/qa/asset_quality_rules.json), git-ignored reference/previews folders, or HDR panoramas (reported only).

  python -I tools/perf/hq_import_policy.py <project root> [--apply] [--characters] [--json <out.json>] [--roots assets/hq,world]
      [--only=<folder>,<folder>,...] [--size-limit=2048]

--only limits the run to images inside folders of those names (e.g. Poly Haven set ids). --size-limit writes
process/size_limit=<n> (the longest side is scaled down to n on import) into those images' .import files: use it with
--only for tiling sets that never need their full 4K (docs/qa/handoff/perf.md, building sets).

Without --apply it only reports. Prints one line per change and a summary with the estimated GPU memory before and after
(full mip chain; Lossless counts as RGBA8, the format the GPU receives). The measured numbers are in docs/qa/perf/.
"""
import json
import os
import re
import struct
import sys

IMAGE_EXT = (".png", ".jpg", ".jpeg", ".webp", ".tga", ".bmp")
HDR_EXT = (".hdr", ".exr")
SKIP_DIRS = ("world/reference", "world/previews")
NORMAL_RE = re.compile(r"(_nor_gl|_nor_dx|_nor\b|normal|_nrm|_norm\b|_n\b)", re.I)
DX_RE = re.compile(r"_nor_dx", re.I)
DATA_RE = re.compile(r"(_arm(?=_|$)|_orm(?=_|$)|_rough|roughness|_metal|metallic|_ao(?=_|$)|occlusion|_disp(?=_|$)|height|_spec(?=_|$)|_mask|_rm(?=_|$)|_mr(?=_|$)|_bump)", re.I)
ALBEDO_RE = re.compile(r"(_diff|_col\b|_col_|albedo|basecolor|base_color|diffuse|_color)", re.I)
MIP = 4.0 / 3.0

REFERENCE_PARAMS = [
    ("compress/mode", "2"),
    ("compress/high_quality", "false"),
    ("compress/lossy_quality", "0.7"),
    ("compress/uastc_level", "0"),
    ("compress/rdo_quality_loss", "0.0"),
    ("compress/hdr_compression", "1"),
    ("compress/normal_map", "0"),
    ("compress/channel_pack", "0"),
    ("mipmaps/generate", "true"),
    ("mipmaps/limit", "-1"),
    ("roughness/mode", "0"),
    ("roughness/src_normal", '""'),
    ("process/channel_remap/red", "0"),
    ("process/channel_remap/green", "1"),
    ("process/channel_remap/blue", "2"),
    ("process/channel_remap/alpha", "3"),
    ("process/fix_alpha_border", "true"),
    ("process/premult_alpha", "false"),
    ("process/normal_map_invert_y", "false"),
    ("process/hdr_as_srgb", "false"),
    ("process/hdr_clamp_exposure", "false"),
    ("process/size_limit", "0"),
    ("detect_3d/compress_to", "0"),
]


def lp(path):
    """A path Windows can open past 260 characters (the shared project folder is deep)."""
    p = os.path.abspath(path)
    if os.name == "nt" and not p.startswith("\\\\?\\"):
        return "\\\\?\\" + p
    return p


def image_info(path):
    """(width, height, channels, has_alpha) from the file header, or None."""
    try:
        with open(lp(path), "rb") as f:
            head = f.read(32)
            if head[:8] == b"\x89PNG\r\n\x1a\n":
                w, h = struct.unpack(">II", head[16:24])
                ctype = head[25]
                ch = {0: 1, 2: 3, 3: 3, 4: 2, 6: 4}.get(ctype, 4)
                return w, h, ch, ctype in (4, 6)
            if head[:2] == b"\xff\xd8":
                f.seek(2)
                while True:
                    b = f.read(1)
                    if not b:
                        return None
                    while b != b"\xff":
                        b = f.read(1)
                        if not b:
                            return None
                    while b == b"\xff":
                        b = f.read(1)
                    m = b[0]
                    if m in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                        f.read(3)
                        h, w = struct.unpack(">HH", f.read(4))
                        ch = f.read(1)[0]
                        return w, h, ch, False
                    seg = struct.unpack(">H", f.read(2))[0]
                    f.seek(seg - 2, 1)
            if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
                return None
    except OSError:
        return None
    return None


def role_of(name):
    base = os.path.splitext(name)[0]
    if NORMAL_RE.search(base):
        return "normal"
    if ALBEDO_RE.search(base):
        return "albedo"
    if DATA_RE.search(base):
        return "data"
    return "albedo"


def read_import(path):
    """{'sections': [(name, [lines])], 'params': {key: value}} or None."""
    try:
        with open(lp(path), "r", encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return None
    sections = []
    cur = None
    for line in text.splitlines():
        m = re.match(r"^\[(.+)\]\s*$", line)
        if m:
            cur = (m.group(1), [])
            sections.append(cur)
        elif cur is not None:
            cur[1].append(line)
    params = {}
    for name, lines in sections:
        if name == "params":
            for line in lines:
                if "=" in line:
                    k, v = line.split("=", 1)
                    params[k.strip()] = v.strip()
    return {"sections": sections, "params": params, "text": text}


def gpu_bytes(info, mode, hq, role, chpack):
    """Estimated GPU memory of one texture with its full mip chain."""
    if info is None:
        return 0
    w, h, ch, alpha = info
    px = w * h
    if mode in ("0", "1"):
        bpp = 4.0  # Lossless/Lossy reach the GPU as RGBA8 (RGB8 is not a GPU format); L8/LA8 stay small
        if ch == 1:
            bpp = 1.0
        elif ch == 2:
            bpp = 2.0
    elif mode == "2":
        if hq == "true":
            bpp = 1.0  # BC7
        elif role == "normal":
            bpp = 1.0  # BC5
        elif alpha:
            bpp = 1.0  # BC3
        else:
            bpp = 0.5  # BC1 (or BC4 for single-channel data)
    elif mode == "3":
        bpp = 1.0  # Basis Universal transcodes to BC7/BC3/BC1 at load; count the common case
    else:
        bpp = 4.0
    return px * bpp * MIP


def _limited(info, limit):
    """The image size after the import's process/size_limit (longest side scaled down to it, aspect kept)."""
    try:
        n = int(limit)
    except ValueError:
        n = 0
    if info is None or n <= 0 or max(info[0], info[1]) <= n:
        return info
    k = n / float(max(info[0], info[1]))
    return (max(1, int(info[0] * k)), max(1, int(info[1] * k)), info[2], info[3])


def classify_root(rel):
    """'hero' for player-character textures, 'data' for images the code reads, else 'world'."""
    r = rel.replace("\\", "/")
    if ".glb.preview." in r:
        return "preview"  # 2D thumbnails in menus: Lossless is right for UI
    if r.startswith("assets/characters/"):
        return "hero"
    if r.startswith("world/terrain/") and re.search(r"(biome|mask|height|class)", r, re.I):
        return "data"
    if r.startswith("world/atlas/") and re.search(r"(region|mask)", r, re.I):
        return "data"
    return "world"


def wanted(rel, role, kind, existing):
    """The params this texture must have, given what its .import has now."""
    cur_mode = existing.get("compress/mode")
    if cur_mode == "2" and kind != "hero":
        # already VRAM-compressed: only a normal map that is not flagged as one is worth a re-import
        if role == "normal" and existing.get("compress/normal_map") != "1":
            return {"compress/normal_map": "1"}
        return {}
    want = {"compress/mode": "2", "mipmaps/generate": "true", "detect_3d/compress_to": "0"}
    cur_hq = existing.get("compress/high_quality", "false")
    if kind == "hero":
        want["compress/high_quality"] = "false" if role == "normal" else "true"
    elif cur_mode == "2" and cur_hq == "true" and role != "normal":
        want["compress/high_quality"] = "true"  # a stream already chose BC7 for a close-up: same size as BC3, keep it
    elif cur_mode == "2" and cur_hq == "true" and role == "normal":
        want["compress/high_quality"] = "true"
    else:
        want["compress/high_quality"] = "false"
    if role == "normal":
        want["compress/normal_map"] = "1"
        want["process/normal_map_invert_y"] = "true" if DX_RE.search(rel) else "false"
        want["compress/channel_pack"] = existing.get("compress/channel_pack", "0")
    else:
        want["compress/normal_map"] = "2"
        if kind == "hero":
            want["compress/channel_pack"] = existing.get("compress/channel_pack", "0")
        else:
            want["compress/channel_pack"] = "1" if role == "data" else "0"
    return want


def new_import_text(rel, params):
    lines = ["[remap]", "", 'importer="texture"', 'type="CompressedTexture2D"', "", "[deps]", "",
             'source_file="res://%s"' % rel, "", "[params]", ""]
    for k, v in REFERENCE_PARAMS:
        lines.append("%s=%s" % (k, params.get(k, v)))
    return "\n".join(lines) + "\n"


def patched_text(imp, changes):
    out = []
    for name, lines in imp["sections"]:
        out.append("[%s]" % name)
        if name == "params":
            seen = set()
            body = []
            for line in lines:
                if "=" in line:
                    k = line.split("=", 1)[0].strip()
                    if k in changes:
                        body.append("%s=%s" % (k, changes[k]))
                        seen.add(k)
                        continue
                body.append(line)
            # keys the file did not have yet go before the trailing blank lines
            while body and body[-1].strip() == "":
                body.pop()
            for k, v in changes.items():
                if k not in seen:
                    body.append("%s=%s" % (k, v))
            body.append("")
            out.extend(body)
        else:
            out.extend(lines)
    return "\n".join(out).rstrip("\n") + "\n"


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    root = os.path.abspath(argv[1])
    apply_ = "--apply" in argv
    roots = ["assets/hq", "world"]
    if "--characters" in argv:
        roots.append("assets/characters")
    out_json = None
    for i, a in enumerate(argv):
        if a == "--json" and i + 1 < len(argv):
            out_json = argv[i + 1]
        if a.startswith("--roots="):
            roots = [r.strip() for r in a.split("=", 1)[1].split(",") if r.strip()]
    only = None
    size_limit = 0
    for a in argv:
        if a.startswith("--only="):
            only = set(s.strip() for s in a.split("=", 1)[1].split(",") if s.strip())
        if a.startswith("--size-limit="):
            size_limit = int(a.split("=", 1)[1])
    rows = []
    before_total = 0.0
    after_total = 0.0
    for r in roots:
        top = os.path.join(root, r)
        for dirpath, dirnames, files in os.walk(lp(top)):
            clean = dirpath[4:] if dirpath.startswith("\\\\?\\") else dirpath
            rel_dir = os.path.relpath(clean, root).replace("\\", "/")
            dirnames[:] = [d for d in dirnames if not d.startswith(".") and not d.startswith("_")]  # _check, _tools: review shots, not game textures
            if any(rel_dir == s or rel_dir.startswith(s + "/") for s in SKIP_DIRS):
                dirnames[:] = []
                continue
            for fn in sorted(files):
                low = fn.lower()
                rel = (rel_dir + "/" + fn) if rel_dir != "." else fn
                if low.endswith(HDR_EXT):
                    rows.append({"file": rel, "action": "skip_hdr"})
                    continue
                if not low.endswith(IMAGE_EXT):
                    continue
                if only is not None and not (only & set(rel_dir.split("/"))):
                    continue
                kind = classify_root(rel)
                if kind in ("data", "preview"):
                    rows.append({"file": rel, "action": "skip_" + kind})
                    continue
                src = os.path.join(root, rel)
                imp_path = src + ".import"
                imp = read_import(imp_path)
                existing = imp["params"] if imp else {}
                role = role_of(fn)
                info = image_info(src)
                want = wanted(rel, role, kind, existing)
                if size_limit > 0 and info is not None and max(info[0], info[1]) > size_limit:
                    want["process/size_limit"] = str(size_limit)  # smaller images: nothing to gain from a re-import
                changes = {k: v for k, v in want.items() if existing.get(k) != v}
                b = gpu_bytes(_limited(info, existing.get("process/size_limit", "0")), existing.get("compress/mode", "0"),
                              existing.get("compress/high_quality", "false"), role, existing.get("compress/channel_pack", "0"))
                merged = {**existing, **want}
                a = gpu_bytes(_limited(info, merged.get("process/size_limit", "0")), merged.get("compress/mode", "0"),
                              merged.get("compress/high_quality", "false"), role, merged.get("compress/channel_pack", "0"))
                if not changes:
                    a = b
                before_total += b
                after_total += a
                action = "ok" if not changes else ("write" if imp is None else "fix")
                rows.append({"file": rel, "role": role, "kind": kind, "size": "%dx%d" % (info[0], info[1]) if info else "?",
                             "action": action, "changes": changes, "gpu_mb_before": round(b / 1048576.0, 1),
                             "gpu_mb_after": round(a / 1048576.0, 1)})
                if action != "ok":
                    print("%-5s %-60s %-6s %s  %.1f -> %.1f MB" % (action, rel, role, ",".join("%s=%s" % kv for kv in changes.items()),
                                                                 b / 1048576.0, a / 1048576.0))
                    if apply_:
                        text = new_import_text(rel, {**dict(REFERENCE_PARAMS), **want}) if imp is None else patched_text(imp, changes)
                        with open(lp(imp_path), "w", encoding="utf-8", newline="\n") as f:
                            f.write(text)
    counts = {}
    for row in rows:
        counts[row["action"]] = counts.get(row["action"], 0) + 1
    summary = {"roots": roots, "applied": apply_, "counts": counts, "gpu_mb_before": round(before_total / 1048576.0, 1),
               "gpu_mb_after": round(after_total / 1048576.0, 1),
               "note": "estimates for every texture under the roots if all were resident at once; scenes load a subset"}
    print("SUMMARY " + json.dumps(summary))
    if out_json:
        with open(lp(out_json), "w", encoding="utf-8", newline="\n") as f:
            json.dump({"summary": summary, "rows": rows}, f, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
