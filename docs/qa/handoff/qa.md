# QA handoff (stream: qa)

Story-free by design: this file is committed. Specifics live in the git-ignored `docs/qa/private/`.
Last updated: 2026-12-06 07:45 machine clock (QA stops all interactive work at 08:00 on the owner's order; this is the final version unless the owner or the orchestrator resumes QA).

## How to read this
One section per item. Each says what it is, where the work is, what is done, the next exact step, how to test it and what not to break.
The rulebook is `docs/qa/audit_rules.json` (sections `phases_11_15_qa`, `story_conformance_and_orders`, `performance_and_rehearsal`). The orders for the other streams are `docs/qa/orders.json` (QO-001 to QO-007).

## 0. First things for the morning (owner or orchestrator)
1. **The hourly QA task is still scheduled.** QA could not pause it (the permission system refused QA's attempt, and QA did not work around that). The next run starts about 08:03, i.e. inside the 08:00 to 10:00 credit-saving window. Whoever may pause it: `lantern-qa-every-2-hours` in the scheduled tasks list (it runs hourly in spite of the name). If it runs anyway it does the usual audit and writes `docs/qa/<date>_<time>_*.md`.
2. **Owner decisions waiting** (QA cannot decide these):
   - "envprops" was added as an allowed source in `tools/qa/asset_quality_rules.json` (models built in Blender from CC0 Poly Haven textures). Rule 9 says nothing from other sites without the owner's say-so. Delete the entry if he disagrees; QA then lists the 108 affected assets.
   - Delete idle private copies? `tools/qa/mirror_prune.ps1` lists about 35 GB (read-only; deleting stays the owner's call). Disk was 113 GB free at 07:41 (the orchestrator's alert at 06:50 was 25 GB; the project's threshold is 40 GB).
   - Three model looks (private detail in `docs/qa/private/enemy_visual_review_0727.md`): a colour that reads as a mistake (monster_11), one boss that looks like a different creature kind than expected (monster_03), one size-category question (monster_05: Medium token matches one stat block, Large would match another).
   - Whether the Graphics chat may read the campaign folder (it asked; the owner's firewall lift was given to QA only).
3. **The phase 15 fresh-install rehearsal cannot start**: `Documents/Lantern Release/status.json` said `red` at 07:05 ("the installed game failed its smoke test", log `logs/cycle_2026-12-06_0705.log`). Fix that first (release stream), then section 1.

## 1. Phase 15 P0: fresh-install rehearsal of the published build
- **What:** install the published build on a clean profile, then main menu cabin, host, six joins, day 2's opening, a fight, a rest, save, quit, reload.
- **Where:** `Documents/Lantern Release/status.json`, `docs/qa/rehearsal_runbook.md`, `tools/qa/soak.ps1` (bots), `tools/qa/rehearsal_matrix.py`.
- **Done:** runbook and bots exist; no green build to install (red at 07:05).
- **Next step:** when `status.json` says green, follow the runbook with the installer instead of a project copy; record each step in `docs/qa/private/rehearsal_runs.json`.
- **Test:** the matrix (`python -I tools/qa/rehearsal_matrix.py`) counts a step PASS only after a live run is recorded.
- **Do not break:** a step is never PASS from the planner's statuses alone.

## 2. Phase 14 P0: full-party soak (DM plus 6) and same positions and facing
- **Done (the 06:11 to 06:42 run):** 30 minutes, DM plus 6 bots over the real network, with combat. Full write-up: `docs/qa/soak_2026-12-06.md`, section "QA analysis of the 06:42 run".
  - **Sync: PASS.** Every client's checksum of the table (place, facing, height, hit points) equalled the host's. The run is VALID for that.
  - **Performance: not a clean verdict.** The machine was not quiet (34 Godot processes, 27 from other chats). Frame time p95 and p99 are a loaded-machine reading; one 2101 ms stretch has an unproven cause.
  - **Memory:** the per-minute object and memory slope is in the report for the net stream; combat ran 168 turns for 55.8 MB; 61 % of the combat commands were refused (reason in the report).
  - **Binary:** the copy ran with `StateStore.strict` OFF (it is opt-in via `--strict-store` now); the report and `tools/qa/soak.ps1` say so.
- **Next step:** a quiet window (close windowed Godot, other chats stopped): run again with `tools/qa/soak.ps1 -Minutes 30 -Bots 6 -Tier high -Target net -Scene <map> -Mirror <private copy> -KeepScene -Combat`; then once more after the strict-store opt-in and the vision fix land; then the 2-hour soak.
- **Test:** console shows each bot `SAME as the host`; the report says VALID.
- **Do not break:** a run with `INVALID` in the verdict must never be quoted as a pass; a loaded-machine frame-time reading must not be quoted as the perf result.

## 3. Phase 12 P0: glitch sweep
- **UI part: done by the restyle chat** (`docs/qa/private/ui_sweep_0717.md`): 1080p and 1440p at 100 % and 150 %, 4K for fit counts; text cut off 0 on every screen. Fixed: DM toolbar row off the right edge at 150 %; the DM Table panel; Tab focus gaps on the join box and lobby. **Still open:** the DM's first-visit help tour card stays on screen after leaving the table (`ui/help/help_layer.gd`, sent to the orchestrator); the Characters screen has focus gaps (2 per capture, 8 in the 07:26 set); the first Join visit in the tour still shows the loading screen (tour order, real impact unconfirmed).
- **3D part: NOT done:** z-fighting, shadow acne and peter-panning, light leaks, LOD pops, foliage shimmer. Next step: render the day 1 to 3 areas with a fixed camera orbit in a private copy (`tools/qa/floating_audit.tscn` runs hourly and covers floating props only).
- **Area walks** (QO-006, by the interiors chat, `docs/qa/private/area_walks/*.jpg` and `area_walks_*.md`): layout, hidden tokens (0 visible to players), fog and labels judged; surfaces, hero art and audio were not (no assets in the copy). QA judgement on one: the inn interior reads warm but dim; the brief says bright indoors (interiors asked to raise it a little).

## 4. Phase 11: cabin audit against `docs/data/cabin_spec.json`
- **What:** tick C01 to C15 and every detail line with renders (POV and table, High and Low, 1440p) and a code check of sound.
- **Where:** `ui/theme/cabin/` (cabin stream), results to `docs/qa/cabin/` (dated), pictures `docs/qa/private/cabin_0740/` (JPG).
- **Done:** static pass `docs/qa/cabin/2026-12-06_0620_static_pass.md`, then the render pass `docs/qa/cabin/2026-12-06_0740_render_pass.md` (six stills: room, mid-glide, table at High and Low, 2560x1440, in the private copy `qa_models`; live folder never opened). Looks right: C01 setting, C03 candles (look), C04 window, C06 mountains, C09 table contents, C13 fireplace, C15 life. Partial: C07 castle (lit windows, no readable castle), C14 coffee (needs a close-up). Owner to confirm: C05 (the cabin draws a glowing runic circle; the project has no `config/icon`, so it cannot be compared with "the Lantern emblem"). Not verified: C02 same table as the dice screen, C08 glide timing. **Not done: listening (C10 to C12), `--perf`, `--menu`.**
- **Findings for the cabin stream:** P2 High-tier outside trees look like flat pale cut-outs in the glide frame (Low is better; the detail list wants dark trunks with orange and red leaves); P2 cabin build at High took 9.8 s with a 4.4 s longest frame (loaded machine, cold cache: re-measure with `-- --perf` on a quiet machine); P3 room framing differs between High and Low; P3 one candle at the map's edge may not stand on the table.
- **Next step:** listening pass `cabin_demo.tscn -- --listen <folder> --seconds 60` with `--write-movie`; `-- --perf --size 2560x1440` and `-- --menu --shot <folder>` on a quiet machine; a coffee close-up; look for the pet. Use an already-imported private copy (disk alert) and JPG.

## 5. Phase 13 P0: independent combat rules oracle
- **Done:** `tools/qa/rules_oracle.gd` re-derives the 5e rules from the SRD tables and compares them with the engine. Latest run (07:24): **5508 checks, 0 mismatches**, 3 notes, 0 harness failures, 0 script errors. Counts: `docs/qa/rules_oracle_counts.json`; detail `docs/qa/private/rules_oracle.txt`; gate row `o`.
- **Run it:** `./tools/qa/rules_oracle.ps1` (waits for the machine-wide lock `%TEMP%\lantern_oracle.lock`; one run at a time). After a change to only the oracle's own script, `-SkipImport` copies just the two oracle files into the private copy and runs in seconds; after anything else changed, run without it (import takes 1 to 8 minutes).
- **Do not break:** never run it against the live folder; never run more than one at a time; a mismatch is routed to the stream that owns the rule (battle, rules, content, character), not "fixed" in the oracle unless the oracle is wrong.

## 6. Standing: story conformance orders (owner order 2026-12-06)
- **What:** the game must follow the story exactly; every enemy built, animated and right. `docs/qa/orders.json`, `python -I tools/qa/story_conformance.py` (counts only: `--counts`; detail in `docs/qa/private/`).
- **At 07:43:** 47 flags, 18 signed off, 29 open (P0 0, P1 4, P2 25). Enemy groups placed exactly 15 of 24; enemy tokens without a pose 0; 16 of 16 enemy models complete; NPC tokens still on the plain mini 75 (none on a library model).
- **Open by order:** QO-007 22 (NPC tokens; needs models for 75 townsfolk tokens, the largest remaining job), QO-005 4 (monster_02, 06, 11 and 28 visual flags), QO-004 3 (the days after day 3 are outline only); QO-001, QO-002 (closed 07:46), QO-003, QO-006 0.
- **Carried to battle (not a checker flag):** the preset extra for the ghast leader in the first day-2 encounter still has look monster_01, so a DM-spawned leader comes out on the ghoul model; set it to monster_28. Interiors already keeps the placed token on monster_28 and told the orchestrator.
- **QO-005:** 12 of 16 enemy models signed off after a pose and scale pass (64 standard clips rendered in a private copy, contact sheets looked at). The four open: one pose clip (monster_02), a death that leaves a hovering speck (monster_06), a coat colour (monster_11), a walk loop that pops 9.4 cm (monster_28). **Not done for any model: a look inside a table scene.** Detail: `docs/qa/private/enemy_visual_review_0727.md`, `docs/qa/private/story_reviews.json`.
- **Shared findings for the monsters stream (P2):** attack clips of 2.4 to 3.2 s are long for rounds of 12 to 18 enemies (speed playback up about 1.5x or trim to 1.2 to 1.6 s); several walk loops pop 5 to 9 cm at the seam.
- **Landed 07:22 by the table stream, NOT re-checked by QA:** outdoor and village maps without an image now draw `EnvGround` (4K ground, water, cover scatters) with dense tall-grass clumps 0.95 to 1.45 m high (7 per m2, meant to hide a Small token); also the table half of QO-001 (`test_token_view_pose` 2/2: a posed monster plays its pose, sinks at most 5 cm, stands up in a fight). Next step: in an already-imported copy, render one outdoor map and judge that the grass hides a Small token but not a Medium one (cover rule) and that a posed monster sits and stands.
- **Checker improvement (optional, QA):** `tools/qa/story_conformance.py` counts a preset's `groups` only (lines about 164, 210, 253), not its `extras` (waves, leaders and variants the DM adds later, `encounter_presets.gd`). So an extra the builder placed (checked 07:42: an extra labelled as a leader in one preset, one labelled as a couple of thugs in another) shows as ENC-UNPLANNED and needs a one-line review. Counting extras as allowed extra tokens would remove those reviews; do it with a test, in a copy.
- **Next step:** re-run the checker every hour, chase open P1, verify owners' `done` claims against the checker (not their word).

## 7. Assets and the manifest
- **Done:** `assets/hq/manifest.json` rebuilt: 284 entries (108 envprops, 176 polyhaven), generated by `python -I tools/qa/hq_manifest_merge.py .` (never hand-edit). It drops an old entry only when its source is not allowed and a sidecar claims the same id under another source. Written atomically.
- **g2 and g3 re-run 06:50:** g3 (rule 9: use the highest resolution up to the caps) lists **97 Poly Haven assets imported at 2K where 4K is available** (10 textures, 87 models): `docs/qa/asset_g3_2k_list.md` (QA-048). Textures matter most (surfaces on walls and floors); a small prop never seen close can carry a `lower_resolution_reason` in its own `asset.json`. Owner of each folder re-imports at 4K or writes the reason.
- **Still open:** two polyhaven assets have no `used_in`: `WoodenChair_01` and `painted_wooden_shelves` (the folder's owner adds it or deletes the folder).
- **Disk:** see section 0. `tools/qa/godot_import.ps1` keeps imports to two at a time and refuses live paths (rule 13).

## 8. Tools and rules QA added or changed this session
- **Atomic writes (project rule 13):** `tools/qa/asset_quality_check.py` (`write_atomic`), `hq_manifest_merge.py`, `story_conformance.py` now write their shared outputs through a temp file and rename; the list of atomic and non-atomic tools is in `tools/qa/README.md`.
- **Status writing rule for orders:** an order's `status` changes only by QA after the checker agrees; owners write `status_note`.
- **Never import or open the live folder with Godot.** Use a private copy under `%TEMP%\lantern_mirrors\`.
- **QA's private copies:** `qa_models` (soak, poses, cabin), `oracle`. They are safe to delete when disk is short (the next run recreates them, then needs a full import).
