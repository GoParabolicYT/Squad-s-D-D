extends TestCase
## The roll model (Phase 6.4): requests, advantage that cancels, crits, breakdowns, and JSON that keeps ints.


func resolve(req: RollRequest, values: Array[int]) -> RollResult:
	var r := RollResult.resolve(req, ScriptedDiceSource.new(values))
	assert_ok(r)
	return r.value


func test_breakdown_reads_like_the_table_says_it() -> void:
	var req := RollRequest.new(&"skill", "Stealth").add_modifier("Dex", 5, "Dexterity modifier").add_modifier("prof", 2, "Proficiency")
	var res := resolve(req, [17])
	assert_eq(res.breakdown, "1d20 (17) + 5 Dex + 2 prof = 24")
	assert_eq(res.total, 24)
	assert_eq(res.natural, 17)
	assert_eq(res.notation, "1d20 + 5[Dex] + 2[prof]")
	assert_eq(res.summary(), "Stealth: 1d20 (17) + 5 Dex + 2 prof = 24")


func test_negative_and_dice_modifiers() -> void:
	var req := RollRequest.new(&"save", "Wis save").add_modifier("Wis", -1).add_dice_modifier("Bless", "1d4", "Bless (spell)")
	var res := resolve(req, [12, 3])
	assert_eq(res.breakdown, "1d20 (12) - 1 Wis + 1d4 Bless (3) = 14")
	assert_eq(res.natural, 12, "the Bless die isn't the natural roll")


func test_advantage_and_disadvantage_cancel() -> void:
	var req := RollRequest.new(&"attack", "Shortbow")
	assert_eq(req.advantage_state(), 0)
	req.add_advantage("Hidden")
	assert_eq(req.advantage_state(), 1)
	req.add_advantage("Faerie Fire").add_advantage("Target prone")
	req.add_disadvantage("Long range")
	assert_eq(req.advantage_state(), 0, "three advantages and one disadvantage still cancel")
	assert_eq(req.advantage_note(), "Advantage (Hidden, Faerie Fire, Target prone) and disadvantage (Long range) cancel out")
	assert_eq(req.notation(), "1d20", "a straight roll")
	var only_dis := RollRequest.new(&"check", "Str check").add_disadvantage("Poisoned").add_disadvantage("Exhaustion")
	assert_eq(only_dis.advantage_state(), -1)
	assert_eq(only_dis.notation(), "2d20kl1")
	var res := resolve(only_dis, [15, 6])
	assert_eq(res.total, 6)
	assert_eq(res.d20_rolls, [15, 6] as Array[int])
	assert_eq(res.advantage, -1)
	assert_eq(res.breakdown, "1d20 with disadvantage (6; dropped 15) = 6")
	var adv := resolve(RollRequest.new(&"skill", "Perception").add_advantage("Keen Senses"), [4, 19])
	assert_eq(adv.natural, 19)
	assert_eq(adv.advantage_note, "Advantage (Keen Senses)")
	assert_eq(RollRequest.new(&"damage", "Club", "1d4").add_advantage("x").advantage_state(), 0, "damage has no advantage")
	assert_eq(RollRequest.new(&"custom", "Luck", "1d20+1").add_advantage("x").notation(), "2d20kh1 + 1", "custom d20 rolls can have it")


func test_crits_and_fumbles() -> void:
	var nat20 := resolve(RollRequest.new(&"attack", "Longsword"), [20])
	assert_true(nat20.crit)
	assert_false(nat20.fumble)
	var nat1 := resolve(RollRequest.new(&"attack", "Longsword"), [1])
	assert_true(nat1.fumble)
	assert_false(nat1.crit)
	var champion := RollRequest.new(&"attack", "Greatsword")
	champion.crit_range = 19
	assert_true(resolve(champion, [19]).crit, "crit range comes from the data")
	assert_false(resolve(champion, [18]).crit)
	var check := RollRequest.new(&"check", "Athletics")
	check.crit_range = 19
	assert_false(resolve(check, [19]).crit, "the crit range is for attacks only")
	assert_true(resolve(check, [20]).crit, "but a natural 20 still shows")
	var adv_crit := resolve(RollRequest.new(&"attack", "Dagger").add_advantage("Hidden"), [3, 20])
	assert_true(adv_crit.crit, "advantage keeps the 20")
	var adv_dropped := resolve(RollRequest.new(&"attack", "Dagger").add_disadvantage("Prone"), [20, 7])
	assert_false(adv_dropped.crit, "a dropped 20 isn't a crit")
	var damage := resolve(RollRequest.new(&"damage", "Club", "1d20"), [20])
	assert_false(damage.crit, "damage dice never crit")
	assert_eq(damage.natural, 0)


func test_dc_outcomes() -> void:
	var req := RollRequest.new(&"save", "Dex save").add_modifier("Dex", 2)
	req.dc = 15
	var pass_res := resolve(req, [13])
	assert_eq(pass_res.outcome, &"success")
	assert_eq(pass_res.margin, 0)
	var fail_res := resolve(req, [12])
	assert_eq(fail_res.outcome, &"failure")
	assert_eq(fail_res.margin, -1)
	var attack := RollRequest.new(&"attack", "Spear").add_modifier("Str", 1)
	attack.dc = 25
	assert_eq(resolve(attack, [20]).outcome, &"success", "a natural 20 always hits")
	attack.dc = 2
	assert_eq(resolve(attack, [1]).outcome, &"failure", "a natural 1 always misses")
	var none := resolve(RollRequest.new(&"skill", "History"), [9])
	assert_eq(none.outcome, &"", "no DC, no verdict")


func test_critical_damage_doubles_dice_only() -> void:
	var req := RollRequest.new(&"damage", "Longsword", "1d8[slashing]").add_modifier("Str", 3)
	req.critical = true
	assert_eq(req.notation(), "2d8[slashing] + 3[Str]")
	var res := resolve(req, [5, 6])
	assert_eq(res.total, 14)
	assert_eq(res.damage, {"slashing": 14}, "the Str bonus counts as slashing")


func test_damage_by_type() -> void:
	var req := RollRequest.new(&"damage", "Flame Tongue", "2d6[slashing] + 2d6[fire]").add_modifier("Str", 3)
	var res := resolve(req, [3, 4, 5, 6])
	assert_eq(res.damage, {"slashing": 10, "fire": 11})
	var typed := RollRequest.new(&"damage", "Acid Splash", "1d6")
	typed.damage_type = "acid"
	assert_eq(resolve(typed, [4]).damage, {"acid": 4})


func test_validation_explains_problems() -> void:
	assert_err(RollRequest.new(&"skill", "Stealth", "1d20x").validate(), &"bad_option")
	var bad_source := RollRequest.new(&"juggling", "x")
	assert_err(bad_source.validate(), &"unknown_source")
	var bad_crit := RollRequest.new(&"attack", "x")
	bad_crit.crit_range = 1
	assert_err(bad_crit.validate(), &"bad_crit_range")
	var bad_bonus := RollRequest.new(&"skill", "x").add_dice_modifier("Bless", "1d")
	var r := bad_bonus.validate()
	assert_err(r, &"no_sides")
	assert_has(r.message, "Bless")
	assert_err(RollResult.resolve(bad_bonus, ScriptedDiceSource.new([])), &"no_sides")
	assert_eq(RollRequest.clean_label("Ring [of] power"), "Ring (of) power", "labels can't break the notation")


func test_dice_faces_lists_every_die_for_the_tray() -> void:
	var res := resolve(RollRequest.new(&"attack", "Bow").add_advantage("Hidden").add_dice_modifier("Bless", "1d4"), [6, 15, 2])
	var faces := res.dice_faces()
	assert_eq(faces.size(), 3)
	assert_eq(faces[0], {"sides": 20, "value": 6, "kept": false})
	assert_eq(faces[1], {"sides": 20, "value": 15, "kept": true})
	assert_eq(faces[2], {"sides": 4, "value": 2, "kept": true})


func test_to_dict_round_trip_keeps_ints() -> void:
	var host := DiceHost.new()
	var req := RollRequest.new(&"attack", "Rapier").add_modifier("Dex", 4, "Dexterity modifier").add_dice_modifier("Bless", "1d4").add_advantage("Hidden")
	req.id = "roll_1"
	req.actor = "char_7"
	req.dc = 15
	var res: RollResult = host.roll_now(req, "abc").value
	var original := res.to_dict()
	var wire := JsonUtil.stringify(original)
	var parsed: Dictionary = JsonUtil.parse(wire).value
	var back := RollResult.from_dict(parsed)
	var again := back.to_dict()
	assert_eq(JsonUtil.stringify(again), wire, "nothing changes across the wire")
	assert_eq(typeof(again["total"]), TYPE_INT)
	assert_eq(typeof(again["natural"]), TYPE_INT)
	assert_eq(typeof((again["request"] as Dictionary)["dc"]), TYPE_INT)
	assert_eq(typeof(((again["request"] as Dictionary)["modifiers"] as Array)[0]["value"]), TYPE_INT)
	var die: Dictionary = ((again["groups"] as Array)[0] as Dictionary)["dice"][0]
	assert_eq(typeof(die["value"]), TYPE_INT)
	assert_eq(typeof(((again["receipt"] as Dictionary)["draws"] as Array)[0][1]), TYPE_INT)
	assert_eq(back.request.advantage, ["Hidden"] as Array[String])
	assert_eq(back.outcome, res.outcome)
	assert_ok(DiceFairness.verify(again["receipt"]), "the receipt still verifies after the trip")
	# Floats that sneak in (a JSON loader that doesn't restore ints) come back as ints.
	var floaty: Dictionary = JSON.parse_string(wire)
	assert_eq(typeof(RollResult.from_dict(floaty).to_dict()["total"]), TYPE_INT)


func test_results_and_requests_match_their_schemas() -> void:
	var req_schema: Dictionary = DiceSchema.load_schema("res://core/dice/schemas/roll_request.schema.json").value
	var res_schema: Dictionary = DiceSchema.load_schema("res://core/dice/schemas/roll_result.schema.json").value
	var receipt_schema: Dictionary = DiceSchema.load_schema("res://core/dice/schemas/dice_receipt.schema.json").value
	var host := DiceHost.new()
	var requests: Array[RollRequest] = [
		RollRequest.new(&"skill", "Stealth").add_modifier("Dex", 3).add_advantage("Pass without Trace"),
		RollRequest.new(&"damage", "Fireball", "8d6[fire]"),
		RollRequest.new(&"custom", "Stats", "4d6kh3"),
		RollRequest.new(&"custom", "Wild", "1d6r1! + 1d100 + 2d4min2"),
		RollRequest.new(&"initiative", "Initiative").add_modifier("Dex", 2).add_dice_modifier("Bardic", "1d6"),
	]
	for req: RollRequest in requests:
		var wire: Dictionary = JsonUtil.round_trip(host.roll_now(req).value.to_dict())
		assert_eq(DiceSchema.check(wire, res_schema), PackedStringArray(), req.label)
		assert_eq(DiceSchema.check(wire["request"], req_schema), PackedStringArray(), req.label + " request")
		assert_eq(DiceSchema.check(wire["receipt"], receipt_schema), PackedStringArray(), req.label + " receipt")
	var broken := RollRequest.new(&"skill", "x").to_dict()
	broken["dc"] = 2.5
	broken["source"] = "nap"
	var errors := DiceSchema.check(broken, req_schema)
	assert_eq(errors.size(), 2, "the schema catches a float DC and an unknown source")
