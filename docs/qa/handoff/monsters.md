# Handoff: monsters stream (2026-12-06, 08:00 stop)

Story-free: models are named only by id. The private detail (which creature, which NPC, the prompts) is in
`campaign/plan/handoff/monsters.md`, which is git-ignored.

Where everything lives:
- Models: `campaign/monsters/<id>/`: `<id>.glb`, `.glb.import`, extracted textures (+ `.import`), `meta.json`, `<id>.blend`, `<id>_portrait.png`.
- Base humans: `campaign/npcs/npc_<id>/`, same layout.
- Index: `campaign/monsters/index.json` (rebuild with `python -I campaign/monsters/_tools/build_index.py`).
- SRD id → model map: `campaign/monsters/token_models.json`.
- Sources and Meshy jobs: `campaign/monsters/sources.json`.
- Blender tools: `campaign/monsters/_tools/` (mtools, quad, poses, upgrade, portrait, ...).

Counts at the stop:
- 26 models done: 25 enemy models and 1 base human.
- 4 enemy models generated but not yet rigged.
- Every done model has a portrait.
- Every day 1-3 enemy has its own model, except one whose import files had not landed by the stop.

## 1. Four later-story enemy models: generated, not rigged
- **What:** monster_20, monster_21, monster_22 and monster_24. Each has one Meshy generation done (paid for), but none has been imported into Blender yet.
- **Where:** the job handles are in `campaign/monsters/sources.json` (entries for 20, 21, 22 and 24), and the rig plans are in `campaign/bestiary.json` (`model_plan`, `anatomy`, `animations_needed`, `floats`).
- **Done:** the bestiary entries, the prompts and the generations.
- **Next steps:**
  1. In Blender (take the shared lock first), resume each handle with `generate_3d(job=<handle>, name="monster_NN_raw")`.
  2. Rig each model:
     - monster_20: `quad.quad_prep`/`quad_rig` with a slow gait.
     - monster_21: a custom winged rig. Idle stands on the board. Only the fly clip floats, and that is declared in the bestiary.
     - monster_22: a Mixamo biped (`mtools.biped_prep`/`biped_rig`), plus a wing flutter.
     - monster_24: a serpent chain. Its lower body stays on the board.
  3. Run `mtools.finish(..., rig_type=...)` with `shrink_textures` patched to a no-op, which keeps the 2048 maps.
  4. Run `upgrade.process(id)`, then `portrait.render(id)`.
- **Test:** check `meta.json` → `audit.verdict` and `grounding.verdict`. Then run the mirror import (below), copy the `.glb.import` and textures back, and rebuild the index.
- **Don't break:** monster_24 and monster_25 are PROVISIONAL (DM may refine). Keep that flag.

## 2. The last day 1-3 own model's import files (only if they are still missing)
- **What:** monster_29's `.glb.import` and its extracted textures. The `cult_fanatic` entry in `token_models.json` points at monster_29 only once they exist.
- **Next steps:**
  1. Run the import: `bash tools/dev/mirror_test.sh monsters --with=campaign,assets,world --filter=zz_import_only_no_such_test`. This is a hidden import, not windowed.
  2. Copy `monster_29.glb.import` and the `monster_29_monster_29_*` files from the `monsters` mirror, but only when the mirror GLB is byte-identical to the project GLB.
  3. Run `python -I tools/perf/hq_import_policy.py . --roots=campaign/monsters,campaign/npcs --apply`.
  4. Set `token_models.json` → `cult_fanatic` to monster_29, then rebuild the index.
- **Don't break:** a GLB must never be mapped before its `.glb.import` and extracted textures are in the project. Missing extracted textures crashed TokenView (PERF-008).

## 3. NPC models (QO-007, P2)
- **What:** 75 townsfolk tokens still use the placeholder. The approved plan is 13 models in about 21 generations: 5 named for days 2-3, 5 base humans and 3 named for day 1.
- **Done:**
  - 1 base human, `npc_commoner_m`. It is rigged, grounded and has a portrait. Its clips are idle, walk, run, talk, talk_alt, sit_idle (seat 0.235 m), work_kneel, work_mend, work_reach, work_haul, work_hammer, and attack/attack_alt/hit/death for the brawl.
  - 9 more generations were started at 06:30 (5 named, 4 base humans). Their handles are in the private handoff.
  - Generations used so far against the plan: 10 of about 21.
- **Next steps:**
  1. Resume each handle, then run `mtools.biped_prep` → `biped_rig` with the clip list from `campaign/interiors/npc_roster.json` → `clips_each_model_needs`. Export into `campaign/npcs/npc_<id>/` (patch `mtools.mid_dir` for `npc_` ids, as was done for `npc_commoner_m`).
  2. Make the missing commoner_m clips: sleep and lie_idle (authored lying poses: `poses.py`, built from the rest pose) and shoot_bow (needs a bow prop on the hand bone).
  3. Not started: the 3 named day 1 models.
- **Test:** `python -I tools/qa/story_conformance.py --counts` → `npc_tokens_still_placeholder`. It only drops once interiors sets each token's `model` and `variant`.
- **Don't break:** monster_18 (the hooded bandit) is an enemy body. It must never stand in for friendly hunters or townsfolk; use `npc_*` models for those.

## 4. QA pose review: the goblin `cook_stir` clip (P2)
- **What:** monster_02 `cook_stir` reads as a standing shuffle, and the left-hand prop disappears in the last frame (`tools/qa/pose_check.tscn`).
- **Where:** `campaign/monsters/monster_02/monster_02.blend`, action `cook_stir_loop`. The prop is `prop_shortbow` on `mixamorig:LeftHand`; `meta.json` → `props[0].show_with` does not list cook_stir.
- **Next steps:**
  1. Re-author the clip as a crouched stir with `poses.transition` from a crouch built on `poses.rest_pose`: knees bent, torso forward, the right forearm circling. Ground it with `upgrade.ground_band`, then re-run `upgrade.process('monster_02', extra_objs=[prop])`.
  2. Check whether the prop "vanishing" is the scene hiding it on the last frame, or a scale key in the clip.
- **Test:** run pose_check, plus `meta.json` → `grounding.per_clip_lowest_m.cook_stir_loop`.

## 5. Smaller open items
- **Rest loops:** the interiors P2 requests for rest loops on monster_09, 10 and 11 are not made yet.
- **Godot check screenshots** (`campaign/monsters/_check/check.tscn`): last run for 01, 02, 03, 18 and 19 only. It is windowed, so run it outside QA's quiet windows: `bash tools/dev/mirror_test.sh monsters --with=campaign,assets,world --scene=res://campaign/monsters/_check/check.tscn -- "<abs path>/campaign/monsters/_check/shots" <ids>`. After 4 or more runs the queue waits for a free test slot.
- **monster_27 stretch metric:** it is 0.5% over on one cloak edge (8.5% vs 8%). The edge fractions are within limits and the visual check passes. Recorded in `meta.json`; please include it in QA's visual review.
- **Portraits:** these are `<id>_portrait.png`, 512 px with a transparent background. perf's import policy gives them VRAM compression with mipmaps; for UI use, perf may prefer lossless.
- **Disk:** C: hit 0 bytes free at 05:20, with 77 mirror folders in Temp. Prune old mirrors before big imports.
