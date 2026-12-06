extends TestCase
## The table setup (core/lobby/table_setup.gd): every field is sound, presets are valid, bad values are
## explained, and the player view never carries DM-only choices.


func test_every_field_is_complete_and_its_default_is_valid() -> void:
	var keys: Array[String] = []
	for f in TableSetup.fields():
		var key := String(f["key"])
		assert_false(keys.has(key), "%s appears once" % key)
		keys.append(key)
		assert_true(TableSetup.SECTIONS.has(String(f["section"])), "%s is in a known section" % key)
		assert_false(String(f["label"]).is_empty(), "%s has words for people" % key)
		assert_ok(TableSetup.validate(key, f["default"]), "%s default" % key)
		var when := String(f.get("when", ""))
		if not when.is_empty():
			assert_eq(String(TableSetup.field(when).get("type", "")), "bool", "%s depends on a switch" % key)


func test_every_preset_is_valid_and_ours_switches_on_the_campaign_systems() -> void:
	for p in TableSetup.presets():
		var v := TableSetup.preset(p["id"])
		var problems := PackedStringArray()
		TableSetup.clean(v, problems)
		assert_eq(problems.size(), 0, "%s: %s" % [p["id"], problems])
	var ours := TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	assert_eq(ours["rules/ruleset"], "2014", "the campaign reads as 2014 rules (MASTER_PLAN §6)")
	for key: String in ["campaign/influence", "campaign/clocks", "campaign/standing", "campaign/parties", "campaign/travel", "campaign/water_travel", "campaign/contests"]:
		assert_true(bool(ours[key]), key)
	assert_eq(ours["campaign/clock_segments"], "6")


func test_bad_values_are_refused_in_plain_words() -> void:
	assert_err(TableSetup.validate("table/max_players", 50), &"out_of_range")
	assert_err(TableSetup.validate("rules/ruleset", "2099"), &"bad_value")
	assert_err(TableSetup.validate("play/secret_rolls", ["Insight", "Lockpicking"]), &"bad_value")
	assert_err(TableSetup.validate("nope", 1), &"unknown_setting")
	var r := TableSetup.validate("table/max_players", 50)
	assert_has(r.message, "1 to 12")
	assert_eq(TableSetup.validate("rules/house_rules", ["  Potions heal max  ", "", "Flanking is +1"]).value, ["Potions heal max", "Flanking is +1"] as Array[String], "blank lines dropped, text trimmed")


func test_seats_get_ids_and_colors_and_empty_rows_are_dropped() -> void:
	var r := TableSetup.validate_seats([{"character": "Avander", "player": "Sam"}, {"character": "", "player": ""}, {"character": "Brisky"}])
	assert_ok(r)
	var seats: Array = r.value
	assert_eq(seats.size(), 2)
	assert_ne(String(seats[0]["id"]), String(seats[1]["id"]))
	assert_true(Color.html_is_valid(String(seats[1]["color"])))


func test_clean_fills_gaps_and_drops_junk() -> void:
	var problems := PackedStringArray()
	var v := TableSetup.clean({"table/max_players": 99, "made/up": true, "rules/feats": false}, problems)
	assert_eq(v["table/max_players"], 6, "a bad value falls back to the default")
	assert_false(v.has("made/up"))
	assert_false(bool(v["rules/feats"]), "good values are kept")
	assert_eq(problems.size(), 1)


func test_players_never_see_dm_only_choices() -> void:
	var v := TableSetup.defaults()
	v["table/dm_notes"] = "SECRET-NOTE"
	v["play/fudging"] = "privately"
	v["campaign/influence"] = true
	var seen := TableSetup.player_view(v)
	assert_false(seen.has("table/dm_notes"))
	assert_false(seen.has("play/fudging"))
	assert_false(seen.has("connection/port"))
	assert_false(JSON.stringify(seen).contains("SECRET-NOTE"))
	assert_true(seen.has("rules/ruleset"))


func test_the_rules_card_reads_like_sentences_and_skips_unused_systems() -> void:
	var v := TableSetup.preset(TableSetup.PRESET_STANDARD_2014)
	var text := JSON.stringify(TableSetup.rules_card(TableSetup.player_view(v)))
	assert_has(text, "Rules: 5e (2014)")
	assert_false(text.contains("Influence"), "influence is off, so it isn't listed")
	var ours := TableSetup.rules_card(TableSetup.player_view(TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)))
	assert_has(JSON.stringify(ours), "Labels only")
