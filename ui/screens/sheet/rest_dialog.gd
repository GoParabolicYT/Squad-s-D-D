class_name RestDialog
extends Modal
## Short and long rests (Phase 5.9). A short rest lets you roll hit dice one at a time (through the dice
## hook) before finishing; a long rest restores everything. The DM can rest the whole party at once, and
## undo it if the rest is interrupted.

var link: SheetLink
var id := ""
var _kind := "short_rest"
var _rolls: Array = []
var _dice_box: VBoxContainer
var _whole_party: CheckBox
## Hit dice still being rolled on the DM's table (a player's rolls): "Finish the rest" waits for them.
var _rolling: Array[int] = []
var _ok: Button


func setup(l: SheetLink, character_id: String, kind: String = "") -> void:
	link = l
	id = character_id
	_kind = kind if kind in ["short_rest", "long_rest"] else "short_rest"
	var rec := link.record(id)
	set_title("Rest: %s" % CharacterOps.name_of(rec))
	set_message("A short rest takes an hour: spend hit dice to heal, and short-rest features come back. A long rest takes eight hours: full HP, spell slots, and half your hit dice back.")
	var seg := SegmentedControl.new([{"value": "short_rest", "label": "Short rest"}, {"value": "long_rest", "label": "Long rest"}])
	seg.set_value(_kind, false)
	seg.selected.connect(func(v: Variant) -> void:
		_kind = String(v)
		_refresh())
	body.add_child(seg)
	_dice_box = SheetKit.vbox(UiTokens.SPACE_1)
	body.add_child(_dice_box)
	if link.is_dm():
		_whole_party = CheckBox.new()
		_whole_party.text = "The whole party rests (everyone ready to play)"
		body.add_child(_whole_party)
	add_button("Cancel", false)
	var ok := Button.new()  # not add_button: this one closes only when the command goes through
	ok.text = "Finish the rest"
	ok.theme_type_variation = &"PrimaryButton"
	ok.custom_minimum_size = Vector2(140, UiTokens.TARGET_MIN)
	ok.pressed.connect(_confirm)
	buttons.add_child(ok)
	_ok = ok
	_refresh()


func _refresh() -> void:
	for c in _dice_box.get_children():
		c.queue_free()
	if _ok != null:
		_ok.disabled = not _rolling.is_empty()
		_ok.tooltip_text = "Wait for the dice on the DM's table." if not _rolling.is_empty() else "Finish the rest: heal what you rolled, and features come back."
	if _kind != "short_rest":
		_dice_box.add_child(SheetKit.label("Everything comes back. If the rest is interrupted, the DM can undo it.", &"Caption", true))
		return
	var rec := link.record(id)
	var d := RulesAdapter.derive(rec["sheet"])
	var dice := CharacterData.hit_dice(rec["sheet"], RulesAdapter.class_defs(rec["sheet"]))
	var con := int(((d.get("abilities", {}) as Dictionary).get("con", {}) as Dictionary).get("mod", 0))
	_dice_box.add_child(SheetKit.label("HP %d / %d" % [CharacterOps.hp_current(rec, d), CharacterOps.hp_max(d)], &"Muted"))
	for die: Variant in dice:
		var info: Dictionary = dice[die]
		var spent_now := _rolls.filter(func(x: Variant) -> bool: return int((x as Dictionary)["die"]) == int(die)).size()
		var left := int(info["total"]) - int(info["spent"]) - spent_now - _rolling.count(int(die))
		var row := SheetKit.hbox()
		row.add_child(SheetKit.label("d%s: %d left" % [die, left]))
		var die_n := int(die)
		var b := SheetKit.button("Roll a d%d %+d" % [die_n, con], func() -> void: _roll(die_n))
		b.disabled = left <= 0
		b.tooltip_text = "Roll one hit die: you heal the roll plus your Constitution modifier when you finish." if left > 0 else "No hit dice of this size left: a long rest brings half of them back."
		row.add_child(b)
		_dice_box.add_child(row)
	if not _rolling.is_empty():
		_dice_box.add_child(SheetKit.label("Rolling on the DM's table…", &"Muted"))
	if not _rolls.is_empty():
		var total := 0
		for r: Variant in _rolls:
			total += maxi(0, int((r as Dictionary)["roll"]) + con)
		_dice_box.add_child(SheetKit.label("Rolled: %s → +%d HP when you finish" % [", ".join(PackedStringArray(_rolls.map(func(x: Variant) -> String: return str((x as Dictionary)["roll"])))), total], &"Muted"))


## The die counts when its result is known: at once, or when the DM's PC answers a player's roll. "Finish
## the rest" waits for rolls still on the DM's table.
func _roll(die: int) -> void:
	_rolling.append(die)
	link.roll_then({"kind": "hit_die", "label": "Hit die (d%d)" % die, "formula": "1d%d" % die, "mode": "normal", "character": id, "stat": "hit_die"},
		func(r: Dictionary) -> void: _rolled(die, r))
	_refresh()


func _rolled(die: int, r: Dictionary) -> void:
	_rolling.erase(die)
	var kept: Array = r.get("kept", [])
	_rolls.append({"die": die, "roll": int(kept[0]) if not kept.is_empty() else int(r.get("total", 0))})
	if is_inside_tree():
		_refresh()


func _confirm() -> void:
	var r: Result
	if _whole_party != null and _whole_party.button_pressed:
		r = link.send(CharacterModule.GROUP_REST, {"kind": _kind})
	else:
		r = link.send(CharacterModule.REST, {"id": id, "kind": _kind, "hit_dice": _rolls})
	if r.ok:
		Bus.toast("Rested.", Bus.SUCCESS)
		close(true)
