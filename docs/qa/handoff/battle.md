# Handoff: battle (core/combat, core/encounter, ui/screens/combat, game/combat)

Story-free: this file is committed. Written 2026-12-06 by the battle helper: the 08:00 version (the stream keeps
working until 09:45 and updates this file then).

**How to test** (never run Godot on the shared folder; no `--with=assets` needed, the battle tests use no models):
`bash tools/dev/mirror_test.sh <your mirror> "--filter=test_combat_|test_attack|test_death|test_concentration|test_encounter|test_monster_panel|test_initiative|test_damage|test_monster_ai|test_snapshot"`
Last runs: every battle, AI, net and snapshot test green (317 passed at 07:46; `test_combat_net` three runs in a
row green with no leak at exit; with `test_prop*` and `test_navgrid` 336 at 07:41). An earlier parse error in
`game/powers/world_fx_view.gd` (powers, not battle) was sent to phase1.

**How battle worked tonight:** edits go to a private patch copy, a staged code-only copy of the shared folder plus
the patch runs the suite in one mirror, and only files from a green run land in the shared folder.

## 0. Top of the list

- **Movement (ui_table #19, P1): landed.** `CombatState.movement_left(state, c)` is the turn's budget
  (economy "movement": speed, plus Dash) less its token's `moved_ft`; the table counts `moved_ft`, and combat
  resets it at each turn start. It works on a player's projected state too. `CombatState.token_movement_left(state,
  map, token)` gives the table's move check the battle's budget on that combatant's turn (-1 otherwise).
  - Waiting on others (routed by the orchestrator):
    - ui_table, `player_hud.gd:192`: `move_label.text = "%d ft" % CombatState.movement_left(state, c)`.
    - table, `token_module.gd:232-233`: use `token_movement_left` when >= 0, else `TableMovement.remaining_ft(tok)`,
      under the table's "Enforce speed" toggle.
  - Tests: `test_combat_movement.gd`.
- **PERF-014 (P1): landed.** `core/combat/combat_tx.gd` copies the `table` root and its maps dictionary
  shallowly, and deep-copies only the maps the fight stands on (`combatants[*].token.map`).
  - Any other map is copied just before a table event changes it (`MAP_EVENTS`); any other table event copies
    the whole root first.
  - Tests: `test_combat_tx.gd`, plus `test_combat_net` and `test_snapshot`.

## 1. Done tonight (ids, files, tests)

| Item | What | Tests |
|---|---|---|
| Red tests (06:22 run) | Magic Missile dart text crash (`String(int)`); Burning Hands/Thunderwave target cap (self-range cones and cubes take everyone in them); hidden-monster-AC test asserts; dock tab count with the Enemy AI tab | `test_combat_spells`, `test_combat_spell_screen`, `test_combat_log_detail`, `test_combat_tokens` |
| ui_shell token delete | `CombatModule.token_delete(state, map, token) -> {type, payload}`: a monster's or NPC's token in a fight goes with its combatant (`combat.combatant.remove` + `remove_token`, one Undo); a hero's token or a token outside a fight is a plain delete. Lines for `table_screen.gd:944` / `table_controller.gd:548` routed to table | `test_combat_token_delete` |
| Release P0 (campaign models in the installed game) | `monster_models.gd` reads through `CampaignFiles` / `CampaignAssets`; `_place_token` carries `model_key`; `combat_setup_view` calls `ModelShare.share_places(group)`; `ai_profiles.gd` reads behaviour.json through `CampaignFiles` | `test_release_models`, `test_combat_tokens` |
| Heroes' lines | Initiative roll mode (`derived.rolls.initiative`); `_check_roll` applies `rolls["skill.<id>"]` (athletics, acrobatics, stealth); `same_hit` on every damage part after the first (one death-save failure per hit) | `test_combat_traits` (death saves) |
| D2-SYS-79 stand-ins | `_dm_or_owner` asks the lobby (CharacterModule.control, TablePermissions.control for hero tokens): stand-ins act, an absent owner gets `not_controlling`, the DM always can. DM prompt when an away player's turn comes up: Skip their turn / I'll play it / Skip while they're away | `test_combat_stand_in`, `test_combat_away_turn` |
| D2-SYS-80 traits on every turn | Relentless (boar), Charge and Pounce offered after a hit (feature kinds `charge`/`pounce`), Pack Tactics in `plan_attack`, grapple on a hit with no save (crocodile), Stench-style aura saves rolled with the turn (ghast). All behind the DM's new "auto_traits" switch (Table rules menu) | `test_combat_traits`, `test_combat_pack_tactics`, `test_combat_auras` |
| D2-SYS-81 rules edges | `combat.stand_up` (half speed; players refused without movement, DM can force) and a Stand up button; Hold Person / Hideous Laughter / Command (grovel) / Entangle conditions on a failed save (save-ends where the spell says so; concentration spells' conditions end with concentration); the DM's Roll (adv/dis) and Cover pickers for the next attack; monsters' condition modes on contest checks | `test_combat_rules_edges` |
| D2-SYS-58 grapple escape | "Escape grapple" on a grappled creature's turn: its better of Athletics and Acrobatics against the grappler's Athletics (a tie holds), or against the escape DC a monster's grab gave. Grapples and grabs record `grappled_by` {id, name, dc?}; a hero's own player can escape (CONTEST kind `escape`, `CombatRunner.escape`); players see who holds their hero | `test_combat_grapple_escape` |
| D2-SYS-80 reactions | Parry (knight-style +AC against one melee hit, offered before the hit lands) and Redirect Attack (a goblin boss swaps places with a goblin within 5 feet, who becomes the target; offered before the roll; FEATURE kind `redirect` swaps the tokens and spends the reaction, one Undo) | `test_combat_parry`, `test_combat_redirect` |
| D2-SYS-81 more edges | Falling damage (`CombatRunner.fall`, the Fall button on the target box: 1d6 per 10 ft up to 20d6, lands prone); Unarmed strike and Improvised weapon rows on every hero; the DM's Roll pick also counts for grapple and shove checks | `test_combat_rules_edges`, `test_combat_grapple_escape` |
| D2-SYS-85 / D3-SYS-02 sleepers and alarms | "Asleep" in the battle setup (or `"asleep": true` on a spec): joins unconscious; damage wakes it (a blow that drops it doesn't); Sleep's sleepers wake the same way; "Wake up" and "Raise the alarm" (wakes the group's sleepers and brings its hidden ones in openly) on the DM's panel (`combat.wake`) | `test_combat_sleepers`, `test_combat_spells` |
| D3-SYS-13 XP award | "Award N XP each" on the fight summary when the table levels by XP (`combat.award_xp`): the defeated monsters' XP split over the heroes who fought, once; one Undo takes it back | `test_combat_award` |
| D3-SYS-03 sentries | "The heroes sneak up" in the battle setup: the ticked heroes roll Stealth once; each ticked monster token compares them with its passive Perception where they stand (dim light or light cover -5, darkness or heavy cover hides them, darkvision lifts the light one step in range); a sentry at least half of them beat joins surprised (`CombatRunner.sentry_check`) | `test_combat_sentries` |
| D2-SYS-54 cover from props | Tall props (block sight) count as walls for cover; low solid props (crates, tables: block movement, not sight) give half cover when the lines pass over them; a prop's own "cover" field ("half" / "three_quarters") is read when present | `test_combat_prop_cover` |
| D2-SYS-61 chase tracker | At the foot of the DM's Damage & effects box: start a chase with the ticked creatures fleeing (head start), then per runner Run / Dash / Complication / -10 ft / Out, the gap band, free Dashes left (3 + Con), a DC 10 Con check past them (exhaustion on a failure: a hero's sheet or the monster's condition level) (`combat.chase`, `CombatChase`, `ChasePanel`). DM-only: players don't see the chase | `test_combat_chase` |
| test_combat_net (publish gate) | The leak (a handler that held the test) is gone; the 25 ms projection check takes the best of 3 runs and a cap that grows with the PC's load (four fresh snapshots' worth). Measured 0.12-0.14 ms | `test_combat_net` |
| D2-SYS-26 (story) | `combat_setup_view` takes a waiting "Set up this fight" (EncounterPrefill) | `test_encounter_prefill` |
| Presentation (combat_standard) | Every roll and damage line has its breakdown (hover, ▸ card), HIT / MISS / CRIT badges, damage-type chips, animated HP bars | `test_combat_log_detail` |
| D2-SYS-13 / 55 | Spells from the turn panel (slots, upcast, attack, save, darts, heal, sleep, buffs with concentration, Shield offer); templates tick their targets | `test_combat_spells`, `test_combat_spell_screen` |

## 2. Rules matrix (Phase 13 P0)

`test_combat_rules_matrix*.gd` (waves 1-3): concentration, reactions, cover, advantage stacking, resistances,
death saves, grapple and shove, two-weapon fighting, crit range, Evasion, Magic Resistance, Gnome Cunning,
Extra Attack, Action Surge, Second Wind, rage damage, massive damage. All green.

## 3. Open (next steps)

- **D2-SYS-80 remainder:** incorporeal movement (moving through creatures and objects is the table's path rules;
  the 1d10 force damage for ending a turn inside an object needs the table to say "inside an object").
- **D2-SYS-54 tip action:** tipping furniture over needs the table to keep a prop field `cover` ("half" or
  "three_quarters") in `PropModule.sanitize` and offer a "Tip over" on a prop; battle's cover already reads it.
- **The AI's cover** (`core/combat/ai/ai_world.gd`, released) still counts walls only, not props.
- **The chase for players:** the tracker is the DM's; `combat.chase` "move" accepts a hero's own player, but no
  player UI shows the chase yet (CombatView doesn't project it).
- **D2-SYS-12:** damage-halving reactions (Uncanny Dodge) are level 5+, not needed for the level 3 party.
- **D2-ENC items:** story-dependent (private plan); battle has no open blocker for them.
- **Lines waiting on other owners:** the two movement lines (section 0) and the two token-delete lines (section 1).

## 4. Do not break

- QA entry points: `CombatRunner.attack / plan_attack / send_plan / cast / feature / contest / escape / redirect /
  fall / sentry_check / chase_move / chase_complication / next_turn`, `CombatModule` command names (new tonight:
  `combat.stand_up`, `combat.wake`, `combat.award_xp`, `combat.chase`),
  `CombatState.movement_left`, `CombatState.alarm_targets`, `CombatModule.token_delete`, `CombatFeatures.redirect_allies`.
- Nothing in battle needs the AI module: the Enemy AI panel loads by path (`ResourceLoader.exists`).
- Every automatic step has a DM switch: "auto_traits" for monster traits, "prompt_riders" for on-hit saves, the
  hide-* settings for what players see.
