class_name XpAwardDialog
extends Modal
## The DM awards XP: an amount (typed or from quick steps), a reason that goes in every hero's award
## history, who gets it (selected heroes, or all), and whether each gets the amount or it's shared out. The
## preview shows every hero's XP before and after, and who reaches a new level. One command
## (character.xp.award through SheetCore), so one Undo takes it all back.
##
##   var dlg := XpAwardDialog.new()
##   dlg.setup(link, ["chr_a", "chr_b"])     # empty: everyone ticked
##   dlg.open()

const STEPS := [25, 50, 100, 250, 500, 1000]
const REASONS := ["Combat", "Quest milestone", "Clever idea", "Roleplaying", "Discovery"]

var link: SheetLink
var amount: LineEdit
var reason: LineEdit
var split_even: CheckButton
var award_button: Button
var _checks: Dictionary = {}  # id -> CheckBox
var _rows: Dictionary = {}    # id -> Label (the preview)
var _heroes: Array[Dictionary] = []


func setup(l: SheetLink, preselect: Array[String] = []) -> void:
	link = l
	set_title("Award experience")
	set_message("XP goes into each hero's award history with your reason. Everyone at the table sees their bar fill.")
	_card.custom_minimum_size.x = 620
	_heroes = SheetCore.party(link, 6)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", UiTokens.SPACE_2)
	body.add_child(top)
	var acol := VBoxContainer.new()
	acol.add_theme_constant_override("separation", 2)
	acol.add_child(SheetStyle.banner("XP"))
	amount = LineEdit.new()
	amount.text = "100"
	amount.custom_minimum_size = Vector2(110, UiTokens.TARGET_MIN)
	amount.alignment = HORIZONTAL_ALIGNMENT_CENTER
	amount.add_theme_font_override("font", UiTokens.heading_font())
	amount.add_theme_font_size_override("font_size", UiTokens.SIZE_H3)
	amount.select_all_on_focus = true
	amount.tooltip_text = "A number, or a sum such as =450+200. A negative amount takes XP away."
	amount.text_changed.connect(func(_t: String) -> void: _preview())
	acol.add_child(amount)
	top.add_child(acol)
	var rcol := VBoxContainer.new()
	rcol.add_theme_constant_override("separation", 2)
	rcol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rcol.add_child(SheetStyle.banner("Why"))
	reason = LineEdit.new()
	reason.placeholder_text = "e.g. Drove off the ghouls at the crossing"
	reason.custom_minimum_size.y = UiTokens.TARGET_MIN
	reason.max_length = 120
	reason.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rcol.add_child(reason)
	top.add_child(rcol)
	var steps := HFlowContainer.new()
	steps.add_theme_constant_override("h_separation", 4)
	steps.add_theme_constant_override("v_separation", 4)
	for n: int in STEPS:
		var b := Button.new()
		b.text = "+%d" % n
		b.tooltip_text = "Add %d to the amount" % n
		SheetStyle.quiet_button(b)
		b.custom_minimum_size.y = 28
		b.pressed.connect(func() -> void:
			amount.text = str(maxi(0, value()) + n if value() > 0 else n)
			_preview())
		steps.add_child(b)
	var clear := Button.new()
	clear.text = "Clear"
	SheetStyle.quiet_button(clear)
	clear.custom_minimum_size.y = 28
	clear.pressed.connect(func() -> void:
		amount.text = "0"
		_preview())
	steps.add_child(clear)
	for r: String in REASONS:
		var rb := Button.new()
		rb.text = r
		SheetStyle.quiet_button(rb, UiTokens.PLAYER)
		rb.custom_minimum_size.y = 28
		rb.pressed.connect(func() -> void: reason.text = r)
		steps.add_child(rb)
	body.add_child(steps)
	var who_head := HBoxContainer.new()
	who_head.add_child(SheetStyle.banner("Who"))
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who_head.add_child(sp)
	var all := Button.new()
	all.text = "Everyone"
	SheetStyle.quiet_button(all)
	all.pressed.connect(func() -> void: _tick_all(true))
	who_head.add_child(all)
	var none := Button.new()
	none.text = "Nobody"
	SheetStyle.quiet_button(none)
	none.pressed.connect(func() -> void: _tick_all(false))
	who_head.add_child(none)
	body.add_child(who_head)
	var list := PanelContainer.new()
	list.add_theme_stylebox_override("panel", SheetStyle.well(UiTokens.RADIUS_M, UiTokens.SPACE_3, UiTokens.SPACE_2))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 2)
	list.add_child(grid)
	body.add_child(list)
	for r: Dictionary in _heroes:
		var cid := String(r["id"])
		var cb := CheckBox.new()
		cb.text = CharacterOps.name_of(r)
		cb.button_pressed = preselect.is_empty() or preselect.has(cid)
		cb.toggled.connect(func(_on: bool) -> void: _preview())
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(cb)
		var lvl := SheetStyle.label("Level %d" % maxi(1, CharacterData.total_level(r["sheet"])), UiTokens.SIZE_CAPTION, SheetStyle.faint())
		grid.add_child(lvl)
		var pv := SheetStyle.label("", UiTokens.SIZE_SMALL, SheetStyle.muted())
		pv.custom_minimum_size.x = 230
		pv.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(pv)
		_checks[cid] = cb
		_rows[cid] = pv
	if _heroes.is_empty():
		grid.add_child(SheetStyle.label("No heroes at the table yet.", UiTokens.SIZE_SMALL, SheetStyle.faint()))
	split_even = CheckButton.new()
	split_even.text = "Share it out (the amount is split between them)"
	split_even.tooltip_text = "Off: each hero gets the amount. On: the amount is divided evenly, rounding down (encounter XP is usually shared)."
	split_even.toggled.connect(func(_on: bool) -> void: _preview())
	body.add_child(split_even)
	add_button("Cancel", false)
	award_button = Button.new()  # closes only when the award goes through
	award_button.theme_type_variation = &"PrimaryButton"
	award_button.custom_minimum_size = Vector2(170, UiTokens.TARGET_MIN)
	award_button.pressed.connect(confirm)
	buttons.add_child(award_button)
	_preview()


## The amount typed (0 when it isn't a number).
func value() -> int:
	var n: Variant = SheetValue._parse(amount.text)
	return int(n) if n != null else 0


func chosen() -> Array[String]:
	var out: Array[String] = []
	for r: Dictionary in _heroes:
		var cid := String(r["id"])
		if (_checks[cid] as CheckBox).button_pressed:
			out.append(cid)
	return out


func _tick_all(on: bool) -> void:
	for cid: Variant in _checks:
		(_checks[cid] as CheckBox).button_pressed = on
	_preview()


func _preview() -> void:
	var ids := chosen()
	var n := value()
	var split := "even" if split_even != null and split_even.button_pressed else "each"
	var shares := SheetCore.shares(ids, n, split)
	for r: Dictionary in _heroes:
		var cid := String(r["id"])
		var pv: Label = _rows[cid]
		var now := int(CharacterData.read(r, "sheet/xp", 0))
		var lvl := maxi(1, CharacterData.total_level(r["sheet"]))
		if not shares.has(cid):
			pv.text = "%s XP" % SheetCore.grouped(now)
			pv.add_theme_color_override("font_color", SheetStyle.faint())
			continue
		var after := maxi(0, now + int(shares[cid]))
		var t := SheetCore.xp_track(after, lvl)
		var up := bool(t["ready"]) and not bool(SheetCore.xp_track(now, lvl)["ready"])
		pv.text = "%s → %s XP%s" % [SheetCore.grouped(now), SheetCore.grouped(after), ("   Level %d!" % (lvl + 1)) if up else ""]
		pv.add_theme_color_override("font_color", SheetStyle.gold_bright() if up else SheetStyle.text())
	if award_button != null:
		var each := int(shares.values()[0]) if not shares.is_empty() else 0
		award_button.disabled = ids.is_empty() or n == 0
		if n < 0:
			award_button.text = "Take %d XP" % absi(each)
		elif split == "even" and ids.size() > 1:
			award_button.text = "Award %d XP (%d each)" % [n, each]
		else:
			award_button.text = "Award %d XP" % each


func confirm() -> void:
	var ids := chosen()
	var split := "even" if split_even.button_pressed else "each"
	var r := SheetCore.award_xp(link, ids, value(), reason.text, split)
	if r.ok:
		var names: Array[String] = []
		for cid: String in ids:
			names.append(CharacterOps.name_of(link.record(cid)))
		Bus.toast("Awarded XP to %s." % ", ".join(names), Bus.SUCCESS, "Undo", link.undo)
		close(true)
