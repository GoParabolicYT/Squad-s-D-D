Stream: dice (helper: roll cards). See dice.md for the 3D dice.

# Handoff: roll cards (2D cards for everyone's rolls, DM roll requests)

Stream files (all new): `game/dice/cards/dice_roll_cards.gd` (DiceRollCards), `game/dice/cards/dice_request_card.gd`
(DiceRequestCard), `game/dice/cards/dice_roll_icons.gd` (DiceRollIcons), `game/dice/cards/dice_cards_demo.gd` + `.tscn`,
`tests/unit/test_dice_cards.gd` (17 tests).
Done and landed: live roll cards for every player's rolls (outcome styling for success, failure, natural 20, natural 1,
max damage, hidden and secret rolls), motion per roll type (attack, save, initiative, death save, damage, hidden, other),
DM ASKED / COMBAT tags, group-call cards that fill in as each person rolls, DM roll-request cards with a Roll button,
39 procedural line icons, Reduce motion and Reduce flashes honoured, fade after 8 s, at most 6 cards plus "+N more".
Phase 12 P1 (roll outcome effects and roll-type animations, every player sees everyone's rolls): cards side done.

## Public API

- `DiceRollCards.attach(parent: Control, net: Node = null) -> DiceRollCards`. A BoxContainer parent: cards go into
  it (centred, newest first); any other parent: full-rect overlay, then `place(corner, margin)`. Net defaults to the
  `/root/Net` autoload. Also `show_entry(entry)`, `show_call(call)`, `take_view(view)`, `clear()`, readers `texts()`,
  `visible_count()`, `more_text()`, `card_info(i)`, `group_waiting(call_id)`.
- `signal roll_shown(entry: Dictionary, outcome: StringName, origin: String)`: outcome is nat20 / nat1 / success /
  fail / neutral, origin is dm_asked / combat / other (vfx vocabulary). Once per visible card, once per filled
  group-card row. Hidden rolls never emit.
- `DiceRequestCard.attach_requests(parent: Control, net: Node = null) -> Control`: a self-managing stack of the
  DM's open calls for this player, top centre. Its Roll button sends `turn_request("call_roll", {id, seed})`.
  `DiceRequestCard.for_call(call)` builds one card; `signal roll_pressed(call_id)`.
- `DiceRollIcons.make(kind, size) -> Control`, `DiceRollIcons.kind_for(entry) -> String`.

## Integration (ui_table)

- Landed by ui_table in `game_table_screen.gd`: `roll_cards = DiceRollCards.attach(roll_cards_slot)` and
  `roll_cards.roll_shown.connect(_on_roll_shown)` (calls `view.vfx.play_roll_outcome`).
- Not wired yet: the request cards. One line in the HUD build: `DiceRequestCard.attach_requests(hud)`.

## 1. Request cards are not on the table yet

- What: players answer DM calls only through the TurnPlanner's own Roll buttons; the themed request card
  ("The DM asks for a Wisdom (Perception) check", DC chip, advantage chips, big Roll button) is not shown.
- Next step (ui_table): add `DiceRequestCard.attach_requests(<hud control>)`, then hide or drop the TurnPlanner's
  duplicate Roll buttons for the same call. Check that the top-centre stack (offset_top 96, 440 wide) does not
  cover the top bar or the DM tracker at 1366 x 768.
- Test: `test_requests_stack_with_the_real_turn_desk` in test_dice_cards.gd.

## 2. Players see only their own row in group cards

- What: `TurnDesk.calls_for` gives a player only their own target, so a group card on a player's screen shows
  their row only until the others' feed entries arrive; the DM sees every row and the "Group fails / succeeds" line.
- Next step (core/rules owner): send every target's name and done flag (not DC or totals) to players for group calls.

## 3. "DM ASKED" comes only from feed source "call"

- What: a roll counts as DM-asked only when its DiceTableFeed entry has source "call". RollRequest has no
  "requested" flag (same gap as feel.md item 2), so a DM-asked roll made from the sheet shows as "other".

## 4. Things a headless test cannot check

- The icons use draw_colored_polygon; a bad (self-crossing) polygon only errors with a real renderer. Run the demo
  windowed after changing any icon: `bash tools/dev/mirror_test.sh <name> --scene=res://game/dice/cards/dice_cards_demo.tscn -- --render <folder>`
  (saves early / mid / settled frames plus crops of the cards, the request cards and the icon gallery;
  `--reduce-motion` for the comfort check). Last render 07:13: no errors, crops correct, the natural 1 crack sits
  between the outcome word and the total. 19 ms a frame during the burst at 06:52, 32 ms at 07:13 with the machine
  busy with other test copies: worth one quiet re-measure.

## Do not break

- Cards sit in a plain Control slot with the PanelContainer body inside: containers reset child scale and rotation.
- `is_instance_valid(x)` before any `is` check on a card's nodes: the column's owner can free them first (a freed
  instance on the left of `is` logs an error that fails other suites' log checks;
  `test_the_screen_can_free_the_column_with_everything_in_it`).
- Hidden rolls show no digits anywhere (`test_hidden_roll_shows_no_numbers_anywhere`).

## Run

Last run 07:13: 48 passed, 0 failed (test_dice_cards 17, test_game_table, test_game_table_log, test_declarations_table).

`bash tools/dev/mirror_test.sh <name> "--filter=test_dice_cards|test_game_table|test_declarations_table"`
