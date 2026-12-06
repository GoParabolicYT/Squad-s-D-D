extends TestCase
## D7-SYS-23 summons (part): a monster added "Summoned by <hero>" in the battle setup or the Add panel joins on
## the heroes' side with that hero's player as its owner, so the player runs it on its turn (the turn is theirs,
## its attacks are theirs to send) and sees its numbers. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s, "Test Wizard", "p1")


func _setup() -> CombatSetupView:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	return setup


func test_the_setup_offers_each_heros_player() -> void:
	var setup := _setup()
	var pick := setup.find_child("SummonOwner", true, false) as OptionButton
	assert_not_null(pick)
	assert_eq(pick.item_count, 2, "the DM, and the one hero's player")
	assert_eq(pick.get_item_text(1), "Summoned by Test Wizard")
	assert_eq(String(pick.get_item_metadata(1)), "p1")
	setup.queue_free()


func test_a_summon_is_the_players_and_on_the_heroes_side() -> void:
	var setup := _setup()
	var pick := setup.find_child("SummonOwner", true, false) as OptionButton
	pick.select(1)
	setup.monster_list.select(_row_of(setup, "wolf"))
	setup._add_pending()
	var specs: Array = setup.specs()
	var wolves := specs.filter(func(sp: Dictionary) -> bool: return String(sp.get("monster", "")) == "wolf")
	assert_eq(wolves.size(), 1)
	assert_eq(String((wolves[0] as Dictionary).get("owner", "")), "p1")
	assert_true(bool((wolves[0] as Dictionary).get("ally", false)))
	setup.queue_free()
	for sp: Variant in specs:
		if String((sp as Dictionary).get("monster", "")) == "wolf":
			(sp as Dictionary)["init"] = 20
		else:
			(sp as Dictionary)["init"] = 5
	assert_ok(Kit.start(s, specs))
	var wolf := Kit.named(s, "Wolf")
	assert_eq(String(wolf.get("owner", "")), "p1")
	# The wolf's turn is the player's: their turn panel, their End my turn; they see its numbers.
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload, "p1", Kit.PLAYER)
	var plink := CombatLink.new(s, send, {"id": "p1", "role": "player"}, CombatDice.scripted([]))
	assert_eq(plink.my_turn_id(), String(wolf["id"]))
	var seen: Dictionary = CombatView.project(s.state, {"id": "p1", "role": "player"})["combatants"]
	assert_true((seen[String(wolf["id"])] as Dictionary).has("hp"), "its own HP, as for a hero")
	assert_ok(Kit.run(s, CombatModule.NEXT, {}, "p1", Kit.PLAYER), "the player ends their summon's turn")
	assert_err(Kit.run(s, CombatModule.NEXT, {}, "p2", Kit.PLAYER), &"not_your_turn")


func test_the_dm_default_changes_nothing() -> void:
	var setup := _setup()
	setup.monster_list.select(_row_of(setup, "wolf"))
	setup._add_pending()
	var wolves := setup.specs().filter(func(sp: Dictionary) -> bool: return String(sp.get("monster", "")) == "wolf")
	assert_false((wolves[0] as Dictionary).has("owner"))
	assert_false(bool((wolves[0] as Dictionary).get("ally", false)))
	setup.queue_free()


func _row_of(setup: CombatSetupView, monster_id: String) -> int:
	setup.search.text = monster_id
	setup._filter(monster_id)
	for i in setup.monster_list.item_count:
		if String(setup.monster_list.get_item_metadata(i)) == monster_id:
			return i
	return -1
