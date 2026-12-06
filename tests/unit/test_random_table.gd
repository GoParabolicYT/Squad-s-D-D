extends TestCase
## The random tables engine (Phase 9.9): dice, weights, nesting, inline dice and choices, secret and open
## rolls, the DM's own tables, and the shipped generators.

const DM := CommandContext.DM

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func after_each() -> void:
	RandomTableModule.use_dice(Callable())


func run(type: StringName, payload: Dictionary) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new("dm", DM, 1000))


## Dice that roll the given numbers in order (then the highest face).
func fixed(rolls: Array) -> Callable:
	var queue := rolls.duplicate()
	return func(sides: int) -> int: return int(queue.pop_front()) if not queue.is_empty() else sides


func test_dice_tables_pick_by_range() -> void:
	var e := RandomTables.new()
	assert_ok(e.add_table({"id": "t", "dice": "1d6", "entries": [{"range": [1, 2], "text": "low"}, {"range": [3, 5], "text": "mid"}, {"roll": 6, "text": "high"}]}))
	e.dice = fixed([4])
	assert_eq(e.roll("t").value["text"], "mid")
	e.dice = fixed([6])
	var r := e.roll("t")
	assert_eq(r.value["text"], "high")
	assert_eq(r.value["rolls"][0], {"table": "t", "roll": 6, "dice": "1d6"})


func test_weighted_tables() -> void:
	var e := RandomTables.new()
	assert_ok(e.add_table({"id": "w", "entries": [{"weight": 3, "text": "common"}, {"text": "rare"}]}))
	e.dice = fixed([3])
	assert_eq(e.roll("w").value["text"], "common")
	e.dice = fixed([4])
	assert_eq(e.roll("w").value["text"], "rare")


func test_nested_tables_inline_dice_and_choices() -> void:
	var e := RandomTables.new()
	assert_ok(e.add_table({"id": "colour", "entries": ["red", "green"]}))
	assert_ok(e.add_table({"id": "thing", "entries": ["A {@colour} box with [[2d6+1]] coins, {left|right} side"]}))
	e.dice = fixed([2, 3, 4, 1])
	assert_eq(e.roll("thing").value["text"], "A green box with 8 coins, left side")


func test_dice_expressions() -> void:
	var e := RandomTables.new()
	e.dice = fixed([3, 5])
	assert_eq(e.roll_dice("2d6*10").value["total"], 80)
	e.dice = fixed([50])
	assert_eq(e.roll_dice("d%").value["total"], 50)
	e.dice = fixed([2, 2])
	assert_eq(e.roll_dice("1d4 + 1d6 - 1").value["total"], 3)
	assert_err(e.roll_dice("2d"), &"bad_dice")
	assert_err(e.roll_dice("1000d6"), &"bad_dice")
	assert_eq(RandomTables.dice_bounds("2d6+3"), Vector2i(5, 15))
	assert_eq(RandomTables.dice_bounds("2d6*10"), Vector2i(20, 120))


func test_bad_tables_are_refused_in_plain_english() -> void:
	assert_err(RandomTables.validate({"id": "x", "entries": []}), &"bad_table")
	assert_err(RandomTables.validate({"id": "X Y", "entries": ["a"]}), &"bad_table")
	var r := RandomTables.validate({"id": "x", "dice": "1d6", "entries": ["no range"]})
	assert_err(r, &"bad_table")
	assert_has(r.message, "every entry needs a range")
	var e := RandomTables.new()
	assert_ok(e.add_table({"id": "gap", "dice": "1d6", "entries": [{"range": [1, 3], "text": "a"}]}))
	e.dice = fixed([5])
	assert_err(e.roll("gap"), &"gap")
	assert_ok(e.add_table({"id": "loop", "entries": ["{@loop}"]}))
	assert_err(e.roll("loop"), &"too_deep")
	assert_err(e.roll("nope"), &"no_table")


func test_the_shipped_generators_all_load_and_roll() -> void:
	var e := RandomTables.new()
	var loaded := e.load_dir()
	assert_ok(loaded)
	assert_eq(e.problems, PackedStringArray(), "every shipped table is valid")
	assert_true(int(loaded.value) >= 30)
	for id: String in ["name_elf", "name_dwarf", "name_any", "tavern", "loot_minor", "loot_moderate", "loot_major", "trinket", "rumour", "weather_winter", "npc_quick"]:
		var r := e.roll(id)
		assert_ok(r, id)
		if r.ok:
			var text := String(r.value["text"])
			assert_false(text.is_empty(), id)
			assert_false(text.contains("{@") or text.contains("[["), "%s is fully expanded: %s" % [id, text])
	for t: Dictionary in e.list():
		assert_false(String(t["id"]).ends_with("_given"), "helper tables stay out of the picker")


func test_secret_and_open_rolls_through_the_module() -> void:
	RandomTableModule.use_dice(fixed([1, 1, 1, 1, 1, 1]))
	assert_ok(run(RandomTableModule.ROLL, {"table": "trinket", "secret": true}))
	assert_ok(run(RandomTableModule.ROLL, {"table": "trinket", "secret": false}))
	var log := RandomTableModule.log_entries(store.state)
	assert_eq(log.size(), 2)
	assert_eq(log[0]["text"], "a wooden whistle that only birds seem to hear")
	var seen: Array = RandomTableModule.project(store.state, {"id": "ana", "role": "player"})["log"]
	assert_eq(seen.size(), 1, "players see open rolls only")
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(RandomTableModule.log_entries(store.state).size(), 1)
	var replica := StateStore.new(StorySample.registry())
	RandomTableModule.use_dice(fixed([9, 9, 9]))
	assert_ok(replica.replay(store.history, StorySample.initial_state()))
	assert_eq(RandomTableModule.log_entries(replica.state)[0]["text"], log[0]["text"], "replays never re-roll")


func test_the_dms_own_tables_live_in_the_campaign() -> void:
	assert_ok(run(RandomTableModule.SAVE, {"table": {"id": "trinket", "name": "Campaign trinkets", "entries": ["a sample pebble"]}}))
	assert_ok(run(RandomTableModule.ROLL, {"table": "trinket"}))
	assert_eq(RandomTableModule.log_entries(store.state).back()["text"], "a sample pebble", "campaign tables replace built-ins")
	var names: Array = RandomTableModule.list(store.state).map(func(t: Dictionary) -> String: return String(t["name"]))
	assert_has(names, "Campaign trinkets")
	assert_false(names.has("Trinket"))
	assert_ok(run(RandomTableModule.DELETE, {"id": "trinket"}))
	assert_err(run(RandomTableModule.SAVE, {"table": {"id": "bad"}}), &"bad_table")
