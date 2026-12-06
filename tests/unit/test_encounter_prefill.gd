extends TestCase
## D2-SYS-26: "Set up this fight" from the run sheet or a random table fills the battle setup when it opens:
## the fight's name and its monsters with their counts (hidden until the DM reveals them), taken once.
## SRD monsters only.

const Kit := preload("res://tests/unit/test_combat_kit.gd")


func test_the_setup_takes_the_waiting_fight() -> void:
	var s := Kit.store()
	Kit.pc(s, "A")
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	assert_eq(EncounterPrefill.offer({"name": "Wolves on the road", "monsters": [{"id": "wolf", "count": 3}, {"id": "boar", "count": 1}]}), 2)
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	assert_eq(setup.pending.size(), 2)
	assert_eq(String(setup.pending[0]["monster"]), "wolf")
	assert_eq(int(setup.pending[0]["count"]), 3)
	assert_true(bool(setup.pending[0]["hidden"]), "hidden until the DM reveals them")
	if setup.name_field != null:
		assert_eq(setup.name_field.text, "Wolves on the road")
	assert_false(EncounterPrefill.has_waiting(), "taken once")
	setup.queue_free()
	var again := CombatSetupView.new(link)
	tree.root.add_child(again)
	assert_true(again.pending.is_empty(), "the next setup starts empty")
	again.queue_free()
