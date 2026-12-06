extends TestCase
## Every enemy of days 1-3 (by its monster, never a story name): the AI plans its turn within 50 ms, plays it
## for real in Auto through the ordinary combat commands (its own stat block's actions, or the AI data's
## fallback block for a monster the packs don't have yet), does something sensible with it, and ends the
## turn exactly once: no turn ever stalls.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

## Days 1-3's enemies (the SRD ids the story's groups play as).
const DAY_ONE_TO_THREE: Array[String] = ["orc", "specter", "mimic", "ogre", "ghoul", "cultist", "cult_fanatic", "dire_wolf",
	"saber_toothed_tiger", "giant_boar", "bandit_captain", "bandit", "goblin", "goblin_boss", "commoner", "thug"]

var s: StateStore
var ended := 0


func before_each() -> void:
	AiProfiles.set_private({})


## A fresh table: the fighter at (5.5, 3.5), the monster two squares away (one empty square between).
func _table(mid: String) -> String:
	s = Kit.store()
	Kit.pc(s, "Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "hero", [5.5, 3.5], {"name": "Fighter", "owner": "p1"})
	var fb := AiProfiles.fallback_stat(mid)
	var in_pack := not MonsterStats.entry(mid).is_empty()
	var nm := String((MonsterStats.entry(mid) if in_pack else fb).get("name", mid.capitalize()))
	Kit.token(s, "mon", [5.5, 5.5], {"name": nm})
	var spec := {"token": {"map": "m", "id": "mon"}, "name": nm, "init": 20}
	if in_pack:
		spec["monster"] = mid
	else:
		spec["hp"] = MonsterStats.hp_average(fb)
		spec["ac"] = MonsterStats.ac_value(fb)
	var hero := CombatRunner.token_spec(s.state, "m", "hero")
	hero["init"] = 10
	assert_ok(Kit.start(s, [spec, hero]))
	return Kit.id_of(s, nm)


func test_every_day_one_to_three_enemy_plays_a_whole_turn() -> void:
	for mid: String in DAY_ONE_TO_THREE:
		var id := _table(mid)
		assert_ne(id, "", "%s is in the fight" % mid)
		var me := Kit.named(s, CombatState.name_of(s.state, id))
		assert_eq(AiProfiles.monster_id_of(me), mid, "%s plays as itself" % mid)
		assert_false(AiProfiles.stat_for(me).is_empty(), "%s has a stat block (its own or the fallback)" % mid)
		MonsterBrain.plan(s.state, id, 1)  # warm the caches (data, grid)
		var ms := INF
		var p: Dictionary = {}
		for _k: int in 3:  # the best of three: the PC may be busy
			var t0 := Time.get_ticks_usec()
			p = MonsterBrain.plan(s.state, id, 2)
			ms = minf(ms, float(Time.get_ticks_usec() - t0) / 1000.0)
		assert_true(ms < 50.0, "%s planned in %.1f ms (budget 50 ms)" % [mid, ms])
		assert_false((p["steps"] as Array).is_empty(), "%s does something: %s" % [mid, p.get("summary", "")])
		# Played for real, in Auto, through the director (the DM's screen).
		ended = 0
		var control := AiControl.new()
		assert_ok(control.set_mode("all", AiControl.AUTO))
		var faces: Array[int] = []
		for i in 60:
			faces.append(14 if i % 2 == 0 else 3)
		var runner := Kit.runner(s, faces)
		var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
		var read := func() -> Dictionary: return s.state
		var end := func() -> Result:
			ended += 1
			return runner.next_turn()
		var director := AiDirector.new(control, AiTurnRunner.new(runner, read, send), read, end)
		var before := CombatState.log_entries(s.state).size()
		assert_eq(director.sync(), AiDirector.RUNNING, "%s: Auto runs" % mid)
		var r := director.run_all()
		assert_ok(r, "%s's turn plays" % mid)
		var texts: Array = r.value if r.ok and r.value is Array else []
		assert_eq(ended, 1, "%s's turn ends exactly once" % mid)
		assert_eq(Kit.current_name(s), "Fighter", "%s: the next turn is the hero's" % mid)
		var acted := false
		var lines := CombatState.log_entries(s.state)
		for i in range(before, lines.size()):
			var kind := String((lines[i] as Dictionary).get("kind", ""))
			if kind in ["attack", "save", "state", "ready"]:
				acted = true
		assert_true(acted, "%s attacked, cast, or took an action: %s | plan: %s" % [mid, " / ".join(PackedStringArray(texts)), p.get("summary", "")])
