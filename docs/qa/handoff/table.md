# Handoff: table (the 3D tabletop: board, tokens, vision and fog, props, lights, the table screen)

Stream files: `core/table/**`, `core/vision/**`, `game/table/**`, `ui/screens/table/**`, and the tests
`tests/unit/test_{table,map,token,vision,fog,movement,template}*.gd`. Everything listed under "Landed" is in
the live folder and passed in a private copy.

Run the gate for this stream in a private copy (never on the shared folder):

```
bash tools/dev/mirror_test.sh table "--filter=test_table|test_token|test_movement|test_prop|test_vision|test_fog|test_game_table"
bash tools/dev/mirror_test.sh table_assets --with=assets "--filter=test_table_env_ground|test_table_props|test_token_shared|test_release"
```

The second copy is about 10 GB once imported; delete it when you're done (`tools/perf/mirror_stale_imports.py`
trims it between runs).

## Landed on 2026-12-06 (one line per change)

- D2-SYS-17 (blocks play): sealed campaign models (`asset://<sha256>` + `model_key`) open off the main thread.
  `TokenView` shows the shimmering pawn, reads and unseals the file, and reads the glTF on a worker
  (`CampaignAssets.scene_from_glb_async`), then swaps it in (one token per frame). Every token with that model
  shares the one read (`TokenView._shared_scenes`, cleared by `TokenView.clear_shared()` when the table closes).
  DM-pack campaign paths stream the same way (`CampaignAssets.request` / `is_ready`). Without streaming
  (tests, still renders) the old synchronous path stays. Tests: `test_token_shared_model.gd` (6).
- QO-001 table half: `test_token_view_pose.gd` builds a monster with its own "idle" and "sit" clips in code;
  pose "sit" plays "sit", the lowest bone stays within 0.05 m into / 0.02 m above the base, a fight stands it
  up and it sits back down after. `_build_model_node` no longer needs a rig for models with their own clips.
- env_nature T1: `PropBuilder.build` asks `EnvProps.build_for_table` first (78 kinds of real models, one variant
  per record, tinted, flame markers get the table's flame cards), then `EnvLibrary.build` for kinds env_props
  doesn't know (trees, rocks), then the old shapes. `PropBuilder.lowest_point` now measures every surface.
- env_nature T2/T3: an outdoors or village space with no map image stands on `EnvGround` (`BoardView.set_env_ground`,
  the board plane hidden; the grid toggle reaches the ground's shader). The old grass blades only draw on the
  plain board. The static signature includes the terrain, so painting a river rebuilds the ground.
- env_nature T4/T5/T6: "pool" props inside EnvGround water are left out (`PropsView.water_terrain`);
  `TableView.reveal_tokens()` feeds up to 8 token positions to `EnvLibrary.set_reveal` every 0.1 s outdoors;
  a quality change rebuilds the static scene, which calls `EnvLibrary.set_tier` / `EnvGround.set_tier`.
- PERF-010: one shadow budget for every light (map lights, lit props, carried torches, fires):
  `LightsView.cap_shadows(list, budget, focus)` keeps the brightest and nearest to the camera's target;
  `TableView.budget_shadows()` runs after every sync and every 0.5 s. Budget = the tier's `light_shadows`.
- Sky: `WorldFxView.attach(self)` in TableView; the DM panel has a "Time:" picker on hosted outdoor maps
  (`powers.sky.set`, reads `PowersModule.sky`).
- Heat shimmer on map lights, lit props and fallback fires (`VfxHeatShimmer`).
- scene.schema.json terrain kinds + `WallModule.TERRAIN_KINDS` presets: river, stream, pond, mud, ditch, rubble
  (cost 2), path, road (cost 1).
- Delete in a fight: the token menu and the Delete key go through `CombatModule.token_delete` (a monster's
  token leaves the initiative too; one Undo restores both).
- Movement in a fight: the move check uses `CombatState.token_movement_left` (the battle's budget, Dash too)
  on the token's own turn, else the table's own count.
- DM panel (ui_table #8, P1): it scrolls, starts under the toolbar and stops above the bottom bar
  (`TableScreen._fit_dm_scroll`, `dm_panel_top()`); move requests show the player's and token's names.
- Entry loading screen also warms the scene's spell looks (`VfxPlayer.warm_for(looks_in(state))`).
- Earlier today: PERF-009 fog/vision caching, streamed token models, release P0 (shared models, model_key),
  the teleport UI (Send heroes, Bring everyone here, portal signs on hover/near, door hints), QO-001 pose picker.

## Not finished

### 1. Real prop models with assets/: re-check the floor test (T1)

- **What:** with assets/ present, `test_table_props.gd :: test_every_prop_stands_on_the_floor` listed env_props
  models above the floor (map_table 0.75 m, exam_table 0.75, ledger_desk 0.69, cart 0.40, ...). The cause
  was the measurement: `PropBuilder.lowest_point` read only surface 0 (a table top), now every surface.
  env_buildings' self-built stairs going down (-0.21 m) are allowed by the test (`_self_built`).
- **Where:** `game/table/props/prop_builder.gd` (`build`, `lowest_point`), `tests/unit/test_table_props.gd`.
- **Done:** the fix landed. With assets/ (07:26 run, import pass included): test_table_props,
  test_table_env_ground, test_table_view*, test_table_interiors, test_table_shadow_budget and test_release* all
  pass (59 of 60).
- **The one failure:** `test_token_shared_model :: test_a_sealed_model_here_opens_off_the_main_thread_and_swaps_in`
  logged 2 dummy-renderer errors (`Parameter "material" is null`, material_get_instance_shader_parameters)
  while its assertions all passed. Run alone in the same assets copy it passes with 0 errors, and it passes
  in the lean copy. The same headless error showed up earlier in test_token_stream with some real hero models
  being freed, so it looks like a node freed by an earlier test (heat shimmer cards use instance uniforms)
  logging during this test's frames.
- **Next step:** in the assets copy, run `--filter=test_table|test_token_shared` with the import pass (a
  `--noimport` run there is not valid: newer files from the shared folder need importing) and add
  `await wait_frames(2)` at the start of that test, or find which earlier test leaves the card behind.
  Any prop the floor test still lists is env_props' to ground, or goes into the test's exceptions with a reason.
- **Must not break:** a clean checkout without assets/ builds the old shapes (EnvProps checks the files).

### 2. env_buildings street-map building shells (A)

- **What:** building shells on street/village maps from env_buildings (`game/env/data/buildings.json`,
  self-building scenes with "fit": "params").
- **Where:** `PropBuilder.build` already reaches them for kinds placed as props (EnvLibrary fallback); a street
  map's buildings as their own collection is not started.
- **Next step:** agree with env_buildings which map records become shells (props with a building kind, or a
  new "buildings" collection), then build them in `PropsView._make` like props.
- **Test:** place each building kind on a 10 x 10 map; the footprint fills its cells; doors face the street.

### 3. A seated boss token on a 0.4 m dais

- **What:** a seated token on a raised prop (a 0.4 m dais) must stand on the dais top, not the board.
- **Where:** `game/table/token_view.gd` (`position.y` is always 0 + the base), `core/table/token_module.gd`
  (token `elevation` exists, in feet, for flying).
- **Done:** the pose itself plays and grounds on the base (`test_token_view_pose.gd`).
- **Next step:** when a token stands inside a prop's footprint whose def has a "top_m" (add it to dais, stage,
  throne platform in `game/table/data/props.json`), lift the TokenView by that height (visual only, not the
  rules elevation). Test: a token on a dais prop has its base bottom at 0.4 m (±0.02).
- **Must not break:** flying elevation (the stem and shadow), vision height.

### 4. Screenshot of the posed tokens for QA

- **What:** QA wants a picture of the 38 posed tokens (sleep, sit, throne, crouch...) on the table.
- **Next step:** windowed: `bash tools/dev/mirror_test.sh table --with=assets --scene=res://tools/dev/screen_tour.tscn`
  on a map with posed tokens, or the pose test's skeleton in a still render. Look at the arms in every pose
  before the picture goes to QA.

### 5. Cinematic checklist (windowed)

- Not run tonight. Needs a windowed run with assets: entry loading screen covers until models and looks are
  ready; outdoor map on EnvGround; fog; heat shimmer on torches; shadows within the tier budget.

### 6. ux audit #12: "Look here" opt-out for players

- **Done:** the Ruler tip now says what it does (drag; Space starts a new leg; Esc clears) and the "Look here"
  tip no longer promises an opt-out (`ui/screens/table/table_toolbar.gd`).
- **Next step (optional):** a player setting wired to `TableView.follow_look_here` (it exists, nothing sets it),
  then put the words back. help_table.md's "Look here" topic says "players can turn this off": fix it there too.

### 7. Multi-delete in one action

- **What:** `TokenModule._handle_delete` taking `{map, ids}` so deleting a selection is one Undo step
  (ui_shell has its own replacement). Today each token is its own action (`table_controller.gd` Delete key).
- **Must not break:** in a fight, each monster's delete goes through `CombatModule.token_delete` (initiative).

### 8. From heroes: fly speed and loot piles

- **What:** show the derived `speeds.fly` for flying tokens (Avander: fly 50) in the token's move range and
  card; draw `state.heroes.loot` piles on the board (a pile prop with its contents on hover).
- **Where:** `game/table/table_view.gd` (`_sync`), `ui/screens/table/table_screen.gd` (token card),
  `core/table/table_movement.gd` (speed).
- **Next step:** read the derived sheet's speeds where `TableMovement.remaining_ft` takes the token speed;
  add a `LootView` like `PropsView` keyed by pile id.

### 9. Time-of-day picker test

- The picker only shows when `Store.registry` has `powers.sky.set` (a hosted table); unit tests have no
  registry, so it isn't covered. Next step: a test that sets a registry with PowersModule and checks the
  "TimeOfDay" OptionButton sends `powers.sky.set`.

### 10. PERF-005 walls

- Walls as merged meshes per material (QA counted 5120 draw calls on a tavern floor; props are merged now,
  walls are not). `game/table/walls_view.gd`. Test: draw calls on the tavern map under perf's probe.
