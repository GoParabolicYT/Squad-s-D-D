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
  Options: `--fx_sweep` (GPU cost of each effect), `--set=key:value,...` (settings for the run; they persist in the
  test profile, so pass `--set=display/window_mode:windowed,display/resolution:auto` to put them back),
  `--size=keep` (leave the window alone, e.g. borderless). Engine flags go before `--path`.
- `cpu_bench.tscn` (headless): `Godot --headless --path <mirror> res://tools/perf/cpu_bench.tscn -- --profile=test-perf --reps=40 [--no-pack]`.
- `load_bench.tscn` (headless): `--mode=seq|threaded|subthreads`.
- `gltf_tex_bench.gd` (headless, `--script`): campaign models read at run time, as release builds do.
- `hq_import_policy.py`: `python -I tools/perf/hq_import_policy.py . [--roots=a,b] [--characters] [--apply]`. Dry run
  without `--apply`. Run it whenever a new model's extracted textures or a new texture set lands in the project
  (assets/hq, world, assets/characters with `--characters`, campaign/monsters when the monsters stream asks).
  Never touches images. Skips folders starting with `.` or `_`.

## Open items

### 1. Physics-thread and occlusion-culling A/B (for the project.godot lines)

- **Landed:** `[threading] worker_pool/low_priority_thread_ratio=0.5` is in project.godot (orchestrator, 06:30).
  Render thread stays Safe (Separate measured 5-10x worse).
- **State:** runs started 06:53 (batch in the perf mirror; results go into threading.md).
- **Next step:** in the perf mirror write `override.cfg` with `[physics]\n3d/run_on_separate_thread=true`, run
  `--target=dice` twice with and twice without; then `[rendering]\nocclusion_culling/use_occlusion_culling=true` on
  `--target=overland` and `--target=table_crowd`. Delete `override.cfg` afterwards.
- **Decision rule:** propose a line only for >= 1 ms p50 gain and no new errors. Physics on its own thread also needs
  `game/vfx/vfx_player.gd:561` (`direct_space_state` from `_process`) moved into `_physics_process` first.

### 2. Overland, dice, clearing after-numbers

- **Next step:** `--target=overland --fx_sweep`, `--target=dice`, `--target=interior --map=<clearing id> --fx_sweep`;
  fill the after rows in baseline.md.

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

### 6. Tickets waiting on other streams

PERF-005 walls (table), -006 overland (world), -009 fog redraw (table), -010 one shadow budget (table), -011 prewarm
(table + loading), -012 shader baker (release), -013 runtime glTF on a worker (release), -014 combat copy (battle),
-015 cabin merge (cabin). Re-measure each with the probe or cpu_bench when it lands.

## Must not break

- `docs/qa/perf/*` public files use generic labels only (no campaign names).
- Do not pre-declare `.import` files for textures a GLB will extract before the images exist: the importer then
  embeds them uncompressed (61 MB scenes).
