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
const QuickRoom := preload("res://ui/screens/table/quick_room.gd")
const Places := preload("res://game/table/table_places.gd")
const PlacesByDay := preload("res://ui/screens/table/places_by_day.gd")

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
## The DM panel scrolls when its tools are taller than the window (ui_table #8).
var dm_scroll: ScrollContainer
## The DM can tuck the panel away (it covers the left of the map): a small "Table ▸" tab then brings it back.
var dm_collapsed := false
var dm_tab: Button
var dm_fold: Button
const DM_PANEL_TOP := 64.0      # px from the top when there's no toolbar across it
const DM_PANEL_BOTTOM := 96.0   # px kept free at the bottom (the dice tray and turn bar)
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
var _fight_was := false   # a fight was on at the last state change (QO-001: its start clears poses)
## The scenic loading screen over the first build, while models stream in and effects warm up.
var _entry_screen: SceneLoadingScreen
const READY_WAIT_S := 25.0   # the longest a loading screen waits for models before showing the table anyway


func _init() -> void:
	super()
	var cine := CinematicView.new()  # the 3D board in a 2:1 band with cinematic bars
	cine.container.name = "Board"
	add_child(cine)
	viewport = cine.viewport
	viewport.own_world_3d = true
	viewport.handle_input_locally = true
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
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
	_fight_was = CombatState.is_active(link.state())
	link.changed.connect(_on_state_changed)
	toolbar.attach(view)
	palette.attach(view)
	view.controller.tool_changed.connect(_on_tool_changed)
	view.controller.portal_selected.connect(_on_portal_selected)
	view.controller.trap_selected.connect(_on_trap_selected)
	view.trap_triggered.connect(_on_trap_triggered)
	view.trap_noticed.connect(_on_trap_noticed)
	if Net.seat != null:
		Net.lobby_changed.connect(_on_lobby)
		_on_lobby(Net.seat.lobby)
	_refresh_dm_panel()
	_on_selection([] as Array[String])
	_register_actions()
	if view.stream_models and is_inside_tree() and not view.map_id.is_empty():
		_entry_screen = SceneLoadingScreen.new()
		_entry_screen.open_in(get_tree())
		_entry_screen.show_destination(SpaceDirector.destination(link.state(), view.map_id,
			director.hero if director != null else "", link.is_dm))
		_cover_until_ready(_entry_screen)


## Keeps a loading screen up until the table can be shown without a hitch: every token's model has
## streamed in, the effects have compiled (VfxPlayer warm-up), and the board has been drawn twice so its
## shaders are compiled behind the screen. Then the screen finishes (or `done` runs, for the director).
func _cover_until_ready(screen: SceneLoadingScreen, done: Callable = Callable()) -> void:
	var start := Time.get_ticks_msec()
	var total := maxi(view.models_pending(), 1)
	while is_inside_tree() and Time.get_ticks_msec() - start < int(READY_WAIT_S * 1000.0):
		var left := view.models_pending()
		var vfx_ready := view.vfx == null or not is_instance_valid(view.vfx) or view.vfx.warmed
		if left == 0 and vfx_ready:
			break
		var f := 0.5 + 0.4 * (1.0 - float(left) / float(total))
		if screen != null and is_instance_valid(screen):
			screen.set_progress(f, "")
		elif director != null:
			director.progress(f)
		await get_tree().process_frame
	# the scene's spell and attack looks, readied behind the cover so their first cast doesn't hitch
	# (a 10-target fireball salvo: 10.8 ms -> 2.9 ms)
	if is_inside_tree() and view.stream_models and view.vfx != null and is_instance_valid(view.vfx) and link != null:
		await view.vfx.warm_for(VfxPlayer.looks_in(link.state()), {"max_targets": 8})
	if is_inside_tree():
		await get_tree().process_frame
		await get_tree().process_frame
	if done.is_valid():
		done.call()
	elif screen != null and screen == _entry_screen and is_instance_valid(screen):
		screen.finish()
		_entry_screen = null


func on_exit() -> void:
	if Net.lobby_changed.is_connected(_on_lobby):
		Net.lobby_changed.disconnect(_on_lobby)
	toolbar.detach()
	palette.detach()
	view.map_source = Callable()
	if director != null:
		director.queue_free()
		director = null
	if _entry_screen != null and is_instance_valid(_entry_screen):
		_entry_screen.finish()
	_entry_screen = null
	view.unbind()
	ModelStream.clear()
	TokenView.clear_shared()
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
	dm_scroll = ScrollContainer.new()
	dm_scroll.name = "DmScroll"
	dm_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dm_scroll.follow_focus = true
	dm_panel.add_child(dm_scroll)
	dm_box = VBoxContainer.new()
	dm_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	dm_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dm_box.minimum_size_changed.connect(_fit_dm_scroll)
	dm_scroll.add_child(dm_box)
	resized.connect(_fit_dm_scroll)
	toolbar.resized.connect(_fit_dm_scroll)
	dm_tab = Button.new()
	dm_tab.name = "DmTableTab"
	dm_tab.text = "Table ▸"
	dm_tab.tooltip_text = "Show the table tools again."
	dm_tab.focus_mode = Control.FOCUS_ALL
	dm_tab.custom_minimum_size.y = UiTokens.TARGET_MIN
	dm_tab.visible = false
	dm_tab.pressed.connect(_set_dm_collapsed.bind(false))
	hud.add_child(dm_tab)


## Tucks the DM's Table panel away to a small tab, or brings it back. Keyboard and controller focus follow
## the swap (the control that was pressed is about to hide).
func _set_dm_collapsed(on: bool) -> void:
	if dm_collapsed == on:
		return
	dm_collapsed = on
	_refresh_dm_panel()
	_fit_dm_scroll()
	var next: Button = dm_tab if on else dm_fold
	if next != null and next.is_visible_in_tree():
		next.grab_focus()


## The panel is as tall as its tools, up to the room between the toolbar and the bottom bar; past that it
## scrolls (a scroll container alone would shrink it to nothing: it doesn't pass its content's height up).
## It stays centred on the left edge, but never higher than just under the toolbar (ui_table's 1080p tour at
## 150 %: it ran off the top and bottom and covered the Ruler and Area tools).
func _fit_dm_scroll() -> void:
	if dm_scroll == null or dm_box == null or not is_inside_tree():
		return
	var h_total := size.y if size.y > 0.0 else get_viewport_rect().size.y
	var top := dm_panel_top()
	var box := dm_panel.get_theme_stylebox(&"panel")
	var pad := box.get_minimum_size().y if box != null else 0.0
	var room := maxf(h_total - top - DM_PANEL_BOTTOM - pad, 120.0)
	var want := dm_box.get_combined_minimum_size()
	dm_scroll.custom_minimum_size = Vector2(want.x, minf(want.y, room))
	var h := dm_scroll.custom_minimum_size.y + pad
	dm_panel.anchor_top = 0.0
	dm_panel.anchor_bottom = 0.0
	dm_panel.offset_top = maxf(top, minf((h_total - h) * 0.5, h_total - DM_PANEL_BOTTOM - h))
	dm_panel.offset_bottom = dm_panel.offset_top + h
	if dm_tab != null:
		dm_tab.position = Vector2(UiTokens.SPACE_4, top)


## Where the DM panel may start: just under the toolbar when it runs across the top, else DM_PANEL_TOP.
func dm_panel_top() -> float:
	var top := DM_PANEL_TOP
	if toolbar != null and toolbar.is_visible_in_tree():
		var r := toolbar.get_global_rect()
		var mine := get_global_rect().position.y
		if r.size.x >= r.size.y and r.position.y - mine < 200.0:
			top = maxf(top, r.end.y - mine + UiTokens.SPACE_2)
	return top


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
	var fight := CombatState.is_active(view.state())
	if fight and not _fight_was:
		_clear_poses_for_fight.call_deferred()
	_fight_was = fight
	var st := view.state()
	var vm := view.map()
	var sig := JsonUtil.stringify([TableData.maps(st).keys(), TableData.root(st).get("requests", {}), TableData.root(st).get("active_map", ""), TableData.settings(st),
		view.map_id, vm.get("environment"), vm.get("ambient"), _sky_phase(st), TableData.items(vm, "lights"), FireModule.burning(st, view.map_id).keys(),
		TableData.root(st).get("views", {}), (st.get(InteriorModule.ROOT, {}) as Dictionary).get("where", {})])
	if sig != _seen_sig:
		_seen_sig = sig
		_refresh_dm_panel.call_deferred()
	if not view.selected.is_empty():
		_on_selection.call_deferred(view.selected)
	elif not _portal.is_empty():
		_show_portal.call_deferred(_portal)
	elif not _trap.is_empty():
		_show_trap.call_deferred(_trap)


## The shown map's time of day (re-read on every change, so PowersModule.SKY_EVENTS refresh the picker).
func _sky_phase(st: Dictionary) -> String:
	if not st.has("powers"):
		return ""
	return String(PowersModule.sky(st, view.map_id).get("phase", ""))


func _refresh_dm_panel() -> void:
	for c in dm_box.get_children():
		c.queue_free()
	var is_dm := link != null and link.is_dm
	dm_panel.visible = is_dm and not dm_collapsed
	if dm_tab != null:
		dm_tab.visible = is_dm and dm_collapsed
	if not dm_panel.visible:
		return
	var st := view.state()
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var title := label("Practice table" if practice else "Table", &"Banner")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	dm_fold = button("◂", &"FlatButton", _set_dm_collapsed.bind(true))
	dm_fold.name = "DmFold"
	dm_fold.tooltip_text = "Tuck the table tools away to see more of the map."
	dm_fold.focus_mode = Control.FOCUS_ALL
	dm_fold.custom_minimum_size.x = UiTokens.TARGET_MIN
	head.add_child(dm_fold)
	dm_box.add_child(head)
	# maps
	var maps := TableData.maps(st)
	var pick := OptionButton.new()
	pick.tooltip_text = "The map everyone sees (unless you put someone on another map)"
	var ids := maps.keys()
	ids.sort()
	# grouped by story day when the pack says (days.json): "D2 · name", day order first
	var map_day := Places.day_of_maps(Places.days_in(TableInteriors.default_pack_dir()))
	if not map_day.is_empty():
		ids.sort_custom(func(a: Variant, b: Variant) -> bool:
			var da := int(map_day.get(a, 99))
			var db := int(map_day.get(b, 99))
			return da < db or (da == db and String(a) < String(b)))
	var active := String(TableData.root(st).get("active_map", ""))
	for i in ids.size():
		pick.add_item(Places.picker_text(String((maps[ids[i]] as Dictionary).get("name", ids[i])), int(map_day.get(ids[i], 0))))
		pick.set_item_metadata(i, String(ids[i]))
		if String(ids[i]) == active:
			pick.select(i)
	pick.item_selected.connect(func(i: int) -> void:
		view.request(TableModule.MAP_ACTIVATE, {"map": String(pick.get_item_metadata(i))}))
	dm_box.add_child(pick)
	var row := HBoxContainer.new()
	var imp := button("Import map…", &"FlatButton", _open_import)
	imp.tooltip_text = "Make a map from a battle-map picture: pick the image, then line its grid up."
	row.add_child(imp)
	var sample := button("Sample dungeon", &"FlatButton", _add_sample)
	sample.tooltip_text = "A ready-made dungeon map to try things on."
	row.add_child(sample)
	dm_box.add_child(row)
	# the DM's fallback: a blank room to build on, and the teleport back to it (ui/screens/table/quick_room.gd)
	var quick_row := HBoxContainer.new()
	var qr := button("Quick room…", &"FlatButton", _open_quick_room)
	qr.name = "QuickRoomButton"
	qr.tooltip_text = "A room to build on now (blank, a ready-made place or a copy of a built map): players wait, or keep playing while you build privately."
	qr.focus_mode = Control.FOCUS_ALL
	quick_row.add_child(qr)
	if not view.map().is_empty():
		var room_save := button("Save room…", &"FlatButton", func() -> void:
			var sd: Modal = QuickRoom.new()
			sd.call(&"setup_save", view.state(), view.map_id, func(r: Result) -> void:
				_on_message(("Saved \"%s\" to your rooms." % String((r.value as Dictionary).get("name", ""))) if r.ok else r.message, &"info" if r.ok else &"warning"))
			sd.open())
		room_save.name = "SaveRoomButton"
		room_save.tooltip_text = "Save this map (layout, floor, light, props, creatures) to your room library, to use again from Quick room…"
		quick_row.add_child(room_save)
	dm_box.add_child(quick_row)
	var away := QuickRoom.away_from_party(st, view.map_id)
	var where := QuickRoom.heroes_where(st)
	var here_n := 0
	for w in where:
		if String(w["space"]) == view.map_id:
			here_n += 1
	if away:
		var status := label(("Building %s privately: players don't see this." if here_n == 0 else "%s: %d of the party here; the others see their own map.")
			% ([String(view.map().get("name", "this map"))] if here_n == 0 else [String(view.map().get("name", "this map")), here_n]), &"Caption", true)
		status.name = "QuickRoomStatus"
		dm_box.add_child(status)
	var moves := VBoxContainer.new()
	if here_n < where.size():
		var bring := button("Bring players here…", &"PrimaryButton" if away else &"FlatButton", _open_bring_players.bind(false))
		bring.name = "BringPlayers"
		bring.tooltip_text = "Pick who comes to this map: their minis land here and their screens follow. Everyone else stays put."
		moves.add_child(bring)
	if away and here_n > 0:
		var back := button("Send players back…", &"FlatButton", _open_bring_players.bind(true))
		back.name = "SendPlayersBack"
		back.tooltip_text = "Pick who goes back to the party's map."
		moves.add_child(back)
	if away and not String((TableData.root(st).get("views", {}) as Dictionary).get(link.actor, "")).is_empty():
		var mine := button("Back to the party's map", &"FlatButton", func() -> void:
			view.request(TableModule.VIEW_ASSIGN, {"actor": link.actor, "map": ""}))
		mine.name = "DmBackToParty"
		mine.tooltip_text = "Only your own view goes back; nobody else moves."
		moves.add_child(mine)
	if moves.get_child_count() > 0:
		dm_box.add_child(moves)
	else:
		moves.free()
	var scene_row := HBoxContainer.new()
	var save_b := button("Save scene…", &"FlatButton", _save_scene)
	save_b.tooltip_text = "Save this map with its walls, doors, lights, terrain and props to a file."
	scene_row.add_child(save_b)
	var load_b := button("Load scene…", &"FlatButton", _load_scene)
	load_b.tooltip_text = "Open a scene you saved earlier."
	scene_row.add_child(load_b)
	dm_box.add_child(scene_row)
	if practice or (Store.registry != null and Store.registry.has_command(InteriorModule.USE)):
		var int_row := HBoxContainer.new()
		var pack := TableInteriors.default_pack_dir()
		var days := Places.days_in(pack)
		if not days.is_empty():
			var by_day := button("Places by day…", &"PrimaryButton", open_places_by_day.bind(pack))
			by_day.name = "PlacesByDayButton"
			by_day.focus_mode = Control.FOCUS_ALL
			by_day.tooltip_text = "Pick a story day, see its places and what happens there, and load just those."
			int_row.add_child(by_day)
		var quick := button("Load interiors" if days.is_empty() else "Load all", &"PrimaryButton" if days.is_empty() else &"FlatButton", func() -> void: load_interiors(pack))
		quick.name = "LoadInteriorsButton"
		quick.disabled = pack.is_empty()
		quick.tooltip_text = ("Builds every interior in %s: each floor as a map, with its doors and stairs." % pack) if not pack.is_empty() else "There's no interiors pack on this PC: choose its folder."
		int_row.add_child(quick)
		var folder := button("Interiors folder…", &"FlatButton", _pick_interiors)
		folder.tooltip_text = "Choose the folder of the interiors pack (the DM's pack of buildings and floors)."
		int_row.add_child(folder)
		dm_box.add_child(int_row)
		var send := button("Send heroes…", &"FlatButton", func() -> void: open_send_heroes())
		send.tooltip_text = "Put heroes (or everyone) somewhere else at once: another map, a door or stair there, or the world map."
		dm_box.add_child(send)
	_add_lighting(dm_box)
	_add_terrain(dm_box)
	_add_fire(dm_box)
	_add_traps(dm_box)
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
		cb.tooltip_text = String({"dm_approves_moves": "Players' moves wait for your Allow (they show under Requests).",
			"enforce_movement": "A token can't move further than its speed this round.",
			"shared_vision": "Every player sees what any hero sees, not only their own."}[key])
		cb.button_pressed = bool(TableData.setting(st, key, false))
		cb.toggled.connect(func(on: bool) -> void: view.request(TableModule.SETTINGS_UPDATE, {"patch": {key: on}}))
		dm_box.add_child(cb)
	var new_round := button("New round (reset movement)", &"FlatButton", func() -> void:
		view.request(TokenModule.RESET_MOVES, {"map": view.map_id}))
	new_round.tooltip_text = "Everyone gets their full movement again (outside a fight; fights do this each turn)."
	dm_box.add_child(new_round)
	# requests
	var reqs: Dictionary = TableData.root(st).get("requests", {})
	if not reqs.is_empty():
		dm_box.add_child(label("Requests", &"H3"))
	for rid: String in reqs:
		var r: Dictionary = reqs[rid]
		var line := HBoxContainer.new()
		var who := CharacterModule.actor_name(st, String(r.get("by", "")))
		if who.is_empty():
			who = "A player"
		var tok_id := String(r.get("token", ""))
		var tok_name := String(TableData.token(st, String(r.get("map", view.map_id)), tok_id).get("name", ""))
		var what := "%s wants to move %s (%d ft)" % [who, tok_name if not tok_name.is_empty() else "a token", roundi(float(r.get("cost_ft", 0)))] if String(r.get("kind", "")) == "move" else "%s asks to open a door" % who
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


func _open_quick_room() -> void:
	var dlg: Modal = QuickRoom.new()
	var scene := Callable(self, &"set_scene_for_quick_room") if has_method(&"set_scene_for_quick_room") else Callable()
	dlg.call(&"setup", link.request, view.state(), link.actor, scene, func(r: Result) -> void:
		if not r.ok:
			_on_message(r.message, &"warning"), TableInteriors.default_pack_dir(), view.map_id)
	dlg.open()


## "Bring players here…" (heroes not on the shown map come to it) or "Send players back…" (heroes on the
## shown map go to the party's map).
func open_bring_players(send_back: bool = false) -> void:
	_open_bring_players(send_back)


func _open_bring_players(send_back: bool) -> void:
	if link == null or not link.is_dm:
		return
	var st := view.state()
	var target := String(TableData.root(st).get("active_map", "")) if send_back else view.map_id
	var pick: Array[Dictionary] = []
	for w in QuickRoom.heroes_where(st):
		if (String(w["space"]) == view.map_id) == send_back:
			pick.append(w)
	if pick.is_empty() or target.is_empty():
		_on_message("There's nobody to move: put the party's minis on the table first.", &"info")
		return
	var dlg: Modal = QuickRoom.new()
	dlg.call(&"setup_bring", link.request, st, target, link.actor, pick, "Send players back" if send_back else "Bring players here",
		"Send back" if send_back else "Bring them", func(r: Result) -> void:
			if not r.ok:
				_on_message(r.message, &"warning"))
	dlg.open()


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


# ------------------------------------------------------------------------------------------------ lighting

## The DM's live lighting (D2-SYS-22): the time of day and weather look (environment preset), how dark the
## place is (ambient: bright, dim, dark — it drives vision and darkvision), and lights to place, put out,
## light again or remove. Every change goes through the host, so every screen follows at once.
func _add_lighting(box: VBoxContainer) -> void:
	var m := view.map()
	if m.is_empty():
		return
	box.add_child(label("Light and time of day", &"Caption"))
	var row := HBoxContainer.new()
	var env := OptionButton.new()
	env.tooltip_text = "The look of the place: time of day, weather, torchlight"
	var current := String(m.get("environment", ""))
	var i := 0
	for pid: Variant in TableEnvironment.preset_ids():
		env.add_item(String(pid).capitalize())
		env.set_item_metadata(i, String(pid))
		if String(pid) == current:
			env.select(i)
		i += 1
	env.item_selected.connect(func(n: int) -> void:
		set_lighting({"environment": String(env.get_item_metadata(n))}))
	row.add_child(env)
	var amb := OptionButton.new()
	amb.tooltip_text = "How much light there is everywhere: it decides who can see what (darkvision, torches)"
	var amb_now := String(m.get("ambient", "bright"))
	for a in TableModule.AMBIENTS.size():
		amb.add_item(String(TableModule.AMBIENTS[a]).capitalize())
		amb.set_item_metadata(a, String(TableModule.AMBIENTS[a]))
		if String(TableModule.AMBIENTS[a]) == amb_now:
			amb.select(a)
	amb.item_selected.connect(func(n: int) -> void:
		set_lighting({"ambient": String(amb.get_item_metadata(n))}))
	row.add_child(amb)
	box.add_child(row)
	_add_time_of_day(box)
	var place := HBoxContainer.new()
	var kind := OptionButton.new()
	for k: String in LIGHT_KINDS:
		kind.add_item(k.capitalize())
	kind.tooltip_text = "Which light to place: torch, lantern, campfire, candle or brazier."
	place.add_child(kind)
	place.add_child(button("Place light…", &"FlatButton", func() -> void:
		var what: String = LIGHT_KINDS[maxi(kind.selected, 0)]
		view.controller.ask_point("Click where the %s goes" % what, func(cell: Vector2) -> void:
			place_light(what, cell))))
	(place.get_child(-1) as Control).tooltip_text = "Then click the square where it goes. Lights decide who can see what."
	box.add_child(place)
	var lights := TableData.items(m, "lights")
	var lids := lights.keys()
	lids.sort()
	for lid: Variant in lids.slice(0, 12):
		var l: Dictionary = lights[lid]
		var lrow := HBoxContainer.new()
		var on := bool(l.get("enabled", true))
		var name_l := label("%s (%d, %d)" % [String(l.get("label", "light")).capitalize(), int(l.get("x", 0)), int(l.get("y", 0))], &"Caption")
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lrow.add_child(name_l)
		lrow.add_child(button("Put out" if on else "Light", &"FlatButton", func() -> void:
			view.request(WallModule.LIGHT_UPDATE, {"map": view.map_id, "id": String(lid), "patch": {"enabled": not on}})))
		(lrow.get_child(-1) as Control).tooltip_text = "Put this light out." if on else "Light it again."
		lrow.add_child(button("✕", &"FlatButton", func() -> void:
			view.request(WallModule.LIGHT_DELETE, {"map": view.map_id, "id": String(lid)})))
		(lrow.get_child(-1) as Control).tooltip_text = "Remove this light (Ctrl+Z brings it back)."
		box.add_child(lrow)


const LIGHT_KINDS: Array[String] = ["torch", "lantern", "campfire", "candle", "brazier"]
const LIGHT_PRESET := {"torch": "torch", "lantern": "hooded_lantern", "campfire": "campfire", "candle": "candle", "brazier": "brazier"}


## Changes this map's look or light level live: {"environment": preset id} and/or {"ambient": level}.
func set_lighting(patch: Dictionary) -> Result:
	return view.request(TableModule.MAP_UPDATE, {"map": view.map_id, "patch": patch})


## Puts a torch, lantern, campfire, candle or brazier on a square (its light and its fixture).
func place_light(kind: String, cell: Vector2) -> Result:
	return view.request(WallModule.LIGHT_CREATE, {"map": view.map_id, "light": {"at": [cell.x, cell.y],
		"preset": String(LIGHT_PRESET.get(kind, "torch")), "label": "standing torch" if kind == "torch" else kind, "height": 0.0 if kind == "campfire" else 6.0}})


# ------------------------------------------------------------------------------------------------ terrain

## Tall grass and other cover areas (D2-SYS-23): drag out a rectangle by clicking two corners. Tall grass is
## difficult terrain, lightly obscures Medium creatures and heavily obscures Small ones; DM-run creatures in
## it stay hidden from players until spotted or right next to them.
func _add_terrain(box: VBoxContainer) -> void:
	if view.map().is_empty():
		return
	var row := HBoxContainer.new()
	var kind := OptionButton.new()
	for k: String in TERRAIN_TOOLS:
		kind.add_item(String(WallModule.TERRAIN_KINDS.get(k, {}).get("label", k.capitalize())) if WallModule.TERRAIN_KINDS.has(k) else "Difficult terrain")
	kind.tooltip_text = "Which kind of area: tall grass and undergrowth hide small creatures; all of them slow movement."
	row.add_child(kind)
	row.add_child(button("Area…", &"FlatButton", func() -> void:
		var k: String = TERRAIN_TOOLS[maxi(kind.selected, 0)]
		view.controller.ask_point("Click one corner of the area", func(a: Vector2) -> void:
			view.controller.ask_point("Click the opposite corner", func(b: Vector2) -> void:
				add_terrain_rect(k, a, b)))))
	(row.get_child(-1) as Control).tooltip_text = "Then click two opposite corners on the map."
	row.add_child(button("Remove…", &"FlatButton", func() -> void:
		view.controller.ask_point("Click inside the area to remove", func(c: Vector2) -> void:
			remove_terrain_at(c))))
	(row.get_child(-1) as Control).tooltip_text = "Then click inside the area to take away."
	box.add_child(row)


const TERRAIN_TOOLS: Array[String] = ["tall_grass", "undergrowth", "fog", "difficult"]


## A rectangular terrain area of `kind` between two clicked cells (whole squares, both included).
func add_terrain_rect(kind: String, a: Vector2, b: Vector2) -> Result:
	var lo := Vector2(floorf(minf(a.x, b.x)), floorf(minf(a.y, b.y)))
	var hi := Vector2(floorf(maxf(a.x, b.x)) + 1.0, floorf(maxf(a.y, b.y)) + 1.0)
	var payload := {"map": view.map_id, "poly": [[lo.x, lo.y], [hi.x, lo.y], [hi.x, hi.y], [lo.x, hi.y]]}
	if WallModule.TERRAIN_KINDS.has(kind):
		payload["kind"] = kind
	var r := view.request(WallModule.TERRAIN_CREATE, payload)
	if not r.ok:
		_on_message(r.message, &"warning")
	return r


func remove_terrain_at(c: Vector2) -> void:
	var terr := TableData.items(view.map(), "terrain")
	for id: Variant in terr:
		var poly := PackedVector2Array()
		for v: Variant in (terr[id] as Dictionary).get("poly", []):
			poly.append(TableModule.point(v))
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(c, poly):
			view.request(WallModule.TERRAIN_DELETE, {"map": view.map_id, "id": String(id)})
			return
	_on_message("There's no terrain area there.", &"info")


# ------------------------------------------------------------------------------------------------ traps

## Hiding traps (D3-SYS-01): pick a kind and click its square. Click a trap (select tool) for its panel.
func _add_traps(box: VBoxContainer) -> void:
	if view.map().is_empty():
		return
	var row := HBoxContainer.new()
	var kind := OptionButton.new()
	var kinds := TrapModule.KINDS.keys()
	for k: Variant in kinds:
		kind.add_item(String((TrapModule.KINDS[k] as Dictionary)["label"]))
	kind.tooltip_text = "Which trap to hide."
	row.add_child(kind)
	row.add_child(button("Hide a trap…", &"FlatButton", func() -> void:
		var k := String(kinds[maxi(kind.selected, 0)])
		view.controller.ask_point("Click the square the trap is on", func(cell: Vector2) -> void:
			var r := view.request(TrapModule.SET, {"map": view.map_id, "trap": {"kind": k, "at": [cell.x, cell.y]}})
			if not r.ok:
				_on_message(r.message, &"warning"))))
	(row.get_child(-1) as Control).tooltip_text = "Then click its square. Only you see it; heroes may notice it as they pass."
	box.add_child(row)


var _trap := ""        # the trap whose panel is open
var _trap_victim := ""  # the token that set it off, when it just went off


func _on_trap_selected(id: String) -> void:
	_trap_victim = ""
	_show_trap(id)


func _on_trap_triggered(trap_id: String, token_id: String) -> void:
	view.request(TrapModule.SPRING, {"map": view.map_id, "id": trap_id, "token": token_id})
	var t := TableData.item(view.map(), TrapModule.COLL, trap_id)
	var who := String(TableData.item(view.map(), "tokens", token_id).get("name", "Someone"))
	_on_message("%s set off the %s: %s." % [who, String(t.get("label", "trap")).to_lower(), TrapModule.effect_text(t)], &"warning")
	_trap_victim = token_id
	view.select([] as Array[String])
	_show_trap(trap_id)


func _on_trap_noticed(trap_id: String, token_id: String) -> void:
	var t := TableData.item(view.map(), TrapModule.COLL, trap_id)
	var who := String(TableData.item(view.map(), "tokens", token_id).get("name", "A hero"))
	_on_message("%s comes near the hidden %s: passive Perception against DC %d (click the trap to mark it spotted)." % [
		who, String(t.get("label", "trap")).to_lower(), int(t.get("dc_spot", 10))], &"info")


## A trap's panel for the DM: what it does, who spotted it, and spot / reveal / disarm / spring / remove; after
## it went off under a mini, the damage to apply.
func _show_trap(id: String) -> void:
	_trap = id
	for c in context_box.get_children():
		c.queue_free()
	var m := view.map()
	var t := TableData.item(m, TrapModule.COLL, id)
	context_panel.visible = not t.is_empty() and not palette_panel.visible
	if t.is_empty():
		_trap = ""
		return
	context_box.add_child(label(String(t.get("label", "Trap")), &"H3"))
	context_box.add_child(label("Spot DC %d · disarm DC %d · %s" % [int(t.get("dc_spot", 10)), int(t.get("dc_disarm", 10)), TrapModule.effect_text(t)], &"Caption", true))
	if not _trap_victim.is_empty() and not TableData.item(m, "tokens", _trap_victim).is_empty():
		var victim := _trap_victim
		var drow := HBoxContainer.new()
		var dmg := SpinBox.new()
		dmg.min_value = 0
		dmg.max_value = 200
		dmg.value = maxi(int(t.get("fall_ft", 0)) / 10, 1) * 3 + (1 if int(t.get("fall_ft", 0)) > 0 else 0)
		dmg.tooltip_text = "Roll %s and put the total here" % String(t.get("damage", "the damage"))
		drow.add_child(dmg)
		drow.add_child(button("Apply damage", &"PrimaryButton", func() -> void:
			_trap_damage(victim, int(dmg.value))
			_trap_victim = ""
			_show_trap(id)))
		context_box.add_child(drow)
	var owners := {}
	for tid: String in TableData.items(m, "tokens"):
		var tok := TableData.item(m, "tokens", tid)
		var o := String(tok.get("owner", ""))
		if not o.is_empty():
			owners[o] = String(tok.get("name", o))
	var by: Array = t.get("spotted_by", [])
	for o: Variant in owners:
		if by.has(o) or by.has("*"):
			continue
		var who := String(o)
		context_box.add_child(button("Spotted by %s" % owners[o], &"FlatButton", func() -> void:
			view.request(TrapModule.SPOT, {"map": view.map_id, "id": id, "actor": who})))
	var row := HBoxContainer.new()
	if bool(t.get("secret", true)) and not bool(t.get("sprung", false)):
		row.add_child(button("Show everyone", &"FlatButton", func() -> void:
			view.request(TrapModule.UPDATE, {"map": view.map_id, "id": id, "patch": {"secret": false}})))
	if bool(t.get("armed", true)):
		row.add_child(button("Disarmed", &"FlatButton", func() -> void:
			view.request(TrapModule.DISARM, {"map": view.map_id, "id": id})))
		row.add_child(button("Set it off", &"FlatButton", func() -> void:
			view.request(TrapModule.SPRING, {"map": view.map_id, "id": id})))
	row.add_child(button("Remove", &"DangerButton", func() -> void:
		view.request(TrapModule.DELETE, {"map": view.map_id, "id": id})
		_trap = ""
		context_panel.visible = false))
	context_box.add_child(row)


## A trap's damage to the mini that set it off: through the fight when it's in one, else off its hit points.
func _trap_damage(token_id: String, amount: int) -> void:
	if amount <= 0:
		return
	var targets: Array[String] = [token_id]
	deal_damage(targets, amount, "bludgeoning", "Trap")


# ------------------------------------------------------------------------------------------------ fire

## Fire (D2-SYS-43): set the selected prop or a square alight, spread it at the end of a round (the DM
## confirms), put it out. The flames, smoke and light come from the effects library.
func _add_fire(box: VBoxContainer) -> void:
	if view.map().is_empty():
		return
	var st := view.state()
	var burning := FireModule.burning(st, view.map_id)
	box.add_child(label("Fire%s" % ((": %d burning" % burning.size()) if not burning.is_empty() else ""), &"Caption"))
	var row := HBoxContainer.new()
	row.add_child(button("Set alight…", &"FlatButton", func() -> void:
		view.controller.ask_point("Click what catches fire (a prop, or a bare square)", func(cell: Vector2) -> void:
			ignite_at(cell))))
	row.add_child(button("Put out…", &"FlatButton", func() -> void:
		view.controller.ask_point("Click the fire to put out", func(cell: Vector2) -> void:
			var fid := FireModule.fire_at(view.state(), view.map_id, cell)
			if fid.is_empty():
				_on_message("There's no fire there.", &"info")
			else:
				view.request(FireModule.EXTINGUISH, {"map": view.map_id, "id": fid}))))
	(row.get_child(0) as Control).tooltip_text = "Then click a prop or a bare square to set it on fire. Fire spreads at the end of a round (you confirm)."
	(row.get_child(1) as Control).tooltip_text = "Then click a fire on the map to put it out."
	box.add_child(row)
	if burning.is_empty():
		return
	var spread := FireModule.spread_preview(st, view.map_id)
	var srow := HBoxContainer.new()
	var go := button("Spread (%d)" % spread.size() if not spread.is_empty() else "Nothing to spread to", &"FlatButton", func() -> void:
		view.request(FireModule.SPREAD, {"map": view.map_id}))
	go.disabled = spread.is_empty()
	go.tooltip_text = "The fire catches what's next to it: " + ", ".join(PackedStringArray(spread.map(func(f: Dictionary) -> String: return String(f.get("label", "")))))
	srow.add_child(go)
	srow.add_child(button("Put all out", &"DangerButton", func() -> void:
		view.request(FireModule.EXTINGUISH, {"map": view.map_id, "all": true})))
	box.add_child(srow)
	var hurt := FireModule.in_fire(st, view.map_id)
	if hurt.is_empty():
		return
	var brow := HBoxContainer.new()
	var dmg := SpinBox.new()
	dmg.min_value = 1
	dmg.max_value = 100
	dmg.value = 5
	dmg.suffix = "fire"
	dmg.tooltip_text = "Fire damage (the rules suggest %s) for each creature in the flames" % String(FireModule.rules().get("damage", "1d10"))
	brow.add_child(dmg)
	brow.add_child(button("Burn %d in the flames" % hurt.size(), &"FlatButton", func() -> void:
		burn_damage(FireModule.in_fire(view.state(), view.map_id), int(dmg.value))))
	box.add_child(brow)


## Fire damage to the creatures standing in the flames: through the fight when they're in it (resistances
## and all), else straight off their tokens' hit points.
func burn_damage(token_ids: Array[String], amount: int) -> void:
	deal_damage(token_ids, amount, "fire", "Fire")


## Damage to tokens: through the fight (CombatModule.DAMAGE, with resistances) for those in it, else straight
## off their tokens' hit points.
func deal_damage(token_ids: Array[String], amount: int, type: String, why: String) -> void:
	var st := view.state()
	var targets: Array[String] = []
	for tid in token_ids:
		var c := CombatState.by_token(st, view.map_id, tid) if CombatState.is_active(st) else {}
		if not c.is_empty():
			targets.append(String(c.get("id", "")))
		else:
			_change_hp(tid, -amount)
	if not targets.is_empty():
		view.request(CombatModule.DAMAGE, {"targets": targets, "amount": amount, "type": type, "label": why})


## Sets fire to the prop on (or nearest within half a square of) `cell`, else to the square itself.
func ignite_at(cell: Vector2) -> Result:
	var prop := FireModule.prop_at(view.map(), cell)
	var payload := {"map": view.map_id}
	if not prop.is_empty():
		payload["prop"] = prop
	else:
		payload["at"] = [floorf(cell.x) + 0.5, floorf(cell.y) + 0.5]
	var r := view.request(FireModule.IGNITE, payload)
	if not r.ok:
		_on_message(r.message, &"warning")
	return r


## Loads an interiors pack (index.json and its scene files) as table maps, doors and stairs. Maps already
## on the table are skipped, so loading twice is safe. `only` limits it to those interior ids.
func load_interiors(dir: String = "", only: Array = []) -> Result:
	var r := TableInteriors.load_pack(view.state(), view.request, dir, only)
	if not r.ok:
		_on_message(r.message, &"warning")
		return r
	var v: Dictionary = r.value
	var refused: Array = v["refused"]
	_on_message("Interiors loaded: %d maps%s." % [(v["maps"] as Array).size(), (", %d steps refused" % refused.size()) if not refused.is_empty() else ""], &"info")
	return r


## "Places by day…" (ui/screens/table/places_by_day.gd): the pack's days.json, a day at a time.
func open_places_by_day(dir: String = "") -> Modal:
	var pack := dir if not dir.is_empty() else TableInteriors.default_pack_dir()
	var dlg: Modal = PlacesByDay.new()
	dlg.call(&"setup", Places.days_in(pack), func(ids: Array) -> Result: return load_interiors(pack, ids),
		func(map_id: String) -> Result: return view.request(TableModule.MAP_ACTIVATE, {"map": map_id}),
		func(map_id: String) -> bool: return TableData.maps(view.state()).has(map_id))
	dlg.open()
	return dlg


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
		_trap = ""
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
		context_box.add_child(_pose_picker(id, tok))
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
		if link.is_dm and String(tok.get("owner", "")).is_empty() and bool(VisionQuery.obscured(view.map(), tok)["hides"]):
			var spot := CheckBox.new()
			spot.text = "Spotted (players see it in the %s)" % ("cover")
			spot.button_pressed = bool(tok.get("spotted", false))
			spot.toggled.connect(func(on: bool) -> void:
				view.request(TokenModule.UPDATE, {"map": view.map_id, "id": id, "patch": {"spotted": on}}))
			context_box.add_child(spot)
	context_box.add_child(button("Follow with the camera", &"FlatButton", func() -> void:
		view.camera.set_follow(view.tokens[id] as Node3D)))
	if dm:
		context_box.add_child(button("Remove from the map", &"DangerButton", func() -> void:
			# in a fight a monster's token leaves the initiative too, and one Undo brings both back
			var del := CombatModule.token_delete(view.state(), view.map_id, id)
			view.request(StringName(del["type"]), del["payload"] as Dictionary)))


# ------------------------------------------------------------------------------------------------ interiors

## Doors and stairs to other places near this token, and lifting, dragging, throwing and helping
## (docs/INTERIORS.md; the host checks every rule again).
func _add_interior_actions(id: String, tok: Dictionary) -> void:
	var st := view.state()
	if not st.has(InteriorModule.ROOT):
		return
	var hero := TokenModule.hero_of(tok)
	if not hero.is_empty() and link.is_dm:
		var send := button("Send %s to…" % String(tok.get("name", hero)), &"FlatButton", func() -> void: open_send_heroes([hero]))
		send.tooltip_text = "Put %s on another map, by a door there, or on the world map." % String(tok.get("name", hero))
		context_box.add_child(send)
	if not hero.is_empty():
		for p in TableInteriors.portals_near(st, view.map_id, tok, link.is_dm and link.eyes().is_empty()):
			var pid := String(p.get("id", ""))
			context_box.add_child(button(InteriorModule.portal_hint(st, p),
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


## The table's DM tools in the shared action tree (ui/help: the DM's tree, the Help bar's "Do it" and the
## coach), bound to this screen. Same paths as the seeded guides, so these replace them while it's open.
func _register_actions() -> void:
	var dm := {"roles": "dm"}
	var on_map := func(_ctx: Dictionary) -> bool: return is_inside_tree() and not view.map_id.is_empty()
	var at_door := func(_ctx: Dictionary) -> bool: return not _portal.is_empty()
	Actions.add("Places and doors/Send heroes…", "Put heroes (or everyone) somewhere else at once: another map, a door or stair there, or the world map.",
		open_send_heroes.bind([]), dm.merged({"keywords": ["teleport", "move", "party", "map", "send"], "help": "world.teleport_party"}))
	Actions.add("Places and doors/Teleport the party", "Everyone at once to another map, a door there, or the world map.",
		open_send_heroes.bind([]), dm.merged({"keywords": ["teleport", "party", "everyone"], "help": "world.teleport_party"}))
	Actions.add("Places and doors/Put one hero on another map", "Pick the hero and where: the party can split across maps.",
		_act_send_selected, dm.merged({"keywords": ["split", "teleport", "hero"], "help": "world.teleport_party"}))
	Actions.add("Places and doors/Bring everyone through this door", "With a door or stair picked on the board: every hero in play arrives through it.",
		_act_bring, dm.merged({"keywords": ["teleport", "door", "gather"], "when": at_door}))
	Actions.add("Scene and maps/Place a light…", "A standing torch where you click (the Table panel has campfires, lanterns, candles and braziers).",
		_act_light, dm.merged({"keywords": ["light", "torch", "lamp"], "when": on_map}))
	Actions.add("Scene and maps/Set something on fire", "Click a prop or a square: it burns, spreads each round you press Spread, and hurts what's in it.",
		_act_fire, dm.merged({"keywords": ["fire", "burn", "flames"], "when": on_map}))
	Actions.add("Scene and maps/Traps", "Click the square: a hidden pit trap. The Table panel has snares, darts and spiked pits.",
		_act_trap, dm.merged({"keywords": ["trap", "pit", "hidden"], "when": on_map}))
	Actions.add("Scene and maps/Difficult terrain and tall grass", "Click two corners: tall grass (light cover, small creatures hide in it).",
		_act_grass, dm.merged({"keywords": ["terrain", "grass", "difficult", "cover"], "when": on_map}))


func _act_send_selected() -> void:
	open_send_heroes(_selected_heroes())


func _act_bring() -> void:
	if _portal.is_empty():
		_on_message("Click a door or stair on the board first.", &"info")
	else:
		bring_everyone(_portal)


func _act_light() -> void:
	view.controller.ask_point("Click where the torch goes", func(cell: Vector2) -> void: place_light("torch", cell))


func _act_fire() -> void:
	view.controller.ask_point("Click what catches fire (a prop, or a bare square)", func(cell: Vector2) -> void: ignite_at(cell))


func _act_trap() -> void:
	view.controller.ask_point("Click the square the trap is on", _set_trap_at.bind("pit"))


func _set_trap_at(cell: Vector2, kind: String) -> void:
	view.request(TrapModule.SET, {"map": view.map_id, "trap": {"kind": kind, "at": [cell.x, cell.y]}})


func _act_grass() -> void:
	view.controller.ask_point("Click one corner of the grass", _grass_corner)


func _grass_corner(a: Vector2) -> void:
	view.controller.ask_point("Click the opposite corner", func(b: Vector2) -> void: add_terrain_rect("tall_grass", a, b))


## The heroes of the selected minis (for "Put one hero on another map").
func _selected_heroes() -> Array:
	var out: Array = []
	for id: String in view.selected:
		var hero := TokenModule.hero_of(TableData.item(view.map(), "tokens", id))
		if not hero.is_empty():
			out.append(hero)
	return out


## The DM's "Send heroes" picker: which heroes (or everyone), where (a map or the world map), and the spot
## there ("Any door in" it, or one of its doors and stairs). Sends InteriorModule.TELEPORT.
func open_send_heroes(preselect: Array = []) -> void:
	if link == null or not link.is_dm:
		return
	var st := view.state()
	var dlg := AcceptDialog.new()
	dlg.name = "SendHeroes"
	dlg.title = "Send heroes"
	dlg.ok_button_text = "Send"
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(420, 0)
	dlg.add_child(box)
	box.add_child(label("Who", &"H3"))
	var everyone := CheckBox.new()
	everyone.text = "Everyone"
	everyone.tooltip_text = "Every hero in play, wherever they are now."
	everyone.button_pressed = preselect.is_empty()
	box.add_child(everyone)
	var picks: Dictionary = {}   # hero id -> CheckBox
	for hero in InteriorModule.heroes_in_play(st):
		var cb := CheckBox.new()
		cb.text = hero_name(st, hero)
		cb.button_pressed = preselect.has(hero)
		cb.disabled = everyone.button_pressed
		picks[hero] = cb
		box.add_child(cb)
	everyone.toggled.connect(func(on: bool) -> void:
		for cb: Variant in picks.values():
			(cb as CheckBox).disabled = on)
	box.add_child(label("Where", &"H3"))
	var dests := InteriorModule.destinations(st)
	var where := OptionButton.new()
	where.tooltip_text = "The map (or the world map) they go to."
	for d in dests:
		where.add_item(String(d.get("name", d.get("space", ""))))
	box.add_child(where)
	var spot := OptionButton.new()
	spot.tooltip_text = "Where on that map: any door into it, or a particular door or stair."
	box.add_child(spot)
	var fill_spots := func(i: int) -> void:
		spot.clear()
		if i < 0 or i >= dests.size():
			return
		var d: Dictionary = dests[i]
		spot.add_item("Any door in %s" % String(d.get("name", "")) if String(d.get("space", "")) != InteriorModule.OVERLAND else "Where the party is on the world map")
		for sp: Variant in d.get("spots", []):
			spot.add_item(String((sp as Dictionary).get("label", "")))
	where.item_selected.connect(fill_spots)
	var here := 0
	for i in dests.size():
		if String(dests[i].get("space", "")) == view.map_id:
			here = i
	where.select(here)
	fill_spots.call(here)
	dlg.confirmed.connect(func() -> void:
		var who: Variant = "all"
		if not everyone.button_pressed:
			var list: Array = []
			for h: Variant in picks:
				if (picks[h] as CheckBox).button_pressed:
					list.append(String(h))
			if list.is_empty():
				_on_message("Tick who to send.", &"info")
				return
			who = list
		var d: Dictionary = dests[maxi(where.selected, 0)]
		var at: Array = []
		var portal := ""
		var k := spot.selected - 1
		var spots: Array = d.get("spots", [])
		if k >= 0 and k < spots.size():
			at = (spots[k] as Dictionary).get("at", [])
			portal = String((spots[k] as Dictionary).get("portal", ""))
		send_heroes(who, String(d.get("space", "")), at, portal))
	dlg.visibility_changed.connect(func() -> void:
		if not dlg.visible:
			dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered()


## Sends heroes (ids, or "all") to `space`, at a spot or by a door there (InteriorModule.teleport_command).
func send_heroes(heroes: Variant, space: String, at: Array = [], portal: String = "") -> Result:
	var c := InteriorModule.teleport_command(heroes, space, at, portal)
	return view.request(StringName(c["type"]), c["payload"] as Dictionary)  # (a refusal shows as a message)


## Every hero in play comes through door `portal_id`, onto this map.
func bring_everyone(portal_id: String) -> Result:
	return send_heroes("all", view.map_id, [], portal_id)


## A hero's name for the DM's lists: their mini's name on any map, else the id.
static func hero_name(st: Dictionary, hero: String) -> String:
	for mid: Variant in TableData.maps(st):
		var m := TableData.map_of(st, String(mid))
		for tid: Variant in TableData.items(m, "tokens"):
			var t := TableData.item(m, "tokens", String(tid))
			if TokenModule.hero_of(t) == hero:
				return String(t.get("name", hero))
	return hero.capitalize()


func _go_through(portal_id: String, heroes: Array) -> void:
	var r := TableInteriors.go_through(view.request, portal_id, heroes)
	if not r.ok and r.code == &"no_heroes":
		_on_message(r.message, &"info")


func _on_portal_selected(id: String) -> void:
	_portal = id
	_trap = ""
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
	context_box.add_child(label(InteriorModule.portal_hint(st, portal), &"Caption"))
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
		var bring := button("Bring everyone here", &"FlatButton", func() -> void: bring_everyone(id))
		bring.tooltip_text = "Every hero in play arrives through this door, on this map."
		context_box.add_child(bring)


func _on_swap(_map_id: String) -> void:
	view.rebuild()
	if director == null:
		return
	if not is_inside_tree():
		director.loaded()
		return
	director.progress(0.5)
	await _cover_until_ready(null, func() -> void:
		if director != null:
			director.loaded())


## Outdoors on a hosted table: the time of day through the sky (PowersModule: powers.sky.set, undoable),
## so the sky, its light and the weather effects follow for everyone.
func _add_time_of_day(box: VBoxContainer) -> void:
	if practice or Store.registry == null or not Store.registry.has_command(PowersModule.SKY_SET):
		return
	var sky := PowersModule.sky(view.state(), view.map_id)
	if bool(sky.get("indoors", false)):
		return
	var tod := OptionButton.new()
	tod.name = "TimeOfDay"
	tod.tooltip_text = "The time of day here, for everyone: the sky, its light and who can see what follow (undoable)."
	var phases: Array[String] = ["dawn", "day", "dusk", "night"]
	for k in phases.size():
		tod.add_item("Time: %s" % phases[k])
		if phases[k] == String(sky.get("phase", "day")):
			tod.select(k)
	tod.item_selected.connect(func(n: int) -> void:
		view.request(PowersModule.SKY_SET, {"map": view.map_id, "sky": {"phase": phases[n]}}))
	box.add_child(tod)


## The DM's pose list for a token (QO-001): what it's doing when the scene opens. Players see it; it
## stands ready once a fight starts.
func _pose_picker(id: String, tok: Dictionary) -> OptionButton:
	var pick := OptionButton.new()
	pick.name = "PosePick"
	pick.tooltip_text = "What it's doing: asleep, sitting, feeding, drawing a bow... Players see it. A fight wakes it."
	var cur := String(tok.get("pose", ""))
	var tv: TokenView = view.tokens.get(id, null)
	var choices: Array[String] = tv.pose_choices() if tv != null else ([""] as Array[String])
	if not choices.has(cur):
		choices.append(cur)
	for p in choices:
		pick.add_item("Pose: standing" if p.is_empty() else "Pose: %s" % p.replace("_", " "))
		pick.set_item_metadata(pick.item_count - 1, p)
		if p == cur:
			pick.select(pick.item_count - 1)
	pick.item_selected.connect(func(i: int) -> void: set_pose(id, String(pick.get_item_metadata(i))))
	return pick


## Sets a token's pose ("" = standing idle). Undoable like any token change.
func set_pose(token_id: String, pose: String) -> Result:
	return view.request(TokenModule.UPDATE, {"map": view.map_id, "id": token_id, "patch": {"pose": pose}})


## When a fight starts, the DM's table clears the combatants' poses (a sleeping goblin wakes up), as
## ordinary token changes, so Undo puts them back.
func _clear_poses_for_fight() -> void:
	if link == null or not link.is_dm:
		return
	var st := view.state()
	for c: Variant in CombatState.combatants(st).values():
		var ref := CombatState.token_ref(c as Dictionary)
		var mid := String(ref.get("map", ""))
		var tid := String(ref.get("id", ""))
		if not String(TableData.token(st, mid, tid).get("pose", "")).is_empty():
			view.request(TokenModule.UPDATE, {"map": mid, "id": tid, "patch": {"pose": ""}})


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
