# Handoff: stream ui_shell

Kept current while the stream works (format: docs/data/phases_11_15.json, "handoff_file_format"). State as of
2026-12-06 05:05.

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

- **State:** timed, at 20.3 s from launch to a hosted lobby in 3 clicks (2.3 s of it after the menu). The main menu
  fits since 03:49: it needed 774 px tall with Continue, and now has margins of 16 above and below, tiles 72 tall,
  and one gap removed. Two screens still don't fit, which clips them at 1366 x 768:
  - Host setup needs 1420 wide. In `ui/widgets/setup_form.gd` (the "choice" case), the OptionButton sizes itself to
    the selected option's long text. Fix: `clip_text`, an ellipsis, and the full text in the tooltip. Routed to
    phase1; not landed at 05:05.
  - Lobby needs 1353 wide. In `ui/widgets/hero_select.gd` the intro text sits beside the cast tools (553). Its
    minimum also follows the window (2677 at 4K). Routed to the table/UI helper.
  - Since 04:21 `main_menu.gd` holds the cabin backdrop, and Host and Join glide to its table before the screen
    changes. The 20.3 s was measured before that.
- **Next step:** once both fixes land, sync a mirror and run the probe headless (above). Then run it windowed
  outside the QA quiet window to re-time the path with the cabin glide.
- **Test:** the probe shows no `TOO_BIG` or `OFFSCREEN` lines; test_ui_chrome and test_app_boot pass (15/15 and 5/5
  after the menu change).
- **Must not break:** the 1280 x 720 room. With Continue showing, the menu column has about 6 px of height to
  spare, so a new menu row needs something else to give.

### 2. Owner's decision: hosting in 2 clicks

- **State:** proposal only, in the orchestrator's morning report. The third click is the story question asked once
  per session. It could become an inline story choice on the host screen.
- **Next step:** wait for the owner.

### 3. Cinematic bars: look at each screen

- **State:** `ui/widgets/cinematic_view.gd` (CinematicView) and the setting graphics/cinematic_bars (On by default)
  are done; test_cinematic_view passes 8/8. Tickets T1-T4 have landed: table_screen.gd, table_camera.gd,
  table_controller.gd, table_view.gd, overland_screen.gd, cabin_backdrop.gd and cabin_scene.gd all use it. No one in
  ui_shell has looked at the screens yet.
- **Next step:** the check list at the end of `docs/qa/private/tickets/cinematic_bars.md`:
  - screenshots at 1366 x 768 and 1920 x 1080 with the bars On and Off;
  - click near the top and bottom of the band;
  - toggle the setting live.
  Do it windowed, outside the QA quiet window.
- **Must not break:** a camera that keeps writing its fov writes `CinematicView.lens_fov(cam, vertical_degrees)`,
  and code that turns the fov into pixels uses `CinematicView.fov_span(cam)`. Anything else frames wrong inside
  the band.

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
  - Never edit the script in place while it may be running: write a new file and `mv` it over.

## Parked

- Night-scene PBR upgrade for the menu backdrop (parked by the orchestrator).
