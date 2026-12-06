extends TestCase
## D2-SYS-81, rules edges: standing up from prone costs half the speed (a player without enough movement is
## refused, the DM can force it); Hold Person paralyses on a failed Wisdom save, repeats the save at the end of
## each of the target's turns, and ends with the caster's concentration; the DM's advantage / disadvantage and
## cover picks reach the next attack. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""
var cleric := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	cleric = Kit.pc(s, "Sample Cleric", "p2", {"classes": [{"id": "cleric", "level": 3}],
		"abilities": {"str": 12, "dex": 10, "con": 14, "int": 10, "wis": 16, "cha": 10},
		"spellcasting": {"prepared": ["hold_person", "command"]}})
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"character": cleric, "init": 15},
		{"monster": "goblin", "name": "Goblin", "init": 10}]))


func _cid(character_id: String) -> String:
	return String(CombatState.by_character(s.state, character_id).get("id", ""))


func test_standing_up_costs_half_the_speed() -> void:
	var me := _cid(pc)
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": me, "condition": "prone"}))
	assert_ok(Kit.run(s, CombatModule.STAND, {"id": me}, "p1", Kit.PLAYER), "the player stands on their turn")
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "prone"))
	assert_eq(CombatState.movement_left(s.state, Kit.named(s, "Test Fighter")), 15, "30 ft speed: 15 ft spent")
	assert_has(String(Kit.last_log(s)["text"]), "stands up (15 ft of movement)")


func test_not_enough_movement_to_stand_unless_the_dm_says_so() -> void:
	var me := _cid(pc)
	assert_ok(Kit.run(s, CombatModule.ECONOMY, {"id": me, "what": "movement", "value": 10}))
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": me, "condition": "prone"}))
	assert_err(Kit.run(s, CombatModule.STAND, {"id": me}, "p1", Kit.PLAYER), &"no_movement")
	assert_ok(Kit.run(s, CombatModule.STAND, {"id": me, "force": true}), "the DM can force it")
	assert_eq(CombatState.movement_left(s.state, Kit.named(s, "Test Fighter")), 0)


func test_hold_person_paralyses_and_ends_with_concentration() -> void:
	var gob := Kit.id_of(s, "Goblin")
	# The goblin's Wisdom save: 5 - 1 = 4 against DC 13 (Wis 16, proficiency 2).
	assert_ok(Kit.runner(s, [5]).cast(_cid(cleric), "hold_person", 2, [gob]))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Goblin"), "paralyzed"))
	var repeats := false
	for t: Variant in (CombatState.root(s.state).get("timers", {}) as Dictionary).values():
		var td: Dictionary = t
		if String(td.get("condition", "")) == "paralyzed" and String(td.get("kind", "")) == "save_ends":
			repeats = int((td["save"] as Dictionary)["dc"]) == 13 and String((td["save"] as Dictionary)["ability"]) == "wis"
	assert_true(repeats, "a DC 13 Wisdom save at the end of each of its turns")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": _cid(cleric), "condition": "stunned"}))
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Goblin"), "paralyzed"), "the cleric's concentration broke: the goblin is free")


func test_command_grovel_knocks_prone_on_a_failed_save() -> void:
	assert_ok(Kit.runner(s, [3]).cast(_cid(cleric), "command", 1, [Kit.id_of(s, "Goblin")]))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Goblin"), "prone"))


func test_the_dms_roll_and_cover_picks_reach_the_next_attack() -> void:
	var screen := CombatScreen.new()
	assert_true(screen.attack_opts().is_empty(), "normal, cover from the map")
	screen.roll_mode = "advantage"
	screen.cover_mode = "half"
	var opts := screen.attack_opts()
	assert_eq(JSON.stringify(opts), JSON.stringify({"advantage": ["the DM's call"], "cover": "half"}))
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	var plan := Kit.runner(s, [3, 18, 6]).plan_attack(_cid(pc), Kit.id_of(s, "Goblin"), sword, opts)
	assert_ok(plan)
	var roll: Dictionary = (plan.value as Dictionary)["payload"]["roll"]
	assert_eq(int(roll["total"]), 18 + 5, "advantage: the higher d20 (18) + 5")
	assert_eq(String((plan.value as Dictionary)["payload"].get("cover", "")), "half", "the DM's half cover goes with the attack (+2 AC)")
	screen.free()


func test_a_poisoned_monster_rolls_its_contest_with_disadvantage() -> void:
	var gob := Kit.id_of(s, "Goblin")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": gob, "condition": "poisoned"}))
	# The fighter's Athletics: 10 + 5 = 15. The goblin's Acrobatics (+2) with disadvantage: 18 and 2, so 4.
	assert_ok(Kit.runner(s, [10, 18, 2]).contest(_cid(pc), gob, "shove_prone"))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Goblin"), "prone"), "without the disadvantage its 20 would have won")


func test_a_fall_deals_1d6_per_10_feet_and_lands_prone() -> void:
	assert_ok(Kit.runner(s, [2, 3, 4]).fall(_cid(pc), 30))
	assert_eq(int(Kit.hp(s, "Test Fighter")["cur"]), 28 - 9, "3d6: 2 + 3 + 4")
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Test Fighter"), "prone"))
	assert_has(String(Kit.last_log(s)["text"]), "lands prone")
	assert_err(Kit.runner(s).fall(_cid(pc), 5), &"too_short")


func test_unarmed_strikes_and_improvised_weapons_are_always_there() -> void:
	var by := {}
	for a: Dictionary in CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter")):
		by[String(a["name"])] = a
	assert_true(by.has("Unarmed strike") and by.has("Improvised weapon"))
	assert_eq(int(by["Unarmed strike"]["attack"]["bonus"]), 5, "Str +3 and proficiency")
	assert_eq(String(by["Unarmed strike"]["damage"][0]["formula"]), "4", "1 + Str")
	assert_eq(int(by["Improvised weapon"]["attack"]["bonus"]), 3, "no proficiency")
	assert_eq(String(by["Improvised weapon"]["damage"][0]["formula"]), "1d4+3")
	assert_ok(Kit.runner(s, [15, 2]).attack(_cid(pc), Kit.id_of(s, "Goblin"), by["Improvised weapon"]))
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 7 - 5, "15 + 3 hits AC 15: 1d4 (2) + 3")


func test_the_dms_roll_pick_counts_for_a_hide_check() -> void:
	var gob := Kit.id_of(s, "Goblin")
	var bonus := CombatState.skill_bonus(s.state, Kit.named(s, "Goblin"), "stealth").total()
	assert_ok(Kit.runner(s, [3, 17]).standard(gob, "hide", {"advantage": ["the DM's call"]}))
	assert_eq(int((Kit.named(s, "Goblin")["states"] as Dictionary)["hidden"]["stealth"]), 17 + bonus, "advantage: the higher d20")
