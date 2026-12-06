# Phase gate: vax-credits (2026-12-06 00:04)

**Result: FAIL** (3 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | FAIL | Tests: FAILED  777 passed, 2 failed  (166555 ms) (exit 1) |
| a2 | FAIL | App boot: errors, leaks or never reached the menu |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (162 files) |
| hyg_paths | PASS | No personal paths (drive\Users\..., /Users/...) |
| hyg_name | PASS | No Windows user name in files |
| hyg_email | PASS | No emails except the noreply identity |
| hyg_fbx | PASS | No .fbx in anything git would commit |
| hyg_big | PASS | No file over 20 MB outside LFS |
| hyg_campaign | PASS | campaign/ is git-ignored and nothing from it would be committed |
| paths | PASS | Paths short enough for Windows clones (<= 200 chars) |
| lfs | PASS | LFS storage vs 1024 MB quota |
| f | WARN | Story coverage: 11 target(s) not met (details only in the git-ignored docs/qa/private/story_coverage.md) |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Test failures
          - nothing hidden reaches a player: expected [] but got ["\"init_text\""] (test_combat_view.gd:46)
          - the script doesn't compile: Failed to load script "res://tests/unit/test_world_data.gd" with error "Parse error". (gdscript_resource_format.cpp:46)
    ERROR: 7 resources still in use at exit (run with --verbose for details).
    FAIL  test_combat_view.gd :: test_players_get_no_hidden_combatant_hp_ac_or_roll
    FAIL  test_world_data.gd :: (load)
    SCRIPT ERROR: Parse Error: Cannot infer the type of "back" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Cannot infer the type of "dm" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Cannot infer the type of "player" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Cannot infer the type of "players" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Cannot infer the type of "read" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Cannot infer the type of "rect" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Cannot infer the type of "routes" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Cannot infer the type of "shown" variable because the value doesn't have a set type.
    SCRIPT ERROR: Parse Error: Identifier "WorldAtlasView" not declared in the current scope.
    SCRIPT ERROR: Parse Error: Identifier "WorldSecrets" not declared in the current scope.
    SCRIPT ERROR: Parse Error: Too many arguments for "build()" call. Expected at most 4 but received 5.
    WARNING: 56 ObjectDB instances were leaked at exit (run with `--verbose` for details).

### Boot output
    WARNING: 4 ObjectDB instances were leaked at exit (run with `--verbose` for details).
    ERROR: 2 resources still in use at exit (run with --verbose for details).

### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### LFS storage vs 1024 MB quota
    in history: 493 MB (237 objects)
    new, not yet committed: 76 MB (214 files)
    total about 569 MB = 56% of the free quota (the monthly download bandwidth quota is also 1 GB)

