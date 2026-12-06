class_name LevelUpDialog
extends Modal
## The level-up wizard (Phase 5.8): pick the class (or multiclass), see exactly what's new, choose hit
## points by the DM's rule (average or a roll through the dice hook), subclass, Ability Score Improvement or
## feat, and feature options. Sends one character.level_up.

var link: SheetLink
var id := ""
var _class_pick: OptionButton
var _plan_box: VBoxContainer
var _choices: Dictionary = {}
var _plan: Dictionary = {}
var _ok: Button
var _avg_b: Button
var _roll_b: Button
var _hp_note: Label
## True while the hit-point roll is on the DM's table (a player's roll): "Level up" waits for it.
var _hp_rolling := false


func setup(l: SheetLink, character_id: String) -> void:
	link = l
	id = character_id
	var rec := link.record(id)
	set_title("Level up %s" % CharacterOps.name_of(rec))
	var xp := int(CharacterData.read(rec, "sheet/xp", 0))
	var lvl := CharacterData.total_level(rec["sheet"])
	set_message("Level %d → %d. XP %d (level %d needs %d)." % [lvl, lvl + 1, xp, lvl + 1, CharacterData.xp_for_level(lvl + 1)])
	_card_width(560)
	_class_pick = OptionButton.new()
	var mine: Array[String] = []
	for cv: Variant in CharacterData.read(rec, "sheet/classes", []):
		var cid := String((cv as Dictionary).get("id", ""))
		mine.append(cid)
		_class_pick.add_item("%s %d → %d" % [RulesAdapter.name_of("class", cid), int((cv as Dictionary).get("level", 1)), int((cv as Dictionary).get("level", 1)) + 1])
		_class_pick.set_item_metadata(_class_pick.item_count - 1, cid)
	for e: Dictionary in RulesAdapter.entries("class"):
		if not mine.has(String(e["id"])):
			_class_pick.add_item("Multiclass: %s 1" % e.get("name", ""))
			_class_pick.set_item_metadata(_class_pick.item_count - 1, String(e["id"]))
	_class_pick.item_selected.connect(func(_i: int) -> void: _show_plan())
	body.add_child(_class_pick)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(520, 320)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_plan_box = SheetKit.vbox(UiTokens.SPACE_2)
	_plan_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_plan_box)
	body.add_child(scroll)
	add_button("Cancel", false)
	var ok := Button.new()  # not add_button: this one closes only when the command goes through
	ok.text = "Level up"
	ok.theme_type_variation = &"PrimaryButton"
	ok.custom_minimum_size = Vector2(140, UiTokens.TARGET_MIN)
	ok.pressed.connect(_confirm)
	buttons.add_child(ok)
	_ok = ok
	_show_plan()


func _card_width(w: int) -> void:
	for c in get_children():
		for cc in c.get_children():
			if cc is PanelContainer:
				(cc as PanelContainer).custom_minimum_size.x = w


func _show_plan() -> void:
	for c in _plan_box.get_children():
		c.queue_free()
	var cid := String(_class_pick.get_item_metadata(_class_pick.selected)) if _class_pick.item_count > 0 else ""
	_plan = LevelUp.plan(link.record(id), cid)
	_choices = {"class": cid, "hp_mode": "average", "asi": {}, "options": {}}
	_hp_rolling = false
	_hp_note = null
	_set_ok(true, "")
	if not bool(_plan.get("allowed", false)):
		_plan_box.add_child(SheetKit.label(String(_plan.get("why", "")), &"Muted", true))
		return
	_plan_box.add_child(SheetKit.caption("New at %s level %d" % [_plan.get("class_name", ""), int(_plan["class_level"])]))
	for fv: Variant in _plan.get("features", []):
		var f: Dictionary = fv
		if String(f["id"]) in ["ability_score_improvement", "subclass_feature"]:
			continue
		var t := SheetKit.label("• %s" % f.get("name", ""))
		t.tooltip_text = String(f.get("summary", ""))
		t.mouse_filter = Control.MOUSE_FILTER_STOP
		_plan_box.add_child(t)
		var s := SheetKit.label(String(f.get("summary", "")), &"Caption", true)
		_plan_box.add_child(s)
	var before: Array = _plan.get("slots_before", [])
	var after: Array = _plan.get("slots_after", [])
	if not CharacterData.same(before, after):
		var bits: Array[String] = []
		for i in range(after.size()):
			if int(after[i]) != (int(before[i]) if i < before.size() else 0):
				bits.append("level %d: %d → %d" % [i + 1, int(before[i]) if i < before.size() else 0, int(after[i])])
		_plan_box.add_child(SheetKit.label("Spell slots: " + ", ".join(bits), &"Muted", true))
	# hit points
	var hp: Dictionary = _plan["hp"]
	_plan_box.add_child(SheetKit.caption("Hit points"))
	# The table's rule (the DM's character policy, which character.level_up checks); the rulebook's only
	# when the table leaves it to the player.
	var rule := SheetCore.level_up_hp(link)
	if rule == "player_choice":
		rule = String(_plan.get("hp_rule", "player_choice"))
	var hrow := SheetKit.hbox()
	var avg := int(hp["average"]) + int(hp["con"])
	var avg_b := SheetKit.button("Take the average: +%d" % maxi(1, avg), func() -> void: _take_average())
	avg_b.toggle_mode = true
	avg_b.button_pressed = rule != "roll"
	avg_b.disabled = rule == "roll"
	avg_b.tooltip_text = "The DM has hit points rolled at this table." if rule == "roll" else "Gain the class's average hit points plus your Constitution modifier."
	hrow.add_child(avg_b)
	_avg_b = avg_b
	var roll_b := SheetKit.button("Roll a d%d %+d" % [int(hp["die"]), int(hp["con"])], func() -> void: _roll_hp(int(hp["die"]), int(hp["con"])))
	roll_b.disabled = rule == "average"
	roll_b.tooltip_text = "The DM uses fixed hit points at this table." if rule == "average" else "Roll your hit die once: you gain the roll plus your Constitution modifier (at least 1)."
	hrow.add_child(roll_b)
	_roll_b = roll_b
	_plan_box.add_child(hrow)
	_plan_box.add_child(SheetKit.label({"average": "The DM uses fixed hit points.", "roll": "The DM has hit points rolled.", "player_choice": "Your choice: the average or a roll."}.get(rule, ""), &"Caption"))
	_hp_note = SheetKit.label("", &"Muted")
	_hp_note.visible = false
	_plan_box.add_child(_hp_note)
	if rule == "roll":
		_choices["hp_mode"] = "roll"
		_set_ok(false, "Roll your hit points first.")
	# subclass
	var sub: Dictionary = _plan.get("subclass", {})
	if not sub.is_empty():
		_plan_box.add_child(SheetKit.caption(String(sub.get("label", "Subclass"))))
		var pick := OptionButton.new()
		for ov: Variant in sub.get("options", []):
			pick.add_item(String((ov as Dictionary)["name"]))
			pick.set_item_metadata(pick.item_count - 1, String((ov as Dictionary)["id"]))
		_choices["subclass"] = String(pick.get_item_metadata(0)) if pick.item_count > 0 else ""
		pick.item_selected.connect(func(i: int) -> void: _choices["subclass"] = String(pick.get_item_metadata(i)))
		_plan_box.add_child(pick)
	# ASI or feat
	if bool(_plan.get("asi", false)):
		_plan_box.add_child(SheetKit.caption("Ability Score Improvement"))
		_plan_box.add_child(SheetKit.label("+2 to one ability, or +1 to two (scores max out at 20). Or take a feat.", &"Caption", true))
		var arow := SheetKit.hbox()
		var a1 := _ability_pick()
		var a2 := _ability_pick()
		a2.add_item("(same: +2)")
		a2.set_item_metadata(a2.item_count - 1, "")
		a2.select(a2.item_count - 1)
		var update := func() -> void:
			var x := String(a1.get_item_metadata(a1.selected))
			var y := String(a2.get_item_metadata(a2.selected))
			_choices["asi"] = {x: 2} if (y.is_empty() or y == x) else {x: 1, y: 1}
			_choices.erase("feat")
		a1.item_selected.connect(func(_i: int) -> void: update.call())
		a2.item_selected.connect(func(_i: int) -> void: update.call())
		update.call()
		arow.add_child(a1)
		arow.add_child(a2)
		var feats := OptionButton.new()
		feats.add_item("…or a feat")
		for fe: Dictionary in RulesAdapter.entries("feat"):
			feats.add_item(String(fe.get("name", fe["id"])))
			feats.set_item_metadata(feats.item_count - 1, String(fe["id"]))
		feats.item_selected.connect(func(i: int) -> void:
			if i > 0:
				_choices["feat"] = String(feats.get_item_metadata(i))
			else:
				_choices.erase("feat"))
		arow.add_child(feats)
		_plan_box.add_child(arow)
	for ov: Variant in _plan.get("options", []):
		var o: Dictionary = ov
		_plan_box.add_child(SheetKit.caption("%s (choose %d)" % [o.get("name", ""), int(o.get("choose", 1))]))
		var pick2 := OptionButton.new()
		for x: Variant in o.get("options", []):
			pick2.add_item(String((x as Dictionary)["name"]))
			pick2.set_item_metadata(pick2.item_count - 1, String((x as Dictionary)["id"]))
		var feature := String(o["feature"])
		(_choices["options"] as Dictionary)[feature] = [String(pick2.get_item_metadata(0))] if pick2.item_count > 0 else []
		pick2.item_selected.connect(func(i: int) -> void: (_choices["options"] as Dictionary)[feature] = [String(pick2.get_item_metadata(i))])
		_plan_box.add_child(pick2)


func _ability_pick() -> OptionButton:
	var o := OptionButton.new()
	for ab: String in CharacterData.ABILITIES:
		o.add_item(String(CharacterData.ABILITY_LABELS[ab]))
		o.set_item_metadata(o.item_count - 1, ab)
	return o


func _set_hp(mode: String, roll: int) -> void:
	_choices["hp_mode"] = mode
	_choices["hp_roll"] = roll


func _take_average() -> void:
	if _hp_rolling:
		return
	_set_hp("average", 0)
	if _avg_b != null:
		_avg_b.button_pressed = true
	if _hp_note != null:
		_hp_note.visible = false


## One roll, recorded when the result is known: at once, or when the DM's PC answers a player's roll.
## "Level up" waits for it.
func _roll_hp(die: int, con: int = 0) -> void:
	if _hp_rolling:
		return
	_hp_rolling = true
	if _roll_b != null:
		_roll_b.disabled = true
	var plan_at := _plan
	var r := link.roll_then({"kind": "hit_die", "label": "Level-up hit points (d%d)" % die, "formula": "1d%d" % die, "mode": "normal", "character": id, "stat": "level_up_hp"},
		func(res: Dictionary) -> void: _hp_rolled(plan_at, die, con, res))
	if bool(r.get("pending", false)):
		_set_ok(false, "Wait for the dice on the DM's table.")
		if _hp_note != null:
			_hp_note.text = "Rolling on the DM's table…"
			_hp_note.visible = true


func _hp_rolled(plan_at: Dictionary, die: int, con: int, res: Dictionary) -> void:
	if not is_same(plan_at, _plan):
		return  # the plan changed (another class picked) while the dice rolled
	_hp_rolling = false
	var kept: Array = res.get("kept", [])
	var n := int(kept[0]) if not kept.is_empty() else int(res.get("total", 0))
	n = clampi(n, 1, die)
	_set_hp("roll", n)
	if _avg_b != null:
		_avg_b.button_pressed = false
		_avg_b.disabled = true
	if _hp_note != null:
		_hp_note.text = "Rolled %d on the d%d: +%d hit points." % [n, die, maxi(1, n + con)]
		_hp_note.visible = true
	_set_ok(true, "")


func _set_ok(on: bool, why_not: String) -> void:
	if _ok == null:
		return
	_ok.disabled = not on
	_ok.tooltip_text = why_not if not on else "Take the level: one step, and the DM can undo it."


func _confirm() -> void:
	if _hp_rolling:
		return  # the hit-point roll is still on the DM's table
	if not bool(_plan.get("allowed", false)):
		close(false)
		return
	var p := _choices.duplicate(true)
	p["id"] = id
	var r := link.send(CharacterModule.LEVEL_UP, p)
	if r.ok:
		Bus.toast("Level up! %s" % CharacterOps.name_of(link.record(id)), Bus.SUCCESS)
		close(true)
