# Handoff: heroes (character model, party sheets, rules data)

Story-free by design: this file is committed. The private details (each hero's drafted sheet, sources, the DM's
list of values to confirm) are in the git-ignored `campaign/plan/party_sheet_drafts.md` and `campaign/characters/`.
Written 2026-12-06 05:20, updated 06:45 by the heroes + rules data helper. Everything listed as done is landed and
tested in a mirror (test_character* 59/59, test_combat* 137/137, test_death, test_damage, test_concentration,
test_content, test_golden, test_builder, test_heroes, test_sheet_ui: no failures of ours; load failures seen were
other streams' work in progress).

How to test anything here (never run Godot on the shared folder):
`bash tools/dev/mirror_test.sh <your mirror> --with=campaign --filter=test_character` (all `test_character*.gd`),
then `--filter=test_content`, `--filter=test_golden`, `--filter=test_rules`, `--filter=test_combat_rules_matrix`.
Without `--with=campaign` the campaign-draft tests skip themselves (players' installs have no drafts).

## 1. Integration lines waiting for other streams (core/combat, services, table)

- **What:** small hookups so the battle and the table use rules data that core already computes.
- **Where / exact lines:**
  - `services/content_service.gd` lines 33 and 79: `PackedStringArray([ContentLibrary.SRD_DIR])` becomes
    `ContentLibrary.builtin_dirs()` (loads `content/lantern_extras`: the homebrew Avian race and the generic story
    items). Until then those load only through `RulesAdapter` (core), not through the content service.
  - `core/combat/combat_runner.gd` `initiative_bonus`: in the character branch also return
    `"mode": (d.get("rolls", {}) as Dictionary).get("initiative", {})`; in `roll_initiative` after
    `req.add_modifier("init", ...)` add `RulesAdapter.apply_roll_mode(req, info.get("mode"))` (exhaustion 1 and
    poisoned give initiative disadvantage).
  - `core/combat/combat_runner.gd` `_save_roll`, after the disadvantage loop:
    `for bd: Dictionary in Effects.dice_bonuses(CombatState.effects(state, c), PackedStringArray(["save", "save." + ability]), {}):`
    `    req.add_dice_modifier(String(bd["source"]), String(bd["formula"]))` (Bless +1d4 and Bane -1d4 on saves;
    attacks already do this).
  - `core/combat/combat_runner.gd` `_check_roll` for heroes: apply `derived["rolls"]["skill.athletics"]` /
    `["skill.acrobatics"]` with `RulesAdapter.apply_roll_mode` (Rage advantage, exhaustion disadvantage).
  - Table: flying tokens can read `derived["speeds"]["fly"]` (a Breakdown); loot piles are in
    `state.heroes.loot` (projected per viewer; each pile has a `place`), taken with `character.loot.take`.
- **Done:** the core side of every line, with tests.
- **Next step:** the owners of those files apply the lines (sent through the orchestrator).
- **Do not break:** `derived` keys `speeds`, `exhaustion`, `dies`, `save_dice`, `rolls["skill.<id>"]`,
  `rolls["initiative"]`, `carrying.items`, `carrying.capacity_breakdown`.

## 2. The party's real sheets (D2-SYS-09)

- **What:** each hero starts from a drafted level-3 sheet; every guessed value is flagged in `meta.unconfirmed`.
- **Where:** `campaign/characters/<hero>.json` (private), loaded by `CharacterIO.load_starter`; DM's list in
  `campaign/plan/party_sheet_drafts.md`.
- **Done:** all five drafts build with no rules warnings; AC, attacks, saves, HP, spell DCs checked by hand in
  `tests/unit/test_character_drafts.gd`.
- **Also:** the public starters (`content/characters/party/*.json`) now carry the story-free mechanical part of
  the same drafts (scores, class, skills, spells, plain SRD gear, all flagged unconfirmed), so a table without the
  DM pack still has real AC and attacks (`test_public_starters_are_playable_without_the_campaign`). If a draft's
  numbers change, copy only species, subspecies, background, classes, abilities, choices, proficiencies,
  spellcasting, currency, xp and plain inventory rows (uid, item, qty, equipped): never item names, notes, story
  items, appearance text or DM notes.
- **Next step:** when a player brings a real sheet, the DM enters it with `character.dm.edit {id, changes, reason}`
  (one undoable step; paths may step into lists) or the player confirms with `character.confirm {id}`.
  A campaign that linked the old bare stubs needs "Start over" (character.reset) on that hero, or phase1 applies
  in `core/heroes/lobby_heroes.gd` `setup_commands`: `if fresh or CharacterIO.should_refresh(CharacterModule.record(state, have[hero]), record):`
  (replaces only a seat character with no ability scores; reset archives the old one).
- **Test:** `--filter=test_character_drafts` with `--with=campaign`.
- **Do not break:** drafts are private: never copy them into `content/` or tests (tests only use ids and numbers).

## 3. Open DM questions that change numbers

- A magic item's unknown powers: the DM adds them as data on the inventory entry
  (`character.dm.edit {id, changes: {"sheet/inventory/<i>/effects": [...]}}`) or as an active effect
  (`character.effect.add {id, key, source, effects}`); both show by name in every breakdown.
- Exhaustion after the day-1 events: `character.exhaustion.set {levels: {id: n}}` sets the whole party at once.

## 4. Sheet UI asks (ui/screens/sheet/NEEDS_FROM_CORE.md)

- Done in core: `CharacterModule.actor_name(state, actor)` (#1), `meta/level_grant_log` written by
  `character.level.grant` (#3); expertise already shares the `proficiencies` field group (#4).
- #2 (a player's sheet roll on the DM's PC): already wired by the sheet helper (`SheetLink.use_table` sets
  `roller = _table_roll` and listens to `Net.sheet_rolled`; `roll_then` waits for the answer), so phase1's ticket 1
  in `docs/qa/tickets/phase1-integration-tickets.md` needs no further lines: applying them again would double the
  roller and the toasts.

## 5. Rules matrix fixes (wave 2) landed

- Armour with `stealth_disadvantage` gives disadvantage on `skill.stealth` (named after the armour); every skill
  has `derived["rolls"]["skill.<id>"]`.
- Rage: `content/srd51/classes_a.json` feature `rage` has effects (advantage on Str checks and saves, resistance to
  bludgeoning, piercing, slashing) while `["raging", "!wearing_heavy_armor"]`; the damage bonus also needs no heavy
  armour (`core/rules/character_rules.gd` `_weapon_attack`).
- Concentration ends (with the spell's sheet effects) at 0 HP, on massive-damage death and on incapacitated,
  paralyzed, petrified, stunned or unconscious (`CharacterOps.ENDS_CONCENTRATION`, `_end_concentration`).
- QA oracle (06:15): damage to a hero at 0 HP clears `sheet/flags/stable`; death-save failures count once per
  hit: `character.hp.damage` takes `"same_hit": true` on every later part of the same hit (a crit still costs
  two). The battle sends it from `core/combat/combat_module.gd` (06:35: applied with a test, landing when its
  run is green). The battle also applied the initiative roll mode and `rolls["skill.<id>"]` in `_check_roll`.
- Tests: `tests/unit/test_character_rules_gaps.gd`. Do not break: the battle's `test_combat_rules_matrix*.gd`
  reads the same data.

## 6. Known limits

- Spell effects reach the sheet only when someone casts them through `character.effect.add {id, spell}` (the
  battle or the sheet's cast button should send it); ending concentration ends them.
- Divine Favor's +1d4 radiant and similar riders on weapon damage are text (`damage[].note`), not effects.
