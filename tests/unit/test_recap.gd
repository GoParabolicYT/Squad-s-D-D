extends TestCase
## "Previously on..." and the end-of-session recap (Phase 9.13), drafted from the event history and safe to
## show the whole table.

const DM := CommandContext.DM

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000)
	StorySample.play_session(store)


func run(type: StringName, payload: Dictionary) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new("dm", DM, 1000))


func test_highlights_mention_only_what_the_table_saw() -> void:
	var events := RecapBuilder.session_events(store.history, SessionModule.record(store.state, 1))
	var lines := RecapBuilder.highlights(store.state, events)
	var text := "\n".join(lines)
	assert_has(text, "Learned about River Wardens.")
	assert_has(text, "Learned that Mara the Fishwife's true name is Lady Placeholder.")
	assert_has(text, "The Missing Ferryman: Search the river bank at night (done).")
	assert_has(text, "Sample Faction rose (now Very High)")
	assert_has(text, "Received \"Sketch of the river tunnels\".")
	assert_has(text, "1 day and 6 hours passed in the world.")
	assert_false(text.contains("ritual"), "a DM-only clock never appears")
	assert_false(text.contains("spooky"), "feedback isn't story")


func test_undone_actions_are_left_out() -> void:
	assert_ok(run(SessionModule.START, {"title": "Two"}))
	assert_ok(run(QuestModule.SET_STATUS, {"id": "q_ferryman", "status": "done"}))
	assert_ok(run(StateStore.UNDO, {}))
	assert_ok(run(SessionModule.END, {}))
	var draft := RecapBuilder.recap_draft(store.state, store.history, 2)
	assert_false(draft.contains("Completed"), "an undone completion isn't in the recap")


func test_previously_on_uses_the_dms_recap_when_written() -> void:
	var draft := RecapBuilder.previously_on(store.state, store.history, "The Sample Campaign")
	assert_true(draft.begins_with("Previously on The Sample Campaign..."))
	assert_has(draft, "- Learned about River Wardens.")
	assert_ok(run(SessionModule.SET_RECORD, {"n": 1, "recap": "The heroes heard the thirteenth bell."}))
	draft = RecapBuilder.previously_on(store.state, store.history, "The Sample Campaign")
	assert_eq(draft, "Previously on The Sample Campaign...\nThe heroes heard the thirteenth bell.")


func test_discord_text_has_title_dates_people_and_xp() -> void:
	var text := RecapBuilder.discord_text(store.state, 1, store.history, "Sample Campaign")
	var lines := text.split("\n")
	assert_eq(lines[0], "**Sample Campaign: Session 1: The Thirteenth Bell**")
	assert_has(lines[1], "12 Seedtime to")
	assert_has(lines[1], "1 day and 6 hours")
	assert_has(text, "**At the table:** Ana, Ben, Cai (missed: Dee)")
	assert_has(text, "**XP:** 300 each")
	assert_has(text, "- Learned about River Wardens.")


func test_a_quiet_session_says_so() -> void:
	assert_ok(run(SessionModule.START, {}))
	assert_ok(run(SessionModule.END, {}))
	assert_has(RecapBuilder.previously_on(store.state, store.history), "A quiet session")


func test_other_phases_can_add_lines() -> void:
	var events := RecapBuilder.session_events(store.history, SessionModule.record(store.state, 1))
	var extra := {SessionModule.LIST_ADDED: func(e: GameEvent, _state: Dictionary) -> String:
		return "Feedback arrived." if String(e.payload.get("list", "")) == "feedback" else ""}
	assert_has(RecapBuilder.highlights(store.state, events, extra), "Feedback arrived.")
