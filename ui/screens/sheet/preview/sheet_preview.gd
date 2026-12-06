extends Node
## Design check for the character screens: boots the real app, fills a local table with the generic level-3
## sample heroes (ui/screens/sheet/data/samples, not real PCs) and saves a PNG of the party screen, every tab
## of a full sheet, the XP award dialog, the level-up state and dialog, the side panel, and (with --legacy)
## the builder steps, the HUD and the rest dialog.
##   tools/dev/mirror_test.sh <name> --scene=res://ui/screens/sheet/preview/sheet_preview.tscn -- --shot=<absolute dir> [--size=2560x1440] [--only=<prefix>] [--legacy] [--cards]
## Shots go in <dir>/<width>x<height>/.

const SAMPLES := "res://ui/screens/sheet/data/samples/"

var app: App
var out := ""
var only := ""
var legacy := false
var size := Vector2i(1366, 768)
var link: SheetLink
var s: CharacterSession
var ids: Dictionary = {}  # sample name -> character id


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			out = a.trim_prefix("--shot=")
		elif a.begins_with("--only="):
			only = a.trim_prefix("--only=")
		elif a.begins_with("--size="):
			var parts := a.trim_prefix("--size=").split("x")
			if parts.size() == 2:
				size = Vector2i(int(parts[0]), int(parts[1]))
		elif a == "--legacy":
			legacy = true
	if out.is_empty():
		out = OS.get_user_data_dir() + "/sheet_preview"
	out = "%s/%dx%d" % [out, size.x, size.y]
	DirAccess.make_dir_recursive_absolute(out)
	var w := get_window()
	w.mode = Window.MODE_WINDOWED
	if size.x > 1920:
		w.borderless = true
		w.position = Vector2i.ZERO
	w.size = size
	# the app goes straight under the root window, as in the real game: a plain Node in between would stop
	# the theme from reaching the screens
	app = load("res://ui/app.tscn").instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await _frames(30)
	if Vector2i(get_viewport().get_visible_rect().size) != size:
		print("[preview] note: the window is %s, not %s (the screen may be smaller)" % [get_viewport().get_visible_rect().size, size])
	_hide_toasts()
	app.router.register(&"characters", func() -> Screen: return CharactersScreen.new())
	app.router.register(&"sheet", func() -> Screen: return CharacterSheetScreen.new())
	app.router.register(&"builder", func() -> Screen: return BuilderScreen.new())
	_fill_table()
	await _tour()
	get_tree().quit(0)


func _load(name: String) -> Dictionary:
	var f := FileAccess.open(SAMPLES + name + ".json", FileAccess.READ)
	if f == null:
		push_error("missing sample " + name)
		return {}
	var data: Variant = JSON.parse_string(f.get_as_text())
	return ((data as Dictionary).get("record", {}) as Dictionary) if data is Dictionary else {}


func _fill_table() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	link = SheetLink.new()
	link.use_session(s)
	var owners := {"wren_ashdown": "ana", "dorn_ironmantle": "ben", "mira_quill": "cy", "tamsin_reed": "dee", "brother_aldric": "eli"}
	for n: String in ["wren_ashdown", "dorn_ironmantle", "mira_quill", "tamsin_reed", "brother_aldric"]:
		var id := Ids.make("chr_")
		ids[n] = id
		var r := s.send(CharacterModule.CREATE, {"record": _load(n), "new_id": id, "owner": String(owners[n])})
		if not r.ok:
			push_error("couldn't add %s: %s" % [n, r.message])


func _tour() -> void:
	var wren := String(ids["wren_ashdown"])
	var dorn := String(ids["dorn_ironmantle"])
	await _shot("party", &"characters", {"link": link})
	await _award_shot([wren, dorn])
	for t: Variant in SheetKit.layout().get("tabs", []):
		var tid := String((t as Dictionary)["id"])
		await _shot("sheet_%s" % tid, &"sheet", {"id": wren, "link": link, "tab": tid})
	await _shot("sheet_level_up_ready", &"sheet", {"id": dorn, "link": link, "tab": "overview"})
	await _shot("sheet_xp_ready", &"sheet", {"id": dorn, "link": link, "tab": "xp"})
	await _shot("sheet_downed", &"sheet", {"id": String(ids["tamsin_reed"]), "link": link, "tab": "overview"})
	var ana := _player_link("ana")
	await _shot("player_party", &"characters", {"link": ana})
	await _shot("player_sheet_own", &"sheet", {"id": wren, "link": ana, "tab": "overview"})
	await _shot("player_sheet_other", &"sheet", {"id": dorn, "link": ana, "tab": "overview"})
	await _panel_shot(ana, wren)
	await _level_up_shot(dorn)
	if legacy:
		await _legacy(ana, wren)


func _player_link(actor: String) -> SheetLink:
	var l := SheetLink.new()
	l.use_session(s)
	l.actor = actor
	l.role = CommandContext.PLAYER
	l.sender = func(type: StringName, payload: Dictionary) -> Result: return s.send_as(actor, CommandContext.PLAYER, type, payload)
	return l


func _wanted(name: String) -> bool:
	return only.is_empty() or name.begins_with(only)


func _shot(name: String, route: StringName, params: Dictionary) -> void:
	if not _wanted(name):
		return
	Bus.replace(route, params)
	await _settle()
	_save(name)
	if OS.get_cmdline_user_args().has("--cards"):  # layout debugging: where every card ended up
		for n: Node in get_tree().root.find_children("*", "SheetCard", true, false):
			var c := n as Control
			print("  card %s visible=%s alpha=%.2f at=%s size=%s" % [str(c.get("title")), c.is_visible_in_tree(), c.modulate.a, c.global_position, c.size])


func _save(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out, name])
	print("[preview] ", name)


func _award_shot(pre: Array[String]) -> void:
	if not _wanted("dialog_award_xp"):
		return
	Bus.replace(&"characters", {"link": link})
	await _frames(30)
	var dlg := XpAwardDialog.new()
	dlg.setup(link, pre)
	dlg.open()
	dlg.amount.text = "450"
	dlg.reason.text = "Cleared the flooded crypt"
	dlg.amount.text_changed.emit("450")
	await _settle(0.8)
	_save("dialog_award_xp")
	dlg.close()
	await _frames(10)


func _level_up_shot(id: String) -> void:
	if not _wanted("dialog_level_up"):
		return
	Bus.replace(&"sheet", {"id": id, "link": link})
	await _frames(20)
	var lv := LevelUpDialog.new()
	lv.setup(link, id)
	lv.open()
	await _settle(0.8)
	_save("dialog_level_up")
	lv.close()
	await _frames(10)


## The sheet as the table's side panel, over a stand-in board.
func _panel_shot(l: SheetLink, id: String) -> void:
	if not _wanted("panel"):
		return
	Bus.replace(&"characters", {"link": l})
	await _frames(10)
	var layer := ColorRect.new()
	layer.color = Color("0d1210")
	layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	app.add_child(layer)
	var board := Label.new()
	board.text = "(the table's board)"
	board.set_anchors_preset(Control.PRESET_CENTER)
	board.modulate = Color(1, 1, 1, 0.3)
	layer.add_child(board)
	var panel := SheetPanel.new()
	panel.setup(l, id)
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -SheetPanel.PREFERRED_WIDTH - 12
	panel.offset_top = 12
	panel.offset_right = -12
	panel.offset_bottom = -12
	layer.add_child(panel)
	await _settle()
	_save("panel_overview")
	panel.show_tab("combat")
	await _settle()
	_save("panel_combat")
	layer.queue_free()
	await _frames(2)


func _legacy(ana: SheetLink, id: String) -> void:
	for step: String in ["species", "class", "abilities", "skills", "equipment", "details", "appearance", "review"]:
		var draft := {"species": "dwarf", "subspecies": "hill_dwarf", "class": "fighter", "background": "acolyte", "name": "Dorn Ironmantle",
			"ability_method": "point_buy" if step == "abilities" else "standard_array"}
		if step != "abilities":
			draft["abilities"] = CharacterBuilder.suggested_scores("fighter")
		await _shot("builder_" + step, &"builder", {"link": link, "mode": "guided", "step": step, "draft": draft})
	await _shot("builder_quick_species", &"builder", {"link": link, "mode": "quick"})
	if _wanted("hud"):
		Bus.replace(&"characters", {"link": ana})
		await _frames(10)
		var layer := Control.new()
		layer.set_anchors_preset(Control.PRESET_FULL_RECT)
		layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		app.add_child(layer)
		var hud := CharacterHud.new()
		hud.setup(ana, id)
		hud.anchor_top = 1.0
		hud.anchor_bottom = 1.0
		hud.offset_left = 16
		hud.offset_bottom = -16
		hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
		layer.add_child(hud)
		await _frames(24)
		_save("hud")
		layer.queue_free()
		await _frames(2)
	if _wanted("dialog_rest"):
		var rest := RestDialog.new()
		rest.setup(link, id, "short_rest")
		rest.open()
		await _frames(20)
		_save("dialog_rest")
		rest.close()
		await _frames(5)


## The app's own startup notices (e.g. "didn't close properly" after an earlier killed run) aren't ours.
func _hide_toasts() -> void:
	for n: Node in app.find_children("*", "", true, false):
		var sc: Script = n.get_script() as Script
		if sc != null and sc.get_global_name() == &"ToastLayer":
			(n as CanvasItem).visible = false


## Lets the reveal and the bars finish (by the clock: frame rates differ between screens).
func _settle(seconds: float = 1.6) -> void:
	await _frames(2)
	await get_tree().create_timer(seconds).timeout
	await _frames(2)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
