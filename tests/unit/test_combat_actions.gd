extends TestCase
## The standard actions as turn states (D2-SYS-52/53): Dodge, Disengage, Dash, Hide, Help, with Cunning
## Action and Nimble Escape as bonus actions; an ambusher hidden from the players attacks with advantage and
## is revealed by it. SRD monsters and invented heroes only.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var fighter := ""
var rogue := ""


func before_each() -> void:
	s = Kit.store()
	fighter = Kit.pc(s, "Test Fighter", "p1")
	rogue = Kit.pc(s, "Sample Rogue", "p2", {"classes": [{"id": "rogue", "level": 3}], "inventory": [{"uid": "itm_b", "item": "longsword", "equipped": true}]})
	Kit.map(s)
	Kit.token(s, "fig", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "rog", [2.5, 3.5], {"name": "Sample Rogue", "owner": "p2"})
	Kit.token(s, "gob", [3.5, 2.5], {"name": "Goblin"})
	Kit.token(s, "lurk", [6.5, 6.5], {"name": "Goblin 2", "hidden": true})
	var specs: Array = []
	var n := 20
	for t: String in ["fig", "rog", "gob", "lurk"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": n}))
		n -= 1
	assert_ok(Kit.start(s, specs))


func _cid(character_id: String) -> String:
	return String(CombatState.by_character(s.state, character_id).get("id", ""))


func _scimitar() -> Dictionary:
	return MonsterStats.find_action(MonsterStats.entry("goblin"), "Scimitar")


func test_dodge_gives_attackers_disadvantage_until_its_next_turn() -> void:
	var r := Kit.runner(s, [10, 10, 10, 10, 10, 10, 10, 10])
	assert_ok(r.standard(_cid(fighter), "dodge"))
	assert_true(CombatState.has_state(Kit.named(s, "Test Fighter"), "dodging"))
	assert_eq(int((Kit.named(s, "Test Fighter")["economy"] as Dictionary)["action"]), 0, "it used the action")
	var plan := r.plan_attack(Kit.id_of(s, "Goblin"), _cid(fighter), _scimitar())
	assert_ok(plan)
	assert_eq(int((plan.value as Dictionary)["advantage"]), -1, "attacks against a dodging creature have disadvantage")
	for i in 4:
		assert_ok(r.next_turn())
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_false(CombatState.has_state(Kit.named(s, "Test Fighter"), "dodging"), "it ends at the start of its next turn")


func test_disengage_and_dash() -> void:
	var r := Kit.runner(s)
	assert_ok(r.standard(_cid(fighter), "disengage"))
	assert_true(CombatState.has_state(Kit.named(s, "Test Fighter"), "disengaged"))
	assert_eq(int((Kit.named(s, "Test Fighter")["economy"] as Dictionary)["action"]), 0)
	var before := int((Kit.named(s, "Test Fighter")["economy"] as Dictionary)["movement"])
	assert_ok(Kit.run(s, CombatModule.STANDARD, {"id": _cid(fighter), "action": "dash"}))
	assert_eq(int((Kit.named(s, "Test Fighter")["economy"] as Dictionary)["movement"]), before + 30, "Dash: its speed again")
	assert_true(String(Kit.last_log(s)["text"]).contains("dashes"))


func test_cunning_action_and_nimble_escape_are_bonus_actions() -> void:
	assert_true(CombatRunner.bonus_escape(s.state, Kit.named(s, "Sample Rogue")), "rogue 3: Cunning Action")
	assert_true(CombatRunner.bonus_escape(s.state, Kit.named(s, "Goblin")), "goblin: Nimble Escape")
	assert_false(CombatRunner.bonus_escape(s.state, Kit.named(s, "Test Fighter")))
	assert_ok(Kit.runner(s).standard(_cid(rogue), "disengage", {"spend": "bonus_action"}))
	var eco: Dictionary = Kit.named(s, "Sample Rogue")["economy"]
	assert_eq(int(eco["bonus_action"]), 0)
	assert_eq(int(eco["action"]), 1, "the action is still free")


func test_help_gives_the_ally_advantage_once() -> void:
	var r := Kit.runner(s, [12, 12, 3, 3])
	assert_ok(r.standard(_cid(rogue), "help", {"target": _cid(fighter)}))
	assert_true(CombatState.has_state(Kit.named(s, "Test Fighter"), "helped"))
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	var res := r.attack(_cid(fighter), Kit.id_of(s, "Goblin"), sword)
	assert_ok(res)
	assert_eq(int((res.value as Dictionary)["advantage"]), 1, "helped: advantage")
	assert_false(CombatState.has_state(Kit.named(s, "Test Fighter"), "helped"), "used up by the attack")


func test_hide_rolls_stealth_and_the_next_attack_gives_it_away() -> void:
	var r := Kit.runner(s, [15, 12, 12, 3, 3])
	assert_ok(r.standard(_cid(rogue), "hide", {"spend": "bonus_action"}))
	var me := Kit.named(s, "Sample Rogue")
	assert_true(CombatState.has_state(me, "hidden"))
	assert_true(int((me["states"] as Dictionary)["hidden"]["stealth"]) >= 15)
	var players := CombatView.project(s.state, {"id": "p1", "role": "player"})
	var seen: Dictionary = (CombatState.combatants({"combat": players}) as Dictionary)[String(me["id"])]
	assert_eq((seen["states"] as Dictionary)["hidden"], {}, "players never see the Stealth total of another's hiding")
	var sword := CombatRunner.actions_for(s.state, me)[0]
	var res := r.attack(String(me["id"]), Kit.id_of(s, "Goblin"), sword)
	assert_ok(res)
	assert_eq(int((res.value as Dictionary)["advantage"]), 1, "unseen: advantage")
	assert_false(CombatState.has_state(Kit.named(s, "Sample Rogue"), "hidden"), "attacking gives it away")


func test_an_ambusher_hidden_from_the_players_strikes_with_advantage_and_is_revealed() -> void:
	var lurker := Kit.id_of(s, "Goblin 2")
	assert_true(bool(Kit.named(s, "Goblin 2")["hidden"]))
	var r := Kit.runner(s, [12, 12, 3])
	var res := r.attack(lurker, _cid(fighter), MonsterStats.find_action(MonsterStats.entry("goblin"), "Shortbow").merged({"key": "shortbow"}))
	assert_ok(res)
	assert_true(String((res.value as Dictionary)["preview"]).to_lower().contains("unseen") or int((res.value as Dictionary)["advantage"]) == 1)
	assert_false(bool(Kit.named(s, "Goblin 2")["hidden"]), "revealed by its attack")
	assert_false(bool(TableData.token(s.state, "m", "lurk")["hidden"]), "its token too")
	assert_true(Kit.log_of(s, "reveal").size() >= 1)
