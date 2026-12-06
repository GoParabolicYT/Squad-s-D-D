class_name LobbyScreen
extends Screen
## Where everyone gathers before (and between) scenes. The character select (HeroSelect: the live party
## stage over a large portrait card per hero) takes the wide left column; the right column changes by role:
##
## - **DM:** casting the party from the select (who plays whom, overriding anyone's pick; swaps; tonight's
##   stand-ins; deal and clear); Start the session (or start with the map hidden), a ready check,
##   announcements and the full setup; who can join (let people in yourself, latecomers, spectators, the
##   number of seats) and the door itself; everyone at the table with a menu per person (hero, role,
##   remove, ban); the join code with the connection status and help.
## - **Player:** your hero from the select (or ask the DM for one); your name, color and seat, a big Ready
##   button, raise a hand, step away; who else is here; the session (recap, lobby message, content notes),
##   the table's rules, and the safety tools (X-card).
##
## Everything shown comes from the host's view for this person (TableLobby.view_for), so a player's screen
## can't show what the host never sent. When the DM starts the session, every lobby moves to the table.

## The table setup dialog's tabs (each tab scrolls): with the dialog's title, message and buttons, it stays
## inside the 1280 x 720 room every screen must fit (SettingsSchema.MIN_ROOM).
const SETUP_TABS_SIZE := Vector2(980, 480)

var view: Dictionary = {}
var is_dm := false
## "Fix it ▾" (Net's Fix-it doctor): on the DM's invite card, on a player's own card.
var fix_it: FixItMenu

var left: VBoxContainer
var right: VBoxContainer
var banner: PanelContainer
var banner_text: Label
var code_label: Label
var reach_label: Label
var reach_detail: Label
var people_list: VBoxContainer
var door_card: VBoxContainer
var door_list: VBoxContainer
var start_button: Button
var ready_label: Label
var ready_button: Button
var hand_button: Button
var name_field: LineEdit
var name_picks: NamePicks  # one-tap names from this PC's list; names at the table are marked in use
var seat_picker: OptionButton
var x_card_button: Button
var announce_field: LineEdit
var session_box: VBoxContainer
var rules_box: VBoxContainer
var safety_box: VBoxContainer
var stage: HeroStage
var kicker: Label
var heading: Label
var subline: Label
var status_badge: PanelContainer
var status_text: Label
var info_tabs: TabContainer
var hero_select: HeroSelect
## The DM's "Who can join" switches, by setup key, and the number of player seats.
var join_toggles: Dictionary[String, CheckButton] = {}
var seats_spin: SpinBox

var _built_for_dm := -1
var _leaving := false
var _setup_modal: Modal = null


func _init() -> void:
	super()
	# The main menu's night scene, dimmed, so the lobby is the same world as the menu.
	add_child(MenuBackdrop.new(MenuBackdrop.Mode.STILL))  # held still: the hero stage is the lobby's live 3D
	var shade := ColorRect.new()
	shade.color = Color(UiTokens.NIGHT, 0.62)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	var column := layout_with_bar("Lobby", "Leave")
	banner = PanelContainer.new()
	banner.theme_type_variation = &"Sunken"
	banner.visible = false
	banner_text = label("", &"", true)
	banner.add_child(banner_text)
	column.add_child(banner)
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	column.add_child(margin)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", UiTokens.SPACE_4)
	margin.add_child(page)
	page.add_child(_header())
	page.add_child(OrnateDivider.new(false, UiTokens.GOLD_DEEP))
	var cols := HBoxContainer.new()
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", UiTokens.SPACE_5)
	page.add_child(cols)
	# The character select gets the room: about two thirds of the width.
	left = _scroll_column(cols, 2.2)
	right = _scroll_column(cols, 1.0)
	(right.get_parent() as Control).custom_minimum_size.x = 420


## The campaign's name large, with the session and day in gold small caps and a status badge.
func _header() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_4)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	kicker = label("", &"Banner")
	heading = label("", &"H1")
	subline = label("", &"Muted")
	for l: Label in [kicker, heading, subline]:
		words.add_child(l)
	row.add_child(words)
	status_badge = PanelContainer.new()
	status_badge.theme_type_variation = &"Badge"
	status_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status_text = label("", &"")
	status_text.name = "Status"
	status_badge.add_child(status_text)
	row.add_child(status_badge)
	return row


## A gilt-edged card with a gold small-caps title (the main menu's look).
func _ornate(title_text: String, crest: bool = false) -> VBoxContainer:
	var c := card("")
	var p := panel_of(c) as PanelContainer
	p.theme_type_variation = &"Ornate"
	c.add_child(label(title_text.to_upper(), &"Banner"))
	p.add_child(OrnateFrame.new(crest))
	return c


## A plain card with a gold small-caps title.
func _titled(title_text: String) -> VBoxContainer:
	var c := card("")
	c.add_child(label(title_text.to_upper(), &"Banner"))
	return c


## Under the loading screen until the hero stage has drawn its first real frames (no half-made 3D on show).
func is_ready_to_show() -> bool:
	return stage == null or stage.is_ready


func on_enter() -> void:
	Net.lobby_changed.connect(_on_lobby)
	Net.join_state_changed.connect(_on_join_state)
	Store.refused.connect(_on_refused)
	if Net.seat != null:
		_on_lobby(Net.seat.lobby)


func on_resume() -> void:
	if Net.seat != null:
		_on_lobby(Net.seat.lobby)


func on_exit() -> void:
	Net.lobby_changed.disconnect(_on_lobby)
	Net.join_state_changed.disconnect(_on_join_state)
	Store.refused.disconnect(_on_refused)
	if Net.is_at_table() and not _leaving:
		_leave_now()


func handle_back() -> bool:
	if _leaving or not Net.is_at_table():
		return false
	var d: ConfirmDialog
	if is_dm:
		d = Confirm.ask("Stop hosting?", "Everyone is disconnected. Your table's setup is saved on this PC, so next time it's one click.", "Stop hosting", true, "Keep hosting")
	else:
		d = Confirm.ask("Leave the table?", "You can come back any time with the same code: your seat is kept.", "Leave", true, "Stay")
	d.confirmed.connect(func() -> void:
		_leave_now()
		Bus.back())
	return true


func default_focus() -> Control:
	return start_button if is_dm else ready_button


func _leave_now() -> void:
	_leaving = true
	if Net.is_online_host():
		Net.stop()
	else:
		Net.leave()


# ------------------------------------------------------------------------------------------------ updates

func _on_lobby(v: Dictionary) -> void:
	if v.is_empty():
		return
	view = v
	var you: Dictionary = view.get("you", {})
	is_dm = TableLobby.is_dm_role(you.get("role", ""))
	if _built_for_dm != int(is_dm):
		_build()
	_refresh()
	# The DM started the session: everyone goes to the table (late joiners too).
	if String(view.get("phase", "lobby")) != "lobby" and is_visible_in_tree() and not _leaving:
		Bus.go(&"table")


func _on_join_state(state: StringName, text: String) -> void:
	match state:
		&"reconnecting":
			_show_banner(text, UiTokens.WARNING)
		&"joined":
			banner.visible = false
		&"failed":
			if not _leaving:
				_leaving = true
				Bus.toast(text, Bus.ERROR)
				Bus.home()


func _on_refused(message: String) -> void:
	Bus.toast(message, Bus.WARNING)


func _show_banner(text: String, color: Color) -> void:
	banner_text.text = text
	banner_text.add_theme_color_override("font_color", color)
	banner.visible = true


# ------------------------------------------------------------------------------------------------ building

func _build() -> void:
	_built_for_dm = int(is_dm)
	for col: VBoxContainer in [left, right]:
		for child in col.get_children():
			col.remove_child(child)
			child.queue_free()
	left.add_child(panel_of(_heroes_card()))
	if is_dm:
		right.add_child(panel_of(_start_card()))
		right.add_child(panel_of(_door_card()))
		right.add_child(panel_of(_people_card()))
		right.add_child(panel_of(_invite_card()))
	else:
		right.add_child(panel_of(_you_card()))
		right.add_child(panel_of(_people_card()))
	right.add_child(panel_of(_info_card()))


## The character select in a gilt card with the d20 crest: the live stage and a big card per hero.
func _heroes_card() -> VBoxContainer:
	var c := card("")
	var p := panel_of(c) as PanelContainer
	p.theme_type_variation = &"Ornate"
	p.add_child(OrnateFrame.new(true))
	hero_select = HeroSelect.new()
	hero_select.op_requested.connect(_ask)
	hero_select.sheet_requested.connect(open_sheet)
	hero_select.setup_requested.connect(open_setup)
	hero_select.start_over_requested.connect(_start_over)
	hero_select.builder_requested.connect(rebuild_hero)
	c.add_child(hero_select)
	stage = hero_select.stage
	if stage != null and not stage.is_ready:
		stage.stage_ready.connect(func() -> void: ready_to_show.emit(), CONNECT_ONE_SHOT)
	return c


func _refresh_heroes() -> void:
	hero_select.show_view(view, is_dm)


## A player takes the hero (or asks the DM for it where the DM casts); the DM opens the hero's sheet.
func pick_hero(id: String) -> void:
	stage.focus(id)
	if is_dm:
		open_sheet(id, true)
		return
	_ask("request_seat", {"seat": id})


func open_my_sheet() -> void:
	var mine := String(_you().get("seat", ""))
	if mine.is_empty():
		Bus.toast("Pick your hero first: click their card above.", Bus.INFO)
		return
	open_sheet(mine, false)


## Opens a hero's character sheet on the sheet screen, over the lobby: Back returns here. The sheet
## itself decides what may be changed (the DM everything; a player what the table allows).
func open_sheet(id: String, _as_dm: bool = false) -> void:
	var chr := _character_of(id)
	if chr.is_empty():
		Bus.toast("%s has no sheet yet: it's made when the table is hosted." % _hero_name(id), Bus.INFO)
		return
	Bus.go(&"sheet", {"id": chr, "back_label": "Lobby"})


## The DM remakes one hero from the start in the character builder (nothing changes until it's saved).
func rebuild_hero(id: String) -> void:
	var chr := _character_of(id)
	if chr.is_empty():
		Bus.toast("%s has no sheet yet: it's made when the table is hosted." % _hero_name(id), Bus.INFO)
		return
	Bus.go(&"builder", {"id": chr, "back_label": "Lobby"})


## The character linked to hero (seat) `id`, from the lobby's hero cards; "" when there's none yet.
func _character_of(id: String) -> String:
	var heroes: Dictionary = view.get("heroes", {})
	return String((heroes.get(id, {}) as Dictionary).get("character_id", ""))


func _hero_name(id: String) -> String:
	var heroes: Dictionary = view.get("heroes", {})
	return String((heroes.get(id, {}) as Dictionary).get("name", id))


## The first hero at the table (in seat order) that has a character, for "Start everyone over".
func _first_hero() -> String:
	for s: Variant in view.get("seats", []):
		var id := String((s as Dictionary).get("id", ""))
		if not _character_of(id).is_empty():
			return id
	return ""


func _start_over() -> void:
	var d := Confirm.ask("Start everyone over?", "Every hero goes back to their starting sheet, and the character builder opens on the first so you can remake them. Players are told. The current sheets go to the archive, so only do this if you're really starting again.", "Start over", true, "Keep the sheets")
	d.confirmed.connect(func() -> void:
		_ask("set_setup", {"key": "story/start", "value": "fresh"})
		if Net.seat == null:
			return
		var r := Net.seat.lobby_request("reset_heroes", {})
		if not r.ok:
			Bus.toast(r.message, Bus.WARNING)
			return
		# Every hero is back at their starting sheet: open the builder on the first one. Next frame, so the
		# builder reads the characters as reset.
		var first := _first_hero()
		if not first.is_empty():
			rebuild_hero.call_deferred(first))


func _invite_card() -> VBoxContainer:
	var c := _ornate("Invite your friends")
	c.add_child(label("Send this code in Discord. Friends open Lantern, click Join a game, and paste it.", &"Muted", true))
	code_label = label("", &"Mono")
	code_label.name = "JoinCode"
	code_label.add_theme_font_size_override("font_size", UiTokens.SIZE_H2)
	code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var code_box := PanelContainer.new()
	code_box.theme_type_variation = &"Sunken"
	code_box.add_child(code_label)
	c.add_child(code_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var copy := button("Copy code", &"PrimaryButton", copy_code)
	copy.name = "CopyCode"
	copy.tooltip_text = "Copies just the join code. Friends paste it on Lantern's Join a game screen."
	row.add_child(copy)
	var invite := _tip(button("Copy invite", &"", copy_invite), "Copies a message ready to send: how to install Lantern, and the join code.")
	invite.name = "CopyInvite"  # unique names, so Help's "Show me" and tests find them (ux audit 27)
	row.add_child(invite)
	var fresh := button("New code", &"FlatButton", _new_code)
	fresh.name = "NewCode"
	fresh.tooltip_text = "Makes a new code. The old one stops working for newcomers; people already here stay."
	row.add_child(fresh)
	c.add_child(row)
	c.add_child(HSeparator.new())
	reach_label = label("", &"", true)
	reach_label.name = "Reach"
	c.add_child(reach_label)
	reach_detail = label("", &"Caption", true)
	c.add_child(reach_detail)
	var help_row := HBoxContainer.new()
	help_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var help := button("Connection help", &"FlatButton", show_connection_help)
	help.name = "ConnectionHelp"
	help.tooltip_text = "What to do if friends can't reach this PC: Windows' network prompt, your router, and what to try next."
	help_row.add_child(help)
	fix_it = FixItMenu.new(&"lobby_dm")  # phase 14: Net's Fix-it doctor, checks and fixes in one click
	help_row.add_child(fix_it)
	c.add_child(help_row)
	return c


func _people_card() -> VBoxContainer:
	var c := _titled("At the table")
	people_list = VBoxContainer.new()
	people_list.add_theme_constant_override("separation", UiTokens.SPACE_2)
	c.add_child(people_list)
	if is_dm:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", UiTokens.SPACE_2)
		row.add_child(_tip(button("Add a test player", &"FlatButton", _add_test_player), "Adds a pretend player on this PC, to try the lobby and the table on your own."))
		row.add_child(_tip(button("Lower all hands", &"FlatButton", func() -> void: _ask("lower_hands")), "Puts down every raised hand, once you've answered them."))
		c.add_child(row)
	return c


func _start_card() -> VBoxContainer:
	var c := _ornate("Run the session")
	ready_label = label("", &"H3")
	c.add_child(ready_label)
	start_button = button("Start the session", &"PrimaryButton", start_session)
	start_button.name = "Start"
	start_button.custom_minimum_size.y = 56
	start_button.tooltip_text = "Takes everyone to the table. If some players aren't ready yet, you're asked first."
	c.add_child(start_button)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	row.add_child(_tip(button("Ready check", &"", func() -> void: _ask("ready_check")), "Asks every player to press Ready. Their ready marks clear until they do."))
	var edit := button("Edit setup", &"", func() -> void: open_setup())
	edit.name = "EditSetup"
	edit.tooltip_text = "Rules, seats, safety and everything else. Changes reach everyone at once."
	row.add_child(edit)
	c.add_child(row)
	var hidden := button("Start with the map hidden…", &"FlatButton", start_hidden)
	hidden.name = "StartHidden"
	hidden.tooltip_text = "Everyone goes to the table, but the map stays veiled until you reveal the scene. Players can still talk, read their sheets and sort their bags."
	hidden.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	c.add_child(hidden)
	var arow := HBoxContainer.new()
	arow.add_theme_constant_override("separation", UiTokens.SPACE_2)
	announce_field = LineEdit.new()
	announce_field.placeholder_text = "Say something to everyone…"
	announce_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	announce_field.max_length = 200
	announce_field.tooltip_text = "A message every player sees at once, e.g. \"Five minutes, grab a drink!\" Press Enter to send it."
	announce_field.text_submitted.connect(func(_t: String) -> void: _announce())
	arow.add_child(announce_field)
	arow.add_child(_tip(button("Send", &"", _announce), "Sends the message to everyone at the table."))
	c.add_child(arow)
	return c


## Who can join, at a glance: the switches a DM reaches for most, the number of seats, and anyone
## waiting at the door to be let in.
func _door_card() -> VBoxContainer:
	door_card = _titled("Who can join")
	door_card.name = "Door"
	door_list = VBoxContainer.new()
	door_list.name = "Waiting"
	door_list.add_theme_constant_override("separation", UiTokens.SPACE_2)
	door_card.add_child(door_list)
	join_toggles.clear()
	for item: Array in [
		["table/approve_joins", "Let people in myself", "Everyone with the code waits at the door until you let them in. Good if the code might get passed around."],
		["table/late_join", "Latecomers can join", "People can still join after the session has started. Reconnecting players always can."],
		["table/spectators", "Spectators can watch", "When every seat is taken, newcomers can watch instead of being turned away."],
	]:
		var key := String(item[0])
		var t := CheckButton.new()
		t.name = key.get_slice("/", 1)
		t.text = String(item[1])
		t.tooltip_text = String(item[2])
		t.toggled.connect(func(on: bool) -> void: _ask("set_setup", {"key": key, "value": on}))
		door_card.add_child(t)
		join_toggles[key] = t
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", UiTokens.SPACE_3)
	var sl := label("Player seats")
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.tooltip_text = "How many players can sit at the table. You don't count."
	srow.add_child(sl)
	seats_spin = SpinBox.new()
	seats_spin.name = "PlayerSeats"
	seats_spin.min_value = 1
	seats_spin.max_value = TableSetup.MAX_SEATS
	seats_spin.step = 1
	seats_spin.tooltip_text = "How many players can sit at the table. You don't count."
	seats_spin.value_changed.connect(func(v: float) -> void: _ask("set_setup", {"key": "table/max_players", "value": int(v)}))
	srow.add_child(seats_spin)
	door_card.add_child(srow)
	return door_card


func _you_card() -> VBoxContainer:
	var c := _ornate("You")
	var nrow := HBoxContainer.new()
	nrow.add_theme_constant_override("separation", UiTokens.SPACE_2)
	name_field = LineEdit.new()
	name_field.name = "YourName"
	name_field.max_length = TableLobby.MAX_NAME
	name_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_field.tooltip_text = "Your name at this table. Press Enter to change it."
	name_field.text_submitted.connect(func(t: String) -> void:
		_ask("set_name", {"name": t})
		PlayerIdentity.set_display_name(t))
	nrow.add_child(name_field)
	c.add_child(nrow)
	name_picks = NamePicks.new()
	name_picks.picked.connect(func(n: String) -> void:
		name_field.text = n
		_ask("set_name", {"name": n})
		PlayerIdentity.set_display_name(n))
	c.add_child(name_picks)
	var colors := HBoxContainer.new()
	colors.add_theme_constant_override("separation", UiTokens.SPACE_1)
	for hex in TableSetup.SEAT_COLORS:
		var sw := Button.new()
		sw.custom_minimum_size = Vector2(28, 28)
		sw.tooltip_text = "Use this color"
		var sb := ThemeFactory.box(Color.html(hex), Color.TRANSPARENT, UiTokens.RADIUS_S)
		sw.add_theme_stylebox_override("normal", sb)
		sw.add_theme_stylebox_override("hover", ThemeFactory.box(Color.html(hex).lightened(0.2), UiTokens.FOCUS, UiTokens.RADIUS_S, 2))
		var h := hex
		sw.pressed.connect(func() -> void: _ask("set_color", {"color": h}))
		colors.add_child(sw)
	c.add_child(colors)
	c.add_child(label("Your seat", &"Caption"))
	seat_picker = OptionButton.new()
	seat_picker.name = "Seat"
	seat_picker.tooltip_text = "The hero you'd like to play. Where the DM gives out the heroes, picking one asks the DM for them."
	seat_picker.item_selected.connect(_on_seat_picked)
	c.add_child(seat_picker)
	ready_button = button("I'm ready", &"PrimaryButton", func() -> void: _ask("ready", {"ready": not bool(_you().get("ready", false))}))
	ready_button.name = "Ready"
	ready_button.custom_minimum_size.y = 56
	ready_button.tooltip_text = "Tells the DM you're ready to start. Press it again if you're not after all."
	c.add_child(ready_button)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	hand_button = button("Raise hand", &"", func() -> void: _ask("hand", {"up": not bool(_you().get("hand", false))}))
	hand_button.name = "RaiseHand"
	hand_button.tooltip_text = "Gets the DM's attention without interrupting. Press it again to lower your hand."
	row.add_child(hand_button)
	var away := _tip(button("Step away", &"FlatButton", func() -> void: _ask("step_away", {"away": String(_you().get("status", "here")) != "away"})),
		"Marks you as away for a moment. Your seat and your hero stay yours. Press it again when you're back.")
	away.name = "StepAway"
	row.add_child(away)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	fix_it = FixItMenu.new(&"lobby")  # phase 14: Net's Fix-it doctor, checks and fixes in one click
	row.add_child(fix_it)
	c.add_child(row)
	c.add_child(OrnateDivider.new(false, UiTokens.GOLD_DEEP))
	x_card_button = button("X-card", &"DangerButton", tap_x_card)
	x_card_button.name = "XCard"
	x_card_button.tooltip_text = "Tap to skip or change what's happening. Nobody is told it was you."
	x_card_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	c.add_child(x_card_button)
	return c


## Tonight, the table's rules and the safety tools in one tidy card (tabs, so nothing sprawls).
func _info_card() -> VBoxContainer:
	var c := card("")
	info_tabs = TabContainer.new()
	info_tabs.name = "Info"
	info_tabs.custom_minimum_size.y = 360
	c.add_child(info_tabs)
	session_box = _tab_box("Tonight")
	rules_box = _tab_box("Rules")
	safety_box = _tab_box("Safety")
	var tips := ["What the DM has shared about tonight's session.", "The rules this table plays by.", "The table's safety tools, and what's off limits tonight."]
	for i in range(info_tabs.get_tab_count()):
		info_tabs.get_tab_bar().set_tab_tooltip(i, String(tips[i]))
	return c


func _tab_box(tab_name: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = tab_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, UiTokens.SPACE_3)
	scroll.add_child(pad)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	pad.add_child(box)
	info_tabs.add_child(scroll)
	return box


# ------------------------------------------------------------------------------------------------ refresh

func _refresh() -> void:
	var setup: Dictionary = view.get("setup", {})
	var session_title := String(setup.get("table/session_title", ""))
	_set_title("Lobby")
	kicker.text = "SESSION %d  ·  DAY %d" % [int(setup.get("table/session_number", 1)), int(setup.get("story/day", 1))]
	heading.text = String(setup.get("table/campaign_name", "Lobby"))
	var fresh := String(setup.get("story/start", "continue")) == "fresh"
	subline.text = (session_title + "  ·  " if not session_title.is_empty() else "") + ("Starting over with fresh heroes" if fresh else "Continuing where we left off")
	var counts := _ready_counts()
	match String(view.get("phase", "lobby")):
		"playing": status_text.text = "In session"
		"break": status_text.text = "On a break"
		"prep": status_text.text = "Setting the scene"
		_: status_text.text = "Gathering  ·  %d of %d ready" % [counts.x, counts.y] if counts.y > 0 else "Waiting for players"
	status_text.add_theme_color_override("font_color", UiTokens.GOLD_BRIGHT)
	_refresh_people()
	_refresh_heroes()
	_refresh_session(setup)
	_refresh_rules(setup)
	_refresh_safety(setup)
	if is_dm:
		_refresh_dm()
	else:
		_refresh_you()


func _set_title(text: String) -> void:
	var title := bar_row.get_child(1) as Label
	title.text = text


func _refresh_dm() -> void:
	code_label.text = String(view.get("code", ""))
	var reach: Dictionary = view.get("reach", {})
	var state := String(reach.get("state", ""))
	var color := UiTokens.TEXT_MUTED
	match state:
		"internet":
			color = UiTokens.SUCCESS
		"home", "cgnat", "double_nat", "no_network":
			color = UiTokens.WARNING
		"checking":
			color = UiTokens.INFO
	var head := String(reach.get("headline", ""))
	if bool(reach.get("confirmed", false)):
		head = "✓  A friend joined from the internet: your connection works."
		color = UiTokens.SUCCESS
	reach_label.text = head
	reach_label.add_theme_color_override("font_color", color)
	reach_detail.text = String(reach.get("detail", ""))
	# Who can join, and the door
	var setup: Dictionary = view.get("setup", {})
	for key: String in join_toggles:
		join_toggles[key].set_pressed_no_signal(bool(setup.get(key, false)))
	if not seats_spin.get_line_edit().has_focus():
		seats_spin.set_value_no_signal(int(setup.get("table/max_players", 6)))
	for child in door_list.get_children():
		child.queue_free()
	var waiting: Array = view.get("waiting", [])
	door_list.visible = not waiting.is_empty()
	if not waiting.is_empty():
		var at_door := label("AT THE DOOR", &"Banner")
		at_door.add_theme_color_override("font_color", UiTokens.WARNING)
		door_list.add_child(at_door)
	for p: Variant in waiting:
		var who := p as Dictionary
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", UiTokens.SPACE_2)
		var n := label(String(who["name"]))
		n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(n)
		var actor := String(who["actor"])
		row.add_child(_tip(button("Let in", &"PrimaryButton", func() -> void: _ask("let_in", {"who": actor})), "Lets %s sit down at the table." % String(who["name"])))
		row.add_child(_tip(button("Turn away", &"FlatButton", func() -> void: _ask("turn_away", {"who": actor})), "Doesn't let %s in." % String(who["name"])))
		door_list.add_child(row)
	if not waiting.is_empty():
		door_list.add_child(HSeparator.new())
	var counts := _ready_counts()
	ready_label.text = "%d of %d players ready" % [counts.x, counts.y] if counts.y > 0 else "Waiting for players to join"
	var playing := String(view.get("phase", "lobby")) != "lobby"
	start_button.text = "Back to the table" if playing else "Start the session"
	_glow(start_button, not playing and counts.y > 0 and counts.x == counts.y)


func _refresh_you() -> void:
	var you := _you()
	if not name_field.has_focus():
		name_field.text = String(you.get("name", ""))
	if name_picks != null:
		var mine := String(you.get("name", ""))
		var taken := PackedStringArray()
		for p: Variant in view.get("people", []):
			var who := String((p as Dictionary).get("name", "")) if p is Dictionary else ""
			if not who.is_empty() and who != mine:
				taken.append(who)
		name_picks.mark_in_use(taken)
	var ready := bool(you.get("ready", false))
	ready_button.text = "✓  Ready (press to undo)" if ready else "I'm ready"
	ready_button.theme_type_variation = &"" if ready else &"PrimaryButton"
	_glow(ready_button, not ready and String(you.get("role", "player")) == "player")
	hand_button.text = "Lower hand" if bool(you.get("hand", false)) else "Raise hand"
	seat_picker.clear()
	seat_picker.add_item("No seat (just me)")
	seat_picker.set_item_metadata(0, "")
	var mine := String(you.get("seat", ""))
	var setup: Dictionary = view.get("setup", {})
	var players_pick := bool(setup.get("seats/claim", true))
	seat_picker.disabled = String(you.get("role", "")) == "spectator"
	seat_picker.tooltip_text = "Spectators don't take a hero. Ask the DM for a seat." if seat_picker.disabled else \
		("Pick the hero you're playing" if players_pick else "The DM gives out the heroes here: picking one asks the DM for it.")
	for s: Variant in view.get("seats", []):
		var seat := s as Dictionary
		var taken := String(seat.get("taken_by", ""))
		var text := "%s (%s)" % [seat.get("character", "?"), seat.get("player", "")] if not String(seat.get("player", "")).is_empty() else String(seat.get("character", "?"))
		if not taken.is_empty() and taken != String(you.get("actor", "")):
			text += " · taken"
		seat_picker.add_item(text)
		var i := seat_picker.item_count - 1
		seat_picker.set_item_metadata(i, String(seat["id"]))
		seat_picker.set_item_disabled(i, not taken.is_empty() and taken != String(you.get("actor", "")))
		if String(seat["id"]) == mine:
			seat_picker.select(i)


func _refresh_people() -> void:
	for child in people_list.get_children():
		child.queue_free()
	var seats := {}
	for s: Variant in view.get("seats", []):
		seats[String((s as Dictionary)["id"])] = s
	for p: Variant in view.get("people", []):
		var who := p as Dictionary
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", UiTokens.SPACE_3)
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(14, 14)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.color = Color.html(String(who.get("color", "#888888")))
		row.add_child(dot)
		var text := String(who["name"])
		var seat_id := String(who.get("seat", ""))
		if seats.has(seat_id):
			text += " · " + String((seats[seat_id] as Dictionary).get("character", ""))
		var role := String(who.get("role", "player"))
		if role != "player":
			text += " · " + TableLobby.role_name(role)
		var n := label(text)
		n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		n.clip_text = true
		row.add_child(n)
		var marks := PackedStringArray()
		var wants := String(who.get("wants", ""))
		if is_dm and seats.has(wants):
			marks.append("would like %s" % String((seats[wants] as Dictionary).get("character", "")))
		if bool(who.get("hand", false)):
			marks.append("✋")
		if String(who.get("status", "")) == "away":
			marks.append("away")
		elif role == "player":
			marks.append("✓ ready" if bool(who.get("ready", false)) else "not ready")
		var ping := int(who.get("ping", 0))
		if ping > 0:
			marks.append("%d ms" % ping)
		var m := label("  ".join(marks), &"Caption")
		if ping > 250:
			m.add_theme_color_override("font_color", UiTokens.WARNING)
		row.add_child(m)
		if is_dm and role != "dm":
			row.add_child(_person_menu(who))
		people_list.add_child(row)


func _person_menu(who: Dictionary) -> MenuButton:
	var mb := MenuButton.new()
	mb.text = "⋯"
	mb.tooltip_text = "Give them a hero, change their role (player, co-DM or spectator), or remove them from the table."
	mb.flat = false
	var pop := mb.get_popup()
	var actor := String(who["actor"])
	var actions: Array[Array] = []
	var names := {}
	for p: Variant in view.get("people", []):
		names[String((p as Dictionary).get("actor", ""))] = String((p as Dictionary).get("name", ""))
	pop.add_separator("Give them a hero")
	actions.append([])
	for s: Variant in view.get("seats", []):
		var seat := s as Dictionary
		var holder := String(seat.get("taken_by", ""))
		var text := String(seat.get("character", "?"))
		if not holder.is_empty() and holder != actor:
			text += "   (%s; they swap)" % names.get(holder, "taken")
		pop.add_radio_check_item(text)
		pop.set_item_checked(pop.item_count - 1, holder == actor)
		actions.append(["assign_seat", {"who": actor, "seat": String(seat["id"]), "swap": true}])
	pop.add_item("No hero")
	actions.append(["assign_seat", {"who": actor, "seat": ""}])
	pop.add_separator()
	actions.append([])
	for pair: Array in [["player", "Make player"], ["co_dm", "Make co-DM"], ["spectator", "Make spectator"]]:
		if String(who.get("role", "")) != String(pair[0]):
			pop.add_item(String(pair[1]))
			actions.append(["set_role", {"who": actor, "role": String(pair[0])}])
	pop.add_separator()
	actions.append([])
	pop.add_item("Remove from the table")
	actions.append(["kick", {"who": actor}])
	pop.add_item("Remove and block for this session")
	actions.append(["ban", {"who": actor}])
	pop.index_pressed.connect(func(i: int) -> void:
		if i < actions.size() and not actions[i].is_empty():
			_ask(String(actions[i][0]), actions[i][1] as Dictionary))
	return mb


func _refresh_session(setup: Dictionary) -> void:
	for child in session_box.get_children():
		child.queue_free()
	var announce := String(setup.get("table/announcement", ""))
	if not announce.is_empty():
		var a := label(announce, &"H3", true)
		a.add_theme_color_override("font_color", UiTokens.ACCENT)
		session_box.add_child(a)
	var catch_up := String(setup.get("story/catch_up_note", ""))
	if not catch_up.is_empty():
		session_box.add_child(label(catch_up, &"Muted", true))
	if is_dm:
		var chapter := String(setup.get("story/chapter", ""))
		var where := "No chapter chosen yet (Edit setup → Story)."
		for ch in StoryOutline.chapters():
			if String(ch["id"]) == chapter:
				where = "You're running " + StoryOutline.label(ch, false) + " (title hidden here; Edit setup → Story shows it)."
		var w := label(where, &"Caption", true)
		w.add_theme_color_override("font_color", UiTokens.INFO)
		session_box.add_child(w)
	var recap := String(setup.get("table/recap", ""))
	session_box.add_child(label("Previously on…", &"Caption"))
	session_box.add_child(label(recap if not recap.is_empty() else "No recap yet.", &"" if not recap.is_empty() else &"Muted", true))
	var notes := String(setup.get("safety/content_notes", ""))
	if not notes.is_empty():
		session_box.add_child(label("Content notes: " + notes, &"Muted", true))
	session_box.add_child(label("Planned length: about %d hours" % int(setup.get("play/session_hours", 4)), &"Caption"))
	if is_dm:
		var dm_notes := String(setup.get("table/dm_notes", ""))
		if not dm_notes.is_empty():
			var n := label("Your notes (only you): " + dm_notes, &"Caption", true)
			n.add_theme_color_override("font_color", UiTokens.INFO)
			session_box.add_child(n)


func _refresh_rules(setup: Dictionary) -> void:
	for child in rules_box.get_children():
		child.queue_free()
	var chips := TableSetup.headline(setup)
	rules_box.add_child(label("  ·  ".join(chips), &"Muted", true))
	for g in TableSetup.rules_card(setup):
		if String(g["heading"]) == "Safety":
			continue
		var h := label(String(g["heading"]), &"Caption")
		h.custom_minimum_size.y = 28
		h.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		rules_box.add_child(h)
		for line in g["lines"] as PackedStringArray:
			rules_box.add_child(label(line, &"", true))


func _refresh_safety(setup: Dictionary) -> void:
	for child in safety_box.get_children():
		child.queue_free()
	var any := false
	for pair: Array in [["safety/lines", "Lines (never in the game)"], ["safety/veils", "Veils (fades out)"]]:
		var items: Array = setup.get(String(pair[0]), [])
		if not items.is_empty():
			any = true
			safety_box.add_child(label(String(pair[1]), &"Caption"))
			safety_box.add_child(label(", ".join(PackedStringArray(items)), &"", true))
	if bool(setup.get("safety/open_door", false)):
		safety_box.add_child(label("Open door: anyone may step away or leave at any time, no explanation needed.", &"Muted", true))
		any = true
	if not any:
		safety_box.add_child(label("No lines or veils set yet. The DM can add them under Safety.", &"Muted", true))
	if x_card_button != null and is_instance_valid(x_card_button):
		x_card_button.visible = bool(setup.get("safety/x_card", false))


# ------------------------------------------------------------------------------------------------ actions

func copy_code() -> void:
	var code := String(view.get("code", ""))
	if Clipboard.copy(code):
		Bus.toast("Join code copied. Paste it to your friends in Discord.", Bus.SUCCESS)
	else:
		Bus.toast("Couldn't reach the clipboard. Your code is %s." % code, Bus.WARNING)


func copy_invite() -> void:
	if Net.invite == null:
		return
	Clipboard.copy(Net.invite.invite_message())
	Bus.toast("Invite copied: install steps and the code, ready to paste into Discord.", Bus.SUCCESS)


func _new_code() -> void:
	var d := Confirm.ask("Make a new code?", "The current code stops working for newcomers. Everyone already here stays, and they can reconnect without it.", "New code")
	d.confirmed.connect(func() -> void:
		Net.new_code()
		Bus.toast("New join code made. Send it to anyone who still has to join.", Bus.SUCCESS))


func show_connection_help() -> void:
	var reach: Dictionary = view.get("reach", {})
	var m := Modal.new()
	m.set_title("Connection help")
	var p := int(reach.get("port", InviteCode.DEFAULT_PORT))
	var home := String(reach.get("home", ""))
	var steps := PackedStringArray([
		String(reach.get("headline", "")),
		String(reach.get("detail", "")),
		"",
		"How friends reach you: Lantern connects straight to this PC (no server in between), on UDP port %d." % p,
		"1. Windows: the first time you host, Windows asks whether Lantern may use networks. Choose Allow (private and public).",
		"2. Router: most routers open the port by themselves (UPnP). If yours didn't, open its settings page (often 192.168.0.1 or 192.168.1.1), find Port forwarding, and forward UDP %d to this PC (%s)." % [p, home if not home.is_empty() else "see Settings → About"],
		"3. Test it: ask one friend to join. When they're in, this panel shows a tick.",
		"",
		"Still stuck? If your provider uses carrier-grade NAT, no router setting helps: ask them for a public IPv4 address, or put an address your group can reach (for example a virtual network you already use) under Edit setup → Connection.",
	])
	var t := label("\n".join(steps), &"", true)
	t.custom_minimum_size.x = 640
	m.body.add_child(t)
	m.add_button("Close", true, &"PrimaryButton", true)
	m.open()


## The whole table setup in a dialog, opened at `section` ("Seats", "Rules"…) when given.
func open_setup(section: String = "") -> void:
	var m := Modal.new()
	m.set_title("Table setup")
	m.set_message("Changes reach everyone at once and are saved for next time.")
	var tabs := TabContainer.new()
	tabs.custom_minimum_size = SETUP_TABS_SIZE
	var setup: Dictionary = view.get("setup", {})
	for section_name in TableSetup.sections():
		var scroll := ScrollContainer.new()
		scroll.name = section_name
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		var form := SetupForm.new(section_name, setup)
		form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		form.value_changed.connect(func(key: String, value: Variant) -> void: _ask("set_setup", {"key": key, "value": value}))
		scroll.add_child(form)
		tabs.add_child(scroll)
	HostSetupScreen.fit_choices(tabs)
	for i in range(tabs.get_tab_count()):
		tabs.get_tab_bar().set_tab_tooltip(i, String(HostSetupScreen.TAB_TIPS.get(tabs.get_tab_title(i), "")))
	var open_at := TableSetup.sections().find(section)
	if open_at >= 0:
		tabs.current_tab = open_at
	m.body.add_child(tabs)
	m.add_button("Done", true, &"PrimaryButton", true)
	_setup_modal = m
	m.open()


## Everyone goes to the table with the map veiled; the DM reveals the scene when it's built.
func start_hidden() -> void:
	var d := Confirm.ask("Start with the map hidden?", "Everyone moves to the table, but they see \"The DM is setting the scene\" until you reveal it. Good when you still need a minute to place tokens.", "Start, map hidden", false, "Not yet")
	d.confirmed.connect(func() -> void: _ask("set_scene", {"note": ""}))


func start_session() -> void:
	if String(view.get("phase", "lobby")) != "lobby":
		Bus.go(&"table")
		return
	var counts := _ready_counts()
	if counts.y > 0 and counts.x < counts.y:
		var d := Confirm.ask("Start anyway?", "%d of %d players are ready." % [counts.x, counts.y], "Start the session", false, "Wait")
		d.confirmed.connect(func() -> void: _ask("start"))
		return
	_ask("start")


func tap_x_card() -> void:
	var d := Confirm.ask("Tap the X-card?", "The DM is told someone tapped it, never who. No explanation needed.", "Tap the X-card", true, "Cancel")
	d.confirmed.connect(func() -> void:
		_ask("x_card")
		Bus.toast("The DM has been told. Thank you for saying so.", Bus.SUCCESS))


func _announce() -> void:
	var text := announce_field.text.strip_edges()
	if text.is_empty():
		return
	_ask("announce", {"text": text})
	announce_field.text = ""


func _add_test_player() -> void:
	var n := Net.test_players.size() + 1
	Net.add_test_player("Test player %d" % n)


func _on_seat_picked(i: int) -> void:
	var seat := String(seat_picker.get_item_metadata(i))
	if seat.is_empty():
		_ask("claim_seat", {"seat": ""})
	else:
		# Takes the hero where players pick; asks the DM for it where the DM casts.
		_ask("request_seat", {"seat": seat})


## Sets `c`'s tooltip and hands it back, for controls made inline.
static func _tip(c: Control, text: String) -> Control:
	c.tooltip_text = text
	return c


## A slow breath on the button that's the obvious next step. Restarted only when it changes, so the
## lobby's frequent refreshes don't make it stutter.
func _glow(b: Button, on: bool) -> void:
	if not b.is_inside_tree() or bool(b.get_meta(&"_glowing", false)) == on:
		return
	b.set_meta(&"_glowing", on)
	UiMotion.breathe(b, on)


func _ask(op: String, args: Dictionary = {}) -> void:
	if Net.seat == null:
		return
	var r := Net.seat.lobby_request(op, args)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)


func _you() -> Dictionary:
	return view.get("you", {})


func _ready_counts() -> Vector2i:
	var ready := 0
	var total := 0
	for p: Variant in view.get("people", []):
		var who := p as Dictionary
		if String(who.get("role", "")) == "player" and String(who.get("status", "")) == "here":
			total += 1
			if bool(who.get("ready", false)):
				ready += 1
	return Vector2i(ready, total)


func _scroll_column(parent: Control, ratio: float) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_stretch_ratio = ratio
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", UiTokens.SPACE_5)
	scroll.add_child(col)
	return col
