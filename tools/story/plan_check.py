"""Re-scan the repo against the private production plan and print counts.

Reads campaign/plan/days_1_3.json and, when present, campaign/plan/days_4_plus.json (both git-ignored, DM-only;
the second holds day 4, 5, 6 and "day 7" = the rest of the story and game). For every item with an "auto" block it checks files,
class names and code patterns, and raises the item's "exists" status when the checks show more is built
(never lowers it below the audited "exists_manual" floor). Then it prints counts.

Safe for QA logs: the output is ids, stream names, kinds, priorities, statuses and counts only. It never prints
item names, descriptions or any other text from the plan.

Usage (stdlib only; run with python -I):
  python -I tools/story/plan_check.py                      re-scan, update the plan file, print the summary
  python -I tools/story/plan_check.py --no-write           re-scan and print, do not touch the plan file
  python -I tools/story/plan_check.py --counts             stdout: ONE JSON object of integers only,
                                                           {"P0": {"done": n, "partial": n, "none": n}, "P1": {...}, "P2": {...}, "P3": {...}}
  python -I tools/story/plan_check.py --counts --by-stream stdout: {"<stream>": {"P0": {...}, "P1": {...}, "P2": {...}, "P3": {...}}, ...}
  python -I tools/story/plan_check.py --counts --by-stream --by-day   {"<stream>": {"d2": {"P0": {...}, ...}, ...}, ...}
  python -I tools/story/plan_check.py --gaps P0            ids of open items at that priority, with stream and status
  python -I tools/story/plan_check.py --counts --update    counts, and also write the refreshed statuses
  --plan first|later|all  (default all): days 1-3 only, days 4+ only, or both files together
--counts modes are read-only unless --update, print nothing but the JSON on stdout and send log lines to stderr
(the QA gate contract). Exit codes: 0 ok, 2 plan file missing or unreadable.
"""
import argparse
import datetime
import json
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
PLAN_FILE = os.path.join(ROOT, "campaign", "plan", "days_1_3.json")
LATER_FILE = os.path.join(ROOT, "campaign", "plan", "days_4_plus.json")
RANK = {"none": 0, "partial": 1, "done": 2}
STATUSES = ("none", "partial", "done")
PRIORITIES = ("P0", "P1", "P2", "P3")
SCAN_EXT = (".gd", ".json", ".tscn", ".cfg", ".py", ".md")
SKIP_DIRS = {".godot", "__pycache__", ".git", "glbenv", ".venv"}
CLASS_DIRS = ("core", "game", "ui", "services", "world")


def rel(p):
    return os.path.relpath(p, ROOT).replace(os.sep, "/")


def walk_files(path):
    full = os.path.join(ROOT, path)
    if os.path.isfile(full):
        yield full
        return
    if not os.path.isdir(full):
        return
    for d, dirs, files in os.walk(full):
        dirs[:] = [x for x in dirs if x not in SKIP_DIRS]
        for f in files:
            if f.endswith(SCAN_EXT):
                yield os.path.join(d, f)


_text_cache = {}


def read_text(path):
    if path not in _text_cache:
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as f:
                _text_cache[path] = f.read()
        except OSError:
            _text_cache[path] = ""
    return _text_cache[path]


_classes = None


def class_names():
    global _classes
    if _classes is None:
        _classes = set()
        rx = re.compile(r"^\s*class_name\s+(\w+)", re.M)
        for top in CLASS_DIRS:
            for f in walk_files(top):
                if f.endswith(".gd"):
                    _classes.update(rx.findall(read_text(f)))
    return _classes


def check(c):
    if "file" in c:
        return os.path.exists(os.path.join(ROOT, c["file"]))
    if "class" in c:
        return c["class"] in class_names()
    if "grep" in c:
        paths = c["grep"] if isinstance(c["grep"], list) else [c["grep"]]
        excl = c.get("exclude", [])
        try:
            rx = re.compile(c["re"])
        except re.error:
            return False
        for p in paths:
            for f in walk_files(p):
                r = rel(f)
                if any(e in r for e in excl):
                    continue
                if rx.search(read_text(f)):
                    return True
        return False
    return False


def auto_status(auto):
    done = auto.get("done", [])
    part = auto.get("partial", [])
    if not done and not part:
        return None
    dres = [check(c) for c in done]
    if done and all(dres):
        return "done"
    if part and any(check(c) for c in part):
        return "partial"
    if any(dres):
        return "partial"
    return "none"


PATH_RX = re.compile(r"^([A-Za-z0-9_./\-]+\.(?:gd|json|tscn|md|py|cfg|glb|ps1|iss|import))")


def evidence_paths(item):
    out = []
    for e in item.get("evidence", []):
        m = PATH_RX.match(e.strip())
        if m and "/" in m.group(1):
            out.append(m.group(1))
    return out


def refresh(doc):
    stats = {"auto_items": 0, "upgraded": 0, "evidence_missing": 0, "evidence_changed": 0}
    gen = doc.get("generated_at", "")
    try:
        gen_ts = datetime.datetime.strptime(gen, "%Y-%m-%d %H:%M").timestamp()
    except ValueError:
        gen_ts = None
    for it in doc.get("items", []):
        floor = it.get("exists_manual", it.get("exists", "none"))
        res = auto_status(it.get("auto", {}))
        new = floor
        if res is not None:
            stats["auto_items"] += 1
            it["auto_result"] = res
            if RANK[res] > RANK[new]:
                new = res
        if RANK.get(new, 0) > RANK.get(it.get("exists", "none"), 0):
            stats["upgraded"] += 1
        it["exists"] = new
        changed = False
        for p in evidence_paths(it):
            full = os.path.join(ROOT, p)
            if not os.path.exists(full):
                stats["evidence_missing"] += 1
            elif gen_ts is not None and os.path.getmtime(full) > gen_ts:
                changed = True
        if changed:
            stats["evidence_changed"] += 1
        it["evidence_changed_since_plan"] = changed
    doc["checked_at"] = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    return stats


def save(doc, path=PLAN_FILE):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(doc, indent=1, ensure_ascii=False) + "\n")
    os.replace(tmp, path)


def count(items, keyfn):
    out = {}
    for it in items:
        k = keyfn(it)
        out[k] = out.get(k, 0) + 1
    return out


def print_summary(doc, stats):
    items = doc.get("items", [])
    print("plan_check: %d items; checked %s" % (len(items), doc.get("checked_at", "?")))
    print("status:   " + "  ".join("%s %d" % (s, sum(1 for i in items if i["exists"] == s)) for s in STATUSES))
    days = sorted({i["day"] for i in items})
    print("")
    print("day x priority x status")
    print("  %-6s %-4s %6s %8s %6s %6s" % ("day", "pri", "none", "partial", "done", "total"))
    for d in days:
        for p in PRIORITIES:
            sel = [i for i in items if i["day"] == d and i["priority"] == p]
            if not sel:
                continue
            c = count(sel, lambda i: i["exists"])
            print("  %-6s %-4s %6d %8d %6d %6d" % ("day%d" % d, p, c.get("none", 0), c.get("partial", 0), c.get("done", 0), len(sel)))
    print("")
    print("by stream (open = not done)")
    print("  %-12s %6s %6s %8s %6s %8s %8s" % ("stream", "total", "none", "partial", "done", "P0 open", "blocking"))
    for s in sorted({i["owner_stream"] for i in items}):
        sel = [i for i in items if i["owner_stream"] == s]
        c = count(sel, lambda i: i["exists"])
        p0 = sum(1 for i in sel if i["priority"] == "P0" and i["exists"] != "done")
        bl = sum(1 for i in sel if i.get("blocks_play") and i["exists"] != "done")
        print("  %-12s %6d %6d %8d %6d %8d %8d" % (s, len(sel), c.get("none", 0), c.get("partial", 0), c.get("done", 0), p0, bl))
    print("")
    print("by kind: " + ", ".join("%s %d" % (k, v) for k, v in sorted(count(items, lambda i: i["kind"]).items())))
    blocking = [i["id"] for i in items if i.get("blocks_play") and i["exists"] != "done"]
    print("blocking and open: %d  [%s]" % (len(blocking), ", ".join(blocking)))
    if stats:
        print("auto-checked items: %d; upgraded this run: %d; evidence files missing: %d; items whose evidence changed since the plan was built: %d" % (
            stats["auto_items"], stats["upgraded"], stats["evidence_missing"], stats["evidence_changed"]))


def pri_status(items):
    # {"P0": {"done": n, "partial": n, "none": n}, "P1": {...}, "P2": {...}, "P3": {...}}: integers only, every key present
    out = {}
    for p in PRIORITIES:
        sel = [i for i in items if i.get("priority") == p]
        out[p] = {s: int(sum(1 for i in sel if i.get("exists") == s)) for s in ("done", "partial", "none")}
    return out


def print_counts(doc, by_stream, by_day):
    # QA contract: exactly one JSON object of integers on stdout, nothing else (no ids, names or text).
    items = doc.get("items", [])
    if not by_stream:
        obj = pri_status(items)
    elif not by_day:
        obj = {s: pri_status([i for i in items if i.get("owner_stream") == s]) for s in sorted({i.get("owner_stream", "unassigned") for i in items})}
    else:
        obj = {}
        for s in sorted({i.get("owner_stream", "unassigned") for i in items}):
            mine = [i for i in items if i.get("owner_stream") == s]
            obj[s] = {"d%d" % d: pri_status([i for i in mine if i.get("day") == d]) for d in sorted({int(i.get("day", 0)) for i in mine})}
    sys.stdout.write(json.dumps(obj, sort_keys=False) + "\n")


def print_gaps(doc, pri):
    items = [i for i in doc.get("items", []) if i["priority"] == pri and i["exists"] != "done"]
    print("open %s items: %d (id stream status blocking)" % (pri, len(items)))
    for i in sorted(items, key=lambda i: (i["owner_stream"], not i.get("blocks_play"), i["id"])):
        print("  %-11s %-12s %-8s %s" % (i["id"], i["owner_stream"], i["exists"], "BLOCKS" if i.get("blocks_play") else ""))


def main(argv):
    ap = argparse.ArgumentParser(description="Refresh and count the days 1-3 production plan (prints ids and counts only).")
    ap.add_argument("--counts", action="store_true", help="one JSON object of integers: priority -> status -> count (read-only unless --update)")
    ap.add_argument("--by-stream", action="store_true", help="with --counts: stream -> priority -> status -> count")
    ap.add_argument("--by-day", action="store_true", help="with --counts --by-stream: stream -> day -> priority -> status -> count")
    ap.add_argument("--update", action="store_true", help="with --counts or --gaps: also write refreshed statuses")
    ap.add_argument("--no-write", action="store_true", help="default mode without writing the plan file")
    ap.add_argument("--gaps", choices=PRIORITIES, help="list ids of open items at this priority")
    ap.add_argument("--plan", choices=("first", "later", "all"), default="all", help="days 1-3, days 4+, or both (default)")
    a = ap.parse_args(argv)
    paths = {"first": [PLAN_FILE], "later": [LATER_FILE], "all": [PLAN_FILE, LATER_FILE]}[a.plan]
    docs = []
    for path in paths:
        try:
            with open(path, "r", encoding="utf-8") as f:
                docs.append((path, json.load(f)))
        except (OSError, ValueError):
            if path == PLAN_FILE or a.plan == "later":
                sys.stderr.write("plan_check: plan file not found or unreadable (campaign/plan/%s)\n" % os.path.basename(path))
                return 2
            sys.stderr.write("plan_check: %s not found; counting days 1-3 only\n" % os.path.basename(path))
    write = (not a.no_write) if not (a.counts or a.gaps) else a.update
    stats = {"auto_items": 0, "upgraded": 0, "evidence_missing": 0, "evidence_changed": 0}
    for path, d in docs:
        st = refresh(d)
        for k in stats:
            stats[k] += st[k]
        if write:
            try:
                save(d, path)
            except OSError as e:
                sys.stderr.write("plan_check: could not write %s: %s\n" % (os.path.basename(path), e.__class__.__name__))
    doc = {"items": [i for _, d in docs for i in d.get("items", [])], "checked_at": docs[0][1].get("checked_at", "?")}
    if a.counts:
        sys.stderr.write("plan_check: %d items; auto-checked %d; upgraded %d; checked %s\n" % (
            len(doc.get("items", [])), stats["auto_items"], stats["upgraded"], doc.get("checked_at", "?")))
        print_counts(doc, a.by_stream, a.by_day)
    elif a.gaps:
        print_gaps(doc, a.gaps)
    else:
        print_summary(doc, stats)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
