class_name DmCommandCenter
extends Screen
## The DM command center (Phase 9.2): every Storyteller tool as a dockable, resizable panel, in layouts the
## DM can switch, save and pop out onto a second monitor.
##
## params:
##   "link":    a StoryLink (the demo and tests pass one); without it the screen uses the open table
##              (Store.seat), as the DM
##   "layout":  a layout name to start with (else the one the DM left, else the default)
##   "persist": false to never read or write the DM's saved layouts (tests, screenshots)
##
## The top bar shows the table's phase (from the lobby), the time in the world, a red X-card badge when
## someone taps it, and the Panels, Layout and "View as" menus.

var link: StoryLink
var dock: DmDock

var _persist := true
var _user: Dictionary = {}
var _layout_name := ""
var _phase_chip: PanelContainer
var _clock: Label
var _xbadge: Button
var _panels_menu: MenuButton
var _layout_menu: MenuButton
var _view_menu: MenuButton
var _save_timer: Timer
var _seen_x := -1
var _view_ids: Array[String] = []
var _owns_lobby_wiring := false


func on_enter() -> void:
	_persist = bool(params.get("persist", true))
	var given: Variant = params.get("link")
	link = given as StoryLink if given is StoryLink else _link_from_table()
	var column := layout_with_bar("DM command center", "Menu")
	if link == null or not link.is_dm():
		_closed_door(column)
		return
	_build_bar()
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "bottom"]:
		body.add_theme_constant_override("margin_" + side, UiTokens.SPACE_2)
	body.add_theme_constant_override("margin_top", UiTokens.SPACE_1)
	column.add_child(body)
	dock = DmDock.new(link)
	body.add_child(dock)
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 1.0
	_save_timer.timeout.connect(_save_layout)
	add_child(_save_timer)
	_user = DmLayouts.load_user() if _persist else {"version": 1, "current": "", "last": {}, "saved": {}}
	var wanted := String(params.get("layout", ""))
	var start: Dictionary = DmLayouts.find(wanted, _user) if not wanted.is_empty() else {}
	if start.is_empty() and DmLayouts.is_layout(_user.get("last")):
		start = _user["last"]
		_layout_name = String(_user.get("current", ""))
	if start.is_empty():
		_layout_name = wanted if not DmLayouts.find(wanted, _user).is_empty() else DmLayouts.default_name()
		start = DmLayouts.find(_layout_name, _user)
	else:
		_layout_name = wanted if not wanted.is_empty() else _layout_name
	dock.apply_layout(start)
	dock.layout_changed.connect(_on_layout_changed)
	link.changed.connect(_on_state_changed)
	link.applied.connect(_on_applied)
	link.lobby_changed.connect(_on_lobby_changed)
	_refresh_bar()


func on_exit() -> void:
	if dock != null:
		_save_layout()
	if _owns_lobby_wiring and Store.seat != null and link != null and Store.seat.lobby_changed.is_connected(link.set_lobby):
		Store.seat.lobby_changed.disconnect(link.set_lobby)


## The open table's seat as a StoryLink, when this computer is the DM's.
func _link_from_table() -> StoryLink:
	var seat: ClientSession = Store.seat
	if seat == null:
		return null
	var who := {"id": seat.actor, "role": "dm"} if seat.is_dm() else StoryModules.viewer_for(seat.store.state, seat.actor)
	var l := StoryLink.new(seat.store, Store.request, who)
	# D2-SYS-40: the soundboard plays for every PC. Audio.soundboard sends a sound as AudioTableModule's
	# "audio.cue" and an ambience or music button as "audio.set" for the place (so the pick sticks there).
	var main_tree := Engine.get_main_loop() as SceneTree
	var audio: Node = main_tree.root.get_node_or_null(^"Audio") if main_tree != null else null
	if audio != null and audio.has_method(&"soundboard"):
		l.play_cue = Callable(audio, &"soundboard")
	l.lobby_send = seat.lobby_request
	l.set_lobby(seat.lobby)
	seat.lobby_changed.connect(l.set_lobby)
	_owns_lobby_wiring = true
	return l


func _closed_door(column: VBoxContainer) -> void:
	var c := CenterContainer.new()
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(c)
	var box := DmUi.column(UiTokens.SPACE_3)
	box.custom_minimum_size.x = 420
	c.add_child(box)
	var t := DmUi.label("The command center is the DM's", &"H2")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(t)
	var m := DmUi.label("Host a table as the DM to prepare and run sessions here. Players find the lore, handouts and quests in their journal.", &"Muted", true)
	m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(m)


# ------------------------------------------------------------------------------------------------ top bar

func _build_bar() -> void:
	_xbadge = Button.new()
	_xbadge.text = "X-card"
	_xbadge.visible = false
	_xbadge.tooltip_text = "Someone tapped the X-card. Skip, rewind or fade out what's happening now. Click to open Safety."
	_xbadge.add_theme_color_override("font_color", UiTokens.ON_ACCENT)
	_xbadge.add_theme_stylebox_override("normal", ThemeFactory.box(UiTokens.DANGER, Color.TRANSPARENT, UiTokens.RADIUS_S, 0, UiTokens.SPACE_3, 4))
	_xbadge.add_theme_stylebox_override("hover", ThemeFactory.box(UiTokens.DANGER.lightened(0.15), Color.TRANSPARENT, UiTokens.RADIUS_S, 0, UiTokens.SPACE_3, 4))
	_xbadge.pressed.connect(func() -> void:
		_xbadge.visible = false
		_seen_x = int(link.lobby.get("x_cards", 0))
		dock.open_panel(&"safety"))
	bar_row.add_child(_xbadge)
	_phase_chip = DmUi.chip("", UiTokens.TEXT_MUTED)
	_phase_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar_row.add_child(_phase_chip)
	_clock = DmUi.label("", &"Muted")
	_clock.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_clock.tooltip_text = "The time in the world (Calendar panel)"
	_clock.mouse_filter = Control.MOUSE_FILTER_STOP
	bar_row.add_child(_clock)
	_panels_menu = _menu("Panels ▾", "Show or hide panels")
	_panels_menu.get_popup().hide_on_checkable_item_selection = false
	_panels_menu.get_popup().about_to_popup.connect(_fill_panels_menu)
	_panels_menu.get_popup().index_pressed.connect(_on_panels_menu)
	_layout_menu = _menu("Layout ▾", "Switch, save or reset the layout")
	_layout_menu.get_popup().about_to_popup.connect(_fill_layout_menu)
	_layout_menu.get_popup().index_pressed.connect(_on_layout_menu)
	_view_menu = _menu("View as ▾", "See the journal exactly as one player sees it (the spoiler firewall)")
	_view_menu.get_popup().about_to_popup.connect(_fill_view_menu)
	_view_menu.get_popup().index_pressed.connect(_on_view_menu)


func _menu(text: String, tip: String) -> MenuButton:
	var mb := MenuButton.new()
	mb.text = text
	mb.flat = false
	mb.tooltip_text = tip
	mb.theme_type_variation = &"OptionButton"
	mb.custom_minimum_size.y = DmUi.COMPACT
	mb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar_row.add_child(mb)
	return mb


func _refresh_bar() -> void:
	if link == null or _clock == null:
		return
	var s := link.state()
	_clock.text = CalendarModule.now_text(s)
	var phase := link.phase() if link.has_lobby() else ""
	var chip := DmUi.chip(String(SessionPanel.PHASES.get(phase, phase.capitalize())), SessionPanel.PHASE_COLORS.get(phase, UiTokens.TEXT_MUTED),
		"The table's phase, from the lobby. Change it in the Session panel.")
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip.visible = not phase.is_empty()
	var at := _phase_chip.get_index()
	bar_row.remove_child(_phase_chip)
	_phase_chip.queue_free()
	_phase_chip = chip
	bar_row.add_child(chip)
	bar_row.move_child(chip, at)
	var taps := int(link.lobby.get("x_cards", 0))
	if _seen_x < 0:
		_seen_x = taps
	if taps > _seen_x:
		_xbadge.visible = true
		_xbadge.text = "X-card" if taps - _seen_x == 1 else "X-card ×%d" % (taps - _seen_x)


func _on_state_changed(path: String) -> void:
	if StateStore.touches(path, CalendarModule.ROOT):
		_refresh_bar.call_deferred()


func _on_lobby_changed(_view: Dictionary) -> void:
	_refresh_bar()


## Alerts from tracks (a clock filled, a faction changed tier) pop up wherever the DM is looking.
func _on_applied(events: Array[GameEvent]) -> void:
	for e: GameEvent in events:
		if e.type == TrackModule.ALERT_RAISED and is_inside_tree():
			var alert: Dictionary = e.payload.get("alert", {})
			Bus.toast(String(alert.get("message", "A track needs your attention.")), Bus.WARNING, "Show", _show_influence)


func _show_influence() -> void:
	if dock != null:
		dock.open_panel(&"influence")


# ------------------------------------------------------------------------------------------------ menus

func _fill_panels_menu() -> void:
	var pop := _panels_menu.get_popup()
	pop.clear()
	var slots := false
	for id: StringName in DmPanelRegistry.ids():
		if DmPanelRegistry.is_placeholder(id) and not slots:
			pop.add_separator("Other phases")
			slots = true
		pop.add_check_item(DmPanelRegistry.title_of(id))
		var i := pop.item_count - 1
		pop.set_item_checked(i, dock.is_open(id))
		pop.set_item_metadata(i, String(id))


func _on_panels_menu(index: int) -> void:
	var pop := _panels_menu.get_popup()
	var id := StringName(String(pop.get_item_metadata(index)))
	if id == &"":
		return
	if dock.is_open(id):
		dock.close_panel(id)
	else:
		dock.open_panel(id)
	pop.set_item_checked(index, dock.is_open(id))


func _fill_layout_menu() -> void:
	var pop := _layout_menu.get_popup()
	pop.clear()
	for n: String in DmLayouts.names(_user):
		pop.add_radio_check_item(n)
		pop.set_item_checked(pop.item_count - 1, n == _layout_name)
		pop.set_item_metadata(pop.item_count - 1, "use:" + n)
	pop.add_separator()
	pop.add_item("Save this layout as...")
	pop.set_item_metadata(pop.item_count - 1, "save")
	if (_user.get("saved", {}) as Dictionary).has(_layout_name):
		pop.add_item("Delete \"%s\"" % _layout_name)
		pop.set_item_metadata(pop.item_count - 1, "delete")
	pop.add_item("Reset to \"%s\"" % DmLayouts.default_name())
	pop.set_item_metadata(pop.item_count - 1, "reset")


func _on_layout_menu(index: int) -> void:
	var what := String(_layout_menu.get_popup().get_item_metadata(index))
	if what.begins_with("use:"):
		use_layout(what.substr(4))
	elif what == "save":
		_ask_layout_name()
	elif what == "delete":
		(_user["saved"] as Dictionary).erase(_layout_name)
		Bus.toast("Deleted the layout \"%s\"." % _layout_name)
		use_layout(DmLayouts.default_name())
	elif what == "reset":
		use_layout(DmLayouts.default_name())


## Switches to a named layout (the DM's own or a built-in one).
func use_layout(name: String) -> bool:
	var l := DmLayouts.find(name, _user)
	if l.is_empty():
		return false
	_layout_name = name
	dock.apply_layout(l)
	return true


## Saves the current arrangement under `name` (replacing one with that name).
func save_layout_as(name: String) -> void:
	var n := name.strip_edges().left(40)
	if n.is_empty():
		return
	var saved: Dictionary = _user.get_or_add("saved", {})
	saved[n] = dock.to_layout()
	_layout_name = n
	_save_layout()
	if is_inside_tree():
		Bus.toast("Saved the layout \"%s\"." % n, Bus.SUCCESS)


func _ask_layout_name() -> void:
	var d := ConfirmationDialog.new()
	d.title = "Save layout"
	d.ok_button_text = "Save"
	var box := DmUi.column(UiTokens.SPACE_2)
	box.add_child(DmUi.label("Name this arrangement of panels:", &""))
	var edit := LineEdit.new()
	edit.text = _layout_name if (_user.get("saved", {}) as Dictionary).has(_layout_name) else ""
	edit.placeholder_text = "e.g. \"Big battle\""
	edit.max_length = 40
	edit.custom_minimum_size.x = 320
	box.add_child(edit)
	d.add_child(box)
	d.register_text_enter(edit)
	d.confirmed.connect(func() -> void:
		save_layout_as(edit.text)
		d.queue_free())
	d.canceled.connect(d.queue_free)
	add_child(d)
	d.popup_centered()
	edit.grab_focus()


func _fill_view_menu() -> void:
	var pop := _view_menu.get_popup()
	pop.clear()
	_view_ids.clear()
	var roster := SessionModule.roster(link.state())
	for pid: String in roster:
		var r: Dictionary = roster[pid]
		pop.add_item("%s (%s): journal" % [r.get("character", pid), r.get("name", pid)])
		_view_ids.append(pid)
	if roster.is_empty():
		pop.add_item("Add players to the roster to preview their view")
		pop.set_item_disabled(0, true)


func _on_view_menu(index: int) -> void:
	if index < 0 or index >= _view_ids.size():
		return
	Bus.go(&"journal", {"link": preview_link(_view_ids[index]), "preview": true})


## A read-only StoryLink that sees the state exactly as `player_id` does (for "View as").
func preview_link(player_id: String) -> StoryLink:
	var l := StoryLink.new(link.store, _refuse_preview, StoryModules.viewer_for(link.store.state, player_id))
	l.campaign_name = link.campaign_name
	return l


func _refuse_preview(_type: StringName, _payload: Dictionary) -> Result:
	return Result.fail(&"preview", "This is a preview of a player's view: go back to make changes.")


# ------------------------------------------------------------------------------------------------ saving

func _on_layout_changed() -> void:
	if _save_timer != null and _save_timer.is_inside_tree():
		_save_timer.start()


func _save_layout() -> void:
	if not _persist or dock == null:
		return
	_user["last"] = dock.to_layout()
	_user["current"] = _layout_name
	var r := DmLayouts.save_user(_user)
	if not r.ok and is_inside_tree():
		Bus.toast(r.message, Bus.WARNING)


func handle_back() -> bool:
	return false
