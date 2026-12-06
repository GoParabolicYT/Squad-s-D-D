# world/data

The overland world's definitions and tunables. Code reads these at load; change the numbers here, not in
scripts. All distances are metres (x east, z south), map positions are reference-map pixels (1536 x 1024).

| file | what it holds | read by |
| --- | --- | --- |
| `streaming.json` | height scale; the detail-noise octaves (shared by the CPU height query and the terrain shader, so props sit exactly on the ground); terrain LOD (leaf size, split factor, skirts); floating-origin distance; content cells (size, sub-cells, active and keep radii, main-thread budget, builds in flight); vegetation density, groves, LOD ranges per kind; grass radius; ocean mesh; story-route line fade; label fade heights; camera limits | `WorldData`, `WorldTerrain`, `WorldStreamer`, `WorldContent`, `WorldCellBuilder`, `WorldGrass`, `WorldLabels`, the demo |
| `region_styles.json` | per region: ground accents (lava, crystal, autumn, wet, ash, farm, frost, sand), grass and flower colours, tree species mix and colours, bushes, rocks, building palette and roof shape | `tools/world/build_world.py detail` (bakes accents and tint into `world/terrain/*.bin`), `WorldCellBuilder`, `WorldSites`, `WorldPropKit` |
| `sites.json` | every settlement and landmark built in 3D: position, layout, region style, footprint, terrain flattening, parameters, optional prop-kit `props`; the Drakonian wall as a line; the demo's 1-9 jumps | `build_world.py terrain` (flattening), `WorldData`, `WorldSites`, the demo |
| `prop_kit.schema.json` | JSON schema of the prop kit (`campaign/iknoxia_props.json` and the `props` arrays above); see `world/PROP_KIT.md` | editors and validators |
| `demo_shots.json` | the camera shots `world_demo.tscn -- --render <folder>` saves and measures | `world/demo/world_demo.gd` |

Related files outside this folder:

- `world/iknoxia.json`: the public map data (regions, places, scale, sea areas).
- `world/reference/`: the original map art. Read only by `tools/world/build_world.py`; git-ignored and never
  loaded by the game (its `.gdignore` keeps Godot from importing or exporting it, and a world test checks that
  no runtime script names it).
- Large world binaries go through Git LFS (`world/**/*.jpg`, `*.png`, `*.bin`); keep new ones in those formats.
- `world/terrain/iknoxia_*.bin`: baked grids made by `tools/world/build_world.py` (height, detail noise tile,
  ground masks, shape, accents, region ids, tint). Rebuild with `python tools/world/build_world.py all`, or
  just `detail` after editing `region_styles.json`, or `terrain` after editing flattening in `sites.json`.
- `campaign/iknoxia_props.json` (DM prop sites, DM view only) and `campaign/iknoxia_secrets.json` (hidden
  places and story routes, read by `world/scripts/world_secrets.gd`: everything in the DM view, only revealed
  entries otherwise). Both git-ignored; nothing from them is logged. Exported builds carry no campaign/
  folder, so both are looked for in the user data folder first (`AppPaths.root()` + `campaign/...`), then in
  the project (`WorldSecrets.path()`).
