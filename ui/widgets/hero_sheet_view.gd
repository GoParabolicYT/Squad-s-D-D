class_name HeroSheetView
extends VBoxContainer
## DEPRECATED (2026-12-06): the one character model is core/character (heroes stream). The lobby uses
## core/heroes/lobby_heroes.gd and opens the sheet screen (&"sheet" with the character id). This file stays only
## until ui/screens/lobby_screen.gd stops using it; then delete it.
## A hero's sheet on screen: who they are, the six abilities, armor class, hit points, speed and proficiency,
## saving throws and skills (every number explains itself on hover), inventory with coins and carried
## weight, features, spells, conditions and notes.
##
## `editable` lists what this person may change: ["*"] for the DM (catching a hero up after the first day),
## HeroSheet.PLAYER_KEYS for a player, [] to only read. sheet() returns the edited sheet, cleaned.

var original: Dictionary
var editable: Array = []

var _s: Dictionary
var _fields: Dictionary = {}       # path -> control
var _inventory: VBoxContainer


func _init(sheet: Dictionary, can_edit: Array = []) -> void:
	name = "HeroSheet"
	original = sheet.duplicate(true)
	_s = HeroSheet.clean(sheet, str(sheet.get("id", "")))
	editable = can_edit
	add_theme_constant_override("separation", UiTokens.SPACE_3)
	_build()


func can(key: String) -> bool:
	return editable.has("*") or editable.has(key)


## The sheet as edited, cleaned.
func sheet() -> Dictionary:
	var s := _s.duplicate(true)
	for path: String in _fields:
		var c: Control = _fields[path]
		var v: Variant
		if c is NumberField:
			v = (c as NumberField).value
		elif c is LineEdit:
			v = (c as LineEdit).text
		elif c is TextEdit:
			v = (c as TextEdit).text
		_write_path(s, path, v)
	for key: String in ["languages", "features", "spells", "conditions"]:
		if s[key] is String:
			s[key] = Array(String(s[key]).split("\n"))
	s["inventory"] = _read_inventory()
	return HeroSheet.clean(s, str(s.get("id", "")))


func _build() -> void:
	# Who
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTokens.SPACE_3)
	add_child(head)
	head.add_child(_text("name", "Name", 200, &"H2"))
	for pair: Array in [["ancestry", "Ancestry", 130], ["class", "Class", 130], ["subclass", "Subclass", 130], ["background", "Background", 130]]:
		head.add_child(_text(String(pair[0]), String(pair[1]), int(pair[2])))
	for pair: Array in [["level", "Level", 1, 20], ["xp", "XP", 0, 10000000]]:
		var col := VBoxContainer.new()
		col.add_child(Screen.label(String(pair[1]), &"Caption"))
		col.add_child(_number(String(pair[0]), "", int(pair[2]), int(pair[3])))
		head.add_child(col)
	# Numbers
	var nums := HBoxContainer.new()
	nums.add_theme_constant_override("separation", UiTokens.SPACE_4)
	add_child(nums)
	for a in HeroSheet.ABILITIES:
		var col := VBoxContainer.new()
		col.add_child(Screen.label(String(HeroSheet.ABILITY_NAMES[a]).left(3).to_upper(), &"Caption"))
		col.add_child(_number("abilities/" + a, "", 1, 30))
		var mod := StatLabel.new()
		mod.breakdown = HeroSheet.ability_breakdown(_s, a)
		mod.text = "%+d" % HeroSheet.modifier(int((_s["abilities"] as Dictionary)[a]))
		col.add_child(mod)
		nums.add_child(col)
	nums.add_child(VSeparator.new())
	for pair: Array in [["ac", "AC", 0, 40], ["hp/current", "HP", -999, 999], ["hp/max", "Max HP", 1, 999], ["hp/temp", "Temp HP", 0, 999], ["speed", "Speed (ft)", 0, 200]]:
		var col := VBoxContainer.new()
		col.add_child(Screen.label(String(pair[1]), &"Caption"))
		col.add_child(_number(String(pair[0]), "", int(pair[2]), int(pair[3])))
		nums.add_child(col)
	var prof := Screen.label("Proficiency +%d" % HeroSheet.proficiency(int(_s["level"])), &"Muted")
	nums.add_child(prof)
	# Saves and skills
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", UiTokens.SPACE_6)
	add_child(cols)
	var saves := VBoxContainer.new()
	saves.add_child(Screen.label("Saving throws", &"H3"))
	for a in HeroSheet.ABILITIES:
		saves.add_child(_proficiency_row("saves", a, String(HeroSheet.ABILITY_NAMES[a]), HeroSheet.save_breakdown(_s, a)))
	cols.add_child(saves)
	var skills := GridContainer.new()
	skills.columns = 2
	skills.add_theme_constant_override("h_separation", UiTokens.SPACE_5)
	var skills_col := VBoxContainer.new()
	skills_col.add_child(Screen.label("Skills", &"H3"))
	skills_col.add_child(skills)
	for skill: String in HeroSheet.SKILL_ABILITY:
		skills.add_child(_proficiency_row("skills", skill, skill, HeroSheet.skill_breakdown(_s, skill)))
	cols.add_child(skills_col)
	# Inventory
	add_child(Screen.label("Inventory", &"H3"))
	var coins := HBoxContainer.new()
	coins.add_theme_constant_override("separation", UiTokens.SPACE_2)
	for c in HeroSheet.COINS:
		coins.add_child(Screen.label(c, &"Caption"))
		var n := _number("coins/" + c, "", 0, 100000000, "coins")
		coins.add_child(n)
	add_child(coins)
	_inventory = VBoxContainer.new()
	_inventory.add_theme_constant_override("separation", UiTokens.SPACE_1)
	add_child(_inventory)
	for it: Variant in _s["inventory"]:
		_item_row(it as Dictionary)
	var inv_row := HBoxContainer.new()
	var add := Screen.button("+  Add an item", &"FlatButton", func() -> void: _item_row({"name": "", "qty": 1, "weight": 0.0, "equipped": false, "notes": ""}))
	add.disabled = not can("inventory")
	inv_row.add_child(add)
	inv_row.add_child(Screen.label("Carrying %.1f lb" % HeroSheet.carried_weight(_s), &"Caption"))
	add_child(inv_row)
	# Words
	var words := HBoxContainer.new()
	words.add_theme_constant_override("separation", UiTokens.SPACE_3)
	add_child(words)
	for pair: Array in [["features", "Features and traits"], ["spells", "Spells"], ["conditions", "Conditions"], ["languages", "Languages"]]:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_child(Screen.label(String(pair[1]), &"Caption"))
		col.add_child(_area(String(pair[0]), "\n".join(PackedStringArray(_s[pair[0]] as Array)), 90))
		words.add_child(col)
	add_child(Screen.label("Notes", &"Caption"))
	add_child(_area("notes", String(_s["notes"]), 100))


func _text(path: String, placeholder: String, width: int, variation: StringName = &"") -> LineEdit:
	var e := LineEdit.new()
	e.text = str(_read_path(_s, path))
	e.placeholder_text = placeholder
	e.tooltip_text = placeholder
	e.custom_minimum_size.x = width
	e.editable = can(path.get_slice("/", 0))
	if variation == &"H2":
		e.add_theme_font_size_override("font_size", UiTokens.SIZE_LARGE)
	_fields[path] = e
	return e


func _number(path: String, _label: String, lo: int, hi: int, key: String = "") -> NumberField:
	var n := NumberField.new(int(_read_path(_s, path)), lo, hi)
	var top := key if not key.is_empty() else path.get_slice("/", 0)
	var ok := can(top) or (path.begins_with("hp/") and path != "hp/max" and can("hp"))
	n.field.editable = ok
	n.minus.disabled = not ok
	n.plus.disabled = not ok
	_fields[path] = n
	return n


func _area(path: String, text: String, height: int) -> TextEdit:
	var t := TextEdit.new()
	t.text = text
	t.custom_minimum_size.y = height
	t.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	t.editable = can(path)
	_fields[path] = t
	return t


func _proficiency_row(list_key: String, value: String, text: String, b: Breakdown) -> HBoxContainer:
	var row := HBoxContainer.new()
	var check := CheckBox.new()
	check.button_pressed = (_s[list_key] as Array).has(value)
	check.disabled = not can(list_key)
	check.tooltip_text = "Proficient"
	check.toggled.connect(func(on: bool) -> void:
		var list := _s[list_key] as Array
		if on and not list.has(value):
			list.append(value)
		elif not on:
			list.erase(value))
	row.add_child(check)
	var stat := StatLabel.new()
	stat.breakdown = b
	stat.custom_minimum_size.x = 36
	row.add_child(stat)
	row.add_child(Screen.label(text))
	return row


func _item_row(it: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var ok := can("inventory")
	var qty := NumberField.new(int(it.get("qty", 1)), 0, 100000)
	qty.field.editable = ok
	qty.minus.disabled = not ok
	qty.plus.disabled = not ok
	row.add_child(qty)
	for pair: Array in [["name", "Item", 220], ["notes", "Notes", 220]]:
		var e := LineEdit.new()
		e.text = str(it.get(pair[0], ""))
		e.placeholder_text = String(pair[1])
		e.custom_minimum_size.x = int(pair[2])
		e.editable = ok
		row.add_child(e)
	var weight := LineEdit.new()
	weight.text = str(it.get("weight", 0.0))
	weight.placeholder_text = "lb"
	weight.custom_minimum_size.x = 60
	weight.editable = ok
	row.add_child(weight)
	var eq := CheckBox.new()
	eq.text = "Equipped"
	eq.button_pressed = bool(it.get("equipped", false))
	eq.disabled = not ok
	row.add_child(eq)
	var x := Screen.button("×", &"FlatButton", func() -> void: row.queue_free())
	x.disabled = not ok
	row.add_child(x)
	_inventory.add_child(row)


func _read_inventory() -> Array:
	var out: Array = []
	for row in _inventory.get_children():
		if row.is_queued_for_deletion():
			continue
		out.append({"qty": (row.get_child(0) as NumberField).value, "name": (row.get_child(1) as LineEdit).text, "notes": (row.get_child(2) as LineEdit).text,
			"weight": (row.get_child(3) as LineEdit).text.to_float(), "equipped": (row.get_child(4) as CheckBox).button_pressed})
	return out


static func _read_path(s: Dictionary, path: String) -> Variant:
	var parts := path.split("/")
	var v: Variant = s
	for p in parts:
		v = (v as Dictionary).get(p) if v is Dictionary else null
	return v if v != null else ""


static func _write_path(s: Dictionary, path: String, value: Variant) -> void:
	var parts := path.split("/")
	var d := s
	for i in parts.size() - 1:
		d = d[parts[i]] as Dictionary
	d[parts[parts.size() - 1]] = value
