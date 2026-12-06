class_name QuestsPanel
extends DmPanel
## Quests and objectives (Phase 9.6): shared, personal or secret; tick objectives off, hide a twist until
## it's found, complete or fail a quest. Every change is undoable.

const SCOPE_COLORS := {"shared": UiTokens.SUCCESS, "personal": UiTokens.INFO, "secret": UiTokens.TEXT_FAINT}

var _list: VBoxContainer
var _new_title: LineEdit
var _new_scope: OptionButton
var _show_done: CheckButton


func watches() -> PackedStringArray:
	return PackedStringArray([QuestModule.ROOT, "session/roster"])


func build() -> void:
	var top := DmUi.row(6)
	add_child(top)
	_new_title = LineEdit.new()
	_new_title.placeholder_text = "New quest title"
	_new_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new_title.text_submitted.connect(func(_t: String) -> void: _create())
	top.add_child(_new_title)
	_new_scope = OptionButton.new()
	_new_scope.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	for sc: String in ["Shared", "Secret"]:
		_new_scope.add_item(sc)
	top.add_child(_new_scope)
	top.add_child(DmUi.button("+ Add", _create))
	_show_done = CheckButton.new()
	_show_done.text = "Show finished quests"
	_show_done.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	_show_done.toggled.connect(func(_on: bool) -> void: refresh())
	add_child(_show_done)
	_list = DmUi.column(UiTokens.SPACE_2)
	add_child(DmUi.scroll(_list))


func refresh() -> void:
	DmUi.clear(_list)
	var s := state()
	var names := DmUi.names(s)
	var quests := QuestModule.sorted(QuestModule.all(s))
	var shown := 0
	for q: Variant in quests:
		var qd: Dictionary = q
		var status := String(qd.get("status", "active"))
		if status != "active" and not _show_done.button_pressed:
			continue
		shown += 1
		_list.add_child(_quest(qd, names))
	if shown == 0:
		_list.add_child(DmUi.empty("No open quests. Add one above: shared quests show in every player's journal; secret ones stay with you."))


func _quest(q: Dictionary, names: Dictionary) -> Control:
	var id := String(q["id"])
	var box := DmUi.item_box()
	var c := DmUi.column(4)
	box.add_child(c)
	var head := DmUi.row(6)
	c.add_child(head)
	var t := DmUi.label(String(q.get("title", "")), &"")
	t.add_theme_font_override("font", UiTokens.heading_font())
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(t)
	var scope := String(q.get("scope", "shared"))
	var scope_text := scope.capitalize()
	if scope == "personal":
		scope_text = "For " + ", ".join(PackedStringArray((q.get("owners", []) as Array).map(func(o: Variant) -> String: return String(names.get(o, o)))))
	head.add_child(DmUi.chip(scope_text, SCOPE_COLORS.get(scope, UiTokens.TEXT_MUTED)))
	var status := String(q.get("status", "active"))
	if status != "active":
		head.add_child(DmUi.chip(status.capitalize(), UiTokens.SUCCESS if status == "done" else UiTokens.DANGER))
	if not String(q.get("summary", "")).is_empty():
		c.add_child(DmUi.label(String(q["summary"]), &"Muted", true))
	for o: Variant in q.get("objectives", []):
		var od: Dictionary = o
		var r := DmUi.row(4)
		c.add_child(r)
		var cb := CheckBox.new()
		cb.text = String(od.get("text", ""))
		cb.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
		cb.button_pressed = String(od.get("state", "open")) == "done"
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var oid := String(od.get("id", ""))
		cb.toggled.connect(func(on: bool) -> void: request(QuestModule.SET_OBJECTIVE, {"id": id, "objective": oid, "state": "done" if on else "open"}))
		if String(od.get("state", "")) == "failed":
			cb.add_theme_color_override("font_color", UiTokens.DANGER)
		r.add_child(cb)
		var hidden := bool(od.get("hidden", false))
		var eye := DmUi.flat("Hidden" if hidden else "Shown", func() -> void: request(QuestModule.SET_OBJECTIVE, {"id": id, "objective": oid, "hidden": not hidden}),
			"Players can't see this objective yet. Click to reveal it." if hidden else "Players can see this. Click to hide it.")
		eye.add_theme_color_override("font_color", UiTokens.TEXT_FAINT if hidden else UiTokens.SUCCESS)
		r.add_child(eye)
	var add := DmUi.row(4)
	c.add_child(add)
	var obj := LineEdit.new()
	obj.placeholder_text = "Add an objective"
	obj.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	obj.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	obj.text_submitted.connect(func(text: String) -> void:
		if not text.strip_edges().is_empty():
			request(QuestModule.ADD_OBJECTIVE, {"id": id, "text": text}))
	add.add_child(obj)
	if status == "active":
		add.add_child(DmUi.flat("Complete", func() -> void: request(QuestModule.SET_STATUS, {"id": id, "status": "done"})))
		add.add_child(DmUi.flat("Fail", func() -> void: request(QuestModule.SET_STATUS, {"id": id, "status": "failed"})))
	else:
		add.add_child(DmUi.flat("Reopen", func() -> void: request(QuestModule.SET_STATUS, {"id": id, "status": "active"})))
	var foot := PackedStringArray()
	if not String(q.get("rewards", "")).is_empty():
		foot.append("Reward: " + String(q["rewards"]))
	if int(q.get("xp", 0)) > 0:
		foot.append("%d XP" % int(q["xp"]))
	if not foot.is_empty():
		c.add_child(DmUi.small(" · ".join(foot), UiTokens.SIZE_CAPTION, &"Caption"))
	return box


func _create() -> void:
	var t := _new_title.text.strip_edges()
	if t.is_empty():
		_new_title.grab_focus()
		return
	if request(QuestModule.CREATE, {"title": t, "scope": "shared" if _new_scope.selected == 0 else "secret"}).ok:
		_new_title.text = ""
