extends TestCase
## Fights on the live board (D2-SYS-02/03): the board's map tokens join (heroes with their own tokens, hidden
## monsters hidden), new monsters from the compendium get tokens on free squares with their model (or a pawn),
## revealing a combatant reveals its token, and removing one can take its token too. The battle dock beside
## the board: board selection ticks targets, a name in the order asks the board to focus its token.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var heroes: Array[String] = []
var dock: CombatDock
var nodes: Array[Node] = []


func before_each() -> void:
	s = Kit.store()
	heroes.clear()
	for i in 3:
		heroes.append(Kit.pc(s, "Hero %d" % (i + 1), "p%d" % (i + 1)))
	Kit.map(s)


func after_each() -> void:
	if dock != null and is_instance_valid(dock):
		dock.queue_free()
	dock = null
	for n: Node in nodes:
		if is_instance_valid(n):
			n.queue_free()
	nodes.clear()


func _keep(n: Node) -> void:
	tree.root.add_child(n)
	nodes.append(n)


func _dm_link(faces: Array[int] = []) -> CombatLink:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var undo := func() -> Result: return Kit.undo(s)
	return CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted(faces), undo)


func _tokens() -> Dictionary:
	return TableData.items(TableData.map_of(s.state, "m"), "tokens")


func _board() -> void:
	for i in 3:
		Kit.token(s, "pc%d" % (i + 1), [1.5 + i, 1.5], {"name": "Hero %d" % (i + 1), "owner": "p%d" % (i + 1)})
	for i in 3:
		Kit.token(s, "gh%d" % (i + 1), [8.5 + i, 8.5], {"name": "Ghoul %d" % (i + 1), "hidden": true})


func test_models_come_from_the_index_and_the_mapping_file() -> void:
	var index := {"monsters": [
		{"id": "monster_01", "srd": "Ghoul (CR 1); Ghast for a leader", "status": "done", "glb": "campaign/monsters/monster_01/monster_01.glb"},
		{"id": "monster_02", "srd": "Goblin (CR 1/4)", "status": "done", "glb": "campaign/monsters/monster_02/monster_02.glb"},
		{"id": "monster_09", "srd": "Dire Wolf (CR 1)", "status": "pending"},
	]}
	var t := MonsterModels.build(index, {})
	assert_eq(String(t["ghoul"]), "res://campaign/monsters/monster_01/monster_01.glb")
	assert_eq(String(t["ghast"]), "res://campaign/monsters/monster_01/monster_01.glb", "a ghast leader wears the ghoul model")
	assert_eq(String(t["goblin"]), "res://campaign/monsters/monster_02/monster_02.glb")
	assert_false(t.has("dire_wolf"), "not finished yet: a pawn")
	var m := MonsterModels.build(index, {"models": {"goblin": {"glb": "res://x/goblin_alt.glb"}, "wolf": "y/wolf.glb"}})
	assert_eq(String(m["goblin"]), "res://x/goblin_alt.glb", "the mapping file wins")
	assert_eq(String(m["wolf"]), "res://y/wolf.glb")
	assert_eq(MonsterModels.model_for("no_such_monster"), "", "unknown: the pawn, no error")
	assert_eq(MonsterModels.srd_ids("Bandit (CR 1/8); Thug (CR 1/2); Bandit Captain (CR 2)"), PackedStringArray(["bandit", "thug", "bandit_captain"]))


func test_free_squares_around_the_spot_never_on_a_token() -> void:
	Kit.token(s, "rock", [5.5, 5.5], {"name": "Rock"})
	var specs := CombatRunner.monster_specs("ghoul", 2, true) + CombatRunner.monster_specs("ogre", 1, false)
	var placed := CombatPlacement.place(s.state, specs, "m", Vector2(5.5, 5.5), func(_id: String) -> String: return "")
	var seen := {}
	for sp: Variant in placed:
		var pl: Dictionary = (sp as Dictionary)["place"]
		var at := Vector2(float((pl["at"] as Array)[0]), float((pl["at"] as Array)[1]))
		assert_true(at.distance_to(Vector2(5.5, 5.5)) < 2.5, "next to the spot: %s" % at)
		assert_ne(at, Vector2(5.5, 5.5), "not on the rock")
		assert_false(seen.has(at), "not on each other")
		seen[at] = true
	assert_eq(String(((placed[2] as Dictionary)["place"] as Dictionary)["size"]), "large")
	var ogre_at: Array = ((placed[2] as Dictionary)["place"] as Dictionary)["at"]
	assert_eq(float(ogre_at[0]), roundf(float(ogre_at[0])), "a Large token sits on a grid corner")


func test_compendium_monsters_get_hidden_tokens_with_linked_hp() -> void:
	var specs: Array = [{"character": heroes[0], "init": 10}]
	for sp: Variant in CombatPlacement.place(s.state, CombatRunner.monster_specs("ghoul", 2, true, {}, true), "m", Vector2(6.5, 6.5), func(_id: String) -> String: return "res://nowhere/ghoul.glb"):
		specs.append((sp as Dictionary).merged({"init": 15}))
	assert_ok(Kit.start(s, specs))
	var g1 := Kit.named(s, "Ghoul 1")
	var ref := CombatState.token_ref(g1)
	assert_false(ref.is_empty(), "the combatant is linked to its token")
	var tok := CombatState.token_of(s.state, g1)
	assert_true(bool(tok["hidden"]), "hidden monsters get hidden tokens")
	assert_eq(String(tok["model"]), "res://nowhere/ghoul.glb")
	assert_eq(int((tok["hp"] as Dictionary)["max"]), 22, "the token holds its HP")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [g1["id"]], "amount": 5, "type": "slashing"}))
	assert_eq(int((CombatState.token_of(s.state, g1)["hp"] as Dictionary)["cur"]), 17, "one HP: the token's")
	# Revealing the combatant reveals the token.
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": g1["id"], "patch": {"hidden": false}}))
	assert_false(bool(CombatState.token_of(s.state, Kit.named(s, "Ghoul 1"))["hidden"]))
	# Removing it with its token takes the token off the map.
	var tid := String(ref["id"])
	assert_ok(Kit.run(s, CombatModule.REMOVE, {"id": g1["id"], "remove_token": true}))
	assert_false(_tokens().has(tid))


func test_undo_takes_the_new_tokens_back_with_the_fight() -> void:
	var before := _tokens().size()
	var specs: Array = [{"character": heroes[0], "init": 10}]
	specs.append_array(CombatPlacement.place(s.state, CombatRunner.monster_specs("goblin", 2, true), "m", Vector2.INF, func(_id: String) -> String: return ""))
	assert_ok(Kit.start(s, specs))
	assert_eq(_tokens().size(), before + 2)
	assert_ok(Kit.undo(s))
	assert_eq(_tokens().size(), before, "one undo: no fight, no tokens")
	assert_false(CombatState.is_active(s.state))


func test_setup_on_the_board_offers_the_heroes_and_the_hidden_monsters() -> void:
	_board()
	var l := _dm_link([10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10])
	assert_eq(l.map_id, "", "nobody set map_id")
	assert_eq(l.board_map(), "m", "the board's map")
	var setup := CombatSetupView.new(l)
	_keep(setup)
	var party := setup.party_box.get_children().filter(func(n: Node) -> bool: return n is CheckBox)
	var toks := setup.token_box.get_children().filter(func(n: Node) -> bool: return n is CheckBox)
	assert_eq(party.size(), 3)
	assert_eq(toks.size(), 3, "the hidden ghoul tokens; the heroes' tokens join with the heroes")
	assert_eq(party.size() + toks.size(), 6)
	for cb: Variant in party:
		assert_true((cb as CheckBox).text.ends_with("on the map"))
	setup._start()
	assert_true(CombatState.is_active(s.state))
	assert_eq(CombatState.order(s.state).size(), 6)
	var hero := CombatState.by_character(s.state, heroes[0])
	assert_eq(String(CombatState.token_ref(hero)["id"]), "pc1", "the hero is linked to their own token")
	assert_true(bool(Kit.named(s, "Ghoul 2")["hidden"]), "a hidden token joins hidden")
	assert_eq(String(Kit.named(s, "Ghoul 2")["monster"]), "ghoul")


func test_setup_puts_new_monsters_next_to_the_board_selection() -> void:
	_board()
	var l := _dm_link([10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10])
	l.board_selection = ["pc1"]
	var setup := CombatSetupView.new(l)
	_keep(setup)
	for cb: Node in setup.token_box.get_children():
		if cb is CheckBox:
			(cb as CheckBox).button_pressed = false
	for i in setup.monster_list.item_count:
		if String(setup.monster_list.get_item_metadata(i)) == "goblin":
			setup.monster_list.select(i)
	setup.count_field.set_value(2)
	setup._add_pending()
	var before := _tokens().size()
	setup._start()
	assert_true(CombatState.is_active(s.state))
	assert_eq(_tokens().size(), before + 2, "two goblin tokens")
	for n: String in ["Goblin 1", "Goblin 2"]:
		var tok := CombatState.token_of(s.state, Kit.named(s, n))
		assert_false(tok.is_empty(), "%s has a token" % n)
		assert_true(TableData.token_pos(tok).distance_to(Vector2(1.5, 1.5)) < 3.0, "next to the selected hero")


func test_the_dock_beside_the_board() -> void:
	_board()
	var l := _dm_link()
	dock = CombatDock.new(l, {"play_cue": func(_w: String) -> void: pass})
	tree.root.add_child(dock)
	await wait_frames(2)
	assert_not_null(dock.setup, "the setup shows in the dock before a fight")
	assert_true(dock.setup.vertical, "one column")
	assert_eq(dock.mouse_filter, Control.MOUSE_FILTER_IGNORE, "the board keeps its clicks")
	var specs: Array = []
	for i in 3:
		specs.append(CombatRunner.token_spec(s.state, "m", "pc%d" % (i + 1)).merged({"init": 20 - i}))
	specs.append(CombatRunner.token_spec(s.state, "m", "gh1").merged({"init": 5}))
	assert_ok(Kit.start(s, specs))
	await wait_frames(3)
	assert_not_null(dock.tracker, "the order")
	assert_not_null(dock.tabs, "the tabs")
	assert_eq(dock.tabs.get_tab_count(), 4 if ResourceLoader.exists(CombatScreen.AI_PANEL) else 3, "turn, damage and effects, log (and Enemy AI when that module is in)")
	# Hero 1 acts: selecting its own token targets nothing; selecting the ghoul's ticks it.
	var cur := CombatState.current_id(s.state)
	dock.on_board_selection(["pc1"])
	assert_true(dock.tracker.targets.is_empty())
	dock.on_board_selection(["pc1", "gh1"])
	assert_eq(dock.tracker.targets, [Kit.id_of(s, "Ghoul 1")])
	assert_false(dock.tracker.targets.has(cur))
	var focus: Array[String] = []
	dock.focus_requested.connect(func(t: String) -> void: focus.append(t))
	dock.select_combatant(Kit.id_of(s, "Ghoul 1"))
	assert_eq(focus, ["gh1"] as Array[String])
	var closed := [false]
	dock.closed.connect(func() -> void: closed[0] = true)
	dock.close_button.pressed.emit()
	assert_true(bool(closed[0]))
	dock.set_collapsed(true)
	assert_false(dock.body.visible)
	dock.set_collapsed(false)
	assert_true(dock.body.visible)
