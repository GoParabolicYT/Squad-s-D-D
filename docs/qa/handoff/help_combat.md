# Handoff: help_combat (Help bar topics: battle and dice)

Stream files: `content/help/combat.json` (92 topics, prefix `combat.`) and `content/help/dice.json` (45 topics, prefix `dice.`). Both validate: unique ids, every see_also resolves, 3-6 steps, every `show_me` control is a node name set in code. Every quoted button, tab and message was copied from the code as of 2026-12-06 05:15.

Counts. combat: Starting a fight 13, Attacking 12, Monsters and AI 12, Turns and initiative 11, Declaring turns 9, Damage and healing 8, Rewind and fixes 7, Dying 6, Conditions 5, Rules 5, Spells in a fight 4. dice: Rolling 22, The dice tray 10, Fair dice 7, Dice looks 6.

Validate after any edit (from the project root):

```
python -c "import json;[print(f,len(json.load(open(f,encoding='utf-8'))['topics'])) for f in ['content/help/combat.json','content/help/dice.json']]"
```

The fuller check I used (ids, categories, steps, keywords, see_also across all help files, show_me names against the code) is `validate_combat_help.py <project root>` in this stream's scratchpad; it may be gone after a reboot, and the one-liner above is enough to catch broken JSON. Godot gate: `tests/unit/test_help.gd` (loads every help file; checks search cases such as "undo", "rewind the fight", "start a fight", "whose turn is it", "roll dice").

## Must not break

- Topic ids are referenced from code. Never rename or remove these; add new ones instead:
  - `ui/help/help_index.gd`: combat.add_midfight, add_monsters, deal_damage, end_fight, end_my_turn, my_turn, next_turn, plan_turn, player_attack, rewind, run_monster, start_fight, whats_left, xp; dice.roll_from_sheet
  - `ui/help/action_seed.gd`: combat.add_monsters, ai_modes, battle_screen, difficulty, end_fight, end_my_turn, join_fight, plan_turn, read_order, rewind, run_monster, start_fight, whats_left; dice.ask_for_roll, chat_roll, receipt, roll_from_sheet, secret_roll
  - `ui/help/coach.gd`: combat.join_fight, my_turn, read_order, rewind, run_monster
  - `tests/unit/test_help.gd`: combat.add_monsters, my_turn, read_order, rewind, start_fight, undo; dice.chat_roll, roll_from_sheet
- No story content: no campaign names, places or characters (public repo). Example names in steps are generic ("Goblin 2", "Sample Fighter").
- Button text with two spaces before the arrow is exact: "Next turn  ▶", "End my turn  ▶", "🎲  Ask for a roll", "🎲  Roll", "✓  Approved".

## 1. Enemy AI and manual battle topics (landed 05:15, ready)

- What: the orchestrator's 04:55 request (phase 13 P0: the DM can take any enemy or the whole battle by hand). The AI panel is now mounted (`ui/screens/combat/combat_screen.gd` `_make_ai_panel`): a DM-only "Enemy AI" tab in the docked battle panel, and an "Enemy AI" card in the right-hand column of the Battle screen.
- Topics: `combat.ai_modes` (the "Battle:" switch, "Pause AI"/"Resume AI"), `combat.ai_one_creature` ("Auto"/"Suggest"/"Manual" under the creature's name, "Whole group: <mode>", "Follow battle"), `combat.ai_plan` ("Run", "Run group", "Other target", "Another idea", "Profile: …", "Roll morale (DC N Wis)", "Skip"), new `combat.take_control` ("Hold", "Skip", "Run", "Manual"), new `combat.manual_battle`, and rewritten `combat.enemy_not_moving` (reads the panel's status lines) and `combat.run_monster`.
- show_me names used: BattleMode, Mode_auto_now, Mode_manual_now, AiRun (all in `ui/screens/combat/ai_turn_panel.gd`). AiHold exists only while the AI is playing, so no topic points at it.
- Next step: the monster_ai stream is still changing `ai_turn_panel.gd`, `core/combat/ai/ai_control.gd` and `ai_director.gd`. After their next landing, grep the panel for every string quoted in those seven topics and fix any that changed. If modes start being saved with the campaign (today `AiControl.to_dict()` has no caller, so modes last for the session only), add a step saying so.
- Not my file, for the ux owner: `ui/help/action_seed.gd:204` still marks the "Battle/Enemy AI: Auto, Suggest or Manual" action `"status": "coming"`; it can be ready now.
- Test: the validator above; then in a fight as DM open the "Enemy AI" tab and check each quoted control.

## 2. combat.other_reactions (partly built)

- What: reaction prompts. Done: the Shield question ("Shield?", "Cast Shield" / "Take the hit") that appears on the DM's screen when the DM presses an attack that Shield would turn (`combat_screen.gd` `_offer_shield`, about line 482). The topic is now ready with roles "both".
- Still coming: prompts for Counterspell, Uncanny Dodge, Hellish Rebuke and the rest; no Shield question on turns the enemy AI plays (`core/combat/ai/` has no Shield check).
- Next step: when another reaction prompt lands, add a step with its exact dialog text. When AI turns offer Shield, delete the topic's tip.

## 3. Coming dice topics (6)

- `dice.change_look`, `dice.share_set`, `dice.uniform_dice`, `dice.others_in_my_set`: wait for the Dice Workshop (`game/dice/workshop/dice_workshop.gd`, built, opened only by its demo) to get a route in `ui/app.gd` or a menu entry. Next step: when it does, set status "ready", copy the real tab and button names, and add `show_me` with the route id.
- `dice.check_receipt`: waits for the roll log panel (`game/dice/roll_log_panel.gd`) to be registered; `ui/screens/dm/dm_panel_registry.gd:10` only reserves the `roll_log` slot. Next step: name the "Receipt" button and where the panel opens.
- `dice.physical_dice`: entering real dice results isn't built at all. Rewrite when it is.
- Test: the validator, then open the new screen and check each quoted control.

## 4. Topic count

combat.json has 92 topics; the brief's range was 75-90. The two extra are the manual battle topics the orchestrator asked for. If 90 is a hard cap, merge `combat.manual_battle` into `combat.ai_modes` and point the see_also links that name it at `combat.ai_modes`.

## 5. UX gaps found while writing (for the ux auditor)

New in the AI panel:
- `ui/screens/combat/ai_turn_panel.gd:219` and `:288`: "Follow battle" shows whenever the mode isn't the battle's, but it only clears the creature's own setting. When the mode says "(set for its group)", pressing it changes nothing.
- `ai_turn_panel.gd:213-217` against `core/combat/ai/ai_control.gd:42`: the lair's row shows "Auto"/"Suggest"/"Manual" buttons, but the lair is always Manual, so they do nothing.
- `combat_screen.gd:20` and `:519`: `ai_preview` (the AI's planned path and target) is emitted but nothing draws it on the board.
- `ai_control.gd:145-153`: the AI modes are never saved, so a restart forgets them.
- "Hold" appears only while a step plays (about 0.9 s apart); pressing "Manual" under the name is the reliable way to take over.

From the first pass (line numbers as of 04:30, some may have moved):
- `combat_log_view.gd:129`: rewind is an unlabelled "⟲" on each log line, and only in the Log tab.
- `combat_screen.gd:75`: "Undo" sits in the panel's second row, easy to miss.
- `combat_screen.gd:86`: the your-turn banner and its sound live inside the battle panel; with it closed, a player gets only the HUD glow (`player_hud.gd`).
- `player_hud.gd:130`: "Answer" toggles the battle panel, so it can close it; its text conflicts with "Your DM rolls this with you." in `combatant_panel.gd`.
- `player_hud.gd:192`: the HUD's "ft" shows the economy's movement value; it doesn't count down as the token moves.
- `combatant_panel.gd:273/299/310`: a player's attack buttons are disabled (only the DM presses them), and nothing on the button says why.
- `ui/screens/sheet/sheet_view.gd:1602`: the "In combat" card only shows a toast.
- `chat_module.gd` /r: no advantage or keep-highest syntax.
- `game_table_screen.gd:106` and `:464`: two different nodes named "Turns" (the button text and the drawer), which confuses show_me.
- `table_setup.gd`: some table options are saved but nothing enforces them yet.
- `docs/guides/dm_quickstart.md:84` describes the battle flow before the dock.
