class_name PropPalette
extends VBoxContainer
## The DM's prop palette for the scene builder: search, a category filter (dungeon, tavern, town, forest,
## cave, ruins, camp, magical, furniture, containers, lights) and the matching props. Picking one puts it
## in hand (TableController.pick_prop) for clicking onto the board; "Hand" goes back to picking and moving
## props already placed. The selected prop's turn, size and blocking can be edited here too.
## Self-contained like the toolbar: it sizes to its parent and talks to the table through `attach(view)`.

var view: TableView
var search: LineEdit
var category: OptionButton
var list: ItemList
var hand: Button
var detail: VBoxContainer
var _ids: Array[String] = []


func _init() -> void:
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	custom_minimum_size = Vector2(260, 0)
	add_child(Screen.label("Props", &"H3"))
	search = LineEdit.new()
	search.placeholder_text = "Search props (barrel, tree, altar…)"
	search.clear_button_enabled = true
	search.tooltip_text = "Type part of a prop's name to filter the list."
	search.text_changed.connect(func(_t: String) -> void: refresh())
	add_child(search)
	category = OptionButton.new()
	category.tooltip_text = "Show only one kind of prop."
	category.add_item("All categories")
	category.set_item_metadata(0, "")
	for c: Variant in PropBuilder.categories():
		if c is Dictionary:
			category.add_item(String((c as Dictionary).get("label", "")))
			category.set_item_metadata(category.item_count - 1, String((c as Dictionary).get("id", "")))
	category.item_selected.connect(func(_i: int) -> void: refresh())
	add_child(category)
	list = ItemList.new()
	list.tooltip_text = "Pick a prop, then click the map to place it. Pick Hand below to stop placing."
	list.custom_minimum_size = Vector2(0, 300)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.item_selected.connect(_on_pick)
	add_child(list)
	hand = Button.new()
	hand.text = "✋ Hand: select and move props"
	hand.theme_type_variation = &"FlatButton"
	hand.tooltip_text = "Stop placing: click a prop on the map to select it, drag to move it."
	hand.pressed.connect(func() -> void:
		list.deselect_all()
		if view != null:
			view.controller.pick_prop(""))
	add_child(hand)
	detail = VBoxContainer.new()
	add_child(detail)
	refresh()


func attach(v: TableView) -> void:
	view = v
	view.controller.prop_selected.connect(_on_prop_selected)


func detach() -> void:
	if view != null and is_instance_valid(view) and view.controller.prop_selected.is_connected(_on_prop_selected):
		view.controller.prop_selected.disconnect(_on_prop_selected)
	view = null


func _exit_tree() -> void:
	detach()


func refresh() -> void:
	list.clear()
	var cat := String(category.get_item_metadata(category.selected)) if category.selected >= 0 else ""
	_ids = PropBuilder.search(search.text, cat)
	for id in _ids:
		var d := PropBuilder.def(id)
		var tags := ""
		if bool(d.get("blocks_sight", false)):
			tags = "  ▮"
		elif bool(d.get("blocks_move", false)):
			tags = "  ▯"
		if d.get("light") is Dictionary:
			tags += "  ☀"
		list.add_item(String(d.get("label", id)) + tags)
		list.set_item_tooltip(list.item_count - 1, "%s · %s%s" % [String(d.get("category", "")).capitalize(),
			"blocks sight and movement" if bool(d.get("blocks_sight", false)) else ("blocks movement" if bool(d.get("blocks_move", false)) else "can be walked through"),
			" · gives light" if d.get("light") is Dictionary else ""])


func _on_pick(i: int) -> void:
	if view != null and i >= 0 and i < _ids.size():
		view.controller.pick_prop(_ids[i])


## The selected prop's settings: turn, size, and whether it blocks movement or sight.
func _on_prop_selected(id: String) -> void:
	for c in detail.get_children():
		c.queue_free()
	if id.is_empty() or view == null:
		return
	var rec := TableData.item(view.map(), PropModule.COLL, id)
	if rec.is_empty():
		return
	detail.add_child(Screen.label(String(rec.get("label", rec.get("def", ""))), &"H3"))
	var turn := SpinBox.new()
	turn.min_value = 0
	turn.max_value = 345
	turn.step = 15
	turn.suffix = "°"
	turn.tooltip_text = "Turn the prop, 15 degrees a step."
	turn.value = float(rec.get("rot", 0.0))
	turn.value_changed.connect(func(v: float) -> void: _patch(id, {"rot": v}))
	detail.add_child(_row("Turn", turn))
	var size := SpinBox.new()
	size.min_value = 0.25
	size.max_value = 4.0
	size.step = 0.25
	size.tooltip_text = "How big the prop is (1 = normal)."
	size.value = float(rec.get("scale", 1.0))
	size.value_changed.connect(func(v: float) -> void: _patch(id, {"scale": v}))
	detail.add_child(_row("Size", size))
	var move := CheckBox.new()
	move.text = "Blocks movement"
	move.tooltip_text = "Tokens can't walk through this prop."
	move.button_pressed = bool(rec.get("blocks_move", false))
	move.toggled.connect(func(on: bool) -> void: _patch(id, {"blocks_move": on}))
	detail.add_child(move)
	var sight := CheckBox.new()
	sight.text = "Blocks sight"
	sight.tooltip_text = "Heroes can't see past this prop."
	sight.button_pressed = bool(rec.get("blocks_sight", false))
	sight.toggled.connect(func(on: bool) -> void: _patch(id, {"blocks_sight": on}))
	detail.add_child(sight)
	var row := HBoxContainer.new()
	row.add_child(Screen.button("Copy", &"FlatButton", func() -> void:
		var copy := TableData.item(view.map(), PropModule.COLL, id).duplicate(true)
		copy.erase("id")
		copy["x"] = float(copy.get("x", 0.0)) + 1.0
		view.request(PropModule.CREATE, {"map": view.map_id, "prop": copy})))
	row.add_child(Screen.button("Remove", &"DangerButton", func() -> void:
		view.request(PropModule.DELETE, {"map": view.map_id, "id": id})
		view.controller.select_prop("")))
	(row.get_child(0) as Control).tooltip_text = "Make a copy of this prop one square to the right."
	(row.get_child(1) as Control).tooltip_text = "Delete this prop from the map (Undo brings it back)."
	detail.add_child(row)
	if view.state().has(InteriorModule.ROOT) and view.link != null and view.link.is_dm:
		_add_handling(id, rec)


## The DM's weight for this prop (what heroes need to lift it; "fixed" = bolted down) and "Fling…" to
## throw it at a spot (PropHandling.WEIGH / FLING).
func _add_handling(id: String, rec: Dictionary) -> void:
	var w := PropHandling.weight_of(view.state(), view.map_id, rec)
	var lb := SpinBox.new()
	lb.min_value = 0.0
	lb.max_value = 100000.0
	lb.step = 1.0
	lb.suffix = "lb"
	lb.tooltip_text = "How heavy it is: heroes need enough strength to lift or push it."
	lb.value = float(w.get("lb", 0.0))
	lb.value_changed.connect(func(v: float) -> void:
		view.request(PropHandling.WEIGH, {"map": view.map_id, "prop": id, "lb": v}))
	detail.add_child(_row("Weight", lb))
	var fixed := CheckBox.new()
	fixed.text = "Fixed in place"
	fixed.tooltip_text = "Bolted down: nobody can lift or push it."
	fixed.button_pressed = bool(w.get("fixed", false))
	fixed.toggled.connect(func(on: bool) -> void:
		view.request(PropHandling.WEIGH, {"map": view.map_id, "prop": id, "fixed": on}))
	detail.add_child(fixed)
	detail.add_child(Screen.button("Fling…", &"FlatButton", func() -> void:
		view.controller.ask_point("Click where it lands", func(cell: Vector2) -> void:
			view.request(PropHandling.FLING, {"map": view.map_id, "prop": id, "to": [cell.x, cell.y]}))))


func _patch(id: String, patch: Dictionary) -> void:
	view.request(PropModule.UPDATE, {"map": view.map_id, "id": id, "patch": patch})


static func _row(text: String, c: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(70, 0)
	row.add_child(l)
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(c)
	return row
