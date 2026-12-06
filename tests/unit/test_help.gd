extends TestCase
## The Help bar's guides and search (ui/help/help_index.gd, help_text.gd): every help file loads, every topic
## is well formed, and the questions people actually type find the right guide (with typos and slang).

var _index: HelpIndex


func before_each() -> void:
	if _index == null:
		_index = HelpIndex.new()
		_index.load_dir()


func test_every_help_file_loads_cleanly() -> void:
	assert_true(_index.topics.size() >= 300, "hundreds of guides (%d)" % _index.topics.size())
	assert_eq(_index.problems.size(), 0, "no broken files or topics: %s" % "; ".join(_index.problems))


func test_every_topic_is_well_formed() -> void:
	var bad := PackedStringArray()
	for t: Dictionary in _index.topics:
		var id := String(t["id"])
		var steps: Array = t["steps"]
		if steps.size() < 1 or steps.size() > 7:
			bad.append("%s has %d steps" % [id, steps.size()])
		if not String(t.get("roles", "both")) in ["dm", "player", "both"]:
			bad.append("%s has roles %s" % [id, String(t.get("roles"))])
		if not String(t.get("status", "ready")) in ["ready", "coming"]:
			bad.append("%s has status %s" % [id, String(t.get("status"))])
		for s: Variant in t.get("see_also", []):
			if not _index.by_id.has(String(s)):
				bad.append("%s points to a missing %s" % [id, String(s)])
	assert_eq(bad.size(), 0, "; ".join(bad.slice(0, 12)))


func test_words_drop_filler_and_stem() -> void:
	assert_eq(HelpText.words("How do I open the doors?"), PackedStringArray(["open", "door"]))
	assert_eq(HelpText.words("Rolling dice!"), PackedStringArray(["roll", "dice"]))


func test_typos_are_forgiven() -> void:
	assert_eq(HelpText.distance("wisper", "whisper"), 1)
	assert_eq(HelpText.distance("inititive", "initiative", 2), 1)
	assert_true(HelpText.pair_score("wisper", "whisper") > 0.0)
	assert_eq(HelpText.pair_score("lev", "level"), 0.85, "typing in progress counts")


func _top(query: String, role: String, limit: int = 3) -> PackedStringArray:
	var ids := PackedStringArray()
	for t: Dictionary in _index.search(query, role, limit):
		ids.append(String(t["id"]))
	return ids


func test_the_questions_people_ask_find_the_right_guide() -> void:
	var cases := {
		"how do I whisper": ["story.whisper", "story.whisper_dm"],
		"wisper to the dm": ["story.whisper_dm", "story.whisper"],
		"pm someone": ["story.whisper", "story.whisper_dm"],
		"level up": ["heroes.level_up"],
		"move my token": ["table.move_token", "table.move_tool"],
		"join a game": ["setup.join_game"],
		"where is my character sheet": ["heroes.find_my_sheet", "table.open_sheet"],
		"roll dice": ["dice.chat_roll", "dice.roll_from_sheet", "story.roll_in_chat"],
		"whose turn is it": ["combat.read_order", "combat.my_turn", "table.your_turn"],
		"fix lag": ["setup.ts_lag", "settings.slow_game"],
	}
	for q: String in cases:
		var top := _top(q, "player")
		var hit := false
		for want: Variant in cases[q]:
			if top.has(String(want)):
				hit = true
		assert_true(hit, "\"%s\" finds %s (got %s)" % [q, str(cases[q]), str(top)])


func test_dm_questions_find_dm_guides() -> void:
	var cases := {
		"teleport players": ["world.teleport_party", "world.move_one_player", "world.move_party_instantly"],
		"undo": ["table.undo", "setup.undo_redo", "combat.undo"],
		"rewind the fight": ["combat.rewind"],
		"change the weather": ["world.change_weather"],
		"start a fight": ["combat.start_fight", "table.start_fight"],
		"add monsters": ["combat.add_monsters", "world.place_monsters"],
	}
	for q: String in cases:
		var top := _top(q, "dm")
		var hit := false
		for want: Variant in cases[q]:
			if top.has(String(want)):
				hit = true
		assert_true(hit, "\"%s\" finds %s (got %s)" % [q, str(cases[q]), str(top)])


func test_players_never_see_dm_only_guides() -> void:
	for t: Dictionary in _index.search("teleport the party monsters weather", "player", 50):
		assert_true(String(t.get("roles", "both")) != "dm", "%s is DM-only" % String(t["id"]))


func test_an_exact_id_is_a_direct_link() -> void:
	var r := _index.search("table.move_token", "player")
	assert_eq(r.size(), 1)
	if r.size() == 1:
		assert_eq(String(r[0]["id"]), "table.move_token")


func test_search_is_quick_enough_to_run_on_every_key() -> void:
	var t0 := Time.get_ticks_usec()
	for q: String in ["w", "wh", "whi", "whis", "whisp", "whispe", "whisper"]:
		_index.search(q, "player")
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / 7.0
	assert_true(ms < 120.0, "%.1f ms per search" % ms)


func test_suggestions_fit_the_moment() -> void:
	var fight := _index.suggested({"role": "player", "screen": "table", "fight": true})
	assert_true(fight.size() >= 4, "a player in a fight gets turn guides")
	var dm := _index.suggested({"role": "dm", "screen": "table", "fight": false})
	assert_true(dm.size() >= 4)
	for t: Dictionary in _index.suggested({"role": "player", "screen": "table"}):
		assert_true(String(t.get("roles", "both")) != "dm")


## monster_ai's new states have guides: the AI waiting on a hero's Shield, and the lair it never plays.
func test_the_enemy_ai_waiting_and_the_lair_have_guides() -> void:
	assert_has(_top("ai waiting shield", "dm"), "combat.ai_shield_question")
	assert_has(_top("waiting for the hero's answer", "dm"), "combat.ai_shield_question")
	assert_has(_top("lair actions you play them", "dm"), "combat.ai_lair")
	assert_false(_top("ai waiting shield", "player").has("combat.ai_shield_question"), "players never see DM guides")
