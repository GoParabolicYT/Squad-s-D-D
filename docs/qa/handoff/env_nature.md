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
| `game/env/ground/env_ground.gd`, `ground.gdshader` | `EnvGround`: an outdoor map's ground: up to 6 Poly Haven 4K layers by terrain kind, height + noise blending, anti-tiling, wet banks, carved river beds with caustics, the table grid, and ground cover scatters. |
| `game/env/water/env_water.gd`, `water*.gdshader(inc)`, `pool.tscn` | `EnvWater`: one water look (Gerstner waves on the wind, flow, depth absorption, refraction, foam); Low tier has its own cheaper shader. |
| `game/env/demo/env_demo.tscn` | Demo, contact sheets and perf lines (see its header for the command). |
| `tests/unit/test_env_library.gd`, `tests/unit/test_env_ground.gd` | Headless tests (no assets needed). |

## EnvLibrary API (static)
- `has(kind)`, `build(kind, params, seed) -> Node3D`, `scatter(kind, points, params) -> MultiMeshInstance3D`,
  `scatter_plan`, `scatter_count`, `set_wind(dir, strength, gust)`, `register_wind_material`, `set_reveal(points, r)`,
  `set_tier`, `warm(kinds)`, `add_kind`, `surface(name, color)`, `kinds()`, `def()`, `available_variants()`, `reload()`.
- Variant keys: scene, node (one model of a set file), parts (several models grown together: scene, node, at, rot,
  scale), patch (scatter another kind over the footprint), scale, footprint_m, fit ("stretch" | "params"),
  y_offset, collision, collision_size, lod, weight.
- A scene whose root has `env_build(params, seed)` builds itself before it is measured and grounded; with
  `"fit": "params"` (self-built buildings) it is left exactly as built: no refit, re-centre or re-ground.

## Assets
Poly Haven CC0, in `assets/hq/polyhaven/<id>/` with `asset.json` sidecars (`downloaded_by: env_nature`); short file
names (Windows path limit in the shared folder); leaf alpha merged into PNG base colours (also for the cards Poly
Haven marks opaque: bermuda grass, fir sapling twigs); the island trees' ground disc removed from the glTF data;
`.import` files written with the project policy (VRAM compressed, high_quality=false, BC5 normals, mipmaps).

## Tickets sent (through the orchestrator)
T1 PropBuilder delegation, T2 map ground hook (board_view.set_env_ground + _static_sig terrain), T3 GrassView steps
aside where EnvGround draws (the tall-grass task), T4 pools on water, T5 reveal, T6 tier, T7 phase1 wind,
T8 world water and wind (optional).

## Open
(filled at the end of the session)
