class_name CombatSetupView
extends HBoxContainer
## Getting a fight ready (Phase 8): who of the party is in it, which SRD monsters (one by one, or "3 goblins"
## on one initiative), tokens already on the map, and one button that rolls initiative for all and starts.
## Also used mid-fight (`adding = true`) to bring more combatants in.

signal started
signal cancelled

var link: CombatLink
var adding := false
## [{"monster", "count", "grouped", "hidden"}]
var pending: Array[Dictionary] = []

var party_box: VBoxContainer
var token_box: VBoxContainer
var search: LineEdit
var monster_list: ItemList
var count_field: NumberField
var grouped_check: CheckBox
var hidden_check: CheckBox
var lair_check: CheckBox
var pending_box: VBoxContainer
var start_button: Button
var difficulty_label: Label
var difficulty_note: Label
var name_field: LineEdit
var _catalog: Array[Dictionary] = []


func _init(combat_link: CombatLink, is_adding: bool = false) -> void:
	link = combat_link
	adding = is_adding
	add_theme_constant_override("separation", UiTokens.SPACE_4)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_catalog = MonsterStats.catalog()
	_build()


func _build() -> void:
	# Party and tokens
	var left := Screen.card("Party" if not adding else "Party not yet in the fight")
	Screen.panel_of(left).custom_minimum_size.x = 300
	Screen.panel_of(left).size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(Screen.panel_of(left))
	party_box = CombatUi.column()
	left.add_child(CombatUi.scroll(party_box))
	token_box = CombatUi.column()
	left.add_child(token_box)
	_fill_party()

	# Monsters
	var mid := Screen.card("Monsters (SRD)")
	var mid_panel := Screen.panel_of(mid)
	mid_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(mid_panel)
	search = LineEdit.new()
	search.placeholder_text = "Find a monster: goblin, wolf, ogre…"
	search.custom_minimum_size.y = UiTokens.TARGET_MIN
	search.clear_button_enabled = true
	search.text_changed.connect(_filter)
	mid.add_child(search)
	monster_list = ItemList.new()
	monster_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	monster_list.custom_minimum_size.y = 160
	monster_list.item_activated.connect(func(_i: int) -> void: _add_pending())
	mid.add_child(monster_list)
	_filter("")
	var opts := CombatUi.row(UiTokens.SPACE_3)
	mid.add_child(opts)
	opts.add_child(CombatUi.label("How many", &"Muted"))
	count_field = NumberField.new(1, 1, 20)
	opts.add_child(count_field)
	grouped_check = CheckBox.new()
	grouped_check.text = "One initiative for the group"
	grouped_check.button_pressed = true
	grouped_check.tooltip_text = "\"3 goblins\" roll once and act together, one after another."
	opts.add_child(grouped_check)
	hidden_check = CheckBox.new()
	hidden_check.text = "Hidden from players"
	hidden_check.tooltip_text = "Players don't see them in the order until you reveal them."
	opts.add_child(hidden_check)
	lair_check = CheckBox.new()
	lair_check.text = "Lair actions (initiative 20, losing ties)"
	lair_check.tooltip_text = "A row in the order where the lair acts, for a legendary creature fought in its lair."
	lair_check.toggled.connect(func(_on: bool) -> void: _refresh_pending())
	lair_check.visible = not adding or CombatState.in_order(link.store.state).filter(func(c: Dictionary) -> bool: return bool(c.get("lair", false))).is_empty()
	mid.add_child(lair_check)
	var add := CombatUi.button("Add to the fight", &"", _add_pending, "Or double-click a monster.")
	add.name = "AddMonster"
	mid.add_child(add)

	# What's ready, and Start
	var right := Screen.card("Ready to fight" if not adding else "Joining")
	var right_panel := Screen.panel_of(right)
	right_panel.custom_minimum_size.x = 320
	right_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(right_panel)
	pending_box = CombatUi.column()
	right.add_child(CombatUi.scroll(pending_box))
	difficulty_label = CombatUi.label("", &"H3")
	right.add_child(difficulty_label)
	difficulty_note = CombatUi.label("", &"Caption", true)
	right.add_child(difficulty_note)
	if not adding:
		name_field = LineEdit.new()
		name_field.placeholder_text = "Name the fight (optional)"
		name_field.custom_minimum_size.y = UiTokens.TARGET_MIN
		right.add_child(name_field)
	start_button = CombatUi.button("Roll initiative & start" if not adding else "Roll initiative & add", &"PrimaryButton", _start,
		"Rolls everyone's initiative through the dice tray (ties go to Dexterity, then a roll-off).")
	start_button.name = "Start"
	right.add_child(start_button)
	if adding:
		right.add_child(CombatUi.button("Cancel", &"FlatButton", func() -> void: cancelled.emit()))
	_refresh_pending()


func _fill_party() -> void:
	CombatUi.clear(party_box)
	var state := link.store.state
	var chars := CharacterModule.characters(state)
	if chars.is_empty():
		party_box.add_child(CombatUi.label("No characters at this table yet.", &"Muted", true))
	for rec: Dictionary in chars:
		var id := String(rec.get("id", ""))
		if adding and not CombatState.by_character(state, id).is_empty():
			continue
		var cb := CheckBox.new()
		var owner := String((rec.get("meta", {}) as Dictionary).get("owner", ""))
		cb.text = String((rec.get("sheet", {}) as Dictionary).get("name", "Hero"))
		cb.button_pressed = not owner.is_empty() and not adding
		cb.set_meta("character", id)
		cb.custom_minimum_size.y = UiTokens.TARGET_MIN
		cb.toggled.connect(func(_on: bool) -> void: _refresh_pending())
		party_box.add_child(cb)
	CombatUi.clear(token_box)
	if link.map_id.is_empty():
		return
	var map := TableData.map_of(state, link.map_id)
	var toks := TableData.items(map, "tokens")
	if toks.is_empty():
		return
	token_box.add_child(CombatUi.label("Tokens on the map", &"H3"))
	for tid: Variant in toks:
		var tok: Dictionary = toks[tid]
		if not CombatState.by_token(state, link.map_id, String(tid)).is_empty():
			continue
		if not String(tok.get("owner", "")).is_empty():
			continue  # a player's token joins as their character, above
		var cb := CheckBox.new()
		cb.text = String(tok.get("name", tid))
		var guess := CombatRunner.guess_monster(cb.text)
		cb.tooltip_text = ("Joins with the SRD %s stat block." % guess) if not guess.is_empty() else "Joins as a creature without a stat block."
		cb.set_meta("token", String(tid))
		cb.toggled.connect(func(_on: bool) -> void: _refresh_pending())
		token_box.add_child(cb)


func _filter(text: String) -> void:
	monster_list.clear()
	var q := text.strip_edges().to_lower()
	for m: Dictionary in _catalog:
		if not q.is_empty() and not String(m["name"]).to_lower().contains(q):
			continue
		var i := monster_list.add_item("%s   ·   CR %s (%d XP)" % [m["name"], m["cr"], int(m["xp"])])
		monster_list.set_item_metadata(i, String(m["id"]))
	if monster_list.item_count > 0:
		monster_list.select(0)


func _add_pending() -> void:
	var sel := monster_list.get_selected_items()
	if sel.is_empty():
		return
	var mid := String(monster_list.get_item_metadata(sel[0]))
	pending.append({"monster": mid, "count": count_field.value, "grouped": grouped_check.button_pressed, "hidden": hidden_check.button_pressed})
	_refresh_pending()


func _refresh_pending() -> void:
	if pending_box == null:
		return
	CombatUi.clear(pending_box)
	var n := 0
	for cb: Node in party_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			pending_box.add_child(CombatUi.label("⚔  " + (cb as CheckBox).text))
			n += 1
	for cb: Node in token_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			pending_box.add_child(CombatUi.label("◆  " + (cb as CheckBox).text + " (token)"))
			n += 1
	for i in pending.size():
		var p: Dictionary = pending[i]
		var e := MonsterStats.entry(String(p["monster"]))
		var r := CombatUi.row()
		var c := int(p["count"])
		var what := "%d × %s" % [c, e.get("name", p["monster"])] if c > 1 else String(e.get("name", p["monster"]))
		if c > 1:
			what += " (one initiative)" if bool(p["grouped"]) else " (each rolls)"
		if bool(p["hidden"]):
			what += " · hidden"
		var l := CombatUi.label("☠  " + what)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(l)
		var idx := i
		r.add_child(CombatUi.button("✕", &"FlatButton", _remove_pending.bind(idx), "Take them out"))
		pending_box.add_child(r)
		n += c
	if lair_check != null and lair_check.button_pressed:
		pending_box.add_child(CombatUi.label("◈  Lair actions (initiative 20)"))
	if n == 0:
		pending_box.add_child(CombatUi.label("Tick the party and add monsters.", &"Muted", true))
	start_button.disabled = n == 0
	_show_difficulty()


## The 2014 difficulty of what's ticked and added, live.
func difficulty() -> Dictionary:
	var state := link.store.state
	var party: Array = []
	for cb: Node in party_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			party.append(String(cb.get_meta("character")))
	if adding:
		for c: Dictionary in CombatState.in_order(state):
			if String(c.get("kind", "")) == "pc" and c.has("character"):
				party.append(String(c["character"]))
	var xps: Array = []
	for p: Dictionary in pending:
		for i in int(p["count"]):
			xps.append(MonsterStats.xp(MonsterStats.entry(String(p["monster"]))))
	for cb: Node in token_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			var mid := CombatRunner.guess_monster((cb as CheckBox).text)
			if not mid.is_empty():
				xps.append(MonsterStats.xp(MonsterStats.entry(mid)))
	if adding:
		for c: Dictionary in CombatState.in_order(state):
			if c.get("stat") is Dictionary and not CombatState.is_defeated(state, c):
				xps.append(MonsterStats.xp(c["stat"]))
	return EncounterMath.evaluate(EncounterMath.party_levels(state, party), xps)


func _show_difficulty() -> void:
	if difficulty_label == null:
		return
	var d := difficulty()
	if int(d["base_xp"]) <= 0:
		difficulty_label.text = ""
		difficulty_note.text = ""
		return
	difficulty_label.text = "Difficulty: %s" % d["label"]
	difficulty_label.add_theme_color_override("font_color", {"trivial": UiTokens.TEXT_MUTED, "easy": UiTokens.SUCCESS, "medium": UiTokens.INFO,
		"hard": UiTokens.WARNING, "deadly": UiTokens.DANGER}.get(String(d["difficulty"]), UiTokens.TEXT))
	difficulty_note.text = String(d["explain"]) + ("
" + String(d["next"]) if not String(d["next"]).is_empty() else "")


func _remove_pending(idx: int) -> void:
	if idx >= 0 and idx < pending.size():
		pending.remove_at(idx)
	_refresh_pending()


## Everyone ticked or added, as CombatModule specs (initiative not rolled yet).
func specs() -> Array:
	var out: Array = []
	var state := link.store.state
	for cb: Node in party_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			out.append(CombatRunner.character_spec(String(cb.get_meta("character"))))
	for cb: Node in token_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			out.append(CombatRunner.token_spec(state, link.map_id, String(cb.get_meta("token"))))
	if lair_check != null and lair_check.button_pressed:
		out.append(CombatRunner.lair_spec())
	# Number monsters of the same kind on from each other ("Goblin 1..3", then "Goblin 4").
	var seen := {"combat": {"combatants": CombatState.combatants(state).duplicate()}}
	var k := 0
	for p: Dictionary in pending:
		var group := CombatRunner.monster_specs(String(p["monster"]), int(p["count"]), bool(p["grouped"]), seen, bool(p["hidden"]))
		for spec: Dictionary in group:
			k += 1
			((seen["combat"] as Dictionary)["combatants"] as Dictionary)["pending_%d" % k] = spec
		out.append_array(group)
	return out


func _start() -> void:
	var list := specs()
	if list.is_empty():
		return
	var r: Result
	if adding:
		r = link.check(link.runner.add(list))
	else:
		r = link.check(link.runner.start(list, name_field.text.strip_edges() if name_field != null else ""))
	if r.ok:
		pending.clear()
		started.emit()
