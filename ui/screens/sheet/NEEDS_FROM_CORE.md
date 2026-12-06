# What the sheet screens still need from core

The party and character sheet screens (stream `sheet_ui`) talk to core/character only through
`ui/screens/sheet/sheet_core.gd` (`SheetCore`). Everything the build list asked for already exists in core:
`character.xp.award`, `character.level.grant`, `character.exhaustion.set`, `character.override.set`
(`ac`, `hp_max`, `save.*`, `skill.*`, `passive.*`, `initiative`, `speed`, `spell.dc`, `spell.attack`),
`character.confirm` / `character.unconfirm`, `character.give`, `character.rest.group` and `character.policy.set`.
`SheetCore` checks `StateStore.registry.has_command()` and falls back to older commands when one is missing,
so nothing here blocks the session.

These are the gaps left. Each one has the exact API the sheet would call.

## 1. A display name for an actor id (award history, audit trail)

The XP history and the change history show `by` / `actor` (for example `dm`, a seat's actor id). The sheet
wants the person's name.

```gdscript
# core/character/character_module.gd (or the lobby): the name to show for an actor id at this table,
# "" when unknown. "dm" -> the DM's display name.
static func actor_name(state: Dictionary, actor: String) -> String
```

Until then the sheet shows "You", "DM" or the actor id (`SheetCore.actor_label`).

## 2. A player's sheet roll on the shared 3D dice

`SheetLink.use_table()` sends rolls through `Net.sheet_roll(hook)`. On a player's PC the result comes back
through `Net.sheet_rolled`. Please confirm that the DM's PC rolls a player's request in the shared 3D dice
tray, so every screen at the table sees it. The sheet needs no new API for this, only that behaviour
(dice / ui_table side).

## 3. Who granted a milestone level

`meta/level_grants` is a count. The XP & Level tab would like to show "granted by the DM on <date>" next to
the Level up button. Suggested shape, written by `character.level.grant` beside the count:

```
meta/level_grant_log: [{"n": 1, "by": actor, "at": ms}]   # newest last, kept like sheet/xp_log
```

## 4. Expertise through character.edit

The sheet edits `sheet/proficiencies/skills` and `sheet/proficiencies/expertise` (the proficiency dot cycles
none -> proficient -> expertise). Today that works through `character.edit` (owner) and
`character.dm.edit` (DM). Please keep `sheet/proficiencies/expertise` in the same field group as
`sheet/proficiencies/skills` (data/field_groups.json), so a DM lock on proficiencies covers both.
