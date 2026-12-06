extends TestCase
## The Compendium and Homebrew screens (Phase 4.9/4.10), built for real on the SRD pack, and a homebrew pack
## round trip on disk (tests run with --profile=test, so nothing touches real files).

const TEST_PACK := "zz_test_homebrew"

var _made: Array[Node] = []


func after_each() -> void:
	for n: Node in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	_remove_test_pack()
	await wait_frames(2)


func _open(s: Screen, params: Dictionary) -> Screen:
	s.params = params
	tree.root.add_child(s)
	_made.append(s)
	s.on_enter()
	return s


func _remove_test_pack() -> void:
	var dir := HomebrewPack.pack_dir(TEST_PACK)
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


func test_the_compendium_opens_an_entry_and_searches() -> void:
	var c := CompendiumScreen.new()
	_open(c, {"type": "monster", "id": "goblin"})
	await wait_frames(2)
	assert_eq(c.entry_card.title_label.text, "Goblin")
	assert_eq(c.selected, {"type": "monster", "id": "goblin"})
	assert_false(c.edit_button.disabled, "monsters can be duplicated into homebrew")
	assert_true(c.entry_card.ability_grid.visible, "a monster shows its ability scores")
	c.search_box.text = "fireball"
	c._set_type("all", false)
	c.refresh()
	assert_true(not c._results.is_empty(), "search finds something")
	if not c._results.is_empty():
		assert_eq(c._results[0]["id"], "fireball", "the exact name ranks first")
	c.select("condition", "grappled")
	assert_eq(c.entry_card.title_label.text, "Grappled")
	assert_true(c.edit_button.disabled, "conditions aren't editable in the basic editor")
	c.select("spell", "no_such_spell")
	assert_eq(c.entry_card.title_label.text, "Nothing selected")


func test_the_spell_filter_only_lists_spells_of_the_level() -> void:
	var c := CompendiumScreen.new()
	_open(c, {"type": "spell"})
	c.level_pick.select(4)  # "Any level", "Cantrip", "1st", "2nd", "3rd"...
	c.refresh()
	assert_true(c._results.size() > 10, "plenty of 3rd-level spells")
	for r: Dictionary in c._results:
		assert_eq(r["type"], "spell")
		assert_eq(int((r["entry"] as Dictionary)["level"]), 3, "%s is 3rd level" % r["id"])


func test_the_homebrew_editor_catches_a_broken_formula() -> void:
	var h := HomebrewScreen.new()
	_open(h, {"type": "spell", "id": "fire_bolt"})
	assert_eq(h.entry["id"], "fire_bolt_homebrew", "a duplicate gets its own id")
	assert_eq(h.entry["name"], "Fire Bolt (Homebrew)")
	assert_false(h.save_button.disabled, "an unchanged copy is valid")
	h._apply_field("damage/0/formula", "2d")
	assert_true(h.save_button.disabled, "can't save a broken formula")
	assert_true(h.problems_label.text.contains("missing a die size"), h.problems_label.text)
	h._apply_field("damage/0/formula", "2d12")
	assert_false(h.save_button.disabled, h.problems_label.text)
	assert_eq(h.preview.title_label.text, "Fire Bolt (Homebrew)", "the preview follows the edits")


func test_the_homebrew_editor_fills_in_monster_numbers() -> void:
	var h := HomebrewScreen.new()
	_open(h, {"type": "monster", "id": "goblin"})
	h._apply_field("cr", "2")
	assert_eq(h.entry["xp"], 450, "XP follows the challenge rating")
	h._apply_field("hp/formula", "4d8 + 8")
	assert_eq((h.entry["hp"] as Dictionary)["average"], 26, "printed HP follows the dice")
	assert_false(h.save_button.disabled, h.problems_label.text)


func test_a_homebrew_pack_saves_and_loads_after_the_srd() -> void:
	var lib := ContentLibrary.new()
	lib.load_dirs(PackedStringArray([ContentLibrary.SRD_DIR]))
	var bolt := lib.get_entry("spell", "fire_bolt").duplicate(true)
	(bolt["damage"] as Array)[0]["formula"] = "1d12"
	assert_ok(HomebrewPack.save_entry(TEST_PACK, "spell", bolt, lib), "same id: replaces the SRD version")
	var extra := HomebrewPack.duplicate_entry(bolt, lib.ids("spell"))
	assert_ok(HomebrewPack.save_entry(TEST_PACK, "spell", extra, lib))
	var bad := extra.duplicate(true)
	bad["level"] = "three"
	assert_err(HomebrewPack.save_entry(TEST_PACK, "spell", bad, lib), &"invalid")

	var again := ContentLibrary.new()
	again.load_dirs(PackedStringArray([ContentLibrary.SRD_DIR, HomebrewPack.pack_dir(TEST_PACK)]))
	assert_eq(again.error_messages(), PackedStringArray())
	assert_eq(again.origin("spell", "fire_bolt"), TEST_PACK)
	assert_eq(((again.get_entry("spell", "fire_bolt")["damage"] as Array)[0] as Dictionary)["formula"], "1d12")
	assert_true(again.has_entry("spell", "fire_bolt_homebrew"))
	assert_eq(again.count("spell"), lib.count("spell") + 1)
	assert_eq(again.overrides.size(), 1, "one SRD entry replaced")
	assert_ok(HomebrewPack.remove_entry(TEST_PACK, "spell", "fire_bolt_homebrew"))


func test_get_and_set_paths() -> void:
	var d := {"damage": [{"formula": "1d6"}]}
	assert_eq(HomebrewScreen.get_path_value(d, "damage/0/formula"), "1d6")
	assert_null(HomebrewScreen.get_path_value(d, "damage/3/formula"))
	HomebrewScreen.set_path_value(d, "hp/formula", "2d6")
	assert_eq(d["hp"], {"formula": "2d6"})
	HomebrewScreen.set_path_value(d, "damage/0/type", "fire")
	assert_eq(d["damage"][0], {"formula": "1d6", "type": "fire"})
