# Phase gate: phase1-gate (2026-12-06 01:09)

**Result: FAIL** (2 check(s) failed)

| Check | Result | What |
|---|---|---|
| a0 | PASS | assets/audio/audio_catalog.json present in the test copy: yes (assets and world were copied) |
| a1 | FAIL | Tests: PASSED  893 passed, 0 failed  (204454 ms) (exit 0) |
| a2 | PASS | App boot: Ready in 14783 ms, no errors, no leaks |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (166 files) |
| hyg_paths | PASS | No personal paths (drive\Users\..., /Users/...) |
| hyg_name | PASS | No Windows user name in files |
| hyg_email | PASS | No emails except the noreply identity |
| hyg_fbx | PASS | No .fbx in anything git would commit |
| hyg_big | PASS | No file over 20 MB outside LFS |
| hyg_campaign | PASS | campaign/ is git-ignored and nothing from it would be committed |
| paths | PASS | Paths short enough for Windows clones (<= 200 chars) |
| lfs | PASS | LFS storage vs 1024 MB quota |
| f | WARN | Story coverage: 1 target(s) not met (details only in the git-ignored docs/qa/private/story_coverage.md) |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Test failures
    WARNING: 1 ObjectDB instance was leaked at exit (run with `--verbose` for details).

### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### LFS storage vs 1024 MB quota
    in history: 493 MB (237 objects)
    new, not yet committed: 23 MB (1 files)
    total about 516 MB = 50% of the free quota (the monthly download bandwidth quota is also 1 GB)

