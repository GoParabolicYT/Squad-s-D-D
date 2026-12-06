#!/usr/bin/env bash
# Run Lantern's tests in a private copy of the project, so several people (or helpers) can test at once
# without fighting over the shared .godot/ import cache.
#
#   tools/dev/mirror_test.sh <name> [--filter=<text>] [--with=<dir>[,<dir>...]] [--reimport] [--scene=<res://path.tscn> -- <args>]
#
# <name>     your own mirror folder (e.g. "vault"); it's reused, so later runs only re-import what changed.
# --with     extra top-level folders to copy (assets, showcase, world are left out by default: they're big).
#            campaign/ (the DM's private story) is copied only with --with=campaign, for spoiler-isolated work.
#            --with=8k also copies the heroes' 8K upscales (assets/characters/*_8k*: git-ignored, never shipped,
#            not in the roster; importing them costs minutes of CPU per copy, so they're left out otherwise).
# --reimport run Godot's import pass even when nothing it depends on changed (also: LANTERN_ALWAYS_IMPORT=1).
# --scene    run that scene instead of the tests (windowed, for screenshots); everything after "--" goes to it.
# The mirror lives in $LANTERN_MIRRORS (default: the system temp folder) and never holds .git/, and holds
# campaign/ only when asked; a copy left by an older run is removed. Tests run with --profile=test-<name>, so
# parallel copies never share settings, logs or crash markers.
# At most $LANTERN_TEST_SLOTS (default 8) copies import and run tests at the same time on this PC; the others
# wait for a free slot (QA-032: 22 Godot runs at once made every run slow and flaky). A slot left by a run that
# crashed frees itself after 90 minutes.
#
# The import pass (a hidden editor start: 20-100 s on a busy PC) only runs when something it reads changed:
# tools/dev/import_fingerprint.py fingerprints assets, .import/.uid files, the class_name/extends lines of
# scripts, scene UIDs and project.godot. Editing a script's body, a scene or JSON skips it. The .import/.uid
# files Godot makes inside the copy (the shared folder lacks many) are kept between runs for the same reason.
#
# Editing this file while someone runs it can break their run (bash reads scripts as it goes): write the
# new version in %TEMP% (never beside this file: a half-written temp breaks `git add -A`) and mv it over this one.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NAME="${1:?give your mirror a name}"; shift
# Godot: $LANTERN_GODOT, else the console build in the usual place under your user profile.
GODOT="${LANTERN_GODOT:-$(cygpath -m "${USERPROFILE:-$HOME}")/Desktop/Game Design/_Godot/Godot_v4.7.2-stable_win64_console.exe}"
[ -f "$GODOT" ] || { echo "Godot not found at $GODOT: set LANTERN_GODOT to your Godot 4.7.2 console exe."; exit 2; }
BASE="${LANTERN_MIRRORS:-$(cygpath -m "${TEMP:-/tmp}")/lantern_mirrors}"
DEST="$BASE/$NAME"
FILTER=""; WITH=""; SCENE=""; PASS=(); REIMPORT="${LANTERN_ALWAYS_IMPORT:-0}"
while [ $# -gt 0 ]; do
  case "$1" in
    --filter=*) FILTER="${1#--filter=}";;
    --with=*) WITH="${1#--with=}";;
    --scene=*) SCENE="${1#--scene=}";;
    --reimport) REIMPORT=1;;
    --) shift; PASS=("$@"); break;;
  esac
  shift
done
mkdir -p "$DEST"
EXCL=(.godot .git campaign assets showcase world)
IFS=',' read -r -a EXTRA <<< "$WITH"
LEAVE_OUT=()
for d in "${EXCL[@]}"; do
  skip=0; for e in "${EXTRA[@]}"; do [ "$d" = "$e" ] && skip=1; done
  [ $skip = 0 ] && LEAVE_OUT+=("$d")
done
XF=("*.tmp")
with_8k=0; for e in "${EXTRA[@]}"; do [ "$e" = "8k" ] && with_8k=1; done
# The same three patterns export_presets.cfg keeps out of every release.
[ $with_8k = 0 ] && XF+=("*_8k.glb" "*_8k.glb.*" "*_8k_*")
# Full Windows paths, built by cygpath (no hand-typed backslashes: "\$" inside quotes is a literal dollar).
WIN_SRC="$(cygpath -w "$ROOT")"; WIN_DST="$(cygpath -w "$DEST")"
XD=(); for d in "${LEAVE_OUT[@]}"; do XD+=("$(cygpath -w "$ROOT/$d")"); done
XD+=("$(cygpath -w "$DEST/.godot")")  # the mirror's own import cache: never purged
# 1) Everything but the .import/.uid sidecars, deleting what the source no longer has. Robocopy never purges
#    excluded files, so the sidecars Godot made in the copy survive.
MSYS_NO_PATHCONV=1 robocopy "$WIN_SRC" "$WIN_DST" /MIR /XD "${XD[@]}" /XF "${XF[@]}" "*.import" "*.uid" /NFL /NDL /NJH /NJS /NP >/dev/null
rc=$?; [ $rc -ge 8 ] && { echo "mirror copy failed (robocopy $rc)"; exit 2; }
# 2) The source's own sidecars, over the copy's (no purge), unless the copy's is newer (/XO): the first import
#    re-saves some .import files unchanged, and copying the older ones back would only bring the pass back.
#    A sidecar someone changes in the source is newer than the copy's, so it still comes across.
MSYS_NO_PATHCONV=1 robocopy "$WIN_SRC" "$WIN_DST" "*.import" "*.uid" /S /XO /XD "${XD[@]}" /XF "${XF[@]}" /NFL /NDL /NJH /NJS /NP >/dev/null
rc=$?; [ $rc -ge 8 ] && { echo "mirror copy failed (robocopy $rc, sidecars)"; exit 2; }
# Robocopy never purges excluded folders, so remove private ones an older run may have left.
for d in .git campaign; do
  for k in "${LEAVE_OUT[@]}"; do
    if [ "$d" = "$k" ] && [ -d "$DEST/$d" ]; then rm -rf "${DEST:?}/$d"; fi
  done
done
# Test slots: a slot is a folder, and mkdir either makes it or fails, so two runs never take the same one.
SLOTS="${LANTERN_TEST_SLOTS:-8}"
SLOTDIR="$(cygpath -m "${TEMP:-/tmp}")/lantern_test_slots"
MYSLOT=""
take_slot() {
  mkdir -p "$SLOTDIR"
  local said=0 i
  while :; do
    for i in $(seq 1 "$SLOTS"); do
      if mkdir "$SLOTDIR/slot$i" 2>/dev/null; then
        MYSLOT="$SLOTDIR/slot$i"
        echo "$NAME pid $$ since $(date +%H:%M)" > "$MYSLOT/owner"
        return 0
      fi
      # A slot older than 90 minutes belongs to a run that crashed or was killed: free it.
      if [ -n "$(find "$SLOTDIR/slot$i" -maxdepth 0 -mmin +90 2>/dev/null)" ]; then rm -rf "$SLOTDIR/slot$i"; fi
    done
    if [ $said = 0 ]; then
      echo "waiting for a free test slot ($SLOTS run at once on this PC; set LANTERN_TEST_SLOTS to change)" >&2
      said=1
    fi
    sleep 5
  done
}
free_slot() {
  if [ -n "$MYSLOT" ]; then rm -rf "$MYSLOT"; fi
  MYSLOT=""
}
trap free_slot EXIT
# The fingerprint only reads files, so it is taken before the slot: waiting runs don't hold one for it.
mkdir -p "$DEST/.godot"  # a new mirror has none yet, and the log, cache and stamp below live in it
STAMP="$DEST/.godot/lantern_import_fingerprint"
LOG="$DEST/.godot/lantern_import.log"
# --watch-log: a script the last pass failed to parse is compared whole, so fixing it (even in its body) imports.
FP="$(python -I "$ROOT/tools/dev/import_fingerprint.py" "$DEST" "$DEST/.godot/lantern_import_files.json" --prune --watch-log="$LOG" 2>/dev/null || true)"
take_slot
# A class added, renamed or removed since the last pass isn't in the mirror's class cache, and neither a
# skipped nor a plain import pass rebuilds it: scenes then fail with "Identifier not declared". When the
# set of class_name declarations changed, drop the cache and import (the pass writes a fresh one).
CACHE="$DEST/.godot/global_script_class_cache.cfg"
CLASSES_NOW="$(grep -rH --include='*.gd' --exclude-dir=.godot '^class_name ' "$DEST" 2>/dev/null | sort | md5sum | cut -c1-32)"
CLASSES_STAMP="$DEST/.godot/lantern_classes.md5"
if [ ! -f "$CACHE" ] || [ "$(cat "$CLASSES_STAMP" 2>/dev/null)" != "$CLASSES_NOW" ]; then
  rm -f "$CACHE"
  REIMPORT=1
  mkdir -p "$DEST/.godot"
  echo "$CLASSES_NOW" > "$CLASSES_STAMP"
fi
# Import only when something the import pass reads changed (sidecars of deleted files were dropped above).
if [ "$REIMPORT" != 1 ] && [ -n "$FP" ] && [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$FP" ] && [ -d "$DEST/.godot/imported" ]; then
  echo "mirror $NAME: nothing to import changed, import pass skipped (--reimport forces it)" >&2
else
  rm -f "$STAMP"
  t0=$SECONDS
  "$GODOT" --headless --path "$DEST" --import > "$LOG" 2>&1
  rc=$?
  echo "lantern: import pass exit code $rc after $((SECONDS - t0)) s" >> "$LOG"
  echo "mirror $NAME: import pass ran ($((SECONDS - t0)) s)" >&2
  if [ $rc = 0 ] && [ -n "$FP" ]; then
    # Fingerprint again: the pass just wrote .uid/.import files into the copy, and the next run compares
    # against the copy as the import left it (nothing else writes to a private copy meanwhile). Scripts this
    # pass couldn't parse are watched whole until the next pass (with ten people editing, some script nearly
    # always is mid-edit: refusing the stamp for that would make the skip rare).
    FP="$(python -I "$ROOT/tools/dev/import_fingerprint.py" "$DEST" "$DEST/.godot/lantern_import_files.json" --watch-log="$LOG" 2>/dev/null || true)"
    if [ -n "$FP" ]; then echo "$FP" > "$STAMP"; fi
  fi
fi
if [ -n "$SCENE" ]; then
  free_slot  # a windowed scene is looked at, not a batch run: it doesn't hold a slot
  exec "$GODOT" --path "$DEST" "$SCENE" -- "${PASS[@]}"
fi
ARGS=(--headless --path "$DEST" res://tests/run_tests.tscn -- "--profile=test-$NAME")  # each copy its own user data (QA-025)
[ -n "$FILTER" ] && ARGS+=("--filter=$FILTER")
"$GODOT" "${ARGS[@]}"
