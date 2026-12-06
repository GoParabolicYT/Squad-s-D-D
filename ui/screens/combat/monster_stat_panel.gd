class_name MonsterStatPanel
extends VBoxContainer
## A monster's stat block in the fight (Phase 8): AC, HP, speed, abilities, saves, skills, senses,
## resistances, traits, actions with their uses and recharge, multiattack, and legendary actions and
## resistance. An action with an attack or a save is a button: pressing it starts that attack (or save)
## against the targets ticked in the tracker.

signal action_chosen(action: Dictionary)
signal recharge_pressed(key: String)
signal legendary_pressed(kind: String)
signal legendary_used(action_name: String, cost: int)

var combatant: Dictionary = {}


func _init() -> void:
	add_theme_constant_override("separation", UiTokens.SPACE_2)


func show_combatant(c: Dictionary, state: Dictionary) -> void:
	combatant = c
	CombatUi.clear(self)
	var st: Dictionary = c.get("stat", {})
	if st.is_empty():
		add_child(CombatUi.label("No stat block: a creature the DM runs by hand.", &"Muted", true))
		return
	add_child(CombatUi.label(MonsterStats.type_line(st), &"Muted", true))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 2)
	add_child(grid)
	var hp := CombatState.hp(state, c)
	for l: Dictionary in MonsterStats.lines(st):
		var text := String(l["text"])
		if String(l["label"]) == "Hit Points":
			text = "%d / %d now   (%s)" % [int(hp["cur"]), int(hp["max"]), text]
		if String(l["label"]) == "Armor Class" and c.has("ac") and int(c["ac"]) != MonsterStats.ac_value(st):
			text = "%d now   (%s)" % [int(c["ac"]), text]
		var k := CombatUi.label(String(l["label"]), &"Caption")
		k.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		grid.add_child(k)
		grid.add_child(CombatUi.label(text, &"", true))
	var abil := CombatUi.row(UiTokens.SPACE_3)
	add_child(abil)
	for a: Dictionary in MonsterStats.abilities(st):
		var box := CombatUi.column(0)
		var h := CombatUi.label(String(a["id"]).to_upper(), &"Caption")
		h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(h)
		var v := CombatUi.label("%d (%s)" % [int(a["score"]), CombatRules.mod_text(int(a["mod"]))], &"", false,
			"%s %d: modifier %s" % [CombatRules.ABILITY_NAMES.get(a["id"], a["id"]), int(a["score"]), CombatRules.mod_text(int(a["mod"]))])
		box.add_child(v)
		abil.add_child(box)
	for t: Variant in st.get("traits", []):
		var td: Dictionary = t
		add_child(_rich("[b]%s.[/b] %s" % [td.get("name", ""), td.get("text", "")]))
	var multi := MonsterStats.multiattack(st)
	if not multi.is_empty():
		var parts := PackedStringArray()
		for m: Dictionary in multi:
			parts.append("%s ×%d" % [m["name"], int(m["count"])])
		add_child(CombatUi.label("Multiattack: " + ", ".join(parts), &"H3", true))
	var uses: Dictionary = c.get("uses", {})
	var heading := ""
	for a: Dictionary in MonsterStats.all_actions(st):
		var list := String(a.get("list", "actions"))
		if list != heading:
			heading = list
			add_child(CombatUi.label({"actions": "Actions", "bonus_actions": "Bonus actions", "reactions": "Reactions", "legendary": "Legendary actions"}.get(list, list.capitalize()), &"H3"))
			if list == "legendary":
				_legendary_row(c)
		if String(a.get("name", "")).to_lower() == "multiattack":
			continue
		var key := String(a["key"])
		var rollable := a.has("attack") or a.has("save") or a.has("damage")
		var summary := MonsterStats.action_summary(a)
		var used_up := false
		var use_text := ""
		if uses.has(key):
			var left := ActionModel.remaining(uses[key])
			used_up = left <= 0
			var u: Dictionary = uses[key]
			use_text = ("  ·  ready" if not used_up else "  ·  used") if String(u.get("recharge", "")) == "recharge_roll" else "  ·  %d left" % left
		if rollable:
			var b := CombatUi.button("%s%s" % [a.get("name", "Action"), use_text], &"", func() -> void: action_chosen.emit(a),
				"%s\n\nTick targets in the order, then press." % summary)
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.name = "Act_" + key
			b.disabled = used_up
			add_child(b)
			add_child(CombatUi.label(summary, &"Caption", true))
			if used_up and String((uses[key] as Dictionary).get("recharge", "")) == "recharge_roll":
				add_child(CombatUi.button("Roll recharge for %s" % a.get("name", ""), &"FlatButton", func() -> void: recharge_pressed.emit(key), "A d6; it's back on its recharge number or higher."))
		elif list == "legendary":
			var cost := int(a.get("cost", 1))
			var lb := CombatUi.button("%s (costs %d)" % [a.get("name", ""), cost], &"", func() -> void: legendary_used.emit(String(a.get("name", "")), cost), String(a.get("text", "")))
			lb.alignment = HORIZONTAL_ALIGNMENT_LEFT
			add_child(lb)
		else:
			add_child(_rich("[b]%s.[/b] %s%s" % [a.get("name", ""), a.get("text", ""), use_text]))


func _legendary_row(c: Dictionary) -> void:
	var lg: Dictionary = c.get("legendary", {})
	if int(lg.get("max", 0)) <= 0:
		return
	var left := int(lg["max"]) - int(lg.get("used", 0))
	var r := CombatUi.row()
	add_child(r)
	var pips := ""
	for i in int(lg["max"]):
		pips += "● " if i < left else "○ "
	r.add_child(CombatUi.label("%s %d of %d left (back at the start of its turn)" % [pips, left, int(lg["max"])], &"Muted", true))


func legendary_resist_row(c: Dictionary) -> Control:
	var lr: Dictionary = c.get("legendary_resist", {})
	if int(lr.get("max", 0)) <= 0:
		return null
	var left := int(lr["max"]) - int(lr.get("used", 0))
	var r := CombatUi.row()
	r.add_child(CombatUi.label("Legendary Resistance: %d of %d left today" % [left, int(lr["max"])], &"Muted"))
	var b := CombatUi.button("Use one", &"FlatButton", func() -> void: legendary_pressed.emit("resist"), "Turn a failed save into a success.")
	b.disabled = left <= 0
	r.add_child(b)
	return r


static func _rich(bb: String) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.text = bb
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return r
