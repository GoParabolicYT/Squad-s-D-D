extends TestCase
## Inventory (Phase 5.7): items, equipping, attunement (3), containers, coins with automatic change, the
## party stash.

var s: CharacterSession
var id := ""


func before_each() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	id = Ids.make("chr_")
	s.send(CharacterModule.CREATE, {"new_id": id, "owner": "p1", "record": {"sheet": {"name": "Packer", "species": "human",
		"classes": [{"id": "fighter", "level": 1}], "abilities": {"str": 12, "dex": 12, "con": 12, "int": 10, "wis": 10, "cha": 10},
		"currency": {"pp": 1, "gp": 2, "sp": 0, "cp": 5}}}})


func _inv() -> Array:
	return CharacterData.read(s.record(id), "sheet/inventory", [])


func _uid(item: String) -> String:
	for iv: Variant in _inv():
		if String((iv as Dictionary)["item"]) == item:
			return String((iv as Dictionary)["uid"])
	return ""


func test_items_stack_and_remove() -> void:
	assert_ok(s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "torch", "qty": 3}))
	assert_ok(s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "torch", "qty": 2}))
	assert_eq(_inv().size(), 1, "same items stack")
	assert_eq(int((_inv()[0] as Dictionary)["qty"]), 5)
	assert_ok(s.send(CharacterModule.ITEM_REMOVE, {"id": id, "uid": _uid("torch"), "qty": 4}))
	assert_eq(int((_inv()[0] as Dictionary)["qty"]), 1)


func test_equipping_drives_armor_class() -> void:
	s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "chain_mail"})
	var before := (RulesAdapter.derive(s.record(id)["sheet"])["ac"] as Breakdown).total()
	assert_ok(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": _uid("chain_mail"), "changes": {"equipped": true}}))
	var after := RulesAdapter.derive(s.record(id)["sheet"])["ac"] as Breakdown
	assert_eq(before, 11)
	assert_eq(after.total(), 16)
	assert_has(after.explain(), "Chain Mail")


func test_attunement_has_three_slots() -> void:
	for i in range(4):
		s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "amulet", "name": "Charm %d" % i})
	var inv := _inv()
	for i in range(3):
		assert_ok(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": String((inv[i] as Dictionary)["uid"]), "changes": {"attuned": true}}))
	assert_err(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": String((inv[3] as Dictionary)["uid"]), "changes": {"attuned": true}}), &"attunement_full")


func test_containers_nest_but_never_loop() -> void:
	s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "backpack"})
	s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "pouch"})
	s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "rations", "qty": 2})
	var pack := _uid("backpack")
	var pouch := _uid("pouch")
	assert_ok(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": pouch, "changes": {"container": pack}}))
	assert_ok(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": _uid("rations"), "changes": {"container": pouch}}))
	assert_err(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": pack, "changes": {"container": pouch}}), &"bad_container")
	assert_err(s.send(CharacterModule.ITEM_UPDATE, {"id": id, "uid": pack, "changes": {"container": _uid("rations")}}), &"not_container")
	assert_ok(s.send(CharacterModule.ITEM_REMOVE, {"id": id, "uid": pack}))
	for iv: Variant in _inv():
		assert_ne(String((iv as Dictionary).get("container", "")), pack, "contents drop out of a removed container")


func test_coins_make_change() -> void:
	# 1 pp, 2 gp, 5 cp: paying 3 gp uses 2 gp and breaks the platinum piece.
	assert_ok(s.send(CharacterModule.COINS, {"id": id, "delta": {"gp": -3}}))
	var purse: Dictionary = CharacterData.read(s.record(id), "sheet/currency", {})
	assert_eq(CharacterData.purse_total_cp(purse), 1205 - 300)
	assert_eq(int(purse["pp"]), 0)
	assert_eq(int(purse["gp"]), 9)
	assert_ok(s.send(CharacterModule.COINS, {"id": id, "delta": {"cp": -7}}))
	purse = CharacterData.read(s.record(id), "sheet/currency", {})
	assert_eq(CharacterData.purse_total_cp(purse), 898)
	assert_err(s.send(CharacterModule.COINS, {"id": id, "delta": {"pp": -5}}), &"not_enough")
	var r := CharacterData.spend_coins({"sp": 3}, "cp", 5)
	assert_ok(r)
	assert_eq(CharacterData.purse_total_cp(r.value), 25, "a silver piece is broken into copper")


func test_buying_pays_with_change() -> void:
	assert_ok(s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "hempen_rope", "price": {"sp": 5}}))
	assert_eq(CharacterData.purse_total_cp(CharacterData.read(s.record(id), "sheet/currency", {})), 1205 - 50)
	assert_err(s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "chain_mail", "price": {"gp": 75}}), &"not_enough")
	assert_eq(_inv().size(), 1, "nothing bought when you can't pay")


func test_party_stash_items_and_coins() -> void:
	s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "potion_of_healing", "qty": 3})
	assert_ok(s.send(CharacterModule.STASH_PUT, {"id": id, "uid": _uid("potion_of_healing"), "qty": 2}))
	var stash: Array = CharacterData.read(s.store.state, "heroes/stash/items", [])
	assert_eq(stash.size(), 1)
	assert_eq(int((stash[0] as Dictionary)["qty"]), 2)
	assert_ok(s.send(CharacterModule.STASH_PUT, {"id": id, "coins": {"gp": 1}}))
	assert_eq(int(CharacterData.read(s.store.state, "heroes/stash/currency/gp")), 1)
	assert_ok(s.send(CharacterModule.STASH_TAKE, {"id": id, "uid": String((stash[0] as Dictionary)["uid"]), "qty": 1}))
	assert_eq(int((_inv()[0] as Dictionary)["qty"]), 2)
	assert_ok(s.undo())
	assert_eq(int((_inv()[0] as Dictionary)["qty"]), 1, "undo puts it back in the stash")
	assert_eq(int((CharacterData.read(s.store.state, "heroes/stash/items", []) as Array)[0]["qty"]), 2)


func test_encumbrance_is_reported() -> void:
	s.send(CharacterModule.ITEM_ADD, {"id": id, "item": "chain_mail", "qty": 4})
	var carrying: Dictionary = RulesAdapter.derive(s.record(id)["sheet"])["carrying"]
	assert_eq(int(carrying["capacity"]), 195, "Str 13 × 15 lb")
	assert_true(float(carrying["weight"]) >= 220.0)
	assert_eq(String(carrying["status"]), "over_capacity")
