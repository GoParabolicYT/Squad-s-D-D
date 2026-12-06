extends TestCase
## D2-ENC-10 / D4-SYS-17, a non-lethal fight (a brawl, a bout): whoever drops to 0 HP is knocked out, not killed;
## a hero is stable at once, and no blow lands past 0 HP (no death saves, no massive damage). Off by default; the
## battle setup or the Table rules menu turns it on. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func _start(nonlethal: bool) -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	var p := {"combatants": [{"character": pc, "init": 20}, {"monster": "thug", "name": "Thug", "init": 10}]}
	if nonlethal:
		p["settings"] = {"nonlethal": true}
	assert_ok(Kit.run(s, CombatModule.START, p))


func _me() -> Dictionary:
	return CombatState.by_character(s.state, pc)


func _hit(who: String, amount: int) -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, who)], "amount": amount, "type": "bludgeoning"}))


func test_a_monster_at_0_hp_is_knocked_out_not_killed() -> void:
	_start(true)
	_hit("Thug", 50)
	var t := Kit.named(s, "Thug")
	assert_false(bool(t.get("dead", false)))
	assert_true(CombatState.has_condition(s.state, t, "unconscious"))
	assert_has(JSON.stringify(CombatState.log_entries(s.state)), "Thug is knocked out")


func test_a_hero_at_0_hp_is_stable_and_a_huge_blow_doesnt_kill() -> void:
	_start(true)
	var mx := int(CombatState.hp(s.state, _me())["max"])
	_hit("Test Fighter", mx * 3)  # massive damage would kill outright in a real fight
	var rec := CharacterModule.record(s.state, pc)
	assert_false(bool(CharacterData.read(rec, "sheet/flags/dead", false)), "alive")
	assert_true(bool(CharacterData.read(rec, "sheet/flags/stable", false)), "stable")
	assert_eq(int(CombatState.hp(s.state, _me())["cur"]), 0)
	assert_false(CombatState.is_dying(s.state, _me()))
	_hit("Test Fighter", 5)
	assert_eq(int(CombatState.death_saves(s.state, _me())["failures"]), 0, "no death-save failures from more blows")


func test_off_by_default_a_monster_dies() -> void:
	_start(false)
	_hit("Thug", 50)
	assert_true(bool(Kit.named(s, "Thug").get("dead", false)))


func test_the_dm_can_turn_it_on_mid_fight() -> void:
	_start(false)
	assert_ok(Kit.run(s, CombatModule.SETTINGS, {"key": "nonlethal", "value": true}))
	_hit("Thug", 50)
	assert_false(bool(Kit.named(s, "Thug").get("dead", false)))
