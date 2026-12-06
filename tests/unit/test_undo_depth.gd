extends TestCase
## How far Undo and Redo reach (the owner's rule, 2026-12-06): 25 actions back and 25 forward.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER

var store: StateStore


func before_each() -> void:
	store = StateStore.new(Modules.registry(), Modules.initial_state())


func add(n: int, actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(CounterModule.ADD, {"amount": n}), CommandContext.new(actor, role))


func undo(actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(StateStore.UNDO), CommandContext.new(actor, role))


func redo(actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(StateStore.REDO), CommandContext.new(actor, role))


func counter() -> int:
	return CounterModule.value(store.state)


func test_the_reach_is_25() -> void:
	assert_eq(StateStore.UNDO_DEPTH, 25)


func test_25_back_and_25_forward() -> void:
	for i in 30:
		assert_ok(add(1))
	assert_eq(counter(), 30)
	for i in 25:
		assert_ok(undo(), "undo %d of 25" % (i + 1))
	assert_eq(counter(), 5, "the newest 25 actions are undone")
	assert_err(undo(), &"undo_limit", "a 26th undo is refused")
	for i in 25:
		assert_ok(redo(), "redo %d of 25" % (i + 1))
	assert_eq(counter(), 30, "all 25 come back")
	assert_err(redo(), &"nothing_to_redo")


func test_a_short_history_says_nothing_to_undo_not_the_limit() -> void:
	assert_ok(add(2))
	assert_ok(undo())
	assert_err(undo(), &"nothing_to_undo")


func test_the_reach_follows_new_actions() -> void:
	for i in 26:
		assert_ok(add(1))
	for i in 25:
		assert_ok(undo())
	assert_err(undo(), &"undo_limit", "the first action is out of reach")
	assert_eq(counter(), 1)
	assert_ok(add(100))
	assert_ok(undo(), "the new action is in reach")
	assert_err(undo(), &"undo_limit", "the reach moved on with the new action")
	assert_eq(counter(), 1)


func test_exactly_25_actions_can_all_be_undone() -> void:
	for i in 25:
		assert_ok(add(1))
	for i in 25:
		assert_ok(undo())
	assert_eq(counter(), 0)
	assert_err(undo(), &"nothing_to_undo", "nothing older exists, so it isn't the limit")


func test_redo_never_reaches_more_than_25_forward() -> void:
	for i in 25:
		assert_ok(add(1))
	for i in 25:
		assert_ok(undo())
	assert_ok(add(7, "player_2", PLAYER))
	assert_ok(undo(), "the DM undoes the player's action too: 26 undone")
	var redone := 0
	while redo().ok:
		redone += 1
	assert_eq(redone, 25, "Redo reaches 25 steps forward")


func test_labels_say_why_undo_is_unavailable() -> void:
	for i in 26:
		assert_ok(add(1))
	for i in 25:
		assert_ok(undo())
	var why := store.undo_target("dm", DM)
	assert_err(why, &"undo_limit")
	assert_true(why.message.contains("25"), why.message)


func test_players_keep_their_own_rule_inside_the_reach() -> void:
	assert_ok(add(3, "player_2", PLAYER))
	for i in 25:
		assert_ok(add(1, "player_3", PLAYER))
	assert_err(undo("player_2", PLAYER), &"undo_limit", "their action is older than the newest 25")
	assert_ok(undo("player_3", PLAYER))
