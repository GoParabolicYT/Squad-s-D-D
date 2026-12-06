class_name CharactersScreen
extends Screen
## Route "characters": every character this seat can see, with their vital numbers live.
## - The DM sees the whole party (HP, AC, conditions, who plays them, what waits for approval) and opens any
##   sheet in DM mode, where every field is editable.
## - A player sees their own characters and the unclaimed starters ("Play this character").
## - Away from a table it's this PC's own characters (kept in user://characters/).
## The party's starters (content/characters/party/) can be added from here, a new one built, or a Lantern
## character file imported.

var link: SheetLink
var _list: VBoxContainer


func on_enter() -> void:
	link = params.get("link") as SheetLink if params.get("link") is SheetLink else HeroLinks.current()
	var title := "The party" if link.is_dm() and Store.is_open() else "Characters"
	var column := layout_with_bar(title)
	bar_row.add_child(Screen.button("Import", &"FlatButton", _import))
	bar_row.add_child(Screen.button("New character", &"PrimaryButton", func() -> void: Bus.go(&"builder", {"link": link})))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	scroll.add_child(margin)
	_list = SheetKit.vbox(UiTokens.SPACE_3)
	margin.add_child(_list)
	link.changed.connect(_on_changed)
	_fill()


func on_resume() -> void:
	_fill()


func on_exit() -> void:
	if link.changed.is_connected(_on_changed):
		link.changed.disconnect(_on_changed)


func _on_changed(path: String) -> void:
	if path.begins_with("heroes"):
		_fill.call_deferred()


func _fill() -> void:
	if _list == null:
		return
	for c in _list.get_children():
		c.queue_free()
	var all := CharacterModule.characters(link.state())
	var mine: Array[Dictionary] = []
	var others: Array[Dictionary] = []
	for r: Dictionary in all:
		var owner := String(CharacterData.read(r, "meta/owner", ""))
		if link.is_dm() or owner == link.actor:
			mine.append(r)
		elif owner.is_empty():
			others.append(r)
	var head := SheetKit.section("Every character at the table" if link.is_dm() and Store.is_open() else "Your characters",
		"%d" % mine.size())
	_list.add_child(SheetKit.card_of(head))
	if mine.is_empty():
		head.add_child(SheetKit.label("No characters yet. Build a new one, or start from one of the party's starters below.", &"Muted", true))
	for r: Dictionary in mine:
		head.add_child(_row(r))
	if not others.is_empty():
		var free := SheetKit.section("Free to play", "claim one to make it yours")
		for r: Dictionary in others:
			free.add_child(_row(r))
		_list.add_child(SheetKit.card_of(free))
	var st := SheetKit.section("The party's starter characters", "only what's known is filled in")
	for s: Dictionary in CharacterIO.starters():
		var row := SheetKit.hbox(UiTokens.SPACE_3)
		var loaded := CharacterIO.load_starter(String(s["id"]))
		var preview: Dictionary = loaded.value if loaded.ok else {}
		row.add_child(SheetKit.monogram(String(s["name"]), 40))
		var info := SheetKit.vbox(0)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_child(SheetKit.label(String(s["name"])))
		info.add_child(SheetKit.label(CharacterIO.summary_line(preview) + "  ·  to fill in: %d" % CharacterData.todo(CharacterData.normalize(preview)).size(), &"Caption"))
		row.add_child(info)
		var sid := String(s["id"])
		row.add_child(SheetKit.button("Add to the table" if link.is_dm() and Store.is_open() else "Use this starter", func() -> void: _add_starter(sid)))
		st.add_child(row)
	_list.add_child(SheetKit.card_of(st))


func _row(r: Dictionary) -> Control:
	var id := String(r["id"])
	var d := RulesAdapter.derive(r["sheet"])
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", ThemeFactory.box(UiTokens.SURFACE_SUNKEN, UiTokens.BORDER, UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_2))
	var row := SheetKit.hbox(UiTokens.SPACE_3)
	panel.add_child(row)
	row.add_child(SheetKit.portrait(r, 48))
	var info := SheetKit.vbox(0)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := SheetKit.hbox()
	top.add_child(SheetKit.label(CharacterOps.name_of(r), &"H3"))
	var status := String(CharacterData.read(r, "meta/status", "draft"))
	if status != "approved":
		top.add_child(SheetKit.chip(CharacterData.status_label(status), UiTokens.INFO))
	var todo := CharacterData.todo(r)
	if not todo.is_empty():
		top.add_child(SheetKit.chip("%d to fill in" % todo.size(), UiTokens.GOLD))
	var pilot := link.pilot_of(r)
	if pilot == "dm":
		top.add_child(SheetKit.chip("Piloted by the DM", UiTokens.ACCENT, "Their player is away: the DM plays this hero until they're back."))
	elif not pilot.is_empty():
		top.add_child(SheetKit.chip("Stand-in: %s" % pilot, UiTokens.PLAYER))
	var pending: Array = CharacterData.read(r, "meta/pending", [])
	if not pending.is_empty():
		top.add_child(SheetKit.chip("%d waiting for you" % pending.size() if link.is_dm() else "%d waiting for the DM" % pending.size(), UiTokens.WARNING))
	info.add_child(top)
	var owner := String(CharacterData.read(r, "meta/owner", ""))
	info.add_child(SheetKit.label(CharacterIO.summary_line(r) + (("  ·  played by %s" % owner) if link.is_dm() and not owner.is_empty() else ""), &"Caption"))
	var conds := SheetKit.hbox(UiTokens.SPACE_1)
	for cv: Variant in CharacterData.read(r, "sheet/conditions", []):
		conds.add_child(SheetKit.chip(String((cv as Dictionary).get("id", "")).capitalize(), UiTokens.WARNING))
	info.add_child(conds)
	row.add_child(info)
	var mx := CharacterOps.hp_max(d)
	var cur := CharacterOps.hp_current(r, d)
	var hp := SheetKit.vbox(2)
	hp.custom_minimum_size.x = 150
	hp.add_child(SheetKit.label("HP %d / %d%s" % [cur, mx, (" +%d" % CharacterOps.hp_temp(r)) if CharacterOps.hp_temp(r) > 0 else ""]))
	hp.add_child(SheetKit.bar(float(cur) / maxf(1, mx), SheetKit.hp_color(cur, mx), 8))
	row.add_child(hp)
	var ac := SheetKit.vbox(0)
	ac.add_child(SheetKit.caption("AC"))
	var acl := SheetKit.label(str(SheetKit.breakdown_of(d.get("ac")).total()), &"H3")
	acl.tooltip_text = SheetKit.breakdown_of(d.get("ac")).explain()
	acl.mouse_filter = Control.MOUSE_FILTER_STOP
	ac.add_child(acl)
	row.add_child(ac)
	if link.is_dm() and status == "pending":
		row.add_child(SheetKit.button("Approve", func() -> void: link.send(CharacterModule.REVIEW, {"id": id, "approve": true})))
	if not link.is_dm() and owner.is_empty() and Store.is_open():
		row.add_child(SheetKit.button("Play this character", func() -> void: link.send(CharacterModule.CLAIM, {"id": id}), &"PrimaryButton"))
	row.add_child(SheetKit.button("Open sheet", func() -> void: Bus.go(&"sheet", {"id": id, "link": link}), &"PrimaryButton" if owner == link.actor or link.is_dm() else &""))
	return panel


func _add_starter(starter_id: String) -> void:
	var r := CharacterIO.load_starter(starter_id)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		return
	var id := Ids.make("chr_")
	var payload := {"record": r.value, "new_id": id, "source": "starter:%s" % starter_id}
	if link.is_dm() and Store.is_open():
		payload["owner"] = ""
	elif link.is_dm():
		payload["owner"] = link.actor
	if link.send(CharacterModule.CREATE, payload).ok:
		Bus.go(&"sheet", {"id": id, "link": link})


func _import() -> void:
	var m := Modal.new()
	m.set_title("Import a character")
	m.set_message("Paste the contents of a Lantern character file (.lantern.json), or a character sheet in Lantern's JSON.")
	var te := TextEdit.new()
	te.custom_minimum_size = Vector2(440, 200)
	te.placeholder_text = "{\"kind\": \"lantern.character.export\", ...}"
	m.body.add_child(te)
	m.add_button("Cancel", false)
	m.add_button("Import", true, &"PrimaryButton")
	m.closed.connect(func(ok: bool) -> void:
		if ok:
			var id := Ids.make("chr_")
			if link.send(CharacterModule.IMPORT, {"data": te.text, "new_id": id}).ok:
				Bus.toast("Imported %s." % CharacterOps.name_of(link.record(id)), Bus.SUCCESS))
	m.open()
