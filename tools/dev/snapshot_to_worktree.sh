#!/usr/bin/env bash
# Copy a tested snapshot of the project into the integration git worktree, so commits are made from a tree
# that passed the gate, while helpers keep editing the shared folder.
#
#   tools/dev/snapshot_to_worktree.sh <snapshot dir> <worktree dir> [<live dir>]
#
# <snapshot dir>  a mirror that just passed the full suite (e.g. %TEMP%/lantern_mirrors/orchestrator)
# <worktree dir>  a `git worktree` of this repository (it keeps its own .git file and .godot cache)
# <live dir>      optional: docs/, showcase/ and the repo config files are taken from here instead (they
#                 don't affect tests, and the snapshot's copies may be older)
# Never copies campaign/, world/reference/ or docs/qa/private/ (private, git-ignored).
set -u
SNAP="${1:?snapshot dir}"; WT="${2:?worktree dir}"; LIVE="${3:-}"
[ -e "$WT/.git" ] || { echo "$WT is not a git worktree"; exit 2; }
w() { cygpath -w "$1"; }
XD=("$(w "$SNAP/.git")" "$(w "$SNAP/.godot")" "$(w "$WT/.godot")" "$(w "$SNAP/campaign")" "$(w "$SNAP/showcase")" \
    "$(w "$SNAP/world/reference")" "$(w "$SNAP/docs/qa/private")" "$(w "$WT/showcase")")
MSYS_NO_PATHCONV=1 robocopy "$(w "$SNAP")" "$(w "$WT")" /MIR /XD "${XD[@]}" /XF .git "*.orig" "*.tmp" \
  /NFL /NDL /NJH /NJS /NP >/dev/null
rc=$?; [ $rc -ge 8 ] && { echo "snapshot copy failed (robocopy $rc)"; exit 2; }
if [ -n "$LIVE" ]; then
  for d in docs showcase; do
    MSYS_NO_PATHCONV=1 robocopy "$(w "$LIVE/$d")" "$(w "$WT/$d")" /MIR \
      /XD "$(w "$LIVE/docs/qa/private")" "$(w "$LIVE/showcase/mixamo_local")" /XF "*.tmp" \
      /NFL /NDL /NJH /NJS /NP >/dev/null
    rc=$?; [ $rc -ge 8 ] && { echo "copy of $d failed (robocopy $rc)"; exit 2; }
  done
  for f in .gitignore .gitattributes tools/dev/mirror_test.sh tools/dev/leak_probe.gd tools/dev/snapshot_to_worktree.sh; do
    [ -f "$LIVE/$f" ] && cp -f "$LIVE/$f" "$WT/$f"
  done
fi
echo "snapshot copied into $WT"
