extends TestCase
## Content packs (Phases 2.12 and 4.2): manifests, load order, overrides, validation messages and search.

const SPELL := {
	"id": "spark", "name": "Spark", "level": 0, "school": "evocation",
	"casting_time": {"amount": 1, "unit": "action"}, "range": {"kind": "ranged", "feet": 60},
	"components": {"v": true, "s": true, "m": false}, "duration": {"kind": "instantaneous"},
	"concentration": false, "ritual": false, "classes": ["wizard"], "attack": "ranged_spell",
	"damage": [{"formula": "1d6", "type": "lightning"}], "summary": "A small jolt of lightning.",
}


func manifest(id: String, order: int, depends: Array = []) -> Dictionary:
	return {"id": id, "name": id.capitalize(), "version": "1.0.0", "license": "CC-BY-4.0", "load_order": order, "schema_version": 1, "depends": depends}


func pack(id: String, order: int, entries: Array, depends: Array = [], type: String = "spell") -> Dictionary:
	return {"dir": "", "manifest": manifest(id, order, depends), "files": [{"name": "%s.json" % type, "data": {"type": type, "entries": entries}}]}


func spell(changes: Dictionary) -> Dictionary:
	var s := SPELL.duplicate(true)
	s.merge(changes, true)
	return s


func test_a_valid_entry_loads_and_can_be_looked_up() -> void:
	var lib := ContentLibrary.new()
	assert_ok(lib.add_packs([pack("base", 0, [SPELL])]))
	assert_eq(lib.error_messages(), PackedStringArray())
	assert_true(lib.has_entry("spell", "spark"))
	assert_eq(lib.get_entry("spell", "spark")["name"], "Spark")
	assert_eq(lib.origin("spell", "spark"), "base")
	assert_eq(lib.count("spell"), 1)
	assert_eq(lib.get_entry("spell", "nope"), {})


func test_errors_name_the_entry_and_the_field() -> void:
	var lib := ContentLibrary.new()
	var bad := spell({"id": "firebolt_plus", "name": "Firebolt+", "damage": [{"formula": "2d", "type": "fire"}]})
	lib.add_packs([pack("base", 0, [bad])])
	assert_eq(lib.error_messages(), PackedStringArray(["Spell 'Firebolt+': damage formula '2d' is missing a die size."]))
	assert_false(lib.has_entry("spell", "firebolt_plus"), "a malformed entry is left out")


func test_more_plain_english_errors() -> void:
	var lib := ContentLibrary.new()
	var msgs := lib.check_entry("spell", spell({"school": "evocaton"}))
	assert_eq(msgs, PackedStringArray(["Spell 'Spark': school 'evocaton' isn't one of the choices (did you mean 'evocation'?)."]))
	var missing := spell({})
	missing.erase("casting_time")
	assert_eq(lib.check_entry("spell", missing), PackedStringArray(["Spell 'Spark': casting time is missing."]))
	var typo := spell({"concentraion": true})
	assert_eq(lib.check_entry("spell", typo), PackedStringArray(["Spell 'Spark': 'concentraion' isn't a known spell field (did you mean 'concentration'?)."]))
	assert_eq(lib.check_entry("spell", spell({"level": "three"})), PackedStringArray(["Spell 'Spark': level should be a whole number, not 'three'."]))
	assert_eq(lib.check_entry("spell", spell({"level": 12})), PackedStringArray(["Spell 'Spark': level should be at most 9 (it's 12)."]))
	assert_eq(lib.check_entry("spell", spell({"id": "Fire Bolt"})), PackedStringArray(["Spell 'Spark': id 'Fire Bolt' should use only lowercase letters, digits and underscores."]))
	assert_eq(lib.check_entry("spell", spell({"healing": "1d8 +"})), PackedStringArray(["Spell 'Spark': healing formula '1d8 +' ends too early: something is missing after the last sign."]))


func test_stat_block_arithmetic_is_checked() -> void:
	var lib := ContentLibrary.new()
	var m := {"id": "imp_test", "name": "Test Goblin", "size": "small", "creature_type": "humanoid", "alignment": "neutral evil",
		"ac": [{"value": 15, "source": "leather armor, shield"}], "hp": {"average": 8, "formula": "2d6"}, "speed": {"walk": 30},
		"abilities": {"str": 8, "dex": 14, "con": 10, "int": 10, "wis": 8, "cha": 8}, "senses": {"passive_perception": 9},
		"languages": "Common, Goblin", "cr": "1/4", "xp": 25,
		"actions": [{"name": "Scimitar", "text": "Melee Weapon Attack.", "attack": {"kind": "melee_weapon", "bonus": 4, "reach": 5},
			"damage": [{"formula": "1d6 + 2", "type": "slashing", "average": 5}]}]}
	assert_eq(lib.check_entry("monster", m), PackedStringArray([
		"Monster 'Test Goblin': hit point average 8 doesn't match 2d6 (that averages 7).",
		"Monster 'Test Goblin': XP 25 doesn't match challenge rating 1/4 (that's worth 50 XP).",
	]))


func test_later_packs_override_by_id_and_say_so() -> void:
	var lib := ContentLibrary.new()
	var stronger := spell({"name": "Spark (house rule)", "damage": [{"formula": "1d8", "type": "lightning"}]})
	lib.add_packs([pack("homebrew", 100, [stronger], ["base"]), pack("base", 0, [SPELL])])
	assert_eq(lib.error_messages(), PackedStringArray())
	assert_eq(lib.get_entry("spell", "spark")["name"], "Spark (house rule)", "the homebrew pack loads last and wins")
	assert_eq(lib.origin("spell", "spark"), "homebrew")
	assert_eq(lib.overrides.size(), 1)
	assert_eq(lib.overrides[0]["replaced"], "base")
	assert_eq(lib.packs[0]["id"], "base")
	assert_eq(lib.packs[1]["id"], "homebrew")


func test_dependencies_order_packs_and_missing_ones_are_explained() -> void:
	var lib := ContentLibrary.new()
	# "addon" has the lower load_order but depends on "core", so it still loads after it.
	lib.add_packs([pack("addon", -5, [spell({"name": "Addon Spark"})], ["core"]), pack("core", 10, [SPELL])])
	assert_eq(lib.get_entry("spell", "spark")["name"], "Addon Spark")
	var lib2 := ContentLibrary.new()
	lib2.add_packs([pack("lonely", 0, [SPELL], ["missing_pack"])])
	assert_eq(lib2.count("spell"), 0)
	assert_eq(lib2.error_messages(), PackedStringArray(["Pack 'Lonely' needs missing_pack, which isn't loaded. Load that pack first or remove it from depends."]))


func test_bad_manifests_and_duplicates() -> void:
	var lib := ContentLibrary.new()
	var no_license := pack("x", 0, [SPELL])
	(no_license["manifest"] as Dictionary).erase("license")
	lib.add_packs([no_license])
	assert_eq(lib.error_messages(), PackedStringArray(["Pack 'X': license is missing."]))
	var lib2 := ContentLibrary.new()
	lib2.add_packs([pack("base", 0, [SPELL, spell({"name": "Spark Again"})])])
	assert_eq(lib2.count("spell"), 1)
	assert_has(lib2.error_messages()[0], "the id 'spark' is used twice")


func test_missing_references_are_warnings() -> void:
	var lib := ContentLibrary.new()
	var sub := {"id": "test_path", "name": "Path of Tests", "class": "no_such_class", "summary": "For tests.", "features": []}
	lib.add_packs([pack("base", 0, [sub], [], "subclass")])
	assert_eq(lib.error_messages(), PackedStringArray())
	assert_eq(lib.warning_messages(), PackedStringArray(["Subclass 'Path of Tests': refers to class 'no_such_class', which isn't in any loaded pack."]))


func test_search_ranks_names_and_filters() -> void:
	var lib := ContentLibrary.new()
	lib.add_packs([pack("base", 0, [SPELL, spell({"id": "big_spark", "name": "Big Spark", "level": 1, "summary": "A larger jolt.", "scaling": null}),
		spell({"id": "jolt", "name": "Jolt", "summary": "Like a spark, but ruder."})])])
	var names: Array[String] = []
	for r: Dictionary in lib.search("spark"):
		names.append(String(r["name"]))
	assert_eq(names, ["Spark", "Big Spark", "Jolt"] as Array[String], "exact name, then name word, then summary")
	assert_eq(lib.search("spark", {"level": 1}).size(), 1)
	assert_eq(lib.search("", {"types": ["monster"]}).size(), 0)
	assert_eq(lib.search("nothing like this").size(), 0)


func test_loading_a_folder_from_disk() -> void:
	var dir := "user://test_content_pack_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(dir.path_join("spells"))
	assert_ok(AtomicFile.write_json(dir.path_join("manifest.json"), manifest("disk", 0)))
	assert_ok(AtomicFile.write_json(dir.path_join("spells/cantrips.json"), {"type": "spell", "entries": [SPELL]}))
	var lib := ContentLibrary.new()
	assert_ok(lib.load_dirs(PackedStringArray([dir])))
	assert_eq(lib.error_messages(), PackedStringArray())
	assert_true(lib.has_entry("spell", "spark"), "files in subfolders load too")
	var lib2 := ContentLibrary.new()
	lib2.load_dirs(PackedStringArray([dir.path_join("spells")]))
	assert_has(lib2.error_messages()[0], "has no manifest.json")
	DirAccess.remove_absolute(dir.path_join("spells/cantrips.json"))
	DirAccess.remove_absolute(dir.path_join("spells"))
	DirAccess.remove_absolute(dir.path_join("manifest.json"))
	DirAccess.remove_absolute(dir)
