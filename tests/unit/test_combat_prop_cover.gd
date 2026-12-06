extends TestCase
## D2-SYS-54, cover from scenery: a low solid prop between attacker and target (a crate, a barricade) gives half
## cover; a tall one (blocks sight) counts as walls; a prop that names its "cover" gives that level. The attack's
## AC and its line say why. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()
	Kit.pc(s, "Test Fighter", "p1")
	Kit.map(s)
	Kit.token(s, "fig", [2.5, 5.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "gob", [8.5, 5.5], {"name": "Goblin"})
	assert_ok(Kit.start(s, [CombatRunner.token_spec(s.state, "m", "fig").merged({"init": 20}),
		CombatRunner.token_spec(s.state, "m", "gob").merged({"init": 10})]))


func _prop(id: String, at: Array, extra: Dictionary) -> void:
	var p := {"id": id, "def": "crate", "label": "Crate", "at": at, "size": [1, 1]}
	p.merge(extra, true)
	assert_ok(Kit.run(s, PropModule.CREATE, {"map": "m", "prop": p}))


func _cover() -> Dictionary:
	return CombatCover.between(s.state, Kit.named(s, "Test Fighter"), Kit.named(s, "Goblin"))


func test_open_ground_no_cover() -> void:
	assert_eq(String(_cover()["level"]), "none")


func test_a_crate_in_the_way_gives_half_cover() -> void:
	_prop("crate", [5.5, 5.5], {"blocks_move": true})
	var c := _cover()
	assert_eq([String(c["level"]), int(c["bonus"])], ["half", 2])
	assert_has(String(c["why"]), "the crate is in the way")


func test_a_crate_off_to_the_side_gives_none() -> void:
	_prop("crate", [5.5, 9.5], {"blocks_move": true})
	assert_eq(String(_cover()["level"]), "none")


func test_a_tall_prop_blocks_like_a_wall() -> void:
	# A 3x3 pillar between them hides the goblin's whole space from every corner: total cover.
	_prop("pillar", [5.5, 5.5], {"def": "pillar", "label": "Pillar", "size": [3, 3], "blocks_move": true, "blocks_sight": true})
	assert_eq(String(_cover()["level"]), "total")


func test_the_attack_counts_the_crates_cover() -> void:
	_prop("crate", [5.5, 5.5], {"blocks_move": true})
	var bow := MonsterStats.find_action(MonsterStats.entry("goblin"), "Shortbow")
	var ac := CombatState.ac(s.state, Kit.named(s, "Test Fighter"))
	var hp := int(Kit.hp(s, "Test Fighter")["cur"])
	# A roll that just meets the fighter's AC (+4 to hit) misses once the crate adds 2.
	assert_ok(Kit.runner(s, [ac - 4, 3]).attack(Kit.id_of(s, "Goblin"), Kit.id_of(s, "Test Fighter"), bow))
	assert_has(JSON.stringify(Kit.log_of(s, "attack").back()), "half cover")
	assert_eq(int(Kit.hp(s, "Test Fighter")["cur"]), hp, "missed")
