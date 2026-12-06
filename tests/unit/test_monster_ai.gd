extends TestCase
## Monster AI (core/combat/ai): each profile's choices on small fixed boards, paths that respect walls and
## creatures, rule-abiding plans, targets only from what the monster perceives, determinism and speed.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var fighter := ""


func before_each() -> void:
	AiProfiles.set_private({})
	s = Kit.store()
	fighter = Kit.pc(s, "Fighter", "p1")
	Kit.map(s)


## Puts tokens on the map and starts the fight with them. `rows`: [[token id, [x, y], extra]]; a token whose
## extra has "owner" is that player's character.
func _fight(rows: Array) -> void:
	var specs: Array = []
	var init := 30
	for r: Variant in rows:
		var row: Array = r
		var extra: Dictionary = row[2] if row.size() > 2 else {}
		Kit.token(s, String(row[0]), row[1], extra)
		var spec := CombatRunner.token_spec(s.state, "m", String(row[0]))
		spec["init"] = init
		if extra.has("spec"):
			spec.merge(extra["spec"], true)
		specs.append(spec)
		init -= 1
	assert_ok(Kit.start(s, specs))


func _id(token_name: String) -> String:
	return Kit.id_of(s, token_name)


func _plan(who: String, seed_no: int = 7, opts: Dictionary = {}) -> Dictionary:
	return MonsterBrain.plan(s.state, _id(who), seed_no, opts)


func _steps(p: Dictionary, kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for st: Variant in p["steps"]:
		if String((st as Dictionary).get("kind", "")) == kind:
			out.append(st)
	return out


func _end(p: Dictionary) -> Vector2:
	return p["end_pos"]


func _gap(p: Dictionary, target_name: String) -> float:
	var me := Kit.named(s, String(p["name"]))
	var t := Kit.named(s, target_name)
	return CombatReach.gap_ft(s.state, me, t, _end(p))


# ------------------------------------------------------------------------------------------------ data

func test_profiles_data_is_complete() -> void:
	var need: Array[String] = ["brute", "pack", "ranged_kiter", "skirmisher", "caster", "ambusher", "guard", "cowardly", "undead", "boss"]
	for id: String in need:
		var p := AiProfiles.base_profile(id)
		assert_eq(String(p["id"]), id, "profile %s exists" % id)
		assert_true(p.get("target") is Dictionary and not (p["target"] as Dictionary).is_empty(), "%s scores targets" % id)
		assert_true(p.has("move"), "%s has a move goal" % id)
		assert_true(p.get("morale") is Dictionary, "%s has morale rules" % id)
		assert_true(p.has("abilities"), "%s has ability preferences" % id)
	for mid: Variant in AiProfiles.section("monsters"):
		var e: Dictionary = AiProfiles.section("monsters")[mid]
		assert_true(AiProfiles.profile_ids().has(String(e.get("profile", ""))), "%s maps to a real profile" % mid)
	for key: Variant in AiProfiles.section("riders"):
		var r: Dictionary = AiProfiles.section("riders")[key]
		assert_true(Conditions.ALL.has(String(r["condition"])), "%s's condition is real" % key)
	for mid: Variant in AiProfiles.section("fallback_stats"):
		var st: Dictionary = AiProfiles.section("fallback_stats")[mid]
		assert_true(MonsterStats.hp_average(st) > 1 and MonsterStats.ac_value(st) > 5, "%s has AC and HP" % mid)
		var attacks := 0
		for a: Dictionary in MonsterStats.all_actions(st):
			if a.has("attack"):
				attacks += 1
		assert_true(attacks >= 1, "%s can attack" % mid)
	assert_eq(AiProfiles.base_profile("no_such_profile")["id"], "brute", "unknown profile -> brute")


func test_every_day_one_to_three_enemy_has_a_profile() -> void:
	for mid: String in ["ghoul", "ghast", "dire_wolf", "saber_toothed_tiger", "lion", "panther", "giant_boar", "boar", "bandit", "thug",
			"bandit_captain", "goblin", "goblin_boss", "cultist", "cult_fanatic", "orc", "ogre", "gladiator", "specter", "mimic", "commoner"]:
		var p := AiProfiles.profile_for({"monster": mid, "name": mid.capitalize()})
		assert_ne(String(p["profile"]), "", "%s has a profile" % mid)
	assert_eq(String(AiProfiles.profile_for({"monster": "ghoul"})["profile"]), "pack")
	assert_true(bool((AiProfiles.profile_for({"monster": "ghoul"})["morale"] as Dictionary)["never"]), "undead never flee")
	assert_eq(String(AiProfiles.profile_for({"monster": "goblin_boss"})["profile"]), "boss")
	# A token named like a missing SRD monster plays with the fallback stat block.
	var boar := {"name": "Giant Boar 2", "kind": "npc"}
	assert_eq(AiProfiles.monster_id_of(boar), "giant_boar")
	assert_eq(MonsterStats.ac_value(AiProfiles.stat_for(boar)), 12)
	# A private mapping can rename: a story name -> an SRD monster and a profile.
	AiProfiles.set_private({"by_name": {"thornback": {"monster": "giant_boar", "profile": "brute"}}})
	assert_eq(AiProfiles.monster_id_of({"name": "Thornback", "kind": "npc"}), "giant_boar")
	AiProfiles.set_private({})


# ------------------------------------------------------------------------------------------------ brute and paths

func test_brute_takes_the_nearest_and_walks_around_a_wall() -> void:
	_fight([["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}], ["orc", [2.5, 6.5], {"name": "Orc"}]])
	assert_ok(Kit.run(s, WallModule.CREATE, {"map": "m", "walls": [{"a": [1, 4], "b": [4, 4], "kind": "wall"}]}))
	var p := _plan("Orc")
	assert_eq(String(p["target_name"]), "Fighter")
	var moves := _steps(p, "move")
	assert_eq(moves.size(), 1, "one move")
	var path: Array = (moves[0]["payload"] as Dictionary)["path"]
	var wps: Array[Vector2] = []
	for v: Variant in path:
		wps.append(Vector2(float((v as Array)[0]), float((v as Array)[1])))
	var tok := TableData.token(s.state, "m", "orc")
	var check := TableMovement.plan(TableData.map_of(s.state, "m"), tok, wps)
	assert_ok(check, "the host accepts the path: no wall crossed")
	assert_true(float((check.value as Dictionary)["cost_ft"]) <= 30.0 + 0.01, "within its speed")
	assert_true(_gap(p, "Fighter") <= 5.01, "ends next to its target")
	var attacks := _steps(p, "attack")
	assert_true(attacks.size() >= 1, "and attacks")
	assert_eq(String(attacks[0]["target"]), _id("Fighter"))


func test_paths_never_end_on_or_pass_through_an_enemy() -> void:
	_fight([["hero", [5.5, 2.5], {"name": "Fighter", "owner": "p1"}], ["blocker", [5.5, 4.5], {"name": "Bandit"}], ["orc", [5.5, 7.5], {"name": "Orc"}]])
	var p := _plan("Orc")
	var path: Array = (_steps(p, "move")[0]["payload"] as Dictionary)["path"]
	for v: Variant in path:
		var at := Vector2(float((v as Array)[0]), float((v as Array)[1]))
		assert_ne(at, Vector2(5.5, 2.5), "never through the fighter's square")
	assert_ne(_end(p), Vector2(5.5, 4.5), "never ends on its ally")
	assert_true(_gap(p, "Fighter") <= 5.01)


# ------------------------------------------------------------------------------------------------ pack hunters and the ghoul

func test_pack_goes_for_the_paralysed() -> void:
	var elf := Kit.pc(s, "Elf", "p2", {"species": "elf"})
	_fight([["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}], ["hero2", [8.5, 2.5], {"name": "Elf", "owner": "p2"}], ["ghoul", [5.5, 6.5], {"name": "Ghoul"}]])
	assert_ne(elf, "")
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": _id("Elf"), "condition": "paralyzed"}))
	var p := _plan("Ghoul")
	assert_eq(String(p["target_name"]), "Elf", "gangs up on the paralysed")
	var a := _steps(p, "attack")
	assert_eq(a.size(), 1, "a ghoul has one attack a turn")
	assert_eq(String((a[0]["action"] as Dictionary)["name"]), "Bite", "the bite on a paralysed target (automatic critical)")


func test_ghoul_claws_the_living_and_knows_elves_are_immune() -> void:
	Kit.pc(s, "Elf", "p2", {"species": "elf"})
	_fight([["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}], ["hero2", [9.5, 9.5], {"name": "Elf", "owner": "p2"}], ["ghoul", [2.5, 4.5], {"name": "Ghoul"}]])
	var p := _plan("Ghoul")
	assert_eq(String(p["target_name"]), "Fighter")
	var a := _steps(p, "attack")
	assert_eq(String((a[0]["action"] as Dictionary)["name"]), "Claws", "claws first to paralyse")
	assert_eq(String((a[0]["rider"] as Dictionary)["condition"]), "paralyzed")
	var world := AiWorld.new(s.state, _id("Ghoul"))
	var rider := AiProfiles.rider("ghoul", "claws")
	assert_true(MonsterBrain.rider_applies(world, world.unit(_id("Fighter")), rider), "a human can be paralysed")
	assert_false(MonsterBrain.rider_applies(world, world.unit(_id("Elf")), rider), "elves are immune")
	assert_true(MonsterBrain.rider_applies(world, world.unit(_id("Elf")), AiProfiles.rider("ghast", "claws")), "a ghast's claws paralyse elves too")


func test_hidden_enemies_are_never_targeted() -> void:
	Kit.pc(s, "Rogue", "p2")
	_fight([["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}], ["rogue", [3.5, 6.5], {"name": "Rogue", "owner": "p2"}], ["ghoul", [3.5, 8.5], {"name": "Ghoul"}]])
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": _id("Rogue"), "condition": "invisible"}))
	assert_ok(Kit.run(s, TokenModule.MOVE, {"map": "m", "id": "rogue", "path": [[6.5, 6.5]]}))
	var p := _plan("Ghoul")
	assert_eq(String(p["target_name"]), "Fighter", "the invisible rogue isn't perceived")


func test_group_turn_never_ends_two_on_one_square() -> void:
	_fight([["hero", [5.5, 5.5], {"name": "Fighter", "owner": "p1"}], ["g1", [5.5, 9.5], {"name": "Ghoul 1"}], ["g2", [6.5, 9.5], {"name": "Ghoul 2"}],
		["g3", [4.5, 9.5], {"name": "Ghoul 3"}], ["g4", [5.5, 10.5], {"name": "Ghoul 4"}]])
	var ids: Array = [_id("Ghoul 1"), _id("Ghoul 2"), _id("Ghoul 3"), _id("Ghoul 4")]
	var plans := MonsterBrain.plan_group(s.state, ids, 11)
	assert_eq(plans.size(), 4)
	var ends: Array[Vector2] = []
	for p: Dictionary in plans:
		assert_false(ends.has(_end(p)), "%s ends on a square nobody else took" % p["name"])
		ends.append(_end(p))
		assert_eq(String(p["target_name"]), "Fighter")


# ------------------------------------------------------------------------------------------------ determinism and speed

func test_same_seed_same_plan() -> void:
	_fight([["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}], ["g1", [6.5, 8.5], {"name": "Ghoul 1"}], ["g2", [8.5, 8.5], {"name": "Ghoul 2"}]])
	var a := MonsterBrain.plan_turn(s.state, _id("Ghoul 1"), 42)
	var b := MonsterBrain.plan_turn(s.state, _id("Ghoul 1"), 42)
	assert_eq(a.size(), b.size())
	for i in a.size():
		assert_eq(a[i].to_dict(), b[i].to_dict(), "command %d is identical" % i)
	assert_true(a.size() >= 2, "a move and an attack")
	assert_eq(a[0].type, TokenModule.MOVE)
	assert_true(bool(a[a.size() - 1].payload.get("needs_roll", false)), "the attack is an intent the runner rolls")


func test_six_monsters_plan_in_under_50_ms() -> void:
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "big", "name": "Big", "cols": 30, "rows": 30, "ambient": "bright"}))
	var specs: Array = []
	var heroes: Array[String] = [fighter, Kit.pc(s, "Cleric", "p2"), Kit.pc(s, "Rogue", "p3"), Kit.pc(s, "Wizard", "p4")]
	var i := 0
	for h: String in heroes:
		var tid := "h%d" % i
		assert_ok(Kit.run(s, TokenModule.CREATE, {"map": "big", "token": {"id": tid, "name": "Hero %d" % i, "at": [10.5 + i * 2, 10.5], "owner": "p%d" % (i + 1)}}))
		specs.append(CombatRunner.character_spec(h, {"map": "big", "id": tid}).merged({"init": 20 - i}))
		i += 1
	assert_ok(Kit.run(s, WallModule.CREATE, {"map": "big", "walls": [{"a": [8, 14], "b": [16, 14], "kind": "wall"}]}))
	var ids: Array = []
	for g in 6:
		var tid := "gh%d" % g
		assert_ok(Kit.run(s, TokenModule.CREATE, {"map": "big", "token": {"id": tid, "name": "Ghoul %d" % (g + 1), "at": [8.5 + g * 2, 18.5]}}))
		specs.append({"token": {"map": "big", "id": tid}, "monster": "ghoul", "name": "Ghoul %d" % (g + 1), "init": 10, "group": "pack"})
	assert_ok(Kit.start(s, specs))
	for g in 6:
		ids.append(_id("Ghoul %d" % (g + 1)))
	MonsterBrain.plan_group(s.state, ids, 1)  # warm the caches (content, profiles)
	# the best of three runs: the PC may be busy with other work (parallel test runs, renders)
	var ms := INF
	var plans: Array[Dictionary] = []
	for k: int in 3:
		var t0 := Time.get_ticks_usec()
		plans = MonsterBrain.plan_group(s.state, ids, 2 + k)
		ms = minf(ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	assert_eq(plans.size(), 6)
	print("monster AI: six ghouls planned in %.1f ms (budget 50 ms)" % ms)
	assert_true(ms < 50.0, "six ghouls planned in %.1f ms (budget 50 ms)" % ms)
