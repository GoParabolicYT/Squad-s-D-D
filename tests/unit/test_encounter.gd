extends TestCase
## Encounter difficulty by the 2014 rules (Phase 8, the encounter builder): XP thresholds by level, the
## multiplier for the number of monsters (one step up for a party under three, one down for six or more),
## and the live difficulty in the setup view.

const Kit := preload("res://tests/unit/test_combat_kit.gd")


func test_golden_thresholds() -> void:
	assert_eq(EncounterMath.thresholds(1), {"easy": 25, "medium": 50, "hard": 75, "deadly": 100})
	assert_eq(EncounterMath.thresholds(5), {"easy": 250, "medium": 500, "hard": 750, "deadly": 1100})
	assert_eq(EncounterMath.thresholds(20), {"easy": 2800, "medium": 5700, "hard": 8500, "deadly": 12700})
	assert_eq(EncounterMath.thresholds(0), EncounterMath.thresholds(1), "clamped")
	assert_eq(EncounterMath.party_thresholds([3, 3, 3, 3]), {"easy": 300, "medium": 600, "hard": 900, "deadly": 1600})


func test_golden_multipliers() -> void:
	var cases := [[1, 4, 1.0], [2, 4, 1.5], [3, 4, 2.0], [6, 4, 2.0], [7, 4, 2.5], [10, 4, 2.5], [11, 4, 3.0], [15, 4, 4.0],
		[1, 2, 1.5], [15, 2, 5.0], [1, 6, 0.5], [2, 6, 1.0], [0, 4, 0.0]]
	for c: Array in cases:
		assert_eq(EncounterMath.multiplier(int(c[0]), int(c[1])), float(c[2]), "%d monsters, party of %d" % [int(c[0]), int(c[1])])


func test_golden_difficulty() -> void:
	# Four level 1 heroes against four goblins: 200 XP x 2 = 400, exactly Deadly.
	var d := EncounterMath.evaluate([1, 1, 1, 1], [50, 50, 50, 50])
	assert_eq(int(d["adjusted_xp"]), 400)
	assert_eq(String(d["difficulty"]), "deadly")
	assert_eq(String(d["explain"]), "4 monsters: 200 XP × 2 = 400 adjusted XP. Party of 4 (levels 1, 1, 1, 1): Easy 100, Medium 200, Hard 300, Deadly 400 → Deadly.")
	assert_eq(String(d["next"]), "")
	# Two level 3 heroes against an ogre: 450 x 1.5 (a small party) = 675: Hard.
	var o := EncounterMath.evaluate([3, 3], [450])
	assert_eq(int(o["adjusted_xp"]), 675)
	assert_eq(String(o["label"]), "Hard")
	assert_has(String(o["explain"]), "fewer than three")
	assert_eq(String(o["next"]), "125 more adjusted XP makes it Deadly.")
	# Six level 1 heroes against one goblin: 50 x 0.5 = 25: Trivial.
	assert_eq(String(EncounterMath.evaluate([1, 1, 1, 1, 1, 1], [50])["difficulty"]), "trivial")


func test_party_levels_from_the_sheets() -> void:
	var s := Kit.store()
	var a := Kit.pc(s, "A")
	var b := Kit.pc(s, "B", "p2", {"classes": [{"id": "fighter", "level": 5}]})
	assert_eq(EncounterMath.party_levels(s.state, [a, b, "chr_missing"]), [3, 5])


func test_the_setup_view_shows_the_difficulty_live() -> void:
	var s := Kit.store()
	Kit.pc(s, "A")
	Kit.pc(s, "B", "p2")
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]))
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	assert_eq(setup.difficulty_label.text, "", "nothing to judge yet")
	for i in setup.monster_list.item_count:
		if String(setup.monster_list.get_item_metadata(i)) == "goblin":
			setup.monster_list.select(i)
	setup.count_field.set_value(3)
	setup._add_pending()
	# Two level 3 heroes, three goblins: 150 XP x 2.5 (3-6 monsters, one step up for a party of two) = 375.
	assert_eq(setup.difficulty_label.text, "Difficulty: Medium")
	assert_has(setup.difficulty_note.text, "150 XP × 2.5 = 375 adjusted XP")
	setup.queue_free()
