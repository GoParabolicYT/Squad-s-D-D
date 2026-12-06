# looks handoff (also the dice board's effects pass)

Stream: looks (helper of the orchestrator, the dice board's helper), 2026-12-06, stopped at 08:00. Owns
`game/looks/**` and `tests/unit/test_looks*.gd`; for the owner's dice box request it also changed the dice board
files listed below. Everything listed here compiles and passes its tests in the stream's mirror (test_looks 17/17,
test_dice_board 12/12, 07:16 and 06:45).

## What exists

| File | What |
|---|---|
| `game/looks/looks_library.gd` | `LooksLibrary`: data-driven environment presets. `preset(region, time, weather, setting, intensity, extra)` (cached), `preset_at(region, minutes, ...)` (eases between clock anchors, sun follows the clock), `from_sky_state(...)`, `for_map(state, map_id, environment_id, ambient)` (reads CalendarModule and PowersModule weather/light), `blend(a, b, t)` (sun hands over to the moon at the darkest point), `apply(env, sun, look, tier)`, `apply_light(env, sun, look)` (for the overland's own sky shader), `tier_settings`, `flash`. |
| `game/looks/data/looks.json` | Layers applied in order: base, time, region, region x time, weather x intensity, extra, setting. 9 regions, 4 times, 6 weathers, 3 settings (outdoor, interior, cave), tiers low/medium/high/ultra, PowersModule weather (15 kinds) and light mappings, story defaults per place. |
| `game/looks/shaders/looks_sky.gdshader` | The static procedural sky the looks use (stars, aurora, clouds, sun and moon discs). |
| `game/looks/looks_extras.gd` | `LooksExtras`: decal cloud shadows (Field Manual A027) and a canopy cookie (A026), High and up only. |
| `game/looks/looks_director.gd` | `LooksDirector`: `bind(env, sun)`, `show_now(look)`, `ease_to(look, seconds)`; stops processing once it arrives. |
| `game/looks/demo/looks_demo.tscn` | Contact sheets: every region x time x weather, the settings, the 16:00-23:00 cycle (command in its header). |
| `tests/unit/test_looks.gd` | 17 headless tests (needs `--with=world` in the mirror for the atlas test). |
| Dice board (owner's request) | `game/dice/dice_board.gd`, `dice_stage.gd`, `board_demo.gd`, `data/dice_board.json`, `shaders/felt_pile.gdshader`, `shaders/felt_fibre_bake.gdshader`, `shaders/tray_surface.gdshader`, `shaders/board_vignette.gdshader`, `tests/unit/test_dice_board.gd`. Choices, Field Manual IDs and costs: `docs/qa/perf/dice_box_effects.md`. Renders: `docs/qa/dice/2026-12-06/board/`. |

Looks sheets (reviewed, all after the 07:14 readability change): `docs/qa/looks/2026-12-06/` (greenhaven,
drakonia, frosthaven, mirefen, the settings sheet, the greenhaven cycle, the night rows of the other seven regions,
and a before/after of dusk and night). All 9 regions were rendered; the full sheets are quick to remake (below).

Late changes (07:00-07:15, tested):
- **Readability floor** (`_finish` in looks_library.gd; `min_ambient`, `min_light` in looks.json base, lower in the
  cave setting): the ambient colour's share never drops below `min_ambient`, and when ambient plus a quarter of the
  sun or moon falls below `min_light`, exposure rises (eye adaptation, at most 2.5x). A night storm went from black
  to dark but legible; clear nights and daytime are unchanged; the DM's darkness powers still dim after it.
- Storm fog thinned (fog x3.5, volumetrics x2, were x4.5 and x3); dusk light less crimson (light colour
  0.6/0.34 -> 0.66/0.42 in G/B, saturation 1.1 -> 1.0).
- PowersModule added weather kinds `grass`, `dust`, `drips` (07:06); looks.json maps them (wind, dust in the
  light shafts, damp).
- Perf (stream perf, 06:50) changed `_set_globals` (reads [shader_globals] once) and thinned dusk/night fog; both
  files were handed back.

## Open items

### 1. Looks on the table and the overland (tickets T1-T4, full text below)
- **What**: the table and the overland don't use the looks yet. Four exact-line tickets: T1 table_environment.gd +
  table_view.gd (table stream), T2 world_atmosphere.gd (world stream), T3 overland_screen.gd (UI stream, phase1),
  T4 optional shader globals in project.godot (orchestrator).
- **Done**: library, director, extras, tests; anchors checked against the files at 06:10 (each ticket quotes its
  anchor line in case lines move).
- **Next**: the owning streams apply them; then render a table map at dawn and at night and change the DM's weather.
- **Test**: `tools/dev/mirror_test.sh <name> --with=world --filter=test_looks`; on the table the look eases over 3 s.
- **Don't break**: maps without a look keep the old preset path (an empty look dictionary changes nothing).

### 2. Looks tuning left
- **What**: first pass of all 9 regions is done and reviewed (identities read: Frosthaven snow and green aurora,
  Xanthe violet aurora, Drakonia's red dusk, ...). The cycle sheet eases 16:00-23:00 with no pops.
- **Next**: owner's eye on dusk (still warm-red on the ground in Drakonia and Greenhaven) and the night storm level.
- **Test**: `Godot --path <mirror> res://game/looks/demo/looks_demo.tscn -- --render <abs folder> --tier high`
  (about a minute for all sheets).
- Night storms are now dark but legible; if the owner wants them brighter, raise `min_light` (base, 0.1).
- Interiors at night: the floor in the demo room stays black away from the candle (the room's own lighting, not the
  look); the table's interiors bring their own lights.

### 3. Dice glitches seen under the board's light (for the dice stream)
- **Numbers that break into speckle**: on faces seen at an angle (the d12's "6" and "12" faces in the audit) the
  numbers of the procedural sets dissolve into pixels that change every frame: frost_crystal, blood_ruby,
  obsidian_kintsugi, stardust, midnight_galaxy, venom_arcane (and more, weaker). Head-on faces are fine; the
  model-pack sets (dm_emberfire, marble_hall) are fine. `docs/qa/dice/2026-12-06/numbers_speckle_*.jpg`.
- **Throw hitch**: one `throw_for` round of six players (24 dice) costs 250-450 ms on the main thread every time,
  on every tier, fur on or off (physics 2.6 ms, render CPU < 1 ms); some 50-130 ms frames ~2.7-3.1 s after each
  throw as dice settle. Measure with `board_demo.tscn -- --perf --rolling --frames 1200 --tier low`
  (`throws_ms`, `hitches`, `physics_*`, `process_*` in the printed line).
- **Under FSR 2**: number edges shimmer while dice rest (`docs/qa/dice/2026-12-06/board/fsr2_rest_frame_and_diff.jpg`).
- Earlier (02:00-05:00 renders): a d4 gap where the felt shows through, a garbled d20 "18", and a rope-like streak
  on an ivory d10 face in the macro close-up (`board/high_macro.jpg`).
- Sea glass: its numbers are nearly invisible at the table's distance (`audit_table_distance.jpg`).
- **Test**: `board_demo.tscn -- --audit <abs folder> --tier high --size 1600x900` (every set: table distance,
  close, three orbit frames 0.004 rad apart; flicker shows as a difference between the orbit frames).

### 4. Dice board notes (for the dice stream's handoff)
- The felt's fur: shells only from Medium up (4/8/16), one 4096 fibre map baked on the GPU after the board appears
  (2.7-7 s, longest main-thread stall one 6-63 ms readback); `DiceBoard.release_library()` frees it.
- SSIL, SSR and the vignette are DiceStage's (the dice screen); the cabin's dice box gets the fur and the dents
  through DiceTray -> DiceBoard but keeps its own environment.
- `board_demo.gd` passes `may_glow` for the DM's set only (the showcase had lost the DM glow after the owner's glow
  rule landed).

### 5. Optional, not started
- Poly Haven HDRI sky option for the looks (needs a download: not while C: has under 25 GB free).
- A026 window cookie for interiors (the canopy cookie exists; a window-frame mask would reuse it).

## Don't break
- The dice box lighting is LOCKED (`dice_board.json` -> `lighting`, the owner's favourite shot). The felt's
  brightness was matched to it (mean felt colour within 1.5 / 255 of the locked shot); the fur must not brighten it.
- Only the DM's dice glow (owner's rule, `dice_style.gd`).
- The pile casts no shadow and is skipped when headless; the fibre map is baked once per run and shared.
- Looks: the DM's darkness (light state "dark", map ambient "dim"/"dark") is applied after the readability floor;
  keep that order.

## Tickets (sent to the orchestrator)

```
Line numbers checked against the files as of 2026-12-06 06:10 (table_environment.gd 06:06, table_view.gd 05:54,
world_atmosphere.gd 04:17, overland_screen.gd 03:57). Each anchor is quoted, in case the lines move again.

TICKET LOOKS-T1 (table stream) game/table/table_environment.gd + game/table/table_view.gd
Goal: table maps take the regional look (region x time x weather x setting) from phase1's sky state, and ease when it changes.
1. table_environment.gd, after line 14 `var rim: DirectionalLight3D` add:
	var looks: LooksDirector         # regional looks (game/looks): sky, sun/moon, fog, grade from the sky state
2. table_environment.gd, in _ready(), after line 44 `add_child(rim)` add:
	looks = LooksDirector.new()
	looks.name = "Looks"
	add_child(looks)
3. table_environment.gd line 50, replace the signature with:
	func apply(id: String, quality: Dictionary, world_area: Rect2, ambient: String = "", look: Dictionary = {}) -> void:
4. table_environment.gd, after line 65 `_light(rim, preset.get("rim", {}), false)` add:
	if not look.is_empty():
		looks.bind(env, key)
		looks.show_now(look)     # replaces the preset's sky, key colour/direction, ambient, fog and grade; Graphics re-records it
5. table_view.gd line 288 (`env_node.apply(String(m.get("environment", "")), quality, board.world_rect, String(m.get("ambient", "")))`), replace with:
	var env_id := String(m.get("environment", ""))
	var amb := String(m.get("ambient", ""))
	env_node.apply(env_id, quality, board.world_rect, amb, LooksLibrary.for_map(state(), map_id, env_id, amb))
6. table_view.gd, in _sync() after line 477 `_build_static(m)` (the one under `if _static_sig(m) != _built_sig:`, just before line 478 `var eyes := link.eyes()`) add:
	elif env_node.looks != null and not env_node.looks.current.is_empty():
		var next := LooksLibrary.for_map(state(), map_id, String(m.get("environment", "")), String(m.get("ambient", "")))
		if next.hash() != env_node.looks.current.hash() and not env_node.looks.is_easing():
			env_node.looks.ease_to(next, 3.0)    # the clock, the DM's weather or light moved on
   (cheap: for_map reads three small dicts; it only eases when something changed.)
Notes: the old preset path stays for maps without a look (empty dict). Particles (rain/snow) stay the table's: map
look["precip"] ("rain"/"snow") and look["precip_amount"] onto _build_particles' weather if you want them to follow.

TICKET LOOKS-T2 (world stream) world/scripts/world_atmosphere.gd
1. after line 133 (the last line of set_night, `(WorldMeshes.material("river") ...).set_shader_parameter("night", n)`) add a new function:
	## A regional look (game/looks) on the overland: light, ambient, exposure, fog colours and grade from the look;
	## fog densities and volumetrics stay with follow_altitude (the world is kilometres across).
	func set_look(look: Dictionary) -> void:
		if env == null:
			return
		var sky := LooksLibrary.apply_light(env, sun, look)
		var sm := env.sky.sky_material as ShaderMaterial
		if sm:
			sm.set_shader_parameter("zenith", sky["zenith"])
			sm.set_shader_parameter("horizon", sky["horizon"])
			sm.set_shader_parameter("haze", sky["glow"])
			sm.set_shader_parameter("ground_col", sky["ground"])
			sm.set_shader_parameter("cloud_lit", sky["cloud_lit"])
			sm.set_shader_parameter("cloud_shade", sky["cloud_shade"])
			sm.set_shader_parameter("night", sky["night"])
		night = float(sky["night"])
		(WorldMeshes.material("river") as ShaderMaterial).set_shader_parameter("night", night)

TICKET LOOKS-T3 (ui stream, phase1) ui/screens/overland/overland_screen.gd
1. lines 234-240 (_sync_sky, everything after `if atmosphere == null:` / `return`): replace with:
	var f := float(params.get("night", -1.0))
	if f >= 0.0:
		atmosphere.set_night(f)    # previews keep their fixed night amount
		return
	var minutes := 720.0
	var moon := 0.5
	if st.has(CalendarModule.ROOT):
		var def := CalendarModule.definition(st)
		var d := CalendarMath.date(def, CalendarModule.now(st))
		minutes = (float(d.get("hour", 12)) * 60.0 + float(d.get("minute", 0))) * 1440.0 / float(maxi(CalendarMath.minutes_per_day(def), 1))
		var moons := CalendarMath.moons_on(def, CalendarModule.now(st))
		if not moons.is_empty():
			moon = float((moons[0] as Dictionary).get("fraction", 0.5))
	var region := String(LooksLibrary.data().get("default_region", "greenhaven"))
	var p := OverlandModule.party(st)
	if not p.is_empty() and data != null:
		var here := data.region_at(float(p["x_m"]), float(p["z_m"]))
		if not here.is_empty():
			region = here
	atmosphere.set_look(LooksLibrary.from_sky_state(region, "outdoor", minutes, PowersModule.weather(st, "overland"), PowersModule.light(st, "overland"), moon))
2. _on_changed (lines 221-227): also call _sync_sky(state()) when StateStore.touches(path, PowersModule.ROOT).
   (night_at() can stay for anything else that uses it.)

TICKET LOOKS-T4 (orchestrator) project.godot [shader_globals] (optional, for other streams' ground shaders)
Add four float globals so map shaders can show the weather (LooksLibrary sets them each look; it skips missing ones):
	looks_wetness = 0.0, looks_snow = 0.0, looks_wind = 0.2, looks_cloud_shadows = 0.0
(A027 cloud shadows and A026 cookies already work without this: LooksExtras uses decals.)
```
