extends TestCase
## Dice notation (Phase 6.1): parsing, rolling with scripted dice, and plain-English errors.


func roll(text: String, values: Array[int]) -> Dictionary:
	var r := DiceRoller.new(ScriptedDiceSource.new(values)).roll(text)
	assert_ok(r, text)
	return r.value if r.ok else {}


func total(text: String, values: Array[int]) -> int:
	return int(roll(text, values).get("total", -999))


func test_plain_dice_and_constants() -> void:
	assert_eq(total("1d20", [17]), 17)
	assert_eq(total("d20", [4]), 4, "a missing count means one die")
	assert_eq(total("3d6", [1, 2, 3]), 6)
	assert_eq(total("2d6 + 3", [4, 5]), 12)
	assert_eq(total("7", []), 7, "a constant on its own")
	assert_eq(total("1D8+1d4", [8, 4]), 12, "upper case works")
	assert_eq(total("  1d6   +2 ", [3]), 5, "spaces are fine")
	assert_eq(total("1d20 - 1", [10]), 9)
	assert_eq(total("-1d4", [3]), -3)


func test_keep_and_drop() -> void:
	assert_eq(total("4d6kh3", [6, 1, 5, 3]), 14)
	assert_eq(total("4d6k3", [6, 1, 5, 3]), 14, "k means keep highest")
	assert_eq(total("2d20kl1", [17, 4]), 4)
	assert_eq(total("4d6dl1", [6, 1, 5, 3]), 14)
	assert_eq(total("4d6d1", [6, 1, 5, 3]), 14, "d after the dice means drop lowest")
	assert_eq(total("4d6dh1", [6, 1, 5, 3]), 9)
	assert_eq(total("2d20kh", [3, 12]), 12, "no number keeps one")
	var o := roll("4d6kh3", [6, 1, 5, 3])
	var dice: Array = (o["groups"] as Array)[0]["dice"]
	assert_eq(bool((dice[1] as Dictionary)["kept"]), false, "the 1 is dropped")
	assert_eq(String(o["text"]), "4d6kh3 (6, 5, 3; dropped 1) = 14")
	assert_eq(total("3d6kh2", [4, 4, 4]), 8, "ties keep the earlier dice")


func test_advantage_shorthand() -> void:
	assert_eq(total("adv", [5, 18]), 18)
	assert_eq(total("dis", [5, 18]), 5)
	assert_eq(total("advantage + 3", [5, 18]), 21)
	assert_eq(total("1d20adv + 5", [9, 2]), 14)
	assert_eq(total("d20 dis", [9, 2]), 2)
	assert_eq(String(roll("adv + 5", [17, 4])["text"]), "1d20 with advantage (17; dropped 4) + 5 = 22")


func test_rerolls() -> void:
	assert_eq(total("1d6r1", [1, 1, 4]), 4, "r rerolls until it stops matching")
	assert_eq(total("1d6ro1", [1, 1]), 1, "ro rerolls only once")
	assert_eq(total("2d6r<3", [1, 2, 5, 6]), 11)
	assert_eq(total("2d6r<=2", [2, 6, 3]), 9)
	assert_eq(total("1d6r>=5", [6, 5, 2]), 2)
	assert_eq(total("1d6r1r2", [1, 2, 3]), 3, "several reroll rules add up")
	assert_eq(String(roll("1d6r1", [1, 4])["text"]), "1d6r1 (1→4) = 4")


func test_exploding() -> void:
	assert_eq(total("1d6!", [6, 6, 2]), 14)
	assert_eq(total("3d6!", [6, 2, 3, 4]), 15, "a 6 adds one more die")
	assert_eq(total("1d10!>8", [9, 10, 3]), 22)
	assert_eq(total("1d6!5", [5, 1]), 6, "!5 explodes on exactly 5")
	var o := roll("1d6!", [6, 2])
	var dice: Array = (o["groups"] as Array)[0]["dice"]
	assert_eq(dice.size(), 2)
	assert_true(bool((dice[0] as Dictionary).get("exploded", false)))
	assert_true(bool((dice[1] as Dictionary).get("bonus", false)))
	assert_eq(String(o["text"]), "1d6! (6!, 2) = 8")


func test_min_and_max() -> void:
	assert_eq(total("1d20min10", [3]), 10, "Reliable Talent")
	assert_eq(total("4d6min2", [1, 1, 6, 3]), 13)
	assert_eq(total("2d6max4", [6, 2]), 6)
	assert_eq(String(roll("1d20min10", [3])["text"]), "1d20min10 (3→10) = 10")


func test_percentile_and_unusual_dice() -> void:
	assert_eq(total("d100", [73]), 73)
	assert_eq(total("1d%", [100]), 100)
	assert_eq(total("1d3", [3]), 3)
	assert_eq(total("1d7", [7]), 7)
	assert_eq(String(roll("d%", [5])["notation"]), "1d100")
	var seeded := DiceRoller.new(SeededDiceSource.new(42))
	for i in range(200):
		var v := int((seeded.roll("1d7").value as Dictionary)["total"])
		assert_true(v >= 1 and v <= 7, "d7 stays in 1..7")
		if v < 1 or v > 7:
			break


func test_arithmetic_and_floor_division() -> void:
	assert_eq(total("(1d6 + 2) * 2", [3]), 10)
	assert_eq(total("2 + 3 * 4", []), 14, "* before +")
	assert_eq(total("(2 + 3) * 4", []), 20)
	assert_eq(total("7 / 2", []), 3, "/ rounds down")
	assert_eq(total("1d10 / 2", [5]), 2)
	assert_eq(total("-7 / 2", []), -4, "rounds down, not toward zero")
	assert_eq(total("10 - 2 - 3", []), 5, "left to right")
	assert_eq(total("2 × 3 ÷ 2", []), 3, "× and ÷ work too")
	assert_eq(DiceRoller.floor_div(-1, 3), -1)
	assert_eq(DiceRoller.floor_div(6, 3), 2)
	var r := DiceRoller.new(ScriptedDiceSource.new([1])).roll("10 / (1d4 - 1)")
	assert_err(r, &"divide_by_zero")


func test_labels() -> void:
	var o := roll("2d6[fire] + 1d8[radiant] + 3", [3, 5, 7])
	assert_eq(int(o["total"]), 18)
	assert_eq(o["labels"], {"fire": 8, "radiant": 7, "": 3})
	assert_eq(String(o["text"]), "2d6 fire (3, 5) + 1d8 radiant (7) + 3 = 18")
	assert_eq(String((o["groups"] as Array)[0]["label"]), "fire")
	var neg := roll("1d20 + 5[Dex] - 1[cursed]", [10])
	assert_eq(neg["labels"], {"": 10, "Dex": 5, "cursed": -1})
	assert_eq(roll("1d20", [3])["labels"], {}, "no labels, no label totals")
	assert_eq(total("(1d6+1)[cold] * 2", [2]), 6)


func test_round_trip_text() -> void:
	for text: String in ["4d6kh3", "2d20kl1 + 5", "1d6r<=2ro3", "3d6!>5min2max5", "2d6[fire] + 1d8[radiant]", "(1d6 + 2) * 2", "-1d4", "1d6!"]:
		var first := DiceNotation.parse(text)
		assert_ok(first, text)
		var canon := DiceNotation.to_text(first.value)
		var again := DiceNotation.parse(canon)
		assert_ok(again, canon)
		assert_eq(DiceNotation.to_text(again.value), canon, "canonical text is stable for " + text)
	assert_eq(DiceNotation.to_text(DiceNotation.parse("d20+2").value), "1d20 + 2")


func test_critical_doubling_and_advantage_transform() -> void:
	var tree: Dictionary = DiceNotation.parse("1d8 + 2d6[fire] + 3").value
	assert_eq(DiceNotation.to_text(DiceNotation.double_dice(tree)), "2d8 + 4d6[fire] + 3")
	var d20: Dictionary = DiceNotation.parse("1d20 + 1d4").value
	assert_eq(DiceNotation.to_text(DiceNotation.with_advantage(d20, 1)), "2d20kh1 + 1d4")
	assert_eq(DiceNotation.to_text(DiceNotation.with_advantage(d20, -1)), "2d20kl1 + 1d4")
	assert_eq(DiceNotation.to_text(DiceNotation.with_advantage(d20, 0)), "1d20 + 1d4")


func test_plain_english_errors_point_at_the_problem() -> void:
	var cases := {
		"": &"empty",
		"   ": &"empty",
		"4d6x3": &"bad_option",
		"2d": &"no_sides",
		"d": &"no_sides",
		"2d6 +": &"ends_early",
		"(1d6 + 2": &"unclosed",
		"1d6)": &"unopened",
		"0d6": &"no_dice",
		"1d0": &"no_sides",
		"4d6kh5": &"keep_too_many",
		"4d6dl4": &"drop_too_many",
		"4d6kh0": &"keep_zero",
		"1d6r<7": &"reroll_forever",
		"1d6r7": &"reroll_never",
		"1d6!>0": &"explode_forever",
		"1d1!": &"explode_forever",
		"1d6!>6": &"explode_never",
		"1d6!!": &"no_compounding",
		"1d20min21": &"min_too_high",
		"1d20min10max5": &"min_above_max",
		"2d6[fire": &"unclosed_label",
		"fireball": &"unknown_word",
		"2d20adv": &"adv_needs_one_die",
		"4d6kh3dl1": &"two_keeps",
		"1d6 2d6": &"unexpected",
		"1d6 @ 2": &"unexpected",
		"9999999999": &"too_big",
		"1d6r": &"needs_number",
		"()": &"empty_brackets",
		"[fire]2d6": &"label_first",
		"1000d6": &"too_many_dice",
		"1d20000": &"too_many_sides",
	}
	for text: String in cases:
		var r := DiceNotation.parse(text)
		assert_err(r, cases[text], "\"%s\"" % text)
	var bad := DiceNotation.parse("4d6x3")
	assert_has(bad.message, "4d6»x«3", "the message marks the problem")
	assert_has(bad.message, "kh3", "and suggests what to write")
	assert_eq(int(bad.details["pos"]), 3)
	var unclosed := DiceNotation.parse("2 + (1d6 + 2")
	assert_eq(int(unclosed.details["pos"]), 4, "points at the bracket that's never closed")
	assert_false(DiceNotation.parse("1d6 +").message.contains("Error"), "no programmer words")


func test_limits_stop_runaway_rolls() -> void:
	var r := DiceRoller.new(ScriptedDiceSource.new([2, 2, 2, 2, 2, 2])).roll("500d2!")
	assert_true(r.ok or r.code == &"too_many_dice", "a huge exploding roll either finishes or stops politely")
	var big := DiceRoller.new(SeededDiceSource.new(1)).roll("999999999 * 999999999 * 999999999")
	assert_err(big, &"too_big")
