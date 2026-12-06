# Phase gate: aq-check (2026-12-06 01:20)

**Result: FAIL** (3 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | SKIP | Tests (skipped by --skip-tests) |
| a2 | SKIP | App boot (skipped) |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (173 files) |
| hyg_paths | PASS | No personal paths (drive\Users\..., /Users/...) |
| hyg_name | PASS | No Windows user name in files |
| hyg_email | PASS | No emails except the noreply identity |
| hyg_fbx | PASS | No .fbx in anything git would commit |
| hyg_big | PASS | No file over 20 MB outside LFS |
| hyg_campaign | PASS | campaign/ is git-ignored and nothing from it would be committed |
| paths | PASS | Paths short enough for Windows clones (<= 200 chars) |
| lfs | PASS | LFS storage vs 1024 MB quota |
| f | WARN | Story coverage: 10 target(s) not met (details only in the git-ignored docs/qa/private/story_coverage.md) |
| g1 | FAIL | Textures and models: 147 checked, 4 below the minimum, 21 under the ideal or incomplete |
| g2 | WARN | assets/hq manifest: 0 asset(s) listed, 30 on disk without an entry, 0 problem(s) |
| g3 | FAIL | Poly Haven resolutions against the API |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### LFS storage vs 1024 MB quota
    in history: 493 MB (237 objects)
    new, not yet committed: 76 MB (214 files)
    total about 569 MB = 56% of the free quota (the monthly download bandwidth quota is also 1 GB)

### Textures and models: 147 checked, 4 below the minimum, 21 under the ideal or incomplete
    FAIL: assets/characters/brisky/brisky_nohair.glb: textures base colour 4K, normal 4K, roughness/metal 4K (close up needs at least 4K, ideally 8K). A higher-quality version of this model is already in the project but unused: assets/characters/brisky/brisky_nohair_8k.glb (8K). Point the roster at it.
    FAIL: assets/characters/avander/avander.glb: textures base colour 4K, normal 4K, roughness/metal 4K (close up needs at least 4K, ideally 8K). A higher-quality version of this model is already in the project but unused: assets/characters/avander/avander_8k.glb (8K). Point the roster at it.
    FAIL: assets/characters/itachi/itachi_void.glb: textures base colour 4K, normal 4K, roughness/metal 4K (close up needs at least 4K, ideally 8K). A higher-quality version of this model is already in the project but unused: assets/characters/itachi/itachi_void_8k.glb (8K). Point the roster at it.
    FAIL: assets/characters/greythorn/greythorn.glb: textures base colour 4K, normal 4K, roughness/metal 4K (close up needs at least 4K, ideally 8K). A higher-quality version of this model is already in the project but unused: assets/characters/greythorn/greythorn_8k.glb (8K). Point the roster at it.
    warn: assets/hq/polyhaven/Lantern_01: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/Rockingchair_01: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/binder_notebook: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/bolt_action_rifle_7_62: 6 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/book_encyclopedia_set_01: 6 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/brass_candleholders: 13 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/fir_tree_01: 12 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/hatchet: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/mantel_clock_01: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/painted_wooden_chair_02: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/pine_tree_01: 12 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/pocket_watch: 4 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/pot_enamel_01: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/round_spectacles: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/rubber_boots: 6 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/seadogs_compass: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/stationery_supplies: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/treasure_chest: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/vintage_binocular: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/hq/polyhaven/wooden_crate_01: 3 map(s) at 4K; close up needs at least 4K, ideally 8K (check whether the source offers more)
    warn: assets/characters/vax/vax.glb: textures base colour 4K, normal 4K, roughness/metal 4K (close up needs at least 4K, ideally 8K)
### assets/hq manifest: 0 asset(s) listed, 30 on disk without an entry, 0 problem(s)
    warn: assets/hq/polyhaven/Lantern_01 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/Rockingchair_01 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/bark_brown_02 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/binder_notebook has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/bolt_action_rifle_7_62 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/book_encyclopedia_set_01 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/brass_candleholders has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/brown_leather has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/dark_planks has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/dark_wood has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/dark_wooden_planks has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/fir_tree_01 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/hatchet has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/mantel_clock_01 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/painted_wooden_chair_02 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/pine_tree_01 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/pocket_watch has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/pot_enamel_01 has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/rough_wood has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/round_spectacles has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/rubber_boots has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/seadogs_compass has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/slate_floor has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/stacked_stone_wall has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    warn: assets/hq/polyhaven/stationery_supplies has no manifest entry (so no licence is recorded); arrived in the last 30 minutes, add it to the manifest soon
    ...and 5 more
### Poly Haven resolutions against the API
    FAIL: polyhaven/binder_notebook: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/bolt_action_rifle_7_62: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/book_encyclopedia_set_01: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fir_tree_01: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/hatchet: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/mantel_clock_01: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/pine_tree_01: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/pot_enamel_01: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/round_spectacles: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/rubber_boots: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/seadogs_compass: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/treasure_chest: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/wooden_crate_01: imported at 4K but Poly Haven offers 8K and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/wool_boucle: imported at 8K but Poly Haven offers 9K and no lower_resolution_reason is recorded in the manifest
    polyhaven/Lantern_01: 4K is the largest available
    polyhaven/Rockingchair_01: 4K is the largest available
    polyhaven/bark_brown_02: 8K is the largest available
    polyhaven/brass_candleholders: 4K is the largest available
    polyhaven/brown_leather: 8K is the largest available
    polyhaven/dark_planks: 8K is the largest available
    polyhaven/dark_wood: 8K is the largest available
    polyhaven/dark_wooden_planks: 8K is the largest available
    polyhaven/painted_wooden_chair_02: 4K is the largest available
    polyhaven/pocket_watch: 4K is the largest available
    polyhaven/rough_wood: 8K is the largest available
    ...and 5 more

