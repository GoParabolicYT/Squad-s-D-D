class_name CombatSetupView
extends BoxContainer
## Getting a fight ready (Phase 8): who of the party is in it, which SRD monsters (one by one, or "3 goblins"
## on one initiative), tokens already on the map, and one button that rolls initiative for all and starts.
## Also used mid-fight (`adding = true`) to bring more combatants in.
## On the live table (D2-SYS-02/03) the board's map is used: heroes join with their tokens, the map's other
## tokens (hidden ones too) can be ticked in, and new monsters get tokens next to the board's selection.
## `compact`: one column, for the battle dock beside the board.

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
var asleep_check: CheckBox
var ally_check: CheckBox
var troop_check: CheckBox
## Who runs them (D7-SYS-23 summons): the DM, or a hero's player (a familiar, a summoned beast).
var summon_pick: OptionButton
var nonlethal_check: CheckBox
var lair_check: CheckBox
var object_pick: OptionButton
var object_link: OptionButton
## Objects to break (D3-SYS-05), as CombatObjects specs.
var objects: Array[Dictionary] = []
var pending_box: VBoxContainer
var start_button: Button
var difficulty_label: Label
var difficulty_note: Label
var name_field: LineEdit
## "Put their tokens on the map" (shown when there's a board map).
var place_check: CheckBox
## Surprise (D2-SYS-07): a box per hero, one for the monsters, and the Stealth vs passive Perception roll.
var surprise_box: VBoxContainer
var monsters_surprised: CheckBox
var surprise_note: Label
var compact := false
var _catalog: Array[Dictionary] = []


func _init(combat_link: CombatLink, is_adding: bool = false, one_column: bool = false) -> void:
	link = combat_link
	adding = is_adding
	compact = one_column
	vertical = one_column
	add_theme_constant_override("separation", UiTokens.SPACE_4)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_catalog = MonsterStats.catalog()
	_build()
	if EncounterPrefill.has_waiting():  # story: "Set up this fight" from the run sheet or a random table
		if name_field != null:
			name_field.text = EncounterPrefill.waiting_name()
		pending.append_array(EncounterPrefill.take())
		_refresh_pending()


func _build() -> void:
	# Party and tokens
	var left := Screen.card("Party" if not adding else "Party not yet in the fight")
	Screen.panel_of(left).custom_minimum_size.x = 0 if compact else 300
	Screen.panel_of(left).size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(Screen.panel_of(left))
	party_box = CombatUi.column()
	left.add_child(party_box if compact else CombatUi.scroll(party_box))
	token_box = CombatUi.column()
	left.add_child(token_box)
	if not adding:
		left.add_child(CombatUi.label("Surprise", &"H3", false, "A surprised creature loses its first turn and can't react until that turn has gone by (2014 rule; the 2024 rule rolls its initiative with disadvantage instead)."))
		surprise_box = CombatUi.column(UiTokens.SPACE_1)
		left.add_child(surprise_box)
		monsters_surprised = CheckBox.new()
		monsters_surprised.text = "The monsters are surprised"
		monsters_surprised.tooltip_text = "Every monster in this fight (added or from the map) is surprised."
		left.add_child(monsters_surprised)
		var roll := CombatUi.button("Roll Stealth vs passive Perception", &"FlatButton", _roll_surprise,
			"The hidden monsters roll Stealth; a hero whose passive Perception is below the lowest roll is surprised.")
		roll.name = "RollSurprise"
		left.add_child(roll)
		var sneak := CombatUi.button("The heroes sneak up: Stealth vs the sentries", &"FlatButton", _roll_sneak,
			"The ticked heroes roll Stealth against each ticked monster token's passive Perception, in the map's light (darkvision counts). A sentry at least half of them beat doesn't notice them and is surprised.")
		sneak.name = "SneakCheck"
		left.add_child(sneak)
		surprise_note = CombatUi.label("", &"Caption", true)
		left.add_child(surprise_note)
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
	hidden_check.tooltip_text = "Players don't see them in the order (or their tokens) until you reveal them."
	asleep_check = CheckBox.new()
	asleep_check.text = "Asleep"
	asleep_check.tooltip_text = "They start unconscious. Damage wakes one; Raise the alarm (on any of them) wakes the group and brings its hidden ones in."
	# The flags wrap on a narrow window (1366 x 768 and the compact Add panel).
	var flags := HFlowContainer.new()
	flags.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	mid.add_child(flags)
	flags.add_child(hidden_check)
	flags.add_child(asleep_check)
	ally_check = CheckBox.new()
	ally_check.name = "AllyCheck"
	ally_check.text = "On the heroes' side"
	ally_check.tooltip_text = "Allies of the party (D6-SYS-03): they count as the heroes' for Pack Tactics, flanking help and the enemy AI, and give no XP."
	flags.add_child(ally_check)
	troop_check = CheckBox.new()
	troop_check.name = "TroopCheck"
	troop_check.text = "As one troop"
	troop_check.tooltip_text = "How many of them as one row and one token (D6-SYS-06): their HP pooled, one attack per member still standing, a morale prompt at half strength."
	flags.add_child(troop_check)
	summon_pick = OptionButton.new()
	summon_pick.name = "SummonOwner"
	summon_pick.tooltip_text = "A summon or a familiar (D7-SYS-23): the hero's player runs it on its turn, and it fights on the heroes' side."
	summon_pick.add_item("Run by the DM")
	summon_pick.set_item_metadata(0, "")
	for rec: Dictionary in CharacterModule.characters(link.store.state):
		var owner := String((rec.get("meta", {}) as Dictionary).get("owner", ""))
		if not owner.is_empty():
			summon_pick.add_item("Summoned by %s" % String((rec.get("sheet", {}) as Dictionary).get("name", "Hero")))
			summon_pick.set_item_metadata(summon_pick.item_count - 1, owner)
	flags.add_child(summon_pick)
	if compact:
		opts.remove_child(grouped_check)
		flags.add_child(grouped_check)
		flags.move_child(grouped_check, 0)
		monster_list.custom_minimum_size.y = 150
	place_check = CheckBox.new()
	place_check.text = "Put their tokens on the map"
	place_check.button_pressed = true
	place_check.tooltip_text = "New monsters get tokens (their campaign models) on free squares next to the tokens selected on the board, or the map's middle. Hidden monsters' tokens stay hidden."
	place_check.visible = not link.board_map().is_empty()
	mid.add_child(place_check)
	lair_check = CheckBox.new()
	lair_check.text = "Lair actions (initiative 20, losing ties)"
	lair_check.tooltip_text = "A row in the order where the lair acts, for a legendary creature fought in its lair."
	lair_check.toggled.connect(func(_on: bool) -> void: _refresh_pending())
	lair_check.visible = not adding or CombatState.in_order(link.store.state).filter(func(c: Dictionary) -> bool: return bool(c.get("lair", false))).is_empty()
	mid.add_child(lair_check)
	# Something to break (D3-SYS-05): a door, a crate, a wall. One on the map leaves it when broken.
	var obj_row := HFlowContainer.new()
	obj_row.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	mid.add_child(obj_row)
	var preset_ids: Array = []
	var preset_labels: Array = []
	for p: Dictionary in CombatObjects.PRESETS:
		preset_ids.append(String(p["id"]))
		preset_labels.append("%s (AC %d, %d HP%s)" % [p["name"], int(p["ac"]), int(p["hp"]), (", threshold %d" % int(p["threshold"])) if int(p["threshold"]) > 0 else ""])
	object_pick = CombatUi.option(preset_ids, preset_labels)
	object_pick.name = "ObjectPreset"
	object_pick.fit_to_longest_item = false
	object_pick.clip_text = true
	object_pick.custom_minimum_size.x = 220
	object_pick.tooltip_text = "Something to break: a door, a crate, a wall. Its AC and hit points follow the rules for objects (by material and size)."
	obj_row.add_child(object_pick)
	var spots: Array = [{}]
	var spot_labels: Array = ["Not on the map"]
	for b: Dictionary in CombatObjects.breakables(link.store.state, link.board_map()):
		spots.append(b)
		spot_labels.append(String(b["label"]))
	object_link = CombatUi.option(spots, spot_labels)
	object_link.name = "ObjectLink"
	object_link.fit_to_longest_item = false
	object_link.clip_text = true
	object_link.custom_minimum_size.x = 180
	object_link.tooltip_text = "The door or prop on the map it is: when it breaks, that leaves the map and the way is open."
	object_link.visible = spots.size() > 1
	obj_row.add_child(object_link)
	var add_obj := CombatUi.button("Add an object", &"FlatButton", _add_object, "It joins the order but never takes a turn. Tick it in the order to attack it.")
	add_obj.name = "AddObject"
	obj_row.add_child(add_obj)
	if not adding:
		nonlethal_check = CheckBox.new()
		nonlethal_check.text = "Non-lethal fight (a brawl or a bout)"
		nonlethal_check.tooltip_text = "Whoever drops to 0 HP is knocked out, not killed; heroes are stable at once. Also in the Table rules menu during the fight."
		mid.add_child(nonlethal_check)
	var add := CombatUi.button("Add to the fight", &"", _add_pending, "Or double-click a monster.")
	add.name = "AddMonster"
	mid.add_child(add)

	# What's ready, and Start
	var right := Screen.card("Ready to fight" if not adding else "Joining")
	var right_panel := Screen.panel_of(right)
	right_panel.custom_minimum_size.x = 0 if compact else 320
	right_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(right_panel)
	pending_box = CombatUi.column()
	right.add_child(pending_box if compact else CombatUi.scroll(pending_box))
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
	if surprise_box != null:
		CombatUi.clear(surprise_box)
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
		var tok_id := CombatRunner.token_for_character(state, link.board_map(), id)
		if not tok_id.is_empty():
			cb.text += "  · on the map"
			cb.tooltip_text = "Joins with their token on the board (reach, cover and opportunity attacks use it)."
		cb.button_pressed = (not owner.is_empty() or not tok_id.is_empty()) and not adding
		cb.set_meta("character", id)
		cb.set_meta("token", tok_id)
		cb.custom_minimum_size.y = UiTokens.TARGET_MIN
		cb.toggled.connect(func(_on: bool) -> void: _refresh_pending())
		party_box.add_child(cb)
		if surprise_box != null:
			var sb := CheckBox.new()
			sb.text = "%s is surprised" % String((rec.get("sheet", {}) as Dictionary).get("name", "Hero"))
			sb.set_meta("character", id)
			surprise_box.add_child(sb)
	CombatUi.clear(token_box)
	var map_id := link.board_map()
	if map_id.is_empty():
		return
	var map := TableData.map_of(state, map_id)
	var toks := TableData.items(map, "tokens")
	if toks.is_empty():
		return
	var heading := CombatUi.label("Tokens on the map", &"H3")
	token_box.add_child(heading)
	var keys: Array = toks.keys()
	keys.sort()
	var listed := 0
	for tid: Variant in keys:
		var tok: Dictionary = toks[tid]
		if not CombatState.by_token(state, map_id, String(tid)).is_empty():
			continue
		var chr := CombatRunner.character_of_token(state, tok)
		if not chr.is_empty() and not CharacterModule.record(state, chr).is_empty():
			continue  # a hero's token joins with their character, above
		var cb := CheckBox.new()
		cb.text = String(tok.get("name", tid)) + ("  · hidden" if bool(tok.get("hidden", false)) else "")
		var guess := CombatRunner.guess_monster(String(tok.get("name", "")))
		cb.tooltip_text = ("Joins with the SRD %s stat block." % guess) if not guess.is_empty() else "Joins as a creature without a stat block."
		cb.button_pressed = not adding and not guess.is_empty()
		cb.custom_minimum_size.y = UiTokens.TARGET_MIN
		listed += 1
		cb.set_meta("token", String(tid))
		cb.toggled.connect(func(_on: bool) -> void: _refresh_pending())
		token_box.add_child(cb)
	heading.visible = listed > 0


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
	pending.append({"monster": mid, "count": count_field.value, "grouped": grouped_check.button_pressed, "hidden": hidden_check.button_pressed,
		"asleep": asleep_check.button_pressed, "ally": ally_check.button_pressed, "troop": troop_check.button_pressed and count_field.value > 1,
		"owner": str(CombatUi.picked(summon_pick)) if summon_pick.selected > 0 else "", "owner_text": summon_pick.get_item_text(summon_pick.selected) if summon_pick.selected > 0 else ""})
	_refresh_pending()


func _add_object() -> void:
	var p := CombatObjects.preset(String(CombatUi.picked(object_pick)))
	if p.is_empty():
		return
	var b: Variant = CombatUi.picked(object_link) if object_link.visible else {}
	var lk := {}
	var label := ""
	if b is Dictionary and not (b as Dictionary).is_empty():
		lk = {"map": link.board_map(), "coll": String((b as Dictionary)["coll"]), "id": String((b as Dictionary)["id"])}
		label = String((b as Dictionary)["label"])
	var spec := CombatObjects.spec(p, lk)
	spec["where"] = label  # shown in the list only
	objects.append(spec)
	_refresh_pending()


func _remove_object(idx: int) -> void:
	if idx >= 0 and idx < objects.size():
		objects.remove_at(idx)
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
		if bool(p.get("asleep", false)):
			what += " · asleep"
		if bool(p.get("ally", false)):
			what += " · on the heroes' side"
		if bool(p.get("troop", false)):
			what += " · as one troop"
		if not str(p.get("owner", "")).is_empty():
			what += " · %s" % str(p.get("owner_text", "a hero's summon")).replace("Summoned by", "summoned by")
		var l := CombatUi.label("☠  " + what)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(l)
		var idx := i
		r.add_child(CombatUi.button("✕", &"FlatButton", _remove_pending.bind(idx), "Take them out"))
		pending_box.add_child(r)
		n += c
	if lair_check != null and lair_check.button_pressed:
		pending_box.add_child(CombatUi.label("◈  Lair actions (initiative 20)"))
	for i in objects.size():
		var o: Dictionary = objects[i]
		var orow := CombatUi.row()
		var where := String(o.get("where", ""))
		var ol := CombatUi.label("Object: %s · AC %d, %d HP%s" % [o["name"], int(o["ac"]), int(o["hp"]), (" · " + where) if not where.is_empty() else ""], &"", true)
		ol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		orow.add_child(ol)
		orow.add_child(CombatUi.button("✕", &"FlatButton", _remove_object.bind(i), "Take it out"))
		pending_box.add_child(orow)
		n += 1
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
		if bool(p.get("ally", false)) or not str(p.get("owner", "")).is_empty():
			continue  # allies and summons don't make the fight harder
		for i in int(p["count"]):
			xps.append(MonsterStats.xp(MonsterStats.entry(String(p["monster"]))))
	for cb: Node in token_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			var mid := CombatRunner.guess_monster((cb as CheckBox).text)
			if not mid.is_empty():
				xps.append(MonsterStats.xp(MonsterStats.entry(mid)))
	if adding:
		for c: Dictionary in CombatState.in_order(state):
			if c.get("stat") is Dictionary and not CombatState.is_defeated(state, c) and not bool(c.get("ally", false)):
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
	var map_id := link.board_map()
	var shocked := surprised_heroes()
	var monsters_too := monsters_surprised != null and monsters_surprised.button_pressed
	for cb: Node in party_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			var tok_id := String(cb.get_meta("token", ""))
			var spec := CombatRunner.character_spec(String(cb.get_meta("character")), {"map": map_id, "id": tok_id} if not tok_id.is_empty() else {})
			if shocked.has(String(cb.get_meta("character"))):
				spec["surprised"] = true
			out.append(spec)
	for cb: Node in token_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			var spec := CombatRunner.token_spec(state, map_id, String(cb.get_meta("token")))
			if (monsters_too or sneak_unaware.has(String(cb.get_meta("token")))) and str(spec.get("character", "")).is_empty():
				spec["surprised"] = true
			out.append(spec)
	if lair_check != null and lair_check.button_pressed:
		out.append(CombatRunner.lair_spec())
	for o: Dictionary in objects:
		var spec := o.duplicate(true)
		spec.erase("where")
		out.append(spec)
	# Number monsters of the same kind on from each other ("Goblin 1..3", then "Goblin 4").
	var seen := {"combat": {"combatants": CombatState.combatants(state).duplicate()}}
	var k := 0
	for p: Dictionary in pending:
		var group := CombatRunner.monster_specs(String(p["monster"]), int(p["count"]), bool(p["grouped"]), seen, bool(p["hidden"]))
		if bool(p.get("troop", false)) and not group.is_empty():
			# One row for the lot (D6-SYS-06): pooled HP, attacks by strength.
			var one: Dictionary = (group[0] as Dictionary).duplicate(true)
			one["troop"] = int(p["count"])
			one["name"] = "%s troop" % String(MonsterStats.entry(String(p["monster"])).get("name", p["monster"]))
			one.erase("group")
			group = [one]
		if bool(p.get("asleep", false)):
			for g: Variant in group:
				(g as Dictionary)["asleep"] = true
		if bool(p.get("ally", false)) or not str(p.get("owner", "")).is_empty():
			for g: Variant in group:
				(g as Dictionary)["ally"] = true
		if not str(p.get("owner", "")).is_empty():
			for g: Variant in group:  # a summon: its hero's player runs it (the turn panel, its attacks)
				(g as Dictionary)["owner"] = str(p["owner"])
		if monsters_too:
			for g: Variant in group:
				(g as Dictionary)["surprised"] = true
		for spec: Dictionary in group:
			k += 1
			((seen["combat"] as Dictionary)["combatants"] as Dictionary)["pending_%d" % k] = spec
		if place_check != null and place_check.visible and place_check.button_pressed and not map_id.is_empty():
			# Tokens for them, on free squares; later groups pack around the ones placed before.
			group = CombatPlacement.place(_with_tokens(state, out, map_id), group, map_id, link.place_near())
			ModelShare.share_places(group)  # [release] seal campaign models for the players (DM's PC)
		out.append_array(group)
	return out


## The character ids ticked as surprised.
func surprised_heroes() -> Array[String]:
	var out: Array[String] = []
	if surprise_box == null:
		return out
	for sb: Node in surprise_box.get_children():
		if sb is CheckBox and (sb as CheckBox).button_pressed:
			out.append(String(sb.get_meta("character")))
	return out


## The hidden monsters (added hidden, or hidden tokens ticked) roll Stealth against the ticked heroes'
## passive Perception; the heroes who notice nothing are ticked as surprised.
func _roll_surprise() -> void:
	var hiders: Array = []
	var state := link.store.state
	for p: Dictionary in pending:
		if bool(p["hidden"]):
			hiders.append_array(CombatRunner.monster_specs(String(p["monster"]), int(p["count"]), false, {}, true))
	for cb: Node in token_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			var tok := TableData.token(state, link.board_map(), String(cb.get_meta("token")))
			if bool(tok.get("hidden", false)):
				hiders.append(CombatRunner.token_spec(state, link.board_map(), String(cb.get_meta("token"))))
	var observers: Array = []
	for cb: Node in party_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			observers.append(String(cb.get_meta("character")))
	if hiders.is_empty():
		surprise_note.text = "Nobody is hiding: add monsters as hidden, or tick hidden tokens."
		return
	var r := link.check(link.runner.surprise_check(hiders, observers))
	if not r.ok:
		return
	var res: Dictionary = r.value
	var hit: Array = res["surprised"]
	for sb: Node in surprise_box.get_children():
		if sb is CheckBox:
			(sb as CheckBox).button_pressed = hit.has(String(sb.get_meta("character")))
	surprise_note.text = String(res["text"]) + (" Surprised: %d." % hit.size() if not hit.is_empty() else " Nobody is surprised.")


## The sentries the heroes sneaked past (D3-SYS-03): their tokens join the fight surprised.
var sneak_unaware: Array[String] = []


## The ticked heroes roll Stealth against each ticked monster token on the board (CombatRunner.sentry_check).
func _roll_sneak() -> void:
	var state := link.store.state
	var map_id := link.board_map()
	var heroes: Array = []
	for cb: Node in party_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			heroes.append(String(cb.get_meta("character")))
	var sentries: Array = []
	for cb: Node in token_box.get_children():
		if cb is CheckBox and (cb as CheckBox).button_pressed:
			var tok := TableData.token(state, map_id, String(cb.get_meta("token")))
			if CombatRunner.character_of_token(state, tok).is_empty():
				sentries.append(String(cb.get_meta("token")))
	if heroes.is_empty() or sentries.is_empty():
		surprise_note.text = "Tick the heroes who sneak, and the monsters' tokens on the map they sneak past."
		return
	var r := link.check(link.runner.sentry_check(heroes, map_id, sentries))
	if not r.ok:
		return
	var res: Dictionary = r.value
	sneak_unaware.assign(res["unaware"])
	surprise_note.text = String(res["text"]) + (" Surprised: %d of %d." % [sneak_unaware.size(), sentries.size()] if not sneak_unaware.is_empty() else " Every sentry notices them.")


## The state with the tokens already planned in `planned` on the map (so the next group doesn't land on them).
func _with_tokens(state: Dictionary, planned: Array, map_id: String) -> Dictionary:
	var extra := {}
	for s: Variant in planned:
		var pl: Variant = (s as Dictionary).get("place") if s is Dictionary else null
		if pl is Dictionary:
			var at: Array = (pl as Dictionary).get("at", [])
			extra["plan_%d" % extra.size()] = {"x": float(at[0]), "y": float(at[1]), "size": String((pl as Dictionary).get("size", "medium"))}
	if extra.is_empty():
		return state
	var copy := state.duplicate(false)
	var table: Dictionary = (state.get("table", {}) as Dictionary).duplicate(true)
	copy["table"] = table
	var m := TableData.map_of(copy, map_id)
	if m.is_empty():
		return state
	if not (m.get("tokens") is Dictionary):
		m["tokens"] = {}
	(m["tokens"] as Dictionary).merge(extra)
	return copy


func _start() -> void:
	var list := specs()
	if list.is_empty():
		return
	var r: Result
	if adding:
		r = link.check(link.runner.add(list))
	else:
		var rules := {"nonlethal": true} if nonlethal_check != null and nonlethal_check.button_pressed else {}
		r = link.check(link.runner.start(list, name_field.text.strip_edges() if name_field != null else "", rules))
	if r.ok:
		pending.clear()
		started.emit()
