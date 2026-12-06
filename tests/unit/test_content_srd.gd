extends TestCase
## The built-in SRD 5.1 pack loads with zero errors, and known values from the book are spot-checked.

static var _lib: ContentLibrary = null


func lib() -> ContentLibrary:
	if _lib == null:
		_lib = ContentLibrary.new()
		_lib.load_dirs(PackedStringArray([ContentLibrary.SRD_DIR]))
	return _lib


func e(type: String, id: String) -> Dictionary:
	var found := lib().get_entry(type, id)
	if found.is_empty():
		fail("the SRD pack has no %s '%s'" % [type, id])
	return found


func test_the_whole_pack_loads_without_errors() -> void:
	var l := lib()
	assert_eq(l.error_messages(), PackedStringArray(), "SRD 5.1 pack errors")
	assert_eq(l.packs.size(), 1)
	assert_eq(l.packs[0]["license"], "CC-BY-4.0")
	assert_has(String(l.packs[0]["attribution"]), "System Reference Document 5.1")
	# The only unresolved references allowed are subclass spells above 3rd level (not in this pack yet).
	for w: String in l.warning_messages():
		assert_true(w.begins_with("Subclass "), "unexpected warning: " + w)
	assert_true(FileAccess.file_exists("res://content/srd51/ATTRIBUTION.md"))


func test_counts() -> void:
	var l := lib()
	assert_eq(l.count("ability"), 6)
	assert_eq(l.count("skill"), 18)
	assert_eq(l.count("condition"), 15)
	assert_eq(l.count("damage_type"), 13)
	assert_eq(l.count("language"), 16)
	assert_eq(l.count("class"), 12)
	assert_eq(l.count("subclass"), 12)
	assert_eq(l.count("race"), 9)
	assert_eq(l.count("subrace"), 4)
	assert_true(l.count("monster") >= 60, "at least 60 monsters")
	assert_eq(l.search("", {"types": ["spell"], "level": 0}).size(), 24, "every SRD cantrip")
	assert_true(l.search("", {"types": ["spell"], "level": 1}).size() >= 48)
	assert_true(l.search("", {"types": ["spell"], "level": 2}).size() >= 50)
	assert_true(l.search("", {"types": ["spell"], "level": 3}).size() >= 40)
	assert_eq(l.search("", {"types": ["item"], "kind": "weapon"}).size(), 37)
	assert_eq(l.search("", {"types": ["item"], "kind": "armor"}).size(), 13)


func test_weapons_and_armor() -> void:
	var ls := e("item", "longsword")
	assert_eq(ls["cost"], {"amount": 15, "unit": "gp"})
	assert_eq(ls["damage"], {"formula": "1d8", "type": "slashing"})
	assert_eq(ls["versatile"], "1d10")
	assert_eq(ls["weight"], 3)
	var bow := e("item", "longbow")
	assert_eq(bow["range"], {"normal": 150, "long": 600})
	assert_eq(bow["properties"], ["ammunition", "heavy", "two_handed"])
	assert_eq(e("item", "dart")["weight"], 0.25)
	assert_eq(e("item", "blowgun")["damage"]["formula"], "1")
	var plate := e("item", "plate_armor")
	assert_eq(plate["ac"]["base"], 18)
	assert_eq(plate["str_requirement"], 15)
	assert_eq(plate["cost"]["amount"], 1500)
	assert_eq(e("item", "half_plate")["ac"], {"base": 15, "dex": true, "dex_max": 2})
	assert_eq(e("item", "shield")["ac"], {"bonus": 2})
	assert_eq(e("item", "explorers_pack")["cost"], {"amount": 10, "unit": "gp"})


func test_spells() -> void:
	var fb := e("spell", "fireball")
	assert_eq(fb["level"], 3)
	assert_eq(fb["school"], "evocation")
	assert_eq(fb["range"], {"kind": "ranged", "feet": 150})
	assert_eq(fb["area"]["shape"], "sphere")
	assert_eq(fb["area"]["size"], 20)
	assert_eq(fb["damage"][0]["formula"], "8d6")
	assert_eq(fb["save"]["ability"], "dex")
	assert_eq(fb["save"]["on_success"], "half")
	assert_eq(fb["scaling"]["formula"], "1d6")
	assert_has(fb["classes"], "wizard")
	var bolt := e("spell", "fire_bolt")
	assert_eq(bolt["level"], 0)
	assert_eq(bolt["damage"][0]["formula"], "1d10")
	assert_eq(bolt["attack"], "ranged_spell")
	assert_eq(bolt["scaling"]["kind"], "cantrip")
	assert_eq(e("spell", "cure_wounds")["healing"], "1d8 + @mod")
	var mm := e("spell", "magic_missile")
	assert_eq(mm["damage"][0]["formula"], "1d4 + 1")
	assert_eq(mm["damage"][0]["instances"], 3)
	assert_true(e("spell", "bless")["concentration"])
	assert_true(e("spell", "detect_magic")["ritual"])
	assert_eq(e("spell", "revivify")["components"]["cost_gp"], 300)
	assert_true(e("spell", "revivify")["components"]["consumed"])
	assert_eq(e("spell", "shield")["casting_time"]["unit"], "reaction")
	assert_eq(e("spell", "misty_step")["casting_time"]["unit"], "bonus_action")


func test_monsters() -> void:
	var g := e("monster", "goblin")
	assert_eq(g["ac"][0]["value"], 15)
	assert_eq(g["hp"], {"average": 7, "formula": "2d6"})
	assert_eq(g["cr"], "1/4")
	assert_eq(g["xp"], 50)
	assert_eq(g["skills"]["stealth"], 6)
	assert_eq(g["actions"][0]["attack"]["bonus"], 4)
	var troll := e("monster", "troll")
	assert_eq(troll["hp"], {"average": 84, "formula": "8d10 + 40"})
	assert_eq(troll["cr"], "5")
	var red := e("monster", "young_red_dragon")
	assert_eq(red["ac"][0]["value"], 18)
	assert_eq(red["hp"]["average"], 178)
	assert_eq(red["xp"], 5900)
	var aboleth := e("monster", "aboleth")
	assert_eq(aboleth["legendary_actions"]["per_round"], 3)
	assert_eq(e("monster", "owlbear")["hp"]["average"], 59)
	assert_eq(e("monster", "ogre")["abilities"]["str"], 19)
	assert_has(e("monster", "skeleton")["damage_vulnerabilities"], "bludgeoning")
	assert_has(e("monster", "zombie")["condition_immunities"], "poisoned")


func test_classes() -> void:
	var f := e("class", "fighter")
	assert_eq(f["hit_die"], 10)
	assert_eq(f["saving_throws"], ["str", "con"])
	assert_has(f["levels"][4]["features"], "extra_attack")
	var wiz := e("class", "wizard")
	assert_eq(wiz["hit_die"], 6)
	assert_eq(wiz["spellcasting"]["ability"], "int")
	assert_eq(wiz["levels"][0]["spell_slots"], [2, 0, 0, 0, 0, 0, 0, 0, 0])
	assert_eq(wiz["levels"][4]["spell_slots"], [4, 3, 2, 0, 0, 0, 0, 0, 0])
	assert_eq(wiz["levels"][19]["spell_slots"], [4, 3, 3, 3, 3, 2, 2, 1, 1])
	var pal := e("class", "paladin")
	assert_eq(pal["spellcasting"]["progression"], "half")
	assert_eq(pal["levels"][0]["spell_slots"], [0, 0, 0, 0, 0, 0, 0, 0, 0])
	assert_eq(pal["levels"][1]["spell_slots"], [2, 0, 0, 0, 0, 0, 0, 0, 0])
	var lock := e("class", "warlock")
	assert_eq(lock["levels"][4]["pact_slots"], {"slots": 2, "slot_level": 3})
	assert_eq(lock["levels"][10]["pact_slots"], {"slots": 3, "slot_level": 5})
	assert_eq(e("class", "rogue")["levels"][4]["columns"]["sneak_attack"], "3d6")
	assert_eq(e("class", "barbarian")["hit_die"], 12)
	assert_eq(e("subclass", "champion")["class"], "fighter")


func test_races_and_more() -> void:
	var dwarf := e("race", "dwarf")
	assert_eq(dwarf["speed"]["walk"], 25)
	assert_eq(dwarf["ability_bonuses"], {"con": 2})
	assert_eq(e("subrace", "hill_dwarf")["ability_bonuses"], {"wis": 1})
	assert_eq(e("race", "human")["ability_bonuses"], {"str": 1, "dex": 1, "con": 1, "int": 1, "wis": 1, "cha": 1})
	assert_eq(e("background", "acolyte")["skill_proficiencies"], ["insight", "religion"])
	assert_eq(e("feat", "grappler")["prerequisites"][0], {"ability": "str", "min": 13})
	assert_eq(e("skill", "stealth")["ability"], "dex")
	assert_eq(e("condition", "exhaustion")["levels"].size(), 6)
