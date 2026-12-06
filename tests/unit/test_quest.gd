extends TestCase
## Quests and objectives (Phase 9.6): shared, personal and secret, with hidden objectives.

const DM := CommandContext.DM

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


func player(id: String) -> Dictionary:
	return {"id": id, "role": "player", "party": "lanterns"}


func test_scopes_decide_who_sees_a_quest() -> void:
	assert_ok(run(QuestModule.CREATE, {"id": "s", "title": "Shared", "scope": "shared"}))
	assert_ok(run(QuestModule.CREATE, {"id": "p", "title": "Personal", "scope": "personal", "owners": ["ana"]}))
	assert_ok(run(QuestModule.CREATE, {"id": "x", "title": "Secret", "scope": "secret"}))
	assert_eq(QuestModule.project(store.state, player("ana")).keys().size(), 2)
	assert_eq(QuestModule.project(store.state, player("ben")).keys(), ["s"])
	assert_eq(QuestModule.project(store.state, {"role": "dm"}).keys().size(), 3)
	assert_err(run(QuestModule.CREATE, {"title": "Nobody's", "scope": "personal"}), &"no_owner")


func test_hidden_objectives_and_dm_notes_stay_hidden() -> void:
	assert_ok(run(QuestModule.CREATE, {"id": "q", "title": "The Missing Ferryman", "notes": "He's in the tunnels", "objectives": [{"text": "Ask around"}, {"text": "Find the tunnel", "hidden": true}]}))
	var seen: Dictionary = QuestModule.project(store.state, player("ana"))["q"]
	assert_eq((seen["objectives"] as Array).size(), 1)
	assert_false(JsonUtil.stringify(seen).contains("tunnel"))
	assert_ok(run(QuestModule.SET_OBJECTIVE, {"id": "q", "objective": "o2", "hidden": false}))
	seen = QuestModule.project(store.state, player("ana"))["q"]
	assert_eq((seen["objectives"] as Array).size(), 2, "revealed when the DM says so")


func test_objectives_progress_and_status_with_undo() -> void:
	assert_ok(run(QuestModule.CREATE, {"id": "q", "title": "Ferryman", "objectives": ["Ask around"]}))
	assert_ok(run(QuestModule.ADD_OBJECTIVE, {"id": "q", "text": "Search the bank"}))
	assert_ok(run(QuestModule.SET_OBJECTIVE, {"id": "q", "objective": "o2", "state": "done"}))
	assert_eq(store.registry.describe(store.history.back()), "Ferryman: done: Search the bank")
	assert_err(run(QuestModule.SET_OBJECTIVE, {"id": "q", "objective": "o9", "state": "done"}), &"not_found")
	assert_ok(run(QuestModule.SET_STATUS, {"id": "q", "status": "done"}))
	assert_eq(store.registry.describe(store.history.back()), "Completed the quest \"Ferryman\"")
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(QuestModule.quest(store.state, "q")["status"], "active")
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(QuestModule.quest(store.state, "q")["objectives"][1]["state"], "open")


func test_sorted_lists_active_quests_first() -> void:
	assert_ok(run(QuestModule.CREATE, {"id": "a", "title": "A"}))
	assert_ok(run(QuestModule.CREATE, {"id": "b", "title": "B"}))
	assert_ok(run(QuestModule.SET_STATUS, {"id": "a", "status": "done"}))
	var order: Array = QuestModule.sorted(QuestModule.all(store.state)).map(func(q: Dictionary) -> String: return String(q["id"]))
	assert_eq(order, ["b", "a"])
