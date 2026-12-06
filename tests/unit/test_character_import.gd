extends TestCase
## Importing characters made outside Lantern (CharacterImport): D&D Beyond character JSON, the 5e PDF sheet,
## Lantern's import template, and garbage. Fixtures are synthetic: only the shape of the real files.

## A zlib stream made outside Godot (Python's zlib.compress) of: << /FT /Tx /T (Speed) /V (30 ft.) >>
const PY_ZLIB := "789cb3b151d0770b51d00fa950d00f51d0082e484d4dd154d00f53d0303650482bd1d354b0b30300a32d08bf"


func _ddb() -> Dictionary:
	return {"id": 1, "success": true, "message": "ok", "data": {
		"name": "Testa Brightwood",
		"race": {"fullName": "Hill Dwarf", "baseRaceName": "Dwarf", "isSubRace": true},
		"background": {"definition": {"name": "Acolyte"}},
		"alignmentId": 2,
		"classes": [{"level": 3, "isStartingClass": true, "definition": {"name": "Cleric"}, "subclassDefinition": {"name": "Life Domain"}}],
		"stats": [{"id": 1, "value": 14}, {"id": 2, "value": 10}, {"id": 3, "value": 14}, {"id": 4, "value": 8}, {"id": 5, "value": 15}, {"id": 6, "value": 12}],
		"bonusStats": [{"id": 1, "value": null}],
		"overrideStats": [{"id": 1, "value": null}],
		"baseHitPoints": 18, "bonusHitPoints": null, "overrideHitPoints": null, "removedHitPoints": 5, "temporaryHitPoints": 2,
		"modifiers": {
			"race": [{"type": "bonus", "subType": "constitution-score", "value": 2}, {"type": "bonus", "subType": "wisdom-score", "value": 1},
				{"type": "bonus", "subType": "hit-points-per-level", "value": 1}, {"type": "language", "subType": "dwarvish", "friendlySubtypeName": "Dwarvish"}],
			"class": [{"type": "proficiency", "subType": "wisdom-saving-throws"}, {"type": "proficiency", "subType": "charisma-saving-throws"},
				{"type": "proficiency", "subType": "medicine"}, {"type": "proficiency", "subType": "history"}],
			"background": [{"type": "proficiency", "subType": "insight"}, {"type": "proficiency", "subType": "religion"}],
			"item": [{"type": "bonus", "subType": "strength-score", "value": 4, "componentId": 999}],
			"feat": []},
		"inventory": [{"definition": {"id": 1, "name": "Chain Mail"}, "quantity": 1, "equipped": true},
			{"definition": {"id": 2, "name": "Mace"}, "quantity": 1, "equipped": true},
			{"definition": {"id": 3, "name": "Shiny Homebrew Bauble"}, "quantity": 2, "equipped": false},
			{"definition": {"id": 999, "name": "Belt Not Worn"}, "quantity": 1, "equipped": false}],
		"classSpells": [{"spells": [{"prepared": true, "definition": {"name": "Bless", "level": 1}},
			{"prepared": false, "definition": {"name": "Sacred Flame", "level": 0}},
			{"prepared": true, "definition": {"name": "Made Up Spell", "level": 1}}]}],
		"spells": {"race": [], "class": [], "item": [], "feat": []},
		"currencies": {"cp": 3, "sp": 0, "gp": 25, "ep": 0, "pp": 1},
		"traits": {"personalityTraits": "Calm.", "ideals": "Charity.", "bonds": "", "flaws": ""},
		"notes": {"backstory": "Raised in a temple.", "allies": "The temple"},
		"decorations": {"avatarUrl": "https://example.invalid/a.png"},
		"currentXp": 900}}


func test_ddb_json_maps_onto_a_lantern_sheet() -> void:
	var r := CharacterImport.from_text(JSON.stringify(_ddb()))
	assert_ok(r, "the D&D Beyond file imports")
	var v: Dictionary = r.value
	assert_eq(v["format"], "ddb")
	var sheet: Dictionary = v["character"]["sheet"]
	assert_eq(sheet["name"], "Testa Brightwood")
	assert_eq(sheet["species"], "dwarf")
	assert_eq(sheet["subspecies"], "hill_dwarf")
	assert_eq(sheet["background"], "acolyte")
	assert_eq((sheet["classes"] as Array)[0]["id"], "cleric")
	assert_eq((sheet["classes"] as Array)[0]["subclass"], "life")
	var d := RulesAdapter.derive(sheet)
	var score := func(ab: String) -> int: return ((d["abilities"] as Dictionary)[ab]["score"] as Breakdown).total()
	assert_eq(score.call("con"), 16, "race bonus applied once (by Lantern's own race)")
	assert_eq(score.call("wis"), 16, "subrace bonus")
	assert_eq(score.call("str"), 14, "an unequipped item's bonus doesn't count")
	assert_eq(CharacterOps.hp_max(d), 18 + (3 + 1) * 3, "HP: base + (CON + hill dwarf) per level")
	assert_eq(int(sheet["hp"]["current"]), 25, "removed HP")
	assert_eq(int(sheet["hp"]["temp"]), 2)
	assert_has(sheet["proficiencies"]["skills"], "medicine")
	assert_has(sheet["proficiencies"]["saves"], "wis")
	assert_eq((d["saves"]["wis"] as Breakdown).total(), 3 + 2, "WIS save: +3 mod +2 proficiency")
	assert_eq((d["skills"]["medicine"] as Breakdown).total(), 3 + 2, "Medicine proficient")
	assert_has(sheet["spellcasting"]["known"], "bless")
	assert_has(sheet["spellcasting"]["prepared"], "sacred_flame")
	assert_eq(int(sheet["currency"]["gp"]), 25)
	assert_eq(int(sheet["xp"]), 900)
	assert_eq(sheet["details"]["alignment"], "Neutral Good")
	var items := JSON.stringify(sheet["inventory"])
	assert_true(items.contains("chain_mail") and items.contains("mace"), "known items by id")
	assert_true(items.contains("Shiny Homebrew Bauble"), "unknown item kept as a named trinket")
	var w := "\n".join(PackedStringArray(v["warnings"]))
	assert_true(w.contains("Made Up Spell"), "unknown spell listed")
	assert_true(w.contains("portrait"), "remote portrait not fetched")
	assert_true(String(sheet["notes"]).contains("Made Up Spell"), "unknown spell kept in notes")
	assert_eq(int(v["preview"]["level"]), 3)


func test_multiclass_and_the_import_command() -> void:
	var dd: Dictionary = _ddb()["data"]
	dd["classes"] = [{"level": 2, "definition": {"name": "Wizard"}}, {"level": 3, "isStartingClass": true, "definition": {"name": "Fighter"}, "subclassDefinition": {"name": "Battle Master"}}]
	dd["overrideHitPoints"] = 40
	var r := CharacterImport.from_data(dd)
	assert_ok(r)
	var sheet: Dictionary = r.value["character"]["sheet"]
	assert_eq((sheet["classes"] as Array)[0]["id"], "fighter", "the starting class goes first")
	assert_eq((sheet["classes"] as Array)[1]["id"], "wizard")
	assert_eq(CharacterData.total_level(sheet), 5)
	assert_true("\n".join(PackedStringArray(r.value["warnings"])).contains("Battle Master"), "unknown subclass reported")
	# through character.import, exactly like a Lantern file
	var s := CharacterSession.new("dm", CommandContext.DM)
	s.clock = func() -> int: return 1000
	var id := Ids.make("chr_")
	assert_ok(s.send(CharacterModule.IMPORT, {"data": CharacterImport.export_data(r.value), "new_id": id}), "imports at the table")
	var rec := s.record(id)
	assert_eq(String(rec["sheet"]["name"]), "Testa Brightwood")
	var d := RulesAdapter.derive(rec["sheet"])
	assert_eq(CharacterOps.hp_max(d), 40, "D&D Beyond's HP override becomes a DM override")
	assert_eq((d["proficiency"] as Breakdown).total(), 3, "level 5 proficiency")


func test_missing_fields_still_import() -> void:
	var r := CharacterImport.from_data({"stats": [{"id": 1, "value": 12}], "baseHitPoints": 0, "classes": []})
	assert_ok(r, "a nearly empty D&D Beyond file still imports")
	var sheet: Dictionary = r.value["character"]["sheet"]
	assert_eq(sheet["name"], "Imported hero")
	assert_eq(int(sheet["abilities"]["str"]), 12)
	assert_true("\n".join(PackedStringArray(r.value["warnings"])).contains("No class"))


func test_garbage_gets_a_clean_error() -> void:
	assert_err(CharacterImport.from_text("not json at all"))
	assert_err(CharacterImport.from_text("{\"hello\": 1}"))
	assert_err(CharacterImport.from_text("{\"broken\": "))
	assert_err(CharacterImport.from_bytes(PackedByteArray()))
	assert_err(CharacterImport.from_bytes("%PDF-1.4\n%%EOF".to_ascii_buffer()), &"pdf_no_fields")
	assert_err(CharacterImport.from_bytes(PackedByteArray([0, 255, 1, 2, 3])))


func test_template_json() -> void:
	var r := CharacterImport.from_text(CharacterImport.TEMPLATE)
	assert_ok(r, "the documented template imports")
	assert_eq(r.value["format"], "template")
	var sheet: Dictionary = r.value["character"]["sheet"]
	var d := RulesAdapter.derive(sheet)
	assert_eq(((d["abilities"] as Dictionary)["str"]["score"] as Breakdown).total(), 16, "final score kept (human +1 absorbed)")
	assert_eq(CharacterOps.hp_max(d), 28)
	assert_eq((d["ac"] as Breakdown).total(), 16, "AC from the template")
	assert_eq((d["skills"]["athletics"] as Breakdown).total(), 3 + 2)
	assert_eq((sheet["classes"] as Array)[0]["subclass"], "champion")


func _obj(n: int, body: String) -> PackedByteArray:
	return ("%d 0 obj\n%s\nendobj\n" % [n, body]).to_ascii_buffer()


func test_pdf_acroform_fields() -> void:
	var pdf := PackedByteArray()
	pdf.append_array("%PDF-1.7\n%".to_ascii_buffer())
	pdf.append_array(PackedByteArray([0xE2, 0xE3, 0xCF, 0xD3, 10]))
	pdf.append_array(_obj(1, "<< /Type /Catalog /AcroForm << /Fields [3 0 R 4 0 R] >> >>"))
	pdf.append_array(_obj(3, "<< /FT /Tx /T (CharacterName) /V (Bryn \\(the Bold\\)) /Rect [0 0 10 10] >>"))
	# a UTF-16 hex string value
	pdf.append_array(_obj(4, "<< /FT /Tx /T (Race ) /V <FEFF00480069006C006C00200044007700610072006600> >>"))
	# a FlateDecode object stream with more fields
	var inner := "<< /T (ClassLevel) /V (Fighter 3 / Wizard 2) >> << /T (STR) /V (16) >> << /T (DEX) /V (12) >> << /T (CON) /V (14) >> << /T (INT) /V (13) >> << /T (WIS) /V (10) >> << /T (CHA) /V (8) >> << /T (HPMax) /V (38) >> << /T (AC) /V (17) >> << /T (ProfBonus) /V (+3) >> << /T (ST Strength) /V (+6) >> << /T (Athletics) /V (+6) >> << /T (Stealth ) /V (+1) >> << /T (Equipment) /V (Longsword\\nMystery Box) >> << /T (Check Box 11) /V /Yes >>"
	var z := inner.to_ascii_buffer().compress(FileAccess.COMPRESSION_DEFLATE)
	pdf.append_array(("5 0 obj\n<< /Type /ObjStm /N 15 /First 0 /Filter /FlateDecode /Length %d >>\nstream\r\n" % z.size()).to_ascii_buffer())
	pdf.append_array(z)
	pdf.append_array("\r\nendstream\nendobj\n".to_ascii_buffer())
	var py := PY_ZLIB.hex_decode()
	pdf.append_array(("6 0 obj\n<< /Type /ObjStm /N 1 /First 0 /Filter /FlateDecode /Length %d >>\nstream\n" % py.size()).to_ascii_buffer())
	pdf.append_array(py)
	pdf.append_array("\nendstream\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n".to_ascii_buffer())
	var f := CharacterImport.pdf_fields(pdf)
	assert_ok(f, "fields read")
	assert_eq(f.value.get("CharacterName"), "Bryn (the Bold)")
	assert_eq(f.value.get("Race "), "Hill Dwarf", "UTF-16 hex string")
	assert_eq(f.value.get("Speed"), "30 ft.", "a real zlib stream decompresses")
	var r := CharacterImport.from_bytes(pdf, "bryn.pdf")
	assert_ok(r, "the PDF imports")
	var sheet: Dictionary = r.value["character"]["sheet"]
	assert_eq(sheet["subspecies"], "hill_dwarf")
	assert_eq(CharacterData.total_level(sheet), 5)
	var d := RulesAdapter.derive(sheet)
	assert_eq(((d["abilities"] as Dictionary)["con"]["score"] as Breakdown).total(), 14)
	assert_eq(CharacterOps.hp_max(d), 38)
	assert_eq((d["ac"] as Breakdown).total(), 17)
	assert_has(sheet["proficiencies"]["saves"], "str")
	assert_has(sheet["proficiencies"]["skills"], "athletics")
	assert_false((sheet["proficiencies"]["skills"] as Array).has("stealth"), "+1 at DEX +1 isn't proficient")
	assert_true(JSON.stringify(sheet["inventory"]).contains("longsword"))
	assert_true(String(sheet.get("notes", "")).contains("Mystery Box"))


func test_imported_character_builds_the_sheet() -> void:
	var r := CharacterImport.from_text(JSON.stringify(_ddb()))
	var s := CharacterSession.new("dm", CommandContext.DM)
	s.clock = func() -> int: return 1000
	var link := SheetLink.new()
	link.use_session(s)
	var id := Ids.make("chr_")
	assert_ok(s.send(CharacterModule.IMPORT, {"data": CharacterImport.export_data(r.value), "new_id": id}))
	var scr := CharacterSheetScreen.new()
	scr.params = {"id": id, "link": link}
	tree.root.add_child(scr)
	scr.on_enter()
	await wait_frames(2)
	var texts := PackedStringArray()
	for n: Node in scr.find_children("*", "Label", true, false):
		texts.append((n as Label).text)
	assert_true("\n".join(texts).contains("Testa Brightwood"), "the sheet shows the imported hero")
	scr.queue_free()
	await wait_frames(2)
	link = null
	s = null
