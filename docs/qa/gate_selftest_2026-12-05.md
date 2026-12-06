# Phase gate: selftest (2026-12-05 23:11)

**Result: FAIL** (5 check(s) failed)

| Check | Result | What |
|---|---|---|
| a1 | FAIL | Tests: FAILED  507 passed, 5 failed  (59718 ms) (exit 1) |
| a2 | FAIL | App boot: errors, leaks or never reached the menu |
| b | FAIL | docs/data/code_map.json is out of date: run python tools/dev/build_code_map.py |
| json | PASS | JSON parses (120 files) |
| hyg_paths | FAIL | No personal paths (drive\Users\..., /Users/...) |
| hyg_name | FAIL | No Windows user name in files |
| hyg_email | PASS | No emails except the noreply identity |
| hyg_fbx | PASS | No .fbx in anything git would commit |
| hyg_big | PASS | No file over 20 MB outside LFS |
| hyg_campaign | PASS | campaign/ is git-ignored and nothing from it would be committed |
| paths | PASS | Paths short enough for Windows clones (<= 200 chars) |
| lfs | PASS | LFS storage vs 1024 MB quota |

Not covered here (needs eyes or a scripted session): visual tour, systems audit, performance numbers,
game-feel audit, UX rules. Run `tools/qa/run_qa.ps1` for the screenshots.

## Details
### Test failures
          - LEAK via HostSession._on_events_applied: raw events (e.to_dict()) go to every player: expected [] but got ["SECRET_DC_17 under the altar", "Trapdoor_7Q"] (test_leak.gd:118)
          - LEAK via HostSession._on_message "sync": the snapshot answer is the DM's whole state: expected [] but got ["SECRET_DC_17 under the altar", "Trapdoor_7Q"] (test_leak.gd:143)
          - LEAK via HostSession._welcome: "snapshot": store.to_snapshot() is the DM's whole state and history: expected [] but got ["SECRET_DC_17 under the altar", "Trapdoor_7Q"] (test_leak.gd:129)
          - and pressing it plays a dice roll: expected true (test_audio_sound_test.gd:26)
          - the replica holds no DM note: expected null but got { "about": "", "id": "note_01m94rtffj09ap78hdc9h5wv6p", "order": 0, "pinned": false, "text": "SECRET_DC_17 under the altar", "title": "Trapdoor_7Q", "vis": { "rule": "dm_only" } } (test_leak.gd:131)
          - the script doesn't compile: Failed to load script "res://tests/unit/test_world_data.gd" with error "Compilation failed". (gdscript_resource_format.cpp:46)
    ERROR: 15 resources still in use at exit (run with --verbose for details).
    FAIL  test_audio_sound_test.gd :: test_the_sound_test_lists_every_sound_and_plays_them
    FAIL  test_leak.gd :: test_a_late_joiner_gets_a_projected_snapshot
    FAIL  test_leak.gd :: test_a_resync_is_projected_too
    FAIL  test_leak.gd :: test_dm_notes_never_reach_a_player
    FAIL  test_world_data.gd :: (load)
    SCRIPT ERROR: Compile Error: Failed to compile depended scripts.
    SCRIPT ERROR: Parse Error: "for" iterator variable "i" has no static type. (Warning treated as error.)
    WARNING: 25 ObjectDB instances were leaked at exit (run with `--verbose` for details).

### Boot output
    WARNING: Audio: there's no bus called Music
    WARNING: Audio: there's no bus called Ambience
    WARNING: Audio: there's no bus called SFX
    WARNING: Audio: there's no bus called UI
    WARNING: 17 ObjectDB instances were leaked at exit (run with `--verbose` for details).
    ERROR: 11 resources still in use at exit (run with --verbose for details).

### Code map
    docs/data/code_map.json is out of date: run tools/dev/build_code_map.py

### No personal paths (drive\Users\..., /Users/...)
    tests/unit/test_bundle.gd
    tools/dev/mirror_test.sh
### No Windows user name in files
    tools/dev/mirror_test.sh
### LFS storage vs 1024 MB quota
    in history: 225 MB (6 objects)
    new, not yet committed: 52 MB (213 files)
    total about 277 MB = 27% of the free quota (the monthly download bandwidth quota is also 1 GB)

