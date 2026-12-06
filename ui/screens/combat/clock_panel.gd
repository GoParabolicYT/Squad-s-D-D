class_name ClockPanel
extends VBoxContainer
## The DM's clocks (D5-SYS-10), below the chase in the Damage & effects box: a ritual, rising water, help on the
## way. Add one (a name, its stages, rounds per stage, whether players read its lines); each running clock shows
## where it stands with Set back (disrupted), Move on and Stop. Each new round moves them on by itself. See
## CombatClocks for the rules.

var link: CombatLink
var clock_name: LineEdit
var stages: NumberField
var every: NumberField
var visible_check: CheckBox
var challenge_name: LineEdit
var need: NumberField
var fails: NumberField


func _init(combat_link: CombatLink) -> void:
	link = combat_link
	name = "Clocks"
	add_theme_constant_override("separation", UiTokens.SPACE_1)


func refresh() -> void:
	CombatUi.clear(self)
	var state := link.state()
	add_child(CombatUi.label("Clocks", &"H3", false, "A ritual, a flood, help on the way: it moves on a stage every few rounds, and the heroes can set it back."))
	var all := CombatClocks.clocks(state)
	for k: Variant in all:
		_row(all[k] as Dictionary)
	var r := HFlowContainer.new()
	r.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	add_child(r)
	clock_name = LineEdit.new()
	clock_name.name = "ClockName"
	clock_name.placeholder_text = "The ritual"
	clock_name.custom_minimum_size = Vector2(140, UiTokens.TARGET_MIN)
	r.add_child(clock_name)
	r.add_child(CombatUi.label("Stages", &"Caption"))
	stages = NumberField.new(4, 1, CombatClocks.MAX_STAGES)
	stages.tooltip_text = "How many stages until it's complete."
	r.add_child(stages)
	r.add_child(CombatUi.label("Rounds each", &"Caption"))
	every = NumberField.new(1, 1, CombatClocks.MAX_EVERY)
	every.tooltip_text = "Rounds per stage."
	r.add_child(every)
	visible_check = CheckBox.new()
	visible_check.text = "Players see it"
	visible_check.tooltip_text = "Its lines go in the players' log too."
	r.add_child(visible_check)
	var add := CombatUi.button("Start a clock", &"FlatButton", _add, "It starts at stage 0 and moves on at the top of each round.")
	add.name = "AddClock"
	r.add_child(add)
	# A skill challenge (D5-SYS-03): so many successes before so many failures; mark each check's result.
	var c := HFlowContainer.new()
	c.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	add_child(c)
	challenge_name = LineEdit.new()
	challenge_name.name = "ChallengeName"
	challenge_name.placeholder_text = "The climb"
	challenge_name.custom_minimum_size = Vector2(140, UiTokens.TARGET_MIN)
	c.add_child(challenge_name)
	c.add_child(CombatUi.label("Successes", &"Caption"))
	need = NumberField.new(4, 1, CombatClocks.MAX_NEED)
	need.tooltip_text = "Successes it needs."
	c.add_child(need)
	c.add_child(CombatUi.label("before failures", &"Caption"))
	fails = NumberField.new(3, 1, CombatClocks.MAX_NEED)
	fails.tooltip_text = "Failures that end it."
	c.add_child(fails)
	var start := CombatUi.button("Start a challenge", &"FlatButton", _add_challenge,
		"A skill challenge: after each check, mark a success or a failure. The players read its lines.")
	start.name = "AddChallenge"
	c.add_child(start)


func _add() -> void:
	var nm := clock_name.text.strip_edges()
	link.request(CombatModule.CLOCK, {"op": "add", "name": nm if not nm.is_empty() else "The ritual", "stages": stages.value,
		"every": every.value, "visible": visible_check.button_pressed})


func _add_challenge() -> void:
	var nm := challenge_name.text.strip_edges()
	link.request(CombatModule.CLOCK, {"op": "add", "kind": "challenge", "name": nm if not nm.is_empty() else "The challenge", "need": need.value,
		"fails": fails.value, "visible": true})


func _row(clk: Dictionary) -> void:
	var id := String(clk.get("id", ""))
	add_child(CombatUi.label("%s · %s" % [clk.get("name", ""), CombatClocks.status(clk)], &"", true))
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", UiTokens.SPACE_1)
	add_child(flow)
	if CombatClocks.is_challenge(clk):
		if not bool(clk.get("done", false)):
			var ok := CombatUi.button("Success", &"FlatButton", func() -> void: link.request(CombatModule.CLOCK, {"op": "mark", "id": id, "result": "success"}),
				"A check toward it succeeded.")
			ok.name = "ChallengeOk_" + id
			flow.add_child(ok)
			var bad := CombatUi.button("Failure", &"FlatButton", func() -> void: link.request(CombatModule.CLOCK, {"op": "mark", "id": id, "result": "failure"}),
				"A check toward it failed.")
			bad.name = "ChallengeBad_" + id
			flow.add_child(bad)
		flow.add_child(CombatUi.button("Stop", &"FlatButton", func() -> void: link.request(CombatModule.CLOCK, {"op": "remove", "id": id}),
			"Take the challenge away."))
		return
	var back := CombatUi.button("Set back", &"FlatButton", func() -> void: link.request(CombatModule.CLOCK, {"op": "push", "id": id, "by": -1}),
		"The heroes disrupt it: back one stage.")
	back.name = "ClockBack_" + id
	flow.add_child(back)
	flow.add_child(CombatUi.button("Move on", &"FlatButton", func() -> void: link.request(CombatModule.CLOCK, {"op": "push", "id": id, "by": 1}),
		"On a stage now."))
	flow.add_child(CombatUi.button("Stop", &"FlatButton", func() -> void: link.request(CombatModule.CLOCK, {"op": "remove", "id": id}),
		"Take the clock away."))
