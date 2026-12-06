# Handoff: stream perf

Kept current while the stream works (format: docs/data/phases_11_15.json, "handoff_file_format"). Last update 07:00.
Measurements and method: [baseline.md](../perf/baseline.md). Tickets with status: [tickets.md](../perf/tickets.md).
Engine threads: [threading.md](../perf/threading.md). Tier checklist: [graphics_tiers.md](../perf/graphics_tiers.md).
Budgets: [docs/data/perf_budget.json](../../data/perf_budget.json).

## Where things stand

- Table actions: with a token move every 30 frames, the crowd, the sample table and the tavern now have **0 frames
  over 33 ms** on the DM's PC (the crowd had 19); move dispatch 2.2-7.6 ms. The DM's PC per command is in budget
  except combat commands with the DM's full pack loaded (PERF-014: 53 ms avg per turn).
- VRAM at High: every measured scene is 1.6-1.9 GB (table) and 3.3-3.6 GB (cabin menu at 4K): under 6 GB.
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
- `scene_census.gd` (headless, `--script`): `-- --cabin` or `-- --scene=res://...tscn`: triangles per mesh and per
  file (MultiMesh instances counted), shadow casters, textures by size. Use it when the probe's primitives or VRAM
  jump between runs.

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
  SubViewport renders in physical pixels. Cost measured with `--set=display/ui_scale_auto:false,display/ui_scale:1.0`
  (the same pixels as the fix) on the cabin menu: see baseline.md.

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

### 6. Building texture sets at 2K (asked by env_buildings; not applied: every copy would re-import them)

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
- **Exact step:** add `--size-limit=2048 --only=<comma list of the 22 other sets>` to `tools/perf/hq_import_policy.py`
  (writes `process/size_limit=2048` into those `.import` files), dry run, then `--apply`, after the session when a
  re-import in every copy is affordable. Then re-measure a village and the clearing with the probe.

### 7. VRAM policy (what the import policy does, and the rules for new assets)

- Every surface texture: VRAM compressed with mipmaps (`hq_import_policy.py`): BC7 high quality for heroes' colour
  and metal/rough, BC5 normals, BC1 world colour, linear BC1 for data maps (`_arm`, `_mr`, `_rough`, ...).
- World textures are capped at 4K (`docs/data/asset_quality.json` v2); tiling building and ground sets do not
  need more than 2K (item 6). No height maps unless parallax uses them (the cabin kit loads none).
- Never write `.import` files for textures a GLB will extract before the images exist (61 MB scenes, see below).
- Campaign models read at run time (release builds, players' PCs) are uncompressed RGBA8 + mipmaps: export
  templates have no BC compressor, so they cost 4-8x the imported copy. Keep their textures at 2K or less.
- Budget: under 6 GB at High (5.5 GB peak on 8 GB cards). Heaviest measured scene: the cabin menu at 4K, see
  item 3 and PERF-016.

### 8. Tickets waiting on other streams

PERF-005 walls (table), -006 overland (world), -009 fog redraw (table), -010 one shadow budget (table), -011 prewarm
(table + loading), -012 shader baker (release), -013 runtime glTF on a worker (release), -014 combat copy (battle),
-015 cabin merge (cabin). Re-measure each with the probe or cpu_bench when it lands.

## Must not break

- `docs/qa/perf/*` public files use generic labels only (no campaign names).
- Do not pre-declare `.import` files for textures a GLB will extract before the images exist: the importer then
  embeds them uncompressed (61 MB scenes).
