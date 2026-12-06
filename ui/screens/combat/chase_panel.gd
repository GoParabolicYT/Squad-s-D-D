class_name ChasePanel
extends VBoxContainer
## The DM's chase tracker (D2-SYS-61), at the foot of the Damage & effects box: start a chase with the ticked
## creatures fleeing; then one row per runner with its distance band to the other side, its free Dashes left,
## and Run / Dash / Complication / -10 ft / Out buttons. See CombatChase for the rules.

var link: CombatLink
var lead: NumberField
var _rows: VBoxContainer


func _init(combat_link: CombatLink) -> void:
	link = combat_link
	name = "Chase"
	add_theme_constant_override("separation", UiTokens.SPACE_1)


## Rebuilds from the state; `ticked`: the order's ticked creatures (the quarry when a chase starts).
func refresh(ticked: Array) -> void:
	CombatUi.clear(self)
	var state := link.state()
	add_child(CombatUi.label("Chase", &"H3", false, "An optional tracker for a chase: distances, Dashes and exhaustion, complications."))
	if not CombatChase.is_on(state):
		var r := CombatUi.row()
		add_child(r)
		r.add_child(CombatUi.label("Head start", &"Caption"))
		lead = NumberField.new(30, 0, 500)
		lead.tooltip_text = "Feet between the quarry and the pursuers when it starts."
		r.add_child(lead)
		var start := CombatUi.button("Start a chase: the ticked flee", &"", func() -> void:
			link.request(CombatModule.CHASE, {"op": "start", "quarry": ticked, "lead": lead.value}),
			"The ticked creatures flee; everyone else still up gives chase.")
		start.name = "StartChase"
		start.disabled = ticked.is_empty()
		add_child(start)
		return
	_rows = CombatUi.column(UiTokens.SPACE_1)
	add_child(_rows)
	var rows: Dictionary = CombatChase.chase(state)["rows"]
	for id: Variant in rows:
		_row(state, String(id), rows[id] as Dictionary)
	var end := CombatUi.button("End the chase", &"FlatButton", func() -> void: link.request(CombatModule.CHASE, {"op": "end"}))
	end.name = "EndChase"
	add_child(end)


func _row(state: Dictionary, id: String, r: Dictionary) -> void:
	var c := CombatState.combatant(state, id)
	if c.is_empty():
		return
	var g := CombatChase.gap(state, id)
	var free := CombatChase.free_dashes(state, c)
	var left := maxi(0, free - int(r.get("dashes", 0)))
	var side := "flees" if String(r.get("side", "")) == "quarry" else "chases"
	var line := "%s %s · %d ft · %s%s · %d free Dash%s left" % [c.get("name", ""), side, int(r.get("ft", 0)), CombatChase.band(g),
		(" (%d ft)" % g) if g >= 0 else "", left, "" if left == 1 else "es"]
	_rows.add_child(CombatUi.label(line, &"", true))
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	_rows.add_child(flow)
	flow.add_child(CombatUi.button("Run", &"FlatButton", func() -> void: link.check(link.runner.chase_move(id, false)), "Its speed in feet."))
	flow.add_child(CombatUi.button("Dash", &"FlatButton", func() -> void: link.check(link.runner.chase_move(id, true)),
		"Twice its speed. Past its free Dashes, a DC 10 Constitution check or a level of exhaustion."))
	flow.add_child(CombatUi.button("Complication", &"FlatButton", func() -> void: link.check(link.runner.chase_complication(id)),
		"At the end of its turn: a d20, and on 1-4 something gets in the way."))
	flow.add_child(CombatUi.button("-10 ft", &"FlatButton", func() -> void: link.request(CombatModule.CHASE, {"op": "shift", "id": id, "ft": -10}),
		"A complication costs it ground."))
	flow.add_child(CombatUi.button("Out", &"FlatButton", func() -> void: link.request(CombatModule.CHASE, {"op": "drop", "id": id}),
		"Caught, or gives up: it leaves the chase."))
