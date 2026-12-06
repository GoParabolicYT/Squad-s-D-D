# Phase gate: watch (2026-12-06 02:51)

**Result: FAIL** (1 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | SKIP | Tests (skipped by --skip-tests) |
| a2 | SKIP | App boot (skipped) |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (182 files) |
| hyg_paths | PASS | No personal paths (drive\Users\..., /Users/...) |
| hyg_name | PASS | No Windows user name in files |
| hyg_email | PASS | No emails except the noreply identity |
| hyg_fbx | PASS | No .fbx in anything git would commit |
| hyg_big | PASS | No file over 20 MB outside LFS |
| hyg_campaign | PASS | campaign/ is git-ignored and nothing from it would be committed |
| paths | PASS | Paths short enough for Windows clones (<= 200 chars) |
| lfs | PASS | LFS storage vs 1024 MB quota |
| f | WARN | Story coverage: 10 target(s) not met (details only in the git-ignored docs/qa/private/story_coverage.md) |
| g1 | PASS | Textures and models: 167 checked, 0 below the minimum, 0 under the ideal or incomplete |
| g2 | PASS | assets/hq manifest: 39 asset(s) listed, 0 on disk without an entry, 0 problem(s) |
| g3 | PASS | Poly Haven resolutions against the API |
| h | WARN | Days 1-3 readiness: P0 47 of 122 done, P1 19 of 71 done, P2 14 of 28 done (counts only; detail in the git-ignored docs/qa/private/) |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### LFS storage vs 1024 MB quota
    in history: 493 MB (237 objects)
    new, not yet committed: 76 MB (214 files)
    total about 569 MB = 56% of the free quota (the monthly download bandwidth quota is also 1 GB)

### Textures and models: 167 checked, 0 below the minimum, 0 under the ideal or incomplete
    INFO assets/characters/brisky/brisky_nohair.glb: native 4K textures, the cap is 8K. An upscale sits beside it (brisky_nohair_8k.glb). No native 8K file in the project (an upscale does not count: no source detail, 4x the memory, git-ignored). The table minis stay on this file; close-up views may use an _8k copy where one exists on the machine. Open question for the owner: are there native 8K exports?
    INFO assets/characters/avander/avander.glb: native 4K textures, the cap is 8K. An upscale sits beside it (avander_8k.glb). No native 8K file in the project (an upscale does not count: no source detail, 4x the memory, git-ignored). The table minis stay on this file; close-up views may use an _8k copy where one exists on the machine. Open question for the owner: are there native 8K exports?
    INFO assets/characters/itachi/itachi_void.glb: native 4K textures, the cap is 8K. An upscale sits beside it (itachi_void_8k.glb). No native 8K file in the project (an upscale does not count: no source detail, 4x the memory, git-ignored). The table minis stay on this file; close-up views may use an _8k copy where one exists on the machine. Open question for the owner: are there native 8K exports?
    INFO assets/characters/greythorn/greythorn.glb: native 4K textures, the cap is 8K. An upscale sits beside it (greythorn_8k.glb). No native 8K file in the project (an upscale does not count: no source detail, 4x the memory, git-ignored). The table minis stay on this file; close-up views may use an _8k copy where one exists on the machine. Open question for the owner: are there native 8K exports?
    INFO assets/characters/vax/vax.glb: native 4K textures, the cap is 8K. No native 8K file in the project (an upscale does not count: no source detail, 4x the memory, git-ignored). The table minis stay on this file; close-up views may use an _8k copy where one exists on the machine. Open question for the owner: are there native 8K exports?
### Poly Haven resolutions against the API
    polyhaven/Lantern_01: 4K is the best available up to the 4K cap
    polyhaven/Rockingchair_01: 4K is the best available up to the 4K cap
    polyhaven/bark_brown_02: 4K is the best available up to the 4K cap
    polyhaven/binder_notebook: 4K is the best available up to the 4K cap
    polyhaven/bolt_action_rifle_7_62: 4K is the best available up to the 4K cap
    polyhaven/book_encyclopedia_set_01: 4K is the best available up to the 4K cap
    polyhaven/brass_candleholders: 4K is the best available up to the 4K cap
    polyhaven/brown_leather: 4K is the best available up to the 4K cap
    polyhaven/brown_planks_03: 4K is the best available up to the 4K cap
    polyhaven/cobblestone_floor_04: 4K is the best available up to the 4K cap
    polyhaven/dark_planks: 4K is the best available up to the 4K cap
    polyhaven/dark_wood: 4K is the best available up to the 4K cap
    polyhaven/dark_wooden_planks: 4K is the best available up to the 4K cap
    polyhaven/dirt_floor: 4K is the best available up to the 4K cap
    polyhaven/forest_ground_04: 4K is the best available up to the 4K cap
    polyhaven/forest_leaves_02: 4K is the best available up to the 4K cap
    polyhaven/hatchet: 4K is the best available up to the 4K cap
    polyhaven/mantel_clock_01: 4K is the best available up to the 4K cap
    polyhaven/monastery_stone_floor: 4K is the best available up to the 4K cap
    polyhaven/painted_wooden_chair_02: 4K is the best available up to the 4K cap
    polyhaven/plastered_stone_wall: 4K is the best available up to the 4K cap
    polyhaven/pocket_watch: 4K is the best available up to the 4K cap
    polyhaven/pot_enamel_01: 4K is the best available up to the 4K cap
    polyhaven/rock_wall_10: 4K is the best available up to the 4K cap
    polyhaven/rough_wood: 4K is the best available up to the 4K cap
    ...and 14 more

