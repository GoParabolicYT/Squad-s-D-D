extends "res://tests/framework/test_case.gd"
## The main menu says which build it is, right after the version: its About caption shows AppInfo.summary(),
## which carries BuildInfo.label() from the stamp the publish cycle writes. A copy run from the project shows
## only the version.


## The About caption under the table tip.
func _about(menu: MainMenu) -> String:
	for l: Node in menu.find_children("*", "Label", true, false):
		var t := (l as Label).text
		if t.begins_with("No accounts"):
			return t
	return ""


func test_a_published_build_shows_its_build_next_to_the_version() -> void:
	var stamped := FileAccess.file_exists(BuildInfo.PATH)  # a real stamp (a publish copy) is never touched
	if not stamped:
		var f := FileAccess.open(BuildInfo.PATH, FileAccess.WRITE)
		assert_not_null(f, "res:// is writable in a project copy")
		if f == null:
			return
		f.store_string(JSON.stringify({"version": "0.10.0", "build": "2026-12-06 06:47", "commit": "a1b2c3d"}))
		f.close()
	var menu := MainMenu.new()
	var text := _about(menu)
	var line := AppInfo.summary()  # read while the stamp is there
	if not stamped:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(BuildInfo.PATH))
		assert_true(line.contains("build 2026-12-06 06:47 (a1b2c3d)"), line)
	assert_true(text.ends_with("\n" + line), "the caption ends with the version line: " + text)
	assert_true(line.begins_with("Lantern %s build " % AppInfo.version()), "the build sits right after the version: " + line)
	assert_eq(text.count("build "), 1, "shown once")
	menu.free()


func test_a_project_copy_shows_only_the_version() -> void:
	if FileAccess.file_exists(BuildInfo.PATH):
		return  # a stamped copy: the test above covers it
	var menu := MainMenu.new()
	var text := _about(menu)
	assert_true(text.ends_with("\n" + AppInfo.summary()), text)
	assert_false(text.contains("build"), text)
	menu.free()
