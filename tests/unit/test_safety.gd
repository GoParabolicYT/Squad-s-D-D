extends TestCase
## Safety tools (Phase 9.14): the Session Zero checklist. Lines & Veils, the X-card and Open Door live in the
## lobby (core/lobby); the DM command center's Safety panel shows them from there.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


func test_session_zero_checklist_comes_from_json() -> void:
	var items := SessionModule.zero_items()
	assert_true(items.size() >= 10)
	var ids: Array = items.map(func(i: Dictionary) -> String: return String(i["id"]))
	assert_has(ids, "x_card")
	assert_has(SessionModule.zero_status_names(), "agreed")
	assert_ok(run(SessionModule.ZERO, {"item": "tone", "status": "agreed", "note": "Heroic with some horror"}))
	assert_eq(SessionModule.data(store.state)["zero"]["tone"], {"status": "agreed", "note": "Heroic with some horror"})
	assert_err(run(SessionModule.ZERO, {"item": "tone", "status": "maybe"}), &"bad_choice")
	assert_err(run(SessionModule.ZERO, {"item": "tone", "status": "agreed"}, "ana", PLAYER), &"dm_only")
	var seen := SessionModule.project(store.state, {"id": "ana", "role": "player"})
	assert_eq(seen["zero"]["tone"]["status"], "agreed", "everyone sees what was agreed")


func test_the_checklist_undoes_and_keeps_notes() -> void:
	assert_ok(run(SessionModule.ZERO, {"item": "death", "status": "talk"}))
	assert_ok(run(SessionModule.ZERO, {"item": "death", "note": "Ask about resurrection"}))
	assert_eq(SessionModule.data(store.state)["zero"]["death"], {"status": "talk", "note": "Ask about resurrection"})
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(SessionModule.data(store.state)["zero"]["death"], {"status": "talk"})
	assert_err(run(SessionModule.ZERO, {"item": "Bad Item!", "status": "agreed"}), &"bad_item")
