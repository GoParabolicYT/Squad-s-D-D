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
| `asset_quality_check.py` | The owner's rule 9 (`docs/data/asset_quality.json`, only the highest-quality assets). Rows g1 to g3 in the gate and in the hourly watch. See below. |
| `floating_audit.tscn` | The grounding check (`docs/data/grounding_rules.json`): lists every solid mesh with no support under or beside it, and characters whose lowest toe hangs in the air. See below. |
| `vram_probe.tscn` | GPU texture memory and frame time (p95, p99) of the hero texture sets, 4K versus 8K, on the table demo (all five heroes) and the character-select stage. Needs a window. See below. |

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

## Rule: only the highest-quality assets (the asset-quality check)

`python -I tools/qa/asset_quality_check.py <project root> [results.json] [--online] [--mode=warn] [--selftest]`. Reads image
headers and the texture table inside GLB models (no Godot, no Pillow). Where each role applies and which sizes count is in
`tools/qa/asset_quality_rules.json`; the rule itself is `docs/data/asset_quality.json`.

- **g1 textures and models.** The owner's caps (`docs/data/asset_quality.json` `owner_caps`): **8K for the heroes** (exactly 8K),
  **4K at most for the game world** (2K is the floor, 4K the aim; cabin, dice, table, interiors, library props), **2K at most for NPCs
  and monsters**, and everything must run well on an 8 GB GPU at the High tier. Use the best available UP TO the cap: below it
  when something better was obtainable FAILs, above the cap FAILs too (a 8K world texture costs 4x the GPU memory of 4K for no
  visible gain). The cap is judged on the short side, so Poly Haven's non-square "4k" scans (4096x5076) are fine. A model is
  judged by its biggest map. A hero below 8K FAILs: if an `_8k` copy sits next to it unused the message names it (note that those
  copies are upscales from `tools/upscale_textures.py`, git-ignored, so other PCs will not have them until they ship); if there
  is none, it says to ask for a native 8K export or make an upscaled one. A world model with no bigger copy warns. Missing
  normal or roughness maps are WARNs.
- **g2 `assets/hq/manifest.json`.** Every folder under `assets/hq/<source>/<id>/` needs a manifest entry (source, id, name,
  licence, resolution, files, sha256, used_in); CC-BY entries need an author and a credit line in `ui/theme/credits.json`; a
  library texture set needs albedo, normal, roughness (or an ARM pack) and AO. A folder whose files arrived in the last 30
  minutes (`grace_minutes`) gets WARNs instead of FAILs, because a download or the manifest update may still be under way.
- **g3 Poly Haven.** With `--online`, every Poly Haven asset (listed in the manifest or just on disk) is compared with the
  best resolution up to the cap of its role (`min(what `https://api.polyhaven.com/files/<id>` offers, the cap)`; the
  manifest entry's optional `role` is `world` when absent): imported below that without a `lower_resolution_reason` in the
  manifest is a FAIL, imported above the cap is a FAIL. Only the asset id is sent, one GET each, cached for 24 hours in the temp folder.
- Data maps the code reads (world biome and region images) are not surfaces and are not size-checked (role `data`).
- Hourly: `run_qa.ps1` and `phase_gate.sh` both run it. `LANTERN_AQ_MODE=warn` turns its FAILs into WARNs, only for a rule's first days.

## Rule: nothing solid floats (the floating audit)

Written down in `docs/data/grounding_rules.json`; every chat follows it. `floating_audit.tscn` loads 3D scenes, casts rays
down (and sideways, for wall-mounted things) from each solid mesh against every other mesh, and prints:

- `FLOATING <target> <node path> gap=<m> ...` - the lowest point is more than 2 cm above what should hold it, or nothing is under it;
- `SUNK <target> <node path> sink=<m>` - buried deeper than 15 cm (clipping);
- `FEET <target> <skeleton path> ...` - a character's lowest toe bone is more than 8 cm above the ground (a bone is not the sole, so this is looser).

```
AUDIT_TARGETS=menu,showcase AUDIT_OUT=<folder> bash tools/dev/mirror_test.sh <name> --with=assets,world,showcase --scene=res://tools/qa/floating_audit.tscn
```

`AUDIT_TARGETS` is a comma list of `menu`, `showcase` or any `res://...tscn`. A node (or any ancestor) with meta `floats` is
skipped: that is how the owner or the DM allows magic or flying things (`node.set_meta("floats", "<reason>")`). Particles,
glows, lights, fog, water, sky and big ground meshes are not audited as objects (the ground still counts as a support).
The first run in a fresh copy imports every asset and can take several minutes; later runs reuse the copy.

## Measuring the heroes' GPU cost (the VRAM probe)

Rule 9 wants 8K heroes AND a game that runs well on an 8 GB GPU at the High tier (`docs/data/asset_quality.json`). This probe
puts numbers on that. It opens a window, so run it on a private copy, one run at a time (other Godot windows on the same GPU
distort the frame times):

    PROBE_TARGET=table PROBE_8K=1 PROBE_QUALITY=high Godot --path <copy> --resolution 2560x1440 res://tools/qa/vram_probe.tscn -- --profile=test-qa

`PROBE_TARGET` is `table` (the table demo, all five heroes) or `showcase` (the character-select stage); `PROBE_8K=1` uses
`<model>_8k.glb` where it exists, `0` the 4K models the roster names. It prints one `PROBE ...` line with
`texture_mb` (`Performance.RENDER_TEXTURE_MEM_USED`), `vram_mb` (`RENDER_VIDEO_MEM_USED`), and the frame-time average, p95,
p99 and max with vsync off. The gate in `art_direction.json` is p95 <= 16.7 ms and p99 <= 33.3 ms. It changes no project
file: the roster swap happens in memory. The window size it printed is the real one (a screen smaller than the request wins).

## Rule: private copies exclude by full path

A bare name in `robocopy /XD campaign` skips **every** folder called `campaign`, including the game's own
`core/campaign/` code, and the copy then fails to compile ("Could not find type CampaignSession"). Always exclude
folders by their full path.
