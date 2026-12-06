# Dice box: high-quality effects and the furry felt (stream looks/board, phase 12)

The owner asked (2026-12-06) for "SSAO and a bunch of other high quality graphics effects" on the dice box and a
"very detailed" furry felt, keeping the LOCKED lighting (`game/dice/data/dice_board.json` -> `lighting`, the
owner's favourite test shot). This page records each choice, the Godot Graphics Field Manual entry it follows,
what each tier does, and what it costs.

Measured on the reference machine (RTX 4070, 2560x1440 native, no upscaler, MSAA) with
`game/dice/board_demo.tscn -- --perf [--rolling] --tier <tier> --size 2560x1440`. The GPU was shared with many
other Godot processes during every run, so differences under about 0.3 ms are noise.

## The effects

| Effect | Manual | Low | Medium | High | Ultra | Where |
|---|---|---|---|---|---|---|
| SSAO, tuned for dice contact (radius 0.4 = about a die, intensity 2.6, power 1.8, light_affect 0.18) so dice sit in the felt | O18 | off | on | on | on | `lighting.environment.ssao`, DiceStage |
| SSIL (warm bounce from the wood and the room sky; radius 1.4, intensity 0.8) | A016 | off | off | on | on | `ssil_settings`, DiceStage `apply_quality` |
| Contact-hardening soft shadows: key light angular size 2.4 deg + blur (PCSS-like) | A023 | blur 0.8, hard | blur 1.6 | 2.4 deg, blur 1.4 | 2.4 deg, blur 1.8 | tier `key_angular`, `key_shadow_blur` |
| Reflection probe (lacquered rim, glass cups, the felt's sheen) | O21 | off | on | on | on | `lighting.probe` (unchanged, part of the lock) |
| SSR on the lacquered wood and glass (64 steps, depth tolerance 0.12) | O22 | off | off | on | on | `ssr_settings` |
| Bloom on the DM's lit numbers only: HDR threshold 1.0, so only emission above 1 blooms; players' dice never emit (owner's rule in `dice_style.gd`) | O03 | on | on | on | on | `lighting.environment.glow` (unchanged) |
| Bokeh depth of field (existing) | O01 / A002 | off | 0.1 | 0.16 | 0.2 | tier `dof_amount` |
| Colour grade (contrast/saturation + LUT, unchanged) | O06 | on | on | on | on | `adjustments` |
| Vignette, a display-space overlay (strength 0.3), drawn in a CanvasLayer under the UI | O09 | on | on | on | on | `vignette`, `shaders/board_vignette.gdshader` |
| Volumetric fog in the lamp's light shaft (density 0.012, anisotropy 0.6, lamp volumetric energy 1.6) | O23 / A025 | off | off | on | on | tier `haze`, `volumetric_fog` (unchanged) |
| Fur: shell texturing over the felt | A034 / A044 | 0 shells: normal + anisotropic glint approximation | 4 shells, 2048 fibre map | 8 shells, 4096 map | 16 shells, 4096 map | tier `pile_shells`, `pile_map`; `felt.pile` |
| Dice press a soft dent into the felt where they land (1.5 s) | A083 | flat shader | shells too | shells too | shells too | `landing`, `_push_landings` |

SSIL and SSR are DiceStage's (the dice screen). The cabin's dice box (main menu) builds the same DiceBoard, so it
gets the fur and the dents, but its environment is the cabin's own.

## The felt

- **Fibre map**: one 4096 x 4096 seamless RGBA map (R top / G bottom of the highest fibre, B its shade, A the
  felted floor), baked on the GPU by `shaders/felt_fibre_bake.gdshader` in 16 pieces of 1024, one piece a frame,
  read back and mipmapped on a worker thread (`DiceBoard._poll_bake`). Four kinds of crimped wool fibre: the flat
  mat, loops arching out of it, short fuzz along the nap, and a few long strays that catch the light. Bake: 2.8 to
  6.6 s in the background after the board appears (the flat felt shows until then); the longest main-thread stall
  is one piece's readback, 6 to 20 ms. Made once per run and shared.
- **Shells** (`shaders/felt_pile.gdshader`): one mesh of N layers, alpha scissor plus alpha-to-coverage (MSAA),
  depth prepass so only the top fibre is lit; the pile casts no shadow. Fibres are thin bands of height, not walls,
  so the pile reads as felt and not grass at grazing angles. Lighting: wrapped diffuse, Charlie sheen, and a
  Kajiya-Kay glint on a sparse set of fibres only (a broad glint made the felt 40 % brighter than the lock).
- **Brightness kept to the lock**: mean felt colour on the tray shot (41.1, 59.8, 56.1) against the locked
  reference (39.8, 60.3, 56.6).
- **Low**: no shells and no map; the flat felt shader keeps the fibre normal, the sheen and the masked glint.

## Cost

| Tier | Dice | GPU ms | GPU p95 | Frame p95 | Frame p99 | Worst frame | VRAM (textures) |
|---|---|---|---|---|---|---|---|
| High, at rest | 40 | 16.66 | 17.14 | 17.91 | 19.14 | 20.1 | 2533 MB (2320) |
| High, 6 players rolling | 24 | 16.47 | 17.47 | 18.15 | 18.87 | 278.5 (one frame) | 2547 MB |
| Low, at rest | 40 | 4.14 | 4.41 | 4.97 | 5.08 | 5.2 | 1451 MB (1248) |
| Low, 6 players rolling | 24 | 3.99 | 4.24 | 5.36 | 5.68 | 6.0 | 1470 MB |

Where High's time goes (GPU ms, at rest, same run settings):

| Run | GPU ms |
|---|---|
| Before this work (board baseline) | 13.1 to 15.7 |
| Everything on, 12 shells | 17.0 to 17.7 |
| No shells (fur off) | 14.1 to 14.4 |
| No SSIL | 16.4 |
| No SSAO, SSIL or SSR | 14.4 |
| Everything on, 8 shells, cheaper prepass (shipped) | 16.1 to 16.7 |

Decisions:

- High uses 8 shells, not 12: 12 cost about 1 ms more with no visible gain at the table's camera distance. Ultra
  keeps 16 for close-ups.
- SSIL and SSR only from High: together about 0.6 ms and the difference is small at Medium's resolution.
- Low stays under 5 ms with six players rolling: no shells, no screen-space effects, no volumetrics.
- The 280 ms frame while rolling is not the board's. `--perf --rolling --frames 1200` times every throw (`throws_ms`)
  and lists frames over 50 ms (`hitches`). Building six players' throws (24 dice, `DiceTray.throw_for` x 6) costs
  250-450 ms on the main thread every time, on every tier (Low: 255-448 ms over 16 throws), with the fur on or off.
  Physics stays at 2.6 ms and render CPU under 1 ms. A few 50-130 ms frames follow about 2.7-3.1 s after each
  throw, as the dice settle (Low too). Both are for the dice stream (see the handoff).

The owner's default (Ultra: 16 shells, candle shadows; FSR 2.2 Quality; 2560x1440), 600 frames, quiet machine
(07:25):

| Run | GPU ms | GPU p95 | Frame p95 | Frame p99 | Worst frame |
|---|---|---|---|---|---|
| Ultra + FSR2, 40 dice at rest | 10.82 | 11.27 | 11.95 | 13.17 | 15.2 |
| Ultra + FSR2, 6 players rolling | 11.01 | 11.60 | 12.42 | 13.72 | 259 (the throw itself, 246 ms) |

So the default runs at about 80 fps with six players rolling, apart from the throw hitch above.

## Shimmer and FSR

- Six players rolling at once, 62 frames at 10 fps (`--roll`): native High shows no felt shimmer; frame-to-frame
  difference once the dice rest is 0.04 / 255 on average, no pixel over 9.
- High with FSR 2.2 (scale 0.67, no MSAA): the felt's frame-to-frame difference is FSR's jitter, even over the
  whole frame (2 to 5 / 255), with no sparkling fibres. The strong differences are on the dice's number edges and
  silhouettes (the dice stream's), see `docs/qa/dice/2026-12-06/board/fsr2_rest_frame_and_diff.jpg`.

## Renders

`docs/qa/dice/2026-12-06/board/`: `high_felt.jpg`, `high_macro.jpg`, `high_corner.jpg` (close-ups),
`felt_high_medium_low_fsr2.jpg` (the same crop on High, Medium, Low and High+FSR2),
`roll_six_players_high.jpg` and `roll_six_players_high_fsr2.jpg` (rolling sequences),
`dm_numbers_locked_vs_now.jpg` (the DM's glowing numbers: locked shot left, now right) and
`dm_numbers_high_2560.jpg`. The board demo had stopped passing `may_glow` for the DM's showcase dice after the
owner's glow rule landed (only the DM's dice glow); fixed in `board_demo.gd`, the game's own path was never affected.

The dice audit under the board's light (every set; table distance, close, three orbit frames) is in
`docs/qa/dice/2026-12-06/`: `audit_table_distance.jpg`, `audit_close.jpg`, `numbers_speckle_8_sets.jpg`,
`numbers_speckle_frost_d12.jpg`.
