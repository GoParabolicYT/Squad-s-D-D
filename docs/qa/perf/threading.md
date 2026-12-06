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
- **Measured (05:47-05:52, same build, same scenes, back to back, 20 other Godot processes running):**

  | Scene (`--moves=30`) | Safe: frame p50 / p95 / max | Separate: frame p50 / p95 / max | Frames over 33 ms (of 900) |
  |---|---|---|---|
  | sample dungeon crowd | 5.8 / 6.3 / 10.9 ms | **58.9 / 129.2 / 1144 ms** | 0 vs 878 |
  | tavern ground floor | 11.1 / 15.5 / 28.9 ms | **47.8 / 74.8 / 3300 ms** | 0 vs 891 |

  GPU time was the same (5.4-8.2 ms): with Separate the main thread waits on the render thread every frame. Some
  of that is code that reads back from the RenderingServer each frame (every such call waits for the render thread
  to catch up; the probe's own per-frame timing reads are among them), but stalls of 1-3 s are far beyond that.
  **Decision: keep Safe (`thread_model=1`, the default). No line for project.godot.** Revisit only after every
  per-frame RenderingServer read-back in game code is gone.

### 3. Physics on its own thread

- `physics/3d/run_on_separate_thread=false` (default). Physics costs 0.1-0.5 ms a frame on average (p95 <= 2.3 ms
  while dice roll), so a separate thread could save at most that. It would also break code that queries the
  physics space outside `_physics_process`: `game/vfx/vfx_player.gd:561` (`_ground_ray`, called from `_process`) uses `direct_space_state.intersect_ray`
  (direct space state is only safe in the physics step when physics runs on its own thread).
- **Measured (07:22-07:26, dice board, `override.cfg` in the perf copy, alternating runs):**

  | Run | Frame p50 / p95 (ms) | GPU p50 (ms) | Physics step p50 / p95 (ms) |
  |---|---|---|---|
  | main thread (default) | 6.18 / 6.81 | 5.82 | 0.10 / 0.12 |
  | separate thread | 6.39 / 6.71 | 6.05 | 0.20 / 0.30 |
  | main thread, again | 6.18 / 6.93 | 5.83 | 0.15 / 0.19 |
  | separate thread, again | 6.22 / 6.82 | 5.82 | (on its own thread) |

  No gain: the frame is the same within noise, because the physics step is 0.1-0.2 ms. (Earlier pairs at 07:07
  overlapped a second probe on the GPU and are not used.)
- **Decision: keep false. No line for project.godot.** Jolt in 4.7 already spreads its own solver jobs over the
  worker pool; it has no thread setting of its own (`physics/jolt_physics_3d/*` holds only simulation, limit and
  query settings).

### 4. Culling, shaders, pipelines

- `rendering/occlusion_culling/use_occlusion_culling` (off): measured on at 07:09-07:11. Overland GPU p50 5.41 ms
  on vs 5.26-5.33 off, render CPU 0.97 vs 1.21 ms; the crowd GPU 5.58 on vs 5.40 off, same draws (1139 vs 1140).
  Below the 1 ms rule and inside the noise: **no change** (graphics_tiers.md).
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

## Lines for project.godot (sent to the orchestrator; in project.godot since 06:30)

```ini
[threading]

worker_pool/low_priority_thread_ratio=0.5
```

The render thread stays "Safe" (measured above: "Separate" is 5-10x slower here); physics stays on the main thread
(measured: no gain; the step is 0.1-0.2 ms, and it would break `vfx_player.gd:561`); occlusion culling stays off
(measured: no gain); navigation has nothing to thread. **That is the complete set of lines: nothing else to add.**
