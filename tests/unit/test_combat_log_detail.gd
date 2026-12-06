extends TestCase
## The battle log's presentation (owner: "clean and styled"): every attack, save and damage line carries the
## breakdown behind it ("To hit: 1d20 (15) + 3 Str + 2 proficiency = 20 vs AC 15: hit", "Defences: 6
## bludgeoning → 12 (vulnerable: doubled)"), the players' copy follows the firewall (no hidden monster rolls, no
## hidden AC, no hidden creatures), and the fx carries what the floating numbers and the damage chips need:
## crit, parts with their resisted / immune / vulnerable tags. The log view shows HIT / MISS / CRIT badges and
## glyph chips; the HP bars animate from what the viewer last saw.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""
var nodes: Array[Node] = []


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	nodes.clear()


func after_each() -> void:
	for n: Node in nodes:
		if is_instance_valid(n):
			n.free()


func _start(extra: Array) -> void:
	var specs: Array = [{"character": pc, "init": 20}]
	specs.append_array(extra)
	assert_ok(Kit.start(s, specs))


func _me() -> String:
	return String(CombatState.by_character(s.state, pc).get("id", ""))


func _player_log() -> Array:
	return CombatView.project(s.state, {"id": "p1", "role": "player"}).get("log", [])


func test_a_heros_attack_explains_itself() -> void:
	_start([{"monster": "goblin", "name": "Goblin", "init": 10, "hp": 30, "ac_hidden": false}])
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	assert_ok(Kit.runner(s, [15, 6]).attack(_me(), Kit.id_of(s, "Goblin"), sword))
	var e := Kit.last_log(s)
	var detail: Array = e.get("detail", [])
	assert_eq(String(detail[0]), "To hit: 1d20 (15) + 3 Str + 2 proficiency = 20 vs AC 15: hit", "the sheet's parts, the AC and the outcome")
	assert_has(String(detail[1]), "Damage: ")
	assert_has(String(detail[1]), "(6) + 3")
	assert_has(String(detail[1]), "= 9 slashing")
	var fx: Dictionary = e["fx"]
	assert_eq(String(fx["kind"]), "hit")
	assert_false(bool(fx["crit"]))
	assert_eq(fx["parts"], [{"type": "slashing", "amount": 9, "tag": ""}])
	# The players get the same breakdown (it's a hero's roll), never the DM's copy.
	var mine: Dictionary = _player_log().back()
	assert_eq(JSON.stringify(mine.get("detail")), JSON.stringify(e["detail"]))
	assert_false(mine.has("dm_detail"))
	assert_eq(JSON.stringify((mine["fx"] as Dictionary)["parts"]), JSON.stringify(fx["parts"]))


func test_a_critical_hit_and_a_vulnerability() -> void:
	_start([{"monster": "skeleton", "name": "Skeleton", "init": 10, "hp": 60}])
	var mace := {"name": "Mace", "key": "pc_mace", "attack": {"kind": "melee_weapon", "bonus": 5}, "damage": [{"formula": "1d6+3", "type": "bludgeoning"}]}
	assert_ok(Kit.runner(s, [20, 2, 4]).attack(_me(), Kit.id_of(s, "Skeleton"), mace))
	var e := Kit.last_log(s)
	var fx: Dictionary = e["fx"]
	assert_eq(String(fx["kind"]), "crit")
	assert_true(bool(fx["crit"]))
	assert_true(bool(fx.get("vulnerable", false)), "the floating number's VULNERABLE tag")
	assert_eq(fx["parts"], [{"type": "bludgeoning", "amount": 18, "tag": "vulnerable"}], "2d6 (2, 4) + 3 = 9, doubled")
	var text := "\n".join(PackedStringArray(e["detail"]))
	assert_has(text, "Critical hit (natural 20): the damage dice are doubled.")
	assert_has(text, "Defences: 9 bludgeoning → 18 (vulnerable: doubled)")


func test_hidden_monster_rolls_and_hidden_ac_stay_hidden() -> void:
	_start([{"monster": "goblin", "name": "Goblin", "init": 10, "ac_hidden": true}])
	assert_true(bool(CombatState.setting(s.state, "hide_monster_rolls")), "monster rolls are hidden by default")
	var scim := MonsterStats.find_action(MonsterStats.entry("goblin"), "Scimitar")
	assert_ok(Kit.runner(s, [14, 3]).attack(Kit.id_of(s, "Goblin"), _me(), scim))
	var e := Kit.last_log(s)
	assert_true((e.get("detail", []) as Array).is_empty(), "a hidden monster roll: no numbers for the players")
	assert_has(String((e["dm_detail"] as Array)[0]), "1d20 (14)")
	var mine: Dictionary = _player_log().back()
	assert_true((mine.get("detail", []) as Array).is_empty())
	# The hero's attack on a goblin whose AC the DM hides: the roll, no AC.
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	assert_ok(Kit.runner(s, [15, 6]).attack(_me(), Kit.id_of(s, "Goblin"), sword))
	var d0 := String((Kit.last_log(s)["detail"] as Array)[0])
	assert_false(d0.contains("AC"), d0)
	assert_has(String((Kit.last_log(s)["dm_detail"] as Array)[0]), "vs AC 15")


func test_a_save_explains_each_target_and_hides_the_hidden_one() -> void:
	_start([{"monster": "goblin", "name": "Goblin", "init": 10, "hp": 30}, {"monster": "goblin", "name": "Lurker", "init": 8, "hp": 30, "hidden": true}])
	var gob := Kit.id_of(s, "Goblin")
	var lurk := Kit.id_of(s, "Lurker")
	assert_ok(Kit.run(s, CombatModule.SAVE, {"targets": [gob, lurk], "saves": {gob: Kit.d20(12, 2, &"save"), lurk: Kit.d20(3, 2, &"save")},
		"ability": "dex", "dc": 13, "on_success": "half", "label": "Burning Hands", "damage": [Kit.damage("3d6", [4, 4, 4], "fire")]}))
	var e := Kit.last_log(s)
	var dm_text := "\n".join(PackedStringArray(e["dm_detail"]))
	assert_has(dm_text, "Lurker")
	assert_has(dm_text, "Goblin: 1d20 (12) + 2 bonus = 14 vs DC 13: success")
	var mine: Dictionary = _player_log().back()
	var pub := "\n".join(PackedStringArray(mine.get("detail", [])))
	assert_has(pub, "Goblin: 1d20 (12)")
	assert_false(pub.contains("Lurker"), "the hidden one isn't in the players' breakdown")
	var amounts: Dictionary = (mine["fx"] as Dictionary).get("amounts", {})
	assert_eq(amounts, {gob: 6}, "the floating numbers' amounts: only creatures the players can see")


func test_the_log_view_shows_badges_chips_and_breakdowns() -> void:
	_start([{"monster": "goblin", "name": "Goblin", "init": 10, "hp": 30}])
	var sword := CombatRunner.actions_for(s.state, Kit.named(s, "Test Fighter"))[0]
	assert_ok(Kit.runner(s, [15, 6]).attack(_me(), Kit.id_of(s, "Goblin"), sword))
	assert_ok(Kit.runner(s, [2]).attack(_me(), Kit.id_of(s, "Goblin"), sword))
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([10]), func() -> Result: return Kit.undo(s))
	var view := CombatLogView.new(link)
	nodes.append(view)
	view.refresh()
	var words: Array[String] = []
	var glyphs := 0
	var stack: Array[Node] = [view]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Label:
			words.append((n as Label).text)
		if n is DamageGlyph:
			glyphs += 1
			assert_eq((n as DamageGlyph).kind, "slashing")
		stack.append_array(n.get_children())
	assert_true(words.has("HIT"), "a HIT badge")
	assert_true(words.has("MISS"), "a MISS badge")
	assert_true(words.has("9 slashing"), "the damage chip's words")
	assert_eq(glyphs, 1, "one glyph: the hit's slashing")
	assert_true(words.any(func(w: String) -> bool: return w.begins_with("To hit: 1d20 (15)")), "the breakdown, under the ▸")


func test_hp_bars_animate_from_what_was_seen() -> void:
	var bar := HpBar.new()
	nodes.append(bar)
	bar.show_hp({"cur": 11, "max": 22, "temp": 0}, 1.0)
	assert_almost(bar.fill, 0.5, 0.001, "a hit: the fill drops at once")
	assert_almost(bar.trail, 1.0, 0.001, "and the loss trails behind it")
	bar.show_hp({"cur": 22, "max": 22, "temp": 5}, 0.5)
	assert_almost(bar.fill, 0.5, 0.001, "healing grows from where it was")
	assert_almost(bar.target(), 1.0, 0.001)
	assert_almost(bar.temp, 5.0 / 22.0, 0.001)
	bar.show_hp({"cur": 5, "max": 22}, -1.0)
	assert_almost(bar.fill, bar.trail, 0.001, "first sight: no animation")


func test_temp_hp_soaked_by_a_hit_is_on_the_fx() -> void:
	_start([{"monster": "goblin", "name": "Goblin", "init": 10}])
	assert_ok(Kit.run(s, CombatModule.TEMP_HP, {"targets": [_me()], "amount": 3}))
	var scim := MonsterStats.find_action(MonsterStats.entry("goblin"), "Scimitar")
	assert_ok(Kit.runner(s, [18, 4]).attack(Kit.id_of(s, "Goblin"), _me(), scim))
	var fx: Dictionary = Kit.last_log(s)["fx"]
	assert_eq(int(fx.get("absorbed", 0)), 3, "1d6 + 2 = 6: 3 soaked by temp HP, 3 lost")
	assert_eq(int((Kit.hp(s, "Test Fighter"))["cur"]), 25)
	var mine: Dictionary = _player_log().back()
	assert_eq(int((mine["fx"] as Dictionary).get("absorbed", 0)), 3)
