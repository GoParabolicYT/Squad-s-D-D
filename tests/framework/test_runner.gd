extends Node
## Runs every tests/**/test_*.gd and quits with exit code 0 (all passed) or 1.
##
##   Godot --headless --path . res://tests/run_tests.tscn -- --profile=test [--filter=<text>]
##
## Use tools/test.ps1, which also refreshes imports first. Any engine or script error logged while a test
## runs fails that test, even when its assertions pass (caught through Godot's Logger).

const TEST_ROOT := "res://tests/"

var _errors := _ErrorCounter.new()
var _passed := 0
var _failed := 0
var _failure_lines: Array[String] = []


func _ready() -> void:
	StateStore.strict_default = true  # every store a test makes refuses handlers that change the state themselves
	OS.add_logger(_errors)
	await get_tree().process_frame  # let autoloads finish their first frame
	var filter := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--filter="):
			filter = arg.substr("--filter=".length())
	var started := Time.get_ticks_msec()
	var files := _find_tests(TEST_ROOT)
	print("Lantern tests: %d files%s" % [files.size(), (" (filter: %s)" % filter) if filter else ""])
	for path in files:
		await _run_file(path, filter)
	var ms := Time.get_ticks_msec() - started
	print("")
	for line in _failure_lines:
		print(line)
	print("%s  %d passed, %d failed  (%d ms)" % ["PASSED" if _failed == 0 else "FAILED", _passed, _failed, ms])
	OS.remove_logger(_errors)
	get_tree().quit(0 if _failed == 0 else 1)


func _run_file(path: String, filter: String) -> void:
	var errors_before := _errors.count
	var script: Script = load(path)
	if script == null or not script.can_instantiate() or _errors.count > errors_before:
		_record_fail(path.get_file(), "(load)", ["the script doesn't compile: %s" % _errors.last])
		return
	var instance: Object = script.new()
	if not (instance is TestCase):
		return  # helpers and fixtures live beside tests without being tests
	var case: TestCase = instance
	case.tree = get_tree()
	var seen := {}
	for m: Dictionary in script.get_script_method_list():
		var method_name: String = m["name"]
		if not method_name.begins_with("test_") or seen.has(method_name):
			continue
		seen[method_name] = true
		if filter and not _matches(path.get_file() + "::" + method_name, filter):
			continue
		case._failures.clear()
		case.expected_errors = 0
		var before := _errors.count
		await case.before_each()
		await case.call(method_name)
		await case.after_each()
		var problems: Array[String] = case._failures.duplicate()
		var unexpected := _errors.count - before - case.expected_errors
		if unexpected > 0:
			problems.append("logged %d engine/script error(s), last: %s" % [unexpected, _errors.last])
		if problems.is_empty():
			_passed += 1
		else:
			_record_fail(path.get_file(), method_name, problems)


## True when `test_id` ("file.gd::test_x") contains the filter, or any one of its "|"-separated parts
## (--filter=test_store|test_lobby.gd runs both files).
static func _matches(test_id: String, filter: String) -> bool:
	for part: String in filter.split("|", false):
		if test_id.contains(part):
			return true
	return false


func _record_fail(file: String, test: String, problems: Array[String]) -> void:
	_failed += 1
	_failure_lines.append("FAIL  %s :: %s" % [file, test])
	for p in problems:
		_failure_lines.append("      - " + p)
	print("FAIL  %s :: %s" % [file, test])


func _find_tests(dir: String) -> Array[String]:
	var out: Array[String] = []
	for sub in DirAccess.get_directories_at(dir):
		if sub != "framework":
			out.append_array(_find_tests(dir.path_join(sub)))
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("test_") and f.ends_with(".gd"):
			out.append(dir.path_join(f))
	out.sort()
	return out


## Counts errors (not warnings) from anywhere in the engine. Loggers can be called from other threads.
class _ErrorCounter:
	extends Logger
	var count := 0
	var last := ""
	var _mutex := Mutex.new()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		if file.contains("rendering/dummy/"):
			return  # headless runs use Godot's stand-in renderer, which keeps no materials and errors on per-instance shader queries the real renderer answers
		_mutex.lock()
		count += 1
		last = "%s (%s:%d)" % [rationale if not rationale.is_empty() else code, file.get_file(), line]
		_mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass
