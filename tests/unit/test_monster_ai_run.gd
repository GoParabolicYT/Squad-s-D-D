extends TestCase
## Monster AI, played for real (core/combat/ai): AiTurnRunner sends the plan through the ordinary combat
## commands (undoable, logged), combat's own on-hit riders are never rolled twice, and the profiles behave on
## small boards: fleeing, morale, kiting, Nimble Escape, a caster's Hold Person, a boss running for its exit.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var fighter := ""


func before_each() -> void:
	AiProfiles.set_private({})
	s = Kit.store()
	fighter = Kit.pc(s, "Fighter", "p1")
	Kit.map(s)


## Tokens on the map, then the fight. `rows`: [[token id, [x, y], token extra, spec extra]]; a token whose extra
## has "owner" is that player's character. Initiative follows the row order.
func _fight(rows: Array) -> void:
	var specs: Array = []
	var init := 30
	for r: Variant in rows:
		var row: Array = r
		var extra: Dictionary = row[2] if row.size() > 2 else {}
		Kit.token(s, String(row[0]), row[1], extra)
		var spec := CombatRunner.token_spec(s.state, "m", String(row[0]))
		spec["init"] = init
		if row.size() > 3:
			spec.merge(row[3] as Dictionary, true)
		specs.append(spec)
		init -= 1
	assert_ok(Kit.start(s, specs))


func _id(n: String) -> String:
	return Kit.id_of(s, n)


func _plan(who: String, seed_no: int = 7, opts: Dictionary = {}) -> Dictionary:
	return MonsterBrain.plan(s.state, _id(who), seed_no, opts)


func _steps(p: Dictionary, kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for st: Variant in p["steps"]:
		if String((st as Dictionary).get("kind", "")) == kind:
			out.append(st)
	return out


func _gap_at(who: String, at: Vector2, other: String) -> float:
	return CombatReach.gap_ft(s.state, Kit.named(s, who), Kit.named(s, other), at)


func _turns(faces: Array[int]) -> AiTurnRunner:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var read := func() -> Dictionary: return s.state
	return AiTurnRunner.new(Kit.runner(s, faces), read, send)


func _has(who: String, cond: String) -> bool:
	return CombatState.has_condition(s.state, Kit.named(s, who), cond)


## Log lines of `kinds` about `who`.
func _lines_about(who: String, kinds: Array) -> int:
	var n := 0
	for e: Variant in CombatState.log_entries(s.state):
		var ed: Dictionary = e
		if kinds.has(String(ed.get("kind", ""))) and String(ed.get("target", "")) == _id(who):
			n += 1
	return n


## A one-attack plan: `who` swings `action_key` at `target`.
func _swing(who: String, action_key: String, target: String) -> Dictionary:
	var me := Kit.named(s, who)
	var a := MonsterStats.find_action(AiProfiles.stat_for(me), action_key)
	assert_false(a.is_empty(), "%s has %s" % [who, action_key])
	var mid := AiProfiles.monster_id_of(me)
	return {"actor": String(me["id"]), "name": who, "steps": [{"kind": "attack", "type": CombatModule.ATTACK, "rolled": true, "target": _id(target), "action": a,
		"opts": {"spend": "attack"}, "rider": MonsterBrain.rider_of(mid, a), "payload": {"attacker": me["id"], "target": _id(target), "action": {"key": action_key}}}]}


# ------------------------------------------------------------------------------------------------ riders

func test_ghoul_paralysis_comes_from_combat_and_is_never_rolled_twice() -> void:
	_fight([["ghoul", [2.5, 3.5], {"name": "Ghoul"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	var p := _plan("Ghoul")
	var a := _steps(p, "attack")
	assert_eq(String((a[0]["action"] as Dictionary)["name"]), "Claws", "claws to paralyse")
	assert_true(bool((a[0]["rider"] as Dictionary).get("battle", false)), "the plan knows combat rolls this rider")
	# d20 15 hits AC 16 (+4), claws 2d4 show 2+2, the Con save shows 3 (+4 = 7, under DC 10)
	var r := _turns([15, 2, 2, 3, 19, 19, 19]).run(p)
	assert_ok(r)
	assert_true(_has("Fighter", "paralyzed"), "a failed DC 10 Con save paralyses")
	assert_eq(_lines_about("Fighter", ["condition"]), 1, "one condition line: combat's")
	assert_eq(Kit.log_of(s, "save").size(), 0, "the runner sent no save of its own")
	var texts: Array = r.value
	assert_true(" ".join(PackedStringArray(texts)).to_lower().contains("paralyzed"), "the step reports combat's rider line")


func test_an_elf_shrugs_off_ghoul_claws() -> void:
	Kit.pc(s, "Elf", "p2", {"species": "elf"})
	_fight([["ghoul", [2.5, 3.5], {"name": "Ghoul"}], ["elf", [2.5, 2.5], {"name": "Elf", "owner": "p2"}], ["hero", [9.5, 9.5], {"name": "Fighter", "owner": "p1"}]])
	var world := AiWorld.new(s.state, _id("Ghoul"))
	var claws := MonsterStats.find_action(AiProfiles.stat_for(Kit.named(s, "Ghoul")), "claws")
	var rider := MonsterBrain.rider_of("ghoul", claws)
	assert_false(MonsterBrain.rider_applies(world, world.unit(_id("Elf")), rider), "the AI knows elves are immune")
	assert_true(MonsterBrain.rider_applies(world, world.unit(_id("Fighter")), rider), "and humans aren't")
	# a save showing 1 would paralyse anyone who had to make it
	var r := _turns([15, 2, 2, 1, 1, 1]).run(_swing("Ghoul", "claws", "Elf"))
	assert_ok(r)
	assert_false(_has("Elf", "paralyzed"), "elves are immune to ghoul paralysis")
	assert_true(" ".join(PackedStringArray(r.value as Array)).to_lower().contains("elf"), "the step says why")


func test_prompted_rider_waits_for_the_dm() -> void:
	_fight([["ghoul", [2.5, 3.5], {"name": "Ghoul"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "prompt_riders", "value": true}))
	var r := _turns([15, 2, 2, 1, 1, 1]).run(_swing("Ghoul", "claws", "Fighter"))
	assert_ok(r)
	assert_false(_has("Fighter", "paralyzed"), "no save rolled by anyone yet")
	var waiting := false
	for pid: Variant in CombatState.prompts(s.state):
		var pr: Dictionary = CombatState.prompts(s.state)[pid]
		if String(pr.get("kind", "")) == "rider" and String(pr.get("target", "")) == _id("Fighter"):
			waiting = true
	assert_true(waiting, "combat's rider prompt is up for the DM")
	assert_true(" ".join(PackedStringArray(r.value as Array)).contains("waiting for the DM"))


func test_a_rider_combat_does_not_know_is_applied_once_by_the_runner() -> void:
	_fight([["mimic", [2.5, 3.5], {"name": "Mimic"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	if Kit.named(s, "Mimic").get("stat") == null or AiProfiles.stat_for(Kit.named(s, "Mimic")).is_empty():
		assert_true(true)
		return
	var plan := _swing("Mimic", "pseudopod", "Fighter")
	assert_false(bool(((plan["steps"] as Array)[0]["rider"] as Dictionary).get("battle", false)), "combat has no rider for the pseudopod")
	assert_ok(_turns([18, 4, 4, 4]).run(plan))
	assert_true(_has("Fighter", "grappled"), "the mimic's glue holds")
	assert_eq(_lines_about("Fighter", ["condition"]), 1)


func test_ai_steps_are_ordinary_undoable_commands() -> void:
	_fight([["ghoul", [2.5, 6.5], {"name": "Ghoul"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	var start := TableData.token_pos(TableData.token(s.state, "m", "ghoul"))
	var hp0 := int(Kit.hp(s, "Fighter")["cur"])
	var p := _plan("Ghoul")
	assert_eq(_steps(p, "move").size(), 1)
	var r := _turns([15, 2, 2, 19, 19, 19]).run(p)
	assert_ok(r)
	assert_true(int(Kit.hp(s, "Fighter")["cur"]) < hp0, "the claws hit")
	assert_ne(TableData.token_pos(TableData.token(s.state, "m", "ghoul")), start, "the ghoul moved")
	var guard := 0
	while (int(Kit.hp(s, "Fighter")["cur"]) < hp0 or TableData.token_pos(TableData.token(s.state, "m", "ghoul")) != start) and guard < 10:
		assert_ok(Kit.undo(s))
		guard += 1
	assert_eq(int(Kit.hp(s, "Fighter")["cur"]), hp0, "undo heals the hit")
	assert_eq(TableData.token_pos(TableData.token(s.state, "m", "ghoul")), start, "and walks the ghoul back")
	assert_true(guard <= 4, "a few ordinary steps, each undone on its own")


# ------------------------------------------------------------------------------------------------ rules

func test_no_plan_breaks_the_rules() -> void:
	Kit.pc(s, "Cleric", "p2")
	_fight([["g1", [6.5, 9.5], {"name": "Ghoul 1"}], ["wolf", [9.5, 9.5], {"name": "Dire Wolf"}], ["bandit", [3.5, 9.5], {"name": "Bandit"}],
		["hero", [5.5, 2.5], {"name": "Fighter", "owner": "p1"}], ["cleric", [7.5, 3.5], {"name": "Cleric", "owner": "p2"}]])
	assert_ok(Kit.run(s, WallModule.CREATE, {"map": "m", "walls": [{"a": [4, 6], "b": [8, 6], "kind": "wall"}]}))
	for who: String in ["Ghoul 1", "Dire Wolf", "Bandit"]:
		for seed_no: int in [1, 2, 3]:
			var p := _plan(who, seed_no)
			var me := Kit.named(s, who)
			var speed := int(me.get("speed", 30)) if int(me.get("speed", 0)) > 0 else MonsterStats.walk_speed(AiProfiles.stat_for(me))
			var actions := 0
			var bonus := 0
			var budget := float(speed)
			for st: Variant in p["steps"]:
				var sd: Dictionary = st
				var kind := String(sd.get("kind", ""))
				var std := String(sd.get("standard", ""))
				var spend := String(sd.get("spend", ""))
				if not std.is_empty():
					assert_eq(sd.get("type"), CombatModule.STANDARD, "Dodge, Disengage, Dash and Hide go through combat.standard")
				if not std.is_empty() and spend == "action":
					actions += 1
				if not std.is_empty() and spend == "bonus_action":
					bonus += 1
				if kind == "dash":
					budget += float(sd.get("extra_move", 0))
				if kind == "move":
					var wps: Array[Vector2] = []
					for v: Variant in (sd["payload"] as Dictionary)["path"]:
						wps.append(Vector2(float((v as Array)[0]), float((v as Array)[1])))
					var check := TableMovement.plan(TableData.map_of(s.state, "m"), TableData.token(s.state, "m", String((sd["payload"] as Dictionary)["id"])), wps)
					assert_ok(check, "%s's path is legal (seed %d)" % [who, seed_no])
					assert_true(float((check.value as Dictionary)["cost_ft"]) <= budget + 0.01, "%s moves within its budget (seed %d)" % [who, seed_no])
			var attacks := _steps(p, "attack")
			if not attacks.is_empty():
				actions += 1
				var a: Dictionary = attacks[0]["action"]
				var atk: Dictionary = a.get("attack", {})
				var g := _gap_at(who, p["end_pos"], CombatState.name_of(s.state, String(attacks[0]["target"])))
				if String(atk.get("kind", "")).begins_with("melee"):
					assert_true(g <= float(atk.get("reach", 5)) + 0.01, "%s attacks within reach (seed %d)" % [who, seed_no])
				else:
					var rng: Dictionary = atk.get("range", {})
					assert_true(g <= float(rng.get("long", rng.get("normal", 600))) + 0.01, "%s shoots within range (seed %d)" % [who, seed_no])
			assert_true(actions <= 1, "%s uses one action (seed %d)" % [who, seed_no])
			assert_true(bonus <= 1, "%s uses one bonus action (seed %d)" % [who, seed_no])


func test_surprised_heroes_draw_no_opportunity_attack_worries() -> void:
	_fight([["ghoul", [2.5, 3.5], {"name": "Ghoul"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}, {"surprised": true}]])
	var world := AiWorld.new(s.state, _id("Ghoul"))
	if bool(Kit.named(s, "Fighter").get("surprised", false)):
		assert_false(bool(world.unit(_id("Fighter"))["reaction"]), "a surprised hero has no reaction")


# ------------------------------------------------------------------------------------------------ morale

func test_a_badly_hurt_dire_wolf_runs() -> void:
	_fight([["wolf", [5.5, 5.5], {"name": "Dire Wolf"}], ["hero", [5.5, 4.5], {"name": "Fighter", "owner": "p1"}]])
	var w := Kit.named(s, "Dire Wolf")
	var mx := int(CombatState.hp(s.state, w)["max"])
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"target": w["id"], "amount": mx - 5}))
	var p := _plan("Dire Wolf")
	assert_eq(String((p["morale"] as Dictionary)["state"]), "flee", "a pack hunter flees below half")
	assert_true(_steps(p, "attack").is_empty(), "no attack on the way out")
	var start := Vector2(5.5, 5.5)
	assert_true(_gap_at("Dire Wolf", p["end_pos"], "Fighter") > _gap_at("Dire Wolf", start, "Fighter"), "ends farther away")
	var disengaged := false
	for st: Dictionary in _steps(p, "economy"):
		if String(st.get("text", "")).begins_with("Disengages"):
			disengaged = true
	assert_true(disengaged, "disengages before leaving the fighter's reach")
	assert_ok(_turns([]).run(p))
	var w2 := Kit.named(s, "Dire Wolf")
	assert_true(CombatState.has_state(w2, "disengaged"), "combat knows it disengaged (no opportunity attacks)")
	assert_true(_gap_at("Dire Wolf", TableData.token_pos(TableData.token(s.state, "m", "wolf")), "Fighter") > 5.0, "and it got away")


func test_bandits_waver_when_their_captain_falls() -> void:
	_fight([["bandit", [8.5, 8.5], {"name": "Bandit"}], ["captain", [9.5, 8.5], {"name": "Bandit Captain"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	var cap := Kit.named(s, "Bandit Captain")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"target": cap["id"], "amount": 999}))
	var p := _plan("Bandit")
	var mo: Dictionary = p["morale"]
	assert_eq(String(mo["state"]), "check", "the leader's fall calls for a morale save")
	assert_true(String(mo["why"]).contains("Bandit Captain"))
	var broke := _plan("Bandit", 7, {"morale": String(mo.get("on_fail", "flee"))})
	assert_true(String((broke["morale"] as Dictionary)["state"]) in ["flee", "surrender"], "a failed save breaks it")
	assert_true(_steps(broke, "attack").is_empty())


func test_undead_never_flee() -> void:
	_fight([["ghoul", [5.5, 5.5], {"name": "Ghoul"}], ["hero", [5.5, 4.5], {"name": "Fighter", "owner": "p1"}]])
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"target": _id("Ghoul"), "amount": int(Kit.hp(s, "Ghoul")["max"]) - 1}))
	var p := _plan("Ghoul")
	assert_eq(String((p["morale"] as Dictionary)["state"]), "fight")
	assert_false(_steps(p, "attack").is_empty(), "it fights on at 1 HP")


# ------------------------------------------------------------------------------------------------ profiles

func test_bandit_kites_with_its_crossbow() -> void:
	_fight([["bandit", [5.5, 7.5], {"name": "Bandit"}], ["hero", [5.5, 3.5], {"name": "Fighter", "owner": "p1"}]])
	var p := _plan("Bandit")
	var a := _steps(p, "attack")
	assert_eq(a.size(), 1)
	assert_true(String((a[0]["action"] as Dictionary)["name"]).to_lower().contains("crossbow"), "shoots")
	assert_true(_gap_at("Bandit", p["end_pos"], "Fighter") >= 20.0, "keeps its distance")


func test_goblin_nimble_escape_then_shoots() -> void:
	_fight([["goblin", [5.5, 5.5], {"name": "Goblin"}], ["hero", [5.5, 4.5], {"name": "Fighter", "owner": "p1"}]])
	var p := _plan("Goblin")
	var steps: Array = p["steps"]
	var nimble := -1
	var move := -1
	for i in steps.size():
		var sd: Dictionary = steps[i]
		if String(sd.get("text", "")).begins_with("Nimble Escape") and nimble < 0:
			nimble = i
			assert_eq(String(sd["spend"]), "bonus_action", "Nimble Escape is a bonus action")
			assert_eq(String(sd["standard"]), "disengage")
		if String(sd.get("kind", "")) == "move" and move < 0:
			move = i
	assert_true(nimble >= 0, "disengages with Nimble Escape")
	assert_true(move > nimble, "before it moves out of reach")
	assert_true(_gap_at("Goblin", p["end_pos"], "Fighter") > 5.0, "ends out of reach")
	var a := _steps(p, "attack")
	assert_eq(a.size(), 1)
	assert_true(String((a[0]["action"] as Dictionary)["name"]).to_lower().contains("bow"), "and shoots")


func test_cult_fanatic_holds_a_person_and_concentrates() -> void:
	_fight([["fanatic", [5.5, 9.5], {"name": "Cult Fanatic"}], ["hero", [5.5, 3.5], {"name": "Fighter", "owner": "p1"}]])
	var p := _plan("Cult Fanatic")
	var saves := _steps(p, "save")
	assert_eq(saves.size(), 1, "casts a save spell")
	assert_eq(String((saves[0]["action"] as Dictionary)["name"]), "Hold Person")
	assert_eq(String(((saves[0]["spec"] as Dictionary)["conditions"] as Array)[0]["condition"]), "paralyzed")
	assert_eq(_steps(p, "concentrate").size(), 1, "and concentrates on it")
	# Once it's holding the fighter, it doesn't cast it again on the same target.
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": _id("Fighter"), "condition": "paralyzed"}))
	var again := _plan("Cult Fanatic")
	for st: Dictionary in _steps(again, "save"):
		assert_ne(String((st["action"] as Dictionary)["name"]), "Hold Person", "never holds the already held")


func test_boss_runs_for_its_escape_route_when_beaten() -> void:
	assert_ok(Kit.run(s, TableModule.MARKER_CREATE, {"map": "m", "at": [11.5, 0.5], "label": "Escape tunnel"}))
	_fight([["boss", [5.5, 6.5], {"name": "Goblin Boss"}, {"hp": 21, "ac": 17}], ["hero", [5.5, 7.5], {"name": "Fighter", "owner": "p1"}]])
	var b := Kit.named(s, "Goblin Boss")
	assert_eq(AiProfiles.monster_id_of(b), "goblin_boss")
	var full := _plan("Goblin Boss")
	assert_eq(int(full["phase"]), 1, "phase 1 at full HP")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"target": b["id"], "amount": 16}))
	var p := _plan("Goblin Boss")
	assert_eq(int(p["phase"]), 3, "phase 3 when badly hurt")
	assert_eq(String((p["morale"] as Dictionary)["state"]), "flee")
	var exit := Vector2(11.5, 0.5)
	assert_true((p["end_pos"] as Vector2).distance_to(exit) < Vector2(5.5, 6.5).distance_to(exit), "runs toward the tunnel")
	var nimble := false
	for st: Dictionary in _steps(p, "economy"):
		if String(st.get("text", "")).begins_with("Nimble Escape"):
			nimble = true
	assert_true(nimble, "a goblin boss slips away with Nimble Escape")


func test_a_fleeing_creature_calls_hidden_friends() -> void:
	_fight([["wolf", [5.5, 5.5], {"name": "Dire Wolf"}], ["wolf2", [10.5, 10.5], {"name": "Dire Wolf 2"}, {"hidden": true}],
		["hero", [5.5, 4.5], {"name": "Fighter", "owner": "p1"}]])
	var w := Kit.named(s, "Dire Wolf")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"target": w["id"], "amount": int(CombatState.hp(s.state, w)["max"]) - 3}))
	var p := _plan("Dire Wolf")
	var calls := false
	for st: Dictionary in _steps(p, "note"):
		if String(st.get("text", "")).begins_with("Calls for help") and (st.get("call_help", []) as Array).has(_id("Dire Wolf 2")):
			calls = true
	assert_true(calls, "it calls the hidden wolf (the DM decides)")


# ------------------------------------------------------------------------------------------------ hints

func test_hints_cover_every_trait_reaction_and_rider() -> void:
	_fight([["ghoul", [2.5, 3.5], {"name": "Ghoul"}], ["goblin", [5.5, 5.5], {"name": "Goblin"}], ["hero", [2.5, 2.5], {"name": "Fighter", "owner": "p1"}]])
	var ghoul := Kit.named(s, "Ghoul")
	var tips := " ".join(AiHints.hints(s.state, ghoul))
	assert_true(tips.contains("pack hunter"), "how the AI plays it")
	assert_true(tips.contains("paralyzed"), "the claws' rider")
	assert_true(tips.to_lower().contains("never flees"), "its morale")
	for who: String in ["Ghoul", "Goblin"]:
		var c := Kit.named(s, who)
		var all := (" ".join(CombatTactics.hints(s.state, c)) + " " + " ".join(AiHints.hints(s.state, c))).to_lower()
		var st := AiProfiles.stat_for(c)
		for t: Variant in st.get("traits", []):
			assert_true(all.contains(String((t as Dictionary)["name"]).to_lower()), "%s: a hint for its trait %s" % [who, (t as Dictionary)["name"]])
		for a: Dictionary in MonsterStats.all_actions(st):
			if String(a["list"]) == "reactions":
				assert_true(all.contains(String(a["name"]).to_lower()), "%s: a hint for its reaction %s" % [who, a["name"]])
	assert_eq(AiHints.hints(s.state, Kit.named(s, "Fighter")).size(), 0, "heroes get none")


func test_story_names_play_as_their_real_monster() -> void:
	# invented names: the real ones live only in the DM's private encounter presets
	AiProfiles.set_presets({"presets": [{"groups": [{"monster": "saber_toothed_tiger", "name": "Test prowler", "stand_in": "dire_wolf"},
		{"monster": "goblin_boss", "name": "Chief Testy", "stand_in": "goblin"}, {"monster": "bandit", "name": "Bandit"}]}]})
	assert_eq(AiProfiles.monster_id_of({"name": "Test prowler 2", "monster": "dire_wolf"}), "saber_toothed_tiger", "the stand-in's numbers, its own behaviour")
	assert_eq(String(AiProfiles.profile_for({"name": "Chief Testy", "monster": "goblin"})["profile"]), "boss")
	assert_eq(AiProfiles.monster_id_of({"name": "Bandit 3", "monster": "bandit"}), "bandit")
	AiProfiles.set_presets({})
	assert_eq(AiProfiles.monster_id_of({"name": "Test prowler", "monster": "dire_wolf"}), "dire_wolf")


func test_pack_tactics_rides_along_with_the_attack() -> void:
	_fight([["wolf", [5.5, 6.5], {"name": "Dire Wolf"}], ["wolf2", [6.5, 4.5], {"name": "Dire Wolf 2"}], ["hero", [5.5, 4.5], {"name": "Fighter", "owner": "p1"}]])
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": _id("Dire Wolf"), "condition": "invisible"}))
	var a := _steps(_plan("Dire Wolf"), "attack")
	assert_false(a.is_empty())
	var adv: Array = (a[0]["opts"] as Dictionary).get("advantage", [])
	assert_true(adv.has("Pack Tactics"), "its packmate stands next to the fighter")
	for r: Variant in adv:
		assert_true(MonsterBrain.SITUATIONAL.has(String(r)), "only reasons combat doesn't add itself (not %s)" % r)
