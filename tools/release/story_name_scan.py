"""Story-name guard for the public repo: no campaign creature, NPC or hero sheet name in a tracked text file.

    python -I tools/release/story_name_scan.py <live root> <git worktree>

Run on the snapshot before it is committed: it checks what `git add -A` would take (tracked plus
untracked, minus .gitignore). Collects the "name" / "display_name" / "title" values of campaign/bestiary.json, campaign/npcs/*/meta.json and
campaign/characters/**.json (the private campaign), drops plain rules words (anything that also appears in
content/), and looks for the rest in every tracked text file of the worktree. Prints counts and file paths only,
never the names themselves (this output lands in public logs). Exit 0 clean, 1 a name was found, 2 setup problem.
Added 2026-12-06 07:58 after a boss's name reached the public branch through a test and a handoff.
"""
import glob
import json
import os
import re
import subprocess
import sys

TEXT = (".gd", ".md", ".json", ".txt", ".cfg", ".tscn", ".tres", ".py", ".ps1", ".sh", ".gdshader", ".csv", ".yml")
# Words that are public on purpose: the region every player knows, the party's own heroes (the players' sheets),
# and plain words that happen to sit in a campaign name (a dice finish, a terrain kind, a musical mode).
PUBLIC = {"Greenhaven", "Itachi", "Itachi's", "Avander", "Brisky", "Greythorn", "Fahlawn'mi",
          "Obsidian", "Meadow", "Dorian"}


def names_from(root):
    names = set()

    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k in ("name", "display_name", "title") and isinstance(v, str) and 3 <= len(v.strip()) <= 40:
                    names.add(v.strip())
                walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)

    files = [os.path.join(root, "campaign", "bestiary.json")]
    files += glob.glob(os.path.join(root, "campaign", "npcs", "*", "meta.json"))
    files += glob.glob(os.path.join(root, "campaign", "characters", "**", "*.json"), recursive=True)
    for f in files:
        try:
            with open(f, encoding="utf-8") as h:
                walk(json.load(h))
        except (OSError, ValueError):
            pass
    rules = []
    for f in glob.glob(os.path.join(root, "content", "**", "*.json"), recursive=True):
        try:
            with open(f, encoding="utf-8") as h:
                rules.append(h.read().lower())
        except OSError:
            pass
    rules_text = "\n".join(rules)
    # A first name alone is a leak too (the first word of a two-word boss name): each capitalized word of 4+ letters
    # that the rules text never uses counts as a name of its own.
    words = set()
    for n in names:
        for w in re.findall(r"[A-Z][a-z']{3,}", n):
            if not re.search(r"(?<![a-z])" + re.escape(w.lower()) + r"(?![a-z])", rules_text):
                words.add(w)
    return sorted(n for n in names | words
                  if re.search(r"[A-Z]", n) and n.lower() not in rules_text and n not in PUBLIC)


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    root, wt = argv[1], argv[2]
    if not os.path.isdir(os.path.join(root, "campaign")):
        print("story-name scan: no campaign folder here, nothing to check")
        return 0
    names = names_from(root)
    listed = subprocess.run(["git", "-C", wt, "ls-files", "--cached", "--others", "--exclude-standard"], capture_output=True, text=True)
    if listed.returncode != 0:
        print("story-name scan: git ls-files failed")
        return 2
    pats = [re.compile(r"(?<![A-Za-z])" + re.escape(n) + r"(?![A-Za-z])") for n in names]
    hits = []
    for rel in listed.stdout.splitlines():
        if not rel.endswith(TEXT) or rel.startswith("campaign/"):
            continue
        try:
            with open(os.path.join(wt, rel), encoding="utf-8", errors="ignore") as h:
                text = h.read()
        except OSError:
            continue
        found = sum(1 for p in pats if p.search(text))
        if found:
            hits.append((rel, found))
    for rel, found in hits:
        print("story-name scan: %s holds %d campaign name(s)" % (rel, found))
    print("story-name scan: %d names checked, %d file(s) with hits" % (len(names), len(hits)))
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
