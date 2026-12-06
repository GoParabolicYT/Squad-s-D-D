extends Node
## The tabletop demo (Phase 7): the sample dungeon with the party, on this PC only (no network).
##
##   Godot --path . res://game/table/demo/table_demo.tscn                       (play: you're the DM)
##   ... -- --render <absolute folder> [--quality low|medium|high|ultra]         (screenshots + fps, then quit)
##   ... -- --as p_brisky                                                        (play as a player)
## Screenshots: top-down tactical, angled diorama, ground-level close-up of the minis, a player's fogged
## view, and the movement/template tools. FPS is measured in the angled view with vsync off.


var store: StateStore
var link: TableLink
var view: TableView
var hud: CanvasLayer
var toolbar: Control
var toast: Label
var _toast_left := 0.0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var quality := _arg(args, "--quality", "")
	if not quality.is_empty():
		TableQuality.override_tier = quality
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	var start := {"format": 1}
	TableModule.initial(start)
	store = StateStore.new(reg, start)
	var painter := DungeonPainter.new()
	add_child(painter)
	painter.paint(SampleDungeon.IMAGE)
	var result: Array = await painter.painted
	var path := String(result[0])
	for c in SampleDungeon.commands(path):
		var r := store.dispatch(Command.create(StringName(c["type"]), c["payload"], "dm"), CommandContext.new("dm", CommandContext.DM, 1000))
		if not r.ok:
			push_error("Sample dungeon: %s" % r.message)
	var who := _arg(args, "--as", "dm")
	link = TableLink.local(store, who, CommandContext.DM if who == "dm" else CommandContext.PLAYER)
	view = TableView.new()
	view.name = "Table"
	add_child(view)
	view.provide_texture(path, result[1] as Texture2D)
	view.message.connect(_on_message)
	view.bind(link)
	_build_hud()
	var out := _arg(args, "--render", "")
	if not out.is_empty():
		await _render_all(out)
		get_tree().quit()


static func _arg(args: PackedStringArray, key: String, fallback: String) -> String:
	for i in args.size():
		if args[i] == key and i + 1 < args.size():
			return args[i + 1]
		if args[i].begins_with(key + "="):
			return args[i].substr(key.length() + 1)
	return fallback


func _build_hud() -> void:
	hud = CanvasLayer.new()
	add_child(hud)
	var bar := PanelContainer.new()
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	bar.position.y = 12
	hud.add_child(bar)
	var script: GDScript = load("res://ui/screens/table/table_toolbar.gd") if ResourceLoader.exists("res://ui/screens/table/table_toolbar.gd") else null
	if script != null:
		toolbar = script.new()
		bar.add_child(toolbar)
		toolbar.call("attach", view)
	toast = Label.new()
	toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	toast.position.y -= 60
	toast.add_theme_font_size_override("font_size", 18)
	toast.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	toast.add_theme_constant_override("outline_size", 6)
	hud.add_child(toast)


func _on_message(text: String, _kind: StringName) -> void:
	toast.text = text
	_toast_left = 4.0


func _process(delta: float) -> void:
	if _toast_left > 0.0:
		_toast_left -= delta
		if _toast_left <= 0.0:
			toast.text = ""


# ------------------------------------------------------------------------------------------------ renders

func _shot(dir: String, file: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(dir.path_join(file))
	print("[table demo] wrote ", file)


func _settle(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _cam(target_cells: Vector2, yaw: float, pitch: float, dist: float) -> void:
	var cam := view.camera
	cam.set_tactical(false)
	cam.set_photo(false)
	cam.target = view.world_of(target_cells)
	cam.yaw = yaw
	cam.pitch = pitch
	cam.distance = dist
	cam.snap_now()


func _measure_fps(seconds: float) -> Dictionary:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var cap := Engine.max_fps
	Engine.max_fps = 0
	await _settle(0.5)
	var frames := 0
	var worst := 0.0
	var t0 := Time.get_ticks_usec()
	var last := t0
	while Time.get_ticks_usec() - t0 < int(seconds * 1e6):
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		worst = maxf(worst, float(now - last) / 1000.0)
		last = now
		frames += 1
	var fps := frames / (float(Time.get_ticks_usec() - t0) / 1e6)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	Engine.max_fps = cap
	return {"fps": fps, "worst_ms": worst}


func _render_all(out: String) -> void:
	DirAccess.make_dir_recursive_absolute(out)
	if toolbar != null:
		toolbar.visible = false
	await _settle(2.0)
	# 1. angled diorama of the hall and the crypt
	_cam(Vector2(12.5, 7.5), 18.0, -44.0, 26.0)
	await _settle(1.2)
	await _shot(out, "01_diorama.png")
	var perf := await _measure_fps(4.0)
	print("[table demo] fps (%s, angled diorama, %dx%d): %.1f avg, worst frame %.1f ms" % [TableQuality.current(), get_viewport().get_visible_rect().size.x, get_viewport().get_visible_rect().size.y, float(perf["fps"]), float(perf["worst_ms"])])
	# 2. top-down tactical
	view.camera.set_tactical(true)
	view.camera.frame_rect(view.board.world_rect)
	view.camera.distance *= 1.12
	view.camera.snap_now()
	await _settle(1.0)
	await _shot(out, "02_top_down.png")
	# 3. ground-level close-up of the minis
	_cam(Vector2(6.0, 6.6), 24.0, -11.0, 7.2)
	view.camera.set_photo(true)
	view.camera.snap_now()
	await _settle(1.2)
	await _shot(out, "03_minis_closeup.png")
	view.camera.set_photo(false)
	# 3b. each party miniature, front on at eye level, others hidden (to check poses: arms, hands, feet)
	for id: String in ["avander", "itachi", "greythorn", "brisky"]:
		await _pose_shot(out, id)
	# 4. a player's view: Brisky opens the hall door and steps into the corridor
	var brisky := TableLink.local(store, "p_brisky", CommandContext.PLAYER)
	_report(brisky.request(WallModule.DOOR_TOGGLE, {"map": SampleDungeon.MAP_ID, "id": "hall_door"}))
	_report(brisky.request(TokenModule.MOVE, {"map": SampleDungeon.MAP_ID, "id": "brisky", "path": [[9.5, 6.5], [12.5, 6.5]]}))
	brisky.detach()
	await _settle(2.5)
	view.set_view_as("p_brisky")
	_cam(Vector2(11.0, 7.0), 10.0, -50.0, 24.0)
	await _settle(1.5)
	await _shot(out, "04_fog_player_view.png")
	view.set_view_as("")
	# 5. the tools: a move preview with a waypoint and a fireball template over the crypt
	_cam(Vector2(9.0, 6.5), -12.0, -50.0, 19.0)
	await _settle(1.0)
	view.select(["avander"] as Array[String])
	view.controller._dragging_token = "avander"
	view.controller._waypoints = [Vector2(7.5, 9.5)] as Array[Vector2]
	view.controller._preview_drag(Vector2(9.5, 4.5))
	view.controller.template_shape = "sphere"
	view.controller._template_origin = Vector2(6, 4)
	view.controller._preview_template(Vector2(8.6, 4.0))
	await _settle(0.6)
	await _shot(out, "05_move_and_template.png")
	view.controller.cancel()
	view.select([] as Array[String])
	# 7. the scene builder: a few props placed through table commands, one more in hand (the ghost)
	_cam(Vector2(6.0, 7.0), 30.0, -38.0, 13.0)
	for p: Array in [["table", Vector2(6.0, 9.6), 0.0], ["chair", Vector2(5.3, 9.0), 180.0], ["chair", Vector2(6.7, 10.2), 0.0], ["candelabra", Vector2(8.6, 9.7), 0.0], ["bookshelf", Vector2(8.6, 3.3), 0.0]]:
		view.request(PropModule.CREATE, {"map": SampleDungeon.MAP_ID, "prop": PropBuilder.record(String(p[0]), p[1] as Vector2, float(p[2]))})
	view.controller.pick_prop("campfire")
	var ghost := PropBuilder.record("campfire", Vector2(3.5, 9.5))
	view.props.show_ghost("campfire", ghost)
	view.controller.select_prop("hall_barrels")
	await _settle(1.2)
	await _shot(out, "07_scene_builder.png")
	view.controller.pick_prop("")
	view.controller.set_tool(TableController.SELECT)
	var file := FileAccess.open(out.path_join("fps.txt"), FileAccess.WRITE)
	if file != null:
		file.store_line("tier=%s fps=%.1f worst_ms=%.1f size=%s" % [TableQuality.current(), float(perf["fps"]), float(perf["worst_ms"]), str(get_viewport().get_visible_rect().size)])


func _pose_shot(out: String, id: String) -> void:
	var tv: TokenView = view.tokens.get(id, null)
	if tv == null:
		return
	for other: String in view.tokens:
		(view.tokens[other] as TokenView).visible = other == id
	var cam := view.camera
	cam.set_tactical(false)
	cam.set_photo(true)
	cam.target = tv.position + Vector3(0, tv.height_m * 0.55, 0)
	cam.yaw = rad_to_deg(tv.figure.rotation.y) + 20.0
	cam.pitch = -6.0
	cam.distance = 2.4 + tv.height_m
	cam.snap_now()
	await _settle(0.8)
	await _shot(out, "06_pose_%s.png" % id)
	cam.set_photo(false)
	for other: String in view.tokens:
		(view.tokens[other] as TokenView).visible = true


func _report(r: Result) -> void:
	if not r.ok:
		print("[table demo] refused: ", r.message)
