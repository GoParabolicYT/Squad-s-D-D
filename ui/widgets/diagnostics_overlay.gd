class_name DiagnosticsOverlay
extends Control
## F3: what Lantern is doing right now, plus "Copy diagnostics" for bug reports (paths scrubbed).
##
## Frame times are shown as the median and the worst of the last 2 seconds: one long frame is what you
## feel, and an average hides it.

const REFRESH := 0.25
const WINDOW := 120  # frames kept for the median / worst

var _panel: PanelContainer
var _text: Label
var _frames := PackedFloat32Array()
var _since_refresh := 0.0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"Sunken"
	_panel.position = Vector2(UiTokens.SPACE_4, UiTokens.SPACE_4)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.modulate = Color(1, 1, 1, 0.94)
	add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_panel.add_child(column)
	var heading := Label.new()
	heading.text = "Diagnostics"
	heading.theme_type_variation = &"H3"
	column.add_child(heading)
	_text = Label.new()
	_text.theme_type_variation = &"Mono"
	column.add_child(_text)
	var row := HBoxContainer.new()
	column.add_child(row)
	var copy := Button.new()
	copy.text = "Copy diagnostics"
	copy.tooltip_text = "Copies a report for a bug report. Your Windows user name is removed from it."
	copy.pressed.connect(copy_report)
	row.add_child(copy)
	var folder := Button.new()
	folder.text = "Open log folder"
	folder.pressed.connect(func() -> void: OS.shell_open(ProjectSettings.globalize_path(AppPaths.logs_dir())))
	row.add_child(folder)
	var hint := Label.new()
	hint.text = "%s hides this" % Settings.shortcut_text("input/diagnostics")
	hint.theme_type_variation = &"Caption"
	column.add_child(hint)
	set_process(false)


func toggle() -> void:
	set_shown(not visible)


func set_shown(on: bool) -> void:
	visible = on
	_frames.clear()
	set_process(on)
	if on:
		refresh()


func copy_report() -> void:
	Clipboard.copy(Log.diagnostics_text({"Network": Net.stats(), "Started in": "%d ms" % Log.ready_msec}))
	Bus.toast("Diagnostics copied. Paste them into your bug report.", Bus.SUCCESS)


func _process(delta: float) -> void:
	_frames.append(delta * 1000.0)
	if _frames.size() > WINDOW:
		_frames.remove_at(0)
	_since_refresh += delta
	if _since_refresh >= REFRESH:
		_since_refresh = 0.0
		refresh()


func refresh() -> void:
	_text.text = "\n".join(lines())


## The overlay's text, one line per topic (tests read it).
func lines() -> PackedStringArray:
	var out := PackedStringArray()
	var sorted := _frames.duplicate()
	sorted.sort()
	var median := sorted[sorted.size() >> 1] if not sorted.is_empty() else 0.0
	var worst := sorted[sorted.size() - 1] if not sorted.is_empty() else 0.0
	out.append("%d fps · frame %.1f ms median · %.1f ms worst (2 s)" % [Engine.get_frames_per_second(), median, worst])
	out.append("%d draw calls · %d nodes · %d objects · %.0f MB" % [
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		Performance.get_monitor(Performance.OBJECT_COUNT),
		Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
	])
	var net := Net.stats()
	if bool(net.get("hosting", false)):
		out.append("Hosting on this PC · %d connected · %d events (%d/s)" % [net.get("peers", 0), net.get("events", 0), net.get("events_per_second", 0)])
		out.append("Sent %d messages (%.1f KB) · received %d (%.1f KB)" % [net.get("messages_sent", 0), float(net.get("bytes_sent", 0)) / 1024.0, net.get("messages_received", 0), float(net.get("bytes_received", 0)) / 1024.0])
		out.append("Commands: %d run · %d refused" % [net.get("commands_run", 0), net.get("commands_refused", 0)])
	else:
		out.append("Not hosting or joined")
	out.append("Log: %d warnings · %d errors" % [Log.count("warn"), Log.count("error")])
	out.append("Started in %d ms · %s" % [Log.ready_msec, AppInfo.summary()])
	return out
