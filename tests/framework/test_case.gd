class_name TestCase
extends RefCounted
## Base class for tests (docs/adr/0003-in-house-test-runner.md).
##
## Every method named `test_*` is one test, run in declaration order with `before_each` / `after_each`
## around it. Assertions record a failure and carry on, so one run shows every problem in a test. Tests may
## `await` (for frames or signals). A test also fails if it logs any engine or script error.

var tree: SceneTree  # set by the runner: for tests that need nodes or frames
var expected_errors := 0  # errors a test deliberately causes (see expect_errors); reset for each test
var _failures: Array[String] = []


func before_each() -> void:
	pass


func after_each() -> void:
	pass


func fail(message: String) -> void:
	_failures.append(message + _where())


func assert_true(condition: bool, message: String = "") -> void:
	if not condition:
		fail(_msg(message, "expected true"))


func assert_false(condition: bool, message: String = "") -> void:
	if condition:
		fail(_msg(message, "expected false"))


## Equal values. Strict about int vs float, because JSON round trips make that a real bug (3 vs 3.0).
func assert_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	var numeric_mismatch := (typeof(actual) == TYPE_INT and typeof(expected) == TYPE_FLOAT) or (typeof(actual) == TYPE_FLOAT and typeof(expected) == TYPE_INT)
	if numeric_mismatch or not _same(actual, expected):
		fail(_msg(message, "expected %s but got %s" % [_show(expected), _show(actual)]))


func assert_ne(actual: Variant, unexpected: Variant, message: String = "") -> void:
	if _same(actual, unexpected):
		fail(_msg(message, "expected anything but %s" % _show(unexpected)))


func assert_almost(actual: float, expected: float, epsilon: float = 1e-6, message: String = "") -> void:
	if absf(actual - expected) > epsilon:
		fail(_msg(message, "expected %f ± %f but got %f" % [expected, epsilon, actual]))


func assert_ok(r: Result, message: String = "") -> void:
	if r == null:
		fail(_msg(message, "expected a Result but got null"))
	elif not r.ok:
		fail(_msg(message, "expected success but got %s: %s" % [r.code, r.message]))


func assert_err(r: Result, code: StringName = &"", message: String = "") -> void:
	if r == null:
		fail(_msg(message, "expected a failed Result but got null"))
	elif r.ok:
		fail(_msg(message, "expected failure%s but it succeeded with %s" % [(" (%s)" % code) if code != &"" else "", _show(r.value)]))
	elif code != &"" and r.code != code:
		fail(_msg(message, "expected error %s but got %s: %s" % [code, r.code, r.message]))


func assert_has(container: Variant, item: Variant, message: String = "") -> void:
	var found := false
	if container is Array:
		found = (container as Array).has(item)
	elif container is Dictionary:
		found = (container as Dictionary).has(item)
	elif container is String:
		found = (container as String).contains(String(item))
	elif container is PackedStringArray:
		found = (container as PackedStringArray).has(String(item))
	if not found:
		fail(_msg(message, "expected %s to contain %s" % [_show(container), _show(item)]))


func assert_null(value: Variant, message: String = "") -> void:
	if value != null:
		fail(_msg(message, "expected null but got %s" % _show(value)))


func assert_not_null(value: Variant, message: String = "") -> void:
	if value == null:
		fail(_msg(message, "expected a value but got null"))


## Runs `fn`, which must make the engine log exactly `count` errors (a guard doing its job), and returns
## what `fn` returned. Those errors don't fail the test; any others still do.
func expect_errors(fn: Callable, count: int = 1) -> Variant:
	var seen := _ErrorTally.new()
	OS.add_logger(seen)
	var out: Variant = fn.call()
	OS.remove_logger(seen)
	if seen.errors != count:
		fail("expected %d logged error(s), got %d" % [count, seen.errors])
	expected_errors += seen.errors
	return out


## Waits `n` frames (for UI tests).
func wait_frames(n: int = 1) -> void:
	for i in range(n):
		await tree.process_frame


func _same(a: Variant, b: Variant) -> bool:
	if typeof(a) in [TYPE_STRING, TYPE_STRING_NAME] and typeof(b) in [TYPE_STRING, TYPE_STRING_NAME]:
		return String(a) == String(b)
	if typeof(a) != typeof(b) and not (typeof(a) in [TYPE_INT, TYPE_FLOAT] and typeof(b) in [TYPE_INT, TYPE_FLOAT]):
		return false
	return a == b


func _show(v: Variant) -> String:
	match typeof(v):
		TYPE_STRING:
			return "\"%s\"" % v
		TYPE_STRING_NAME:
			return "&\"%s\"" % v
		TYPE_INT:
			return "%d (int)" % v
		TYPE_FLOAT:
			return "%s (float)" % str(v)
		TYPE_NIL:
			return "null"
	var text := str(v)
	return text if text.length() <= 300 else text.left(300) + "…"


func _msg(custom: String, detail: String) -> String:
	return detail if custom.is_empty() else "%s: %s" % [custom, detail]


## " (test_x.gd:42)": the first stack frame inside a test file, when backtraces are available.
func _where() -> String:
	if not Engine.has_method("capture_script_backtraces"):
		return ""
	var traces: Array = Engine.call("capture_script_backtraces", false)
	for t: Variant in traces:
		var bt: ScriptBacktrace = t
		for i in range(bt.get_frame_count()):
			var file := bt.get_frame_file(i)
			if file.begins_with("res://tests/") and not file.begins_with("res://tests/framework/"):
				return " (%s:%d)" % [file.get_file(), bt.get_frame_line(i)]
	return ""


class _ErrorTally:
	extends Logger
	var errors := 0
	var _mutex := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, _code: String, _rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != Logger.ERROR_TYPE_WARNING:
			_mutex.lock()
			errors += 1
			_mutex.unlock()
