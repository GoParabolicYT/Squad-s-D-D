"""Fingerprint what Godot's `--import` pass depends on in a project folder, so tools/dev/mirror_test.sh can
skip that pass (a full hidden-editor start, 20-80 s) when nothing it would do has changed.

    python -I tools/dev/import_fingerprint.py <project folder> [<cache file>] [--prune]     prints one hex digest

--prune first deletes `.import` / `.uid` files whose asset or script is gone. Only for a private copy:
mirror_test.sh keeps the sidecars Godot made inside the copy (the shared folder lacks many), so a deleted
asset's would otherwise linger there.

The pass imports assets and refreshes the editor's tables of script classes and UIDs. Its inputs are:
- the list of files (adding, removing or renaming any file can change a table or need an import);
- every importable asset and every `.import` file (size and modified time);
- the `class_name` / `extends` / `@icon` / `@tool` / `@abstract` lines of scripts (the global class table);
- every `.uid` file, and the header line of `.tscn` / `.tres` files (where a scene keeps its UID);
- project.godot and override.cfg (import defaults, autoloads, shader globals).
Everything else (a script's body, a scene's nodes, JSON, shaders) is read straight from disk at run time,
so editing it never needs an import. Leaves out .godot/ and .git/ (the cache itself and history).

With a cache file, a file is only read again when its size or modified time changed, so an unchanged
project costs one directory walk (the walk already returns sizes and times on Windows).
"""
import hashlib
import json
import os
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
CACHE_VERSION = 1


def _relevant(path: str, rel: str, ext: str) -> str:
    """The part of a file the import pass reads, as a digest ("" when only its size and time matter)."""
    if rel in WHOLE_FILE or ext == "uid":
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()
    if ext == "gd":
        h = hashlib.sha256()
        with open(path, "rb") as f:
            for line in f:
                if line.startswith(CLASS_LINE):
                    h.update(line.rstrip() + b"\n")
        return h.hexdigest()
    if ext in ("tscn", "tres"):
        with open(path, "rb") as f:
            return hashlib.sha256(f.readline().rstrip()).hexdigest()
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


def fingerprint(root: str, cache_path: str = "") -> str:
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
        h.update(b"\0F" + rel.encode("utf-8"))
        if ext in IMPORTABLE or ext == "import":
            h.update(b"%d:%d" % (size, mtime))
            continue
        if not (rel in WHOLE_FILE or ext in ("uid", "gd", "tscn", "tres")):
            continue
        was = old.get(rel)
        if was and was[0] == size and was[1] == mtime:
            digest = was[2]
        else:
            digest = _relevant(entry.path, rel, ext)
        new[rel] = [size, mtime, digest]
        h.update(digest.encode())
    if cache_path:
        tmp = cache_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"version": CACHE_VERSION, "files": new}, f, separators=(",", ":"))
        os.replace(tmp, cache_path)
    return h.hexdigest()


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "--prune"]
    if len(args) not in (1, 2) or not os.path.isdir(args[0]):
        sys.exit("usage: python -I tools/dev/import_fingerprint.py <project folder> [<cache file>] [--prune]")
    if "--prune" in sys.argv[1:]:
        prune_orphans(args[0])
    print(fingerprint(args[0], args[1] if len(args) == 2 else ""))
