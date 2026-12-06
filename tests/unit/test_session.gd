extends TestCase
## The session lifecycle (Phases 9.1, 9.13): Prep vs Live, pause, roster, sessions, attendance, breaks,
## records and Stars & Wishes, plus the whole Storyteller projection for a player.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000)


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM, at: int = 1000) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, at))


func test_sessions_start_and_end_with_their_event_range() -> void:
	var before := store.last_seq
	assert_ok(run(SessionModule.START, {"title": "Pilot"}))
	var s := SessionModule.current(store.state)
	assert_eq(s["n"], 1)
	assert_eq(s["start_seq"], before + 1)
	assert_eq(s["attendance"], {"ana": "present", "ben": "present", "cai": "present", "dee": "present"})
	assert_err(run(SessionModule.START, {}), &"already_running")
	assert_ok(run(CalendarModule.ADVANCE, {"hours": 5}))
	assert_ok(run(SessionModule.END, {"xp": 250}))
	s = SessionModule.current(store.state)
	assert_eq(s["end_seq"], store.last_seq)
	assert_eq(s["xp"], 250)
	assert_eq(int(s["world_end"]) - int(s["world_start"]), 300)
	assert_eq(SessionModule.last_finished(store.state)["n"], 1)
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(SessionModule.current(store.state)["end_seq"], 0, "ending can be undone")
	assert_ok(run(SessionModule.END, {}))
	assert_ok(run(SessionModule.START, {}))
	assert_eq(SessionModule.current_number(store.state), 2)
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(SessionModule.current_number(store.state), 1, "so can starting")


func test_attendance_is_taken_by_the_dm() -> void:
	assert_err(run(SessionModule.ATTENDANCE, {"player": "ana", "status": "absent"}), &"no_session")
	assert_ok(run(SessionModule.START, {}))
	assert_ok(run(SessionModule.ATTENDANCE, {"player": "dee", "status": "absent"}))
	assert_eq(SessionModule.current(store.state)["attendance"]["dee"], "absent")
	assert_eq(store.registry.describe(store.history.back()), "Marked dee absent")
	assert_err(run(SessionModule.ATTENDANCE, {"player": "ben", "status": "absent"}, "ana", PLAYER), &"dm_only")
	assert_err(run(SessionModule.ATTENDANCE, {"player": "ben", "status": "asleep"}), &"bad_choice")


func test_the_table_phase_is_the_lobbys_not_ours() -> void:
	# Phase, pause, breaks, the X-card and Lines & Veils live in core/lobby (TableLobby / TableSetup).
	var d := SessionModule.data(store.state)
	for key: String in ["mode", "paused", "break", "safety"]:
		assert_false(d.has(key), "session state has no %s" % key)
	for t: StringName in store.registry.command_types():
		assert_false(String(t).contains("x_card") or String(t).contains("pause"), "no %s command here" % t)


func test_records_and_feedback() -> void:
	assert_ok(run(SessionModule.START, {}))
	assert_ok(run(SessionModule.SET_RECORD, {"recap": "We found the bell.", "xp": 100}))
	assert_ok(run(SessionModule.FEEDBACK, {"kind": "star", "text": "Great bell scene"}, "ana", PLAYER))
	assert_ok(run(SessionModule.FEEDBACK, {"kind": "wish", "text": "More shopping"}, "ben", PLAYER))
	assert_err(run(SessionModule.FEEDBACK, {"kind": "frown", "text": "x"}, "ben", PLAYER), &"bad_choice")
	var fb: Array = SessionModule.data(store.state)["feedback"]
	assert_eq(fb.size(), 2)
	assert_eq(fb[0]["session"], 1)
	var seen := SessionModule.project(store.state, {"id": "ana", "role": "player"})
	assert_eq(seen["feedback"], [], "feedback goes to the DM only")
	assert_false((seen["sessions"]["1"] as Dictionary).has("recap"), "the recap is private until published")
	assert_ok(run(SessionModule.SET_RECORD, {"recap_public": true}))
	assert_eq(SessionModule.project(store.state, {"id": "ana", "role": "player"})["sessions"]["1"]["recap"], "We found the bell.")


func test_roster_and_viewers() -> void:
	var v := StoryModules.viewer_for(store.state, "ana")
	assert_eq(v["party"], "lanterns")
	assert_eq(v["languages"], ["common", "elvish"])
	assert_eq(StoryModules.viewer_for(store.state, "dm")["role"], "dm")
	assert_ok(run(SessionModule.SET_PLAYER, {"player": "eve", "name": "Eve", "character": "Wren Barrow", "languages": ["Common", "Giant"]}))
	assert_eq(SessionModule.roster_entry(store.state, "eve")["languages"], ["common", "giant"])
	var seen := SessionModule.project(store.state, {"id": "ana", "role": "player"})
	assert_false((seen["roster"]["ben"] as Dictionary).has("languages"), "other players' details stay minimal")
	assert_true((seen["roster"]["ana"] as Dictionary).has("languages"))


func test_the_whole_projection_hides_every_secret() -> void:
	StorySample.play_session(store)
	var ana := StoryModules.viewer_for(store.state, "ana")
	var text := JsonUtil.stringify(StoryModules.project(store.state, ana))
	for secret: String in ["smugglers' ledger", "Knows about the tunnels", "Agent of the Night Market", "The Founder's Return", "not entirely human",
			"Each dawn it remembers", "Tonight's beats", "Her contract", "founder's ritual", "Bribes", "srd:monster:spy", "The bell scene was spooky"]:
		assert_false(text.contains(secret), "a player never receives: " + secret)
	for shared: String in ["Testville", "Brother Example", "The Missing Ferryman", "Notice on the tavern door", "Lady Placeholder"]:
		assert_true(text.contains(shared), "a player does see: " + shared)
	var dm_text := JsonUtil.stringify(StoryModules.project(store.state, {"role": "dm"}))
	assert_true(dm_text.contains("smugglers' ledger"), "the DM sees everything")
	assert_true(StoryModules.is_story_event(store.history.back()))
