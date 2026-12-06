class_name TurnPlanner
extends VBoxContainer
## A player's turn, planned before it happens: how they approach it (one line), then the steps in order
## (Move, Action, Bonus action, Reaction, Free interaction, Say, Other), then "Send to the DM". The DM's
## answer comes back here: approved, approved with changes (shown), "rethink it" with a note, or declined.
##
## Works on a ClientSession (ClientSession.turn_request / turns), so it drops into any table screen.

var seat: ClientSession
var intent: LineEdit
var steps_box: VBoxContainer
var private_box: CheckBox
var send_button: Button
var status: Label
var roll_button: Button
## Phase 6.6: the DM's roll requests to this player ("Everyone, Perception"), each with its own Roll button.
var calls_box: VBoxContainer
## Phase 6.7: reaction prompts ("The guard leaves your reach: opportunity attack?") with a countdown.
var reactions_box: VBoxContainer
var _reaction_deadlines: Dictionary = {}  # prompt id -> local ticks when it closes
var _roll_id := ""
var warnings: Label
## "Playing as": shown when this person may act for more than one hero (a stand-in, or the DM).
var hero_pick: OptionButton

var _rows: Array[HBoxContainer] = []


func _init(at: ClientSession, title_text: String = "Your turn") -> void:
	seat = at
	name = "TurnPlanner"
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(Screen.label(title_text, &"H3"))
	var as_row := HBoxContainer.new()
	as_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	as_row.add_child(Screen.label("Playing as", &"Caption"))
	hero_pick = OptionButton.new()
	hero_pick.name = "PlayingAs"
	hero_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hero_pick.tooltip_text = "Act for any hero you control: your own, one you're standing in for, or (for the DM) anyone"
	as_row.add_child(hero_pick)
	add_child(as_row)
	add_child(Screen.label("Lay out what you want to do. The DM approves it (or suggests changes) before it happens.", &"Caption", true))
	intent = LineEdit.new()
	intent.name = "Intent"
	intent.placeholder_text = "How you approach it, e.g. \"Sneak round the crates and surprise the guard\""
	intent.max_length = TurnDesk.MAX_INTENT
	intent.tooltip_text = "One line on how you approach your turn. The DM reads this first."
	add_child(intent)
	steps_box = VBoxContainer.new()
	steps_box.add_theme_constant_override("separation", UiTokens.SPACE_1)
	add_child(steps_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	for pair: Array in [["move", "+ Move"], ["action", "+ Action"], ["bonus", "+ Bonus"], ["talk", "+ Say"], ["other", "+ Other"]]:
		var kind := String(pair[0])
		var add := Screen.button(String(pair[1]), &"FlatButton", func() -> void: add_step(kind))
		add.tooltip_text = "Add a %s step to your turn" % String(TurnDesk.KIND_NAMES[kind]).to_lower()
		row.add_child(add)
	add_child(row)
	warnings = Screen.label("", &"Caption", true)
	warnings.add_theme_color_override("font_color", UiTokens.WARNING)
	add_child(warnings)
	var send_row := HBoxContainer.new()
	send_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	private_box = CheckBox.new()
	private_box.text = "Only the DM sees this"
	private_box.tooltip_text = "For secret actions: other players' PCs never receive it."
	private_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	send_row.add_child(private_box)
	send_button = Screen.button("Send to the DM", &"PrimaryButton", send)
	send_button.name = "SendTurn"
	send_row.add_child(send_button)
	add_child(send_row)
	status = Screen.label("", &"", true)
	status.name = "TurnStatus"
	add_child(status)
	roll_button = Screen.button("🎲  Roll", &"PrimaryButton", roll_now)
	roll_button.name = "Roll"
	roll_button.tooltip_text = "Rolls on the DM's PC, sealed beforehand and mixed with a value from yours, so neither side picks the result. Anyone can check the receipt."
	roll_button.custom_minimum_size.y = 52
	roll_button.visible = false
	add_child(roll_button)
	calls_box = VBoxContainer.new()
	calls_box.name = "RollCalls"
	add_child(calls_box)
	reactions_box = VBoxContainer.new()
	reactions_box.name = "Reactions"
	add_child(reactions_box)
	move_child(reactions_box, 1)  # right under the title: a reaction can't wait
	var prefs := Screen.button("Reaction settings…", &"FlatButton", open_reaction_settings)
	prefs.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	prefs.tooltip_text = "For each kind of reaction: always ask me, never ask (let it pass), or use it automatically."
	add_child(prefs)
	add_step("move")
	add_step("action")
	seat.turns_changed.connect(_on_turns)
	seat.lobby_changed.connect(func(_v: Dictionary) -> void: _fill_heroes())
	_fill_heroes()
	_on_turns(seat.turns)


func add_step(kind: String, text: String = "") -> void:
	if _rows.size() >= TurnDesk.MAX_STEPS:
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var pick := OptionButton.new()
	for k in TurnDesk.KINDS:
		pick.add_item(String(TurnDesk.KIND_NAMES[k]))
		pick.set_item_metadata(pick.item_count - 1, k)
		if k == kind:
			pick.select(pick.item_count - 1)
	pick.custom_minimum_size.x = 170
	pick.tooltip_text = "What kind of step this is. A turn normally has movement, one action, one bonus action and one free interaction."
	pick.item_selected.connect(func(_i: int) -> void: _check())
	row.add_child(pick)
	var e := LineEdit.new()
	e.text = text
	e.placeholder_text = _hint(kind)
	e.max_length = TurnDesk.MAX_TEXT
	e.tooltip_text = _hint(kind)
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(e)
	var x := Screen.button("×", &"FlatButton", func() -> void:
		_rows.erase(row)
		row.queue_free()
		_check())
	x.tooltip_text = "Remove this step"
	row.add_child(x)
	steps_box.add_child(row)
	_rows.append(row)
	_check()


## The plan as the desk expects it.
func plan() -> Dictionary:
	var steps: Array = []
	for row in _rows:
		var pick := row.get_child(0) as OptionButton
		var e := row.get_child(1) as LineEdit
		steps.append({"kind": String(pick.get_item_metadata(pick.selected)), "text": e.text})
	var hero := String(hero_pick.get_item_metadata(hero_pick.selected)) if hero_pick.selected >= 0 else ""
	return {"intent": intent.text, "steps": steps, "private": private_box.button_pressed, "hero": hero}


## The heroes this person may act for (TableLobby.heroes_controlled_by), own hero first.
func _fill_heroes() -> void:
	var you: Dictionary = seat.lobby.get("you", {})
	var controls: Array = you.get("controls", [])
	var mine := String(you.get("seat", ""))
	var keep := String(hero_pick.get_item_metadata(hero_pick.selected)) if hero_pick.selected >= 0 else mine
	hero_pick.clear()
	var names := {}
	for s: Variant in seat.lobby.get("seats", []):
		names[String((s as Dictionary)["id"])] = String((s as Dictionary).get("character", ""))
	var ordered: Array = []
	if controls.has(mine):
		ordered.append(mine)
	for h: Variant in controls:
		if String(h) != mine:
			ordered.append(String(h))
	if ordered.is_empty():
		hero_pick.add_item("Yourself")
		hero_pick.set_item_metadata(0, "")
	for h: Variant in ordered:
		var hid := String(h)
		var tag := "" if hid == mine else ("  (standing in)" if not seat.is_dm() else "")
		hero_pick.add_item(String(names.get(hid, hid)) + tag)
		hero_pick.set_item_metadata(hero_pick.item_count - 1, hid)
		if hid == keep:
			hero_pick.select(hero_pick.item_count - 1)
	hero_pick.get_parent().visible = hero_pick.item_count > 1


func send() -> void:
	var c := TurnDesk.check(plan())
	if not c.ok:
		_show(c.message, UiTokens.WARNING)
		return
	var r := seat.turn_request("submit", plan())
	if not r.ok:
		_show(r.message, UiTokens.WARNING)
		return
	_show("Sent. Waiting for the DM…", UiTokens.INFO)


## Rolls what the DM asked for. The roll happens on the DM's PC (sealed beforehand); the seed we add here
## means not even the DM's PC alone decides the dice.
func roll_now() -> void:
	if _roll_id.is_empty():
		return
	roll_button.disabled = true
	var r := seat.turn_request("roll_now", {"id": _roll_id, "seed": Crypto.new().generate_random_bytes(8).hex_encode()})
	roll_button.disabled = false
	if not r.ok:
		_show(r.message, UiTokens.WARNING)


func _refresh_calls(calls: Array) -> void:
	for child in calls_box.get_children():
		child.queue_free()
	for c: Variant in calls:
		var call := c as Dictionary
		var t: Dictionary = (call.get("targets", [{}]) as Array)[0] if not (call.get("targets", []) as Array).is_empty() else {}
		var others := _others_text(call.get("others", []) as Array)
		if t.is_empty():
			# Not asked this time: the whole table still sees the group's rolls come in.
			if not others.is_empty():
				calls_box.add_child(Screen.label("%s: %s" % [call["label"], others], &"Muted", true))
			continue
		var res: Variant = t.get("result")
		if res is Dictionary:
			if String(call.get("status", "")) == "open":
				var wait := "You rolled %d for %s. Waiting for the others…" % [int((res as Dictionary).get("total", 0)), call["label"]]
				calls_box.add_child(Screen.label(wait + (("\n" + others) if not others.is_empty() else ""), &"Muted", true))
			continue
		if String(call.get("status", "")) != "open":
			continue
		var id := String(call["id"])
		var b := Screen.button("🎲  Roll %s%s" % [call["label"], ("  (DC %d)" % int(call["dc"])) if call.has("dc") and int(call.get("dc", 0)) > 0 else ""], &"PrimaryButton", func() -> void:
			seat.turn_request("call_roll", {"id": id, "seed": Crypto.new().generate_random_bytes(8).hex_encode()}))
		b.name = "CallRoll"
		b.custom_minimum_size.y = 52
		b.tooltip_text = "The DM asks for this roll. It's rolled on the DM's PC with your sheet's bonus, sealed beforehand and mixed with a value from yours."
		calls_box.add_child(b)


## "Sam 14, Kim …": the other targets of a roll call, with their totals once they've rolled.
func _others_text(others: Array) -> String:
	var parts: PackedStringArray = []
	for o: Variant in others:
		var od: Dictionary = o
		var r: Variant = od.get("result")
		parts.append("%s %s" % [String(od.get("name", "?")), str(int((r as Dictionary).get("total", 0))) if r is Dictionary else "…"])
	return ", ".join(parts)


func _refresh_reactions(prompts: Array, host_now: int) -> void:
	for child in reactions_box.get_children():
		child.queue_free()
	_reaction_deadlines.clear()
	for pv: Variant in prompts:
		var p := pv as Dictionary
		if String(p.get("status", "")) != "open":
			continue
		var id := String(p["id"])
		_reaction_deadlines[id] = Time.get_ticks_msec() + maxi(0, int(p["deadline_ms"]) - host_now)
		var panel := PanelContainer.new()
		panel.theme_type_variation = &"Sunken"
		var col := VBoxContainer.new()
		panel.add_child(col)
		var head := Screen.label("⚡  " + String(p["text"]), &"H3", true)
		head.add_theme_color_override("font_color", UiTokens.WARNING)
		col.add_child(head)
		var timer := Screen.label("", &"Caption")
		timer.name = "Countdown_" + id
		col.add_child(timer)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", UiTokens.SPACE_2)
		var use := Screen.button("Use it", &"PrimaryButton", func() -> void: seat.turn_request("react", {"id": id, "choice": "use"}))
		use.name = "UseReaction"
		use.tooltip_text = "Spend your reaction on this. You get one per round."
		row.add_child(use)
		var skip := Screen.button("Let it pass", &"", func() -> void: seat.turn_request("react", {"id": id, "choice": "pass"}))
		skip.tooltip_text = "Keep your reaction. If you don't answer before the timer ends, it passes."
		row.add_child(skip)
		col.add_child(row)
		reactions_box.add_child(panel)


func _process(_delta: float) -> void:
	for id: String in _reaction_deadlines:
		var l := reactions_box.find_child("Countdown_" + id, true, false) as Label
		if l != null:
			l.text = "%d s to decide" % maxi(0, int(ceil((int(_reaction_deadlines[id]) - Time.get_ticks_msec()) / 1000.0)))


## Each kind of reaction: always ask, never ask (let it pass), or use automatically.
func open_reaction_settings() -> void:
	var m := Modal.new()
	m.set_title("Reaction settings")
	m.set_message("When something triggers one of your reactions, Lantern can ask you, let it pass, or use it for you.")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	var prefs: Dictionary = seat.turns.get("reaction_prefs", {})
	for kind: String in TurnDesk.REACTION_KINDS:
		grid.add_child(Screen.label(String(TurnDesk.REACTION_KINDS[kind])))
		var pick := OptionButton.new()
		for pair: Array in [["ask", "Always ask me"], ["never", "Never ask (let it pass)"], ["auto", "Use it automatically"]]:
			pick.add_item(String(pair[1]))
			pick.set_item_metadata(pick.item_count - 1, String(pair[0]))
			if String(prefs.get(kind, "ask")) == String(pair[0]):
				pick.select(pick.item_count - 1)
		var k := kind
		pick.item_selected.connect(func(i: int) -> void: seat.turn_request("react_pref", {"kind": k, "mode": String(pick.get_item_metadata(i))}))
		grid.add_child(pick)
	m.body.add_child(grid)
	m.add_button("Done", true, &"PrimaryButton", true)
	m.open()


func withdraw(id: String) -> void:
	seat.turn_request("withdraw", {"id": id})


func _check() -> void:
	var steps: Array = []
	for row in _rows:
		var pick := row.get_child(0) as OptionButton
		steps.append({"kind": String(pick.get_item_metadata(pick.selected)), "text": "x"})
	warnings.text = "\n".join(TurnDesk.budget_warnings(steps))


func _on_turns(view: Dictionary) -> void:
	var mine: Dictionary = {}
	var playing_as := String(hero_pick.get_item_metadata(hero_pick.selected)) if hero_pick.selected >= 0 else ""
	for d: Variant in view.get("declarations", []):
		var dd := d as Dictionary
		if String(dd.get("actor", "")) == seat.actor and String(dd.get("hero", "")) == playing_as:
			mine = dd
	var mode := String(view.get("mode", "always"))
	visible = mode != "off"
	var spot := String(view.get("spotlight", ""))
	send_button.disabled = mode == "combat" and bool(view.get("in_combat", false)) and not spot.is_empty() and spot != seat.actor
	send_button.tooltip_text = "It isn't your turn yet: plan ahead, and send it when it is." if send_button.disabled else "Send your plan to the DM"
	roll_button.visible = false
	_refresh_calls(view.get("calls", []) as Array)
	_refresh_reactions(view.get("reactions", []) as Array, int(view.get("now_ms", 0)))
	if mine.is_empty():
		return
	var note := String(mine.get("note", ""))
	var spec: Dictionary = mine.get("roll", {})
	match String(mine.get("status", "")):
		"pending":
			_show("Sent. Waiting for the DM…", UiTokens.INFO)
		"approved":
			_show("✓  Approved%s Go ahead!" % (": " + note + "." if not note.is_empty() else "."), UiTokens.SUCCESS)
		"changed":
			_show("✓  Approved with changes: %s%s" % [TurnDesk.summary(mine), ("  (" + note + ")") if not note.is_empty() else ""], UiTokens.SUCCESS)
		"revise":
			_show("The DM asks you to rethink it%s Change the steps and send it again." % (": " + note + "." if not note.is_empty() else "."), UiTokens.WARNING)
		"declined":
			_show("Declined%s" % (": " + note if not note.is_empty() else "."), UiTokens.DANGER)
		"held":
			_show("The DM is holding your turn for a moment%s" % (": " + note if not note.is_empty() else "."), UiTokens.INFO)
		"roll":
			_roll_id = String(mine["id"])
			roll_button.visible = true
			roll_button.text = "🎲  Roll %s%s" % [spec.get("label", ""), "  (contested)" if bool(spec.get("contested", false)) else ""]
			_show("The DM asks for a %s roll%s%s" % [spec.get("label", ""), ("  ·  DC %d" % int(spec["dc"])) if spec.has("dc") and int(spec.get("dc", 0)) > 0 else "", (": " + note) if not note.is_empty() else "."], UiTokens.INFO)
		"rolled":
			var res: Dictionary = spec.get("result", {})
			_show("You rolled %d for %s%s. The DM decides what happens…" % [int(res.get("total", 0)), spec.get("label", ""), (" (natural %d)" % int(res["natural"])) if int(res.get("natural", 0)) > 0 else ""], UiTokens.INFO)
		"done":
			if mine.has("success"):
				_show(("Success!" if bool(mine["success"]) else "It doesn't work out.") + ("  " + note if not note.is_empty() else ""), UiTokens.SUCCESS if bool(mine["success"]) else UiTokens.WARNING)
			else:
				_show("Done. Plan your next turn whenever you're ready.", UiTokens.TEXT_MUTED)


func _show(text: String, color: Color) -> void:
	status.text = text
	status.add_theme_color_override("font_color", color)


static func _hint(kind: String) -> String:
	match kind:
		"move": return "Where to, e.g. \"to the door, staying behind cover\""
		"action": return "e.g. \"Attack the guard with my spear\" or \"Cast Shield of Faith on Brisky\""
		"bonus": return "e.g. \"Second Wind\""
		"reaction": return "e.g. \"If anyone runs past me, opportunity attack\""
		"free": return "e.g. \"Draw my sword\" or \"Open the door\""
		"talk": return "What you say"
	return "Anything else"
