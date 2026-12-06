class_name TurnQueue
extends VBoxContainer
## The DM's side of turn declarations: each player's plan as a card (overview, steps, the turn-budget
## advice), with Approve, Change, Ask to rethink and Decline, and a note the player sees. Approved turns
## move to "Happening now" until the DM marks them done. The spotlight picker says whose turn it is.

var seat: ClientSession
var list: VBoxContainer
var spotlight: OptionButton
var combat: CheckButton
var empty_label: Label


func _init(at: ClientSession) -> void:
	seat = at
	name = "TurnQueue"
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(Screen.label("Declared turns", &"H3"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	row.add_child(Screen.label("Whose turn:", &"Caption"))
	spotlight = OptionButton.new()
	spotlight.name = "Spotlight"
	spotlight.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spotlight.item_selected.connect(func(_i: int) -> void: _send_spotlight())
	row.add_child(spotlight)
	combat = CheckButton.new()
	combat.text = "Combat"
	combat.toggled.connect(func(_on: bool) -> void: _send_spotlight())
	row.add_child(combat)
	add_child(row)
	empty_label = Screen.label("No declarations yet. When a player sends their turn, it appears here for you to approve.", &"Caption", true)
	add_child(empty_label)
	list = VBoxContainer.new()
	list.add_theme_constant_override("separation", UiTokens.SPACE_3)
	add_child(list)
	seat.turns_changed.connect(refresh)
	seat.lobby_changed.connect(func(_v: Dictionary) -> void: _fill_spotlight())
	_fill_spotlight()
	refresh(seat.turns)


func refresh(view: Dictionary) -> void:
	for child in list.get_children():
		child.queue_free()
	var shown := 0
	var decls: Array = view.get("declarations", [])
	for i in range(decls.size() - 1, -1, -1):
		var d := decls[i] as Dictionary
		var s := String(d.get("status", ""))
		if s in ["pending", "approved", "changed"]:
			list.add_child(_card(d))
			shown += 1
	empty_label.visible = shown == 0
	combat.set_pressed_no_signal(bool(view.get("in_combat", false)))
	var spot := String(view.get("spotlight", ""))
	for i in spotlight.item_count:
		if String(spotlight.get_item_metadata(i)) == spot:
			spotlight.select(i)


func _card(d: Dictionary) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Sunken"
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_1)
	panel.add_child(col)
	var id := String(d["id"])
	var status := String(d.get("status", ""))
	var head := "%s%s" % [d.get("name", "?"), "  ·  only you see this" if bool(d.get("private", false)) else ""]
	if status != "pending":
		head += "  ·  happening now"
	col.add_child(Screen.label(head, &"H3"))
	if not String(d.get("intent", "")).is_empty():
		col.add_child(Screen.label(String(d["intent"]), &"Muted", true))
	var steps: Array = d.get("dm_steps", []) if not (d.get("dm_steps", []) as Array).is_empty() else d.get("steps", [])
	for s: Variant in steps:
		var step := s as Dictionary
		col.add_child(Screen.label("•  %s: %s" % [TurnDesk.KIND_NAMES.get(String(step["kind"]), "Other"), step["text"]], &"", true))
	for w: Variant in d.get("warnings", []):
		var l := Screen.label("⚠  " + str(w), &"Caption", true)
		l.add_theme_color_override("font_color", UiTokens.WARNING)
		col.add_child(l)
	var note := LineEdit.new()
	note.placeholder_text = "Note to the player (optional), e.g. \"The guard is out of reach: you can get to the crates\""
	note.max_length = TurnDesk.MAX_TEXT
	col.add_child(note)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	if status == "pending":
		var ok := Screen.button("Approve", &"PrimaryButton", func() -> void: _answer("approve", id, note.text))
		ok.name = "Approve"
		row.add_child(ok)
		row.add_child(Screen.button("Change…", &"", func() -> void: _change(d, note.text)))
		row.add_child(Screen.button("Ask to rethink", &"", func() -> void: _answer("revise", id, note.text)))
		row.add_child(Screen.button("Decline", &"FlatButton", func() -> void: _answer("decline", id, note.text)))
	else:
		var done := Screen.button("Done: it happened", &"", func() -> void: _answer("done", id, ""))
		done.name = "Done"
		row.add_child(done)
	col.add_child(row)
	return panel


func _answer(op: String, id: String, note: String, extra: Dictionary = {}) -> void:
	var args := {"id": id, "note": note}
	args.merge(extra)
	var r := seat.turn_request(op, args)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)


## Edit the player's steps, then approve the DM's version.
func _change(d: Dictionary, note_text: String) -> void:
	var m := Modal.new()
	m.set_title("Change %s's turn" % d.get("name", ""))
	m.set_message("Edit the steps as they'll actually happen. The player sees your version and your note.")
	var box := TextEdit.new()
	box.custom_minimum_size = Vector2(620, 220)
	var lines := PackedStringArray()
	for s: Variant in d.get("steps", []):
		var step := s as Dictionary
		lines.append("%s: %s" % [step["kind"], step["text"]])
	box.text = "\n".join(lines)
	m.body.add_child(Screen.label("One step per line, as kind: text. Kinds: %s." % ", ".join(TurnDesk.KINDS), &"Caption", true))
	m.body.add_child(box)
	var id := String(d["id"])
	var ok := m.add_button("Approve my version", true, &"PrimaryButton", true)
	m.add_button("Cancel", false)
	ok.pressed.connect(func() -> void:
		var steps: Array = []
		for line in box.text.split("\n"):
			var kind := line.get_slice(":", 0).strip_edges().to_lower()
			var text := line.substr(line.find(":") + 1).strip_edges() if line.contains(":") else line.strip_edges()
			steps.append({"kind": kind if TurnDesk.KINDS.has(kind) else "other", "text": text})
		_answer("change", id, note_text, {"steps": steps}))
	m.open()


func _fill_spotlight() -> void:
	var keep := String(spotlight.get_item_metadata(spotlight.selected)) if spotlight.selected >= 0 else ""
	spotlight.clear()
	spotlight.add_item("Anyone (out of combat)")
	spotlight.set_item_metadata(0, "")
	for p: Variant in seat.lobby.get("people", []):
		var who := p as Dictionary
		if String(who.get("role", "")) == "player":
			spotlight.add_item(String(who["name"]))
			spotlight.set_item_metadata(spotlight.item_count - 1, String(who["actor"]))
			if String(who["actor"]) == keep:
				spotlight.select(spotlight.item_count - 1)


func _send_spotlight() -> void:
	var actor := String(spotlight.get_item_metadata(spotlight.selected)) if spotlight.selected >= 0 else ""
	seat.turn_request("spotlight", {"actor": actor, "combat": combat.button_pressed})
