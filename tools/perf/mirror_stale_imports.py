"""Stale import files in a private mirror (stream perf): files in <mirror>/.godot/imported that no .import file
in the mirror names any more. Godot keeps the old file when a texture's import changes (Lossless .ctex next to the
new .s3tc.ctex / .bptc.ctex), so mirrors grow by gigabytes after an import-policy change.

    python -I tools/perf/mirror_stale_imports.py <your mirror folder> [--delete]

Without --delete it only lists. Run it on YOUR OWN mirror only, and never while Godot runs in that mirror.
"""
import os
import re
import sys

PREFIX = "\\\\?\\"


def lp(p):
    p = os.path.abspath(p)
    return PREFIX + p if os.name == "nt" and not p.startswith(PREFIX) else p


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        print(__doc__)
        return 2
    root = os.path.abspath(args[0])
    delete = "--delete" in sys.argv
    imp = os.path.join(root, ".godot", "imported")
    if not os.path.isdir(lp(imp)) or not os.path.isfile(lp(os.path.join(root, "project.godot"))):
        print("not a Godot project with an import cache: " + root)
        return 2
    wanted = set()
    for dp, dn, fn in os.walk(lp(root)):
        dn[:] = [d for d in dn if d not in (".godot", ".git")]
        for f in fn:
            if f.endswith(".import"):
                try:
                    t = open(os.path.join(dp, f), encoding="utf-8", errors="replace").read()
                except OSError:
                    continue
                wanted.update(re.findall(r'"res://\.godot/imported/([^"]+)"', t))
    stale = []
    for f in os.listdir(lp(imp)):
        if f.endswith(".md5") or f in wanted:
            continue
        stale.append((os.path.getsize(lp(os.path.join(imp, f))), f))
    total = sum(s for s, _ in stale)
    print("referenced %d, stale %d files, %.1f GB" % (len(wanted), len(stale), total / 1073741824.0))
    for s, f in sorted(stale, reverse=True)[:5]:
        print("  %.1f MB  %s" % (s / 1048576.0, f))
    if delete:
        for _, f in stale:
            os.remove(lp(os.path.join(imp, f)))
        print("deleted %d files" % len(stale))
    return 0


if __name__ == "__main__":
    sys.exit(main())
