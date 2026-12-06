# Phase gate: watch (2026-12-06 05:18)

**Result: FAIL** (4 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | SKIP | Tests (skipped by --skip-tests) |
| a2 | SKIP | App boot (skipped) |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (211 files) |
| hyg_paths | PASS | No personal paths (drive\Users\..., /Users/...) |
| hyg_name | PASS | No Windows user name in files |
| hyg_email | PASS | No emails except the noreply identity |
| hyg_cpu2d | PASS | No CPUParticles2D in ui/, game/, core/ (it stops drawing under FSR 2 or TAA in Godot 4.7.2; use GPUParticles2D) |
| hyg_fbx | PASS | No .fbx in anything git would commit |
| hyg_big | PASS | No file over 20 MB outside LFS |
| hyg_campaign | PASS | campaign/ is git-ignored and nothing from it would be committed |
| paths | PASS | Paths short enough for Windows clones (<= 200 chars) |
| lfs | PASS | LFS storage vs 1024 MB quota |
| f | WARN | Story coverage: 9 target(s) not met (details only in the git-ignored docs/qa/private/story_coverage.md) |
| g1 | WARN | Textures and models: 650 checked, 0 below the minimum, 98 under the ideal or incomplete |
| g2 | FAIL | assets/hq manifest: 324 asset(s) listed, 34 on disk without an entry, 671 problem(s) |
| g3 | FAIL | Poly Haven resolutions against the API |
| h | WARN | Days 1-3 readiness: P0 59 of 122 done, P1 25 of 71 done, P2 14 of 28 done (counts only; detail in the git-ignored docs/qa/private/) |
| r | WARN | Dress rehearsal readiness: 10 steps: 1 built, 4 partial, 5 not built; live runs 0 passed, 0 failed; 43 distinct blocking items (counts only; detail in the git-ignored docs/qa/private/) |
| s | WARN | Story conformance: 37 open flags (P0 0, P1 12, P2 25), 15 signed off; 13 of 19 enemy groups exact; 12 of 12 enemy models complete; 0 enemy tokens with no pose; 75 NPC tokens still placeholder (counts only; detail in the git-ignored docs/qa/private/) |
| o | FAIL | Combat rules oracle: 0 checks, 0 mismatches (battle 0, rules 0, content 0, character 0), 0 notes, 0 harness failures, 0 script errors; the mismatch lines are in the git-ignored docs/qa/private/rules_oracle.txt |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### LFS storage vs 1024 MB quota
    in history: 519 MB (342 objects)
    new, not yet committed: 134 MB (415 files)
    total about 653 MB = 64% of the free quota (the monthly download bandwidth quota is also 1 GB)

### Textures and models: 650 checked, 0 below the minimum, 98 under the ideal or incomplete
    warn: assets/hq/polyhaven/CheeseBox_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/GothicBed_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/GothicCabinet_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/Shelf_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/WoodenChair_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/WoodenTable_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/antique_estoc: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/bar_chair_round_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/beige_wall_001: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/brass_goblets: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/brass_pot_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/brass_pot_02: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/brass_vase_03: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/brown_planks_04: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/bull_head: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/celandine_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/ceramic_pot: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/ceramic_vase_02: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/ceramic_vase_04: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/coast_rocks_05: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/curly_teddy_natural: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/dandelion_01: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/dining_table: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/fabric_leather_02: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    warn: assets/hq/polyhaven/fern_02: biggest map is 2K; world ideally 4K up to the 4K cap (check whether the source offers more)
    ...and 78 more
### assets/hq manifest: 324 asset(s) listed, 34 on disk without an entry, 671 problem(s)
    FAIL: assets/hq/envprops/alarm_bell/asset.json says env_props Blender build/alarm_bell: source and id must match the folder
    FAIL: assets/hq/envprops/anvil/asset.json says env_props Blender build/anvil: source and id must match the folder
    FAIL: assets/hq/envprops/armor_stand_leather/asset.json says env_props Blender build/armor_stand_leather: source and id must match the folder
    FAIL: assets/hq/envprops/armor_stand_plate/asset.json says env_props Blender build/armor_stand_plate: source and id must match the folder
    FAIL: assets/hq/envprops/arrow_barrel/asset.json says env_props Blender build/arrow_barrel: source and id must match the folder
    FAIL: assets/hq/envprops/arrow_bundle/asset.json says env_props Blender build/arrow_bundle: source and id must match the folder
    FAIL: assets/hq/envprops/banner_hanging/asset.json says env_props Blender build/banner_hanging: source and id must match the folder
    FAIL: assets/hq/envprops/banner_standard/asset.json says env_props Blender build/banner_standard: source and id must match the folder
    FAIL: assets/hq/envprops/bedding_furs/asset.json says env_props Blender build/bedding_furs: source and id must match the folder
    FAIL: assets/hq/envprops/bedroll_laid/asset.json says env_props Blender build/bedroll_laid: source and id must match the folder
    FAIL: assets/hq/envprops/bedroll_rolled/asset.json says env_props Blender build/bedroll_rolled: source and id must match the folder
    FAIL: assets/hq/envprops/bones_scatter/asset.json says env_props Blender build/bones_scatter: source and id must match the folder
    FAIL: assets/hq/envprops/brazier_stone/asset.json says env_props Blender build/brazier_stone: source and id must match the folder
    FAIL: assets/hq/envprops/brazier_tripod/asset.json says env_props Blender build/brazier_tripod: source and id must match the folder
    FAIL: assets/hq/envprops/broken_crate/asset.json says env_props Blender build/broken_crate: source and id must match the folder
    FAIL: assets/hq/envprops/cage_iron/asset.json says env_props Blender build/cage_iron: source and id must match the folder
    FAIL: assets/hq/envprops/cage_round/asset.json says env_props Blender build/cage_round: source and id must match the folder
    FAIL: assets/hq/envprops/cage_timber/asset.json says env_props Blender build/cage_timber: source and id must match the folder
    FAIL: assets/hq/envprops/campfire_logs/asset.json says env_props Blender build/campfire_logs: source and id must match the folder
    FAIL: assets/hq/envprops/campfire_ring/asset.json says env_props Blender build/campfire_ring: source and id must match the folder
    FAIL: assets/hq/envprops/cart_empty/asset.json says env_props Blender build/cart_empty: source and id must match the folder
    FAIL: assets/hq/envprops/cart_hay/asset.json says env_props Blender build/cart_hay: source and id must match the folder
    FAIL: assets/hq/envprops/cart_sacks/asset.json says env_props Blender build/cart_sacks: source and id must match the folder
    FAIL: assets/hq/envprops/cell_bars/asset.json says env_props Blender build/cell_bars: source and id must match the folder
    FAIL: assets/hq/envprops/charred_beam/asset.json says env_props Blender build/charred_beam: source and id must match the folder
    ...and 836 more
### Poly Haven resolutions against the API
    FAIL: polyhaven/antique_estoc: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/beige_wall_001: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brass_goblets: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brass_pot_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brass_vase_03: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brown_planks_04: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/bull_head: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/celandine_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/ceramic_vase_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/ceramic_vase_04: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/coast_rocks_05: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/curly_teddy_natural: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/dandelion_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fabric_leather_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fern_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fine_grained_wood: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fir_sapling: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fir_sapling_medium: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/food_apple_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/gothic_statue: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/grass_bermuda_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/grass_medium_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/grass_medium_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/green_metal_rust: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/handsaw_wood: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    ...and 151 more

