extends TestCase
## The lore codex (Phase 9.3): templates, per-section reveals per party and per player, the players'
## projection, links, undo, and instant search over 1,000+ pages.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER

var store: StateStore


func before_each() -> void:
	store = StorySample.store(1000, false)


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = DM) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


func viewer(id: String, party: String = "lanterns") -> Dictionary:
	return {"id": id, "role": "player", "party": party, "languages": ["common"]}


func test_the_sample_campaign_builds_without_refusals() -> void:
	var s := StorySample.store(1000, false)
	assert_eq(StorySample.fill(s), PackedStringArray())
	assert_eq(StorySample.play_session(s), PackedStringArray())


func test_templates_give_new_pages_their_sections_all_hidden() -> void:
	assert_has(CodexTemplates.ids(), "faction")
	assert_ok(run(CodexModule.CREATE, {"id": "f1", "template": "faction", "title": "Sample Faction"}))
	var p := CodexModule.page(store.state, "f1")
	assert_eq(p["template"], "faction")
	assert_eq(p["order"], ["identity", "overview", "relations", "members", "secrets"])
	assert_has(p["sections"]["identity"]["fields"], "motto")
	assert_eq(p["sections"]["identity"]["fields"]["colors"], [])
	for sid: String in p["sections"]:
		assert_true(Vis.is_hidden(p["sections"][sid]["vis"]), "%s starts hidden" % sid)
	assert_true(Vis.is_hidden(p["vis"]))
	assert_eq(CodexTemplates.first_reveal("npc"), ["identity", "appearance"])


func test_only_the_dm_writes_the_codex_and_refusals_explain() -> void:
	var r := run(CodexModule.CREATE, {"title": "Mine"}, "ana", PLAYER)
	assert_err(r, &"dm_only")
	assert_err(run(CodexModule.CREATE, {"title": ""}), &"missing")
	assert_err(run(CodexModule.CREATE, {"title": "X", "template": "spaceship"}), &"bad_template")
	assert_err(run(CodexModule.CREATE, {"title": "X", "id": "Bad Id!"}), &"bad_id")
	assert_ok(run(CodexModule.CREATE, {"title": "X", "id": "x1"}))
	assert_err(run(CodexModule.CREATE, {"title": "Y", "id": "x1"}), &"exists")


func test_per_section_reveals_fill_in_the_players_codex() -> void:
	assert_ok(run(CodexModule.CREATE, {"id": "npc1", "template": "npc", "title": "Brother Example", "sections": {
		"appearance": {"body": "Grey habit, inky fingers."}, "secrets": {"body": "Keeps the ledger in the bell."}}}))
	var ana := viewer("ana")
	assert_false(CodexModule.project(store.state, ana).has("npc1"), "unknown until revealed")
	assert_ok(run(CodexModule.REVEAL, {"id": "npc1", "sections": ["identity", "appearance"], "to": Vis.everyone()}))
	var seen: Dictionary = CodexModule.project(store.state, ana)["npc1"]
	assert_eq(seen["order"], ["identity", "appearance"], "only the revealed sections")
	assert_eq(seen["sections"]["appearance"]["body"], "Grey habit, inky fingers.")
	assert_false(JsonUtil.stringify(seen).contains("ledger"), "the secret never reaches the player")
	assert_false(seen.has("notes"))
	assert_false((seen["sections"]["appearance"] as Dictionary).has("vis"))


func test_reveals_can_go_to_one_party_or_one_player() -> void:
	assert_ok(run(CodexModule.CREATE, {"id": "p", "title": "The Lantern of Dawn", "template": "artifact"}))
	assert_ok(run(CodexModule.REVEAL, {"id": "p", "sections": ["appearance"], "to": Vis.players(["ana"])}))
	assert_true(CodexModule.project(store.state, viewer("ana")).has("p"))
	assert_false(CodexModule.project(store.state, viewer("ben")).has("p"), "a reveal to Ana isn't for Ben")
	assert_ok(run(CodexModule.REVEAL, {"id": "p", "sections": ["overview"], "to": Vis.party(["second_party"])}))
	var guest := viewer("zed", "second_party")
	assert_eq(CodexModule.project(store.state, guest)["p"]["order"], ["overview"], "the second party knows a different part (C6)")
	assert_eq(CodexModule.project(store.state, viewer("ana"))["p"]["order"], ["appearance"])
	assert_ok(run(CodexModule.HIDE, {"id": "p", "sections": ["appearance"], "from": Vis.players(["ana"])}))
	assert_eq(CodexModule.project(store.state, viewer("ana"))["p"]["order"], [], "hidden again: she still knows the page exists")


func test_reveals_undo_exactly() -> void:
	assert_ok(run(CodexModule.CREATE, {"id": "p", "title": "Testville", "template": "settlement"}))
	assert_ok(run(CodexModule.REVEAL, {"id": "p", "sections": ["overview"], "to": Vis.everyone()}))
	assert_true(CodexModule.project(store.state, viewer("ben")).has("p"))
	assert_ok(run(StateStore.UNDO, {}))
	assert_false(CodexModule.project(store.state, viewer("ben")).has("p"), "undo hides it again")
	assert_eq(store.registry.describe(store.history[1]), "Revealed lore: \"Testville\"")
	assert_ok(run(StateStore.REDO, {}))
	assert_true(CodexModule.project(store.state, viewer("ben")).has("p"))


func test_editing_sections_and_fields() -> void:
	assert_ok(run(CodexModule.CREATE, {"id": "t", "title": "Testville", "template": "settlement"}))
	assert_ok(run(CodexModule.EDIT_SECTION, {"id": "t", "section": "overview", "body": "A market town.", "fields": {"population": 2400}}))
	assert_eq(CodexModule.page(store.state, "t")["sections"]["overview"]["fields"]["population"], 2400)
	assert_ok(run(CodexModule.EDIT_SECTION, {"id": "t", "section": "rumours", "title": "Rumours", "body": "Bells at midnight."}))
	var p := CodexModule.page(store.state, "t")
	assert_eq((p["order"] as Array).back(), "rumours", "a new section goes at the end")
	assert_err(run(CodexModule.EDIT_SECTION, {"id": "t", "section": "rumours", "body": "Bells at midnight."}), &"no_change")
	assert_ok(run(StateStore.UNDO, {}))
	assert_false((CodexModule.page(store.state, "t")["sections"] as Dictionary).has("rumours"), "undo removes the added section")
	assert_ok(run(CodexModule.EDIT, {"id": "t", "title": "Testville-on-River", "aka": ["Testville"], "tags": ["town"]}))
	assert_eq(CodexModule.find_by_title(store.state, "testville"), "t", "aliases find the page")


func test_links_to_unknown_pages_are_hidden_from_players() -> void:
	assert_ok(run(CodexModule.CREATE, {"id": "a", "title": "Sample Faction", "template": "faction", "links": ["b"], "sections": {"relations": {"fields": {"allies": ["b"]}}}}))
	assert_ok(run(CodexModule.CREATE, {"id": "b", "title": "Secret Ally"}))
	assert_ok(run(CodexModule.REVEAL, {"id": "a", "sections": ["relations"], "to": Vis.everyone()}))
	var seen: Dictionary = CodexModule.project(store.state, viewer("ana"))["a"]
	assert_eq(seen["links"], [])
	assert_eq(seen["sections"]["relations"]["fields"]["allies"], [], "a ref to a page they don't know is dropped")
	assert_ok(run(CodexModule.REVEAL, {"id": "b", "to": Vis.everyone()}))
	seen = CodexModule.project(store.state, viewer("ana"))["a"]
	assert_eq(seen["links"], ["b"])
	assert_eq(CodexModule.links_in("Allied with [[Secret Ally]] and [[Testville]]."), PackedStringArray(["Secret Ally", "Testville"]))


func test_deleting_a_page_can_be_undone() -> void:
	assert_ok(run(CodexModule.CREATE, {"id": "d", "title": "Doomed Page"}))
	assert_ok(run(CodexModule.DELETE, {"id": "d"}))
	assert_true(CodexModule.page(store.state, "d").is_empty())
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(CodexModule.page(store.state, "d")["title"], "Doomed Page")


func test_search_ranks_titles_first_and_matches_prefixes() -> void:
	var idx := CodexIndex.new()
	idx.build({
		"a": {"id": "a", "title": "Goblin Warrens", "template": "place", "sections": {}},
		"b": {"id": "b", "title": "Testville", "template": "settlement", "sections": {"s": {"body": "Goblins raid the farms."}}},
		"c": {"id": "c", "title": "Brother Example", "template": "npc", "aka": ["The Bell-ringer"], "sections": {}},
	})
	var hits := idx.search("gob")
	assert_eq(hits.size(), 2)
	assert_eq(hits[0]["id"], "a", "a title match beats body text")
	assert_eq(idx.search("bell")[0]["id"], "c", "aliases are searched")
	assert_eq(idx.search("goblin raid").size(), 1, "every word must match")
	assert_eq(idx.search("gob", 50, "settlement").size(), 1, "filter by template")
	assert_eq(idx.search("").size(), 3, "empty lists everything")
	idx.remove("a")
	assert_eq(idx.search("warrens").size(), 0)
	idx.update({"id": "c", "title": "Lady Placeholder", "template": "npc"})
	assert_eq(idx.search("brother").size(), 0, "updates replace the old words")
	assert_eq(idx.search("lady")[0]["id"], "c")


func test_search_stays_instant_with_1200_pages() -> void:
	var pages := {}
	var words := ["river", "bell", "tower", "market", "goblin", "ferry", "lantern", "guild", "marsh", "crown", "ruin", "forest"]
	for i in range(1200):
		var w: String = words[i % words.size()]
		pages["p%d" % i] = {"id": "p%d" % i, "title": "%s %d" % [w.capitalize(), i], "template": "page", "tags": [words[(i * 7) % words.size()]],
			"sections": {"body": {"body": "Notes about the %s near the %s, entry %d. Lorem ipsum dolor sit amet sample text for the index." % [w, words[(i + 3) % words.size()], i]}}}
	var idx := CodexIndex.new()
	var t0 := Time.get_ticks_usec()
	idx.build(pages)
	var built_ms := (Time.get_ticks_usec() - t0) / 1000.0
	assert_eq(idx.size(), 1200)
	t0 = Time.get_ticks_usec()
	var hits: Array[Dictionary] = []
	for q: String in ["lan", "market 1", "tower", "gob ferry", "zzz"]:
		hits = idx.search(q, 50)
	var search_ms := (Time.get_ticks_usec() - t0) / 1000.0 / 5.0
	assert_true(search_ms < 16.0, "one search takes under a frame (%.2f ms)" % search_ms)
	assert_true(built_ms < 3000.0, "building the index is quick (%.0f ms)" % built_ms)
	assert_true(idx.search("lantern").size() > 50 or idx.search("lantern", 2000).size() >= 100)
