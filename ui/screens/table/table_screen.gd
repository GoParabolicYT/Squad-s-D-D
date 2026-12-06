class_name TableScreen
extends Screen
## The 3D tabletop screen (Phase 7): the diorama in a SubViewport, the tool palette, token actions, and for
## the DM the map list, "view as", requests to answer and the scene builder.
##
## At a real table it reads the seat's copy of the state (Store.seat) and sends through Store, so the host
## checks every command. With no table open, or before the table module is registered in core/modules.gd,
## it runs a practice table on this PC with the sample dungeon. While the lobby's phase is "prep", players
## see the map shrouded with a calm note ("The DM is setting the scene…") and can still use chat and their
## sheets; the DM keeps building. The phase comes from Net's lobby view, or from `set_phase()`.

const PREP_TEXT := "The DM is setting the scene…"

var view: TableView
var link: TableLink
var toolbar: TableToolbar
var viewport: SubViewport
var hud: Control
var tool_holder: Control
var context_panel: PanelContainer
var context_box: VBoxContainer
var dm_panel: PanelContainer
var dm_box: VBoxContainer
var requests_box: VBoxContainer
var palette_panel: PanelContainer
var palette: PropPalette
var prep_veil: PanelContainer
var prep_note: Label
var toast: Label
var practice := false
var _local_store: StateStore
var _toast_left := 0.0
var _seen_sig := ""
## Puts the scenic loading screen between places (game/interiors/space_director.gd): the view builds the
## director's shown map, which only moves once the loading screen covers the swap.
var director: SpaceDirector
var _portal := ""   # the portal whose panel is open ("" = none)


func _init() -> void:
	super()
	var box := SubViewportContainer.new()
	box.name = "Board"
	box.stretch = true
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(box)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.handle_input_locally = true
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	box.add_child(viewport)
	view = TableView.new()
	view.name = "Table"
	viewport.add_child(view)
	hud = Control.new()
	hud.name = "Hud"
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hud)
	_build_tool_holder()
	_build_context()
	_build_dm_panel()
	_build_palette()
	_build_prep_veil()
	toast = Label.new()
	toast.theme_type_variation = &"H3"
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast.offset_top = -96
	toast.offset_bottom = -60
	toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	toast.add_theme_constant_override("outline_size", 6)
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(toast)


func on_enter() -> void:
	view.message.connect(_on_message)
	view.selection_changed.connect(_on_selection)
	view.map_changed.connect(_on_map_changed)
	link = _make_link()
	director = SpaceDirector.new()
	director.name = "SpaceDirector"
	add_child(director)
	director.watch(link, TableInteriors.my_hero(Net.seat.lobby if Net.seat != null else {}, link.is_dm))
	view.map_source = director.shown_map
	director.swap.connect(_on_swap)
	view.bind(link)
	link.changed.connect(_on_state_changed)
	toolbar.attach(view)
	palette.attach(view)
	view.controller.tool_changed.connect(_on_tool_changed)
	view.controller.portal_selected.connect(_on_portal_selected)
	if Net.seat != null:
		Net.lobby_changed.connect(_on_lobby)
		_on_lobby(Net.seat.lobby)
	_refresh_dm_panel()
	_on_selection([] as Array[String])


func on_exit() -> void:
	if Net.lobby_changed.is_connected(_on_lobby):
		Net.lobby_changed.disconnect(_on_lobby)
	toolbar.detach()
	palette.detach()
	view.map_source = Callable()
	if director != null:
		director.queue_free()
		director = null
	view.unbind()
	if link != null:
		link.detach()
		link = null


func handle_back() -> bool:
	if not view.selected.is_empty():
		view.select([] as Array[String])
		return true
	# Esc with nothing selected: the table's menu (the frame's PauseMenu), not straight out of the table.
	if tool_holder != null and tool_holder.has_method(&"open_menu"):
		tool_holder.call(&"open_menu")
		return true
	return false


## The lobby phase from any provider: "prep" shrouds the map for players.
func set_phase(phase: String, note: String = "") -> void:
	var prep := phase == "prep"
	view.set_prep(prep)
	prep_veil.visible = view.shrouded()
	prep_note.text = note
	prep_note.visible = not note.is_empty()


# ------------------------------------------------------------------------------------------------ linking

func _make_link() -> TableLink:
	var seat := Store.seat
	if seat != null and Store.registry.has_command(TableModule.MAP_CREATE):
		practice = false
		var sender := func(type: StringName, payload: Dictionary) -> Result:
			if type == StateStore.UNDO:
				return Store.undo()
			if type == StateStore.REDO:
				return Store.redo()
			return Store.request(type, payload)
		return TableLink.remote(seat.store, seat.actor, seat.is_dm(), sender)
	# a practice table on this PC: the sample dungeon, you as the DM
	practice = true
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	InteriorModule.register(reg)
	var start := {"format": 1}
	TableModule.initial(start)
	InteriorModule.initial(start)
	_local_store = StateStore.new(reg, start)
	for c: Dictionary in SampleDungeon.commands():
		_local_store.dispatch(Command.create(StringName(c["type"]), c["payload"], "dm"), CommandContext.new("dm", CommandContext.DM, 1000))
	return TableLink.local(_local_store, "dm", CommandContext.DM)


func _on_lobby(lobby_view: Dictionary) -> void:
	if director != null and link != null:
		director.hero = TableInteriors.my_hero(lobby_view, link.is_dm)
	set_phase(String(lobby_view.get("phase", "")), String(lobby_view.get("scene_note", "")))


# ------------------------------------------------------------------------------------------------ layout

func _build_tool_holder() -> void:
	toolbar = TableToolbar.new()
	toolbar.name = "Toolbar"
	# Inside the UI shell's frame when it exists (its tool_slot sizes the palette); else a simple bar.
	if ResourceLoader.exists("res://ui/widgets/table_frame.gd"):
		var frame_script: GDScript = load("res://ui/widgets/table_frame.gd")
		var frame: Control = frame_script.new()
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hud.add_child(frame)
		var slot: Variant = frame.get("tool_slot")
		if slot is Control:
			(slot as Control).add_child(toolbar)
			tool_holder = frame
			return
		frame.queue_free()
	var bar := PanelContainer.new()
	bar.name = "ToolBar"
	bar.theme_type_variation = &"HudBar"
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.offset_top = UiTokens.SPACE_3
	bar.add_child(toolbar)
	hud.add_child(bar)
	tool_holder = bar


func _build_context() -> void:
	context_panel = PanelContainer.new()
	context_panel.name = "TokenActions"
	context_panel.theme_type_variation = &"HudTray"
	context_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	context_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	context_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	context_panel.offset_right = -UiTokens.SPACE_4
	context_panel.custom_minimum_size = Vector2(250, 0)
	hud.add_child(context_panel)
	context_box = VBoxContainer.new()
	context_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	context_panel.add_child(context_box)


func _build_dm_panel() -> void:
	dm_panel = PanelContainer.new()
	dm_panel.name = "DmTable"
	dm_panel.theme_type_variation = &"HudTray"
	dm_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
	dm_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	dm_panel.offset_left = UiTokens.SPACE_4
	dm_panel.custom_minimum_size = Vector2(260, 0)
	hud.add_child(dm_panel)
	dm_box = VBoxContainer.new()
	dm_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	dm_panel.add_child(dm_box)


func _build_palette() -> void:
	palette_panel = PanelContainer.new()
	palette_panel.name = "PropPalette"
	palette_panel.theme_type_variation = &"HudTray"
	palette_panel.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	palette_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	palette_panel.offset_right = -UiTokens.SPACE_4
	palette_panel.offset_top = 150
	palette_panel.offset_bottom = -UiTokens.SPACE_4
	palette_panel.custom_minimum_size = Vector2(290, 0)
	palette_panel.visible = false
	hud.add_child(palette_panel)
	palette = PropPalette.new()
	palette_panel.add_child(palette)


func _on_tool_changed(t: StringName) -> void:
	palette_panel.visible = t == TableController.PROP and link != null and link.is_dm
	if palette_panel.visible:
		context_panel.visible = false


func _build_prep_veil() -> void:
	prep_veil = PanelContainer.new()
	prep_veil.name = "PrepVeil"
	prep_veil.theme_type_variation = &"Ornate"
	prep_veil.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	prep_veil.grow_horizontal = Control.GROW_DIRECTION_BOTH
	prep_veil.grow_vertical = Control.GROW_DIRECTION_BOTH
	prep_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prep_veil.visible = false
	hud.add_child(prep_veil)
	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", UiTokens.SPACE_2)
	prep_veil.add_child(col)
	var title := label(PREP_TEXT, &"H2")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	prep_note = label("", &"Muted", true)
	prep_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prep_note.custom_minimum_size = Vector2(420, 0)
	col.add_child(prep_note)
	var hint := label("You can still chat and look through your sheet and inventory.", &"Caption")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(hint)


# ------------------------------------------------------------------------------------------------ DM panel

func _on_state_changed(_path: String) -> void:
	var st := view.state()
	var sig := JsonUtil.stringify([TableData.maps(st).keys(), TableData.root(st).get("requests", {}), TableData.root(st).get("active_map", ""), TableData.settings(st)])
	if sig != _seen_sig:
		_seen_sig = sig
		_refresh_dm_panel.call_deferred()
	if not view.selected.is_empty():
		_on_selection.call_deferred(view.selected)
	elif not _portal.is_empty():
		_show_portal.call_deferred(_portal)


func _refresh_dm_panel() -> void:
	for c in dm_box.get_children():
		c.queue_free()
	dm_panel.visible = link != null and link.is_dm
	if not dm_panel.visible:
		return
	var st := view.state()
	dm_box.add_child(label("Practice table" if practice else "Table", &"Banner"))
	# maps
	var maps := TableData.maps(st)
	var pick := OptionButton.new()
	pick.tooltip_text = "The map everyone sees (unless you put someone on another map)"
	var ids := maps.keys()
	ids.sort()
	var active := String(TableData.root(st).get("active_map", ""))
	for i in ids.size():
		pick.add_item(String((maps[ids[i]] as Dictionary).get("name", ids[i])))
		pick.set_item_metadata(i, String(ids[i]))
		if String(ids[i]) == active:
			pick.select(i)
	pick.item_selected.connect(func(i: int) -> void:
		view.request(TableModule.MAP_ACTIVATE, {"map": String(pick.get_item_metadata(i))}))
	dm_box.add_child(pick)
	var row := HBoxContainer.new()
	row.add_child(button("Import map…", &"FlatButton", _open_import))
	row.add_child(button("Sample dungeon", &"FlatButton", _add_sample))
	dm_box.add_child(row)
	var scene_row := HBoxContainer.new()
	scene_row.add_child(button("Save scene…", &"FlatButton", _save_scene))
	scene_row.add_child(button("Load scene…", &"FlatButton", _load_scene))
	dm_box.add_child(scene_row)
	if Store.registry.has_command(InteriorModule.USE) or practice:
		var int_row := HBoxContainer.new()
		var pack := TableInteriors.default_pack_dir()
		var quick := button("Load interiors", &"PrimaryButton", func() -> void: load_interiors(pack))
		quick.disabled = pack.is_empty()
		quick.tooltip_text = ("Builds every interior in %s: each floor as a map, with its doors and stairs." % pack) if not pack.is_empty() else "There's no interiors pack on this PC: choose its folder."
		int_row.add_child(quick)
		int_row.add_child(button("Interiors folder…", &"FlatButton", _pick_interiors))
		dm_box.add_child(int_row)
	# view as
	var as_pick := OptionButton.new()
	as_pick.tooltip_text = "Preview what a player sees (fog and all)"
	as_pick.add_item("See as: DM (everything)")
	as_pick.set_item_metadata(0, "")
	var owners := {}
	var m := view.map()
	for id: String in TableData.items(m, "tokens"):
		var o := String(TableData.item(m, "tokens", id).get("owner", ""))
		if not o.is_empty():
			owners[o] = String(TableData.item(m, "tokens", id).get("name", o))
	var k := 1
	for o: String in owners:
		as_pick.add_item("See as: %s" % owners[o])
		as_pick.set_item_metadata(k, o)
		if o == link.view_as:
			as_pick.select(k)
		k += 1
	as_pick.item_selected.connect(func(i: int) -> void:
		view.set_view_as(String(as_pick.get_item_metadata(i)))
		set_phase("prep" if view.prep else "", prep_note.text))
	dm_box.add_child(as_pick)
	# table rules
	for key: String in ["dm_approves_moves", "enforce_movement", "shared_vision"]:
		var cb := CheckBox.new()
		cb.text = String({"dm_approves_moves": "Approve player moves", "enforce_movement": "Enforce speed", "shared_vision": "Party shares vision"}[key])
		cb.button_pressed = bool(TableData.setting(st, key, false))
		cb.toggled.connect(func(on: bool) -> void: view.request(TableModule.SETTINGS_UPDATE, {"patch": {key: on}}))
		dm_box.add_child(cb)
	dm_box.add_child(button("New round (reset movement)", &"FlatButton", func() -> void:
		view.request(TokenModule.RESET_MOVES, {"map": view.map_id})))
	# requests
	var reqs: Dictionary = TableData.root(st).get("requests", {})
	if not reqs.is_empty():
		dm_box.add_child(label("Requests", &"H3"))
	for rid: String in reqs:
		var r: Dictionary = reqs[rid]
		var line := HBoxContainer.new()
		var who := String(r.get("by", "?"))
		var what := "%s wants to move %s (%d ft)" % [who, String(r.get("token", "")), roundi(float(r.get("cost_ft", 0)))] if String(r.get("kind", "")) == "move" else "%s asks to open a door" % who
		var l := label(what, &"", true)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(l)
		line.add_child(button("Allow", &"PrimaryButton", func() -> void: view.request(TableModule.REQUEST_ANSWER, {"id": rid, "allow": true})))
		line.add_child(button("No", &"FlatButton", func() -> void: view.request(TableModule.REQUEST_ANSWER, {"id": rid, "allow": false})))
		dm_box.add_child(line)


func _add_sample() -> void:
	if TableData.maps(view.state()).has(SampleDungeon.MAP_ID):
		view.request(TableModule.MAP_ACTIVATE, {"map": SampleDungeon.MAP_ID})
		return
	for c: Dictionary in SampleDungeon.commands():
		var r := view.request(StringName(c["type"]), c["payload"])
		if not r.ok:
			return


func _open_import() -> void:
	var dlg := MapImportDialog.new()
	dlg.created.connect(func(payload: Dictionary) -> void:
		view.request(TableModule.MAP_CREATE, payload))
	add_child(dlg)
	dlg.popup_centered()


func _file_dialog(save: bool, on_path: Callable) -> void:
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_SAVE_FILE if save else FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	fd.filters = PackedStringArray(["*.json ; Lantern scenes"])
	fd.file_selected.connect(func(path: String) -> void:
		on_path.call(path)
		fd.queue_free())
	fd.canceled.connect(fd.queue_free)
	add_child(fd)
	fd.popup_centered(Vector2i(900, 600))


## Loads an interiors pack (index.json and its scene files) as table maps, doors and stairs. Maps already
## on the table are skipped, so loading twice is safe.
func load_interiors(dir: String = "") -> Result:
	var r := TableInteriors.load_pack(view.state(), view.request, dir)
	if not r.ok:
		_on_message(r.message, &"warning")
		return r
	var v: Dictionary = r.value
	var refused: Array = v["refused"]
	_on_message("Interiors loaded: %d maps%s." % [(v["maps"] as Array).size(), (", %d steps refused" % refused.size()) if not refused.is_empty() else ""], &"info")
	return r


func _pick_interiors() -> void:
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	var start := TableInteriors.default_pack_dir()
	if not start.is_empty():
		fd.current_dir = ProjectSettings.globalize_path(start)
	fd.dir_selected.connect(func(path: String) -> void:
		load_interiors(path)
		fd.queue_free())
	fd.canceled.connect(fd.queue_free)
	add_child(fd)
	fd.popup_centered(Vector2i(900, 600))


func _save_scene() -> void:
	_file_dialog(true, func(path: String) -> void:
		var r := TableSceneIO.save_file(path, view.map())
		_on_message("Scene saved." if r.ok else r.message, &"info"))


func _load_scene() -> void:
	_file_dialog(false, load_scene)


## Builds the scene in a JSON file (any path) as a new map and shows it.
func load_scene(path: String) -> Result:
	var r := TableSceneIO.load_file(path)
	if not r.ok:
		_on_message(r.message, &"warning")
		return r
	for c: Dictionary in r.value["commands"]:
		var sent := view.request(StringName(c["type"]), c["payload"])
		if not sent.ok:
			return sent
	_on_message("Scene loaded: %s." % String((r.value["scene"] as Dictionary).get("name", path.get_file())), &"info")
	return Result.success(r.value["map_id"])


# ------------------------------------------------------------------------------------------------ token actions

func _on_selection(ids: Array[String]) -> void:
	if not ids.is_empty():
		_portal = ""
	elif not _portal.is_empty():
		_show_portal(_portal)
		return
	for c in context_box.get_children():
		c.queue_free()
	context_panel.visible = ids.size() == 1 and view.tokens.has(ids[0]) and not palette_panel.visible
	if not context_panel.visible:
		return
	var id := ids[0]
	var tok := TableData.token(view.state(), view.map_id, id)
	var mine := view.can_control(id)
	var dm := link.is_dm
	context_box.add_child(label(String(tok.get("name", id)), &"H3"))
	var moved := float(tok.get("moved_ft", 0.0))
	var token_defaults: Dictionary = TableData.defaults().get("token_defaults", {})
	var speed := float(tok.get("speed", token_defaults.get("speed", 30)))
	context_box.add_child(label("Speed %d ft · moved %d ft this turn" % [roundi(speed), roundi(moved)], &"Caption"))
	var hp: Dictionary = tok.get("hp", {}) if tok.get("hp") is Dictionary else {}
	if dm and not hp.is_empty():
		var hp_row := HBoxContainer.new()
		hp_row.add_child(label("HP %d / %d" % [int(hp.get("cur", 0)), int(hp.get("max", 0))]))
		for delta: int in [-5, -1, 1, 5]:
			hp_row.add_child(button("%+d" % delta, &"FlatButton", _change_hp.bind(id, delta)))
		context_box.add_child(hp_row)
	if dm:
		var conds: Array = tok.get("conditions", [])
		var cond_pick := OptionButton.new()
		cond_pick.add_item("Add or remove a condition…")
		for c: String in ["prone", "grappled", "restrained", "poisoned", "frightened", "charmed", "blinded", "deafened", "invisible", "stunned", "unconscious", "concentrating"]:
			cond_pick.add_item(("✓ " if c in conds else "") + c.capitalize())
			cond_pick.set_item_metadata(cond_pick.item_count - 1, c)
		cond_pick.item_selected.connect(func(i: int) -> void:
			if i > 0:
				_toggle_condition(id, String(cond_pick.get_item_metadata(i))))
		context_box.add_child(cond_pick)
	if mine:
		var light: Variant = tok.get("light", {})
		var lit := light is Dictionary and float((light as Dictionary).get("dim", 0)) > 0.0 and bool((light as Dictionary).get("enabled", true))
		context_box.add_child(button("Put out the light" if lit else "Light a torch", &"FlatButton", _toggle_light.bind(id, lit)))
		var door := WallsView.door_near(view.map(), TableData.token_pos(tok), link.actor, dm, 1.2)
		if not door.is_empty():
			var w := TableData.item(view.map(), "walls", door)
			var door_state: Dictionary = w.get("door", {}) if w.get("door") is Dictionary else {}
			var locked := bool(door_state.get("locked", false))
			var open := bool(door_state.get("open", false))
			if locked and not dm:
				context_box.add_child(button("Ask to open the door", &"FlatButton", func() -> void:
					view.request(WallModule.DOOR_REQUEST, {"map": view.map_id, "id": door})))
			else:
				context_box.add_child(button("Close the door" if open else "Open the door", &"FlatButton", func() -> void:
					view.request(WallModule.DOOR_TOGGLE, {"map": view.map_id, "id": door})))
		var turn_row := HBoxContainer.new()
		turn_row.add_child(button("⟲ Turn", &"FlatButton", _turn.bind(id, -45.0)))
		turn_row.add_child(button("Turn ⟳", &"FlatButton", _turn.bind(id, 45.0)))
		context_box.add_child(turn_row)
		_add_interior_actions(id, tok)
	context_box.add_child(button("Follow with the camera", &"FlatButton", func() -> void:
		view.camera.set_follow(view.tokens[id] as Node3D)))
	if dm:
		context_box.add_child(button("Remove from the map", &"DangerButton", func() -> void:
			view.request(TokenModule.DELETE, {"map": view.map_id, "id": id})))


# ------------------------------------------------------------------------------------------------ interiors

## Doors and stairs to other places near this token, and lifting, dragging, throwing and helping
## (docs/INTERIORS.md; the host checks every rule again).
func _add_interior_actions(id: String, tok: Dictionary) -> void:
	var st := view.state()
	if not st.has(InteriorModule.ROOT):
		return
	var hero := TokenModule.hero_of(tok)
	if not hero.is_empty():
		for p in TableInteriors.portals_near(st, view.map_id, tok, link.is_dm and link.eyes().is_empty()):
			var pid := String(p.get("id", ""))
			context_box.add_child(button("Go through %s (to %s)" % [TableInteriors.portal_label(p), TableInteriors.portal_destination(st, p)],
				&"PrimaryButton", func() -> void: _go_through(pid, [hero])))
	var h := TableInteriors.handling(st, view.map(), tok)
	var held: Dictionary = h["held"]
	if not held.is_empty():
		var what := TableInteriors.prop_label(TableInteriors.held_prop(held))
		context_box.add_child(label("Carrying the %s" % what, &"Caption"))
		var carry_row := HBoxContainer.new()
		carry_row.add_child(button("Put it down", &"FlatButton", func() -> void:
			view.request(PropHandling.DROP, {"map": view.map_id, "token": id})))
		carry_row.add_child(button("Throw it…", &"FlatButton", func() -> void:
			view.controller.ask_point("Click where to throw the %s" % what, func(cell: Vector2) -> void:
				view.request(PropHandling.THROW, {"map": view.map_id, "token": id, "at": [cell.x, cell.y]}))))
		context_box.add_child(carry_row)
		return
	var near: Array = h["reach"]
	if not String(h["helping"]).is_empty():
		context_box.add_child(button("Stop helping", &"FlatButton", func() -> void:
			view.request(PropHandling.HELP, {"map": view.map_id, "token": id, "clear": true})))
	if near.is_empty():
		return
	var pick := OptionButton.new()
	for rec: Variant in near:
		pick.add_item(TableInteriors.prop_label(rec as Dictionary).capitalize())
		pick.set_item_metadata(pick.item_count - 1, String((rec as Dictionary).get("id", "")))
	context_box.add_child(pick)
	var chosen := func() -> String: return String(pick.get_item_metadata(maxi(pick.selected, 0)))
	var row := HBoxContainer.new()
	row.add_child(button("Lift", &"FlatButton", func() -> void:
		view.request(PropHandling.LIFT, {"map": view.map_id, "token": id, "prop": chosen.call()})))
	row.add_child(button("Drag…", &"FlatButton", func() -> void:
		var prop_id := String(chosen.call())
		view.controller.ask_point("Click where to drag it", func(cell: Vector2) -> void:
			view.request(PropHandling.DRAG, {"map": view.map_id, "token": id, "prop": prop_id, "to": [cell.x, cell.y]}))))
	row.add_child(button("Help lift", &"FlatButton", func() -> void:
		view.request(PropHandling.HELP, {"map": view.map_id, "token": id, "prop": chosen.call()})))
	context_box.add_child(row)


func _go_through(portal_id: String, heroes: Array) -> void:
	var r := TableInteriors.go_through(view.request, portal_id, heroes)
	if not r.ok and r.code == &"no_heroes":
		_on_message(r.message, &"info")


func _on_portal_selected(id: String) -> void:
	_portal = id
	if id.is_empty():
		_on_selection(view.selected)
		return
	view.select([] as Array[String])
	_show_portal(id)


## A clicked door or stairway: where it leads, "Go through" for the heroes close enough, and for the DM
## lock and hide.
func _show_portal(id: String) -> void:
	for c in context_box.get_children():
		c.queue_free()
	var st := view.state()
	var dm_view := link.is_dm and link.eyes().is_empty()
	var portal: Dictionary = {}
	for p in InteriorModule.portals_in(st, view.map_id, dm_view):
		if String(p.get("id", "")) == id:
			portal = p
	context_panel.visible = not portal.is_empty() and not palette_panel.visible
	if portal.is_empty():
		_portal = ""
		return
	context_box.add_child(label(TableInteriors.portal_label(portal).capitalize(), &"H3"))
	context_box.add_child(label("Leads to %s%s" % [TableInteriors.portal_destination(st, portal), " · locked" if bool(portal.get("locked", false)) else ""], &"Caption"))
	var heroes: Array[String] = []
	var names: Array[String] = []
	var m := view.map()
	for tid: String in TableData.items(m, "tokens"):
		var t := TableData.item(m, "tokens", tid)
		var hero := TokenModule.hero_of(t)
		if hero.is_empty() or not view.can_control(tid):
			continue
		for p in TableInteriors.portals_near(st, view.map_id, t, dm_view):
			if String(p.get("id", "")) == id and not heroes.has(hero):
				heroes.append(hero)
				names.append(String(t.get("name", hero)))
	if heroes.is_empty():
		context_box.add_child(label("Walk a hero up to it first.", &"Muted", true))
	else:
		context_box.add_child(button("Go through: %s" % ", ".join(names), &"PrimaryButton", func() -> void: _go_through(id, heroes)))
	if link.is_dm:
		var row := HBoxContainer.new()
		var locked := bool(portal.get("locked", false))
		row.add_child(button("Unlock" if locked else "Lock", &"FlatButton", func() -> void:
			view.request(InteriorModule.PORTAL_LOCK, {"id": id, "locked": not locked})))
		var hidden := bool(portal.get("hidden", false))
		row.add_child(button("Reveal" if hidden else "Hide", &"FlatButton", func() -> void:
			view.request(InteriorModule.PORTAL_REVEAL, {"id": id, "hidden": not hidden})))
		context_box.add_child(row)


func _on_swap(_map_id: String) -> void:
	view.rebuild()
	if director == null:
		return
	if not is_inside_tree():
		director.loaded()
		return
	director.progress(0.75)
	await get_tree().process_frame
	await get_tree().process_frame
	if director != null:
		director.loaded()


func _change_hp(id: String, delta: int) -> void:
	var tok := TableData.token(view.state(), view.map_id, id)
	var hp: Dictionary = (tok.get("hp", {}) as Dictionary).duplicate()
	hp["cur"] = clampi(int(hp.get("cur", 0)) + delta, 0, int(hp.get("max", 0)))
	view.request(TokenModule.UPDATE, {"map": view.map_id, "id": id, "patch": {"hp": hp}})


func _toggle_condition(id: String, cond: String) -> void:
	var tok := TableData.token(view.state(), view.map_id, id)
	var conds: Array = (tok.get("conditions", []) as Array).duplicate()
	if cond in conds:
		conds.erase(cond)
	else:
		conds.append(cond)
	view.request(TokenModule.UPDATE, {"map": view.map_id, "id": id, "patch": {"conditions": conds}})


func _toggle_light(id: String, lit: bool) -> void:
	view.request(TokenModule.UPDATE, {"map": view.map_id, "id": id, "patch": {"light": {} if lit else "torch"}})


func _turn(id: String, by: float) -> void:
	var tok := TableData.token(view.state(), view.map_id, id)
	view.request(TokenModule.UPDATE, {"map": view.map_id, "id": id, "patch": {"facing": fposmod(float(tok.get("facing", 90.0)) + by, 360.0)}})


# ------------------------------------------------------------------------------------------------ messages

func _on_map_changed(_id: String) -> void:
	_refresh_dm_panel.call_deferred()


func _on_message(text: String, _kind: StringName) -> void:
	toast.text = text
	_toast_left = 4.0


func _process(delta: float) -> void:
	if _toast_left > 0.0:
		_toast_left -= delta
		if _toast_left <= 0.0:
			toast.text = ""
