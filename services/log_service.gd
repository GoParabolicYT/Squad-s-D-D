class_name LogService
extends Node
## Autoload `Log`. Keeps everything Lantern and Godot print in a ring buffer for the F3 overlay and
## "Copy diagnostics", and leaves a marker file while running so the next launch can tell that Lantern
## closed unexpectedly. Godot also writes each run to user://logs/ (file logging is on by default).

const CAPACITY := LogBuffer.CAPACITY
const MARKER_FILE := "running.lock"

var previous_crash := false     # the last run didn't close normally
var previous_crash_info := ""   # when it started and which version, for the notice
var buffer := LogBuffer.new()
var started_msec := buffer.started_msec
var ready_msec := 0  # milliseconds from launch until the main menu was on screen (cold-start time)

var _capture: _Capture


func _enter_tree() -> void:
	_capture = _Capture.new()
	_capture.buffer = buffer
	OS.add_logger(_capture)
	_check_marker()


func _exit_tree() -> void:
	OS.remove_logger(_capture)
	_remove_marker()


func info(text: String) -> void:
	buffer.add("info", text)
	_echo(text, false)


func warn(text: String) -> void:
	buffer.add("warn", text)
	_echo("WARNING: " + text, false)


## A problem Lantern handled (and told the person about). Bugs should use push_error instead.
func error(text: String) -> void:
	buffer.add("error", text)
	_echo("ERROR: " + text, true)


func total() -> int:
	return buffer.total()


## Oldest first. `limit` keeps only the newest entries.
func entries(limit: int = CAPACITY) -> Array[Dictionary]:
	return buffer.entries(limit)


func count(level: String) -> int:
	return buffer.count(level)


## A report to paste into a bug report. Home-folder paths are replaced with ~ so it's safe to share.
func diagnostics_text(extra: Dictionary = {}) -> String:
	var lines := PackedStringArray()
	lines.append(AppInfo.summary())
	lines.append("OS: %s %s · %s · %d threads" % [OS.get_name(), OS.get_version(), OS.get_processor_name(), OS.get_processor_count()])
	lines.append("GPU: %s · %s · %s" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_api_version(), ProjectSettings.get_setting("rendering/renderer/rendering_method", "")])
	var screen := DisplayServer.window_get_current_screen()
	lines.append("Screen: %s @ %d dpi · window %s" % [DisplayServer.screen_get_size(screen), DisplayServer.screen_get_dpi(screen), DisplayServer.window_get_size()])
	lines.append("Running for %s · %d fps · %.0f MB in use" % [_duration((Time.get_ticks_msec() - started_msec) / 1000), Engine.get_frames_per_second(), Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])
	if previous_crash:
		lines.append("The previous run closed unexpectedly (%s)." % previous_crash_info)
	for key: String in extra:
		lines.append("%s: %s" % [key, str(extra[key])])
	lines.append("Log folder: %s" % ProjectSettings.globalize_path("user://logs"))
	lines.append("")
	lines.append("Recent log (%d warnings, %d errors):" % [count("warn"), count("error")])
	for e in entries(200):
		lines.append("%8.1fs %-5s %s" % [int(e["ms"]) / 1000.0, e["level"], e["text"]])
	return scrub("\n".join(lines))


## Replaces the home folder (which holds the Windows user name) with ~.
static func scrub(text: String) -> String:
	for home: String in [OS.get_environment("USERPROFILE"), OS.get_environment("HOME")]:
		if not home.is_empty():
			text = text.replace(home, "~").replace(home.replace("\\", "/"), "~")
	return text


func _echo(text: String, as_error: bool) -> void:
	buffer.quiet = true
	if as_error:
		printerr(text)
	else:
		print(text)
	buffer.quiet = false


func _marker_path() -> String:
	return AppPaths.root() + MARKER_FILE


func _check_marker() -> void:
	var path := _marker_path()
	if FileAccess.file_exists(path):
		var info := JsonUtil.read_file(path)
		var d: Dictionary = info.value if info.ok and info.value is Dictionary else {}
		# A run stopped from the Godot editor's Stop button isn't a crash.
		previous_crash = not bool(d.get("debugger", false))
		previous_crash_info = "started %s, version %s" % [d.get("started", "?"), d.get("version", "?")]
	AtomicFile.write_json(_marker_path(), {"started": Time.get_datetime_string_from_system(false, true), "version": AppInfo.version(), "debugger": EngineDebugger.is_active()})


func _remove_marker() -> void:
	if FileAccess.file_exists(_marker_path()):
		DirAccess.remove_absolute(_marker_path())


static func _duration(seconds: int) -> String:
	if seconds < 60:
		return "%ds" % seconds
	if seconds < 3600:
		return "%dm %02ds" % [seconds / 60, seconds % 60]
	return "%dh %02dm" % [seconds / 3600, (seconds % 3600) / 60]


## Hears everything the engine prints or reports. May be called from any thread. It holds the buffer,
## not the service: no reference cycle, and no `as LogService` check (docs/adr/0006-no-self-type-checks.md).
class _Capture:
	extends Logger
	var buffer: LogBuffer

	func _log_message(message: String, error: bool) -> void:
		if not buffer.quiet:
			buffer.add("error" if error else "info", message)

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		var what := rationale if not rationale.is_empty() else code
		var level := "warn" if error_type == Logger.ERROR_TYPE_WARNING else "error"
		buffer.add(level, "%s (%s:%d in %s)" % [what, file.get_file(), line, function])
