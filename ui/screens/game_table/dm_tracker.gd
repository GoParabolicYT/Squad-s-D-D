class_name DmTracker
extends PanelContainer
## The DM's quick panel on the live board (D2-UI-05), top right. During a fight: a mini initiative tracker
## (initiative, name, HP, conditions; the creature whose turn it is marked ▶, the defeated dimmed, the
## surprised marked in round 1).
## Otherwise: the party's vitals (each seated hero's HP and AC). Clicking a row selects that creature's token
## and brings the view to it (`row_pressed`, the token on the map shown); a party row's "Sheet" opens that
## hero's sheet (`sheet_requested`). The header collapses it.

## A row was clicked: the token's map and id ("" when the creature has no token).
signal row_pressed(map_id: String, token_id: String)
## A party row's "Sheet" was pressed.
signal sheet_requested(character_id: String)

const MAX_ROWS := 12

var header: Button
var rows: VBoxContainer
var collapsed := false
## Row buttons in display order, for tests: [{"button", "map", "token", "name"}].
var entries: Array[Dictionary] = []
var fighting := false


func _init() -> void:
	name = "DmTracker"
	theme_type_variation = &"HudTray"
	mouse_filter = Control.MOUSE_FILTER_PASS
	custom_minimum_size.x = 300
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	add_child(col)
	header = Screen.button("Party", &"FlatButton", toggle)
	header.name = "Header"
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.tooltip_text = "Hide or show this panel."
	col.add_child(header)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 0
	col.add_child(scroll)
	rows = VBoxContainer.new()
	rows.name = "Rows"
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override(&"separation", 2)
	scroll.add_child(rows)
	scroll.resized.connect(func() -> void: scroll.custom_minimum_size.y = minf(rows.get_combined_minimum_size().y, 34.0 * MAX_ROWS))
	rows.minimum_size_changed.connect(func() -> void: scroll.custom_minimum_size.y = minf(rows.get_combined_minimum_size().y, 34.0 * MAX_ROWS))


func toggle() -> void:
	collapsed = not collapsed
	rows.get_parent().visible = not collapsed
	_title()


## Rebuilds the rows from the DM's state and the lobby view (for the seated heroes).
func refresh(state: Dictionary, lobby: Dictionary, map_id: String = "") -> void:
	for r: Node in rows.get_children():
		rows.remove_child(r)
		r.queue_free()
	entries.clear()
	fighting = CombatState.is_active(state)
	if fighting:
		var current := CombatState.current_id(state)
		for c: Dictionary in CombatState.in_order(state):
			var hp := CombatState.hp(state, c)
			var ref := CombatState.token_ref(c)
			var down := CombatState.is_defeated(state, c)
			var conds := PackedStringArray()
			for cond: Variant in CombatState.conditions(state, c):
				conds.append(String((cond as Dictionary).get("id", "")).capitalize())
			var surprised := bool(c.get("surprised", false)) and CombatState.round_number(state) <= 1
			var words := "%s %2d  %s  ·  %d/%d%s" % ["▶" if String(c.get("id", "")) == current else "  ", int(c.get("init", 0)), String(c.get("name", "?")), int(hp["cur"]), int(hp["max"]), "  ·  Surprised" if surprised else ""]
			var tip := "%s: initiative %d, HP %d/%d, AC %d%s%s." % [String(c.get("name", "?")), int(c.get("init", 0)), int(hp["cur"]), int(hp["max"]), CombatState.ac(state, c), (", " + ", ".join(conds)) if not conds.is_empty() else "",
				". Surprised: loses its first turn and can't react until then" if surprised else ""]
			_row(words, tip, String(ref.get("map", "")), String(ref.get("id", "")), down, String(c.get("id", "")) == current)
	else:
		var heroes: Dictionary = lobby.get("heroes", {})
		var keys := heroes.keys()
		keys.sort()
		for seat: Variant in keys:
			var hero: Dictionary = heroes[seat]
			var chr := String(hero.get("character_id", ""))
			if chr.is_empty() or CharacterModule.record(state, chr).is_empty():
				continue
			var c := {"kind": "pc", "character": chr}
			var d := CombatState.derived(state, c)
			var hp := CombatState.hp(state, c, d)
			var hero_name := String(hero.get("name", "Hero"))
			var words := "%s  ·  %d/%d HP  ·  AC %d" % [hero_name, int(hp["cur"]), int(hp["max"]), CombatState.ac(state, c, d)]
			var tok := _hero_token(state, map_id, String(seat))
			_row(words, "%s (%s). Click to find their token." % [hero_name, String(hero.get("owner", "no player"))], map_id if not tok.is_empty() else "", tok, false, false, chr)
	_title()
	visible = not entries.is_empty() or fighting


func _title() -> void:
	var what := "Initiative" if fighting else "Party"
	header.text = ("▸ " if collapsed else "▾ ") + what + (" (%d)" % entries.size() if collapsed else "")


func _row(words: String, tip: String, map_id: String, token_id: String, down: bool, current: bool, chr: String = "") -> void:
	var b := Screen.button(words, &"FlatButton", func() -> void: row_pressed.emit(map_id, token_id))
	b.name = "Row%d" % (entries.size() + 1)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.add_theme_font_size_override(&"font_size", UiTokens.SIZE_SMALL)
	b.tooltip_text = tip + ("" if not token_id.is_empty() else " (No token on the map.)")
	if current:
		b.add_theme_color_override(&"font_color", UiTokens.GOLD)
	if down:
		b.modulate.a = 0.45
	var sheet: Button = null
	if chr.is_empty():
		rows.add_child(b)
	else:
		var line := HBoxContainer.new()
		line.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(b)
		sheet = Screen.button("Sheet", &"FlatButton", func() -> void: sheet_requested.emit(chr))
		sheet.name = "Sheet"
		sheet.add_theme_font_size_override(&"font_size", UiTokens.SIZE_SMALL)
		sheet.tooltip_text = "Open this hero's sheet beside the board."
		line.add_child(sheet)
		rows.add_child(line)
	entries.append({"button": b, "sheet": sheet, "map": map_id, "token": token_id, "words": words, "character": chr})


## The token on `map_id` standing for the hero in lobby seat `seat` ("" when there isn't one).
static func _hero_token(state: Dictionary, map_id: String, seat: String) -> String:
	if map_id.is_empty():
		return ""
	var tokens := TableData.items(TableData.map_of(state, map_id), "tokens")
	for id: Variant in tokens:
		if TokenModule.hero_of(tokens[id] as Dictionary) == seat:
			return String(id)
	return ""
