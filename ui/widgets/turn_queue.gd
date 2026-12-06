class_name TurnQueue
extends VBoxContainer
## The DM's side of turn declarations: each player's plan as a card (overview, steps, the turn-budget
## advice), with Approve, Change, Ask to rethink and Decline, and a note the player sees. Approved turns
## move to "Happening now" until the DM marks them done. The spotlight picker says whose turn it is.

var seat: ClientSession
var list: VBoxContainer
var spotlight: OptionButton
var combat: CheckButton
var empty_label: Label
var presets: OptionButton
var calls_box: VBoxContainer
var passives_box: GridContainer
var _fudging := "never"


func _init(at: ClientSession) -> void:
	seat = at
	name = "TurnQueue"
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(Screen.label("Declared turns", &"H3"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	row.add_child(Screen.label("Whose turn:", &"Caption"))
	spotlight = OptionButton.new()
	spotlight.name = "Spotlight"
	spotlight.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spotlight.item_selected.connect(func(_i: int) -> void: _send_spotlight())
	row.add_child(spotlight)
	combat = CheckButton.new()
	combat.text = "Combat"
	combat.tooltip_text = "On: only the player whose turn it is can declare. Off: anyone can, any time."
	combat.toggled.connect(func(_on: bool) -> void: _send_spotlight())
	row.add_child(combat)
	add_child(row)
	var ask_row := HBoxContainer.new()
	ask_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var ask := Screen.button("🎲  Ask for a roll…", &"PrimaryButton", func() -> void: ask_for_roll(""))
	ask.name = "AskForRoll"
	ask.tooltip_text = "Ask one, several or every player for a check or save: open, secret (rolled behind your screen) or as a group check."
	ask_row.add_child(ask)
	presets = OptionButton.new()
	presets.name = "RollPresets"
	presets.tooltip_text = "Your quick picks (edit them under Edit setup → At the table → Your roll presets)"
	presets.item_selected.connect(func(i: int) -> void:
		if i > 0:
			ask_for_roll(presets.get_item_text(i))
		presets.select(0))
	ask_row.add_child(presets)
	add_child(ask_row)
	calls_box = VBoxContainer.new()
	calls_box.add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(calls_box)
	passives_box = GridContainer.new()
	passives_box.columns = 4
	passives_box.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	passives_box.tooltip_text = "Passive scores (10 + the check's modifier), from each hero's sheet. Only you see these."
	add_child(passives_box)
	empty_label = Screen.label("No declarations yet. When a player sends their turn, it appears here for you to approve.", &"Caption", true)
	add_child(empty_label)
	list = VBoxContainer.new()
	list.add_theme_constant_override("separation", UiTokens.SPACE_3)
	add_child(list)
	seat.turns_changed.connect(refresh)
	seat.lobby_changed.connect(func(_v: Dictionary) -> void: _fill_spotlight())
	_fill_spotlight()
	refresh(seat.turns)


func refresh(view: Dictionary) -> void:
	for child in list.get_children():
		child.queue_free()
	var shown := 0
	var decls: Array = view.get("declarations", [])
	for i in range(decls.size() - 1, -1, -1):
		var d := decls[i] as Dictionary
		var s := String(d.get("status", ""))
		if s in ["pending", "approved", "changed", "roll", "rolled", "held"]:
			list.add_child(_card(d))
			shown += 1
	empty_label.visible = shown == 0
	_fudging = String(view.get("fudging", "never"))
	combat.set_pressed_no_signal(bool(view.get("in_combat", false)))
	_refresh_calls(view.get("calls", []) as Array)
	_refresh_passives(view.get("passives", {}) as Dictionary)
	_refresh_presets()
	var spot := String(view.get("spotlight", ""))
	for i in spotlight.item_count:
		if String(spotlight.get_item_metadata(i)) == spot:
			spotlight.select(i)


func _card(d: Dictionary) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Sunken"
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_1)
	panel.add_child(col)
	var id := String(d["id"])
	var status := String(d.get("status", ""))
	var head := "%s%s" % [d.get("name", "?"), "  ·  only you see this" if bool(d.get("private", false)) else ""]
	match status:
		"approved", "changed": head += "  ·  happening now"
		"roll": head += "  ·  waiting for the roll"
		"rolled": head += "  ·  rolled: your call"
		"held": head += "  ·  on hold"
	col.add_child(Screen.label(head, &"H3"))
	if not String(d.get("intent", "")).is_empty():
		col.add_child(Screen.label(String(d["intent"]), &"Muted", true))
	var steps: Array = d.get("dm_steps", []) if not (d.get("dm_steps", []) as Array).is_empty() else d.get("steps", [])
	for s: Variant in steps:
		var step := s as Dictionary
		col.add_child(Screen.label("•  %s: %s" % [TurnDesk.KIND_NAMES.get(String(step["kind"]), "Other"), step["text"]], &"", true))
	for w: Variant in d.get("warnings", []):
		var l := Screen.label("⚠  " + str(w), &"Caption", true)
		l.add_theme_color_override("font_color", UiTokens.WARNING)
		col.add_child(l)
	var note := LineEdit.new()
	note.placeholder_text = "Note to the player (optional), e.g. \"The guard is out of reach: you can get to the crates\""
	note.max_length = TurnDesk.MAX_TEXT
	note.tooltip_text = "The player reads this note with your ruling."
	col.add_child(note)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	if d.has("roll"):
		col.add_child(_roll_line(d["roll"] as Dictionary))
	if status in ["pending", "held"]:
		var ok := Screen.button("Just do it", &"PrimaryButton", func() -> void: _answer("approve", id, note.text))
		ok.name = "Approve"
		ok.tooltip_text = "It happens as declared. The player is told to go ahead."
		row.add_child(ok)
		var change := Screen.button("Change…", &"", func() -> void: _change(d, note.text))
		change.tooltip_text = "Edit the steps as they'll really happen, then approve your version. The player sees it."
		row.add_child(change)
		var roll := Screen.button("Roll for it…", &"", func() -> void: _ask_roll(d, note.text, false))
		roll.name = "RollForIt"
		roll.tooltip_text = "Ask for a check: the skill, a DC (secret unless you say otherwise) and any advantage. Their sheet's bonus is added."
		row.add_child(roll)
		for spec: Array in [
			["Contested…", &"", func() -> void: _ask_roll(d, note.text, true), "Their roll against an opponent's. You roll the opponent's side secretly on your PC."],
			["Clarify", &"", func() -> void: _answer("revise", id, note.text), "Send it back with your note so they can rethink it."],
			["Can't", &"FlatButton", func() -> void: _answer("decline", id, note.text), "It can't happen. Your note tells them why."]]:
			var b := Screen.button(String(spec[0]), spec[1] as StringName, spec[2] as Callable)
			b.tooltip_text = String(spec[3])
			row.add_child(b)
		if status == "pending":
			var hold := Screen.button("Hold", &"FlatButton", func() -> void: _answer("hold", id, note.text))
			hold.tooltip_text = "Park it and come back to it later, e.g. a readied action or a reply that needs a moment."
			row.add_child(hold)
		var earlier := _earlier_roll(d)
		if not earlier.is_empty():
			var ride := Screen.button("Let it ride (%s %d)" % [earlier["label"], int(earlier["total"])], &"FlatButton", func() -> void: _answer("ride", id, note.text, {"from": earlier["id"]}))
			ride.tooltip_text = "Use their earlier roll instead of rolling again"
			row.add_child(ride)
	elif status == "roll":
		row.add_child(Screen.label("Waiting for %s to roll…" % d.get("name", "the player"), &"Muted"))
	elif status == "rolled":
		var spec_r: Dictionary = d.get("roll", {})
		if _fudging == "openly" and spec_r.get("result") is Dictionary:
			var adj_p := Screen.button("Adjust their roll…", &"FlatButton", func() -> void: _adjust({"id": id, "side": "player"}, int((spec_r["result"] as Dictionary).get("total", 0)), "%s's %s" % [d.get("name", "?"), spec_r.get("label", "")]))
			adj_p.tooltip_text = "Change the player's total. The table is told (this table's rule: openly)."
			row.add_child(adj_p)
		if _fudging != "never" and spec_r.get("opposed") is Dictionary:
			var adj_o := Screen.button("Adjust the opponent…", &"FlatButton", func() -> void: _adjust({"id": id, "side": "opponent"}, int((spec_r["opposed"] as Dictionary).get("total", 0)), String(spec_r.get("opponent", "the opponent"))))
			adj_o.tooltip_text = "Change the opponent's hidden total. %s" % ("The table is told." if _fudging == "openly" else "Nobody is told.")
			row.add_child(adj_o)
		var yes := Screen.button("Success", &"PrimaryButton", func() -> void: _answer("resolve", id, note.text, {"success": true}))
		yes.name = "ResolveSuccess"
		yes.tooltip_text = "It works. The player is told, with your note."
		row.add_child(yes)
		var no := Screen.button("Failure", &"", func() -> void: _answer("resolve", id, note.text, {"success": false}))
		no.tooltip_text = "It doesn't work out. The player is told, with your note."
		row.add_child(no)
	else:
		var done := Screen.button("Done: it happened", &"", func() -> void: _answer("done", id, ""))
		done.name = "Done"
		done.tooltip_text = "Mark it as happened. It leaves your queue; the table's feed keeps it."
		row.add_child(done)
	col.add_child(row)
	return panel


func _answer(op: String, id: String, note: String, extra: Dictionary = {}) -> void:
	var args := {"id": id, "note": note}
	args.merge(extra)
	var r := seat.turn_request(op, args)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)


## Recent roll calls: who rolled what, who's still to roll (Roll for them), the group verdict, Close.
func _refresh_calls(calls: Array) -> void:
	for child in calls_box.get_children():
		child.queue_free()
	var shown := 0
	for i in range(calls.size() - 1, -1, -1):
		var call := calls[i] as Dictionary
		if shown >= 3:
			break
		shown += 1
		var panel := PanelContainer.new()
		panel.theme_type_variation = &"Sunken"
		var col := VBoxContainer.new()
		panel.add_child(col)
		var head := "🎲  %s%s%s%s" % [call["label"], "  ·  secret" if bool(call.get("secret", false)) else "", "  ·  group" if bool(call.get("group", false)) else "",
			("  ·  DC %d" % int(call["dc"])) if int(call.get("dc", 0)) > 0 else ""]
		if call.has("group_success"):
			head += "  ·  the group %s" % ("succeeds" if bool(call["group_success"]) else "fails")
		col.add_child(Screen.label(head, &"H3"))
		var id := String(call["id"])
		for tv: Variant in call.get("targets", []):
			var t := tv as Dictionary
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", UiTokens.SPACE_2)
			var res: Variant = t.get("result")
			var text := String(t.get("name", "?")) + ": "
			if res is Dictionary:
				text += "%d" % int((res as Dictionary).get("total", 0))
				if t.has("beats_dc"):
					text += "  ✓" if bool(t["beats_dc"]) else "  ✗"
			else:
				text += "waiting…"
			var l := Screen.label(text)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(l)
			if res is Dictionary and (_fudging == "openly" or (_fudging == "privately" and bool(call.get("secret", false)))):
				var who_adj := String(t["actor"])
				var adj := Screen.button("Adjust…", &"FlatButton", func() -> void: _adjust({"call": id, "who": who_adj}, int((res as Dictionary).get("total", 0)), "%s's %s" % [t.get("name", "?"), call["label"]]))
				adj.tooltip_text = "Change this total. %s" % ("The table is told." if _fudging == "openly" else "Players never see this roll, so nobody is told.")
				row.add_child(adj)
			if not (res is Dictionary) and String(call.get("status", "")) == "open":
				var who := String(t["actor"])
				var for_them := Screen.button("Roll for them", &"FlatButton", func() -> void: seat.turn_request("call_roll", {"id": id, "who": who}))
				for_them.tooltip_text = "Roll this for them (AFK, or their connection dropped). Uses their sheet's bonus."
				row.add_child(for_them)
			col.add_child(row)
		if String(call.get("status", "")) == "open":
			var close := Screen.button("Close", &"FlatButton", func() -> void: seat.turn_request("call_close", {"id": id}))
			close.tooltip_text = "End this roll; anyone who hasn't rolled is left out."
			col.add_child(close)
		calls_box.add_child(panel)


func _refresh_passives(passives: Dictionary) -> void:
	for child in passives_box.get_children():
		child.queue_free()
	if passives.is_empty():
		return
	for h: String in ["Passive", "Perception", "Insight", "Investigation"]:
		passives_box.add_child(Screen.label(h, &"Caption"))
	for hero: String in passives:
		var row := passives_box
		var p := passives[hero] as Dictionary
		row.add_child(Screen.label(String(p.get("name", hero))))
		for k: String in ["perception", "insight", "investigation"]:
			row.add_child(Screen.label(str(int(p.get(k, 10))), &"Value"))


func _refresh_presets() -> void:
	var list: Array = (seat.lobby.get("setup", {}) as Dictionary).get("play/roll_presets", [])
	presets.clear()
	presets.add_item("Quick roll…")
	for line: Variant in list:
		presets.add_item(str(line))


## "Ask for a roll": who, the check, DC (secret by default), secret or group, advantage. `preset_line` like
## "Everyone: Stealth group DC 12" or "Secret: Perception" fills the dialog in.
func ask_for_roll(preset_line: String) -> void:
	var m := Modal.new()
	m.name = "RollCall"
	m.set_title("Ask for a roll")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	grid.add_child(Screen.label("Who"))
	var who_box := VBoxContainer.new()
	var everyone := CheckBox.new()
	everyone.text = "Everyone at the table"
	everyone.button_pressed = true
	who_box.add_child(everyone)
	var picks: Array[CheckBox] = []
	for p: Variant in seat.lobby.get("people", []):
		var pd := p as Dictionary
		if String(pd.get("role", "")) == "player":
			var cb := CheckBox.new()
			cb.text = String(pd["name"])
			cb.set_meta(&"actor", String(pd["actor"]))
			cb.disabled = true
			who_box.add_child(cb)
			picks.append(cb)
	everyone.toggled.connect(func(on: bool) -> void:
		for cb in picks:
			cb.disabled = on)
	grid.add_child(who_box)
	var check := OptionButton.new()
	for s in TableSetup.SKILLS:
		check.add_item(s)
	for ability: String in ["Strength", "Dexterity", "Constitution", "Intelligence", "Wisdom", "Charisma"]:
		check.add_item("%s check" % ability)
		check.add_item("%s save" % ability)
	grid.add_child(Screen.label("Check"))
	grid.add_child(check)
	var dc := NumberField.new(0, 0, 40)
	grid.add_child(Screen.label("DC (0 = none)"))
	grid.add_child(dc)
	var hidden := CheckBox.new()
	hidden.text = "Keep the DC secret"
	hidden.button_pressed = true
	var secret := CheckBox.new()
	secret.text = "Roll it secretly (behind the screen: players never know)"
	var group := CheckBox.new()
	group.text = "Group check (the group succeeds if at least half do)"
	for cb: CheckBox in [hidden, secret, group]:
		grid.add_child(Screen.label(""))
		grid.add_child(cb)
	m.body.add_child(grid)
	var line := preset_line.to_lower()
	if not line.is_empty():
		for i in check.item_count:
			if line.contains(check.get_item_text(i).to_lower()):
				check.select(i)
		secret.button_pressed = line.begins_with("secret") or line.contains(" secret")
		group.button_pressed = line.contains("group")
		var at := line.find("dc ")
		if at != -1:
			dc.set_value(line.substr(at + 3).to_int())
	var go := m.add_button("Ask", true, &"PrimaryButton", true)
	go.name = "AskCall"
	m.add_button("Cancel", false)
	go.pressed.connect(func() -> void:
		var who: Array = ["all"]
		if not everyone.button_pressed:
			who = []
			for cb in picks:
				if cb.button_pressed:
					who.append(String(cb.get_meta(&"actor")))
		seat.turn_request("call", {"who": who, "label": check.get_item_text(check.selected), "dc": dc.value,
			"dc_hidden": hidden.button_pressed, "secret": secret.button_pressed, "group": group.button_pressed}))
	m.open()


## Phase 6.9: change a total, as the table's rule allows. `where` goes to the host's "override" op.
func _adjust(where: Dictionary, current: int, what: String) -> void:
	var m := Modal.new()
	m.set_title("Adjust %s" % what)
	m.set_message("Rolled %d. %s" % [current, "The table will be told the old and new totals." if _fudging == "openly" else "Players never see this roll; the change is in your private log."])
	var total := NumberField.new(current, -20, 80)
	m.body.add_child(total)
	var note := LineEdit.new()
	note.placeholder_text = "Why (optional; in your log, and told to the table if open)"
	m.body.add_child(note)
	var ok := m.add_button("Change it", true, &"PrimaryButton", true)
	m.add_button("Cancel", false)
	ok.pressed.connect(func() -> void:
		var args := where.duplicate()
		args["total"] = total.value
		args["note"] = note.text
		seat.turn_request("override", args))
	m.open()


## The roll in one line for the DM: check, dice, result, DC and the opponent's roll.
static func _roll_line(spec: Dictionary) -> Label:
	var text := "🎲  %s" % spec.get("label", "?")
	if int(spec.get("dc", 0)) > 0:
		text += "  ·  DC %d%s" % [int(spec["dc"]), " (hidden)" if bool(spec.get("dc_hidden", true)) else ""]
	var res: Variant = spec.get("result")
	if res is Dictionary:
		var r := res as Dictionary
		text += "  ·  rolled %d" % int(r.get("total", 0))
		if int(r.get("natural", 0)) > 0:
			text += " (natural %d)" % int(r["natural"])
		if spec.has("beats_dc"):
			text += "  ·  %s" % ("beats the DC" if bool(spec["beats_dc"]) else "misses the DC")
	var opp: Variant = spec.get("opposed")
	if opp is Dictionary:
		text += "  ·  %s rolled %d: %s" % [spec.get("opponent", "opponent"), int((opp as Dictionary).get("total", 0)), "they win" if not bool(spec.get("wins", false)) else "the player wins"]
	if not str(spec.get("ridden_from", "")).is_empty():
		text += "  ·  let it ride"
	var l := Screen.label(text, &"", true)
	l.add_theme_color_override("font_color", UiTokens.ACCENT)
	return l


## This actor's most recent rolled check, for "Let it ride". {} if none.
func _earlier_roll(d: Dictionary) -> Dictionary:
	var decls: Array = seat.turns.get("declarations", [])
	for i in range(decls.size() - 1, -1, -1):
		var e := decls[i] as Dictionary
		if e.get("id") == d.get("id") or String(e.get("actor", "")) != String(d.get("actor", "")):
			continue
		var spec: Variant = e.get("roll")
		if spec is Dictionary and (spec as Dictionary).get("result") is Dictionary:
			return {"id": e["id"], "label": (spec as Dictionary)["label"], "total": int(((spec as Dictionary)["result"] as Dictionary).get("total", 0))}
	return {}


## "Roll for it" / "Contested": the check, the DC (hidden by default), advantage, and the opponent.
func _ask_roll(d: Dictionary, note_text: String, contested: bool) -> void:
	var m := Modal.new()
	m.name = "RollPrompt"
	m.set_title(("Contested roll for %s" if contested else "Roll for it: %s") % d.get("name", ""))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	var check := OptionButton.new()
	check.name = "Check"
	for s in TableSetup.SKILLS:
		check.add_item(s)
	for ability: String in ["Strength", "Dexterity", "Constitution", "Intelligence", "Wisdom", "Charisma"]:
		check.add_item("%s check" % ability)
		check.add_item("%s save" % ability)
	grid.add_child(Screen.label("Check"))
	grid.add_child(check)
	var dc := NumberField.new(15, 0, 40)
	grid.add_child(Screen.label("DC (0 = none)" if not contested else "Their bonus"))
	grid.add_child(dc)
	# Both rows always join the dialog (a control never added to the tree would leak), shown as they apply.
	var hidden := CheckBox.new()
	hidden.text = "Keep the DC secret"
	hidden.button_pressed = true
	var hidden_label := Screen.label("")
	grid.add_child(hidden_label)
	grid.add_child(hidden)
	hidden_label.visible = not contested
	hidden.visible = not contested
	var opponent := LineEdit.new()
	opponent.placeholder_text = "Who they're up against, e.g. Guard's Perception"
	var opponent_label := Screen.label("Opponent")
	grid.add_child(opponent_label)
	grid.add_child(opponent)
	opponent_label.visible = contested
	opponent.visible = contested
	var adv := LineEdit.new()
	adv.placeholder_text = "Reasons for advantage, comma separated"
	grid.add_child(Screen.label("Advantage"))
	grid.add_child(adv)
	var dis := LineEdit.new()
	dis.placeholder_text = "Reasons for disadvantage"
	grid.add_child(Screen.label("Disadvantage"))
	grid.add_child(dis)
	m.body.add_child(grid)
	m.body.add_child(Screen.label("Their sheet's bonus for the check is added automatically. Every roll comes with a receipt anyone can verify.", &"Caption", true))
	var id := String(d["id"])
	var go := m.add_button("Ask for the roll", true, &"PrimaryButton", true)
	go.name = "AskRoll"
	m.add_button("Cancel", false)
	go.pressed.connect(func() -> void:
		var args := {"label": check.get_item_text(check.selected), "advantage": _reasons(adv.text), "disadvantage": _reasons(dis.text)}
		if contested:
			args["opponent"] = opponent.text
			args["opponent_bonus"] = dc.value
		else:
			args["dc"] = dc.value
			args["dc_hidden"] = hidden.button_pressed
		_answer("contested" if contested else "roll", id, note_text, args))
	m.open()


static func _reasons(text: String) -> Array:
	var out: Array = []
	for part in text.split(","):
		if not part.strip_edges().is_empty():
			out.append(part.strip_edges())
	return out


## Edit the player's steps, then approve the DM's version.
func _change(d: Dictionary, note_text: String) -> void:
	var m := Modal.new()
	m.set_title("Change %s's turn" % d.get("name", ""))
	m.set_message("Edit the steps as they'll actually happen. The player sees your version and your note.")
	var box := TextEdit.new()
	box.custom_minimum_size = Vector2(620, 220)
	var lines := PackedStringArray()
	for s: Variant in d.get("steps", []):
		var step := s as Dictionary
		lines.append("%s: %s" % [step["kind"], step["text"]])
	box.text = "\n".join(lines)
	m.body.add_child(Screen.label("One step per line, as kind: text. Kinds: %s." % ", ".join(TurnDesk.KINDS), &"Caption", true))
	m.body.add_child(box)
	var id := String(d["id"])
	var ok := m.add_button("Approve my version", true, &"PrimaryButton", true)
	m.add_button("Cancel", false)
	ok.pressed.connect(func() -> void:
		var steps: Array = []
		for line in box.text.split("\n"):
			var kind := line.get_slice(":", 0).strip_edges().to_lower()
			var text := line.substr(line.find(":") + 1).strip_edges() if line.contains(":") else line.strip_edges()
			steps.append({"kind": kind if TurnDesk.KINDS.has(kind) else "other", "text": text})
		_answer("change", id, note_text, {"steps": steps}))
	m.open()


func _fill_spotlight() -> void:
	var keep := String(spotlight.get_item_metadata(spotlight.selected)) if spotlight.selected >= 0 else ""
	spotlight.clear()
	spotlight.add_item("Anyone (out of combat)")
	spotlight.set_item_metadata(0, "")
	for p: Variant in seat.lobby.get("people", []):
		var who := p as Dictionary
		if String(who.get("role", "")) == "player":
			spotlight.add_item(String(who["name"]))
			spotlight.set_item_metadata(spotlight.item_count - 1, String(who["actor"]))
			if String(who["actor"]) == keep:
				spotlight.select(spotlight.item_count - 1)


func _send_spotlight() -> void:
	var actor := String(spotlight.get_item_metadata(spotlight.selected)) if spotlight.selected >= 0 else ""
	seat.turn_request("spotlight", {"actor": actor, "combat": combat.button_pressed})
