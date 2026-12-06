class_name OverlandScreen
extends Screen
## The overland map of Iknoxia: the streamed 3D world (WorldStreamer) with the party's banner, map pings,
## a ruler that tells you how far and how long, and the painted 2D atlas on Tab.
##
## At a real table it reads the seat's copy of the state (Store.seat) and sends through Store, so the host
## checks every move: every screen shows the party, and loads the world around it, at the same spot. With
## no table open, or before OverlandModule is in core/modules.gd, it runs a practice map on this PC
## (params {"view_as": "player"} for a player's view; the DM's otherwise).
##
## The DM's view adds the hidden places and story routes of the campaign file and a tray to reveal them and
## to let players move the party. A player's screen draws the public world plus what has been revealed (the
## host sends the revealed parts; see OverlandModule). Names from the campaign file are never logged.

const PACES: Array[Dictionary] = [{"value": "slow", "label": "Slow"}, {"value": "normal", "label": "Normal"}, {"value": "fast", "label": "Fast"}]
const NEAR_PLACE_M := 9000.0
const SNAP_PLACE_M := 1500.0
const HINT := "Right-drag turn · wheel zoom · WASD pan · click measure · Shift+click add a stop · Ctrl+click ping · Tab map"

var board: SubViewportContainer
var viewport: SubViewport
var world_root: Node3D
var streamer: WorldStreamer
var atmosphere: WorldAtmosphere
var cam: OverlandCamera
var data: WorldData
var atlas: WorldAtlasView
var hud: Control
var region_label: Label
var near_label: Label
var trip_label: Label
var pace_control: SegmentedControl
var travel_button: Button
var ping_button: Button
var clear_button: Button
var map_button: Button
var role_badge: PanelContainer
var role_text: Label
var hint_label: Label
var dm_tray: PanelContainer
var players_move_toggle: CheckButton
var reveal_pick: OptionButton
var reveal_button: Button
var toast: Label

var dm := false
var me := ""
var practice := false
var ping_mode := false
## The ruler: world metres from the party through any stops to the target.
var ruler_xs := PackedFloat64Array()
var ruler_zs := PackedFloat64Array()
var ruler_place := ""  ## the place the target snapped to, if any
var ruler_name := ""
var _local: StateStore
var _file_doc: Dictionary = {}  ## the DM's campaign file (DM view only); never logged
var _shown_doc: Dictionary = {}
var _reveal_entries: Array[Dictionary] = []  ## [{"kind", "id"}] behind reveal_pick's items
var _banners: Dictionary[String, Node3D] = {}
var _pins: Dictionary[String, Node3D] = {}
var _pin_sig: Dictionary[String, String] = {}
var _ruler_node: MeshInstance3D
var _ruler_pin: Node3D
var _ruler_mat: ShaderMaterial
var _orbiting := false
var _panning := false
var _press_at := Vector2.ZERO
var _pressed := false
var _first_sync := true
var _toast_left := 0.0
var _hud_left := 0.0
var _built := false


func _init() -> void:
	super()
	board = SubViewportContainer.new()
	board.name = "Board"
	board.stretch = true
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.mouse_filter = Control.MOUSE_FILTER_STOP
	board.focus_mode = Control.FOCUS_CLICK
	board.gui_input.connect(_on_board_input)
	add_child(board)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	viewport.positional_shadow_atlas_size = 2048
	board.add_child(viewport)
	world_root = Node3D.new()
	world_root.name = "Overland"
	viewport.add_child(world_root)
	hud = Control.new()
	hud.name = "Hud"
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hud)


func on_enter() -> void:
	_link()
	_build_world()
	_build_hud()
	_built = data != null
	if _built:
		_sync()


func on_resume() -> void:
	if _built:
		_sync()


func on_exit() -> void:
	if not practice and Store.seat != null and Store.seat.store.changed.is_connected(_on_changed):
		Store.seat.store.changed.disconnect(_on_changed)
	if streamer and streamer.content:
		streamer.content.finish_tasks()


func handle_back() -> bool:
	if atlas != null and atlas.visible:
		_toggle_atlas()
		return true
	if ping_mode:
		_set_ping_mode(false)
		return true
	if not ruler_xs.is_empty():
		clear_ruler()
		return true
	return false


func default_focus() -> Control:
	return board


# ------------------------------------------------------------------------------------------------ the table

func _link() -> void:
	var seat := Store.seat
	if seat != null and Store.registry.has_command(OverlandModule.MOVE):
		practice = false
		dm = seat.is_dm()
		me = seat.actor
		seat.store.changed.connect(_on_changed)
		return
	# a practice map on this PC
	practice = true
	dm = String(params.get("view_as", "dm")) != "player"
	me = "dm" if dm else "you"
	var reg := ActionRegistry.new()
	OverlandModule.register(reg)
	var start := {"format": 1}
	OverlandModule.initial(start)
	_local = StateStore.new(reg, start)
	_local.changed.connect(_on_changed)


func state() -> Dictionary:
	if practice:
		return _local.state
	return Store.seat.store.state if Store.seat != null else {}


## Sends a request to the table (or the practice map). Refusals show as a toast.
func send(type: StringName, payload: Dictionary) -> Result:
	var r: Result
	if practice:
		var role := CommandContext.DM if dm else CommandContext.PLAYER
		r = _local.dispatch(Command.create(type, payload, me), CommandContext.new(me, role, Time.get_ticks_msec()))
	else:
		r = Store.request(type, payload)
	if not r.ok:
		show_toast(r.message)
	return r


func may_move() -> bool:
	return dm or OverlandModule.players_move(state())


func _on_changed(path: String) -> void:
	if _built and (path.is_empty() or StateStore.touches(path, OverlandModule.ROOT) or StateStore.touches(OverlandModule.ROOT, path)):
		_sync()


# ------------------------------------------------------------------------------------------------ world

func _build_world() -> void:
	atmosphere = WorldAtmosphere.new()
	atmosphere.name = "Atmosphere"
	world_root.add_child(atmosphere)
	atmosphere.build()
	streamer = WorldStreamer.new()
	streamer.name = "World"
	world_root.add_child(streamer)
	# a player's screen never reads the campaign file: what it shows of it comes from the table
	if not streamer.setup(null, dm, "" if dm else WorldSecrets.NO_FILE):
		show_toast("The world map couldn't be loaded.")
		streamer.queue_free()
		streamer = null
		return
	data = streamer.data
	if dm:
		_file_doc = WorldSecrets.read()
		# the host (this PC, for the DM) may send players the drawable part of what gets revealed
		OverlandModule.set_reveal_table(WorldSecrets.reveal_table(_file_doc, data))
	_shown_doc = streamer.secrets
	cam = OverlandCamera.new()
	cam.name = "Camera"
	world_root.add_child(cam)
	cam.setup(streamer)
	_ruler_mat = ShaderMaterial.new()
	_ruler_mat.shader = load("res://world/shaders/route_line.gdshader") as Shader
	_ruler_mat.render_priority = 21
	_ruler_node = MeshInstance3D.new()
	_ruler_node.name = "Ruler"
	_ruler_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ruler_node.extra_cull_margin = 16384.0
	world_root.add_child(_ruler_node)
	_ruler_pin = OverlandPieces.pin(OverlandPieces.RULER)
	_ruler_pin.name = "RulerTarget"
	_ruler_pin.visible = false
	world_root.add_child(_ruler_pin)


## Shows the table's overland state: banners, focus, pins, reveals and the HUD.
func _sync() -> void:
	if data == null:
		return
	var st := state()
	var all := OverlandModule.parties(st)
	for id: String in _banners.keys():
		if not all.has(id):
			_banners[id].queue_free()
			_banners.erase(id)
			streamer.clear_focus(id)
			atlas.clear_marker("party_" + id)
	for id: String in all:
		var p: Dictionary = all[id]
		var x := float(p.get("x_m", 0.0))
		var z := float(p.get("z_m", 0.0))
		if not _banners.has(id):
			var b := OverlandPieces.party_banner()
			b.name = "Party_" + id
			world_root.add_child(b)
			_banners[id] = b
		var banner := _banners[id]
		var moved := not banner.has_meta("wx") or absf(float(banner.get_meta("wx")) - x) > 0.5 or absf(float(banner.get_meta("wz")) - z) > 0.5
		if moved and banner.has_meta("wx") and id == OverlandModule.PARTY and not _first_sync:
			_follow_party(float(banner.get_meta("wx")), float(banner.get_meta("wz")), x, z)
		banner.set_meta("wx", x)
		banner.set_meta("wz", z)
		streamer.set_focus(id, x, z)
		atlas.set_marker("party_" + id, Vector2(data.m_to_px(x), data.m_to_px(z)))
	if _first_sync:
		var main := OverlandModule.party(st)
		if not main.is_empty():
			cam.look_at_world(float(main["x_m"]), float(main["z_m"]), true)
		_first_sync = false
	_sync_pins(OverlandModule.markers(st))
	_sync_reveals(st)
	var pace := String(OverlandModule.party(st).get("pace", OverlandPlaces.DEFAULT_PACE))
	pace_control.set_value(pace, false)
	pace_control.tooltip_text = "" if may_move() else "Only the DM sets the pace."
	for o: Dictionary in PACES:
		var b := pace_control.button_for(o["value"])
		if b:
			b.disabled = not may_move()
	if dm_tray:
		players_move_toggle.set_pressed_no_signal(OverlandModule.players_move(st))
		_refresh_reveal_button()
	_refresh_trip()
	_refresh_where()


## When the party travels, a camera that was watching it follows (gliding, or jumping on a long journey).
func _follow_party(from_x: float, from_z: float, x: float, z: float) -> void:
	var watching := Vector2(cam.want_x - from_x, cam.want_z - from_z).length() < maxf(2500.0, cam.dist * 2.0)
	if not watching:
		return
	var far := Vector2(x - from_x, z - from_z).length() > 6000.0
	cam.look_at_world(x, z, far)


func _sync_pins(all: Dictionary) -> void:
	for id: String in _pins.keys():
		if not all.has(id):
			_pins[id].queue_free()
			_pins.erase(id)
			_pin_sig.erase(id)
			atlas.clear_marker("pin_" + id)
	for id: String in all:
		var m: Dictionary = all[id]
		var owner := String(m.get("owner", ""))
		var colour := OverlandPieces.PING_DM if owner == HostSession.DM_ACTOR or (practice and owner == "dm") else OverlandPieces.PING_PLAYER
		var note := String(m.get("note", ""))
		var sig := "%s|%s|%s" % [note, colour.to_html(), String(m.get("kind", ""))]
		if _pins.has(id) and _pin_sig.get(id, "") != sig:
			_pins[id].queue_free()
			_pins.erase(id)
		if not _pins.has(id):
			var pin := OverlandPieces.pin(colour, note)
			pin.name = "Pin_" + id
			world_root.add_child(pin)
			_pins[id] = pin
			_pin_sig[id] = sig
		var x := float(m.get("x_m", 0.0))
		var z := float(m.get("z_m", 0.0))
		_pins[id].set_meta("wx", x)
		_pins[id].set_meta("wz", z)
		atlas.set_marker("pin_" + id, Vector2(data.m_to_px(x), data.m_to_px(z)), colour)


## What of the hidden world this screen shows: the DM's file with the table's reveals, or for a player the
## revealed parts the host sent.
func _sync_reveals(st: Dictionary) -> void:
	var rev := {"place": OverlandModule.revealed(st, "place"), "route": OverlandModule.revealed(st, "route")}
	var doc := WorldSecrets.with_reveals(_file_doc, rev) if dm else WorldSecrets.from_reveals(rev, data)
	if doc != _shown_doc:
		_shown_doc = doc
		streamer.apply_secrets(doc)
		atlas.setup(data, doc, dm)


# ------------------------------------------------------------------------------------------------ HUD

func _build_hud() -> void:
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.add_theme_constant_override("separation", 0)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(column)
	var row := top_bar(column, "Overland · Iknoxia", "Back")
	role_badge = PanelContainer.new()
	role_badge.theme_type_variation = &"Badge"
	role_text = Label.new()
	role_text.text = ("DM" if dm else "Player") + (" · practice" if practice else "")
	role_text.add_theme_color_override("font_color", UiTokens.DM if dm else UiTokens.PLAYER)
	role_badge.add_child(role_text)
	role_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(role_badge)
	map_button = Screen.button("Map  (Tab)", &"FlatButton", _toggle_atlas)
	map_button.tooltip_text = "The painted map of Iknoxia"
	row.add_child(map_button)
	row.add_child(Screen.button("Find the party", &"FlatButton", focus_party))
	# the atlas sits between the bar and the trays, over the 3D view
	var middle := Control.new()
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	middle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(middle)
	atlas = WorldAtlasView.new()
	atlas.name = "Atlas"
	atlas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	atlas.visible = false
	atlas.mouse_filter = Control.MOUSE_FILTER_STOP
	atlas.gui_input.connect(_on_atlas_input)
	middle.add_child(atlas)
	if data:
		atlas.setup(data, _shown_doc, dm)
	var bottom := HBoxContainer.new()
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_theme_constant_override("separation", UiTokens.SPACE_4)
	var pad := MarginContainer.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "right", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4)
	pad.add_child(bottom)
	column.add_child(pad)
	bottom.add_child(_build_travel_tray())
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(spacer)
	var right := VBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_END
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_theme_constant_override("separation", UiTokens.SPACE_3)
	bottom.add_child(right)
	if dm:
		right.add_child(_build_dm_tray())
	hint_label = Screen.label(HINT, &"Caption", true)
	hint_label.custom_minimum_size.x = 300
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hint_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	hint_label.add_theme_constant_override("outline_size", 5)
	hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(hint_label)
	toast = Label.new()
	toast.theme_type_variation = &"H3"
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast.offset_top = 84
	toast.offset_bottom = 120
	toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	toast.add_theme_constant_override("outline_size", 6)
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toast.visible = false
	hud.add_child(toast)


func _build_travel_tray() -> PanelContainer:
	var tray := PanelContainer.new()
	tray.name = "Travel"
	tray.theme_type_variation = &"HudTray"
	tray.size_flags_vertical = Control.SIZE_SHRINK_END
	tray.custom_minimum_size.x = 420
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	tray.add_child(box)
	region_label = Screen.label("", &"H3")
	box.add_child(region_label)
	near_label = Screen.label("", &"Muted")
	box.add_child(near_label)
	box.add_child(HSeparator.new())
	trip_label = Screen.label("", &"", true)
	trip_label.add_theme_color_override("font_color", UiTokens.ACCENT)
	trip_label.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	box.add_child(trip_label)
	var pace_row := HBoxContainer.new()
	pace_row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	box.add_child(pace_row)
	var pace_caption := Screen.label("Pace", &"Muted")
	pace_caption.custom_minimum_size.x = 44
	pace_row.add_child(pace_caption)
	pace_control = SegmentedControl.new(PACES)
	pace_control.name = "Pace"
	pace_control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pace_control.selected.connect(_on_pace)
	pace_row.add_child(pace_control)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", UiTokens.SPACE_2)
	box.add_child(buttons)
	travel_button = Screen.button("Travel there", &"PrimaryButton", travel)
	travel_button.name = "Travel"
	buttons.add_child(travel_button)
	ping_button = Screen.button("Ping", &"FlatButton", func() -> void: _set_ping_mode(not ping_mode))
	ping_button.toggle_mode = true
	ping_button.tooltip_text = "Then click the map (or Ctrl+click any time)"
	buttons.add_child(ping_button)
	clear_button = Screen.button("Clear ruler", &"FlatButton", clear_ruler)
	buttons.add_child(clear_button)
	var mine := Screen.button("Clear my pings", &"FlatButton", clear_my_pings)
	buttons.add_child(mine)
	return tray


func _build_dm_tray() -> PanelContainer:
	dm_tray = PanelContainer.new()
	dm_tray.name = "DmTray"
	dm_tray.theme_type_variation = &"HudTray"
	dm_tray.size_flags_horizontal = Control.SIZE_SHRINK_END
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	dm_tray.add_child(box)
	var head := Screen.label("DM", &"Caption")
	head.add_theme_color_override("font_color", UiTokens.DM)
	box.add_child(head)
	players_move_toggle = CheckButton.new()
	players_move_toggle.text = "Players may move the party"
	players_move_toggle.toggled.connect(func(on: bool) -> void: send(OverlandModule.RULES, {"players_move": on}))
	box.add_child(players_move_toggle)
	var reveal_row := HBoxContainer.new()
	reveal_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	box.add_child(reveal_row)
	reveal_pick = OptionButton.new()
	reveal_pick.custom_minimum_size.x = 200
	reveal_pick.fit_to_longest_item = false
	reveal_pick.item_selected.connect(func(_i: int) -> void: _refresh_reveal_button())
	reveal_row.add_child(reveal_pick)
	reveal_button = Screen.button("Reveal", &"FlatButton", _toggle_reveal)
	reveal_row.add_child(reveal_button)
	_reveal_entries.clear()
	if data:
		for p in WorldSecrets.places(_file_doc, true):
			_reveal_entries.append({"kind": "place", "id": String(p["id"])})
			reveal_pick.add_item(String(p["name"]) if not String(p["name"]).is_empty() else String(p["id"]))
		for r in WorldSecrets.routes(_file_doc, data, true):
			_reveal_entries.append({"kind": "route", "id": String(r["id"])})
			reveal_pick.add_item("Route: " + String(r["id"]))
	if _reveal_entries.is_empty():
		reveal_pick.add_item("No hidden places")
		reveal_pick.disabled = true
		reveal_button.disabled = true
	return dm_tray


func _refresh_reveal_button() -> void:
	var i := reveal_pick.selected
	if i < 0 or i >= _reveal_entries.size():
		return
	var e := _reveal_entries[i]
	var shown := OverlandModule.is_revealed(state(), String(e["kind"]), String(e["id"]))
	reveal_button.text = "Hide again" if shown else "Reveal"


func _toggle_reveal() -> void:
	var i := reveal_pick.selected
	if i < 0 or i >= _reveal_entries.size():
		return
	var e := _reveal_entries[i]
	var shown := OverlandModule.is_revealed(state(), String(e["kind"]), String(e["id"]))
	send(OverlandModule.REVEAL, {"kind": e["kind"], "id": e["id"], "revealed": not shown})


func _on_pace(v: Variant) -> void:
	if not may_move():
		_sync()
		return
	send(OverlandModule.PACE, {"pace": String(v)})


func show_toast(text: String) -> void:
	if toast == null:
		return
	toast.text = text
	toast.visible = true
	_toast_left = 3.5


## The party's region and nearest place, and the pace.
func _refresh_where() -> void:
	var p := OverlandModule.party(state())
	if p.is_empty() or data == null:
		region_label.text = "The party isn't on the map"
		near_label.text = ""
		return
	var x := float(p["x_m"])
	var z := float(p["z_m"])
	var region := data.region_name(data.region_at(x, z))
	if data.is_sea(x, z):
		region = "At sea"
	region_label.text = region if not region.is_empty() else "Uncharted lands"
	var near := _nearest_place(x, z, NEAR_PLACE_M)
	var pace := String(p.get("pace", OverlandPlaces.DEFAULT_PACE))
	var where := ("The party is near %s" % String(near["name"])) if not near.is_empty() else "The party is in the wilds"
	near_label.text = "%s · %s pace" % [where, pace]


func _refresh_trip() -> void:
	travel_button.disabled = ruler_xs.size() < 2 or not may_move()
	travel_button.tooltip_text = "" if may_move() else "Only the DM moves the party. The DM can let players travel."
	clear_button.disabled = ruler_xs.is_empty()
	if ruler_xs.size() < 2:
		trip_label.text = "Click the map to measure a trip"
		trip_label.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
		return
	var total := ruler_length()
	var pace := String(OverlandModule.party(state()).get("pace", OverlandPlaces.DEFAULT_PACE))
	var days := data.travel_days(total, pace)
	trip_label.text = "%s to %s" % [OverlandPlaces.describe(WorldData.m_to_miles(total), days), ruler_name]
	trip_label.add_theme_color_override("font_color", UiTokens.ACCENT)


## The nearest place the viewer may know (the players' map, plus revealed ones) within `radius` metres.
func _nearest_place(x: float, z: float, radius: float) -> Dictionary:
	var best := {}
	var best_d := radius
	for p in data.places:
		if String(p.get("kind", "")) == "sea":
			continue
		var s := data.site(String(p.get("id", "")))
		var pos: Array = p.get("pos", [0, 0])
		var px := float(s.get("x", float(pos[0]) * data.m_per_px))
		var pz := float(s.get("z", float(pos[1]) * data.m_per_px))
		var d := Vector2(px - x, pz - z).length()
		if d < best_d:
			best_d = d
			best = {"id": String(p.get("id", "")), "name": String(p.get("name", "")), "x_m": px, "z_m": pz}
	for p in WorldSecrets.places(_shown_doc, dm):
		var v: Vector2 = p["pos"]
		var px := float(v.x) * data.m_per_px
		var pz := float(v.y) * data.m_per_px
		var d := Vector2(px - x, pz - z).length()
		if d < best_d and (dm or bool(p["revealed"])):
			best_d = d
			best = {"id": String(p["id"]), "name": String(p["name"]), "x_m": px, "z_m": pz}
	return best


# ------------------------------------------------------------------------------------------------ actions

func _toggle_atlas() -> void:
	atlas.visible = not atlas.visible


## Points the camera back at the party.
func focus_party() -> void:
	var p := OverlandModule.party(state())
	if not p.is_empty():
		var far := Vector2(float(p["x_m"]) - cam.want_x, float(p["z_m"]) - cam.want_z).length() > 6000.0
		cam.look_at_world(float(p["x_m"]), float(p["z_m"]), far)
		cam.set_distance(minf(cam.want_dist, 400.0))


## Measures from the party (or, with `add`, from the last stop) to world (x, z).
func measure_to(x: float, z: float, add: bool = false) -> void:
	var p := OverlandModule.party(state())
	if p.is_empty():
		return
	var snap := _nearest_place(x, z, maxf(SNAP_PLACE_M, cam.dist * 0.03))
	ruler_place = ""
	ruler_name = "the marked spot"
	if not snap.is_empty():
		x = float(snap["x_m"])
		z = float(snap["z_m"])
		ruler_place = String(snap["id"])
		ruler_name = String(snap["name"])
	if not add or ruler_xs.is_empty():
		ruler_xs = PackedFloat64Array([float(p["x_m"])])
		ruler_zs = PackedFloat64Array([float(p["z_m"])])
	ruler_xs.append(x)
	ruler_zs.append(z)
	_rebuild_ruler()
	_refresh_trip()


func clear_ruler() -> void:
	ruler_xs = PackedFloat64Array()
	ruler_zs = PackedFloat64Array()
	ruler_place = ""
	ruler_name = ""
	_rebuild_ruler()
	_refresh_trip()


func ruler_length() -> float:
	var total := 0.0
	for i: int in ruler_xs.size() - 1:
		total += Vector2(ruler_xs[i + 1] - ruler_xs[i], ruler_zs[i + 1] - ruler_zs[i]).length()
	return total


func _rebuild_ruler() -> void:
	if _ruler_node == null:
		return
	if ruler_xs.size() < 2:
		_ruler_node.mesh = null
		_ruler_pin.visible = false
		atlas.clear_line("ruler")
		atlas.clear_marker("ruler")
		return
	_ruler_node.mesh = OverlandPieces.ruler_mesh(data, ruler_xs, ruler_zs, _ruler_mat)
	_ruler_node.set_meta("wx", ruler_xs[0])
	_ruler_node.set_meta("wz", ruler_zs[0])
	_ruler_pin.visible = true
	_ruler_pin.set_meta("wx", ruler_xs[ruler_xs.size() - 1])
	_ruler_pin.set_meta("wz", ruler_zs[ruler_zs.size() - 1])
	var px := PackedVector2Array()
	for i: int in ruler_xs.size():
		px.append(Vector2(data.m_to_px(ruler_xs[i]), data.m_to_px(ruler_zs[i])))
	atlas.set_line("ruler", px)
	atlas.set_marker("ruler", px[px.size() - 1], OverlandPieces.RULER)


## Sends the party to the ruler's target (the DM, or players when the DM allows it).
func travel() -> void:
	if ruler_xs.size() < 2:
		return
	var payload := {"x_m": ruler_xs[ruler_xs.size() - 1], "z_m": ruler_zs[ruler_zs.size() - 1]}
	if not ruler_place.is_empty():
		payload["place"] = ruler_place
	if send(OverlandModule.MOVE, payload).ok:
		clear_ruler()


func ping_at(x: float, z: float) -> void:
	send(OverlandModule.MARKER_SET, {"x_m": x, "z_m": z, "kind": "ping"})
	_set_ping_mode(false)


func clear_my_pings() -> void:
	for id: String in OverlandModule.markers(state()):
		var m: Dictionary = OverlandModule.markers(state())[id]
		if String(m.get("owner", "")) == me:
			send(OverlandModule.MARKER_CLEAR, {"id": id})


func _set_ping_mode(on: bool) -> void:
	ping_mode = on
	if ping_button:
		ping_button.set_pressed_no_signal(on)


# ------------------------------------------------------------------------------------------------ input

func _on_board_input(e: InputEvent) -> void:
	if cam == null:
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_RIGHT:
				_orbiting = mb.pressed
			MOUSE_BUTTON_MIDDLE:
				_panning = mb.pressed
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					cam.zoom(-1.0 * maxf(1.0, mb.factor))
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					cam.zoom(1.0 * maxf(1.0, mb.factor))
			MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_pressed = true
					_press_at = mb.position
				elif _pressed:
					_pressed = false
					if mb.position.distance_to(_press_at) < 6.0:
						_click(mb.position, mb.shift_pressed, mb.ctrl_pressed)
		board.accept_event()
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		if _orbiting:
			cam.orbit(mm.relative.x, mm.relative.y)
		elif _panning or (_pressed and mm.position.distance_to(_press_at) >= 6.0):
			_pressed = false
			_panning = _panning or (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
			var per_px := cam.dist * 0.0016
			cam.pan(-mm.relative.x * per_px, mm.relative.y * per_px)
			if (mm.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE)) == 0:
				_panning = false


func _click(at: Vector2, shift: bool, ctrl: bool) -> void:
	var hit := cam.pick(at)
	if hit.is_empty():
		return
	if ctrl or ping_mode:
		ping_at(hit[0], hit[1])
	else:
		measure_to(hit[0], hit[1], shift)


func _on_atlas_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := e as InputEventMouseButton
		var px := atlas.view_to_px(mb.position)
		var x := data.px_to_m(px.x)
		var z := data.px_to_m(px.y)
		if OverlandPlaces.inside(x, z):
			if mb.ctrl_pressed or ping_mode:
				ping_at(x, z)
			else:
				measure_to(x, z, mb.shift_pressed)
		atlas.accept_event()


func _input(e: InputEvent) -> void:
	if not is_visible_in_tree() or cam == null:
		return
	var k := e as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	# Shortcuts are input actions (Settings → Controls; defaults Tab, F and Home).
	if _shortcut(k, &"lantern_atlas"):
		_toggle_atlas()
		get_viewport().set_input_as_handled()
	elif _shortcut(k, &"lantern_follow_mine") or _shortcut(k, &"lantern_frame_map"):
		focus_party()
		get_viewport().set_input_as_handled()


static func _shortcut(k: InputEventKey, action: StringName) -> bool:
	return InputMap.has_action(action) and k.is_action_pressed(action, false, true)


## Whether any of `actions` is held (the move-the-view keys and the arrows both move the world map).
static func _held(actions: Array[StringName]) -> bool:
	for action in actions:
		if InputMap.has_action(action) and Input.is_action_pressed(action):
			return true
	return false


# ------------------------------------------------------------------------------------------------ frame

func _process(delta: float) -> void:
	if cam == null or data == null:
		return
	_keyboard_pan(delta)
	cam.update_rig(delta)
	atmosphere.follow_altitude(cam, cam.altitude())
	var cam_pos := cam.global_position
	for id: String in _banners:
		_place(_banners[id], cam_pos, 22.0)
	for id: String in _pins:
		_place(_pins[id], cam_pos, 20.0)
	if _ruler_pin.visible:
		_place(_ruler_pin, cam_pos, 20.0)
	if _ruler_node.mesh != null:
		_ruler_node.position = Vector3(float(_ruler_node.get_meta("wx")) - streamer.origin_x, 0.0, float(_ruler_node.get_meta("wz")) - streamer.origin_z)
		_ruler_mat.set_shader_parameter("alpha", 1.0)
		_ruler_mat.set_shader_parameter("dash_m", clampf(cam.dist * 0.03, 3.0, 40000.0))
	if _toast_left > 0.0:
		_toast_left -= delta
		toast.visible = _toast_left > 0.0
	_hud_left -= delta
	if _hud_left <= 0.0:
		_hud_left = 0.25
		_refresh_where()


## Stands a piece on the ground at its world position, scaled up as the camera moves away so it stays visible.
func _place(n: Node3D, cam_pos: Vector3, size_at: float) -> void:
	var x := float(n.get_meta("wx", 0.0))
	var z := float(n.get_meta("wz", 0.0))
	n.position = streamer.to_local_pos(x, z, maxf(data.height_at(x, z), 0.0))
	var s := maxf(1.0, n.position.distance_to(cam_pos) / size_at)
	n.scale = Vector3(s, s, s)


func _keyboard_pan(delta: float) -> void:
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return
	var v := Vector2.ZERO
	if _held([&"lantern_pan_forward", &"lantern_nudge_up"]):
		v.y += 1.0
	if _held([&"lantern_pan_back", &"lantern_nudge_down"]):
		v.y -= 1.0
	if _held([&"lantern_pan_right", &"lantern_nudge_right"]):
		v.x += 1.0
	if _held([&"lantern_pan_left", &"lantern_nudge_left"]):
		v.x -= 1.0
	if _held([&"lantern_turn_left"]):
		cam.orbit(-260.0 * delta, 0.0)
	if _held([&"lantern_turn_right"]):
		cam.orbit(260.0 * delta, 0.0)
	if v == Vector2.ZERO:
		return
	var speed := maxf(20.0, cam.dist * 1.2) * (4.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
	v = v.normalized() * speed * delta
	cam.pan(v.x, v.y)
