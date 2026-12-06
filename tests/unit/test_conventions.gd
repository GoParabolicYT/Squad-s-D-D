extends TestCase
## House rules that a compiler can't check (docs/CODING_STANDARDS.md, docs/adr/).

const SOURCE_DIRS := ["res://core", "res://services", "res://ui"]


func test_no_script_type_checks_its_own_class() -> void:
	# ADR 0006: in Godot 4.7.2 this leaks the script (and its neighbours) at exit.
	var found := PackedStringArray()
	for path in _scripts():
		var text := FileAccess.get_file_as_string(path)
		var name_match := RegEx.create_from_string("(?m)^class_name (\\w+)").search(text)
		if name_match == null:
			continue
		var cls := name_match.get_string(1)
		var bad := RegEx.create_from_string("\\b(as|is)\\s+%s\\b|(Array|Dictionary)\\[[^\\]]*\\b%s\\b|var\\s+\\w+\\s*:\\s*%s\\s*=" % [cls, cls, cls])
		var line_no := 0
		for line in text.split("\n"):
			line_no += 1
			var code := line.get_slice("#", 0)
			if bad.search(code) != null:
				found.append("%s:%d" % [path, line_no])
	assert_eq(found, PackedStringArray(), "self type checks (see docs/adr/0006-no-self-type-checks.md)")


func test_no_static_factory_in_a_script_that_extends_a_script_class() -> void:
	# ADR 0006, second follow-up: a script that extends another *script* class (ConfirmDialog extends Modal,
	# PlaceholderScreen extends Screen) and builds its own class in a static function leaks a whole cluster
	# of scripts at exit once enough of the app is compiled with it. Put the factory in a helper script
	# (ui/widgets/confirm.gd). Scripts extending a built-in class (Result, Command) are unaffected.
	var builtin := RegEx.create_from_string("(?m)^extends\\s+([A-Z]\\w*)")
	var found := PackedStringArray()
	for path in _scripts():
		var text := FileAccess.get_file_as_string(path)
		var name_match := RegEx.create_from_string("(?m)^class_name (\\w+)").search(text)
		var base_match := builtin.search(text)
		if name_match == null or base_match == null or ClassDB.class_exists(base_match.get_string(1)):
			continue
		var cls := name_match.get_string(1)
		var in_static := false
		var line_no := 0
		for line in text.split("\n"):
			line_no += 1
			if line.begins_with("static func "):
				in_static = true
			elif line.begins_with("func ") or (not line.is_empty() and not line.begins_with("\t") and not line.begins_with("#")):
				in_static = false
			if in_static and line.get_slice("#", 0).contains(cls + ".new("):
				found.append("%s:%d" % [path, line_no])
	assert_eq(found, PackedStringArray(), "static self-factories in scripts that extend a script class (see docs/adr/0006-no-self-type-checks.md)")


func test_core_stays_free_of_nodes_and_autoloads() -> void:
	# CODING_STANDARDS: core/ is pure logic, so it runs in tests, on the host and on clients alike.
	var forbidden := RegEx.create_from_string("\\b(Log|Bus|Settings|Store|Net)\\.|extends\\s+(Node|Control|CanvasItem)|get_tree\\(")
	var found := PackedStringArray()
	for path in _scripts():
		if not path.begins_with("res://core"):
			continue
		var line_no := 0
		for line in FileAccess.get_file_as_string(path).split("\n"):
			line_no += 1
			var code := line.get_slice("#", 0)
			if not code.strip_edges().begins_with("##") and forbidden.search(code) != null:
				found.append("%s:%d" % [path, line_no])
	assert_eq(found, PackedStringArray(), "core/ uses no autoloads, nodes or the scene tree")


func _scripts() -> PackedStringArray:
	var out := PackedStringArray()
	for dir: String in SOURCE_DIRS:
		_collect(dir, out)
	return out


func _collect(dir: String, out: PackedStringArray) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for sub in DirAccess.get_directories_at(dir):
		_collect(dir.path_join(sub), out)
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
