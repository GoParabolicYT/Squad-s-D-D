# Engine threading for 8-core / 16-thread PCs (stream perf)

The owner asked for 8-core PCs that can use up to 16 threads, and it must stay safe on 4-core / 8-thread PCs. These are
the engine settings that decide how Lantern's work spreads over threads, what Godot 4.7.2 already does with them,
what was measured, and the exact `project.godot` lines proposed to the orchestrator (the perf stream never edits
`project.godot` itself). Reference machine and method: [baseline.md](baseline.md).

## Where the time actually goes

Measured first, per the Field Manual (p.57: "benchmark Jolt, navigation and renderer thread settings separately"):

| Work | Where | Cost measured | Thread setting that matters |
|---|---|---|---|
| GDScript per command on the DM's PC (vision masks, projection, JSON) | main thread | 22-160 ms per command (tickets PERF-001/002) | none: the code must change (tickets) |
| GDScript per state change on a player's PC (TableView._sync, fog) | main thread | 22-48 ms per change (PERF-009) | none: tickets |
| Loading models, clips, textures | main thread today (`load()`) | 2.0-3.3 s for 5 heroes + 12 clips (CPU only), more with GPU upload | worker pool (once loads are threaded: PERF-004) |
| Render submission (culling, draw lists) | main thread (thread model "Safe") | p50 1.5-4.9 ms, p95 up to 7.2 ms (tavern) | `rendering/driver/threads/thread_model` |
| Physics (Jolt) | main thread | avg 0.1-0.5 ms, p95 0.2-2.3 ms (dice included) | `physics/3d/run_on_separate_thread` |
| Navigation | none: Lantern has no NavigationServer use (grid A* in GDScript) | 0 | `navigation/*` |

## Settings

### 1. Worker pool (ResourceLoader threaded loads, world cells, Jolt's jobs)

- `threading/worker_pool/max_threads=-1` (default) = one worker per logical processor: 16 here, 8 on a 4C/8T PC. Keep.
- `threading/worker_pool/low_priority_thread_ratio` (default 0.3). Threaded resource loads and the world's cell
  builder (`world/scripts/world_content.gd`, `add_task(..., false)`) run as LOW-priority tasks, so on an 8-thread PC
  only 2 workers load. Measured with `tools/perf/load_bench.tscn` (5 hero models + 12 animation clips, headless, 3
  runs each, median; `max_threads=8` simulates a 4C/8T PC):

  | Pool | `load_threaded_request` (no sub-threads) | with sub-threads | worst main-thread frame |
  |---|---|---|---|
  | 16 threads, ratio 0.3 (now) | 1254 ms | **585 ms** | 25-109 ms |
  | 16 threads, ratio 0.5 | 1605 ms | 680 ms (553-1093) | 37-158 ms |
  | 8 threads, ratio 0.3 (now) | 1334 ms | 1388 ms | 25-134 ms |
  | 8 threads, ratio 0.5 | 1184 ms | **648 ms** | 25-197 ms |
  | today's synchronous `load()` | - | 2000-3324 ms, all of it one frozen frame | 2000-3324 ms |

  **Proposed:** `threading/worker_pool/low_priority_thread_ratio=0.5`. On 4C/8T PCs it halves threaded load time (1388 ->
  648 ms) because 4 workers load instead of 2; on 16 threads it is neutral within run-to-run noise (8 low-priority
  workers out of 16 still leave the high-priority half free for Jolt and the renderer). Risk: low (only scheduling).
- Code side (ticket PERF-004): use `ResourceLoader.load_threaded_request(path, "", true)` (sub-threads on): 2x faster
  than without, and the main thread never freezes for more than ~0.1-0.2 s.

### 2. Rendering thread model

- `rendering/driver/threads/thread_model`: 1 = Safe (default: the render server runs on the main thread, called
  safely from others), 2 = Separate (its own thread: the main thread hands over the frame and goes on with scripts).
- With "Safe" the main thread pays scripts + render submission in series. Lantern's main thread is mostly scripts and
  short render submissions (render CPU p50 1.5-4.9 ms), so "Separate" would overlap at most those few ms per frame.
- Measured with `--render-thread separate` (see the A/B table in [baseline.md](baseline.md), section "Thread model"),
  which is the only fair test because the same binary and scene run with only that changed.
- **Decision rule:** propose `thread_model=2` only if it gains >= 1 ms p50 and causes no errors in the table, the
  interiors, the dice and the menu, and the full test suite passes with it; otherwise keep Safe (stability first).

### 3. Physics on its own thread

- `physics/3d/run_on_separate_thread=false` (default). Physics costs 0.1-0.5 ms a frame on average (p95 <= 2.3 ms
  while dice roll), so a separate thread could save at most that. It would also break code that queries the
  physics space outside `_physics_process`: `game/vfx/vfx_player.gd:500` uses `direct_space_state.intersect_ray`
  (direct space state is only safe in the physics step when physics runs on its own thread).
- **Proposed: keep false.** Jolt in 4.7 already spreads its own solver jobs over the worker pool; it has no thread
  setting of its own (`physics/jolt_physics_3d/*` holds only simulation, limit and query settings).

### 4. Culling, shaders, pipelines

- `rendering/limits/spatial_indexer/threaded_cull_minimum_instances` (default 1000): culling goes multi-threaded
  above this many instances. Lantern's scenes have 500-1300 instances; the merges in PERF-005 lower that further, so
  no change is proposed.
- `rendering/shader_compiler/shader_cache/enabled=true` and `rendering/rendering_device/pipeline_cache/enable=true`
  are the defaults: keep. Ubershaders are built into 4.7 (no setting); the first draw of a table map still logs
  ~50 draw-time pipeline compilations (`PIPELINE_COMPILATIONS_DRAW`), see the prewarm ticket PERF-011.
- Export: `shader_baker/enabled=false` in `export_presets.cfg`. Enabling it bakes the shaders into the pack so a
  friend's first launch doesn't compile them (ticket PERF-012, release stream; needs a test export: the baker must
  run with the Vulkan driver available).

### 5. Navigation

Lantern uses no NavigationServer (its paths are a GDScript grid A*, `core/interiors` NavGrid), so the
`navigation/*` thread settings change nothing. No change.

## Lines for project.godot (sent to the orchestrator)

```ini
[threading]

worker_pool/low_priority_thread_ratio=0.5
```

(and `[rendering] driver/threads/thread_model=2` only if the A/B in baseline.md passes the decision rule above.)
