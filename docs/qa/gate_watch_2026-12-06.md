# Phase gate: watch (2026-12-06 01:06)

**Result: FAIL** (2 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | SKIP | Tests (skipped by --skip-tests) |
| a2 | SKIP | App boot (skipped) |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (172 files) |
| hyg_paths | FAIL | No personal paths (drive\Users\..., /Users/...) |
| hyg_name | PASS | No Windows user name in files |
| hyg_email | PASS | No emails except the noreply identity |
| hyg_fbx | PASS | No .fbx in anything git would commit |
| hyg_big | PASS | No file over 20 MB outside LFS |
| hyg_campaign | PASS | campaign/ is git-ignored and nothing from it would be committed |
| paths | PASS | Paths short enough for Windows clones (<= 200 chars) |
| lfs | PASS | LFS storage vs 1024 MB quota |
| f | WARN | Story coverage: 10 target(s) not met (details only in the git-ignored docs/qa/private/story_coverage.md) |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### No personal paths (drive\Users\..., /Users/...)
    tests/unit/test_assets.gd
### LFS storage vs 1024 MB quota
    in history: 493 MB (237 objects)
    new, not yet committed: 76 MB (214 files)
    total about 569 MB = 56% of the free quota (the monthly download bandwidth quota is also 1 GB)

