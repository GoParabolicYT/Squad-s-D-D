#!/usr/bin/env bash
# Lantern's publish cycle (owner request, 2026-12-06): the orchestrator runs it every 30 minutes, so the friends'
# download always holds the newest build that passed, and every chat's work is backed up.
#
#   bash tools/release/publish_cycle.sh [--no-push] [--no-upload] [--no-build]
#
# 1. Ship gate: syncs the live folder into the private mirror "publish" (assets, world and showcase; never
#    campaign/) and runs the ship tests there (release, boot, services, online, lobby, session, doctor, store,
#    snapshot, backup, vault, combat_net, interiors). A failure in those blocks the cycle. A broken test file
#    elsewhere is reported to its owner but doesn't block; the export's own error check still catches broken
#    game code.
# 2. Backup: snapshots the gated mirror into the integration worktree and commits on wip/publish. When the
#    hygiene and path checks pass, it pushes to origin (GitHub) and backup (the PC copy). This happens on red
#    cycles too: work is never lost.
# 3. Stamps res://build_info.json in the mirror ({version, build, commit}), so the game can show its build and
#    the lobby can compare builds.
# 4. Runs tools/release/build.ps1 -MirrorName publish -NoTests: the export, the .pck leak check and the installer.
# 5. Runs tools/release/smoke_install.ps1: installs in a temporary folder, boots, checks, uninstalls.
# 6. Only when 1, 4 and 5 passed:
#    - replaces the download in Documents/Lantern Release (same file names) and keeps the last good one in
#      previous/;
#    - writes the DM's private story pack to "For the DM only (private)";
#    - if the GitHub CLI is signed in, replaces the files on the public release "play" (same link every time).
# Writes Documents/Lantern Release/status.json and logs/cycle_<time>.log.
# Exit codes: 0 published; 1 gate or build red (the last good download stays); 2 setup problem; 3 another
# cycle is already running.
set -u
NO_PUSH=0; NO_UPLOAD=0; NO_BUILD=0; SHIP_BUILT=0
for a in "$@"; do
  case "$a" in
    --no-push) NO_PUSH=1;; --no-upload) NO_UPLOAD=1;; --no-build) NO_BUILD=1;;
    # Ships the installer an earlier cycle already built (lantern_publish_out + its build_meta.json):
    # smoke test and publish only, for a cycle that went red after its build on something since fixed.
    --ship-built) SHIP_BUILT=1;;
    *) echo "unknown option $a"; exit 2;;
  esac
done
LIVE="$(cd "$(dirname "$0")/../.." && pwd)"
DOCS="$(cygpath -u "$USERPROFILE")/Documents"
REL="$DOCS/Lantern Release"
DMDIR="$REL/For the DM only (private)"
OUT="$(cygpath -u "$TEMP")/lantern_publish_out"
WT="${LANTERN_WORKTREE:-$(cygpath -u "$TEMP")/lantern_integration}"
MIRRORS="${LANTERN_MIRRORS:-$(cygpath -m "$TEMP")/lantern_mirrors}"
MIRROR="$MIRRORS/publish"
BRANCH="wip/publish"
PY="${LANTERN_PYTHON:-$(cygpath -u "$LOCALAPPDATA")/Python/pythoncore-3.15-64/python.exe}"
STAMP="$(date +%Y-%m-%d_%H%M)"
NICE="$(date '+%Y-%m-%d %H:%M')"
mkdir -p "$REL/logs" "$DMDIR"
LOG="$REL/logs/cycle_$STAMP.log"
STATUS="$REL/status.json"
GATE="test_release|test_app_boot.gd|test_services.gd|test_online.gd|test_lobby.gd|test_session.gd|test_doctor.gd|test_store.gd|test_snapshot.gd|test_backup.gd|test_vault_service.gd|test_combat_net.gd|test_interiors.gd"

log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
status() {  # status <result> <detail>
  local esc; esc="$(printf '%s' "$2" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' ')"
  printf '{"cycle": "%s", "result": "%s", "detail": "%s", "log": "%s"}\n' "$NICE" "$1" "$esc" "logs/cycle_$STAMP.log" > "$STATUS"
}

# One cycle at a time. A lock older than 90 minutes belongs to a cycle that died.
LOCK="$(cygpath -u "$TEMP")/lantern_publish.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +90 2>/dev/null)" ]; then rm -rf "$LOCK"; mkdir "$LOCK"
  else echo "another publish cycle is running ($LOCK)"; exit 3; fi
fi
trap 'rm -rf "$LOCK"' EXIT

FREE_GB=$(df -BG --output=avail /c | tail -1 | tr -dc 0-9)
if [ "${FREE_GB:-0}" -lt 25 ]; then
  log "only ${FREE_GB} GB free on C: (the floor is 25): skipped"; status skipped "disk below 25 GB free"; exit 2
fi

if [ $SHIP_BUILT = 1 ]; then
  SETUP="$(ls "$OUT"/Lantern_Setup_*.exe 2>/dev/null | head -1)"
  [ -n "$SETUP" ] && [ -f "$OUT/build_meta.json" ] || { echo "--ship-built: no built installer + build_meta.json in $OUT"; exit 2; }
  VERSION="$(sed -E 's/.*"version": "([^"]*)".*/\1/' "$OUT/build_meta.json")"
  NICE="$(sed -E 's/.*"build": "([^"]*)".*/\1/' "$OUT/build_meta.json")"
  COMMIT="$(sed -E 's/.*"commit": "([^"]*)".*/\1/' "$OUT/build_meta.json")"
  COMMIT_NOTE="commit $COMMIT (built earlier, shipped with --ship-built)"; OTHERS=""
  log "--ship-built: shipping the installer built for $VERSION $NICE ($COMMIT); steps 1-4 skipped"
fi
if [ $SHIP_BUILT = 0 ]; then
# ------------------------------------------------------------------------------------------ 1. ship gate
log "1/6 ship gate in $MIRROR"
GATE_OUT="$REL/logs/gate_$STAMP.txt"
# One slot above everyone else's limit: the publish cycle never queues behind the helpers' test runs.
# Capped at 45 minutes (06:40: cycle 2 hung in test_app_boot for 37 min with no output). On a timeout the
# publish mirror's Godot processes are stopped too: killing bash alone leaves them running on Windows.
GATE_LIMIT_S="${LANTERN_GATE_LIMIT_S:-2700}"
timeout "$GATE_LIMIT_S" env LANTERN_TEST_SLOTS=$(( ${LANTERN_TEST_SLOTS:-8} + 1 )) LANTERN_MIRRORS="$MIRRORS" bash "$LIVE/tools/dev/mirror_test.sh" publish --with=assets,world,showcase "--filter=$GATE" > "$GATE_OUT" 2>&1
GATE_RC=$?
if [ "$GATE_RC" = 124 ]; then
  echo "GATE TIMEOUT: no summary after ${GATE_LIMIT_S} s; the last test above hung" >> "$GATE_OUT"
  powershell.exe -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name like 'Godot%'\" | Where-Object { \$_.CommandLine -like '*lantern_mirrors*publish*' } | ForEach-Object { Stop-Process -Id \$_.ProcessId -Force -ErrorAction SilentlyContinue }" >/dev/null 2>&1
fi
FINAL="$(grep -E '^(PASSED|FAILED)  [0-9]+ passed' "$GATE_OUT" | tail -1)"
BLOCKING=""; OTHERS=""
while IFS= read -r line; do
  f="$(echo "$line" | sed -E 's/^FAIL  ([^ ]+) :: .*/\1/')"
  if echo "$f" | grep -qE "^($GATE)"; then BLOCKING="$BLOCKING $f"; else OTHERS="$OTHERS $f"; fi
done < <(grep -E '^FAIL  ' "$GATE_OUT" | sort -u)
BLOCKING="$(echo $BLOCKING | tr ' ' '\n' | sort -u | tr '\n' ' ')"
OTHERS="$(echo $OTHERS | tr ' ' '\n' | sort -u | tr '\n' ' ')"
GATE_OK=1
if [ -z "$FINAL" ]; then
  GATE_OK=0
  if [ "${GATE_RC:-0}" = 124 ]; then
    HUNG="$(grep -oE 'res://tests/unit/test_[a-z0-9_]+\.gd' "$GATE_OUT" | tail -1)"
    BLOCKING="$BLOCKING (the test run hung for ${GATE_LIMIT_S} s${HUNG:+, last seen $HUNG})"
  else
    BLOCKING="$BLOCKING (the test run crashed before its summary)"
  fi
fi
[ -n "${BLOCKING// /}" ] && GATE_OK=0
log "gate: ${FINAL:-no summary}; blocking:${BLOCKING:- none}; other broken files:${OTHERS:- none}"

# ------------------------------------------------------------------------------------------ 2. backup commit
COMMIT_NOTE="not committed"
if [ -e "$WT/.git" ]; then
  log "2/6 backup: snapshot to the worktree, commit on $BRANCH"
  bash "$LIVE/tools/dev/snapshot_to_worktree.sh" "$(cygpath -u "$MIRROR")" "$WT" "$LIVE" >> "$LOG" 2>&1
  rm -f "$WT/build_info.json"
  # No campaign name (creature, NPC, hero sheet) in a public file: checked BEFORE the commit, because a
  # commit kept locally would still go out with the next push (07:58: a boss's name reached the branch).
  STORY_OK=1
  if ! "$PY" -I "$LIVE/tools/release/story_name_scan.py" "$(cygpath -w "$LIVE")" "$(cygpath -w "$WT")" >> "$LOG" 2>&1; then
    STORY_OK=0
    log "story names found in public files (paths in the log): not committed, not pushed"
  fi
  [ $STORY_OK = 1 ] && (
    cd "$WT" || exit 2
    cur="$(git rev-parse --abbrev-ref HEAD)"
    if [ "$cur" != "$BRANCH" ]; then git checkout -q -B "$BRANCH" >> "$LOG" 2>&1; fi
    "$PY" -I tools/dev/build_code_map.py >> "$LOG" 2>&1 || true
    git add -A >> "$LOG" 2>&1
    if git diff --cached --quiet; then echo "nothing new to commit" >> "$LOG"
    else
      g="green"; [ $GATE_OK = 1 ] || g="red:${BLOCKING}"
      git -c user.name=DdubV -c user.email=107453745+GoParabolicYT@users.noreply.github.com commit -q \
        -m "Publish cycle $NICE: every chat's current work (ship gate $g)" \
        -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" >> "$LOG" 2>&1
    fi
  )
  COMMIT="$(git -C "$WT" rev-parse --short HEAD 2>/dev/null)"
  COMMIT_NOTE="commit $COMMIT"
  [ $STORY_OK = 1 ] || COMMIT_NOTE="NOT committed (story names in public files; last commit $COMMIT)"
  if [ $NO_PUSH = 0 ] && [ $STORY_OK = 1 ]; then
    # The gate's own privacy checks (personal paths, user name, emails, .fbx, big files, campaign/, path length),
    # without its slow rows (oracle, Poly Haven API).
    HYGJ="$(cygpath -m "$TEMP")/publish_hygiene.json"
    (cd "$WT" && "$PY" -I tools/qa/phase_gate_checks.py "$(cygpath -m "$WT")" "$HYGJ") >> "$LOG" 2>&1
    HYG="$("$PY" -I -c "import json,sys; r=json.load(open(sys.argv[1]))['results']; bad=[x['id'] for x in r if x['status']=='FAIL' and (x['id'].startswith('hyg_') or x['id']=='paths')]; print('FAIL ' + ' '.join(bad) if bad else 'PASS')" "$HYGJ" 2>&1)"
    echo "hygiene: $HYG" >> "$LOG"
    if [ "${HYG:0:4}" != "PASS" ]; then
      log "hygiene or paths FAILED: not pushed (see the gate report in the worktree's docs/qa/)"
      COMMIT_NOTE="$COMMIT_NOTE, NOT pushed (hygiene)"
    else
      git -C "$WT" push -q origin "$BRANCH" >> "$LOG" 2>&1 && git -C "$WT" push -q backup "$BRANCH" >> "$LOG" 2>&1 \
        && COMMIT_NOTE="$COMMIT_NOTE, pushed to GitHub and the PC backup" || COMMIT_NOTE="$COMMIT_NOTE, push FAILED (see log)"
      log "$COMMIT_NOTE"
    fi
  fi
else
  log "2/6 no integration worktree at $WT: backup commit skipped"
fi

if [ $GATE_OK = 0 ]; then
  status red "ship gate failed in:${BLOCKING}. Other broken test files:${OTHERS:- none}. $COMMIT_NOTE. The download still holds the last green build."
  exit 1
fi
[ $NO_BUILD = 1 ] && { status gate-only "gate green, build skipped (--no-build). $COMMIT_NOTE"; exit 0; }

# ------------------------------------------------------------------------------------------ 3. build stamp
VERSION="$(grep -m1 '^config/version=' "$LIVE/project.godot" | sed -E 's/.*"(.*)".*/\1/')"
printf '{"version": "%s", "build": "%s", "commit": "%s"}\n' "$VERSION" "$NICE" "${COMMIT:-}" > "$(cygpath -u "$MIRROR")/build_info.json"
log "3/6 build stamp: $VERSION, $NICE, ${COMMIT:-no commit}"

# ------------------------------------------------------------------------------------------ 4. export + installer
log "4/6 export, leak check and installer"
rm -rf "$OUT"; mkdir -p "$OUT"
powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$LIVE/tools/release/build.ps1")" \
  -MirrorName publish -NoTests -OutDir "$(cygpath -w "$OUT")" >> "$LOG" 2>&1
rc=$?
SETUP="$(ls "$OUT"/Lantern_Setup_*.exe 2>/dev/null | head -1)"
if [ $rc -ne 0 ] || [ -z "$SETUP" ]; then
  log "build FAILED (exit $rc): $(grep -m1 'BUILD FAILED' "$LOG")"
  status red "the build failed: $(grep -m1 'BUILD FAILED' "$LOG" | cut -c1-300). $COMMIT_NOTE. The download still holds the last green build."
  exit 1
fi
printf '{"version": "%s", "build": "%s", "commit": "%s"}\n' "$VERSION" "$NICE" "${COMMIT:-}" > "$OUT/build_meta.json"
fi  # end of steps 1-4 (skipped with --ship-built)

# ------------------------------------------------------------------------------------------ 5. install smoke test
log "5/6 install smoke test"
powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$LIVE/tools/release/smoke_install.ps1")" \
  -Installer "$(cygpath -w "$SETUP")" >> "$LOG" 2>&1
rc=$?
if [ $rc -ne 0 ]; then
  log "install smoke test FAILED (exit $rc)"
  status red "the installed game failed its smoke test (see log). $COMMIT_NOTE. The download still holds the last green build."
  exit 1
fi

# ------------------------------------------------------------------------------------------ 6. publish
log "6/6 publish to $REL"
mkdir -p "$REL/previous" "$REL/.incoming"
rm -f "$REL/.incoming/"*
cp "$OUT"/Lantern_Setup_* "$REL/.incoming/" || { status red "copy failed"; exit 1; }
rm -f "$REL/previous/"Lantern_Setup_*
mv "$REL"/Lantern_Setup_* "$REL/previous/" 2>/dev/null
mv "$REL/.incoming/"Lantern_Setup_* "$REL/"
FILES="$(cd "$REL" && ls Lantern_Setup_* | tr '\n' ' ')"
cat > "$REL/HOW TO INSTALL.txt" <<EOF
LANTERN: how to install (about 2 minutes)

1. Download ALL of these files into the same folder (your Downloads folder is fine):
     $FILES
2. Double-click the .exe (Lantern_Setup_$VERSION.exe).
   If Windows says "Windows protected your PC", click "More info", then "Run anyway".
   (Lantern isn't signed by a big company; that's all the warning means.)
3. Click Next until it finishes. No administrator password is needed.
   The DM only: tick "Allow Lantern through Windows Firewall" (Windows asks once).
4. Start Lantern from the desktop or the Start menu.
   Players: click "Join a game" and paste the join code the DM posts on Discord.
   The DM, the first time: click "Host a game"; on the Campaigns screen that opens, click
   "Load DM campaign pack…" and pick the private .lanterndm file you were sent. It stays loaded
   (a newer pack is loaded the same way). Then pick or start your campaign and host.

Updating later: download the new files and run the setup again. It updates in place and keeps your heroes,
dice and saves.
Can't join, lag, or out of sync? Click "Open Connection Doctor" on the "Join a game" screen, or press F1 in the game for help.

This build: Lantern $VERSION, built $NICE${COMMIT:+ (commit $COMMIT)}.
EOF
printf '{"version": "%s", "build": "%s", "commit": "%s", "files": "%s"}\n' "$VERSION" "$NICE" "${COMMIT:-}" "$FILES" > "$REL/VERSION.json"

# The DM's private story pack (never public: it is the campaign).
if [ -d "$LIVE/campaign" ]; then
  if "$PY" -I "$LIVE/tools/release/make_dm_pack.py" "$(cygpath -w "$DMDIR")" --root "$(cygpath -w "$LIVE")" >> "$LOG" 2>&1; then
    log "DM pack written to $DMDIR"
  else
    log "DM pack FAILED (see log); the previous one stays"
  fi
fi

UPLOAD="local only (the GitHub CLI isn't installed or signed in)"
if [ $NO_UPLOAD = 0 ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  REPO="GoParabolicYT/Squad-s-D-D"
  NOTES="$REL/logs/notes_$STAMP.md"
  { echo "Lantern $VERSION, built $NICE. Download every file below into one folder, then run the .exe."
    echo; sed -n '3,20p' "$REL/HOW TO INSTALL.txt"; } > "$NOTES"
  if ! gh release view play -R "$REPO" >/dev/null 2>&1; then
    gh release create play -R "$REPO" --title "Lantern (play build)" --notes-file "$NOTES" --latest >> "$LOG" 2>&1
  else
    gh release edit play -R "$REPO" --notes-file "$NOTES" >> "$LOG" 2>&1
  fi
  if (cd "$REL" && gh release upload play -R "$REPO" --clobber Lantern_Setup_* "HOW TO INSTALL.txt") >> "$LOG" 2>&1; then
    # Remove release files this build no longer has (e.g. a slice that went away).
    for old in $(gh release view play -R "$REPO" --json assets -q '.assets[].name' 2>/dev/null | grep '^Lantern_Setup_'); do
      case " $FILES " in *" $old "*) ;; *) gh release delete-asset play "$old" -R "$REPO" -y >> "$LOG" 2>&1;; esac
    done
    UPLOAD="uploaded to https://github.com/$REPO/releases/tag/play"
  else
    UPLOAD="GitHub upload FAILED (see log); the local folder is current"
  fi
fi
log "published: $FILES; $UPLOAD"
status green "published Lantern $VERSION build $NICE ($FILES). $UPLOAD. $COMMIT_NOTE. Other broken test files (not blocking):${OTHERS:- none}"
exit 0
