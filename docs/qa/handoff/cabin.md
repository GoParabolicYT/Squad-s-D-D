# Handoff: cabin (the main-menu hunting cabin, ui/theme/cabin/)

Written 2026-12-06 before the 08:00 stop. The spec is docs/data/cabin_spec.json (phases_11_15 phase 11, P0). The audit, with renders, the listening pass and perf, is in **docs/qa/cabin/2026-12-06/audit.md** (plus listen.md).

## How to test

- **Tests:** `bash tools/dev/mirror_test.sh cabin --with=assets,world --filter=test_cabin` runs test_cabin (15 tests), test_cabin_grounding (1) and test_cabin_tavern (2): 18 tests.
  - test_cabin and test_cabin_grounding were green at 06:14, 06:49, 07:22 and 07:33; test_cabin_tavern was green at 07:31 and 07:33. The final run is under "State at the stop".
- **The publish gate's boot test:** `timeout 900 bash tools/dev/mirror_test.sh cabin --with=assets,world,showcase --filter=test_app_boot.gd` passed 5/5 at 06:52, with no hang. Godot then exits with code 139, a segfault after the summary that other streams see too.
- **Look:** `godot --path <copy> res://ui/theme/cabin/cabin_demo.tscn -- --shot <abs dir> --tiers high,low --sizes 2560x1440`. Other modes:
  - `--perf [--size WxH] [--fsr]` measures frame times; `--fsr` renders through FSR 2.2 at Quality.
  - `--menu --shot <dir>` shoots the real main menu over the cabin.
  - `--listen <dir> --seconds 60` is the listening pass; run it under `--write-movie`.

## What landed tonight (04:30–07:30)

**The spec pass: new and changed parts**
- **ui/theme/cabin/cabin_life.gd** (new, class CabinLife). It builds:
  - the plank door, with a lantern on a hook beside it (a warm light on the dark left wall);
  - the peg rail with the bow, the quiver and a knitted scarf;
  - the chopping stump with the axe bitten into it;
  - snowshoes, and dried herb bundles from the tie beam;
  - the kettle on a crane over the fire, and a coffee pot on the hearth stones, both steaming;
  - a soot decal on the lintel, and a fur throw and a leather jacket over two chairs;
  - the rule book, a carved plate with rolls and a croissant, and a bowl of pears;
  - cup-ring and wax-drip decals on the table;
  - heat shimmer over every flame and the fire, and dust motes in the moonbeam (High and above).
  - On High it also gives shadows to the 2 board candles nearest the map. dice_board.json is locked and casts candle shadows only on Ultra.
- **cabin_table.gd:**
  - a leather dice tray at each friend's place;
  - painted minis on the board;
  - a chipped mug rim.
- **cabin_outside.gd:**
  - `GlassGlint` cards (shaders/cabin_glint.gdshader) catch the circle's glow in the window glass and flicker with it.
  - `_autumn_trees()` exists but is not called. In the audit render the oaks hid the mountains and castle, and on High they read grey.
- **cabin_sound.gd:**
  - synthesized cabin and chair creaks and log shifts (several takes each);
  - an accent scheduler (page, mug, dice, creaks, log shift, a rare distant wolf), never the same twice in a row;
  - three owl takes.
- **cabin_scene.gd:**
  - The pointer lean is gone; the view only breathes.
  - The glide takes 1.6 s.
  - The build has 7 steps.
- **cabin_decor.gd:** the boots moved to the door.
- **cabin_demo.gd:** added the `--listen` mode, and `--fsr` for perf.

**P0 fixes from the orchestrator**
- **cabin_kit.texture_path** (06:02): an untyped array assigned to Array[String] made every cabin texture fail between about 04:40 and 06:02.
- **The `loaded` double-connect** (06:15): a glide asked for before the cabin is built is kept as one pending request, and the latest wins.
- **The boot hang** (06:50):
  - Nothing in the cabin runs on a worker thread or waits on one any more. The dice warm-up and the night view are now built on the main thread.
  - Files still load on the engine's threaded loader, which is polled. After the 20 s cap, a file that is still loading is left out (`CabinKit.give_up`) rather than loaded with a blocking call.
  - The owl and creak synthesis is the only worker left. It is pure sample math into its own RefCounted box and is never waited on.

**Assets**
- I wrote 34 sidecars for tonight's Poly Haven downloads (assets/hq/polyhaven/*/asset.json):
  - 31 at 2K for the tavern;
  - 5 at 4K for the table: croissant, hamburger_buns, food_pears_asian_01, and wooden_bowl_01 and carved_wooden_plate at both 2K and 4K.
- I added `assets/cabin/tavern` and `game/env/props` to used_in in the reused cabin sidecars. The env_props ones are wooden_crate_01, treasure_chest, Lantern_01, rough_wood, stacked_stone_wall, bark_brown_02, wool_boucle and forest_leaves_02.
- **Two downloads are unused:** WoodenChair_01 and painted_wooden_shelves (2K; their used_in is []). Use them or delete them.

## State at the stop

- **Final test run** (07:33 copy of ROOT, everything as landed, the tavern catalog included): `--with=assets,world,showcase "--filter=test_cabin|test_env|test_app_boot.gd|test_dice_cards"` passed 77, failed 0, in 137 s. Godot then exited 139, the known segfault after the summary.
- The audit marks every must ✅ except C03 and C15, which are 🟡. The reasons are in audit.md.
- **Perf** (RTX 4070, shared PC, 1440p):

| Mode | View | fps | GPU (ms) |
|---|---|---|---|
| FSR 2.2 Quality, High | room | 102.9 | 8.3 |
| FSR 2.2 Quality, High | table | 85.3 | 10.5 |
| Native, High | room | 64.5 | 14.1 |
| Native, High | table | 45.9 | 20.5 |

  - VRAM is 4.2 GB.
  - The first build on High takes 13 s, with a longest frame of 5.6 s.

## Open items, most important first

1. **The sleeping pet (spec D2 and motion), not done.**
   - It needs one bespoke model, a curled dog or cat by the fire with a breathing loop: Meshy, or Sketchfab through the Blender MCP.
   - The shared Blender held another stream's monster all night (monster_25, then monster_26), so it was never free.
   - Place it on the fur rug in front of the hearth (cabin_decor `_fireside`) and scale its chest along one axis for breathing.
2. **The load hitch.** With nothing on worker threads, the dice board step (about 5 s on a cold first run on this busy PC, 1 s after) and the night view (about 1.3 s) are long main-thread frames while the cabin loads behind the menu.
   - Proper fix, part 1: the dice stream offers a resources-only warm-up (meshes and hulls, no nodes, no connect) that is safe on a worker.
   - Part 2: MenuScene3D (ui/theme/menu_scene_3d.gd) builds over several frames.
3. **The 8 GB GPU budget is unproven.** The table view needs 10.5 ms of GPU on a 4070 with FSR, so it is borderline on a 4060-class card.
   - Measure on the target card.
   - SDFGI on High (the spec's GI line) would cost more; it is on Ultra only.
4. **Coats on hooks.** Only a scarf hangs on the peg rail; a coat needs a cloth model. The boots are clean, not muddy (a mud decal would do).
5. **Autumn trees outside.** Place the oaks so they frame the side panes only and stay clear of the mountains under the circle. Fix their grey look in the High haze (OUTSIDE_LAYER light, or the haze volume). `_autumn_trees()` is ready.
6. **The menu framing shot (T4).** `cabin_demo --menu` draws the menu about 2x too big in its SubViewport.
   - ui/widgets/cinematic_view.gd:233 (since 06:29) uses the root window's `content_scale_factor`.
   - It is probably harness-only, but the framing hasn't been seen in the real window. ui_shell owns the widget.
7. **The mix is quiet:** about -40 dBFS RMS over the listening minute. The audio stream should give it a real listen (the WAV path is in listen.md).
8. **The tavern, inn and home catalog: LANDED at 07:32.**
   - **What landed:**
     - `game/env/data/props_tavern.json`: 29 kinds, 64 variants, with no kind overlapping buildings, nature or props;
     - the scenes in `assets/cabin/tavern/*.tscn`;
     - the test `tests/unit/test_cabin_tavern.gd` (2 tests).
   - **Verified** in my copy with the catalog and test in place, before copying them to ROOT: `--filter=test_env|test_cabin_tavern|test_dice_cards` passed 56, failed 0.
   - **How to regenerate:**
     - The scenes come from the cabin stream's scratch tool, `tavern/tools/make_tavern.py <ROOT>`. It writes the scenes and a staged copy of the catalog to `assets/cabin/tavern/props_tavern.json`. Copy that file over `game/env/data/props_tavern.json` after a green test.
     - The tool isn't in the repo. If someone else takes this over, move it into tools/.
   - **Fixed tonight:**
     - the test placed its colliders under the 10x holder, so they were scaled twice and nothing was hit but the floor;
     - the 4K cap now looks at the short side (Poly Haven's 4K wool_boucle is 4096x5076);
     - blankets now sit inside the mattress edge;
     - the wool now rests in its basket;
     - spit, cradle and spinning-wheel sizes are declared as built;
     - footprint_m is the model's own size where it is bigger than its cells, so EnvLibrary scales it down to fit.
   - **Not done:** no game code places these kinds yet; `EnvLibrary.build(kind, {"footprint_m": ...})` builds any of them.
