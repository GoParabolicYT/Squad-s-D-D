extends TestCase
## The game table (GameTableScreen, route "table"): what the DM and the players get around the 3D board.
## A practice table hides the session's buttons; at a hosted table the DM can start a fight, a player sees
## "Join the fight" only while one runs; the turns drawer takes the DM's tool panel's place; the battle
## screen's link knows who is looking and whose dice roll; and the DM calling everyone back closes the table.
## Also the docks: the chat under the turns, a player's HUD, the DM's tracker, and the slots for the battle
## panel and the dice tray. Hosted with Net.host_local (loopback, no network); the HUD and tracker are also
## fed a fight built with the battle tests' kit.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var screen: GameTableScreen
var dm_seat: ClientSession
var _made: Array[Node] = []


func after_each() -> void:
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	if screen != null and is_instance_valid(screen):
		screen.on_exit()
		screen.queue_free()
	screen = null
	if dm_seat != null:
		Net.seat = dm_seat  # a test may have sat Net at a test player's seat
	dm_seat = null
	Store.close()
	Net.stop()
	await wait_frames(3)


## Lets the loopback table run: messages both ways, and Net's own frame (the host's tick).
func settle(frames: int = 6) -> void:
	for i in frames:
		Net.poll()
		await wait_frames()


func phase_of(seat: ClientSession) -> String:
	return String(seat.lobby.get("phase", ""))


## Net wires a seat to its lobby, notice and turn signals once (host_local now does it for the DM's seat; a
## test player stands in for a player's own PC, where joining wires it): wire it if it isn't yet.
func wire(seat: ClientSession) -> void:
	if not seat.lobby_changed.is_connected(Net._on_seat_lobby):
		Net._wire_seat(seat)


## A table hosted on this PC with the session started (the lobby's "start"), the DM's seat in Store.
func host() -> void:
	dm_seat = Net.host_local("Dee")
	wire(dm_seat)
	Store.open(dm_seat)
	await settle()
	assert_true(Store.is_open(), "the DM's seat joined")
	assert_ok(dm_seat.lobby_request("start"))
	await settle()
	assert_eq(phase_of(dm_seat), "playing", "the session started")


## Sits Store and Net at a test player's seat, as a player's own PC would be.
func sit_as_player(player_name: String = "Pip") -> ClientSession:
	var p := Net.add_test_player(player_name)
	await settle()
	Store.open(p)
	Net.seat = p
	wire(p)
	await settle()
	assert_true(p.is_joined(), "the test player joined")
	return p


## A fight the DM starts: one goblin with a fixed initiative (no dice needed).
const GOBLIN := {"monster": "goblin", "name": "Goblin 1", "init": 15, "tiebreak": 5}


func enter() -> GameTableScreen:
	screen = GameTableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()
	return screen


func test_a_practice_table_hides_the_session_buttons() -> void:
	var t := enter()
	assert_true(t.practice, "no table open: TableScreen's practice table")
	assert_false(t.online)
	for b: Button in [t.fight_button, t.scene_button, t.turns_button, t.sheet_button, t.world_button]:
		assert_false(b.visible, "%s is for a hosted table" % b.name)
	assert_false(t.turns_drawer.visible)
	assert_true(t.dm_panel.visible, "the practice table's DM tools are there")


func test_the_dm_gets_start_a_fight_and_the_scene_button() -> void:
	await host()
	var t := enter()
	assert_true(t.online, "the hosted table, not a practice one")
	assert_true(t.fight_button.visible)
	assert_eq(t.fight_button.text, "Start a fight")
	assert_true(t.fight_button.tooltip_text.length() > 10, "it says what it does")
	assert_true(t.scene_button.visible, "the DM can set the scene")
	assert_eq(t.scene_button.text, "Set the scene")
	assert_false(t.sheet_button.visible, "the DM has no hero sheet of their own here")
	assert_true(t.turns_button.visible and t.world_button.visible)
	assert_false(t.turns_drawer.visible, "the DM opens turns when they need them")


func test_the_turns_drawer_takes_the_dm_panels_place() -> void:
	await host()
	var t := enter()
	assert_true(t.dm_panel.visible)
	t.toggle_turns()
	assert_true(t.turns_drawer.visible)
	assert_false(t.dm_panel.visible, "both sit on the left: one at a time")
	assert_eq(t.turns_button.text, "Hide turns")
	assert_eq(t.turns_box.get_child_count(), 3, "the DM's queue, a rule and a planner to play a hero")
	assert_true(t.turns_box.get_child(0) is TurnQueue)
	t.toggle_turns()
	assert_false(t.turns_drawer.visible)
	assert_true(t.dm_panel.visible, "the table tools come back")


func test_a_player_sees_join_the_fight_only_while_one_runs() -> void:
	await host()
	await sit_as_player()
	var t := enter()
	assert_true(t.online)
	assert_false(t.fight_button.visible, "no fight, no button")
	assert_false(t.scene_button.visible, "setting the scene is the DM's")
	assert_true(t.sheet_button.visible, "a player's own sheet is one click away")
	assert_true(t.turns_drawer.visible, "players plan their turn: open from the start")
	assert_true(t.turns_box.get_child(0) is TurnPlanner)
	assert_ok(dm_seat.request(CombatModule.START, {"combatants": [GOBLIN]}))
	await settle()
	assert_true(CombatState.is_active(Net.host_store.state), "the host started the fight")
	assert_true(t.fight_running, "the player's copy of the state says a fight is on")
	assert_true(t.fight_button.visible)
	assert_eq(t.fight_button.text, "Join the fight")
	assert_true(t.frame.notices.get_child_count() >= 1, "and a notice says so")
	assert_ok(dm_seat.request(CombatModule.END, {}))
	await settle()
	assert_false(t.fight_button.visible, "the fight is over")


func test_the_battle_link_knows_who_is_looking_and_whose_dice_roll() -> void:
	await host()
	var dm_link := GameTableScreen.combat_link()
	assert_eq(String(dm_link.viewer["role"]), "dm")
	assert_eq(String(dm_link.viewer["id"]), dm_seat.actor)
	assert_true(dm_link.store == dm_seat.store, "the seat's own copy of the state")
	assert_true(dm_link.dice.host == Net.host.dice, "the DM rolls with the table's dice (one DiceHost per table)")
	assert_true(dm_link.is_dm())
	var p := await sit_as_player()
	var player_link := GameTableScreen.combat_link()
	assert_eq(String(player_link.viewer["role"]), "player")
	assert_eq(String(player_link.viewer["id"]), p.actor)
	assert_false(player_link.dice.host == Net.host.dice, "the table's dice are the DM's")
	assert_false(player_link.is_dm())
	assert_true(dm_link.dice.rolled.is_connected(Net.note_combat_roll), "the DM's fight rolls join the table's recent rolls")


func test_the_dm_calling_everyone_back_closes_the_table() -> void:
	await host()
	var t := enter()
	var backs := [0]
	var on_back := func() -> void: backs[0] += 1
	Bus.back_requested.connect(on_back)
	assert_true(t.handle_back(), "Esc at the table opens the table's menu")
	for m: Node in tree.get_nodes_in_group(Modal.OPEN_GROUP):
		(m as Modal).close(false)
	assert_ok(dm_seat.lobby_request("back_to_lobby"))
	await settle()
	Bus.back_requested.disconnect(on_back)
	assert_eq(phase_of(dm_seat), "lobby")
	assert_eq(backs[0], 1, "the table follows the DM back to the lobby")
	assert_false(t.handle_back(), "and lets the router close it instead of opening the menu")
	await wait_frames(2)


# ------------------------------------------------------------------------------------------------ docks

func test_the_chat_is_docked_folded_for_the_dm_and_counts_new_lines() -> void:
	await host()
	var t := enter()
	assert_true(t.chat_dock.visible, "a hosted table has the chat")
	assert_not_null(t.chat_panel)
	assert_false(t.chat_box.visible, "the DM's is folded: the table tools are on that side")
	assert_true(t.chat_panel.submit("Hello, table").ok)
	await settle()
	assert_true(t.chat_toggle.text.contains("1 new"), "folded, it says something was said: " + t.chat_toggle.text)
	t.toggle_chat()
	assert_true(t.chat_box.visible)
	assert_eq(t.chat_toggle.text, "▾ Chat")


func test_a_players_chat_and_turns_are_open() -> void:
	await host()
	await sit_as_player()
	var t := enter()
	assert_true(t.chat_box.visible, "players talk: open from the start")
	assert_true(t.turns_drawer.visible)
	assert_eq(t.left_column.get_child(t.left_column.get_child_count() - 1), t.chat_dock, "the chat sits under the turns")
	assert_false(t.dm_tracker.visible, "the tracker is the DM's")


func test_a_practice_table_has_no_chat_hud_or_tracker() -> void:
	var t := enter()
	assert_false(t.chat_dock.visible)
	await wait_frames(2)
	assert_false(t.player_hud.visible)
	assert_false(t.dm_tracker.visible)


func test_the_slots_for_the_battle_panel_the_dice_tray_and_the_sheet() -> void:
	var t := enter()
	await wait_frames(2)
	for slot: Control in [t.combat_dock, t.dice_tray_slot, t.sheet_drawer]:
		assert_eq(slot.get_parent(), t.hud)
	for slot: Control in [t.combat_dock, t.dice_tray_slot]:
		assert_eq(slot.mouse_filter, Control.MOUSE_FILTER_IGNORE, "%s never blocks the board" % slot.name)
	assert_eq(t.dice_tray_slot.get_index(), 0, "the dice roll under the table's panels")
	assert_true(t.combat_dock.get_index() > t.player_hud.get_index(), "the battle panel docks over them")
	assert_eq(t.combat_dock.anchor_left, 1.0, "the battle docks on the right")
	assert_eq(t.combat_dock.offset_right - t.combat_dock.offset_left, float(GameTableScreen.DOCK_WIDTH))
	assert_eq(t.dice_tray_slot.offset_right - t.dice_tray_slot.offset_left, GameTableScreen.TRAY_SIZE.x)
	assert_eq(t.dice_tray_slot.offset_bottom - t.dice_tray_slot.offset_top, GameTableScreen.TRAY_SIZE.y)
	assert_false(t.sheet_drawer.visible, "the sheet drawer opens on demand")
	assert_eq(t.roll_cards_slot.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	assert_true(t.roll_cards_slot.offset_bottom <= t.dice_tray_slot.offset_top, "roll cards sit above the tray")
	assert_eq(t.roll_cards_slot.offset_right - t.roll_cards_slot.offset_left, GameTableScreen.TRAY_SIZE.x, "as wide as it")
	assert_eq(t.roll_cards_slot.alignment, BoxContainer.ALIGNMENT_END, "stacked up from the tray")
	assert_true(t.roll_cards_slot.get_index() < t.player_hud.get_index(), "under the table's panels")


func test_the_bottom_docks_keep_clear_of_a_letterbox_band() -> void:
	var t := enter()
	t.hud.size = Vector2(1920, 1080)
	t.letterbox = 60.0 / 1080.0  # 16:9 with the bars in
	t._fit_bands()
	var band := 60.0
	for c: Control in [t.player_hud, t.actions_corner, t.left_column, t.sheet_drawer]:
		assert_true(-c.offset_bottom > band, "%s sits above the band" % c.name)
	t.letterbox = 0.0
	t._fit_bands()
	assert_eq(t.player_hud.offset_bottom, -float(UiTokens.SPACE_2), "no bands: down to the edge")
	# The board's CinematicView says how tall its bars are, as they ease in or the window changes.
	var cine := t.find_child("CinematicView", false, false) as CinematicView
	assert_not_null(cine, "the board is drawn in a CinematicView")
	if cine != null:
		cine.bands_changed.emit(0.1)  # 16:10
		assert_eq(t.letterbox, 0.1)
		assert_eq(t.player_hud.offset_bottom, -(108.0 + UiTokens.SPACE_2), "the docks follow the bars")
		cine.bands_changed.emit(0.0)
		assert_eq(t.player_hud.offset_bottom, -float(UiTokens.SPACE_2), "bars off: back down")


## D2-SYS-10: a hero's sheet opens in the drawer beside the board (SheetPanel), the same hero again or its
## Close puts it away, and another hero swaps into the same drawer.
func test_a_heros_sheet_opens_in_the_drawer_beside_the_board() -> void:
	await host()
	var ann := Kit.pc(Net.host_store, "Ann's Hero", "p1")
	var bo := Kit.pc(Net.host_store, "Bo's Hero", "p2")
	await settle()
	var t := enter()
	t.open_sheet(ann)
	await wait_frames(2)
	assert_true(t.sheet_drawer.visible, "the drawer opens")
	var panel := t.sheet_panel as SheetPanel
	assert_not_null(panel, "with the sheet panel in it")
	if panel == null:
		return
	assert_eq(panel.get_parent(), t.sheet_drawer)
	assert_eq(panel.id, ann)
	t.open_sheet(bo)
	assert_eq(panel.id, bo, "another hero swaps into the same drawer")
	assert_true(t.sheet_drawer.visible)
	t.open_sheet(bo)
	assert_false(t.sheet_drawer.visible, "the same hero again puts it away")
	t.open_sheet(ann)
	panel.closed.emit()
	assert_false(t.sheet_drawer.visible, "Close puts it away")


func test_the_dm_docks_the_fight_beside_the_board() -> void:
	await host()
	var t := enter()
	assert_ok(dm_seat.request(CombatModule.START, {"combatants": [GOBLIN]}))
	await settle()
	assert_true(t.big_view_button.visible, "the whole battle screen is one click away")
	t.open_fight()
	await wait_frames(3)
	assert_true(t.fight_docked(), "the battle docks; the board stays")
	assert_eq(t.combat_dock_node.get_parent(), t.combat_dock)
	assert_eq(t.combat_dock_node.link.map_id, t.view.map_id)
	assert_false(t.dm_tracker.visible, "the dock has the order: the tracker steps aside")
	t.open_fight()
	await wait_frames(2)
	assert_false(t.fight_docked(), "the fight button hides it again; the fight goes on")


## D2-AI-01: while the battle dock previews a monster's move, the board draws that path; another map's
## preview, the preview ending, or the dock closing clears it.
func test_the_ai_preview_is_drawn_on_the_board() -> void:
	await host()
	var t := enter()
	assert_ok(dm_seat.request(CombatModule.START, {"combatants": [GOBLIN]}))
	await settle()
	t.open_fight()
	await wait_frames(2)
	var dock := t.combat_dock_node
	assert_not_null(dock)
	if dock == null:
		return
	dock.ai_preview.emit({"map": t.view.map_id, "cells": [[1, 1], [2, 1], [3, 2]], "label": "Goblin 1: to the door"})
	assert_not_null(t.view.overlay._path_node, "the planned move is on the board")
	dock.ai_preview.emit({"map": "some_other_map", "cells": [[0, 0]], "label": "elsewhere"})
	assert_null(t.view.overlay._path_node, "another map's preview isn't drawn here")
	dock.ai_preview.emit({"map": t.view.map_id, "cells": [[1, 1]], "label": "again"})
	dock.closed.emit()
	assert_null(t.view.overlay._path_node, "closing the dock clears it")
	var mine: Array[Vector2] = [Vector2(4, 4)]
	var none: Array[Vector2] = []
	t.view.overlay.show_path(mine, none, "a move being dragged", true, t.view.mpc)
	dock.ai_preview.emit({})
	assert_not_null(t.view.overlay._path_node, "a path the AI didn't draw is left alone")


func test_the_player_hud_shows_the_hero_and_their_turn() -> void:
	var s := Kit.store()
	var chr := Kit.pc(s, "Test Fighter", "p1")
	var hud := PlayerHud.new()
	tree.root.add_child(hud)
	_made.append(hud)
	hud.show_hero(s.state, "")
	assert_false(hud.visible, "no hero, no HUD")
	hud.show_hero(s.state, chr)
	assert_true(hud.visible)
	assert_eq(hud.name_label.text, "Test Fighter")
	assert_eq(hud.hp_label.text, "28 / 28 HP")
	assert_eq(hud.ac_label.text, "AC 16")
	assert_false(hud.turn_row.visible, "no fight, no turn")
	assert_ok(Kit.start(s, [{"character": chr, "init": 12, "tiebreak": 3}, GOBLIN]))
	hud.show_hero(s.state, chr)
	assert_true(hud.turn_row.visible)
	assert_eq(hud.turn_label.text, "Goblin 1's turn", "the goblin rolled higher")
	assert_eq(hud.pip_labels["action"].text, "● Action")
	assert_eq(hud.move_label.text, "30 ft")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}))
	hud.show_hero(s.state, chr)
	assert_eq(hud.turn_label.text, "Your turn!")
	assert_true(hud.my_turn)
	assert_false(hud.prompt_row.visible, "nothing asked of the hero yet")
	var mine := String(CombatState.by_character(s.state, chr)["id"])
	(s.state["combat"] as Dictionary)["prompts"] = {"pr_t": {"id": "pr_t", "kind": "death_save", "target": mine, "dc": 10, "text": "Test Fighter is dying: roll a death save."}}
	var asked := [0]
	hud.answer_requested.connect(func() -> void: asked[0] += 1)
	hud.show_hero(s.state, chr)
	assert_true(hud.prompt_row.visible, "a save the fight asks of this hero shows on the HUD")
	assert_true(hud.prompt_label.text.contains("death save"))
	(hud.prompt_row.find_child("Answer", true, false) as Button).pressed.emit()
	assert_eq(asked[0], 1, "Answer opens the fight")


func test_the_dm_tracker_lists_the_fight_and_a_row_finds_the_token() -> void:
	var s := Kit.store()
	var chr := Kit.pc(s, "Test Fighter", "p1")
	var tracker := DmTracker.new()
	tree.root.add_child(tracker)
	_made.append(tracker)
	tracker.refresh(s.state, {"heroes": {"s1": {"character_id": chr, "name": "Test Fighter", "owner": "Player 1"}}})
	assert_false(tracker.fighting)
	assert_eq(tracker.entries.size(), 1, "out of a fight: the party's vitals")
	assert_true(String(tracker.entries[0]["words"]).contains("28/28 HP"))
	assert_true(String(tracker.entries[0]["words"]).contains("AC 16"))
	assert_ok(Kit.start(s, [{"character": chr, "init": 12, "tiebreak": 3}, GOBLIN]))
	tracker.refresh(s.state, {})
	assert_true(tracker.fighting)
	assert_eq(tracker.entries.size(), 2)
	assert_true(String(tracker.entries[0]["words"]).begins_with("▶"), "the goblin's turn is marked")
	assert_true(String(tracker.entries[0]["words"]).contains("Goblin 1"))
	assert_true(String(tracker.entries[1]["words"]).contains("Test Fighter"))
	var pressed: Array[String] = []
	tracker.row_pressed.connect(func(m: String, tok: String) -> void: pressed.append(m + "/" + tok))
	(tracker.entries[0]["button"] as Button).pressed.emit()
	assert_eq(pressed, ["/"] as Array[String], "a creature with no token says so (the screen explains)")
	tracker.toggle()
	assert_true(tracker.collapsed)
	assert_true(tracker.header.text.contains("(2)"), "folded, it still says how many")


# ------------------------------------------------------------------------------------------------ reactions

func test_a_reaction_prompt_counts_down_on_the_hud_and_answers() -> void:
	var hud := PlayerHud.new()
	tree.root.add_child(hud)
	_made.append(hud)
	var chosen: Array[String] = []
	hud.reaction_chosen.connect(func(id: String, c: StringName) -> void: chosen.append(id + ":" + String(c)))
	hud.show_reactions({"now_ms": 1000, "reactions": [
		{"id": "react_1", "status": "open", "kind": "opportunity_attack", "text": "The goblin leaves your reach: opportunity attack?", "deadline_ms": 21000},
		{"id": "react_0", "status": "used", "text": "Settled earlier", "deadline_ms": 5000},
	]})
	assert_true(hud.visible, "a reaction shows even before the hero's numbers")
	assert_eq(hud.reaction_rows.size(), 1, "only open prompts")
	var row: Control = hud.reaction_rows["react_1"]["row"]
	assert_eq((hud.reaction_rows["react_1"]["time"] as Label).text, "20s", "the host's deadline, as a countdown")
	(row.find_child("Use", true, false) as Button).pressed.emit()
	assert_eq(chosen, ["react_1:use"] as Array[String])
	assert_true((row.find_child("Skip", true, false) as Button).disabled, "answered once")
	hud.show_reactions({"now_ms": 2000, "reactions": []})
	assert_true(hud.reaction_rows.is_empty(), "the table closed it")
	assert_false(hud.visible)


func test_the_table_asks_a_player_to_react_and_hears_the_answer() -> void:
	await host()
	var p := await sit_as_player()
	var t := enter()
	var answers: Array[String] = []
	Net.host.turns.reaction_answered.connect(func(_id: String, who: String, choice: StringName, _trigger: Dictionary) -> void: answers.append(who + ":" + String(choice)))
	var id := Net.host.turns.ask_reaction(p.actor, "opportunity_attack", {"text": "The goblin leaves your reach: opportunity attack?"}, 20)
	assert_false(id.is_empty())
	await settle()
	assert_true(t.player_hud.reaction_rows.has(id), "the prompt reached the player's HUD")
	var row: Control = t.player_hud.reaction_rows[id]["row"]
	(row.find_child("Use", true, false) as Button).pressed.emit()
	await settle()
	assert_eq(answers, [p.actor + ":use"] as Array[String], "the host heard Use it from that player")
	assert_false(t.player_hud.reaction_rows.has(id), "and the prompt closed")
