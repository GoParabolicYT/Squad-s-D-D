extends TestCase
## D6-SYS-06, troops: N of a monster as one row (spec "troop": N): their hit points pooled, one attack per member
## still standing with its action, members lost as the pool falls, and a morale prompt for the DM at half
## strength. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Fighter", "p1")
	assert_ok(Kit.start(s, [{"monster": "guard", "name": "Guards", "troop": 6, "init": 20}, {"character": pc, "init": 10}]))


func _guards() -> Dictionary:
	return Kit.named(s, "Guards")


func _hit(amount: int) -> void:
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Guards")], "amount": amount, "type": "slashing"}))


func test_a_troop_pools_its_hit_points() -> void:
	var each := MonsterStats.hp_average(MonsterStats.entry("guard"))
	assert_eq(int(Kit.hp(s, "Guards")["max"]), each * 6)
	assert_eq(CombatState.troop_strength(s.state, _guards()), 6)


func test_members_fall_as_the_pool_does_and_half_strength_asks_for_morale() -> void:
	var each := MonsterStats.hp_average(MonsterStats.entry("guard"))
	_hit(each * 2)
	assert_eq(CombatState.troop_strength(s.state, _guards()), 4)
	assert_has(String(Kit.log_of(s, "troop").back()["text"]), "Guards lose 2: 4 of 6 still fighting.")
	assert_eq(Kit.log_of(s, "morale").size(), 0)
	_hit(each)
	assert_eq(CombatState.troop_strength(s.state, _guards()), 3)
	assert_has(String(Kit.log_of(s, "morale").back()["dm"]), "Guards are at half strength (3 of 6)")
	assert_true(bool(Kit.log_of(s, "morale").back()["secret"]))
	_hit(1)
	assert_eq(Kit.log_of(s, "morale").size(), 1, "once")


func test_one_attack_per_member_still_standing() -> void:
	var each := MonsterStats.hp_average(MonsterStats.entry("guard"))
	_hit(each * 2)
	var spear := MonsterStats.find_action(MonsterStats.entry("guard"), "Spear")
	assert_ok(Kit.runner(s, [15, 3]).attack(Kit.id_of(s, "Guards"), String(CombatState.by_character(s.state, pc)["id"]), spear))
	assert_eq(int((_guards()["economy"] as Dictionary)["attacks_left"]), 3, "four standing: three attacks to go")


func test_the_setup_makes_one_troop() -> void:
	var s2 := Kit.store()
	Kit.pc(s2, "A")
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s2, type, payload)
	var link := CombatLink.new(s2, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	setup.pending.append({"monster": "guard", "count": 5, "grouped": true, "hidden": false, "asleep": false, "troop": true})
	var troops := setup.specs().filter(func(sp: Dictionary) -> bool: return int(sp.get("troop", 0)) > 1)
	assert_eq(troops.size(), 1)
	assert_eq([int((troops[0] as Dictionary)["troop"]), String((troops[0] as Dictionary)["name"])], [5, "Guard troop"])
	setup.queue_free()
