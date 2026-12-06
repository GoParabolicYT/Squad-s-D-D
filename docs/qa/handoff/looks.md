# looks handoff (also the dice board's effects pass)

Stream: looks (helper of the orchestrator, the dice board's helper), 2026-12-06. Owns `game/looks/**` and
`tests/unit/test_looks*.gd`; for the owner's dice box request it also changed the dice board files listed below.

## What exists

| File | What |
|---|---|
| `game/looks/looks_library.gd` | `LooksLibrary`: data-driven environment presets. `preset(region, time, weather, setting, intensity, extra)` (cached), `preset_at(region, minutes, ...)` (eases between clock anchors, sun follows the clock), `from_sky_state(...)`, `for_map(state, map_id, environment_id, ambient)` (reads CalendarModule and PowersModule weather/light), `blend(a, b, t)` (sun hands over to the moon at the darkest point), `apply(env, sun, look, tier)`, `apply_light(env, sun, look)` (for the overland's own sky shader), `tier_settings`, `flash`. |
| `game/looks/data/looks.json` | Layers applied in order: base, time, region, region x time, weather x intensity, extra, setting. 9 regions, 4 times, 6 weathers, 3 settings (outdoor, interior, cave), tiers low/medium/high/ultra, PowersModule weather and light mappings, story defaults per place. |
| `game/looks/shaders/looks_sky.gdshader` | The static procedural sky the looks use. |
| `game/looks/looks_extras.gd` | `LooksExtras`: decal cloud shadows (Field Manual A027) and a canopy cookie (A026), High and up only. |
| `game/looks/looks_director.gd` | `LooksDirector`: `bind(env, sun)`, `show_now(look)`, `ease_to(look, seconds)`; stops processing once it arrives. |
| `game/looks/demo/looks_demo.tscn` | Contact sheets: every region x time x weather, the settings, the 16:00-23:00 cycle (command in its header). |
| `tests/unit/test_looks.gd` | 16 headless tests (needs `--with=world` in the mirror for the atlas test). |
| Dice board (owner's request) | `game/dice/dice_board.gd`, `dice_stage.gd`, `board_demo.gd`, `data/dice_board.json`, `shaders/felt_pile.gdshader`, `shaders/felt_fibre_bake.gdshader`, `shaders/tray_surface.gdshader`, `shaders/board_vignette.gdshader`, `tests/unit/test_dice_board.gd`. Choices and costs: `docs/qa/perf/dice_box_effects.md`. Renders: `docs/qa/dice/2026-12-06/board/`. |

## Open items

### 1. Looks on the table and the overland (tickets T1-T4)
- **What**: the table and the overland don't use the looks yet; four exact-line tickets went to the orchestrator
  (T1 table_environment.gd + table_view.gd, T2 world_atmosphere.gd, T3 overland_screen.gd, T4 optional shader
  globals in project.godot).
- **Done**: the library, director, extras, tests; line numbers checked against the files at 06:10.
- **Next**: the table, world and UI streams apply them (lines may have moved: each ticket quotes its anchor line).
- **Test**: `tools/dev/mirror_test.sh <name> --with=world --filter=test_looks`, then a table map at dawn/night and
  with the DM's weather changed: the look eases over 3 s.
- **Don't break**: maps without a look keep the old preset path (an empty look dictionary changes nothing).

### 2. Looks contact sheets (first windowed run)
- **What**: the looks demo had not been run windowed before 06:40 (QA's soak). Status: see the final report.
- **Test**: `Godot --path <mirror> res://game/looks/demo/looks_demo.tscn -- --render <abs folder> --tier high`.

### 3. Dice glitches seen under the board's light (for the dice stream)
- **What**: see `docs/qa/dice/2026-12-06/` (audit sheets) and the final report: d4 gap you can see the felt
  through, garbled d20 "18", numbers flickering at their edges under FSR 2.
- **Next**: the dice stream (owns dice_tray.gd, die_visual.gd, dice_style.gd, dice_body/dice_common shaders).
- **Test**: `board_demo.tscn -- --audit <abs folder> --tier high --size 1600x900` (every set: table distance,
  close, three orbit frames 0.004 rad apart; swimming shows as a difference between the orbit frames).

### 4. Optional, not started
- Poly Haven HDRI sky option for the looks (needs a download: not while C: has under 25 GB free).
- A026 window cookie for interiors (the canopy cookie exists; a window frame mask would reuse it).

## Don't break
- The dice box lighting is LOCKED (`dice_board.json` -> `lighting`, the owner's favourite shot). The felt's
  brightness was matched to it (mean felt colour within 1.5 / 255 of the locked shot); the fur must not brighten it.
- Only the DM's dice glow (owner's rule, `dice_style.gd`): board_demo passes `may_glow` only for the DM's set.
- The pile casts no shadow and is skipped when headless; the fibre map is baked once per run and shared
  (`DiceBoard.release_library()` frees it).
