# Graphics manual checklist per tier (stream perf, phase 12 and 15)

Each technique the Godot Graphics Field Manual recommends for a scene like Lantern's, what each tier does with
it, what it costs on the reference machine (RTX 4070, 2560x1440, FSR 2.2 Quality: see [baseline.md](baseline.md)),
and the decision. Costs come from `perf_probe --fx_sweep`: in one run, after the normal measurement, each effect
is turned off in every Environment of the scene, the GPU time is sampled for 150 frames, and the effect is turned
back on (same scene, same camera, same background load). A negative cost is noise (the machine ran 20-37 other
Godot processes during these runs: differences under ~0.3 ms are not meaningful).

## Where the tiers live

| Layer | File | Tiers |
|---|---|---|
| Player settings -> renderer numbers | `core/settings/graphics_profile.gd` (`BASE` x `POST`) | base quality high/medium/low x post high/low/off; `tier()` maps them to ultra/high/medium/low |
| The "Lower graphics" ladder | `core/settings/data/graphics_tiers.json` | high (quality high, post high, FSR Quality), medium (medium, low, FSR Balanced), low (low, low, FSR Performance) |
| The table's own effect switches | `game/table/data/quality_tiers.json` via `TableQuality` | low/medium/high/ultra (ssao, ssil, ssr, volumetric fog, light shadows, particles, fog mask) |
| The owner's defaults | `docs/data/project.json` graphics_defaults | native resolution, FSR 2.2 Quality, everything else on at max: tier **ultra** |

The default every friend starts on is the top of both ladders; the one-time "Lower graphics" offer appears only
under 30 fps.

## Checklist

Costs: GPU p50 with the effect on minus off, on the sample dungeon crowd (6 heroes, 20 monsters, 5 shadowed
torches) and the tavern ground floor (12 shadowed omnis), at the default (ultra, FSR Quality, 1707x960 internal).

| Technique (manual ID) | Low | Medium | High | Ultra (default) | Cost: crowd / tavern | Decision |
|---|---|---|---|---|---|---|
| Temporal upscaling, FSR 2.2 (A007) | Performance (0.5) | Balanced (0.59) | Quality (0.667) | Quality (0.667) | the largest lever: Resolution 1080p on the 4K menu cut GPU 7.5 -> 5.2 ms | Keep. FSR is the anti-aliasing too; Resolution reaches every SubViewport (verified 06:00). The cabin now renders true native (2715x1358 internal at 4K, was 1810x905): see the menu row in baseline.md. |
| MSAA (A006) / TAA (A005) | only with FSR off: MSAA 8x/4x | same | same | same | - | Keep: one AA method at a time. |
| SSAO (O18) | off (table) / post-low quality 1 | quality 1 | quality 2 | quality 3 | <= 0.1 / 0.1 ms (noise level) | Keep on Medium+: cheap at FSR's internal size. |
| SSIL (A016) | off | off | on | on | <= 0.2 / 0.2 ms | Keep High+. |
| SSR (O22) | off | off | off | on | <= 0.2 / 0.2 ms | Keep Ultra only (few reflective surfaces on the table). |
| SDFGI / VoxelGI (A017) | off on the table | off | off | off | - | Correct: table maps are built at run time; SSIL carries bounce light. |
| Volumetric fog (O23) | off (table) / post-low thinner, 96x64 grid | 128x96, table off | on, 192x128 | on | 0.5-1.3 / 1.0 ms | Keep High+; the single most expensive post effect, still small. |
| Glow / bloom (O03) | on, scale 0.5 | on | on | on | <= 0.4 / 0.4 ms | Keep everywhere. |
| Directional shadow (O16, O17) | atlas 2048, distance 0.49, filter 2 | 4096, 0.7, 3 | 8192, 1.0, 4 | 8192 | 1.1-1.9 / 0.9 ms, ~180-380 draws | Keep; tiny props no longer cast (PERF-005 step 4 landed in PropBuilder). |
| Omni/spot shadows (O17) | table budget 0 | 2 | 4 | 8 (+ prop flames + carried torches outside the budget) | 0.6-1.3 / **2.9 ms**, **582 / 2824 draws** | **Fix PERF-010**: one budget per map for all light sources; the tavern's 12 shadowed omnis are 75 % of its draws. |
| Mesh LOD (auto) | lod_threshold 2.04 | 1.43 | 1.0 | 1.0 | - | Keep (imported meshes get LODs automatically). |
| Visibility ranges / HLOD | world cells, buildings (env_buildings), env_library LOD begin/end | same | same | same | overland not re-measured yet | Keep; table maps are small enough not to need them. |
| Occlusion culling | project setting off | off | off | off | measured on: overland GPU 5.41 vs 5.26-5.33 ms off, crowd 5.58 vs 5.40, same draws | **Keep off.** No gain on Lantern's open, low maps (the camera looks down; little hides anything). |
| Texture compression + mipmaps | all tiers | all | all | all | VRAM 2814 -> 1815 MB (crowd) | Done: `tools/perf/hq_import_policy.py` for every surface texture (BC1/BC5/BC7, mipmaps). |
| Texture filtering | anisotropy 2x, mip bias +1.0 | 3, +0.5 | 4, 0 | 4, 0 | - | Keep. |
| Particles | amount x0.49 (base), table x0.25 | x0.7, x0.5 | x1.0, x0.75 | x1.0 | not isolated | Keep. |
| MultiMesh for repeats | grass, clumps, 131 instances in the menu | same | same | same | grass: 9 instances total on the table | Keep; identical props per map still separate (PERF-005 step 3). |
| Draw-call merging | PropBuilder merges each prop's static parts per material | same | same | same | tavern 5120 -> 3743 draws | Walls still one mesh per part (PERF-005 step 2); cabin menu 2892 draws, 777 distinct meshes (PERF-015). |
| Shader / pipeline warm-up (manual pp.74, 105) | ubershaders built in; VfxPlayer.warm_up | same | same | same | 56-59 draw-time compiles on a table map, 110 on the menu | PERF-011 (prewarm behind the loading screen), PERF-012 (shader baker in the export). |
| Fog-of-war mask | 8 px per cell | 12 | 16 | 24 | the fog redraw is CPU, not GPU: 23-45 ms per change on a player's PC | PERF-009. |
| Render thread | Safe | Safe | Safe | Safe | Separate measured 5-10x worse | Keep Safe (threading.md). |

## Not used, on purpose

- **TAA (A005)**: FSR 2.2 is its own temporal anti-aliasing; GraphicsService turns TAA off whenever FSR is on, and
  uses MSAA 8x/4x when the upscaler is off. Correct per the manual (one temporal method at a time).
- **LightmapGI / VoxelGI (A017, O20)**: every table map is built at run time from data (walls, props, lights move
  and break), so nothing can be baked ahead; SDFGI is off on the table at every tier (`quality_tiers.json`) and
  SSIL carries the bounce light. Correct for dynamic maps.
- **Occlusion culling**: see the row above; `rendering/occlusion_culling/use_occlusion_culling` stays off in
  project.godot (measured 07:09-07:11: no gain), so the buildings' `OccluderInstance3D` nodes
  (`game/env/buildings/building_node.gd:163`) do nothing. They cost nothing either; leave them for a later
  street-level view.

## Other scenes' effect costs (fx_sweep, after)

GPU p50 with everything on, then with one effect off (lower = what the effect costs).

| Scene (internal size) | All on | SSAO | SSIL | SSR | SDFGI | Volumetric fog | Glow | Fog | Shadows |
|---|---|---|---|---|---|---|---|---|---|
| Clearing (1707x960) | 4.89 | 4.80 | 4.62 | 4.75 | off | **4.02** | 4.54 | 4.87 | sun **3.78** |
| Overland (1810x905) | 6.22 | 6.13 | 6.00 | off | off | 6.22 | 5.90 | 6.15 | sun **4.23** |
| Cabin menu, 4K true native (2715x1358, 2 environments, 07:31 code) | 13.55 | 13.34 | 12.90 | off | **12.45** | **12.47** | 12.78 | 13.64 | omni **11.84**, spot 13.87, sun 13.47 |

The cabin menu at Ultra and true native 4K: the two shadowed omni lights cost 1.7 ms, SDFGI 1.1, volumetric fog
1.1, glow 0.8, SSIL 0.65 (all on again at the end: 13.67, so the sweep is clean). These are the cabin's own
Environment choices in `ui/theme/cabin/cabin_scene.gd` (SDFGI on Ultra only, volumetric fog and SSIL on High+):
see PERF-016.
