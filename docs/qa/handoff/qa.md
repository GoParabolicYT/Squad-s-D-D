# QA handoff (stream: qa)

Story-free by design: this file is committed. Specifics live in the git-ignored `docs/qa/private/`.
Last updated: 2026-12-06 06:21 (kept current by the QA watcher; the final version is written at 08:00 per the stop rule).

## How to read this
One section per item. Each says what it is, where the work is, what is done, the next exact step, how to test it and what not to break.
The rulebook is `docs/qa/audit_rules.json` (sections `phases_11_15_qa`, `story_conformance_and_orders`, `performance_and_rehearsal`).

## 1. Phase 15 P0: fresh-install rehearsal of the published build
- **What:** install the published build on a clean profile, then main menu cabin, host, six joins, day 2's opening, a fight, a rest, save, quit, reload.
- **Where:** `Documents/Lantern Release/status.json` (does not exist yet at 04:50: no green build), `docs/qa/rehearsal_runbook.md`, `tools/qa/soak.ps1` (bots), `tools/qa/rehearsal_matrix.py`.
- **Done:** runbook and bots exist; no build to install yet.
- **Next step:** when `status.json` reports a green build, follow the runbook with the installer instead of a project copy; record each step in `docs/qa/private/rehearsal_runs.json`.
- **Test:** the matrix (`python -I tools/qa/rehearsal_matrix.py`) counts a step PASS only after a live run is recorded.
- **Do not break:** a step is never PASS from the planner's statuses alone.

## 2. Phase 14 P0: full-party soak (DM plus 6) and same positions and facing
- **What:** the 30-minute soak with six bot players over the real network, then a 2-hour soak; every client's checksum of the table (place, facing, height, hit points of heroes and every non-hidden token) must equal the host's.
- **Where:** `tools/qa/soak.ps1 -Minutes 30 -Bots 6 -Tier high -Target net -Scene <map> -Mirror <private copy> -KeepScene`, `tools/qa/soak.gd`, `tools/qa/soak_bot.gd`, report `docs/qa/soak_2026-12-06.md`.
- **Done:** a first 30-minute run (04:04 to 04:40) is NOT valid (bots stopped at 15 minutes because of a tool bug, now fixed; the copy held a half-written file; machine not quiet). Frame-time and memory numbers from the host are in the report with the analysis. The checksum now includes facing and height.
- **06:11 run (in progress at 06:22):** 30 minutes, DM plus 6 bots, `-Combat`, debug binary (includes `StateStore.strict`). All six bots reached "playing", 0 scene commands refused. The machine was NOT quiet (34 Godot processes, 27 of them other chats), so frame times are a loaded-machine reading, not a perf verdict; the same-position-and-facing result is valid regardless. Read `%TEMP%\lantern_soak\out\soak_high.txt` and write `docs/qa/soak_2026-12-06.md`. Watch: object count rises about 550 to 770 a minute in the first 7 minutes (judge the 30-minute slope); one-off "Buffer full, dropping packets" burst on one bot at join.
- **Next step:** a quiet window (windowed Godot closed; proposed 06:00 to 06:40), run it again; then once more after the strict-store opt-in and the vision fix land; add the combat-turn metric (`-Combat`: host time and bytes per turn).
- **Test:** console shows each bot `SAME as the host`; the report says VALID (no startup parse errors).
- **Do not break:** a run with `INVALID` in the verdict must never be quoted as a pass. The debug binary includes `StateStore.strict`: label numbers accordingly.

## 3. Phase 12 P0: glitch sweep
- **What:** z-fighting, shadow acne and peter-panning, light leaks, LOD pops, foliage shimmer, UI overlaps and cut text at 1080p, 1440p, 4K, at 100 % and 150 %.
- **Where:** `tools/qa/run_qa.ps1` (UI tour at two sizes), `ui/theme/cabin/cabin_demo.tscn --shot`, `tools/qa/floating_audit.tscn`.
- **Done:** the UI tour and the floating audit run every hour; the extra sizes and 150 % are not scripted yet.
- **Next step:** extend the tour to 1920x1080 and 2560x1440 at 100 % and 150 % UI scale; render the day 1 to 3 areas with a fixed camera orbit for z-fighting and shadow checks; list findings in the next health report.
- **Test:** the tour prints text-overflow and off-screen counts per size.

## 4. Phase 11: cabin audit against `docs/data/cabin_spec.json`
- **What:** tick C01 to C15 and every detail line with renders (POV and table, High and Low, 1440p) and a code check of sound.
- **Where:** `ui/theme/cabin/` (cabin stream), results to `docs/qa/cabin/` (dated).
- **Done:** a static pass of every C01 to C15 line against the code: `docs/qa/cabin/2026-12-06_0620_static_pass.md` (all have code behind them; to confirm in renders: C05 which emblem, C04 condensation, whether the real menu applies SSAO and fog volume per tier). No renders yet (the screen was reserved for the soak until about 06:50).
- **Next step:** render with `cabin_demo.tscn -- --shot <folder> --tiers high,low --sizes 2560x1440` in a private copy, then write the ticked list.

## 5. Phase 13 P0: independent combat rules oracle
- **What:** `tools/qa/rules_oracle.tscn` re-derives the 5e rules from the SRD tables and compares them with the engine; 0 mismatches wanted.
- **Where:** `tools/qa/rules_oracle.gd`, runner `tools/qa/rules_oracle.ps1`, counts `docs/qa/rules_oracle_counts.json`, detail `docs/qa/private/rules_oracle.txt`, gate row `o`.
- **Done:** written and parse-clean; first run 04:47 gave 5330 checks, 52 mismatches, 15 script errors, mostly harness mistakes (analysed). By 05:30 fixed: death-save roll source, unconscious also prone, auto-crit on paralyzed or unconscious within 5 ft, petrified resists all damage, species ability bonuses for hero sheets. The runner now takes a machine-wide lock (`%TEMP%\lantern_oracle.lock`); five concurrent runs started by other chats between 05:09 and 05:24 shared one copy and none finished.
- **Next step:** re-run ONCE after the pile of runs has gone (one at a time), read `docs/qa/private/rules_oracle.txt`, route each real mismatch to its stream (battle, rules, content, character). Candidate real findings from the first run: a hit with two damage types on a dying hero counts too many death-save failures (battle); one SRD monster's bite differs from the SRD (content); 4 of 5 starter hero sheets have no abilities, armour or weapon (character; certain from the files).

## 6. Standing: story conformance orders (owner order 2026-12-06)
- **What:** the game must follow the story exactly; every enemy built, animated, right. `docs/qa/orders.json` (QO-001 to QO-007), `python -I tools/qa/story_conformance.py`.
- **Done:** 65 open flags at 04:09 (P0 4, P1 20, P2 41). At 05:25: 52 flags, 15 signed off, 37 open (P0 0, P1 12, P2 25); enemy groups placed exactly 13 of 19; enemy tokens without a pose 0; 12 of 12 models complete. QO-001 (pose field) and QO-002 (interiors) verified done; QO-003 has 0 open. The checker was corrected at 05:25 (prop lights count as lights, the map closest to the brief's size is judged, orphaned sign-offs are counted: 0 now).
- **Open by order:** QO-005 12 (mine: visual review of every enemy incl. pose clips), QO-007 22 (NPC tokens still on the plain mini, 75 tokens; interiors chat asked at 05:30 to map tokens to existing models and list the ones needing new models), QO-004 3 (days 4+ outline only).
- **Next step:** re-run the checker every hour, chase open P0 and P1, verify owners' `done` claims; QO-005 after a pose-clip render (needs the screen).

## 7. Assets and the manifest (added 06:21)
- **Done:** `assets/hq/manifest.json` rebuilt: 284 entries, the 91 stale "env_props Blender build" entries are gone. `merge_manifest` (in `tools/qa/asset_quality_check.py`) drops an old entry only when its source is not allowed and a sidecar claims the same id under another source (a clean checkout drops nothing). g2 and g3 NOT re-run yet (they hash files; held back for the soak).
- **Owner to confirm in the morning:** "envprops" was added to `hq.sources` in `tools/qa/asset_quality_rules.json` (models we build ourselves in Blender from CC0 Poly Haven textures). Owner rule 9 says nothing from other sites without his say-so; the orchestrator and QA read "own models" as not covered. Remove the entry if he disagrees.
- **Still open:** two polyhaven assets have no `used_in`: `WoodenChair_01` and `painted_wooden_shelves` (owner of the folder adds it or deletes the folder).
- **Disk:** about 35 GB of idle private copies are listed by `tools/qa/mirror_prune.ps1` (read-only; deleting stays the owner's call). `tools/qa/godot_import.ps1` keeps imports to two at a time.
