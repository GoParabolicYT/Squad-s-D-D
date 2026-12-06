extends TestCase
## The game table (GameTableScreen, route "table"): what the DM and the players get around the 3D board.
## A practice table hides the session's buttons; at a hosted table the DM can start a fight, a player sees
## "Join the fight" only while one runs; the turns drawer takes the DM's tool panel's place; the battle
## screen's link knows who is looking and whose dice roll; and the DM calling everyone back closes the table.
## Hosted with Net.host_local (loopback, no network), pumped by hand.

var screen: GameTableScreen
var dm_seat: ClientSession


func after_each() -> void:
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


## A table hosted on this PC with the session started (the lobby's "start"), the DM's seat in Store.
func host() -> void:
	dm_seat = Net.host_local("Dee")
	# host_local leaves its seat off Net.lobby_changed (host_online and joining wire theirs): wire it as a real
	# table's is, so the screen hears the lobby like it does at the table.
	Net._wire_seat(dm_seat)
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
	Net._wire_seat(p)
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
