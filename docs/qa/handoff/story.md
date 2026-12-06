# Story stream: handoff

Story-free (the campaign's own content and its open items are in `campaign/plan/handoff/story.md`, private).
Phase 9 "The Storyteller" tools for the DM, and phase 11 "story following". Updated 2026-12-06 07:45.

**Owns:** `core/story/**`, `core/tracks/**`, `core/calendar/**`, `core/random_tables/**`, `core/session/**`,
`content/random_tables/**`, `ui/screens/dm/**`, `ui/screens/codex/**`, `ui/screens/handouts/**`,
`campaign/story/**` (private), story tests (`tests/unit/test_{codex,npc,handout,quest,track,clock,faction,calendar,
random_table,session,safety,recap,shop,story}*.gd`).

## The rules that never change

- Story text lives only in `campaign/` (git-ignored). Code, tests and this file hold none. Tests use invented
  sample data ("Testville", "Mayor Sample").
- Players never receive a scene of the run sheet, a DM note, a secret, a hidden NPC/handout/quest/track, or an
  unrevealed true name. Every new story module has `ROOT` + `project()` (the firewall finds it by itself) and, when
  its events may go out as they are or as bare placeholders, `project_event()`.
- Re-importing the prepared campaign never undoes play: visibility, quest status and objectives, track values,
  shop stock and the run sheet's current scene are left as the DM set them.
- Build changes in a staging overlay or a mirror, test them, then land new classes before the code that uses them.

## What exists (all landed and tested unless marked)

| Piece | Where | Notes |
|---|---|---|
| NPC editor (every field, secret, talking points), Spawn token | `ui/screens/dm/panels/npc_panel.gd`, `core/story/npc_module.gd` | Spawn uses the NPC's model, a monster id ("goblin_boss") or its stat block's campaign model (`NpcModule.model_of`). |
| Handout editor (kind, paper, seal, hand, language, picture, notes), give to players, "New handout" toast | `handouts_panel.gd`, `ui/screens/handouts/*` | Pictures go into the table's asset store; players fetch them after the reveal. |
| Session roster from the lobby's seats; party vitals | `core/session/session_roster.gd`, two `story:` lines in `services/net_service.gd` | |
| Prepared campaign importer | `core/story/story_pack.gd`, `ui/screens/dm/story_pack_import.gd` (Session panel button) | Sections: npcs, handouts, quests, codex, tracks, tables, shops, scenes. |
| Encounter tables (fights in table entries), "Set up this fight" | `core/random_tables/*`, `tables_panel.gd`, `encounter_prefill.gd` | Needs the battle hook below to fill the fight setup. |
| Shops (DM sets stock and prices; players buy and sell through the sheet's commands) | `core/story/shop_module.gd`, `shops_panel.gd`, `widgets/shop_view.gd` | |
| Run sheet: scenes in play order; Start this scene (place built from the campaign interiors and shown, scene music, ambience, sky), NPCs, handouts, quests, codex, shops, tables, fights, next scene | `core/story/scene_module.gd`, `ui/screens/dm/panels/run_sheet_panel.gd` ("Story" tab) | DM only. |
| Players' journal: People tab (revealed NPCs with portraits, the name the party knows, role, attitude) | `ui/screens/codex/people_view.gd` | Portraits are asset-store pictures or files. |
| Fewer snapshots (net T3): calendar ADVANCED goes out as it is; edits to things a player can't see go out as bare placeholders | `StoryUtil.quiet_event`, `project_event` in npc, handout, codex, quest, shop, track, scene and calendar modules | `tests/unit/test_story_events_net.gd`. |

## Open items, in priority order

1. **Battle hook for prepared fights (D2-SYS-26).** `EncounterPrefill.take()` is never called yet. Exact lines for
   `ui/screens/combat/combat_setup_view.gd`, in `_init()`, right after `_build()`:
   ```
   	if EncounterPrefill.has_waiting():  # story: "Set up this fight" from the run sheet or a random table
   		if name_field != null:
   			name_field.text = EncounterPrefill.waiting_name()
   		pending.append_array(EncounterPrefill.take())
   		_refresh_pending()
   ```
   Test: open a run-sheet scene with a fight, press "Set up this fight", open the Battle setup: the monsters and
   counts are listed. `tests/unit/test_random_table_encounters.gd` covers the queue itself.
2. **T12: the tracks projection costs about 12 ms per call late in a session** (net's census). `TrackModule.project`
   for a player walks every track and relation; the DM branch deep-copies tracks, relations and alerts. Next step:
   profile with a 60-track, 200-event state; likely fixes are skipping hidden tracks before any copy, not copying
   `group`, and caching per (viewer, tracks-version) with a version counter bumped by the track reducers. Then add a
   timing assertion to `tests/unit/test_track*.gd`. Track events for tracks a player can't see no longer cause a
   snapshot (T3), which removes most calls.
3. **Speaking as an NPC, with speech bubbles (D2-SYS-78).** Not started. Needs the chat stream's message kinds
   (an "as NPC" sender with the NPC's shown name, never the true name unless revealed) and a bubble over the NPC's
   token on the table. Hook: a "Speak as" button on the run sheet's People rows and the NPC panel.
4. **Sky defaults per chapter (D2-SYS-77).** The run sheet's scenes now carry their own sky where a place is
   visited at another time; the per-place defaults file is another stream's (powers). Remaining mismatches are
   listed in the private handoff.
5. **NPC portraits.** The People tab and the importer handle them; the pictures themselves come with the NPC
   models (monsters helper). When a portrait PNG exists, set the NPC's `portrait` in the campaign pack and
   re-import.
6. **QO-004: plan the unplanned waves and days 4-6** (QA orders). Not started; after the days 1-3 gaps.

## How to test

`bash tools/dev/mirror_test.sh story --with=campaign --filter=<file>`; story tests: test_story_scenes,
test_story_pack, test_story_events_net, test_codex_people, test_shop, test_session_roster, test_npc_edit,
test_handout_authoring, test_random_table_encounters. Content checks (private, Python only):
`python -I campaign/story/_build/check_scenes.py` and `python -I campaign/story/_build/validate.py`.
