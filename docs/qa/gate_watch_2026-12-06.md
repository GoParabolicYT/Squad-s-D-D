# Phase gate: watch (2026-12-06 11:03)

**Result: FAIL** (3 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | SKIP | Tests (skipped by --skip-tests) |
| a2 | SKIP | App boot (skipped) |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (219 files) |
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
| g2 | FAIL | assets/hq manifest: 284 asset(s) listed, 0 on disk without an entry, 2 problem(s) |
| g3 | FAIL | Poly Haven resolutions against the API |
| h | WARN | Days 1-3 readiness: P0 88 of 138 done, P1 42 of 77 done, P2 24 of 214 done, P3 0 of 364 done (counts only; detail in the git-ignored docs/qa/private/) |
| r | WARN | Dress rehearsal readiness: 10 steps: 2 built, 7 partial, 1 not built; live runs 0 passed, 0 failed; 26 distinct blocking items (counts only; detail in the git-ignored docs/qa/private/) |
| s | WARN | Story conformance: 28 open flags (P0 0, P1 3, P2 25), 18 signed off; 15 of 24 enemy groups exact; 16 of 16 enemy models complete; 0 enemy tokens with no pose; 75 NPC tokens still placeholder (counts only; detail in the git-ignored docs/qa/private/) |
| o | PASS | Combat rules oracle: 5508 checks, 0 mismatches (battle 0, rules 0, content 0, character 0), 3 notes, 0 harness failures, 0 script errors; the mismatch lines are in the git-ignored docs/qa/private/rules_oracle.txt |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### LFS storage vs 1024 MB quota
    in history: 591 MB (468 objects)
    new, not yet committed: 168 MB (443 files)
    total about 759 MB = 74% of the free quota (the monthly download bandwidth quota is also 1 GB)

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
### assets/hq manifest: 284 asset(s) listed, 0 on disk without an entry, 2 problem(s)
    FAIL: polyhaven/WoodenChair_01: manifest entry has no used_in
    FAIL: polyhaven/painted_wooden_shelves: manifest entry has no used_in
    warn: assets/hq/polyhaven/ceramic_vase_02: texture set has no ambient-occlusion map
    warn: assets/hq/polyhaven/ceramic_vase_04: texture set has no ambient-occlusion map
    warn: assets/hq/polyhaven/food_apple_01: texture set has no ambient-occlusion map
    warn: assets/hq/polyhaven/marble_bust_01: texture set has no ambient-occlusion map
    warn: assets/hq/polyhaven/rock_moss_set_01: texture set has no ambient-occlusion map
    warn: assets/hq/polyhaven/rock_moss_set_02: texture set has no ambient-occlusion map
    warn: assets/hq/polyhaven/wooden_stool_01: texture set has no ambient-occlusion map
### Poly Haven resolutions against the API
    FAIL: polyhaven/CheeseBox_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/GothicBed_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/GothicCabinet_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/Shelf_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/WoodenChair_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/WoodenTable_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/antique_estoc: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/bar_chair_round_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/beige_wall_001: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brass_goblets: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brass_pot_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brass_pot_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brass_vase_03: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/brown_planks_04: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/bull_head: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/celandine_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/ceramic_pot: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/ceramic_vase_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/ceramic_vase_04: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/coast_rocks_05: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/curly_teddy_natural: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/dandelion_01: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/dining_table: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fabric_leather_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    FAIL: polyhaven/fern_02: imported at 2K but 4K is available up to the 4K cap for world and no lower_resolution_reason is recorded in the manifest
    ...and 151 more

