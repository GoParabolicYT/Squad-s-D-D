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
| `hq_manifest_merge.py` | Builds the committed `assets/hq/manifest.json` from the per-folder `asset.json` sidecars (see the asset-quality section). |
| `floating_audit.tscn` | The grounding check (`docs/data/grounding_rules.json`): lists every solid mesh with no support under or beside it, and characters whose lowest toe hangs in the air. See below. |
| `vram_probe.tscn` | GPU texture memory and frame time (p95, p99) of the hero texture sets, 4K versus 8K, on the table demo (all five heroes) and the character-select stage. Needs a window. See below. |
| `soak.ps1` (`soak.tscn`, `soak.gd`) | Performance and soak test of the table (plan item D2-SYS-65): frame-time p95/p99/max, video memory, node and object growth and script errors over 2 to 30 minutes of token moves. See the soak section. |
| `rehearsal_matrix.py` | Dress-rehearsal readiness (plan item D2-SYS-66): joins the private rehearsal steps with the plan's item statuses. Counts only on stdout, detail in the git-ignored `docs/qa/private/`. |
| `story_conformance.py` | Owner order 2026-12-06: does the game follow the story EXACTLY? Joins the story outline, encounter presets, area briefs, built interior scenes and every enemy model's `meta.json` and lists each mismatch as a flag. Counts only to `docs/qa/story_conformance_counts.json` (committed-safe), detail to the git-ignored `docs/qa/private/`. See the story conformance section and `docs/qa/orders.json`. |
| `rules_oracle.ps1` (`rules_oracle.tscn`, `rules_oracle.gd`) | Independent combat rules oracle: re-derives the 5e attack, cover, advantage, damage, death-save, saving-throw and monster-stat rules from the SRD tables and compares them with what the engine does. Gate row "combat rules" must show 0 mismatches. See the oracle section. |
| `godot_import.ps1` | Runs `--headless --import` for a private copy, only 2 at a time on the whole machine (slot files the OS frees). Use it instead of calling Godot `--import` yourself: six imports at once on 2026-12-06 slowed every run and took the disk from 19 GB to 8 GB free in minutes. |
| `mirror_prune.ps1` | Disk hygiene for the private project copies in `%TEMP%\lantern_mirrors` (each carries a 1 to 12 GB import cache; about 235 GB at 05:30 on 2026-12-06 with 18 GB free on C:). Default is a dry run that lists size, hours idle and whether a process still uses each copy; `-Delete` removes only idle, unused copies. Leave `assets\hq` and `*_8k*` out of any copy you make, and delete your own copy when your task is done. |
| `pose_check.tscn` (`pose_check.gd`) | Order QO-005: renders each (monster model, pose) pair the built scenes use (three moments of the clip) and reports a pose that resolves to no clip on its model (the table could not play it either), with how low the body reaches in each frame. Needs a private copy that includes `campaign/monsters`; the job list is made from the built scenes and stays in `docs/qa/private/`. Run: `godot --path <copy> res://tools/qa/pose_check.tscn -- <abs out folder> <abs jobs.json>`. |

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
  judged by its biggest map. Heroes are native 4K until native 8K exports exist (owner decision 2026-12-06): an `_8k` model
  from `tools/upscale_textures.py` is NOT a better version obtainable (no source detail, 4x the memory, git-ignored, slow and
  crashy imports), so a hero below 8K is an INFO line, not a failure; a NATIVE bigger file beside it that the roster does not
  use would FAIL. The table minis stay on the native 4K file; close-up views (character select, sheet) may use an `_8k` copy
  where one exists on that machine and fall back to 4K. A world model with no bigger copy warns. Missing
  normal or roughness maps are WARNs.
- **g2 `assets/hq`, sidecars and manifest.** Each stream that downloads a library folder owns it and writes its own sidecar
  `assets/hq/<source>/<id>/asset.json` (source, id, name, licence, author, resolution, files, sha256, used_in; extra fields are
  welcome), so no two helpers ever edit one file. `assets/hq/manifest.json` is GENERATED from the sidecars by
  `python -I tools/qa/hq_manifest_merge.py <project>` (the gate and `run_qa.ps1` run it first; never hand-edit the manifest).
  Entries already in the manifest are kept, so a clean checkout (the folders are git-ignored) does not wipe it; a sidecar adds
  to them and overrides the same asset. g2 FAILs a folder with no `asset.json` (even if a hand-written manifest entry exists),
  a sidecar whose source/id do not match its folder, a sidecar listing files that are not on disk, an entry missing a required
  field, a CC-BY entry without an author and a line in `ui/theme/credits.json`, and a texture set without albedo, normal,
  roughness (or ARM) and AO. A folder whose files arrived in the last 30 minutes (`grace_minutes`) gets WARNs instead of FAILs.
  `hq_manifest_merge.py --check` only reports whether the manifest is stale; `--migrate` is a one-time helper that writes a
  sidecar for each folder that has only a hand-written manifest entry (never run by the gate).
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

## Performance and soak (the soak test)

`tools/qa/soak.ps1` is the table's frame-time and stability test (plan item D2-SYS-65). It copies the project into a private
folder (never the history or `campaign/`), opens the table demo in a real window, adds extra monsters, and for the whole run moves a
random token every half second, changes hit points every 4 seconds, reveals hidden monsters 40% in, swings the camera slowly and
shows the game's own diagnostics overlay (F3). Once a second it records the frame times and the video memory, object, node and
orphan-node counts and process memory (`soak.gd` writes them to a CSV). A bad frame is reported with its time.

- `./tools/qa/soak.ps1 -Quick` (2 minutes at High, 2560x1440), `-Tier low` (1366x768, 30 fps target), `-Tier both`, `-Minutes 30` (the full soak).
- It needs a window and a quiet machine. Other Godot windows share the GPU: the report counts them and calls its frame times an
  upper bound when there were any. Run one at a time.
- PASS needs: p95 and p99 inside the budgets (High 16.7 and 33.3 ms, Low 33.3 and 50 ms, from `docs/data/art_direction.json`), no script or
  engine error (an in-process `Logger` counts them), no frame over 500 ms, and, on runs of 10 minutes or more, no growth per minute beyond
  50 nodes, 200 objects, 2 orphan nodes, 10 MB of video memory or 10 MB of process memory (a least-squares slope after the first fifth of
  the run). A quick run prints those slopes but does not judge them.
- `-Scene <saved scene file>` measures a real map instead of the sample dungeon: it copies that one file and the model folders it names
  into the private copy, moves the five heroes onto it and removes the files again afterwards. Nothing about a campaign map is written to
  the project or to the report, which holds numbers only.
- `-Target screen` measures the real table screen (`ui/screens/table`: HUD, toolbar, the SubViewport with MSAA 2x and FXAA) as a practice
  table: the closest to what one player sees. `-Target demo` (default) is the lighter table demo.
- `-Bots 6` (the rehearsal size: a DM and six players) hosts a REAL table (`Net.host_online`, a free port) in the measured window and starts that many headless bot players
  (`soak_bot.tscn`, over real UDP; each in its own profile) that join by the invite, take their seats, ready up and then move their own
  hero every second through the real `Store`. The second bot pulls its cable once and must come back to its own seat. When the run
  ends, the host and every bot print an md5 of the party (hero tokens: place and hit points); any difference, a bot that never
  reported, hung, exited with an error or failed to rejoin makes the run FAIL (`desync` in the report). The host keeps a 40 second quiet
  period after the measuring (`SOAK_DRAIN`) so every client has settled before the sums are taken.
- `-KeepScene` keeps the git-ignored `campaign/` folder inside the private copy for the whole run (without it the copy never has `campaign/`, and a
  `-Scene` that names a campaign map is only borrowed for the run). Use it with `-Mirror <folder>` so a long run does not re-import the map each time.
- A hitch (a frame over 33 ms) is printed as `SOAK_HITCH frame_ms script_ms (before) render_cpu_ms (before) gpu_ms (before) after=<action>`: script time
  high with render time near zero means our scripts (or the host handling bot traffic) stalled the frame; high render or GPU time means the renderer did;
  `after=nothing of ours` means no soak action ran in that frame. The report also prints the average cost of each soak action.
- The DTLS handshake error the engine logs once per bot join (`TLS handshake error -30464`) is counted on its own line in the report
  (`dtls_handshake_errors`) and does not fail the verdict; it is a finding for the net owner, not a soak failure.
- A watchdog (30 s after the end of the measuring) quits the run with exit code 2 and a `SOAK_WATCHDOG` line if the summary step ever hangs.
- The report goes to `docs/qa/soak_<date>.md` (`-NoReport` skips it). Exit code 0 = PASS, 1 = FAIL, 2 = could not set up.
- Environment variables for the scene itself are listed at the top of `soak.gd` (`SOAK_SECONDS`, `SOAK_TIER`, `SOAK_SIZE`, `SOAK_GHOULS`,
  `SOAK_VIEW`, `SOAK_SEED`, `SOAK_P95_MS`, `SOAK_P99_MS`, `SOAK_OUT`).

## Dress rehearsal readiness

`python -I tools/qa/rehearsal_matrix.py` joins `docs/qa/private/rehearsal_steps.json` (the scripted day 2 and 3 run as steps, each with the plan
item ids it needs; private, git-ignored) with `campaign/plan/days_1_3.json` and prints one line of counts: steps BUILT (every required item
done: the step can be tried), PARTIAL, NOT BUILT, and the number of distinct blocking items; `--counts` prints the same as JSON, `--ids`
lists each step's blocking item ids (no names). The detail (step titles, item names, owners, what each live run must show) goes only to
`docs/qa/private/rehearsal_matrix.md`. A step becomes PASS only when a live run is recorded in `docs/qa/private/rehearsal_runs.json`
(`[{"step": 3, "run": "loopback", "result": "PASS", "note": ""}]`); the planner's statuses alone never make one.

## Story conformance (owner order 2026-12-06)

The owner's order: the game follows the story given EXACTLY, start to finish: every level and area matches its story scene (the enemies in it, how many,
what they are doing, the themes, the environment), and every enemy has its model, properly animated, and looks right.
`python -I tools/qa/story_conformance.py` reads the git-ignored `campaign/` data (outline, encounter presets, area briefs, interior index and scenes,
`monsters/*/meta.json`, `token_models.json`) and lists every mismatch as a flag with a code, a severity and a place:

- Severity: day 2 content = **P0** (played at 15:00 on 2026-12-06), day 3 and every model check = **P1**, day 1 recap and later days = **P2**.
- Codes: `AREA-MISSING`, `MAP-FILE`, `MAP-ENV`, `MAP-SIZE` (25% tolerance), `MAP-LIGHT`, `MAP-PROPS`, `ENC-NOT-PLACED/FEWER/MORE/HIDDEN/STATS/MODEL/UNPLANNED`,
  `TOKEN-POSE` (a token named for an activity but with no `pose` field), `NPC-PLACEHOLDER`, `MODEL-FILE/IMPORT/META/CLIPS/GROUND/TEX/TRIS/MAPPING/VISUAL`, `DAY-OUTLINE`.
- A flag is signed off in `docs/qa/private/story_reviews.json` (`[{key, status: accepted|fixed, by, note, at}]`; a visual review of a model is
  `{kind: "visual", monster: "monster_NN", status, by, note}`). A flag with a review does not count as open.
- Outputs: `docs/qa/story_conformance_counts.json` (integers only: safe to commit), `docs/qa/private/story_conformance.json` (full detail),
  `docs/qa/private/orders_detail.json` (open flags per order, with the story specifics each owner needs). `--counts` prints the counts without writing files.
- Exit code 0 = no open P0 or P1 flag, 1 = open, 2 = no `campaign/` folder (only the live project folder has it).
- `docs/qa/orders.json` lists the orders QA issued to each stream (owner, priority, deadline, codes, instructions, acceptance, status, evidence). Owners set
  their order to `done` and fill `evidence`; QA verifies and sets `verified`. The gate row `s` reports the counts (WARN while any P0 or P1 flag is open).

## Combat rules oracle

`./tools/qa/rules_oracle.ps1` copies the project to a private folder, imports it and runs `rules_oracle.tscn` headless (`-Counts` for the gate: one line of
counts). **Start it once and wait.** Every run shares one private copy, one import cache and one output file, so it takes a machine-wide lock
(`%TEMP%\lantern_oracle.lock`, an exclusive file the OS frees when the process ends): a second caller waits for the first (`-LockWaitMinutes`, default 15)
instead of racing it. Without the lock, five runs started within 15 minutes on 2026-12-06 imported into the same folder at once and none finished. The
first import after other chats changed many files takes minutes under load; after that a run is about 10 seconds. Do not start a second copy because the
first one is quiet. The full output goes to the git-ignored `docs/qa/private/rules_oracle.txt` and the integers to `docs/qa/rules_oracle_counts.json`; gate row `o`
reads that file. The oracle is a second, independent
implementation of the 5e rules the table relies on, written from the SRD tables, not from the engine's code. It builds its own state store, then
compares what the engine does with what the SRD says for: attack rolls (every armour class, bonus, natural roll and crit range), cover, advantage and
disadvantage (dice and the condition table), hit points, temporary hit points, healing, massive damage, resistance and vulnerability, concentration DCs,
death saves (including damage at 0 hit points, critical hits and several damage types in one hit), saving throws (DC grid, half damage, auto-fail
conditions), the damage defences of every monster in the compendium, every monster's hit points, armour class, save bonuses, attack bonus and damage text
against its formula, and the heroes' armour, weapon and class proficiency tables. Output lines: `ORACLE_SECTION`, `ORACLE_MISMATCH` (each tagged with
its stream: battle, rules, content, character), `ORACLE_NOTE`, `ORACLE_SUMMARY`, `ORACLE_VERDICT`. Exit code 0 = no mismatch, 1 = at least one.
A mismatch is reported to the stream that owns it; the gate row "combat rules" must reach 0 mismatches.

## Rule: private copies exclude by full path

A bare name in `robocopy /XD campaign` skips **every** folder called `campaign`, including the game's own
`core/campaign/` code, and the copy then fails to compile ("Could not find type CampaignSession"). Always exclude
folders by their full path.

## Atomic writes (project rule 13, 2026-12-06)
Shared files are written to a temp file outside the tree and renamed into place, so a reader or `git add -A` never sees a half-written file.
- Atomic: `story_conformance.py` (counts, full detail, orders detail), `hq_manifest_merge.py` (manifest.json), `asset_quality_check.py` (the g3 results file).
- NOT yet atomic (single small writes of generated reports, low risk): `rehearsal_matrix.py`, `story_coverage.py`, `phase_gate_checks.py`, the Poly Haven API cache in `asset_quality_check.py`, `rules_oracle.ps1` (counts file), `run_qa.ps1` (the hourly summary files).
- Never open or import the live project with Godot: `godot_import.ps1` refuses folders outside `%TEMP%` unless `-AllowLive`.
- Manifest merge: an old manifest entry is dropped only when its source is not an allowed source and a sidecar now claims the same id under another source. A clean checkout (no sidecars) drops nothing.

