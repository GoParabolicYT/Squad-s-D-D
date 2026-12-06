# Handoff: battle (core/combat, core/encounter, ui/screens/combat, game/combat)

Story-free: this file is committed. Written 2026-12-06 by the battle helper (draft; final at 08:00).

How to test (never run Godot on the shared folder):
`bash tools/dev/mirror_test.sh <your mirror> "--filter=test_combat_|test_attack|test_death|test_concentration|test_encounter|test_monster_panel|test_initiative|test_damage|test_monster_ai|test_snapshot"`
(no `--with=assets` needed: the battle tests use no models). Last full run: see section 1.

## 0. Top of the list (orchestrator, 06:2x)

- **PERF-014 (P1): landed 06:2x.** `core/combat/combat_tx.gd` copies the `table` root and its `maps` shallowly
  and deep-copies only the maps the fight stands on (`combatants[*].token.map`); any other map is copied the
  moment a table event is about to change it (`MAP_EVENTS`), and any other table event copies the whole root
  first. Tests: `tests/unit/test_combat_tx.gd` (4), plus `test_combat_net`, `test_snapshot` and every combat
  suite green in the same run.
- **Movement in a fight (ui_table #19, P1):** see section 3.

(sections 1-6 follow in the final version)
