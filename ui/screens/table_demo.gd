class_name TableDemo
extends Screen
## Phase 1's working table. A shared counter goes through the real path every later feature uses:
## command → host checks it → event → every seat's copy of the state. On top of it:
## - undo and redo, with labels saying what they'd do (or why they can't);
## - the history of what happened;
## - a test player (Avander) to see a player's view and what players aren't allowed to do;
## - the DM's join code with "Copy code" and "Copy invite".
##
## Everything here is local to this PC; friends connect from Phase 3.

const SENDING_AFTER := 0.25  # seconds before "Sending…" shows, so a fast answer never flickers
const HISTORY_SHOWN := 60

var counter: StatLabel
var amount: NumberField
var set_field: NumberField
var undo_button: Button
var redo_button: Button
var sending: Label
var history: VBoxContainer
var people: VBoxContainer
var test_toggle: CheckButton
var test_panel: VBoxContainer
var test_view: Label
var code_label: Label
var invite: InviteCode = null
var test_seat: ClientSession = null

var _waiting_for := 0.0
var _leaving := false


func _init() -> void:
	super()
	var column := layout_with_bar("Your table", "Main menu")
	sending = label("Sending…", &"Muted")
	sending.visible = false
	bar_row.add_child(sending)
	undo_button = button("Undo", &"", _undo)
	undo_button.name = "Undo"
	bar_row.add_child(undo_button)
	redo_button = button("Redo", &"", _redo)
	redo_button.name = "Redo"
	bar_row.add_child(redo_button)

	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	column.add_child(margin)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", UiTokens.SPACE_5)
	margin.add_child(cols)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.15
	left.add_theme_constant_override("separation", UiTokens.SPACE_5)
	cols.add_child(left)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", UiTokens.SPACE_5)
	cols.add_child(right)

	left.add_child(panel_of(_counter_card()))
	left.add_child(panel_of(_invite_card()))
	right.add_child(panel_of(_people_card()))
	var hist := _history_card()
	panel_of(hist).size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(panel_of(hist))


# ------------------------------------------------------------------------------------------------ cards

func _counter_card() -> VBoxContainer:
	var c := card("Counter")
	c.add_child(label("A stand-in for everything the table will share (hit points, the map, the dice). Every change goes through the DM's PC, so every seat agrees.", &"Muted", true))
	counter = StatLabel.new()
	counter.name = "Counter"
	counter.theme_type_variation = &"Value"
	c.add_child(counter)
	c.add_child(label("Hover the number to see where it came from.", &"Caption"))
	var row := HBoxContainer.new()
	c.add_child(row)
	row.add_child(button("−1", &"", _add.bind(-1)))
	row.add_child(button("+1", &"", _add.bind(1)))
	var spacer := Control.new()
	spacer.custom_minimum_size.x = UiTokens.SPACE_3
	row.add_child(spacer)
	amount = NumberField.new(5, CounterModule.LOWEST, CounterModule.HIGHEST)
	amount.name = "Amount"
	row.add_child(amount)
	var add := button("Add", &"PrimaryButton", _add_amount)
	add.name = "Add"
	row.add_child(add)
	var dm_row := HBoxContainer.new()
	c.add_child(dm_row)
	dm_row.add_child(label("DM:", &"Muted"))
	set_field = NumberField.new(0, CounterModule.LOWEST, CounterModule.HIGHEST)
	set_field.name = "SetTo"
	dm_row.add_child(set_field)
	dm_row.add_child(button("Set to this", &"", _set_to))
	dm_row.add_child(button("Reset to 0", &"FlatButton", _reset))
	return c


func _invite_card() -> VBoxContainer:
	var c := card("Invite friends")
	c.add_child(label("Friends paste this code into Join a game. It points straight to this PC: no server in between.", &"Muted", true))
	code_label = label("", &"H2")
	code_label.name = "JoinCode"
	code_label.add_theme_font_override("font", UiTokens.mono_font())
	code_label.mouse_filter = Control.MOUSE_FILTER_STOP
	code_label.tooltip_text = "Share it only with your group: it contains this PC's address."
	c.add_child(code_label)
	var row := HBoxContainer.new()
	c.add_child(row)
	row.add_child(button("Copy code", &"PrimaryButton", copy_code))
	row.add_child(button("Copy invite", &"", copy_invite))
	row.add_child(button("New code", &"FlatButton", new_code))
	c.add_child(label("Preview: friends can join from Phase 3. This build makes the code from this PC's home-network address; Phase 3 uses the public one your router reports.", &"Caption", true))
	return c


func _people_card() -> VBoxContainer:
	var c := card("At the table")
	people = VBoxContainer.new()
	c.add_child(people)
	test_toggle = CheckButton.new()
	test_toggle.name = "TestPlayer"
	test_toggle.text = "Add a test player (Avander) to see a player's view"
	test_toggle.toggled.connect(set_test_player)
	c.add_child(test_toggle)
	test_panel = VBoxContainer.new()
	test_panel.visible = false
	c.add_child(test_panel)
	test_view = label("", &"")
	test_panel.add_child(test_view)
	var row := HBoxContainer.new()
	test_panel.add_child(row)
	row.add_child(button("+1 as Avander", &"", _test_add))
	row.add_child(button("Set to 0 as Avander", &"", _test_set))
	row.add_child(button("Undo as Avander", &"FlatButton", _test_undo))
	test_panel.add_child(label("Players can add but not set: try it to see how a refusal is explained.", &"Caption", true))
	return c


func _history_card() -> VBoxContainer:
	var c := card("What happened")
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 160
	c.add_child(scroll)
	history = VBoxContainer.new()
	history.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	history.add_theme_constant_override("separation", UiTokens.SPACE_1)
	scroll.add_child(history)
	return c


# ------------------------------------------------------------------------------------------------ lifecycle

func on_enter() -> void:
	Store.changed.connect(_on_changed)
	Store.history_changed.connect(refresh_all)
	Store.table_opened.connect(refresh_all)
	Store.refused.connect(_on_refused)
	Net.player_joined.connect(_on_player_joined)
	Net.player_left.connect(_on_player_left)
	Store.open(Net.host_local("DM"))
	new_code(false)
	refresh_all()


func on_exit() -> void:
	set_test_player(false)
	Store.changed.disconnect(_on_changed)
	Store.history_changed.disconnect(refresh_all)
	Store.table_opened.disconnect(refresh_all)
	Store.refused.disconnect(_on_refused)
	Net.player_joined.disconnect(_on_player_joined)
	Net.player_left.disconnect(_on_player_left)
	Store.close()
	Net.stop()


func handle_back() -> bool:
	if _leaving:
		return false
	var d := ConfirmDialog.ask("Leave the table?", "Everyone at the table will be disconnected. This demo table isn't saved: saving arrives in Phase 2.", "Leave", true, "Stay")
	d.confirmed.connect(func() -> void:
		_leaving = true
		Bus.back())
	return true


func default_focus() -> Control:
	return amount.field


func _process(delta: float) -> void:
	var waiting := Store.seat != null and Store.seat.waiting_count() > 0
	_waiting_for = _waiting_for + delta if waiting else 0.0
	sending.visible = _waiting_for >= SENDING_AFTER


# ------------------------------------------------------------------------------------------------ actions

func _add(by: int) -> void:
	_send(CounterModule.ADD, {"amount": by})


func _add_amount() -> void:
	if amount.commit():
		_add(amount.value)


func _set_to() -> void:
	if set_field.commit():
		_send(CounterModule.SET, {"value": set_field.value})


func _reset() -> void:
	if int(Store.value(CounterModule.PATH, 0)) == 0:
		Bus.toast("The counter is already 0.")
		return
	if _send(CounterModule.SET, {"value": 0}):
		Bus.toast("Counter reset to 0.", Bus.SUCCESS, "Undo", _undo)


func _undo() -> void:
	var r := Store.undo()
	if not r.ok:
		Bus.toast(r.message, Bus.INFO)


func _redo() -> void:
	var r := Store.redo()
	if not r.ok:
		Bus.toast(r.message, Bus.INFO)


func _send(type: StringName, payload: Dictionary) -> bool:
	var r := Store.request(type, payload)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
	return r.ok


func copy_code() -> void:
	if Clipboard.copy(invite.text()):
		Bus.toast("Join code copied. Paste it to your friends in Discord.", Bus.SUCCESS)
	else:
		Bus.toast("Couldn't reach the clipboard. Your code is %s." % invite.text(), Bus.WARNING)


func copy_invite() -> void:
	Clipboard.copy(invite.invite_message())
	Bus.toast("Invite copied: install steps and the code, ready to paste into Discord.", Bus.SUCCESS)


func new_code(announce: bool = true) -> void:
	var r := InviteCode.create(_local_address())
	if not r.ok:
		Bus.toast(r.message, Bus.ERROR)
		return
	invite = r.value
	code_label.text = invite.text()
	if announce:
		Bus.toast("New join code made. The old one won't work any more.", Bus.SUCCESS)


## The test player: a second seat on this PC that sees what a player sees.
func set_test_player(on: bool) -> void:
	test_toggle.set_pressed_no_signal(on)
	test_panel.visible = on
	if on and test_seat == null and Net.is_hosting():
		test_seat = Net.add_test_player("Avander")
		test_seat.store.changed.connect(_on_test_changed)
		test_seat.refused.connect(_on_test_refused)
	elif not on and test_seat != null:
		test_seat.store.changed.disconnect(_on_test_changed)
		test_seat.refused.disconnect(_on_test_refused)
		if Net.is_hosting():
			Net.remove_test_player(test_seat)
		test_seat = null
	_refresh_test_view()


func _test_add() -> void:
	if test_seat != null:
		test_seat.request(CounterModule.ADD, {"amount": 1})


func _test_set() -> void:
	if test_seat != null:
		test_seat.request(CounterModule.SET, {"value": 0})


func _test_undo() -> void:
	if test_seat == null:
		return
	var label_r := test_seat.undo_label()
	if not label_r.ok:
		Bus.toast("Avander can't undo: %s" % label_r.message)
		return
	test_seat.undo()


# ------------------------------------------------------------------------------------------------ showing

func refresh_all() -> void:
	_refresh_counter()
	_refresh_undo()
	_refresh_history()
	_refresh_people()
	_refresh_test_view()


func _on_changed(path: String) -> void:
	if StateStore.touches(path, CounterModule.PATH):
		_refresh_counter()


func _on_refused(message: String) -> void:
	Bus.toast(message, Bus.WARNING)


func _on_player_joined(display_name: String) -> void:
	Bus.toast("%s joined the table." % display_name)
	_refresh_people()


func _on_player_left(display_name: String) -> void:
	Bus.toast("%s left the table." % display_name)
	_refresh_people()


func _on_test_changed(path: String) -> void:
	if StateStore.touches(path, CounterModule.PATH):
		_refresh_test_view()


func _on_test_refused(_type: StringName, _code: StringName, message: String) -> void:
	Bus.toast("Avander was refused: %s" % message, Bus.WARNING)


func _refresh_counter() -> void:
	counter.breakdown = breakdown()


## The counter as a sum of who changed it, from the history (undone changes don't count).
func breakdown() -> Breakdown:
	var b := Breakdown.new("Counter")
	var current := int(Store.value(CounterModule.PATH, 0))
	if Store.seat == null:
		return b.add("start", current)
	var by_actor: Dictionary[String, int] = {}
	for t in Store.seat.store.transactions():
		if bool(t.get("undone", false)):
			continue
		for e: GameEvent in t.get("events", []):
			if e.type == CounterModule.CHANGED:
				var who := String(t.get("actor", "?"))
				by_actor[who] = by_actor.get(who, 0) + int(e.payload.get("by", 0))
	b.add("start", 0)
	for who: String in by_actor:
		if by_actor[who] != 0:
			b.add(_name_of(who), by_actor[who])
	if b.total() != current:  # never show a sum that doesn't add up
		return Breakdown.new("Counter").add("now", current)
	return b


func _refresh_undo() -> void:
	for pair: Array in [[undo_button, Store.seat.undo_label() if Store.seat != null else null, "Undo", "input/undo"], [redo_button, Store.seat.redo_label() if Store.seat != null else null, "Redo", "input/redo"]]:
		var b: Button = pair[0]
		var r: Result = pair[1]
		var shortcut := Settings.shortcut_text(String(pair[3]))
		if r != null and r.ok:
			b.text = String(r.value)
			b.disabled = false
			b.tooltip_text = shortcut
		else:
			b.text = String(pair[2])
			b.disabled = true
			b.tooltip_text = r.message if r != null else "Open a table first."


func _refresh_history() -> void:
	for child in history.get_children():
		child.queue_free()
	if Store.seat == null:
		return
	var txs := Store.seat.store.transactions()
	if txs.is_empty():
		history.add_child(label("Nothing yet. Change the counter and it appears here.", &"Caption", true))
		return
	var shown := 0
	for i in range(txs.size() - 1, -1, -1):
		var t := txs[i]
		var undone := bool(t.get("undone", false))
		var row := label("%s  ·  %s%s" % [_name_of(String(t.get("actor", "?"))), Store.seat.store.describe_tx(t), "  (undone)" if undone else ""], &"Caption" if undone else &"", true)
		history.add_child(row)
		shown += 1
		if shown >= HISTORY_SHOWN:
			break
	_refresh_undo()


func _refresh_people() -> void:
	for child in people.get_children():
		child.queue_free()
	if not Net.is_hosting():
		return
	for p in Net.host.people():
		var role := String(p.get("role", ""))
		people.add_child(label("%s  ·  %s" % [String(p.get("name", "?")), "DM" if role == String(CommandContext.DM) else "Player"]))


func _refresh_test_view() -> void:
	if test_seat == null:
		test_view.text = ""
		return
	test_view.text = "Avander's screen shows the counter at %d." % int(test_seat.store.get_value(CounterModule.PATH, 0))


func _name_of(actor: String) -> String:
	if actor == HostSession.DM_ACTOR:
		return "DM"
	if Net.is_hosting():
		for p in Net.host.people():
			if String(p.get("actor", "")) == actor:
				return String(p.get("name", actor))
	return actor


## This PC's home-network address (a preview: Phase 3 asks the router for the public one).
static func _local_address() -> String:
	for a in IP.get_local_addresses():
		if a.begins_with("192.168.") or a.begins_with("10."):
			return a
		if a.begins_with("172."):
			var second := a.get_slice(".", 1).to_int()
			if second >= 16 and second <= 31:
				return a
	return "127.0.0.1"
