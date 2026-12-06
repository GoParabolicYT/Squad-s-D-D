"""Dress-rehearsal readiness matrix (plan item D2-SYS-66): which step of the scripted run can be tried yet?

Reads two git-ignored, DM-only files and joins them:
  campaign/plan/days_1_3.json          the production plan (statuses and owners per item id)
  docs/qa/private/rehearsal_steps.json the rehearsal script as steps, each with the plan item ids it needs
  docs/qa/private/rehearsal_runs.json  (optional) what the last live runs showed: [{"step": 3, "run": "loopback", "result": "PASS|FAIL", "note": ""}]

The DETAIL (step titles, item names, owners, notes) is written only to docs/qa/private/rehearsal_matrix.md, which is git-ignored.
What this script prints on stdout is safe for committed reports and for chat: numbers and item ids only, never a title or a name.

A step is
  NOT BUILT  a required item has status "none"
  PARTIAL    a required item is "partial" and none is "none"
  BUILT      every required item is "done": the step can be TRIED, but only a live run (rehearsal_runs.json) makes it PASS
Optional items (P1 and below, or listed under "optional") never block a step; they are listed as nice-to-have.

Usage (stdlib only; run with python -I):
  python -I tools/qa/rehearsal_matrix.py             write the private matrix, print the one-line summary
  python -I tools/qa/rehearsal_matrix.py --counts    print ONE JSON object of integers only (the QA gate contract)
  python -I tools/qa/rehearsal_matrix.py --ids       print each step's number, state and blocking item ids (no names)
Exit codes: 0 ok, 2 plan or steps file missing or unreadable.
"""
import argparse
import json
import os
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
PLAN = os.path.join(ROOT, "campaign", "plan", "days_1_3.json")
STEPS = os.path.join(ROOT, "docs", "qa", "private", "rehearsal_steps.json")
RUNS = os.path.join(ROOT, "docs", "qa", "private", "rehearsal_runs.json")
OUT = os.path.join(ROOT, "docs", "qa", "private", "rehearsal_matrix.md")
RANK = {"none": 0, "partial": 1, "done": 2}


def load(path, what):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        print("%s missing or unreadable: %s" % (what, e), file=sys.stderr)
        sys.exit(2)


def status_of(item):
    """The planner's merged status, never below the audited floor."""
    s = item.get("exists") or item.get("exists_manual") or "none"
    return s if s in RANK else "none"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--counts", action="store_true")
    ap.add_argument("--ids", action="store_true")
    args = ap.parse_args()
    plan = load(PLAN, "plan file")
    steps = load(STEPS, "steps file").get("steps", [])
    runs = []
    if os.path.exists(RUNS):
        runs = load(RUNS, "runs file")
    items = {it["id"]: it for it in plan.get("items", [])}
    last_run = {}
    for r in runs:
        last_run[int(r.get("step", 0))] = r

    rows = []
    blocking_all = set()
    unknown = set()
    for st in steps:
        required, optional = [], []
        needed = set(st.get("required_priorities", ["P0"]))   # a day-3 step lists P1 items as required: that step IS day 3
        for iid in st.get("items", []):
            it = items.get(iid)
            if it is None:
                unknown.add(iid)
                continue
            (required if it.get("priority") in needed else optional).append(it)
        for iid in st.get("optional", []):
            it = items.get(iid)
            if it is None:
                unknown.add(iid)
                continue
            optional.append(it)
        worst = min([RANK[status_of(it)] for it in required], default=2)
        state = ["NOT BUILT", "PARTIAL", "BUILT"][worst]
        blockers = [it for it in required if status_of(it) != "done"]
        nice = [it for it in optional if status_of(it) != "done"]
        for it in blockers:
            blocking_all.add(it["id"])
        rows.append({"n": int(st.get("n", 0)), "title": st.get("title", ""), "state": state, "blockers": blockers, "nice": nice,
                     "day": st.get("day", ""), "live": st.get("live", ""), "run": last_run.get(int(st.get("n", 0)))})

    built = sum(1 for r in rows if r["state"] == "BUILT")
    partial = sum(1 for r in rows if r["state"] == "PARTIAL")
    none = sum(1 for r in rows if r["state"] == "NOT BUILT")
    passed = sum(1 for r in rows if r["run"] and r["run"].get("result") == "PASS")
    failed = sum(1 for r in rows if r["run"] and r["run"].get("result") == "FAIL")
    counts = {"steps": len(rows), "built": built, "partial": partial, "not_built": none, "live_pass": passed, "live_fail": failed,
              "blocking_items": len(blocking_all), "unknown_items": len(unknown)}

    if args.counts:
        print(json.dumps(counts))
        return
    if args.ids:
        for r in rows:
            print("step %d: %s; blocking: %s" % (r["n"], r["state"], ", ".join(it["id"] for it in r["blockers"]) or "-"))
        return

    lines = ["# Dress rehearsal readiness (private: story detail, git-ignored)", "",
             "Generated by tools/qa/rehearsal_matrix.py from the plan and rehearsal_steps.json. BUILT only means every required item is done: "
             "the step can be tried; only a live run makes it PASS.", "",
             "| Step | State | Live run | Blocking items (status, owner) | Nice to have |", "|---|---|---|---|---|"]
    for r in rows:
        blk = "; ".join("%s %s (%s, %s)" % (it["id"], it.get("name", "")[:48], status_of(it), it.get("owner_stream", "?")) for it in r["blockers"]) or "-"
        nice = "; ".join("%s (%s)" % (it["id"], status_of(it)) for it in r["nice"]) or "-"
        run = "-"
        if r["run"]:
            run = "%s: %s %s" % (r["run"].get("run", "?"), r["run"].get("result", "?"), r["run"].get("note", ""))
        lines.append("| %d. %s | %s | %s | %s | %s |" % (r["n"], r["title"], r["state"], run, blk, nice))
    lines += ["", "## What each step must show in a live run", ""]
    for r in rows:
        lines.append("%d. %s" % (r["n"], r["live"] or "(not written yet)"))
    if unknown:
        lines += ["", "Ids in the steps file that the plan does not have: " + ", ".join(sorted(unknown))]
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("rehearsal readiness: %d steps, %d built, %d partial, %d not built; %d distinct blocking items; live runs: %d pass, %d fail (detail in docs/qa/private/rehearsal_matrix.md)" % (
        counts["steps"], built, partial, none, len(blocking_all), passed, failed))


if __name__ == "__main__":
    main()
