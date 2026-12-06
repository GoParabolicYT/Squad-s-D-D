"""Makes the DM campaign pack: the DM's private files in one .lanterndm file for the DM's own copy of Lantern.

    python -I tools/release/make_dm_pack.py <output folder> [--root <repo folder>] [--dry-run]

The installer everyone gets never contains campaign/ or world/reference/ (tools/release/build.ps1 checks it),
so the DM loads this pack in Lantern instead: Host a game > Campaigns > "Load DM campaign pack..."
(ui/screens/vault/dm_pack_import.gd), which unpacks it into the DM's own Lantern folder.

What goes in (a zip with one top folder, campaign/, plus a manifest):
  <root>/campaign/**          -> campaign/**
  <root>/world/reference/**   -> campaign/world_reference/**   (when that folder exists)
  lantern_dm_pack.json        -> kind, format, date, and each file's size and SHA-256 (checked on import)

The tool copies bytes only. It never prints, logs or opens a file for reading anything but its bytes, and it
never prints a file name or any content: only a file count and sizes. Errors say what kind of problem it was,
never which file. The output folder must be outside the repository, so a pack can't end up in git or in a
build by accident. Standard library only; run it with python -I.
"""

import datetime
import hashlib
import json
import os
import sys
import zipfile

KIND = "lantern.dm_pack"
FORMAT = 1
MANIFEST = "lantern_dm_pack.json"
TOP = "campaign/"
REFERENCE_AS = "world_reference"
EXT = ".lanterndm"
# Keep in step with DmPack.LIMITS (core/release/dm_pack.gd): a pack this tool makes always imports.
MAX_ENTRY_BYTES = 1_000_000_000
MAX_TOTAL_BYTES = 1_900_000_000  # the importer refuses zip64, so the whole pack stays under 2 GB
MAX_ENTRIES = 20_000
MAX_PATH = 240
MAX_DEPTH = 12
STORED = {".png", ".jpg", ".jpeg", ".webp", ".ogg", ".mp3", ".zst", ".zip", ".glb", ".ktx2", ".basis"}
SKIPPED_SUFFIXES = (".tmp",)
FORBIDDEN_CHARS = set('<>:"|?*\\')
RESERVED = {"CON", "PRN", "AUX", "NUL"} | {"COM%d" % i for i in range(1, 10)} | {"LPT%d" % i for i in range(1, 10)}


class PackError(Exception):
    """A problem described in plain words, without any file name."""


def safe_name(rel):
    """Would Lantern's importer accept this path (DmPack.safe_name)?"""
    if not rel or len(rel) > MAX_PATH or rel.startswith("/") or rel.startswith("~"):
        return False
    parts = rel.split("/")
    if len(parts) > MAX_DEPTH:
        return False
    for part in parts:
        if not part or part in (".", "..") or part.endswith(".") or part.endswith(" ") or part.startswith(" "):
            return False
        if any(ord(c) < 32 or ord(c) == 127 or c in FORBIDDEN_CHARS for c in part):
            return False
        if part.split(".")[0].upper() in RESERVED:
            return False
    return True


def collect(root):
    """[(absolute path, name in the pack)] for every regular file, plus how many were skipped."""
    sources = [(os.path.join(root, "campaign"), TOP)]
    reference = os.path.join(root, "world", "reference")
    if os.path.isdir(reference):
        if os.path.lexists(os.path.join(root, "campaign", REFERENCE_AS)):
            raise PackError("campaign/ already has a folder named %s, which the pack uses for world/reference/. Rename it first." % REFERENCE_AS)
        sources.append((reference, TOP + REFERENCE_AS + "/"))
    if not os.path.isdir(sources[0][0]) or os.path.islink(sources[0][0]):
        raise PackError("There's no campaign/ folder in %s, so there's nothing to pack." % root)
    out = []
    skipped = 0
    for base, prefix in sources:
        for here, dirs, files in os.walk(base, followlinks=False):
            dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(here, d))]
            for f in files:
                full = os.path.join(here, f)
                if os.path.islink(full) or not os.path.isfile(full) or f.lower().endswith(SKIPPED_SUFFIXES):
                    skipped += 1
                    continue
                rel = os.path.relpath(full, base).replace(os.sep, "/")
                out.append((full, prefix + rel))
    out.sort(key=lambda item: item[1])
    return out, skipped


def check(entries):
    """Refuses, with counts only, anything the importer would refuse."""
    if not entries:
        raise PackError("campaign/ has no files, so there's nothing to pack.")
    if len(entries) > MAX_ENTRIES:
        raise PackError("campaign/ has %d files; a pack holds at most %d." % (len(entries), MAX_ENTRIES))
    bad = sum(1 for _, rel in entries if not safe_name(rel))
    if bad:
        raise PackError("%d file name(s) can't go in a pack (too long, too deep, or characters Windows doesn't allow). Nothing was written." % bad)
    lower = {}
    for _, rel in entries:
        lower[rel.lower()] = lower.get(rel.lower(), 0) + 1
    clashes = sum(1 for n in lower.values() if n > 1)
    if clashes:
        raise PackError("%d file name(s) differ only in upper/lower case, which Windows can't keep apart. Nothing was written." % clashes)
    sizes = [os.path.getsize(full) for full, _ in entries]
    big = sum(1 for s in sizes if s > MAX_ENTRY_BYTES)
    if big:
        raise PackError("%d file(s) are larger than a pack allows (%s each). Nothing was written." % (big, human(MAX_ENTRY_BYTES)))
    total = sum(sizes)
    if total > MAX_TOTAL_BYTES:
        raise PackError("The files add up to %s; a pack holds at most %s. Nothing was written." % (human(total), human(MAX_TOTAL_BYTES)))
    return total


def sha256(full):
    h = hashlib.sha256()
    with open(full, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def human(n):
    for unit in ("bytes", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return ("%d %s" % (n, unit)) if unit == "bytes" else ("%.1f %s" % (n, unit))
        n /= 1024.0
    return "%d" % n


def inside(child, parent):
    child = os.path.normcase(os.path.realpath(child))
    parent = os.path.normcase(os.path.realpath(parent))
    return child == parent or child.startswith(parent.rstrip(os.sep) + os.sep)


def write_pack(entries, dest, today):
    listing = []
    tmp = dest + ".tmp"
    if os.path.exists(tmp):
        os.remove(tmp)
    try:
        with zipfile.ZipFile(tmp, "w", allowZip64=False) as z:
            for full, rel in entries:
                info = zipfile.ZipInfo(rel, date_time=today.timetuple()[:6])
                info.external_attr = 0o644 << 16
                stored = os.path.splitext(rel)[1].lower() in STORED
                info.compress_type = zipfile.ZIP_STORED if stored else zipfile.ZIP_DEFLATED
                with open(full, "rb") as src, z.open(info, "w") as out:
                    while True:
                        block = src.read(1 << 20)
                        if not block:
                            break
                        out.write(block)
                listing.append({"path": rel, "size": os.path.getsize(full), "sha256": sha256(full)})
            manifest = {"kind": KIND, "format": FORMAT, "created": today.isoformat(timespec="seconds"),
                        "count": len(listing), "bytes": sum(e["size"] for e in listing), "files": listing}
            info = zipfile.ZipInfo(MANIFEST, date_time=today.timetuple()[:6])
            info.external_attr = 0o644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, json.dumps(manifest, indent=1, ensure_ascii=False) + "\n")
        os.replace(tmp, dest)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)
    return len(listing), sum(e["size"] for e in listing)


def verify(dest, entries):
    """Re-reads the finished pack: every source file is in it once, with its size, and every CRC checks out.
    Returns how many files were confirmed; raises PackError (counts only) when anything is off."""
    with zipfile.ZipFile(dest) as z:
        infos = {i.filename: i for i in z.infolist() if not i.filename.endswith("/")}
        if z.testzip() is not None:
            raise PackError("The pack failed its own check (a file's checksum is wrong). It was deleted; try again.")
        manifest = json.loads(z.read(MANIFEST).decode("utf-8"))
    wanted = {rel: os.path.getsize(full) for full, rel in entries}
    missing = sum(1 for rel in wanted if rel not in infos)
    wrong = sum(1 for rel, size in wanted.items() if rel in infos and infos[rel].file_size != size)
    extra = sum(1 for name in infos if name != MANIFEST and name not in wanted)
    listed = {e["path"] for e in manifest.get("files", [])}
    if missing or wrong or extra or listed != set(wanted) or manifest.get("kind") != KIND:
        raise PackError("The pack failed its own check (%d missing, %d wrong size, %d unexpected). It was deleted; try again." % (missing, wrong, extra))
    return len(wanted)


def main(argv):
    args = [a for a in argv if not a.startswith("--")]
    flags = [a for a in argv if a.startswith("--")]
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    for i, a in enumerate(argv):
        if a == "--root" and i + 1 < len(argv):
            root = os.path.abspath(argv[i + 1])
            args = [x for x in args if x != argv[i + 1]]
    dry = "--dry-run" in flags
    if not args and not dry:
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    entries, skipped = collect(root)
    total = check(entries)
    note = (", %d skipped (links or temp files)" % skipped) if skipped else ""
    if dry:
        print("DM pack (dry run): %d files, %s%s. Nothing was written." % (len(entries), human(total), note))
        return 0
    out_dir = os.path.abspath(args[0])
    if inside(out_dir, root):
        raise PackError("Choose an output folder outside the Lantern folder, so the pack can't end up in git or in a build.")
    os.makedirs(out_dir, exist_ok=True)
    today = datetime.datetime.now().replace(microsecond=0)
    dest = os.path.join(out_dir, "Lantern_DM_Pack_%s%s" % (today.date().isoformat(), EXT))
    count, size = write_pack(entries, dest, today)
    try:
        confirmed = verify(dest, entries)
    except BaseException:
        os.remove(dest)
        raise
    packed = os.path.getsize(dest)
    print("DM pack written: %d files, %s (%s packed)%s." % (count, human(size), human(packed), note))
    print("Checked: all %d files of campaign/%s are in the pack, byte for byte." % (confirmed, " and world/reference/" if any(rel.startswith(TOP + REFERENCE_AS + "/") for _, rel in entries) else ""))
    print("Saved as %s" % dest)
    print("Give it only to the DM. In Lantern: Host a game > Campaigns > Load DM campaign pack...")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except PackError as e:
        print("Couldn't make the DM pack: %s" % e)
        sys.exit(1)
    except BaseException as e:  # never echo an OS error: its text can name a campaign file
        if isinstance(e, SystemExit):
            raise
        print("Couldn't make the DM pack (%s). Nothing was written." % type(e).__name__)
        sys.exit(1)
