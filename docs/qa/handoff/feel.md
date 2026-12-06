# Handoff: feel (dice effects, number hits, outcome reveals, clear dice)

Stream files: `game/dice/dice_feel.gd`, `game/dice/dice_fx.gd`, `game/dice/dice_results_ribbon.gd`,
`game/dice/shaders/dice_gem.gdshader`, `game/dice/shaders/dice_fx_*.gdshader`, `game/dice/textures/fx_*`,
`game/dice/data/dice_feel.json`, `tests/unit/test_dice_feel.gd` (21 tests, all green at 06:02).
Proof harness (scratch, not in the repo): `$TEMP/lantern_mirrors/feel/assets/feel_scratch/feel_proof.gd`, run with
`bash tools/dev/mirror_test.sh feel --scene=res://assets/feel_scratch/feel_proof.tscn -- --render <dir>
--configs 1366x768:high,3840x2160:low --parts maxdebug,outcomes,scenes,outcome_perf,perf,sheets`.
Done and landed: the number hit per die type, natural 20 / natural 1 variants, DM-only glow, clear-dice refraction and
caustics, outcome reveals (success, failure, natural 20, natural 1, critical damage, MAX, an accent per roll kind,
damage types, DM-asked seal, combat ring), reduced flashes and reduced motion, and caps by quality tier.

## 1. First-frame hitch when many effects start at once

- What: when 16 number hits (8 rollers) or 6 outcome reveals start in the same frame, one frame takes 60 to 160 ms.
  GPU time stays low, so the stall is on the CPU or driver side. Likely cause: Godot frees a material's shader when
  the last material using it goes, so every batch compiled the same particle and quad shaders again.
- Done: `DiceFx._hold()` keeps the last 160 effect materials alive (`_held`, cleared when the tree exits). Resources
  are cached (`_materials`).
- Next step: compare `perf.txt` / `perf_outcomes.txt` from the post-fix render (the `perf,outcome_perf` parts) with
  the numbers below. If the warm worst frame is still over 50 ms, stagger `_flush_hits(false)` to at most 4 new hits
  a frame (a tier key such as `max_new_hits_per_frame`), or pool the one-shot GPUParticles3D.
- Numbers before the fix (worst frame ms, cold / warm): 1366 Low 98 / 95; 1366 High 106 / 87; 4K High 143 / 131;
  4K Low 165 / 134. Six reveals: 1366 Low 83 / 62; 4K High 72 / 76.
- Do not break: `_hold` must keep a bounded ring (HELD_MAX); the tree_exiting hook must clear it.

## 2. DM-asked rolls and max damage are never flagged by the overlay

- What: DiceFeel shows a seal for a roll the DM asked for (`outcome.requested == true`, or `source` "dm" / "dm_asked")
  and a "MAX" pop (`outcome.max == true`). `DiceTrayOverlay.outcome_of()` does not set `requested`, `in_combat` or
  `max` yet, and `RollRequest` has no field for "the DM asked for this".
- Next step (owner of core/dice and the overlay): add the flag to RollRequest, pass `requested`, `in_combat` and
  `max` (every kept damage die on its top face) through `outcome_of()`.
- Test: `test_dm_asked_and_combat_rolls_are_marked` and `test_each_outcome_picks_its_effect_and_cue` in
  test_dice_feel.gd show what DiceFeel expects.

## 3. Outcome sounds that do not exist yet

- `roll.success` and `roll.fail` are silent until audio adds them. `roll.nat20` and `roll.nat1` fall back to
  `dice.crit` and `dice.fumble` (`outcome.cues` in dice_feel.json). The tray plays these stings; VfxPlayer's
  token-side reveal should stay silent so nothing plays twice (agreed with vfx).

## 4. Known look issues outside this stream's files

- Numbers on some top faces render as dotted noise (gem and body shaders, both through the include's `glyph_at()`).
  Likely cause: the texture read sits inside a branch in `glyph_field()`, so derivatives are undefined. Owner:
  dice_common.gdshaderinc (dice/looks).
- Some player sets look lit (venom_arcane d20, obsidian_kintsugi veins) although player glow is off: body shader.
- DieVisual should set the instance uniform `allow_glow = 1.0` on the DM's gem dice, so their inner and rim glow
  shows (dice_gem.gdshader gates all glow on it; it defaults to 0).
- Decals do not show on clear dice, so a natural 1 on a gem or glass die gets smoke and a stain but no crack.

## 5. How to test

- Headless: `bash tools/dev/mirror_test.sh <your mirror> --filter=test_dice_feel` (21 tests).
- Visual: run the proof harness above; check `sheet_outcomes.png`, `outcome_*.png`, `caustics*.png`,
  `dm_vs_players_*.png` and `perf*.txt` in each `<res>_<tier>` folder.
