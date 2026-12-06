# Handoff: Graphics tab (side session of ui_shell)

Format: docs/data/phases_11_15.json, "handoff_file_format". State as of 2026-12-06 06:56 (machine clock). The work tools are shelved
in `docs/qa/private/shelf/graphics_tab/ux_tour_kit/` (git-ignored; its README has the exact steps).

## Done and landed

Settings > Graphics "About this setting" explanations and example pictures. Verified in a private copy: 18
screenshot-harness checks at 1280 x 720, 1600 x 900 and 1920 x 1080, and the unit suites pass.

- `ui/screens/settings_graphics_tab.gd`:
  - the About card sits in its own column, so it stays in view at 720;
  - the pictures are sized to fit, and the Enlarge dialog is capped by height;
  - the matching preset gets a gold outline.
- `ui/theme/segmented_control.gd`: `set_value` releases the other buttons; the kept choice stays readable when the
  whole control is disabled.
- `ui/theme/graphics_examples/examples.json` and its 16 `.webp` pictures.
- `core/settings/graphics_profile.gd`: Post-processing Low keeps a thinner, coarser volumetric fog.
- `tools/ui/capture_graphics_examples.gd`: the `--only=` filter.
- `tests/unit/test_graphics_profile.gd`.

**Must not break:**
- Post Low keeps volumetric fog (`fog_scale` 0.6, `fog_detail` 0.67, never below a 64 x 48 grid); the test asserts it.
- `SegmentedControl.set_value` must release the siblings (`set_pressed_no_signal` alone leaves two buttons lit).
- No `CPUParticles2D` in the UI: in Godot 4.7.2 it stops drawing once FSR 2 or TAA is on (engine bug, "uniform_set
  is null"). QA's gate now checks for it.

## Open items

### 1. QA #4: the Resolution setting never reached the table's 3D (fixed and landed; one windowed check left)

- **What:** the main window got the Resolution ratio, but the SubViewports the 3D is drawn in (the table's
  CinematicView, the menu scene, the lobby stage, the dice tray) only got the FSR scale. So 1080p on a 4K monitor
  still drew the table at 4K, and with FSR Quality the Graphics tab said "Draws the table at 1280 x 720" while it
  drew 2560 x 1440.
- **Where:** `services/graphics_service.gd`, new static `set_up_viewport(vp, profile)`: every viewport gets
  `render_scale` (the resolution ratio times the FSR scale, times CinematicView's `render_gain`, capped at native).
  `apply_to_viewport` calls it. Test: `tests/unit/test_graphics_service.gd` (3 tests, real SubViewport, 15
  resolution x upscaler pairs).
- **Done:** fixed, tested headless, landed. Since 06:29 CinematicView sizes its SubViewport in real pixels at any
  interface size, so the caption's size also holds at 150 % (the ui_shell stream ran the test with both changes).
- **Next exact step:** look at the real table in a window. The DM tour (item 2) prints `UX RENDER` lines with
  each live SubViewport's 3D scale next to Graphics' `render_scale`; compare them, and watch the frame time.
- **How to test:** `tools/dev/mirror_test.sh <your mirror> --filter=test_graphics_service`.
- **Must not break:**
  - Any SubViewport that bakes a texture at a fixed pixel size opts out with meta `gfx_ignore` = true.
    `game/dice/dice_face_sheet.gd:29` still needs it (QA routed it to the dice stream).
  - The tab's "Draws the table at W x H" caption reads `render_size`; keep it and the real draw size the same.

### 2. DM + player first-time UX tour (QA's QO-UX; harness ready, not yet run in a window)

- **What:** as a first-time DM and a first-time player, at 1366 x 768 and 2560 x 1440, the tour visits:
  - the main menu;
  - the practice table, with HUD tooltips, dice and the pause menu;
  - every host setup tab and both host prompts;
  - the lobby, empty and with a player;
  - joining with a pasted invite, and Ready;
  - the player's table while the DM sets the scene and after the reveal;
  - the DM table, with Start a fight and the pause menu;
  - Settings > Graphics and Controls.

  Each screen saves a screenshot and a list of every visible button (text, tooltip, size, disabled). A script then
  counts unlabeled buttons, disabled buttons that give no reason, tiny text and cut-off labels.
- **Where:** `docs/qa/private/shelf/graphics_tab/ux_tour_kit/` (`_ux_tour.gd` / `.tscn`, `ux_run.sh`,
  `ux_analyse.py`, README). The private copy it ran in, `ux_tour`, was deleted at 06:51 for the disk freeze.
- **Done:**
  - the harness is written (typed GDScript) and compiles;
  - the headless host path is verified: it hosts a One-shot table and writes a real invite that the windowed player
    pastes in.
- **Next exact step:** after the orchestrator lifts the disk freeze AND QA says the screen is free:
  1. build a private copy WITH assets (no `campaign/`, no `assets/hq`, no `*_8k*`);
  2. import it through `tools/qa/godot_import.ps1`;
  3. follow the kit README, steps 2-5.

  Findings go in `docs/qa/private/ux_tour_<time>.md` (numbers, screens and file names only); send the file name to
  QA and the orchestrator.
- **How to test:** each run prints a `UX SHOT` line per screen and `UX DONE` at the end; `ux_analyse.py` prints
  the counts.
- **Must not break:**
  - no `campaign/` in the copy;
  - separate profiles (`ux_dm`, `ux_player`, `ux_host`) so runs don't share settings or crash markers;
  - read `docs/qa/quiet_windows.json` before opening a window;
  - write temporary files outside the project, then move them in.

### 3. Graphics tab pictures at 75 / 100 / 200 % UI scale (not started)

- **Where:** `ux_tour_kit/_shots.gd` (the Graphics tab screenshot checks) and `shots.sh`. A code-only private copy
  is enough; no art needed.
- **Next exact step:** when windows are allowed, set `display/ui_scale` with `ui_scale_auto` off, then shoot the
  Graphics tab at 1280 x 720 and 1920 x 1080 at each scale.
- **How to test:** the harness prints `CHECK` lines. Look for:
  - the picture box fits its column;
  - the About card stays in view;
  - Enlarge fits the window;
  - no segment label is clipped.

### 4. QO-006: Day 2 area walks (not started)

- **State:** the owner's answer, in the graphics session's own chat, on whether it may open `campaign/` is still
  pending. The orchestrator and QA relayed that the dev spoiler protection is lifted (`docs/data/project.json`), but
  that session waits for the owner's own word because the owner plays in the campaign.
- **Next exact step if yes:** QO-006 in `docs/qa/orders.json`. It needs a private copy with the art and
  `campaign/`, so it also waits for the disk freeze to lift. Findings go only in
  `docs/qa/private/area_walks_<area>.md`.

## Routed elsewhere (not this stream's files)

- `game/dice/cards/dice_roll_cards.gd`: parse errors at 04:41 (mid-edit), sent to the dice stream via QA.
- Puddles change shape with the render resolution: sent to the world stream via QA.
