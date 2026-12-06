extends TestCase
## D2-SYS-29: Declare -> Rule -> Roll -> Resolve on the REAL table (GameTableScreen, route "table"), not the
## demo. The DM works in the game table's turns drawer (its TurnQueue); the player plans in the TurnPlanner
## their own game table holds. Hosted with Net.host_local over loopback, so every step crosses the same
## network path as at the table: the player declares, the DM rules with one click ("Roll for it"), the Roll
## button appears ready for the player, the DM resolves, and everyone's copy shows the outcome.

var screen: GameTableScreen
var planner: TurnPlanner
var dm_seat: ClientSession


func after_each() -> void:
	if planner != null and is_instance_valid(planner):
		planner.queue_free()
	planner = null
	if screen != null and is_instance_valid(screen):
		screen.on_exit()
		screen.queue_free()
	screen = null
	dm_seat = null
	for m in tree.get_nodes_in_group(Modal.OPEN_GROUP):
		(m as Node).queue_free()
	Store.close()
	Net.stop()
	await wait_frames(3)


func settle(frames: int = 6) -> void:
	for i in frames:
		Net.poll()
		await wait_frames()


func _status(seat: ClientSession) -> String:
	var list: Array = seat.turns.get("declarations", [])
	return String((list.back() as Dictionary).get("status", "")) if not list.is_empty() else ""


func test_declare_rule_roll_resolve_on_the_game_table() -> void:
	dm_seat = Net.host_local("Dee")
	Store.open(dm_seat)
	await settle()
	var sam := Net.add_test_player("Sam")
	var kim := Net.add_test_player("Kim")
	await settle()
	assert_ok(dm_seat.lobby_request("start"))
	await settle()
	screen = GameTableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()
	screen.set_turns_open(true)
	await settle()
	var queue := screen.turns_box.get_child(0) as TurnQueue
	assert_not_null(queue, "the DM's queue is in the game table's turns drawer")
	# Sam declares in the planner his game table holds.
	planner = TurnPlanner.new(sam)
	tree.root.add_child(planner)
	await settle()
	planner.intent.text = "Slip past the guard"
	planner.add_step("action", "Stealth past the guard to the door")
	planner.send()
	await settle()
	assert_eq(_status(dm_seat), "pending", "the DM has it")
	assert_eq(_status(kim), "", "the others don't see a plan until the DM rules on it")
	# The DM rules with one click: Roll for it.
	await settle()
	var rule := queue.find_child("RollForIt", true, false) as Button
	assert_not_null(rule, "the ruling buttons are on the declaration")
	if rule == null:
		return
	rule.pressed.emit()
	await settle(2)
	var ask: Button = null
	for m in tree.get_nodes_in_group(Modal.OPEN_GROUP):
		ask = (m as Node).find_child("AskRoll", true, false) as Button
		if ask != null:
			break
	assert_not_null(ask, "the roll prompt opened")
	if ask == null:
		return
	ask.pressed.emit()
	await settle()
	assert_eq(_status(sam), "roll", "Sam is asked to roll")
	assert_true(planner.roll_button.visible, "his Roll button is there, ready")
	planner.roll_now()
	await settle()
	assert_eq(_status(dm_seat), "rolled", "the roll reached the DM")
	var done := queue.find_child("ResolveSuccess", true, false) as Button
	assert_not_null(done, "the DM resolves it")
	if done == null:
		return
	done.pressed.emit()
	await settle()
	for s: ClientSession in [dm_seat, sam, kim]:
		assert_true(_status(s) in ["done", "resolved", "succeeded", "success"], "%s sees the outcome (%s)" % [s.display_name, _status(s)])
