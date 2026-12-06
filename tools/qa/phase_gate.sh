#!/usr/bin/env bash
# Lantern's non-visual phase gate. Run it at the end of every phase, before committing and backing up.
#
#   bash tools/qa/phase_gate.sh <label> [--skip-tests]       e.g.  bash tools/qa/phase_gate.sh phase1
#
# Checks, in order (each PASS / FAIL / WARN):
#   a) the whole test suite in a private copy (tools/dev/mirror_test.sh qa_gate: the shared .godot cache is never used),
#      plus a boot of the app in that copy that fails on errors or leaks at exit (a2), and the session rehearsal in the
#      same copy (a3: a DM and six friends as seven processes over real UDP, tools/dev/session_rehearsal.ps1, about a minute)
#   b) python tools/dev/build_code_map.py --check
#   c) every committed-to-be *.json parses
#   d) repo hygiene over `git ls-files -co --exclude-standard`: personal paths, the Windows user name, emails other
#      than the noreply identity, .fbx files, files over 20 MB outside LFS, anything under campaign/ that isn't ignored
#      (+ paths too long for Windows)
#   e) LFS size total against the 1 GB quota
#   f) story coverage: runs tools/qa/story_coverage.py (reads campaign/ itself; the gate never does) and reports
#      only "not run", OK, or how many targets are not met; the numbers stay in the git-ignored docs/qa/private/
#   g) asset quality, the owner's rule 9 (docs/data/asset_quality.json): g1 texture and model sizes against the minimums and
#      missing maps, g2 the assets/hq manifest with licences, g3 Poly Haven resolutions against its public API (read-only,
#      one GET per asset id). LANTERN_AQ_MODE=warn turns its FAILs into WARNs (only for a rule's first days).
#      assets/hq/manifest.json is rebuilt first from the per-folder sidecars (tools/qa/hq_manifest_merge.py); g2 needs every folder to have its asset.json.
#   h) days 1-3 readiness (owner rule 10): P0/P1 counts from `tools/story/plan_check.py --counts` (SKIP while the script or
#      campaign/plan/days_1_3.json does not exist; WARN while any P0 is open; counts only, detail stays in docs/qa/private/)
#   r) dress-rehearsal readiness (plan item D2-SYS-66): step counts from `tools/qa/rehearsal_matrix.py --counts` (SKIP while the
#      script, campaign/plan/days_1_3.json or docs/qa/private/rehearsal_steps.json is missing; WARN until every step has a passed live run)
# Writes docs/qa/gate_<label>_<date>.md and exits 0 only when nothing FAILED (WARN does not fail the gate).
# Never opens campaign/ files and never pushes anything. Does not need Godot to run checks b to e.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 2
LABEL="${1:?give the gate a label, e.g. phase1}"; shift
SKIP_TESTS=0; [ "${1:-}" = "--skip-tests" ] && SKIP_TESTS=1
DATE="$(date +%F)"; TIME="$(date +%H:%M)"
OUTMD="$ROOT/docs/qa/gate_${LABEL}_${DATE}.md"
WORK="$(mktemp -d)"
GODOT="${LANTERN_GODOT:-$(cygpath -m "$USERPROFILE")/Desktop/Game Design/_Godot/Godot_v4.7.2-stable_win64_console.exe}"
MIRRORS="${LANTERN_MIRRORS:-$(cygpath -m "${TEMP:-/tmp}")/lantern_mirrors}"
ROWS=(); DETAILS=(); FAILS=0

row() {  # id status title
  ROWS+=("| $1 | $2 | $3 |"); [ "$2" = "FAIL" ] && FAILS=$((FAILS + 1))
}
detail() {  # heading, then lines from stdin (max 25)
  local n; n=$(wc -l < "$2" | tr -d ' ')
  DETAILS+=("### $1"$'\n'"$(head -25 "$2" | sed 's/^/    /')$( [ "$n" -gt 25 ] && echo $'\n'"    ...and $((n - 25)) more")")
}

# --- a) tests + boot ------------------------------------------------------------------------------------------------
if [ "$SKIP_TESTS" = 1 ]; then
  row a1 SKIP "Tests (skipped by --skip-tests)"; row a2 SKIP "App boot (skipped)"
else
  # The game is tested WITH its assets and world (without them every audio test fails and the boot logs errors, which
  # looks like broken code but is a missing copy). The probe file proves the asset tree really arrived in the copy.
  ASSET_PROBE="assets/audio/audio_catalog.json"
  if [ ! -f "$ASSET_PROBE" ]; then
    row a0 FAIL "Asset tree missing in the PROJECT itself: $ASSET_PROBE not found, so the real game cannot be tested (restore assets/ before gating)"
    row a1 SKIP "Tests (not run: no assets in the project)"; row a2 SKIP "App boot (not run: no assets in the project)"
  else
    LANTERN_GODOT="$GODOT" LANTERN_MIRRORS="$MIRRORS" bash tools/dev/mirror_test.sh qa_gate --with=assets,world > "$WORK/tests.txt" 2>&1
    RC=$?
    if [ -f "$MIRRORS/qa_gate/$ASSET_PROBE" ]; then
      row a0 PASS "$ASSET_PROBE present in the test copy: yes (assets and world were copied)"; ASSETS_OK=1
    else
      row a0 FAIL "$ASSET_PROBE present in the test copy: NO. The copy has no assets, so the test and boot results below cannot be trusted; check tools/dev/mirror_test.sh --with=assets,world"; ASSETS_OK=0
    fi
    SUM="$(grep -E '^(PASSED|FAILED) +[0-9]+ passed' "$WORK/tests.txt" | tail -1)"
    if [ $ASSETS_OK = 0 ]; then
      row a1 FAIL "Tests: not trusted (see a0). Raw result: ${SUM:-no result line}"
    elif [ $RC -eq 0 ] && echo "$SUM" | grep -q '^PASSED' && ! grep -qE 'leaked at exit|resources still in use|SCRIPT ERROR: (Parse|Compile)' "$WORK/tests.txt"; then
      row a1 PASS "Tests: ${SUM}"
    else
      row a1 FAIL "Tests: ${SUM:-no result line} (exit $RC)"
      grep -E '^FAIL |^      - |SCRIPT ERROR|leaked at exit|resources still in use' "$WORK/tests.txt" | sort -u > "$WORK/t.txt"; detail "Test failures" "$WORK/t.txt"
    fi
    # The boot runs in the SAME copy the tests used (same assets, same import cache).
    "$GODOT" --headless --path "$MIRRORS/qa_gate" --quit-after 180 -- --profile=test > "$WORK/boot.txt" 2>&1
    if [ $ASSETS_OK = 0 ]; then
      row a2 FAIL "App boot: not trusted (see a0)"
    elif grep -qE 'Ready in [0-9]+ ms' "$WORK/boot.txt" && ! grep -qE '^(SCRIPT )?ERROR|leaked at exit|resources still in use' "$WORK/boot.txt"; then
      row a2 PASS "App boot: $(grep -oE 'Ready in [0-9]+ ms' "$WORK/boot.txt" | head -1), no errors, no leaks"
    else
      row a2 FAIL "App boot: errors, leaks or never reached the menu"
      grep -E '^(SCRIPT )?(ERROR|WARNING)|leaked|still in use' "$WORK/boot.txt" | head -25 > "$WORK/b.txt"; detail "Boot output" "$WORK/b.txt"
    fi
    # a3) the session rehearsal in the SAME copy: a DM and six friends as seven Godot processes over real UDP, playing the
    #     prototype flow end to end (host, join by invite, seat, ready, a ruled roll, a dropped line and reconnect, close).
    #     About a minute. It picks free ports itself (QA-025), so it may run next to another gate.
    REH="$MIRRORS/qa_gate/tools/dev/session_rehearsal.ps1"
    if [ ! -f "$REH" ]; then
      row a3 SKIP "Session rehearsal: not run (tools/dev/session_rehearsal.ps1 is not in the test copy)"
    elif [ "$ASSETS_OK" = 0 ]; then
      row a3 FAIL "Session rehearsal: not trusted (see a0)"
    else
      LANTERN_GODOT="$GODOT" timeout 900 powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$REH")" > "$WORK/rehearsal.txt" 2>&1
      RHC=$?
      if [ $RHC -eq 0 ] && grep -q 'REHEARSAL PASSED' "$WORK/rehearsal.txt"; then
        row a3 PASS "Session rehearsal: a DM and six friends (seven processes over UDP) played the prototype flow end to end, every seat OK, no leaks"
      else
        row a3 FAIL "Session rehearsal: failed or hung (exit $RHC); the seven seats' own lines are in the details"
        grep -E '^---- |REHEARSAL|SCRIPT ERROR|leaked at exit|hung' "$WORK/rehearsal.txt" | head -40 > "$WORK/r.txt"; detail "Session rehearsal" "$WORK/r.txt"
      fi
    fi
  fi
fi

# --- b) code map ----------------------------------------------------------------------------------------------------
if python tools/dev/build_code_map.py --check > "$WORK/map.txt" 2>&1; then
  row b PASS "docs/data/code_map.json is up to date"
else
  row b FAIL "docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py"; detail "Code map" "$WORK/map.txt"
fi

# --- c, d, e) JSON, hygiene, LFS ------------------------------------------------------------------------------------
if python -I tools/qa/phase_gate_checks.py "$ROOT" "$WORK/checks.json" > "$WORK/py.txt" 2>&1; then
  python -I - "$WORK/checks.json" "$WORK/rows.txt" "$WORK/det.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
with open(sys.argv[2], "w", encoding="utf-8") as rows, open(sys.argv[3], "w", encoding="utf-8") as det:
    for r in d["results"]:
        rows.write(f"{r['id']}\t{r['status']}\t{r['title']}\n")
        if r["details"]:
            det.write(f"### {r['title']}\n")
            for line in r["details"]:
                det.write(f"    {line}\n")
            if r["more"]:
                det.write(f"    ...and {r['more']} more\n")
PY
  while IFS=$'\t' read -r id st title; do row "$id" "$st" "$title"; done < "$WORK/rows.txt"
  DETAILS+=("$(cat "$WORK/det.txt")")
else
  row c-e FAIL "Python checks crashed"; detail "Python output" "$WORK/py.txt"
fi

# --- f) story coverage (counts only; the script reads campaign/, this gate never does) -----------------------------
STORY_MD="docs/qa/private/story_coverage.md"
if [ -f tools/qa/story_coverage.py ]; then
  python -I tools/qa/story_coverage.py "$ROOT" > "$WORK/story.txt" 2>&1; SRC=$?
  if [ $SRC -ne 0 ]; then
    row f FAIL "Story coverage script failed (exit $SRC); see its output on screen"; tail -3 "$WORK/story.txt" | cut -c1-160 > "$WORK/s.txt"; detail "Story coverage script" "$WORK/s.txt"
  elif ! git check-ignore -q "$STORY_MD"; then
    row f FAIL "docs/qa/private/ is not git-ignored: the story coverage file could be committed"
  elif [ ! -f "$STORY_MD" ]; then
    row f FAIL "Story coverage script ran but wrote no $STORY_MD"
  else
    NOTMET=$(grep -c '[*][*]not met[*][*]' "$STORY_MD")
    if [ "$NOTMET" -gt 0 ]; then row f WARN "Story coverage: $NOTMET target(s) not met (details only in the git-ignored $STORY_MD)"
    else row f PASS "Story coverage: all targets met (details only in the git-ignored $STORY_MD)"; fi
  fi
else
  row f SKIP "Story coverage: not run (tools/qa/story_coverage.py does not exist yet)"
fi

# --- g) asset quality (the owner's rule 9: docs/data/asset_quality.json) --------------------------------------------
if [ -f tools/qa/asset_quality_check.py ]; then
  # The committed assets/hq/manifest.json is GENERATED from the per-folder sidecars (assets/hq/<source>/<id>/asset.json), so no two
  # helpers edit one file. Entries already in the manifest are kept (a clean checkout has no assets/hq folders).
  if [ -f tools/qa/hq_manifest_merge.py ]; then
    python -I tools/qa/hq_manifest_merge.py "$ROOT" > "$WORK/merge.txt" 2>&1 || { echo "hq_manifest_merge.py reported problems:"; cat "$WORK/merge.txt"; }
  fi
  AQ_FLAGS="--online"; [ "${LANTERN_AQ_MODE:-}" = "warn" ] && AQ_FLAGS="--online --mode=warn"
  python -I tools/qa/asset_quality_check.py "$ROOT" "$WORK/aq.json" $AQ_FLAGS > "$WORK/aq.txt" 2>&1
  if [ -s "$WORK/aq.json" ]; then
    python -I - "$WORK/aq.json" "$WORK/aq_rows.txt" "$WORK/aq_det.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
with open(sys.argv[2], "w", encoding="utf-8") as rows, open(sys.argv[3], "w", encoding="utf-8") as det:
    for r in d["results"]:
        rows.write(f"{r['id']}\t{r['status']}\t{r['title']}\n")
        if r["details"]:
            det.write(f"### {r['title']}\n")
            for line in r["details"]:
                det.write(f"    {line}\n")
            if r["more"]:
                det.write(f"    ...and {r['more']} more\n")
PY
    while IFS=$'\t' read -r id st title; do row "$id" "$st" "$title"; done < "$WORK/aq_rows.txt"
    DETAILS+=("$(cat "$WORK/aq_det.txt")")
  else
    row g FAIL "Asset quality check crashed (tools/qa/asset_quality_check.py)"; detail "asset_quality_check.py output" "$WORK/aq.txt"
  fi
else
  row g SKIP "Asset quality: not run (tools/qa/asset_quality_check.py does not exist yet)"
fi

# --- h) days 1-3 readiness (owner rule 10; counts only: the plan checker reads campaign/ itself, this gate never does) -------
# Contract with tools/story/plan_check.py: `python -I tools/story/plan_check.py --counts` prints ONE JSON object of integers
# only, {"P0": {"done": 12, "open": 3, ...}, "P1": {...}}: priority -> status -> count. Anything else is refused here, so no
# story text can reach a committed report. The detail (which item, which stream) stays in the git-ignored docs/qa/private/.
if [ ! -f tools/story/plan_check.py ]; then
  row h SKIP "Days 1-3 readiness: not run (tools/story/plan_check.py does not exist yet)"
elif [ ! -f campaign/plan/days_1_3.json ]; then
  row h SKIP "Days 1-3 readiness: not run (this folder has no campaign/plan/days_1_3.json; campaign/ is git-ignored, so only the live project folder has it)"
else
  python -I tools/story/plan_check.py --counts > "$WORK/plan.json" 2> "$WORK/plan.err"; PRC=$?
  if [ $PRC -ne 0 ]; then
    row h FAIL "Days 1-3 readiness: plan_check.py failed (exit $PRC); its message is on screen only"; tail -3 "$WORK/plan.err" | cut -c1-160 >&2
  else
    python -I - "$WORK/plan.json" > "$WORK/plan_row.txt" <<'PY'
import json, sys
DONE = {"done", "complete", "completed", "playable", "verified", "ok", "shipped"}
BAD = "WARN\tDays 1-3 readiness: plan_check.py --counts is not in the counts-only shape (priority -> status -> integer); nothing was copied into this report"
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    ok = isinstance(d, dict) and d and all(
        isinstance(p, str) and p.startswith("P") and isinstance(v, dict) and v
        and all(isinstance(n, int) and not isinstance(n, bool) and n >= 0 for n in v.values()) for p, v in d.items())
except Exception:
    ok = False
if not ok:
    print(BAD)
else:
    parts, p0_open = [], None
    for p in sorted(d):
        total = sum(d[p].values())
        done = sum(n for k, n in d[p].items() if k.lower() in DONE)
        parts.append("%s %d of %d done" % (p, done, total))
        if p == "P0":
            p0_open = total - done
    status = "PASS" if p0_open == 0 else "WARN"
    print("%s\tDays 1-3 readiness: %s (counts only; detail in the git-ignored docs/qa/private/)" % (status, ", ".join(parts)))
PY
    IFS=$'\t' read -r HST HTITLE < "$WORK/plan_row.txt"; row h "${HST:-WARN}" "${HTITLE:-Days 1-3 readiness: no result}"
  fi
fi

# --- r) dress-rehearsal readiness (plan item D2-SYS-66; counts only: the matrix reads the private steps file itself, this gate never does) ---
# `python -I tools/qa/rehearsal_matrix.py --counts` prints ONE JSON object of integers only (steps, built, partial, not_built, live_pass,
# live_fail, blocking_items, unknown_items). Anything else is refused here, so no story text can reach a committed report. WARN until every
# step has a recorded live run that passed; the detail (step titles, item names) stays in the git-ignored docs/qa/private/.
if [ ! -f tools/qa/rehearsal_matrix.py ]; then
  row r SKIP "Dress rehearsal readiness: not run (tools/qa/rehearsal_matrix.py does not exist yet)"
elif [ ! -f campaign/plan/days_1_3.json ] || [ ! -f docs/qa/private/rehearsal_steps.json ]; then
  row r SKIP "Dress rehearsal readiness: not run (needs campaign/plan/days_1_3.json and docs/qa/private/rehearsal_steps.json, both git-ignored: only the live project folder has them)"
else
  python -I tools/qa/rehearsal_matrix.py --counts > "$WORK/reh.json" 2> "$WORK/reh.err"; RRC=$?
  if [ $RRC -ne 0 ]; then
    row r FAIL "Dress rehearsal readiness: rehearsal_matrix.py failed (exit $RRC); its message is on screen only"; tail -3 "$WORK/reh.err" | cut -c1-160 >&2
  else
    python -I - "$WORK/reh.json" > "$WORK/reh_row.txt" <<'PY'
import json, sys
KEYS = ("steps", "built", "partial", "not_built", "live_pass", "live_fail", "blocking_items", "unknown_items")
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    ok = isinstance(d, dict) and set(d) == set(KEYS) and all(isinstance(n, int) and not isinstance(n, bool) and n >= 0 for n in d.values())
except Exception:
    ok = False
if not ok:
    print("WARN\tDress rehearsal readiness: rehearsal_matrix.py --counts is not in the counts-only shape; nothing was copied into this report")
else:
    status = "PASS" if d["live_pass"] == d["steps"] and d["unknown_items"] == 0 else "WARN"
    print("%s\tDress rehearsal readiness: %d steps: %d built, %d partial, %d not built; live runs %d passed, %d failed; %d distinct blocking items (counts only; detail in the git-ignored docs/qa/private/)" % (
        status, d["steps"], d["built"], d["partial"], d["not_built"], d["live_pass"], d["live_fail"], d["blocking_items"]))
PY
    IFS=$'\t' read -r RST RTITLE < "$WORK/reh_row.txt"; row r "${RST:-WARN}" "${RTITLE:-Dress rehearsal readiness: no result}"
  fi
fi

# --- s) story conformance (owner order 2026-12-06; counts only: the checker reads the private campaign/ data itself, this gate never does) ---
# `python -I tools/qa/story_conformance.py --counts` prints ONE JSON object of integers and small dicts of integers (no names, no story text).
# Anything else is refused here. WARN while any P0 or P1 flag is open (day 2 content = P0, day 3 and the model checks = P1); the detail
# (areas, enemies, counts per scene) stays in the git-ignored docs/qa/private/story_conformance.json.
if [ ! -f tools/qa/story_conformance.py ]; then
  row s SKIP "Story conformance: not run (tools/qa/story_conformance.py does not exist yet)"
elif [ ! -d campaign ]; then
  row s SKIP "Story conformance: not run (needs the git-ignored campaign/ folder: only the live project folder has it)"
else
  python -I tools/qa/story_conformance.py --counts > "$WORK/story.json" 2> "$WORK/story.err"; SRC=$?
  if [ $SRC -gt 1 ]; then
    row s FAIL "Story conformance: story_conformance.py failed (exit $SRC); its message is on screen only"; tail -3 "$WORK/story.err" | cut -c1-160 >&2
  else
    python -I - "$WORK/story.json" > "$WORK/story_row.txt" <<'PY'
import json, sys
def flat_ints(v):
    if isinstance(v, bool):
        return False
    if isinstance(v, int):
        return v >= 0
    if isinstance(v, dict):
        return all(isinstance(k, str) and len(k) < 24 and flat_ints(x) for k, x in v.items())
    return False
NEED = ("chapters_checked", "chapters_with_an_interior", "monster_models_checked", "monster_models_complete", "enemy_groups_checked",
        "enemy_groups_exact", "enemy_tokens_without_pose", "npc_tokens_still_placeholder", "flags_open", "flags_signed_off", "open_by_severity")
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    ok = isinstance(d, dict) and all(k in d for k in NEED) and all(flat_ints(v) for k, v in d.items() if k != "generated")
except Exception:
    ok = False
if not ok:
    print("WARN\tStory conformance: story_conformance.py --counts is not in the counts-only shape; nothing was copied into this report")
else:
    sev = d["open_by_severity"]
    status = "PASS" if sev.get("P0", 0) == 0 and sev.get("P1", 0) == 0 else "WARN"
    print("%s\tStory conformance: %d open flags (P0 %d, P1 %d, P2 %d), %d signed off; %d of %d enemy groups exact; %d of %d enemy models complete; %d enemy tokens with no pose; %d NPC tokens still placeholder (counts only; detail in the git-ignored docs/qa/private/)" % (
        status, d["flags_open"], sev.get("P0", 0), sev.get("P1", 0), sev.get("P2", 0), d["flags_signed_off"], d["enemy_groups_exact"], d["enemy_groups_checked"],
        d["monster_models_complete"], d["monster_models_checked"], d["enemy_tokens_without_pose"], d["npc_tokens_still_placeholder"]))
PY
    IFS=$'\t' read -r SST STITLE < "$WORK/story_row.txt"; row s "${SST:-WARN}" "${STITLE:-Story conformance: no result}"
  fi
fi

# --- o) combat rules oracle (owner/orchestrator: an independent check of the 5e rules; mismatches must be 0) ---
# tools/qa/rules_oracle.ps1 runs tools/qa/rules_oracle.tscn headless in its own private copy. It writes docs/qa/rules_oracle_counts.json (integers
# only). The full output (it can name SRD monsters and the starter heroes) goes to the git-ignored docs/qa/private/rules_oracle.txt, never here.
if [ ! -f tools/qa/rules_oracle.ps1 ]; then
  row o SKIP "Combat rules oracle: not run (tools/qa/rules_oracle.ps1 does not exist yet)"
else
  rm -f docs/qa/rules_oracle_counts.json
  LANTERN_GODOT="$GODOT" timeout 1200 powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w tools/qa/rules_oracle.ps1)" -Counts > "$WORK/oracle.txt" 2>&1
  OC=$?
  python -I - "docs/qa/rules_oracle_counts.json" "$OC" > "$WORK/oracle_row.txt" <<'PY'
import json, sys
def flat_ints(v):
    if isinstance(v, bool):
        return False
    if isinstance(v, int):
        return v >= 0
    if isinstance(v, dict):
        return all(isinstance(k, str) and len(k) < 24 and flat_ints(x) for k, x in v.items())
    return False
NEED = ("ran", "checks", "mismatches", "notes", "harness_failures", "script_errors", "mismatches_by_stream")
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    ok = isinstance(d, dict) and all(k in d for k in NEED) and all(flat_ints(v) for k, v in d.items() if k != "generated")
except Exception:
    ok = False
if not ok:
    print("FAIL\tCombat rules oracle: did not produce its counts (exit %s); the run's own lines are on screen only" % sys.argv[2])
else:
    s = d["mismatches_by_stream"]
    bad = d["mismatches"] or d["harness_failures"] or d["script_errors"] or not d["ran"]
    print("%s\tCombat rules oracle: %d checks, %d mismatches (battle %d, rules %d, content %d, character %d), %d notes, %d harness failures, %d script errors; the mismatch lines are in the git-ignored docs/qa/private/rules_oracle.txt" % (
        "FAIL" if bad else "PASS", d["checks"], d["mismatches"], s.get("battle", 0), s.get("rules", 0), s.get("content", 0), s.get("character", 0), d["notes"], d["harness_failures"], d["script_errors"]))
PY
  IFS=$'\t' read -r OST OTITLE < "$WORK/oracle_row.txt"; row o "${OST:-FAIL}" "${OTITLE:-Combat rules oracle: no result}"
fi

# --- report ---------------------------------------------------------------------------------------------------------
{
  echo "# Phase gate: $LABEL ($DATE $TIME)"
  echo
  if [ $FAILS -eq 0 ]; then echo "**Result: PASS**"; else echo "**Result: FAIL** ($FAILS check(s) failed)"; fi
  echo
  echo "| Check | Result | What |"; echo "|---|---|---|"
  printf '%s\n' "${ROWS[@]}"
  echo
  echo "Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,"
  echo "game-feel audit, UX rules. Run \`tools/qa/run_qa.ps1\` for the screenshots."
  if [ ${#DETAILS[@]} -gt 0 ]; then echo; echo "## Details"; printf '%s\n\n' "${DETAILS[@]}"; fi
} > "$OUTMD"
cat "$OUTMD"
rm -rf "$WORK"
[ $FAILS -eq 0 ]
