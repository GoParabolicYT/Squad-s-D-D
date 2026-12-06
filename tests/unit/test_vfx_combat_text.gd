extends TestCase
## Floating combat text (game/vfx/vfx_combat_text.gd) and how VfxPlayer feeds it from the battle's combat_fx.

var vfx: VfxPlayer
var cam: Camera3D
var table: FakeTable


class FakeTable:
	extends Node3D
	var tokens: Dictionary = {}
	var st: Dictionary = {}

	func state() -> Dictionary:
		return st


func before_each() -> void:
	vfx = VfxPlayer.new()
	vfx.auto_warm_up = false
	vfx.auto_connect = false
	vfx.tier_override = "high"
	vfx.sounds_enabled = false
	vfx.comfort_overrides = {"reduce_motion": false, "reduce_flashes": false}
	vfx.ground_ray_mask = 0
	tree.root.add_child(vfx)
	cam = Camera3D.new()
	cam.set_meta("gfx_ignore", true)
	tree.root.add_child(cam)
	cam.position = Vector3(0, 12, 12)
	cam.look_at(Vector3.ZERO)
	vfx.camera = cam
	vfx.numbers.comfort_overrides = {"reduce_motion": false}
	table = FakeTable.new()
	tree.root.add_child(table)
	for id: String in ["orc", "goblin_a", "goblin_b", "fighter"]:
		var n := Node3D.new()
		n.name = id
		table.add_child(n)
		table.tokens[id] = n
	(table.tokens["orc"] as Node3D).position = Vector3(0, 0, 0)
	(table.tokens["goblin_a"] as Node3D).position = Vector3(1.5, 0, 0)
	(table.tokens["goblin_b"] as Node3D).position = Vector3(-1.5, 0, 0)
	(table.tokens["fighter"] as Node3D).position = Vector3(0, 0, 3)
	table.st = {"combat": {"combatants": {"orc": {"id": "orc", "name": "Orc"}, "goblin_a": {"id": "goblin_a", "name": "Goblin"},
		"goblin_b": {"id": "goblin_b", "name": "Goblin"}, "fighter": {"id": "fighter", "name": "Fighter"}}, "log": []}}
	vfx.table_view = table


func after_each() -> void:
	for n: Node in [vfx, cam, table]:
		if is_instance_valid(n):
			n.free()


func _log(entry: Dictionary) -> void:
	((table.st["combat"] as Dictionary)["log"] as Array).append(entry)


func _flush() -> void:
	vfx._flush_combat_fx()


func _texts() -> Array[String]:
	var out: Array[String] = []
	for p: Dictionary in vfx.numbers.snapshot():
		out.append(String(p["text"]))
	return out


func test_damage_parts_are_read_from_a_log_line() -> void:
	var parts := VfxCombatText.parse_parts("Orc hits Fighter with Flame Tongue: 17 vs AC 16, 9 slashing and 3 fire (resisted).")
	assert_eq(parts.size(), 2)
	assert_eq(int(parts[0]["amount"]), 9)
	assert_eq(String(parts[0]["type"]), "slashing")
	assert_eq(String(parts[1]["tag"]), "RESISTED")
	assert_eq(VfxCombatText.parse_parts("Goblin takes 0 fire (immune).")[0]["tag"], "IMMUNE")
	assert_eq(VfxCombatText.parse_parts("Orc misses Fighter with Greataxe (12 vs AC 16).").size(), 0, "roll numbers aren't damage")


func test_a_save_line_is_split_per_target() -> void:
	var line := "Fireball: DC 15 Dexterity save. Goblin 8: failure, 28 fire; Goblin succeeds, 14 fire (resisted); Orc 3: failure, 28 fire. Orc falls unconscious"
	assert_true(VfxCombatText.save_segment(line, "Goblin", 0).contains("28 fire"))
	assert_true(VfxCombatText.save_segment(line, "Goblin", 1).contains("14 fire (resisted)"), "the second Goblin gets its own share")
	assert_true(VfxCombatText.save_segment(line, "Orc", 0).begins_with("Orc 3"))
	assert_eq(VfxCombatText.save_segment(line, "Fighter", 0), "")


func test_a_hit_shows_its_number_in_the_damage_type() -> void:
	_log({"kind": "attack", "text": "Orc hits Fighter with Greataxe: 17 vs AC 16, 9 slashing.", "actor": "orc", "fx": {"kind": "hit", "target": "fighter", "damage_type": "slashing", "amount": 9}})
	vfx.on_combat_fx(&"hit", "fighter", "slashing", 9)
	_flush()
	var snap := vfx.numbers.snapshot()
	assert_eq(snap.size(), 1)
	assert_eq(String(snap[0]["text"]), "9")
	assert_eq(String(snap[0]["glyph"]), "slashing", "the type's glyph goes with the number (colour-blind safe)")


func test_a_crit_is_bigger_and_tagged() -> void:
	vfx.on_combat_fx(&"crit", "orc", "piercing", 17)
	_flush()
	var snap := vfx.numbers.snapshot()
	assert_eq(String(snap[0]["style"]), "crit")
	assert_true((snap[0]["tags"] as Array).has("CRITICAL"))


func test_resistance_immunity_and_vulnerability_are_tagged() -> void:
	_log({"kind": "attack", "text": "Orc hits Goblin with Flame Tongue: 9 slashing and 3 fire (resisted).", "fx": {"kind": "hit", "target": "goblin_a", "damage_type": "fire", "amount": 12}})
	vfx.on_combat_fx(&"hit", "goblin_a", "fire", 12)
	_flush()
	var snap := vfx.numbers.snapshot()
	assert_eq(snap.size(), 2, "one number per damage type")
	assert_true((snap[1]["tags"] as Array).has("RESISTED"))
	vfx.numbers.clear()
	vfx.on_combat_fx(&"hit", "orc", "poison", 0)
	_log({"kind": "damage", "text": "Orc takes 0 poison (immune).", "fx": {"kind": "hit", "target": "orc", "damage_type": "poison", "amount": 0}})
	_flush()
	assert_eq(_texts(), ["IMMUNE"] as Array[String])
	vfx.numbers.clear()
	vfx.show_number("damage", "fighter", 14, "radiant", {"vulnerable": true, "absorbed": 4})
	var s2 := vfx.numbers.snapshot()
	assert_true((s2[0]["tags"] as Array).has("VULNERABLE"))
	assert_eq(String(s2[1]["glyph"]), "temp", "temp HP absorbed shows on its own line")


func test_miss_heal_condition_and_saves() -> void:
	vfx.on_combat_fx(&"miss", "orc", "", 0)
	vfx.on_combat_fx(&"heal", "fighter", "", 8)
	_flush()
	assert_true(_texts().has("MISS"))
	assert_true(_texts().has("+8"))
	vfx.numbers.clear()
	_log({"kind": "condition", "text": "Fighter is paralyzed (Hold Person).", "fx": {"kind": "condition", "target": "fighter", "condition": "paralyzed"}})
	vfx.on_combat_fx(&"condition", "fighter", "", 0)
	_flush()
	assert_eq(_texts(), ["Paralyzed"] as Array[String])
	vfx.numbers.clear()
	_log({"kind": "save", "text": "Fireball: DC 15 Dexterity save. Goblin 8: failure, 28 fire; Goblin succeeds, 14 fire (resisted).", "actor": "orc",
		"targets": ["goblin_a", "goblin_b"], "fx": {"kind": "save", "targets": ["goblin_a", "goblin_b"], "damage_type": "fire"}})
	vfx.on_combat_fx(&"save", "goblin_a", "fire", 0)
	vfx.on_combat_fx(&"save", "goblin_b", "fire", 0)
	_flush()
	var t := _texts()
	assert_true(t.has("28") and t.has("14"), "each target's share of the save: %s" % [t])
	vfx.numbers.clear()
	_log({"kind": "save", "text": "Hold Person: DC 14 Wisdom save. Goblin 5: failure, paralyzed; Goblin 17: success.",
		"fx": {"kind": "save", "targets": ["goblin_a", "goblin_b"], "damage_type": ""}})
	vfx.on_combat_fx(&"save", "goblin_a", "", 0)
	vfx.on_combat_fx(&"save", "goblin_b", "", 0)
	_flush()
	t = _texts()
	assert_true(t.has("Paralyzed") and t.has("SAVED"), "a failed save shows the condition, a success says so: %s" % [t])


func test_numbers_show_plain_when_effects_are_off() -> void:
	vfx.enabled = false
	vfx.on_combat_fx(&"hit", "orc", "fire", 7)
	_flush()
	assert_eq(_texts(), ["7"] as Array[String])
	assert_true(vfx.numbers.plain)
	assert_eq(vfx.active_effects(), 0, "no effect played")


func test_numbers_wait_for_the_effect_to_land_then_fade() -> void:
	_log({"kind": "attack", "text": "Orc hits Fighter with Fire Bolt: 7 fire.", "actor": "orc", "fx": {"kind": "hit", "target": "fighter", "attacker": "orc", "damage_type": "fire", "amount": 7}})
	vfx.on_combat_fx(&"hit", "fighter", "fire", 7)
	_flush()
	var snap := vfx.numbers.snapshot()
	assert_true(float(snap[0]["age"]) < 0.0, "held until the bolt arrives")
	for i in 60:
		vfx.numbers.advance(0.05)
	assert_eq(vfx.numbers.active(), 0, "short-lived")


func test_stacked_numbers_never_overlap() -> void:
	for i in 5:
		vfx.numbers.damage(table.tokens["orc"], 3 + i, "slashing")
	vfx.numbers.damage(table.tokens["goblin_a"], 12, "fire", {"crit": true})
	vfx.numbers.damage(table.tokens["goblin_b"], 4, "cold", {"resisted": true})
	vfx.numbers.miss(table.tokens["goblin_a"])
	for i in 12:
		vfx.numbers.advance(0.03)
	var rs := vfx.numbers.rects()
	assert_eq(rs.size(), 8)
	for i in rs.size():
		for j in range(i + 1, rs.size()):
			assert_false(rs[i].intersects(rs[j]), "popups %d and %d overlap: %s %s" % [i, j, rs[i], rs[j]])


func test_reduce_motion_holds_numbers_still() -> void:
	vfx.numbers.comfort_overrides = {"reduce_motion": true}
	vfx.numbers.damage(table.tokens["orc"], 9, "acid")
	vfx.numbers.advance(0.2)
	var a: Rect2 = vfx.numbers.rects()[0]
	vfx.numbers.advance(0.6)
	var b: Rect2 = vfx.numbers.rects()[0]
	assert_true(absf(a.position.y - b.position.y) < 0.5, "no rise with reduced motion")
	vfx.numbers.comfort_overrides = {"reduce_motion": false}
	vfx.numbers.clear()
	vfx.numbers.damage(table.tokens["orc"], 9, "acid")
	vfx.numbers.advance(0.2)
	a = vfx.numbers.rects()[0]
	vfx.numbers.advance(0.6)
	b = vfx.numbers.rects()[0]
	assert_true(b.position.y < a.position.y - 3.0, "otherwise it rises")


func test_every_damage_type_has_a_glyph_and_colour() -> void:
	for t: String in VfxCombatText.DAMAGE_TYPES:
		assert_true(VfxCombatText.COLOURS.has(t), t)
		vfx.numbers.damage(Vector3.ZERO, 5, t)
	vfx.numbers.advance(0.1)
	assert_eq(vfx.numbers.active(), VfxCombatText.DAMAGE_TYPES.size())


func test_roll_outcomes_show_over_the_roller() -> void:
	vfx.play_roll_outcome(&"nat20", "fighter", {"roll_type": "dm_asked", "label": "Perception", "total": 21})
	assert_eq(String(vfx.last_recipe["kind"]), "roll_nat20")
	var snap := vfx.numbers.snapshot()
	assert_eq(String(snap[0]["text"]), "NATURAL 20")
	assert_eq(String(snap[0]["style"]), "crit", "a natural 20 gets the big punch")
	assert_true((snap[0]["tags"] as Array).has("PERCEPTION 21"))
	for o: StringName in [&"nat1", &"success", &"fail"]:
		vfx.play_roll_outcome(o, "orc", {"roll_type": "combat"})
		assert_eq(String(vfx.last_recipe["kind"]), "roll_" + String(o))
		assert_eq(String(vfx.last_recipe["warning"]), "", String(o))
	vfx.numbers.clear()
	vfx.stop_all()
	var before := vfx.active_effects()
	vfx.play_roll_outcome(&"neutral", "orc", {"label": "Stealth", "total": 14})
	assert_eq(_texts(), ["STEALTH 14"] as Array[String], "a hidden DC shows only the total")
	assert_eq(vfx.active_effects(), before, "and no success or fail look")
	_run_all()
	assert_eq(vfx.pool.in_use(), 0)


func test_roll_outcome_from_the_dice_tray() -> void:
	vfx.play_roll_outcome_from({"crit": true, "kind": "attack", "result": "success", "total": 25, "label": "Longsword", "roller": "fighter"})
	assert_eq(String(vfx.last_recipe["kind"]), "roll_nat20")
	vfx.play_roll_outcome_from({"crit": true, "kind": "damage", "result": "", "total": 18, "roller": "fighter"})
	assert_eq(String(vfx.last_recipe["kind"]), "roll_nat20", "critical damage is no natural 20: nothing new played")
	vfx.play_roll_outcome_from({"fumble": true, "kind": "save", "result": "failure", "roller": "orc"})
	assert_eq(String(vfx.last_recipe["kind"]), "roll_nat1")
	vfx.play_roll_outcome_from({"kind": "skill", "result": "failure", "roller": "orc", "requested": true})
	assert_eq(String(vfx.last_recipe["kind"]), "roll_fail")
	vfx.enabled = false
	vfx.numbers.clear()
	vfx.play_roll_outcome_from({"kind": "check", "result": "success", "roller": "orc", "label": "Athletics", "total": 16})
	assert_eq(_texts(), ["SUCCESS"] as Array[String], "words still show with effects off")


func _run_all() -> void:
	for i in 200:
		vfx.advance(0.05)
		vfx.numbers.advance(0.05)
