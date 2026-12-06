class_name TableFrame
extends Control
## The chrome around the table, over the 3D board: everything you need without covering the map.
##
## - Top left: the session badge (campaign, session, your role) and who's here, a dot each (hover for the
##   name and whether they're away, ready or have a hand up).
## - Top centre: `tool_slot`, where the table's toolbar goes (TableScreen puts its TableToolbar here).
## - Top right: quick buttons for your role (the DM's Command Center; a player's Journal and Handouts; the
##   Compendium; the Menu), and `quick` for a screen's own.
## - Under the bar: notices that fade (someone joined or left; a screen's own via `notify`).
## - Right edge: `side_slot`, a column for a screen's panels.
##
## The frame itself never takes the mouse: only its bars and buttons do, so the board stays clickable.
## Fed by Net.lobby_changed while a table is open; `show_view` does the same by hand (tests, previews).

const NOTICE_SECONDS := 4.0

var tool_slot: HBoxContainer
var side_slot: VBoxContainer
var quick: HBoxContainer
var badge_label: Label
var role_label: Label
var presence: HBoxContainer
var notices: VBoxContainer
var is_dm := true  # a practice table makes you the DM
var online := false

var _tool_panel: PanelContainer
var _tools: CenterContainer  # the toolbar's centred row ("Tools")
var _role_badge: PanelContainer
var _menu_button: Button


func _init() -> void:
	name = "TableFrame"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var top := MarginContainer.new()
	top.name = "Top"
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for edge: String in ["left", "top", "right"]:
		top.add_theme_constant_override("margin_" + edge, UiTokens.SPACE_3)
	add_child(top)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(row)

	# The session badge and who's here.
	var left := _bar("Session")
	row.add_child(left)
	var left_row := HBoxContainer.new()
	left_row.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	left.add_child(left_row)
	_role_badge = PanelContainer.new()
	_role_badge.theme_type_variation = &"Badge"
	_role_badge.mouse_filter = Control.MOUSE_FILTER_PASS
	role_label = Screen.label("DM", &"Caption")
	_role_badge.add_child(role_label)
	left_row.add_child(_role_badge)
	badge_label = Screen.label("Practice table", &"H3")
	badge_label.mouse_filter = Control.MOUSE_FILTER_PASS
	badge_label.tooltip_text = "The campaign and tonight's session."
	left_row.add_child(badge_label)
	presence = HBoxContainer.new()
	presence.name = "Presence"
	presence.add_theme_constant_override(&"separation", 4)
	left_row.add_child(presence)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)

	# Quick buttons for your role.
	var right := _bar("Quick")
	row.add_child(right)
	quick = HBoxContainer.new()
	quick.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	right.add_child(quick)
	_menu_button = Screen.button("Menu", &"FlatButton", open_menu)
	_menu_button.name = "Menu"
	_menu_button.tooltip_text = "Settings, the compendium and the way out (Esc)."
	quick.add_child(_menu_button)

	# The toolbar, centred over everything else (scaled down to fit a narrow room: _fit_tools).
	var centre := CenterContainer.new()
	centre.name = "Tools"
	centre.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	centre.offset_top = UiTokens.SPACE_3
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(centre)
	_tools = centre
	_tool_panel = _bar("ToolBar")
	_tool_panel.visible = false  # until a toolbar arrives
	centre.add_child(_tool_panel)
	tool_slot = HBoxContainer.new()
	tool_slot.name = "ToolSlot"
	tool_slot.child_entered_tree.connect(func(_n: Node) -> void: _tool_panel.visible = true)
	tool_slot.child_exiting_tree.connect(func(_n: Node) -> void: _tool_panel.visible = tool_slot.get_child_count() > 1)
	_tool_panel.add_child(tool_slot)

	# Notices under the bar.
	notices = VBoxContainer.new()
	notices.name = "Notices"
	notices.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	notices.grow_horizontal = Control.GROW_DIRECTION_BOTH
	notices.offset_top = 84
	notices.alignment = BoxContainer.ALIGNMENT_BEGIN
	notices.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(notices)

	# A column for a screen's panels.
	side_slot = VBoxContainer.new()
	side_slot.name = "SideSlot"
	side_slot.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	side_slot.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	side_slot.offset_top = 84
	side_slot.offset_right = -UiTokens.SPACE_4
	side_slot.offset_bottom = -UiTokens.SPACE_4
	side_slot.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	side_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(side_slot)
	_show_quick()
	resized.connect(_fit_tools)
	_tool_panel.minimum_size_changed.connect(_fit_tools)
	_tool_panel.visibility_changed.connect(_fit_tools)


## The toolbar keeps to the window: when its row is wider than the room (a big interface size on a small window,
## e.g. 150 % at 1080p leaves 1280 px), the whole row is scaled down just enough to fit, still centred, instead of
## running off both edges. At 1.0 it is laid out as before. Its width is never taken from its own current width.
func _fit_tools() -> void:
	if _tools == null or size.x <= 0.0:
		return
	var room := size.x - 2.0 * UiTokens.SPACE_3
	var need := _tool_panel.get_combined_minimum_size().x if _tool_panel.visible else 0.0
	var k := 1.0
	if need > room and room > 0.0:
		k = room / need
	_tools.scale = Vector2(k, k)
	# Laid out 1/k as wide as the frame, so once scaled it spans the frame exactly and its toolbar stays centred.
	_tools.offset_right = size.x / k - size.x


func _ready() -> void:
	Net.lobby_changed.connect(_on_lobby)
	Net.player_joined.connect(_on_joined)
	Net.player_left.connect(_on_left)
	if Net.seat != null and Net.is_at_table():
		show_view(Net.seat.lobby, Net.seat.is_dm())


func _exit_tree() -> void:
	if Net.lobby_changed.is_connected(_on_lobby):
		Net.lobby_changed.disconnect(_on_lobby)
		Net.player_joined.disconnect(_on_joined)
		Net.player_left.disconnect(_on_left)


## Shows the session, your role and who's here, from a lobby view (TableLobby.view_for).
func show_view(view: Dictionary, dm: bool) -> void:
	var role_changed := dm != is_dm or not online
	is_dm = dm
	online = not view.is_empty()
	var setup: Dictionary = view.get("setup", {})
	var campaign := String(setup.get("table/campaign_name", ""))
	var title := String(setup.get("table/session_title", ""))
	var number := int(setup.get("table/session_number", 0))
	var words := campaign if not campaign.is_empty() else "Tonight's table"
	if number > 0:
		words += " · Session %d" % number
	if not title.is_empty():
		words += ": " + title
	badge_label.text = words if online else "Practice table"
	var you: Dictionary = view.get("you", {})
	var role := String(you.get("role", "dm" if dm else "player"))
	role_label.text = String({"dm": "DM", "co_dm": "Co-DM", "spectator": "Watching"}.get(role, "Player"))
	_role_badge.tooltip_text = String({
		"dm": "You're the DM: you see everything and run the table.",
		"co_dm": "You're a co-DM: you help run the table and see what the DM sees.",
		"spectator": "You're watching: you see what the players see, without a hero.",
	}.get(role, "You're a player at this table."))
	_show_presence(view.get("people", []) as Array)
	if role_changed:
		_show_quick()


## A notice under the bar that fades after a few seconds. `kind`: &"info", &"success", &"warning".
func notify(text: String, kind: StringName = &"info") -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"HudTray"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line := Screen.label(text, &"Caption")
	line.add_theme_color_override(&"font_color", UiTokens.status_color(kind))
	panel.add_child(line)
	notices.add_child(panel)
	while notices.get_child_count() > 3:
		var oldest := notices.get_child(0)
		notices.remove_child(oldest)
		oldest.queue_free()
	var tw := panel.create_tween()
	if not UiTokens.reduce_motion():
		panel.modulate.a = 0.0
		tw.tween_property(panel, "modulate:a", 1.0, 0.25)
	tw.tween_interval(NOTICE_SECONDS)
	tw.tween_property(panel, "modulate:a", 0.0, 0.6)
	tw.tween_callback(panel.queue_free)


## Opens the table's menu (PauseMenu) for your role.
func open_menu() -> PauseMenu:
	var m := PauseMenu.new(is_dm, online)
	m.open()
	return m


func _show_quick() -> void:
	for old: Node in quick.get_children():
		if old.has_meta(&"_frame_quick"):
			quick.remove_child(old)
			old.queue_free()
	var shortcuts: Array[Array] = []
	if is_dm:
		shortcuts.append(["Command Center", &"dm", "Every DM tool in panels you can arrange, save and pop out onto a second screen."])
	else:
		shortcuts.append(["Journal", &"journal", "What your hero has learned: lore, quests, handouts and the session recaps."])
		shortcuts.append(["Handouts", &"handouts", "Every handout the DM has given you."])
	shortcuts.append(["Compendium", &"content", "Look up any rule, spell, monster or item."])
	for s in shortcuts:
		var route: StringName = s[1]
		var b := Screen.button(String(s[0]), &"FlatButton", func() -> void: Bus.go(route))
		b.tooltip_text = String(s[2])
		b.set_meta(&"_frame_quick", true)
		quick.add_child(b)
		quick.move_child(b, _menu_button.get_index())


func _show_presence(people: Array) -> void:
	for d: Node in presence.get_children():
		presence.remove_child(d)
		d.queue_free()
	for p: Variant in people:
		var who := p as Dictionary
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(10, 10)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var tint := String(who.get("color", ""))
		dot.color = Color.html(tint) if Color.html_is_valid(tint) else UiTokens.GOLD
		var status := String(who.get("status", "here"))
		if status == "away":
			dot.color.a = 0.35
		var marks := PackedStringArray()
		if status == "away":
			marks.append("away")
		if bool(who.get("ready", false)):
			marks.append("ready")
		if bool(who.get("hand", false)):
			marks.append("hand up")
		dot.tooltip_text = String(who.get("name", "Someone")) + (" (%s)" % ", ".join(marks) if not marks.is_empty() else "")
		presence.add_child(dot)


func _bar(bar_name: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = bar_name
	p.theme_type_variation = &"HudBar"
	return p


func _on_lobby(view: Dictionary) -> void:
	show_view(view, Net.seat != null and Net.seat.is_dm())


func _on_joined(display_name: String) -> void:
	notify("%s joined the table." % display_name, &"success")


func _on_left(display_name: String) -> void:
	notify("%s left the table." % display_name)
