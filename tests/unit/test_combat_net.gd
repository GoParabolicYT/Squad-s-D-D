extends TestCase
## The battle over the network (perf ticket: every turn change used to resync all players). A state change
## reaches a player as a small projected delta: no resync, a few KB at most, quick to build, and a player's
## replica that applies the deltas ends up exactly where a fresh projected snapshot would put it, hidden
## monsters still hidden. Only starting a fight asks for a snapshot.

const Kit := preload("res://tests/unit/test_combat_kit.gd")
const MAX_BYTES := 4096
const MAX_MS := 25.0

var s: StateStore
var vis: Visibility
var pc := ""
var viewer := {"id": "p1", "role": "player"}
var replica := {}
var batches: Array = []


func before_each() -> void:
	s = Kit.store()
	vis = Visibility.new(s.registry)
	pc = Kit.pc(s, "Test Fighter", "p1")
	Kit.pc(s, "Sample Rogue", "p2")
	batches.clear()
	s.events_applied.connect(func(evts: Array[GameEvent]) -> void: batches.append(evts))


func _cid(name: String) -> String:
	return Kit.id_of(s, name)


## Sends the last batch to the player as the host would; applies it to the replica. Returns {"bytes", "ms", "resync"}.
func _deliver() -> Dictionary:
	var evts: Array = batches.back()
	var dicts: Array = []
	for e: GameEvent in evts:
		dicts.append(e.to_dict())
	var t0 := Time.get_ticks_usec()
	var out := vis.project_events(dicts, viewer, s.state)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var bytes := JSON.stringify(out["events"]).length()
	for d: Variant in out["events"]:
		var made := GameEvent.from_dict(d as Dictionary)
		assert_ok(made)
		var ge: GameEvent = made.value
		var red := s.registry.reducer_for(ge.type)
		if red.is_valid():
			red.call(replica, ge)
	return {"bytes": bytes, "ms": ms, "resync": bool(out["resync"])}


func test_turns_and_blows_reach_players_as_small_deltas() -> void:
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "init": 15}, {"monster": "ogre", "init": 12},
		{"monster": "ghoul", "init": 18, "hidden": true}, {"monster": "goblin", "name": "Goblin 2", "init": 5}]))
	var start := _deliver()
	assert_true(bool(start["resync"]), "starting a fight sends a snapshot")
	replica = {"combat": CombatView.project(s.state, viewer)}
	var r := Kit.runner(s, [10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10])
	var steps: Array[Callable] = [
		func() -> Result: return r.next_turn(),
		func() -> Result: return r.next_turn(),
		func() -> Result: return Kit.run(s, CombatModule.DAMAGE, {"targets": [_cid("Goblin")], "amount": 3, "type": "slashing"}),
		func() -> Result: return Kit.run(s, CombatModule.CONDITION_ADD, {"target": _cid("Ogre"), "condition": "prone"}),
		func() -> Result: return Kit.run(s, CombatModule.DAMAGE, {"targets": [_cid("Ghoul")], "amount": 4, "type": "radiant"}),
		func() -> Result: return r.next_turn(),
		func() -> Result: return Kit.run(s, CombatModule.UPDATE, {"id": _cid("Ghoul"), "patch": {"hidden": false}}),
		func() -> Result: return r.next_turn(),
		func() -> Result: return Kit.undo(s),
		func() -> Result: return r.next_turn(),
	]
	var worst_bytes := 0
	var worst_ms := 0.0
	for i in steps.size():
		assert_ok(steps[i].call(), "step %d" % i)
		var d := _deliver()
		assert_false(bool(d["resync"]), "step %d: no resync" % i)
		worst_bytes = maxi(worst_bytes, int(d["bytes"]))
		worst_ms = maxf(worst_ms, float(d["ms"]))
	assert_true(worst_bytes < MAX_BYTES, "a step costs a player %d bytes (under %d)" % [worst_bytes, MAX_BYTES])
	assert_true(worst_ms < MAX_MS, "projecting a step takes %.1f ms (under %.0f)" % [worst_ms, MAX_MS])
	# The replica that applied only deltas matches a fresh snapshot.
	var fresh := CombatView.project(s.state, viewer)
	var mine: Dictionary = replica["combat"]
	for k: String in ["round", "order", "current", "turn", "active", "combatants", "prompts", "timers"]:
		assert_eq(JSON.stringify(mine.get(k)), JSON.stringify(fresh.get(k)), "%s matches a fresh snapshot" % k)
	assert_eq((mine["log"] as Array).size(), (fresh["log"] as Array).size(), "the same log lines")


func test_hidden_monsters_never_leak_through_deltas() -> void:
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "ghoul", "name": "Lurker", "init": 18, "hidden": true}]))
	_deliver()
	replica = {"combat": CombatView.project(s.state, viewer)}
	var lurker := _cid("Lurker")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [lurker], "amount": 5, "type": "radiant"}))
	var d := _deliver()
	assert_false(bool(d["resync"]))
	var dicts: Array = []
	for e: GameEvent in batches.back():
		dicts.append(e.to_dict())
	var text := JSON.stringify(vis.project_events(dicts, viewer, s.state)["events"])
	assert_false(text.contains(lurker), "not even its id")
	assert_false(text.contains("Lurker"))
	assert_false((replica["combat"]["combatants"] as Dictionary).has(lurker))
