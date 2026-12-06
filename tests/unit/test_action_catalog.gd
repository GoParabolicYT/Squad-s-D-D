extends TestCase
## The shared action list (ui/help/action_catalog.gd, actions.gd, action_seed.gd): one-line registration,
## the DM's and players' trees, `when`, running, search, and that every built-in action's help topic exists.

var _ran := 0


func test_one_line_registration_and_running() -> void:
	var c := ActionCatalog.new()
	c.add("Battle/Test a thing", "Does a test thing.", func() -> void: _ran += 1, {"roles": "dm", "keywords": ["Probe"]})
	assert_true(c.has("Battle/Test a thing"))
	var a := c.find("Battle/Test a thing")
	assert_eq(String(a["label"]), "Test a thing")
	assert_eq(String(a["category"]), "Battle")
	assert_eq(a["keywords"], PackedStringArray(["probe"]))
	var before := _ran
	assert_true(c.run("Battle/Test a thing").ok)
	assert_eq(_ran, before + 1)
	c.add("Battle/Test a thing", "Again.", func() -> void: _ran += 10, {"roles": "dm"})
	assert_eq(c.size(), 1, "the same path replaces, never doubles")


func test_when_and_coming() -> void:
	var c := ActionCatalog.new()
	c.add("Battle/Only in a fight", "x", func() -> void: pass, {"when": Actions.when_fight(true)})
	c.add("Sky/Later", "Not built yet.", func() -> void: pass, {"status": "coming"})
	assert_false(ActionCatalog.available(c.find("Battle/Only in a fight"), {"fight": false}))
	assert_true(ActionCatalog.available(c.find("Battle/Only in a fight"), {"fight": true}))
	assert_false(ActionCatalog.available(c.find("Sky/Later"), {}))
	var r := c.run("Sky/Later")
	assert_false(r.ok)
	assert_eq(r.code, &"coming")
	assert_false(c.run("Nope/Nothing").ok)


func test_roles_split_the_trees() -> void:
	var c := ActionCatalog.new()
	c.add("Battle/DM thing", "x", func() -> void: pass, {"roles": "dm"})
	c.add("My hero/Player thing", "x", func() -> void: pass, {"roles": "player"})
	c.add("Settings/Everyone", "x", func() -> void: pass)
	var dm := c.listed("dm").map(func(a: Dictionary) -> String: return String(a["path"]))
	var pl := c.listed("player").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_true(dm.has("Battle/DM thing") and dm.has("Settings/Everyone") and not dm.has("My hero/Player thing"))
	assert_true(pl.has("My hero/Player thing") and pl.has("Settings/Everyone") and not pl.has("Battle/DM thing"))
	assert_eq(String(c.listed("dm")[0]["category"]), "Battle", "DM categories in their order")


func test_a_freed_screen_s_action_stops_being_offered() -> void:
	var c := ActionCatalog.new()
	var n := Node.new()
	c.add("Party/Bound to a node", "x", n.queue_free)
	assert_true(ActionCatalog.available(c.find("Party/Bound to a node"), {}))
	n.free()
	assert_false(ActionCatalog.available(c.find("Party/Bound to a node"), {}))


func test_the_built_in_actions_cover_both_trees() -> void:
	var c := Actions.catalog()
	assert_true(c.size() >= 60, "%d built-in actions" % c.size())
	var cats := {}
	for a: Dictionary in c.listed("dm"):
		cats[String(a["category"])] = true
	for want: String in ["Scene and maps", "Places and doors", "Party", "Battle", "Story", "Sky", "Sound", "Dice", "Time machine", "Settings", "Help"]:
		assert_true(cats.has(want), "the DM tree has %s" % want)
	var pcats := {}
	for a: Dictionary in c.listed("player"):
		pcats[String(a["category"])] = true
	for want: String in ["My hero", "My turn", "Talk", "Look around"]:
		assert_true(pcats.has(want), "the players' tree has %s" % want)
	assert_true(Actions.catalog() == c, "one shared catalog")


func test_every_built_in_action_explains_itself_and_its_guide_exists() -> void:
	var index := HelpIndex.new()
	index.load_dir()
	var bad := PackedStringArray()
	for a: Dictionary in Actions.catalog().listed("dm") + Actions.catalog().listed("player"):
		if String(a["tooltip"]).is_empty():
			bad.append("%s has no tooltip" % a["path"])
		var h := String(a.get("help", ""))
		if not h.is_empty() and not index.by_id.has(h):
			bad.append("%s points to a missing guide %s" % [a["path"], h])
	assert_eq(bad.size(), 0, "; ".join(bad))


func test_search_finds_actions_by_slang() -> void:
	var found := Actions.catalog().search("weather", "dm").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_true(found.has("Sky/Change the weather"), str(found))
	var undo := Actions.catalog().search("undo", "dm").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_true(undo.has("Time machine/Undo"), str(undo))
	var p := Actions.catalog().search("sheet", "player").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_true(p.has("My hero/My character sheet"), str(p))


func test_context_works_without_a_table() -> void:
	var ctx := Actions.context()
	assert_true(ctx.has("role") and ctx.has("fight") and ctx.has("my_turn"))
	assert_false(bool(ctx["fight"]))


## ux audit P0 9-10: the table's Raise hand, Step away, X-card, Let in and Copy code are in the trees, and
## with no such button showing they fall back to their guide instead of failing.
func test_seat_and_door_actions_press_the_real_buttons_or_explain() -> void:
	var c := Actions.catalog()
	for path: String in ["Talk/Raise your hand", "Talk/Step away", "Talk/The X-card"]:
		assert_eq(String(c.find(path).get("roles", "")), "player", path)
	for path: String in ["Party/Let a latecomer in", "Connection/Copy the join code"]:
		assert_eq(String(c.find(path).get("roles", "")), "dm", path)
	var away := c.search("afk", "player").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_true(away.has("Talk/Step away"), str(away))
	var late := c.search("let someone in late", "dm").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_true(late.has("Party/Let a latecomer in"), str(late))
	assert_false(Actions.press("Hand"), "no Raise hand button showing here")
	ActionSeed.press_or_guide("Hand", "setup.lobby_raise_hand").call()
	ActionSeed.ring_or_guide("Door", "Latecomers wait here", "setup.lobby_let_in").call()


## The world map (overland_screen.gd): travel, pace, atlas and journey for everyone; reveals, road encounters,
## rations and moving the banner for the DM only.
func test_world_map_actions_are_in_both_trees() -> void:
	var c := Actions.catalog()
	for path: String in ["Places and doors/World map: travel somewhere", "Look around/World map: travel somewhere",
			"Look around/World map: set the pace and hours", "Places and doors/World map: reveal what the party knows"]:
		assert_false(c.find(path).is_empty(), path)
	assert_eq(String(c.find("Places and doors/World map: reveal a hidden place or road").get("roles", "")), "dm")
	var p := c.listed("player").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_false(p.has("Places and doors/World map: road encounters"), "the DM's road settings stay the DM's")
	var trip := c.search("travel to a place", "player").map(func(a: Dictionary) -> String: return String(a["path"]))
	assert_true(trip.has("Look around/World map: travel somewhere"), str(trip))
	assert_false(ActionCatalog.available(c.find("Look around/World map: find the party"), {"role": "player", "screen": "table"}),
		"the map's own buttons wait for the map")
	ActionSeed.overland(&"focus_party").call()
