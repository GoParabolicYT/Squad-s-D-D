# Handoff: sheet_ui (party screen, character sheet, XP, the hero's copy)

Story-free: this file is committed. Written 2026-12-06 before the 08:00 stop by the sheet_ui stream.

Owned files: `ui/screens/sheet/**`, `ui/screens/builder/**`, `ui/widgets/sheet_*.gd`, `ui/widgets/xp_*.gd`,
`tests/unit/test_sheet_ui*.gd`, `tests/unit/test_builder*.gd`.

How to test anything here (never run Godot on the shared folder):
`bash tools/dev/mirror_test.sh <your mirror> "--filter=test_sheet|test_builder"` runs `test_sheet_ui.gd`,
`test_sheet_ui_xp.gd`, `test_sheet_ui_copy.gd`, `test_sheet_ui_rolls.gd` and `test_builder.gd`. Screenshots of every screen and tab, at any size, with no real hero:
`bash tools/dev/mirror_test.sh <your mirror> --scene=res://ui/screens/sheet/preview/sheet_preview.tscn -- --shot=<dir> --size=1366x768`
(also `--size=2560x1440`; `--only=<tab>` for one tab; it writes `<dir>/<w>x<h>/*.png`). The preview loads the five
generic level-3 sample heroes in `ui/screens/sheet/data/samples/` (none of them is a real player character).

What exists (done, tested): the party screen (`characters_screen.gd`, up to 6 cards, select, award XP, short and
long rest, grant a milestone level, ready-to-level ribbon), the character sheet (`character_sheet_screen.gd` +
`sheet_view.gd` + `sheet_pages.gd`, tabs Overview / Combat / Spells / Inventory / Features / Notes / XP & Level),
every number editable with DM overrides marked, a pulse on live changes, Undo toasts, the XP bar with the latest
DM award under it, the "Level up!" ribbon, reduced motion and high contrast, and the embeddable `SheetPanel`.

Rolls that change the hero (ux audit P0, fixed 2026-12-06): a player's roll at a table is rolled on the DM's PC
and comes back later. `SheetLink.roll_then(request, done)` calls `done(result)` at once or when
`Net.sheet_rolled` brings the answer (`SheetLink.answer` pairs it by the request itself, so several open sheets
never take each other's results). Death saves, hit-die Spend, short-rest hit dice, the level-up HP roll and the
builder's starting gold all use it; "Finish the rest" and "Level up" wait while a roll is on the DM's table, and
the level-up dialog follows the table's `level_up_hp` policy. Tested in `test_sheet_ui_rolls.gd`. **Do not
break:** any new roll whose result changes the sheet must use `roll_then`, never read `roll()`'s return value
(it is `{"pending": true}` on a player's PC).

## 1. The hero's copy on the player's PC (Phase 14 P0): core half still open

- **What:** a player's own heroes and notes are kept as a local copy on their PC, refreshed after every change,
  with "Keep a copy" / "Restore my hero" on the sheet.
- **Where:** `ui/screens/sheet/hero_copy.gd` (`HeroCopy`: keep, latest, differences, restore),
  `ui/screens/sheet/hero_copy_keeper.gd` (`HeroCopyKeeper`: a Node that keeps a copy 1.5 s after a burst of
  changes, and toasts "The DM awarded ... XP"), the "My copy" menu in `character_sheet_screen.gd`, the copy card on
  the Notes tab and the restore dialog in `sheet_pages.gd` (`copy_card`, `keep_copy`, `restore_dialog`).
  Copies go through `CharacterLibrary` (core/campaign), 20 versions each.
- **Done:** all of the UI side, with the fallback path: the DM restores in one undoable `character.dm.edit`;
  a player restores with one `character.edit` per part, and DM-only paths (`sheet/xp`, `sheet/xp_log`,
  `meta/level_grants`, `sheet/overrides`) are never taken from a player's copy. Tested in `test_sheet_ui_copy.gd`.
- **Next exact step (phase1, or net, which takes over some phase1 files from 08:00; routed by the
  orchestrator):** items 5 and 6 of
  `ui/screens/sheet/NEEDS_FROM_CORE.md`. (A) On taking a PLAYER seat:
  `Store.add_child(HeroCopyKeeper.new(Store.seat.store, Store.seat.actor))`; free it on leaving. Until that line
  lands, copies are kept only by the button and the action. (B) `character.copy.restore {id, record, saved_at}`;
  `HeroCopy.restore` switches to it by itself when the registry has it.
- **Test:** `--filter=test_sheet_ui_copy`.
- **Do not break:** `HeroCopy.library_id(id)` must stay stable (same id -> same library folder), and the
  DM-only list in `HeroCopy.DM_ONLY` must match core's DM-only paths.

## 2. Other things the sheet asks of core (NEEDS_FROM_CORE items 1-4)

- **What:** an actor's display name for the award and change history (1); confirmation that a player's sheet
  roll is rolled on the shared 3D dice by the DM's PC (2); `meta/level_grant_log` so the sheet can say who
  granted a milestone level and when (3); keep `sheet/proficiencies/expertise` in the same field group as
  `sheet/proficiencies/skills` (4).
- **Where:** `ui/screens/sheet/NEEDS_FROM_CORE.md` has the exact API for each.
- **Done:** the sheet works without them: `SheetCore.actor_label` shows "You", "DM" or the id; the XP tab shows
  the grant count.
- **Next exact step:** core / dice owners decide; then use `actor_name` in `SheetCore.actor_label` and read
  `meta/level_grant_log` in `SheetPages` (XP & Level tab, beside the Level up button).
- **Test:** `--filter=test_sheet_ui_xp`.
- **Do not break:** `SheetCore` is the only place the sheet touches core/character; keep it that way.

## 3. Tooltips and the action tree (Phase 13 P0): the builder is not audited yet

- **What:** every control has a tooltip; every action is in the action tree (ux's ActionCatalog); editing is
  obvious; XP the DM gives shows clearly.
- **Where:** actions registered in `character_sheet_screen.gd` `_register_actions()` ("My hero/Keep a copy of my
  hero", "My hero/Restore my hero", "My hero/My XP and awards", "Party/Award XP to this hero", "Party/Level up
  this hero") and in `characters_screen.gd` ("Party/Short rest (selected or everyone)", "Party/Long rest (selected
  or everyone)", "Party/Grant a milestone level"; "Party/Award XP" was already in the seed). The "✎ Editable" chip
  and the latest-award line are in `sheet_view.gd`.
- **Done:** the sheet (all seven tabs) and the party screen pass `test_every_control_has_a_tooltip`.
- **Next exact step:** run the same `_audit` helper (in `tests/unit/test_sheet_ui_copy.gd`) over
  `ui/screens/builder/builder_screen.gd` and the dialogs (`XpAwardDialog`, `LevelUpDialog`, `RestDialog`), and add
  the tooltips it lists.
- **Test:** `--filter=test_sheet_ui_copy`.
- **Do not break:** `SheetView.small()` falls back to the button text as its tooltip when none is given; give a
  real sentence instead whenever you add a button.

## 4. Layout notes for whoever touches the look next

- **What:** the sheet must stay crisp at 1366x768 and 2560x1440.
- **Where:** `sheet_view.gd` `_width_class` (short tab titles under 1400 px), `characters_screen.gd` `_layout`
  (3 cards a row under 2600 px, else 6), `sheet_fx.gd` (the card reveal).
- **Done:** screenshots of the party screen, every tab and the award dialog at both sizes.
- **Next exact step:** none required. At 1366x768 the Overview's last card (resources) sits just under the fold.
- **Test:** the preview command above, then look at the PNGs.
- **Do not break:** `SheetFx.reveal` animates position inside Containers: it must start after layout (the
  delayed `_rise`) and `queue_sort()` the parent at the end, or cards land in the wrong place.
  Reduced motion must keep every tween off (`SheetFx.reduced()`; tested).
