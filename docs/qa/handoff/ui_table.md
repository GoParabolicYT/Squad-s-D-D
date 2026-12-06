# Handoff: ui_table (the live game table, host and lobby screens, pause menu, Fix-it entry points)

Stream files (all landed in the live folder, tested in the private mirror `ui_table`, asset-free):

- `ui/screens/game_table/game_table_screen.gd` (GameTableScreen, route `table`), `player_hud.gd`, `dm_tracker.gd`,
  `game_log.gd`, `seat_tools.gd` (new), `door_panel.gd` (new)
- `ui/widgets/fix_it_menu.gd` (new), `ui/widgets/pause_menu.gd`, `ui/widgets/name_picks.gd`, `ui/widgets/hero_select.gd`
- `ui/screens/host_setup_screen.gd`, `ui/screens/lobby_screen.gd`, `ui/screens/join_screen.gd`
- `ui/theme/ui_feedback.gd` (shared with phase1), `core/settings/data/controls.json`
- Tests: `tests/unit/test_game_table.gd`, `test_game_table_log.gd`, `test_ui_chrome.gd`, `test_hero_select.gd`
- QA's `tools/qa/ui_tour.gd`: MORE_SCREENS (host, keybinds, lobby, table_dm, pause_dm), added at QA's request

Run the gate for this stream in a private copy (never on the shared folder):

```
bash tools/dev/mirror_test.sh ui_table "--filter=test_game_table|test_ui_chrome|test_hero_select|test_lobby|test_tooltips|test_help|test_dice_cards"
```

## Landed today (one line per change)

- D2-UI-01: Host setup and the lobby fit the 1280 x 720 room. `HostSetupScreen.fit_choices()` trims setup dropdowns
  (ellipsis, full words on hover); HeroSelect's casting tools sit under the title and its stage is in an
  AspectRatioContainer fed only a height; the lobby's setup dialog tabs are `LobbyScreen.SETUP_TABS_SIZE` (980 x 480).
  Host-path probe: problems=0.
- AI move preview on the board (`_show_ai_preview`): path and label from the battle dock's `ai_preview`; it clears
  only a path it drew.
- The DM's fight dice report to `Net.note_combat_roll` (players' trays and logs show them).
- The bottom docks follow the board CinematicView's `bands_changed` (no fixed letterbox constant).
- Phase 14 Fix-it entry points (`FixItMenu`): Join box ("Trouble joining?"), lobby (DM invite card, player You card),
  pause menu ("Connection trouble…", online). It lists ActionSeed.FIXES by place and opens `ActionSeed.doctor(fix)`.
- SheetPanel in the 460-px sheet drawer (open, swap hero, same hero or Close puts it away).
- UX audit P0 #3: a prompt's Answer only shows the fight (`show_fight`), never closes it.
- UX audit P0 #9: players' Raise hand / Step away / X-card at the table (`SeatTools`, left column).
- UX audit P0 #10: the DM's door at the table (`DoorPanel` in the frame's side slot: Let in / Turn away, Copy join
  code, a notice when someone arrives) and in the DM's pause menu ("At the door").
- UX audit P0 #4: "Your turn, <hero>!" banner and the turn.yours sound on the table (`turn_watch`, `turn_banner`),
  silent while the battle is docked (its own banner does it).
- UX audit P0 #8 (ui_table's part): the DM's Table panel stays when Turns opens (the turns column moves beside it);
  the Turns button counts waiting plans ("Turns (2)").
- UX audit P1 #13 (Q/E say 45°) and #27 (unique node names: TurnsButton; lobby CopyInvite, NewCode,
  ConnectionHelp, RaiseHand, StepAway).
- `ui_feedback.gd`: the `closed` sound handler takes zero or one argument (HelpBar, SheetPanel, the dice tray).
- Dice stream's live roll cards attached in `roll_cards_slot` (`DiceRollCards.attach`).
- Roll outcomes on the board (phase 12): each shown roll card plays vfx's `play_roll_outcome` over the roller's
  token (`_on_roll_shown`; silent, the tray plays the stings; a roller with no token here shows nothing).

## 1. The AI preview's target ring (rest of D2-AI-01)

- **What:** the monster AI's previewed target (`target` cell, `target_token`) gets a ring on the board, so the
  DM sees who the move is for, not only where it goes.
- **Where:** `GameTableScreen._show_ai_preview()` in `ui/screens/game_table/game_table_screen.gd`; the ring needs a
  helper in `game/table/overlay_view.gd` (table's file: send it lines, don't edit it).
- **Done:** the path and its label from the battle dock's `ai_preview` are drawn on the board, and cleared when
  the preview ends, is for another map, or the dock closes.
- **Next exact step:** table adds a ring pair to OverlayView (for example `show_ring(cell: Vector2, color: Color)`
  and `clear_ring()`); then `_show_ai_preview` calls it with `pv.target` next to `show_path`, and clears it
  wherever it clears the path.
- **Test:** in mirror `ui_table`, `--filter=test_the_ai_preview_is_drawn_on_the_board`.
- **Do not break:** `_ai_path_shown`: the table clears only a path it drew, so a move the DM is dragging stays.

## 2. Movement left on the player's HUD (UX audit P1 #19, ui_table's half)

- **What:** the HUD's "<n> ft" shows the movement left this turn (5e), not the turn's full allowance.
- **Where:** `ui/screens/game_table/player_hud.gd`, the `move_label.text` line after the action pips (about line 192).
- **Done:** nothing on the HUD yet; battle is adding `CombatState.movement_left(state, c)` (economy.movement minus
  the token's moved_ft this turn; it works on a player's projected state).
- **Next exact step:** once `static func movement_left` is in `core/combat/combat_state.gd` in the live folder,
  replace the line with `move_label.text = "%d ft" % CombatState.movement_left(state, c)`. Not before: a call to a
  missing static function is a parse error that stops the whole project compiling.
- **Test:** in mirror `ui_table`, `--filter=test_game_table|test_combat_net`.
- **Do not break:** the HUD reads only `CombatState` helpers, never the battle module.

## 3. Waiting on other streams (found while testing ui_table)

- **net:** the "net.root" event has no sentence, so `test_game_table_log.gd ::
  test_every_event_type_the_table_knows_has_a_sentence` is red. The describers are net's.
- **cabin:** `test_app_boot` is red: CabinScene connects its `loaded` signal twice.
- **battle:** UX audit P1 #19. Nothing subtracts `economy.movement` when a token moves (only Dash adds, near
  `combat_module.gd:2041`); `CombatState.movement_left` is battle's (see item 2 for the HUD side).
- **battle:** with the battle panel closed, the table plays only "turn.yours". The fight's other sounds and its
  music come from the battle's own presenter.
- **table:** UX audit P0 #8 (table's part). `table_screen.gd`'s DM panel needs a scroll at 720 px tall and actor
  names instead of raw ids (around line 430).
- **phase1:** `HostSetupScreen.fit_choices()` is a stopgap that trims setup dropdowns after the form is built.
  The proper fix is in `setup_form.gd` (`fit_to_longest_item = false` and a fixed minimum width where the
  dropdowns are made); then `fit_choices` can go.

## Must not break

- `GameTableScreen.combat_link()` is the battle's link for this seat; players never get the host's dice.
- `handle_back()` returns false while following the DM back to the lobby (else Router.back opens the pause menu).
- Node names Help points at: the drawer is `Turns`, the quick button `TurnsButton`, the player's quick `Sheet`,
  `ChatToggle`, `Fight`, `SetScene`. Rename only together with `ui/help/help_tour.gd`.
- Nothing here may set a minimum width from the current width (that ratchets and breaks the 1280 x 720 rule).
- Roster names come only from the local file in the user folder (NamePicks); tests use placeholders.

