# Phase gate: checkpoint-1 (2026-12-05 23:47)

**Result: FAIL** (3 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | FAIL | Tests: FAILED  711 passed, 8 failed  (120505 ms) (exit 1) |
| a2 | FAIL | App boot: errors, leaks or never reached the menu |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (161 files) |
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
          - expected "Dee" to contain "Avander" (test_online.gd:287)
          - logged 1 engine/script error(s), last: Can't use get_node() with absolute paths from outside the active scene tree. (node.cpp:1910)
          - logged 1 engine/script error(s), last: Signal 'process_frame' is already connected to given callable 'VBoxContainer(HeroSelect)::_fit' in that object. (object.cpp:1562)
          - the script doesn't compile: Failed to load script "res://tests/unit/test_world_data.gd" with error "Parse error". (gdscript_resource_format.cpp:46)
    ERROR: 7 resources still in use at exit (run with --verbose for details).
    FAIL  test_app_boot.gd :: test_a_dm_hosts_from_the_setup_screen_and_runs_the_lobby
    FAIL  test_app_boot.gd :: test_a_full_round_at_the_demo_table
    FAIL  test_app_boot.gd :: test_every_menu_choice_opens_a_screen_and_esc_comes_back
    FAIL  test_app_boot.gd :: test_the_app_boots_to_the_main_menu
    FAIL  test_app_boot.gd :: test_the_settings_screen_has_a_tab_per_section_and_about
    FAIL  test_hero_select.gd :: test_cards_share_the_width_up_to_a_limit
    FAIL  test_online.gd :: test_a_player_drops_out_and_back_in_during_the_session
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
    WARNING: 16 ObjectDB instances were leaked at exit (run with `--verbose` for details).

### Boot output
    ERROR: Can't use get_node() with absolute paths from outside the active scene tree.

### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### LFS storage vs 1024 MB quota
    in history: 225 MB (6 objects)
    new, not yet committed: 76 MB (214 files)
    total about 301 MB = 29% of the free quota (the monthly download bandwidth quota is also 1 GB)

