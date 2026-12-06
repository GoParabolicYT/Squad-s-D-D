# Handoff index (pause of 2026-12-06)

Every stream writes its own `docs/qa/handoff/<stream>.md` (story items: `campaign/plan/handoff/<stream>.md`, private) when it stops. The orchestrator keeps this index: one line per stream with its top open item. Resume order: days 1-3 items first, then phases 11-15 in `docs/data/phases_11_15.json`.

| Stream | Handoff file | Status | Top open item |
|---|---|---|---|
| help (setup) | help_setup.md | finished | fix_it topics flip to "ready" when net's doctor cases go live |
| help (heroes) | help_heroes.md | finished | name the Save / Back up / Keep a copy buttons once they exist |
| help (table, world) | help_table.md | finished | teleport and Undo/Redo-button topics flip to "ready" when those land |
| ui_shell (mirror skip, host probe) | ui_shell.md | stopped | D2-UI-01 widths; the owner's 2-click host decision |
| planner: days 5-6 | campaign/plan/_build/later/d5_6.json | finished | 166 items, 2 block play, 20 questions |
| planner: rest of world | campaign/plan/_build/later/rest.json | finished | 152 items, 33 questions |
| planner: later enemies | campaign/plan/handoff/enemies.md | finished | ~83 new enemy models (owner question Q09: credit budget); token portraits 0/58, unowned |
| help (combat, dice) | help_combat.md | finished | AI-panel bugs sent to monster_ai; six "coming" dice topics |
| ui_shell (delete, undo) | ui_shell.md | complete 06:33: Delete + Undo/Redo 25 steps (UNDO_DEPTH 06:18, test_undo_depth 8 tests) | native-pixel CinematicView landed 06:29; build label via AppInfo.summary() |
| release | release.md | finished 05:35 | campaign models in the installed game need the lines in release.md (sent to table, battle, monster_ai) |

## Waiting for the owner

- The hourly QA scheduled task (lantern-qa-every-2-hours) is still active after the 08:00 stop: QA was not permitted to pause it, so it needs the owner to pause it in the Scheduled tasks list (next run ~08:03).
- Sign in the GitHub CLI so the public download link goes live (the publish cycle uploads automatically once `gh auth status` passes).
- Shared test-copy prune: `tools/qa/mirror_prune.ps1` (read-only by default) lists idle copies (~35 GB at 05:36). Nobody deletes another chat's copy without the owner.
- Import limiter for all test copies (QA's `tools/qa/godot_import.ps1`, 2 imports at a time) to stop the disk and CPU swings: switch `tools/dev/mirror_test.sh` to it after the pause.
- Meshy budget: about 83 more enemy models for days 4-7 (planner Q09) and the named NPCs for days 2-3 (QO-007).
- 2-click Host (an inline story chip instead of the story question): ui_shell's proposal.
- Own-made models as an asset source: QA added "envprops" to hq.sources in tools/qa/asset_quality_rules.json (env_props' own CC0 Blender models built from Poly Haven textures; not downloads). Confirm, or remove that one line.
- Asset quality g3: about 200 world Poly Haven assets at 2K where 4K exists (needs downloads, so only with disk room).
