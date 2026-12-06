class_name NpcPanel
extends DmPanel
## The NPC manager (Phase 9.4): find someone fast, see how they sound and what they think of each PC, reveal
## them (or their true name) to the table, and drop them on the map as a token in one click.

var _search: LineEdit
var _list: VBoxContainer
var _detail: VBoxContainer
var _selected := ""
var _new_name: LineEdit


func watches() -> PackedStringArray:
	return PackedStringArray([NpcModule.ROOT, "session/roster"])


func build() -> void:
	var top := DmUi.row()
	add_child(top)
	_search = LineEdit.new()
	_search.placeholder_text = "Find an NPC..."
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String) -> void: _fill_list())
	top.add_child(_search)
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 150
	add_child(split)
	var left := DmUi.column(UiTokens.SPACE_2)
	left.custom_minimum_size.x = 120
	split.add_child(left)
	_list = DmUi.column(UiTokens.SPACE_1)
	left.add_child(DmUi.scroll(_list))
	var add := DmUi.row(4)
	left.add_child(add)
	_new_name = LineEdit.new()
	_new_name.placeholder_text = "New NPC name"
	_new_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new_name.text_submitted.connect(func(_t: String) -> void: _create())
	add.add_child(_new_name)
	add.add_child(DmUi.button("+", _create, &"", "Add this NPC"))
	_detail = DmUi.column(UiTokens.SPACE_2)
	split.add_child(DmUi.scroll(_detail))


func refresh() -> void:
	var all := NpcModule.all(state())
	if not all.has(_selected):
		var ids := all.keys()
		ids.sort()
		_selected = String(ids[0]) if not ids.is_empty() else ""
	_fill_list()
	_fill_detail()


func _fill_list() -> void:
	DmUi.clear(_list)
	var all := NpcModule.all(state())
	var q := _search.text.strip_edges().to_lower()
	var people: Array = all.values()
	people.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return NpcModule.display_name(a).naturalnocasecmp_to(NpcModule.display_name(b)) < 0)
	for n: Variant in people:
		var nd: Dictionary = n
		var hay := ("%s %s %s %s" % [nd.get("true_name", ""), nd.get("known_as", ""), nd.get("role", ""), nd.get("location", "")]).to_lower()
		if not q.is_empty() and not hay.contains(q):
			continue
		var b := DmUi.flat(NpcModule.display_name(nd), _select.bind(String(nd["id"])), String(nd.get("role", "")))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if String(nd["id"]) == _selected:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		if not bool(nd.get("alive", true)):
			b.text += "  †"
		_list.add_child(b)
	if _list.get_child_count() == 0:
		_list.add_child(DmUi.empty("No NPCs match." if not q.is_empty() else "No NPCs yet. Type a name below to add one."))


func _fill_detail() -> void:
	DmUi.clear(_detail)
	if _selected.is_empty():
		_detail.add_child(DmUi.empty("Pick someone on the left, or add a new NPC."))
		return
	var s := state()
	var n := NpcModule.npc(s, _selected)
	var names := DmUi.names(s)
	var head := DmUi.row()
	_detail.add_child(head)
	var title := DmUi.label(NpcModule.display_name(n), &"H3")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(title)
	head.add_child(DmUi.vis_chip(n.get("vis"), names))
	if String(n.get("known_as", "")) != String(n.get("true_name", "")):
		var tn := DmUi.row(6)
		_detail.add_child(tn)
		tn.add_child(DmUi.small("True name: %s" % n.get("true_name", ""), UiTokens.SIZE_SMALL, &"Muted"))
		tn.add_child(DmUi.vis_chip(n.get("name_vis"), names))
	var facts := PackedStringArray()
	for key: String in ["role", "location"]:
		if not String(n.get(key, "")).is_empty():
			facts.append(String(n[key]))
	if not facts.is_empty():
		_detail.add_child(DmUi.label(" · ".join(facts), &"Muted", true))
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 6)
	actions.add_theme_constant_override("v_separation", 6)
	_detail.add_child(actions)
	actions.add_child(DmUi.button("Spawn token", _spawn, &"PrimaryButton", "Put them on the map (hidden until revealed)"))
	actions.add_child(DmUi.audience_menu("Reveal ▾", s, func(v: Dictionary) -> void: request(NpcModule.REVEAL, {"id": _selected, "what": "exists", "to": v}), "Who knows this person exists"))
	if String(n.get("known_as", "")) != String(n.get("true_name", "")):
		actions.add_child(DmUi.audience_menu("True name ▾", s, func(v: Dictionary) -> void: request(NpcModule.REVEAL, {"id": _selected, "what": "name", "to": v}), "Who learns their true name"))
	actions.add_child(DmUi.audience_menu("Attitudes ▾", s, func(v: Dictionary) -> void: request(NpcModule.REVEAL, {"id": _selected, "what": "attitudes", "to": v}), "Who may see how this NPC feels about their own character"))
	if not Vis.is_hidden(n.get("vis")):
		actions.add_child(DmUi.flat("Hide", func() -> void: request(NpcModule.HIDE, {"id": _selected, "what": "exists", "from": Vis.everyone()})))
	_detail.add_child(DmUi.header("Attitude toward each character"))
	var att: Dictionary = n.get("attitudes", {})
	var roster := SessionModule.roster(s)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 4)
	_detail.add_child(grid)
	for pid: String in roster:
		grid.add_child(DmUi.small(String((roster[pid] as Dictionary).get("character", pid)), UiTokens.SIZE_SMALL))
		var ob := OptionButton.new()
		ob.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		for label_text: String in ["Unknown", "Friendly", "Indifferent", "Hostile"]:
			ob.add_item(label_text)
		var current := String(att.get(pid, ""))
		ob.selected = maxi(0, ["", "friendly", "indifferent", "hostile"].find(current))
		ob.item_selected.connect(func(i: int) -> void:
			request(NpcModule.ATTITUDE, {"id": _selected, "character": pid, "attitude": ["", "friendly", "indifferent", "hostile"][i]}))
		grid.add_child(ob)
	if roster.is_empty():
		_detail.add_child(DmUi.small("Characters appear here once the roster is filled in.", UiTokens.SIZE_CAPTION, &"Caption"))
	for pair: Array in [["voice", "Voice & manner"], ["stat_note", "Stat notes"], ["notes", "DM notes"]]:
		var text := String(n.get(pair[0], ""))
		if text.is_empty():
			continue
		_detail.add_child(DmUi.header(String(pair[1])))
		_detail.add_child(DmUi.label(text, &"", true))
	if not String(n.get("stat_block", "")).is_empty():
		_detail.add_child(DmUi.header("Stat block"))
		_detail.add_child(DmUi.small(String(n["stat_block"]), UiTokens.SIZE_SMALL, &"Mono"))


func _select(id: String) -> void:
	_selected = id
	refresh()


func _create() -> void:
	var name_text := _new_name.text.strip_edges()
	if name_text.is_empty():
		_new_name.grab_focus()
		return
	var r := request(NpcModule.CREATE, {"true_name": name_text})
	if r.ok:
		_new_name.text = ""
		_selected = String(((r.value as Array)[0] as GameEvent).payload.get("id", ""))
		refresh()


func _spawn() -> void:
	var n := NpcModule.npc(state(), _selected)
	if n.is_empty():
		return
	if link != null and link.spawn_token.is_valid():
		link.spawn_token.call(NpcModule.token_spec(n))
		DmUi.toast(self, "%s is on the map." % NpcModule.display_name(n), &"success")
	else:
		DmUi.toast(self, "Open the tabletop to place %s as a token." % NpcModule.display_name(n))
