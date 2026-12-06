extends Node
## Design check for the character screens (Phase 5): boots the real app at 1366x768, fills a local table with
## the sample character and two party starters, and saves a PNG of every builder step, every sheet tab (DM and
## player), the HUD, the "my stats" panel, the party list and the level-up and rest dialogs.
##   tools/dev/mirror_test.sh <name> --scene=res://ui/screens/sheet/preview/sheet_preview.tscn -- --shot=<absolute dir> [--only=<prefix>]

var app: App
var out := ""
var only := ""
var link: SheetLink
var s: CharacterSession
var sample := ""


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			out = a.trim_prefix("--shot=")
		elif a.begins_with("--only="):
			only = a.trim_prefix("--only=")
	if out.is_empty():
		out = OS.get_user_data_dir() + "/sheet_preview"
	DirAccess.make_dir_recursive_absolute(out)
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(1366, 768)
	# the app goes straight under the root window, as in the real game: a plain Node in between would stop
	# the theme from reaching the screens
	app = load("res://ui/app.tscn").instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await _frames(30)
	_hide_toasts()
	app.router.register(&"characters", func() -> Screen: return CharactersScreen.new())
	app.router.register(&"sheet", func() -> Screen: return CharacterSheetScreen.new())
	app.router.register(&"builder", func() -> Screen: return BuilderScreen.new())
	_fill_table()
	await _tour()
	get_tree().quit(0)


func _fill_table() -> void:
	s = CharacterSession.new("dm", CommandContext.DM)
	link = SheetLink.new()
	link.use_session(s)
	var r := CharacterIO.load_sample("sera_vale")
	sample = Ids.make("chr_")
	s.send(CharacterModule.CREATE, {"record": r.value, "new_id": sample, "owner": "ana"})
	for st: String in ["brisky", "greythorn"]:
		var sr := CharacterIO.load_starter(st)
		s.send(CharacterModule.CREATE, {"record": sr.value, "new_id": Ids.make("chr_"), "owner": "ben" if st == "brisky" else ""})
	s.send(CharacterModule.HP_DAMAGE, {"id": sample, "amount": 9, "type": "slashing"})
	s.send(CharacterModule.CONDITION_ADD, {"id": sample, "condition": "poisoned", "source": "spider bite"})
	s.send(CharacterModule.LOCK, {"id": sample, "group": "inventory", "locked": true, "reason": "Shopping waits until you reach town."})


func _tour() -> void:
	await _shot("characters", &"characters", {"link": link})
	var tabs: Array = SheetKit.layout().get("tabs", [])
	for t: Variant in tabs:
		var tid := String((t as Dictionary)["id"])
		await _shot("sheet_dm_" + tid, &"sheet", {"id": sample, "link": link, "tab": tid})
	var ana := SheetLink.new()
	ana.use_session(s)
	ana.actor = "ana"
	ana.role = CommandContext.PLAYER
	ana.sender = func(type: StringName, payload: Dictionary) -> Result: return s.send_as("ana", CommandContext.PLAYER, type, payload)
	for tid: String in ["main", "inventory", "spells"]:
		await _shot("sheet_player_" + tid, &"sheet", {"id": sample, "link": ana, "tab": tid})
	await _hud_shot(ana)
	for step: String in ["species", "class", "abilities", "skills", "equipment", "details", "appearance", "review"]:
		var draft := {"species": "dwarf", "subspecies": "hill_dwarf", "class": "fighter", "background": "acolyte", "name": "Dorn Ashbeard",
			"ability_method": "point_buy" if step == "abilities" else "standard_array"}
		if step != "abilities":
			draft["abilities"] = CharacterBuilder.suggested_scores("fighter")
		await _shot("builder_" + step, &"builder", {"link": link, "mode": "guided", "step": step, "draft": draft})
	await _shot("builder_quick_species", &"builder", {"link": link, "mode": "quick"})
	await _dialog_shots()


func _shot(name: String, route: StringName, params: Dictionary) -> void:
	if not only.is_empty() and not name.begins_with(only):
		return
	Bus.replace(route, params)
	await _frames(24)
	_save(name)
	if OS.get_cmdline_user_args().has("--widths"):
		_widths(get_tree().root, 0)
		for n: Node in get_tree().root.find_children("*", "Label", true, false):
			var l := n as Label
			if l.theme_type_variation in [&"H2", &"H3", &"Banner"]:
				print("  label '", l.text.left(20), "' var=", l.theme_type_variation, " size=", l.get_theme_font_size(&"font_size"), " theme=", get_tree().root.theme != null)


## Prints every control wider than the window (debugging layout overflow).
func _widths(n: Node, depth: int) -> void:
	for c in n.get_children():
		if c is Control and (c as Control).is_visible_in_tree():
			var w := (c as Control).get_combined_minimum_size().x
			if w > 1300.0 or (depth < 14 and w > 420.0 and c is Container):
				print("  ".repeat(mini(depth, 20)), c.name, " ", c.get_class(), " min=", int(w))
		_widths(c, depth + 1)


func _save(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [out, name])
	print("[preview] ", name)


func _hud_shot(ana: SheetLink) -> void:
	if not only.is_empty() and not "hud".begins_with(only) and not only.begins_with("hud"):
		return
	Bus.go(&"characters", {"link": ana})
	await _frames(10)
	var layer := Control.new()
	layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	app.add_child(layer)
	var hud := CharacterHud.new()
	hud.setup(ana, sample)
	hud.anchor_top = 1.0
	hud.anchor_bottom = 1.0
	hud.offset_left = 16
	hud.offset_bottom = -16
	hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	layer.add_child(hud)
	var panel := MyStatsPanel.new()
	panel.setup(ana, sample)
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -620
	panel.offset_top = 64
	panel.offset_right = -12
	panel.offset_bottom = -12
	layer.add_child(panel)
	await _frames(24)
	_save("hud_and_my_stats")
	if OS.get_cmdline_user_args().has("--widths"):
		_widths(panel, 0)
	layer.queue_free()
	await _frames(2)


func _dialog_shots() -> void:
	if not only.is_empty() and not only.begins_with("dialog"):
		return
	Bus.go(&"sheet", {"id": sample, "link": link})
	await _frames(20)
	var lv := LevelUpDialog.new()
	lv.setup(link, sample)
	lv.open()
	await _frames(20)
	_save("dialog_level_up")
	lv.close()
	await _frames(10)
	var rest := RestDialog.new()
	rest.setup(link, sample, "short_rest")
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


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
