# Handoff: stream perf

Kept current while the stream works (format: docs/data/phases_11_15.json, "handoff_file_format"). Last update 08:10.
Measurements and method: [baseline.md](../perf/baseline.md). Tickets with status: [tickets.md](../perf/tickets.md).
Engine threads: [threading.md](../perf/threading.md). Tier checklist: [graphics_tiers.md](../perf/graphics_tiers.md).
Budgets: [docs/data/perf_budget.json](../../data/perf_budget.json).

## Where things stand

- Table actions (re-measured 08:05 on a quiet machine, a hero moved every 30 frames): sample table frame p95 5.5 ms,
  crowd 6.2 ms, tavern 8.7 ms; **0 frames over 33 ms** in all three (the crowd had 19 at 03:30); move dispatch
  p95 2.2-3.8 ms. The DM's PC per command is in budget except combat commands with the DM's full pack loaded
  (PERF-014: 53 ms avg per turn).
- VRAM at High: table scenes 1.6-1.9 GB, overland 3.7-3.9 GB, cabin menu at 4K 4.4-4.7 GB: under 6 GB.
- GPU on the reference card (RTX 4070): table scenes 4.9-7.4 ms, overland 5.9-6.2, dice 5.8, cabin menu at true
  native 4K 13.5 ms.
- Exit leak (the installed build's "N ObjectDB instances were leaked"): found and fixed (PERF-018, item 9).
- Still over target: a player's PC redraws the fog for 23-45 ms on every state change (PERF-009, table helper).

## Tools (all in tools/perf/, run only in a mirror; never in the live folder)

- `perf_probe.tscn` (windowed): `bash tools/dev/mirror_test.sh perf --with=assets,world,showcase,campaign --scene=res://tools/perf/perf_probe.tscn -- --profile=test-perf --target=table_crowd --moves=30`.
  Targets: table, table_crowd, interior (`--map=<interior map id>`), overland, dice, menu, scene (`--scene_path=`).
  Options: `--png` (a screenshot beside the JSON; not `--shot`, see item 2), `--fx_sweep` (GPU cost of each
  effect), `--set=key:value,...` (settings for the run; they persist in the
  test profile, so pass `--set=display/window_mode:windowed,display/resolution:auto` to put them back),
  `--size=keep` (leave the window alone, e.g. borderless). Engine flags go before `--path`.
- `cpu_bench.tscn` (headless): `Godot --headless --path <mirror> res://tools/perf/cpu_bench.tscn -- --profile=test-perf --reps=40 [--no-pack]`.
- `load_bench.tscn` (headless): `--mode=seq|threaded|subthreads`.
- `gltf_tex_bench.gd` (headless, `--script`): campaign models read at run time, as release builds do.
- `hq_import_policy.py`: `python -I tools/perf/hq_import_policy.py . [--roots=a,b] [--characters] [--apply]
  [--only=<set>,<set>] [--size-limit=2048]`. Dry run without `--apply`. Run it whenever a new model's extracted
  textures or a new texture set lands in the project (assets/hq, world, assets/characters with `--characters`,
  campaign/monsters when the monsters stream asks). Never touches images. Skips folders starting with `.` or `_`.
  At 07:30 every texture under assets/hq and world was already right (642 ok).
- `perf_probe` also takes `--drop=res://path/script.gd:var` (empties a static cache once the scene is built, to see
  what the cache costs) and reports `scene_makeup` (meshes, shadow casters, lights) on every run.
- `scene_census.gd` (headless, `--script`): `-- --cabin` or `-- --scene=res://...tscn [--frames=300]`: triangles per mesh and per
  file (MultiMesh instances counted), shadow casters, textures by size. Use it when the probe's primitives or VRAM
  jump between runs.
- `leak_census.tscn` (headless, `--verbose`): boots the app, then lists script objects held by `static var`s, every
  script object reachable from the tree (`LEAKMAP`, to match the engine's leaked ids) and threaded loads never
  collected (`OPEN_REQUEST`). `Godot --headless --verbose --path <copy> res://tools/perf/leak_census.tscn -- --frames=120`.

## Open items

### 1. Engine settings: done, nothing more to add to project.godot

- **Landed:** `[threading] worker_pool/low_priority_thread_ratio=0.5` (orchestrator, 06:30). Render thread stays
  Safe (Separate measured 5-10x worse).
- **Measured 07:09-07:26 and decided: no line.** Physics on its own thread: dice frame 6.2-6.4 ms either way (the
  step is 0.1-0.2 ms). Occlusion culling: overland GPU 5.41 on vs 5.26-5.33 off, crowd 5.58 vs 5.40. Both under the
  1 ms rule. Tables in threading.md and graphics_tiers.md.
- **Revisit only if:** a scene's physics step passes ~2 ms a frame (move `game/vfx/vfx_player.gd:561`,
  `direct_space_state` from `_process`, into `_physics_process` first), or a street-level view with tall buildings
  arrives (occlusion).

### 2. Overland, dice, clearing after-numbers: done (baseline.md)

- Overland GPU 13.1 -> 5.9-6.2 ms, frame p95 18.8 -> 6.6-6.8 ms, draws 1002 -> 552 (and a far richer map: 702 k
  instanced plants). Clearing draws 763 -> 394, VRAM 2559 -> 1712 MB, max frame 50.9 -> 31.2 ms, 0 frames over 33 ms.
  Dice board GPU p95 9.8 -> 6.4-6.5 ms, max frame 32 -> 7.3-12.1 ms.
- **Probe note:** pass `--png`, never `--shot`, for a screenshot: the overland and loading previews read
  `--shot <folder>` and run their own screenshot tour (a 1.5 s frame in the overland numbers before 07:27, and
  junk folders named after the next argument in the copy).
- **Measuring rule learned at 07:01-07:19:** one windowed probe at a time on the whole machine. A second probe, QA's
  pose check or a Blender render on the same GPU turns a 16 ms cabin frame into 69-141 ms. Log
  `nvidia-smi pmon -s u -d 1` beside each batch and throw away runs where another PID used the GPU.

### 3. True-native 3D on 4K screens with 150 % interface

- **Decided (orchestrator 06:20): true native.** The exact `CinematicView._layout()` lines went to ui_shell: the
  container is sized `shown.size * content_scale_factor` and scaled back by `1 / content_scale_factor`, so the
  SubViewport renders in physical pixels (landed by ui_shell; verified: the cabin renders 2715x1358 at 4K with
  FSR Quality, was 1810x905).
- **Cost measured (07:19-07:31, alone on the GPU):** the cabin menu went from GPU 7.5 ms to 13.5 ms (frame p95
  14.5 ms) at 4K Ultra. Effect split and the next steps are in PERF-016 (cabin): the two shadowed omnis 1.7 ms,
  SDFGI 1.1, volumetric fog 1.1. Still under 16.7 ms on the reference card. Slower cards: the Graphics menu's
  Resolution (1080p) brings it back to ~5 ms.

### 4. PERF-012: the shader baker (decided: after the pause)

- **What:** bake the shaders into the exported pack so a friend's first launch doesn't compile them.
- **Exact change:** `export_presets.cfg` line 42 `shader_baker/enabled=false` -> `shader_baker/enabled=true`, and
  `tools/release/build.ps1` line 189 without `--headless` (the baker needs the GPU driver):
  `$export = Invoke-Tool $Godot @("--path", $mirror, "--export-release", "Windows Desktop", (Join-Path $stage "Lantern.exe")) $exportLog`
- **How to test:** one export in the publish mirror: no shader-baker warning in the export log; the .pck grows by
  the baked shaders; a first launch of the build logs far fewer pipeline compiles (`perf_probe` reports
  `pipelines_by_kind_loading`). Risk: a longer export and an editor window during it.

### 5. PERF-013 follow-up (release / table)

- **Done (06:40):** `core/release/campaign_assets.gd` mipmaps every run-time image; worker reads via `request()` /
  `is_ready()` and `scene_from_glb_async()` / `scene_async_ready()` / `scene_async_take()`; tests in
  `tests/unit/test_perf_campaign_assets.gd` (6, green with test_release*, test_dm_pack*, test_vault_service).
- **Next exact step (not perf's files):** in `core/release/model_share.gd` `instantiate()`, replace the synchronous
  `open_scene(path, key)` with `CampaignAssets.scene_from_glb_async(sha, ModelSeal.open(bytes, key))`, return null
  (pawn + shimmer) until `scene_async_ready(sha)`, then `scene_async_take(sha)` into `_opened`. Decrypting can move
  into the worker too.
- **Must not break:** never `PackedScene.pack()` on a worker: packing reads meshes back from the RenderingServer,
  which waits for the main thread, so a main thread waiting on that worker deadlocks.

### 6. Building texture sets at 2K (asked by env_buildings; not applied yet: every copy would re-import them)

- **What:** the 27 Poly Haven sets in `BuildingMaterials.SETS` (`game/env/buildings/building_materials.gd`) are 25
  at 4K and 2 at 2K. Imported with `process/size_limit=2048` they cost ~11 MB a set instead of ~43 MB (BC1 colour,
  BC5 normal, BC1 arm, mipmaps): about **0.8 GB less** with all sets resident. env_buildings measured one village:
  texture memory 1577 MB (4K) vs 1151 MB (2K, Low).
- **Every tier, not only Low:** Godot imports a file once, so a per-tier size would need a second copy of every
  JPG (disk, and a downloaded file changed). At table and overland distances a 2K set still gives ~850 px per metre
  (tiles repeat every 1.4-2.6 m); only a close cut-away at High would look a little softer. Check it with the
  buildings demo's `--sheets angles` before and after, the way the fog change was checked.
- **Leave at 4K** the sets other places use up close: `rough_wood`, `dark_planks`, `bark_brown_02` (the cabin menu)
  and `cobblestone_floor_04` (env_ground).
- **Exact step (the tool has the options since 07:30):** from the project root,
  `python -I tools/perf/hq_import_policy.py . --roots=assets/hq --size-limit=2048 --only=brown_planks_03,castle_wall_slates,clay_plaster,grey_roof_tiles_02,medieval_blocks_02,medieval_wall_01,medieval_wood,monastery_stone_floor,mossy_sandstone,mossy_stone_wall,old_wood_floor,painted_plaster_wall,pine_bark,red_sandstone_wall,reed_roof_04,riet_01,rock_08,roof_slates_02,roof_tiles_14,rustic_stone_wall_02,rusty_metal_02,stone_wall,weathered_planks`
  Dry run (07:30): 68 files to change, estimate 971 -> 259 MB with every set resident. Add `--apply` after the
  session, render the buildings demo's angles sheet before and after, then re-measure a village with the probe.
  The same was tried for the cabin's props at 07:52, then undone: for the cabin, a resolution cut is the owner's
  call (item 10).

### 7. VRAM policy (what the import policy does, and the rules for new assets)

- Every surface texture: VRAM compressed with mipmaps (`hq_import_policy.py`): BC7 high quality for heroes' colour
  and metal/rough, BC5 normals, BC1 world colour, linear BC1 for data maps (`_arm`, `_mr`, `_rough`, ...).
- World textures are capped at 4K (`docs/data/asset_quality.json` v2); tiling building and ground sets do not
  need more than 2K (item 6). No height maps unless parallax uses them (the cabin kit loads none).
- Never write `.import` files for textures a GLB will extract before the images exist (61 MB scenes, see below).
- Campaign models read at run time (release builds, players' PCs) are uncompressed RGBA8 + mipmaps: export
  templates have no BC compressor, so they cost 4-8x the imported copy. Keep their textures at 2K or less.
- Small props seen only on a table (food, plates, bowls, chairs) look the same at 2K even in a 4K close-up (item 10),
  but the cabin keeps 4K unless the owner approves.
- Watch triangle counts as well as textures: the library oaks are 1.1-2.1 M triangles each (PERF-017).
- Budget: under 6 GB at High (5.5 GB peak on 8 GB cards). Heaviest measured scene: the cabin menu at 4K
  (4.4-4.7 GB), see item 3 and PERF-016.

### 7b. Overland texture memory: 2.8 GB, source not found yet

- **Measured:** the overland screen holds 3.7-3.9 GB (textures 2.8 GB; the budget file's per-scene cap is 2 GB, the
  5.5 GB peak still holds). `scene_census.gd -- --scene=res://ui/screens/overland/overland_preview.tscn --frames=300`
  finds only 12 textures (61 MB) on the materials of its 8602 visible meshes, and emptying `EnvLibrary._scenes`
  after the build frees nothing (`--drop`, 08:01).
- **So the 2.8 GB is elsewhere:** materials set through the RenderingServer directly (MultiMesh surfaces), terrain
  data images, or render targets. `RenderingServer.texture_debug_usage` is not exposed to GDScript in 4.7.
- **Next step (world stream, or perf after the session):** run the overland in a copy from the editor and read the
  Debugger's "Video RAM" tab (it lists every texture with its size and path), then import the biggest at 2K, or
  free them after the build.

### 8. Tickets waiting on other streams

PERF-005 walls (table), -009 fog redraw (table), -010 one shadow budget (table), -011 prewarm (table + loading),
-012 shader baker (release, after the pause), -013 step 2 model_share on the worker (release), -014 combat copy
(battle), -015 cabin merge (cabin), -016 steps 2-3 cabin omni shadows / SDFGI at 4K (cabin), -017 oak triangle
counts (env_nature). PERF-006 is met (overland). Re-measure each with the probe or cpu_bench when it lands.

### 9. PERF-018: the exit leak (landed by the orchestrator, 07:47)

- **Cause:** many `ResourceLoader.load_threaded_request(path, "", true)` at once (sub-threads on) leak one engine
  load token per sub-resource in Godot 4.7.2, even when every request is collected. It is not static vars:
  `leak_census.tscn` found none holding script objects.
- **Fix:** `use_sub_threads=false` in `ui/theme/cabin/cabin_scene.gd` and `game/table/model_stream.gd`. Measured in
  the perf copy: 0 leaked at `--quit-after 120` and `--quit-after 600` (133 and 67 before). The menu was built
  0.5-1 s sooner.
- **Rule for new code:** `use_sub_threads=false`, and collect every request with `load_threaded_get`, including
  failed ones and the ones the code gives up on. Each uncollected request also leaks one token.
- **Next check:** whether the exit crash (139) is gone with it.

### 10. Owner decision: PERF-016, 2K import limit on 8 small cabin prop sets

- **Proposal:** about 256 MB of textures and the worst loading frame 3.8 -> 2.8 s; visually identical at 1:1 (crop:
  [cabin_props_2k_before_after.jpg](../perf/cabin_props_2k_before_after.jpg), the table close-up at 4K, left before,
  right after). Owner to approve.
- **Sets:** Rockingchair_01, carved_wooden_plate, croissant, food_pears_asian_01, hamburger_buns,
  painted_wooden_chair_02, treasure_chest, wooden_bowl_01: 24 `.import` files (diff, nor_gl, arm).
- **State:** applied 07:52 and undone 07:53 (the owner asked for the highest quality in the cabin); the 4K imports
  ship. If approved: `python -I tools/perf/hq_import_policy.py . --roots=assets/hq --only=<the 8 sets> --size-limit=2048 --apply`.
- **Without a quality cut:** the loading-frame win can come from spreading the cabin build over more frames
  (the cabin's handoff, item 2).

## Must not break

- `docs/qa/perf/*` public files use generic labels only (no campaign names).
- Do not pre-declare `.import` files for textures a GLB will extract before the images exist: the importer then
  embeds them uncompressed (61 MB scenes).
