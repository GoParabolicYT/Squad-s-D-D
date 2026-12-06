class_name BuilderScreen
extends Screen
## Route "builder": the guided character builder (Phase 5.1). Quick mode asks for a race, a class and a
## name and fills in the rest; Guided walks every step (data: core/character/data/builder_steps.json):
## race → class → background → abilities → skills → equipment → details → appearance → review.
## Rolled ability scores go through the SheetLink's dice hook (the host rolls them). The DM can require
## approval before play (character.submit then waits for character.review).
##
## Params: {"link": SheetLink (optional), "id": an existing draft to finish (a party starter), "mode"}.

var link: SheetLink
var draft: Dictionary = {}
var editing := ""
var step := 0
var _steps: Array[Dictionary] = []
var _rail: VBoxContainer
var _content: VBoxContainer
var _scroll: ScrollContainer
var _preview: VBoxContainer
var _problems: Label
var _next: Button
var _back: Button
var _mode_seg: SegmentedControl
var _stage: FigureStage


func on_enter() -> void:
	link = params.get("link") as SheetLink if params.get("link") is SheetLink else HeroLinks.current()
	editing = String(params.get("id", ""))
	if not editing.is_empty() and not link.record(editing).is_empty():
		draft = CharacterBuilder.from_record(link.record(editing))
	else:
		editing = ""
		draft = CharacterBuilder.new_draft(String(params.get("mode", "guided")))
	if params.get("draft") is Dictionary:
		draft.merge(params["draft"], true)
	var title := "Finish %s" % draft.get("name", "") if not editing.is_empty() else "New character"
	var column := layout_with_bar(title, String(params.get("back_label", "Characters")))
	_mode_seg = SegmentedControl.new([{"value": "quick", "label": "Quick", "tooltip": "Race, class and a name: Lantern fills in the rest."},
		{"value": "guided", "label": "Guided", "tooltip": "Every choice, step by step."}])
	_mode_seg.set_value(String(draft.get("mode", "guided")), false)
	_mode_seg.selected.connect(func(v: Variant) -> void:
		draft["mode"] = String(v)
		_steps = CharacterBuilder.steps(String(v))
		step = 0
		_render())
	bar_row.add_child(_mode_seg)
	var body := SheetKit.hbox(UiTokens.SPACE_4)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4)
	margin.add_child(body)
	column.add_child(margin)
	# the step rail
	var rail_panel := PanelContainer.new()
	rail_panel.theme_type_variation = &"Sunken"
	rail_panel.custom_minimum_size.x = 200
	_rail = SheetKit.vbox(UiTokens.SPACE_1)
	rail_panel.add_child(_rail)
	body.add_child(rail_panel)
	# the step itself
	var center := SheetKit.vbox(UiTokens.SPACE_3)
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_content = SheetKit.vbox(UiTokens.SPACE_3)
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_content)
	center.add_child(_scroll)
	var nav := SheetKit.hbox(UiTokens.SPACE_3)
	_back = Screen.button("Back", &"FlatButton", func() -> void: _go(step - 1))
	nav.add_child(_back)
	_problems = SheetKit.label("", &"Caption", true)
	_problems.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_problems.add_theme_color_override("font_color", UiTokens.WARNING)
	nav.add_child(_problems)
	_next = Screen.button("Next", &"PrimaryButton", _on_next)
	_next.custom_minimum_size.x = 160
	nav.add_child(_next)
	center.add_child(nav)
	body.add_child(center)
	# the live preview
	var prev_panel := PanelContainer.new()
	prev_panel.theme_type_variation = &"Ornate"
	prev_panel.custom_minimum_size.x = 280
	_preview = SheetKit.vbox(UiTokens.SPACE_2)
	var pm := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		pm.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4)
	pm.add_child(_preview)
	prev_panel.add_child(pm)
	prev_panel.add_child(OrnateFrame.new())
	body.add_child(prev_panel)
	_steps = CharacterBuilder.steps(String(draft.get("mode", "guided")))
	if params.has("step"):
		for i in range(_steps.size()):
			if String(_steps[i]["id"]) == String(params["step"]):
				step = i
	_render()


func _go(i: int) -> void:
	step = clampi(i, 0, _steps.size() - 1)
	_render()


func _on_next() -> void:
	var sid := String(_steps[step]["id"])
	if sid == "review":
		_finish()
		return
	if String(draft.get("mode", "")) == "quick":
		CharacterBuilder.quick_fill(draft)
	_go(step + 1)


func _render() -> void:
	_fill_rail()
	_stage = null
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	var st := _steps[step]
	var sid := String(st["id"])
	var head := SheetKit.vbox(2)
	head.add_child(SheetKit.label("STEP %d OF %d" % [step + 1, _steps.size()], &"Banner"))
	head.add_child(SheetKit.label(_title_of(st), &"H2"))
	head.add_child(SheetKit.label(String(st.get("help", "")), &"Muted", true))
	var hints: Dictionary = draft.get("hints", {})
	var hint_key: String = {"species": "species", "class": "class", "details": "name", "abilities": "level"}.get(sid, "")
	for hk: String in [hint_key, "subspecies" if sid == "species" else "", "level" if sid == "details" else ""]:
		if not hk.is_empty() and hints.has(hk):
			var chip := SheetKit.chip("TO CONFIRM", UiTokens.GOLD)
			var hrow := SheetKit.hbox()
			hrow.add_child(chip)
			hrow.add_child(SheetKit.label(String(hints[hk]), &"Muted", true))
			(hrow.get_child(1) as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL
			head.add_child(hrow)
	_content.add_child(head)
	match sid:
		"species":
			_step_species()
		"class":
			_step_class()
		"background":
			_step_background()
		"abilities":
			_step_abilities()
		"skills":
			_step_skills()
		"equipment":
			_step_equipment()
		"details":
			_step_details()
		"appearance":
			_step_appearance()
		"review":
			_step_review()
	_update_nav()
	_fill_preview()
	_scroll.scroll_vertical = 0


func _title_of(st: Dictionary) -> String:
	if String(st["id"]) == "species" and String(RulesAdapter.rule("species_label", "race")) == "species":
		return String(st.get("title_2024", st["title"]))
	return String(st["title"])


func _changed() -> void:
	_update_nav()
	_fill_preview()
	_fill_rail()


func _update_nav() -> void:
	var sid := String(_steps[step]["id"])
	var probs := CharacterBuilder.step_problems(draft, sid)
	if String(draft.get("mode", "")) == "quick" and sid != "review":
		var keep := PackedStringArray()
		for p: String in probs:
			if not p.begins_with("Choose") or sid in ["species", "class"]:
				keep.append(p)
		probs = keep
	_problems.text = " ".join(probs)
	_back.disabled = step == 0
	if sid == "review":
		_next.text = "Save changes" if not editing.is_empty() else "Create character"
		_next.disabled = not CharacterBuilder.all_problems(_quick_copy()).is_empty() and String(draft.get("mode", "")) != "quick"
	else:
		_next.text = "Next: %s" % _title_of(_steps[step + 1])
		_next.disabled = not probs.is_empty() and sid in ["species", "class"]


func _quick_copy() -> Dictionary:
	var d := draft.duplicate(true)
	if String(d.get("mode", "")) == "quick":
		CharacterBuilder.quick_fill(d)
	return d


func _fill_rail() -> void:
	for c in _rail.get_children():
		c.queue_free()
	_rail.add_child(SheetKit.label("STEPS", &"Banner"))
	for i in range(_steps.size()):
		var st := _steps[i]
		var probs := CharacterBuilder.step_problems(draft, String(st["id"]))
		var mark := "●" if i == step else ("✓" if probs.is_empty() else "○")
		var b := Button.new()
		b.text = "%s  %d. %s" % [mark, i + 1, _title_of(st)]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.theme_type_variation = &"FlatButton"
		b.custom_minimum_size.y = 36
		if i == step:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		elif probs.is_empty():
			b.add_theme_color_override("font_color", UiTokens.SUCCESS)
		var idx := i
		b.pressed.connect(func() -> void: _go(idx))
		_rail.add_child(b)


# ------------------------------------------------------------------------------------------------ steps

func _choice_grid(options: Array[Dictionary], selected: String, on_pick: Callable, describe: Callable) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	for o: Dictionary in options:
		var b := Button.new()
		b.toggle_mode = true
		b.button_pressed = String(o["id"]) == selected
		b.custom_minimum_size = Vector2(220, 118)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_contents = true
		var col := SheetKit.vbox(2)
		col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 10)
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var t := SheetKit.label(String(o["name"]), &"H3")
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(t)
		var sub := SheetKit.label(String(describe.call(o)), &"Caption")
		sub.add_theme_color_override("font_color", UiTokens.GOLD)
		sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(sub)
		var s := SheetKit.label(String(o.get("summary", "")), &"Caption", true)
		s.mouse_filter = Control.MOUSE_FILTER_IGNORE
		s.max_lines_visible = 2
		s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		col.add_child(s)
		b.add_child(col)
		b.tooltip_text = String(o.get("summary", ""))
		if b.button_pressed:
			var on := ThemeFactory.box(Color(UiTokens.ACCENT, 0.16), UiTokens.ACCENT, UiTokens.RADIUS_M, 2, 8, 8)
			for st: String in ["normal", "pressed", "hover", "hover_pressed", "focus"]:
				b.add_theme_stylebox_override(st, on)
		var oid := String(o["id"])
		b.pressed.connect(func() -> void: on_pick.call(oid))
		grid.add_child(b)
	return grid


func _pick_species(v: String) -> void:
	draft["species"] = v
	draft["subspecies"] = ""
	draft["species_choices"] = {}
	_render()


func _describe_species(o: Dictionary) -> String:
	var bon: Array[String] = []
	var bonuses: Dictionary = o.get("bonuses", {})
	for k: Variant in bonuses:
		bon.append("%s +%d" % [CharacterData.ABILITY_SHORT.get(String(k), String(k)), int(bonuses[k])])
	return "%s · %d ft · %s" % [String(o.get("size", "")).capitalize(), int(o.get("speed", 30)), " ".join(bon)]


func _pick_class(v: String) -> void:
	draft["class"] = v
	draft["subclass"] = ""
	draft["skills"] = []
	draft["equipment"] = []
	draft["picks"] = {}
	if (draft.get("abilities", {}) as Dictionary).is_empty() or String(draft.get("ability_method", "standard_array")) == "standard_array":
		draft["abilities"] = CharacterBuilder.suggested_scores(v)
	_render()


func _describe_class(o: Dictionary) -> String:
	var prim := PackedStringArray()
	for x: Variant in o.get("primary", []):
		prim.append(String(CharacterData.ABILITY_SHORT.get(String(x), String(x))))
	return "d%d hit die · %s%s" % [int(o.get("hit_die", 8)), " ".join(prim), " · spells" if bool(o.get("caster", false)) else ""]


func _pick_background(v: String) -> void:
	draft["background"] = v
	_render()


func _describe_background(o: Dictionary) -> String:
	var names := PackedStringArray()
	for x: Variant in o.get("skills", []):
		names.append(String(x).capitalize())
	return "Skills: " + ", ".join(names)


## Ability scores rolled through the link's dice hook (on the host at a table).
func _roll_scores() -> void:
	var r := link.roll(RollHook.ability_scores(), true)
	if r.has("sets"):
		CharacterBuilder.apply_rolled(draft, r)
		_render()


## "4d4 * 10" style starting gold: the dice through the hook, then the multiplier.
func _roll_gold(formula: String) -> void:
	var mult := int(formula.get_slice("*", 1).strip_edges()) if formula.contains("*") else 1
	# Recorded when the result is known: at once, or when the DM's PC answers a player's roll at a table.
	link.roll_then({"kind": "custom", "label": "Starting gold", "formula": formula.get_slice("*", 0).strip_edges(), "mode": "normal", "character": "", "stat": "gold"},
		func(r: Dictionary) -> void:
			draft["gold"] = int(r.get("total", 0)) * maxi(1, mult)
			if is_inside_tree():
				_render())


func _step_species() -> void:
	var opts := CharacterBuilder.species_options()
	_content.add_child(_choice_grid(opts, String(draft.get("species", "")), _pick_species, _describe_species))
	var race := RulesAdapter.entry("race", String(draft.get("species", "")))
	if race.is_empty():
		return
	var subs: Array = race.get("subraces", [])
	if not subs.is_empty():
		var col := SheetKit.section("Subrace")
		var pick := OptionButton.new()
		pick.add_item("Choose…")
		for sv: Variant in subs:
			pick.add_item(RulesAdapter.name_of("subrace", String(sv)))
			pick.set_item_metadata(pick.item_count - 1, String(sv))
			if String(sv) == String(draft.get("subspecies", "")):
				pick.select(pick.item_count - 1)
		pick.item_selected.connect(func(i: int) -> void:
			draft["subspecies"] = String(pick.get_item_metadata(i)) if i > 0 else ""
			_changed())
		col.add_child(pick)
		_content.add_child(SheetKit.card_of(col))
	var ac: Dictionary = race.get("ability_choices", {}) if race.get("ability_choices") is Dictionary else {}
	if not ac.is_empty():
		var col2 := SheetKit.section("Raise %d abilities by %d" % [int(ac.get("choose", 0)), int(ac.get("amount", 1))])
		var row := SheetKit.hbox()
		var sc: Dictionary = draft.get_or_add("species_choices", {})
		for ab: String in CharacterData.ABILITIES:
			if (ac.get("exclude", []) as Array).has(ab):
				continue
			var cb := CheckBox.new()
			cb.text = CharacterData.ABILITY_SHORT[ab]
			cb.button_pressed = (sc.get("abilities", []) as Array).has(ab)
			var a := ab
			cb.toggled.connect(func(on: bool) -> void:
				var list: Array = (sc.get("abilities", []) as Array).duplicate()
				if on and not list.has(a):
					list.append(a)
				elif not on:
					list.erase(a)
				sc["abilities"] = list
				_changed())
			row.add_child(cb)
		col2.add_child(row)
		_content.add_child(SheetKit.card_of(col2))


func _step_class() -> void:
	var opts := CharacterBuilder.class_options()
	_content.add_child(_choice_grid(opts, String(draft.get("class", "")), _pick_class, _describe_class))
	var sub := CharacterBuilder.first_level_subclass(String(draft.get("class", "")))
	if not sub.is_empty():
		var col := SheetKit.section(String(sub["label"]))
		var pick := OptionButton.new()
		pick.add_item("Choose…")
		for ov: Variant in sub["options"]:
			pick.add_item(String((ov as Dictionary)["name"]))
			pick.set_item_metadata(pick.item_count - 1, String((ov as Dictionary)["id"]))
			if String((ov as Dictionary)["id"]) == String(draft.get("subclass", "")):
				pick.select(pick.item_count - 1)
		pick.item_selected.connect(func(i: int) -> void:
			draft["subclass"] = String(pick.get_item_metadata(i)) if i > 0 else ""
			_changed())
		col.add_child(pick)
		_content.add_child(SheetKit.card_of(col))


func _step_background() -> void:
	var opts := CharacterBuilder.background_options()
	_content.add_child(_choice_grid(opts, String(draft.get("background", "")), _pick_background, _describe_background))
	_content.add_child(SheetKit.label("The SRD has one background. Your DM can add more with a homebrew pack.", &"Caption", true))


func _step_abilities() -> void:
	var allowed: Array = CharacterModule.policy(link.state()).get("creation_methods", ["standard_array", "point_buy", "roll", "manual"])
	var opts: Array[Dictionary] = []
	for m: Variant in allowed:
		opts.append({"value": String(m), "label": String(CharacterBuilder.METHOD_LABELS.get(String(m), m))})
	var seg := SegmentedControl.new(opts)
	seg.set_value(String(draft.get("ability_method", "standard_array")), false)
	seg.selected.connect(func(v: Variant) -> void:
		draft["ability_method"] = String(v)
		if String(v) == "standard_array":
			draft["abilities"] = CharacterBuilder.suggested_scores(String(draft.get("class", "")))
		elif String(v) == "point_buy":
			draft["abilities"] = {"str": 8, "dex": 8, "con": 8, "int": 8, "wis": 8, "cha": 8}
		elif String(v) == "roll" and not (draft.get("rolled", []) as Array).is_empty():
			draft["abilities"] = CharacterBuilder.suggested_scores(String(draft.get("class", "")), draft["rolled"])
		_render())
	_content.add_child(seg)
	var method := String(draft.get("ability_method", "standard_array"))
	var col := SheetKit.section("Scores", "")
	if method == "roll":
		var rrow := SheetKit.hbox()
		var rolled: Array = draft.get("rolled", [])
		var rolled_text := PackedStringArray()
		for x: Variant in rolled:
			rolled_text.append(str(x))
		rrow.add_child(SheetKit.button("Roll 4d6 six times (drop the lowest)" if rolled.is_empty() else "Rolled: %s" % ", ".join(rolled_text), _roll_scores, &"PrimaryButton" if rolled.is_empty() else &""))
		rrow.add_child(SheetKit.label("Rolled once, on the DM's PC, and kept with the character.", &"Caption", true))
		col.add_child(rrow)
	if method == "point_buy":
		col.add_child(SheetKit.label("Points left: %d of %d" % [CharacterBuilder.point_buy_budget() - CharacterBuilder.point_buy_cost(draft.get("abilities", {})), CharacterBuilder.point_buy_budget()], &"H3"))
	var race := RulesAdapter.entry("race", String(draft.get("species", "")))
	var sub := RulesAdapter.entry("subrace", String(draft.get("subspecies", "")))
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	for h: String in ["Ability", "Base", "Race", "Score", "Modifier"]:
		grid.add_child(SheetKit.caption(h))
	var scores: Dictionary = draft.get_or_add("abilities", {})
	if method in ["point_buy", "manual"]:
		for ab: String in CharacterData.ABILITIES:
			if not scores.has(ab):
				scores[ab] = 8 if method == "point_buy" else 10
	var pool: Array = CharacterBuilder.standard_array() if method == "standard_array" else (draft.get("rolled", []) as Array)
	for ab: String in CharacterData.ABILITIES:
		grid.add_child(SheetKit.label(String(CharacterData.ABILITY_LABELS[ab])))
		var a := ab
		if method in ["standard_array", "roll"]:
			var pick := OptionButton.new()
			pick.add_item("–")
			pick.set_item_metadata(0, 0)
			for v: Variant in pool:
				pick.add_item(str(v))
				pick.set_item_metadata(pick.item_count - 1, int(v))
				if int(v) == int(scores.get(ab, 0)) and pick.selected <= 0:
					pick.select(pick.item_count - 1)
			pick.item_selected.connect(func(i: int) -> void:
				scores[a] = int(pick.get_item_metadata(i))
				_render())
			grid.add_child(pick)
		else:
			var lo := 8 if method == "point_buy" else 3
			var hi := 15 if method == "point_buy" else 20
			var f := NumberField.new(int(scores.get(ab, lo)), lo, hi)
			f.field.custom_minimum_size.x = 48
			f.value_changed.connect(func(n: int) -> void:
				scores[a] = n
				_render.call_deferred())
			grid.add_child(f)
		var bonus := int((race.get("ability_bonuses", {}) as Dictionary).get(ab, 0)) + int((sub.get("ability_bonuses", {}) as Dictionary).get(ab, 0))
		if ((draft.get("species_choices", {}) as Dictionary).get("abilities", []) as Array).has(ab):
			bonus += int((race.get("ability_choices", {}) as Dictionary).get("amount", 1))
		grid.add_child(SheetKit.label(("+%d" % bonus) if bonus > 0 else "", &"Muted"))
		var total := int(scores.get(ab, 10)) + bonus
		grid.add_child(SheetKit.label(str(total), &"H3"))
		grid.add_child(SheetKit.label(SheetKit.signed(RulesMath.ability_mod(total)), &"Muted"))
	col.add_child(grid)
	var cls := RulesAdapter.entry("class", String(draft.get("class", "")))
	if not cls.is_empty():
		col.add_child(SheetKit.label("%s relies on %s." % [cls.get("name", ""), " and ".join(PackedStringArray((cls.get("primary_abilities", []) as Array).map(func(x: Variant) -> String: return String(CharacterData.ABILITY_LABELS.get(String(x), x)))))], &"Caption", true))
	_content.add_child(SheetKit.card_of(col))


func _step_skills() -> void:
	var sc := CharacterBuilder.skill_choices(draft)
	var col := SheetKit.section("Choose %d" % int(sc["choose"]), "from your class list")
	var grid := GridContainer.new()
	grid.columns = 3
	var chosen: Array = draft.get_or_add("skills", [])
	for s: Variant in sc["from"]:
		var cb := CheckBox.new()
		var skill := String(s)
		cb.text = "%s (%s)" % [skill.capitalize(), CharacterData.ABILITY_SHORT.get(String(CharacterRules.SKILL_ABILITY.get(skill, "")), "")]
		var fixed := (sc["fixed"] as Array).has(skill)
		cb.button_pressed = chosen.has(skill) or fixed
		cb.disabled = fixed
		if fixed:
			cb.tooltip_text = "Your background already gives you this."
		cb.toggled.connect(func(on: bool) -> void:
			if on and not chosen.has(skill):
				chosen.append(skill)
			elif not on:
				chosen.erase(skill)
			_changed())
		grid.add_child(cb)
	col.add_child(grid)
	if not (sc["fixed"] as Array).is_empty():
		col.add_child(SheetKit.label("From your background: %s" % ", ".join(PackedStringArray((sc["fixed"] as Array).map(func(x: Variant) -> String: return String(x).capitalize()))), &"Caption"))
	_content.add_child(SheetKit.card_of(col))


func _step_equipment() -> void:
	var cls := RulesAdapter.entry("class", String(draft.get("class", "")))
	var opts: Array[Dictionary] = [{"value": "kit", "label": "Starting equipment"}, {"value": "gold", "label": "Starting gold (%s)" % cls.get("starting_gold", "")}]
	if draft.has("keep_inventory"):
		opts.push_front({"value": "keep", "label": "Keep the current items"})
	var seg := SegmentedControl.new(opts)
	seg.set_value(String(draft.get("equipment_mode", "kit")), false)
	seg.selected.connect(func(v: Variant) -> void:
		draft["equipment_mode"] = String(v)
		_render())
	_content.add_child(seg)
	var mode := String(draft.get("equipment_mode", "kit"))
	if mode == "gold":
		var col := SheetKit.section("Starting gold")
		var row := SheetKit.hbox()
		row.add_child(SheetKit.label("%d gp" % int(draft.get("gold", 0)), &"H2"))
		var formula := String(cls.get("starting_gold", "4d4 * 10"))
		row.add_child(SheetKit.button("Roll %s" % formula, _roll_gold.bind(formula), &"PrimaryButton"))
		col.add_child(row)
		col.add_child(SheetKit.label("Buy your gear from the sheet's Inventory tab afterwards (tick \"Pay\").", &"Caption", true))
		_content.add_child(SheetKit.card_of(col))
		return
	if mode == "keep":
		_content.add_child(SheetKit.label("%d items stay as they are." % (draft.get("keep_inventory", []) as Array).size(), &"Muted"))
		return
	var chosen: Array = draft.get_or_add("equipment", [])
	var picks: Dictionary = draft.get_or_add("picks", {})
	var lines := CharacterBuilder.equipment_lines(draft)
	if lines.is_empty():
		_content.add_child(SheetKit.label("Choose a class first.", &"Muted"))
	for i in range(lines.size()):
		var line: Dictionary = lines[i]
		var col := SheetKit.section("Choice %d" % (i + 1))
		var options: Array = line["options"]
		while chosen.size() <= i:
			chosen.append(0)
		var li := i
		for oi in range(options.size()):
			var o: Dictionary = options[oi]
			var row := SheetKit.hbox()
			var cb := CheckBox.new()
			cb.button_pressed = int(chosen[i]) == oi
			cb.text = String(o["label"]) if options.size() > 1 else "✓ " + String(o["label"])
			cb.disabled = options.size() == 1
			var idx := oi
			cb.pressed.connect(func() -> void:
				chosen[li] = idx
				_render())
			row.add_child(cb)
			for itv: Variant in o["items"]:
				var it: Dictionary = itv
				if it.has("any") and int(chosen[i]) == oi:
					var pick := OptionButton.new()
					var slot := String(it["slot"])
					for cand: Variant in CharacterBuilder.any_candidates(String(it["any"])):
						pick.add_item(RulesAdapter.name_of("item", String(cand)))
						pick.set_item_metadata(pick.item_count - 1, String(cand))
						if String(cand) == String(it["item"]):
							pick.select(pick.item_count - 1)
					pick.item_selected.connect(func(k: int) -> void:
						picks[slot] = String(pick.get_item_metadata(k))
						_render())
					row.add_child(pick)
			col.add_child(row)
		_content.add_child(SheetKit.card_of(col))
	var bg := RulesAdapter.entry("background", String(draft.get("background", "")))
	if not bg.is_empty():
		_content.add_child(SheetKit.label("Plus your background's gear and %d gp." % int(bg.get("starting_gold", 0)), &"Caption"))


func _step_details() -> void:
	var col := SheetKit.section("Who are you?")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	var name_edit := LineEdit.new()
	name_edit.text = String(draft.get("name", ""))
	name_edit.placeholder_text = "Your character's name"
	name_edit.max_length = 60
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.text_changed.connect(func(t: String) -> void:
		draft["name"] = t
		_changed())
	grid.add_child(SheetKit.label("Name", &"Muted"))
	grid.add_child(name_edit)
	var hints: Dictionary = draft.get("hints", {})
	if hints.has("name"):
		var cb := CheckBox.new()
		cb.text = "The name is confirmed"
		cb.button_pressed = bool(draft.get("name_confirmed", false))
		cb.toggled.connect(func(on: bool) -> void: draft["name_confirmed"] = on)
		grid.add_child(Control.new())
		grid.add_child(cb)
	grid.add_child(SheetKit.label("Level", &"Muted"))
	var lrow := SheetKit.hbox()
	var lf := NumberField.new(int(draft.get("level", 1)), 1, 20)
	lf.value_changed.connect(func(n: int) -> void: draft["level"] = n)
	lrow.add_child(lf)
	if hints.has("level"):
		var cb2 := CheckBox.new()
		cb2.text = "Confirmed with the DM"
		cb2.button_pressed = bool(draft.get("level_confirmed", false))
		cb2.toggled.connect(func(on: bool) -> void: draft["level_confirmed"] = on)
		lrow.add_child(cb2)
	grid.add_child(lrow)
	var details: Dictionary = draft.get_or_add("details", {})
	for pair: Array in [["alignment", "Alignment"], ["age", "Age"], ["height", "Height"], ["weight", "Weight"]]:
		var key := String(pair[0])
		var le := LineEdit.new()
		le.text = String(details.get(key, ""))
		le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		le.text_changed.connect(func(t: String) -> void: details[key] = t)
		grid.add_child(SheetKit.label(String(pair[1]), &"Muted"))
		grid.add_child(le)
	col.add_child(grid)
	_content.add_child(SheetKit.card_of(col))
	var col2 := SheetKit.section("Personality", "optional, and it can wait")
	for pair: Array in [["personality_traits", "Personality traits"], ["ideals", "Ideals"], ["bonds", "Bonds"], ["flaws", "Flaws"], ["backstory", "Backstory"]]:
		var key := String(pair[0])
		col2.add_child(SheetKit.label(String(pair[1]), &"Muted"))
		var te := TextEdit.new()
		te.text = String(details.get(key, ""))
		te.custom_minimum_size.y = 60 if key != "backstory" else 110
		te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		te.text_changed.connect(func() -> void: details[key] = te.text)
		col2.add_child(te)
	_content.add_child(SheetKit.card_of(col2))


func _step_appearance() -> void:
	var app: Dictionary = draft.get_or_add("appearance", {})
	var row := SheetKit.hbox(UiTokens.SPACE_4)
	var col := SheetKit.section("Your figure on the table")
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	var pick := OptionButton.new()
	for m: Dictionary in AppearanceCatalog.models():
		pick.add_item(String(m["name"]))
		pick.set_item_metadata(pick.item_count - 1, String(m["id"]))
		if String(m["id"]) == String(app.get("model", "neutral")):
			pick.select(pick.item_count - 1)
	pick.item_selected.connect(func(i: int) -> void: _pick_model(String(pick.get_item_metadata(i))))
	grid.add_child(SheetKit.label("Model", &"Muted"))
	grid.add_child(pick)
	var tint := ColorPickerButton.new()
	tint.color = Color(String(app.get("tint", "#ffffff")))
	tint.custom_minimum_size = Vector2(80, 32)
	tint.color_changed.connect(_on_tint)
	grid.add_child(SheetKit.label("Colour tint", &"Muted"))
	grid.add_child(tint)
	var strength := HSlider.new()
	strength.min_value = 0.0
	strength.max_value = 1.0
	strength.step = 0.05
	strength.value = float(app.get("tint_strength", 0.0))
	strength.custom_minimum_size.x = 220
	strength.value_changed.connect(func(v: float) -> void: _set_look("tint_strength", v))
	grid.add_child(SheetKit.label("Tint strength", &"Muted"))
	grid.add_child(strength)
	var hue := HSlider.new()
	hue.min_value = -0.5
	hue.max_value = 0.5
	hue.step = 0.01
	hue.value = float(app.get("hue_shift", 0.0))
	hue.custom_minimum_size.x = 220
	hue.value_changed.connect(func(v: float) -> void: _set_look("hue_shift", v))
	grid.add_child(SheetKit.label("Hue shift", &"Muted"))
	grid.add_child(hue)
	var size_row := SheetKit.hbox()
	var height := SpinBox.new()
	height.min_value = 0.3
	height.max_value = 4.0
	height.step = 0.01
	height.suffix = "m"
	height.value = float(app.get("height_m", 0)) if float(app.get("height_m", 0)) > 0 else float(AppearanceCatalog.model(String(app.get("model", "neutral"))).get("height_m", 1.75))
	height.value_changed.connect(_on_height)
	size_row.add_child(height)
	size_row.add_child(SheetKit.label("a 3 ft gnome is 0.91 m", &"Caption"))
	grid.add_child(SheetKit.label("Height", &"Muted"))
	grid.add_child(size_row)
	col.add_child(grid)
	col.add_child(SheetKit.label("The portrait is rendered from this figure when you finish. Equipped weapons and shields show in its hands where the model allows (the party's models hold their own gear).", &"Caption", true))
	row.add_child(SheetKit.card_of(col))
	var svc := SubViewportContainer.new()
	svc.stretch = true
	svc.custom_minimum_size = Vector2(240, 320)
	_stage = FigureStage.new()
	_stage.spin = 0.5
	svc.add_child(_stage)
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"Sunken"
	frame.add_child(svc)
	row.add_child(frame)
	_content.add_child(row)
	_stage.show_figure(app, _preview_inventory(), _size_category())


func _preview_inventory() -> Array:
	var rec := CharacterBuilder.to_record(_quick_copy())
	return (rec["sheet"] as Dictionary).get("inventory", [])


func _size_category() -> String:
	return String(RulesAdapter.entry("race", String(draft.get("species", ""))).get("size", "medium"))


func _pick_model(model_id: String) -> void:
	var app: Dictionary = draft.get_or_add("appearance", {})
	app["model"] = model_id
	app["height_m"] = float(AppearanceCatalog.model(model_id).get("height_m", 1.75))
	_render()


func _on_tint(c: Color) -> void:
	var app: Dictionary = draft.get_or_add("appearance", {})
	app["tint"] = "#" + c.to_html(false)
	if float(app.get("tint_strength", 0)) < 0.05:
		app["tint_strength"] = 0.35
	_restyle()


func _set_look(key: String, v: float) -> void:
	(draft.get_or_add("appearance", {}) as Dictionary)[key] = v
	_restyle()


func _restyle() -> void:
	var app: Dictionary = draft.get("appearance", {})
	if _stage != null and _stage.figure != null:
		_stage.figure.set_look(Color(String(app.get("tint", "#ffffff"))), float(app.get("tint_strength", 0)), float(app.get("hue_shift", 0)))


func _on_height(v: float) -> void:
	var app: Dictionary = draft.get_or_add("appearance", {})
	app["height_m"] = v
	if _stage != null:
		_stage.show_figure(app, _preview_inventory(), _size_category())


func _step_review() -> void:
	var d := _quick_copy()
	var probs := CharacterBuilder.all_problems(d)
	if probs.is_empty():
		_content.add_child(SheetKit.label("Everything needed is filled in.", &"Muted"))
	else:
		var col := SheetKit.section("Still to do")
		for k: Variant in probs:
			col.add_child(SheetKit.label("%s: %s" % [String(k).capitalize(), " ".join(probs[k] as PackedStringArray)], &"", true))
		_content.add_child(SheetKit.card_of(col))
	var rec := CharacterBuilder.to_record(d)
	var der := RulesAdapter.derive(rec["sheet"])
	var col2 := SheetKit.section("At a glance")
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_5)
	for pair: Array in [["Hit points", str(SheetKit.breakdown_of(der.get("hp_max")).total())], ["Armor class", str(SheetKit.breakdown_of(der.get("ac")).total())],
			["Initiative", SheetKit.signed(SheetKit.breakdown_of(der.get("initiative")).total())], ["Speed", "%d ft" % SheetKit.breakdown_of(der.get("speed")).total()]]:
		var v := SheetKit.vbox(0)
		v.add_child(SheetKit.caption(String(pair[0])))
		v.add_child(SheetKit.label(String(pair[1]), &"H2"))
		grid.add_child(v)
	col2.add_child(grid)
	var inv: Array = (rec["sheet"] as Dictionary).get("inventory", [])
	col2.add_child(SheetKit.label("Equipment: %s" % ", ".join(PackedStringArray(inv.map(func(x: Variant) -> String: return CharacterOps.item_label(x as Dictionary)))), &"Caption", true))
	_content.add_child(SheetKit.card_of(col2))
	if bool(CharacterModule.policy(link.state()).get("approval_required", false)):
		_content.add_child(SheetKit.label("The DM checks new characters before play: yours is sent for approval when you finish.", &"Muted", true))


func _fill_preview() -> void:
	for c in _preview.get_children():
		c.queue_free()
	var d := _quick_copy()
	var rec := CharacterBuilder.to_record(d)
	var full := CharacterData.normalize(rec)
	var der := RulesAdapter.derive(rec["sheet"])
	var top := SheetKit.hbox()
	top.add_child(SheetKit.monogram(String(d.get("name", "?")), 56))
	var who := SheetKit.vbox(0)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var nm := SheetKit.label(String(d.get("name", "")) if not String(d.get("name", "")).is_empty() else "Unnamed", &"H3", true)
	who.add_child(nm)
	var sl := SheetKit.label(CharacterIO.summary_line(full), &"Caption", true)
	who.add_child(sl)
	top.add_child(who)
	_preview.add_child(top)
	_preview.add_child(OrnateDivider.new())
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	var abilities: Dictionary = der.get("abilities", {})
	for ab: String in CharacterData.ABILITIES:
		var row: Dictionary = abilities.get(ab, {})
		var v := SheetKit.vbox(0)
		v.add_child(SheetKit.caption(CharacterData.ABILITY_SHORT[ab]))
		var l := SheetKit.label("%d (%s)" % [SheetKit.breakdown_of(row.get("score")).total(), SheetKit.signed(int(row.get("mod", 0)))])
		v.add_child(l)
		grid.add_child(v)
	_preview.add_child(grid)
	_preview.add_child(OrnateDivider.new())
	var vit := SheetKit.hbox(UiTokens.SPACE_4)
	for pair: Array in [["HP", SheetKit.breakdown_of(der.get("hp_max")).total()], ["AC", SheetKit.breakdown_of(der.get("ac")).total()], ["Speed", SheetKit.breakdown_of(der.get("speed")).total()]]:
		var v := SheetKit.vbox(0)
		v.add_child(SheetKit.caption(String(pair[0])))
		v.add_child(SheetKit.label(str(pair[1]), &"H3"))
		vit.add_child(v)
	_preview.add_child(vit)
	var todo := CharacterData.todo(full)
	if not todo.is_empty():
		_preview.add_child(OrnateDivider.new())
		_preview.add_child(SheetKit.label("TO FILL IN", &"Banner"))
		for t: Dictionary in todo:
			_preview.add_child(SheetKit.label("• " + String(t["label"]), &"Caption"))


func _finish() -> void:
	if String(draft.get("mode", "")) == "quick":
		CharacterBuilder.quick_fill(draft)
	var rec := CharacterBuilder.to_record(draft)
	var id := editing
	var r: Result
	if editing.is_empty():
		id = Ids.make("chr_")
		r = link.send(CharacterModule.CREATE, {"record": rec, "new_id": id, "source": "builder", "owner": link.actor})
	else:
		r = link.send(CharacterModule.FINISH, {"id": id, "record": rec})
	if not r.ok:
		return
	link.send(CharacterModule.SUBMIT, {"id": id})
	_render_portrait(id, rec)
	Bus.toast("%s is ready. Anything marked 'to fill in' can wait." % CharacterOps.name_of(link.record(id)), Bus.SUCCESS)
	Bus.replace(&"sheet", {"id": id, "link": link})


## Renders the portrait from the figure (off screen, on this PC) and records its path on the character. The
## stage lives under the root, so it finishes even though this screen is gone by then.
func _render_portrait(id: String, rec: Dictionary) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var stage := FigureStage.new()
	stage.portrait = true
	get_tree().root.add_child(stage)
	stage.show_figure((rec["meta"] as Dictionary).get("appearance", {}), (rec["sheet"] as Dictionary).get("inventory", []), _size_category())
	var path := AppearanceCatalog.portrait_path(id)
	stage.capture_then(path, link.send.bind(CharacterModule.EDIT, {"id": id, "changes": {"meta/appearance/portrait": path}}))
