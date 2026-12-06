#!/usr/bin/env python3
"""Phase-gate checks that need no Godot: JSON validity, repo hygiene, path length, LFS budget.

Called by tools/qa/phase_gate.sh. Reads the file list git would commit (git ls-files -co --exclude-standard),
never opens anything under campaign/ and never prints file contents, only paths and rule names.
Usage: python phase_gate_checks.py <repo root> <out.json>
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(sys.argv[1])
OUT = sys.argv[2]
MB = 1024 * 1024
LFS_QUOTA_MB = 1024
BIG_FILE_MB = 20
MAX_REL_PATH = 200  # Windows MAX_PATH is 260 including the folder the repo is cloned into


def git(*args, data=None):
    r = subprocess.run(["git", "-C", ROOT, *args], input=data, capture_output=True)
    return r.stdout


def long(p):
    """Windows long-path form so deep fixture folders can still be read."""
    p = os.path.abspath(p)
    return "\\\\?\\" + p if os.name == "nt" else p


files = [f for f in git("ls-files", "-z", "-co", "--exclude-standard").decode("utf-8", "replace").split("\0") if f]
files = sorted(set(files))
results = []


def add(cid, title, status, details):
    results.append({"id": cid, "title": title, "status": status, "details": details[:25], "more": max(0, len(details) - 25)})


def exists(f):
    return os.path.isfile(long(os.path.join(ROOT, f)))


def size(f):
    try:
        return os.path.getsize(long(os.path.join(ROOT, f)))
    except OSError:
        return 0


# --- c) JSON parse validation -------------------------------------------------------------------------------------
bad = []
checked = 0
for f in files:
    if not f.lower().endswith(".json") or f.startswith((".godot/", "campaign/")) or not exists(f):
        continue
    checked += 1
    try:
        with open(long(os.path.join(ROOT, f)), encoding="utf-8-sig") as fh:
            json.load(fh)
    except Exception as e:  # noqa: BLE001 - report any reason
        bad.append(f"{f}: {str(e)[:100]}")
add("json", f"JSON parses ({checked} files)", "FAIL" if bad else "PASS", bad)

# --- d) repo hygiene -----------------------------------------------------------------------------------------------
user = (os.environ.get("USERNAME") or os.environ.get("USER") or "").strip()
email_ok = git("config", "user.email").decode().strip().lower()
# Users/Public and Users/Default are shared Windows folders, used as harmless sample paths in tests.
path_re = re.compile(r"[A-Za-z]:[\x5c/]+(Users|Documents and Settings)[\x5c/](?!(Public|Default)([\x5c/]|$))|(?<![A-Za-z0-9_.:])/Users/(?!(Public|Default)/)[A-Za-z0-9._-]+/")
name_re = re.compile(r"\b" + re.escape(user) + r"\b", re.I) if len(user) >= 4 else None
email_re = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
not_tld = {"png", "jpg", "jpeg", "gif", "webp", "svg", "glb", "tres", "tscn", "gd", "json", "md", "import", "uid", "ogg", "wav", "exr", "hdr"}
TEXT_EXT = {".gd", ".tscn", ".tres", ".json", ".md", ".txt", ".py", ".ps1", ".sh", ".cfg", ".godot", ".gdshader", ".import",
            ".uid", ".yml", ".yaml", ".toml", ".ini", ".csv", ".gitignore", ".gitattributes", ""}
# The one place a real name is allowed: the credit lines the project owner asked for, listed under "made_by" in the
# credits screen's data. Only those exact strings are skipped; the name anywhere else in that file, or in any other
# file (this one included), still fails. The names are read from the data so they never appear in this checker.
NAME_ALLOW = {}
try:
    with open(long(os.path.join(ROOT, "ui/theme/credits.json")), encoding="utf-8-sig") as _fh:
        _lines = json.load(_fh).get("made_by", [])
    NAME_ALLOW["ui/theme/credits.json"] = tuple(s for s in _lines if isinstance(s, str))
except (OSError, ValueError, AttributeError):
    pass
hits_path, hits_email, hits_name = [], [], []
hits_cpu2d = []   # Godot 4.7.2: CPUParticles2D stops drawing ("uniform_set is null" every frame) once any viewport uses FSR 2 or TAA; use GPUParticles2D
for f in files:
    if f.startswith(("campaign/", ".godot/")) or not exists(f):
        continue
    ext = os.path.splitext(f)[1].lower()
    if ext not in TEXT_EXT or size(f) > 5 * MB:
        continue
    try:
        with open(long(os.path.join(ROOT, f)), "rb") as fh:
            raw = fh.read()
    except OSError:
        continue
    if b"\0" in raw[:8192]:
        continue
    text = raw.decode("utf-8", "replace")
    if f.startswith(("ui/", "game/", "core/")) and ext in (".gd", ".tscn", ".tres") and "CPUParticles2D" in text:
        for ln in text.splitlines():
            code = ln.split("#", 1)[0] if ext == ".gd" else ln   # a comment that explains the rule does not count
            if "CPUParticles2D" in code:
                hits_cpu2d.append(f)
                break
    if path_re.search(text):
        hits_path.append(f)
    scan = text
    for allowed in NAME_ALLOW.get(f, ()):
        scan = scan.replace(allowed, "")
    if name_re and name_re.search(scan):
        hits_name.append(f)
    for m in email_re.finditer(text):
        e = m.group(0).lower()
        tld = e.rsplit(".", 1)[-1]
        if tld in not_tld or e == email_ok or e.endswith("@users.noreply.github.com") or e.split("@")[0] == "noreply" \
                or e.endswith(("@example.com", "@example.org")):
            continue
        hits_email.append(f)
        break

fbx = [f for f in files if f.lower().endswith(".fbx")]
campaign = [f for f in files if f.startswith("campaign/")]
ignored = subprocess.run(["git", "-C", ROOT, "check-ignore", "-q", "campaign/x"]).returncode == 0

big = [f for f in files if exists(f) and size(f) > BIG_FILE_MB * MB]
attr = {}
if big:
    out = git("check-attr", "-z", "filter", "--stdin", data="\0".join(big).encode()).decode("utf-8", "replace").split("\0")
    for i in range(0, len(out) - 2, 3):
        attr[out[i]] = out[i + 2]
big_bad = [f"{f} ({size(f) / MB:.1f} MB)" for f in big if attr.get(f) != "lfs"]

add("hyg_paths", "No personal paths (drive\\Users\\..., /Users/...)", "FAIL" if hits_path else "PASS", hits_path)
add("hyg_name", "No Windows user name in files" + ("" if name_re else " (skipped: no user name found)"),
    "FAIL" if hits_name else "PASS", hits_name)
add("hyg_email", "No emails except the noreply identity", "FAIL" if hits_email else "PASS", hits_email)
add("hyg_cpu2d", "No CPUParticles2D in ui/, game/, core/ (it stops drawing under FSR 2 or TAA in Godot 4.7.2; use GPUParticles2D)", "FAIL" if hits_cpu2d else "PASS", hits_cpu2d)
add("hyg_fbx", "No .fbx in anything git would commit", "FAIL" if fbx else "PASS", fbx)
add("hyg_big", f"No file over {BIG_FILE_MB} MB outside LFS", "FAIL" if big_bad else "PASS", big_bad)
add("hyg_campaign", "campaign/ is git-ignored and nothing from it would be committed",
    "FAIL" if (campaign or not ignored) else "PASS",
    ([f"{len(campaign)} campaign file(s) would be committed (names withheld)"] if campaign else [])
    + ([] if ignored else ["campaign/ is not matched by .gitignore"]))

# --- d2) path length ---------------------------------------------------------------------------------------------
longp = [f"{len(f)} chars: {f[:90]}..." for f in files if len(f) > MAX_REL_PATH]
add("paths", f"Paths short enough for Windows clones (<= {MAX_REL_PATH} chars)", "FAIL" if longp else "PASS", longp)

# --- e) LFS size vs quota ------------------------------------------------------------------------------------------
def to_mb(txt):
    m = re.search(r"([\d.]+)\s*(B|KB|MB|GB)\b", txt)
    if not m:
        return 0.0
    return float(m.group(1)) * {"B": 1 / MB, "KB": 1 / 1024, "MB": 1, "GB": 1024}[m.group(2)]


hist = {}
for line in git("lfs", "ls-files", "--all", "-l", "-s").decode("utf-8", "replace").splitlines():
    m = re.match(r"([0-9a-f]{40,64})\s+[-*]\s+.*\(([^)]+)\)\s*$", line)
    if m:
        hist[m.group(1)] = to_mb(m.group(2))
hist_mb = sum(hist.values())
lfs_pat = re.compile(r"\.(glb|gltf|fbx|blend|exr|hdr|ogg|wav)$", re.I)
tracked = set(git("ls-files", "-z").decode("utf-8", "replace").split("\0"))
new_lfs = [f for f in files if lfs_pat.search(f) and f not in tracked and exists(f)]
new_mb = sum(size(f) for f in new_lfs) / MB
total = hist_mb + new_mb
pct = 100 * total / LFS_QUOTA_MB
status = "PASS" if pct < 80 else ("WARN" if pct <= 100 else "FAIL")
add("lfs", f"LFS storage vs {LFS_QUOTA_MB} MB quota", status,
    [f"in history: {hist_mb:.0f} MB ({len(hist)} objects)", f"new, not yet committed: {new_mb:.0f} MB ({len(new_lfs)} files)",
     f"total about {total:.0f} MB = {pct:.0f}% of the free quota (the monthly download bandwidth quota is also 1 GB)"])

with open(OUT, "w", encoding="utf-8") as fh:
    json.dump({"files_considered": len(files), "results": results}, fh, indent=1)
