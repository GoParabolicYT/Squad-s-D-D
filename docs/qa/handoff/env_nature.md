# env_nature handoff

Stream: env_nature (helper of the orchestrator), 2026-12-06. Outdoor environments: the shared EnvLibrary,
nature kinds, the ground and the water.

## What exists
| File | What |
|---|---|
| `game/env/env_library.gd` | `EnvLibrary`: the shared catalog loader and builder every env stream plugs into (API below). |
| `game/env/data/nature.json` | 29 nature kinds (13 scene-builder kinds from props.json plus scatter sources). |
| `game/env/nature/foliage_*.gdshader(inc)` | Foliage shader: wind sway (root-to-tip, travelling gusts), alpha scissor + alpha to coverage, backlight, per-instance tint, token reveal dither. |
| `game/env/nature/cave_growth.gd` + `cave_*.tscn` | Procedural stalagmites, glowing crystals and glowing mushrooms (no library has them). |
| `game/env/ground/env_ground.gd`, `ground.gdshader` | `EnvGround`: an outdoor map's ground: up to 6 Poly Haven 4K layers by terrain kind, height + noise blending, anti-tiling, wet banks, carved river beds with caustics, the table grid, and ground cover scatters (tall grass, undergrowth, short grass, flowers, ferns, pebbles). |
| `game/env/water/env_water.gd`, `water*.gdshader(inc)`, `pool.tscn` | `EnvWater`: one water look (Gerstner waves on the wind, flow, depth absorption, refraction, shore and crest foam); Low tier has its own cheaper shader (no screen or depth reads). |
| `game/env/demo/env_demo.tscn` | Demo: contact sheets, the campaign maps, 1080p JPG shots and `ENV_PERF` lines (see its header for the command). |
| `tests/unit/test_env_library.gd`, `tests/unit/test_env_ground.gd` | Headless tests (no assets needed; in a copy without assets/hq they check that nothing claims to be available). |

## EnvLibrary API (static)
- `has(kind)`, `build(kind, params, seed) -> Node3D`, `scatter(kind, points, params) -> MultiMeshInstance3D`,
  `scatter_plan`, `scatter_count`, `set_wind(dir, strength, gust)`, `register_wind_material`, `set_reveal(points, r)`,
  `set_tier`, `warm(kinds)`, `add_kind`, `surface(name, color)`, `deps_ok(path)`, `kinds()`, `def()`,
  `available_variants()`, `reload()`.
- Variant keys: scene, node (one model of a set file), parts (several models grown together: scene, node, at, rot,
  scale), patch (scatter another kind over the footprint), scale, footprint_m, fit ("stretch" | "params"),
  y_offset, collision, collision_size, lod ({end, bias, shadows}), weight.
- A scene whose root has `env_build(params, seed)` builds itself before it is measured and grounded; with
  `"fit": "params"` (self-built buildings) it is left exactly as built: no refit, re-centre or re-ground.
- A variant counts as available only when its scene and every dependency of it exist (`deps_ok`), so a clean
  checkout (assets/hq is not in git) falls back to the table's primitives instead of loading empty scenes.
- Scatter meshes are merged per variant, centred on their own footprint and given generated LODs
  (`ImporterMesh.generate_lods`), so a chunk across the table draws a fraction of its triangles.
- Quality tiers scale density, visibility ranges, shadows and every LOD bias (Low 0.5, Medium 0.75, Ultra 1.3).

## Assets
Poly Haven CC0, 41 folders in `assets/hq/polyhaven/<id>/` with `asset.json` sidecars (`downloaded_by: env_nature`),
1.17 GB. Short file names (Windows path limit in the shared folder); leaf alpha merged into PNG base colours (also
for the cards Poly Haven marks opaque: bermuda grass, fir sapling twigs); the island trees' ground disc removed
from the glTF data; `.import` files written with the project policy (VRAM compressed, high_quality=false, BC5
normals, mipmaps). Unused so far: shrub_01, shrub_04 (laid out in rows in their files), shrub_sorrel_01.

## Renders and numbers (2026-12-06, 1920x1080, vsync off, RTX 4070 12 GB)
The GPU was shared with other streams' test and render runs all session, so frame times swing by 2-4x between
runs of the same scene (a Low run often measured slower than the High run before it). Triangle counts (prims,
including shadow passes) and VRAM are the reliable columns.

| Scene (light) | High ms | High prims | Low prims | VRAM |
|---|---|---|---|---|
| tallgrass_meadow clearing (night) | 7.4-14.3 | 2.0-2.1 M | - | 1.26 GB |
| tallgrass_meadow grass_run (day) | 6.7-10.6 | 0.9-1.2 M | 0.4-0.8 M | 1.20 GB |
| quiet_village lane (day) | 4.4-6.2 | 5.4-6.9 M | - | 1.55 GB |
| silverstream_road road (day) | 9.6-17.0 | 7.2-10.6 M | - | 1.64 GB |
| silverstream village (golden) | 5.5-6.5 | 4.6-8.7 M | 3.8-8.3 M | 1.65 GB |
| goblin_stronghold gate (day) | 12.1-29.7 | 20-42 M | - | 1.53 GB |
| goblin_trail trail (day) | 14.9-20.6 (Low 5.4-10.2) | 32-62 M | 21-40 M | 1.74 GB |
| water demo (river, pond) | 3.6-4.1 | 4.7-6.6 M | 3.4-4.5 M | 1.41 GB |

Fixes made from the renders: black bermuda cards and fir twigs (alpha), pale discs under the island trees,
sparse tall grass (now dense Poly Haven clumps, 7 per m2 in map areas: hides a gnome), scatter clumps spilling
past the map edge (set-file offsets), airy bushes (now ferns and shrubs grown together), heavy shore foam,
and the tree cost (LOD biases per model, the tier scale, coarser LODs for scattered saplings and nettles, LODs
for every scatter mesh: the tree close-up of the kinds sheet went from 124 ms to 16 ms, 33.5 M to 29.3 M prims;
with bias 0.2 it drew 16.7 M, but the island trees then lose their leaves a few metres out).

## Tickets sent (through the orchestrator)
T1 PropBuilder delegation (table now goes through EnvProps.build_for_table first, EnvLibrary as fallback),
T2 map ground hook (board_view.set_env_ground + _static_sig terrain), T3 GrassView steps aside where EnvGround
draws (the tall-grass task), T4 pools on water, T5 reveal, T6 tier, T7 phase1 wind, T8 world water and wind.

## Open
- Trees are the frame-time risk. Poly Haven's island trees are 1.1-2.1 M triangles and the fir saplings
  0.4-0.7 M; the forest maps (goblin trail, gate) reach 20-60 M prims with shadows. LOD bias keeps it in hand
  (island trees 0.4, firs 0.3; Low halves it), but the real fix is lighter tree models: decimate the leaf cards
  in Blender (lock rule) or pick lighter library trees, then raise the bias again. Below about 0.3 the island
  trees lose their leaves a few metres out.
- `ImporterMesh.generate_lods` at runtime is proven in the editor binary; check an exported build too (if the
  export template lacks meshoptimizer it prints an error and the scatter simply keeps full detail).
- Bushes are ferns grown round a shrub; a dense leafy bush model would be better (searsia_lucida and
  wild_rooibos_bush on Poly Haven were next, held by the disk rule).
- The kinds sheet's overview camera frames the strip at an angle; the map overview of big maps is hazy in the
  demo's own environment (the table uses its own).
- Bridges are rug props over the filled water gap; a real bridge kind (env_buildings or env_props) would read
  better at silverstream village.
