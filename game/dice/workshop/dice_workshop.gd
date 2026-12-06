class_name DiceWorkshop
extends Screen
## The Dice Workshop (Phase 6.3 customisation): pick, tweak, save and share how your dice look. Purely cosmetic:
## a dice set never changes a result.
##
## Left: the presets gallery (the DM's set first, then Lantern's presets, then every model-pack set) and your own
## saved sets. Centre: a live 3D preview (a slow turntable of all seven dice, one die close up, or a test throw).
## Right: the editor (whole set or one die type), share codes, the tray lining and the table rules.
##
## Saved sets and preferences live in <user folder>/dice_sets/ (AppPaths.root(), so tests and extra profiles keep
## their own). The file format is DiceSet's.
##
## Router: router.register(&"dice_workshop", func() -> Screen: return DiceWorkshop.new())

signal set_applied(dice_set: Dictionary)

const KINDS: Array[String] = ["d4", "d6", "d8", "d10", "d100", "d12", "d20"]
const KIND_LABELS := {"all": "All dice", "d4": "d4", "d6": "d6", "d8": "d8", "d10": "d10", "d100": "d100 (tens die)", "d12": "d12", "d20": "d20"}
const STYLE_KEYS: Array[String] = ["material", "pattern", "primary", "secondary", "ink", "tint", "glow_color", "finish", "metallic", "roughness", "pattern_scale", "glow", "font", "numbers", "rounding", "size"]
const EFFECT_KEYS: Array[String] = ["trail", "landing", "crit", "fumble"]
## Controls that only make sense for procedural dice; model sets use their own body and numbers.
const PROCEDURAL_ONLY: Array[String] = ["material", "pattern", "pattern_scale", "primary", "secondary", "metallic", "roughness", "ink", "font", "numbers", "rounding"]
const MODEL_ONLY: Array[String] = ["tint"]
const PREVIEW_INTERVAL := 0.1  # rebuild the preview at most ~10 times a second while dragging

var current: Dictionary = {}       # the set being edited
var base_id: String = ""           # where it came from: a preset id, "user:<name>" or "" (imported / random)
var target: String = "all"         # "all" or a die kind: style edits go to overrides[target]
var prefs: Dictionary = {}

var stage: DiceStage
var viewport: SubViewport
var preview_box: SubViewportContainer
var die_picker: OptionButton
var roll_button: Button
var status_label: Label
var set_title: Label
var gallery: VBoxContainer
var my_sets: VBoxContainer
var name_edit: LineEdit
var target_picker: OptionButton
var clear_override_button: Button
var model_note: Label
var numbers_card: Control
var code_view: TextEdit
var import_panel: VBoxContainer
var import_box: TextEdit
var import_error: Label
var tray_surface: OptionButton
var tray_color: ColorPickerButton
var uniform_toggle: CheckButton
var others_toggle: CheckButton
var editor_scroll: ScrollContainer
var gallery_scroll: ScrollContainer

var _controls: Dictionary = {}     # key -> Control
var _rows: Dictionary = {}         # key -> the row holding it (hidden for model / procedural sets)
var _value_labels: Dictionary = {} # slider key -> Label
var _gallery_buttons: Dictionary = {}  # preset id -> Button
var _group := ButtonGroup.new()
var _syncing := false
var _built := false
var _preview_timer: Timer
var _preview_pending := false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_build()


func on_enter() -> void:
	_build()
	prefs = load_prefs()
	var start: Dictionary = prefs.get("active_set", {})
	var checked := DiceSet.validate(start) if not start.is_empty() else Result.fail(&"none", "")
	if checked.ok:
		load_set(checked.value, "user:" + String((checked.value as Dictionary)["name"]))
	else:
		load_set(DiceSet.player_default(0), DiceSet.PLAYER_DEFAULTS[0])
	_apply_prefs_to_ui()


func handle_back() -> bool:
	if import_panel != null and import_panel.visible:
		show_import(false)
		return true
	return false


func default_focus() -> Control:
	return roll_button


# ------------------------------------------------------------------------------------------------ the set

## Shows `dice_set` in the editor and the preview. `from_id` is remembered for "Reset to preset".
func load_set(dice_set: Dictionary, from_id: String = "") -> void:
	_build()
	var checked := DiceSet.validate(dice_set)
	current = checked.value if checked.ok else DiceSet.defaults()
	base_id = from_id
	target = "all"
	if target_picker != null:
		target_picker.select(0)
	_sync_controls()
	_highlight_gallery()
	_queue_preview(true)


## A copy of the set being edited.
func current_set() -> Dictionary:
	return current.duplicate(true)


func is_model_set() -> bool:
	return not String(current.get("model", "")).is_empty()


## Changes one setting: a style key (for the whole set, or the die type being edited), an effect, "sound" or "name".
func set_value(key: String, value: Variant) -> void:
	if key == "name":
		current["name"] = String(value).strip_edges().left(40) if not String(value).strip_edges().is_empty() else "My Dice"
	elif key == "sound":
		current["sound"] = String(value)
	elif EFFECT_KEYS.has(key):
		(current["effects"] as Dictionary)[key] = String(value)
	elif STYLE_KEYS.has(key):
		_style_target()[key] = value
		var skins := DiceSet.skins()
		if key == "material":
			var def: Dictionary = (skins.get("materials", {}) as Dictionary).get(String(value), {})
			_style_target()["metallic"] = float(def.get("metallic", 0.0))
			_style_target()["roughness"] = float(def.get("roughness", 0.3))
			if target == "all":
				current["sound"] = String(def.get("sound", current.get("sound", "stone")))
		elif key == "finish" and not is_model_set():
			var fin: Dictionary = (skins.get("finishes", {}) as Dictionary).get(String(value), {})
			if fin.has("roughness"):
				_style_target()["roughness"] = float(fin["roughness"])
	else:
		return
	_sync_controls()
	_queue_preview()


## Which die type the style controls edit: "all" or a kind.
func set_target(kind: String) -> void:
	target = kind if KINDS.has(kind) else "all"
	if target_picker != null:
		var ids: Array = KIND_LABELS.keys()
		target_picker.select(maxi(ids.find(target), 0))
	_sync_controls()
	if target != "all":
		_show_die(target)
	else:
		if die_picker != null:
			die_picker.select(0)
		_queue_preview(true)


## Removes the edited die type's own settings, so it follows the whole set again.
func clear_override() -> void:
	if target == "all":
		return
	(current["overrides"] as Dictionary).erase(target)
	_sync_controls()
	_queue_preview()


func reset_to_preset() -> void:
	if base_id.begins_with("user:"):
		for s: Dictionary in list_sets():
			if "user:" + String(s["name"]) == base_id:
				load_set(s, base_id)
				return
	elif not base_id.is_empty():
		load_set(DiceSet.preset(base_id), base_id)


## A random good-looking set (seed 0 = different every time).
func randomize_set(seed_value: int = 0) -> void:
	if seed_value != 0:
		_rng.seed = seed_value
	else:
		_rng.randomize()
	var dice_set := DiceSet.random_set(_rng)
	dice_set["name"] = "Random %s" % ["Hoard", "Charm", "Omen", "Spark", "Relic", "Whim"][_rng.randi() % 6]
	load_set(dice_set, "")
	_status("Rolled up a random set. Save it if you like it.")


# ------------------------------------------------------------------------------------------------ share codes

func export_code() -> String:
	return DiceSet.to_code(current)


## Reads a share code into the editor. On failure nothing changes and the error shows under the paste box.
func import_code(code: String) -> Result:
	var r := DiceSet.from_code(code)
	if import_error != null:
		var shown := r.message
		if r.code == &"bad_set":
			# The schema detail is for whoever made the code, not for the person pasting it.
			shown = "That code isn't a dice set this version of Lantern can use. Ask whoever shared it to copy it again."
		import_error.text = "" if r.ok else shown
		import_error.tooltip_text = "" if r.ok else r.message
		import_error.visible = not r.ok
	if not r.ok:
		return r
	load_set(r.value, "")
	_status("Imported \"%s\". Save it to keep it." % String((r.value as Dictionary)["name"]))
	return r


func show_import(open: bool) -> void:
	import_panel.visible = open
	if open:
		import_error.visible = false
		if import_box.is_inside_tree():
			import_box.grab_focus()
		_reveal.call_deferred(import_panel)


func _copy_code() -> void:
	var code := export_code()
	code_view.text = code
	code_view.visible = true
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(code)
		_status("Code copied. Paste it to a friend; they press Import code.")
	else:
		_status("Here's the code: select it and copy it.")


# ------------------------------------------------------------------------------------------------ saved sets

## Where saved sets live: <user folder>/dice_sets (per profile).
static func sets_dir() -> String:
	return AppPaths.root().path_join("dice_sets")


static func prefs_path() -> String:
	return sets_dir().path_join("_prefs.json")


## Saves the set under its name (the name field). Value: the file path.
func save_current() -> Result:
	if name_edit != null and not name_edit.text.strip_edges().is_empty():
		current["name"] = name_edit.text.strip_edges().left(40)
	var checked := DiceSet.validate(current)
	if not checked.ok:
		_status(checked.message)
		return checked
	DirAccess.make_dir_recursive_absolute(sets_dir())
	var path := sets_dir().path_join(DiceSet.file_name_for(String(current["name"])))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		var r := Result.fail(&"write_failed", "Couldn't save your dice (%s). Check that there's free disk space." % error_string(FileAccess.get_open_error()))
		_status(r.message)
		return r
	f.store_string(JsonUtil.stringify(checked.value, "\t"))
	f.close()
	base_id = "user:" + String(current["name"])
	_rebuild_my_sets()
	_highlight_gallery()
	_status("Saved \"%s\"." % String(current["name"]))
	return Result.success(path)


func delete_current() -> void:
	var path := sets_dir().path_join(DiceSet.file_name_for(String(current.get("name", ""))))
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
		_status("Deleted \"%s\" from your sets." % String(current["name"]))
	else:
		_status("\"%s\" isn't one of your saved sets." % String(current.get("name", "")))
	_rebuild_my_sets()


## Every saved set, sorted by file name.
func list_sets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(sets_dir()):
		return out
	var files := DirAccess.get_files_at(sets_dir())
	files.sort()
	for f: String in files:
		if not f.ends_with(".json") or f.begins_with("_"):
			continue
		var r := JsonUtil.read_file(sets_dir().path_join(f))
		if r.ok:
			var checked := DiceSet.validate(r.value)
			if checked.ok:
				out.append(checked.value)
	return out


# ------------------------------------------------------------------------------------------------ preferences

## The viewer's dice preferences and the DM's table rules (same keys as DiceSet.load_prefs).
static func load_prefs() -> Dictionary:
	var base := {"active": "", "active_set": {}, "show_others_in_my_set": false, "uniform_dice": false, "uniform_set": {}, "tray": {"surface": "felt", "color": "#1d3b2c"}}
	var r := JsonUtil.read_file(prefs_path())
	if r.ok and r.value is Dictionary:
		base.merge(r.value as Dictionary, true)
	return base


func save_prefs() -> void:
	DirAccess.make_dir_recursive_absolute(sets_dir())
	var f := FileAccess.open(prefs_path(), FileAccess.WRITE)
	if f != null:
		f.store_string(JsonUtil.stringify(prefs, "\t"))
		f.close()


## Makes the edited set the one you roll with.
func use_current() -> void:
	prefs["active"] = String(current.get("name", ""))
	prefs["active_set"] = current.duplicate(true)
	if bool(prefs.get("uniform_dice", false)):
		prefs["uniform_set"] = current.duplicate(true)
	save_prefs()
	set_applied.emit(current.duplicate(true))
	_status("You'll roll with \"%s\" from now on." % String(current.get("name", "")))


func set_tray_style(surface: String, color: Color) -> void:
	prefs["tray"] = {"surface": surface, "color": "#" + color.to_html(false)}
	save_prefs()
	if stage != null and stage.tray != null:
		stage.tray.set_tray_style(prefs["tray"])


## DM table rule: everyone's dice in one set (for streaming). Needs campaign-state wiring to reach players.
func set_uniform_dice(on: bool) -> void:
	prefs["uniform_dice"] = on
	prefs["uniform_set"] = current.duplicate(true) if on else {}
	save_prefs()
	_status("Everyone's dice now look like \"%s\"." % String(current.get("name", "")) if on else "Everyone rolls their own dice again.")


## Player option: show other people's rolls in your own set.
func set_show_others(on: bool) -> void:
	prefs["show_others_in_my_set"] = on
	save_prefs()


# ------------------------------------------------------------------------------------------------ preview

## The die types the preview shows, and a test throw with cosmetic values (never a real roll).
func roll_test() -> void:
	if stage == null or stage.tray == null or stage.tray.busy:
		return
	var source := SeededDiceSource.new()
	var faces: Array = []
	for sides: int in [4, 6, 8, 10, 12, 20, 100]:
		faces.append({"sides": sides, "value": source.roll(sides), "kept": true})
	var d20 := int((faces[5] as Dictionary)["value"])
	stage.orbit_speed = 0.0
	stage.set_orbit(0.0)
	stage.frame_tray()
	stage.tray.fast_dice = _reduced_motion()
	roll_button.disabled = true
	stage.tray.roll(faces, current, {"crit": d20 == 20, "fumble": d20 == 1})


func _on_roll_finished(_values: Array) -> void:
	if roll_button != null:
		roll_button.disabled = false


func _queue_preview(now: bool = false) -> void:
	if stage == null or not is_inside_tree():
		_preview_pending = true
		return
	if now:
		_refresh_preview()
		return
	_preview_pending = true
	if _preview_timer.is_stopped():
		_preview_timer.start(PREVIEW_INTERVAL)


func _refresh_preview() -> void:
	_preview_pending = false
	if stage == null or stage.tray == null or not stage.tray.is_inside_tree():
		return
	if stage.tray.busy:
		return
	var pick := _picked_kind()
	if pick == "all":
		stage.tray.show_display(current, KINDS)
		_arrange_cluster()
		stage.frame_point(Vector3(0, 0.2, 0.08), 4.3, 33.0)
		stage.orbit_speed = 0.0 if _reduced_motion() else 0.16
	else:
		_show_die(pick)


func _show_die(kind: String) -> void:
	if stage == null or stage.tray == null or not stage.tray.is_inside_tree() or stage.tray.busy:
		return
	var kinds: Array[String] = [kind]
	stage.tray.show_display(current, kinds)
	var die_height := 0.25
	if not stage.tray.dice.is_empty():
		die_height = stage.tray.dice[0].radius_world * 0.85
	stage.frame_point(Vector3(0, die_height, 0), 1.55, 32.0)
	stage.orbit_speed = 0.0 if _reduced_motion() else 0.35
	if die_picker != null:
		die_picker.select(KIND_LABELS.keys().find(kind))


func _picked_kind() -> String:
	if die_picker == null:
		return "all"
	var keys: Array = KIND_LABELS.keys()
	return String(keys[clampi(die_picker.selected, 0, keys.size() - 1)])


func _reduced_motion() -> bool:
	var tree := get_tree()
	if tree == null or tree.root == null or not tree.root.has_node("Settings"):
		return false
	return UiTokens.reduce_motion()


# ------------------------------------------------------------------------------------------------ building the screen

func _build() -> void:
	if _built:
		return
	_built = true
	_preview_timer = Timer.new()
	_preview_timer.one_shot = true
	_preview_timer.timeout.connect(func() -> void:
		if _preview_pending:
			_refresh_preview())
	add_child(_preview_timer)
	var column := layout_with_bar("Dice Workshop")
	var use := Screen.button("Use these dice", &"PrimaryButton", use_current)
	use.tooltip_text = "Roll with this set from now on."
	bar_row.add_child(use)
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", UiTokens.SPACE_3)
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_3)
	margin.add_child(body)
	column.add_child(margin)
	body.add_child(_build_left())
	body.add_child(_build_centre())
	if stage.tray != null:
		stage.tray.roll_finished.connect(_on_roll_finished)
	body.add_child(_build_right())
	_rebuild_my_sets()


func _build_left() -> Control:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Sunken"
	panel.custom_minimum_size.x = 250
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	gallery_scroll = scroll
	panel.add_child(scroll)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", UiTokens.SPACE_1)
	scroll.add_child(col)
	col.add_child(Screen.label("My sets", &"H3"))
	my_sets = VBoxContainer.new()
	my_sets.add_theme_constant_override("separation", UiTokens.SPACE_1)
	col.add_child(my_sets)
	col.add_child(HSeparator.new())
	gallery = VBoxContainer.new()
	gallery.add_theme_constant_override("separation", UiTokens.SPACE_1)
	col.add_child(gallery)
	var in_packs := false
	gallery.add_child(Screen.label("Presets", &"H3"))
	for id: String in DiceSet.preset_ids():
		if id.begins_with("pack:") and not in_packs:
			in_packs = true
			gallery.add_child(HSeparator.new())
			gallery.add_child(Screen.label("Model dice", &"H3"))
			gallery.add_child(Screen.label("Sculpted sets with their own numbers (CC BY 4.0, credits below).", &"Caption", true))
		var preset := DiceSet.preset(id)
		var b := _set_chip(preset, id == DiceSet.DM_DEFAULT_PRESET)
		var pid := id
		b.pressed.connect(func() -> void: load_set(DiceSet.preset(pid), pid))
		if id.begins_with("pack:"):
			var info := DicePackLibrary.set_info(id.substr(5))
			b.tooltip_text = "%s, from \"%s\" by %s" % [String(preset.get("name", "")), String(info.get("title", "")), String(info.get("author", ""))]
		gallery.add_child(b)
		_gallery_buttons[id] = b
	col.add_child(HSeparator.new())
	col.add_child(_build_credits())
	return panel


func _build_centre() -> Control:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var head := HBoxContainer.new()
	set_title = Screen.label("", &"H2")
	set_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	set_title.clip_text = true
	head.add_child(set_title)
	col.add_child(head)
	preview_box = SubViewportContainer.new()
	preview_box.stretch = true
	preview_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_box.custom_minimum_size = Vector2(380, 300)
	col.add_child(preview_box)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	viewport.size = Vector2i(800, 600)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	preview_box.add_child(viewport)
	stage = DiceStage.new()
	stage.name = "Stage"
	viewport.add_child(stage)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	row.add_child(Screen.label("Look at", &"Muted"))
	die_picker = OptionButton.new()
	for k: String in KIND_LABELS:
		die_picker.add_item(String(KIND_LABELS[k]))
	die_picker.custom_minimum_size.y = UiTokens.TARGET_MIN
	die_picker.item_selected.connect(func(_i: int) -> void: _refresh_preview())
	row.add_child(die_picker)
	roll_button = Screen.button("Roll test", &"", roll_test)
	roll_button.tooltip_text = "Throw the whole set into the tray. Just a preview: real rolls come from the DM's table."
	row.add_child(roll_button)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	row.add_child(Screen.button("Randomize", &"FlatButton", func() -> void: randomize_set()))
	col.add_child(row)
	status_label = Screen.label("Pick a set on the left, then make it yours on the right.", &"Caption", true)
	col.add_child(status_label)
	return col


func _build_right() -> Control:
	var scroll := ScrollContainer.new()
	editor_scroll = scroll
	scroll.custom_minimum_size.x = 370
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", UiTokens.SPACE_3)
	scroll.add_child(col)

	var save := Screen.card("Your set")
	col.add_child(Screen.panel_of(save))
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Name your dice"
	name_edit.max_length = 40
	name_edit.custom_minimum_size.y = UiTokens.TARGET_MIN
	name_edit.text_changed.connect(func(t: String) -> void:
		if not _syncing and not t.strip_edges().is_empty():
			current["name"] = t.strip_edges().left(40)
			set_title.text = String(current["name"]))
	save.add_child(name_edit)
	var save_row := HBoxContainer.new()
	save_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	save_row.add_child(Screen.button("Save", &"", func() -> void: save_current()))
	save_row.add_child(Screen.button("Reset", &"FlatButton", reset_to_preset))
	save_row.add_child(Screen.button("Delete", &"DangerButton", delete_current))
	save.add_child(save_row)

	var look := Screen.card("Look")
	col.add_child(Screen.panel_of(look))
	var target_row := HBoxContainer.new()
	target_row.add_child(_row_label("Editing"))
	target_picker = OptionButton.new()
	target_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for k: String in KIND_LABELS:
		target_picker.add_item(String(KIND_LABELS[k]))
	target_picker.tooltip_text = "Change the whole set, or give one die type its own look (a special d20)."
	target_picker.item_selected.connect(func(i: int) -> void: set_target(String(KIND_LABELS.keys()[i])))
	target_row.add_child(target_picker)
	look.add_child(target_row)
	clear_override_button = Screen.button("Use the set's look for this die", &"FlatButton", clear_override)
	look.add_child(clear_override_button)
	model_note = Screen.label("These dice use the model's own numbers. Dice the model doesn't have (the d100 tens die, and the d4 in some packs) use matching procedural dice.", &"Caption", true)
	look.add_child(model_note)
	var skins := DiceSet.skins()
	_option(look, "material", "Material", _labels(skins.get("materials", {})))
	_option(look, "pattern", "Pattern", _labels(skins.get("patterns", {})))
	_slider(look, "pattern_scale", "Pattern size", 0.25, 4.0, 0.05)
	_color(look, "primary", "Main colour")
	_color(look, "secondary", "Second colour")
	_color(look, "tint", "Tint")
	_option(look, "finish", "Finish", _labels(skins.get("finishes", {})))
	_slider(look, "metallic", "Metallic", 0.0, 1.0, 0.01)
	_slider(look, "roughness", "Roughness", 0.0, 1.0, 0.01)
	_slider(look, "glow", "Glow", 0.0, 8.0, 0.1)
	_color(look, "glow_color", "Glow colour")

	var numbers := Screen.card("Numbers")
	numbers_card = Screen.panel_of(numbers)
	col.add_child(numbers_card)
	_color(numbers, "ink", "Colour")
	_option(numbers, "font", "Font", _labels(skins.get("fonts", {})))
	_option(numbers, "numbers", "Style", _labels(skins.get("numbers", {})))

	var shape := Screen.card("Shape")
	col.add_child(Screen.panel_of(shape))
	_slider(shape, "rounding", "Edges", 0.0, 1.0, 0.05, "Sharp", "Rounded")
	_slider(shape, "size", "Size", 0.7, 1.5, 0.05)

	var fx := Screen.card("Effects and sound")
	col.add_child(Screen.panel_of(fx))
	fx.add_child(Screen.label("For the whole set.", &"Caption"))
	var effects: Dictionary = skins.get("effects", {})
	_option(fx, "trail", "Roll trail", _labels(effects.get("trail", {})))
	_option(fx, "landing", "Landing", _labels(effects.get("landing", {})))
	_option(fx, "crit", "Natural 20", _labels(effects.get("crit", {})))
	_option(fx, "fumble", "Natural 1", _labels(effects.get("fumble", {})))
	_option(fx, "sound", "Sound", _labels(skins.get("sounds", {})))

	var share := Screen.card("Share")
	col.add_child(Screen.panel_of(share))
	share.add_child(Screen.label("Send your set to a friend as a short code.", &"Caption", true))
	var share_row := HBoxContainer.new()
	share_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	share_row.add_child(Screen.button("Copy code", &"", _copy_code))
	share_row.add_child(Screen.button("Import code", &"FlatButton", func() -> void: show_import(not import_panel.visible)))
	share.add_child(share_row)
	code_view = TextEdit.new()
	code_view.editable = false
	code_view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	code_view.custom_minimum_size.y = 70
	code_view.theme_type_variation = &""
	code_view.visible = false
	share.add_child(code_view)
	import_panel = VBoxContainer.new()
	import_panel.visible = false
	share.add_child(import_panel)
	import_box = TextEdit.new()
	import_box.placeholder_text = "Paste a code that starts with LDS1:"
	import_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	import_box.custom_minimum_size.y = 70
	import_panel.add_child(import_box)
	var import_row := HBoxContainer.new()
	import_row.add_child(Screen.button("Import", &"PrimaryButton", func() -> void: import_code(import_box.text)))
	import_row.add_child(Screen.button("Cancel", &"FlatButton", func() -> void: show_import(false)))
	import_panel.add_child(import_row)
	import_error = Screen.label("", &"", true)
	import_error.add_theme_color_override("font_color", UiTokens.DANGER)
	import_error.visible = false
	import_error.mouse_filter = Control.MOUSE_FILTER_PASS  # so the technical detail shows on hover
	import_panel.add_child(import_error)

	var table := Screen.card("Table")
	col.add_child(Screen.panel_of(table))
	var lining := HBoxContainer.new()
	lining.add_child(_row_label("Tray lining"))
	tray_surface = OptionButton.new()
	tray_surface.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var surfaces: Dictionary = skins.get("tray_surfaces", {"felt": "Felt"})
	for k: String in surfaces:
		tray_surface.add_item(String(surfaces[k]))
		tray_surface.set_item_metadata(tray_surface.item_count - 1, k)
	tray_surface.item_selected.connect(func(_i: int) -> void: _tray_changed())
	lining.add_child(tray_surface)
	tray_color = ColorPickerButton.new()
	tray_color.edit_alpha = false
	tray_color.custom_minimum_size = Vector2(48, UiTokens.TARGET_MIN)
	tray_color.color_changed.connect(func(_c: Color) -> void: _tray_changed())
	lining.add_child(tray_color)
	table.add_child(lining)
	others_toggle = CheckButton.new()
	others_toggle.text = "Show everyone's dice in my set"
	others_toggle.tooltip_text = "Other people's rolls look like your dice on your screen. Their results don't change."
	others_toggle.toggled.connect(func(on: bool) -> void:
		if not _syncing:
			set_show_others(on))
	table.add_child(others_toggle)
	uniform_toggle = CheckButton.new()
	uniform_toggle.text = "Uniform dice for everyone"
	uniform_toggle.tooltip_text = "DM table rule, for streaming: every roll at the table uses this set."
	uniform_toggle.toggled.connect(func(on: bool) -> void:
		if not _syncing:
			set_uniform_dice(on))
	table.add_child(uniform_toggle)
	table.add_child(Screen.label("DM table rule: every roll at the table uses the set shown here (good for streaming).", &"Caption", true))
	return scroll


func _build_credits() -> Control:
	var col := VBoxContainer.new()
	col.add_child(Screen.label("Model credits", &"H3"))
	var text := RichTextLabel.new()
	text.bbcode_enabled = true
	text.fit_content = true
	text.scroll_active = false
	text.custom_minimum_size.x = 200
	text.add_theme_font_size_override("normal_font_size", UiTokens.SIZE_CAPTION)
	var lines: Array[String] = []
	for c: Dictionary in DicePackLibrary.credits():
		lines.append("[b]%s[/b] by %s\n[url=%s]Sketchfab page[/url] · [url=%s]%s[/url]" % [String(c["title"]), String(c["author"]), String(c["source"]), String(c.get("license_url", "https://creativecommons.org/licenses/by/4.0/")), String(c["license"]).replace("CC-BY-4.0", "CC BY 4.0")])
	text.text = "\n\n".join(lines) if not lines.is_empty() else "No model packs installed."
	text.meta_clicked.connect(func(meta: Variant) -> void:
		var url := String(meta)
		if url.begins_with("https://"):
			OS.shell_open(url))
	col.add_child(text)
	return col


# ------------------------------------------------------------------------------------------------ controls

func _row(parent: Control, key: String, label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	row.add_child(_row_label(label_text))
	parent.add_child(row)
	_rows[key] = row
	return row


func _row_label(text: String) -> Label:
	var l := Screen.label(text, &"Muted")
	l.custom_minimum_size.x = 110
	return l


func _option(parent: Control, key: String, label_text: String, items: Array) -> void:
	var row := _row(parent, key, label_text)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.custom_minimum_size.y = 36
	for pair: Array in items:
		opt.add_item(String(pair[1]))
		opt.set_item_metadata(opt.item_count - 1, String(pair[0]))
	opt.item_selected.connect(func(i: int) -> void:
		if not _syncing:
			set_value(key, String(opt.get_item_metadata(i))))
	row.add_child(opt)
	_controls[key] = opt


func _color(parent: Control, key: String, label_text: String) -> void:
	var row := _row(parent, key, label_text)
	var pick := ColorPickerButton.new()
	pick.edit_alpha = false
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.custom_minimum_size.y = 32
	pick.color_changed.connect(func(c: Color) -> void:
		if not _syncing:
			set_value(key, "#" + c.to_html(false)))
	row.add_child(pick)
	_controls[key] = pick


func _slider(parent: Control, key: String, label_text: String, lo: float, hi: float, step: float, low_word: String = "", high_word: String = "") -> void:
	var row := _row(parent, key, label_text)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.custom_minimum_size.y = 28
	if not low_word.is_empty():
		s.tooltip_text = "%s ← → %s" % [low_word, high_word]
	var value := Screen.label("", &"Caption")
	value.custom_minimum_size.x = 38
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s.value_changed.connect(func(v: float) -> void:
		value.text = _fmt(v, step)
		if not _syncing:
			set_value(key, snappedf(v, step)))
	row.add_child(s)
	row.add_child(value)
	_controls[key] = s
	_value_labels[key] = value


## The control for a setting (tests drive the screen through these, like a person would).
func control(key: String) -> Control:
	return _controls.get(key) as Control


## Whether a setting's row is showing (model sets hide the procedural-only ones).
func is_control_visible(key: String) -> bool:
	var row: Control = _rows.get(key)
	return row != null and row.visible


func _sync_controls() -> void:
	if not _built or current.is_empty():
		return
	_syncing = true
	var style := DiceSet.style_for(current, target) if target != "all" else DiceSet.style_for(current, "")
	var effects: Dictionary = current.get("effects", {})
	for key: String in _controls:
		var c: Control = _controls[key]
		var v: Variant
		if EFFECT_KEYS.has(key):
			v = effects.get(key, "none")
		elif key == "sound":
			v = current.get("sound", "stone")
		else:
			v = style.get(key)
		if c is OptionButton:
			var opt := c as OptionButton
			for i in range(opt.item_count):
				if String(opt.get_item_metadata(i)) == String(v):
					opt.select(i)
		elif c is ColorPickerButton:
			(c as ColorPickerButton).color = DiceStyle.color(style, key)
		elif c is HSlider:
			(c as HSlider).value = float(v)
			(_value_labels[key] as Label).text = _fmt(float(v), (c as HSlider).step)
	var model := is_model_set()
	for key: String in _rows:
		(_rows[key] as Control).visible = not ((model and PROCEDURAL_ONLY.has(key)) or (not model and MODEL_ONLY.has(key)))
	numbers_card.visible = not model
	model_note.visible = model
	clear_override_button.visible = target != "all" and (current.get("overrides", {}) as Dictionary).has(target)
	name_edit.text = String(current.get("name", ""))
	set_title.text = String(current.get("name", ""))
	if is_model_set():
		var info := DicePackLibrary.set_info(String(current["model"]))
		set_title.tooltip_text = "Model dice: \"%s\" by %s (CC BY 4.0)" % [String(info.get("title", "")), String(info.get("author", ""))]
	else:
		set_title.tooltip_text = ""
	_syncing = false


## Where a style edit goes: the set's style, or the edited die type's overrides.
func _style_target() -> Dictionary:
	if target == "all":
		return current["style"]
	var overrides: Dictionary = current["overrides"]
	if not overrides.has(target):
		overrides[target] = {}
	return overrides[target]


func _apply_prefs_to_ui() -> void:
	_syncing = true
	var tray: Dictionary = prefs.get("tray", {})
	for i in range(tray_surface.item_count):
		if String(tray_surface.get_item_metadata(i)) == String(tray.get("surface", "felt")):
			tray_surface.select(i)
	tray_color.color = DiceStyle.color(tray, "color")
	others_toggle.button_pressed = bool(prefs.get("show_others_in_my_set", false))
	uniform_toggle.button_pressed = bool(prefs.get("uniform_dice", false))
	_syncing = false
	if stage != null and stage.tray != null:
		stage.tray.set_tray_style(tray)


func _tray_changed() -> void:
	if _syncing:
		return
	var i := tray_surface.selected
	set_tray_style(String(tray_surface.get_item_metadata(i)) if i >= 0 else "felt", tray_color.color)


func _rebuild_my_sets() -> void:
	if my_sets == null:
		return
	for c: Node in my_sets.get_children():
		c.queue_free()
	for id: String in _gallery_buttons.keys():
		if id.begins_with("user:"):
			_gallery_buttons.erase(id)
	var sets := list_sets()
	if sets.is_empty():
		my_sets.add_child(Screen.label("Sets you save show up here.", &"Caption", true))
	for s: Dictionary in sets:
		var b := _set_chip(s, false)
		var saved := s
		b.pressed.connect(func() -> void: load_set(saved, "user:" + String(saved["name"])))
		my_sets.add_child(b)
		_gallery_buttons["user:" + String(s["name"])] = b


func _set_chip(dice_set: Dictionary, dm: bool) -> Button:
	var b := Button.new()
	var set_name := String(dice_set.get("name", "Dice"))
	b.text = set_name + ("  ·  DM" if dm and not set_name.contains("DM") else "")
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.toggle_mode = true
	b.button_group = _group
	b.custom_minimum_size.y = 34
	b.clip_text = true
	b.icon = _swatch(dice_set)
	b.expand_icon = false
	if dm:
		b.tooltip_text = "The DM's dice by default: glowing flame numbers."
	return b


func _highlight_gallery() -> void:
	for id: String in _gallery_buttons:
		var b: Button = _gallery_buttons[id]
		if is_instance_valid(b):
			b.set_pressed_no_signal(id == base_id)
			if id == base_id and gallery_scroll != null and b.is_inside_tree():
				gallery_scroll.ensure_control_visible.call_deferred(b)


## A small round chip in the set's two main colours (and its number ink as a dot).
static func _swatch(dice_set: Dictionary) -> Texture2D:
	var style := DiceSet.style_for(dice_set, "")
	var a := DiceStyle.color(style, "primary")
	var b := DiceStyle.color(style, "secondary")
	var ink := DiceStyle.color(style, "ink")
	var n := 22
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	for y in range(n):
		for x in range(n):
			var p := Vector2(x + 0.5, y + 0.5) - Vector2(n, n) * 0.5
			var d := p.length() / (n * 0.5)
			if d > 1.0:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			var t := clampf((p.x + p.y) / n + 0.5, 0.0, 1.0)
			var c := a.lerp(b, smoothstep(0.35, 0.75, t))
			if p.length() < n * 0.16:
				c = ink
			var edge := clampf((1.0 - d) * n * 0.5, 0.0, 1.0)
			img.set_pixel(x, y, Color(c.r, c.g, c.b, edge))
	return ImageTexture.create_from_image(img)


static func _labels(d: Variant) -> Array:
	var out: Array = []
	if d is Dictionary:
		var dict: Dictionary = d
		for k: Variant in dict:
			var v: Variant = dict[k]
			var text := String((v as Dictionary).get("label", k)) if v is Dictionary else String(v)
			out.append([String(k), text])
	return out


static func _fmt(v: float, step: float) -> String:
	return str(int(round(v * 100.0))) + "%" if step < 0.02 else ("%.2f" % v if step < 0.1 else "%.1f" % v)


func _status(text: String) -> void:
	if status_label != null:
		status_label.text = text


## The preview's seven dice as a tight two-row group (four behind, three in front), so the turntable can come
## close. Only positions change: each die keeps the face it shows and its height on the felt.
func _arrange_cluster() -> void:
	var spots: Array[Vector2] = [Vector2(-1.17, -0.42), Vector2(-0.39, -0.42), Vector2(0.39, -0.42), Vector2(1.17, -0.42),
		Vector2(-0.78, 0.42), Vector2(0.0, 0.42), Vector2(0.78, 0.42)]
	var dice := stage.tray.dice
	for i in range(mini(dice.size(), spots.size())):
		var t := dice[i].global_transform
		t.origin = Vector3(spots[i].x, t.origin.y, spots[i].y)
		dice[i].global_transform = t


func _reveal(c: Control) -> void:
	if editor_scroll != null and c.is_inside_tree() and c.is_visible_in_tree():
		editor_scroll.ensure_control_visible(c)
