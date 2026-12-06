extends TestCase
## D2-ENC-01 on the real scene: the DM loads the campaign's clearing (hidden ghoul tokens in the grass: a first
## wave of 3, 4 for later waves, a ghast leader as an option), sets the fight up from the board, rolls for
## surprise, starts, and brings a later ghoul in mid-fight, then reveals it. Runs only when the private campaign
## folder is present (tools/dev/mirror_test.sh ... --with=campaign); otherwise it passes without checking.

const Kit := preload("res://tests/unit/test_combat_kit.gd")
const SCENE := "res://campaign/interiors/tallgrass_meadow__clearing.scene.json"

var s: StateStore
var heroes: Array[String] = []
var nodes: Array[Node] = []


func before_each() -> void:
	s = Kit.store()
	heroes.clear()


func after_each() -> void:
	for n: Node in nodes:
		if is_instance_valid(n):
			n.queue_free()
	nodes.clear()


func _dm_link(faces: Array[int]) -> CombatLink:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	return CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted(faces), func() -> Result: return Kit.undo(s))


func test_the_clearing_fight_from_the_board() -> void:
	if not FileAccess.file_exists(SCENE):
		return  # the campaign folder isn't in this copy
	var loaded := TableSceneIO.load_file(SCENE, "clearing")
	assert_ok(loaded)
	for c: Variant in (loaded.value as Dictionary)["commands"]:
		assert_ok(Kit.run(s, StringName(String((c as Dictionary)["type"])), (c as Dictionary)["payload"]))
	var camp: Array = [[11.5, 12.5], [12.5, 13.5], [13.5, 12.5], [12.5, 11.5]]
	for i in 4:
		heroes.append(Kit.pc(s, "Hero %d" % (i + 1), "p%d" % (i + 1)))
		assert_ok(Kit.run(s, TokenModule.CREATE, {"map": "clearing", "token": {"id": "pc%d" % (i + 1), "name": "Hero %d" % (i + 1), "owner": "p%d" % (i + 1), "at": camp[i]}}))
	var faces: Array[int] = []
	for i in 60:
		faces.append(17 if i < 3 else 10)
	var l := _dm_link(faces)
	assert_eq(l.board_map(), "clearing")
	var setup := CombatSetupView.new(l)
	tree.root.add_child(setup)
	nodes.append(setup)
	var ghoul_boxes := 0
	for cb: Node in setup.token_box.get_children():
		if not (cb is CheckBox):
			continue
		var tok := TableData.token(s.state, "clearing", String(cb.get_meta("token")))
		var guess := CombatRunner.guess_monster(String(tok["name"]))
		assert_true(guess in ["ghoul", "ghast"], "%s is read as an SRD monster" % tok["name"])
		ghoul_boxes += 1
		(cb as CheckBox).button_pressed = String(tok["name"]).contains("first wave")
	assert_eq(ghoul_boxes, 8, "3 first-wave ghouls, 4 later ones and the ghast option")
	setup._roll_surprise()
	assert_true(setup.surprise_note.text.contains("Stealth"), setup.surprise_note.text)
	setup._start()
	assert_true(CombatState.is_active(s.state))
	assert_eq(CombatState.order(s.state).size(), 7, "4 heroes and the first wave")
	var monsters := 0
	for c: Dictionary in CombatState.in_order(s.state):
		if String(c.get("monster", "")) == "ghoul":
			monsters += 1
			assert_true(bool(c["hidden"]), "they wait hidden in the grass")
			assert_eq(int(CombatState.hp(s.state, c)["max"]), 22)
	assert_eq(monsters, 3)
	# A later-wave ghoul joins mid-fight from its token, hidden, and breaks cover.
	var later := ""
	var toks := TableData.items(TableData.map_of(s.state, "clearing"), "tokens")
	for tid: Variant in toks:
		if String((toks[tid] as Dictionary)["name"]).contains("later wave"):
			later = String(tid)
			break
	assert_ok(l.runner.add([CombatRunner.token_spec(s.state, "clearing", later)]))
	var joined := CombatState.by_token(s.state, "clearing", later)
	assert_false(joined.is_empty())
	assert_true(bool(joined["hidden"]))
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": joined["id"], "patch": {"hidden": false}}))
	assert_false(bool(TableData.token(s.state, "clearing", later)["hidden"]), "its token is revealed with it")
