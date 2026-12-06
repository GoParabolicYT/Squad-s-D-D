# Handoff: stream perf

Kept current while the stream works (format: docs/data/phases_11_15.json, "handoff_file_format"). Last update 06:10.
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

- **State:** not run (QA's clean soak owned the GPU 06:00-06:40).
- **Next step:** in the perf mirror write `override.cfg` with `[physics]\n3d/run_on_separate_thread=true`, run
  `--target=dice` twice with and twice without; then `[rendering]\nocclusion_culling/use_occlusion_culling=true` on
  `--target=overland` and `--target=table_crowd`. Delete `override.cfg` afterwards.
- **Decision rule:** propose a line only for >= 1 ms p50 gain and no new errors. Physics on its own thread also needs
  `game/vfx/vfx_player.gd:561` (`direct_space_state` from `_process`) moved into `_physics_process` first.

### 2. Overland, dice, clearing after-numbers

- **Next step:** `--target=overland --fx_sweep`, `--target=dice`, `--target=interior --map=<clearing id> --fx_sweep`;
  fill the after rows in baseline.md.

### 3. True-native 3D on 4K screens with 150 % interface (decision for the owner)

- **State:** measured and sent to the orchestrator (06:02): CinematicView's SubViewport is sized in UI units, so on a
  4K/150 % screen the 3D band renders at 1/1.5 per axis. The exact lines for ui_shell are in that message; the cost is
  ~2.25x the 3D pixels on such screens. Measure it with `--set=display/ui_scale_auto:false,display/ui_scale:1.0` if the
  owner wants the fix.

### 4. Tickets waiting on other streams

PERF-005 walls (table), -006 overland (world), -009 fog redraw (table), -010 one shadow budget (table), -011 prewarm
(table + loading), -012 shader baker (release), -013 runtime glTF on a worker (release), -014 combat copy (battle),
-015 cabin merge (cabin). Re-measure each with the probe or cpu_bench when it lands.

## Must not break

- `docs/qa/perf/*` public files use generic labels only (no campaign names).
- Do not pre-declare `.import` files for textures a GLB will extract before the images exist: the importer then
  embeds them uncompressed (61 MB scenes).
