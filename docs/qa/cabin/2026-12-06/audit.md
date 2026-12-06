# Cabin audit against docs/data/cabin_spec.json, 2026-12-06 (cabin stream)

This audit checks every line of the spec against a render and the listening pass, following the spec's `audit.how`.

**How it was made**
- The renders come from `ui/theme/cabin/cabin_demo.tscn -- --shot <dir> --tiers high,low --sizes 2560x1440`, run in the cabin test copy at 07:27 with the code as landed (the first audit render, at 06:59, found the problems fixed since: oaks hiding the mountains, the rule book through a mug, herbs as black pods across the window, a dim door lantern).
- That run used the full assets and world, on an RTX 4070 that eight other Godot runs were sharing.
- The 1440p PNGs are saved here as JPGs (quality 88). The `crop_*` files are cut from the full-size High renders.
- The perf figures come from `-- --perf --size 2560x1440 --fsr`, which renders through FSR 2.2 at Quality.
- The listening pass came from `-- --listen <dir> --seconds 60`, recorded by Movie Maker into a WAV and listen.json. See "Listening pass" below.

**Files**

| View | High | Low |
|---|---|---|
| POV (the menu's set view) | `high_2560x1440_room.jpg` | `low_2560x1440_room.jpg` |
| Middle of the glide | `high_2560x1440_glide.jpg` | `low_2560x1440_glide.jpg` |
| Table (after Join/Host) | `high_2560x1440_table.jpg` | `low_2560x1440_table.jpg` |

Crops: `crop_window.jpg` (emblem, mountains, castle), `crop_hearth.jpg`, `crop_door_corner.jpg`, `crop_table_from_room.jpg`, `crop_board.jpg`, `crop_table_snacks.jpg`.

**Marks:** ✅ there and checked in a render or the listening log · 🟡 there but short of the line · ❌ missing.

## Musts (the owner's own words)

| Id | Line | Mark | Evidence and notes |
|---|---|---|---|
| C01 | Cozy log cabin in the woods, cold autumn night; one set POV, no free look until Join/Host | ✅ | room shots. The pointer lean was removed, so the camera only breathes. test_cabin `test_the_view_is_set_and_only_breathes` covers this. |
| C02 | The table is THE dice-screen table: same table model, candles, dice box | ✅ | table shots. The cabin builds `DiceBoard` from game/dice/data/dice_board.json, which is the dice screen's own board, lights and box. |
| C03 | Lit candles: own warm flickering light, soft shadows, wax drips, sway, heat shimmer | 🟡 | Flames, sway and flicker are visible in the table shots. Wax-drip decals sit at each candle. Heat-shimmer cards are on High and above. **Soft shadows:** dice_board.json is locked and only casts candle shadows on Ultra. On High the cabin adds shadows to the 2 candles nearest the map. |
| C04 | A great big window in the POV | ✅ | room shots, centre |
| C05 | The emblem outside, flickering campfire-like glow | ✅ | `crop_window.jpg`. CircleGlow flickers with a warm shift, and its glow is now caught in the glass (see L4). |
| C06 | Mountains in the distance, below the symbol | ✅ | `crop_window.jpg` shows layered ridges under the circle. The autumn oaks were turned off after the 06:59 render, because they hid these ridges. |
| C07 | The castle still shining its light | ✅ | `crop_window.jpg`, right of centre: lit windows on the hill and a beacon. It is small at this distance. |
| C08 | Join/Host glides the camera to the table; Bus.go when it settles | ✅ | The glide takes 1.6 s, eased, and is shown in the glide shots. The main menu connects `arrived` to `Bus.go`. test_cabin covers the glide time. A glide asked for before the cabin finishes building now waits on a single connection (fixed 06:15). |
| C09 | Dice box, candles, a board game of the whole (public) map, dice visible, sheets, pencils, minis, rule book, snacks | ✅ | `high_2560x1440_table.jpg`, `crop_board.jpg`, `crop_table_snacks.jpg`. Everything on the list is there: four minis plus one big one, a dice tray with dice at each friend's place, sheets with pencils, and the rule book by the DM screen. The snacks are a carved plate with rolls and a croissant, and a bowl of pears. The rule book was moved off a mug it overlapped in the 06:59 render. |
| C10 | Crickets outside, from the window side | ✅ | `Crickets` plays amb.forest_night from 6 m beyond the window, muffled at 2.6 kHz. See the listening log. |
| C11 | A distant faint owl, now and then, never on a fixed loop | ✅ | Three synthesized takes, spaced a random 16–42 s apart, played far down the slope. |
| C12 | The game's music from a real radio in the room: positional, muffled across the room, speaker colour | ✅ | The radio sits on the mantel (`crop_hearth.jpg`, lit dial) and follows the music director. test_cabin `test_the_radio_takes_the_music_and_gives_it_back` covers it. |
| C13 | Fireplace firelight: a warm, welcoming, flickering hue across the cabin, plus the candles' local light | ✅ | room shots: the hearth glow fills the right half and the beams. The candle pool sits on the table. |
| C14 | Coffee in the cabin and at the table; a creamy liquid shader in close-up | ✅ | Steaming mugs appear in the room and table shots. cabin_coffee.gdshader draws the crema swirl, meniscus, rim bubbles and steam. One mug has a chipped rim. |
| C15 | All the detail, atmosphere, sound and life for a cozy D&D night | 🟡 | Most of it is in: dust motes in the moonbeam, heat shimmer, steam from the cups, kettle and coffee pot, sparks, sound accents, hunting gear and the friends' traces. **Missing:** the sleeping pet (see D2). |

## Detail: lighting

| Line | Mark | Notes |
|---|---|---|
| Fire key 1800–2000 K, layered flicker, shadows, warm bounce on logs and beams (SDFGI or baked GI) | 🟡 | The flicker and shadows are in, and SSIL gives the bounce on High. **SDFGI runs on Ultra only.** It is not yet measured on High against the 1440p budget (see Perf). |
| Candles 1900 K, small range, soft shadows, out of step; the table is the warmest pool | 🟡 | The table is the warmest pool in the shots. Candle shadows are as in C03. |
| Moonlight cool blue through the window, frame shadows on the boards, faint shafts with dust motes | ✅ | Moonlight is a SpotLight with shadows. DustMotes (High) sit in the moonbeam. The shafts are faint by design. |
| Emblem's own flicker, reflected softly in the glass | ✅ | **New:** `GlassGlint` cards (cabin_glint.gdshader) give an additive halo around the circle's direction on each pane, smeared by the wavy glass. It is stronger in the frost and follows the circle light's flicker. The effect is subtle: it reads as glow on old glass, not as a mirror image. |
| Volumetric fog: a thin warm haze near the fire and ceiling; a cold mist outside | 🟡 | The warm haze is on High (visible in the room shots). Outside, the night picture's own haze stands in for a separate cold mist. |
| AgX, bloom on flames only, SSAO and SSIL for contact shadows | ✅ | AgX, glow above an HDR threshold of 1.0, SSAO (not on Low), SSIL (High+) |

## Detail: materials

| Line | Mark | Notes |
|---|---|---|
| Log walls and beams: bark-stripped pine, cracks and chinking, 4K PBR | ✅ | Poly Haven 4K sets |
| Wide worn floorboards; braided or hide rug at the hearth | ✅ | dark_wooden_planks 4K. The fur rug is a shell-fur shader. |
| Stone fireplace, soot on the lintel, mantel, iron grate, embers and ash | ✅ | **New:** a soot decal on the lintel. Everything else on the line was already there. |
| Window: wavy glass, frost in the corners, condensation at the bottom | 🟡 | Frost and condensation are in. The waves bend reflections only, not the view through the glass. Screen-space refraction would hide the transparent things behind the glass. |
| Table: heavy oak, worn edges, ring stains, wax drips | ✅ | **New:** CupRing and WaxDrip decals, which affect the table layer only. |
| Mugs: glazed stoneware or enamel, a chip on one rim | ✅ | |

## Detail: dressing

| Line | Mark | Notes |
|---|---|---|
| Hunting shack: antlers over the hearth, bow and quiver on pegs, snowshoes, a lantern from a beam, fur throw on a chair, stacked firewood, axe in a stump by the door, coats and scarves on hooks, muddy boots by the door | 🟡 | All of these are in except a coat on a hook. **New:** the peg rail with the bow, quiver and a knitted scarf, the snowshoes, the stump with the axe bitten into it (`crop_door_corner.jpg`), the boots moved to the door, and a lantern on a hook by the door. **Missing:** a coat on a hook; a leather jacket hangs over a chair instead (D3). The boots are Poly Haven's clean rubber boots, not muddy ones. The peg rail is just outside the POV frame. |
| Cozy life: a sleeping dog or cat by the fire (breathing), kettle on a hook, coffee pot on the hearth stones, shelf of books and jars, dried herbs and autumn leaves | 🟡 | **New:** the kettle on a crane over the fire, the coffee pot steaming on the hearth stones, and dried herb bundles from the tie beam. The herbs were moved off the window at 07:06, because against the bright glass they read as black pods. **Missing:** the sleeping pet. It needs a bespoke model (Meshy or Sketchfab through Blender), and the shared Blender was in use by another stream all night. |
| Players' traces: chairs pulled out, jackets over chair backs, half-finished snacks, a dice tray per seat, the DM screen at one end | ✅ | **New:** Drape (fur throw) and a leather jacket on two chairs, the snacks, and a dice tray at each friend's place |

## Detail: outside

| Line | Mark | Notes |
|---|---|---|
| Autumn forest: dark trunks, orange and red leaves catching the emblem's glow, leaves drifting past | 🟡 | The leaves drift past the glass. **The oaks are off:** in the 06:59 render they hid the mountains and castle (C06 and C07 come first). On High they also read grey in the haze. `_autumn_trees()` is still in cabin_outside.gd for a placement pass that keeps them to the side panes. |
| Night sky: stars, moon, thin moving clouds, layered mountains with snow caps, the castle's lights | 🟡 | Stars, layered ridges and the castle's lights are visible. The moon is outside the POV; its light comes through the window. Snow caps don't read at this distance and brightness. |

## Detail: sound and motion

| Line | Mark | Notes |
|---|---|---|
| Bed: fire crackle (positional), crickets (window side), wind against the logs, the cabin settling | ✅ | fire, crickets and wind players, plus the `creak.cabin` accent (3 synthesized takes) |
| Accents: owl, log shifting, mug set down, page turning, chair creak, a rare wolf | ✅ | cabin_sound ACCENTS, spaced a random 7–18 s apart, never the same twice in a row; the wolf has weight 0.35. test_cabin `test_the_accents_are_several_takes` covers this. |
| Radio: the main theme from its position, speaker colour, follows the music slider | ✅ | C12 |
| Mix never overbearing; nothing loops audibly | ✅ | listen.md: no clipping, peaks reach -15.4 dBFS, 3 owl takes and 5 accents in 60 s, random starts. The mix is quiet overall (about -40 dBFS RMS); the audio stream should listen to it. |
| The POV breathes (sub-centimetre) unless Reduce motion | ✅ | BREATHE is 6 mm and 4 mm, and it stops under Reduce motion. |
| Steam, flame sway, embers up the chimney, dust motes, the pet breathing | 🟡 | All in except the pet. |
| Glide about 1.5 s, eased, ending on the board, dice box and candles | ✅ | 1.6 s; table shots |

## Quality bar

- **Nothing floats.** test_cabin_grounding is green at 06:14, 06:49, 07:22 and 07:33. That includes the new props: the stump and axe, the coffee pot, the book, the plate with the rolls and croissant, the bowl of pears, the dice trays, the minis and the boots.
- **Sources.** All library models and textures come from Poly Haven (CC0): 4K for hero props and on the table, 2K for small background props. Sidecars are in assets/hq/polyhaven/*/asset.json.
- **Performance.** At 2560x1440 with FSR 2.2 Quality on the RTX 4070:

| Tier | View | fps | frame (ms) | GPU (ms) |
|---|---|---|---|---|
| High | room | 102.9 | 9.7 | 8.3 |
| High | table | 85.3 | 11.7 | 10.5 |
| Low | room | 91 | 11.0 | 7.3 |
| Low | table | 91.6 | 10.9 | 7.1 |

  - Native 1440p with no FSR, High: the room runs at 64.5 fps (GPU 14.1 ms) and the table at 45.9 fps (GPU 20.5 ms). (perf_2560x1440.json)
  - Low is CPU-limited by the shared PC.
  - VRAM is 4.2 GB on High, 3.7 GB on Low.
  - **The 8 GB-card budget is not proven.** A 4070 is faster than the spec's "8 GB GPU". A table-view GPU time of 10.5 ms here suggests about 16–20 ms on a 4060-class card, which is borderline for 60 fps.
- **Load.** The first build on High took 13 s with a longest frame of 5.6 s, on the shared PC.
  - Since 06:50 every node is made on the main thread, because a worker-thread dice warm-up had hung the boot with the full assets.
  - The dice build step (about 5 s on the first run, 1 s after) and the night view (about 1.3 s) are now main-thread frames while the cabin loads behind the menu.
  - Fix later: a resources-only dice warm-up API from the dice stream, and MenuScene3D built over several frames.

## Listening pass

See `listen.md` in this folder, written from listen.json and the WAV levels (listen_levels.json).

## The menu framing (cinematic bars, ticket T4)

- The cabin side of T4 is in. CabinBackdrop uses CinematicView, and all five fov writes in cabin_scene.gd go through `CinematicView.lens_fov`.
- **The framing shot from the harness is not usable.** The run was `cabin_demo --menu --sizes 1920x1080,1366x768` at 07:11.
  - It draws the whole menu about 2x too big inside its SubViewport.
  - `ui/widgets/cinematic_view.gd` (line 233, the 06:29 native-pixel change) reads `get_tree().root.content_scale_factor`. Inside the harness's SubViewport that is the root window's scale, not the SubViewport's.
  - The game itself puts the menu in the root window, so this is probably harness-only. Even so, the framing still needs one look in the real game window. Sent to the orchestrator for ui_shell.

