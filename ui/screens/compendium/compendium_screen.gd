class_name CompendiumScreen
extends Screen
## The compendium (Phase 4.9): search every loaded rule, spell, monster and item, filter by type (and by
## spell level or challenge rating), and read the entry as a rich card. "Duplicate & edit" opens the homebrew
## editor on a copy.
##
## params (all optional): {"type": "spell", "id": "fireball", "query": "fire"} to open on an entry.
## Router id (planned): &"compendium". Works at 1366×768: the list keeps a fixed width, the card takes the rest.

const TYPE_FILTERS: Array[Array] = [
	["all", "All"], ["spell", "Spells"], ["monster", "Monsters"], ["item", "Equipment"], ["class", "Classes"],
	["race", "Races"], ["condition", "Conditions"], ["rules", "Rules"],
]
const RULES_TYPES: Array[String] = ["subclass", "subrace", "background", "feat", "skill", "ability", "damage_type", "language"]
const MAX_ROWS := 250
const LIST_WIDTH := 300

var lib: ContentLibrary
var search_box: LineEdit
var count_label: Label
var level_pick: OptionButton
var cr_pick: OptionButton
var list_box: VBoxContainer
var list_scroll: ScrollContainer
var entry_card: EntryCard
var card_scroll: ScrollContainer
var edit_button: Button
var current_type := "all"
var selected := {}
var _type_buttons: Dictionary[String, Button] = {}
var _rows: Array[Button] = []
var _debounce: Timer
var _results: Array[Dictionary] = []


func _init() -> void:
	super()
	var column := layout_with_bar("Compendium", "Main menu")
	count_label = label("", &"Caption")
	bar_row.add_child(count_label)
	edit_button = button("Duplicate & edit", &"FlatButton", _on_duplicate)
	edit_button.tooltip_text = "Copy this entry into your homebrew pack and change it."
	bar_row.add_child(edit_button)
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	margin.add_theme_constant_override("margin_top", UiTokens.SPACE_4)
	margin.add_theme_constant_override("margin_bottom", UiTokens.SPACE_4)
	column.add_child(margin)
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", UiTokens.SPACE_5)
	margin.add_child(split)
	split.add_child(_build_list_side())
	card_scroll = ScrollContainer.new()
	card_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(card_scroll)
	entry_card = EntryCard.new()
	entry_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card_scroll.add_child(entry_card)
	_debounce = Timer.new()
	_debounce.one_shot = true
	_debounce.wait_time = 0.12
	_debounce.timeout.connect(refresh)
	add_child(_debounce)


func _build_list_side() -> Control:
	var side := VBoxContainer.new()
	side.custom_minimum_size.x = LIST_WIDTH
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.size_flags_stretch_ratio = 0.62
	side.add_theme_constant_override("separation", UiTokens.SPACE_3)
	search_box = LineEdit.new()
	search_box.placeholder_text = "Search spells, monsters, items, rules…"
	search_box.clear_button_enabled = true
	search_box.custom_minimum_size.y = UiTokens.TARGET_MIN
	search_box.text_changed.connect(func(_t: String) -> void: _debounce.start())
	search_box.text_submitted.connect(func(_t: String) -> void: _open_first())
	side.add_child(search_box)
	var chips := HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	chips.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	var group := ButtonGroup.new()
	for f: Array in TYPE_FILTERS:
		var b := Button.new()
		b.text = String(f[1])
		b.toggle_mode = true
		b.button_group = group
		b.theme_type_variation = &"FlatButton"
		b.custom_minimum_size.y = 34
		b.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		b.add_theme_color_override("font_pressed_color", UiTokens.ACCENT)
		b.add_theme_stylebox_override("pressed", ThemeFactory.box(Color(UiTokens.ACCENT, 0.16), UiTokens.ACCENT, UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 4))
		b.button_pressed = String(f[0]) == "all"
		var id := String(f[0])
		b.pressed.connect(func() -> void: _set_type(id))
		_type_buttons[id] = b
		chips.add_child(b)
	side.add_child(chips)
	var filters := HBoxContainer.new()
	level_pick = OptionButton.new()
	level_pick.add_item("Any level")
	level_pick.add_item("Cantrips")
	for i in range(1, 10):
		level_pick.add_item("%s level" % EntryText.ordinal(i))
	level_pick.item_selected.connect(func(_i: int) -> void: refresh())
	level_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filters.add_child(level_pick)
	cr_pick = OptionButton.new()
	for text: String in ["Any challenge", "CR 0 – 1", "CR 2 – 4", "CR 5 – 10", "CR 11+"]:
		cr_pick.add_item(text)
	cr_pick.item_selected.connect(func(_i: int) -> void: refresh())
	cr_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filters.add_child(cr_pick)
	side.add_child(filters)
	var sunken := PanelContainer.new()
	sunken.theme_type_variation = &"Sunken"
	sunken.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(sunken)
	list_scroll = ScrollContainer.new()
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sunken.add_child(list_scroll)
	list_box = VBoxContainer.new()
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 2)
	list_scroll.add_child(list_box)
	return side


func on_enter() -> void:
	lib = ContentService.library_for(self)
	if params.has("query"):
		search_box.text = String(params["query"])
	if params.has("type"):
		var t := String(params["type"])
		_set_type(t if _type_buttons.has(t) else ("rules" if RULES_TYPES.has(t) else "all"), false)
	refresh()
	if params.has("type") and params.has("id"):
		select(String(params["type"]), String(params["id"]))
	else:
		_open_first()


func on_resume() -> void:
	lib = ContentService.library_for(self)  # a homebrew save may have reloaded it
	refresh()
	if not selected.is_empty():
		select(String(selected["type"]), String(selected["id"]))


func default_focus() -> Control:
	return search_box


func handle_back() -> bool:
	if not search_box.text.is_empty() and search_box.has_focus():
		search_box.text = ""
		refresh()
		return true
	return false


# ------------------------------------------------------------------------------------------------ results

func _set_type(id: String, run: bool = true) -> void:
	current_type = id
	if _type_buttons.has(id):
		_type_buttons[id].button_pressed = true
	level_pick.visible = id == "spell"
	cr_pick.visible = id == "monster"
	if run:
		refresh()


func _filters() -> Dictionary:
	var f := {}
	match current_type:
		"all":
			pass
		"rules":
			f["types"] = RULES_TYPES
		_:
			f["types"] = [current_type]
	if current_type == "spell" and level_pick.selected > 0:
		f["level"] = level_pick.selected - 1
	if current_type == "monster" and cr_pick.selected > 0:
		var ranges := [[0.0, 1.0], [2.0, 4.0], [5.0, 10.0], [11.0, 30.0]]
		var r: Array = ranges[cr_pick.selected - 1]
		f["cr_min"] = r[0]
		f["cr_max"] = r[1]
	return f


## Runs the search again and rebuilds the list.
func refresh() -> void:
	if lib == null:
		return
	var query := search_box.text
	_results = lib.search(query, _filters(), 2000)
	if query.strip_edges().is_empty():
		_results.sort_custom(_by_type_then_name)
	for r: Button in _rows:
		r.queue_free()
	_rows.clear()
	for child: Node in list_box.get_children():
		child.queue_free()
	if _results.is_empty():
		var empty := label("Nothing matches \"%s\". Try fewer words, or another type." % query if not query.strip_edges().is_empty() else "Nothing of this type is loaded.", &"Muted", true)
		list_box.add_child(empty)
	var last_type := ""
	for i in range(mini(_results.size(), MAX_ROWS)):
		var r: Dictionary = _results[i]
		if query.strip_edges().is_empty() and String(r["type"]) != last_type and current_type in ["all", "rules"]:
			last_type = String(r["type"])
			var head := label(String(ContentLibrary.TYPE_PLURALS.get(last_type, last_type)).to_upper(), &"Caption")
			head.add_theme_constant_override("line_spacing", 0)
			list_box.add_child(head)
		var row := _row(r)
		list_box.add_child(row)
		_rows.append(row)
	if _results.size() > MAX_ROWS:
		list_box.add_child(label("…and %d more. Type to narrow the list." % (_results.size() - MAX_ROWS), &"Caption", true))
	count_label.text = "%d %s" % [_results.size(), "entry" if _results.size() == 1 else "entries"]
	_mark_selected()


func _by_type_then_name(a: Dictionary, b: Dictionary) -> bool:
	var order := ["spell", "monster", "item", "class", "subclass", "race", "subrace", "condition", "background", "feat", "skill", "ability", "damage_type", "language"]
	var ta := order.find(String(a["type"]))
	var tb := order.find(String(b["type"]))
	if ta != tb:
		return ta < tb
	if String(a["type"]) == "spell" and int(a["entry"].get("level", 0)) != int(b["entry"].get("level", 0)):
		return int(a["entry"].get("level", 0)) < int(b["entry"].get("level", 0))
	if String(a["type"]) == "monster":
		var ca := ContentChecks.cr_value(String(a["entry"].get("cr", "0")))
		var cb := ContentChecks.cr_value(String(b["entry"].get("cr", "0")))
		if ca != cb:
			return ca < cb
	return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0


func _row(r: Dictionary) -> Button:
	var b := Button.new()
	b.theme_type_variation = &"FlatButton"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_ALL
	b.custom_minimum_size.y = 48
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.add_theme_stylebox_override("pressed", ThemeFactory.box(Color(UiTokens.ACCENT, 0.14), UiTokens.ACCENT, UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 4))
	b.set_meta("type", r["type"])
	b.set_meta("id", r["id"])
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = UiTokens.SPACE_3
	row.offset_right = -UiTokens.SPACE_3
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var title := label(String(r["name"]))
	title.clip_text = true
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(title)
	var sub := label(EntryText.subtitle(String(r["type"]), r["entry"]), &"Caption")
	sub.clip_text = true
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(sub)
	b.add_child(row)
	var t := String(r["type"])
	var id := String(r["id"])
	b.pressed.connect(func() -> void: select(t, id))
	return b


func _open_first() -> void:
	if not _results.is_empty():
		select(String(_results[0]["type"]), String(_results[0]["id"]))
	else:
		entry_card.clear_card("Search for anything in the rules: a spell, a monster, a weapon, a condition.")
		edit_button.disabled = true


## Shows one entry in the card.
func select(type: String, id: String) -> void:
	var e := lib.get_entry(type, id)
	if e.is_empty():
		entry_card.clear_card("That entry isn't loaded any more.")
		edit_button.disabled = true
		return
	selected = {"type": type, "id": id}
	var origin := lib.origin(type, id)
	var pack := lib.pack_info(origin)
	var note := "%s · %s" % [pack.get("name", origin), pack.get("license", "")]
	for o: Dictionary in lib.overrides:
		if String(o["type"]) == type and String(o["id"]) == id:
			note += " · replaces the %s version" % String(lib.pack_info(String(o["replaced"])).get("name", o["replaced"]))
	entry_card.show_entry(type, e, lib, note)
	card_scroll.scroll_vertical = 0
	edit_button.disabled = not ["spell", "monster", "item"].has(type)
	_mark_selected()


func _mark_selected() -> void:
	for b: Button in _rows:
		if is_instance_valid(b):
			b.set_pressed_no_signal(not selected.is_empty() and String(b.get_meta("type")) == String(selected.get("type", "")) and String(b.get_meta("id")) == String(selected.get("id", "")))


func _on_duplicate() -> void:
	if selected.is_empty():
		return
	Bus.go(&"homebrew", {"type": selected["type"], "id": selected["id"]})
