#!/usr/bin/env bash
# Lantern's non-visual phase gate. Run it at the end of every phase, before committing and backing up.
#
#   bash tools/qa/phase_gate.sh <label> [--skip-tests]       e.g.  bash tools/qa/phase_gate.sh phase1
#
# Checks, in order (each PASS / FAIL / WARN):
#   a) the whole test suite in a private copy (tools/dev/mirror_test.sh qa_gate: the shared .godot cache is never used),
#      plus a boot of the app in that copy that fails on errors or leaks at exit
#   b) python tools/dev/build_code_map.py --check
#   c) every committed-to-be *.json parses
#   d) repo hygiene over `git ls-files -co --exclude-standard`: personal paths, the Windows user name, emails other
#      than the noreply identity, .fbx files, files over 20 MB outside LFS, anything under campaign/ that isn't ignored
#      (+ paths too long for Windows)
#   e) LFS size total against the 1 GB quota
#   f) story coverage: runs tools/qa/story_coverage.py (reads campaign/ itself; the gate never does) and reports
#      only "not run", OK, or how many targets are not met; the numbers stay in the git-ignored docs/qa/private/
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
