extends Node
## D2-UI-01 probe: times the DM's fastest path from a cold start to a hosted lobby in the real app, pressing the
## real buttons: main menu ▸ Continue "<campaign>" ▸ Host this table ▸ (the story question, asked once per
## session) ▸ lobby. Prints one HOSTPATH line per step with the machine's time; a person adds the time it takes
## to read and point for each click. Saves a screenshot of each step at 1366x768 and of the lobby at 3840x2160,
## with the same OFFSCREEN / TEXT_OVERFLOW / BUTTON_TEXT_CLIPPED checks as tools/qa/ui_tour.gd.
##
##   tools/dev/mirror_test.sh <mirror> --scene=res://tools/dev/host_path_probe.tscn -- --profile=probe-<anything>
##
## A profile seen for the first time behaves like a DM's first session of the day: no saved table yet, so the
## story question is asked. Running the same profile again the same day skips it, as it would for a real DM.
## Env: SHOT_DIR (folder for the screenshots; none are saved when it's unset).

const STEP_TIMEOUT_MS := 30000
const SMALL := Vector2i(1366, 768)
const LARGE := Vector2i(3840, 2160)
const PROBE_CAMPAIGN := "Probe campaign"
const MIN_ROOM_W := 1280.0  # SettingsSchema.MIN_ROOM: the room every screen is laid out for
const MIN_ROOM_H := 720.0

var app: App
var _clicks := 0
var _shots := ""
var _problems := 0
var _settle_ms := 0  # time spent waiting for layouts to settle before checking them: not part of the path


func _ready() -> void:
	_shots = OS.get_environment("SHOT_DIR")
	if not _shots.is_empty():
		DirAccess.make_dir_recursive_absolute(_shots)
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = SMALL
	var seeded := _seed_campaign()
	print("HOSTPATH engine and services up: %d ms after launch%s" % [Time.get_ticks_msec(), " (made a campaign to continue)" if seeded else ""])
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	# Under the root Window, not this plain Node, so the app gets its theme (QA-003; see tools/qa/ui_tour.gd).
	get_tree().root.add_child.call_deferred(app)
	_run.call_deferred()


func _run() -> void:
	# 1) Cold start: the main menu with its Continue button fully shown.
	if not bool(await _until(func() -> bool: return app.is_inside_tree() and app.booted and app.router.current_id() == &"menu", "the main menu")):
		return
	var cont := await _shown_button("Continue")
	if cont == null:
		return
	var at_menu := Time.get_ticks_msec()
	print("HOSTPATH 1 main menu ready to click: %d ms after launch (\"%s\")" % [at_menu, cont.text])
	await _check("1_menu")
	# 2) Continue: the host setup with its Host button fully shown.
	var t := Time.get_ticks_msec()
	var path_ms := 0  # machine time of the clicks' steps, without the checks
	_press(cont)
	if not bool(await _until(func() -> bool: return app.router.current_id() == &"host", "the host setup")):
		return
	var host := await _shown_button("HostButton")
	if host == null:
		return
	path_ms += Time.get_ticks_msec() - t
	print("HOSTPATH 2 Continue -> host setup ready: %d ms" % (Time.get_ticks_msec() - t))
	await _check("2_host_setup")
	# 3) Host: the lobby, or first the story question (once per session).
	t = Time.get_ticks_msec()
	_press(host)
	if not bool(await _until(func() -> bool: return app.router.current_id() == &"lobby" or _find_shown("HostConfirmed") != null, "the lobby or the story question")):
		return
	if app.router.current_id() != &"lobby":
		var confirm := await _shown_button("HostConfirmed")
		if confirm == null:
			return
		path_ms += Time.get_ticks_msec() - t
		print("HOSTPATH 3a Host -> story question ready: %d ms" % (Time.get_ticks_msec() - t))
		await _check("3a_story_question")
		t = Time.get_ticks_msec()
		_press(confirm)
		if not bool(await _until(func() -> bool: return app.router.current_id() == &"lobby", "the lobby")):
			return
	path_ms += Time.get_ticks_msec() - t
	print("HOSTPATH 3 -> lobby hosted: %d ms" % (Time.get_ticks_msec() - t))
	await _check("4_lobby")
	print("HOSTPATH TOTAL launch to hosted lobby: %.1f s of machine time, %d clicks (%.1f s of it after the menu)" % [(at_menu + path_ms) / 1000.0, _clicks, path_ms / 1000.0])
	# Readable at 4K too.
	get_window().size = LARGE
	await _frames(20)
	await _check("4_lobby_4k")
	print("HOSTPATH DONE problems=%d" % _problems)
	Net.stop()
	get_tree().quit(0 if _problems == 0 else 1)


# ------------------------------------------------------------------------------------------------ helpers

## Makes a campaign when the profile has none that opens, so the menu offers Continue. Returns true if it made one.
func _seed_campaign() -> bool:
	for c: Dictionary in Vault.list_campaigns():
		if String(c.get("problem", "")).is_empty():
			return false
	var r := Vault.create_campaign(PROBE_CAMPAIGN)
	if not r.ok:
		print("HOSTPATH FAIL could not make a campaign: %s" % r.message)
	return r.ok


func _press(b: Button) -> void:
	_clicks += 1
	b.pressed.emit()


## Waits until `cond` holds; on timeout prints a FAIL line, quits and returns false.
func _until(cond: Callable, what: String) -> bool:
	var start := Time.get_ticks_msec()
	while not bool(cond.call()):
		if Time.get_ticks_msec() - start > STEP_TIMEOUT_MS:
			print("HOSTPATH FAIL waited %.0f s for %s" % [STEP_TIMEOUT_MS / 1000.0, what])
			get_tree().quit(2)
			return false
		await get_tree().process_frame
	return true


## The button named `node_name` once it's on screen and fully faded in (a person sees it then), or null.
func _shown_button(node_name: String) -> Button:
	if not bool(await _until(func() -> bool: return _find_shown(node_name) != null and _alpha(_find_shown(node_name)) >= 0.99, "the %s button" % node_name)):
		return null
	return _find_shown(node_name)


func _find_shown(node_name: String) -> Button:
	for n: Node in get_tree().root.find_children(node_name, "Button", true, false):
		var b := n as Button
		if b != null and b.is_visible_in_tree() and not b.disabled:
			return b
	return null


## How opaque a control looks: its own and every parent's modulate alpha.
static func _alpha(c: CanvasItem) -> float:
	var a := c.self_modulate.a
	var n: Node = c
	while n is CanvasItem:
		a *= (n as CanvasItem).modulate.a
		n = n.get_parent()
	return a


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _check(tag: String) -> void:
	var t := Time.get_ticks_msec()
	await _frames(90)  # let entrance zooms and fades finish: the layout is checked as it rests
	_settle_ms += Time.get_ticks_msec() - t
	var size := get_window().size
	var full := "%s_%dx%d" % [tag, size.x, size.y]
	print("HOSTPATH check %s: viewport %s, screen %s" % [full, get_viewport().get_visible_rect().size, app.router.current_id()])
	# The contract, whatever the window: every screen fits SettingsSchema.MIN_ROOM (1280 x 720 interface pixels).
	var screen := app.router.current()
	if screen != null:
		var need := screen.get_combined_minimum_size()
		for k: Node in screen.get_children():
			if k is Control and (k as Control).visible:
				need = need.max((k as Control).get_combined_minimum_size())
		if need.x > MIN_ROOM_W or need.y > MIN_ROOM_H:
			_problem("TOO_BIG [%s] screen %s needs %s, the room is (%.0f, %.0f)" % [full, app.router.current_id(), need, MIN_ROOM_W, MIN_ROOM_H])
			for k: Node in screen.get_children():
				var kc := k as Control
				if kc != null and kc.visible and (kc.get_combined_minimum_size().x > MIN_ROOM_W or kc.get_combined_minimum_size().y > MIN_ROOM_H):
					_explain(kc, 1)
	_walk(get_tree().root, full, Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size))
	if not _shots.is_empty():
		get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_shots, full])


## `in_scroll`: n is inside a ScrollContainer. Content there may reach past the window (that's what scrolling is
## for), so only the scroll itself is held to the window; the text checks still run on everything inside.
func _walk(n: Node, tag: String, vp: Rect2, in_scroll: bool = false) -> void:
	for c in n.get_children():
		if c is Control and (c as Control).is_visible_in_tree():
			var ctl := c as Control
			var r := ctl.get_global_rect()
			if not in_scroll and r.size.x > 1.0 and r.size.y > 1.0 and not vp.encloses(r.grow(-1.0)):
				_problem("OFFSCREEN [%s] %s rect=%s" % [tag, ctl.get_path(), r])
				_explain(ctl, 1)
				continue  # its children are off with it
			if ctl is Label:
				var l := ctl as Label
				if l.text != "" and l.autowrap_mode == TextServer.AUTOWRAP_OFF and not l.clip_text:
					var w := l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
					if w > l.size.x + 2.0:
						_problem("TEXT_OVERFLOW [%s] %s text='%s' need=%.0f have=%.0f" % [tag, l.get_path(), l.text.left(40), w, l.size.x])
			elif ctl is Button:
				var b := ctl as Button
				if b.text != "" and not b.clip_text:
					var w2 := b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
					if w2 > b.size.x:
						_problem("BUTTON_TEXT_CLIPPED [%s] %s text='%s' need=%.0f have=%.0f" % [tag, b.get_path(), b.text.left(40), w2, b.size.x])
		_walk(c, tag, vp, in_scroll or c is ScrollContainer)


## Why a control is too big: its minimum size, then the children that make most of it, down to the culprits
## (a control whose own minimum is the problem, not its children's). Sizes are interface pixels, as MIN_ROOM.
func _explain(c: Control, depth: int) -> void:
	var m := c.get_combined_minimum_size()
	var kids: Array[Control] = []
	for k: Node in c.get_children():
		if k is Control and (k as Control).visible:
			kids.append(k as Control)
	kids.sort_custom(func(a: Control, b: Control) -> bool: return a.get_combined_minimum_size().x + a.get_combined_minimum_size().y > b.get_combined_minimum_size().x + b.get_combined_minimum_size().y)
	var own := "" if c.custom_minimum_size == Vector2.ZERO else " custom_minimum_size=%s" % c.custom_minimum_size
	var text := ""
	if c is Label:
		text = " text='%s'" % (c as Label).text.left(50)
	elif c is Button:
		text = " text='%s'" % (c as Button).text.left(50)
	print("HOSTPATH   %s%s %s min=(%.0f, %.0f)%s%s" % ["  ".repeat(depth), c.name, c.get_class(), m.x, m.y, own, text])
	if depth >= 9:
		return
	for k: Control in kids.slice(0, 4):
		var km := k.get_combined_minimum_size()
		if km.x >= MIN_ROOM_W * 0.25 or km.y >= MIN_ROOM_H * 0.25:
			_explain(k, depth + 1)


func _problem(line: String) -> void:
	_problems += 1
	print("HOSTPATH " + line)
