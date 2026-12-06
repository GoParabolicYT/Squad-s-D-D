extends TestCase
## Undo and redo through compensating events (Phase 1.7). The table's rules:
## the DM undoes the latest action at the table; a player undoes their own, until the DM acts after it.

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


func test_undo_adds_history_instead_of_erasing_it() -> void:
	assert_ok(add(5))
	assert_ok(undo())
	assert_eq(counter(), 0)
	assert_eq(store.history.size(), 2, "the undo is a new event; the original stays")
	var u: GameEvent = store.history.back()
	assert_eq(u.undoes, store.history[0].tx)
	assert_eq(u.payload["by"], -5)


func test_the_dm_undoes_the_latest_action_at_the_table() -> void:
	assert_ok(add(1, "player_2", PLAYER))
	assert_ok(add(10, "player_3", PLAYER))
	var target := store.undo_target("dm", DM)
	assert_eq(store.describe_tx(target.value), "Added 10 to the counter")
	assert_ok(undo())
	assert_eq(counter(), 1)
	assert_ok(undo())
	assert_eq(counter(), 0)
	assert_err(undo(), &"nothing_to_undo")


func test_a_player_undoes_their_own_action_past_other_players() -> void:
	assert_ok(add(3, "player_2", PLAYER))
	assert_ok(add(20, "player_3", PLAYER))
	assert_ok(undo("player_2", PLAYER))
	assert_eq(counter(), 20, "player 3's +20 stays")
	assert_err(undo("player_2", PLAYER), &"nothing_to_undo")


func test_a_player_cannot_undo_past_the_dm() -> void:
	assert_ok(add(3, "player_2", PLAYER))
	assert_ok(add(100))
	var r := undo("player_2", PLAYER)
	assert_err(r, &"dm_acted")
	assert_has(r.message, "only the DM")
	assert_eq(counter(), 103)


func test_redo_reapplies_and_a_new_action_clears_it() -> void:
	assert_ok(add(4))
	assert_ok(add(6))
	assert_ok(undo())
	assert_ok(undo())
	assert_eq(counter(), 0)
	assert_ok(redo())
	assert_eq(counter(), 4, "the most recently undone action comes back first")
	assert_ok(redo())
	assert_eq(counter(), 10)
	assert_err(redo(), &"nothing_to_redo")
	assert_ok(undo())
	assert_ok(add(1))
	assert_err(redo(), &"nothing_to_redo", "a new action clears what you could redo")


func test_redo_stacks_are_per_person() -> void:
	assert_ok(add(2, "player_2", PLAYER))
	assert_ok(undo("player_2", PLAYER))
	assert_err(redo("player_3", PLAYER), &"nothing_to_redo")
	assert_ok(redo("player_2", PLAYER))
	assert_eq(counter(), 2)


func test_undo_is_refused_when_it_would_break_the_rules_now() -> void:
	assert_ok(add(600, "player_2", PLAYER))
	assert_ok(add(-600, "player_3", PLAYER))
	assert_ok(add(-999, "player_3", PLAYER))
	# Player 2 undoes their +600: the counter would go from -999 to -1599.
	var r := undo("player_2", PLAYER)
	assert_err(r, &"too_low")
	assert_has(r.message, "Can't undo \"Added 600 to the counter\"")
	assert_eq(counter(), -999, "nothing changed")
	assert_eq(store.history.size(), 3, "and nothing was written")


func test_undoing_a_set_still_works_after_others_add() -> void:
	assert_ok(store.dispatch(Command.create(CounterModule.SET, {"value": 50}), CommandContext.new("dm", DM)))
	assert_ok(add(5, "player_2", PLAYER))
	assert_ok(undo())  # the DM undoes the latest: player 2's +5
	assert_ok(undo())  # then the set
	assert_eq(counter(), 0)


func test_undo_labels_describe_the_action() -> void:
	assert_ok(add(-7, "player_2", PLAYER))
	var t := store.undo_target("player_2", PLAYER)
	assert_eq(store.describe_tx(t.value), "Took 7 off the counter")
	assert_eq(store.transactions().size(), 1)
	assert_ok(undo("player_2", PLAYER))
	assert_true(bool(store.transactions()[0]["undone"]))
