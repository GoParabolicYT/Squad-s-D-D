extends TestCase
## Handouts (Phase 9.5): styles, reveals to everyone or chosen players, the players' gallery, and
## language-aware text that never reaches a reader who can't read it.

const DM := CommandContext.DM

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


func reader(id: String, languages: Array) -> Dictionary:
	return {"id": id, "role": "player", "party": "lanterns", "languages": languages}


func test_a_styled_letter_is_made_and_validated() -> void:
	assert_ok(run(HandoutModule.CREATE, {"id": "l", "title": "A sealed letter", "body": "Meet at midnight.", "style": {"paper": "vellum", "seal": "red"}}))
	var h := HandoutModule.handout(store.state, "l")
	assert_eq(h["style"], {"paper": "vellum", "seal": "red", "font": "hand"})
	assert_eq(h["kind"], "letter")
	assert_err(run(HandoutModule.CREATE, {"title": "x", "style": {"seal": "plaid"}}), &"bad_choice")
	assert_err(run(HandoutModule.CREATE, {"title": "x", "kind": "hologram"}), &"bad_choice")
	assert_err(run(HandoutModule.CREATE, {"body": "no title"}), &"missing")


func test_players_keep_what_was_shown_to_them() -> void:
	assert_ok(run(HandoutModule.CREATE, {"id": "a", "title": "For Ana", "body": "Hi", "notes": "DM secret"}))
	assert_ok(run(HandoutModule.CREATE, {"id": "b", "title": "For all", "body": "Hello"}))
	assert_ok(run(HandoutModule.REVEAL, {"id": "a", "to": Vis.players(["ana"])}))
	assert_ok(run(HandoutModule.REVEAL, {"id": "b"}))
	var anas := HandoutModule.project(store.state, reader("ana", ["common"]))
	var bens := HandoutModule.project(store.state, reader("ben", ["common"]))
	assert_eq(anas.keys().size(), 2)
	assert_eq(bens.keys(), ["b"])
	assert_false(JsonUtil.stringify(anas).contains("DM secret"))
	assert_err(run(HandoutModule.REVEAL, {"id": "b"}), &"no_change")
	assert_eq(store.registry.describe(store.history.back()), "Showed the handout \"For all\"")


func test_text_in_a_language_only_reaches_those_who_read_it() -> void:
	assert_ok(run(HandoutModule.CREATE, {"id": "e", "title": "Elvish note", "language": "Elvish", "body": "The bell rings thirteen times at midnight."}))
	assert_ok(run(HandoutModule.REVEAL, {"id": "e"}))
	assert_eq(HandoutModule.handout(store.state, "e")["language"], "elvish")
	var elf: Dictionary = HandoutModule.project(store.state, reader("ana", ["common", "elvish"]))["e"]
	assert_eq(elf["body"], "The bell rings thirteen times at midnight.")
	assert_false(elf.has("unreadable"))
	var other: Dictionary = HandoutModule.project(store.state, reader("ben", ["common"]))["e"]
	assert_true(bool(other["unreadable"]))
	var shown := String(other["body"])
	for word: String in ["bell", "rings", "thirteen", "midnight"]:
		assert_false(shown.to_lower().contains(word), "the real words never reach a non-reader")
	assert_eq(shown.split(" ").size(), 7, "it still looks like text of the same shape")
	assert_eq(HandoutModule.glyphs("aa aa", "elvish", "x"), HandoutModule.glyphs("aa aa", "elvish", "x"), "the same for everyone, every time")
	assert_ne(HandoutModule.glyphs("aa aa", "elvish", "x").get_slice(" ", 0), HandoutModule.glyphs("aa aa", "elvish", "x").get_slice(" ", 1), "equal words don't look equal")


func test_common_is_plain_text_and_the_dm_reads_everything() -> void:
	assert_ok(run(HandoutModule.CREATE, {"id": "c", "title": "Notice", "language": "common", "body": "Reward!"}))
	assert_eq(HandoutModule.handout(store.state, "c")["language"], "")
	assert_true(HandoutModule.can_read("dwarvish", {"role": "dm"}))
	assert_false(HandoutModule.can_read("dwarvish", reader("ana", ["common"])))


func test_taking_a_handout_back_and_undo() -> void:
	assert_ok(run(HandoutModule.CREATE, {"id": "m", "title": "Map", "kind": "map"}))
	assert_ok(run(HandoutModule.REVEAL, {"id": "m", "to": Vis.players(["ana", "ben"])}))
	assert_ok(run(HandoutModule.HIDE, {"id": "m", "from": Vis.players(["ben"])}))
	assert_true(HandoutModule.project(store.state, reader("ana", [])).has("m"))
	assert_false(HandoutModule.project(store.state, reader("ben", [])).has("m"))
	assert_ok(run(StateStore.UNDO, {}))
	assert_true(HandoutModule.project(store.state, reader("ben", [])).has("m"))
