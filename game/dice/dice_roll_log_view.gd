class_name DiceRollLogView
extends VBoxContainer
## The roll log on screen (D2-SYS-32): a filter by player, then one card per roll, newest at the top: who and
## what, the total, the breakdown, and a "Receipt" button that checks the roll's fairness receipt right there.
## Shows a DiceRollLog; bind_net() feeds it from the live table (the DM's command center panel does this).
##
##   var view := DiceRollLogView.new()
##   parent.add_child(view)
##   view.bind_net(get_node("/root/Net"))     # or: view.roll_log.add(entry) by hand

const MAX_CARDS := 120

var roll_log := DiceRollLog.new()
var feed := DiceTableFeed.new()
var filter: OptionButton
var list: VBoxContainer
var empty_label: Label

var _actor := ""          # "" = everyone
var _poll := 0.0
var _dirty := true


func _init() -> void:
	name = "DiceRollLogView"
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	feed.publish_history = true
	feed.rolled.connect(roll_log.add)
	roll_log.changed.connect(func() -> void: _dirty = true)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(top)
	var label := Label.new()
	label.text = "Show"
	label.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
	top.add_child(label)
	filter = OptionButton.new()
	filter.name = "Filter"
	filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filter.tooltip_text = "Everyone's rolls, or one person's"
	filter.item_selected.connect(_on_filter)
	top.add_child(filter)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	list = VBoxContainer.new()
	list.name = "List"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", UiTokens.SPACE_1)
	scroll.add_child(list)
	empty_label = Label.new()
	empty_label.text = "No rolls yet. Every roll at the table shows up here, with its receipt."
	empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	empty_label.add_theme_color_override("font_color", UiTokens.TEXT_FAINT)
	list.add_child(empty_label)
	_fill_filter()


## Follows the live table (the Net autoload).
func bind_net(net: Node) -> void:
	feed.bind_net(net)


func _exit_tree() -> void:
	feed.unbind(true)


func _process(delta: float) -> void:
	_poll -= delta
	if _poll <= 0.0:
		_poll = 0.5
		feed.poll()
	if _dirty:
		_dirty = false
		refresh()


## Rebuilds the filter and the cards (at most once a frame; call it yourself in tests).
func refresh() -> void:
	_fill_filter()
	for c: Node in list.get_children():
		if c != empty_label:
			list.remove_child(c)
			c.queue_free()
	var rows := roll_log.filtered(_actor)
	empty_label.visible = rows.is_empty()
	for i in range(mini(rows.size(), MAX_CARDS)):
		list.add_child(_card(rows[i]))


## The headline of every card shown, top first (tests).
func card_texts() -> PackedStringArray:
	var out := PackedStringArray()
	for c: Node in list.get_children():
		if c != empty_label and c.has_meta(&"headline"):
			out.append(String(c.get_meta(&"headline")))
	return out


func select_person(actor: String) -> void:
	_actor = actor
	_dirty = true
	refresh()


func _fill_filter() -> void:
	var people := roll_log.people()
	var want := ["Everyone"]
	for p: Dictionary in people:
		want.append(str(p["name"]))
	var same := filter.item_count == want.size()
	for i in range(mini(filter.item_count, want.size())):
		same = same and filter.get_item_text(i) == want[i]
	if not same:
		filter.clear()
		filter.add_item("Everyone")
		filter.set_item_metadata(0, "")
		for i in range(people.size()):
			filter.add_item(str(people[i]["name"]))
			filter.set_item_metadata(i + 1, str(people[i]["id"]))
	var selected := 0
	for i in range(people.size()):
		if str(people[i]["id"]) == _actor:
			selected = i + 1
	if filter.selected != selected:
		filter.select(selected)


func _on_filter(index: int) -> void:
	_actor = str(filter.get_item_metadata(index))
	refresh()


func _card(e: Dictionary) -> Control:
	var card := PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = UiTokens.SURFACE_RAISED if bool(e.get("visible", false)) else UiTokens.SURFACE_SUNKEN
	box.border_color = UiTokens.ACCENT if bool(e.get("crit", false)) else (UiTokens.DANGER if bool(e.get("fumble", false)) else UiTokens.BORDER)
	box.set_border_width_all(1)
	box.set_corner_radius_all(UiTokens.RADIUS_M)
	box.content_margin_left = UiTokens.SPACE_3
	box.content_margin_right = UiTokens.SPACE_3
	box.content_margin_top = UiTokens.SPACE_2
	box.content_margin_bottom = UiTokens.SPACE_2
	card.add_theme_stylebox_override("panel", box)
	var head := DiceRollLog.headline(e)
	card.set_meta(&"headline", head)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	card.add_child(col)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	col.add_child(row)
	var time := Label.new()
	time.text = DiceRollLog.clock_text(e)
	time.add_theme_color_override("font_color", UiTokens.TEXT_FAINT)
	time.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
	row.add_child(time)
	var title := Label.new()
	title.text = head
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_color_override("font_color", UiTokens.TEXT if bool(e.get("visible", false)) else UiTokens.TEXT_MUTED)
	row.add_child(title)
	var check := DiceRollLog.receipt_check(e)
	var receipt_text := Label.new()
	receipt_text.text = str(check["text"])
	receipt_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	receipt_text.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
	receipt_text.add_theme_color_override("font_color", UiTokens.SUCCESS if check["state"] == "verified" else (UiTokens.DANGER if check["state"] == "failed" else UiTokens.TEXT_FAINT))
	receipt_text.visible = false
	if check["state"] != "none":
		var btn := Button.new()
		btn.text = "Receipt"
		btn.flat = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.tooltip_text = "Check this roll's fairness receipt"
		btn.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		btn.pressed.connect(func() -> void: receipt_text.visible = not receipt_text.visible)
		row.add_child(btn)
	var info := Label.new()
	info.text = DiceRollLog.detail(e)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	info.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
	col.add_child(info)
	col.add_child(receipt_text)
	return card
