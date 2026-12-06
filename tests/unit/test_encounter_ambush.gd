extends TestCase
## Rehearsal (D2-ENC-01): an ambush from tall grass, run on the board the way the DM runs it. Three hidden
## ghouls get tokens next to the camp, roll Stealth against four tired level-3 heroes' passive Perception,
## claws paralyze, a hit from 5 ft on the paralyzed hero crits, a second wave joins hidden and breaks cover
## with a sting, and the fight ends with the victory sting. SRD monsters and invented heroes only.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var heroes: Array[String] = []
var cues: PackedStringArray = []
var presenter: CombatPresenter


func before_each() -> void:
	s = Kit.store()
	heroes.clear()
	cues.clear()
	Kit.map(s)
	for i in 4:
		var id := Kit.pc(s, "Hero %d" % (i + 1), "p%d" % (i + 1))
		heroes.append(id)
		assert_ok(Kit.run(s, CharacterModule.CONDITION_ADD, {"id": id, "condition": "exhaustion", "level": 2}))
		Kit.token(s, "pc%d" % (i + 1), [4.5 + i, 6.5], {"name": "Hero %d" % (i + 1), "owner": "p%d" % (i + 1)})
	presenter = CombatPresenter.new()
	presenter.play_cue = func(what: String) -> void: cues.append(what)
	tree.root.add_child(presenter)
	presenter.bind(s)


func after_each() -> void:
	if presenter != null and is_instance_valid(presenter):
		presenter.queue_free()


func _ghoul_ids() -> Array[String]:
	var out: Array[String] = []
	for c: Dictionary in CombatState.in_order(s.state):
		if String(c.get("monster", "")) == "ghoul":
			out.append(String(c["id"]))
	return out


func test_the_ghoul_ambush_end_to_end() -> void:
	var r := Kit.runner(s, [18, 17, 16, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1])
	# 1. Three hidden ghouls, tokens placed in the grass near a spot the DM picked.
	var wave1 := CombatPlacement.place(s.state, CombatRunner.monster_specs("ghoul", 3, true, {}, true), "m", Vector2(5.5, 2.5), func(_id: String) -> String: return "")
	# 2. Stealth vs passive Perception (exhaustion: disadvantage on checks, so -5 passive).
	var check := r.surprise_check(wave1, heroes)
	assert_ok(check)
	var shocked: Array = (check.value as Dictionary)["surprised"]
	assert_false(shocked.is_empty(), "tired heroes miss ghouls in tall grass: %s" % (check.value as Dictionary)["text"])
	# 3. Start: heroes with their tokens, ghouls with init fixed so the test controls the order.
	var specs: Array = []
	for i in 4:
		var sp := CombatRunner.character_spec(heroes[i], {"map": "m", "id": "pc%d" % (i + 1)})
		sp["init"] = 10 - i
		if shocked.has(heroes[i]):
			sp["surprised"] = true
		specs.append(sp)
	for g: Variant in wave1:
		specs.append((g as Dictionary).merged({"init": 15}))
	assert_ok(Kit.start(s, specs))
	assert_has(cues, "turn.initiative")
	assert_has(cues, "music.combat")
	var ghouls := _ghoul_ids()
	assert_eq(ghouls.size(), 3)
	for gid: String in ghouls:
		assert_true(bool(CombatState.token_of(s.state, CombatState.combatant(s.state, gid))["hidden"]), "tokens hidden in the grass")
	# The ghouls break cover as they attack.
	for gid: String in ghouls:
		assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": gid, "patch": {"hidden": false}}))
	assert_has(cues, "encounter.ambush")
	# 4. Claws on Hero 1: hit, failed DC 10 Con save, paralyzed.
	var h1 := String(CombatState.by_character(s.state, heroes[0])["id"])
	var claws := MonsterStats.find_action(MonsterStats.entry("ghoul"), "Claws")
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": ghouls[0], "target": h1, "roll": Kit.d20(16, 4), "within_5ft": true,
		"damage": [Kit.damage("2d4+2", [2, 2], "slashing")], "action": {"name": "Claws", "key": "claws"}, "rider_roll": Kit.d20(3, 2, &"save")}))
	assert_true(CombatState.has_condition(s.state, CombatState.combatant(s.state, h1), "paralyzed"))
	# 5. The next ghoul's claws from 5 ft: an automatic critical hit.
	assert_ok(Kit.run(s, CombatModule.ATTACK, {"attacker": ghouls[1], "target": h1, "roll": Kit.d20(12, 4), "within_5ft": true,
		"damage": [Kit.damage("2d4+2", [1, 1, 1, 1], "slashing", true)], "action": {"name": "Claws", "key": "claws"}, "rider_roll": Kit.d20(15, 2, &"save")}))
	assert_true(String(Kit.log_of(s, "attack").back()["text"]).contains("critical hit"))
	assert_has(cues, "combat.crit")
	# 6. A second wave joins hidden, with tokens, then breaks cover.
	var wave2 := CombatPlacement.place(s.state, CombatRunner.monster_specs("ghoul", 2, true, s.state, true), "m", Vector2(9.5, 2.5), func(_id: String) -> String: return "")
	for g: Variant in wave2:
		(g as Dictionary)["init"] = 12
	assert_ok(Kit.run(s, CombatModule.ADD, {"combatants": wave2}))
	ghouls = _ghoul_ids()
	assert_eq(ghouls.size(), 5)
	var newest := Kit.named(s, "Ghoul 5")
	assert_true(bool(newest["hidden"]))
	assert_false(CombatState.token_of(s.state, newest).is_empty(), "the wave has tokens")
	assert_ok(Kit.run(s, CombatModule.UPDATE, {"id": newest["id"], "patch": {"hidden": false}}))
	# 7. The heroes win: every ghoul falls, the fight ends with the victory sting.
	for gid: String in _ghoul_ids():
		assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [gid], "amount": 40, "type": "radiant"}))
	assert_ok(Kit.run(s, CombatModule.END, {}))
	assert_has(cues, "encounter.victory")
	assert_has(cues, "music.after")
