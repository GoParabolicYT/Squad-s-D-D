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
- 35 models done: 25 enemy models and 10 NPC models (5 named, 5 base humans).
- 4 enemy models generated but not yet rigged.
- Every done model has a portrait.
- Every day 1-3 enemy has its own model, and every SRD id the day 1-3 encounters use maps to one in `token_models.json`.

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

## 2. Import files for a new model (how it was done; repeat for every new GLB)
- **Status:** done for monster_29 (its SRD id in `token_models.json` now maps to it) and for the NPC models listed in section 3.
- **Steps:**
  1. Run the import: `bash tools/dev/mirror_test.sh monsters --with=campaign,assets,world --filter=zz_import_only_no_such_test`. This is a hidden import, not windowed.
  2. Copy `<id>.glb.import` and the `<id>_<id>_*` extracted textures (with their `.import` files) from the `monsters` mirror, but only when the mirror GLB is byte-identical to the project GLB.
  3. Run `python -I tools/perf/hq_import_policy.py . --roots=campaign/monsters,campaign/npcs --apply`.
  4. Only then map the model in `token_models.json`, and rebuild the index.
- **Don't break:** a GLB must never be mapped before its `.glb.import` and extracted textures are in the project. Missing extracted textures crashed TokenView (PERF-008).

## 3. NPC models (QO-007, P2)
- **What:** 75 townsfolk tokens still use the placeholder. The approved plan is 13 models in about 21 generations: 5 named for days 2-3, 5 base humans and 3 named for day 1.
- **Done:** 10 NPC models in `campaign/npcs/npc_<id>/`, all rigged (Mixamo), grounded (pass), 0 holes, with a portrait and the native 2K maps. 10 of the about 21 approved generations are used (one each, no retries).
  - 5 base humans: `npc_commoner_m`, `npc_commoner_f`, `npc_guard`, `npc_hunter`, `npc_clerk`.
  - 5 named NPCs for days 2-3 (their ids are in the private handoff).
  - Every model has idle, walk, run, talk, talk_alt, hit and death. sit_idle is on all 5 base humans and 2 named models (`meta.json` → `seat_height_m`); the other 3 named models need no seated clip in the roster, and their `clip_map` has no `sit` role. Work clips (kneel, mend, reach, haul) are on commoner_m, commoner_f and the hunter, and kneel/mend on one named model. attack/attack_alt are on commoner_m, the guard and two named models.
  - lie_idle (commoner_m, hunter) and sleep (commoner_m): authored lying-on-the-back loops (`poses.py`: the death clip's end pose for the body, the limbs from idle, centred on the token, a slow breathing swell). Stretch pass, grounding pass.
  - Against `npc_roster.json` → `clips_each_model_needs`, every clip is present except: shoot_bow (commoner_m, hunter: needs a bow prop on the hand bone) and swim_idle (commoner_f).
  - Stretch metric: warn (visual check pass) on 5 models, all in the sit or run clips where a cloak, long coat or long skirt follows the thighs. The values are in each `meta.json` → `audit`. Please include them in QA's visual review.
  - `npc_guard`: the generated spear reached the floor, so it was cut from the mesh; a short grip stays in the right fist. A spear prop on `mixamorig:RightHand` is a follow-up.
- **Next steps:**
  1. Interiors: set each roster token's `model` (and `variant` tint) to one of these models. The placeholder count only drops when that is done.
  2. Make the 2 missing roster clips: shoot_bow on commoner_m and the hunter (Longbow pack clip plus a bow prop on `mixamorig:LeftHand`, exported with `extra_objs`), and swim_idle on commoner_f (no pack clip; author it with `poses.py`: torso low, slow arm sweep, and declare it in `meta.json` → `floats` if the body leaves the board). After any GLB change, redo the import files (section 2).
  3. Not started: the 3 named day 1 models (3 more generations, inside the plan).
- **Test:** `python -I tools/qa/story_conformance.py --counts` → `npc_tokens_still_placeholder`. It only drops once interiors sets each token's `model` and `variant`.
- **Don't break:** monster_18 is an enemy body. It must never stand in for friendly hunters or townsfolk; use `npc_*` models for those.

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
- **monster_27 stretch metric:** it is 0.5% over on one cloak edge (8.5% vs 8%). The edge fractions are within limits and the visual check passes. Recorded in `meta.json`. QA signed off 26, 27 and 29 at 07:34.
- **Landed after the stop (07:30-07:35):** monster_26 has a `sit_idle` clip (stool sit, seat 0.272 m, stretch warn with a visual pass). monster_28's walk loop seam is closed (9.6 cm → 0, last 12 frames cross-faded into the first). Both have a clean hidden mirror import, unchanged import files and a policy check of 146 ok.
- **Loop seams still open (QA review 07:27, `docs/qa/private/enemy_visual_review_0727.md`):** monster_01's walk pops 8.7 cm (P2). monster_29's idle pops 3.3 cm and its death travels about 1 m toward the camera (P3: check in a table scene that the body does not end on another token's tile). For the seams, use the same cross-fade as monster_28: blend the last 12 frames of every fcurve into the first frame, then run `upgrade.process`.
- **Portraits:** these are `<id>_portrait.png`, 512 px with a transparent background. perf's import policy gives them VRAM compression with mipmaps; for UI use, perf may prefer lossless.
- **Disk:** C: hit 0 bytes free at 05:20, with 77 mirror folders in Temp. Prune old mirrors before big imports.
