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
##
## Travel follows the roads: the ruler takes a known road when one runs near both ends (OverlandPaths), and
## "Travel there" marches the party along it (OverlandModule.TRAVEL): days at the pace and hours a day, the
## calendar, food, forced-march saves, and the DM's secret encounter checks, which can halt the march. The
## banner walks the path on every screen and leaves a trail. The DM can open a place's battle maps (the
## interiors pack) from here, and the first time a table is shown the places the party already knows are
## revealed (OverlandSecrets; undoable).

const PACES: Array[Dictionary] = [{"value": "slow", "label": "Slow"}, {"value": "normal", "label": "Normal"}, {"value": "fast", "label": "Fast"}]
const NEAR_PLACE_M := 9000.0
const SNAP_PLACE_M := 1500.0
const HINT := "Right-drag turn · wheel zoom · WASD pan · click measure · Shift+click add a stop · Ctrl+click ping · Tab map"
const HOURS: Array[int] = [8, 9, 10, 11, 12]
const ENCOUNTER_LEVELS: Array[Dictionary] = [
	{"on": 0, "label": "No road encounters"}, {"on": 20, "label": "Road encounters: rare (20)"},
	{"on": 18, "label": "Road encounters: normal (18+)"}, {"on": 15, "label": "Road encounters: often (15+)"},
]
const MARCH_MIN_S := 2.5
const MARCH_MAX_S := 6.0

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
var hours_pick: OptionButton
var dest_pick: OptionButton
var _dest_entries: Array[Dictionary] = []  ## behind dest_pick's items (after the prompt): {"x_m", "z_m"}
var _dest_sig := ""
var follow_roads: CheckButton
var supplies_label: Label
var report_box: VBoxContainer
var report_label: Label
var report_actions: HFlowContainer
var encounter_pick: OptionButton
var known_button: Button
var rations_spin: SpinBox
var size_spin: SpinBox
var set_here_button: Button
var place_maps: HFlowContainer

var dm := false
var me := ""
var practice := false
var ping_mode := false
## The ruler: world metres from the party through any stops to the target.
var ruler_xs := PackedFloat64Array()
var ruler_zs := PackedFloat64Array()
var ruler_place := ""  ## the place the target snapped to, if any
var ruler_name := ""
var ruler_stops: Array[Vector2] = []  ## where the ruler was clicked (the party first); ruler_xs/zs follow the roads between
var ruler_route := ""  ## the road the ruler follows furthest, if any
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
var _trail_node: MeshInstance3D
var _trail_mat: ShaderMaterial
var _trail_sig := ""
var _marching: Dictionary[String, Dictionary] = {}  ## party id -> {"path", "len", "t", "dur", "back_to"}
var _report_seq := -1
var _places_sig := ""
var _interiors: Array = []  ## the DM's interiors index (campaign pack), for "open the map"


func _init() -> void:
	super()
	var cine := CinematicView.new()  # the 3D world in a 2:1 band with cinematic bars
	add_child(cine)
	board = cine.container
	board.name = "Board"
	board.focus_mode = Control.FOCUS_CLICK
	board.gui_input.connect(_on_board_input)
	viewport = cine.viewport
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	viewport.positional_shadow_atlas_size = 2048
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
		_maybe_reveal_known()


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
	if not _built:
		return
	if path.is_empty() or StateStore.touches(path, OverlandModule.ROOT) or StateStore.touches(OverlandModule.ROOT, path):
		_sync()
	elif StateStore.touches(path, CalendarModule.ROOT):
		_sync_sky(state())


## Day or a moonlit night, by the table's calendar (params "night": 0..1 overrides it, e.g. for previews).
func _sync_sky(st: Dictionary) -> void:
	if atmosphere == null:
		return
	var f := float(params.get("night", -1.0))
	if f < 0.0:
		f = 0.0
		if st.has(CalendarModule.ROOT):
			var d := CalendarMath.date(CalendarModule.definition(st), CalendarModule.now(st))
			f = night_at(float(d.get("hour", 12)) + float(d.get("minute", 0)) / 60.0)
	atmosphere.set_night(f)


## How dark it is at an hour of the day: night from 21:00 to 04:30, dusk and dawn over two and a half hours.
static func night_at(hour: float) -> float:
	if hour >= 21.0 or hour < 4.5:
		return 1.0
	if hour >= 18.5:
		return (hour - 18.5) / 2.5
	if hour < 7.0:
		return 1.0 - (hour - 4.5) / 2.5
	return 0.0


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
	_trail_mat = ShaderMaterial.new()
	_trail_mat.shader = _ruler_mat.shader
	_trail_mat.render_priority = 20
	_trail_node = MeshInstance3D.new()
	_trail_node.name = "Trail"
	_trail_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_trail_node.extra_cull_margin = 16384.0
	world_root.add_child(_trail_node)
	if dm:
		_interiors = _read_interiors()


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
		var had := banner.has_meta("goal_x")
		var moved := not had or absf(float(banner.get_meta("goal_x")) - x) > 0.5 or absf(float(banner.get_meta("goal_z")) - z) > 0.5
		if moved:
			var fx := float(banner.get_meta("goal_x", x))
			var fz := float(banner.get_meta("goal_z", z))
			banner.set_meta("goal_x", x)
			banner.set_meta("goal_z", z)
			var march := _last_travel(id) if had and not _first_sync else {}
			if _march_fits(march, x, z):
				_start_march(id, march)  # the banner walks the path (_process)
			else:
				_marching.erase(id)
				banner.set_meta("wx", x)
				banner.set_meta("wz", z)
				if had and id == OverlandModule.PARTY and not _first_sync:
					_follow_party(fx, fz, x, z)
		streamer.set_focus(id, x, z)
		if not _marching.has(id):
			atlas.set_marker("party_" + id, Vector2(data.m_to_px(x), data.m_to_px(z)))
	if _first_sync:
		var main := OverlandModule.party(st)
		if not main.is_empty():
			cam.look_at_world(float(main["x_m"]), float(main["z_m"]), true)
		_first_sync = false
	_sync_pins(OverlandModule.markers(st))
	_sync_reveals(st)
	_sync_trail(st)
	_sync_report()
	_sync_supplies(st)
	_sync_sky(st)
	_sync_destinations(st)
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
		_refresh_dm_travel(st)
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
	var find := Screen.button("Find the party", &"FlatButton", focus_party)
	find.tooltip_text = "Bring the view back to the party's banner (F or Home)."
	row.add_child(find)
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
	dest_pick = OptionButton.new()
	dest_pick.name = "Destination"
	dest_pick.fit_to_longest_item = false
	dest_pick.tooltip_text = "Where the party can go: every place on your map, nearest first, with the miles and days along the roads you know. Pick one to measure the way there."
	dest_pick.item_selected.connect(_on_destination)
	box.add_child(dest_pick)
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
	pace_control.tooltip_text = "How fast the party travels: slow 18, normal 24, fast 30 miles a day. Fast: -5 to passive Perception; slow: the party can move stealthily."
	pace_row.add_child(pace_control)
	var day_row := HBoxContainer.new()
	day_row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	box.add_child(day_row)
	hours_pick = OptionButton.new()
	hours_pick.name = "Hours"
	for h: int in HOURS:
		hours_pick.add_item("%d hours a day%s" % [h, "" if h <= OverlandModule.DAY_HOURS else " (forced march)"])
	hours_pick.tooltip_text = "Past 8 hours a day, every traveller makes a Con save each extra hour (DC 10 + 1 per hour) or gains a level of exhaustion."
	hours_pick.item_selected.connect(func(_i: int) -> void: _refresh_trip())
	day_row.add_child(hours_pick)
	follow_roads = CheckButton.new()
	follow_roads.text = "Follow roads"
	follow_roads.button_pressed = true
	follow_roads.tooltip_text = "The ruler takes a known road when one runs near both ends."
	follow_roads.toggled.connect(func(_on: bool) -> void: _reroute())
	day_row.add_child(follow_roads)
	supplies_label = Screen.label("", &"Muted")
	box.add_child(supplies_label)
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
	clear_button.tooltip_text = "Remove the measuring line (Esc)."
	buttons.add_child(clear_button)
	var mine := Screen.button("Clear my pings", &"FlatButton", clear_my_pings)
	mine.tooltip_text = "Remove the pings you put on the map."
	buttons.add_child(mine)
	report_box = VBoxContainer.new()
	report_box.name = "Journey"
	report_box.add_theme_constant_override("separation", UiTokens.SPACE_1)
	report_box.visible = false
	box.add_child(report_box)
	report_box.add_child(HSeparator.new())
	report_label = Screen.label("", &"", true)
	report_label.custom_minimum_size.x = 400
	report_box.add_child(report_label)
	report_actions = HFlowContainer.new()
	report_actions.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	report_actions.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	report_box.add_child(report_actions)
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
	players_move_toggle.tooltip_text = "Let players set the pace and start journeys themselves (you still see every encounter roll)."
	players_move_toggle.toggled.connect(func(on: bool) -> void: send(OverlandModule.RULES, {"players_move": on}))
	box.add_child(players_move_toggle)
	var reveal_row := HBoxContainer.new()
	reveal_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	box.add_child(reveal_row)
	reveal_pick = OptionButton.new()
	reveal_pick.custom_minimum_size.x = 200
	reveal_pick.fit_to_longest_item = false
	reveal_pick.item_selected.connect(func(_i: int) -> void: _refresh_reveal_button())
	reveal_pick.tooltip_text = "A hidden place or road from your campaign file."
	reveal_row.add_child(reveal_pick)
	reveal_button = Screen.button("Reveal", &"FlatButton", _toggle_reveal)
	reveal_button.tooltip_text = "Show the chosen place or road to the players (or hide it again). Revealed places also show their 3D site."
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
	known_button = Screen.button("Reveal what the party knows", &"FlatButton", reveal_known)
	known_button.tooltip_text = "Shows players every place and road the campaign file marks as known to the party (Undo hides them)."
	known_button.disabled = _file_doc.is_empty()
	box.add_child(known_button)
	box.add_child(HSeparator.new())
	encounter_pick = OptionButton.new()
	encounter_pick.name = "Encounters"
	for lv: Dictionary in ENCOUNTER_LEVELS:
		encounter_pick.add_item(String(lv["label"]))
	encounter_pick.tooltip_text = "A secret d20 check for each day on the road; a hit halts the march where it happens. Only you see the rolls."
	encounter_pick.item_selected.connect(func(i: int) -> void: send(OverlandModule.RULES, {"encounter_on": int(ENCOUNTER_LEVELS[i]["on"])}))
	box.add_child(encounter_pick)
	var food := HBoxContainer.new()
	food.add_theme_constant_override("separation", UiTokens.SPACE_2)
	box.add_child(food)
	food.add_child(Screen.label("Rations", &"Muted"))
	rations_spin = SpinBox.new()
	rations_spin.min_value = -1
	rations_spin.max_value = OverlandModule.MAX_RATIONS
	rations_spin.tooltip_text = "Days of food the party carries in all (one per traveller per day); -1 stops counting."
	food.add_child(rations_spin)
	food.add_child(Screen.label("Travellers", &"Muted"))
	size_spin = SpinBox.new()
	size_spin.min_value = 0
	size_spin.max_value = OverlandModule.MAX_SIZE
	size_spin.tooltip_text = "How many travellers eat from the supplies (one ration each per day on the road)."
	food.add_child(size_spin)
	var set_food := Screen.button("Set", &"FlatButton", func() -> void: send(OverlandModule.SUPPLIES, {"rations": int(rations_spin.value), "size": int(size_spin.value)}))
	set_food.tooltip_text = "Save the rations and the number of travellers."
	food.add_child(set_food)
	set_here_button = Screen.button("Put the party at the ruler's end", &"FlatButton", put_party_here)
	set_here_button.tooltip_text = "Moves the banner without travel time (to start a session somewhere)."
	box.add_child(set_here_button)
	place_maps = HFlowContainer.new()
	place_maps.name = "PlaceMaps"
	place_maps.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	box.add_child(place_maps)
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
	travel_button.tooltip_text = "March the party along the measured way: days pass on the calendar, food is eaten, and the road may hold encounters." if may_move() else "Only the DM moves the party. The DM can let players travel."
	clear_button.disabled = ruler_xs.is_empty()
	if ruler_xs.size() < 2:
		trip_label.text = "Click the map to measure a trip"
		trip_label.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
		return
	var total := ruler_length()
	var pace := String(OverlandModule.party(state()).get("pace", OverlandPlaces.DEFAULT_PACE))
	var hours := _hours()
	var days := data.travel_days(total, pace) * float(OverlandModule.DAY_HOURS) / float(hours)
	var text := "%s to %s" % [OverlandPlaces.describe(WorldData.m_to_miles(total), days), ruler_name]
	if not ruler_route.is_empty():
		text += " along " + _route_name(ruler_route)
	if hours > OverlandModule.DAY_HOURS:
		text += " (forced march)"
	trip_label.text = text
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


## Measures from the party (or, with `add`, from the last stop) to world (x, z), along the roads when one helps.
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
	if not add or ruler_stops.is_empty():
		ruler_stops = [Vector2(float(p["x_m"]), float(p["z_m"]))]
	ruler_stops.append(Vector2(x, z))
	_reroute()


## The ruler's path through its stops: each leg along the best known road, or straight.
func _reroute() -> void:
	ruler_xs = PackedFloat64Array()
	ruler_zs = PackedFloat64Array()
	ruler_route = ""
	if ruler_stops.size() >= 2:
		var roads := _roads() if follow_roads == null or follow_roads.button_pressed else {}
		var furthest := 0.0
		var path := PackedVector2Array([ruler_stops[0]])
		for i: int in range(1, ruler_stops.size()):
			var leg := PackedVector2Array([ruler_stops[i - 1], ruler_stops[i]])
			var best := OverlandPaths.best_route(roads, ruler_stops[i - 1], ruler_stops[i])
			if not best.is_empty():
				leg = best["path"]
				if float(best["metres"]) > furthest:
					furthest = float(best["metres"])
					ruler_route = String(best["id"])
			for k: int in range(1, leg.size()):
				path.append(leg[k])
		for q: Vector2 in OverlandPaths.clean(path):
			ruler_xs.append(q.x)
			ruler_zs.append(q.y)
	_rebuild_ruler()
	_refresh_trip()


## The roads this viewer knows, {id: points in metres}: all the campaign's for the DM, revealed ones for players.
func _roads() -> Dictionary:
	var out := {}
	var table: Variant = OverlandModule.reveal_table.get("route", {}) if dm else OverlandModule.revealed(state(), "route")
	if not (table is Dictionary):
		return out
	for id: Variant in (table as Dictionary):
		var d: Variant = (table as Dictionary)[id]
		if d is Dictionary:
			var pts := OverlandPaths.from_array((d as Dictionary).get("points", []))
			if pts.size() >= 2:
				out[String(id)] = pts
	return out


## A road's name: the campaign file's for the DM, "the road" for players.
func _route_name(id: String) -> String:
	if dm:
		for r: Variant in _file_doc.get("routes", []):
			if r is Dictionary and String((r as Dictionary).get("id", "")) == id:
				var n := String((r as Dictionary).get("name", ""))
				return n if not n.is_empty() else id
	return "the road"


func _hours() -> int:
	if hours_pick == null or hours_pick.selected < 0:
		return OverlandModule.DAY_HOURS
	return HOURS[hours_pick.selected]


func clear_ruler() -> void:
	ruler_stops.clear()
	ruler_route = ""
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


## Marches the party along the ruler's path (the DM, or players when the DM allows it): the host works out the
## days, the calendar, food and the DM's encounter checks.
func travel() -> void:
	if ruler_xs.size() < 2:
		return
	var path: Array = []
	for i: int in ruler_xs.size():
		path.append([ruler_xs[i], ruler_zs[i]])
	var payload := {"path": path, "pace": String(OverlandModule.party(state()).get("pace", OverlandPlaces.DEFAULT_PACE)), "hours": _hours()}
	if not ruler_place.is_empty():
		payload["to"] = ruler_place
	if not ruler_route.is_empty():
		payload["route"] = ruler_route
	if send(OverlandModule.TRAVEL, payload).ok:
		clear_ruler()


## The DM puts the banner at the ruler's end without travel time (a session that starts somewhere else).
func put_party_here() -> void:
	if ruler_xs.size() < 2:
		show_toast("Click the map where the party should be first.")
		return
	var payload := {"x_m": ruler_xs[ruler_xs.size() - 1], "z_m": ruler_zs[ruler_zs.size() - 1]}
	if not ruler_place.is_empty():
		payload["place"] = ruler_place
	if send(OverlandModule.MOVE, payload).ok:
		clear_ruler()


## The places and roads the campaign file marks as known to the party, revealed to players (the DM).
func reveal_known() -> void:
	if not dm or _file_doc.is_empty():
		return
	if send(OverlandModule.REVEAL_KNOWN, OverlandSecrets.known(_file_doc)).ok:
		show_toast("Players now see the places and roads the party knows. Undo hides them again.")


## The first time the DM opens a table's overland map: reveal what the party already knows (once; undoable).
func _maybe_reveal_known() -> void:
	if not dm or _file_doc.is_empty() or OverlandModule.known_done(state()):
		return
	var ids := OverlandSecrets.known(_file_doc)
	if (ids["place"] as Array).is_empty() and (ids["route"] as Array).is_empty():
		return
	reveal_known()


# ------------------------------------------------------------------------------------------------ journeys

func _store() -> StateStore:
	if practice:
		return _local
	return Store.seat.store if Store.seat != null else null


## The newest travel event of a party (its payload), from the last few events; {} when there is none.
func _last_travel(id: String) -> Dictionary:
	var e := _last_travel_event(id)
	return e.payload if e != null else {}


func _last_travel_event(id: String = OverlandModule.PARTY) -> GameEvent:
	var st := _store()
	if st == null:
		return null
	var h := st.history
	for i: int in range(h.size() - 1, maxi(-1, h.size() - 40), -1):
		var e := h[i]
		if e.type == OverlandModule.MOVED and String(e.payload.get("party", OverlandModule.PARTY)) == id:
			return null
		if e.type == OverlandModule.TRAVELLED and String(e.payload.get("party", OverlandModule.PARTY)) == id:
			return e
	return null


func _march_fits(march: Dictionary, x: float, z: float) -> bool:
	if march.is_empty() or bool(march.get("undo", false)):
		return false
	var path: Variant = march.get("path", [])
	return path is Array and (path as Array).size() >= 2 and Vector2(float(march.get("x_m", 0.0)) - x, float(march.get("z_m", 0.0)) - z).length() < 1.0


## The banner walks the path over a few seconds; the camera pulls back to watch it and comes down at the end.
func _start_march(id: String, march: Dictionary) -> void:
	var path := OverlandPaths.from_array(march.get("path", []))
	var length := OverlandPaths.length(path)
	var m := {"path": path, "len": length, "t": 0.0, "dur": clampf(MARCH_MIN_S + float(march.get("days", 0.0)) * 0.6, MARCH_MIN_S, MARCH_MAX_S)}
	if id == OverlandModule.PARTY and cam != null:
		m["back_to"] = cam.want_dist
		var far := Vector2(cam.want_x - path[0].x, cam.want_z - path[0].y).length() > 6000.0
		cam.look_at_world(path[0].x, path[0].y, far)
		cam.set_distance(clampf(length * 0.45, 600.0, 400000.0))
	_marching[id] = m
	if _banners.has(id):
		_banners[id].set_meta("wx", path[0].x)
		_banners[id].set_meta("wz", path[0].y)


func _step_marches(delta: float) -> void:
	for id: String in _marching.keys():
		var m: Dictionary = _marching[id]
		m["t"] = float(m["t"]) + delta
		var f := clampf(float(m["t"]) / maxf(0.01, float(m["dur"])), 0.0, 1.0)
		var at := OverlandPaths.point_at(m["path"] as PackedVector2Array, float(m["len"]) * f * f * (3.0 - 2.0 * f))
		if _banners.has(id):
			_banners[id].set_meta("wx", at.x)
			_banners[id].set_meta("wz", at.y)
		atlas.set_marker("party_" + id, Vector2(data.m_to_px(at.x), data.m_to_px(at.y)))
		if id == OverlandModule.PARTY:
			cam.look_at_world(at.x, at.y, false)
		if f >= 1.0:
			_marching.erase(id)
			if m.has("back_to"):
				cam.set_distance(minf(float(m["back_to"]), 900.0))


## Is a party's banner still walking?
func marching(id: String = OverlandModule.PARTY) -> bool:
	return _marching.has(id)


## Where the party has been: a line on the ground behind the banner.
func _sync_trail(st: Dictionary) -> void:
	var t := OverlandModule.trail(st)
	var sig := "%d|%s" % [t.size(), str(t[t.size() - 1]) if not t.is_empty() else ""]
	if sig == _trail_sig or _trail_node == null:
		return
	_trail_sig = sig
	if t.size() < 2:
		_trail_node.mesh = null
		return
	var xs := PackedFloat64Array()
	var zs := PackedFloat64Array()
	for q: Vector2 in t:
		xs.append(q.x)
		zs.append(q.y)
	_trail_node.mesh = OverlandPieces.ruler_mesh(data, xs, zs, _trail_mat, OverlandPieces.TRAIL)
	_trail_node.set_meta("wx", xs[0])
	_trail_node.set_meta("wz", zs[0])


func _sync_supplies(st: Dictionary) -> void:
	var p := OverlandModule.party(st)
	var r := int(p.get("rations", -1))
	var n := int(p.get("size", 0))
	var lasts := floori(float(r) / maxf(1.0, float(n)))
	supplies_label.text = "Food isn't being counted" if r < 0 or n <= 0 else "Food: %d %s for %d travellers (about %d %s)" % [r, "ration" if r == 1 else "rations", n, lasts, "day" if lasts == 1 else "days"]


## The last journey, for everyone: how far, how long, food and forced-march saves; the DM also sees the
## encounter rolls and gets the road's battle map and quick exhaustion buttons.
func _sync_report() -> void:
	if report_box == null:
		return
	var e := _last_travel_event()
	if e == null:
		report_box.visible = false
		_report_seq = -1
		return
	if e.seq == _report_seq and e.seq != 0:
		return
	_report_seq = e.seq
	show_report(e.payload)


func show_report(p: Dictionary) -> void:
	for c: Node in report_actions.get_children():
		c.queue_free()
	if bool(p.get("undo", false)):
		report_box.visible = false
		return
	report_box.visible = true
	var lines: Array[String] = []
	var trip := OverlandPlaces.describe(OverlandPlaces.miles(float(p.get("metres", 0.0))), float(p.get("days", 0.0)))
	var on_road := int(p.get("days_on_road", 1))
	if bool(p.get("arrived", true)):
		lines.append("Arrived: %s, on the road %d %s." % [trip, on_road, "day" if on_road == 1 else "days"])
	else:
		lines.append("The march halted on day %d, after %s." % [on_road, trip])
	var eaten := int(p.get("eaten", 0))
	var short := int(p.get("short", 0))
	if eaten > 0 or short > 0:
		var food := "Ate %d %s; %d left." % [eaten, "ration" if eaten == 1 else "rations", maxi(0, int(p.get("rations", 0)))]
		if short > 0:
			food += " Short by %d: those without food tire (after 3 + Con modifier days, exhaustion)." % short
		lines.append(food)
	var forced: Dictionary = p.get("forced", {}) if p.get("forced") is Dictionary else {}
	var dcs: Array = forced.get("dcs", []) if forced.get("dcs") is Array else []
	var forced_days := int(forced.get("days", 0))
	if not dcs.is_empty() and forced_days > 0:
		var dc_text: Array[String] = []
		for dc: Variant in dcs:
			dc_text.append(str(int(dc)))
		lines.append("Forced march: on %d %s every traveller makes Con saves (DC %s); each failure is a level of exhaustion." % [forced_days, "day" if forced_days == 1 else "days", ", ".join(dc_text)])
	var stop: Dictionary = p.get("stop", {}) if p.get("stop") is Dictionary else {}
	if dm and p.has("checks"):
		var rolls: Array[String] = []
		for c: Variant in (p.get("checks", []) as Array):
			if c is Dictionary:
				rolls.append(str(int((c as Dictionary).get("roll", 0))))
		if int(p.get("encounter_on", 0)) <= 0:
			lines.append("No encounter checks.")
		else:
			var t := "Encounter checks (d20, %d+): %s" % [int(p.get("encounter_on", 0)), ", ".join(rolls)]
			t += (", an encounter on day %d, %s." % [int(stop.get("day", 0)), String(stop.get("time", ""))]) if not stop.is_empty() else ", a quiet road."
			lines.append(t)
	report_label.text = "\n".join(lines)
	if not dm:
		return
	if not stop.is_empty():
		var road := _interior_for_route(String(p.get("route", "")))
		if not road.is_empty():
			var open := Screen.button("Open the road map", &"PrimaryButton", func() -> void: open_interior(road))
			open.tooltip_text = "Put the road's battle map on the table for this encounter and go there."
			report_actions.add_child(open)
	if (not dcs.is_empty() and forced_days > 0) or short > 0:
		_add_exhaustion_buttons()


func _add_exhaustion_buttons() -> void:
	if practice or not Store.registry.has_command(CharacterModule.CONDITION_ADD):
		return
	for c: Dictionary in CharacterModule.characters(state()):
		var id := String(c.get("id", ""))
		var hero_name := String((c.get("sheet", {}) as Dictionary).get("name", id))
		if id.is_empty():
			continue
		var b := Screen.button("+1 exhaustion: " + hero_name, &"FlatButton", func() -> void: send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "exhaustion"}))
		b.tooltip_text = "For a failed save"
		report_actions.add_child(b)


# ------------------------------------------------------------------------------------------------ where to go

## The places this viewer can travel to, nearest first, with the way's miles and days (along known roads).
func _sync_destinations(st: Dictionary) -> void:
	if dest_pick == null or data == null:
		return
	var p := OverlandModule.party(st)
	if p.is_empty():
		return
	var from := Vector2(float(p["x_m"]), float(p["z_m"]))
	var pace := String(p.get("pace", OverlandPlaces.DEFAULT_PACE))
	var sig := "%d|%d|%s|%d|%d|%d" % [roundi(from.x / 200.0), roundi(from.y / 200.0), pace, _hours(), OverlandModule.revealed(st, "place").size(), OverlandModule.revealed(st, "route").size()]
	if sig == _dest_sig:
		return
	_dest_sig = sig
	var roads := _roads()
	var found: Array[Dictionary] = []
	var seen := {}
	for pl in data.places:
		var id := String(pl.get("id", ""))
		if String(pl.get("kind", "")) == "sea" or seen.has(id):
			continue
		var site := data.site(id)
		var pos: Array = pl.get("pos", [0, 0])
		seen[id] = true
		found.append({"name": String(pl.get("name", id)), "x_m": float(site.get("x", float(pos[0]) * data.m_per_px)), "z_m": float(site.get("z", float(pos[1]) * data.m_per_px)), "hidden": false})
	for pl in WorldSecrets.places(_shown_doc, dm):
		var v: Vector2 = pl["pos"]
		found.append({"name": String(pl["name"]), "x_m": float(v.x) * data.m_per_px, "z_m": float(v.y) * data.m_per_px, "hidden": dm and not bool(pl["revealed"])})
	for d: Dictionary in found:
		var to := Vector2(float(d["x_m"]), float(d["z_m"]))
		var best := OverlandPaths.best_route(roads, from, to)
		d["metres"] = float(best["metres"]) if not best.is_empty() else from.distance_to(to)
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["metres"]) < float(b["metres"]))
	dest_pick.clear()
	_dest_entries.clear()
	dest_pick.add_item("Where to? Pick a place (%d)" % found.size())
	var mpd := OverlandPlaces.miles_per_day(pace) * float(_hours()) / float(OverlandModule.DAY_HOURS)
	for d: Dictionary in found:
		if float(d["metres"]) < 300.0:
			continue
		var mi := OverlandPlaces.miles(float(d["metres"]))
		dest_pick.add_item("%s%s · %s" % [String(d["name"]), "  (hidden)" if bool(d["hidden"]) else "", OverlandPlaces.describe(mi, mi / maxf(mpd, 0.1))])
		_dest_entries.append(d)
	dest_pick.select(0)


func _on_destination(i: int) -> void:
	if i <= 0 or i - 1 >= _dest_entries.size():
		return
	var d := _dest_entries[i - 1]
	measure_to(float(d["x_m"]), float(d["z_m"]))
	dest_pick.select(0)


# ------------------------------------------------------------------------------------------------ the DM's tools

func _refresh_dm_travel(st: Dictionary) -> void:
	var on := OverlandModule.encounter_on(st)
	var best := 0
	for i: int in ENCOUNTER_LEVELS.size():
		if absi(int(ENCOUNTER_LEVELS[i]["on"]) - on) < absi(int(ENCOUNTER_LEVELS[best]["on"]) - on):
			best = i
	encounter_pick.select(best)
	known_button.disabled = _file_doc.is_empty()
	var p := OverlandModule.party(st)
	if not rations_spin.get_line_edit().has_focus():
		rations_spin.set_value_no_signal(float(p.get("rations", -1)))
	if not size_spin.get_line_edit().has_focus():
		size_spin.set_value_no_signal(float(p.get("size", maxi(1, CharacterModule.characters(st).size()) if not practice else 4)))
	_sync_place_maps(p)


## The DM's interiors index (the campaign pack), or [] when this PC has none.
func _read_interiors() -> Array:
	var dir := TableInteriors.default_pack_dir()
	if dir.is_empty():
		return []
	var r := JsonUtil.read_file(dir.path_join(InteriorPack.INDEX))
	if not r.ok or not (r.value is Dictionary):
		return []
	var list: Variant = (r.value as Dictionary).get("interiors", [])
	return list if list is Array else []


## Buttons for the battle maps of the places near the party (the interiors pack's maps for that place).
func _sync_place_maps(p: Dictionary) -> void:
	if place_maps == null:
		return
	var near := {}
	if not p.is_empty():
		near = _nearest_place(float(p["x_m"]), float(p["z_m"]), NEAR_PLACE_M)
	var place_id := String(p.get("place", "")) if not String(p.get("place", "")).is_empty() else String(near.get("id", ""))
	var found: Array[Dictionary] = []
	if not place_id.is_empty() and not practice and Store.registry.has_command(TableModule.MAP_ACTIVATE):
		for v: Variant in _interiors:
			if v is Dictionary and String((v as Dictionary).get("place_id", "")) == place_id:
				found.append(v)
	var sig := place_id + ":" + str(found.size())
	if sig == _places_sig:
		return
	_places_sig = sig
	for c: Node in place_maps.get_children():
		c.queue_free()
	for it: Dictionary in found:
		var iid := String(it.get("id", ""))
		var b := Screen.button("Open map: " + String(it.get("name", iid)), &"FlatButton", func() -> void: open_interior(iid))
		b.tooltip_text = "Puts this place's battle map on the table and goes there."
		place_maps.add_child(b)


## The interiors-pack interior for a road (its place_id is the road's id or the start of it), or "".
func _interior_for_route(route: String) -> String:
	var best := ""
	var best_len := 0
	for v: Variant in _interiors:
		if not (v is Dictionary):
			continue
		var it: Dictionary = v
		var pid := String(it.get("place_id", ""))
		if pid.is_empty() or route.is_empty() or not route.begins_with(pid):
			continue
		if pid.length() > best_len:
			best_len = pid.length()
			best = String(it.get("id", ""))
	if best.is_empty():
		for v: Variant in _interiors:
			if v is Dictionary and String((v as Dictionary).get("kind", "")) == "outdoors" and String((v as Dictionary).get("id", "")).contains("road"):
				return String((v as Dictionary)["id"])
	return best


## Puts an interior's maps on the table (the interiors pack, skipping maps already there), makes its first
## map the one everyone sees, and goes back to the table.
func open_interior(interior_id: String) -> void:
	if practice or not Store.registry.has_command(TableModule.MAP_ACTIVATE):
		show_toast("Open a table first: battle maps live on the table.")
		return
	var dir := TableInteriors.default_pack_dir()
	if dir.is_empty():
		show_toast("There's no interiors pack on this PC.")
		return
	var r := InteriorPack.load_dir(dir, [interior_id], TableData.maps(state()))
	if not r.ok:
		show_toast(r.message)
		return
	for c: Dictionary in r.value["commands"]:
		var done := Store.request(StringName(c["type"]), c["payload"])
		if not done.ok and done.code != &"no_change":
			show_toast(done.message)
			return
	var first := ""
	for v: Variant in _interiors:
		if v is Dictionary and String((v as Dictionary).get("id", "")) == interior_id:
			var maps: Variant = (v as Dictionary).get("maps", [])
			if maps is Array and not (maps as Array).is_empty() and (maps as Array)[0] is Dictionary:
				first = InteriorPack.map_id_for(String(((maps as Array)[0] as Dictionary).get("file", "")))
	if first.is_empty():
		return
	var act := Store.request(TableModule.MAP_ACTIVATE, {"map": first})
	if act.ok or act.code == &"no_change":
		Bus.back()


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
	_step_marches(delta)
	cam.update_rig(delta)
	atmosphere.follow_altitude(cam, cam.altitude())
	if streamer != null and streamer.terrain != null:
		streamer.terrain.shadow_reach = atmosphere.sun.directional_shadow_max_distance
	var cam_pos := cam.global_position
	for id: String in _banners:
		_place(_banners[id], cam_pos, 22.0)
	for id: String in _pins:
		_place(_pins[id], cam_pos, 20.0)
	if _ruler_pin.visible:
		_place(_ruler_pin, cam_pos, 20.0)
	if _trail_node.mesh != null:
		_trail_node.position = Vector3(float(_trail_node.get_meta("wx")) - streamer.origin_x, 0.0, float(_trail_node.get_meta("wz")) - streamer.origin_z)
		_trail_mat.set_shader_parameter("alpha", 0.9)
		_trail_mat.set_shader_parameter("dash_m", clampf(cam.dist * 0.02, 2.0, 30000.0))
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
