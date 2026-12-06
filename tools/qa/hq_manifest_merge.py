#!/usr/bin/env python3
"""Builds assets/hq/manifest.json from the per-folder sidecars assets/hq/<source>/<id>/asset.json.

  python -I tools/qa/hq_manifest_merge.py <project root> [--check] [--migrate]

Owner decision 2026-12-06 (docs/data/ownership.json, shared_folders): each stream that downloads a library folder owns that
folder and writes its own asset.json (source, id, name, licence, author, resolution, files, sha256, used_in, and any extra
fields), so no two helpers ever edit one file. The committed manifest.json is GENERATED here, at every gate
(tools/qa/phase_gate.sh) and every hourly run (tools/qa/run_qa.ps1); never hand-edit it.

  * Entries already in manifest.json are KEPT: a clean checkout has the committed manifest but not the git-ignored
    assets/hq/<source>/<id>/ folders, and running this there must not wipe it. A sidecar adds to them and overrides the same asset.
  * Sorted by (source, id); written only when the content changed.
  * --check writes nothing and exits 1 when manifest.json is out of date.
  * --migrate writes an asset.json for every folder that has a manifest entry but no sidecar yet (a ONE-TIME move of
    hand-written entries into their folders; it never overwrites a sidecar and the gate never runs it).

What g2 of tools/qa/asset_quality_check.py then requires of every sidecar is written there (required fields, files on disk,
licence and credit rules). The merge itself lives in asset_quality_check.py (merge_manifest) so there is one implementation.
"""
import importlib.util
import json
import os
import sys


def load_checker():
    # `python -I` does not put this folder on sys.path, so load the sibling by its path.
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location("asset_quality_check", os.path.join(here, "asset_quality_check.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def migrate(aq, root, rules):
    """A sidecar for each folder that has a manifest entry and no asset.json."""
    mpath = os.path.join(root, rules["hq"]["manifest"])
    if not os.path.isfile(aq.lp(mpath)):
        print("no manifest.json, nothing to migrate")
        return 0
    with open(aq.lp(mpath), encoding="utf-8") as f:
        entries = json.load(f).get("assets", [])
    made = 0
    for e in entries:
        if not isinstance(e, dict):
            continue
        folder = os.path.join(root, rules["hq"]["folder"], str(e.get("source", "")), str(e.get("id", "")))
        side = os.path.join(folder, aq.SIDECAR)
        if os.path.isdir(aq.lp(folder)) and not os.path.isfile(aq.lp(side)):
            with open(aq.lp(side), "w", encoding="utf-8", newline="\n") as f:
                f.write(json.dumps(e, indent=1, ensure_ascii=False) + "\n")
            made += 1
            print("wrote %s/%s/%s" % (e.get("source"), e.get("id"), aq.SIDECAR))
    print("migrated %d entr%s into sidecars" % (made, "y" if made == 1 else "ies"))
    return 0


def main(argv):
    args = [a for a in argv[1:] if not a.startswith("--")]
    flags = {a for a in argv[1:] if a.startswith("--")}
    if not args:
        print(__doc__)
        return 2
    root = os.path.abspath(args[0])
    aq = load_checker()
    with open(os.path.join(root, "tools", "qa", "asset_quality_rules.json"), encoding="utf-8") as f:
        rules = json.load(f)
    if "--migrate" in flags:
        return migrate(aq, root, rules)
    text, changed, problems = aq.merge_manifest(root, rules)
    for p in problems:
        print("PROBLEM " + p)
    if text is None:
        return 1
    mpath = os.path.join(root, rules["hq"]["manifest"])
    count = len(json.loads(text).get("assets", []))
    if aq.MERGE_DROPPED:
        print("dropped %d superseded entr%s (source not allowed, same id now has a sidecar under another source), e.g. %s/%s" % (
            len(aq.MERGE_DROPPED), "y" if len(aq.MERGE_DROPPED) == 1 else "ies", aq.MERGE_DROPPED[0][0], aq.MERGE_DROPPED[0][1]))
    if not changed:
        print("manifest.json is up to date (%d asset%s)" % (count, "" if count == 1 else "s"))
    elif "--check" in flags:
        print("manifest.json is OUT OF DATE: run python -I tools/qa/hq_manifest_merge.py %s" % args[0])
        return 1
    else:
        os.makedirs(os.path.dirname(aq.lp(mpath)), exist_ok=True)
        aq.write_atomic(aq.lp(mpath), text)
        print("manifest.json rebuilt from the sidecars (%d asset%s)" % (count, "" if count == 1 else "s"))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
