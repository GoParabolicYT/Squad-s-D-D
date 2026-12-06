class_name PowersPalette
extends VBoxContainer
## The DM's world powers at the live table: unleash spells, blasts and world events where you click, change
## the weather and the light, lay lingering zones, and bring enemies in (the story's own encounters with the
## right creatures and counts, or any compendium monster) or take them away. Everything goes out as commands
## (core/powers, TokenModule), so every player sees it at once and the DM can undo what can be undone.
##
##   var p := PowersPalette.new(); p.setup(table_view, func(t, payload): return Store.request(t, payload)); add_child(p)
## `ask_saves` (optional) sends a roll call to the heroes caught in an area:
##   func(actors: Array, label: String, dc: int) -> Result (NetService wires it to the turn desk).

const ABILITY := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}

var view: Node3D = null      # TableView
var send: Callable = Callable()
var ask_saves: Callable = Callable()

var tabs: TabContainer
var group_row: HFlowContainer
var power_grid: HFlowContainer
var power_info: Label
var size_slider: HSlider
var size_label: Label
var quiet_check: CheckBox
var saves_check: CheckBox
var aftermath_check: CheckBox
var weather_pick: OptionButton
var intensity: HSlider
var wind: HSlider
var lightning_check: CheckBox
var light_pick: OptionButton
var tint_pick: OptionButton
var dark_slider: HSlider
var sky_now: Label
var hour_slider: HSlider
var hour_label: Label
var flow_pick: OptionButton
var pattern_pick: OptionButton
var pattern_len: HSlider
var story_button: Button
var zone_pick: OptionButton
var zone_size: HSlider
var zone_hidden: CheckBox
var zone_list: VBoxContainer
var preset_list: VBoxContainer
var spawn_hidden: OptionButton
var monster_search: LineEdit
var monster_list: ItemList
var monster_count: SpinBox
var enemy_list: VBoxContainer
var status: Label

var _group := ""
var _power := ""
var _dirty := true
var _link: TableLink = null
var _monster_ids: Array[String] = []


func _init() -> void:
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func setup(table_view: Node3D, sender: Callable) -> void:
	view = table_view
	send = sender
	if tabs == null:
		_build()


func _ready() -> void:
	if tabs == null:
		_build()


func _process(_delta: float) -> void:
	var l: Variant = view.get("link") if view != null and is_instance_valid(view) else null
	var link: TableLink = l if l is TableLink else null
	if link != _link:
		if _link != null and _link.changed.is_connected(_on_changed):
			_link.changed.disconnect(_on_changed)
		_link = link
		if _link != null:
			_link.changed.connect(_on_changed)
		_dirty = true
	if _dirty and is_visible_in_tree():
		_dirty = false
		_refresh_lists()


func _on_changed(path: String) -> void:
	if path.begins_with("table") or path.begins_with("powers") or path.is_empty():
		_dirty = true


# ------------------------------------------------------------------------------------------------ build

func _build() -> void:
	var title := Screen.label("World powers", &"Ornate")
	title.tooltip_text = "Everything here happens in front of the players, live on every screen."
	title.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(title)
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(tabs)
	tabs.add_child(_build_unleash())
	tabs.add_child(_build_weather())
	tabs.add_child(_build_zones())
	tabs.add_child(_build_enemies())
	for i in tabs.get_tab_count():
		tabs.set_tab_tooltip(i, ["Spells, blasts and world events where you click.", "Weather, time of day, tint and darkness for this map.",
			"Lingering areas: wildfire, darkness, fog, ice, briars...", "Bring enemies in, reveal them, take them away."][i])
	status = Screen.label("", &"Caption", true)
	add_child(status)


func _scroll(name_text: String) -> Array:
	var sc := ScrollContainer.new()
	sc.name = name_text
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	sc.add_child(box)
	return [sc, box]


func _slider(min_v: float, max_v: float, step: float, value: float, tip: String) -> HSlider:
	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.tooltip_text = tip
	return s


func _check(text: String, tip: String, on: bool = false) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.tooltip_text = tip
	c.button_pressed = on
	return c


func _row(children: Array) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", UiTokens.SPACE_2)
	for c: Variant in children:
		r.add_child(c as Control)
	return r


func _build_unleash() -> Control:
	var made := _scroll("Powers")
	var box: VBoxContainer = made[1]
	group_row = HFlowContainer.new()
	box.add_child(group_row)
	for g: Variant in PowerCatalog.groups():
		var gid := String((g as Array)[0])
		var b := Screen.button(String((g as Array)[1]), &"Chip", _pick_group.bind(gid))
		b.toggle_mode = true
		b.name = "group_" + gid
		b.tooltip_text = "Show the %s powers." % String((g as Array)[1]).to_lower()
		group_row.add_child(b)
	power_grid = HFlowContainer.new()
	box.add_child(power_grid)
	power_info = Screen.label("Pick a power, then click on the map where it happens.", &"Caption", true)
	box.add_child(power_info)
	size_label = Screen.label("Size: 20 ft", &"Caption")
	size_slider = _slider(5, 120, 5, 20, "How big it is: the radius, or the length of a cone or line, in feet.")
	size_slider.value_changed.connect(func(v: float) -> void: size_label.text = "Size: %d ft" % int(v))
	box.add_child(_row([size_label, size_slider]))
	quiet_check = _check("Only I see it (try it out)", "Plays on your screen only, so you can see how it looks before the players do.")
	saves_check = _check("Ask the heroes caught in it for a save", "Sends a roll call (the power's suggested save and DC) to every hero whose token stands inside the area.", true)
	aftermath_check = _check("Leave the aftermath", "Some powers leave something behind (burning ground, ice, fog, rubble): place it as a zone too.", true)
	box.add_child(quiet_check)
	box.add_child(saves_check)
	box.add_child(aftermath_check)
	var groups := PowerCatalog.groups()
	if not groups.is_empty():
		_pick_group(String((groups[0] as Array)[0]))
	return made[0]


func _pick_group(gid: String) -> void:
	_group = gid
	for b in group_row.get_children():
		(b as Button).set_pressed_no_signal(String(b.name) == "group_" + gid)
	for c in power_grid.get_children():
		c.queue_free()
	for p in PowerCatalog.powers_in(gid):
		var b := Screen.button(String(p["label"]), &"", _pick_power.bind(String(p["id"])))
		var tip := String(p.get("tip", ""))
		var st := PowerCatalog.save_text(p.get("save", {}))
		if not st.is_empty():
			tip += "\nSuggested: " + st
		var shape := String(p.get("shape", "point"))
		tip += "\n" + {"point": "Click where it happens.", "from_to": "Select the caster's token first (or click two points): from there toward where you click.",
			"everywhere": "Happens over the whole map at once."}.get(shape, "")
		b.tooltip_text = tip
		power_grid.add_child(b)


func _pick_power(pid: String) -> void:
	_power = pid
	var p := PowerCatalog.power(pid)
	size_slider.value = float(p.get("radius_ft", 20))
	var st := PowerCatalog.save_text(p.get("save", {}))
	power_info.text = "%s: %s%s" % [String(p.get("label", pid)), String(p.get("tip", "")), ("\nSuggested: " + st) if not st.is_empty() else ""]
	saves_check.disabled = st.is_empty() or not String((p.get("save", {}) as Dictionary).get("ability", "")) in ABILITY
	aftermath_check.disabled = String(p.get("leaves", "")).is_empty()
	_unleash(pid)


func _build_weather() -> Control:
	var made := _scroll("Sky")
	var box: VBoxContainer = made[1]
	sky_now = Screen.label("", &"Caption", true)
	sky_now.tooltip_text = "What everyone sees on this map right now, and where it came from (the story, or you)."
	box.add_child(sky_now)
	box.add_child(Screen.label("Time of day", &"Caption"))
	var phases := HBoxContainer.new()
	phases.add_theme_constant_override("separation", UiTokens.SPACE_1)
	for ph: String in SkyMath.PHASES:
		var b := Screen.button(ph.capitalize(), &"Chip", _set_phase.bind(ph))
		b.tooltip_text = "Make it %s here now (%s). Everyone sees it." % [ph, SkyMath.hour_text(SkyMath.hour_of(ph))]
		phases.add_child(b)
	box.add_child(phases)
	hour_label = Screen.label("12:00", &"Caption")
	hour_slider = _slider(0.0, 23.75, 0.25, 12.0, "The exact hour. Set it with the button below.")
	hour_slider.value_changed.connect(func(v: float) -> void: hour_label.text = "%s (%s)" % [SkyMath.hour_text(v), SkyMath.phase_of(v)])
	var set_hour := Screen.button("Set", &"FlatButton", func() -> void: _send_sky({"hour": hour_slider.value}))
	set_hour.tooltip_text = "Make it this hour here now."
	box.add_child(_row([hour_label, hour_slider, set_hour]))
	flow_pick = OptionButton.new()
	flow_pick.tooltip_text = "Let time pass by itself while you play (on every map with a sky). Moving the calendar on moves the sky too."
	for f: Array in [[0.0, "Time stands still (until the story or you move it)"], [1.0, "Slowly: 1 minute a minute"], [5.0, "5 minutes a minute"],
			[15.0, "15 minutes a minute"], [60.0, "An hour a minute"]]:
		flow_pick.add_item(String(f[1]))
		flow_pick.set_item_metadata(flow_pick.item_count - 1, float(f[0]))
	flow_pick.item_selected.connect(func(i: int) -> void: _send(PowersModule.TIME_FLOW, {"rate": float(flow_pick.get_item_metadata(i))}))
	box.add_child(_row([Screen.label("Time passes", &"Caption"), flow_pick]))
	box.add_child(HSeparator.new())
	box.add_child(Screen.label("Weather", &"Caption"))
	weather_pick = OptionButton.new()
	weather_pick.tooltip_text = "What falls from the sky (or drifts in the air) over this map."
	for w: Variant in PowerCatalog.weather_kinds():
		weather_pick.add_item(String((w as Array)[1]))
		weather_pick.set_item_metadata(weather_pick.item_count - 1, String((w as Array)[0]))
	box.add_child(weather_pick)
	intensity = _slider(0.1, 1.0, 0.05, 0.6, "How heavy it is.")
	wind = _slider(0.0, 1.0, 0.05, 0.3, "How hard the wind blows it sideways.")
	box.add_child(_row([Screen.label("Strength", &"Caption"), intensity]))
	box.add_child(_row([Screen.label("Wind", &"Caption"), wind]))
	lightning_check = _check("Lightning now and then", "A distant strike, a flash and thunder every few seconds.")
	box.add_child(lightning_check)
	pattern_pick = OptionButton.new()
	pattern_pick.tooltip_text = "Let the weather change by itself while you play, starting from the weather above."
	for k in SkyMath.PATTERNS:
		pattern_pick.add_item(String(SkyMath.PATTERN_LABELS[k]))
		pattern_pick.set_item_metadata(pattern_pick.item_count - 1, k)
	pattern_len = _slider(2.0, 60.0, 1.0, 10.0, "How many real minutes one cycle takes (a shower passing, a storm building).")
	box.add_child(_row([Screen.label("Pattern", &"Caption"), pattern_pick]))
	box.add_child(_row([Screen.label("Over (min)", &"Caption"), pattern_len]))
	var apply_w := Screen.button("Change the weather", &"PrimaryButton", _apply_weather)
	apply_w.tooltip_text = "Everyone sees the new weather at once (undo puts it back)."
	var preview := Screen.button("Preview on my screen", &"FlatButton", _preview_sky)
	preview.tooltip_text = "Shows the hour and weather above on your screen only, for 8 seconds."
	box.add_child(_row([apply_w, preview]))
	story_button = Screen.button("Back to the story", &"FlatButton", _back_to_story)
	story_button.tooltip_text = "The time and weather the story gives this place."
	box.add_child(story_button)
	box.add_child(HSeparator.new())
	box.add_child(Screen.label("Look", &"Caption"))
	light_pick = OptionButton.new()
	light_pick.tooltip_text = "The map's own lighting (indoors: torches, hearths, forge glow). Outdoors the sky above decides it."
	for l: Variant in PowerCatalog.light_presets():
		light_pick.add_item(String((l as Array)[1]))
		light_pick.set_item_metadata(light_pick.item_count - 1, String((l as Array)[0]))
	box.add_child(light_pick)
	tint_pick = OptionButton.new()
	tint_pick.tooltip_text = "Colour the whole scene: a blood moon, an eerie glow, a burning sky."
	for t: Variant in PowerCatalog.tints():
		tint_pick.add_item(String((t as Array)[1]))
		tint_pick.set_item_metadata(tint_pick.item_count - 1, String((t as Array)[0]))
	box.add_child(_row([Screen.label("Tint", &"Caption"), tint_pick]))
	dark_slider = _slider(0.0, 1.0, 0.05, 0.0, "Darken the scene: an unnatural darkness, a moonless night.")
	box.add_child(_row([Screen.label("Darkness", &"Caption"), dark_slider]))
	var apply_l := Screen.button("Change the look", &"PrimaryButton", _apply_light)
	apply_l.tooltip_text = "Everyone's view changes at once (undo puts it back)."
	box.add_child(apply_l)
	var reset := Screen.button("Clear tint and darkness", &"FlatButton", _reset_world)
	reset.tooltip_text = "Takes away your tint and darkness."
	box.add_child(reset)
	return made[0]


func _build_zones() -> Control:
	var made := _scroll("Zones")
	var box: VBoxContainer = made[1]
	zone_pick = OptionButton.new()
	zone_pick.tooltip_text = "What kind of area to lay on the ground."
	for id in PowerCatalog.zone_ids():
		var z := PowerCatalog.zone(id)
		zone_pick.add_item(String(z.get("label", id)))
		zone_pick.set_item_metadata(zone_pick.item_count - 1, id)
		zone_pick.set_item_tooltip(zone_pick.item_count - 1, String(z.get("tip", "")))
	zone_pick.item_selected.connect(func(i: int) -> void: zone_size.value = float(PowerCatalog.zone(String(zone_pick.get_item_metadata(i))).get("radius_ft", 15)))
	box.add_child(zone_pick)
	zone_size = _slider(5, 60, 5, 15, "The zone's radius in feet.")
	box.add_child(_row([Screen.label("Radius", &"Caption"), zone_size]))
	zone_hidden = _check("Hidden (a trap only you see)", "Players don't see it until you reveal it.")
	box.add_child(zone_hidden)
	var place := Screen.button("Place a zone…", &"PrimaryButton", _place_zone)
	place.tooltip_text = "Then click its centre on the map."
	box.add_child(place)
	box.add_child(HSeparator.new())
	box.add_child(Screen.label("On this map", &"Caption"))
	zone_list = VBoxContainer.new()
	box.add_child(zone_list)
	var clear := Screen.button("Clear every zone here", &"FlatButton", func() -> void: _send(PowersModule.ZONE_CLEAR, {"map": _map()}))
	clear.tooltip_text = "Removes all zones from this map (undo brings them back)."
	box.add_child(clear)
	return made[0]


func _build_enemies() -> Control:
	var made := _scroll("Enemies")
	var box: VBoxContainer = made[1]
	spawn_hidden = OptionButton.new()
	spawn_hidden.tooltip_text = "Whether new enemies arrive hidden (only you see them until you reveal them)."
	for t: String in ["As the encounter says", "All hidden", "All visible"]:
		spawn_hidden.add_item(t)
	box.add_child(_row([Screen.label("Arrive", &"Caption"), spawn_hidden]))
	box.add_child(Screen.label("The story's encounters", &"Caption"))
	preset_list = VBoxContainer.new()
	box.add_child(preset_list)
	_fill_presets()
	box.add_child(HSeparator.new())
	box.add_child(Screen.label("Any monster", &"Caption"))
	monster_search = LineEdit.new()
	monster_search.placeholder_text = "Search the compendium: ghoul, wolf, bandit…"
	monster_search.tooltip_text = "Type part of a name."
	monster_search.text_changed.connect(func(_t: String) -> void: _fill_monsters())
	box.add_child(monster_search)
	monster_list = ItemList.new()
	monster_list.custom_minimum_size.y = 140
	monster_list.tooltip_text = "Pick one, set how many, then Place."
	box.add_child(monster_list)
	monster_count = SpinBox.new()
	monster_count.min_value = 1
	monster_count.max_value = 20
	monster_count.value = 1
	monster_count.tooltip_text = "How many to bring in."
	var place := Screen.button("Place…", &"PrimaryButton", _place_monster)
	place.tooltip_text = "Then click where they appear on the map."
	box.add_child(_row([Screen.label("How many", &"Caption"), monster_count, place]))
	_fill_monsters()
	box.add_child(HSeparator.new())
	box.add_child(Screen.label("Enemies on this map", &"Caption"))
	enemy_list = VBoxContainer.new()
	box.add_child(enemy_list)
	return made[0]


func _fill_presets() -> void:
	for c in preset_list.get_children():
		c.queue_free()
	var presets := EncounterPresets.presets()
	if presets.is_empty():
		preset_list.add_child(Screen.label("No story encounters on this PC (campaign/encounters/). Every compendium monster is still below.", &"Caption", true))
		return
	var last_day := -1
	for p in presets:
		var day := int(p.get("day", 0))
		if day != last_day:
			last_day = day
			preset_list.add_child(Screen.label("Day %d" % day, &"Muted"))
		var t := EncounterPresets.tally(p.get("groups", []))
		var b := Screen.button("%s  (%d)" % [String(p.get("label", p["id"])), int(t["count"])], &"", _place_preset.bind(String(p["id"]), -1))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.tooltip_text = "%s\n\nTactics: %s\nDifficulty: %s\n\n%s\nClick, then click where they appear." % [String(p.get("summary", "")), String(p.get("tactics", "")),
			String(p.get("difficulty", "")), _groups_text(p.get("groups", []))]
		preset_list.add_child(b)
		var extras: Array = p.get("extras", [])
		if not extras.is_empty():
			var row := HFlowContainer.new()
			for i in extras.size():
				var x: Dictionary = extras[i]
				var xb := Screen.button("+ " + String(x.get("label", "More")), &"Chip", _place_preset.bind(String(p["id"]), i))
				xb.tooltip_text = "%s\n%s" % [String(x.get("tip", "")), _groups_text(x.get("groups", []))]
				row.add_child(xb)
			preset_list.add_child(row)


func _groups_text(groups: Array) -> String:
	var lines: PackedStringArray = []
	for g: Variant in groups:
		var gd: Dictionary = g
		var line := "%d × %s" % [int(gd.get("count", 1)), String(gd.get("name", gd.get("monster", "?")))]
		if bool(gd.get("hidden", false)):
			line += " (hidden)"
		if not String(gd.get("notes", "")).is_empty():
			line += "\n    " + String(gd["notes"])
		lines.append(line)
	return "\n".join(lines)


func _fill_monsters() -> void:
	monster_list.clear()
	_monster_ids.clear()
	var q := monster_search.text.strip_edges().to_lower()
	for m in MonsterStats.catalog():
		if not q.is_empty() and not String(m["name"]).to_lower().contains(q):
			continue
		monster_list.add_item("%s  (CR %s)" % [String(m["name"]), String(m["cr"])])
		_monster_ids.append(String(m["id"]))
		if _monster_ids.size() >= 60:
			break


# ------------------------------------------------------------------------------------------------ acting

func _map() -> String:
	return String(view.call("shown_map")) if view != null and view.has_method("shown_map") else ""


func _state() -> Dictionary:
	return _link.state() if _link != null else {}


func _send(type: StringName, payload: Dictionary) -> Result:
	if not send.is_valid():
		return Result.fail(&"no_table", "Open a table first.")
	var r: Result = send.call(type, payload)
	if r != null and not r.ok and r.code != &"no_change":
		_say(r.message)
	return r if r != null else Result.fail(&"no_table", "Open a table first.")


func _say(text: String) -> void:
	if status != null:
		status.text = text


func _ask(prompt: String, then: Callable) -> void:
	var c: Variant = view.get("controller") if view != null else null
	if c is Object and (c as Object).has_method("ask_point"):
		(c as Object).call("ask_point", prompt, then)
	else:
		_say("Open the table to pick a place.")


func _token_cell(id: String) -> Variant:
	var t: Variant = StateStore.read(_state(), "table/maps/%s/tokens/%s" % [_map(), id], {})
	if t is Dictionary and not (t as Dictionary).is_empty():
		return [float((t as Dictionary).get("x", 0.0)), float((t as Dictionary).get("y", 0.0))]
	return null


func _map_centre() -> Array:
	var m: Variant = StateStore.read(_state(), "table/maps/" + _map(), {})
	if m is Dictionary and not (m as Dictionary).is_empty():
		var b := TableGrid.bounds(m as Dictionary)
		return [b.get_center().x, b.get_center().y]
	return [10.0, 10.0]


## Unleash a power: ask where (and from where), then cast.
func _unleash(pid: String) -> void:
	var p := PowerCatalog.power(pid)
	if _map().is_empty():
		_say("Open a map first.")
		return
	var label := String(p.get("label", pid))
	match String(p.get("shape", "point")):
		"everywhere":
			_cast(pid, _map_centre(), null)
		"from_to":
			var sel: Variant = view.get("selected") if view != null else []
			var origin: Variant = _token_cell(String((sel as Array)[0])) if sel is Array and (sel as Array).size() == 1 else null
			if origin != null:
				_ask("Click where the %s goes" % label, func(cell: Vector2) -> void: _cast(pid, [cell.x, cell.y], origin))
			else:
				_ask("Click where the %s comes from" % label, func(from_cell: Vector2) -> void:
					_ask("Now click where it goes", func(cell: Vector2) -> void: _cast(pid, [cell.x, cell.y], [from_cell.x, from_cell.y])))
		_:
			_ask("Click where the %s happens" % label, func(cell: Vector2) -> void: _cast(pid, [cell.x, cell.y], null))


func _cast(pid: String, at: Array, from: Variant) -> void:
	var p := PowerCatalog.power(pid)
	var payload := {"map": _map(), "power": pid, "at": at, "radius_ft": size_slider.value, "quiet": quiet_check.button_pressed,
		"seed": randi() & 0x7fffffff}
	if from != null:
		payload["from"] = from
	var r := _send(PowersModule.CAST, payload)
	if not r.ok:
		return
	_say("%s!" % String(p.get("label", pid)))
	if quiet_check.button_pressed:
		return
	var leaves := String(p.get("leaves", ""))
	if not leaves.is_empty() and aftermath_check.button_pressed:
		_lay(leaves, at, minf(size_slider.value, 60.0), false)
	var save: Dictionary = p.get("save", {})
	if saves_check.button_pressed and not save.is_empty() and ask_saves.is_valid() and String(p.get("shape", "point")) != "from_to":
		var radius := size_slider.value
		var heroes := _heroes_in(Vector2(float(at[0]), float(at[1])), radius, String(p.get("shape", "point")) == "everywhere")
		if heroes.is_empty():
			return
		var ability := String(ABILITY.get(String(save.get("ability", "dex")), "Dexterity"))
		var asked: Variant = ask_saves.call(heroes, "%s save" % ability, int(save.get("dc", 10)))
		if asked is Result and (asked as Result).ok:
			_say("%s! %d hero(es) roll a %s save." % [String(p.get("label", pid)), heroes.size(), ability])


## The hero ids (lobby seats) whose tokens stand in the area (or on the whole map).
func _heroes_in(at: Vector2, radius_ft: float, everywhere: bool) -> Array:
	var out: Array = []
	var s := _state()
	var ids: Array[String] = PowerCatalog.tokens_in(s, _map(), at, 100000.0 if everywhere else radius_ft, false)
	for id in ids:
		var t: Variant = StateStore.read(s, "table/maps/%s/tokens/%s" % [_map(), id], {})
		if t is Dictionary:
			var hero := TokenModule.hero_of(t as Dictionary)
			if not hero.is_empty() and not out.has(hero):
				out.append(hero)
	return out


func _apply_weather() -> void:
	var kind := String(weather_pick.get_item_metadata(maxi(weather_pick.selected, 0)))
	var w := {} if kind.is_empty() else {"kind": kind, "intensity": intensity.value, "wind": wind.value, "lightning": lightning_check.button_pressed or kind == "storm"}
	var pk := String(pattern_pick.get_item_metadata(maxi(pattern_pick.selected, 0)))
	if _send(PowersModule.SKY_SET, {"map": _map(), "weather": w, "sky": {"pattern": {"kind": pk, "period_s": pattern_len.value * 60.0}}}).ok:
		_say("The weather turns.")


func _send_sky(sky: Dictionary) -> void:
	if _send(PowersModule.SKY_SET, {"map": _map(), "sky": sky}).ok:
		_say("It's %s here now." % SkyMath.hour_text(float(sky.get("hour", SkyMath.hour_of(String(sky.get("phase", "day")))))))


func _set_phase(phase: String) -> void:
	hour_slider.value = SkyMath.hour_of(phase)
	_send_sky({"phase": phase})


func _preview_sky() -> void:
	var fx: Variant = view.get_node_or_null(WorldFxView.NODE_NAME) if view != null else null
	if not fx is WorldFxView:
		_say("Open the table to preview.")
		return
	var kind := String(weather_pick.get_item_metadata(maxi(weather_pick.selected, 0)))
	var w := {} if kind.is_empty() else {"kind": kind, "intensity": intensity.value, "wind": wind.value, "lightning": lightning_check.button_pressed}
	var now := PowersModule.sky(_state(), _map())
	(fx as WorldFxView).preview_sky({"hour": hour_slider.value, "weather": w, "region": now.get("region", ""), "indoors": now.get("indoors", false)})
	_say("Previewing on your screen only…")


## The story's own time and weather for this place (SkyStory, the DM's campaign data).
func _back_to_story() -> void:
	var m: Variant = StateStore.read(_state(), "table/maps/" + _map(), {})
	var d := SkyStory.default_for(_map(), String((m as Dictionary).get("name", "")) if m is Dictionary else "")
	if d.is_empty():
		_say("The story doesn't say what the sky is like here: set it as you like.")
		return
	var sky := {"hour": float(d.get("hour", 12.0)), "region": String(d.get("region", "")), "label": String(d.get("label", "")), "note": String(d.get("note", "")),
		"pattern": d.get("pattern", {"kind": "steady"}), "source": "story"}
	var r := _send(PowersModule.SKY_SET, {"map": _map(), "sky": sky, "weather": d.get("weather", {})})
	if r.ok or r.code == &"no_change":
		_say("Back to the story: %s." % String(d.get("label", "this place")))
	if flow_pick.selected > 0:
		flow_pick.select(0)
		_send(PowersModule.TIME_FLOW, {"rate": 0.0})



func _apply_light() -> void:
	var preset := String(light_pick.get_item_metadata(maxi(light_pick.selected, 0)))
	var tint := String(tint_pick.get_item_metadata(maxi(tint_pick.selected, 0)))
	if not preset.is_empty():
		# The time of day is the map's own setting (the table's live lighting, D2-SYS-22).
		_send(TableModule.MAP_UPDATE, {"map": _map(), "patch": {"environment": preset}})
	var l := {}
	if not tint.is_empty() or dark_slider.value > 0.0:
		l = {"dark": dark_slider.value}
		if not tint.is_empty():
			l["tint"] = tint
	_send(PowersModule.LIGHT_SET, {"map": _map(), "light": l})
	_say("The light changes.")


func _reset_world() -> void:
	_send(PowersModule.LIGHT_SET, {"map": _map(), "light": {}})
	_say("The tint and darkness lift.")


func _place_zone() -> void:
	var kind := String(zone_pick.get_item_metadata(maxi(zone_pick.selected, 0)))
	var z := PowerCatalog.zone(kind)
	_ask("Click the centre of the %s" % String(z.get("label", kind)).to_lower(), func(cell: Vector2) -> void:
		_lay(kind, [cell.x, cell.y], zone_size.value, zone_hidden.button_pressed))


## Lays a zone. Fire is the table's own (FireModule: it lights, spreads when you say, and can be put out);
## everything else is a powers zone.
func _lay(kind: String, at: Array, radius_ft: float, hidden: bool) -> void:
	if bool(PowerCatalog.zone(kind).get("fire", false)) and not hidden:
		if _send(FireModule.IGNITE, {"map": _map(), "at": at, "size_ft": clampf(radius_ft, 5.0, 30.0)}).ok:
			return
	_send(PowersModule.ZONE_CREATE, {"map": _map(), "zone": {"kind": kind, "at": at, "radius_ft": radius_ft, "hidden": hidden}})


func _hidden_override() -> Variant:
	match spawn_hidden.selected:
		1:
			return true
		2:
			return false
	return null


func _place_preset(pid: String, extra: int) -> void:
	var p := EncounterPresets.find(pid)
	if p.is_empty():
		return
	var groups: Array = p.get("groups", []) if extra < 0 else ((p.get("extras", []) as Array)[extra] as Dictionary).get("groups", [])
	var what := String(p.get("label", pid)) if extra < 0 else String(((p.get("extras", []) as Array)[extra] as Dictionary).get("label", "them"))
	_ask("Click where %s appear" % what, func(cell: Vector2) -> void: _spawn(groups, cell, what))


func _place_monster() -> void:
	var sel := monster_list.get_selected_items()
	if sel.is_empty():
		_say("Pick a monster from the list first.")
		return
	var mid := _monster_ids[sel[0]]
	var stat := MonsterStats.entry(mid)
	var group := {"monster": mid, "name": String(stat.get("name", mid)), "count": int(monster_count.value)}
	_ask("Click where the %s appear" % String(group["name"]).to_lower(), func(cell: Vector2) -> void: _spawn([group], cell, String(group["name"])))


func _spawn(groups: Array, cell: Vector2, what: String) -> void:
	var cmds := EnemySpawner.spawn_commands(_state(), _map(), groups, cell, _hidden_override())
	var made := 0
	for c in cmds:
		if _send(c.type, c.payload).ok:
			made += 1
	_say("%s: %d placed." % [what, made] if made > 0 else "There was no room there.")


func _refresh_sky() -> void:
	if sky_now == null:
		return
	var sky := PowersModule.sky(_state(), _map())
	var w: Dictionary = sky.get("weather", {})
	var wtext := "clear" if w.is_empty() else "%s (%d%%)" % [String(w.get("kind", "")).replace("_", " "), int(float(w.get("intensity", 0.0)) * 100.0)]
	var src := String(sky.get("source", ""))
	var from := "the map's own look"
	if src == "story":
		from = "the story" + ((": " + String(sky["label"])) if not String(sky.get("label", "")).is_empty() else "")
	elif src == "dm":
		from = "you"
	var pat: Dictionary = sky.get("pattern", {})
	sky_now.text = "Now: %s, %s, %s%s. Set by %s.%s" % [SkyMath.hour_text(float(sky["hour"])), String(sky["phase"]), wtext,
		("" if pat.is_empty() else " (" + String(SkyMath.PATTERN_LABELS.get(String(pat.get("kind", "")), "")).to_lower() + ")"),
		from, "  Indoors: the map's own light." if bool(sky.get("indoors", false)) else ""]
	var m: Variant = StateStore.read(_state(), "table/maps/" + _map(), {})
	story_button.disabled = SkyStory.default_for(_map(), String((m as Dictionary).get("name", "")) if m is Dictionary else "").is_empty()
	if not hour_slider.has_focus():
		hour_slider.set_value_no_signal(float(sky["hour"]))
		hour_label.text = "%s (%s)" % [SkyMath.hour_text(float(sky["hour"])), String(sky["phase"])]


func _refresh_lists() -> void:
	_refresh_sky()
	if zone_list != null:
		for c in zone_list.get_children():
			c.queue_free()
		for z in PowersModule.zones(_state(), _map()):
			var id := String(z["id"])
			var hidden := bool(z.get("hidden", false))
			var name_l := Screen.label("%s  %d ft%s" % [String(z.get("label", "")), int(z.get("radius_ft", 0)), "  (hidden)" if hidden else ""], &"")
			name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var vis := Screen.button("Reveal" if hidden else "Hide", &"FlatButton", func() -> void: _send(PowersModule.ZONE_UPDATE, {"id": id, "patch": {"hidden": not hidden}}))
			vis.tooltip_text = "Show it to the players." if hidden else "Hide it from the players."
			var rm := Screen.button("Remove", &"FlatButton", func() -> void: _send(PowersModule.ZONE_DELETE, {"id": id}))
			rm.tooltip_text = "Take it away (undo brings it back)."
			zone_list.add_child(_row([name_l, vis, rm]))
		if zone_list.get_child_count() == 0:
			zone_list.add_child(Screen.label("No zones on this map.", &"Caption"))
	if enemy_list != null:
		for c in enemy_list.get_children():
			c.queue_free()
		var map_id := _map()
		for e in EnemySpawner.enemies_on(_state(), map_id):
			var ids: Array = e["ids"]
			var text := "%s × %d" % [String(e["name"]), ids.size()]
			if int(e["hidden"]) > 0:
				text += "  (%d hidden)" % int(e["hidden"])
			if int(e["down"]) > 0:
				text += "  (%d down)" % int(e["down"])
			var name_l := Screen.label(text, &"")
			name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var row := _row([name_l])
			if int(e["hidden"]) > 0:
				var rv := Screen.button("Reveal", &"FlatButton", func() -> void: _run(EnemySpawner.reveal_commands(map_id, ids, false)))
				rv.tooltip_text = "They break cover: every player sees them now."
				row.add_child(rv)
			else:
				var hd := Screen.button("Hide", &"FlatButton", func() -> void: _run(EnemySpawner.reveal_commands(map_id, ids, true)))
				hd.tooltip_text = "Hide them from the players again."
				row.add_child(hd)
			if int(e["down"]) > 0:
				var rf := Screen.button("Clear fallen", &"FlatButton", func() -> void: _run(EnemySpawner.remove_commands(map_id, EnemySpawner.fallen(_state(), map_id, ids))))
				rf.tooltip_text = "Take away the ones at 0 HP."
				row.add_child(rf)
			var rm := Screen.button("Remove", &"FlatButton", func() -> void: _run(EnemySpawner.remove_commands(map_id, ids)))
			rm.tooltip_text = "Take them all off the map (undo brings them back)."
			row.add_child(rm)
			enemy_list.add_child(row)
		if enemy_list.get_child_count() == 0:
			enemy_list.add_child(Screen.label("No enemies on this map.", &"Caption"))


func _run(cmds: Array[Command]) -> void:
	for c in cmds:
		_send(c.type, c.payload)
