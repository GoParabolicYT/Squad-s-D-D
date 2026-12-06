extends Node
## Dice tray demo (Phase 6.3): common rolls through the host's fair dice, thrown in 3D, with the result card,
## breakdown and fairness receipt.
##
##   Godot --path <repo> res://game/dice/dice_tray_demo.tscn
##   ... -- --render <absolute folder>     writes screenshots of several rolls and a gallery of dice sets
##   ... -- --fast                         starts with Fast dice on

const ROLLS: Array[String] = ["d20", "Attack, advantage", "Stealth, both", "Ability scores 4d6kh3", "Fireball 8d6", "Smite + radiant", "Percentile d100", "Bless save", "Great Weapon 2d6r<=2", "Every die"]

var stage: DiceStage
var host := DiceHost.new()
var current_set: Dictionary = {}
var last: RollResult
var ui: Control
var set_picker: OptionButton
var tray_picker: OptionButton
var fast_toggle: CheckButton
var notation_edit: LineEdit
var card_title: Label
var card_total: Label
var card_breakdown: Label
var card_note: Label
var card_receipt: Label
var verify_label: Label
var sound_label: Label
var _impacts := 0
var _preset_ids: PackedStringArray = []


func _ready() -> void:
	stage = DiceStage.new()
	add_child(stage)
	current_set = DiceSet.player_default(0)
	_build_ui()
	stage.tray.impact.connect(_on_impact)
	stage.tray.roll_finished.connect(_on_finished)
	var args := OS.get_cmdline_user_args()
	if args.has("--fast"):
		fast_toggle.button_pressed = true
	var r := args.find("--render")
	if r >= 0 and r + 1 < args.size():
		_render(args[r + 1])
	else:
		stage.tray.show_display(current_set)
		stage.frame_tray()


# ------------------------------------------------------------------------------------------------ rolling

func make_request(roll_name: String) -> RollRequest:
	match roll_name:
		"Attack, advantage":
			var req := RollRequest.new(&"attack", "Longsword attack").add_modifier("Str", 4, "Strength modifier").add_modifier("prof", 3, "Proficiency").add_advantage("Reckless Attack")
			req.dc = 15
			return req
		"Stealth, both":
			return RollRequest.new(&"skill", "Stealth").add_modifier("Dex", 3, "Dexterity modifier").add_modifier("prof", 2, "Proficiency").add_advantage("Pass without Trace").add_disadvantage("Heavy armour")
		"Ability scores 4d6kh3":
			return RollRequest.new(&"custom", "Ability score", "4d6kh3")
		"Fireball 8d6":
			var fb := RollRequest.new(&"damage", "Fireball", "8d6[fire]")
			return fb
		"Smite + radiant":
			return RollRequest.new(&"damage", "Longsword + Divine Smite", "1d8[slashing] + 2d8[radiant]").add_modifier("Str", 4, "Strength modifier")
		"Percentile d100":
			return RollRequest.new(&"custom", "Wild Magic", "1d100")
		"Bless save":
			var save := RollRequest.new(&"save", "Wisdom save").add_modifier("Wis", 1, "Wisdom modifier").add_dice_modifier("Bless", "1d4", "Bless (spell)")
			save.dc = 14
			return save
		"Great Weapon 2d6r<=2":
			return RollRequest.new(&"damage", "Greatsword (Great Weapon Fighting)", "2d6r<=2[slashing]").add_modifier("Str", 4)
		"Every die":
			return RollRequest.new(&"custom", "Every die", "1d4 + 1d6 + 1d8 + 1d10 + 1d12 + 1d20 + 1d100")
	return RollRequest.new(&"check", "d20", "1d20")


func roll(req: RollRequest) -> void:
	var r := host.roll_now(req, "demo-click-%d" % Time.get_ticks_msec())
	if not r.ok:
		_show_error(r.message)
		return
	_show_result(r.value)


func roll_text(text: String) -> void:
	var req := RollRequest.new(&"custom", text, text)
	var checked := req.validate()
	if not checked.ok:
		_show_error(checked.message)
		return
	roll(req)


func _show_result(res: RollResult) -> void:
	last = res
	stage.frame_tray()
	_impacts = 0
	card_title.text = res.request.label if not res.request.label.is_empty() else "Roll"
	card_total.text = "…"
	card_breakdown.text = "Rolling…"
	card_note.text = ""
	verify_label.text = ""
	card_receipt.text = "Promise (SHA-256): %s…\nPublished before the roll; the secret is shown after it." % String(res.receipt.get("commitment", "")).left(24)
	stage.tray.fast_dice = fast_toggle.button_pressed
	stage.tray.roll_result(res, current_set)


func _on_finished(_values: Array) -> void:
	if last == null:
		return
	card_total.text = str(last.total)
	card_breakdown.text = last.breakdown
	var notes: Array[String] = []
	if not last.advantage_note.is_empty():
		notes.append(last.advantage_note)
	if last.crit:
		notes.append("Natural 20!" if last.natural == 20 else "Critical hit (%d)!" % last.natural)
	elif last.fumble:
		notes.append("Natural 1")
	if last.outcome == &"success":
		notes.append("Success against %d (by %d)" % [last.request.dc, last.margin])
	elif last.outcome == &"failure":
		notes.append("Failure against %d (by %d)" % [last.request.dc, -last.margin])
	if not last.damage.is_empty():
		var parts: Array[String] = []
		for kind: String in last.damage:
			parts.append("%d %s" % [int(last.damage[kind]), kind if not kind.is_empty() else "damage"])
		notes.append(", ".join(parts))
	card_note.text = "  ·  ".join(notes)
	card_note.add_theme_color_override("font_color", Color("f2c27a") if last.crit else (Color("e2735f") if last.fumble else Color("aca28c")))
	card_receipt.text = "Promise (SHA-256): %s…\nSecret revealed: %s…  ·  roll #%d" % [String(last.receipt.get("commitment", "")).left(24), String(last.receipt.get("seed", "")).left(16), int(last.receipt.get("nonce", 0))]


func _verify() -> void:
	if last == null:
		verify_label.text = "Roll something first."
		return
	var v := DiceFairness.verify(last.receipt)
	if v.ok:
		verify_label.text = "✓ Fair: the secret matches the promise, and all %d dice recompute exactly." % int((v.value as Dictionary)["dice"])
		verify_label.add_theme_color_override("font_color", Color("86c48f"))
	else:
		verify_label.text = "✗ " + v.message
		verify_label.add_theme_color_override("font_color", Color("e2735f"))


func _show_error(message: String) -> void:
	card_title.text = "Couldn't roll that"
	card_total.text = ""
	card_breakdown.text = message
	card_note.text = ""


func _on_impact(strength: float, _pos: Vector3, sound: String, _in_cup: bool = false) -> void:
	_impacts += 1
	sound_label.text = "Clatter: %d hits, last %.2f (%s)" % [_impacts, strength, sound]


# ------------------------------------------------------------------------------------------------ UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	ui = Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.theme = ThemeFactory.build()
	layer.add_child(ui)

	var left := PanelContainer.new()
	left.theme_type_variation = &"Card"
	left.position = Vector2(20, 20)
	left.custom_minimum_size = Vector2(300, 0)
	ui.add_child(left)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	left.add_child(col)
	col.add_child(_label("Dice tray", &"H2"))
	col.add_child(_label("The host decides every roll; the dice land on it.", &"Caption", true))
	for roll_name: String in ROLLS:
		var b := Button.new()
		b.text = roll_name
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(func() -> void: roll(make_request(roll_name)))
		col.add_child(b)
	var row := HBoxContainer.new()
	notation_edit = LineEdit.new()
	notation_edit.placeholder_text = "2d6[fire] + 1d8"
	notation_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	notation_edit.text_submitted.connect(func(t: String) -> void: roll_text(t))
	row.add_child(notation_edit)
	var go := Button.new()
	go.text = "Roll"
	go.theme_type_variation = &"PrimaryButton"
	go.pressed.connect(func() -> void: roll_text(notation_edit.text))
	row.add_child(go)
	col.add_child(row)
	fast_toggle = CheckButton.new()
	fast_toggle.text = "Fast dice"
	fast_toggle.tooltip_text = "Skip the throw: the dice appear already landed."
	col.add_child(fast_toggle)
	set_picker = OptionButton.new()
	_preset_ids = DiceSet.preset_ids()
	for id: String in _preset_ids:
		set_picker.add_item(String(DiceSet.preset(id).get("name", id)))
	var start := _preset_ids.find(DiceSet.PLAYER_DEFAULTS[0])
	set_picker.select(maxi(start, 0))
	set_picker.item_selected.connect(func(i: int) -> void:
		current_set = DiceSet.preset(_preset_ids[i])
		if not stage.tray.busy:
			stage.tray.show_display(current_set))
	col.add_child(_label("Dice set", &"Muted"))
	col.add_child(set_picker)
	tray_picker = OptionButton.new()
	for t: String in ["Green felt", "Wine velvet", "Navy felt", "Brown leather", "Bare wood"]:
		tray_picker.add_item(t)
	tray_picker.item_selected.connect(_on_tray_picked)
	col.add_child(tray_picker)

	var card := PanelContainer.new()
	card.theme_type_variation = &"Card"
	card.anchor_left = 1.0
	card.anchor_right = 1.0
	card.anchor_top = 1.0
	card.anchor_bottom = 1.0
	card.offset_left = -470
	card.offset_right = -20
	card.offset_top = -330
	card.offset_bottom = -20
	ui.add_child(card)
	var c := VBoxContainer.new()
	c.add_theme_constant_override("separation", 4)
	card.add_child(c)
	card_title = _label("Roll some dice", &"H3")
	c.add_child(card_title)
	card_total = _label("", &"Display")
	card_total.add_theme_font_size_override("font_size", 64)
	c.add_child(card_total)
	card_breakdown = _label("Pick a roll on the left, or type your own.", &"", true)
	c.add_child(card_breakdown)
	card_note = _label("", &"Muted", true)
	c.add_child(card_note)
	c.add_child(HSeparator.new())
	card_receipt = _label("", &"Caption", true)
	c.add_child(card_receipt)
	var vrow := HBoxContainer.new()
	var verify := Button.new()
	verify.text = "Check fairness"
	verify.tooltip_text = "Recompute every die from the revealed secret."
	verify.pressed.connect(_verify)
	vrow.add_child(verify)
	c.add_child(vrow)
	verify_label = _label("", &"Caption", true)
	c.add_child(verify_label)
	sound_label = _label("", &"Caption")
	sound_label.position = Vector2(24, 0)
	sound_label.anchor_top = 1.0
	sound_label.anchor_bottom = 1.0
	sound_label.offset_top = -34
	ui.add_child(sound_label)


func _on_tray_picked(i: int) -> void:
	var styles := [{"surface": "felt", "color": "#1d3b2c"}, {"surface": "velvet", "color": "#4a1426"}, {"surface": "felt", "color": "#18233f"}, {"surface": "leather", "color": "#5a3520"}, {"surface": "wood", "color": "#7a5232"}]
	stage.tray.set_tray_style(styles[i])


func _label(text: String, variation: StringName = &"", wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 260
	return l


# ------------------------------------------------------------------------------------------------ screenshots

func _render(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	await _frames(20)
	var shots := [
		["01_attack_advantage", "Attack, advantage", "ivory_scholar"],
		["02_fireball", "Fireball 8d6", "wizards_ember"],
		["03_every_die", "Every die", "midnight_galaxy"],
		["04_ability_scores", "Ability scores 4d6kh3", "dragons_hoard"],
		["05_smite", "Smite + radiant", "frost_crystal"],
		["06_dm_emberfire", "Every die", DiceSet.DM_DEFAULT_PRESET],
	]
	for shot: Array in shots:
		current_set = DiceSet.preset(String(shot[2]))
		roll(make_request(String(shot[1])))
		await stage.tray.roll_finished
		await _frames(30)
		await _save(folder, String(shot[0]))
	# A genuine crit from the host (rolled until one comes up), caught mid-flourish.
	current_set = DiceSet.preset("obsidian_kintsugi")
	for i in range(400):
		var req := make_request("Attack, advantage")
		var r := host.roll_now(req)
		if r.ok and (r.value as RollResult).crit:
			_show_result(r.value)
			break
	await stage.tray.roll_finished
	await _frames(14)
	await _save(folder, "07_crit_flourish")
	# Gallery: every preset at rest, close up.
	stage.frame_closeup()
	var n := 0
	for id: String in DiceSet.preset_ids():
		current_set = DiceSet.preset(id)
		stage.tray.show_display(current_set)
		card_title.text = String(current_set.get("name", id))
		card_total.text = ""
		card_breakdown.text = _describe_set(current_set)
		card_note.text = ""
		card_receipt.text = ""
		verify_label.text = ""
		await _frames(8)
		n += 1
		await _save(folder, "set_%02d_%s" % [n, id.replace("pack:", "").replace("/", "_")])
	get_tree().quit()


func _describe_set(s: Dictionary) -> String:
	var style: Dictionary = s.get("style", {})
	if not String(s.get("model", "")).is_empty():
		var info := DicePackLibrary.set_info(String(s["model"]))
		return "Model set by %s (CC BY 4.0)" % String(info.get("author", "?"))
	return "%s · %s · %s numbers" % [String(style.get("material", "")), String(style.get("pattern", "")), String(style.get("numbers", ""))]


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _save(folder: String, file: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(folder.path_join(file + ".png"))
	print("saved ", file)
