extends TestCase
## The formula engine (Phase 4.4): parsing, references, functions, dice terms and plain-English errors.

const REFS := {"str": {"score": 16, "mod": 3}, "dex.mod": 2, "con.mod": -1, "prof": 3, "level": 5, "rogue.level": 7, "raging": true}


func test_plain_arithmetic_and_rounding_down() -> void:
	assert_eq(Formula.evaluate("2 + 3 * 4").value, 14)
	assert_eq(Formula.evaluate("(2 + 3) * 4").value, 20)
	assert_eq(Formula.evaluate("-4 + 10").value, 6)
	assert_eq(Formula.evaluate("7 / 2").value, 3, "5e rounds down")
	assert_eq(Formula.evaluate("2 x 3").value, 6, "x means times")


func test_references_flat_and_nested() -> void:
	assert_eq(Formula.evaluate("@str.mod + @prof", REFS).value, 6)
	assert_eq(Formula.evaluate("@str", REFS).value, 3, "@str alone is the modifier")
	assert_eq(Formula.evaluate("@str.score", REFS).value, 16)
	assert_eq(Formula.evaluate("@dex.mod", REFS).value, 2)
	assert_eq(Formula.evaluate("@raging * 2", REFS).value, 2, "booleans count as 1")
	var r := Formula.evaluate("@wis.mod", REFS)
	assert_err(r, &"unknown_reference")
	assert_has(r.message, "@wis.mod")
	assert_eq(Formula.references("1d8 + @str.mod + @prof + @str.mod"), PackedStringArray(["str.mod", "prof"]))


func test_functions() -> void:
	assert_eq(Formula.evaluate("max(1, @con.mod)", REFS).value, 1)
	assert_eq(Formula.evaluate("min(5, 3, 9)").value, 3)
	assert_eq(Formula.evaluate("floor(@level / 2)", REFS).value, 2)
	assert_eq(Formula.evaluate("ceil(@level / 2)", REFS).value, 3)
	assert_eq(Formula.evaluate("abs(-4)").value, 4)
	assert_eq(Formula.evaluate("round(2.5)").value, 3)
	assert_err(Formula.evaluate("max()"), &"bad_arguments")
	assert_err(Formula.evaluate("floor(1, 2)"), &"bad_arguments")
	assert_err(Formula.evaluate("system(1)"), &"unknown_function")


func test_dice_stay_symbolic() -> void:
	var r := Formula.resolve("1d8 + @str.mod + @prof", REFS)
	assert_ok(r)
	var res: Dictionary = r.value
	assert_false(res["deterministic"])
	assert_eq((res["dice"] as Array).size(), 1)
	var d: Dictionary = res["dice"][0]
	assert_eq(d["count"], 1)
	assert_eq(d["sides"], 8)
	assert_eq(res["constant"], 6)
	assert_eq(res["text"], "1d8 + 6")
	var labels: Array[String] = []
	for f: Dictionary in res["flat"]:
		labels.append(String(f["label"]))
	assert_eq(labels, ["Str", "proficiency"] as Array[String], "flat terms keep their labels for breakdowns")
	assert_err(Formula.evaluate("1d8 + 2"), &"has_dice")


func test_dice_forms() -> void:
	assert_eq(Formula.resolve("d20").value["text"], "1d20")
	assert_eq(Formula.resolve("d%").value["dice"][0]["sides"], 100)
	assert_eq(Formula.resolve("4d6kh3").value["text"], "4d6kh3")
	assert_eq(Formula.resolve("2d6 + 1d4 - 1").value["text"], "2d6 + 1d4 - 1")
	assert_eq(Formula.resolve("10 - 1d4").value["text"], "-1d4 + 10")
	var sneak := Formula.resolve("(ceil(@rogue.level / 2))d6", REFS)
	assert_ok(sneak)
	assert_eq(sneak.value["text"], "4d6", "a bracket before d is the dice count")
	assert_eq(Formula.resolve("(0)d6 + 2").value["text"], "2", "zero dice drop out")


func test_errors_are_plain_english() -> void:
	var r := Formula.parse("2d")
	assert_err(r, &"missing_die_size")
	assert_eq(r.message, "The formula '2d' is missing a die size.")
	assert_eq(Formula.problem("2d"), "is missing a die size")
	assert_eq(Formula.problem("1d6 + 2"), "")
	assert_err(Formula.parse(""), &"empty")
	assert_err(Formula.parse("1d6 +"), &"ends_early")
	assert_err(Formula.parse("(1 + 2"), &"unclosed")
	assert_err(Formula.parse("1 + 2)"), &"unexpected")
	assert_err(Formula.parse("1d0"), &"bad_die_size")
	assert_err(Formula.parse("2 $ 3"), &"unexpected")
	assert_err(Formula.resolve("2 * 1d6"), &"dice_inside")
	assert_err(Formula.resolve("max(1d4, 2)"), &"dice_inside")
	assert_err(Formula.resolve("5000d6"), &"too_many_dice")
	assert_err(Formula.evaluate("1 / 0"), &"divide_by_zero")


func test_never_runs_code() -> void:
	# Text that Godot's Expression would execute is just a refused formula here.
	for bad: String in ["OS.get_name()", "print(1)", "load(\"res://x\")", "@str.mod; quit()"]:
		assert_false(Formula.parse(bad).ok, bad)


func test_average_bounds_and_crits() -> void:
	var r: Dictionary = Formula.resolve("2d6 + 3").value
	assert_almost(Formula.average(r), 10.0)
	assert_eq(Formula.bounds(r), [5, 15] as Array[int])
	assert_eq(Formula.printed_average("15d10 + 75").value, 157, "stat blocks round the average down")
	assert_almost(Formula.average(Formula.resolve("4d6kh3").value), 12.2446, 0.001)
	var crit := Formula.scale_dice(Formula.resolve("3d6 + 4").value, 2)
	assert_eq(crit["text"], "6d6 + 4", "a critical hit doubles the dice, not the modifier")
