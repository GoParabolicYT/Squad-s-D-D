extends TestCase
## Result, Ids, JsonUtil, Arith, Breakdown, AtomicFile, AppPaths (Phase 1.5).


# ------------------------------------------------------------------------------------------------ Result

func test_result_success_and_failure() -> void:
	var ok := Result.success(42)
	assert_true(ok.ok)
	assert_eq(ok.value, 42)
	assert_eq(ok.value_or(0), 42)
	var bad := Result.fail(&"nope", "That didn't work.", {"why": "test"})
	assert_true(bad.is_err())
	assert_eq(bad.code, &"nope")
	assert_eq(bad.message, "That didn't work.")
	assert_eq(bad.value_or(7), 7)
	assert_eq(bad.details["why"], "test")


# ------------------------------------------------------------------------------------------------ Ids

func test_ids_have_prefix_length_and_alphabet() -> void:
	var id := Ids.make("evt_")
	assert_true(id.begins_with("evt_"))
	assert_eq(id.length(), 4 + Ids.BODY_LENGTH)
	assert_true(Ids.is_valid(id, "evt_"))
	assert_false(Ids.is_valid("evt_hello", "evt_"))
	assert_false(Ids.is_valid(id, "cmd_"))


func test_ids_are_unique_and_sort_in_creation_order() -> void:
	var made: Array[String] = []
	for i in range(2000):  # many share a millisecond: the counter keeps them ordered
		made.append(Ids.make())
	var sorted := made.duplicate()
	sorted.sort()
	assert_eq(sorted, made, "string order should equal creation order")
	var unique := {}
	for id in made:
		unique[id] = true
	assert_eq(unique.size(), made.size(), "every id should be unique")


func test_ids_encode_is_pure_and_time_decodes() -> void:
	var rand := PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
	var a := Ids.encode(1733400000000, rand)
	assert_eq(a, Ids.encode(1733400000000, rand))
	assert_eq(Ids.time_of(a), 1733400000000)
	assert_eq(Ids.time_of("x_" + a), 1733400000000, "prefixes are ignored")
	assert_true(Ids.encode(1733400000001, rand) > a, "later time sorts later")
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	assert_true(absi(Ids.time_of(Ids.make()) - now) < 5000)


# ------------------------------------------------------------------------------------------------ JsonUtil

func test_json_restores_whole_numbers_to_ints() -> void:
	var r := JsonUtil.parse('{"level": 3, "hp": 12.5, "list": [1, 2.0, 2.5], "nested": {"ac": 17}}')
	assert_ok(r)
	var d: Dictionary = r.value
	assert_eq(d["level"], 3)
	assert_eq(d["hp"], 12.5)
	assert_eq(d["list"], [1, 2, 2.5])
	assert_eq(d["nested"]["ac"], 17)


func test_json_keeps_huge_numbers_as_floats_and_reports_bad_json() -> void:
	var r := JsonUtil.parse('{"big": 1e300}')
	assert_eq(typeof(r.value["big"]), TYPE_FLOAT)
	var bad := JsonUtil.parse('{"oops": }')
	assert_err(bad, &"json_invalid")
	assert_has(bad.message, "line 1")
	assert_err(JsonUtil.parse_object("[1, 2]"), &"json_not_object")


func test_json_stringify_is_stable() -> void:
	var a := JsonUtil.stringify({"b": 1, "a": {"d": 2, "c": 3}})
	var b := JsonUtil.stringify({"a": {"c": 3, "d": 2}, "b": 1})
	assert_eq(a, b, "key order must not change the text")
	assert_eq(JsonUtil.round_trip({"x": 1.0}), {"x": 1})


# ------------------------------------------------------------------------------------------------ Arith

func test_arith_evaluates_sums() -> void:
	assert_eq(Arith.evaluate("=12+3").value, 15)
	assert_eq(Arith.evaluate("12 + 3 * 2").value, 18, "* binds tighter than +")
	assert_eq(Arith.evaluate("(12 + 3) * 2").value, 30)
	assert_eq(Arith.evaluate("-4").value, -4)
	assert_eq(Arith.evaluate("10 - -2").value, 12)
	assert_eq(Arith.evaluate("7.5/2").value, 3.75)
	assert_eq(Arith.evaluate("3 x 4").value, 12)
	assert_eq(Arith.evaluate("3×4").value, 12)
	assert_eq(Arith.evaluate("  = 8  ").value, 8)


func test_arith_rejects_bad_input_in_plain_english() -> void:
	assert_err(Arith.evaluate(""), &"empty")
	assert_err(Arith.evaluate("1/0"), &"divide_by_zero")
	assert_err(Arith.evaluate("(1+2"), &"unclosed")
	assert_err(Arith.evaluate("2+"), &"expected_number")
	assert_err(Arith.evaluate("OS.kill(1)"), &"expected_number", "never runs code")
	assert_err(Arith.evaluate("1 2"), &"unexpected")
	assert_err(Arith.evaluate("((((((((((((((((((1))))))))))))))))))"), &"too_deep")


# ------------------------------------------------------------------------------------------------ Breakdown

func test_breakdown_explains_itself() -> void:
	var ac := Breakdown.new("AC").add("base", 10).add("Dex", 3).add("shield", 2).add("Defense style", 2)
	assert_eq(ac.total(), 17)
	assert_eq(ac.explain(), "AC 17 = 10 base + 3 Dex + 2 shield + 2 Defense style")
	var penalty := Breakdown.new("Speed").add("base", 30).add("heavy armour", -10)
	assert_eq(penalty.explain(), "Speed 20 = 30 base - 10 heavy armour")
	var copy := Breakdown.from_dict(JsonUtil.round_trip(ac.to_dict()))
	assert_eq(copy.explain(), ac.explain())


# ------------------------------------------------------------------------------------------------ AtomicFile

func test_atomic_file_replaces_and_leaves_no_temp() -> void:
	var path := AppPaths.root() + "unit/atomic.json"
	assert_ok(AtomicFile.write_json(path, {"v": 1}))
	assert_ok(AtomicFile.write_json(path, {"v": 2}))
	assert_eq(JsonUtil.read_file(path).value, {"v": 2})
	assert_false(AtomicFile.has_interrupted_write(path))
	DirAccess.remove_absolute(path)


func test_atomic_file_reports_impossible_paths() -> void:
	var blocker := AppPaths.root() + "unit/blocker"
	assert_ok(AtomicFile.write_text(blocker, "a file where a folder should be"))
	var r := AtomicFile.write_text(blocker + "/x.txt", "x")
	assert_false(r.ok)
	assert_true(r.message.length() > 10, "explains what went wrong")
	DirAccess.remove_absolute(blocker)


func test_json_error_lines_count_from_one() -> void:
	var r := JsonUtil.parse("{\n\"a\": 1,\n\"b\": }")
	assert_has(r.message, "line 3")


# ------------------------------------------------------------------------------------------------ AppPaths

func test_tests_run_in_their_own_profile() -> void:
	# "test", or "test-<copy>" when tools/dev/mirror_test.sh gives each private copy its own (QA-025).
	var p := AppPaths.profile()
	assert_true(p == "test" or p.begins_with("test-"), "tests use a test profile, got '%s'" % p)
	assert_eq(AppPaths.root(), "user://profiles/%s/" % p)
	assert_eq(AppPaths._clean("../../Evil Name!"), "evilname")
