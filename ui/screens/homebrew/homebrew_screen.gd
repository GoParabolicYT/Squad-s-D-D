class_name HomebrewScreen
extends Screen
## The homebrew editor (Phase 4.10, basic): duplicate a spell, monster or item, change it in a form, watch the
## card update live, and save it to the homebrew pack under the user folder. Every change is validated with the
## same schemas the loader uses, so what saves also loads; problems are listed in plain English and Save
## waits until they're fixed. Derived numbers fill themselves in: a monster's XP from its challenge rating and
## its printed averages from its dice.
##
## params: {"type": "spell" | "monster" | "item", "id": "<entry to duplicate>"}. Router id (planned): &"homebrew".
## Fields the form doesn't cover can be edited in "Edit as JSON".

const PACK_ID := HomebrewPack.DEFAULT_PACK
const SCHOOLS := ["abjuration", "conjuration", "divination", "enchantment", "evocation", "illusion", "necromancy", "transmutation"]
const DAMAGE_TYPES := ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder"]
const SAVE_OPTIONS := ["none", "str", "dex", "con", "int", "wis", "cha"]
const CR_OPTIONS := ["0", "1/8", "1/4", "1/2", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "21", "22", "23", "24", "25", "26", "27", "28", "29", "30"]

var lib: ContentLibrary
var type := "spell"
var entry: Dictionary = {}
var original_id := ""
var form: VBoxContainer
var preview: EntryCard
var problems_label: Label
var save_button: Button
var override_check: CheckBox
var json_box: TextEdit
var _syncing := false
var _id_follows_name := true
var _id_edit: LineEdit
var _fields: Dictionary[String, Control] = {}


func _init() -> void:
	super()
	var column := layout_with_bar("Homebrew editor", "Back")
	override_check = CheckBox.new()
	override_check.text = "Replace the original for the whole table"
	override_check.tooltip_text = "Saves under the original id, so this version is used everywhere instead of the book's."
	override_check.toggled.connect(_on_override_toggled)
	bar_row.add_child(override_check)
	save_button = button("Save to my homebrew", &"PrimaryButton", _save)
	bar_row.add_child(save_button)
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4 if side in ["top", "bottom"] else UiTokens.SPACE_5)
	column.add_child(margin)
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", UiTokens.SPACE_5)
	margin.add_child(split)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 480
	split.add_child(left)
	var form_scroll := ScrollContainer.new()
	form_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	form_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(form_scroll)
	form = VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form_scroll.add_child(form)
	var status := PanelContainer.new()
	status.theme_type_variation = &"Sunken"
	left.add_child(status)
	problems_label = label("", &"", true)
	problems_label.custom_minimum_size.x = 440
	status.add_child(problems_label)
	var right := ScrollContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(right)
	preview = EntryCard.new()
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(preview)


func on_enter() -> void:
	lib = ContentService.library_for(self)
	type = String(params.get("type", "spell"))
	var source_id := String(params.get("id", "fire_bolt" if type == "spell" else ""))
	var source := lib.get_entry(type, source_id)
	if source.is_empty():
		type = "spell"
		source = lib.get_entry("spell", "fire_bolt")
	original_id = String(source.get("id", ""))
	entry = HomebrewPack.duplicate_entry(source, lib.ids(type))
	_build_form()
	_changed()


func default_focus() -> Control:
	return _fields.get("name", null)


# ------------------------------------------------------------------------------------------------ form

func _build_form() -> void:
	for c: Node in form.get_children():
		c.queue_free()
	_fields.clear()
	form.add_child(label("Duplicate & modify: %s" % ContentLibrary.TYPE_LABELS.get(type, type), &"H3"))
	form.add_child(label("Change anything below; the card on the right updates as you type.", &"Muted", true))
	_text_field("name", "Name")
	_id_edit = _text_field("id", "Id (lowercase, used to look it up)")
	_id_edit.text_changed.connect(func(_t: String) -> void: _id_follows_name = false)
	_multiline_field("summary", "Summary")
	match type:
		"spell":
			_int_field("level", "Level (0 = cantrip)", 0, 9)
			_enum_field("school", "School", SCHOOLS)
			_bool_field("concentration", "Concentration")
			_bool_field("ritual", "Ritual")
			_text_field("damage/0/formula", "Damage formula (e.g. 2d6 or 1d8 + @mod)")
			_enum_field("damage/0/type", "Damage type", DAMAGE_TYPES)
			_enum_field("save/ability", "Saving throw", SAVE_OPTIONS)
			_enum_field("save/on_success", "On a successful save", ["half", "none", "negates", "special"])
		"monster":
			_enum_field("cr", "Challenge rating", CR_OPTIONS)
			_int_field("ac/0/value", "Armor Class", 1, 30)
			_text_field("hp/formula", "Hit dice (e.g. 8d10 + 16)")
			for ab: String in EntryText.ABILITY_ORDER:
				_int_field("abilities/" + ab, String(EntryText.ABILITY_FULL[ab]), 1, 30)
			if not (entry.get("actions", []) as Array).is_empty():
				_text_field("actions/0/name", "First action")
				if ((entry["actions"] as Array)[0] as Dictionary).has("attack"):
					_int_field("actions/0/attack/bonus", "Attack bonus", -5, 30)
				if not (((entry["actions"] as Array)[0] as Dictionary).get("damage", []) as Array).is_empty():
					_text_field("actions/0/damage/0/formula", "Damage formula")
					_enum_field("actions/0/damage/0/type", "Damage type", DAMAGE_TYPES)
				_multiline_field("actions/0/text", "Action text")
		"item":
			_text_field("cost/amount", "Cost (amount)", true)
			_text_field("weight", "Weight (lb)", true)
			match String(entry.get("kind", "")):
				"weapon":
					_text_field("damage/formula", "Damage formula")
					_enum_field("damage/type", "Damage type", DAMAGE_TYPES)
				"armor":
					if (entry.get("ac", {}) as Dictionary).has("bonus"):
						_int_field("ac/bonus", "AC bonus", -5, 10)
					else:
						_int_field("ac/base", "Base AC", 0, 30)
					_bool_field("stealth_disadvantage", "Disadvantage on Stealth")
	form.add_child(HSeparator.new())
	var json_toggle := Button.new()
	json_toggle.text = "Edit as JSON (every field)"
	json_toggle.theme_type_variation = &"FlatButton"
	json_toggle.toggle_mode = true
	form.add_child(json_toggle)
	json_box = TextEdit.new()
	json_box.custom_minimum_size.y = 320
	json_box.visible = false
	json_box.add_theme_font_override("font", UiTokens.mono_font())
	json_box.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	json_box.text_changed.connect(_on_json_edited)
	json_toggle.toggled.connect(func(on: bool) -> void: json_box.visible = on)
	form.add_child(json_box)


func _field_row(label_text: String, control: Control) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_1)
	box.add_child(label(label_text, &"Caption"))
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(control)
	form.add_child(box)


func _text_field(path: String, label_text: String, numeric: bool = false) -> LineEdit:
	var e := LineEdit.new()
	e.text = _show(get_path_value(entry, path))
	e.custom_minimum_size.y = UiTokens.TARGET_MIN
	e.text_changed.connect(func(t: String) -> void: _apply_field(path, _parse_number(t) if numeric else t))
	_fields[path] = e
	_field_row(label_text, e)
	return e


func _multiline_field(path: String, label_text: String) -> void:
	var e := TextEdit.new()
	e.text = _show(get_path_value(entry, path))
	e.custom_minimum_size.y = 96
	e.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	e.text_changed.connect(func() -> void: _apply_field(path, e.text))
	_fields[path] = e
	_field_row(label_text, e)


func _int_field(path: String, label_text: String, lo: int, hi: int) -> void:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.rounded = true
	s.value = int(get_path_value(entry, path)) if get_path_value(entry, path) != null else lo
	s.value_changed.connect(func(v: float) -> void: _apply_field(path, int(v)))
	_fields[path] = s
	_field_row(label_text, s)


func _enum_field(path: String, label_text: String, options: Array) -> void:
	var o := OptionButton.new()
	var current := _show(get_path_value(entry, path))
	if path == "save/ability" and not (entry.get("save") is Dictionary):
		current = "none"
	for i in range(options.size()):
		o.add_item(String(options[i]).replace("_", " ").capitalize() if String(options[i]).length() > 3 else String(options[i]).to_upper() if path.contains("ability") else String(options[i]))
		if String(options[i]) == current:
			o.select(i)
	o.item_selected.connect(func(i: int) -> void: _apply_field(path, String(options[i])))
	_fields[path] = o
	_field_row(label_text, o)


func _bool_field(path: String, label_text: String) -> void:
	var c := CheckBox.new()
	c.text = label_text
	c.button_pressed = bool(get_path_value(entry, path)) if get_path_value(entry, path) != null else false
	c.toggled.connect(func(on: bool) -> void: _apply_field(path, on))
	_fields[path] = c
	form.add_child(c)


# ------------------------------------------------------------------------------------------------ editing

func _apply_field(path: String, value: Variant) -> void:
	if _syncing:
		return
	if path == "save/ability":
		if String(value) == "none":
			entry["save"] = null
		else:
			var s: Variant = entry.get("save")
			entry["save"] = {"ability": String(value), "on_success": String((s as Dictionary).get("on_success", "half")) if s is Dictionary else "half"}
	elif path == "save/on_success" and not (entry.get("save") is Dictionary):
		return
	else:
		set_path_value(entry, path, value)
	if path == "name" and _id_follows_name and not override_check.button_pressed:
		var id := String(value).to_lower().strip_edges()
		var clean := ""
		for ch: String in id:
			clean += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else "_"
		while clean.contains("__"):
			clean = clean.replace("__", "_")
		entry["id"] = clean.trim_prefix("_").trim_suffix("_")
		_syncing = true
		_id_edit.text = String(entry["id"])
		_syncing = false
	_derive()
	_changed()


## Numbers that follow from others: XP from CR, printed averages from dice.
func _derive() -> void:
	if type == "monster":
		entry["xp"] = RulesMath.xp_for_cr(String(entry.get("cr", "0")))
		var hp: Dictionary = entry.get("hp", {})
		var avg := Formula.printed_average(String(hp.get("formula", "")))
		if avg.ok:
			hp["average"] = maxi(1, int(avg.value))
		for a: Variant in entry.get("actions", []):
			for d: Variant in (a as Dictionary).get("damage", []):
				var dd: Dictionary = d
				var r := Formula.printed_average(String(dd.get("formula", "")))
				if r.ok and dd.has("average"):
					dd["average"] = maxi(0, int(r.value))


func _changed() -> void:
	preview.show_entry(type, entry, lib, "Preview · saves into your homebrew pack")
	var problems := lib.check_entry(type, entry)
	if String(entry.get("id", "")) != original_id and lib.has_entry(type, String(entry.get("id", ""))) and lib.origin(type, String(entry.get("id", ""))) != PACK_ID:
		problems.append("The id '%s' is already used by another %s. Pick another id, or tick \"Replace the original\"." % [entry["id"], type])
	if problems.is_empty():
		problems_label.text = "Looks good. Save adds it to your homebrew pack%s." % (", replacing the book's version" if String(entry.get("id", "")) == original_id else "")
		problems_label.add_theme_color_override("font_color", UiTokens.SUCCESS)
	else:
		problems_label.text = "\n".join(problems)
		problems_label.add_theme_color_override("font_color", UiTokens.DANGER)
	save_button.disabled = not problems.is_empty()
	if json_box != null and not json_box.has_focus():
		_syncing = true
		json_box.text = JsonUtil.stringify(entry, "  ")
		_syncing = false


func _on_json_edited() -> void:
	if _syncing:
		return
	var r := JsonUtil.parse_object(json_box.text)
	if not r.ok:
		problems_label.text = r.message
		problems_label.add_theme_color_override("font_color", UiTokens.DANGER)
		save_button.disabled = true
		return
	entry = r.value
	_changed()
	_refresh_fields()


func _refresh_fields() -> void:
	_syncing = true
	for path: String in _fields:
		var c := _fields[path]
		var v: Variant = get_path_value(entry, path)
		if c is LineEdit and not c.has_focus():
			(c as LineEdit).text = _show(v)
		elif c is TextEdit and not c.has_focus():
			(c as TextEdit).text = _show(v)
		elif c is SpinBox and v != null:
			(c as SpinBox).value = float(v)
		elif c is CheckBox:
			(c as CheckBox).button_pressed = bool(v) if v != null else false
	_syncing = false


func _on_override_toggled(on: bool) -> void:
	entry["id"] = original_id if on else HomebrewPack.duplicate_entry({"id": original_id}, lib.ids(type))["id"]
	_syncing = true
	_id_edit.text = String(entry["id"])
	_id_edit.editable = not on
	_syncing = false
	_changed()


func _save() -> void:
	var r := HomebrewPack.save_entry(PACK_ID, type, entry, lib)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		return
	ContentService.invalidate_fallback()
	var auto := get_tree().root.get_node_or_null("Content") if is_inside_tree() else null
	if auto != null:
		auto.call("reload")
	lib = ContentService.library_for(self)
	Bus.toast("Saved \"%s\" to your homebrew pack. It's in the compendium now." % entry.get("name", ""), Bus.SUCCESS)


# ------------------------------------------------------------------------------------------------ paths

## Reads "damage/0/formula" from nested Dictionaries and Arrays; null when any step is missing.
static func get_path_value(root: Variant, path: String) -> Variant:
	var node: Variant = root
	for part: String in path.split("/"):
		if node is Dictionary:
			if not (node as Dictionary).has(part):
				return null
			node = (node as Dictionary)[part]
		elif node is Array and part.is_valid_int():
			var i := int(part)
			if i < 0 or i >= (node as Array).size():
				return null
			node = (node as Array)[i]
		else:
			return null
	return node


## Writes a value at a path, creating Dictionaries (or Arrays, for numeric steps) on the way.
static func set_path_value(root: Dictionary, path: String, value: Variant) -> void:
	var parts := path.split("/")
	var node: Variant = root
	for i in range(parts.size() - 1):
		var part := parts[i]
		var next_is_index := parts[i + 1].is_valid_int()
		if node is Dictionary:
			var d: Dictionary = node
			if not d.has(part) or not (d[part] is Dictionary or d[part] is Array):
				d[part] = [] if next_is_index else {}
			node = d[part]
		elif node is Array:
			var a: Array = node
			var idx := int(part)
			while a.size() <= idx:
				a.append({})
			node = a[idx]
	var last := parts[parts.size() - 1]
	if node is Dictionary:
		(node as Dictionary)[last] = value
	elif node is Array:
		var a: Array = node
		var idx := int(last)
		while a.size() <= idx:
			a.append(null)
		a[idx] = value


static func _show(v: Variant) -> String:
	if v == null:
		return ""
	if typeof(v) == TYPE_FLOAT and float(v) == floorf(float(v)):
		return str(int(v))
	return str(v)


static func _parse_number(t: String) -> Variant:
	var s := t.strip_edges()
	if s.is_valid_int():
		return int(s)
	if s.is_valid_float():
		return s.to_float()
	return s
