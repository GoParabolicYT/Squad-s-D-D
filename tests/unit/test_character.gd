extends TestCase
## The character model (Phase 5): CharacterModule's commands and events, undo, the audit trail, ownership,
## DM locks and approvals, the DM's "catch up" and "start over", HP, death saves, resources and conditions.

var s: CharacterSession


func before_each() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	s.clock = func() -> int: return 1000


static func fighter() -> Dictionary:
	return {"sheet": {
		"name": "Test Fighter", "species": "human", "background": "acolyte",
		"abilities": {"str": 16, "dex": 12, "con": 14, "int": 10, "wis": 12, "cha": 8},
		"classes": [{"id": "fighter", "level": 3}],
		"proficiencies": {"skills": ["athletics", "perception"]},
		"inventory": [{"uid": "itm_a", "item": "chain_mail", "equipped": true}, {"uid": "itm_b", "item": "longsword", "equipped": true}],
		"currency": {"gp": 10},
	}}


func _make(rec: Dictionary = fighter(), owner: String = "") -> String:
	var id := Ids.make("chr_")
	var r := s.send(CharacterModule.CREATE, {"record": rec, "new_id": id, "owner": owner})
	assert_ok(r, "create")
	return id


func _hp(id: String) -> int:
	return int(CharacterData.read(s.record(id), "sheet/hp/current", -1))


func test_create_fills_defaults_and_full_hp() -> void:
	var id := _make()
	var rec := s.record(id)
	assert_eq(String(rec["id"]), id)
	assert_eq(String((rec["sheet"] as Dictionary)["id"]), id, "sheet id follows the record")
	# Fighter 3, Con 14: 10 + 2 × 6 average + 3 × 2 Con = 28 (human +1 Con makes Con 15, still +2)
	assert_eq(_hp(id), 28)
	assert_eq(String(CharacterData.read(rec, "meta/status")), "draft")
	assert_true((CharacterData.read(rec, "meta/audit", []) as Array).size() == 1, "creation is in the audit trail")
	assert_true((CharacterData.read(rec, "sheet/resources", {}) as Dictionary).has("second_wind"), "class resources are set up")


func test_damage_temp_hp_and_undo() -> void:
	var id := _make()
	assert_ok(s.send(CharacterModule.HP_TEMP, {"id": id, "amount": 5}))
	assert_err(s.send(CharacterModule.HP_TEMP, {"id": id, "amount": 3}), &"no_change", "temp HP don't stack")
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 9, "type": "slashing"}))
	assert_eq(int(CharacterData.read(s.record(id), "sheet/hp/temp")), 0)
	assert_eq(_hp(id), 24, "5 absorbed, 4 taken")
	assert_ok(s.undo())
	assert_eq(_hp(id), 28)
	assert_eq(int(CharacterData.read(s.record(id), "sheet/hp/temp")), 5)
	assert_ok(s.redo())
	assert_eq(_hp(id), 24)
	var audit: Array = CharacterData.read(s.record(id), "meta/audit", [])
	assert_has(String((audit.back() as Dictionary)["what"]), "Redid")


func test_resistance_halves_damage() -> void:
	var rec := fighter()
	(rec["sheet"] as Dictionary)["species"] = "dwarf"
	(rec["sheet"] as Dictionary)["subspecies"] = "hill_dwarf"
	var id := _make(rec)
	var before := _hp(id)
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 9, "type": "poison"}))
	assert_eq(_hp(id), before - 4, "dwarves resist poison: 9 → 4")


func test_dropping_to_zero_and_death_saves() -> void:
	var id := _make()
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 30}))
	assert_eq(_hp(id), 0)
	var conds: Array = CharacterData.read(s.record(id), "sheet/conditions", [])
	assert_eq(String((conds[0] as Dictionary)["id"]), "unconscious")
	assert_ok(s.send(CharacterModule.DEATH_SAVE, {"id": id, "roll": 1}))
	assert_eq(int(CharacterData.read(s.record(id), "sheet/death_saves/failures")), 2, "a natural 1 is two failures")
	assert_ok(s.send(CharacterModule.DEATH_SAVE, {"id": id, "roll": 20}))
	assert_eq(_hp(id), 1, "a natural 20 brings you back with 1 HP")
	assert_eq((CharacterData.read(s.record(id), "sheet/conditions", []) as Array).size(), 0, "no longer unconscious")
	assert_eq(int(CharacterData.read(s.record(id), "sheet/death_saves/failures")), 0)


func test_massive_damage_kills() -> void:
	var id := _make()
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 60}))
	assert_true(bool(CharacterData.read(s.record(id), "sheet/flags/dead", false)))
	assert_err(s.send(CharacterModule.HP_HEAL, {"id": id, "amount": 5}), &"dead")


func test_heal_caps_at_max() -> void:
	var id := _make()
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 10}))
	assert_ok(s.send(CharacterModule.HP_HEAL, {"id": id, "amount": 50}))
	assert_eq(_hp(id), 28)
	assert_err(s.send(CharacterModule.HP_HEAL, {"id": id, "amount": 5}), &"no_change")


func test_resources_and_custom_counters() -> void:
	var id := _make()
	assert_ok(s.send(CharacterModule.RESOURCE_USE, {"id": id, "key": "second_wind"}))
	assert_err(s.send(CharacterModule.RESOURCE_USE, {"id": id, "key": "second_wind"}), &"no_uses")
	assert_ok(s.send(CharacterModule.COUNTER_ADD, {"id": id, "label": "Lucky coin", "max": 3, "recharge": "dawn"}))
	assert_ok(s.send(CharacterModule.RESOURCE_USE, {"id": id, "key": "counter:lucky_coin", "n": 2}))
	assert_eq(int(CharacterData.read(s.record(id), "meta/counters/lucky_coin/used")), 2)
	assert_ok(s.send(CharacterModule.REST, {"id": id, "kind": "short_rest"}))
	assert_eq(int(CharacterData.read(s.record(id), "sheet/resources/second_wind/used")), 0, "second wind comes back on a short rest")
	assert_eq(int(CharacterData.read(s.record(id), "meta/counters/lucky_coin/used")), 2, "a dawn counter waits")
	assert_ok(s.send(CharacterModule.REST, {"id": id, "kind": "long_rest"}))
	assert_eq(int(CharacterData.read(s.record(id), "meta/counters/lucky_coin/used")), 0)


func test_conditions_and_concentration() -> void:
	var id := _make()
	assert_ok(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "poisoned"}))
	assert_err(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "poisoned"}), &"no_change")
	assert_err(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "sleepy"}), &"unknown")
	assert_ok(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "exhaustion"}))
	assert_ok(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "exhaustion"}))
	var conds: Array = CharacterData.read(s.record(id), "sheet/conditions", [])
	assert_eq(int((conds.back() as Dictionary)["level"]), 2)
	assert_ok(s.send(CharacterModule.CONDITION_REMOVE, {"id": id, "condition": "poisoned"}))
	assert_ok(s.send(CharacterModule.CONCENTRATION, {"id": id, "spell": "bless"}))
	var r := s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 24})
	assert_ok(r)
	var e: GameEvent = (r.value as Array)[0]
	assert_has(String(e.payload["what"]), "Concentration save DC 12")


func test_players_change_only_their_own() -> void:
	var mine := _make(fighter(), "p1")
	var theirs := _make(fighter(), "p2")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": mine, "amount": 1}))
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": theirs, "amount": 1}), &"not_yours")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.DM_EDIT, {"id": mine, "changes": {"sheet/xp": 900}}), &"dm_only")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": mine, "changes": {"meta/status": "approved"}}), &"dm_only")


func test_claiming_a_starter() -> void:
	var id := _make(fighter(), "")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.HP_HEAL, {"id": id, "amount": 1}), &"unclaimed")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.CLAIM, {"id": id}))
	assert_err(s.send_as("p2", CommandContext.PLAYER, CharacterModule.CLAIM, {"id": id}), &"taken")
	assert_eq(String(CharacterData.read(s.record(id), "meta/owner")), "p1")


func test_field_locks() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send(CharacterModule.LOCK, {"id": id, "group": "currency", "locked": true}))
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.COINS, {"id": id, "delta": {"gp": 5}}), &"locked")
	assert_ok(s.send(CharacterModule.COINS, {"id": id, "delta": {"gp": 5}}), "the DM isn't held back by locks")
	assert_ok(s.send(CharacterModule.LOCK, {"id": "", "group": "abilities", "locked": true}))
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.ABILITY_SET, {"id": id, "ability": "str", "score": 18}), &"locked")


func test_approvals_queue_changes_for_the_dm() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send(CharacterModule.REVIEW, {"id": id, "approve": true}))
	assert_ok(s.send(CharacterModule.POLICY, {"changes": {"approval_groups": ["currency"]}}))
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.COINS, {"id": id, "delta": {"gp": 100}}))
	assert_eq(int(CharacterData.read(s.record(id), "sheet/currency/gp")), 10, "not applied yet")
	var pending: Array = CharacterData.read(s.record(id), "meta/pending", [])
	assert_eq(pending.size(), 1)
	assert_ok(s.send(CharacterModule.DECIDE, {"id": id, "request": String((pending[0] as Dictionary)["id"]), "approve": true}))
	assert_eq(int(CharacterData.read(s.record(id), "sheet/currency/gp")), 110)
	assert_eq((CharacterData.read(s.record(id), "meta/pending", []) as Array).size(), 0)


func test_dm_catch_up_is_one_undoable_step() -> void:
	var id := _make(fighter(), "p1")
	var r := s.send(CharacterModule.DM_EDIT, {"id": id, "reason": "levelled between sessions", "changes": {
		"sheet/classes": [{"id": "fighter", "level": 5}], "sheet/xp": 6500, "sheet/currency/gp": 250, "sheet/abilities/str": 18}})
	assert_ok(r)
	var rec := s.record(id)
	assert_eq(CharacterData.total_level(rec["sheet"]), 5)
	assert_eq(int(CharacterData.read(rec, "sheet/currency/gp")), 250)
	var audit: Array = CharacterData.read(rec, "meta/audit", [])
	assert_has(String((audit.back() as Dictionary)["what"]), "levelled between sessions")
	assert_ok(s.undo())
	assert_eq(CharacterData.total_level(s.record(id)["sheet"]), 3)
	assert_eq(int(CharacterData.read(s.record(id), "sheet/abilities/str")), 16)


func test_start_over_keeps_the_old_version() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send(CharacterModule.RESET, {"id": id, "record": {"sheet": {"name": "Test Fighter", "classes": [{"id": "rogue", "level": 1}]}}}))
	var rec := s.record(id)
	assert_eq(String(((rec["sheet"] as Dictionary)["classes"] as Array)[0]["id"]), "rogue")
	assert_eq(int(CharacterData.read(rec, "meta/version")), 2)
	assert_eq(String(CharacterData.read(rec, "meta/owner")), "p1", "the owner stays")
	var arch := CharacterModule.archive(s.store.state, id)
	assert_eq(arch.size(), 1)
	assert_ok(s.send(CharacterModule.RESTORE, {"id": id, "index": 0}))
	assert_eq(String(((s.record(id)["sheet"] as Dictionary)["classes"] as Array)[0]["id"]), "fighter")
	assert_eq(CharacterModule.archive(s.store.state, id).size(), 2, "the replaced version is kept too")


func test_delete_and_undo_brings_it_back() -> void:
	var id := _make()
	assert_ok(s.send(CharacterModule.DELETE, {"id": id}))
	assert_true(s.record(id).is_empty())
	assert_ok(s.undo())
	assert_eq(String(CharacterData.read(s.record(id), "sheet/name")), "Test Fighter")


func test_replay_gives_the_same_state() -> void:
	var id := _make()
	s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 7})
	s.send(CharacterModule.COINS, {"id": id, "delta": {"sp": -15}})
	s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "prone"})
	s.undo()
	var copy := StateStore.new(s.store.registry)
	var init := {"format": 1}
	CharacterModule.initial(init)
	assert_ok(copy.replay(s.store.history, init))
	assert_true(CharacterData.same(copy.state, s.store.state), "replaying the events rebuilds the same state")


func test_private_notes_stay_private() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": id, "changes": {"meta/notes/private": "my secret plan"}}))
	var for_p2 := CharacterModule.project_for(s.store.state, "p2", CommandContext.PLAYER)
	assert_eq(String(CharacterData.read(for_p2, "characters/%s/meta/notes/private" % id)), "")
	var for_dm := CharacterModule.project_for(s.store.state, "dm", CommandContext.DM)
	assert_eq(String(CharacterData.read(for_dm, "characters/%s/meta/notes/private" % id)), "", "not shared with the DM yet")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": id, "changes": {"meta/notes/share_with_dm": true}}))
	for_dm = CharacterModule.project_for(s.store.state, "dm", CommandContext.DM)
	assert_eq(String(CharacterData.read(for_dm, "characters/%s/meta/notes/private" % id)), "my secret plan")
	var for_me := CharacterModule.project_for(s.store.state, "p1", CommandContext.PLAYER)
	assert_eq(String(CharacterData.read(for_me, "characters/%s/meta/notes/private" % id)), "my secret plan")


func test_export_and_import_round_trip() -> void:
	var id := _make(fighter(), "p1")
	var text := CharacterIO.to_json(s.record(id))
	assert_false(text.contains("\"audit\""), "table-only data isn't exported")
	var r := s.send(CharacterModule.IMPORT, {"data": text})
	assert_ok(r)
	assert_eq(CharacterModule.characters(s.store.state).size(), 2)
	assert_err(CharacterIO.from_export("{not json"), &"not_json")
	assert_err(CharacterIO.from_export({"hello": 1}), &"not_character")
	assert_has(CharacterIO.to_html(s.record(id)), "Test Fighter")


# ------------------------------------------------------------------------------------------------ every editable field type, with undo

func _dm_edit(id: String, changes: Dictionary) -> void:
	assert_ok(s.send(CharacterModule.DM_EDIT, {"id": id, "changes": changes, "reason": "test"}))


func test_edit_a_number_and_undo() -> void:
	var id := _make(fighter(), "p1")
	_dm_edit(id, {"sheet/abilities/dex": 18})
	assert_eq(int(CharacterData.read(s.record(id), "sheet/abilities/dex")), 18)
	var entry: Dictionary = (CharacterData.read(s.record(id), "meta/audit", []) as Array).back()
	assert_eq(String(entry["actor"]), "dm", "who")
	assert_eq((entry["changes"] as Array)[0], {"p": "sheet/abilities/dex", "from": 12, "to": 18}, "before and after")
	assert_ok(s.undo())
	assert_eq(int(CharacterData.read(s.record(id), "sheet/abilities/dex")), 12)


func test_override_max_hp_ac_and_speed() -> void:
	var id := _make(fighter(), "p1")
	_dm_edit(id, {"sheet/overrides/hp_max": {"value": 40, "reason": "DM ruling"}, "sheet/overrides/ac": {"value": 20, "reason": "blessing"},
		"sheet/overrides/speed": {"value": 25, "reason": "limp"}, "sheet/hp/current": 33, "sheet/hp/temp": 4})
	var d := RulesAdapter.derive(s.record(id)["sheet"])
	assert_eq((d["hp_max"] as Breakdown).total(), 40)
	assert_eq((d["ac"] as Breakdown).total(), 20)
	assert_eq((d["speed"] as Breakdown).total(), 25)
	assert_eq(_hp(id), 33)
	assert_ok(s.undo())
	assert_eq((RulesAdapter.derive(s.record(id)["sheet"])["ac"] as Breakdown).total(), 16, "chain mail again")
	assert_eq(_hp(id), 28)


func test_edit_text_and_undo() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": id, "changes": {"sheet/details/ideals": "Freedom"}}))
	assert_eq(String(CharacterData.read(s.record(id), "sheet/details/ideals")), "Freedom")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, StateStore.UNDO, {}))
	assert_eq(CharacterData.read(s.record(id), "sheet/details/ideals"), null)
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": id, "changes": {"sheet/abilities/str": "strong"}}), &"bad_value")


func test_add_and_remove_a_list_item_and_undo() -> void:
	var id := _make(fighter(), "p1")
	_dm_edit(id, {"sheet/proficiencies/skills": ["athletics", "perception", "stealth"], "sheet/proficiencies/languages": ["common", "orc"]})
	var skills: Dictionary = RulesAdapter.derive(s.record(id)["sheet"])["skill_proficiency"]
	assert_eq(String(skills["stealth"]), "proficient")
	_dm_edit(id, {"sheet/proficiencies/skills": ["athletics"]})
	assert_eq((CharacterData.read(s.record(id), "sheet/proficiencies/skills", []) as Array).size(), 1)
	assert_ok(s.undo())
	assert_eq((CharacterData.read(s.record(id), "sheet/proficiencies/skills", []) as Array).size(), 3)


func test_inventory_quantity_equip_attune_and_undo() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "javelin", "qty": 4}))
	var uid := String(((CharacterData.read(s.record(id), "sheet/inventory", []) as Array).back() as Dictionary)["uid"])
	assert_ok(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": uid, "changes": {"qty": 9}}))
	assert_eq(int(((CharacterData.read(s.record(id), "sheet/inventory", []) as Array).back() as Dictionary)["qty"]), 9)
	assert_ok(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": "itm_b", "changes": {"equipped": false, "attuned": true}}))
	assert_ok(s.undo())
	assert_ok(s.undo())
	assert_eq(int(((CharacterData.read(s.record(id), "sheet/inventory", []) as Array).back() as Dictionary)["qty"]), 4)
	assert_ok(s.send(CharacterModule.ITEM_REMOVE, {"id": id, "uid": uid}))
	assert_eq((CharacterData.read(s.record(id), "sheet/inventory", []) as Array).size(), 2)
	assert_ok(s.undo())
	assert_eq((CharacterData.read(s.record(id), "sheet/inventory", []) as Array).size(), 3)


func test_currency_and_undo() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send(CharacterModule.COINS, {"id": id, "delta": {"gp": -4, "sp": 7}}))
	assert_eq(CharacterData.purse_total_cp(CharacterData.read(s.record(id), "sheet/currency", {})), 1000 - 400 + 70)
	assert_ok(s.undo())
	assert_eq(int(CharacterData.read(s.record(id), "sheet/currency/gp")), 10)


func test_spell_slot_and_undo() -> void:
	var rec := fighter()
	(rec["sheet"] as Dictionary)["classes"] = [{"id": "wizard", "level": 3}]
	var id := _make(rec, "p1")
	assert_ok(s.send(CharacterModule.SLOT_USE, {"id": id, "level": 2}))
	assert_eq(int((CharacterData.read(s.record(id), "sheet/spellcasting/slots_used", []) as Array)[1]), 1)
	assert_ok(s.send(CharacterModule.SLOT_USE, {"id": id, "level": 2, "n": -1}))
	assert_ok(s.undo())
	assert_eq(int((CharacterData.read(s.record(id), "sheet/spellcasting/slots_used", []) as Array)[1]), 1)
	_dm_edit(id, {"sheet/spellcasting/slots_used": [2, 2, 0, 0, 0, 0, 0, 0, 0]})
	assert_err(s.send(CharacterModule.SLOT_USE, {"id": id, "level": 2}), &"no_slots")


func test_condition_and_undo() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "frightened", "source": "the dragon"}))
	assert_ok(s.undo())
	assert_eq((CharacterData.read(s.record(id), "sheet/conditions", []) as Array).size(), 0)


func test_resource_edit_and_undo() -> void:
	var id := _make(fighter(), "p1")
	_dm_edit(id, {"sheet/resources/second_wind/used": 1, "sheet/resources/action_surge": {"max": 1, "used": 1, "recharge": "short_rest"}})
	assert_eq(int(CharacterData.read(s.record(id), "sheet/resources/second_wind/used")), 1)
	assert_ok(s.undo())
	assert_eq(int(CharacterData.read(s.record(id), "sheet/resources/second_wind/used")), 0)


func test_locked_fields_say_why() -> void:
	var id := _make(fighter(), "p1")
	assert_ok(s.send(CharacterModule.LOCK, {"id": id, "group": "hp", "locked": true, "reason": "Your wounds are the DM's to track tonight."}))
	var r := s.send_as("p1", CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": id, "amount": 1})
	assert_err(r, &"locked")
	assert_has(r.message, "wounds are the DM's")
	assert_has(CharacterModule.lock_reason(s.store.state, s.record(id), "hp"), "hit points")
	assert_eq(CharacterModule.lock_reason(s.store.state, s.record(id), "currency"), "")


func test_players_never_receive_private_fields() -> void:
	var a := _make(fighter(), "p1")
	var b := _make(fighter(), "p2")
	_dm_edit(a, {"meta/dm_notes": "Is secretly the heir"})
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": a, "changes": {"meta/notes/private": "PRIVATE_A"}}))
	assert_ok(s.send_as("p2", CommandContext.PLAYER, CharacterModule.EDIT, {"id": b, "changes": {"meta/notes/private": "PRIVATE_B"}}))
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": a, "changes": {"meta/dm_notes": "x"}}), &"dm_only")
	var for_p2 := JsonUtil.stringify(CharacterModule.project(s.store.state, {"id": "p2", "role": "player"}))
	assert_false(for_p2.contains("secretly the heir"), "the DM's notes never reach a player")
	assert_false(for_p2.contains("PRIVATE_A"), "another player's private notes never arrive")
	assert_true(for_p2.contains("PRIVATE_B"), "your own do")
	var for_dm := JsonUtil.stringify(CharacterModule.project(s.store.state, {"id": "dm", "role": "dm"}))
	assert_true(for_dm.contains("secretly the heir"))
	assert_false(for_dm.contains("PRIVATE_A"), "not shared with the DM")
	# events are blanked the same way
	for e: GameEvent in s.store.history:
		var shown := JsonUtil.stringify(CharacterModule.project_event(e.to_dict(), {"id": "p2", "role": "player"}, s.store.state))
		assert_false(shown.contains("secretly the heir") or shown.contains("PRIVATE_A"), "event %d leaks nothing" % e.seq)
	# and nothing private is written into the shared audit trail
	assert_false(JsonUtil.stringify(CharacterData.read(s.record(a), "meta/audit", [])).contains("PRIVATE_A"))


# ------------------------------------------------------------------------------------------------ who may act
# Players drop in and out: with the host's lobby hooked in, a character linked to a seat obeys
# TableLobby.can_control (its player while here, a stand-in, always the DM), not just ownership.

var _lobby: TableLobby


func after_each() -> void:
	CharacterModule.reset_control()
	_lobby = null


func _table_with_sam() -> Dictionary:
	_lobby = TableLobby.new()
	_lobby.secret = PackedByteArray([1, 2, 3, 4])
	_lobby.setup = TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	_lobby.setup["seats"] = TableSetup.validate_seats([{"id": "s1", "character": "Avander", "player": "Sam"}, {"id": "s2", "character": "Brisky", "player": "Lee"}]).value
	_lobby.add_dm("Dee")
	assert_ok(_lobby.admit("c_sam00000001", "Sam", _lobby.secret.hex_encode(), ""))
	assert_ok(_lobby.admit("c_kim00000001", "Kim", _lobby.secret.hex_encode(), ""))
	var sam := String(_lobby.person("c_sam00000001")["actor"])
	var kim := String(_lobby.person("c_kim00000001")["actor"])
	CharacterModule.control = CharacterModule.lobby_control(_lobby)
	var id := _make(fighter(), sam)
	assert_ok(s.send(CharacterModule.CLAIM, {"id": id, "seat": "s1"}), "the DM links the character to Sam's seat")
	assert_eq(CharacterModule.hero_seat(s.record(id)), "s1")
	return {"id": id, "sam": sam, "kim": kim}


func test_the_dm_pilots_a_dropped_players_hero_and_hands_it_back() -> void:
	var t := _table_with_sam()
	var id := String(t["id"])
	var sam := String(t["sam"])
	assert_ok(s.send_as(sam, CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": id, "amount": 1}), "Sam plays his hero")
	_lobby.setup["seats/absent"] = "dm_pilots"
	_lobby.handle(TableLobby.DM_CLIENT, "start", {})
	_lobby.disconnected("c_sam00000001")
	assert_eq(_lobby.effective_stand_in("s1"), "dm")
	var r := s.send_as(sam, CommandContext.PLAYER, CharacterModule.HP_HEAL, {"id": id, "amount": 1})
	assert_err(r, &"not_controlling", "Sam's late message is refused while the DM pilots")
	assert_ok(s.send(CharacterModule.HP_DAMAGE, {"id": id, "amount": 3}), "the DM acts as the hero")
	assert_ok(s.send(CharacterModule.DM_EDIT, {"id": id, "changes": {"sheet/xp": 900}, "reason": "catch up"}), "and can still catch up")
	var back := _lobby.admit("c_sam00000001", "Sam", _lobby.secret.hex_encode(), String(_lobby.person("c_sam00000001")["resume"]))
	assert_ok(back, "Sam rejoins")
	assert_eq(_lobby.effective_stand_in("s1"), "")
	assert_ok(s.send_as(sam, CommandContext.PLAYER, CharacterModule.HP_HEAL, {"id": id, "amount": 1}), "and has his hero back")


func test_a_stand_in_plays_but_owner_only_things_stay_put() -> void:
	var t := _table_with_sam()
	var id := String(t["id"])
	var kim := String(t["kim"])
	assert_err(s.send_as(kim, CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": id, "amount": 1}), &"not_controlling", "Kim can't act for Sam's hero")
	_lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": kim})
	assert_ok(s.send_as(kim, CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": id, "amount": 1}), "until the DM makes her the stand-in")
	assert_err(s.send_as(kim, CommandContext.PLAYER, CharacterModule.EDIT, {"id": id, "changes": {"meta/notes/private": "peek"}}), &"not_yours", "Sam's private notes stay his")
	assert_err(s.send_as(kim, CommandContext.PLAYER, CharacterModule.DM_EDIT, {"id": id, "changes": {"sheet/xp": 1}, "reason": "x"}), &"dm_only", "DM catch-up stays DM-only")
	_lobby.handle(TableLobby.DM_CLIENT, "set_stand_in", {"seat": "s1", "who": ""})
	assert_err(s.send_as(kim, CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": id, "amount": 1}), &"not_controlling", "and loses it again")


func test_without_a_seat_ownership_decides() -> void:
	_table_with_sam()
	var other := _make(fighter(), "p_ann")
	assert_ok(s.send_as("p_ann", CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": other, "amount": 1}), "no seat: the owner")
	assert_err(s.send_as("p_bob", CommandContext.PLAYER, CharacterModule.HP_DAMAGE, {"id": other, "amount": 1}), &"not_yours")
