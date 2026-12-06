extends TestCase
## The battle's leak test (Phase 8, the spoiler firewall): what a player receives of the fight holds no hidden
## monster HP, no hidden AC, no hidden roll and no unrevealed combatant. The DM's view must hold them all, so
## the test can't pass by accident.

const Kit := preload("res://tests/unit/test_combat_kit.gd")
const SECRET_NAME := "Lurker_Q7Z"

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	assert_ok(Kit.start(s, [
		{"character": pc, "init": 12},
		{"monster": "ogre", "name": "Ogre", "init": 9, "hp": 77, "init_text": "1d20 (10) - 1 = 9 OGRE_ROLL"},
		{"monster": "goblin", "name": SECRET_NAME, "init": 18, "hidden": true, "init_text": "1d20 (16) + 2 = 18 LURKER_ROLL"},
	]))
	# The ogre (AC 11, 77 HP) is hit by the fighter; the ogre's own attack roll is hidden.
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": Kit.id_of(s, "Test Fighter"), "target": Kit.id_of(s, "Ogre"), "action": {"name": "Longsword"},
		"roll": Kit.d20(9, 5), "damage": [Kit.damage("1d8 + 3", [5], "slashing")]}))
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": Kit.id_of(s, "Ogre"), "target": Kit.id_of(s, "Test Fighter"), "action": {"name": "Greatclub"},
		"roll": Kit.d20(19, 6), "damage": [Kit.damage("2d8 + 4", [4, 4], "bludgeoning")]}))
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": Kit.id_of(s, "Ogre"), "spell": "bless"}))


func _player_text() -> String:
	return JsonUtil.stringify(CombatView.project(s.state, {"id": "p1", "role": "player"}))


func _dm_text() -> String:
	return JsonUtil.stringify(CombatView.project(s.state, {"id": "dm", "role": "dm"}))


func test_players_get_no_hidden_combatant_hp_ac_or_roll() -> void:
	var secrets: Array[String] = [SECRET_NAME, Kit.id_of(s, "Ogre") + "\",\"hp\"", "\"cur\":69", "\"max\":77", "vs AC 11", "\"ac\":11",
		"25 vs AC", "\"natural\"", "Greatclub: 25", "2d8 + 4 (4, 4)", "spiritual", "\"stat\"", "OGRE_ROLL", "LURKER_ROLL", "\"init\":9", "\"init\":18", "bless", "\"monster\":\"ogre\""]
	var player := _player_text()
	var dm := _dm_text()
	var leaked: Array[String] = []
	for secret in secrets:
		if player.contains(secret):
			leaked.append(secret)
	assert_eq(leaked, [] as Array[String], "nothing hidden reaches a player")
	for must: String in [SECRET_NAME, "\"max\":77", "vs AC 11", "25 vs AC 16", "OGRE_ROLL", "LURKER_ROLL"]:
		assert_true(dm.contains(must), "the DM's view has %s" % must)


func test_players_see_what_the_table_sees() -> void:
	var view := CombatView.project(s.state, {"id": "p1", "role": "player"})
	var ogre: Dictionary = (view["combatants"] as Dictionary)[Kit.id_of(s, "Ogre")]
	assert_eq(String(ogre["name"]), "Ogre")
	assert_false(ogre.has("hp"))
	assert_false(ogre.has("ac"))
	assert_eq(String(ogre["look"]["size"]), "large")
	var mine: Dictionary = (view["combatants"] as Dictionary)[Kit.id_of(s, "Test Fighter")]
	assert_eq(int(mine["ac"]), 16, "their own AC")
	assert_eq((view["order"] as Array).size(), 2, "the hidden goblin isn't in the order")
	assert_eq(String(view["current"]), "", "it's the hidden goblin's turn: players see nobody")
	assert_eq(int(view["turn"]), -1)
	var lines: Array = []
	for e: Variant in view["log"]:
		lines.append(String((e as Dictionary)["text"]))
		assert_false((e as Dictionary).has("dm"))
	assert_has(lines, "Test Fighter hits Ogre with Longsword: 14, 8 slashing.")
	assert_has(lines, "Ogre hits Test Fighter with Greatclub: 12 bludgeoning.")


func test_revealing_brings_the_combatant_in() -> void:
	var lurker := Kit.id_of(s, SECRET_NAME)
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": lurker, "patch": {"hidden": false}}))
	assert_true(_player_text().contains(SECRET_NAME))
	assert_has(String(Kit.last_log(s)["text"]), "joins the fight!")
	var view := CombatView.project(s.state, {"id": "p1", "role": "player"})
	assert_eq(String(view["current"]), lurker)


func test_hp_visible_to_all_shows_the_hp() -> void:
	var ogre := Kit.id_of(s, "Ogre")
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": ogre, "patch": {"hp_visible": "all", "ac_hidden": false}}))
	var view := CombatView.project(s.state, {"id": "p1", "role": "player"})
	var o: Dictionary = (view["combatants"] as Dictionary)[ogre]
	assert_eq(int(o["hp"]["cur"]), 69)
	assert_eq(int(o["ac"]), 11)


func test_prompts_reach_only_their_owner() -> void:
	var me := Kit.id_of(s, "Test Fighter")
	assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": me, "spell": "bless"}))
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [me, Kit.id_of(s, "Ogre")], "amount": 4}))
	assert_eq(CombatState.prompts(s.state).size(), 2, "the ogre and the fighter both concentrate")
	assert_eq((CombatView.project(s.state, {"id": "p1", "role": "player"})["prompts"] as Dictionary).size(), 1)
	assert_eq((CombatView.project(s.state, {"id": "p2", "role": "player"})["prompts"] as Dictionary).size(), 0)


func test_undo_labels_never_hold_hidden_numbers() -> void:
	for t: Dictionary in s.transactions():
		var label := s.describe_tx(t)
		assert_false(label.contains("vs AC 16"), "an undo label: %s" % label)
		assert_false(label.contains(SECRET_NAME), "an undo label: %s" % label)


func test_a_field_nobody_named_stays_hidden() -> void:
	# The projection is an allow-list: a field added to a combatant later never reaches a player by accident.
	var state := {"combat": {"active": true, "round": 1, "turn": 0, "order": ["x", "y"], "settings": {"hide_monster_rolls": true},
		"combatants": {"x": {"id": "x", "kind": "monster", "name": "X", "init": 14, "brand_new_field": "S3CRET_A"},
			"y": {"id": "y", "kind": "pc", "name": "Y", "owner": "p1", "brand_new_field": "S3CRET_B"}},
		"log": [{"id": "l1", "kind": "attack", "text": "X attacks.", "round": 1, "brand_new_field": "S3CRET_C", "fx": {"kind": "hit", "natural": 20}}],
		"brand_new_root_field": "S3CRET_D"}}
	var text := JsonUtil.stringify(CombatView.project(state, {"id": "p1", "role": "player"}))
	for secret: String in ["S3CRET_A", "S3CRET_B", "S3CRET_C", "S3CRET_D", "\"natural\"", "\"init\":14"]:
		assert_false(text.contains(secret), "%s stays hidden" % secret)
	assert_true(text.contains("X attacks."))


func test_the_net_firewall_finds_the_battle() -> void:
	var vis := Visibility.new(Kit.registry())
	var roots: Array = []
	for p: Dictionary in vis.projectors:
		roots.append(String(p["root"]))
	assert_has(roots, CombatState.ROOT, "CombatModule has ROOT and project()")
	var player := {"id": "p1", "role": "player"}
	var snap := vis.snapshot_for(s, player)
	var text := JsonUtil.stringify(snap)
	assert_false(text.contains(SECRET_NAME), "the snapshot a player is sent")
	assert_false(text.contains("OGRE_ROLL"))
	# A public log line passes as itself; a hidden step becomes a placeholder.
	for e: GameEvent in s.history:
		var out := vis.project_event(e.to_dict(), player, s.state)
		var ev: Dictionary = out["event"]
		assert_false(JsonUtil.stringify(ev).contains(SECRET_NAME), "event %s" % e.type)
		assert_false(JsonUtil.stringify(ev).contains("vs AC 11"), "event %s" % e.type)
