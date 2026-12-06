class_name ActionTree
extends VBoxContainer
## Every action you can take, as a tree of categories (ActionCatalog): the DM's long one (Scene and maps,
## Places and doors, Party, Battle, Story, Sky, Sound, Dice, Time machine, Settings, Help) or a player's short
## one (My hero, My turn, Talk, Dice, Look around, Settings, Help). Search as you type; every row says what it
## does on hover and shows its shortcut; click runs it. Rows that can't run right now are greyed and say why;
## ones not built yet say "coming" and open their guide instead.
##
##   var tree := ActionTree.new(); tree.role = "dm"; add_child(tree); tree.refresh()

signal ran(path: String)
signal guide_requested(topic: String)

## What each category is for (the category row's tooltip).
const CATEGORY_TIPS := {
	"Scene and maps": "Maps, scenes, walls, fog, props, terrain, traps and fire; hiding the table while you build.",
	"Places and doors": "Interiors, doors and stairs, the world map and travel.",
	"Party": "The heroes: sheets, HP, rests, XP, and sending everyone back to the lobby.",
	"Battle": "Start and run fights, bring monsters in, enemy AI, difficulty.",
	"Story": "The Command Center: NPCs, handouts, quests, the calendar, notes, random tables, safety.",
	"Sky": "Weather, time of day, light and darkness.",
	"Sound": "Sound cues, music and volumes.",
	"Dice": "Rolling, roll requests, secret rolls and fair-dice receipts.",
	"Time machine": "Undo and redo, rewinding a fight, restoring an earlier moment.",
	"Connection": "Fix connection trouble: can't join, lag, out of sync, firewall, lost connection.",
	"Settings": "Graphics, sound, keys, accessibility, the connection check.",
	"Help": "Search the help, take the tour, hints on or off.",
	"My hero": "Your sheet, journal, handouts, levelling up, rests, inventory and spells.",
	"My turn": "Planning your turn, joining a fight, moving, what you can still do.",
	"Talk": "Chat, whispers, raising your hand, the X-card.",
	"Look around": "Measuring, spell areas, pings, drawing and the camera.",
}

var role := "dm"
var search: LineEdit
var list: VBoxContainer
var empty_note: Label

var _open: Dictionary[String, bool] = {}
var _ctx: Dictionary = {}
var _first_build := true


func _init() -> void:
	name = "ActionTree"
	add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	search = LineEdit.new()
	search.name = "ActionSearch"
	search.placeholder_text = "Search actions: weather, undo, map…"
	search.tooltip_text = "Type a few words to find an action. Enter runs the first one; Esc closes."
	search.clear_button_enabled = true
	search.text_changed.connect(func(_t: String) -> void: refresh())
	search.text_submitted.connect(_run_first)
	add_child(search)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	list = VBoxContainer.new()
	list.name = "Rows"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override(&"separation", 1)
	scroll.add_child(list)
	empty_note = Screen.label("Nothing matches. Try other words, or press F1 to search the guides.", &"Caption", true)
	empty_note.visible = false
	add_child(empty_note)


## Rebuilds the rows for `role` and what's possible right now.
func refresh(ctx: Dictionary = {}) -> void:
	_ctx = ctx if not ctx.is_empty() else Actions.context()
	for old: Node in list.get_children():
		list.remove_child(old)
		old.queue_free()
	var cat := Actions.catalog()
	var query := search.text.strip_edges()
	if not query.is_empty():
		var found := cat.search(query, role, 30)
		for a: Dictionary in found:
			list.add_child(_row(a, true))
		empty_note.visible = found.is_empty()
		return
	empty_note.visible = false
	var by_cat: Dictionary[String, Array] = {}
	var order: Array[String] = []
	for a: Dictionary in cat.listed(role):
		var c := String(a["category"])
		if not by_cat.has(c):
			by_cat[c] = []
			order.append(c)
		by_cat[c].append(a)
	if _first_build:
		_first_build = false
		var start := "Battle" if bool(_ctx.get("fight", false)) else ("Scene and maps" if role == "dm" else "My turn")
		_open[start] = true
	for c: String in order:
		var head := _category(c, by_cat[c].size())
		list.add_child(head)
		if bool(_open.get(c, false)):
			for a: Variant in by_cat[c]:
				list.add_child(_row(a as Dictionary, false))


func _category(c: String, count: int) -> Button:
	var open := bool(_open.get(c, false))
	var b := Screen.button("%s  %s" % ["▾" if open else "▸", c], &"FlatButton", func() -> void:
		_open[c] = not bool(_open.get(c, false))
		refresh(_ctx))
	b.name = "Cat_" + c.replace(" ", "_")
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.tooltip_text = "%s\n(%d actions; click to %s)" % [String(CATEGORY_TIPS.get(c, c)), count, "fold" if open else "open"]
	b.add_theme_font_override(&"font", UiTokens.banner_font())
	b.add_theme_color_override(&"font_color", UiTokens.GOLD)
	b.add_theme_color_override(&"font_hover_color", UiTokens.GOLD_BRIGHT)
	return b


func _row(a: Dictionary, flat: bool) -> Control:
	var path := String(a["path"])
	var coming := String(a.get("status", "ready")) == "coming"
	var can := ActionCatalog.available(a, _ctx)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	var pad := Control.new()
	pad.custom_minimum_size.x = 6 if flat else 22
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(pad)
	var label := String(a["label"]) if not flat else "%s ▸ %s" % [String(a["category"]), String(a["label"])]
	var b := Screen.button(label + ("  · coming" if coming else ""), &"FlatButton", _press.bind(path))
	b.name = "Act_" + path.validate_node_name().replace("/", "_")
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.custom_minimum_size.y = 34
	var tip := String(a["tooltip"])
	if not String(a.get("shortcut", "")).is_empty():
		tip += "\nShortcut: " + String(a["shortcut"])
	if coming:
		tip += "\nNot built yet: click to read what to do meanwhile."
		b.add_theme_color_override(&"font_color", UiTokens.TEXT_FAINT)
	elif not can:
		tip += "\nNot right now (it needs the table, a fight, or another moment). Click to read how it works."
		b.add_theme_color_override(&"font_color", UiTokens.TEXT_FAINT)
	b.tooltip_text = tip
	row.add_child(b)
	var sc := String(a.get("shortcut", ""))
	if not sc.is_empty():
		var chip := Screen.label(sc, &"Caption")
		chip.tooltip_text = "Shortcut: " + sc
		chip.mouse_filter = Control.MOUSE_FILTER_PASS
		row.add_child(chip)
	return row


func _press(path: String) -> void:
	var a := Actions.catalog().find(path)
	if a.is_empty():
		return
	if not ActionCatalog.available(a, Actions.context()):
		var topic := String(a.get("help", ""))
		if not topic.is_empty():
			guide_requested.emit(topic)
		else:
			Bus.toast(String(a["tooltip"]), Bus.INFO)
		return
	var r := Actions.run(path)
	if r.ok:
		ran.emit(path)


func _run_first(_t: String) -> void:
	for row: Node in list.get_children():
		for c: Node in row.get_children():
			var b := c as Button
			if b != null and String(b.name).begins_with("Act_"):
				b.pressed.emit()
				return
