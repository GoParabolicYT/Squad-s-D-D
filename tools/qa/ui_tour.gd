extends Node
## QA: opens every screen of the real app at each window size, saves a PNG of each, and prints
## OFFSCREEN / TEXT_OVERFLOW / BUTTON_TEXT_CLIPPED for anything that does not fit.
## Env: SHOT_DIR (output folder), SHOT_SIZES (e.g. "1366x768,1920x1080,3840x2160"), SHOT_UI_SCALES (e.g. "1.0,1.5": the interface size, 100 % and
## 150 %; the glitch sweep of phase 12). Run via tools/qa/run_qa.ps1 (-Sizes, -UiScales).
## SHOT_FOCUS=1 also prints FOCUS_GAP for every visible, enabled control that Tab never reaches from where focus is.

const SCREENS: Array[StringName] = [&"menu", &"table", &"join", &"settings", &"characters", &"content"]
## Screens reached another way (_visit): Host setup; Settings at its Controls tab (the key binds) and its Graphics
## tab; then, on a table hosted on this PC over loopback (Net.host_local, nothing leaves the PC), the DM's lobby,
## the DM's live table, and the table's menu (PauseMenu) over it. The table is closed again after each pass.
const MORE_SCREENS: Array[StringName] = [&"host", &"join_box", &"keybinds", &"graphics", &"lobby", &"table_dm", &"pause_dm"]
## Controls that take keyboard focus, for the FOCUS_GAP check.
const FOCUS_KINDS: Array[String] = ["BaseButton", "LineEdit", "TextEdit", "Slider", "SpinBox", "TabBar", "ItemList"]
var app: App


func _ready() -> void:
	app = load("res://ui/app.tscn").instantiate() as App
	# Add the app under the root Window, not under this plain Node: theme inheritance stops at a plain Node, so the
	# app would run unthemed (QA-003: the top bar lost its side padding). Same pattern as tools/dev/screen_tour.gd.
	get_tree().root.add_child.call_deferred(app)
	await _frames(45)
	var out := OS.get_environment("SHOT_DIR")
	DirAccess.make_dir_recursive_absolute(out)
	var sizes := OS.get_environment("SHOT_SIZES").split(",", false)
	if sizes.is_empty():
		sizes = PackedStringArray(["1366x768"])
	var scales := OS.get_environment("SHOT_UI_SCALES").split(",", false)   # interface sizes, e.g. "1.0,1.5" (100 % and 150 %)
	if scales.is_empty():
		scales = PackedStringArray(["1.0"])
	for sz: String in sizes:
		var wh := sz.split("x")
		var win := get_window()
		win.mode = Window.MODE_WINDOWED
		win.size = Vector2i(int(wh[0]), int(wh[1]))
		await _frames(20)
		for sc: String in scales:
			# More than one scale (or one other than 100 %): set the interface size the way the player does (Settings, test profile only).
			var scaled := scales.size() > 1 or sc != "1.0"
			if scaled:
				Settings.set_value("display/ui_scale_auto", false)
				Settings.set_value("display/ui_scale", float(sc))
				await _frames(20)
			var tag_scale := (" x%s" % sc) if scaled else ""
			var file_scale := ("_x%s" % sc) if scaled else ""
			for s: StringName in SCREENS:
				Bus.go(s)
				await _frames(40)
				_audit("%s@%s%s" % [s, sz, tag_scale])
				get_viewport().get_texture().get_image().save_png("%s/%s_%s%s.png" % [out, sz, s, file_scale])
			for s: StringName in MORE_SCREENS:
				_visit(s)
				await _frames(40)
				_audit("%s@%s%s" % [s, sz, tag_scale])
				get_viewport().get_texture().get_image().save_png("%s/%s_%s%s.png" % [out, sz, s, file_scale])
			await _close_table()
	get_tree().quit(0)


## Opens one of MORE_SCREENS.
func _visit(s: StringName) -> void:
	match s:
		&"keybinds":
			Bus.go(&"settings", {"tab": "Controls"})
		&"graphics":
			# Settings is already open (keybinds): going to it again doesn't re-enter it, so pick the tab here.
			var cur := app.router.current()
			var tabs: Variant = cur.get("tabs") if cur != null else null
			if tabs is TabContainer:
				var tc := tabs as TabContainer
				for i in tc.get_tab_count():
					if tc.get_tab_control(i).name == "Graphics":
						tc.current_tab = i
			else:
				Bus.go(&"settings", {"tab": "Graphics"})
		&"join_box":
			Bus.go(&"join")  # again, once the practice table's loading screen (SCREENS) is gone
		&"lobby":
			if Net.seat == null:
				Net.host_local("QA DM")
			Bus.go(&"lobby")
		&"table_dm":
			Bus.go(&"table")
		&"pause_dm":
			var screen := app.router.current()
			var frame: Variant = screen.get("frame") if screen != null else null
			if frame is TableFrame:
				(frame as TableFrame).open_menu()
		_:
			Bus.go(s)


## Closes any dialog and the loopback table, and goes back to the menu, ready for the next size.
func _close_table() -> void:
	for m: Node in get_tree().get_nodes_in_group(Modal.OPEN_GROUP):
		(m as Modal).close(false)
	await _frames(10)
	Net.stop()
	Bus.home()
	await _frames(20)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _audit(tag: String) -> void:
	_walk(app, tag, Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size))
	if OS.get_environment("SHOT_FOCUS") == "1":
		_focus_audit(tag)


## FOCUS_GAP: a visible, enabled control that takes focus but that Tab (ui_focus_next) never reaches from where
## focus is now (or the first such control). Only controls on the same canvas layer as that start are checked,
## so what sits behind an open dialog is not counted, nor anything inside the 3D board's own viewport.
func _focus_audit(tag: String) -> void:
	var all: Array[Control] = []
	_focusables(app, all)
	if all.is_empty():
		return
	var start := get_viewport().gui_get_focus_owner()
	if start == null or not all.has(start):
		start = all[0]
	var layer := start.get_canvas()
	var seen := {}
	var c: Control = start
	for i in all.size() * 2 + 10:
		if c == null or seen.has(c):
			break
		seen[c] = true
		c = c.find_next_valid_focus()
	for f: Control in all:
		if f.get_canvas() == layer and not seen.has(f):
			print("FOCUS_GAP [%s] %s" % [tag, f.get_path()])


func _focusables(n: Node, out: Array[Control]) -> void:
	for c in n.get_children():
		var ctl := c as Control
		if ctl != null:
			if not ctl.is_visible_in_tree():
				continue
			if ctl.get_viewport() == get_viewport() and ctl.focus_mode != Control.FOCUS_NONE and _focus_kind(ctl):
				if not (ctl is BaseButton and (ctl as BaseButton).disabled):
					out.append(ctl)
		_focusables(c, out)


func _focus_kind(ctl: Control) -> bool:
	for k: String in FOCUS_KINDS:
		if ctl.is_class(k):
			return true
	return false


func _walk(n: Node, tag: String, vp: Rect2) -> void:
	for c in n.get_children():
		if c is Control and (c as Control).is_visible_in_tree():
			var ctl := c as Control
			var r := ctl.get_global_rect()
			if r.size.x > 1.0 and r.size.y > 1.0 and not vp.encloses(r.grow(-1.0)) and not (ctl.get_parent() is ScrollContainer):
				print("OFFSCREEN [%s] %s rect=%s" % [tag, ctl.get_path(), r])
			if ctl is Label:
				var l := ctl as Label
				if l.text != "" and l.autowrap_mode == TextServer.AUTOWRAP_OFF and not l.clip_text:
					var w := l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
					if w > l.size.x + 2.0:
						print("TEXT_OVERFLOW [%s] %s text='%s' need=%.0f have=%.0f" % [tag, l.get_path(), l.text.left(40), w, l.size.x])
			elif ctl is Button:
				var b := ctl as Button
				if b.text != "" and not b.clip_text:
					var w2 := b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
					if w2 > b.size.x:
						print("BUTTON_TEXT_CLIPPED [%s] %s text='%s' need=%.0f have=%.0f" % [tag, b.get_path(), b.text.left(40), w2, b.size.x])
		_walk(c, tag, vp)
