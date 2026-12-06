# Handoff: stream perf

Kept current while the stream works (format: docs/data/phases_11_15.json, "handoff_file_format"). Measurements,
method and tickets: [docs/qa/perf/baseline.md](../perf/baseline.md), [tickets.md](../perf/tickets.md),
[threading.md](../perf/threading.md); budgets: [docs/data/perf_budget.json](../../data/perf_budget.json).

## Tools (all in tools/perf/, run only in a mirror)

- `perf_probe.tscn` (windowed): one scene measured like the Field Manual asks (p50/p95/p99/max, frames over
  33/50/100 ms, CPU/GPU split, draws, VRAM, loading, pipeline compiles, scene make-up, TableView sync cost, token
  moves). `bash tools/dev/mirror_test.sh perf --with=assets,world,showcase,campaign --scene=res://tools/perf/perf_probe.tscn -- --profile=test-perf --target=table_crowd --moves=30`
  Targets: table, table_crowd, interior (`--map=<interior map id>`), overland, dice, menu, scene (`--scene_path=`).
- `cpu_bench.tscn` (headless): the DM's PC per command with six players (dispatch, fan-out, bytes, resyncs, combat turn).
- `load_bench.tscn` (headless): synchronous vs threaded loading of the heroes, monsters and clips.
- `gltf_tex_bench.gd` (headless, `--script`): what a campaign model costs when read at run time (release builds).
- `hq_import_policy.py`: sets every texture's import to VRAM compression by role (`--apply`; `--characters` for
  heroes; `--roots=a,b`). Never touches images. Run it after any new model's extracted textures land in the project.

## Open items

### 1. After-numbers for every day 1-3 scene

- **State:** baseline done (03:26-03:32); a first after-run of the crowd and the tavern (03:53) showed VRAM -760 MB
  and build frames halved. The table helper has since landed ModelStream (threaded loading, PERF-004), prop merging
  (part of PERF-005) and the vision cache (PERF-002); the full after-run is in progress.
- **Next step:** sync the perf mirror (above), run the probe for table (`--moves=30`), table_crowd (`--moves=30`),
  the tavern ground floor and the clearing (interior ids from `campaign/interiors`), overland, dice, menu; fill the
  after column in baseline.md.
- **Test:** compare with docs/data/perf_budget.json.

### 2. Threading lines for project.godot

- **State:** measured (threading.md); `threading/worker_pool/low_priority_thread_ratio=0.5` proposed. Thread model A/B
  (`--render-thread separate`) and physics-thread A/B (override.cfg in the mirror) still to run.
- **Must not break:** `game/vfx/vfx_player.gd:561` reads `direct_space_state` from `_process`; it errors if physics
  runs on its own thread unless that query moves to `_physics_process`.

### 3. Graphics manual checklist per tier

- **State:** not started; goes in docs/qa/perf/graphics_tiers.md (each technique, the tier that uses it, measured cost).
