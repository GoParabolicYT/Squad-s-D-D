# Handoff: help_table (Help bar topics: the game table and the world)

Stream files: `content/help/table.json` (88 topics, prefix `table.`) and `content/help/world.json` (55 topics, prefix `world.`). Both validate: unique ids, every see_also resolves, 3-6 steps of up to about 120 characters, no story names. Every button name was copied from the code as of 2026-12-06 05:00.

Validate after any edit:

```
python -c "import json;d=json.load(open('content/help/table.json',encoding='utf-8'));print(len(d['topics']))"
python -c "import json;d=json.load(open('content/help/world.json',encoding='utf-8'));print(len(d['topics']))"
```

Godot gate: `tests/unit/test_help.gd`. It loads every help file, checks see_also, and runs search cases. Two of those cases rank this stream's topics: "teleport players" must find `world.teleport_party`, `world.move_one_player` or `world.move_party_instantly` in the top 3, and "undo" must find `table.undo`, `setup.undo_redo` or `combat.undo`. Adding a topic with the same keywords can push those out, so re-run the test after adding one.

## Must not break

- Topic ids are referenced from code, so never rename or remove one; add new ones instead. References live in `ui/help/help_index.gd` (SUGGEST), `ui/help/action_seed.gd` ("help": ids) and `tests/unit/test_help.gd`. Referenced today:
  - table.: approve_moves, camera_basics, darkness_darkvision, draw, go_to_my_hero, hide_trap, import_map, load_scene, map_shrouded, measure_distance, menu, move_token, move_tool, open_sheet, photo_mode, ping, props_place, reveal_fog, sample_dungeon, save_scene, see_as, set_fire, set_scene, spell_templates, start_fight, switch_map, terrain_area, top_down, undo, walls_tool, your_turn
  - world.: change_light, change_weather, clear_weather, day_night_cycle, dm_door_requests, dm_lock_portal, load_interiors, move_one_player, move_party_instantly, open_door, open_world_map, place_monsters, story_encounters, teleport_party, travel_there, weather_cycle, which_door_where
- A "coming" topic must say what to do meanwhile and must not claim a control that isn't on screen.
- No campaign names, places or people in these files (public repo).

## 1. DM teleport topics (waiting on the table helper)

- What: `world.send_heroes`, `world.bring_everyone`, `world.teleport_party`, `world.move_one_player` and `world.put_heroes_on_map` are "coming". The core command is done (`interiors.teleport`, `InteriorModule.teleport_command`), but no button sends it yet.
- Where: `content/help/world.json`. The buttons are planned in `ui/screens/table/table_screen.gd`: "Send heroes…" in the DM's Table panel, "Send to…" on a hero's token panel, and "Bring everyone here" on a door's panel (see `docs/qa/handoff/interiors.md` section 1).
- Next step: when the buttons land, copy their exact text from the code. Then set the five topics to "ready" and rewrite their steps as: pick heroes, pick a place or door, send. Keep the "Meanwhile" steps as tips, add `show_me` if the controls get node names, and remove "Teleport isn't built yet" from `world.teleport_party`.
- Test: the validator above, then `test_help.gd`.

## 2. Delete and Undo/Redo topics (waiting on ui_shell and phase1)

- What: `table.delete_selected`, `table.undo` and `table.cant_undo` are "ready" and match the code. `table.undo_buttons` is "coming": it covers Undo and Redo buttons on the toolbar, an Undo offer after each Delete, and the 25-step limit.
- Where: `content/help/table.json`. The code will land in these files:
  - `ui/screens/table/table_toolbar.gd`: the buttons.
  - `game/table/table_controller.gd`: Delete for traps, and the Undo offer.
  - `core/state/state_store.gd`: `UNDO_DEPTH` 25.
- Next step: when they land, set `table.undo_buttons` to "ready" with the buttons' exact text and tooltips, and add "goes back 25 steps" to `table.undo`. If Delete now removes traps, change the Traps step in `table.delete_selected`.
- Test: the validator above, then `test_help.gd` (the "undo" case).

## 3. Other "coming" topics that will need a rewrite when their feature lands

- table.remove_template, erase_drawing, hide_fog, delete_map, remove_wall, lock_door_dm, secret_door: there are no buttons for these yet, though the core has some of the commands (fog reset, wall delete, door lock and secret reveal).
- world.stay_with_my_hero, day_night_cycle, weather_cycle.

## 4. UX gaps found while writing (for the ux auditor)

- Wall doors read only "Door · double-click to open" and never say where they lead (`game/table/walls_view.gd:95-96`).
- Portal labels use "Label · to Place" (`game/table/portals_view.gd:58`), not `InteriorModule.portal_hint`.
- The DM never sees the "Secret door" label (`game/table/table_controller.gd:361`).
- Hero minis created by a portal have no owner (`core/interiors/interior_module.gd:828`). Fog uses owners, so that player sees a black map.
- Time of day lives in two places: the Table panel's "Light and time of day" and World powers ▸ Sky ▸ Light.
- Toolbar tooltips that promise things the table doesn't do (`ui/screens/table/table_toolbar.gd`):
  - Move: "double-click to go"
  - Ruler: "click to add points"
  - Reveal: "Shift hides it again"
  - Look here: "players can turn this off"
- `controls.json` says Q/E turn "a quarter", but the code turns 45°.
- The DM Table panel hides while the Turns drawer is open. It also can't scroll, and requests show raw ids.
