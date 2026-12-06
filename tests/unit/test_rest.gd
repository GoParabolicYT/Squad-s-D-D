extends TestCase
## Rests (Phase 5.9): hit dice, spell and pact slots, limited uses, exhaustion, group rests.

var s: CharacterSession


func before_each() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)


func _make(sheet: Dictionary) -> String:
	var id := Ids.make("chr_")
	assert_ok(s.send(CharacterModule.CREATE, {"new_id": id, "record": {"sheet": sheet}, "owner": "p"}))
	return id


func _paladin() -> String:
	return _make({"name": "Pal", "species": "human", "classes": [{"id": "paladin", "level": 4}],
		"abilities": {"str": 16, "dex": 10, "con": 14, "int": 8, "wis": 10, "cha": 14}})


func test_short_rest_spends_hit_dice() -> void:
	var id := _paladin()
	s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 20})
	var hp := int(CharacterData.read(s.record(id), "sheet/hp/current"))
	assert_ok(s.send(CharacterModule.REST, {"id": id, "kind": "short_rest", "hit_dice": [{"die": 10, "roll": 7}, {"die": 10, "roll": 3}]}))
	# Con 15 (human +1): +2 per die
	assert_eq(int(CharacterData.read(s.record(id), "sheet/hp/current")), hp + 9 + 5)
	assert_eq(int(CharacterData.read(s.record(id), "sheet/hit_dice_spent/10")), 2)
	assert_err(s.send(CharacterModule.REST, {"id": id, "kind": "short_rest", "hit_dice": [{"die": 6, "roll": 3}]}), &"no_die")


func test_long_rest_restores_everything() -> void:
	var id := _paladin()
	s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 15})
	s.send(CharacterModule.SLOT_USE, {"id": id, "level": 1})
	s.send(CharacterModule.RESOURCE_USE, {"id": id, "key": "lay_on_hands", "n": 10})
	s.send(CharacterModule.HIT_DIE, {"id": id, "die": 10, "roll": 4})
	s.send(CharacterModule.HIT_DIE, {"id": id, "die": 10, "roll": 4})
	s.send(CharacterModule.HIT_DIE, {"id": id, "die": 10, "roll": 4})
	s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "exhaustion", "level": 2})
	s.send(CharacterModule.HP_TEMP, {"id": id, "amount": 4})
	assert_ok(s.send(CharacterModule.REST, {"id": id, "kind": "long_rest"}))
	var rec := s.record(id)
	var mx := (RulesAdapter.derive(rec["sheet"])["hp_max"] as Breakdown).total()
	assert_eq(int(CharacterData.read(rec, "sheet/hp/current")), mx)
	assert_eq(int(CharacterData.read(rec, "sheet/hp/temp")), 0)
	assert_eq(CharacterData.read(rec, "sheet/spellcasting/slots_used"), [0, 0, 0, 0, 0, 0, 0, 0, 0])
	assert_eq(int(CharacterData.read(rec, "sheet/resources/lay_on_hands/used")), 0)
	assert_eq(int(CharacterData.read(rec, "sheet/hit_dice_spent/10", 0)), 1, "half of 4 hit dice (2) come back")
	assert_eq(int(((CharacterData.read(rec, "sheet/conditions", []) as Array)[0] as Dictionary)["level"]), 1, "exhaustion drops by one")
	assert_ok(s.undo())
	assert_eq(int(CharacterData.read(s.record(id), "sheet/resources/lay_on_hands/used")), 10, "a rest can be undone")


func test_pact_slots_come_back_on_a_short_rest() -> void:
	var id := _make({"name": "Lock", "classes": [{"id": "warlock", "level": 2}], "abilities": {"str": 8, "dex": 14, "con": 14, "int": 10, "wis": 10, "cha": 16}})
	assert_ok(s.send(CharacterModule.SLOT_USE, {"id": id, "level": 1, "pact": true}))
	assert_ok(s.send(CharacterModule.SLOT_USE, {"id": id, "level": 1, "pact": true}))
	assert_err(s.send(CharacterModule.SLOT_USE, {"id": id, "level": 1, "pact": true}), &"no_slots")
	assert_ok(s.send(CharacterModule.REST, {"id": id, "kind": "short_rest"}))
	assert_eq(int(CharacterData.read(s.record(id), "sheet/spellcasting/pact_slots_used")), 0)


func test_group_rest_is_the_dms() -> void:
	var a := _paladin()
	var b := _paladin()
	s.send(CharacterModule.HP_DAMAGE, {"id": a, "amount": 5})
	s.send(CharacterModule.HP_DAMAGE, {"id": b, "amount": 5})
	assert_err(s.send_as("p", CommandContext.PLAYER, CharacterModule.GROUP_REST, {"ids": [a, b], "kind": "long_rest"}), &"dm_only")
	var r := s.send(CharacterModule.GROUP_REST, {"ids": [a, b], "kind": "long_rest"})
	assert_ok(r)
	assert_eq((r.value as Array).size(), 2)
	assert_ok(s.undo())
	assert_true(int(CharacterData.read(s.record(a), "sheet/hp/current")) < (RulesAdapter.derive(s.record(a)["sheet"])["hp_max"] as Breakdown).total(), "one undo reverts the whole group rest")
