# phase1 handoff (2026-12-06, before the 08:00 stop)

Stream phase1 covers the core loop, multiplayer and lobby, turns and declarations, the DM's world powers and sky, and the store. Everything below is in the live folder, compiled and tested in a mirror (results at the end). Integration lines for other streams are in docs/qa/tickets/phase1-integration-tickets.md.

## What is done, and where

| Area | Files | Tests |
|---|---|---|
| **Lobby → campaign** (D2-SYS-68). The starting level applies to new heroes; the levelling rule (milestone or XP) becomes the campaign's character policy; stub heroes refresh to full starter sheets (heroes' `should_refresh`). | core/heroes/lobby_heroes.gd, core/net/host_session.gd `link_heroes` | test_heroes |
| **Declarations on the real table** (D2-SYS-29). Declare → "Roll for it" → Roll → Resolve, end to end on GameTableScreen. | ui/widgets/turn_queue.gd, turn_planner.gd | test_declarations_table |
| **Rolls on one screen.** Sheet rolls go through `TurnDesk.free_roll` (host dice, `Net.sheet_roll`, the `sheet_rolled` signal). Combat dice reach everyone's recent rolls (`TurnDesk.note_roll`, `Net.note_combat_roll`). Others see a hidden roll as a rattle with no faces; group rolls list each target in `calls_for` "others". | core/turns/turn_desk.gd, sheet_rolls.gd, services/net_service.gd | test_turns, test_heroes |
| **DM world powers.** 56 spells, blasts and world events; 13 zones; story encounter presets with stat blocks and models. Undoable: zones, weather, sky, spawns. Not undoable: casts (they already happened). | core/powers/**, game/powers/world_fx_view.gd, ui/screens/powers/** | test_powers |
| **The sky.** Day and night and weather per map; story defaults per place (campaign/encounters/sky.json, private); the calendar moves the clock; time flow and weather patterns (host ticks every 10 s); preview; "Back to the story"; wind for foliage and water through `EnvLibrary.set_wind`. Read API: `PowersModule.sky(state, map)`, re-read after `PowersModule.SKY_EVENTS`. | core/powers/powers_module.gd, sky_math.gd, sky_story.gd, NetService `tick_sky`, WorldFxView | test_powers_sky |
| **Action tree.** Live entries: Sky/Day and night cycle, Weather cycle and Back to the story; Places and doors/Teleport the party, Put one hero on another map, Focus everyone here and Release the focus (D2-SYS-75, interiors' commands); World powers/Unleash a spell or blast and Lay a zone; Campaign/Back up now and Restore a backup… (two clicks; it comes back as a new campaign). | ui/screens/powers/powers_actions.gd (registered by PowersHooks when a table opens) | compile only, no tests |
| **Saves never lost** (Phase 14). The Vault already journals every change and makes rotating timed backups. The DM's Back up now and Restore are in the action tree. A player's PC keeps copies of their own heroes (sheet_ui's `HeroCopyKeeper`, added by NetService on a player seat and dropped on leave). | services/net_service.gd `_ensure_hero_keeper` | compile only, no tests |
| **Undo up to 25.** `UNDO_DEPTH` 25 (ui_shell's exact lines); Redo is capped at 25. The store keeps 5000 events and 200 transactions in memory; the journal keeps everything. | core/state/state_store.gd | test_store, test_undo_redo |
| **Strict store is opt-in.** It's on in tests (the runner sets `StateStore.strict_default`) and with `--strict-store`. | core/state/state_store.gd, tests/framework/test_runner.gd | test_store, test_table |
| **Network.** ENet peers survive 20–45 s (load stalls); the hello timer ignores stalls; T1 coalesced resyncs; T4 the join secret is kept per table across restarts in a run; T5 the waiting indicator clears (a "done" message, and inside snapshots); T6 hostile command JSON is safe; T7 the DM's seat is never throttled; T8 a checksum every 50 batches. `host_local` wires its seat once (an idempotent `_wire_seat`). | core/net/*.gd, core/commands/command.gd, services/net_service.gd | test_online (10 s stall test), test_services |
| **Build stamp.** `AppInfo.build()`; `summary()` shows the stamp; the hello carries the build; a mismatched build gets a notice and is never refused. | core/app_info.gd, client_session.gd, host_session.gd | compile only, no tests |
| **Rehearsal** (D2-SYS-66). Seven processes; the day-2 flow is clearing → hidden ghouls → fight → wave → flee save → aftermath → road. It passed at 05:15. | tools/dev/session_rehearsal.gd/.ps1 | the rehearsal |
| **Mirrors.** mirror_test.sh rebuilds the class cache when class_name declarations change (new classes used to stay "not declared"). | tools/dev/mirror_test.sh | none |

## Next exact steps

1. Persist the join secret in the TableProfiles file (T4 part 2), so friends can auto-reconnect after an app restart, not only within a run.
2. Heroes: `character.copy.restore` (sheet_ui's ask B) belongs to core/character (heroes). The keeper side (ask A) is done.
3. The overland sky: region-keyed entries if the world stream wants them (see the tickets file, section 4).
4. D2-SYS-75 tests: a loopback test for "Teleport the party" (5 heroes on two maps, then all to the tavern ground floor).
5. Remove the "until registered" guards in tests/unit/test_powers.gd (PowersModule is registered now). They're harmless.

## How to test

```
bash tools/dev/mirror_test.sh <name> --with=campaign --filter=test_powers   # test_powers.gd + test_powers_sky.gd
bash tools/dev/mirror_test.sh <name> --filter="test_turns.gd::"              # file-specific: "test_turns" also matches a battle test
bash tools/dev/mirror_test.sh <name> --filter=test_online                    # includes the 10 s stall test (about 20 s)
# Rehearsal (7 headless processes; not inside QA's quiet windows):
bash tools/dev/mirror_test.sh rehearsal --with=campaign --filter=zz_sync
powershell -File "$TEMP/lantern_mirrors/rehearsal/tools/dev/session_rehearsal.ps1"
```
Windowed visual check: `tools/dev/powers_tour.tscn -- --out=<folder>` (practice table: palette, storm at night, zones, ghouls, fireball, lightning, meteor). Not during a soak.
