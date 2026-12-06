extends TestCase
## Phase 10 release: the build stamp publish_cycle.sh writes into an exported game (BuildInfo). Every stamp
## here is a temporary file the test writes.

var tmp := ""


func before_each() -> void:
	tmp = "user://test_tmp/%s/" % Ids.make("bi_").to_lower()
	DirAccess.make_dir_recursive_absolute(tmp)


func after_each() -> void:
	FileTree.remove(tmp)


func test_a_stamped_build_says_which_build_it_is() -> void:
	var path := _stamp('{"version": "0.1.0", "build": "2026-12-06 04:28", "commit": "a1b2c3d"}')
	assert_eq(BuildInfo.read(path), {"version": "0.1.0", "build": "2026-12-06 04:28", "commit": "a1b2c3d"})
	assert_eq(BuildInfo.build(path), "2026-12-06 04:28")
	assert_eq(BuildInfo.commit(path), "a1b2c3d")
	assert_eq(BuildInfo.label(path), "build 2026-12-06 04:28 (a1b2c3d)")
	assert_eq(BuildInfo.label(_stamp('{"version": "0.1.0", "build": "2026-12-06 04:28", "commit": ""}')), "build 2026-12-06 04:28")


func test_no_stamp_or_a_bad_one_says_nothing() -> void:
	assert_eq(BuildInfo.read(tmp + "none.json"), {})
	assert_eq(BuildInfo.build(tmp + "none.json"), "", "a copy run from the project")
	assert_eq(BuildInfo.label(tmp + "none.json"), "")
	assert_eq(BuildInfo.read(_stamp("not json")), {})
	assert_eq(BuildInfo.read(_stamp("[1, 2]")), {})
	assert_eq(BuildInfo.build(_stamp('{"build": 42}')), "", "only text counts")


func test_whatever_is_in_the_stamp_is_cleaned() -> void:
	var odd := _stamp('{"build": "  2026-12-06\\n<b>04:28</b>; rm -rf ' + "x".repeat(80) + '", "commit": "a1\\tb2"}')
	var b := BuildInfo.build(odd)
	assert_true(b.length() <= BuildInfo.MAX_LENGTH, "short")
	assert_false(b.contains("<") or b.contains(";") or b.contains("\n"), "plain characters only: " + b)
	assert_true(b.begins_with("2026-12-06"))
	assert_eq(BuildInfo.commit(odd), "a1b2")


func _stamp(text: String) -> String:
	var path := tmp + "%s.json" % Ids.make("s_").to_lower()
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	return path
