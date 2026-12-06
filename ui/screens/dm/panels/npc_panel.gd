class_name NpcPanel
extends DmPanel
## The NPC manager (Phase 9.4, D2-SYS-34): find someone fast, see how they sound and what they think of each
## PC, edit every field (known as and true name, role, where they are, voice, talking points, DM notes and a
## DM-only secret, stat block), reveal them (or their true name) to the table, and drop them on the active
## map as a hidden token in one click.

const FORM := [["true_name", "True name", false], ["known_as", "Known as (what the table calls them)", false], ["role", "Role", false],
	["location", "Where they are", false], ["faction", "Faction", false], ["voice", "Voice & manner", true],
	["talking_points", "Talking points", true], ["notes", "DM notes", true], ["secret", "Secret (never shown to players)", true],
	["stat_block", "Stat block (compendium id, e.g. veteran)", false], ["stat_note", "Stat notes", true], ["model", "Model (for the token)", false],
	["portrait", "Portrait", false], ["codex", "Codex page id", false]]

var _search: LineEdit
var _list: VBoxContainer
var _detail: VBoxContainer
var _selected := ""
var _new_name: LineEdit
## The open editor and its fields by key (tests fill them and call save_editor()).
var editor: ConfirmationDialog
var editor_fields: Dictionary = {}
var _editing := ""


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
	actions.add_child(DmUi.button("Edit", func() -> void: open_editor(_selected), &"", "Change any of their details"))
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
	for pair: Array in [["voice", "Voice & manner"], ["talking_points", "Talking points"], ["stat_note", "Stat notes"], ["notes", "DM notes"],
			["secret", "Secret (DM only)"]]:
		var text := String(n.get(pair[0], ""))
		if text.is_empty():
			continue
		_detail.add_child(DmUi.header(String(pair[1])))
		var body := DmUi.label(text, &"", true)
		if pair[0] == "secret":
			body.add_theme_color_override("font_color", UiTokens.WARNING)
		_detail.add_child(body)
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
	spawn(_selected)


## Puts the NPC on the map: through the tabletop's own spawner when it gave one, else as a hidden token in the
## middle of the map the DM is showing (drag it into place on the board).
func spawn(id: String) -> Result:
	var n := NpcModule.npc(state(), id)
	if n.is_empty():
		return Result.fail(&"not_found", "That NPC doesn't exist any more.")
	if link != null and link.spawn_token.is_valid():
		link.spawn_token.call(NpcModule.token_spec(n))
		DmUi.toast(self, "%s is on the map." % NpcModule.display_name(n), &"success")
		return Result.success()
	var s := state()
	var map_id := TableData.map_for(s, "dm")
	var m := TableData.map_of(s, map_id)
	if m.is_empty():
		var none := Result.fail(&"no_map", "Show a map on the table first, then spawn %s." % NpcModule.display_name(n))
		DmUi.toast(self, none.message)
		return none
	var tok := {"name": NpcModule.display_name(n), "hidden": true, "size": "medium",
		"at": [floori(float(m.get("cols", 10)) / 2.0) + 0.5, floori(float(m.get("rows", 10)) / 2.0) + 0.5]}
	if not String(n.get("model", "")).is_empty():
		tok["model"] = String(n["model"])
	var r := request(TokenModule.CREATE, {"map": map_id, "token": tok})
	if r.ok:
		DmUi.toast(self, "%s is on the map, hidden: drag them into place and reveal them on the board." % NpcModule.display_name(n), &"success")
	return r


# ------------------------------------------------------------------------------------------------ editor

## Opens the editor for an NPC (every field in FORM).
func open_editor(id: String) -> void:
	var n := NpcModule.npc(state(), id)
	if n.is_empty():
		return
	_editing = id
	if editor != null:
		editor.queue_free()
	editor = ConfirmationDialog.new()
	editor.title = "Edit %s" % NpcModule.display_name(n)
	editor.ok_button_text = "Save"
	editor.dialog_hide_on_ok = false
	var box := DmUi.column(UiTokens.SPACE_2)
	editor_fields = {}
	for f: Array in FORM:
		var key: String = f[0]
		box.add_child(DmUi.small(String(f[1]), UiTokens.SIZE_CAPTION, &"Caption"))
		if bool(f[2]):
			var t := TextEdit.new()
			t.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
			t.custom_minimum_size = Vector2(520, 70 if key != "notes" else 120)
			t.text = String(n.get(key, ""))
			box.add_child(t)
			editor_fields[key] = t
		else:
			var l := LineEdit.new()
			l.text = String(n.get(key, ""))
			l.custom_minimum_size.x = 520
			box.add_child(l)
			editor_fields[key] = l
	var alive := CheckBox.new()
	alive.text = "Alive"
	alive.button_pressed = bool(n.get("alive", true))
	box.add_child(alive)
	editor_fields["alive"] = alive
	var sc := DmUi.scroll(box)
	sc.custom_minimum_size = Vector2(560, 520)
	editor.add_child(sc)
	editor.get_ok_button().pressed.connect(func() -> void: save_editor())
	editor.canceled.connect(func() -> void:
		editor.queue_free()
		editor = null)
	add_child(editor)
	if is_inside_tree():
		editor.popup_centered()


## Saves the editor's fields (only what changed). Closes it when the table took it.
func save_editor() -> Result:
	if editor == null:
		return Result.fail(&"no_editor", "Open the editor first.")
	var payload := {"id": _editing}
	for key: String in editor_fields:
		var c: Variant = editor_fields[key]
		if c is LineEdit:
			payload[key] = (c as LineEdit).text
		elif c is TextEdit:
			payload[key] = (c as TextEdit).text
		elif c is CheckBox:
			payload[key] = (c as CheckBox).button_pressed
	var r := request(NpcModule.EDIT, payload)
	if not r.ok and r.code == &"no_change":
		r = Result.success([])
	if r.ok:
		editor.queue_free()
		editor = null
		mark_dirty()
	return r
