# Handoff: stream ui_shell

Kept current while the stream works (format: docs/data/phases_11_15.json, "handoff_file_format"). Final, as of
2026-12-06 07:56, at the 08:00 stop. Items 1-9 are this stream's own; the sessions it started today each have a
section under "Started sessions".

## Tools (run only in a mirror)

- `tools/dev/mirror_test.sh` now skips Godot's import pass when nothing it reads has changed: assets, `.import` and
  `.uid` files, the class_name/extends lines of scripts, scene UID headers, project.godot. A script body, JSON, a
  shader or a scene without a new UID needs no import. `tools/dev/import_fingerprint.py` computes the fingerprint.
  - Force an import: `--reimport`. Always import (the old behaviour): `LANTERN_ALWAYS_IMPORT=1`.
  - `--with=8k` also copies the heroes' 8K upscales, which are left out otherwise.
  - Each mirror's `.godot/lantern_import.log` ends with the import's exit code and duration.
- `tools/dev/host_path_probe.tscn`: boots the real app and presses Continue -> Host -> "Host this table", answering
  the story question when it's asked. It prints a `HOSTPATH` line per step with the time, and `TOO_BIG` with a
  minimum-size tree for any screen that needs more than `SettingsSchema.MIN_ROOM` (1280 x 720).
  - Headless: `<Godot console exe> --headless --path <mirror> res://tools/dev/host_path_probe.tscn -- --profile=probe-<new name>`.
  - Windowed, with screenshots in `SHOT_DIR`: `bash tools/dev/mirror_test.sh <mirror> --scene=res://tools/dev/host_path_probe.tscn -- --profile=probe-<new name>`.
  - A profile name not used before gives a DM's first host of the day, with the story question.

## Open items

### 1. D2-UI-01: every screen on the way to hosting fits 1280 x 720

- **State:** every screen on the path fits 1280 x 720. The probe, run headless at 05:48, reports
  `problems=0`, with no `TOO_BIG` or `OFFSCREEN` lines. Timed windowed at 20.3 s from launch to a hosted lobby in
  3 clicks (2.3 s of it after the menu). The fixes:
  - Main menu (ui_shell, 03:49): it needed 774 px tall with Continue. Now it has margins of 16 above and below,
    tiles 72 tall, and one gap removed.
  - Host setup (was 1420 wide) and lobby (was 1353), fixed by the table/UI helper at about 05:30:
    `HostSetupScreen.fit_choices()` trims the setup dropdowns. The cast tools moved under the title, and the
    lobby's stage no longer ratchets its minimum width up with the window. The proper fix in
    `ui/widgets/setup_form.gd` is with phase1.
  - The probe's `OFFSCREEN` check now skips everything inside a ScrollContainer (scrolling content may reach past
    the window); only the scroll itself is held to the window.
  - Since 04:21 `main_menu.gd` holds the cabin backdrop, and Host and Join glide to its table before the screen
    changes. The 20.3 s was measured before that.
- **Next step:** run the probe windowed, outside the QA quiet window, to re-time the path with the cabin glide.
  Expect the glide's length added to the Continue/Host step.
- **Test:** the probe shows no `TOO_BIG` or `OFFSCREEN` lines; test_ui_chrome and test_app_boot pass (15/15 and 5/5
  after the menu change).
- **Must not break:** the 1280 x 720 room. With Continue showing, the menu column has about 6 px of height to
  spare, so a new menu row needs something else to give.
  - The Host and Join tiles grow to fit their words (07:27), so their visible descriptions must stay ONE line.
    Since 07:33 Host shows "You're the DM: set up a table, share a code.", with the full sentence on hover
    (`_tile`'s `tip`). The longer two-line text made the menu 723 px tall, and the probe caught it as `TOO_BIG`.
    Re-run the probe after any change to the tiles' text.

### 2. Owner's decision: hosting in 2 clicks

- **State:** proposal only, in the orchestrator's morning report. The third click is the story question asked once
  per session. It could become an inline story choice on the host screen.
- **Next step:** wait for the owner.

### 3. Cinematic bars: look at each screen

- **State:** `ui/widgets/cinematic_view.gd` (CinematicView) and the setting graphics/cinematic_bars (On by default)
  are done; test_cinematic_view passes 11/11. Tickets T1-T4 have landed: table_screen.gd, table_camera.gd,
  table_controller.gd, table_view.gd, overland_screen.gd, cabin_backdrop.gd and cabin_scene.gd all use it. No one in
  ui_shell has looked at the screens yet.
  - Since 04:20 the HUD can follow the bars' live size: the signal `bands_changed(fraction)`, `fraction()`, and the
    static `CinematicView.current_fraction()` give each bar's height as a share of the view height. That is 0.0556
    at 16:9, 0.1 at 16:10, and 0 when the bars are off, on 21:9 or wider, or when no CinematicView is open.
    `ui/screens/game_table/game_table_screen.gd` follows it.
  - Since 06:29, "native" is native at any interface size. Perf measured a 4K screen at 150 %: the band rendered at
    2560 x 1280 and was stretched up, because a stretched SubViewportContainer sizes its viewport in interface units.
    The container is now sized in real pixels and drawn at 1 / scale. Its own size and its input events are in
    pixels, which are the viewport's. At 150 % the band costs 2.25 times the pixels it did; perf measures it.
- **Next step:** the check list at the end of `docs/qa/private/tickets/cinematic_bars.md`:
  - screenshots at 1366 x 768 and 1920 x 1080 with the bars On and Off;
  - click near the top and bottom of the band;
  - toggle the setting live.
  - check that the table HUD's bottom panels sit above the lower bar;
  - at 150 % interface size, check that the board is sharp and that clicks land on the square under the pointer.
  Do it windowed, outside the QA quiet window.
- **Weakest spot (from cabin via the orchestrator; not started):** `ui/widgets/cinematic_view.gd:233` reads the
  ROOT window's `content_scale_factor`. A CinematicView inside another SubViewport, like cabin_demo's harness, gets
  sized for the root's scale. That draws the menu about 2x too big there, so cabin's menu framing shot (T4) can't
  be taken from the harness.
  - It's probably harness-only: the game puts every CinematicView straight under the root window.
  - Look once in the real window at 100 % and 150 %.
  - Likely fix: use the view's own viewport, `var w := get_viewport() as Window`, and take
    `w.content_scale_factor` when it's a Window, else 1.0. Then add a test with a CinematicView inside a SubViewport.
- **Must not break:**
  - A camera that keeps writing its fov writes `CinematicView.lens_fov(cam, vertical_degrees)`, and code that
    turns the fov into pixels uses `CinematicView.fov_span(cam)`. Anything else frames wrong inside the band.
  - `container.size` is in pixels, not interface units; `container.get_global_rect()` gives its area on screen.
  - A test that checks sizes pins the interface size through Settings, as test_cinematic_view's `_pin_ui_scale`
    does. The runner's automatic size is about 0.75, and it puts back any `content_scale_factor` set directly.

### 4. D2-UI-02: graphics defaults on the weakest PC

- **State:** done to the owner's spec, with tests green:
  - native resolution, FSR 2.2 Quality, everything High;
  - a 60 fps cap by default, with options 60, 120, Monitor rate and Unlocked;
  - old settings files migrated by settings FORMAT 2;
  - no automatic lowering: after 10 s under 30 fps at a table, one toast offers "Lower graphics" (one tier down).
  The acceptance check "verified on the weakest PC" has not been done.
- **Next step:** on the weakest PC, with the defaults, open a hosted table. If it drops under 30 fps, the toast
  appears; press "Lower graphics" and check that the table holds 30 fps.
- **Must not break:** the owner's rules. The game never lowers graphics by itself, and 60 is the default cap.

### 5. Mirror import skip: keep an eye on it

- **State:** swapped in at 05:01, with the orchestrator's OK. Proof on a frozen copy of the project: a fresh mirror
  imports; unchanged and body-edit runs skip; adding a class_name script imports.
- **Next step:** none needed. If a run behaves as if a class is missing, run once with `--reimport` and keep that
  mirror's `.godot/lantern_import.log`.
- **Must not break:**
  - The sidecar copy keeps `/XO`: the first import re-saves some `.import` files unchanged, and copying the older
    ones back would bring the import back.
  - The stamp is written after the import.
  - Never edit the script in place while it may be running: write the new version in %TEMP% (never beside it in
    the project, rule 13) and `mv` it over.

### 6. DM Delete and Undo/Redo at the table (the owner's request; Phase 13 P0)

- **State:** landed at 05:36 and verified in a clean mirror: the 7 new tests failed before and pass after, and no
  other result changed.
  - `game/table/table_controller.gd`: Delete removes what the DM has selected. That's the selected tokens, or the
    prop or trap they clicked with the Select tool (picking a prop no longer needs the Props tool). Players can't
    delete. A message names what went and says that Undo brings it back.
  - `ui/screens/table/table_toolbar.gd`: Undo and Redo buttons. Each tooltip names the action it would undo or redo
    and its shortcut. The buttons are disabled when there's nothing to do, and follow `StateStore.history_changed`.
  - Fixed: one Ctrl+Z at a hosted table undid two steps, and one Ctrl+Y redid two. The table sits in a SubViewport,
    and App's own Ctrl+Z handler heard the same key. The controller now marks the key handled.
  - Tests: `tests/unit/test_table_delete_undo.gd` (7).
  - The 25-step reach: phase1 landed `UNDO_DEPTH := 25` in `core/state/state_store.gd` at 06:18. Undo reaches the
    newest 25 actions, Redo at most 25, and an older action gets the `undo_limit` refusal, which says the time
    machine goes further. `tests/unit/test_undo_depth.gd` (8) landed at 06:33.
- **Open, optional:** `docs/qa/private/shelf/ui_shell/token_module_batch_delete.diff` (gitignored; its `.gdignore`
  keeps Godot out). It's for the table stream's file: `token.delete` takes `ids`, so a whole selection is one action
  and one Undo brings it all back. If table takes it, change `delete_selection()` to send one `TokenModule.DELETE`
  with `{"map", "ids"}`, then update `test_delete_removes_the_selected_monsters`, which expects one Undo per token.
- **Test:** `--filter=table_delete_undo` gives 7/7, `--filter=undo_depth` gives 8/8.
- **Must not break:**
  - The controller's `get_viewport().set_input_as_handled()` after Undo and Redo. Without it, one press undoes two
    steps again. `test_one_ctrl_z_undoes_exactly_one_step_and_stops_there` guards it.
  - Delete marks the key handled only when something was picked to remove. Otherwise the key passes on.
- **Elsewhere:** deleting a monster's token mid-fight leaves its combatant in the initiative order. The orchestrator
  sent that to battle.

### 7. Build number next to the version on the main menu

- **State:** done. Since 06:20 `AppInfo.summary()` (`core/app_info.gd`) puts `BuildInfo.label()` right after the
  version, and the main menu's About caption under the table tip (bottom right) shows `summary()`, so no menu change
  was needed. A published game reads "Lantern 0.1.0 build 2026-12-06 06:47 (a1b2c3d) (Phase 1 · Bedrock) on Godot
  ...", from the stamp the publish cycle writes (`res://build_info.json`, read by `core/release/build_info.gd`). A
  copy run from the project shows only the version.
- **Test:** `tests/unit/test_main_menu_build.gd` (2, landed at 06:33): the build is shown once, right after the
  version, and not at all in a project copy. It writes a throwaway stamp only when there's none, and never touches
  a real one.
- **Must not break:** don't add the build to the menu's text again; `summary()` already carries it. BuildInfo cleans
  whatever is in the stamp, so show its label, never the raw file.

### 8. Tooltips and the action tree in ui_shell's screens (Phase 13 P0)

- **State:** done at 07:10.
  - Main menu (`ui/screens/main_menu.gd`): the seven list buttons had no tooltip, and each has a short one now.
    They are Continue, Characters, Compendium, Homebrew, Practice table, Settings and Quit. Host, Join and "About
    and credits" already had theirs.
  - Settings, including the Graphics tab's cinematic and quality controls: nothing was missing. ux's
    test_tooltips already held SettingsScreen at 0.
  - Action tree: "Settings/Cinematic bars" switches the bars on or off. Each CinematicView offers it when it opens
    (`CinematicView._offer_action()`, in ui_shell's file, since ux was editing `ui/help/action_seed.gd`). Graphics
    quality is ux's existing "Settings/Graphics".
- **Test:** `tests/unit/test_tooltips.gd` now builds the main menu (`test_the_main_menu`, ceiling 0).
  `tests/unit/test_cinematic_view.gd`'s `test_the_action_tree_switches_the_bars` covers the new action.
- **Must not break:** a new control on these screens needs a tooltip, or test_tooltips fails. Keep the copy lean:
  what the control does, plus its shortcut if it has one.

### 9. Phase 14: room for net's Fix-it button

- **State:** done. The Restyle session (below, stream ui_table) landed `ui/widgets/fix_it_menu.gd` (FixItMenu) in the
  Join box, the lobby and the pause menu; test_ui_chrome covers it.
- **Must not break:** the 1280 x 720 fit (item 1).

## Weakest spots

1. **`ui/widgets/cinematic_view.gd:233`: the scale comes from the root window.** A CinematicView inside another
   SubViewport, like cabin_demo's harness, is sized for the root's interface scale, about 2x too big there. Probably
   harness-only, but unchecked in a real window at 100 % and 150 % (item 3). The fix is to take
   `content_scale_factor` from `get_viewport() as Window`, else 1.0, and to add a test with a nested view.
2. **`ui/screens/main_menu.gd`: 6 px of height to spare.** With Continue showing, the menu column is a few pixels
   under 720. The Host and Join tiles grow to fit their words, so a longer description (another language, or a
   wording change) makes the menu `TOO_BIG` (item 1). Only the host probe catches it; the unit tests passed when the
   menu was 723 px tall.
3. **`game/table/table_controller.gd` `delete_selection()`: Delete during a fight.** Deleting a monster's token
   mid-fight leaves its combatant in the initiative order. That's sent to battle and not fixed. Deleting several
   tokens also takes one Undo per token until table takes `token_module_batch_delete.diff` (item 6).

## Started sessions (2026-12-06)

### Mirror skip proof + D2-UI-01 report

- **State:** finished. Its work is items 1 and 5 above. It deleted its mirrors after the 05:20 disk alert.

### Restyle Host and lobby, key binds, pause menu (stream ui_table)

It covers the game table, host setup, the lobby, Join, the pause menu and the Fix-it entry points.
- **Handoff:** `docs/qa/handoff/ui_table.md` has the details. That's the stream's files, the gate command for its
  private mirror `ui_table`, what landed today, each open item (what, where, done, next exact step, test, don't
  break), and what must not break.
- **Landed today, tests green:**
  - D2-UI-01: host setup and the lobby fit 1280 x 720.
  - The AI move preview path.
  - The DM's fight dice go to `Net.note_combat_roll`.
  - The docks follow the board's letterbox bands.
  - Fix-it in the Join box, the lobby and the pause menu (item 9).
  - UX audit P0 #3, #4, #8 (ui_table's part), #9 and #10; P1 #13, #19 (the HUD's movement left) and #27.
  - ui_feedback's `closed` handler.
  - Live roll cards, with the roll's outcome effect over the roller's token.
  - The Game Log skips `net.root` (no more "The table caught up." spam).
- **Top open item:** the AI preview's target ring. It needs a ring helper in the table stream's
  `game/table/overlay_view.gd`.
- **Waiting on others:**
  - cabin: test_app_boot's 'loaded' double-connect.
  - battle: fight sounds while the panel is closed.
  - table: #8, the DM panel's scrolling and names instead of raw ids.
  - phase1: setup_form's proper dropdown fix.
- **QA UI tour** (1080p, 1440p and 4K, each at 100 % and 150 %): ran at about 07:20 in the ui_table copy, after the
  powers parse error (fixed 06:45) and the disk freeze held it. The counts are in ui_table.md, item 3:
  - text and button clipping: 0 everywhere;
  - the toolbar's overflow: fixed;
  - still open: only the table's DM panel (#8, the table stream's) runs off the screen at 150 %.

### Graphics tab example pictures

Full text: `docs/qa/handoff/graphics_tab.md`. State as of 07:00.
- **Landed and verified** in a private copy (18 screenshot-harness checks at 1280 x 720, 1600 x 900 and
  1920 x 1080, with the unit suites passing):
  - `ui/screens/settings_graphics_tab.gd`: the "About this setting" card has its own column, so it stays in view at
    720; the pictures are sized to fit; the Enlarge dialog is capped by height; the matching preset gets a gold
    outline.
  - `ui/theme/segmented_control.gd`: `set_value` releases the other buttons, and the kept choice stays readable
    when the whole control is disabled.
  - `ui/theme/graphics_examples/examples.json` and 16 .webp pictures.
  - `core/settings/graphics_profile.gd`: Post Low keeps a thinner, coarser volumetric fog.
  - `tools/ui/capture_graphics_examples.gd`: an `--only=` filter.
  - `tests/unit/test_graphics_profile.gd`.
- **Open 1, QA #4: Resolution never reached the table's 3D.** Fixed and landed; one windowed check left.
  - `services/graphics_service.gd`'s new static `set_up_viewport` gives every viewport render scale = resolution
    ratio x FSR, times CinematicView's render gain, capped at native. `tests/unit/test_graphics_service.gd` (3)
    passes. Before, 1080p on a 4K monitor still drew the table at 4K. Now the SubViewport draws exactly the
    "Draws the table at W x H" size the Graphics tab shows, for every Resolution and FSR pair. Since CinematicView's
    native pixels (item 3, 06:29), that holds at any interface size too.
  - Next step: look at the real table, windowed. The DM tour (Open 2) prints `UX RENDER` lines with each
    SubViewport's 3D scale next to Graphics' render_scale.
  - Test: `tools/dev/mirror_test.sh <mirror> --filter=test_graphics_service`.
- **Open 2, QA's QO-UX: the DM + player first-time UX tour.** The harness is ready; it hasn't been run in a
  window yet.
  - It checks, as a first-time DM and a first-time player, at 1366 x 768 and 2560 x 1440:
    - the main menu;
    - the practice table with its tooltips, dice and pause menu;
    - host setup's tabs and the host prompts;
    - the lobby, and Join with a pasted invite, then Ready;
    - the table while the DM sets the scene, and after the reveal;
    - the DM's table: Start a fight, and pause;
    - Settings > Graphics and Controls.
    Each screen saves a screenshot and a list of every visible button. A script then counts unlabeled buttons,
    disabled buttons with no reason, tiny text and cut-off labels.
  - Where: shelved in `docs/qa/private/shelf/graphics_tab/ux_tour_kit/`. It's gitignored, and has a `.gdignore`.
    Its README.md has the exact steps, and the scripts read LANTERN_GODOT, LANTERN_PROJECT and LANTERN_MIRRORS.
    The mirror ux_tour was deleted at 06:51 for the disk freeze.
  - Done: the harness is typed and compiles. The headless host path is verified: it hosts a One-shot table and
    writes a real invite.
  - Next exact step: once the orchestrator lifts the freeze and QA says the screen is free:
    1. Build a private copy with assets, but without campaign/, assets/hq or anything *_8k*.
    2. Import it through `tools/qa/godot_import.ps1`.
    3. Follow steps 2-5 of the kit's README.
    4. Write the findings in `docs/qa/private/ux_tour_<time>.md` and send its name to QA and the orchestrator.
  - Test: each run prints a `UX SHOT` line per screen and `UX DONE` at the end; `ux_analyse.py` prints the counts.
  - Must not break:
    - no campaign/ in the copy;
    - separate profiles: ux_dm, ux_player and ux_host;
    - read `docs/qa/quiet_windows.json` first;
    - write temp files outside the project.
- **Open 3: the Graphics tab pictures at 75, 100 and 200 % interface size.** Not started. The kit's `_shots.gd`
  needs only a code copy, no art. When windows are allowed:
  1. Set display/ui_scale with ui_scale_auto off.
  2. Shoot the Graphics tab at 1280 x 720 and 1920 x 1080 at each size.
  3. Check that the picture box fits, the About card stays in view, Enlarge fits the window, and no segment label
     is clipped.
- **Open 4, QO-006: the Day 2 area walks.** Not started. The owner's answer on opening campaign/ is still pending
  in that session's own chat. The orchestrator and QA relayed that the protection is lifted (a project.json rule),
  but the session waits for the owner's own word. If yes:
  - follow QO-006 in `docs/qa/orders.json`;
  - write findings only in `docs/qa/private/area_walks_<area>.md`;
  - it needs an art copy with campaign/, so it also waits for the freeze to lift.
- **Must not break:**
  - Post Low keeps volumetric fog: fog_scale 0.6, fog_detail 0.67, never below a 64 x 48 grid. The test asserts it.
  - `SegmentedControl.set_value` uses the sibling release; `set_pressed_no_signal` alone leaves two buttons lit.
  - No CPUParticles2D in the UI. It stops drawing once FSR/TAA is on, an engine bug in Godot 4.7.2, and QA's gate
    checks for it.
  - A texture-baking SubViewport opts out of `set_up_viewport` with meta `gfx_ignore` = true.
    `game/dice/dice_face_sheet.gd:29` still needs it; QA routed that to the dice stream.

## Parked

- Night-scene PBR upgrade for the menu backdrop (parked by the orchestrator).
