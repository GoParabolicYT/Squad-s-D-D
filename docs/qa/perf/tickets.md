# Performance tickets (stream perf)

Changes in files the perf stream does not own, with the measured cost, the exact change and the risk. The
orchestrator routes each one to its stream. Numbers come from `tools/perf/cpu_bench.tscn` (headless, the DM's PC
with six players, release-like: store strict guard off unless stated) and `tools/perf/perf_probe.tscn` (windowed,
2560x1440, FSR 2.2 Quality). Reference machine and method: [baseline.md](baseline.md). The machine had 7-10 other
Godot processes running during most runs, so single numbers are +-15%; the large effects below are far outside that.

**Status at 06:05** (re-measured, see baseline.md): PERF-001 landed (combat turn fan-out 160 ms -> 1.5 ms, 644 KB ->
10 KB, 0 resyncs). PERF-002 landed (token move 22-39 ms -> 2.2-2.3 ms; door toggle 24-33 -> 10-12 ms). PERF-003 landed
(strict guard opt-in). PERF-004 landed (ModelStream: build 9-10 s -> 2.4-2.9 s). PERF-005 partly landed (props merged
per material, tiny parts shadowless: tavern 5120 -> 3743 draws; walls and identical-prop MultiMeshes still open).
PERF-008 done. Open: PERF-005 (walls), -006, -007, -009, -010 (now the tavern's biggest cost), -011, -012, -013,
-014, -015.

**Status at 07:55:**
- PERF-006 met: overland GPU 13.1 -> 5.9-6.2 ms, frame p95 6.6-6.8 ms.
- PERF-013 done by perf: worker reads, mipmaps. model_share.gd still calls the synchronous read, see the handoff.
- PERF-016 step 1: the cabin props at 2K were applied, then undone at 07:53. It waits for the owner's decision.
- PERF-018 landed by the orchestrator at 07:47: the exit leak, from sub-threaded loads.
- New: PERF-016 steps 2-3 (cabin) and PERF-017 (env_nature oaks).

| ID | Pri | Stream | What | Measured now | Expected after |
|---|---|---|---|---|---|
| PERF-001 | P0 | battle | Every combat turn resyncs all six players | 160 ms (p95 250) host main thread + 644 KB per turn on the sample map; 1.2-2.4 s + ~6 MB per turn with the interiors pack loaded | ~1-3 ms, ~10-30 KB per turn |
| PERF-002 | P1 | table | A token move recomputes every player's vision mask | 22 ms per move (p95 27), 39 ms with the pack loaded; door toggle 24-33 ms | ~4-8 ms per move |
| PERF-003 | P1 | phase1 | Store strict guard deep-copies and compares the whole state per command in debug binaries | +90-100 ms per command with the pack loaded (2.7 MB state); +3-6 ms on the sample map | 0 outside tests |
| PERF-004 | P1 | table | Models and animation clips load synchronously on the main thread | table build is one 9-10 s frame; first draw another ~3.5-5.5 s | no frame over 250 ms; ENet keeps polling |
| PERF-005 | P1 | table + interiors | Interior walls and props: one MeshInstance3D and one BoxMesh per part, nothing merged | tavern ground floor 5120 draw calls, render CPU p95 7.2 ms | < 1500 draws, render CPU p95 < 4 ms |
| PERF-006 | P2 | world | Overland over the frame budget | frame p95 18.8 ms, GPU p50 13.1 ms, 1002 draws, 5.2 M primitives, 6677 nodes | p95 <= 16.7, GPU <= 12 |
| PERF-007 | P1 | release + QA | The session must run the release export, never the editor/console binary | see PERF-003: debug binaries pay the strict guard on every command | - |
| PERF-008 | P1 | heroes + monsters | Textures extracted from hero/monster GLBs exist only in the mirror that imported them; every mirror sync deletes them | models load without textures (or crash TokenView) after a sync; when present they are Lossless: monsters ~2031 MB VRAM | monsters ~274 MB VRAM once extracted files live in the project and `hq_import_policy.py` runs |
| PERF-009 | P1 | table | `TableView._sync` (fog included) runs in full on every state change on every PC | 1-2 ms per change in the DM's view, but 22 ms (sample dungeon) to 48 ms (tavern) in a player's view (fog) | < 4 ms |
| PERF-010 | P2 | table | Shadowed omni lights in interiors (props' flames + carried torches + map lights) | tavern: 12 shadowed omnis, 624 shadow-casting meshes | <= tier `light_shadows` (High 4) in total |
| PERF-011 | P1 | table + loading | First draw of a map compiles ~50 pipelines inside one frame | 49-53 draw-time compilations, first frame 3.5-5.6 s | <= 50 total and none after the loading screen lifts |
| PERF-012 | P2 | release | Export without the shader baker | every friend's first launch compiles all shaders | baked: first launch like the second |
| PERF-013 | P1 | release + table | Campaign models read at run time (GLTFDocument: the DM's exported build, every player's PC via ModelShare) | 212-1238 ms per model on the calling thread; 48 MB GPU per model, no mipmaps (shimmer) | read on a worker; mipmaps on; 64 MB per model (BC impossible at run time in a release build) |
| PERF-014 | P1 | battle | Every combat command deep-copies the whole `table` root | with the DM's pack (37 maps, 926 KB table root) `combat.turn.next` dispatch 52.7 ms avg / 120 ms p95 (3.1 ms on the sample map) | ~3-5 ms |
| PERF-015 | P2 | cabin | Main menu cabin: 832 mesh instances, 777 distinct meshes, nothing merged | 2892 draw calls, 594 shadow casters, 110 draw-time pipeline compiles, boot to menu 23.6 s (under load), VRAM 3.3 GB | < 1200 draws |
| PERF-016 | P1 | cabin | The cabin menu at true native 4K: its own Environment effects at 2.25x the pixels | GPU 13.5 ms (was 7.5 at 1810x905), VRAM 4.4-4.7 GB; with the 06:5x autumn oaks 15.7 ms, 6.0 M primitives, 5.1 GB | GPU <= 11 ms at 4K; 2K props only if the owner approves |
| PERF-017 | P2 | env_nature | The library's oak trees are 1.1-2.1 M triangles each (Poly Haven island trees, LOD0 only in the file) | three oaks in the cabin's window view: +4.2 M primitives a frame, +2.2 ms GPU at 4K; tables, interiors and world sites can place them, with shadows on High/Ultra | <= 100-150 k triangles per tree up close |
| PERF-018 | P1 | cabin + table | Threaded loads with `use_sub_threads=true` leak the engine's load tokens: "N ObjectDB instances were leaked at exit" | headless boot and quit: 67 (menu loaded) to 133 (quit while loading) leaked RefCounted; the cabin's 46 files alone: 58-71 | 0 leaked; menu built 4.5 s instead of 5.0-5.6 s |

---

## PERF-001 (P0, battle): combat turns resync every player

- **File:** `core/combat/combat_module.gd:157-165` (`project_event`): for any event other than `combat.logged` /
  `combat.unlogged` it returns `null`, which `core/net/visibility.gd:231` turns into "placeholder + resync". So every
  `combat.state.changed` (every turn, attack, damage, condition) makes `HostSession._on_events_applied`
  (`core/net/host_session.gd:596-598`) build and send a full `Visibility.snapshot_for()` to each of the six players.
- **Measured** (`cpu_bench`, 26 combatants: 5 heroes, the skeleton, 20 monsters, 30 turns): `combat.turn.next`
  dispatch 4.7 ms, fan-out **160 ms avg, 250 ms p95**, **644 KB sent per turn**, 180 resyncs in 30 turns (6 per turn).
  With the DM's interiors pack loaded (36 maps, 2.7 MB state) one projected player snapshot is **1006 KB and
  190-400 ms** to build and encode, so a turn becomes **~1.2-2.4 s of frozen host and ~6 MB of upload**: on a home
  connection (5-20 Mbit/s up) that is 2.5-10 s before the players see the turn.
- **Change:** in `project_event`, for `combat.state.changed` return a projected event instead of `null`, e.g. a new
  event `combat.view.set` with payload `{"combat": CombatView.project(state, viewer)}` (the state passed in is the
  state after the event; `CombatView.project` already applies the spoiler rules), whose reducer replaces
  `state["combat"]` on the client. Keep `null` (resync) only where the combat projection cannot be expressed
  (none known). Alternative with the same gain: a scoped resync in HostSession that sends only the combat root
  (`{"kind": "subtree", "root": "combat", ...}`).
- **Gain:** ~160 ms -> ~1-3 ms host time per turn on the sample map (1.2-2.4 s -> ~3 ms with the pack), 644 KB -> ~10-30 KB.
- **Risk:** medium: it is the spoiler firewall. Tests: `test_combat*`, the six leak tests (`test_leak*`), and a
  player-view check that hidden monsters' HP/AC never appear in the event.

## PERF-002 (P1, table): every move recomputes every player's vision

- **Files:** `core/table/token_module.gd:263-265` (`move_specs` -> `TableModule.explored_growth`),
  `core/table/table_module.gd:605-620`, `core/vision/vision_query.gd:322-357` (`seen_mask`).
- **Measured:** `seen_mask` 4.3 ms per actor (p95 7.0); `explored_growth` for the sample map's 5 actors 32 ms avg;
  `table.token.move` dispatch **22 ms avg / 27 p95** on the sample map, **39 ms avg / 64 p95** with the pack loaded;
  `table.door.toggle` 24-33 ms. At 60 fps that is 1-4 dropped frames on the DM's PC for every move; QA's soak moves a
  token every 0.5 s and sees 20-50 frames a minute at 33-41 ms: this is the likely source.
- **Change:**
  1. `move_specs(state, m, tok, plan, elev)` passes `tok["id"]` to `explored_growth(state, copy, moved_id)`, which
     skips every actor whose `VisionQuery.viewers(state, map, actor)` does not contain the moved token (one hero
     moving = 1 actor instead of 6; door/wall/light changes still pass "" = all actors).
  2. In `seen_mask`, the `lit` and `dark` masks (lines 330-341) depend only on the map: build them once per
     `explored_growth` call and pass them in (an optional parameter), instead of once per actor.
  3. Replace the per-sample GDScript loop at `vision_query.gd:350-352` (`for i in see.size(): if dark[i] != 0`)
     with a mask operation (`ExploredMemory.and_mask(see, not_dark)` with `not_dark` built once per call).
  4. Optional for door toggles (all actors): `WorkerThreadPool.add_group_task` over the actors (pure data, read-only
     map), results joined in actor order so the events stay deterministic.
- **Gain:** a move 22-39 ms -> ~4-8 ms (1 and 2), a door toggle 24-33 ms -> ~8 ms (2 and 3), ~3 ms with 4 on 8C/16T.
- **Risk:** low-medium; the result must be identical (it is the same computation for fewer actors). Tests: `test_vision*`, `test_fog*`, `test_table*`.

## PERF-003 (P1, phase1): the store's strict guard in debug binaries

- **File:** `core/state/state_store.gd:30` `var strict := OS.is_debug_build()` and `:84-89` (`state.duplicate(true)`
  then `_same(state, before)` on every command).
- **Measured:** with the pack loaded (2.7 MB state), `table.token.move` dispatch 127 ms (strict) vs 39 ms (not);
  chat 196 ms vs 15 ms; setup of a full table 46 s vs 4 s. Sample map only: +3-6 ms per command.
- **Change:** make it opt-in: `var strict := OS.is_debug_build() and AppPaths.profile().begins_with("test")` (the test
  runner already passes `--profile=test...`), or a `--strict-store` user argument the test runner adds.
- **Gain:** ~90-100 ms per command in any run of the editor/console binary (QA soaks, rehearsals, a DM who starts the
  game from the Godot exe). Release exports already skip it.
- **Risk:** low (tests keep it on).

## PERF-004 (P1, table): synchronous model and clip loading

- **Files:** `game/table/token_view.gd:213` (`var ps: PackedScene = load(path)` inside `setup`, called from
  `TableView._sync_tokens`), `game/table/token_rig.gd:260-262` (`_open_clip`: `load(path)` of each FBX clip).
- **Measured:** `perf_probe` table targets: the whole table build is **one 9.0-10.1 s frame** (tavern 7.4 s,
  clearing 8.6 s), then the first draw is another **3.5-5.6 s** frame (200 pipeline compiles and the texture upload).
  Load bench numbers (sequential vs threaded) are in baseline.md.
- **Change:** `TableView` asks for every model and clip the map's tokens need with
  `ResourceLoader.load_threaded_request(path, "", true)` as soon as a map (or a token) appears, builds the token with
  its pawn (`_build_pawn` exists) and swaps the model in from `_process` when
  `load_threaded_get_status(path) == THREAD_LOAD_LOADED` (a per-path pending list; `load_threaded_get` once, then the
  cache). The party's five models and their clip sets can be requested at app start (the lobby has time).
- **Gain:** no frame over ~250 ms while a map or a monster appears; the host keeps polling ENet.
- **Risk:** medium (token appearance timing; grounding is measured after the model arrives).

## PERF-005 (P1, table + interiors): draw calls in interiors

- **Files:** `game/table/walls_view.gd:215-223` (`_block`: a new `BoxMesh` and `MeshInstance3D` per wall part: posts,
  leaves, iron bands, sills), `game/table/props/prop_builder.gd:173-189` (one `MeshInstance3D` and a new primitive
  mesh per prop part).
- **Measured:** tavern ground floor **5120 draw calls** (each part is drawn in the depth pre-pass, the colour pass and
  every shadow pass of each shadowed light that reaches it), render CPU p50 4.9 / **p95 7.2 ms**; the sample
  dungeon crowd 1149, the clearing 763. Scene make-up counts are in baseline.md.
- **Change:**
  1. `PropBuilder.build`: after the parts are made, merge the static ones into one `ArrayMesh` with one surface per
     material (`SurfaceTool.append_from(mesh, 0, part_transform)` per part, `commit()` per material); keep separate
     only flames, glow cards and animated parts.
  2. `WallsView`: build all plain wall/window blocks of a map into one merged mesh per material per 8 m x 8 m chunk
     (chunks keep frustum culling); doors stay separate (they swing).
  3. Identical props (same def and tint) on a map: one `MultiMeshInstance3D` per def per chunk using the merged mesh.
  4. Parts smaller than ~0.15 m: `cast_shadow = SHADOW_CASTING_SETTING_OFF` (Field Manual p.55: omit tiny shadow casters).
- **Gain (estimate):** 5120 -> < 1500 draw calls, render CPU p95 7.2 -> < 4 ms; the merge also shortens the build.
- **Risk:** low-medium (props that are lifted/thrown must stay one node: merging inside one prop keeps that).

## PERF-006 (P2, world): overland over budget

- **Measured:** `perf_probe --target=overland` (practice map, player view): frame p50 17.5 / p95 18.8 ms, GPU p50
  13.1 / p95 14.8 ms, 1002 draw calls, 5.16 M primitives, 6677 nodes, VRAM 828 MB.
- **Change (to confirm with the world helper):** visibility ranges (HLOD) on the cell content beyond the camera's
  useful range, mesh LOD on trees/rocks (`lod_bias`), and a GPU split per effect (volumetric fog, SSR, SSIL) on this
  view to see which one dominates.
- **Risk:** low.

## PERF-007 (P1, release + QA): run the release build

The DM's PC must run the exported release build (tools/release/build.ps1 uses `--export-release`). The editor and
console binaries are debug builds: every command pays PERF-003. QA's soak numbers from the editor binary include it.

## PERF-008 (P1, heroes + monsters): extracted model textures missing from the project (FIXED 04:45)

- **What happened:** Godot extracts a GLB's embedded images next to it on import (`<model>_<image>.jpg/png` +
  `.import`). Those files existed only in the mirror that first imported the model; `tools/dev/mirror_test.sh`
  mirrors the project with robocopy `/MIR`, so every sync deleted them and the next run loaded the models without
  textures (TokenView crashed on three monsters in the perf mirror). Pre-declaring `.import` files without the
  images is worse: the importer then embeds the textures uncompressed (one hero's scene grew from 2.6 to 61 MB).
- **Fix (done):** the heroes helper copied the hero's three extracted textures, the monsters helper the 19 monsters'
  textures and `.import` files, into the project; then `python -I tools/perf/hq_import_policy.py . --roots=campaign/monsters --apply`
  (63 files: BC1 colour, BC5 normals, BC1 linear metal/rough, mipmaps) and `--characters --roots=assets/characters --apply`
  (the hero's three: BC7 high quality colour and metal/rough, BC5 normal).
- **Measured:** estimated GPU memory of every monster texture resident at once **1248 -> 208 MB**; heroes 1664 -> 1472 MB
  (the other heroes were done earlier: 18 files, 4K Lossless -> BC7/BC5). Policy fixes made on the way: `_mr` maps are
  linear data, and folders starting with `_` (`_check`, `_tools`: review shots) are skipped.
- **Rule for new models:** after a new GLB is imported in a mirror, copy its extracted images and their `.import`
  files into the project beside the GLB, then run the policy on that folder.

## PERF-009 (P1, table): TableView._sync runs in full on every state change

- **Files:** `game/table/table_view.gd:444-492` (`_on_changed` -> `_sync`: walls, lights, props, portals, traps,
  grass, fires, tokens, overlay and `fog.redraw` for every change of any root, chat and dice included),
  `game/table/fog_view.gd:76-112` (`redraw`: decodes the explored mask, a per-sample GDScript loop at lines 88-89, a
  new `ImageTexture`, `VisionQuery.view_polygons` for every eye, new `Polygon2D` nodes, a SubViewport render).
- **Measured** (`perf_probe`, `_sync` called 10x): 1.2-2.0 ms per change in the DM's view, but **22 ms (sample
  dungeon crowd) and 48 ms (tavern) in a player's view**: the difference is `fog.redraw`. Every chat line, dice
  roll or sheet edit costs each player's PC 1-3 frames.
- **Change:** (1) `_on_changed(path)`: return early when `path`'s root is not one the table reads (table, interiors,
  combat, vision/session roots: the helper lists the `state().get(...)` roots the views read). (2) `fog.redraw`:
  return early when `hash([shroud, actor, explored[actor], eyes' x/y/elevation/senses, walls, doors, lights])` equals
  the last one. (3) Drop the loop at `fog_view.gd:88-89` (the shader can treat any non-zero byte as explored) and
  `update()` the existing ImageTexture when the size is unchanged.
- **Gain:** on a player's PC, chat/dice/sheet changes 22-48 ms -> ~0; a token move 22-48 -> ~5-10 ms.
- **Risk:** low (the result is identical; the early return must include every input the fog reads).

## PERF-010 (P2, table): shadowed omni lights in interiors

- **Measured** (tavern ground floor, `perf_probe --target=interior`): 12 omni lights with shadows, 624 shadow-casting
  meshes; each shadowed omni renders the casters in its range 6 times (cube map). `--fx_sweep` on the sample dungeon
  crowd (5 shadowed omnis): turning their shadows off drops the draw calls from 1142 to 560 (half of all draws are
  omni shadow passes) and the GPU by ~0.6-1.3 ms; the sun's shadow is another ~180 draws.
- **Files:** `game/table/lights_view.gd:73` (map lights: budget `light_shadows`), `game/table/props_view.gd:28`
  (props' flames: `light_shadows - 2`), `game/table/token_view.gd:797` (`carried.shadow_enabled = true` for every
  carried torch, outside any budget).
- **Change:** one shared budget per map: `TableView` hands out `light_shadows` (High 4, Ultra 8) to the lights
  nearest the camera target across map lights, prop flames and carried lights; the rest light without shadows.
  Re-assign when the camera target moves more than a few cells (no per-frame work).
- **Gain:** shadow passes 12 -> 4 at High (GPU and draw calls: each shadowed omni adds up to 6 passes over its casters).
- **Risk:** low (visual: the nearest lights keep their shadows).

## PERF-011 (P1, table + loading): first-draw pipeline compiles

- **Measured:** the first frame a table map is drawn compiles 49-53 pipelines (`PIPELINE_COMPILATIONS_DRAW`) and
  takes 3.5-5.6 s together with the texture upload; walking into a new room or a first spell compiles more.
- **Change:** behind the loading screen, after the map is built: point the table camera at the whole board for ~10
  frames (the overlay stays opaque on top), and draw each of the map's effects once (`VfxPlayer.warm_up()` already
  does this for effects: call it during loading, not on first use). Lift the loading screen only when
  `Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_DRAW)` stops rising for 3 frames.
- **Gain:** no compile hitch after the loading screen lifts.
- **Risk:** low.

## PERF-012 (P2, release): shader baker off in the export

- **File:** `export_presets.cfg`: `shader_baker/enabled=false`.
- **Change:** `true`, then verify that `tools/release/build.ps1` still exports headless (the baker needs the Vulkan
  driver; if the headless export cannot bake, export without `--headless`).
- **Gain:** a friend's first launch does not compile every shader (first-launch hitches gone).
- **Risk:** low (bigger pack; export time).

## PERF-013 (P1, release + table): campaign models read at run time

- **Files:** `core/release/campaign_assets.gd:117-136` (`_read`, `scene_from_glb`: `GLTFDocument` with
  `HANDLE_BINARY_EMBED_AS_UNCOMPRESSED`). This is how the DM's exported build reads campaign models (the export never
  holds `campaign/`) and how every player's PC opens a model ModelShare sent.
- **Measured** (`tools/perf/gltf_tex_bench.gd`, the 18 campaign monsters): read **212-1238 ms per model** on the
  calling thread (8.2 s for all 18); each model's textures take **48 MB on the GPU with no mipmaps** (2K RGB kept as
  RGBA8), so they shimmer at table distance and thrash the GPU texture cache; 888 MB for all 18 (208 MB imported).
  **A release build cannot compress textures at run time:** tested with the 4.7.2 release export template,
  `Image.compress()` fails for BC, ETC2 and ASTC (`_image_compress_bc_func is null`, ERR_UNAVAILABLE); only
  `generate_mipmaps()` works (14 ms for a 2K image, 100-195 ms per model).
- **Change:** (1) read on a worker: `WorkerThreadPool.add_task` around `append_from_buffer`/`append_from_file` +
  `generate_scene` + `pack` (no scene tree involved), the token shows its pawn meanwhile (TokenView already has the
  shimmer for this); (2) in the same task, `generate_mipmaps()` on every image of the GLTFState before
  `generate_scene` (or on each material texture's image afterwards, then `ImageTexture.update`); (3) later (P2):
  ship pre-compressed textures in the DM pack, built in the editor where the compressors exist (raw BC blocks +
  `Image.create_from_data` at load), if VRAM gets tight.
- **Gain:** no 0.2-1.2 s freeze when a monster first appears on any PC; no shimmer; 64 MB per model with mipmaps.
- **Risk:** low-medium (threading: no node may enter the tree from the worker).
- **Done (perf, temporary claim, 06:40):** `core/release/campaign_assets.gd`. Every image read at run time now gets
  mipmaps as it is decoded (a `GLTFDocumentExtension` that only acts on CampaignAssets' own reads). New, additive
  API: `request(rel)` / `is_ready(rel)` read a model on a worker thread ahead of time (`load_glb` then answers at
  once, or waits for that read instead of starting another), and `scene_from_glb_async(id, bytes)` /
  `scene_async_ready(id)` / `scene_async_take(id)` do the same for ModelShare's in-memory models. The synchronous
  API is unchanged. Lesson: `PackedScene.pack()` reads meshes back from the RenderingServer, which from a worker
  waits for the main thread, so packing stays on the main thread (a worker that packs deadlocks when the main thread
  waits for it; caught by tests/unit/test_perf_campaign_assets.gd). Still to do (release/table): call `request()`
  when a map or encounter is prepared, and in ModelShare use `scene_from_glb_async` instead of `open_scene`.

## PERF-014 (P1, battle): combat commands copy the whole table root

- **File:** `core/combat/combat_tx.gd:13` (`SIM_ROOTS := ["combat", "heroes", "table"]`) and `:32-35`: every combat
  command deep-copies each of these roots into its scratch state. `table` holds every map; with the DM's interiors
  pack loaded it is 926 KB of JSON (37 maps).
- **Measured** (`cpu_bench`, 26 combatants, release-like, 06:00): `combat.turn.next` dispatch **3.1 ms** avg on the
  sample map, **52.7 ms avg / 119.6 ms p95 with the pack loaded**; `combat.start` 68-158 ms. The fan-out after a
  turn is now 1.5-4.2 ms and 10 KB (PERF-001 landed: 0 resyncs per turn, was 160 ms and 644 KB).
- **Change:** copy `table` shallowly and its `maps` dictionary shallowly, and deep-copy only the maps the battle's
  combatants stand on (`combatants[*].ref.map`, usually one), e.g.
  `var t: Dictionary = state["table"].duplicate(false); var maps: Dictionary = (t.get("maps", {}) as Dictionary).duplicate(false); for m in _combat_maps(state): maps[m] = (maps[m] as Dictionary).duplicate(true); t["maps"] = maps; sim["table"] = t`.
  Any other `table` key a combat reducer writes must be deep-copied too (check the reducers' paths).
- **Gain:** ~50 ms -> ~3-5 ms per combat command on the DM's real state (every attack, damage, condition and turn).
- **Risk:** low-medium: a reducer writing into an uncopied map would mutate the live state (the store's strict
  guard in tests catches exactly that: run `test_combat*` with strict on).
- **Still open after PERF-001:** `combat.start` resyncs every player once (6 resyncs, 724 KB on the sample map,
  5.6 MB and 1.1 s with the pack). Once per fight; worth the same projected-event treatment if fights start often.

## PERF-015 (P2, cabin): the main menu cabin draws 2892 calls

- **Measured** (`perf_probe --target=menu`, 4K borderless, native + FSR Quality, 06:00): 832 MeshInstance3Ds, 777
  distinct meshes, 276 distinct materials, 594 shadow casters, 18 omni + 3 spot lights; 2892 draw calls, GPU 7.5 ms,
  VRAM 3.3 GB, 782 pipelines compiled while loading (110 at draw time), boot to "Ready" 23.6 s with ~20 other Godot
  processes running, worst loading frame 3.6 s.
- **Change:** the PERF-005 treatment for the cabin's static set dressing: merge static meshes per material
  (`SurfaceTool.append_from`) at build time, MultiMesh for repeated items (logs, books, bottles, planks), no shadow
  for parts under ~0.15 m; then warm the cabin's pipelines behind the boot splash (PERF-011).
- **Gain (estimate):** 2892 -> < 1200 draws; a shorter first frame.
- **Risk:** low (static dressing only; anything the player touches stays separate).

## PERF-016 (P1, cabin): the cabin menu at true native 4K

- **Measured** (`perf_probe --target=menu`, 4K borderless, Ultra, FSR Quality; the cabin's 3D now renders in
  physical pixels: 2715x1358 internal, was 1810x905). Code of 07:29: **GPU 13.5 / 14.0 ms** (p50 / p95), frame
  14.1 / 14.5 ms, 3008 draws, 2.0 M primitives, **VRAM 4.4 GB** (textures 3.5 GB). At 05:43 (old size): GPU 7.5 ms,
  VRAM 3.3 GB. The code of ~06:55 also had three autumn oaks outside the window (PERF-017): 15.7 ms, 6.0 M
  primitives, 5.1 GB; the cabin stream turned them off at 07:02 for looks, which removed that cost.
- **Where the 13.5 ms goes** (`--fx_sweep`, same run): the two shadowed omni lights 1.7 ms, SDFGI 1.1 (Ultra only),
  volumetric fog 1.1, glow 0.8, SSIL 0.65, SSAO 0.2; the rest is the geometry and lighting at 3.7 M pixels.
- **Where the VRAM goes** (`tools/perf/scene_census.gd -- --cabin`): 132 textures, most of them 4K Poly Haven sets
  for small table props (pears, croissant, buns, bowl, plate, pocket watch, compass, leather, ...) plus the 6144x4096
  world atlas on the board. A 4K set is ~43 MB on the GPU; a croissant covers ~150 px of a 4K screen.
- **Changes (cabin stream):**
  1. **Owner decision (not applied).** The owner asked for the highest-quality textures, materials and models in
     the cabin, so a resolution cut there is his call, even when it looks the same. Perf applied it at 07:52 and
     undid it at 07:53 on the orchestrator's word; the 4K imports ship.
     - **Proposal:** a 2K import limit on 8 small cabin prop sets (Rockingchair_01, carved_wooden_plate, croissant,
       food_pears_asian_01, hamburger_buns, painted_wooden_chair_02, treasure_chest, wooden_bowl_01), 24 `.import`
       files.
     - **Measured in the perf copy:** about 256 MB less texture memory (3463 -> 3207 MB), VRAM 4.4-4.7 -> 4.3 GB,
       and the worst loading frame 3.8 -> 2.8 s. GPU and the dice board were unchanged.
     - **Visual check:** identical at 1:1 in the table close-up at 4K:
       [cabin_props_2k_before_after.jpg](cabin_props_2k_before_after.jpg) (left before, right after).
     - **Command, if approved:** `python -I tools/perf/hq_import_policy.py . --roots=assets/hq
       --only=Rockingchair_01,carved_wooden_plate,croissant,food_pears_asian_01,hamburger_buns,painted_wooden_chair_02,treasure_chest,wooden_bowl_01
       --size-limit=2048 --apply`.
     - **The loading-frame win without a quality cut:** spread the cabin build over more frames (the cabin's
       handoff, item 2).
  2. Omni shadows: the two shadowed omnis as `OmniLight3D.OMNI_SHADOW_DUAL_PARABOLOID` (2 passes instead of 6), or
     one shadowed omni: ~1 ms.
  3. Optional: SDFGI off when the cabin's internal height is over 1440 px (a 4K screen): 1.1 ms.
- **Expected after 2 and 3:** GPU ~11 ms at 4K Ultra on the reference card. The menu at 4.4-4.7 GB stays under the 5.5 GB peak
  for 8 GB cards, and the table loads after it (the router frees the menu screen on leaving: `ui/router.gd:150`).
- **Risk:** low; check the menu shot before and after (`ui/theme/cabin/cabin_demo.tscn -- --shot <folder>`).

## PERF-017 (P2, env_nature): the library oaks are 1.1-2.1 M triangles each

- **Measured:** `game/env/data/nature.json` `tree_oak` variants are the Poly Haven island trees, whose 2K glTFs
  hold LOD0 only: island_tree_01 1.60 M triangles, _02 1.07 M, _03 2.08 M (counted from the files). Three of them in
  the cabin's window view (code of ~06:55) added **4.24 M primitives a frame and 2.2 ms GPU** at 4K: Godot's
  automatic mesh LOD did not reduce them at that distance. `tree_oak` can also be placed by table props
  (`game/table/data/props.json`), interiors (`core/interiors/data/prop_weights.json`) and world sites
  (`world/scripts/world_sites.gd`), and casts shadows on High and Ultra (each shadow pass draws it again).
- **Change:** a decimated copy of each island tree (Blender decimate to 100-150 k triangles, leaves kept as cards)
  as the variant's scene, keeping the full trees only where the camera is far (world sites already switch to
  `broadleaf_far` beyond range). Until then, keep `tree_oak` off table maps and the cabin.
- **Gain:** ~1-2 M triangles per oak per pass; one oak with shadows on a table map is ~5-8 M triangles today.
- **Risk:** low; compare the env demo's tree sheet before and after.

## PERF-018 (P1, cabin + table): exit leak from sub-threaded loads

- **Measured** (perf copy, `--headless --verbose`, 07:35-07:45): booting the app and quitting leaks 67 plain
  RefCounted objects with refcount 0 once the menu has loaded (`--quit-after 600`). Quitting while it still loads
  (`--quit-after 120`) leaks 133, with refcounts 0, 1 and 2: the same as the installed build's 78-127.
- **Cause:** Godot 4.7.2's threaded loader, when many `load_threaded_request(path, "", true)` run at once, keeps one
  load token per sub-resource alive even after every request is collected with `load_threaded_get`. A probe requested
  the cabin's 46 library files that way and collected all of them: 58-71 leaked. With `use_sub_threads=false`, 0 leaked.
  The leaked ids decode (ObjectDB validator = creation order) to runs of three, interleaved with the cabin's
  glTF loads. Statics are not the cause: `tools/perf/leak_census.tscn` reads every `static var` under core/, game/,
  ui/ and world/ at exit and finds only a RegEx and a Crypto (native classes, not in the leak list).
- **Change:**
  - `ui/theme/cabin/cabin_scene.gd:135`: `ResourceLoader.load_threaded_request(p, "", true)` ->
    `ResourceLoader.load_threaded_request(p, "", false)`
  - `game/table/model_stream.gd:27`: `ResourceLoader.load_threaded_request(path, "", true)` ->
    `ResourceLoader.load_threaded_request(path, "", false)`
- **Measured with both changes (copy only):** 0 leaked at `--quit-after 120` and `--quit-after 600`. Windowed menu at
  4K: built 4.5 s (5.0-5.6 s before), worst loading frame 3.8 s (4.4-4.6 s), GPU the same. The files still load in
  parallel, one per worker thread: 46 files took 400-408 ms with this change and 354-400 ms without it.
- **Rule:** any new `load_threaded_request` call uses `use_sub_threads=false` and collects every request with
  `load_threaded_get`, including failed ones and the ones it gives up on (`kit.give_up()` in the cabin
  leaves its token open until exit).
- **Risk:** low. Possibly related to the exit crash (139); re-check it after the change.
