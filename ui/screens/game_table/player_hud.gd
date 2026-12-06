class_name PlayerHud
extends PanelContainer
## A player's own hero at the live table (D2-UI-04), at the bottom of the board: name, hit points (a bar,
## temporary HP too), armour class and conditions. During a fight: whose turn it is ("Your turn!" glows on
## yours) and what's left of your turn (action, bonus action, reaction, movement).
##
## A save the fight asks of your hero (a death save, concentration, a save that ends a condition) shows
## under it with "Answer", which opens the battle (`answer_requested`).
##
## A reaction the table offers this player (TurnDesk: an opportunity attack, Shield…) shows on top with its
## countdown and "Use it" / "Skip" (`reaction_chosen`); silence lets it pass when the timer runs out.
##
## Read from this seat's copy of the state (CombatState's helpers, with a stand-in combatant outside a
## fight), so it shows exactly what this player may see. Hidden until the player has a hero.

## [economy key, what it's called, what it's for]
## "Answer" on a prompt was pressed: open the battle panel.
signal answer_requested
## "Use it" (&"use") or "Skip" (&"pass") on a reaction prompt.
signal reaction_chosen(id: String, choice: StringName)

const PIPS: Array[Array] = [
	["action", "Action", "Attack, cast a spell, dash, dodge, help, hide…"],
	["bonus_action", "Bonus", "A bonus action, if something you have gives you one."],
	["reaction", "Reaction", "One reaction until your next turn: an opportunity attack, a shield spell…"],
]

var character_id := ""
var name_label: Label
var ac_label: Label
var hp_bar: ProgressBar
var hp_label: Label
var conditions_label: Label
var turn_row: HBoxContainer
var turn_label: Label
var move_label: Label
var pip_labels: Dictionary[String, Label] = {}
var my_turn := false
var prompt_row: HBoxContainer
var prompt_label: Label
var reactions_box: VBoxContainer
## Open reaction prompts shown: id -> {"row", "time", "until" (ticks msec when it runs out)}.
var reaction_rows: Dictionary[String, Dictionary] = {}
var _has_hero := false


func _init() -> void:
	name = "PlayerHud"
	theme_type_variation = &"HudTray"
	mouse_filter = Control.MOUSE_FILTER_PASS
	custom_minimum_size.x = 440
	visible = false
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	add_child(col)
	reactions_box = VBoxContainer.new()
	reactions_box.name = "Reactions"
	reactions_box.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	reactions_box.visible = false
	col.add_child(reactions_box)
	set_process(false)

	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	col.add_child(top)
	name_label = Screen.label("", &"H3")
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.mouse_filter = Control.MOUSE_FILTER_PASS
	name_label.tooltip_text = "Your hero. The Sheet button above opens the full character sheet."
	top.add_child(name_label)
	ac_label = Screen.label("", &"Caption")
	ac_label.mouse_filter = Control.MOUSE_FILTER_PASS
	ac_label.tooltip_text = "Armour class: an attack roll has to reach this to hit you."
	top.add_child(ac_label)

	var hp_row := HBoxContainer.new()
	hp_row.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	col.add_child(hp_row)
	hp_bar = ProgressBar.new()
	hp_bar.name = "HpBar"
	hp_bar.show_percentage = false
	hp_bar.custom_minimum_size = Vector2(240, 12)
	hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hp_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hp_bar.mouse_filter = Control.MOUSE_FILTER_PASS
	hp_bar.tooltip_text = "Hit points. At 0 you fall unconscious and start making death saves."
	hp_row.add_child(hp_bar)
	hp_label = Screen.label("", &"Caption")
	hp_row.add_child(hp_label)

	conditions_label = Screen.label("", &"Caption")
	conditions_label.add_theme_color_override(&"font_color", UiTokens.WARNING)
	conditions_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	conditions_label.mouse_filter = Control.MOUSE_FILTER_PASS
	conditions_label.tooltip_text = "Conditions on your hero. The rules for each are in the Compendium."
	conditions_label.visible = false
	col.add_child(conditions_label)

	turn_row = HBoxContainer.new()
	turn_row.name = "Turn"
	turn_row.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	turn_row.visible = false
	col.add_child(turn_row)
	turn_label = Screen.label("", &"Caption")
	turn_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	turn_row.add_child(turn_label)
	for p: Array in PIPS:
		var l := Screen.label("", &"Caption")
		l.name = "Pip_" + String(p[0])
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.tooltip_text = String(p[2])
		turn_row.add_child(l)
		pip_labels[String(p[0])] = l
	move_label = Screen.label("", &"Caption")
	move_label.mouse_filter = Control.MOUSE_FILTER_PASS
	move_label.tooltip_text = "Movement left this turn."
	turn_row.add_child(move_label)

	prompt_row = HBoxContainer.new()
	prompt_row.name = "Prompt"
	prompt_row.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	prompt_row.visible = false
	col.add_child(prompt_row)
	prompt_label = Screen.label("", &"Caption")
	prompt_label.add_theme_color_override(&"font_color", UiTokens.GOLD)
	prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	prompt_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prompt_row.add_child(prompt_label)
	var answer := Screen.button("Answer", &"PrimaryButton", func() -> void: answer_requested.emit())
	answer.name = "Answer"
	answer.tooltip_text = "Opens the fight, where you roll it."
	prompt_row.add_child(answer)


## Shows `chr`'s hero from `state` (this seat's copy). "" hides the HUD.
func show_hero(state: Dictionary, chr: String) -> void:
	character_id = chr
	var record := CharacterModule.record(state, chr) if not chr.is_empty() else {}
	_has_hero = not record.is_empty()
	_update_visible()
	if not _has_hero:
		_set_turn(false)
		return
	var fighting := CombatState.is_active(state)
	var c := CombatState.by_character(state, chr) if fighting else {}
	var in_fight := not c.is_empty()
	if not in_fight:
		c = {"kind": "pc", "character": chr}  # outside a fight: the sheet's own numbers
	var d := CombatState.derived(state, c)
	var sheet: Dictionary = record.get("sheet", {})
	name_label.text = String(sheet.get("name", "Your hero"))
	var hp := CombatState.hp(state, c, d)
	var cur := int(hp["cur"])
	var most := maxi(int(hp["max"]), 1)
	hp_bar.max_value = most
	hp_bar.value = clampi(cur, 0, most)
	hp_bar.modulate = UiTokens.DANGER if cur * 4 <= most else (UiTokens.WARNING if cur * 2 <= most else Color.WHITE)
	hp_label.text = "%d / %d HP%s" % [cur, most, (" (+%d)" % int(hp["temp"])) if int(hp["temp"]) > 0 else ""]
	ac_label.text = "AC %d" % CombatState.ac(state, c, d)
	var names := PackedStringArray()
	for cond: Variant in CombatState.conditions(state, c):
		names.append(String((cond as Dictionary).get("id", "")).capitalize())
	conditions_label.text = ", ".join(names)
	conditions_label.visible = not names.is_empty()
	turn_row.visible = in_fight
	var asks := PackedStringArray()
	if in_fight:
		for pid: Variant in CombatState.prompts(state):
			var pr: Dictionary = CombatState.prompts(state)[pid]
			if String(pr.get("target", "")) == String(c.get("id", "")):
				asks.append(String(pr.get("text", "A roll is waiting for you.")))
	prompt_label.text = "
".join(asks)
	prompt_row.visible = not asks.is_empty()
	if not in_fight:
		_set_turn(false)
		return
	var current := CombatState.current_id(state)
	var mine := current == String(c.get("id", ""))
	turn_label.text = "Your turn!" if mine else "%s's turn" % CombatState.name_of(state, current)
	turn_label.add_theme_color_override(&"font_color", UiTokens.GOLD if mine else UiTokens.TEXT_MUTED)
	var economy: Dictionary = c.get("economy", {})
	for key: String in pip_labels:
		var left := int(economy.get(key, 0))
		var words := ""
		for p: Array in PIPS:
			if String(p[0]) == key:
				words = String(p[1])
		pip_labels[key].text = ("● " if left > 0 else "○ ") + words
		pip_labels[key].modulate.a = 1.0 if left > 0 else 0.45
	move_label.text = "%d ft" % CombatState.movement_left(state, c)  # left this turn (5e): the budget less what the token walked
	_set_turn(mine)


func _set_turn(on: bool) -> void:
	if on == my_turn:
		return
	my_turn = on
	if is_inside_tree():
		UiMotion.breathe(turn_label, on)


## Shows the open reaction prompts in this seat's turn view (ClientSession.turns: "reactions", "now_ms").
func show_reactions(view: Dictionary) -> void:
	var host_now := int(view.get("now_ms", 0))
	var open: Dictionary[String, Dictionary] = {}
	for r: Variant in view.get("reactions", []):
		if r is Dictionary and String((r as Dictionary).get("status", "")) == "open":
			open[String((r as Dictionary).get("id", ""))] = r as Dictionary
	for id: String in reaction_rows.keys():
		if not open.has(id):
			var gone: Control = reaction_rows[id]["row"]
			gone.queue_free()
			reaction_rows.erase(id)
	for id: String in open:
		if not reaction_rows.has(id):
			_add_reaction(open[id], int(open[id].get("deadline_ms", host_now)) - host_now)
	reactions_box.visible = not reaction_rows.is_empty()
	set_process(not reaction_rows.is_empty())
	_update_visible()
	_tick_reactions()


func _add_reaction(p: Dictionary, left_ms: int) -> void:
	var id := String(p.get("id", ""))
	var row := HBoxContainer.new()
	row.name = "Reaction_" + id
	row.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	var what := Screen.label("⚡ " + String(p.get("text", "A reaction?")), &"Caption")
	what.add_theme_color_override(&"font_color", UiTokens.GOLD)
	what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(what)
	var time := Screen.label("", &"Caption")
	time.name = "Time"
	time.mouse_filter = Control.MOUSE_FILTER_PASS
	time.tooltip_text = "When the time runs out, the moment passes (as if you'd pressed Skip)."
	row.add_child(time)
	var use := Screen.button("Use it", &"PrimaryButton", func() -> void: _choose(id, &"use"))
	use.name = "Use"
	use.tooltip_text = "Spend your reaction on this. You get one per round."
	row.add_child(use)
	var skip := Screen.button("Skip", &"FlatButton", func() -> void: _choose(id, &"pass"))
	skip.name = "Skip"
	skip.tooltip_text = "Let the moment pass and keep your reaction."
	row.add_child(skip)
	reactions_box.add_child(row)
	reaction_rows[id] = {"row": row, "time": time, "until": Time.get_ticks_msec() + maxi(left_ms, 0)}
	UiFeedback.play(&"ui.notify")


func _choose(id: String, choice: StringName) -> void:
	if not reaction_rows.has(id):
		return
	var row: Control = reaction_rows[id]["row"]
	for b: Node in row.find_children("*", "Button", true, false):
		(b as Button).disabled = true  # sent: the table answers by closing the prompt
	reaction_chosen.emit(id, choice)


func _process(_delta: float) -> void:
	_tick_reactions()


func _tick_reactions() -> void:
	var now := Time.get_ticks_msec()
	for id: String in reaction_rows:
		var left := ceili(maxi(int(reaction_rows[id]["until"]) - now, 0) / 1000.0)
		var time: Label = reaction_rows[id]["time"]
		time.text = "%ds" % left
		time.add_theme_color_override(&"font_color", UiTokens.DANGER if left <= 5 else UiTokens.TEXT_MUTED)


func _update_visible() -> void:
	visible = _has_hero or not reaction_rows.is_empty()
