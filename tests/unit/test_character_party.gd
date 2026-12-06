extends TestCase
## Day-2 party play (D2-SYS-06, D2-SYS-09, D2-SYS-46, D3-SYS-06/07): XP awards and the XP log, milestone level
## grants, exhaustion 0-6 (death confirmed by the DM), "unconfirmed" marks on drafted sheets, DM overrides,
## giving between characters, loot piles (hidden from players until revealed), even splits and party pay.

var s: CharacterSession
var a := ""
var b := ""


func before_each() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	a = Ids.make("chr_")
	b = Ids.make("chr_")
	var base := {"species": "human", "classes": [{"id": "fighter", "level": 3, "subclass": "champion"}],
		"abilities": {"str": 15, "dex": 13, "con": 14, "int": 10, "wis": 10, "cha": 10}, "currency": {"gp": 10}}
	var sa := base.duplicate(true)
	sa["name"] = "Ash"
	var sb := base.duplicate(true)
	sb["name"] = "Birch"
	assert_ok(s.send(CharacterModule.CREATE, {"new_id": a, "owner": "p1", "record": {"sheet": sa, "meta": {"status": "approved"}}}))
	assert_ok(s.send(CharacterModule.CREATE, {"new_id": b, "owner": "p2", "record": {"sheet": sb, "meta": {"status": "approved"}}}))


func _inv(id: String) -> Array:
	return CharacterData.read(s.record(id), "sheet/inventory", [])


func _gp(id: String) -> int:
	return int(CharacterData.read(s.record(id), "sheet/currency/gp", 0))


# ------------------------------------------------------------------------------------------------ XP and levels

func test_xp_award_logs_each_award_and_splits_evenly() -> void:
	assert_ok(s.send(CharacterModule.XP_AWARD, {"characters": [a, b], "amount": 301, "reason": "the ghoul ambush", "split": "even"}))
	assert_eq(int(CharacterData.read(s.record(a), "sheet/xp")), 150, "301 split two ways, rounded down")
	assert_eq(int(CharacterData.read(s.record(b), "sheet/xp")), 150)
	var log: Array = CharacterData.read(s.record(a), "sheet/xp_log", [])
	assert_eq(log.size(), 1)
	assert_eq(String((log[0] as Dictionary)["reason"]), "the ghoul ambush")
	assert_eq(String((log[0] as Dictionary)["by"]), "dm")
	assert_ok(s.send(CharacterModule.XP_AWARD, {"amounts": {a: 2550}}))
	assert_eq(int(CharacterData.read(s.record(a), "sheet/xp")), 2700)
	var prog := RulesAdapter.xp_progress(s.record(a)["sheet"], "xp")
	assert_true(bool(prog["ready"]), "2700 XP is enough for level 4")
	assert_eq(int(prog["next_level_xp"]), 2700)
	assert_false(bool(RulesAdapter.xp_progress(s.record(b)["sheet"], "xp")["ready"]))
	assert_ok(s.undo())
	assert_eq(int(CharacterData.read(s.record(a), "sheet/xp")), 150, "an award undoes exactly")


func test_only_the_dm_gives_xp() -> void:
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.XP_AWARD, {"characters": [a], "amount": 100}), &"dm_only")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.XP_ADD, {"id": a, "amount": 100}), &"dm_only")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": a, "changes": {"sheet/xp": 9000}}), &"dm_only")


func test_milestone_levels_wait_for_the_dms_grant() -> void:
	assert_ok(s.send(CharacterModule.POLICY, {"changes": {"levelling": "milestone"}}))
	assert_err(s.send(CharacterModule.POLICY, {"changes": {"levelling": "vibes"}}), &"bad_value")
	var up := {"id": a, "class": "fighter", "hp_mode": "average", "asi": {"str": 1, "con": 1}}
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LEVEL_UP, up), &"no_milestone")
	assert_ok(s.send(CharacterModule.LEVEL_GRANT, {"characters": [a, b]}))
	assert_eq(int(CharacterData.read(s.record(a), "meta/level_grants")), 1)
	var grants: Array = CharacterData.read(s.record(a), "meta/level_grant_log", [])
	assert_eq(grants.size(), 1, "who granted it is kept")
	assert_eq(String((grants[0] as Dictionary)["by"]), "dm")
	assert_eq(CharacterModule.actor_name(s.store.state, "dm"), "DM")
	assert_eq(CharacterModule.actor_name(s.store.state, "nobody"), "")
	assert_true(bool(RulesAdapter.xp_progress(s.record(a)["sheet"], "milestone", 1)["ready"]))
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LEVEL_UP, up))
	assert_eq(CharacterData.total_level(s.record(a)["sheet"]), 4)
	assert_eq(int(CharacterData.read(s.record(a), "meta/level_grants")), 0, "the grant is used up")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LEVEL_UP, {"id": a, "class": "fighter", "hp_mode": "average"}), &"no_milestone")


# ------------------------------------------------------------------------------------------------ exhaustion

func test_exhaustion_levels_and_their_effects() -> void:
	assert_ok(s.send(CharacterModule.EXHAUSTION, {"id": a, "level": 1}))
	var d := RulesAdapter.derive(s.record(a)["sheet"])
	assert_eq(int(d["exhaustion"]), 1)
	assert_eq(String(((d["rolls"] as Dictionary)["initiative"] as Dictionary)["mode"]), "disadvantage", "initiative is a Dexterity check")
	assert_eq(String(((d["rolls"] as Dictionary)["save"] as Dictionary)["mode"]), "normal")
	var walk := (d["speed"] as Breakdown).total()
	var hp := (d["hp_max"] as Breakdown).total()
	assert_ok(s.send(CharacterModule.EXHAUSTION, {"id": a, "level": 4}))
	d = RulesAdapter.derive(s.record(a)["sheet"])
	assert_eq((d["speed"] as Breakdown).total(), walk / 2, "level 2: speed halved")
	assert_eq(String(((d["rolls"] as Dictionary)["attack"] as Dictionary)["mode"]), "disadvantage", "level 3: attacks")
	assert_eq((d["hp_max"] as Breakdown).total(), hp / 2, "level 4: HP maximum halved")
	assert_has((d["hp_max"] as Breakdown).explain(), "Exhaustion")
	assert_ok(s.send(CharacterModule.REST, {"id": a, "kind": "long_rest"}))
	assert_eq(CharacterOps.exhaustion_of(s.record(a)), 3, "a long rest removes one level")


func test_exhaustion_six_is_death_after_the_dm_confirms() -> void:
	assert_err(s.send(CharacterModule.EXHAUSTION, {"id": a, "level": 6}), &"confirm_death")
	assert_err(s.send(CharacterModule.CONDITION_ADD, {"id": a, "condition": "exhaustion", "level": 6}), &"confirm_death")
	assert_false(bool(CharacterData.read(s.record(a), "sheet/flags/dead", false)))
	assert_ok(s.send(CharacterModule.EXHAUSTION, {"id": a, "level": 6, "confirm_death": true}))
	assert_true(bool(CharacterData.read(s.record(a), "sheet/flags/dead", false)))
	assert_true(bool(RulesAdapter.derive(s.record(a)["sheet"])["dies"]))
	assert_ok(s.undo())
	assert_false(bool(CharacterData.read(s.record(a), "sheet/flags/dead", false)), "undo brings them back")


func test_the_dm_sets_the_whole_partys_exhaustion_at_once() -> void:
	assert_ok(s.send(CharacterModule.EXHAUSTION, {"levels": {a: 2, b: 1}}))
	assert_eq(CharacterOps.exhaustion_of(s.record(a)), 2)
	assert_eq(CharacterOps.exhaustion_of(s.record(b)), 1)
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EXHAUSTION, {"characters": [a, b], "level": 0}), &"dm_only")
	assert_ok(s.send(CharacterModule.EXHAUSTION, {"characters": [a, b], "level": 0}))
	assert_eq(CharacterOps.exhaustion_of(s.record(a)), 0)


# ------------------------------------------------------------------------------------------------ drafts

func test_unconfirmed_marks_clear_on_edit_or_confirm() -> void:
	var c := Ids.make("chr_")
	assert_ok(s.send(CharacterModule.CREATE, {"new_id": c, "owner": "p1", "record": {"sheet": {"name": "Draft", "classes": [{"id": "rogue", "level": 3}]},
		"meta": {"unconfirmed": {"sheet/abilities": "guess", "sheet/inventory": "guess", "sheet/conditions": "Q01"}}}}))
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EDIT, {"id": c, "changes": {"sheet/abilities/dex": 17}}))
	var marks: Dictionary = CharacterData.read(s.record(c), "meta/unconfirmed", {})
	assert_false(marks.has("sheet/abilities"), "editing a value confirms it")
	assert_true(marks.has("sheet/inventory"))
	assert_ok(s.send(CharacterModule.EXHAUSTION, {"id": c, "level": 1}))
	assert_false((CharacterData.read(s.record(c), "meta/unconfirmed", {}) as Dictionary).has("sheet/conditions"), "the DM decided the exhaustion")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.CONFIRM, {"id": c}))
	assert_true((CharacterData.read(s.record(c), "meta/unconfirmed", {}) as Dictionary).is_empty(), "the player confirmed the rest")
	assert_ok(s.send(CharacterModule.UNCONFIRM, {"id": c, "path": "sheet/currency", "note": "coins unknown"}))
	assert_eq(String((CharacterData.read(s.record(c), "meta/unconfirmed", {}) as Dictionary)["sheet/currency"]), "coins unknown")


func test_dm_override_shows_in_the_breakdown() -> void:
	assert_ok(s.send(CharacterModule.OVERRIDE, {"id": a, "stat": "ac", "value": 19, "reason": "player's sheet"}))
	var ac := RulesAdapter.derive(s.record(a)["sheet"])["ac"] as Breakdown
	assert_eq(ac.total(), 19)
	assert_has(ac.explain(), "DM override")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.OVERRIDE, {"id": a, "stat": "ac", "value": 25}), &"dm_only")
	assert_ok(s.send(CharacterModule.OVERRIDE, {"id": a, "stat": "ac", "value": null}))
	assert_eq((RulesAdapter.derive(s.record(a)["sheet"])["ac"] as Breakdown).total(), 12, "10 + Dex 14 (human)")


# ------------------------------------------------------------------------------------------------ active effects

func _ac(id: String) -> int:
	return (RulesAdapter.derive(s.record(id)["sheet"])["ac"] as Breakdown).total()


func test_spell_effects_reach_the_sheet_and_end_with_concentration() -> void:
	assert_eq(_ac(a), 12, "10 + Dex 14")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.EFFECT_ADD, {"id": a, "spell": "mage_armor", "duration": {"unit": "hour", "amount": 8}}))
	assert_eq(_ac(a), 15, "Mage Armor: 13 + Dex")
	assert_ok(s.send(CharacterModule.EFFECT_ADD, {"id": a, "spell": "mage_armor"}))
	assert_eq((CharacterData.read(s.record(a), "sheet/effects", []) as Array).size(), 1, "casting it again refreshes it")
	assert_false(s.send_as("p2", CommandContext.PLAYER, CharacterModule.EFFECT_ADD, {"id": a, "spell": "shield"}).ok, "not on someone else's sheet")
	assert_ok(s.send(CharacterModule.CONCENTRATION, {"id": a, "spell": "shield_of_faith"}))
	assert_ok(s.send(CharacterModule.EFFECT_ADD, {"id": a, "spell": "shield_of_faith"}))
	assert_eq(_ac(a), 17, "Shield of Faith +2")
	assert_has((RulesAdapter.derive(s.record(a)["sheet"])["ac"] as Breakdown).explain(), "Shield of Faith")
	assert_ok(s.send(CharacterModule.CONCENTRATION, {"id": a, "spell": ""}))
	assert_eq(_ac(a), 15, "dropping concentration ends Shield of Faith, Mage Armor stays")
	assert_ok(s.send(CharacterModule.EFFECT_ADD, {"id": a, "key": "ring", "source": "Borrowed ring", "effects": [{"target": "ac", "op": "add", "value": 1}]}))
	assert_eq(_ac(a), 16)
	assert_ok(s.undo())
	assert_eq(_ac(a), 15, "undo takes it off again")
	assert_ok(s.send(CharacterModule.EFFECT_REMOVE, {"id": a, "key": "mage_armor"}))
	assert_eq(_ac(a), 12)
	assert_err(s.send(CharacterModule.EFFECT_REMOVE, {"id": a, "key": "mage_armor"}), &"no_change")
	assert_err(s.send(CharacterModule.EFFECT_ADD, {"id": a, "spell": "fire_bolt"}), &"no_effects")
	assert_err(s.send(CharacterModule.EFFECT_ADD, {"id": a, "spell": "no_such_spell"}), &"unknown")


func test_bless_adds_a_d4_to_attacks_and_saves() -> void:
	assert_ok(s.send(CharacterModule.EFFECT_ADD, {"id": a, "spell": "bless"}))
	var d := RulesAdapter.derive(s.record(a)["sheet"])
	var on_attacks := Effects.dice_bonuses(d["effects"], PackedStringArray(["attack", "attack.melee"]), {})
	assert_eq(on_attacks.size(), 1)
	assert_eq(String(on_attacks[0]["formula"]), "1d4", "Bless rides on every attack roll")
	assert_eq(String(on_attacks[0]["source"]), "Bless")
	assert_eq(String((((d["save_dice"] as Dictionary)["wis"] as Array)[0] as Dictionary)["formula"]), "1d4", "and every save")
	assert_eq(((d["saves"] as Dictionary)["wis"] as Breakdown).total(), 0, "but never on the number itself")


# ------------------------------------------------------------------------------------------------ giving and loot

func test_give_moves_one_copy_with_its_name_and_powers() -> void:
	assert_ok(s.send(CharacterModule.ITEM_ADD, {"id": a, "item": "magic_bracers", "name": "Odd bracers"}))
	var uid := String((_inv(a)[0] as Dictionary)["uid"])
	assert_ok(s.send(CharacterModule.EDIT, {"id": a, "changes": {"sheet/inventory/0/effects": [{"target": "ac", "op": "add", "value": 1}]}}))
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.GIVE, {"id": a, "to": b, "uid": uid}))
	assert_eq(_inv(a).size(), 0)
	assert_eq(_inv(b).size(), 1, "exactly one copy")
	var got: Dictionary = _inv(b)[0]
	assert_eq(String(got["name"]), "Odd bracers")
	assert_eq((got["effects"] as Array).size(), 1, "the magic travels with it")
	assert_err(s.send_as("p2", CommandContext.PLAYER, CharacterModule.GIVE, {"id": a, "to": b, "coins": {"gp": 1}}), &"not_yours")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.GIVE, {"id": a, "to": b, "coins": {"gp": 4}}))
	assert_eq(_gp(a), 6)
	assert_eq(_gp(b), 14)


func test_hidden_loot_stays_hidden_from_players_until_revealed() -> void:
	var r := s.send(CharacterModule.LOOT_CREATE, {"name": "Cart", "items": [{"item": "dagger", "qty": 2}, {"item": "evidence", "name": "Torn letter", "dm_note": "Written in a secret hand"}],
		"coins": {"gp": 7, "sp": 3}})
	assert_ok(r)
	var lid := String(CharacterModule.loot(s.store.state).keys()[0])
	var view := CharacterModule.project(s.store.state, {"id": "p1", "role": "player"})
	assert_true((view["loot"] as Dictionary).is_empty(), "a hidden pile isn't sent to players")
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LOOT_TAKE, {"id": a, "loot": lid, "coins": {"gp": 1}}), &"no_loot")
	assert_ok(s.send(CharacterModule.LOOT_UPDATE, {"loot": lid, "changes": {"visible": true}}))
	view = CharacterModule.project(s.store.state, {"id": "p1", "role": "player"})
	var pile: Dictionary = (view["loot"] as Dictionary)[lid]
	for iv: Variant in pile["items"]:
		assert_false((iv as Dictionary).has("dm_note"), "the DM's notes never reach players")
	var letter := ""
	for iv: Variant in CharacterModule.loot_pile(s.store.state, lid)["items"]:
		if String((iv as Dictionary)["item"]) == "evidence":
			letter = String((iv as Dictionary)["uid"])
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LOOT_TAKE, {"id": a, "loot": lid, "uid": letter}))
	assert_has(String(CharacterData.read(s.record(a), "meta/dm_notes", "")), "Written in a secret hand", "the clue's secret follows it to the DM's notes")
	assert_ok(s.send_as("p1", CommandContext.PLAYER, CharacterModule.LOOT_TAKE, {"id": a, "loot": lid, "coins": {"gp": 1}}))
	assert_eq(_gp(a), 11)
	assert_ok(s.send(CharacterModule.LOOT_SPLIT, {"loot": lid, "characters": [a, b]}))
	assert_eq(_gp(a), 14, "6 gp left, 3 each")
	assert_eq(int(CharacterData.read(s.record(b), "sheet/currency/sp")), 1)
	assert_eq(int(CharacterModule.loot_pile(s.store.state, lid)["currency"]["sp"]), 1, "the odd silver stays in the pile")
	assert_ok(s.send(CharacterModule.LOOT_REMOVE, {"loot": lid, "to_stash": true}))
	assert_true(CharacterModule.loot_pile(s.store.state, lid).is_empty())
	assert_eq(int(CharacterData.read(CharacterModule.heroes(s.store.state), "stash/currency/sp")), 1)


func test_loot_events_are_projected_for_players() -> void:
	assert_ok(s.send(CharacterModule.LOOT_CREATE, {"name": "Secret cache", "items": [{"item": "key", "dm_note": "opens the cell"}], "new_id": Ids.make("loot_")}))
	var lid := String(CharacterModule.loot(s.store.state).keys()[0])
	var ev := {"type": String(CharacterModule.PARTY_CHANGED), "payload": {"ops": [{"p": "loot/" + lid, "from": null, "to": CharacterModule.loot_pile(s.store.state, lid)}], "what": "x"}}
	var seen := CharacterModule.project_event(ev, {"id": "p1", "role": "player"})
	assert_null(((seen["payload"] as Dictionary)["ops"] as Array)[0]["to"], "a hidden pile is blank on the wire")
	var shown := CharacterModule.loot_pile(s.store.state, lid).duplicate(true)
	shown["visible"] = true
	ev["payload"]["ops"][0]["to"] = shown
	seen = CharacterModule.project_event(ev, {"id": "p1", "role": "player"})
	var sent: Dictionary = ((seen["payload"] as Dictionary)["ops"] as Array)[0]["to"]
	assert_false(((sent["items"] as Array)[0] as Dictionary).has("dm_note"))


func test_pay_the_party_evenly_with_the_remainder_in_the_stash() -> void:
	assert_ok(s.send(CharacterModule.PAY, {"characters": [a, b], "coins": {"gp": 25}, "split": "even"}))
	assert_eq(_gp(a), 22)
	assert_eq(_gp(b), 22)
	assert_eq(int(CharacterData.read(CharacterModule.heroes(s.store.state), "stash/currency/gp")), 1)
	assert_err(s.send_as("p1", CommandContext.PLAYER, CharacterModule.PAY, {"coins": {"gp": 5}}), &"dm_only")
