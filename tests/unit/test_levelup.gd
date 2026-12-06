extends TestCase
## The level-up wizard's rules (LevelUp, Phase 5.8) and XP.

var s: CharacterSession
var id := ""


func before_each() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	id = Ids.make("chr_")
	s.send(CharacterModule.CREATE, {"new_id": id, "record": {"sheet": {"name": "Climber", "species": "human",
		"classes": [{"id": "fighter", "level": 3, "subclass": "champion"}],
		"abilities": {"str": 15, "dex": 13, "con": 14, "int": 10, "wis": 10, "cha": 10}}}})


func test_plan_shows_whats_new() -> void:
	var p := LevelUp.plan(s.record(id), "fighter")
	assert_true(bool(p["allowed"]))
	assert_eq(int(p["class_level"]), 4)
	assert_true(bool(p["asi"]), "level 4 brings an Ability Score Improvement")
	assert_eq(int((p["hp"] as Dictionary)["average"]), 6)


func test_level_up_with_asi_and_average_hp() -> void:
	var before := RulesAdapter.derive(s.record(id)["sheet"])
	var hp_before := int(CharacterData.read(s.record(id), "sheet/hp/current"))
	assert_err(s.send(CharacterModule.LEVEL_UP, {"id": id, "class": "fighter", "hp_mode": "average", "asi": {"str": 3}}), &"bad_asi")
	assert_ok(s.send(CharacterModule.LEVEL_UP, {"id": id, "class": "fighter", "hp_mode": "average", "asi": {"str": 1, "con": 1}}))
	var rec := s.record(id)
	assert_eq(CharacterData.total_level(rec["sheet"]), 4)
	var after := RulesAdapter.derive(rec["sheet"])
	# Con 15 → 16 (+2 → +3): 28 = 10 + 2 × 6 + 3 × 2 before, 40 = 10 + 3 × 6 + 4 × 3 after.
	var gained := (after["hp_max"] as Breakdown).total() - (before["hp_max"] as Breakdown).total()
	assert_eq(gained, 12)
	assert_eq(int(CharacterData.read(rec, "sheet/hp/current")), hp_before + gained)
	assert_eq(int(CharacterData.read(rec, "sheet/ability_increases/str")), 1)
	assert_ok(s.undo())
	assert_eq(CharacterData.total_level(s.record(id)["sheet"]), 3)


func test_rolled_hp_is_kept() -> void:
	assert_ok(s.send(CharacterModule.LEVEL_UP, {"id": id, "class": "fighter", "hp_mode": "roll", "hp_roll": 10, "asi": {"str": 2}}))
	var rows: Array = CharacterData.read(s.record(id), "sheet/classes", [])
	assert_eq((rows[0] as Dictionary)["hp_rolls"], [6, 6, 10], "earlier levels took the average")
	assert_err(s.send(CharacterModule.LEVEL_UP, {"id": id, "class": "fighter", "hp_mode": "roll", "hp_roll": 11}), &"bad_roll")


func test_subclass_is_asked_for_when_due() -> void:
	var other := Ids.make("chr_")
	s.send(CharacterModule.CREATE, {"new_id": other, "record": {"sheet": {"name": "Sneak", "classes": [{"id": "rogue", "level": 2}],
		"abilities": {"str": 10, "dex": 16, "con": 12, "int": 12, "wis": 10, "cha": 10}}}})
	var p := LevelUp.plan(s.record(other), "rogue")
	assert_false((p["subclass"] as Dictionary).is_empty(), "rogues pick an archetype at 3")
	assert_err(s.send(CharacterModule.LEVEL_UP, {"id": other, "class": "rogue", "hp_mode": "average"}), &"need_subclass")
	assert_ok(s.send(CharacterModule.LEVEL_UP, {"id": other, "class": "rogue", "hp_mode": "average", "subclass": "thief"}))


func test_multiclass_prerequisites() -> void:
	var p := LevelUp.plan(s.record(id), "wizard")
	assert_false(bool(p["allowed"]), "Int 10 can't multiclass into wizard")
	assert_has(String(p["why"]), "Intelligence 13")
	assert_true(bool(LevelUp.plan(s.record(id), "rogue")["allowed"]), "Dex 13 is enough for rogue")


func test_xp_awards_and_the_xp_gate() -> void:
	assert_ok(s.send(CharacterModule.CLAIM, {"id": id, "owner": "p1"}))
	assert_ok(s.send(CharacterModule.REVIEW, {"id": id, "approve": true}))
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LEVEL_UP, {"id": id, "class": "fighter", "hp_mode": "average", "asi": {"str": 2}}), &"not_enough_xp")
	var r := s.send(CharacterModule.XP_ADD, {"ids": [id], "amount": 2700})
	assert_ok(r)
	assert_has(String(((r.value as Array)[0] as GameEvent).payload["what"]), "level up")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LEVEL_UP, {"id": id, "class": "fighter", "hp_mode": "average", "asi": {"str": 2}}))
	assert_eq(CharacterData.level_for_xp(2700), 4)
	assert_eq(CharacterData.xp_for_level(5), 6500)
