"""Fingerprint what Godot's `--import` pass depends on in a project folder, so tools/dev/mirror_test.sh can
skip that pass (a full hidden-editor start, 20-80 s) when nothing it would do has changed.

    python -I tools/dev/import_fingerprint.py <project folder> [<cache file>] [--prune] [--watch-log=<file>]
                                                                                        prints one hex digest

--prune first deletes `.import` / `.uid` files whose asset or script is gone. Only for a private copy:
mirror_test.sh keeps the sidecars Godot made inside the copy (the shared folder lacks many), so a deleted
asset's would otherwise linger there.

The pass imports assets and refreshes the editor's tables of script classes and UIDs. Its inputs are:
- every importable asset and every `.import` file: its path, size and modified time;
- scripts with a `class_name`: path plus the `class_name` / `extends` / `@icon` / `@tool` / `@abstract`
  lines (the global class table);
- every `.uid` file, and `.tscn` / `.tres` files whose header carries a UID: path plus that header;
- project.godot and override.cfg (import defaults, autoloads, shader globals).
Everything else is read straight from disk at run time, so adding, editing or deleting it never needs an
import: a script without a class_name, a script's or scene's body, JSON, shaders, docs.
Leaves out .godot/ and .git/ (the cache itself and history).

--watch-log adds the whole text of every script that the given log of the last import pass names (the pass
names a script when it fails to parse). Such a script's class may be missing from the class table, so any edit
to it, its body too, must bring the pass back; a project that always has some script mid-edit still skips.

With a cache file, a file is only read again when its size or modified time changed, so an unchanged
project costs one directory walk (the walk already returns sizes and times on Windows).
"""
import hashlib
import json
import os
import re
import sys

IMPORTABLE = {
    # images
    "png", "jpg", "jpeg", "webp", "svg", "tga", "bmp", "exr", "hdr", "dds", "ktx", "ktx2",
    # models and scenes from other tools
    "glb", "gltf", "fbx", "obj", "blend", "dae",
    # audio
    "wav", "ogg", "mp3",
    # fonts
    "ttf", "otf", "woff", "woff2", "fnt", "font",
    # data the editor imports
    "csv", "bin",
}
CLASS_LINE = tuple(p.encode() for p in ("class_name", "extends", "@icon", "@tool", "@abstract"))
WHOLE_FILE = {"project.godot", "override.cfg"}
SKIP_DIRS = {".godot", ".git"}
LOG_SCRIPT = re.compile(rb"res://([^\s:()\"']+\.gd)")
CACHE_VERSION = 2


def _relevant(path: str, rel: str, ext: str) -> str:
    """The part of a file the import pass reads, as a digest; "" when the pass ignores the file."""
    if rel in WHOLE_FILE or ext == "uid":
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()
    if ext == "gd":
        h = hashlib.sha256()
        named = False
        with open(path, "rb") as f:
            for line in f:
                if line.startswith(CLASS_LINE):
                    h.update(line.rstrip() + b"\n")
                    named = named or line.startswith(b"class_name")
        return h.hexdigest() if named else ""
    if ext in ("tscn", "tres"):
        with open(path, "rb") as f:
            header = f.readline().rstrip()
        return hashlib.sha256(header).hexdigest() if b'uid="' in header else ""
    return ""


def _walk(root: str, rel: str = ""):
    with os.scandir(os.path.join(root, rel) if rel else root) as it:
        entries = sorted(it, key=lambda e: e.name)
    for e in entries:
        r = f"{rel}/{e.name}" if rel else e.name
        if e.is_dir(follow_symlinks=False):
            if e.name not in SKIP_DIRS:
                yield from _walk(root, r)
        elif e.is_file(follow_symlinks=False):
            yield e, r


def prune_orphans(root: str) -> int:
    """Deletes `x.import` / `x.uid` files whose `x` no longer exists; returns how many."""
    gone = 0
    for entry, _rel in list(_walk(root)):
        name = entry.name
        if name.endswith((".import", ".uid")):
            base = entry.path.rsplit(".", 1)[0]
            if not os.path.exists(base):
                os.remove(entry.path)
                gone += 1
    return gone


def watched(log_path: str) -> list:
    """The scripts (project-relative) that a log of the import pass names, sorted; [] when there's no log."""
    try:
        with open(log_path, "rb") as f:
            text = f.read()
    except OSError:
        return []
    return sorted({m.group(1).decode("utf-8", "replace") for m in LOG_SCRIPT.finditer(text)})


def fingerprint(root: str, cache_path: str = "", watch_log: str = "") -> str:
    old: dict = {}
    if cache_path:
        try:
            with open(cache_path, encoding="utf-8") as f:
                data = json.load(f)
            if data.get("version") == CACHE_VERSION:
                old = data.get("files", {})
        except (OSError, ValueError):
            old = {}
    new: dict = {}
    h = hashlib.sha256()
    for entry, rel in _walk(root):
        st = entry.stat(follow_symlinks=False)
        name = entry.name
        ext = name.rsplit(".", 1)[-1].lower() if "." in name else ""
        size, mtime = st.st_size, st.st_mtime_ns
        if ext in IMPORTABLE or ext == "import":
            h.update(b"\0F" + rel.encode("utf-8") + b"%d:%d" % (size, mtime))
            continue
        if not (rel in WHOLE_FILE or ext in ("uid", "gd", "tscn", "tres")):
            continue
        was = old.get(rel)
        if was and was[0] == size and was[1] == mtime:
            digest = was[2]
        else:
            digest = _relevant(entry.path, rel, ext)
        new[rel] = [size, mtime, digest]
        if digest:
            h.update(b"\0F" + rel.encode("utf-8") + digest.encode())
    for rel in watched(watch_log) if watch_log else []:
        try:
            with open(os.path.join(root, rel), "rb") as f:
                body = hashlib.sha256(f.read()).hexdigest()
        except OSError:
            body = "gone"
        h.update(b"\0W" + rel.encode("utf-8") + body.encode())
    if cache_path:
        tmp = cache_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"version": CACHE_VERSION, "files": new}, f, separators=(",", ":"))
        os.replace(tmp, cache_path)
    return h.hexdigest()


if __name__ == "__main__":
    flags = [a for a in sys.argv[1:] if a.startswith("--")]
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    log = next((a.split("=", 1)[1] for a in flags if a.startswith("--watch-log=")), "")
    if len(args) not in (1, 2) or not os.path.isdir(args[0]) or any(a not in ("--prune",) and not a.startswith("--watch-log=") for a in flags):
        sys.exit("usage: python -I tools/dev/import_fingerprint.py <project folder> [<cache file>] [--prune] [--watch-log=<file>]")
    if "--prune" in flags:
        prune_orphans(args[0])
    print(fingerprint(args[0], args[1] if len(args) == 2 else "", log))
