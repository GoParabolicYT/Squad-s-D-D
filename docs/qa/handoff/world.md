# Handoff: world (overland, world sites, overland travel)

**Files**
- Stream files: `world/**`, `tools/world/**`, `core/overland/**`, `ui/screens/overland/**`,
  `tests/unit/test_world*.gd`, `tests/unit/test_overland*.gd`.
- Mirror: `%TEMP%/lantern_mirrors/worldhelper`. Run the tests with
  `bash tools/dev/mirror_test.sh worldhelper --filter=test_world --with=world` and with
  `--filter=test_overland`.
- Story-specific notes (which site and which place) are in the private `campaign/plan/handoff/world.md`.

## Landed and tested (for orientation)

**Overland travel along a route**
- The `overland.party.travel` command handles pace, hours per day, forced march, the calendar, daily
  encounter checks, rations, the journey report, the banner's march and the trail.
- Tests: `test_overland_travel.gd` and `test_overland_screen.gd`.

**Places the party already knows**
- `OverlandSecrets` reveals them once, the first time the DM opens the overland. The reveal can be undone.
- Players never see ids that have not been revealed.

**Campaign sites on the 3D world**
- The DM's site file is git-ignored. The format is in `world/PROP_KIT.md`.
- Each site's entrances get a lit lantern post and a signpost.

**Performance (LOD and HLOD)**

| | Draws | Primitives |
|---|---|---|
| Before | 1001 | 5.08M |
| After | 552 | 2.64M |

- Far terrain levels draw a coarser grid (`terrain.level_grids`).
- Only near terrain casts sun shadows (`shadow_levels`, plus the sun's reach). Small nodes get tight bounds.
- Far trees draw as one whole-cell batch beyond `content.hlod_m`.
- Near trees cast their shadow from the far mesh (`tree_shadow_proxy`).
- Meadow grass has a far LOD.
- Every switch is in `world/data/streaming.json`, so each can be turned off for an A/B run.

**Cinematic bars (ticket T3)**
- Applied to the overland screen.

**Puddle masks no longer change with the render resolution**
- Fixed in the terrain marsh puddles (`world/shaders/terrain.gdshader`).
- Fixed in the showcase floor (`showcase/shaders/flagstone_grid.gdshader`). That file belongs to the showcase
  stream and was changed on the orchestrator's ticket.

## Open items

### 1. Library (EnvLibrary) dressing on campaign sites: verify in a real DM view

**What it does**
- Camp-kit `tree` props become `tree_oak` / `tree_pine` from `game/env`.
- The stylised far tree is their visibility parent at 400 m (`WorldSites.ENV_TREE_HANDOFF_M`).
- Site params `env` scatter bushes, ferns, flowers, stumps, logs and mossy rocks.

**Where the code is**
- `world/scripts/world_sites.gd`: `prepare_env`, `_env_scatter`, `apply_env`.
- `world_prop_kit.gd`: `Out.env_put`.
- `world_camp_kit.gd`: `_tree`.
- `world_content.gd`: the env apply job.

**Done**
- Builder and apply code.
- Test `test_a_site_asks_for_library_trees_and_dressing_where_this_pc_has_them`. It covers both the library
  path and the fallback path, depending on `EnvLibrary.has`.
- Docs in `world/PROP_KIT.md`.

**Seen on screen (DM-view shots at 06:42, after re-importing the HQ models in the mirror)**
- The library trees stand on the ground at a meadow site and at a camp site, with the scatters around the camp.
- If `has()` is false on a PC, the HQ gltf files have no `.import` sidecars (the disk filled at 05:20 and
  05:27). Run `--import` once.

**Next**
1. Open the overland as DM, or run `tools/world/site_shots.tscn -- --shot <dir>` with
   `--with=assets,world,campaign`. The tool now waits until the world has finished building before each shot.
2. Zoom out past 400 m from the trees. Check that they swap to the stylised trees with no gap and no doubles.

**Watch**
- The island trees are heavy (one model file is 60 MB). Keep library trees to a handful per site.
- Scatters use 128 m chunks to keep the draw count down.

### 2. Site look fixes still open

- **Large rock outcrops on steep slopes sank into the hill** (each is placed at the lowest point under its
  footprint). The DM's site file now splits long outcrops into pieces of about 11 m; in the 06:42 shots they
  show as a line of rocks along the slope. A slope-following option in `WorldCampKit._outcrop` would make
  the split unnecessary.
- **Meadow turf ended in a stepped square edge.** Fixed: the outer band's tiles shrink and turn
  (`WorldSites._turf`). Tested in `test_a_tall_grass_meadow_grows_head_high_grass_on_the_ground`.
- **Rivers at night read as a grey ribbon with light dashes.** env_nature's shared water shader will replace
  `world/shaders/river.gdshader` (ticket pending).

### 3. Waiting on others

- **net stream:** `services/net_service.gd` `_give_overland_reveals()` needs one line:
  `OverlandSecrets.host_setup(host.store)`. Until it lands, known places and the reveal table appear only once
  the DM opens the overland.
- **ux helper:** the ActionCatalog line for the travel actions has not arrived.
- **env_nature:** tickets are expected for `river.gdshader`, `waterfall.gdshader`, `terrain.gdshader` and
  `world_grass.gd`. Apply them in these files, and keep the puddle mask free of textures.
- **env_nature T8 (optional):**
  - Wind is done. `world_streamer.gd` drives `EnvLibrary.set_wind` from the overland's gusts. Test:
    `test_the_library_plants_sway_with_the_overlands_wind` in `test_overland_screen.gd`.
  - Rivers are left on `river.gdshader` for now. Its depth pull is what keeps the coarse far terrain from
    cutting the water into dashes, and `EnvWater.material("river", {"flow": ..., "wave_height": 0.0})` has
    none.
  - Next: give EnvWater the same pull (draw each vertex a share of its distance toward the camera), then switch
    `WorldMeshes` "river" (world_meshes.gd, the `"river":` material case) over to it.
- **cabin stream:** may ask for the overland's distant mountain and castle silhouettes (cabin_spec C06/C07).

### 4. Phase 11 P1: later areas

The same dressing (`env` scatters and library trees) can be added area by area to later sites in the DM's site
file. Nothing has been started.
