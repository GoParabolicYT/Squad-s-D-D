extends TestCase
## The 5e SRD conformance matrix, wave 3, through the real commands: concentration (the DC, keeping and losing
## it, and losing it when incapacitated or at 0 HP), reactions (one per round, back at the start of the
## creature's turn, needed for an opportunity attack), death saves, shoving (prone or away, then what prone
## does to attacks) and cover raising the AC of a real attack. Hand-worked from the SRD 5.1 text. Invented
## heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")


func _fight(extra: Array, sheet: Dictionary = {}) -> Dictionary:
	var s := Kit.store()
	var pc := Kit.pc(s, "Test Fighter", "p1", sheet)
	var specs: Array = [{"character": pc, "init": 20}]
	specs.append_array(extra)
	assert_ok(Kit.start(s, specs))
	return {"s": s, "pc": pc, "me": String(CombatState.by_character(s.state, pc).get("id", ""))}


func _conc(s: StateStore, pc: String) -> String:
	return String(CharacterData.read(CharacterModule.record(s.state, pc), "sheet/spellcasting/concentrating_on", ""))


func _prompt(s: StateStore, kind: String) -> Dictionary:
	for p: Variant in CombatState.prompts(s.state).values():
		if String((p as Dictionary).get("kind", "")) == kind:
			return p
	return {}


# ------------------------------------------------------------------------------------------------ concentration

func test_concentration_saves() -> void:
	# The fighter's Con save is +4 (Con 14, proficient). [damage, DC, d20, kept, why]
	var cases: Array = [
		[9, 10, 6, true, "half of 9 is under 10: DC 10, 6 + 4 = 10 keeps it"],
		[9, 10, 5, false, "5 + 4 = 9 loses it"],
		[24, 12, 8, true, "half of 24: DC 12"],
		[27, 13, 8, false, "half of 27 rounds down: DC 13, 12 loses it"],
		[1, 10, 1, false, "a natural 1 on a save is just 1 + 4 = 5 here: lost"],
	]
	for c: Variant in cases:
		var row: Array = c
		var f := _fight([{"monster": "goblin", "init": 10}])
		var s: StateStore = f["s"]
		assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": f["me"], "spell": "bless"}))
		assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [f["me"]], "amount": int(row[0]), "type": "slashing"}))
		var p := _prompt(s, "concentration")
		assert_eq(int(p.get("dc", 0)), int(row[1]), "DC: %s" % row[4])
		assert_ok(Kit.runner(s, [int(row[2])]).concentration(String(p.get("id", ""))))
		assert_eq(_conc(s, String(f["pc"])) == "bless", bool(row[3]), String(row[4]))


func test_concentration_ends_when_incapacitated_or_dropped() -> void:
	# [what happens, why]
	var cases: Array = ["paralyzed", "stunned", "unconscious", "incapacitated", "zero_hp"]
	for c: Variant in cases:
		var what := String(c)
		var f := _fight([{"monster": "goblin", "init": 10}])
		var s: StateStore = f["s"]
		assert_ok(Kit.run(s, CombatModule.CONCENTRATION_SET, {"target": f["me"], "spell": "bless"}))
		if what == "zero_hp":
			assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [f["me"]], "amount": 28, "type": "slashing"}))
		else:
			assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": f["me"], "condition": what}))
		assert_eq(_conc(s, String(f["pc"])), "", "%s: concentration ends" % what)
		assert_true(_prompt(s, "concentration").is_empty(), "%s: no save to make" % what)
	# Prone or frightened don't incapacitate: it holds.
	var g := _fight([{"monster": "goblin", "init": 10}])
	var gs: StateStore = g["s"]
	assert_ok(Kit.run(gs, CombatModule.CONCENTRATION_SET, {"target": g["me"], "spell": "bless"}))
	assert_ok(Kit.run(gs, CombatModule.CONDITION_ADD, {"target": g["me"], "condition": "prone"}))
	assert_eq(_conc(gs, String(g["pc"])), "bless", "prone doesn't end concentration")
	# A monster knocked out (not killed) loses its concentration too.
	var m := _fight([{"monster": "priest", "name": "Priest", "init": 10}])
	var ms: StateStore = m["s"]
	var priest := Kit.id_of(ms, "Priest")
	assert_ok(Kit.run(ms, CombatModule.UPDATE, {"id": priest, "patch": {"knock_out": true}}))
	assert_ok(Kit.run(ms, CombatModule.CONCENTRATION_SET, {"target": priest, "spell": "spiritual_weapon"}))
	assert_ok(Kit.run(ms, CombatModule.DAMAGE, {"targets": [priest], "amount": 99, "type": "slashing"}))
	assert_eq(String(Kit.named(ms, "Priest").get("concentration", "")), "", "knocked out: concentration ends")


# ------------------------------------------------------------------------------------------------ reactions

func test_one_reaction_per_round_back_at_the_start_of_the_turn() -> void:
	var s := Kit.store()
	var pc := Kit.pc(s)
	Kit.map(s)
	Kit.token(s, "hero", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "gob", [3.5, 2.5], {"name": "Goblin"})
	var specs: Array = [CombatRunner.token_spec(s.state, "m", "hero").merged({"init": 20}), CombatRunner.token_spec(s.state, "m", "gob").merged({"init": 10})]
	assert_ok(Kit.start(s, specs))
	var me := String(CombatState.by_character(s.state, pc).get("id", ""))
	var gob := Kit.id_of(s, "Goblin")
	var away: Array = [Vector2(2.5, 2.5), Vector2(1.5, 2.5)]
	assert_eq(CombatReach.opportunity_attacks(s.state, me, away).size(), 1, "the goblin has its reaction")
	assert_ok(Kit.run(s, CombatModule.ECONOMY, {"id": gob, "what": "reaction", "value": 0}))
	assert_true(CombatReach.opportunity_attacks(s.state, me, away).is_empty(), "its reaction is spent: no opportunity attack")
	var r := Kit.runner(s, [10, 10, 10, 10])
	assert_ok(r.next_turn())
	assert_eq(Kit.current_name(s), "Goblin")
	assert_eq(int((Kit.named(s, "Goblin")["economy"] as Dictionary)["reaction"]), 1, "back at the start of its own turn")


# ------------------------------------------------------------------------------------------------ death saves

func test_death_saves() -> void:
	# From 0 HP, one roll. [d20, successes, failures, HP after, why]
	var cases: Array = [
		[10, 1, 0, 0, "10 or more succeeds"],
		[9, 0, 1, 0, "under 10 fails"],
		[1, 0, 2, 0, "a natural 1 is two failures"],
		[20, 0, 0, 1, "a natural 20: back up with 1 HP, the count resets"],
	]
	for c: Variant in cases:
		var row: Array = c
		var f := _fight([{"monster": "goblin", "init": 10}])
		var s: StateStore = f["s"]
		assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [f["me"]], "amount": 28, "type": "slashing"}))
		assert_ok(Kit.run(s, CombatModule.DEATH_SAVE, {"target": f["me"], "roll": Kit.d20(int(row[0]), 0, &"custom")}))
		var ds := CombatState.death_saves(s.state, Kit.named(s, "Test Fighter"))
		assert_eq([int(ds.get("successes", 0)), int(ds.get("failures", 0))], [int(row[1]), int(row[2])], String(row[4]))
		assert_eq(int(Kit.hp(s, "Test Fighter")["cur"]), int(row[3]), String(row[4]))
	# Damage at 0 HP: a failure, a critical hit two; healing wakes and resets the count.
	var g := _fight([{"monster": "goblin", "name": "Goblin", "init": 10}])
	var gs: StateStore = g["s"]
	assert_ok(Kit.run(gs, CombatModule.DAMAGE, {"targets": [g["me"]], "amount": 28, "type": "slashing"}))
	assert_ok(Kit.run(gs, CombatModule.DAMAGE, {"targets": [g["me"]], "amount": 2, "type": "slashing"}))
	assert_eq(int(CombatState.death_saves(gs.state, Kit.named(gs, "Test Fighter"))["failures"]), 1, "damage at 0 HP: one failure")
	assert_ok(Kit.run(gs, CombatModule.HEAL, {"targets": [g["me"]], "amount": 4}))
	assert_eq(int(Kit.hp(gs, "Test Fighter")["cur"]), 4, "healed from 0")
	assert_false(CombatState.is_dying(gs.state, Kit.named(gs, "Test Fighter")))
	assert_eq(int(CombatState.death_saves(gs.state, Kit.named(gs, "Test Fighter"))["failures"]), 0, "the count resets")


# ------------------------------------------------------------------------------------------------ shove, prone, cover

func test_shove_and_prone() -> void:
	var f := _fight([{"monster": "goblin", "name": "Goblin", "init": 10, "hp": 40}])
	var s: StateStore = f["s"]
	var me := String(f["me"])
	var gob := Kit.id_of(s, "Goblin")
	# Athletics +5 against the goblin's Acrobatics +2. [kind, fighter d20, goblin d20, prone after, why]
	var cases: Array = [
		["shove_prone", 11, 13, true, "16 beats 15: prone"],
		["shove_prone", 10, 13, false, "a tie: nothing happens"],
		["shove_away", 15, 2, false, "pushed 5 feet, not prone"],
	]
	for c: Variant in cases:
		var row: Array = c
		assert_ok(Kit.runner(s, [int(row[1]), int(row[2])]).contest(me, gob, String(row[0])))
		assert_eq(CombatState.has_condition(s.state, Kit.named(s, "Goblin"), "prone"), bool(row[3]), String(row[4]))
		if String(row[0]) == "shove_away":
			assert_has(String(Kit.last_log(s)["text"]), "5 feet")
		assert_ok(Kit.undo(s))
	# Prone: melee attacks from within 5 feet have advantage, ranged ones disadvantage.
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": gob, "condition": "prone"}))
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	var near := Kit.runner(s, [5, 15, 3]).plan_attack(me, gob, sword, {"within_5ft": true})
	assert_eq(int((near.value as Dictionary)["advantage"]), 1, "melee within 5 feet of a prone target: advantage")
	var bow := {"name": "Longbow", "key": "pc_longbow", "attack": {"kind": "ranged_weapon", "bonus": 3}, "damage": [{"formula": "1d8+1", "type": "piercing"}]}
	var far := Kit.runner(s, [15, 5, 3]).plan_attack(me, gob, bow, {"within_5ft": false})
	assert_eq(int((far.value as Dictionary)["advantage"]), -1, "a ranged attack on a prone target: disadvantage")


func test_cover_raises_the_ac_of_a_real_attack() -> void:
	var f := _fight([{"monster": "goblin", "name": "Goblin", "init": 10, "hp": 40}])
	var s: StateStore = f["s"]
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	# The goblin's AC 15. A 16 to hit (11 + 5): [cover, hit, why]
	var cases: Array = [
		["none", true, "16 against AC 15"],
		["half", false, "half cover: AC 17"],
		["three_quarters", false, "three-quarters cover: AC 20"],
	]
	for c: Variant in cases:
		var row: Array = c
		var plan := Kit.runner(s, [11, 4]).plan_attack(String(f["me"]), Kit.id_of(s, "Goblin"), sword, {"cover": String(row[0])})
		assert_ok(plan)
		assert_eq(bool((plan.value as Dictionary)["hit"]), bool(row[1]), String(row[2]))
	assert_err(Kit.runner(s, [20]).plan_attack(String(f["me"]), Kit.id_of(s, "Goblin"), sword, {"cover": "total"}), &"total_cover")
