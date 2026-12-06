#!/usr/bin/env bash
# Run Lantern's tests in a private copy of the project, so several people (or helpers) can test at once
# without fighting over the shared .godot/ import cache.
#
#   tools/dev/mirror_test.sh <name> [--filter=<text>] [--with=<dir>[,<dir>...]] [--scene=<res://path.tscn> -- <args>]
#
# <name>     your own mirror folder (e.g. "vault"); it's reused, so later runs only re-import what changed.
# --with     extra top-level folders to copy (assets, showcase, world are left out by default: they're big).
#            campaign/ (the DM's private story) is copied only with --with=campaign, for spoiler-isolated work.
# --scene    run that scene instead of the tests (windowed, for screenshots); everything after "--" goes to it.
# The mirror lives in $LANTERN_MIRRORS (default: the system temp folder) and never holds .git/, and holds
# campaign/ only when asked; a copy left by an older run is removed. Tests run with --profile=test-<name>, so
# parallel copies never share settings, logs or crash markers.
#
# Editing this file while someone runs it can break their run (bash reads scripts as it goes): write the
# new version to a temp file and move it over this one.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NAME="${1:?give your mirror a name}"; shift
# Godot: $LANTERN_GODOT, else the console build in the usual place under your user profile.
GODOT="${LANTERN_GODOT:-$(cygpath -m "${USERPROFILE:-$HOME}")/Desktop/Game Design/_Godot/Godot_v4.7.2-stable_win64_console.exe}"
[ -f "$GODOT" ] || { echo "Godot not found at $GODOT: set LANTERN_GODOT to your Godot 4.7.2 console exe."; exit 2; }
BASE="${LANTERN_MIRRORS:-$(cygpath -m "${TEMP:-/tmp}")/lantern_mirrors}"
DEST="$BASE/$NAME"
FILTER=""; WITH=""; SCENE=""; PASS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --filter=*) FILTER="${1#--filter=}";;
    --with=*) WITH="${1#--with=}";;
    --scene=*) SCENE="${1#--scene=}";;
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
# Full Windows paths, built by cygpath (no hand-typed backslashes: "\$" inside quotes is a literal dollar).
WIN_SRC="$(cygpath -w "$ROOT")"; WIN_DST="$(cygpath -w "$DEST")"
XD=(); for d in "${LEAVE_OUT[@]}"; do XD+=("$(cygpath -w "$ROOT/$d")"); done
XD+=("$(cygpath -w "$DEST/.godot")")  # the mirror's own import cache: never purged
MSYS_NO_PATHCONV=1 robocopy "$WIN_SRC" "$WIN_DST" /MIR /XD "${XD[@]}" /XF "*.tmp" /NFL /NDL /NJH /NJS /NP >/dev/null
rc=$?; [ $rc -ge 8 ] && { echo "mirror copy failed (robocopy $rc)"; exit 2; }
# Robocopy never purges excluded folders, so remove private ones an older run may have left.
for d in .git campaign; do
  for k in "${LEAVE_OUT[@]}"; do
    if [ "$d" = "$k" ] && [ -d "$DEST/$d" ]; then rm -rf "${DEST:?}/$d"; fi
  done
done
"$GODOT" --headless --path "$DEST" --import >/dev/null 2>&1
if [ -n "$SCENE" ]; then
  exec "$GODOT" --path "$DEST" "$SCENE" -- "${PASS[@]}"
fi
ARGS=(--headless --path "$DEST" res://tests/run_tests.tscn -- "--profile=test-$NAME")  # each copy its own user data (QA-025)
[ -n "$FILTER" ] && ARGS+=("--filter=$FILTER")
"$GODOT" "${ARGS[@]}"
