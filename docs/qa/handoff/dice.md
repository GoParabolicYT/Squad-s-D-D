# Dice stream handoff (stop of 2026-12-06 08:00)

Stream: dice (D2-SYS-31 live-table tray, D2-SYS-32 roll log, phase 12 P0 dice look items, phase 12 P1 outcome
effects with feel and ui_table). The roll-card helper has its own file (`dice_cards.md`), the feel helper
`feel.md`, the dice-board helper section 4 of `looks.md`.

## State at the stop

Landed and tested (mirror runs of `test_app_boot.gd|test_dice`: 07:25 129 passed / 1 failed; 07:36 128 passed / 2 failed, both explained in item 5):

- **3D tray at the live table** (D2-SYS-31): `DiceTrayOverlay.attach(dice_tray_slot)` (ui_table wired it). Every
  roll at the table is thrown in one shared tray in lanes (1 / 2 / 2x2 / 4x2). The hidden physics run streams with
  a 1.1 s delay while the dice rattle in a glass cup, then the replay follows it (no `Engine.time_scale`). The
  per-throw seed is the hash of the receipt commitment, so every screen sees the same throw. The DM's hidden rolls
  show to players as a DM-screen rattle, with no numbers.
- **Roll log** (D2-SYS-32): `DiceRollLog` (data), `DiceRollLogView` (cards, player filter, receipt toggle with
  `DiceFairness.verify`), `RollLogPanel` (DM command center slot `roll_log`). Secret rolls are DM-only; the leak test
  is in `tests/unit/test_dice_table.gd` (unique markers "LEAKED" / "Secret ambush" never reach a player view).
- **Outcome effects** (P1): `DiceTray.outcome_revealed(roller_id, outcome, dice)` with `DiceTrayOverlay.outcome_of`
  (crit, fumble, success/fail vs DC, death saves, max damage, requested, in_combat); cue ids `roll.success`,
  `roll.fail`, `roll.nat20`, `roll.nat1` go to DiceFeel (feel's stream).
- **Fixes**: hidden rolls carry no numbers or label for players; "Parameter material is null" (procedural surface
  material); worker-thread `connect()` in the cache exit hooks (deferred connect off the main thread, in
  die_visual / dice_glyphs / dice_fx / dice_pack_library / dice_board); shared materials per look (instance
  uniforms), shared collision shapes, cached tag font (throw hitch, item 4); glyph speckle at grazing angles
  (`textureGrad`, glyph normal outside the branch); DM-only glow (`allow_glow` instance uniform, `pattern_glow`).

Mirror: `$TEMP/lantern_mirrors/dice` (lean: no `assets/`; the pack GLBs under `assets/dice/` were copied in by
hand, so pack tests run there). Test command from the repo root:

    bash tools/dev/mirror_test.sh dice --filter="test_app_boot.gd|test_dice"

Contact-sheet tool (every face of every die, face-on, one PNG per set):

    bash tools/dev/mirror_test.sh dice --scene=res://game/dice/dice_face_sheet.tscn -- --render <absolute folder> [--only <id>[,<id>...]]

Live-table demo with frame captures: `res://game/dice/dice_table_demo.tscn -- [--player] [--render <folder>]`.

## Do not break

- No `Engine.time_scale` anywhere in the dice: the tray streams in real time (other systems share the clock).
- A hidden entry a viewer may not see carries `result {}`, `total 0`, `faces []` and no label
  (`DiceTableFeed`, `DiceRollLog.add`). Keep the unique-marker leak test passing.
- Only the DM's dice glow (`allow_glow` per instance; player sets get `pattern_glow 0`). The DM's set keeps its
  lit-fire numbers.
- Locked lighting: the owner chose the second-to-last dice box test shot; it is stored in
  `game/dice/data/dice_board.json` (board helper). Do not retune it.
- Static resource caches clear on `tree_exiting`; connect that signal only on the main thread (see
  `DieVisual._hook_exit`). Shared materials are shared: change per-die looks through instance uniforms, never by
  editing a cached material.
- Same throw on every screen: the seed comes from the receipt commitment; do not add local randomness to the replay.

---

## 1. P0 numbers clip into the die (procedural dice)

- **What**: on some faces the number runs past the flat face onto the bevel and is cut off or bent (owner: "numbers
  clip into the die"). Worst on d10/d100 kites and d4 corners; two-digit d20 labels sit close to the edges.
- **Where**: `game/dice/die_geometry.gd` `build_mesh`: the glyph square is centred on the face's vertex centroid,
  sized `_inradius(pts, center) * GLYPH_SCALE[kind]` (0.92 for two digits), standing toward `text_up`. Nothing checks
  that the ink fits the inset polygon. Atlas: `game/dice/dice_glyphs.gd` (`build_image`, `cell_of`).
- **Done**: contact sheets for every set, before the fixes: `docs/qa/dice/2026-12-06/faces/b01_*.jpg` .. (36
  sheets) plus crops. Speckle fix (item 2) landed.
- **Next exact step**: in `dice_glyphs.gd` record each cell's ink rectangle (min/max of alpha > 0.5 in glyph-square
  units) while building the atlas. In `build_mesh`, replace the fixed size by a fit: the largest size for which the
  4 corners of the label's ink rectangle (plus a 6 % margin) lie inside the inset polygon `pts` (2D test in the face
  plane), searching the centre along `up` (1D, ±25 % of the inradius) to use kite/triangle space. Keep
  `GLYPH_SCALE` as the upper cap so the look does not grow.
- **Test to add** (`tests/unit/test_dice_glyphs.gd`, new): for every kind and every face, the ink rectangle's
  corners lie inside the face polygon with the margin, and the glyph lies in the face plane (offset 0 for
  procedural). Then re-render the sheets and save `after_*.jpg` next to the before ones.
- **Packs**: the pack models' numbers are their own geometry and texture; the fit does not apply. See item 3.

## 2. P0 flickering / glitching textures

- **Done**: the glyph speckle at angles and edge shimmer: glyphs are sampled branch-free with `textureGrad`
  (`game/dice/shaders/dice_common.gdshaderinc` `glyph_field`); the glyph normal is computed outside the style branch
  (`dice_body.gdshader`). Procedural sets render clean (`after_crop_frost_crystal.jpg`). Shared materials, so no
  per-die material churn.
- **Tried and reverted**: lifting pack "numbers" surfaces with `grow` (0.04 mm) to stop a suspected z-fight. The
  after sheet (`faces/after_crop_dm_emberfire.jpg` vs `before_crop_dm_emberfire.jpg`) is unchanged: the orange
  speckle around the Emberfire digits is not depth fighting. It is most likely painted into the pack's number
  texture or comes from its alpha edge. Check it by viewing the extracted number texture under `assets/dice/`.
- **Next exact step**: (a) open the Emberfire number texture and the Numbers material (alpha mode, mipmaps): if the
  speckle is in the texture, set alpha scissor 0.5 with alpha antialiasing on that material in
  `DiceStyle.tweak_model_material` (role "numbers"); (b) gem/clear dice: give the transparent body
  `render_priority` below the numbers and enable `depth_draw_always` so sorting cannot swap while tumbling; (c) the
  tray viewport: check TAA/FSR ghosting on fast dice with the demo's `--render` frames (mid_throw shots) and turn
  TAA off for the tray's SubViewport if it ghosts (`DiceTrayOverlay` builds it).
- **Test to add**: a frame-sequence check (`dice_face_sheet` or the demo rendering 30 frames of one slowly turning
  die): per-pixel temporal variance inside the die's mask below a threshold; fails on z-fighting and shimmer.

## 3. P0 missing parts / see-through dice

- **What**: the owner sees the floor through parts of some dice. The face sheets show light dashed lines along
  some triangle edges on pack dice (Emberfire d8/d12/d20, also in the after sheets). These are the likely see-through
  seams (cracks between triangles or back faces culled where normals flip).
- **Where**: pack GLBs under `assets/dice/` (data in `game/dice/data/packs/*.json`), loaded by
  `game/dice/dice_pack_library.gd`; procedural meshes in `die_geometry.gd` (closed by construction: faces, edge
  bevels and corner fans).
- **Next exact step**: write `tools/qa/glb_closed_check.py` (pattern: `tools/qa/glb_double_sided.py`, run with the
  isolated Python `-I`; the GLBs are untrusted data) that welds vertices by position (1e-5) per die mesh and
  reports boundary edges (edges used by one triangle) and flipped triangles. Repair: weld, or set
  `doubleSided` on the body material if the holes are in inner faces only. Pull (hide from the picker in
  `DicePackLibrary`) any pack that cannot be repaired.
- **Test to add**: a GDScript test that loads each pack die mesh and asserts no boundary edges after welding
  (same check in-engine), and a render of 26 directions (6 faces, 12 edges, 8 corners) plus a 60-frame roll
  per pack into `docs/qa/dice/<date>/closed/`.

## 4. Throw hitch (250-450 ms per 24-dice throw)

- **Done**: shared materials per look, shared collision shapes, cached mesh/hull, cached tag font.
- **Not done**: no timing proof after the change.
- **Next exact step**: run `res://game/dice/board_demo.tscn -- --perf --rolling --frames 1200` (board helper's
  tool) and the table demo (prints "frame time with the tray open"); if a throw still spikes over 50 ms, pool
  `DieVisual` nodes per (kind, set) in `DiceTray` instead of `new()`/`queue_free()` each throw.

## 5. Two known test failures in the dice mirror (neither is a product bug)

- Final run 07:36 (`test_app_boot.gd|test_dice`): 128 passed, 2 failed. The segfault after the summary is the
  known engine shutdown crash.
- `test_dice_board::test_nothing_floats`: background props base -0.46/-0.30 when `assets/` is missing (lean
  mirror). The board helper reports 12/12 with assets. Its unfinished `dice_board.gd` edit is described in
  `looks.md` section 4. Fix: skip props whose model did not load, or make the test skip when assets are absent.
- `test_dice_cards::test_nothing_is_left_behind` (roll-card helper's test): "every node freed: expected 16 but
  got 15". The count went DOWN: a node left by an earlier test file was freed during this test, so this is not a
  leak. It passes alone (`--filter="test_dice_cards"`: 17/17, 07:37) and passed in the 07:25 full run. Fix:
  wait more frames before taking the baseline, or count only nodes under the test's own `host`.

## 6. Integration lines (state at 07:43, from the orchestrator)

- Done: `RollLogPanel` replaces the reserved `roll_log` slot in `DmPanelRegistry._ensure_builtins` (same id, so
  saved layouts keep it; test_session_ui passes).
- Done: `.gitignore` keeps `assets/dice/**/*.png|jpg|webp` and their `.import` files out of git.
- With ui_table: `DiceRequestCard.attach_requests(hud)` in `game_table_screen.gd`. It lands only if verified before
  08:00; otherwise it is in `ui_table.md`.
- Open: audio ids the dice emit but no sound exists for yet: `dice.shake`, `dice.cup`, `dice.land.*`,
  `dice.max`, `roll.success`, `roll.fail`.

## 7. Smaller look items

- sea_glass numbers are nearly invisible (ink too close to the body colour): raise ink contrast or add the outline
  style in its preset.
- Procedural ivory numbers are small and low-contrast at table distance (`audit_table_distance.jpg`).
- One report of a "garbled d20 18" (two-digit labels on the d20 near the edge): item 1's fit should cover it;
  check on the after sheets.
- Cup and trajectory: the cup is a tween rattle, not physics; the dice swap to their result rotation at the
  replay frame with the highest spin. On very short throws the swap can be visible; raise `stream.swap_spin` in
  `dice_physics.json` only after checking the demo frames.

## 8. Mirror cleanup

- The dice stream's mirror (`dice`) is still needed for the items above. Its stale imports were deleted at
  07:38 (41 files, 0.1 GB) with `python -I tools/perf/mirror_stale_imports.py <mirror> --delete` (only with Godot
  not running in that mirror).
- `dicepacks` (2.26 GB, untouched since 23:09) is a finished helper's copy: it holds only files Godot regenerates
  on import (textures extracted from the pack GLBs) and old copies of files since removed from the repo. Delete it
  once the owner says yes. `dicecards` (0.13 GB) was last used at 07:13 by the roll-card helper: ask that stream
  first.
