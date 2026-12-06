# tools/qa: the QA watcher's tools

Everything here works on a **private copy** of the project, never on the shared folder, so it is safe to run while
other sessions are editing. Reports go in `docs/qa/`; the rules the watcher follows are in `docs/qa/audit_rules.json`.

| Tool | What it does |
|---|---|
| `run_qa.ps1` | Copies the project, runs the tests, boots the app (errors and leaks), loads every script, scene and shader (`load_all`), and screenshots every screen at 1366x768 and 3840x2160 (`ui_tour`) with off-screen and text-overflow checks. Output: `%TEMP%\lantern_qa\out\`. |
| `phase_gate.sh <label> [--skip-tests]` | The non-visual gate: tests and boot **with assets and world** in the copy (`a0` proves `assets/audio/audio_catalog.json` arrived), code map, JSON, repo hygiene, path length, LFS quota, story coverage. Writes `docs/qa/gate_<label>_<date>.md`. |
| `phase_gate_checks.py` | The parts of the gate that need no Godot. |
| `story_coverage.py` | Counts how much of the DM's story is built. Writes counts only, to the git-ignored `docs/qa/private/`. |
| `ui_tour.gd`, `load_all.gd` | The scenes `run_qa.ps1` runs inside the real app. |
| `glb_double_sided.py` | Makes character cloth visible from both sides (see below). |

## Rule: character models must be double-sided

The character models are single-mesh, single-material GLBs. Capes, cloaks and tabards are part of that mesh and
are one-sided, so seen from the culled side they vanish and the character looks see-through. Every character
GLB the game loads therefore needs `doubleSided: true` on its base-colour material.

- Apply it: `python -I tools/qa/glb_double_sided.py assets/characters/<hero>/<model>.glb`
- Check only (changes nothing): add `--check`. It must report nothing to change for every character GLB.
- **After any rebuild or re-export of a character GLB (for example `tools/glb_edit.py`), run it again.** A rebuild
  writes new materials and silently brings the see-through cape back.
- It rewrites only the GLB's JSON chunk (the binary data is copied byte for byte), through a temporary file, so a
  failed run cannot leave a half-written model. Unlit materials and materials without a base-colour texture are left alone.

## Rule: private copies exclude by full path

A bare name in `robocopy /XD campaign` skips **every** folder called `campaign`, including the game's own
`core/campaign/` code, and the copy then fails to compile ("Could not find type CampaignSession"). Always exclude
folders by their full path.
