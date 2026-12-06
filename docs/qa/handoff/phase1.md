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
| **Action tree.** Live entries: Sky/Day and night cycle, Weather cycle and Back to the story; Places and doors/Teleport the party to a spot…, Put one hero on a spot… (click a spot; table_screen's own "Teleport the party" / "Put one hero on another map" pick a map), Focus everyone here and Release the focus (D2-SYS-75, interiors' commands); World powers/Unleash a spell or blast and Lay a zone; Campaign/Back up now and Restore a backup… (two clicks; it comes back as a new campaign). | ui/screens/powers/powers_actions.gd (registered by PowersHooks when a table opens) | compile only, no tests |
| **Saves never lost** (Phase 14). The Vault already journals every change and makes rotating timed backups. The DM's Back up now and Restore are in the action tree. A player's PC keeps copies of their own heroes (sheet_ui's `HeroCopyKeeper`, added by NetService on a player seat and dropped on leave). | services/net_service.gd `_ensure_hero_keeper` | compile only, no tests |
| **Undo up to 25.** `UNDO_DEPTH` 25 (ui_shell's exact lines); Redo is capped at 25. The store keeps 5000 events and 200 transactions in memory; the journal keeps everything. | core/state/state_store.gd | test_store, test_undo_redo |
| **Strict store is opt-in.** It's on in tests (the runner sets `StateStore.strict_default`) and with `--strict-store`. | core/state/state_store.gd, tests/framework/test_runner.gd | test_store, test_table |
| **Network.** ENet peers survive 20–45 s (load stalls); the hello timer ignores stalls; T1 coalesced resyncs; T4 the join secret is kept per table across DM and app restarts (saved beside the table's setup); T5 the waiting indicator clears (a "done" message, and inside snapshots); T6 hostile command JSON is safe; T7 the DM's seat is never throttled; T8 a checksum every 50 batches. `host_local` wires its seat once (an idempotent `_wire_seat`). | core/net/*.gd, core/commands/command.gd, services/net_service.gd | test_online (10 s stall test), test_services |
| **Build stamp.** `AppInfo.build()`; `summary()` shows the stamp; the hello carries the build; a mismatched build gets a notice and is never refused. | core/app_info.gd, client_session.gd, host_session.gd | compile only, no tests |
| **Rehearsal** (D2-SYS-66). Seven processes; the day-2 flow is clearing → hidden ghouls → fight → wave → flee save → aftermath → road. It passed at 05:15. | tools/dev/session_rehearsal.gd/.ps1 | the rehearsal |
| **Mirrors.** mirror_test.sh rebuilds the class cache when class_name declarations change (new classes used to stay "not declared"). | tools/dev/mirror_test.sh | none |

## Next exact steps

1. (Done 07:04.) The join secret is kept in the saved table file (`TableProfiles.secret_of`/`keep_secret`), so friends' invites survive an app restart; test_lobby 24/24.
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

## Verified at 07:00, in the mirror "rehearsal" (synced 06:34, my files re-copied after the last fixes)

test_store 15/15 · test_undo_redo 9/9 · test_online 16/16 · test_services 9/9 · test_turns.gd 26/26 · test_lobby 23/23 ·
test_heroes 13/13 · test_table_setup 7/7 · test_widgets 14/14 · test_app_boot 5/5 · test_game_table 29/29 ·
test_powers + test_powers_sky 15/15 · day-2 rehearsal: 7/7 seats OK (05:15). No leaks in any of them.
test_declarations_table: every assertion of mine passes; it fails only on dice's `dice_roll_cards.gd:173` ("Left operand
of 'is' is a previously freed instance"), which is logged when the game table opens (reported to the orchestrator).

## For net (taking over at 08:00 under a recorded claim): what phase1 landed, so nobody redoes it

| Item | Landed? | Where |
|---|---|---|
| UNDO_DEPTH 25 (ui_shell's exact lines) and Redo capped at 25 | yes; ui_shell's test_undo_depth is green on it | core/state/state_store.gd |
| T1 coalesced resyncs (`RESYNC_EVERY_MS` 250, sent from `tick()`; NetService ticks before polling) | yes | host_session.gd, net_service.gd `_process` |
| T4 join secret kept across DM restarts **and app restarts** (`_secret_for`, `TableProfiles.secret_of`/`keep_secret`; a new unsaved table gets a fresh secret) | yes (07:04) | net_service.gd, core/lobby/table_profiles.gd; test_lobby |
| T5 waiting indicator: a "done" envelope for event-less successes; snapshots clear `_waiting` | yes | host_session.gd, client_session.gd |
| T6 hostile command JSON (`str()`, a safe `at_ms`) | yes | core/commands/command.gd |
| T7 the DM's own seat is never throttled | yes | host_session.gd `_on_message` |
| T8 checksum every 50 batches per player; a mismatch makes a silent `sync` | yes | host_session.gd `SUM_EVERY`, client_session.gd `_check_sum` |
| T10 history trimmed (`HISTORY_KEEP` 5000 events, trimmed in chunks of 500; `TX_KEEP` 200 transactions) | yes; test_store covers it | state_store.gd |
| PEER_TIMEOUT: ENet keeps a silent peer 20–45 s (it was 4–15 s); connecting gets 25 s; the hello timer ignores stalls | yes; test_online has a 10 s stall on each side | enet_transport.gd, host_session.gd `tick()` |
| T9 `ROOT_EVENT` registered in ActionRegistry `_init` | **no**: net's | |
| T11 asset budget (`chunk_bytes`…, `NetDoctor.asset_budget()`, channel 1) | **no**: net's | |
| VFX weather (`vfx.start_weather`/`set_weather`/`stop_weather`, area follows the board, thunder on `lightning_struck`, fallback particles only without a VfxPlayer) and the kinds grass, dust and drips | yes (07:15) | game/powers/world_fx_view.gd, powers_module.gd `WEATHER_KINDS`, powers.json |

07:25: setup_form's dropdown minimum is now 220 px, the same as HostSetupScreen.CHOICE_MIN_WIDTH, so test_ui_chrome is 20/20. My two teleport actions were renamed to the names above, so test_action_catalog is 10/10.
07:26: help ids set from ux's guides: world.teleport_to_spot, world.send_selected_to_spot, and world.focus_everyone (Focus everyone here and Release the focus). test_action_catalog 10/10.
07:44: tests/framework/test_runner.gd: _ErrorCounter._log_error skips errors from "rendering/dummy/" (the headless stand-in renderer keeps no materials; the real renderer's errors come from renderer_rd and still count). It compiles; test_app_boot's own 5 tests pass. Verification with --with=assets,world,showcase (test_table_dm_panel, test_token_shared_model, test_app_boot) is running in mirror "dummyfix"; the result is below if it finished before 08:00.
07:52: verified in mirror "dummyfix" (--with=assets,world,showcase): test_table_dm_panel 2/2, test_token_shared_model 6/6, test_app_boot 5/5.

## Weakest spots

1. **The new network paths are only lightly proven:** coalesced resyncs (T1) and checksums (T8), in `core/net/host_session.gd` (`_resync_due`, `SUM_EVERY`) and `core/net/client_session.gd` (`_check_sum`). They're covered by test_online, test_services and the 7-process rehearsal, but not by a long soak under bots. If the host's projected `checksum()` and a player's `replica_checksum()` ever disagreed for the same state, every 50th batch would trigger a silent full sync (a quiet bandwidth leak, not a crash). First thing to run: QA's net soak (`tools/qa/soak.ps1 -Target net`), watching for "out of sync at #" lines.
2. **Two kinds of action-tree entries have no automated tests**, in `ui/screens/powers/powers_actions.gd`:
   - teleport, focus and release (they call interiors' TELEPORT, FOCUS and RELEASE commands);
   - Back up now and Restore a backup… (they call the Vault).

   They're compile-checked and test_action_catalog-checked only. "Put one hero on a spot…" reads the selected tokens on the shown map, so moving heroes to another map relies on the DM switching maps after selecting them. Next: a loopback test (5 heroes on two maps, then all to one spot) and a click-through on the real table.
3. **The sky and enemies are story-data driven and match by name:**
   - `core/powers/sky_story.gd` applies a place's sky only when the map's id or name contains one of `campaign/encounters/sky.json`'s match words; a map named differently keeps its own look until the DM sets one.
   - Time flow moves map clocks without moving the calendar (they drift until the DM moves the calendar).
   - In `core/powers/enemy_spawner.gd`, creatures missing from the packs (giant boar, saber-toothed tiger, cult fanatic, one named boss) spawn with stand-in stats. Combat links stat blocks by token name (`CombatRunner.guess_monster`, battle's), so a story-named boar or a named boss need the DM to pick the stat block in combat setup until battle adds a `monster` field on tokens.
