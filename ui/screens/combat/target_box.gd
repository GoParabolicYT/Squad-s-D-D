class_name TargetBox
extends VBoxContainer
## What the DM does to the creatures ticked in the tracker (Phase 8): damage of a type (resistances,
## immunities and temporary HP are worked out), healing, temporary HP, a condition with how long it lasts,
## and one saving throw for all of them (an area spell: each rolls, half damage on a success).

var link: CombatLink
var targets: Array = []

var who: Label
var amount: NumberField
var dtype: OptionButton
var condition: OptionButton
var duration: OptionButton
var rounds: NumberField
var save_ability: OptionButton
var save_dc: NumberField
var save_label: LineEdit
var save_damage: LineEdit
var save_type: OptionButton
var save_half: CheckBox
var cond_save_ability: OptionButton
var cond_save_dc: NumberField
var chase: ChasePanel
var clocks: ClockPanel


func _init(combat_link: CombatLink) -> void:
	link = combat_link
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	who = CombatUi.label("Tick creatures in the order to act on them.", &"Muted", true)
	add_child(who)

	# Damage, healing, temporary HP
	var r1 := CombatUi.row()
	add_child(r1)
	amount = NumberField.new(5, 0, 999)
	amount.tooltip_text = "How much (before resistances)"
	r1.add_child(amount)
	var types: Array = CombatUi.DAMAGE_TYPES.duplicate()
	var labels: Array = ["no type"]
	for i in range(1, types.size()):
		labels.append(String(types[i]))
	dtype = CombatUi.option(types, labels)
	dtype.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dtype.tooltip_text = "Damage type: resistance halves it, immunity stops it, vulnerability doubles it."
	r1.add_child(dtype)
	var r2 := CombatUi.row()
	add_child(r2)
	var dmg := CombatUi.button("Damage", &"DangerButton", _damage, "Damage every target (one undo for all).")
	dmg.name = "Damage"
	r2.add_child(dmg)
	r2.add_child(CombatUi.button("Heal", &"", _heal, "Heal every target (a dying PC wakes up)."))
	r2.add_child(CombatUi.button("Temp HP", &"FlatButton", _temp, "Temporary HP don't stack: the higher number stays."))
	var fall := CombatUi.button("Fall", &"FlatButton", _fall, "A fall: the number is the feet fallen. 1d6 bludgeoning per 10 feet (at most 20d6), and it lands prone.")
	fall.name = "Fall"
	r2.add_child(fall)

	# Conditions
	add_child(HSeparator.new())
	var conds := CombatUi.condition_list()
	var cids: Array = []
	var cnames: Array = []
	for cd: Dictionary in conds:
		cids.append(cd["id"])
		cnames.append(cd["name"])
	condition = CombatUi.option(cids, cnames)
	condition.fit_to_longest_item = false
	condition.tooltip_text = "Condition"
	add_child(condition)
	duration = CombatUi.option(["until_removed", "rounds", "end_of_turn", "start_of_turn", "save_ends"],
		["until removed", "for N rounds", "to the end of the next turn of whoever acts now", "to the start of the next turn of whoever acts now", "until a save ends it"])
	duration.fit_to_longest_item = false
	duration.tooltip_text = "How long it lasts: the turn engine ends it and reminds you"
	duration.item_selected.connect(func(_i: int) -> void: _show_duration())
	add_child(duration)
	var r4 := CombatUi.row()
	add_child(r4)
	rounds = NumberField.new(1, 1, 100)
	rounds.tooltip_text = "Rounds (it ends at the start of the target's turn)"
	r4.add_child(rounds)
	cond_save_ability = CombatUi.option(RulesMath.ABILITIES.duplicate(), _ability_labels(), 4)
	cond_save_ability.fit_to_longest_item = false
	r4.add_child(cond_save_ability)
	cond_save_dc = NumberField.new(13, 1, 30)
	cond_save_dc.tooltip_text = "Save DC, repeated at the end of each of the target's turns"
	r4.add_child(cond_save_dc)
	var add := CombatUi.button("Add condition", &"", _add_condition)
	add.name = "AddCondition"
	add_child(add)
	_show_duration()

	# One save for many
	add_child(HSeparator.new())
	add_child(CombatUi.label("Saving throw for every target", &"H3"))
	save_label = LineEdit.new()
	save_label.placeholder_text = "What: Fireball"
	save_label.custom_minimum_size.y = UiTokens.TARGET_MIN
	add_child(save_label)
	var r5 := CombatUi.row()
	add_child(r5)
	save_ability = CombatUi.option(RulesMath.ABILITIES.duplicate(), _ability_labels(), 1)
	save_ability.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r5.add_child(save_ability)
	r5.add_child(CombatUi.label("DC", &"Caption"))
	save_dc = NumberField.new(15, 1, 30)
	save_dc.tooltip_text = "DC"
	r5.add_child(save_dc)
	var r6 := CombatUi.row()
	add_child(r6)
	save_damage = LineEdit.new()
	save_damage.placeholder_text = "Damage: 8d6 (or empty)"
	save_damage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_damage.custom_minimum_size.y = UiTokens.TARGET_MIN
	r6.add_child(save_damage)
	save_type = CombatUi.option(types, labels, types.find("fire"))
	r6.add_child(save_type)
	save_half = CheckBox.new()
	save_half.text = "Half damage on a success"
	save_half.button_pressed = true
	add_child(save_half)
	var roll := CombatUi.button("Roll saves", &"PrimaryButton", _save, "Every target rolls (shown one by one in the log); the damage is rolled once.")
	roll.name = "RollSaves"
	add_child(roll)
	add_child(HSeparator.new())
	chase = ChasePanel.new(link)
	add_child(chase)
	add_child(HSeparator.new())
	clocks = ClockPanel.new(link)
	add_child(clocks)


static func _ability_labels() -> Array:
	var out: Array = []
	for a: String in RulesMath.ABILITIES:
		out.append(String(CombatRules.ABILITY_NAMES.get(a, a)))
	return out


func set_targets(ids: Array) -> void:
	targets = ids.duplicate()
	var state := link.state()
	var names := PackedStringArray()
	for t: Variant in targets:
		names.append(CombatState.name_of(state, String(t)))
	who.text = ("Targets: " + ", ".join(names)) if not names.is_empty() else "Tick creatures in the order to act on them."
	if chase != null:
		chase.refresh(targets)
	if clocks != null:
		clocks.refresh()


func _need_targets() -> bool:
	if targets.is_empty():
		link.refused.emit("Tick one or more creatures in the order first.")
		return false
	return true


func _damage() -> void:
	if not _need_targets() or not amount.commit():
		return
	link.request(CombatModule.DAMAGE, {"targets": targets.duplicate(), "amount": amount.value, "type": String(CombatUi.picked(dtype))})


func _heal() -> void:
	if not _need_targets() or not amount.commit():
		return
	link.request(CombatModule.HEAL, {"targets": targets.duplicate(), "amount": amount.value})


func _fall() -> void:
	if not _need_targets() or not amount.commit():
		return
	for t: Variant in targets:
		if not link.check(link.runner.fall(String(t), amount.value)).ok:
			return


func _temp() -> void:
	if not _need_targets() or not amount.commit():
		return
	link.request(CombatModule.TEMP_HP, {"targets": targets.duplicate(), "amount": amount.value})


func _show_duration() -> void:
	var kind := String(CombatUi.picked(duration))
	rounds.visible = kind == "rounds"
	cond_save_ability.visible = kind == "save_ends"
	cond_save_dc.visible = kind == "save_ends"


func _add_condition() -> void:
	if not _need_targets():
		return
	var kind := String(CombatUi.picked(duration))
	var cur := CombatState.current_id(link.state())
	for t: Variant in targets:
		var d := {"kind": kind}
		match kind:
			"rounds":
				d["rounds"] = rounds.value
				d["who"] = String(t)
			"end_of_turn", "start_of_turn":
				d["who"] = cur if not cur.is_empty() else String(t)
			"save_ends":
				d["save"] = {"ability": String(CombatUi.picked(cond_save_ability)), "dc": cond_save_dc.value}
		var payload := {"target": String(t), "condition": String(CombatUi.picked(condition))}
		if kind != "until_removed":
			payload["duration"] = d
		if not link.request(CombatModule.CONDITION_ADD, payload).ok:
			return


func _save() -> void:
	if not _need_targets():
		return
	var label_text := save_label.text.strip_edges()
	var spec := {"label": label_text if not label_text.is_empty() else "Saving throw", "ability": String(CombatUi.picked(save_ability)), "dc": save_dc.value,
		"on_success": "half" if save_half.button_pressed else "none", "damage": []}
	var f := save_damage.text.strip_edges()
	if not f.is_empty():
		spec["damage"] = [{"formula": f, "type": String(CombatUi.picked(save_type))}]
	link.check(link.runner.save(targets.duplicate(), spec))
