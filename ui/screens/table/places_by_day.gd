extends Modal
## "Places by day…": the DM picks a story day on the left, sees that day's places on the right (each with
## what happens there, from the pack's days.json) and loads just that day, the ticked places, or everything.
## "Go there" on a place loads it if needed and makes its first map the table's map.
##
## setup() takes callables so the table screen passes its own and the tests pass a store:
##   load_ids(ids: Array) -> Result   ([] = the whole pack)
##   go(map_id: String) -> Result     (activate a map)
##   has_map(map_id: String) -> bool  (already on the table?)

const Places := preload("res://game/table/table_places.gd")

var days: Array = []
var day_list: ItemList
var area_box: VBoxContainer
var checks := {}  # interior id -> CheckBox (the shown day's)
var status: Label
var _load_ids: Callable
var _go: Callable
var _has_map: Callable


func setup(p_days: Array, load_ids: Callable, go: Callable, has_map: Callable) -> void:
	days = p_days
	_load_ids = load_ids
	_go = go
	_has_map = has_map
	name = "PlacesByDay"
	set_title("Places by day")
	set_message("Pick a day, then load its places. Loading never touches maps already on the table.")
	_card.custom_minimum_size.x = 880
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", UiTokens.SPACE_3)
	body.add_child(split)
	day_list = ItemList.new()
	day_list.name = "DayList"
	day_list.custom_minimum_size = Vector2(260, 380)
	day_list.focus_mode = Control.FOCUS_ALL
	day_list.tooltip_text = "The story's days. Pick one to see its places."
	for d: Dictionary in days:
		var title := String(d["title"])
		var text := Places.day_name(int(d["day"])) + ("" if title.is_empty() or int(d["day"]) <= 0 else ": " + title)
		var i := day_list.add_item("%s (%d)" % [text, (d["areas"] as Array).size()])
		day_list.set_item_tooltip(i, text)
	day_list.item_selected.connect(show_day)
	split.add_child(day_list)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(560, 380)
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(scroll)
	area_box = VBoxContainer.new()
	area_box.name = "Areas"
	area_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	area_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	scroll.add_child(area_box)
	status = Label.new()
	status.theme_type_variation = &"Caption"
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(status)
	var day_b := _action("Load this day", &"PrimaryButton", "Builds every place of the day you picked: each floor a map, with its doors and stairs.", load_day)
	day_b.name = "LoadDay"
	_action("Load selected", &"FlatButton", "Builds only the places you ticked.", load_selected).name = "LoadSelected"
	_action("Load all", &"FlatButton", "Builds every place in the pack, all days.", load_all).name = "LoadAll"
	add_button("Close", false).tooltip_text = "Close this list. Loaded maps stay on the table."
	_focus_first = day_list
	if not days.is_empty():
		day_list.select(0)
		show_day(0)


func _action(text: String, variation: StringName, tip: String, fn: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = variation
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_ALL
	b.custom_minimum_size = Vector2(110, UiTokens.TARGET_MIN)
	b.pressed.connect(func() -> void: fn.call())
	buttons.add_child(b)
	return b


func selected_day() -> int:
	var sel := day_list.get_selected_items()
	return sel[0] if not sel.is_empty() else -1


func show_day(i: int) -> void:
	for c in area_box.get_children():
		c.queue_free()
	checks.clear()
	if i < 0 or i >= days.size():
		return
	var areas: Array = days[i]["areas"]
	if areas.is_empty():
		var none := Label.new()
		none.text = "No places for this day in the pack."
		none.theme_type_variation = &"Muted"
		area_box.add_child(none)
	for a: Dictionary in areas:
		var row := VBoxContainer.new()
		var top := HBoxContainer.new()
		var cb := CheckBox.new()
		cb.text = String(a["name"])
		cb.focus_mode = Control.FOCUS_ALL
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.tooltip_text = "Tick to include it in \"Load selected\"."
		checks[String(a["interior"])] = cb
		top.add_child(cb)
		var maps: Array = a["maps"]
		var go := Button.new()
		go.text = "Go there"
		go.theme_type_variation = &"FlatButton"
		go.focus_mode = Control.FOCUS_ALL
		go.disabled = maps.is_empty()
		go.tooltip_text = "Loads this place if it isn't on the table yet and makes its first map everyone's map."
		go.pressed.connect(go_there.bind(a))
		top.add_child(go)
		row.add_child(top)
		var desc := Label.new()
		desc.text = String(a["description"])
		desc.visible = not desc.text.is_empty()
		desc.theme_type_variation = &"Caption"
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.custom_minimum_size.x = 480
		row.add_child(desc)
		area_box.add_child(row)


func load_day() -> Result:
	var i := selected_day()
	if i < 0:
		return _report(Result.fail(&"no_day", "Pick a day first."))
	var ids := Places.interiors_of(days[i])
	if ids.is_empty():
		return _report(Result.fail(&"nothing_picked", "This day has no places to load."))
	return _report(_load_ids.call(ids))


func load_selected() -> Result:
	var ids: Array = []
	for iid: String in checks:
		if (checks[iid] as CheckBox).button_pressed:
			ids.append(iid)
	if ids.is_empty():
		return _report(Result.fail(&"nothing_picked", "Tick at least one place first."))
	return _report(_load_ids.call(ids))


func load_all() -> Result:
	return _report(_load_ids.call([]))


func go_there(area: Dictionary) -> Result:
	var maps: Array = area["maps"]
	if maps.is_empty():
		return _report(Result.fail(&"no_map", "This place has no map."))
	var first := String(maps[0])
	if not bool(_has_map.call(first)):
		var r: Result = _load_ids.call([String(area["interior"])])
		if not r.ok:
			return _report(r)
	var done: Result = _go.call(first)
	if done.ok:
		close(true)
	return _report(done)


func _report(r: Result) -> Result:
	if status != null:
		if r.ok and r.value is Dictionary and (r.value as Dictionary).has("maps"):
			status.text = "Loaded: %d maps." % ((r.value as Dictionary)["maps"] as Array).size()
		else:
			status.text = "" if r.ok else r.message
	return r
