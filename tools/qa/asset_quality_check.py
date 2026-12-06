#!/usr/bin/env python3
"""Lantern's asset-quality check: the owner's rule 9 (docs/data/asset_quality.json), measured.

  python -I tools/qa/asset_quality_check.py <project root> [results.json] [--online] [--hash] [--mode=warn] [--selftest]

Three checks, written as rows g1..g3 for tools/qa/phase_gate.sh (same JSON shape as phase_gate_checks.py):
  g1  every texture and hero/dice model against the minimum for its role (close-up 4K, ideally 8K; mid-ground 4K;
      background 2K), missing normal / roughness maps, and a better version of the same model already in the project
      but not used (for example avander_8k.glb next to avander.glb);
  g2  assets/hq/manifest.json: every library asset has an entry with source, id, licence, resolution, files, sha256 and
      where it is used; every folder under assets/hq/ has an entry; CC-BY credits appear in ui/theme/credits.json;
      a library texture set has albedo + normal + roughness (or an ARM pack) + AO;
  g3  (--online) every Poly Haven asset in the manifest against the largest resolution the Poly Haven API offers.
      The API is read only when the manifest lists Poly Haven assets, one GET per asset id (the id is the only thing sent).

Where a role applies is in tools/qa/asset_quality_rules.json. Only headers are read: PNG, JPEG, WebP, EXR, HDR files and
the texture table of GLB models, so it needs no Godot and no Pillow. --mode=warn turns every FAIL into a WARN (use it
only while a rule is new). Exit code 0 unless something FAILED. Never opens campaign/.
"""
import hashlib
import json
import os
import re
import shutil
import struct
import sys
import tempfile
import time
import urllib.error
import urllib.request

BS = chr(92)
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".webp", ".exr", ".hdr"}
SKIP_DIRS = {".godot", ".git", "campaign", "node_modules", "__pycache__"}
CAP = 25
SIDECAR = "asset.json"   # assets/hq/<source>/<id>/asset.json, written by the stream that downloaded the folder
def write_atomic(path, text):
    """Project rule 13: shared files are written atomically. The text goes to a file in the system temp folder (outside the tree, so a
    half-written file never shows up for a reader or for `git add -A`) and is then renamed over the target in one step; retries a few
    times when a reader holds the target open (Windows)."""
    fd, tmp = tempfile.mkstemp(prefix="lantern_qa_", suffix=".part", dir=tempfile.gettempdir())
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        for attempt in range(8):
            try:
                os.replace(tmp, path)
                tmp = ""
                return
            except PermissionError:
                time.sleep(0.25 * (attempt + 1))
            except OSError:   # another drive: copy next to the target under a temporary name, then rename (rare)
                side = path + ".part"
                shutil.copyfile(tmp, side)
                os.replace(side, path)
                return
        raise PermissionError("could not replace " + path)
    finally:
        if tmp and os.path.exists(tmp):
            os.remove(tmp)


MERGE_DROPPED = []       # (source, id) pairs the last merge_manifest() dropped as superseded; hq_manifest_merge.py prints them


def lp(path):
    """Long-path form on Windows (the project lives deep under a profile folder; some files pass 260 characters)."""
    ap = os.path.abspath(path)
    if os.name == "nt" and not ap.startswith(BS * 2):
        return BS * 2 + "?" + BS + ap
    return ap


# ---------------------------------------------------------------------------------------------- header readers

def jpeg_dims(b):
    i, n = 2, len(b)
    while i + 9 < n:
        if b[i] != 0xFF:
            i += 1
            continue
        m = b[i + 1]
        if m == 0xFF:
            i += 1
            continue
        if m in (0xD8, 0x01) or 0xD0 <= m <= 0xD7:
            i += 2
            continue
        if m in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
            h, w = struct.unpack(">HH", b[i + 5:i + 9])
            return (w, h)
        i += 2 + struct.unpack(">H", b[i + 2:i + 4])[0]
    return None


def webp_dims(b):
    fmt = b[12:16]
    if fmt == b"VP8 " and len(b) >= 30:
        return (struct.unpack("<H", b[26:28])[0] & 0x3FFF, struct.unpack("<H", b[28:30])[0] & 0x3FFF)
    if fmt == b"VP8L" and len(b) >= 25:
        bits = struct.unpack("<I", b[21:25])[0]
        return ((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
    if fmt == b"VP8X" and len(b) >= 30:
        return (1 + int.from_bytes(b[24:27], "little"), 1 + int.from_bytes(b[27:30], "little"))
    return None


def exr_dims(b):
    i = 8
    while i < len(b) and b[i] != 0:
        j = b.index(b"\x00", i)
        name = b[i:j].decode("latin1")
        i = j + 1
        j = b.index(b"\x00", i)
        i = j + 1
        size = struct.unpack("<I", b[i:i + 4])[0]
        i += 4
        if name == "dataWindow" and size == 16:
            x0, y0, x1, y1 = struct.unpack("<iiii", b[i:i + 16])
            return (x1 - x0 + 1, y1 - y0 + 1)
        i += size
    return None


def dims_from_bytes(b):
    """(width, height) from the first bytes of an image file, or None."""
    try:
        if b[:8] == b"\x89PNG\r\n\x1a\n" and len(b) >= 24:
            return struct.unpack(">II", b[16:24])
        if b[:2] == b"\xff\xd8":
            return jpeg_dims(b)
        if b[:4] == b"RIFF" and b[8:12] == b"WEBP":
            return webp_dims(b)
        if b[:4] == b"\x76\x2f\x31\x01":
            return exr_dims(b)
        if b[:2] == b"#?":
            m = re.search(rb"-Y (\d+) \+X (\d+)", b[:512])
            if m:
                return (int(m.group(2)), int(m.group(1)))
    except (struct.error, ValueError, IndexError):
        return None
    return None


def image_dims(path):
    with open(lp(path), "rb") as f:
        return dims_from_bytes(f.read(1 << 20))


def read_glb(path):
    """{"images": [dims|None], "materials": [(name, {slot: dims|None|'-'})]} from a GLB's texture tables."""
    with open(lp(path), "rb") as f:
        magic, _ver, _total = struct.unpack("<4sII", f.read(12))
        if magic != b"glTF":
            raise ValueError("not a GLB")
        clen, _ctype = struct.unpack("<II", f.read(8))
        js = json.loads(f.read(clen).decode("utf-8"))
        pos = 20 + clen
        f.seek(pos)
        head = f.read(8)
        bin_off = None
        if len(head) == 8 and struct.unpack("<II", head)[1] == 0x004E4942:
            bin_off = pos + 8
        images = []
        for im in js.get("images", []):
            dims = None
            if "bufferView" in im and bin_off is not None:
                bv = js["bufferViews"][im["bufferView"]]
                f.seek(bin_off + bv.get("byteOffset", 0))
                dims = dims_from_bytes(f.read(min(bv["byteLength"], 1 << 20)))
            images.append(dims)

    def tex(ref):
        if not ref:
            return "-"
        t = js["textures"][ref["index"]]
        src = t.get("source")
        if src is None:
            for ext in t.get("extensions", {}).values():
                if isinstance(ext, dict) and "source" in ext:
                    src = ext["source"]
                    break
        return images[src] if src is not None and src < len(images) else None

    mats = []
    for m in js.get("materials", []):
        if "KHR_materials_unlit" in m.get("extensions", {}):
            continue
        pbr = m.get("pbrMetallicRoughness", {})
        slots = {"base colour": tex(pbr.get("baseColorTexture")), "roughness/metal": tex(pbr.get("metallicRoughnessTexture")),
                 "normal": tex(m.get("normalTexture")), "occlusion": tex(m.get("occlusionTexture"))}
        mats.append((m.get("name", "?"), slots))
    return {"images": images, "materials": mats}


# ---------------------------------------------------------------------------------------------- results

class Check:
    def __init__(self, cid, title):
        self.id, self.title = cid, title
        self.fails, self.warns, self.notes = [], [], []
        self.skipped = None

    def status(self, downgrade):
        if self.skipped:
            return "SKIP"
        if self.fails:
            return "WARN" if downgrade else "FAIL"
        return "WARN" if self.warns else "PASS"

    def as_json(self, downgrade):
        lines = ["FAIL: " + x for x in self.fails] + ["warn: " + x for x in self.warns] + self.notes
        extra = max(0, len(lines) - CAP)
        title = self.title
        if self.skipped:
            title += " (" + self.skipped + ")"
        return {"id": self.id, "status": self.status(downgrade), "title": title, "details": lines[:CAP], "more": extra}


def side(d):
    return max(d) if d else 0


def kname(px):
    return "%dK" % (px // 1024) if px >= 1024 else "%dpx" % px


def rate(rules, role, px, short=None):
    """'over' above the owner's cap for the role, 'fail' below its minimum, 'warn' below the ideal, else 'ok'.
    `px` is the long side (the minimums); `short` is the short side, which the cap is judged on, because Poly Haven's "4k"
    of a non-square scan is 4096 wide and taller (wool_boucle is 4096x5076) and that is still the 4K tier."""
    r = rules["roles"][role]
    if r.get("fail_above") and (short or px) > r["fail_above"]:
        return "over"
    if px < r["fail_below"]:
        return "fail"
    if px < r["warn_below"]:
        return "warn"
    return "ok"


def cap_of(rules, role):
    """The role's cap in pixels, or 0 when it has none."""
    return rules["roles"][role].get("fail_above") or 0


def wants_cap(rules, role):
    """True for a role whose minimum IS its cap (the heroes: exactly 8K), so anything below the cap is a failure."""
    r = rules["roles"][role]
    return bool(r.get("fail_above")) and r["fail_below"] >= r["fail_above"]


def role_name(role):
    return role.replace("_", " ")


# ---------------------------------------------------------------------------------------------- g1: textures and models

def walk_images(root, rules):
    ignore = tuple(rules["ignore_images"])
    base = lp(root)
    for dirpath, dirs, files in os.walk(base):
        rel_dir = os.path.relpath(dirpath, base).replace(BS, "/")
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for name in files:
            if os.path.splitext(name)[1].lower() not in IMAGE_EXT:
                continue
            rel = name if rel_dir == "." else rel_dir + "/" + name
            if rel.startswith(ignore):
                continue
            yield rel


def role_for(rel, table):
    for e in table:
        if rel.startswith(e["prefix"]):
            return e["role"]
    return None


def check_models_and_textures(root, rules, ck):
    seen = 0
    agg = {}
    # Loose image files in the audited folders.
    for rel in walk_images(root, rules):
        role = role_for(rel, rules["image_paths"])
        if not role:
            continue
        if rel.lower().endswith((".exr", ".hdr")):
            role = "hdri"
        d = image_dims(os.path.join(root, rel))
        seen += 1
        if not d:
            ck.notes.append("%s: size not readable" % rel)
            continue
        verdict = rate(rules, role, side(d), min(d))
        if verdict == "over":
            ck.fails.append("%s is %dx%d (%s): above the owner's %s cap for %s. Downscale it (the cap is also the 8 GB GPU budget)" % (
                rel, d[0], d[1], kname(side(d)), kname(cap_of(rules, role)), role_name(role)))
            continue
        # A library asset is a folder (assets/hq/<source>/<id>/...): judge it by its biggest map and report one line per asset.
        key = "/".join(rel.split("/")[:4]) if rel.startswith("assets/hq/") else None
        if key:
            agg.setdefault(key, []).append((side(d), role))
        elif verdict == "fail":
            ck.fails.append("%s is %dx%d (%s): %s needs at least %s" % (rel, d[0], d[1], kname(side(d)), role_name(role),
                kname(rules["roles"][role]["fail_below"])))
        elif verdict == "warn":
            agg.setdefault(os.path.dirname(rel), []).append((side(d), role))
    for key, items in sorted(agg.items()):
        px, role = max(items)[0], items[0][1]
        v = rate(rules, role, px)
        if v == "fail":
            ck.fails.append("%s: biggest map is %s; %s needs at least %s (cap %s)" % (
                key, kname(px), role_name(role), kname(rules["roles"][role]["fail_below"]), kname(cap_of(rules, role))))
        elif v == "warn":
            ck.warns.append("%s: biggest map is %s; %s ideally %s up to the %s cap (check whether the source offers more)" % (
                key, kname(px), role_name(role), kname(rules["roles"][role]["warn_below"]), kname(cap_of(rules, role))))
    # Models: the heroes the roster points at, and the dice and other model folders.
    models = []
    rpath = os.path.join(root, rules["roster"]["file"])
    if os.path.isfile(lp(rpath)):
        with open(lp(rpath), encoding="utf-8") as f:
            roster = json.load(f)
        chars = roster.get("characters", {})
        entries = chars.values() if isinstance(chars, dict) else chars
        for c in entries:
            if isinstance(c, dict) and c.get("model_file"):
                models.append((c["model_file"], rules["roster"]["role"], True))
    base = lp(root)
    for mp in rules["model_paths"]:
        folder = os.path.join(base, mp["prefix"])
        for dirpath, _dirs, files in os.walk(folder):
            for name in files:
                if name.lower().endswith(".glb"):
                    models.append((os.path.relpath(os.path.join(dirpath, name), base).replace(BS, "/"), mp["role"], False))
    best_by_model = {}
    for rel, role, is_hero in models:
        full = os.path.join(root, rel)
        if not os.path.isfile(lp(full)):
            ck.fails.append("%s: the model file is missing" % rel)
            continue
        seen += 1
        try:
            info = read_glb(full)
        except (ValueError, OSError, struct.error, KeyError) as e:
            ck.notes.append("%s: could not read the texture table (%s)" % (rel, e))
            continue
        parts, over_parts, missing = [], [], []
        biggest = 0
        cap = cap_of(rules, role)
        for mname, slots in info["materials"]:
            if slots["base colour"] in ("-", None):
                continue  # a flat-colour or untextured material
            for slot, d in slots.items():
                if d in ("-",):
                    if slot in ("normal", "roughness/metal"):
                        missing.append("%s: no %s map" % (mname, slot))
                    continue
                if not d:
                    continue
                biggest = max(biggest, side(d))
                if rate(rules, role, side(d), min(d)) == "over":
                    over_parts.append("%s %s" % (slot, kname(side(d))))
                parts.append("%s %s" % (slot, kname(side(d))))
        best_by_model[rel] = biggest
        shown = ", ".join(sorted(set(parts))[:4])
        if over_parts:
            # Above the owner's cap: that is a failure on its own, whatever else is true of the model.
            ck.fails.append("%s: textures %s are above the owner's %s cap for %s. Downscale them (the cap is also the 8 GB GPU budget)." % (
                rel, ", ".join(sorted(set(over_parts))[:4]), kname(cap), role_name(role)))
        else:
            # A model is judged by its biggest map: a small accessory texture does not fail a model whose body is at the cap.
            v = rate(rules, role, biggest) if biggest else "ok"
            alt = better_alternative(root, rel, rules, biggest, role, ck.notes)
            if v != "ok":
                line = "%s: biggest texture %s (%s needs at least %s%s, cap %s)" % (rel, kname(biggest), role_name(role),
                    kname(rules["roles"][role]["fail_below"]), "" if v == "fail" else ", ideally " + kname(rules["roles"][role]["warn_below"]), kname(cap))
                # Below the cap while something bigger is obtainable fails; a model the owner supplied with no alternative warns.
                if alt:
                    ck.fails.append("%s. A bigger NATIVE copy up to the cap is already in the project but unused: %s (%s). Point the roster at it." % (line, alt[0], kname(alt[1])))
                elif wants_cap(rules, role):
                    # Owner decision 2026-12-06 (docs/data/asset_quality.json "upscales"): the heroes are native 4K until native 8K
                    # exports exist. An upscale is not "better obtainable", so this is information, never a failure.
                    ups = upscale_siblings(root, rel, rules)
                    ck.notes.append("INFO %s: native %s textures, the cap is %s. %sNo native %s file in the project (an upscale does not count: no source detail, 4x the memory, git-ignored). The table minis stay on this file; close-up views may use an _8k copy where one exists on the machine. Open question for the owner: are there native %s exports?" % (
                        rel, kname(biggest), kname(cap), ("An upscale sits beside it (%s). " % ups[0].rsplit("/", 1)[-1]) if ups else "", kname(cap), kname(cap)))
                else:
                    ck.warns.append(line + (". No better version in the project: ask the owner for a higher-resolution export." if v == "fail" else ""))
            elif alt:
                ck.fails.append("%s: textures %s, but %s (%s) is already in the project and unused. Use the better one." % (rel, kname(biggest), alt[0], kname(alt[1])))
        for line in sorted(set(missing))[:6]:
            ck.warns.append("%s: %s (full PBR set expected; generated models often bake AO into base colour, that part is fine)" % (rel, line))
    return seen


def upscale_siblings(root, rel, rules):
    """The _8k style copies beside a model that tools/upscale_textures.py made (empty when that tool is not in the project)."""
    if not os.path.isfile(lp(os.path.join(root, rules.get("upscale_tool", "-")))):
        return []
    stem, ext = os.path.splitext(rel)
    return [stem + s + ext for s in rules.get("upscaled_suffixes", []) if os.path.isfile(lp(os.path.join(root, stem + s + ext)))]


def better_alternative(root, rel, rules, current, role, notes=None):
    """A sibling model with bigger textures that the project already holds, as (path, px), or None. A candidate above the
    role's cap is no alternative (it would break the owner's cap), and neither is an upscale: owner decision 2026-12-06
    (docs/data/asset_quality.json "upscales"), an upscale adds no source detail, costs 4x the memory and is git-ignored, so
    only a NATIVE higher-resolution file counts as "a better version obtainable"."""
    stem, ext = os.path.splitext(rel)
    best = None
    cap = cap_of(rules, role)
    skip = set(upscale_siblings(root, rel, rules))
    for suf in rules["alternative_suffixes"]:
        cand = stem + suf + ext
        full = os.path.join(root, cand)
        if not os.path.isfile(lp(full)) or cand in skip:
            continue
        try:
            dims = [d for d in read_glb(full)["images"] if d]
            px = max([side(d) for d in dims] or [0])
            short = max([min(d) for d in dims] or [0])
        except (ValueError, OSError, struct.error, KeyError):
            continue
        if cap and short > cap:
            if notes is not None:
                notes.append("%s has %s textures, above the %s cap for %s, so it is not offered as the better version" % (cand, kname(px), kname(cap), role_name(role)))
            continue
        if px > current and (best is None or px > best[1]):
            best = (cand, px)
    return best


# ---------------------------------------------------------------------------------------------- g2: the hq manifest

def res_k(value):
    """Resolution as a number of K (8k -> 8, 8192 -> 8, '4K' -> 4)."""
    if value is None:
        return None
    s = str(value).strip().lower()
    m = re.fullmatch(r"(\d+)\s*k", s)
    if m:
        return int(m.group(1))
    if s.isdigit():
        return int(s) // 1024 if int(s) >= 1024 else int(s)
    return None


def kinds_of(filename, words):
    stem = os.path.splitext(filename)[0].lower()
    found = set()
    for kind, ws in words.items():
        for w in ws:
            if re.search(r"(^|[_.\-])" + re.escape(w) + r"([_.\-]|$)", stem):
                found.add(kind)
                break
    return found


def disk_resolution(ap, rules):
    """The resolution a library folder was imported at, from its file names (_8k) or, failing that, its biggest image."""
    _newest, images, tok = folder_scan(ap)
    if tok:
        return "%dk" % tok
    px = max([side(d) for d in (image_dims(p) for p in images) if d] or [0])
    return "%dk" % (px // 1024) if px else None


def read_sidecars(root, rules):
    """({(source, id): entry}, problems) from assets/hq/<source>/<id>/asset.json. Each stream that downloads a folder writes its
    own sidecar, so no two helpers ever edit one file; manifest.json is generated from them (tools/qa/hq_manifest_merge.py)."""
    out, problems = {}, []
    folder = os.path.join(root, rules["hq"]["folder"])
    if not os.path.isdir(lp(folder)):
        return out, problems
    for src in sorted(os.listdir(lp(folder))):
        sp = os.path.join(folder, src)
        if not os.path.isdir(lp(sp)):
            continue
        for aid in sorted(os.listdir(lp(sp))):
            sc = os.path.join(sp, aid, SIDECAR)
            if not os.path.isfile(lp(sc)):
                continue
            try:
                with open(lp(sc), encoding="utf-8") as f:
                    entry = json.load(f)
            except (ValueError, OSError) as e:
                problems.append("assets/hq/%s/%s/%s does not parse: %s" % (src, aid, SIDECAR, e))
                continue
            if not isinstance(entry, dict):
                problems.append("assets/hq/%s/%s/%s must be one JSON object" % (src, aid, SIDECAR))
                continue
            if entry.get("source") != src or entry.get("id") != aid:
                problems.append("assets/hq/%s/%s/%s says %s/%s: source and id must match the folder" % (src, aid, SIDECAR, entry.get("source"), entry.get("id")))
            out[(src, aid)] = entry
    return out, problems


def merge_manifest(root, rules):
    """(text, changed, problems): the manifest as it should be. Entries already in manifest.json are KEPT (a clean checkout has
    the committed manifest but not the git-ignored assets/hq/<source>/<id> folders); the sidecars add to them and override
    them; sorted by (source, id) so the file is stable. Returns text None when manifest.json cannot be read."""
    hq = rules["hq"]
    mpath = os.path.join(root, hq["manifest"])
    data = {"about": "One entry per library asset in assets/hq/ (rules: docs/data/asset_quality.json). GENERATED by tools/qa/hq_manifest_merge.py from the per-folder sidecars assets/hq/<source>/<id>/asset.json: do not hand-edit, write the sidecar. Fields: source, id, name, licence, author, resolution, files, sha256, used_in.", "assets": []}
    old = None
    if os.path.isfile(lp(mpath)):
        try:
            with open(lp(mpath), encoding="utf-8") as f:
                old = json.load(f)
        except (ValueError, OSError) as e:
            return None, False, ["%s does not parse: %s" % (hq["manifest"], e)]
        data = dict(old)
    entries = {(a.get("source"), a.get("id")): a for a in data.get("assets", []) if isinstance(a, dict)}
    sidecars, problems = read_sidecars(root, rules)
    entries.update(sidecars)
    # Superseded: a kept entry whose source is not an allowed source, while a sidecar now claims the same id under another
    # source (the asset moved folders or its source was renamed, e.g. "env_props Blender build" -> "envprops", 2026-12-06).
    # Narrow on purpose: a clean checkout has no sidecars, so nothing is dropped there; entries of an allowed source and
    # entries nobody has re-claimed are never touched.
    claimed = {}
    for (s, i) in sidecars:
        claimed.setdefault(i, set()).add(s)
    MERGE_DROPPED[:] = [k for k in entries if k not in sidecars and k[0] not in hq["sources"] and k[1] in claimed and k[0] not in claimed[k[1]]]
    for k in MERGE_DROPPED:
        del entries[k]
    data["assets"] = [entries[k] for k in sorted(entries, key=lambda k: (str(k[0]), str(k[1])))]
    text = json.dumps(data, indent=1, ensure_ascii=False) + "\n"
    return text, old is None or json.loads(text) != old, problems


def sidecar_files_missing(root, rules, src, aid, entry):
    """Files an asset.json lists that are not on disk (paths may be repo-relative or relative to the asset's folder)."""
    base = os.path.join(root, rules["hq"]["folder"], src, aid)
    gone = []
    for f in entry.get("files", []) if isinstance(entry.get("files"), list) else []:
        if not (os.path.isfile(lp(os.path.join(base, str(f)))) or os.path.isfile(lp(os.path.join(root, str(f))))):
            gone.append(str(f))
    return gone


def check_manifest(root, rules, ck, disk_only):
    hq = rules["hq"]
    folder = os.path.join(root, hq["folder"])
    mpath = os.path.join(root, hq["manifest"])
    sidecars, sc_problems = read_sidecars(root, rules)
    ck.fails.extend(sc_problems)
    data = {"assets": []}
    if os.path.isfile(lp(mpath)):
        try:
            with open(lp(mpath), encoding="utf-8") as f:
                data = json.load(f)
        except (ValueError, OSError) as e:
            ck.fails.append("%s does not parse: %s" % (hq["manifest"], e))
            return []
        merged_text, stale, _p = merge_manifest(root, rules)
        if sidecars and stale:
            ck.warns.append("%s is out of date compared with the sidecars: run python -I tools/qa/hq_manifest_merge.py (the gate does it)" % hq["manifest"])
    elif sidecars:
        ck.warns.append("%s is missing: run python -I tools/qa/hq_manifest_merge.py (the gate does it)" % hq["manifest"])
    else:
        ck.fails.append("%s is missing and there are no sidecars (rule: every library asset has an entry with its licence)" % hq["manifest"])
        return []
    manifest_keys = {(a.get("source"), a.get("id")) for a in data.get("assets", []) if isinstance(a, dict)}
    by_key = {(a.get("source"), a.get("id")): a for a in data.get("assets", []) if isinstance(a, dict)}
    by_key.update(sidecars)   # a sidecar wins over a manifest entry for the same asset
    assets = list(by_key.values())
    credits = ""
    cp = os.path.join(root, hq["credits_file"])
    if os.path.isfile(lp(cp)):
        with open(lp(cp), encoding="utf-8") as f:
            credits = f.read().lower()
    for a in assets:
        label = "%s/%s" % (a.get("source", "?"), a.get("id", "?"))
        for field in hq["required_entry_fields"]:
            v = a.get(field)
            if v in (None, "", [], {}):
                ck.fails.append("%s: manifest entry has no %s" % (label, field))
        if (a.get("source"), a.get("id")) in sidecars:
            gone = sidecar_files_missing(root, rules, str(a.get("source")), str(a.get("id")), a)
            if gone:
                fresh = is_fresh(folder_scan(os.path.join(folder, str(a.get("source")), str(a.get("id"))))[0], rules)
                (ck.warns if fresh else ck.fails).append("%s: %s lists %d file(s) that are not on disk (%s%s)" % (
                    label, SIDECAR, len(gone), ", ".join(gone[:3]), ", ..." if len(gone) > 3 else ""))
        if a.get("source") not in hq["sources"]:
            ck.fails.append("%s: source must be one of %s" % (label, ", ".join(hq["sources"])))
        lic = str(a.get("licence", "")).upper()
        if "CC-BY" in lic and "CC-BY-ND" not in lic:
            who = str(a.get("author", "")).lower()
            if not who:
                ck.fails.append("%s: licence %s needs an author" % (label, a.get("licence")))
            elif who not in credits and str(a.get("name", "")).lower() not in credits:
                ck.fails.append("%s: licence %s needs a credit line in %s (author %s)" % (label, a.get("licence"), hq["credits_file"], a.get("author")))
        if "ND" in lic.replace("CC-BY-ND", "ND").split() or "CC-BY-ND" in lic:
            ck.notes.append("%s: NoDerivatives licence, the model must not be edited or retextured" % label)
    # Folders on disk versus manifest entries.
    if os.path.isdir(lp(folder)):
        for src in sorted(os.listdir(lp(folder))):
            sp = os.path.join(folder, src)
            if not os.path.isdir(lp(sp)):
                if src != "manifest.json":
                    ck.fails.append("assets/hq/%s sits outside the assets/hq/<source>/<id>/ layout" % src)
                continue
            for aid in sorted(os.listdir(lp(sp))):
                ap = os.path.join(sp, aid)
                if not os.path.isdir(lp(ap)):
                    ck.fails.append("assets/hq/%s/%s sits outside the assets/hq/<source>/<id>/ layout" % (src, aid))
                    continue
                if not any(files for _p, _d, files in os.walk(lp(ap))):
                    line = "assets/hq/%s/%s is an empty folder" % (src, aid)
                    if is_fresh(folder_scan(ap)[0], rules):
                        ck.warns.append(line + " (created in the last %d minutes: a download in progress?)" % rules["grace_minutes"])
                    else:
                        ck.fails.append(line + ": remove it or finish the download")
                    continue
                if (src, aid) not in sidecars:
                    newest = folder_scan(ap)[0]
                    in_manifest = (src, aid) in manifest_keys
                    line = "assets/hq/%s/%s has no %s sidecar%s" % (src, aid, SIDECAR,
                        " (its entry is only in manifest.json, which is generated from the sidecars: move the entry into the folder's own %s)" % SIDECAR if in_manifest
                        else " and no manifest entry, so no licence is recorded")
                    if is_fresh(newest, rules):
                        ck.warns.append(line + "; arrived in the last %d minutes, write the sidecar soon" % rules["grace_minutes"])
                    else:
                        ck.fails.append(line)
                    if not in_manifest:
                        disk_only.append({"source": src, "id": aid, "resolution": disk_resolution(ap, rules), "from_disk": True})
                check_set(ap, "assets/hq/%s/%s" % (src, aid), rules, ck)
    for a in assets:
        label = "%s/%s" % (a.get("source", "?"), a.get("id", "?"))
        ap = os.path.join(folder, str(a.get("source", "")), str(a.get("id", "")))
        if not os.path.isdir(lp(ap)):
            ck.warns.append("%s: files are not on this machine (assets/hq is git-ignored): fetch them again from the manifest" % label)
    return assets


def folder_scan(adir):
    """(newest file mtime, kinds-independent list of image paths, largest NNk token in any file name) for a library folder."""
    newest, images, tok = 0.0, [], 0
    for dirpath, _dirs, files in os.walk(lp(adir)):
        for name in files:
            newest = max(newest, os.path.getmtime(os.path.join(dirpath, name)))
            m = re.search(r"[_.\-](\d+)k([_.\-]|$)", name.lower())
            if m:
                tok = max(tok, int(m.group(1)))
            if os.path.splitext(name)[1].lower() in IMAGE_EXT:
                images.append(os.path.join(dirpath, name))
    return (newest or os.path.getmtime(lp(adir))), images, tok  # an empty folder counts from its own creation time


def is_fresh(newest, rules):
    return newest and (time.time() - newest) < rules["grace_minutes"] * 60


def check_set(adir, label, rules, ck):
    """A library texture set must carry every map the source gives: albedo, normal, roughness (or ARM) and AO."""
    words = rules["pbr_map_words"]
    kinds = set()
    newest, images, _tok = folder_scan(adir)
    for path in images:
        kinds |= kinds_of(os.path.basename(path), words)
    if "albedo" not in kinds:
        return  # a model or an HDRI, not a texture set
    # Files that arrived in the last few minutes may be an unfinished download: say so instead of failing.
    soon = (ck.warns, " (files arrived in the last %d minutes: still downloading? re-checked next run)" % rules["grace_minutes"]) if is_fresh(newest, rules) else (ck.fails, "")
    if "normal" not in kinds:
        soon[0].append("%s: texture set has no normal map%s" % (label, soon[1]))
    if "roughness" not in kinds and "arm" not in kinds:
        soon[0].append("%s: texture set has no roughness map (or ARM pack)%s" % (label, soon[1]))
    if "ao" not in kinds and "arm" not in kinds:
        ck.warns.append("%s: texture set has no ambient-occlusion map" % label)
    # (Map sizes against the role's minimum and cap are judged once, in g1.)


# ---------------------------------------------------------------------------------------------- g3: Poly Haven

def max_resolution_k(js):
    """The largest NNk key anywhere in a Poly Haven files JSON."""
    best = 0

    def walk(x):
        nonlocal best
        if isinstance(x, dict):
            for k, v in x.items():
                m = re.fullmatch(r"(\d+)k", str(k))
                if m:
                    best = max(best, int(m.group(1)))
                walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(js)
    return best


def polyhaven_files(aid):
    if not re.fullmatch(r"[A-Za-z0-9_]+", aid):
        raise ValueError("odd asset id")
    cache = os.path.join(tempfile.gettempdir(), "lantern_qa", "polyhaven_cache")
    os.makedirs(cache, exist_ok=True)
    cf = os.path.join(cache, aid + ".json")
    if os.path.isfile(cf) and time.time() - os.path.getmtime(cf) < 86400:
        with open(cf, encoding="utf-8") as f:
            return json.load(f)
    req = urllib.request.Request("https://api.polyhaven.com/files/" + aid, headers={"User-Agent": "lantern-qa-asset-check/1.0"})
    with urllib.request.urlopen(req, timeout=20) as r:
        raw = r.read(8 << 20)
    js = json.loads(raw.decode("utf-8"))
    with open(cf, "w", encoding="utf-8") as f:
        json.dump(js, f)
    return js


def check_polyhaven(assets, online, ck, rules):
    """Each Poly Haven asset against min(what the API offers, the cap of its role). The role is the manifest entry's `role`
    (world when absent), so a 4K download of an asset that offers 8K is correct for the world and a 8K one is over the cap."""
    mine = [a for a in assets if a.get("source") == "polyhaven"]
    if not mine:
        ck.notes.append("no Poly Haven assets in the manifest yet, nothing to compare")
        return
    if not online:
        ck.skipped = "not run: pass --online to read the Poly Haven API"
        return
    for a in mine:
        aid = str(a.get("id", ""))
        used = res_k(a.get("resolution"))
        role = a.get("role") if a.get("role") in rules["roles"] else "world"
        cap_k = cap_of(rules, role) // 1024
        try:
            avail = max_resolution_k(polyhaven_files(aid))
        except (urllib.error.URLError, OSError, ValueError) as e:
            ck.warns.append("polyhaven/%s: could not read the API (%s), not compared" % (aid, e))
            continue
        target = min(avail, cap_k) if cap_k else avail
        if used is None and a.get("from_disk"):
            ck.notes.append("polyhaven/%s: could not tell the imported resolution from its files, not compared" % aid)
        elif used is None:
            ck.fails.append("polyhaven/%s: manifest resolution %r is not readable (use 8k, 4096 ...)" % (aid, a.get("resolution")))
        elif cap_k and used > cap_k:
            ck.fails.append("polyhaven/%s: imported at %dK, above the owner's %dK cap for %s. Re-download it at %dK (the cap is also the 8 GB GPU budget)" % (
                aid, used, cap_k, role_name(role), target))
        elif used < target:
            reason = a.get("lower_resolution_reason")
            line = "polyhaven/%s: imported at %dK but %dK is available up to the %dK cap for %s" % (aid, used, target, cap_k, role_name(role))
            if reason:
                ck.warns.append(line + "; recorded reason: " + str(reason))
            else:
                ck.fails.append(line + " and no lower_resolution_reason is recorded in the manifest")
        else:
            ck.notes.append("polyhaven/%s: %dK is the best available up to the %s cap" % (aid, used, "%dK" % cap_k if cap_k else "no"))


# ---------------------------------------------------------------------------------------------- main

def selftest():
    png = b"\x89PNG\r\n\x1a\n" + b"\x00\x00\x00\rIHDR" + struct.pack(">II", 8192, 4096)
    assert dims_from_bytes(png) == (8192, 4096)
    assert res_k("8k") == 8 and res_k(8192) == 8 and res_k("4K") == 4 and res_k("x") is None
    assert max_resolution_k({"Diffuse": {"1k": {}, "8k": {}}, "nor_gl": {"16k": {}}, "blend": [{"2k": 1}]}) == 16
    assert kinds_of("rock_diff_8k.jpg", {"albedo": ["diff"]}) == {"albedo"} and not kinds_of("modifier.jpg", {"albedo": ["diff"]})
    # The owner's caps: heroes exactly 8K, world 2K..4K, NPCs at most 2K.
    rules = {"roles": {
        "player_character": {"fail_below": 8192, "warn_below": 8192, "fail_above": 8192},
        "world": {"fail_below": 2048, "warn_below": 4096, "fail_above": 4096},
        "npc": {"fail_below": 1024, "warn_below": 2048, "fail_above": 2048},
        "hdri": {"fail_below": 4096, "warn_below": 8192},
        "data": {"fail_below": 0, "warn_below": 0}}}
    assert rate(rules, "player_character", 4096) == "fail" and rate(rules, "player_character", 8192) == "ok"
    assert rate(rules, "player_character", 16384) == "over"
    assert [rate(rules, "world", p) for p in (1024, 2048, 4096, 8192)] == ["fail", "warn", "ok", "over"]
    assert [rate(rules, "npc", p) for p in (512, 1024, 2048, 4096)] == ["fail", "warn", "ok", "over"]
    assert rate(rules, "world", 5076, 4096) == "ok" and rate(rules, "world", 8192, 8192) == "over"  # 4096x5076 is the 4K tier
    assert rate(rules, "hdri", 16384) == "ok" and rate(rules, "data", 16384) == "ok"
    assert wants_cap(rules, "player_character") and not wants_cap(rules, "world") and cap_of(rules, "hdri") == 0
    # Poly Haven against min(available, cap), with the API stubbed out: 8K download of an 8K asset is over the 4K world cap,
    # 4K is right, 2K when 4K was available fails, 2K with a recorded reason only warns, an asset that tops out at 2K is fine.
    global polyhaven_files
    real = polyhaven_files
    polyhaven_files = lambda aid: {"Diffuse": {"1k": {}, "2k": {}}} if aid == "tiny" else {"Diffuse": {"1k": {}, "4k": {}, "8k": {}}}
    try:
        ck = Check("g3", "t")
        check_polyhaven([
            {"source": "polyhaven", "id": "over", "resolution": "8k"},
            {"source": "polyhaven", "id": "right", "resolution": "4k"},
            {"source": "polyhaven", "id": "low", "resolution": "2k"},
            {"source": "polyhaven", "id": "lowreason", "resolution": "2k", "lower_resolution_reason": "never seen close"},
            {"source": "polyhaven", "id": "tiny", "resolution": "2k"},
            {"source": "polyhaven", "id": "npc2k", "resolution": "4k", "role": "npc"}], True, ck, rules)
    finally:
        polyhaven_files = real
    failed = " | ".join(ck.fails)
    assert "polyhaven/over" in failed and "polyhaven/low:" in failed and "polyhaven/npc2k" in failed, failed
    assert "polyhaven/right" not in failed and "polyhaven/lowreason" not in failed and "polyhaven/tiny" not in failed, failed
    assert len(ck.fails) == 3 and len(ck.warns) == 1, (ck.fails, ck.warns)
    # Sidecars: a folder needs its asset.json; the merge keeps manifest-only entries and lets a sidecar override.
    import shutil
    tmp = tempfile.mkdtemp(prefix="aq_selftest_")
    try:
        hqd = os.path.join(tmp, "assets", "hq", "polyhaven")
        for aid in ("with_sidecar", "no_sidecar"):
            os.makedirs(os.path.join(hqd, aid))
            open(os.path.join(hqd, aid, aid + "_diff_4k.jpg"), "wb").write(b"x")
        entry = {"source": "polyhaven", "id": "with_sidecar", "name": "W", "licence": "CC0", "resolution": "4k",
                 "files": ["with_sidecar_diff_4k.jpg", "missing_file.jpg"], "sha256": {"a": "b"}, "used_in": ["x"]}
        json.dump(entry, open(os.path.join(hqd, "with_sidecar", SIDECAR), "w"))
        old_entry = dict(entry, id="gone_from_disk", name="Old")
        json.dump({"assets": [old_entry, dict(entry, name="stale name")]}, open(os.path.join(tmp, "assets", "hq", "manifest.json"), "w"))
        rl = {"hq": {"folder": "assets/hq/", "manifest": "assets/hq/manifest.json", "sources": ["polyhaven"], "credits_file": "none.json",
                     "required_entry_fields": ["source", "id", "name", "licence", "resolution", "files", "sha256", "used_in"]},
              "grace_minutes": 0, "pbr_map_words": {}, "roles": {}}
        text, changed, probs = merge_manifest(tmp, rl)
        merged = json.loads(text)
        names = {a["id"]: a["name"] for a in merged["assets"]}
        assert changed and not probs and names == {"gone_from_disk": "Old", "with_sidecar": "W"}, names   # kept + overridden
        ck = Check("g2", "t")
        check_manifest(tmp, rl, ck, [])
        joined = " | ".join(ck.fails)
        assert "no_sidecar has no asset.json sidecar" in joined and "with_sidecar" in joined and "missing_file.jpg" in joined, joined
        assert "with_sidecar has no" not in joined, joined
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("selftest ok")
    return 0


def main(argv):
    if "--selftest" in argv:
        return selftest()
    args = [a for a in argv[1:] if not a.startswith("--")]
    flags = {a for a in argv[1:] if a.startswith("--")}
    if not args:
        print(__doc__)
        return 2
    root = os.path.abspath(args[0])
    out = args[1] if len(args) > 1 else None
    downgrade = "--mode=warn" in flags
    with open(os.path.join(root, "tools", "qa", "asset_quality_rules.json"), encoding="utf-8") as f:
        rules = json.load(f)
    g1 = Check("g1", "Textures and models against the quality minimums")
    n = check_models_and_textures(root, rules, g1)
    g1.title = "Textures and models: %d checked, %d below the minimum, %d under the ideal or incomplete" % (n, len(g1.fails), len(g1.warns))
    g2 = Check("g2", "assets/hq manifest and licences")
    disk_only = []
    assets = check_manifest(root, rules, g2, disk_only)
    g2.title = "assets/hq manifest: %d asset(s) listed, %d on disk without an entry, %d problem(s)" % (len(assets), len(disk_only), len(g2.fails))
    g3 = Check("g3", "Poly Haven resolutions against the API")
    check_polyhaven(assets + disk_only, "--online" in flags, g3, rules)
    results = [g.as_json(downgrade) for g in (g1, g2, g3)]
    for r in results:
        print("%s %s %s" % (r["status"], r["id"], r["title"]))
        for line in r["details"]:
            print("    " + line)
        if r["more"]:
            print("    ...and %d more" % r["more"])
    if out:
        write_atomic(out, json.dumps({"results": results}, indent=1))
    return 1 if any(r["status"] == "FAIL" for r in results) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
