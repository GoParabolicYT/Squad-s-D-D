extends TestCase
## The party's drafted sheets (D2-SYS-09). The public starters (content/characters/party) and, on the DM's PC,
## the campaign's fuller drafts (campaign/characters, private) must load, build without rules warnings, and
## carry "unconfirmed" marks for every value the DM guessed. Without the campaign folder only the starters run.

const HEROES: Array[String] = ["avander", "brisky", "greythorn", "itachi", "vax"]


func test_every_hero_loads_from_its_starter() -> void:
	for hero: String in HEROES:
		var r := CharacterIO.load_starter(hero)
		assert_ok(r, hero)
	assert_ok(CharacterIO.load_public_starter("brisky"))
	assert_err(CharacterIO.load_campaign_draft("../x"), &"bad_id")


func test_public_starters_are_playable_without_the_campaign() -> void:
	# The players' installs (and a DM PC without its campaign pack) use these: AC and attacks must be real.
	var want := {"brisky": 13, "greythorn": 19, "itachi": 12, "vax": 18, "avander": 17}
	for hero: String in want:
		var r := CharacterIO.load_public_starter(hero)
		assert_ok(r, hero)
		if not r.ok:
			continue
		var rec: Dictionary = r.value
		var sheet: Dictionary = rec["sheet"]
		var d := RulesAdapter.derive(sheet)
		assert_true((d["warnings"] as PackedStringArray).is_empty(), "%s: %s" % [hero, " ".join(d["warnings"] as PackedStringArray)])
		assert_eq((d["ac"] as Breakdown).total(), int(want[hero]), hero + " AC")
		assert_false((d["attacks"] as Array).is_empty(), hero + " has an attack")
		assert_eq(CharacterData.total_level(sheet), 3, hero + " is a level-3 draft")
		assert_false((CharacterData.read(rec, "meta/unconfirmed", {}) as Dictionary).is_empty(), hero + " flags its guesses")
		var notes: Variant = CharacterData.read(rec, "meta/dm_notes")
		assert_true(notes == null or String(notes).is_empty(), hero + ": no DM notes in a public file")
		for iv: Variant in sheet.get("inventory", []):
			var it: Dictionary = iv
			assert_false(it.has("note"), "%s: no item notes in a public file" % hero)
			assert_true(not it.has("name") or String(it["item"]) == "avian_talons", "%s: plain items only (%s)" % [hero, it.get("name", "")])


func test_a_bare_starter_at_the_table_is_refreshed_with_the_full_one() -> void:
	var full: Dictionary = CharacterIO.load_starter("vax").value
	assert_true(CharacterIO.should_refresh({"sheet": {"name": "Vax"}, "meta": {"source": "starter:vax"}}, full), "bare starter: refresh")
	assert_false(CharacterIO.should_refresh({"sheet": {"name": "Vax", "abilities": {"str": 15}}, "meta": {"source": "starter:vax"}}, full), "filled in: keep")
	assert_false(CharacterIO.should_refresh({"sheet": {"name": "Vax"}, "meta": {"source": "import"}}, full), "not a starter: keep")
	assert_false(CharacterIO.should_refresh({"sheet": {"name": "Vax"}, "meta": {"source": "starter:vax"}}, {"sheet": {"name": "Vax"}}), "nothing better: keep")


func test_campaign_drafts_build_cleanly_at_level_three() -> void:
	if not CampaignFiles.exists("characters/brisky.json"):
		return  # the public repo and the players' installs have no campaign drafts
	var s := CharacterSession.new()
	for hero: String in HEROES:
		var r := CharacterIO.load_campaign_draft(hero)
		assert_ok(r, hero)
		if not r.ok:
			continue
		assert_eq(String(CharacterData.read(r.value, "meta/source")), "campaign:" + hero)
		var made := s.create(r.value, "starter")
		assert_ok(made, hero)
		var rec := s.record(String(made.value))
		var sheet: Dictionary = rec["sheet"]
		assert_eq(CharacterData.total_level(sheet), 3, hero + " is level 3")
		var d := RulesAdapter.derive(sheet)
		assert_true((d["warnings"] as PackedStringArray).is_empty(), "%s: %s" % [hero, " ".join(d["warnings"] as PackedStringArray)])
		assert_false((d["attacks"] as Array).is_empty(), hero + " has an attack")
		assert_eq(int(CharacterData.read(rec, "sheet/hp/current")), (d["hp_max"] as Breakdown).total(), hero + " starts at full HP")
		assert_false((CharacterData.read(rec, "meta/unconfirmed", {}) as Dictionary).is_empty(), hero + " lists what's guessed")
		assert_eq(String(CharacterData.read(rec, "meta/status")), "approved", hero + " is ready to play")
	var brisky := s.record(String(s.create(CharacterIO.load_campaign_draft("brisky").value).value))
	var bd := RulesAdapter.derive(brisky["sheet"])
	assert_eq((bd["ac"] as Breakdown).total(), 13, "leather armor + Dex")
	assert_eq(String((bd["skill_proficiency"] as Dictionary)["stealth"]), "expertise")
	var avander := s.record(String(s.create(CharacterIO.load_campaign_draft("avander").value).value))
	assert_eq(((RulesAdapter.derive(avander["sheet"])["speeds"] as Dictionary)["fly"] as Breakdown).total(), 50, "Avander flies")
	var itachi := s.record(String(s.create(CharacterIO.load_campaign_draft("itachi").value).value))
	var attuned := 0  # the caster draft starts attuned to one item
	for iv: Variant in CharacterData.read(itachi, "sheet/inventory", []):
		if bool((iv as Dictionary).get("attuned", false)):
			attuned += 1
	assert_eq(attuned, 1, "one attuned item (1 of 3)")
	var slots: Array = RulesAdapter.derive(itachi["sheet"])["spell_slots"]
	assert_eq(int(slots[0]), 4, "wizard 3: four 1st-level slots")
	assert_eq(int(slots[1]), 2, "and two 2nd-level slots")


func test_each_heros_ac_attacks_and_spell_dc_follow_the_rules() -> void:
	if not CampaignFiles.exists("characters/brisky.json"):
		return
	var s := CharacterSession.new("dm", CommandContext.DM)
	# hero: [AC, {weapon id: [to-hit, damage]}, spell save DC (0: none), {proficient save: total}, HP max],
	# worked out by hand from the drafted scores (level 3: proficiency +2; HP: max die at level 1, then the average)
	var want := {
		"brisky": [13, {"rapier": [4, "1d8 + 2"], "shortbow": [4, "1d6 + 2"]}, 0, {"dex": 4, "int": 4}, 24],  # leather 11 + Dex 2; finesse uses Dex
		"greythorn": [19, {"longsword": [5, "1d8 + 3"]}, 12, {"wis": 3, "cha": 4}, 28],  # chain 16 + shield 2 + Defense 1; Str 16; 8 + 2 + Cha 2
		"itachi": [12, {"quarterstaff": [1, "1d6 - 1"]}, 13, {"int": 5, "wis": 3}, 20],  # 10 + Dex 2; Str 9 + proficiency; 8 + 2 + Int 3
		"vax": [18, {"battleaxe": [5, "1d8 + 5"]}, 0, {"str": 5, "con": 4}, 28],  # chain 16 + shield 2; Str 3 + Dueling 2
		"avander": [17, {"rapier": [5, "1d8 + 3"], "avian_talons": [3, "1d4 + 1"]}, 0, {"str": 3, "con": 4}, 28],  # leather 11 + Dex 3 + shield 2 + Defense 1
	}
	var ids := {}
	for hero: String in want:
		var made := s.create(CharacterIO.load_campaign_draft(hero).value)
		assert_ok(made, hero)
		ids[hero] = String(made.value)
		var d := RulesAdapter.derive(s.record(String(made.value))["sheet"])
		var row: Array = want[hero]
		var ac := d["ac"] as Breakdown
		assert_eq(ac.total(), int(row[0]), "%s AC (%s)" % [hero, ac.explain()])
		var seen := {}
		for at: Variant in d["attacks"]:
			var atk: Dictionary = at
			var item := String(atk.get("item", ""))
			seen[item] = true
			if not (row[1] as Dictionary).has(item):
				continue
			var w: Array = (row[1] as Dictionary)[item]
			assert_eq((atk["attack"] as Breakdown).total(), int(w[0]), "%s %s to hit (%s)" % [hero, item, (atk["attack"] as Breakdown).explain()])
			assert_eq(String(atk["damage"]), String(w[1]), "%s %s damage" % [hero, item])
		for item: Variant in (row[1] as Dictionary):
			assert_true(seen.has(item), "%s attacks with %s" % [hero, item])
		var casting: Array = d["spellcasting"]
		if int(row[2]) == 0:
			assert_true(casting.is_empty(), hero + " casts no spells at level 3")
		else:
			assert_eq(((casting[0] as Dictionary)["dc"] as Breakdown).total(), int(row[2]), hero + " spell save DC")
			assert_eq(((casting[0] as Dictionary)["attack"] as Breakdown).total(), int(row[2]) - 8, hero + " spell attack")
		for ab: Variant in (row[3] as Dictionary):
			assert_eq(((d["saves"] as Dictionary)[ab] as Breakdown).total(), int((row[3] as Dictionary)[ab]), "%s %s save" % [hero, ab])
			assert_true(bool((d["save_proficient"] as Dictionary)[ab]), "%s is proficient in %s saves" % [hero, ab])
		assert_eq((d["hp_max"] as Breakdown).total(), int(row[4]), hero + " HP max")
	var vax_attack: Dictionary = (RulesAdapter.derive(s.record(String(ids["vax"]))["sheet"])["attacks"] as Array)[0]
	assert_eq(int(vax_attack["crit_on"]), 19, "Champion: Improved Critical")
	var rogue := RulesAdapter.derive(s.record(String(ids["brisky"]))["sheet"])
	assert_eq(String(((rogue["columns"] as Dictionary)["rogue"] as Dictionary)["sneak_attack"]), "2d6", "rogue 3: Sneak Attack 2d6")
	var paladin := RulesAdapter.derive(s.record(String(ids["greythorn"]))["sheet"])
	assert_eq(int((paladin["spell_slots"] as Array)[0]), 3, "paladin 3: three 1st-level slots")
	assert_true((paladin["features"] as PackedStringArray).has("divine_smite"), "paladin 3 can smite")
	# Mage Armor on the caster: 13 + Dex, shown by name in the breakdown; it ends when removed.
	assert_ok(s.send(CharacterModule.EFFECT_ADD, {"id": ids["itachi"], "spell": "mage_armor", "duration": {"unit": "hour", "amount": 8}}))
	var armored := RulesAdapter.derive(s.record(String(ids["itachi"]))["sheet"])["ac"] as Breakdown
	assert_eq(armored.total(), 15, armored.explain())
	assert_has(armored.explain(), "Mage Armor")
	assert_ok(s.send(CharacterModule.EFFECT_REMOVE, {"id": ids["itachi"], "key": "mage_armor"}))
	assert_eq((RulesAdapter.derive(s.record(String(ids["itachi"]))["sheet"])["ac"] as Breakdown).total(), 12)
	# Mage Armor does nothing under real armour.
	assert_ok(s.send(CharacterModule.EFFECT_ADD, {"id": ids["vax"], "spell": "mage_armor"}))
	assert_eq((RulesAdapter.derive(s.record(String(ids["vax"]))["sheet"])["ac"] as Breakdown).total(), 18, "armour wins over Mage Armor")


func test_drafts_keep_dm_notes_from_players() -> void:
	if not CampaignFiles.exists("characters/vax.json"):
		return
	var s := CharacterSession.new("dm", CommandContext.DM)
	var made := s.create(CharacterIO.load_campaign_draft("vax").value)
	var view := CharacterModule.project(s.store.state, {"id": "someone", "role": "player"})
	var rec: Dictionary = (view["characters"] as Dictionary)[String(made.value)]
	assert_eq(String(CharacterData.read(rec, "meta/dm_notes", "")), "", "the DM's notes never reach a player")


func test_the_builder_never_loses_what_it_has_no_step_for() -> void:
	var rec := {"sheet": {"name": "Full", "species": "gnome", "subspecies": "rock_gnome", "classes": [{"id": "rogue", "level": 3, "subclass": "thief", "hp_rolls": [6, 5]}],
		"abilities": {"str": 8, "dex": 15, "con": 13, "int": 12, "wis": 10, "cha": 14},
		"proficiencies": {"skills": ["stealth", "perception", "deception", "acrobatics"], "expertise": ["stealth"], "tools": ["thieves_tools"]},
		"choices": {"x": ["y"]}, "spellcasting": {"known": ["light"]}, "xp": 900, "conditions": [{"id": "exhaustion", "level": 2}]},
		"meta": {"unconfirmed": {"sheet/abilities": "guess"}, "dm_notes": "secret"}}
	var d := CharacterBuilder.from_record(rec)
	CharacterBuilder.quick_fill(d)
	var out := CharacterBuilder.to_record(d)
	var sheet: Dictionary = out["sheet"]
	assert_eq((sheet["proficiencies"] as Dictionary)["expertise"], ["stealth"], "expertise kept")
	assert_eq((sheet["proficiencies"] as Dictionary)["tools"], ["thieves_tools"])
	assert_eq(int(sheet["xp"]), 900)
	assert_eq((sheet["spellcasting"] as Dictionary)["known"], ["light"])
	assert_eq(((sheet["classes"] as Array)[0] as Dictionary)["hp_rolls"], [6, 5], "HP rolls kept")
	assert_eq(int(((sheet["classes"] as Array)[0] as Dictionary)["level"]), 3)
	assert_eq(String((out["meta"] as Dictionary)["dm_notes"]), "secret")
	assert_true(((out["meta"] as Dictionary)["unconfirmed"] as Dictionary).has("sheet/abilities"))


func test_paper_sheet_scores_become_base_scores() -> void:
	var base := CharacterBuilder.base_scores_from_final({"species": "gnome", "subspecies": "rock_gnome"}, {"str": 8, "dex": 15, "con": 14, "int": 14, "wis": 10, "cha": 14})
	assert_eq(int(base["int"]), 12, "gnome +2 Int taken off")
	assert_eq(int(base["con"]), 13, "rock gnome +1 Con taken off")
	assert_eq(int(base["dex"]), 15)
