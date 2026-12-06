# Handoff: vfx (Phase 10 "The Shine": effects, combat text, heat shimmer, weather, roll outcomes)

Written 2026-12-06 before the 08:00 stop. The stream owns `game/vfx/**`, `assets/vfx/**` and `tests/unit/test_vfx*.gd`. It
never edits project.godot, core/modules.gd, ui/app.gd or docs/data/*.json: the lines other streams must add are listed
under each item.

How to test:
- `bash tools/dev/mirror_test.sh vfx --filter=test_vfx` runs test_vfx_actions, test_vfx_combat_text, test_vfx_cost,
  test_vfx_heat_shimmer, test_vfx_library, test_vfx_player and test_vfx_weather (headless; no --with needed). All
  80 tests were green on the live files at 06:51.
- The gallery: `bash tools/dev/mirror_test.sh vfx --scene=res://game/vfx/demo/vfx_demo.tscn -- --render <abs folder>
  [--only <group>]`. Groups: bolts, explosions, melee, magic, deaths, day23, numbers, heat, weather, rolls, fire, debug.
  It saves 1366x768 shots on High and Low, contact sheets, and perf.json (frame times). Windowed: not during QA soaks.
- Perf only: `... -- --render <folder> --perf-only [--warm] [--no-lazy]` plays a 10-target fireball and three
  Lightning Bolts straight after warm_up (optionally after warm_for, or building every part at once) on High then Low.
- One mirror only (`lantern_mirrors/vfx`); the C: drive was full on 2026-12-06, so delete old render folders.

## 1. Weather for phase1's sky system (VfxPlayer.start_weather), routed to phase1, not wired yet

- **What it is.** Weather over a map area, drawn by the VFX library instead of world_fx_view's own particles.
  - Kinds: PowersModule's rain, storm, snow, blizzard, fog, ash, embers, leaves, fireflies, blood_rain and spores,
    plus grass (wind-blown), dust (motes, or in sunbeams with "beams") and drips (a cave, with ripples).
  - Storms throw lightning strikes on their own and emit `lightning_struck(at)` for thunder.
  - A 40 m window follows the camera's focus inside the area. Dense layers are split over several
    1024-particle emitters.
  - Specks are drawn up to 3x bigger as the camera pulls back past 7 m, so they stay a few pixels wide at
    table distance.
  - Low drops the splash layers. Effects off: no weather. Reduced flashes: no screen flash, and a softer, longer
    light.
- **Where.** game/vfx/vfx_weather.gd (VfxWeather), the API in game/vfx/vfx_player.gd ("weather" section), the data in
  game/vfx/data/vfx_library.json "weather", tests/unit/test_vfx_weather.gd, and the demo group "weather".
- **Done.** The API, 8 tests, and renders of every kind on High and Low.
- **Next exact step (phase1, game/powers/world_fx_view.gd).** In `_set_weather(w)`, replace the emitter building
  with a handle:
  - no kind: `vfx.stop_weather(h)`, then `h = 0`;
  - `h != 0`: `h = vfx.set_weather(h, w)` (the same kind retunes live; a new kind starts afresh);
  - otherwise: `h = vfx.start_weather(_area(), w)`.
  - Connect `vfx.lightning_struck` to queue `{"sound": "magic.thunder"}` 0.3-1.4 s later. Drop `_tick_storm` and
    its `flash()`, because the strike carries its own flash and light.
  - On a map change: `vfx.stop_weather(h, true)`.
  - `weather_emitters()` can return `vfx.weather.state_of(h).get("emitters", []).size()`.
  - The w dict is PowersModule's as it is: kind, intensity, wind, lightning (wind_dir optional).
- **How to test.** `--filter=test_vfx_weather` (8 tests), then the gallery `--only weather` (look at sheet_high_01/02 at
  table distance).
- **Don't break.** The 0 handle when effects are off (callers must accept it). Storm strikes only in the window.

## 2. First-play spikes: warm_for and the spread build, not wired at the loading screen

- **What it is.** Effects used to build every layer on the frame they were played. Now:
  - a part due later (a fireball's blast after its flight) is built in the frames before it shows, within
    `build_budget_ms` (1.5 ms) a frame;
  - `warm_for(looks)` plays a scene's looks behind the loading screen, so their nodes, settings and GPU pipelines
    are ready.
- **Where.** game/vfx/vfx_player.gd: warm_for, looks_in, _build_lazy, lazy_build and build_budget_ms. Also
  tests/unit/test_vfx_cost.gd.
- **Numbers.** The test is a 10-target fireball plus three Lightning Bolts, every 1.6 s.
  - Headless, best of N (test_vfx_cost):
    - the salvo's play call: 2.9 ms (10.8 ms before today's work);
    - worst frame of a salvo: 6.7 ms built all at once, 3.5-4.6 ms spread;
    - a warmed pool makes no new nodes.
  - Windowed, 1366x768, RTX 4070, on a PC shared with 8+ Godot runs (perf_*.json in the scratchpad, gallery
    `--perf-only`):

    | Run | Tier | play() call | First frame | p50 | p99 |
    |---|---|---|---|---|---|
    | spread | High | 9.8 ms first, then 4.5-7 ms | 18-19 ms (36 new nodes) | 4.5-6.7 ms | 10-19 ms |
    | spread | Low | 2.8-5.4 ms | 10 ms | 2.1-2.3 ms | 6-9 ms |
    | built all at once | High | 10.5-14.7 ms | 20 ms (53 new nodes) | | |
    | built all at once | Low | 7.7-13.8 ms | | | |
    | after warm_for | High | | 11.8 ms | | |

    Before today, the play() call took 9.9-15.3 ms on High and 7.6-9.2 ms on Low.
  - Two runs without warm_for each had one ~1.3 s stall, 1.2 s after a play, with no new nodes. A third cold run
    and the warm_for run had none. It may be a late layer's GPU pipeline compiling in the main view (warm_up draws
    off-screen), or it may be machine load. Either way: wire warm_for at the loading screen.
- **Next exact step (routed by the orchestrator to table; ui/screens/table/table_screen.gd).** In `_cover_until_ready`, after the wait loop:
  `if view.vfx != null and is_instance_valid(view.vfx): await view.vfx.warm_for(VfxPlayer.looks_in(link.state()), {"max_targets": 8})`.
  Unknown names are skipped, so the whole table state is fine to pass. A narrower encounter-plus-party dict is
  quicker.
- **How to test.** `--filter=test_vfx_cost` prints `[vfx cost]` lines. The gallery `--perf-only [--warm] [--no-lazy]`
  writes perf.json.
- **Don't break.** stop_all drops waiting parts. Each effect still emits effect_finished exactly once.

## 3. Roll outcomes (Phase 12): done and live

- **What it is.** `play_roll_outcome(outcome, roller, params)`. outcome is one of nat20, nat1, success, fail,
  neutral. roller is a lobby actor id, a token id, a Node3D or a Vector3.
  - nat20: a radiant column, a halo, stars and sparks, and a big gold "NATURAL 20" banner.
  - nat1: smoke, a sputter, a cracked-ground decal, an inward red ring, and a red banner.
  - success: a gold halo and motes. fail: an ember ring.
  - neutral: only a "<label> <total>" banner.
  - The roll type adds a ring: an amber rune ring for DM-asked rolls, a grey hex ring in combat.
  - It is silent: DiceFeel plays the stings.
- **Where.** game/vfx/vfx_player.gd (play_roll_outcome, play_roll_outcome_from) and the roll_* kinds in the library.
  Also tests/unit/test_vfx_combat_text.gd and the demo group "rolls".
- **Wired.** ui_table connected DiceRollCards.roll_shown to play_roll_outcome in
  GameTableScreen._on_roll_shown (test_game_table). Nothing is left for this stream.
- **Next, if wanted.** A cracked-ground decal under a nat 1 that shows past the token's base (today the base
  hides most of it).
- **How to test.** `--filter=test_vfx_combat_text`, then the gallery `--only rolls`.

## 4. Spells of 4th-9th level and monster abilities (looks)

- **Done.** The "actions" table has 99 more hand-tuned looks:
  - 4th-9th level spells, e.g. Banishment, Wall of Force, Sunbeam, Circle of Death, Delayed Blast Fireball,
    Finger of Death, Earthquake, Sunburst, Power Word Stun/Kill, Storm of Vengeance and Prismatic Wall;
  - plain monster abilities the SRD files lack: Wing Attack, Roar, Thunderous Roar, Trample, Constrict, Swallow,
    Frost/Necrotic Breath, Spit, Spore Cloud, Shadow Step, Lair Action and more.
  - "Beast King's Tail" (a homebrew boss's attack) finds the SRD's "Tail". Breath weapons the SRD has (young dragons, hell hound) keep their
    SRD-derived look.
- **Next.** When content/srd51/spells_4..9.json land, VfxActions loads them by itself. test_every_srd_spell
  plays each one. When the campaign's legendary monsters get stat blocks (D5-EN-01..04, D7-EN-04..06), play their
  action names through `vfx.look_for(name)`, and add a library entry for any that come back {}.
  Lair actions (D5-AI-02): `play_action("Lair Action", ...)`, or a named entry per lair.

## 5. Weak spots

- Rain on a light floor is faint. The light streaks show well against dark ground and sky, and only just over the
  demo's beige tiles. Snow, leaves, embers, fog and fireflies read clearly.
  - Next step: a darker core or a thin dark edge for the "streak" shape in game/vfx/shaders/vfx_sprite.gdshaderinc,
    or a mix colour picked from the map's ground brightness. Check it with `--only weather`.
  - In the demo, ripples show off the board's edge only because the demo's weather area is 3 m larger than the
    board.

- The lightning bolt layer is the biggest CPU cost of a salvo. The ribbons are now built in one ArrayMesh call
  (91 us a bolt against 130 us before). The rest is node setup.
- Windowed frame times on this PC are noisy while 8+ Godot runs share it. Use best-of-N, and read spikes with
  0 new nodes as machine load.
- Weather lightning picks strike spots at random in the window: it never strikes a token on purpose.
