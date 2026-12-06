extends TestCase
## On-hit riders (D2-SYS-04): a ghoul's claws paralyze (DC 10 Con, save ends; elves and undead immune), a
## ghast's take elves too, a wolf's bite trips, a specter's touch drains the HP maximum. A miss never does.
## SRD monsters and invented heroes only.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var human := ""
var elf := ""


func before_each() -> void:
	s = Kit.store()
	human = Kit.pc(s, "Test Fighter", "p1")
	elf = Kit.pc(s, "Sample Elf", "p2", {"species": "elf"})


func _start(monsters: Array) -> void:
	var specs: Array = [{"character": human, "init": 12}, {"character": elf, "init": 11}]
	var n := 20
	for m: Variant in monsters:
		specs.append({"monster": String(m), "init": n})
		n -= 1
	assert_ok(Kit.start(s, specs))


func _action(monster_id: String, action_name: String) -> Dictionary:
	return MonsterStats.find_action(MonsterStats.entry(monster_id), action_name)


## The module's attack, as the DM's screen sends it: a hit for `dmg` with an optional rider save.
func _hit(attacker: String, target_id: String, action: Dictionary, dmg: Dictionary, rider_roll: Variant = null, natural: int = 15) -> Result:
	var p := {"attacker": Kit.id_of(s, attacker), "target": target_id, "roll": Kit.d20(natural, 4), "damage": [dmg],
		"action": {"name": action["name"], "key": MonsterStats.action_key(action), "kind": "melee_weapon"}}
	if rider_roll != null:
		p["rider_roll"] = rider_roll
	return Kit.run(s, CombatModule.ATTACK, p)


func _cid(character_id: String) -> String:
	return String(CombatState.by_character(s.state, character_id).get("id", ""))


func _has(character_id: String, cond: String) -> bool:
	var c := CombatState.by_character(s.state, character_id)
	return CombatState.has_condition(s.state, c, cond)


func test_reads_the_riders_from_the_stat_blocks() -> void:
	var claws := CombatRiders.of(_action("ghoul", "Claws"))
	assert_eq(String(claws["condition"]), "paralyzed")
	assert_eq(int(claws["dc"]), 10)
	assert_eq(String(claws["ability"]), "con")
	assert_eq(String((claws["duration"] as Dictionary)["kind"]), "save_ends")
	assert_eq(claws["exempt"], ["elf", "undead"])
	assert_eq(CombatRiders.of(_action("ghast", "Claws"))["exempt"], ["undead"], "a ghast's paralysis takes elves too")
	var bite := CombatRiders.of(_action("wolf", "Bite"))
	assert_eq(String(bite["condition"]), "prone")
	assert_eq(int(bite["dc"]), 11)
	assert_eq(int(CombatRiders.of(_action("dire_wolf", "Bite"))["dc"]), 13)
	assert_true(bool(CombatRiders.of(_action("specter", "Life Drain")).get("drain", false)))
	assert_true(CombatRiders.of(_action("ghoul", "Bite")).is_empty(), "the ghoul's bite is just damage")
	assert_true(CombatRiders.describe(claws).contains("elves and undead immune"))


func test_ghoul_claws_paralyze_a_human_who_then_repeats_the_save() -> void:
	_start(["ghoul"])
	var claws := _action("ghoul", "Claws")
	assert_ok(_hit("Ghoul", _cid(human), claws, Kit.damage("2d4+2", [2, 3], "slashing"), Kit.d20(4, 2, &"save")))
	assert_true(_has(human, "paralyzed"), "failed DC 10 Con: paralyzed")
	var line := Kit.last_log(s)
	assert_true(String(line["text"]).contains("fails the DC 10 Con save: 6 and is paralyzed"), String(line["text"]))
	assert_eq(String((line["fx"] as Dictionary)["condition"]), "paralyzed")
	var timers: Dictionary = CombatState.root(s.state).get("timers", {})
	assert_eq(timers.size(), 1)
	var t: Dictionary = timers.values()[0]
	assert_eq(String(t["kind"]), "save_ends")
	assert_eq(String(t["target"]), _cid(human))
	# The ghoul's turn ends, then the fighter's: their repeat save (rolled 15 + Con) ends it.
	var r := Kit.runner(s, [15, 15, 15, 15])
	assert_ok(r.next_turn())  # the fighter's turn
	assert_ok(r.next_turn())  # the fighter's turn ends: the save
	assert_false(_has(human, "paralyzed"), "a successful repeat save ends it")


func test_a_miss_never_paralyzes_and_a_success_shrugs_it_off() -> void:
	_start(["ghoul"])
	var claws := _action("ghoul", "Claws")
	assert_ok(_hit("Ghoul", _cid(human), claws, Kit.damage("2d4+2", [2, 3], "slashing"), Kit.d20(1, 2, &"save"), 2))
	assert_false(_has(human, "paralyzed"), "a miss")
	assert_ok(_hit("Ghoul", _cid(human), claws, Kit.damage("2d4+2", [2, 3], "slashing"), Kit.d20(12, 2, &"save")))
	assert_false(_has(human, "paralyzed"), "14 beats DC 10")
	assert_true(String(Kit.last_log(s)["text"]).contains("shrugs off"))


func test_elves_and_undead_are_spared_but_not_by_a_ghast() -> void:
	_start(["ghoul", "ghast"])
	var claws := _action("ghoul", "Claws")
	assert_ok(_hit("Ghoul", _cid(elf), claws, Kit.damage("2d4+2", [2, 3], "slashing"), Kit.d20(1, 0, &"save")))
	assert_false(_has(elf, "paralyzed"), "elves are immune to ghoul paralysis")
	assert_true(String(Kit.last_log(s)["text"]).contains("is an elf"), String(Kit.last_log(s)["text"]))
	assert_ok(_hit("Ghoul", Kit.id_of(s, "Ghast"), claws, Kit.damage("2d4+2", [2, 3], "slashing"), Kit.d20(1, 0, &"save")))
	assert_false(CombatState.has_condition(s.state, Kit.named(s, "Ghast"), "paralyzed"), "undead are immune")
	assert_ok(_hit("Ghast", _cid(elf), _action("ghast", "Claws"), Kit.damage("2d6+3", [2, 3], "slashing"), Kit.d20(3, 0, &"save")))
	assert_true(_has(elf, "paralyzed"), "a ghast's claws paralyze elves")


func test_a_paralyzed_target_takes_a_critical_hit_from_5_feet() -> void:
	_start(["ghoul"])
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": _cid(human), "condition": "paralyzed"}))
	var bite := _action("ghoul", "Bite")
	var p := {"attacker": Kit.id_of(s, "Ghoul"), "target": _cid(human), "roll": Kit.d20(14, 2), "within_5ft": true,
		"damage": [Kit.damage("2d6+2", [3, 3, 3, 3], "piercing", true)], "action": {"name": "Bite", "key": MonsterStats.action_key(bite)}}
	assert_ok(Kit.run(s, CombatModule.ATTACK, p))
	assert_true(String(Kit.log_of(s, "attack").back()["text"]).contains("critical hit"))


func test_the_runner_rolls_the_rider_save_with_the_attack() -> void:
	_start(["dire_wolf"])
	# attack d20 15 (+5 = 20 hits AC 16), damage 2d6 (3, 3), the Str save d20 2 (+5 = 7 fails DC 13)
	var r := Kit.runner(s, [15, 3, 3, 2])
	var res := r.attack(Kit.id_of(s, "Dire Wolf"), _cid(human), _action("dire_wolf", "Bite").merged({"key": "bite"}))
	assert_ok(res)
	assert_true(_has(human, "prone"), "knocked prone")
	var preview := String((res.value as Dictionary)["preview"])
	assert_true(preview.contains("Str save ") and preview.ends_with(": prone"), preview)


func test_without_a_roll_the_dm_gets_a_prompt_to_roll_it() -> void:
	_start(["wolf"])
	var bite := _action("wolf", "Bite")
	assert_ok(_hit("Wolf", _cid(human), bite, Kit.damage("2d4+2", [2, 2], "piercing")))
	var ps := CombatState.prompts(s.state)
	assert_eq(ps.size(), 1)
	var pid := String(ps.keys()[0])
	assert_eq(String((ps[pid] as Dictionary)["kind"]), "rider")
	var r := Kit.runner(s, [1])
	assert_ok(r.rider(pid))
	assert_true(_has(human, "prone"))
	assert_true(CombatState.prompts(s.state).is_empty())


func test_life_drain_lowers_the_hp_maximum() -> void:
	_start(["specter"])
	var before := int(CombatState.hp(s.state, CombatState.by_character(s.state, human))["max"])
	assert_ok(_hit("Specter", _cid(human), _action("specter", "Life Drain"), Kit.damage("3d6", [2, 2, 2], "necrotic"), Kit.d20(2, 0, &"save")))
	var after := CombatState.hp(s.state, CombatState.by_character(s.state, human))
	assert_eq(int(after["max"]), before - 6, "drained by the 6 necrotic damage")
	assert_true(int(after["cur"]) <= int(after["max"]))
	assert_ok(Kit.undo(s))
	assert_eq(int(CombatState.hp(s.state, CombatState.by_character(s.state, human))["max"]), before, "one undo puts it back")


func test_the_dm_can_wave_it_off_or_force_it() -> void:
	_start(["ghoul"])
	var claws := _action("ghoul", "Claws")
	var p := {"attacker": Kit.id_of(s, "Ghoul"), "target": _cid(elf), "roll": Kit.d20(15, 4), "damage": [Kit.damage("2d4+2", [2, 3], "slashing")],
		"action": {"name": "Claws", "key": MonsterStats.action_key(claws)}, "rider_roll": Kit.d20(1, 0, &"save"), "rider": "force"}
	assert_ok(Kit.run(s, CombatModule.ATTACK, p))
	assert_true(_has(elf, "paralyzed"), "the DM ruled this elf isn't spared")
	p["target"] = _cid(human)
	p["rider"] = "skip"
	assert_ok(Kit.run(s, CombatModule.ATTACK, p))
	assert_false(_has(human, "paralyzed"))
