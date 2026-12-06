# Handoff: monster_ai (enemy combat AI)

Stream files: `core/combat/ai/**` (MonsterBrain, AiWorld, AiGrid, AiProfiles, AiControl, AiDirector,
AiTurnRunner, AiHints), `core/combat/data/ai_profiles.json`, `ui/screens/combat/ai_turn_panel.gd`,
`tests/unit/test_monster_ai*.gd` (test_monster_ai, _run, _modes, _panel, _days, _shield).

Run the AI's tests in a mirror (never on the shared folder): `bash tools/dev/mirror_test.sh monster_ai --filter=monster_ai`
(53 tests, about 60-75 s plus the import once a slot is free). The six-ghoul speed test prints its time
("monster AI: six ghouls planned in N ms"); the days 1-3 test checks every enemy plans under 50 ms (best of 3).

## How it fits (don't break)

- The brain is pure: `MonsterBrain.plan(state, id, seed)` -> a plan (steps, reasons, path); it never changes
  the state. Steps are played by `AiTurnRunner` through the ordinary commands only: `table.token.move`,
  `combat.attack` (via `CombatRunner.plan_attack` + `send_plan`), `combat.save` (via `plan_save`),
  `combat.standard` (Dodge, Disengage, Dash, Hide, via `CombatRunner.standard`), `combat.concentration.set`,
  `combat.combatant.update`. Everything is logged and undoable like the DM's own clicks.
- On-hit riders (ghoul paralysis, wolf trip, specter drain) belong to combat (`CombatRiders`, rolled inside
  `plan_attack` or prompted). The runner never rolls a rider save that combat knows; it reports combat's
  "rider" / "condition" log line or the prompt. Only riders combat doesn't parse (the data's: a mimic's glue)
  are applied by the runner.
- A hit a hero could turn with Shield stops the AI's turn with the same question the DM's own attacks ask
  (`AiTurnRunner.shield_question`, director status "asking", the panel's "Cast Shield" / "Take the hit" and a
  "Shield?" dialog). Combat judges the hit when it lands, so the cast makes it a miss.
- A hidden attacker is revealed by combat's attack (D2-AI-07) with the Unseen attacker advantage; the plan
  must never reveal first.
- `AiDirector` keys a turn by (fight, round, turn, combatant): it ends a turn at most once and re-plans from
  the live state after any mode switch, so nothing is done twice and no creature is skipped. Auto never
  stalls: a step that keeps failing is skipped and the turn still ends.
- Modes (AiControl): creature > group > kind > battle > data default (Suggest). Heroes and lair rows are
  always Manual (no buttons on the lair's row). "Follow battle" drops the creature's, its group's and its
  kind's setting. The panel shares one AiControl + director per table store (dock and full battle screen),
  only one visible panel drives the step timer, and the modes are kept per fight in `user://ai_modes.json`
  on the DM's PC (last 8 fights), so a restart mid-fight keeps them.
- Help topics (combat.ai_modes, ai_one_creature, ai_plan, take_control, manual_battle) quote the panel's
  labels and node names (BattleMode, Mode_auto_now, Mode_manual_now, AiRun): tell help before renaming any.
- The action tree (Battle ▸ Enemy AI: ...) is registered by the panel (`_register_actions`), DM only, during
  a fight; it replaces action_seed.gd's "coming" entry.
- Speed: grids are cached between plans (`AiWorld._grid_cache`, keyed by the map's walls, props, terrain and
  size); one bucket-queue flood per turn (AiGrid.flood). Six ghouls on a 30x30 map: about 26-35 ms.
- Story names: `AiProfiles` reads `res://campaign/encounters/*.json` (private) at runtime, so a group named in
  the story plays as its real monster (a stand-in's numbers, its own behaviour). No story text in public files.

## Open items

### 1. The AI's target on the board (after hook line 8)

- What: the board shows the AI's planned path; the target isn't marked.
- Where: `AiDirector.preview()` (map, actor, token, cells, target, target_token, label, status) ->
  `AiTurnPanel.preview_changed` -> `combat_screen.gd` `ai_preview` -> `game_table_screen.gd` `_show_ai_preview`
  (ui_table's file), which draws `cells` with the plan's label and clears it on `{}`.
- Next step (ui_table): a ring or highlight on `target_token` in `_show_ai_preview`.
- Test: a fight as DM in Suggest: the ghoul's path shows before Run and goes when the turn ends.

### 2. Flying monsters' movement in combat (battle's file)

- What: `core/combat/combat_module.gd:402` sets a monster's combat speed from its walk speed only, so a specter
  (walk 0, fly 50) gets 0 ft in its turn economy and Dash adds 0.
- Done: the AI plans fliers with max(walk, fly) (`AiWorld`, the "a flier moves by flight" lines) and the DM's
  token moves aren't limited, so the AI's specter moves and attacks; its token stays on the ground.
- Next step (battle): `rec["speed"] = maxi(walk, fly)` at line 402. Sent to battle at 05:12.
- Test: `test_monster_ai_days.gd` (the specter acts); a specter's economy shows 50 ft after the fix.

### 3. AI modes in the campaign save (DM-only state root + command)

- What: the modes (battle, kind, group, creature, profile overrides) live in the DM's memory and in
  `user://ai_modes.json` on the DM's PC, per fight id (last 8 fights): a restart mid-fight keeps them, but
  moving the campaign to another PC mid-fight, or restoring a backup, loses them.
- Where: `AiControl.to_dict()` / `load_dict()` (the data), `AiControl.store()` / `restore()` (the PC file),
  `ai_turn_panel.gd` `_remember()` (after every mode, profile or Follow battle change) and `_restore_modes()`
  (once per fight, on the first refresh).
- Next step: battle adds a DM-only state root (for example `combat_ai`, listed in `dm_only_roots` in net's
  `core/net/data/visibility.json` so no player ever receives it) and a command `combat.ai.set` that stores
  `{fight id: to_dict()}`; then `_remember()` sends that command instead of `control.store`, and
  `_restore_modes()` reads the root instead of the file (keep the file as the fallback for old saves).
- Test: set Auto on one ghoul, save, reload the campaign on another profile: the ghoul is still Auto; a
  player's state has no `combat_ai` root (net's visibility tests).
- Must not break: nothing about the AI may reach a player; a Manual battle never touches the AI; the panel
  must keep sharing one AiControl per table store.

### 4. Other reactions are still not prompted (phase 13)

- What: only Shield is asked, on the DM's attacks (combat_screen.gd `_offer_shield`) and now on the AI's
  (`AiTurnRunner.shield_question`, the director's "asking" status, the panel's "Shield?" dialog and its
  "Cast Shield" / "Take the hit" buttons). Counterspell, Uncanny Dodge, Hellish Rebuke, Parry, Protection and
  the rest have no prompt in combat yet, on anyone's turn.
- Next step: combat (battle) adds the prompt for each reaction; the AI then adds a check beside
  `shield_question` (same `{"kind", "target", "text"}` question) and a branch in `AiTurnRunner.answer()`, and
  the panel shows its two buttons. A monster's own reactions (Parry) belong in MonsterBrain's plan of the
  heroes' turns, which doesn't exist yet.
- Test: `tests/unit/test_monster_ai_shield.gd` is the pattern (the turn waits, each answer, the turn ends once).
- Must not break: `ask_shield` is off by default (`run_step` callers that can't ask, such as
  `tools/dev/stress/stress_seat.gd`, get the plain hit); only the DM's panel turns it on.

### 5. Weaker spots in the brain

- Specter walls: AiGrid treats walls as blocking for every creature; Incorporeal Movement (through walls,
  1d10 force when it ends inside) isn't planned. Next: a pass-through flag in `AiGrid.flood` for incorporeal
  creatures that keeps end cells out of walls.
- Spiritual Weapon (cult fanatic): played as a bonus-action spell attack it may repeat every turn after the
  cast (`ai_profiles.json` "lasting"), reaching 65 ft from the fanatic. There's no weapon token on the board
  and no 1-minute end. Next: a weapon token placed by the cast and the attack measured from it.
- Ready: a readied action is logged as text; nothing fires it when its trigger happens (combat has no ready
  trigger hook).
- D3-AI-08 (boss phases and triggers): partial. Morale, leaders and a boss running for its exit work; a call
  for help only lists the hidden allies in a note for the DM (no automatic reinforcements).
- `monsters/behaviour.json` in the DM pack or `campaign/` (private, optional, read through
  `CampaignFiles.path`) can override profiles per story group; without it the public data's defaults apply.
