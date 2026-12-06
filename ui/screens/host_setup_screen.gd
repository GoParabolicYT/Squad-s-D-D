class_name HostSetupScreen
extends Screen
## "Host a game": pick one of your saved tables (or a starting point), check the setup, press Host.
##
## Progressive disclosure: everything has a sensible default, so a DM can press Host straight away; the
## tabs hold every choice an experienced DM may want (seats, rules, how the table runs, the campaign's own
## systems, safety tools, the connection). The setup is saved on this PC when hosting starts, and again
## whenever it's changed from the lobby.

var tabs: TabContainer
var host_button: Button
var title_label: Label
var headline: Label
var status: Label
var tables_list: VBoxContainer
var values: Dictionary = {}
var profile_id := ""

var _forms: Array[SetupForm] = []


func _init() -> void:
	super()
	var column := layout_with_bar("Host a game", "Main menu")
	host_button = button("Host this table  →", &"PrimaryButton", host_now)
	host_button.name = "HostButton"
	host_button.custom_minimum_size = Vector2(240, 48)
	host_button.tooltip_text = "Opens your table and gives you a join code to send your friends"
	bar_row.add_child(host_button)

	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	column.add_child(margin)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", UiTokens.SPACE_5)
	margin.add_child(cols)

	# Left: your tables and starting points.
	var side := card("Your tables")
	panel_of(side).custom_minimum_size.x = 330
	cols.add_child(panel_of(side))
	var side_scroll := ScrollContainer.new()
	side_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(side_scroll)
	tables_list = VBoxContainer.new()
	tables_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tables_list.add_theme_constant_override("separation", UiTokens.SPACE_2)
	side_scroll.add_child(tables_list)
	panel_of(side).size_flags_vertical = Control.SIZE_EXPAND_FILL

	# Right: the setup itself.
	var main := VBoxContainer.new()
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", UiTokens.SPACE_3)
	cols.add_child(main)
	title_label = label("", &"H1")
	main.add_child(title_label)
	headline = label("", &"Muted", true)
	main.add_child(headline)
	status = label("", &"Caption", true)
	main.add_child(status)
	tabs = TabContainer.new()
	tabs.name = "Tabs"
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.add_child(tabs)


func on_enter() -> void:
	_fill_tables()
	var saved := TableProfiles.list()
	if not saved.is_empty():
		load_saved(String(saved[0]["id"]))
	else:
		load_preset(TableSetup.PRESET_OUR_CAMPAIGN)


func default_focus() -> Control:
	return host_button


## Starts from a built-in starting point.
func load_preset(id: StringName) -> void:
	profile_id = ""
	_show(TableSetup.preset(id))
	for p in TableSetup.presets():
		if p["id"] == id:
			status.text = "New table from \"%s\". Everything can be changed, here or later from the lobby." % p["name"]


## Loads a saved table. A new day means a new session, so the session number goes up by one.
func load_saved(id: String) -> void:
	var r := TableProfiles.load_setup(id)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		return
	profile_id = id
	var v: Dictionary = r.value
	var used_at := 0
	for t in TableProfiles.list():
		if String(t["id"]) == id:
			used_at = int(t["used_at"])
	var last_day := Time.get_date_string_from_unix_time(used_at)
	var today := Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()))
	status.text = "Your saved table."
	if used_at > 0 and last_day != today:
		var before := int(v["table/session_number"])
		v["table/session_number"] = before + 1
		v["table/session_title"] = ""
		status.text = "Your saved table. Session number went up from %d to %d: change it under Table if tonight isn't a new session." % [before, before + 1]
	_show(v)


## Hosting asks once per session where the story stands (continue or start over, the day, the chapter).
func host_now() -> void:
	if int(values.get("story/confirmed", 0)) != int(values.get("table/session_number", 1)):
		ask_story()
		return
	_host()


func ask_story() -> void:
	var m := Modal.new()
	m.name = "StoryPrompt"
	m.set_title("Where does tonight's story start?")
	m.set_message("Your group is already into the campaign. Choose whether the heroes carry on (you can adjust each sheet to catch them up from the lobby) or start over, and where in the story you are. Players are told whether you're continuing or starting over, and the day; never the chapter.")
	var form := SetupForm.new("Story", values)
	form.custom_minimum_size.x = 860
	form.value_changed.connect(_on_value_changed)
	m.body.add_child(form)
	var go := m.add_button("Host this table", true, &"PrimaryButton", true)
	go.name = "HostConfirmed"
	m.add_button("Back", false)
	go.pressed.connect(func() -> void:
		values["story/confirmed"] = int(values.get("table/session_number", 1))
		_host())
	m.open()


func _host() -> void:
	var r := Net.host_online(values, profile_id)
	if not r.ok:
		Bus.toast(r.message, Bus.ERROR)
		status.text = r.message
		return
	Bus.replace(&"lobby")


func _show(v: Dictionary) -> void:
	values = v.duplicate(true)
	for f in _forms:
		f.get_parent().get_parent().queue_free()
	_forms.clear()
	for child in tabs.get_children():
		tabs.remove_child(child)
		child.queue_free()
	for section in TableSetup.sections():
		var scroll := ScrollContainer.new()
		scroll.name = section
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		var pad := MarginContainer.new()
		pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for s: String in ["left", "top", "right", "bottom"]:
			pad.add_theme_constant_override("margin_" + s, UiTokens.SPACE_4)
		scroll.add_child(pad)
		var form := SetupForm.new(section, values)
		form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		form.value_changed.connect(_on_value_changed)
		pad.add_child(form)
		_forms.append(form)
		tabs.add_child(scroll)
	_refresh_head()


func _on_value_changed(key: String, value: Variant) -> void:
	values[key] = value
	for f in _forms:
		if f.section != String(TableSetup.field(key)["section"]):
			f.values[key] = value  # keep every form's copy whole, for the "when" switches
	_refresh_head()


func _refresh_head() -> void:
	var n := String(values.get("table/campaign_name", ""))
	title_label.text = "%s · Session %d" % [n if not n.is_empty() else "Untitled table", int(values.get("table/session_number", 1))]
	var chips := TableSetup.headline(values)
	var seats := (values.get("seats", []) as Array).size()
	chips.append("%d player seats" % int(values.get("table/max_players", 6)))
	if seats > 0:
		chips.append("%d reserved" % seats)
	if bool(values.get("table/approve_joins", false)):
		chips.append("You let people in")
	headline.text = "  ·  ".join(chips)


func _fill_tables() -> void:
	for child in tables_list.get_children():
		child.queue_free()
	var saved := TableProfiles.list()
	if saved.is_empty():
		tables_list.add_child(label("Tables you host are saved here, so next time it's one click.", &"Caption", true))
	for t in saved:
		var when := Time.get_date_string_from_unix_time(int(t["used_at"]))
		var b := _tile_button("%s\nSession %d · last hosted %s" % [t["name"], int(t["session"]), when])
		b.name = "Saved_" + String(t["id"])
		var id := String(t["id"])
		b.pressed.connect(func() -> void: load_saved(id))
		tables_list.add_child(b)
	var start := label("Start something new", &"H3")
	start.custom_minimum_size.y = 48
	start.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	tables_list.add_child(start)
	for p in TableSetup.presets():
		var b := _tile_button(String(p["name"]))
		b.name = "Preset_" + String(p["id"])
		b.tooltip_text = String(p["text"])
		var id: StringName = p["id"]
		b.pressed.connect(func() -> void: load_preset(id))
		tables_list.add_child(b)
		tables_list.add_child(label(String(p["text"]), &"Caption", true))


func _tile_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.custom_minimum_size.y = UiTokens.TARGET_MIN
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b
