# Handoff index (pause of 2026-12-06)

Every stream writes its own `docs/qa/handoff/<stream>.md` (story items: `campaign/plan/handoff/<stream>.md`, private) when it stops. The orchestrator keeps this index: one line per stream with its top open item. Resume order: days 1-3 items first, then phases 11-15 in `docs/data/phases_11_15.json`.

## First things on resume

1. **Fresh-install rehearsal (Phase 15)** on the newest green build in `Documents\Lantern Release` (QA's handoff, sections 0-1): install, host, join from a second PC, play a scene, quit, reinstall over it.
2. **Live test with the DM pack:** Host > Campaigns > "Load DM campaign pack..." with `Documents\Lantern Release\For the DM only (private)\Lantern_DM_Pack_2026-12-06.lanterndm`, then day 2's first scene.
3. **Days 1-3 open P1s:** 3 enemy looks (monster_02 pose clip, monster_06 death speck, monster_11 coat colour, an owner decision), the inn on screen, the great hall re-walk (interiors).

## Streams

| Stream | Handoff file | Status | Top open item |
|---|---|---|---|
| net (kept to 09:45) | net.md | running: 08:00 batches T9/T11/player history keep | report after batch 2; then cycle 6 ships it |
| perf (kept to 09:45) | perf.md | running | PERF-018 exit-leak fix landed 07:46 (0 leaks); PERF-016 cabin 2K limit undone, owner decision |
| battle (kept to 09:45) | battle.md | running | all 7 story looks moved to the own models (07:34-07:46); 23/23 |
| dice | dice.md | stopped 07:40 | P0 glyph fit per face + bounds test; P0 Emberfire pack edge seams; audio ids dice.shake/cup/land.*/max, roll.success/fail have no sounds |
| dice cards | dice_cards.md | finished | request cards now live at the table (ui_table 07:39) |
| board / looks | looks.md | stopped 07:27 | tickets T1-T4 (table_environment, world_atmosphere, overland, shader globals); throw hitch 250-450 ms per round of 24 dice |
| table | table.md | stopped 07:29 | env_buildings shells; a seated boss token on a 0.4 m dais; multi-delete as one undo step; PERF-005 merged walls |
| cabin | cabin.md | stopped 07:37 | no sleeping pet (C15); 5 s first-dice-step load hitch (needs a frame-spread build); listening mix quiet (-40 dBFS) |
| monsters | monsters.md (private detail: campaign/plan/handoff/monsters.md) | stopped 07:36 | 4 later-story models not rigged (20, 21, 22, 24); monster_01 walk seam 8.7 cm; monster_29 death travel and idle seam (P3); NPC QO-007 10 of ~21 |
| interiors | interiors.md | stopped 07:47 | inn brightness on screen; great hall re-walk from the front doors; day-3 walks (ghast extra and ghast seam: DONE 07:46 and 07:49) |
| QA | qa.md | stopped 07:50 | Phase 15 rehearsal; --perf/--menu on a quiet PC; 3D glitch sweep; T3 and the posed-monster re-check |
| phase1 | phase1.md | stopped 07:52 | test_runner skips headless dummy-renderer errors (landed); powers actions link to ux guides |
| ui_shell (mirror skip, host probe, delete/undo) | ui_shell.md | stopping 08:00 | CinematicView reads the root window's scale (2x in a SubViewport), needs one look at 100 %/150 %; the owner's 2-click host decision |
| ui_table | ui_table.md | stopping 08:00 | AI target ring; help tour card stays on screen after leaving the table; #8 raw-id names |
| ux | ux.md | finished | see file |
| audio / audio_synth | audio.md, audio_synth.md | finished | music loudness +4 dB is an owner decision |
| env_buildings / env_nature / env_props | env_*.md | finished | building shells at the table (table T-items) |
| feel, vfx, heroes, sheet_ui, world, story, monster_ai, graphics_tab | <name>.md | finished | see each file |
| help (setup, heroes, table, combat) | help_*.md | finished | help_table.md promises a "Look here" opt-out that doesn't exist (table, 07:29) |
| planner: days 5-6 / rest / later enemies | campaign/plan/_build/later/*.json, campaign/plan/handoff/enemies.md | finished | ~83 new enemy models (owner question Q09: credit budget) |
| release | release.md | finished 05:35 | publish cycle: --ship-built (07:40), smoke leak = warning |

## Releases this morning

- 07:38: build 07:05 (dcc8783) shipped with `--ship-built` after cycle 4 went red only on "ObjectDB leaked at exit".
- 07:52: **cycle 5 green, build 07:41 (5a708ef)**, gate 159/0, smoke test clean, DM pack rebuilt.
- Cycle 6 (net batches, PERF-018, test_runner fix) and the 09:13 final save follow.

## Waiting for the owner

- The hourly QA scheduled task (lantern-qa-every-2-hours) is still active after the 08:00 stop: QA was not permitted to pause it, so it needs the owner to pause it in the Scheduled tasks list (next run ~08:03).
- Sign in the GitHub CLI so the public download link goes live (the publish cycle uploads automatically once `gh auth status` passes). The CLI isn't installed yet: installing it is a download that needs the owner's OK.
- Shared test-copy prune: `tools/qa/mirror_prune.ps1` (read-only by default) lists idle copies. Nobody deletes another chat's copy without the owner. Named candidates: dice's `dicepacks` (2.26 GB, regenerable) and `dicecards` (0.13 GB) (dice.md section 8).
- Import limiter for all test copies (QA's `tools/qa/godot_import.ps1`, 2 imports at a time) to stop the disk and CPU swings: switch `tools/dev/mirror_test.sh` to it after the pause.
- Meshy budget: about 83 more enemy models for days 4-7 (planner Q09) and the named NPCs for days 1-3 (QO-007, 10 of ~21 done).
- 2-click Host (an inline story chip instead of the story question): ui_shell's proposal.
- Own-made models as an asset source: QA added "envprops" to hq.sources in tools/qa/asset_quality_rules.json (env_props' own CC0 Blender models built from Poly Haven textures; not downloads). Confirm, or remove that one line.
- Asset quality g3: 97 world assets at 2K where 4K exists (docs/qa/asset_g3_2k_list.md; needs downloads, so only with disk room).
- PERF-016: a 2K import limit on 8 small cabin prop sets (about 256 MB, worst loading frame 3.8 to 2.8 s, identical at 1:1: docs/qa/perf/cabin_props_2k_before_after.jpg). Undone at 07:55 because the cabin brief asks for the highest-quality textures; approve to apply.
- monster_11 coat colour (QA): an owner decision.
- **Story names in the public branch's history.** Until 08:03 a few campaign creature and boss names sat in public files: 3 unit tests (powers, vfx actions, token pose) and the table, vfx and phase1 handoffs. They reached GitHub in the wip/publish backup commits. The current files are scrubbed. From 08:03 `tools/release/story_name_scan.py` runs before every backup commit and refuses to commit or push on a hit. Removing the names from the *history* needs a rewrite and force-push of wip/publish on GitHub, and only the owner can approve that.
