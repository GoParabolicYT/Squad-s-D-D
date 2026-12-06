# Handoff: battle (core/combat, core/encounter, ui/screens/combat, game/combat)

Story-free: this file is committed (no campaign creature, NPC or place names: SRD monsters and invented heroes
only). Written 2026-12-06 by the battle helper: the final version of the night (09:45).

**How to test** (never run Godot on the shared folder; no `--with=assets` needed, the battle tests use no models):
`bash tools/dev/mirror_test.sh <your mirror> "--filter=test_combat|test_attack|test_death|test_concentration|test_encounter|test_monster_panel|test_initiative|test_damage|test_monster_ai|test_snapshot"`
(`test_combat` without the underscore, so `test_combat.gd` itself runs too.)
Last runs: 09:13, that filter plus `test_game_table`: 459 passed, 0 failed. 09:10 (before the siege engines), the full
suite in a code-only copy: 1833 passed, 31 failed, every failure in an asset-dependent suite (audio, cabin, dice board, looks) because
the copy leaves `assets/` out; none of them battle's. `test_powers` and `test_encounter` with the campaign: 23/0.

**How battle worked tonight:** edits go to a private patch copy, a staged code-only copy of the shared folder plus
the patch runs the suite in one mirror, and only files from a green run land in the shared folder.

## 0. Top of the list

- **Last stretch (08:30-09:15), all landed and green:** D6-SYS-02 truce, D7-SYS-08 boss phases, D7-SYS-23 summons and
  shapechanging, D2-SYS-13 caster monsters (their own spell lists and slots), D5-SYS-03 skill challenges in a
  fight, D7-SYS-09 mounted combat, D6-SYS-08 siege engines. Rows in section 1, open ends in section 3.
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
| D2-ENC-10 / D4-SYS-17 non-lethal fights and bouts | "Non-lethal fight" in the battle setup and the Table rules menu (setting `nonlethal`): 0 HP knocks out instead of killing; a hero is stable at once and no blow lands past 0 HP (no death saves, no massive damage). Bouts (`combat.bout`): Yields / Ring-out / Back in the bout on the DM's panel (a hero's own player may yield), and their turns pass them by; "Next bout: restore everyone" in the Table rules menu puts HP back as the bout began (`bout_hp`, noted when the fight went non-lethal), knock-outs and yields cleared, one Undo | `test_combat_nonlethal`, `test_combat_bouts` |
| D3-ENC-01 Intimidate | "Intimidate" beside Grapple and Shove: the actor's Intimidation against the target's Insight, as its action (CONTEST kind `intimidate`, no size limit); what the target does then is the DM's call | `test_combat_intimidate` |
| D3-SYS-05 objects | "Add an object" in the battle setup and the Add panel: presets from the 5e object rules (wooden door AC 15 / 18 HP, iron door, crate or barrel, window, statue, a stone wall section with damage threshold 10), optionally standing for a door or prop on the map. It joins the order but never takes a turn; poison and psychic do nothing to it, nor does a blow under its threshold; at 0 HP it breaks and its door or prop leaves the map, showing players what's behind (one Undo puts it back). Spec `{object: true, ac, hp, threshold?, link? {map, coll, id}}`, `CombatObjects` | `test_combat_objects` |
| D2-SYS-80 incorporeal | Incorporeal Movement: a specter, ghost or wraith that ends its turn inside a solid prop (one that blocks movement) takes 1d10 force, rolled with Next turn (behind "auto_traits") | `test_combat_incorporeal` |
| D5-SYS-90 regeneration | From the stat block: a troll regains 10 HP at the start of its turn; acid or fire switches that off for its next turn; at 0 HP a troll is down, not dead, keeps its turn and dies only if its turn starts and it can't regenerate; an oni needs 1 HP (behind "auto_traits") | `test_combat_regeneration` |
| D5-SYS-04 objectives (part) | "Fight ends at HP" on a monster's or NPC's DM panel (`combat.combatant.update` patch `objective_hp`): when a blow takes it to that HP or below, the DM's log says the objective is reached (players don't see it); ending the fight stays the DM's call. Rounds and tasks: a clock (below) | `test_combat_objective` |
| D6-SYS-03 sides (part) | "On the heroes' side" for added monsters in the battle setup and on a monster's or NPC's DM panel (spec / `combat.combatant.update` patch `ally`): opportunity attacks, Pack Tactics, flanking help and the enemy AI already read `ally`; allies give no XP and don't count toward the setup's difficulty; players see an "ally" chip. A full faction matrix (three sides or more) is not built | `test_combat_sides` |
| D7-SYS-07 legendary prompts (part) | After each other creature's turn, the DM's log says a legendary creature may take a legendary action, while it has some left and can act (log kind `legendary_open`, DM-only) | `test_monster_panel` |
| D6-SYS-06 troops (part) | "As one troop" in the battle setup (spec `troop: N`): N of a monster as one row and one token, HP pooled; its action gives one attack per member still standing; the log says who falls ("Guards lose 2: 4 of 6 still fighting"), and the DM's log asks for a morale check at half strength; a "troop 4/6" chip and a Strength figure for the DM | `test_combat_troops` |
| D2-SYS-81 picker on checks | The DM's Roll pick (advantage / disadvantage) now also counts for a Hide (Stealth) check, as it already did for attacks, grapples, shoves and escapes. The DM's cue lines (objective, morale, legendary) show in the warning colour in the log | `test_combat_rules_edges` |
| D2-SYS-61 chase for players | Players' projection now carries the chase rows they may see (Dashes used only for their own heroes); a hero's panel shows its chase row with Run / Dash for whoever plays it | `test_combat_chase` |
| D5-SYS-10 clocks | Clocks below the chase in the DM's Damage & effects box (`combat.clock`, `CombatClocks`, `ClockPanel`): a name, stages, rounds per stage, what each stage brings; each new round moves running clocks on and logs the stage, the last completes it; Set back (disrupted) / Move on / Stop. The DM's own unless "Players see it" | `test_combat_clocks` |
| D5-SYS-03 skill challenges (in a fight) | "Start a challenge" under the clocks (a name, successes needed, failures it can take): a clock of kind `challenge` (`combat.clock` {op: add, kind: "challenge", name, need, fails} and {op: mark, id, result: success | failure}); Success / Failure / Stop per challenge; each mark logs the tally where players read it, and it ends on enough of either. The round doesn't move it. Out of a fight, and roll requests counting by themselves, are not built (see section 3) | `test_combat_challenges` |
| D6-SYS-02 truce | "Truce" in the Table rules menu (setting `truce`): the first attack, spell, grapple or shove at someone on the other side breaks it. Everyone's log names who struck first ("Goblin breaks the truce!"), the truce turns off, the aggressor gets a "broke the truce" chip (`truce_broken` {id, name, round} at the combat root, DM-side), and the DM's log asks what it costs them. Blows within one side don't count; one Undo puts the truce back. A fight-wide switch, not a zone drawn on the map | `test_combat_truce` |
| D7-SYS-08 boss phases (part) | "Phase N · next at HP" on a monster's or NPC's DM panel (`combat.combatant.update` patch `phase_hp`): when a blow takes it that low it moves on a phase (`phase`, which players see: "Ogre changes!" and a "phase 2" chip); the DM's log says to switch its tactics or stat block, and the DM sets the next threshold. Climbable huge creatures are the table's | `test_combat_phases` |
| D7-SYS-23 summons | "Summoned by <hero>" beside the setup's monster options (the battle setup and the Add panel): the monster joins on the heroes' side with that hero's player as its `owner`, so the player gets its turn and its End my turn and sees its numbers; summons don't count toward the difficulty or give XP | `test_combat_summons` |
| D7-SYS-23 shapechanging | "Change shape" on a monster's or NPC's DM panel (type an SRD monster's id or name) and "Own form" (`combat.shape` {op: swap, id, monster} / {op: revert, id}): the new stat block at its full HP (HP on the token or the row, wherever it lives), its own kept in `shape_from`; at 0 HP it drops back into its own form at the HP it had and the rest of the blow carries over. Players see `form` ("Goblin turns into a wolf!", an "as wolf" chip), not the stat block. A hero's Wild Shape is refused (`pc_shape`): hero HP lives on the sheet | `test_combat_shapes` |
| D7-SYS-09 mounted combat (part) | "Rides ..." on the DM's panel (any creature; `combat.combatant.update` patch `rides` (a mount's id, "" to get down) and `controlled`): a controlled mount's own turn passes while its rider is up (`CombatState.carried`, in both turn skippers) and the log says it can only Dash, Disengage or Dodge; an independent one keeps its turn; getting on or off on your own turn costs half your speed; "riding Horse" / "carries Test Fighter" chips, which players see too. Moving the mount's token with its rider is the table's (section 3) | `test_combat_mounts` |
| D6-SYS-08 siege engines (part) | Ballista and Catapult presets in "Add an object" (and a Wooden gate with damage threshold 5): an object with a shot (`engine` {name, bonus, damage, type, range}, `CombatObjects.engine_action` / `clean_engine`); "Fire: Ballista bolt (+6, 3d10 piercing)" on its DM panel sends an ordinary attack at the ticked target (a crew member's action is the DM's to spend) | `test_combat_engines` |
| D2-SYS-13 caster monsters | A monster with Spellcasting in its stat block (the SRD acolyte, priest, mage...) lists its spells under its stat block on the DM's panel, one button per slot level it has left; it casts with its own DC, attack bonus and caster level (`CombatSpells.numbers` / `spells_for` / `monster_free_slots`), and its slots count down for the fight (`slots_used` {level: n} on its row; `no_slot` when they're gone; one Undo gives one back). Shield is offered for a mage with a slot and its reaction, as for a hero | `test_combat_monster_spells` |
| test_combat_net (publish gate) | The leak (a handler that held the test) is gone; the 25 ms projection check takes the best of 3 runs and a cap that grows with the PC's load (four fresh snapshots' worth). Measured 0.12-0.14 ms | `test_combat_net` |
| D2-SYS-26 (story) | `combat_setup_view` takes a waiting "Set up this fight" (EncounterPrefill) | `test_encounter_prefill` |
| Presentation (combat_standard) | Every roll and damage line has its breakdown (hover, ▸ card), HIT / MISS / CRIT badges, damage-type chips, animated HP bars | `test_combat_log_detail` |
| D2-SYS-13 / 55 | Spells from the turn panel (slots, upcast, attack, save, darts, heal, sleep, buffs with concentration, Shield offer); templates tick their targets | `test_combat_spells`, `test_combat_spell_screen` |

## 2. Rules matrix (Phase 13 P0)

`test_combat_rules_matrix*.gd` (waves 1-3): concentration, reactions, cover, advantage stacking, resistances,
death saves, grapple and shove, two-weapon fighting, crit range, Evasion, Magic Resistance, Gnome Cunning,
Extra Attack, Action Surge, Second Wind, rage damage, massive damage. All green.

## 3. Open (next steps)

- **D2-SYS-80 remainder:** an incorporeal creature moving through creatures and objects is the table's path
  rules (battle already charges the 1d10 force for ending a turn inside a solid prop; walls are segments, so
  "inside a wall" isn't known).
- **D2-SYS-54 tip action:** tipping furniture over needs the table to keep a prop field `cover` ("half" or
  "three_quarters") in `PropModule.sanitize` and offer a "Tip over" on a prop; battle's cover already reads it.
- **The AI's cover** (`core/combat/ai/ai_world.gd`, monster_ai's) still counts walls only, not props;
  `CombatCover` (battle) already counts low props for half cover.
- **Objects:** the AI ignores them (they sit on the monsters' side and have no token); a door broken by a spell's
  area needs the DM to tick it as a target. Objects don't make saving throws of their own yet.
- **D5-SYS-03 remainder:** a roll request's result could count toward a challenge by sending `combat.clock`
  {op: "mark", id, result} (the roll-request owner's call); a challenge out of a fight needs a module of its own
  (a `core/modules.gd` registration).
- **D7-SYS-09 remainder (table):** a rider's token move should carry its mount's token (and the reverse for an
  independent mount): read `rides` / `ridden_by` on the combatants.
- **Not started (P3):** D6-SYS-07 / D7-SYS-16 army and mass
  battles (troops are the start). D6-SYS-08: walls, gates and engines are objects (above); engines
  have no crew rules (who loads, how many actions) beyond the DM's Fire. D7-SYS-07 lair actions from the stat block: the SRD packs (CR 0-10) carry no lair actions, so there's
  only the "Lair actions" row at initiative 20.
- **A hero's Wild Shape** (a level 2+ druid): needs a second HP pool for a hero whose HP lives on the sheet
  (`CharacterModule`); `combat.shape` refuses heroes for now.
- **D2-SYS-12:** damage-halving reactions (Uncanny Dodge) are level 5+, not needed for the level 3 party.
- **D2-ENC items:** story-dependent (private plan); battle has no open blocker for them.
- **Lines waiting on other owners:** the two movement lines (section 0), the two token-delete lines (section 1),
  the table's prop `cover` field and Tip over (above), the table's rider-and-mount token move (above), and a roll
  request counting toward a challenge (above).

## Weakest spots

1. **`core/combat/combat_module.gd`, `_apply_damage` (the non-character branch).** Tonight stacked a lot in one
   place: object threshold, Relentless, dropping out of another form, troop losses and morale, objective, boss
   phase, regeneration, then the drop order (object break, knock-out, regeneration, death). Each is tested on its
   own; combinations aren't (a shapechanged troop, a boss phase crossed by the blow that also ends a shape: the
   phase check compares the form's HP before the blow with the own form's HP after it).
2. **`ui/screens/combat/combatant_panel.gd`, `_dm_tools`.** One wrapping row now holds initiative, reveal, wake,
   alarm, Rides and Controlled mount, players-see-HP, sides, objective HP, phase HP and Change shape / Own form.
   Tests find every control, but nobody looked at it tonight at 1366 x 768 or 4K; it may want a fold or a second
   card.
3. **`core/combat/combat_spells.gd`, caster monsters.** `spells_for` now answers for monsters too, so
   `shield_slot` / `can_shield` (and the AI's Shield question in `core/combat/ai/ai_turn_runner.gd`, monster_ai's)
   offer Shield for a monster mage with a slot and its reaction: right by the rules, untested on the AI path.
   Monster slots live on the fight's row (`slots_used`), so they reset with each new fight. Related for
   monster_ai: a summon has an `owner` (a player runs it); the AI should leave rows with an owner alone.

## 4. Do not break

- QA entry points: `CombatRunner.attack / plan_attack / send_plan / cast / feature / contest / escape / redirect /
  fall / sentry_check / chase_move / chase_complication / next_turn`, `CombatModule` command names (new tonight:
  `combat.stand_up`, `combat.wake`, `combat.award_xp`, `combat.chase`, `combat.bout`, `combat.clock`, `combat.shape`),
  `CombatState.movement_left`, `CombatState.alarm_targets`, `CombatModule.token_delete`, `CombatFeatures.redirect_allies /
  incorporeal / inside_object / regeneration`, `CombatObjects.spec / breakables / preset`, `CombatClocks`,
  `CombatSpells.spells_for / numbers / monster_casting / monster_free_slots`, `CombatState.carried`.
- New class names tonight: `CombatChase`, `ChasePanel`, `CombatObjects`, `CombatClocks`, `ClockPanel`.
- Battle settings (`combat.settings`): `nonlethal` and `truce` joined the list; the Table rules menu shows them.
- New combatant fields: `object`, `threshold`, `link`, `troop` {size, hp_each}, `ally`, `out`, `objective_hp`,
  `phase`, `phase_hp`, `regen_off`, `regen_down`, `shape_from`, `form`, `slots_used`, `rides`, `ridden_by`,
  `controlled`. Players see `object`, `out`, `ally`, `phase`, `form`, `rides`, `ridden_by`, `controlled`.
- New root fields: `chase`, `clocks` (challenges are clocks of kind `challenge`), `bout_hp`, `truce_broken`.
- New log kinds (for audio cues or colours): `bout`, `clock`, `troop`, `morale`, `objective`, `legendary_open`,
  `side`, `truce`, `phase`, `shape`, `mount`.
- Nothing in battle needs the AI module: the Enemy AI panel loads by path (`ResourceLoader.exists`).
- Every automatic step has a DM switch: "auto_traits" for monster traits, "prompt_riders" for on-hit saves, the
  hide-* settings for what players see.
