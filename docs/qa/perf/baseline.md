# Performance baseline and after-numbers (stream perf, 2026-12-06)

What Lantern costs on the reference PC in the scenes the first three session days use, measured the way the
Godot Graphics Field Manual asks (pp.55-61: percentiles, not averages; CPU and GPU apart; loading and first-use
hitches counted separately), before and after the night's changes. Budgets: [docs/data/perf_budget.json](../../data/perf_budget.json).
Tickets: [tickets.md](tickets.md). Engine threads: [threading.md](threading.md). Tiers: [graphics_tiers.md](graphics_tiers.md).

## Method

- **Machine:** AMD Ryzen 7 9700X (8 cores / 16 threads), NVIDIA GeForce RTX 4070 12 GB, Windows 11, Godot 4.7.2
  stable (Forward+, Jolt), the 4K monitor at 125 % scaling.
- **Settings:** the owner's defaults (docs/data/project.json `graphics_defaults`): FSR 2.2 Quality (render scale
  0.667), post and base quality High, tier "ultra"; window 2560x1440; vsync off and uncapped while measuring (the
  cost, not the cap; the game ships capped at 60).
- **Tools** (all in `tools/perf/`, run only in a private mirror):
  - `perf_probe.tscn`: load (resource, instance, build until the scene says it is built), the worst frame while
    loading and settling, pipeline compiles by kind, then 900 measured frames: frame time, main thread, physics,
    render CPU (frame setup + every viewport's measured CPU), GPU (every viewport's measured GPU), draw calls,
    primitives, VRAM, scene make-up (meshes, shadow casters, lights, MultiMeshes), `TableView._sync` cost in the
    DM's and a player's view, and with `--moves=30` a DM token move every 30 frames (QA's soak rhythm) with the
    dispatch cost and the frames after it. `--fx_sweep` adds the GPU cost of each effect (graphics_tiers.md).
  - `cpu_bench.tscn` (headless): the DM's PC per command with six seated players: dispatch, fan-out (projection,
    encoding, resyncs), bytes per command, combat turns, snapshots.
  - `load_bench.tscn` (headless): synchronous `load()` vs `ResourceLoader.load_threaded_request` (with and without
    sub-threads) of the heroes, monsters and animation clips; worker pool sizes.
  - `gltf_tex_bench.gd` (headless): campaign models read at run time (GLTFDocument), as release builds do.
- **Noise:** the night's other streams kept 7-37 Godot processes running (imports, tests, other probes). Each run
  records the count; GPU and frame numbers are +-15 % between identical runs, so only differences well outside
  that are reported as gains. CPU benches are repeated and medians used.

## Scenes (GPU-side and loading)

Before = 03:26-03:32 (the start of the night). After = 05:40-05:52, the same probe and settings, after the import
policy, ModelStream (threaded loading), the vision cache, prop merging and the combat projection landed. "Moves"
runs move a hero every 30 frames during the 900 measured frames (QA's soak rhythm).

| Scene | When | Build (ms) | Worst loading frame (ms) | Frame p50 / p95 / p99 / max (ms) | GPU p50 / p95 (ms) | Render CPU p50 / p95 (ms) | Draws | VRAM MB (textures) | Frames > 33 ms (of 900) |
|---|---|---|---|---|---|---|---|---|---|
| Crowd: sample dungeon, 6 heroes + 20 monsters | before | 9088 | 8963 | 11.5 / 12.8 / 22.9 / 90.7 | 9.6 / 10.8 | 2.2 / 2.5 | 1149 | 2814 (2550) | 7 (19 with moves) |
| | after, with moves | 2820-2924 | 2708-2779 | 5.8 / 6.3 / 9.4 / 10.9 | 5.4 / 5.7 | 2.0 / 2.2 | 1140 | 1815-1871 (1348) | **0** |
| Sample table (5 heroes, 2 monsters) | before | 10070 | 9938 | 11.1 / 12.7 / 15.9 / 30.4 | 8.9 / 9.9 | 1.5 / 3.5 | 675 | 2443 (2209) | 0 |
| | after, with moves | 2413 | 2266 | 5.7 / 12.7 / 13.1 / 13.7 | 4.7 / 10.3 | 1.5 / 3.5 | 654 | 1649 (1283) | **0** |
| Tavern ground floor (interior, 6 heroes) | before | 7473 | 7365 | 8.2 / 10.7 / 12.4 / 18.6 | 7.2 / 7.9 | 4.9 / 7.2 | 5120 | 2547 (2299) | 0 |
| | after, with moves | 2494-2499 | 2358 | 7.9-11.1 / 10.5-15.5 / 15.7-25.2 / 20.9-28.9 | 7.4 / 7.9-8.1 | 4.1-6.3 / 6.2-9.0 | 3743 | 1914 (1403) | **0** |
| Clearing (interior, tall grass) | before | 8713 | 8611 | 5.5 / 7.5 / 21.9 / 50.9 | 5.0 / 5.5 | 1.4 / 3.4 | 763 | 2559 (2323) | 2 |
| Overland (practice map) | before | 5742 | 2865 | 17.5 / 18.8 / 19.0 / 20.5 | 13.1 / 14.8 | 1.7 / 2.1 | 1002 | 828 (636) | 0 |
| Dice board | before | 7210 | 2975 | 5.8 / 11.3 / 12.7 / 32.0 | 5.2 / 9.8 | 0.7 / 0.9 | 273 | 1589 (1412) | 0 |
| Cabin main menu, 4K borderless, native + FSR Quality | after | boot 23.6 s | 3558 | 8.1 / 9.7 / 11.1 / 169.7 | 7.5 / 7.8 | 4.2 / 6.1 | 2892 | 3300 (2639) | 4 |
| Cabin main menu, 4K borderless, Resolution 1080p | after | | 2451 | 6.7 / 9.7 / 10.8 / 12.5 | 5.2 / 5.5 | 3.9 / 6.5 | 2892 | 3558 (2446) | 0 |

Notes. The tavern's two after-runs differ by ~3 ms p50 (20 vs 21 other Godot processes; the second ran while an
import was busy): GPU and draws are the same. The "before" menu run is not comparable (the menu had parse errors
from another stream's edit then). Pipelines compiled while loading: 177-231 before, 226-258 after (more content);
of these 56-59 compile at draw time on a table map (PERF-011) and 110 on the menu.

## The DM's PC per command (cpu_bench, six players)

Release-like (store strict guard off), 6 seated players, 40 repetitions each; "pack" = the DM's interiors pack loaded
(37 maps, 2.5-2.7 MB state). Before = 02:30-03:10, after = 05:55-05:58.

| Command | Sample map before | Sample map after | With pack before | With pack after |
|---|---|---|---|---|
| `table.token.move` dispatch avg / p95 | 22.4 / 27.3 ms | **2.2 / 3.0 ms** | 39.1 / 64.0 ms | **2.3 / 3.9 ms** |
| `table.door.toggle` dispatch avg / p95 | 33.5 / 88.9 ms | 10.5 / 23.2 ms | 23.7 / 34.6 ms | 12.3 / 43.6 ms |
| chat line dispatch avg | 2.7 ms | 3.1 ms | 15.3 ms | 1.2 ms |
| combat turn: fan-out avg / p95 | 160 / 250 ms | **1.5 / 1.7 ms** | (1.2-2.4 s est.) | **4.2 / 5.9 ms** |
| combat turn: bytes to all players | 644 KB, 6 resyncs | **10 KB, 0 resyncs** | ~6 MB | **10 KB, 0 resyncs** |
| combat turn: dispatch avg / p95 | 4.7 / 12.0 ms | 3.1 / 11.7 ms | - | **52.7 / 119.6 ms** (PERF-014) |
| combat start (26 combatants): fan-out, bytes | 248 ms, 742 KB | 141 ms, 724 KB | - | 1119 ms, 5.6 MB |
| vision `explored_growth` avg (5 players) | 32.2 ms | **0.44 ms** | - | 0.46 ms |
| bytes per table command, all 6 players | 2.0-2.8 KB | 2.0-2.8 KB | 2.0-2.8 KB | 2.0-2.8 KB |

In debug binaries (editor/console exe) the store's strict guard added 90-100 ms per command with the pack (PERF-003);
it is now opt-in for tests, so the probe's runs show `store_strict: false`.

## Loading (load_bench, 17 files: 5 hero models, the clip set)

| Mode | Total | Worst main-thread frame |
|---|---|---|
| `load()` one after another (what TokenView did) | 2000-3324 ms | 2000-3324 ms (one frozen frame) |
| `load_threaded_request` | 1790 ms | 228 ms |
| `load_threaded_request` with sub-threads | 1465-1532 ms | 149-262 ms |

The table helper's `ModelStream` (game/table/model_stream.gd) now loads models and clips with sub-threads
(PERF-004). Worker pool sizing (4C/8T vs 8C/16T) is in threading.md.

## VRAM: texture import policy

`tools/perf/hq_import_policy.py` sets every surface texture's import by role (VRAM compressed, mipmaps; BC7 high
quality for the heroes' colour and metal/rough, BC5 for normal maps, BC1 for world colour, linear BC1 for data maps).

| Set | Files changed | GPU memory, all resident (estimate) |
|---|---|---|
| Heroes (assets/characters) | 21 | 1664 -> 1472 MB after the last hero's three (the first 18 earlier: 4K Lossless 85 MB -> BC7/BC5 21 MB each) |
| Interior materials (assets/hq/polyhaven, 10 sets, 4K) | 40 written | 3413 -> 534 MB (they had no import file: every mirror imported them Lossless) |
| Asset-store models and props (assets/hq/polyhaven, new at 05:30) | 157 written | assets/hq + world all resident: 8411 -> 5188 MB (Lossless would be ~28.7 GB for the 600 Poly Haven files) |
| Campaign monsters | 63 | 1248 -> 208 MB |

Measured in scenes (whole process VRAM, after vs before): crowd 2814 -> 1815-1871 MB, sample table 2443 -> 1649 MB, tavern 2547 -> 1914 MB; textures alone 2550 -> 1348 MB in the crowd. The heaviest scene measured is the cabin menu at 3.3-3.6 GB, well under the 6 GB target at High (and 5.5 GB peak budget on 8 GB cards).

## Spike source: the 33-41 ms frames QA's soak saw

QA's soak (TableScreen, High, 2560x1440) showed 20-50 frames a minute at 33-41 ms with no known cause. The probe's
`--moves=30` reproduces it: the frames right after a DM token move were p95 33.9 ms while the quiet frames were
p95 6.0 ms. The cost was the move's own dispatch on the main thread (22-40 ms: every player's vision mask
recomputed, PERF-002) plus, in debug binaries, the store's strict guard (PERF-003); on players' PCs the fog redraw
adds 22-48 ms per state change (PERF-009). **After:** dispatch 2.2-2.3 ms on the DM's PC (cpu_bench) and 2.3-7.6 ms in-scene; with a move
every 30 frames, the crowd, the sample table and the tavern have **0 frames over 33 ms** (the crowd had 19). On a
player's PC the fog redraw is still 23 ms (crowd) to 45 ms (tavern) per state change (PERF-009, with the table helper).
