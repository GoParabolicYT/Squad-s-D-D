class_name HostSetupScreen
extends Screen
## "Host a game": pick one of your saved tables (or a starting point), check the setup, press Host.
##
## Progressive disclosure: everything has a sensible default, so a DM can press Host straight away; the
## tabs hold every choice an experienced DM may want (seats, rules, how the table runs, the campaign's own
## systems, safety tools, the connection). The setup is saved on this PC when hosting starts, and again
## whenever it's changed from the lobby.
##
## The look: the main menu's night sky behind, dimmed; your tables down the left as leather tiles (the one
## being set up is framed in gold); tonight's table across the top, its rules as chips that open the tab
## they come from. Every tab, tile and chip explains itself when the mouse rests on it.

## What each tab holds, shown when the mouse rests on it (written from TableSetup's field groups).
const TAB_TIPS := {
	"Story": "Where tonight's story starts: whether the heroes carry on or start over, the day of the adventure, and the chapter (only you see the chapter).",
	"Table": "The campaign's name, tonight's session number and title, the \"Previously on…\" and lobby message players read, your own notes, and who can join: seats, spectators, letting people in yourself, joining late.",
	"Seats": "Seats you keep for your regulars by name, whether players pick their own seat, and what happens to a hero whose player can't make it.",
	"Rules": "The rules you play by: the edition, how characters are made and level up, optional rules, death and revival, and your house rules.",
	"At the table": "How play runs: automation, declared turns, who rolls what and who sees it, what combat shows players, table talk, what players may change on their own sheets, and break reminders.",
	"Campaign": "This campaign's own systems: more than one party, faction influence, progress clocks, settlement standing, the calendar, money and travel, contests and wagers, homebrew creatures. Switch on only what you use.",
	"Safety": "Safety tools for the table: lines and veils, content notes for tonight, the X-card, the open door, and stars and wishes at the end.",
	"Connection": "How friends reach this PC: the port, asking your router to open it, and which address goes in the join code.",
}
const RULES_CHIP_TIP := "One of the table's rules. Click to open the Rules tab."
## The narrowest a setup dropdown gets once its text is trimmed (fit_choices).
const CHOICE_MIN_WIDTH := 220.0

var tabs: TabContainer
var host_button: Button
var title_label: Label
var headline: Label  # the chips' words in one line; hidden, the chips show them
var status: Label
var tables_list: VBoxContainer
var values: Dictionary = {}
var profile_id := ""

var _forms: Array[SetupForm] = []
var _unsaved_ok := false
var _side: PanelContainer
var _head: PanelContainer
var _chips: HFlowContainer
var _tiles: Array[TableTile] = []


## No campaign is open (Phase 2, the Vault): hosting would keep nothing, so offer to pick one first.
func ask_campaign() -> void:
	var m := Modal.new()
	m.name = "CampaignPrompt"
	m.set_title("Which campaign is this?")
	m.set_message("No campaign is open, so nothing from tonight would be saved. Pick (or create) your campaign first: every change is then written to disk as it happens, with backups and a time machine.")
	var pick := m.add_button("Pick a campaign", true, &"PrimaryButton", true)
	pick.name = "PickCampaign"
	pick.tooltip_text = "Opens your campaigns: pick one, or make a new one, then come back here to host."
	var anyway := m.add_button("Host without saving", false)
	anyway.name = "HostUnsaved"
	anyway.tooltip_text = "Host tonight anyway. Nothing that happens at the table is kept once you close it."
	pick.pressed.connect(func() -> void: Bus.go(&"campaigns"))
	anyway.pressed.connect(func() -> void:
		_unsaved_ok = true
		host_now())
	m.open()


func _init() -> void:
	super()
	add_child(MenuBackdrop.new(MenuBackdrop.Mode.LIVE, 0.5))
	var column := layout_with_bar("Host a game", "Main menu")
	host_button = button("Host this table  →", &"PrimaryButton", host_now)
	host_button.name = "HostButton"
	host_button.custom_minimum_size = Vector2(240, 48)
	host_button.tooltip_text = "Opens your table and gives you a join code to send your friends. Everything here can still be changed from the lobby."
	bar_row.add_child(host_button)

	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for edge: String in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, UiTokens.SPACE_5)
	column.add_child(margin)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", UiTokens.SPACE_5)
	margin.add_child(cols)

	# Left: your tables and starting points.
	var side := _ornate()
	_side = side.get_parent().get_parent() as PanelContainer
	_side.name = "Tables"
	_side.custom_minimum_size.x = 380
	_side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_child(_side)
	side.add_child(_banner("YOUR TABLES", "Tables you've hosted on this PC, most recent first. Pick one to carry on with it: its setup loads on the right."))
	var side_scroll := ScrollContainer.new()
	side_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(side_scroll)
	tables_list = VBoxContainer.new()
	tables_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tables_list.add_theme_constant_override("separation", UiTokens.SPACE_2)
	side_scroll.add_child(tables_list)

	# Right: tonight's table, then the setup itself.
	var main := VBoxContainer.new()
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", UiTokens.SPACE_3)
	cols.add_child(main)
	var head := _ornate()
	_head = head.get_parent().get_parent() as PanelContainer
	_head.name = "Tonight"
	main.add_child(_head)
	head.add_child(_banner("TONIGHT'S TABLE", "The table you're about to host. Change anything in the tabs below; you can change it again from the lobby."))
	title_label = label("", &"H1")
	title_label.mouse_filter = Control.MOUSE_FILTER_PASS
	title_label.tooltip_text = "The campaign's name and tonight's session number. Change them under the Table tab."
	head.add_child(title_label)
	_chips = HFlowContainer.new()
	_chips.name = "Chips"
	_chips.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	_chips.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	head.add_child(_chips)
	headline = label("", &"Muted", true)
	headline.visible = false
	head.add_child(headline)
	status = label("", &"Caption", true)
	status.mouse_filter = Control.MOUSE_FILTER_PASS
	status.tooltip_text = "Where this setup came from, and what changes when you host it."
	head.add_child(status)
	tabs = TabContainer.new()
	tabs.name = "Tabs"
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.tab_changed.connect(_on_tab_changed)
	main.add_child(tabs)


func on_enter() -> void:
	_fill_tables()
	if Vault.is_open():
		status.text = "Hosting campaign \"%s\": every change is saved as it happens." % Vault.open_id()
	var saved := TableProfiles.list()
	if not saved.is_empty():
		load_saved(String(saved[0]["id"]))
	else:
		load_preset(TableSetup.PRESET_OUR_CAMPAIGN)
	_entrance()


func default_focus() -> Control:
	return host_button


## Starts from a built-in starting point.
func load_preset(id: StringName) -> void:
	profile_id = ""
	var v := TableSetup.preset(id)
	# This PC's usual DM name (NamePicks' local list), for a new table that still says "DM".
	var names := NamePicks.defaults()
	if bool(names["from_file"]) and String(v.get("table/dm_name", "")).strip_edges() in ["", NamePicks.DM_PLACEHOLDER]:
		v["table/dm_name"] = String(names["dm"])
	_show(v)
	_select("Preset_" + String(id))
	for p: Dictionary in TableSetup.presets():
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
	for t: Dictionary in TableProfiles.list():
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
	_select("Saved_" + id)


## Shows the tab for `section` (one of TableSetup.SECTIONS), e.g. when a chip is clicked.
func open_tab(section: String) -> void:
	var i := TableSetup.SECTIONS.find(section)
	if i >= 0 and i < tabs.get_tab_count():
		tabs.current_tab = i


## Hosting asks once per session where the story stands (continue or start over, the day, the chapter).
func host_now() -> void:
	if not Vault.is_open() and not _unsaved_ok:
		ask_campaign()
		return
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
	fit_choices(form)
	m.body.add_child(form)
	var go := m.add_button("Host this table", true, &"PrimaryButton", true)
	go.name = "HostConfirmed"
	go.tooltip_text = "Opens the table with these choices and takes you to the lobby."
	var back := m.add_button("Back", false)
	back.tooltip_text = "Back to the setup; nothing is hosted yet."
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
	var was := maxi(tabs.current_tab, 0)
	_forms.clear()
	for child: Node in tabs.get_children():
		tabs.remove_child(child)
		child.queue_free()
	for section: String in TableSetup.sections():
		var scroll := ScrollContainer.new()
		scroll.name = section
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		var pad := MarginContainer.new()
		pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for edge: String in ["left", "top", "right", "bottom"]:
			pad.add_theme_constant_override("margin_" + edge, UiTokens.SPACE_4)
		scroll.add_child(pad)
		var form := SetupForm.new(section, values)
		form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		form.value_changed.connect(_on_value_changed)
		pad.add_child(form)
		_forms.append(form)
		tabs.add_child(scroll)
	fit_choices(tabs)
	var bar := tabs.get_tab_bar()
	for i in range(tabs.get_tab_count()):
		bar.set_tab_tooltip(i, String(TAB_TIPS.get(tabs.get_tab_title(i), "")))
	tabs.current_tab = mini(was, tabs.get_tab_count() - 1)  # a different table, the same tab
	_refresh_head()


func _on_value_changed(key: String, value: Variant) -> void:
	values[key] = value
	for f in _forms:
		if f.section != String(TableSetup.field(key)["section"]):
			f.values[key] = value  # keep every form's copy whole, for the "when" switches
	_refresh_head()


## The tab just shown fades in, so switching reads as turning a page rather than a jump.
func _on_tab_changed(_index: int) -> void:
	var shown := tabs.get_current_tab_control()
	if shown != null and is_visible_in_tree():
		UiMotion.stagger([shown], 0.0, 0.0, 0.22)


func _refresh_head() -> void:
	var n := String(values.get("table/campaign_name", ""))
	title_label.text = "%s · Session %d" % [n if not n.is_empty() else "Untitled table", int(values.get("table/session_number", 1))]
	var chips: Array[PackedStringArray] = []  # [words, tooltip, the tab it opens]
	for rule: String in TableSetup.headline(values):
		chips.append(PackedStringArray([rule, RULES_CHIP_TIP, "Rules"]))
	chips.append(PackedStringArray(["%d player seats" % int(values.get("table/max_players", 6)), "How many players can sit down tonight. Click to change it under the Table tab.", "Table"]))
	var seats := (values.get("seats", []) as Array).size()
	if seats > 0:
		chips.append(PackedStringArray(["%d reserved" % seats, "Seats kept for your regulars by name. Click to see them under the Seats tab.", "Seats"]))
	if bool(values.get("table/approve_joins", false)):
		chips.append(PackedStringArray(["You let people in", "Nobody sits down until you let them in from the lobby. Click to change it under the Table tab.", "Table"]))
	var words := PackedStringArray()
	for c in chips:
		words.append(c[0])
	var line := "  ·  ".join(words)
	if line == headline.text and _chips.get_child_count() > 0:
		return  # typing in a field shouldn't rebuild the chips under the mouse
	headline.text = line
	for old: Node in _chips.get_children():
		_chips.remove_child(old)
		old.queue_free()
	for c in chips:
		_chips.add_child(_chip(c[0], c[1], c[2]))


## A rule as a small pill: hover explains it, a click opens the tab it comes from.
func _chip(words: String, tip: String, section: String) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.theme_type_variation = &"Chip"
	chip.tooltip_text = tip
	chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var text := label(words, &"Caption")
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(text)
	chip.gui_input.connect(func(e: InputEvent) -> void:
		var click := e as InputEventMouseButton
		if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
			UiFeedback.play(&"ui.click")
			open_tab(section))
	chip.mouse_entered.connect(func() -> void: chip.modulate = Color(1.18, 1.12, 0.96))
	chip.mouse_exited.connect(func() -> void: chip.modulate = Color.WHITE)
	return chip


func _fill_tables() -> void:
	for child: Node in tables_list.get_children():
		tables_list.remove_child(child)  # out of the tree now, so the new tiles keep their names
		child.queue_free()
	_tiles.clear()
	var saved := TableProfiles.list()
	if saved.is_empty():
		tables_list.add_child(label("Tables you host are saved here, so next time it's one click.", &"Caption", true))
	for t: Dictionary in saved:
		var id := String(t["id"])
		var day := Time.get_date_string_from_unix_time(int(t["used_at"]))
		var tile := TableTile.new(String(t["name"]), "Session %d · last hosted %s" % [int(t["session"]), day])
		tile.name = "Saved_" + id
		tile.tooltip_text = "Carry on with \"%s\" (session %d, last hosted %s). On a new day the session number goes up by one; change it under the Table tab if tonight isn't a new session." % [t["name"], int(t["session"]), day]
		tile.pressed.connect(func() -> void: load_saved(id))
		_add_tile(tile)
	var start := _banner("START SOMETHING NEW", "Starting points for a new table. Each one sets sensible defaults that you can change in the tabs.")
	start.custom_minimum_size.y = 44
	start.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	tables_list.add_child(start)
	for p: Dictionary in TableSetup.presets():
		var pid: StringName = p["id"]
		var tile := TableTile.new(String(p["name"]), String(p["text"]), _crest(String(p["name"])))
		tile.name = "Preset_" + String(pid)
		tile.tooltip_text = "A new table from \"%s\". %s" % [p["name"], p["text"]]
		tile.pressed.connect(func() -> void: load_preset(pid))
		_add_tile(tile)


func _add_tile(tile: TableTile) -> void:
	tables_list.add_child(tile)
	_tiles.append(tile)


## Frames the tile of the table being set up in gold.
func _select(tile_name: String) -> void:
	for tile in _tiles:
		tile.selected = String(tile.name) == tile_name


## A preset's crest: the year for the standard rules ("14", "24"), otherwise its first letter.
static func _crest(title: String) -> String:
	for year: String in ["2014", "2024"]:
		if title.contains(year):
			return year.right(2)
	return title.substr(0, 1).to_upper()


## Keeps setup dropdowns from widening the screen. A dropdown asks for room for its chosen words, and
## "Continue where we left off (I'll update each hero's sheet to catch up)" made the setup column wider
## than the 1280 x 720 room every screen must fit (SettingsSchema.MIN_ROOM). Here the words are trimmed to
## the room the row gives, ending in "…". A dropdown with no hover text of its own (the chapter picker)
## shows its full choice on hover; the others already spell out every option in theirs.
## Runs on every dropdown under `root`, once each (setup_form.gd is Phase 1's; this works from outside).
static func fit_choices(root: Node) -> void:
	for n: Node in root.find_children("*", "OptionButton", true, false):
		var o := n as OptionButton
		if o.has_meta(&"fit_choice"):
			continue
		o.set_meta(&"fit_choice", true)
		o.fit_to_longest_item = false
		o.clip_text = true
		o.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		o.custom_minimum_size.x = maxf(o.custom_minimum_size.x, CHOICE_MIN_WIDTH)
		if o.tooltip_text.is_empty():
			o.mouse_entered.connect(func() -> void: o.tooltip_text = o.get_item_text(o.selected) if o.selected >= 0 else "")


func _banner(text: String, tip: String) -> Label:
	var l := label(text, &"Banner")
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


## An "Ornate" panel with gilt corners. Returns the column to fill; the panel is its grandparent.
func _ornate() -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Ornate"
	var pad := MarginContainer.new()
	for edge: String in ["left", "right", "top"]:
		pad.add_theme_constant_override("margin_" + edge, UiTokens.SPACE_4)
	pad.add_theme_constant_override("margin_bottom", UiTokens.SPACE_3)
	panel.add_child(pad)
	panel.add_child(OrnateFrame.new())
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	pad.add_child(box)
	return box


## The panels settle in, the tiles arrive one after another, and Host starts its slow breath.
func _entrance() -> void:
	await get_tree().process_frame
	if not is_inside_tree():
		return
	UiMotion.breathe(host_button, true)
	if UiTokens.reduce_motion():
		return
	UiMotion.settle(_side)
	UiMotion.settle(_head, 0.5)
	UiMotion.stagger(_tiles, 0.12, 0.04)
