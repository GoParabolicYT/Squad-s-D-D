class_name SheetPages
extends RefCounted
## The sheet's other tabs (Spells, Inventory, Features, Notes, XP & Level), built into a SheetView with its
## helpers (cards, stats, edits through core/character commands). Each returns its cards, for the reveal.


# ------------------------------------------------------------------------------------------------ Spells

static func spells(v: SheetView) -> Array[Control]:
	var casting: Array = v.d.get("spellcasting", [])
	var sc: Dictionary = CharacterData.read(v.rec, "sheet/spellcasting", {})
	if casting.is_empty() and (sc.get("known", []) as Array).is_empty() and (sc.get("prepared", []) as Array).is_empty():
		var c := v.card("Spells")
		c.body.add_child(SheetStyle.label("%s doesn't cast spells. Spellcasting classes (Bard, Cleric, Druid, Paladin, Ranger, Sorcerer, Warlock, Wizard) fill this tab." % v.hero_name(), UiTokens.SIZE_SMALL, SheetStyle.muted(), true))
		v.place([c])
		return [c]
	var head := v.card("Spellcasting")
	for cv: Variant in casting:
		var c: Dictionary = cv
		var cls := String(c["class"])
		var r := v.row(UiTokens.SPACE_3)
		var info := VBoxContainer.new()
		info.add_theme_constant_override("separation", 0)
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_child(SheetStyle.label(RulesAdapter.name_of("class", cls), UiTokens.SIZE_BODY, SheetStyle.text()))
		var def := RulesAdapter.entry("class", cls)
		var scd: Dictionary = def.get("spellcasting", {}) if def.get("spellcasting") is Dictionary else {}
		var how := "prepares spells" if String(scd.get("preparation", "")) == "prepared" else "knows spells"
		info.add_child(SheetStyle.label("%s · %s%s" % [CharacterData.ABILITY_LABELS.get(String(c["ability"]), c["ability"]), how, " · rituals" if bool(scd.get("ritual_casting", false)) else ""], UiTokens.SIZE_CAPTION, SheetStyle.faint()))
		r.add_child(info)
		var dc := v.stat(SheetKit.breakdown_of(c.get("dc")), "", "spell.dc", "DC", true, "normal", "spell.dc")
		dc.signed = false
		dc.set_breakdown(SheetKit.breakdown_of(c.get("dc")))
		dc.frame = "medallion"
		r.add_child(dc)
		var atk := v.stat(SheetKit.breakdown_of(c.get("attack")), "attack", "spell.attack", "Attack", true, v.mode_of("attack"), "spell.attack")
		atk.frame = "medallion"
		r.add_child(atk)
		head.body.add_child(r)
	var conc: Variant = sc.get("concentrating_on")
	if conc != null and not String(conc).is_empty():
		var crow := v.row()
		var cl := SheetStyle.label("◉ Concentrating on %s" % RulesAdapter.name_of("spell", String(conc)), UiTokens.SIZE_SMALL, SheetStyle.p()["info"])
		cl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		crow.add_child(cl)
		if v.can("spells"):
			crow.add_child(v.small("End", func() -> void: v.cmd(CharacterModule.CONCENTRATION, {"spell": ""}), "Stop concentrating"))
		head.body.add_child(crow)
	var slots := v.card("Spell slots", "click to check off", "resources", "sheet/spellcasting/slots_used")
	if not v._slot_rows(slots.body, 110):
		slots.body.add_child(SheetStyle.label("No spell slots at this level (cantrips only).", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	var list := _spell_list(v, sc)
	match v.cols:
		1:
			v.place([], [[head, slots, list]])
		2:
			v.place([], [[head, slots], [list, {"ratio": 1.4}]])
		_:
			v.place([], [[head, slots], [list, {"ratio": 2.0}]])
	return [head, slots, list]


static func _spell_list(v: SheetView, sc: Dictionary) -> SheetCard:
	var ids: Array = []
	for s: Variant in (sc.get("prepared", []) as Array) + (sc.get("known", []) as Array):
		if not ids.has(s):
			ids.append(s)
	var by_level := {}
	for s: Variant in ids:
		var e := RulesAdapter.entry("spell", String(s))
		var lvl := int(e.get("level", 0))
		(by_level.get_or_add(lvl, []) as Array).append(e if not e.is_empty() else {"id": s, "name": String(s).capitalize(), "level": 0})
	var levels: Array = by_level.keys()
	levels.sort()
	var prepared: Array = sc.get("prepared", [])
	var known: Array = sc.get("known", [])
	var hint := ("%d prepared · %d known" % [prepared.size(), known.size()]) if _prepares(v) else "%d known" % ids.size()
	var c := v.card("Spells", hint, "spells", "sheet/spellcasting")
	if levels.is_empty():
		c.body.add_child(SheetStyle.label("No spells yet: add them below.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	for lv: Variant in levels:
		var lvl := int(lv)
		var slots: Array = v.d.get("spell_slots", [])
		var head := v.row()
		head.add_child(v.caption("Cantrips" if lvl == 0 else "Level %d" % lvl))
		if lvl > 0 and lvl - 1 < slots.size() and int(slots[lvl - 1]) > 0:
			var used: Array = CharacterData.read(v.rec, "sheet/spellcasting/slots_used", [])
			var u := int(used[lvl - 1]) if lvl - 1 < used.size() else 0
			head.add_child(SheetStyle.label("%d of %d slots left" % [int(slots[lvl - 1]) - u, int(slots[lvl - 1])], 11, SheetStyle.faint()))
		c.body.add_child(head)
		for ev: Variant in by_level[lv]:
			c.body.add_child(_spell_row(v, ev as Dictionary, sc))
	if v.can("spells"):
		_spell_adder(v, c.body, sc)
	return c


## Does any of this hero's casting classes prepare spells (Cleric, Druid, Paladin, Wizard)? Bards, sorcerers,
## warlocks and rangers know theirs: no "prepared" boxes for them.
static func _prepares(v: SheetView) -> bool:
	for cv: Variant in v.d.get("spellcasting", []):
		var def := RulesAdapter.entry("class", String((cv as Dictionary).get("class", "")))
		var scd: Dictionary = def.get("spellcasting", {}) if def.get("spellcasting") is Dictionary else {}
		if String(scd.get("preparation", "")) == "prepared":
			return true
	return false


static func _spell_row(v: SheetView, e: Dictionary, sc: Dictionary) -> Control:
	var sid := String(e.get("id", ""))
	var lvl := int(e.get("level", 0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var r := v.row(UiTokens.SPACE_2)
	box.add_child(r)
	var prepared := (sc.get("prepared", []) as Array).has(sid)
	if lvl > 0 and _prepares(v):
		var chk := CheckBox.new()
		chk.button_pressed = prepared
		chk.tooltip_text = "Prepared: ready to cast today." if prepared else "Not prepared. Tick to prepare it."
		chk.disabled = not v.can("spells")
		chk.toggled.connect(func(on: bool) -> void: v.cmd(CharacterModule.SPELL_SET, {"spell": sid, "list": "prepared", "on": on}))
		r.add_child(chk)
	else:
		var dot := SheetStyle.label("✦", UiTokens.SIZE_SMALL, SheetStyle.gold())
		dot.custom_minimum_size.x = 24
		dot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		r.add_child(dot)
	# The name opens and closes the description.
	var name_b := Button.new()
	name_b.text = String(e.get("name", sid))
	name_b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	SheetStyle.value_button(name_b, 4, 1)
	name_b.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	name_b.tooltip_text = String(e.get("summary", "")) + "\nClick for the full description."
	r.add_child(name_b)
	var tags: Array[String] = []
	var ct: Dictionary = e.get("casting_time", {}) if e.get("casting_time") is Dictionary else {}
	if not ct.is_empty():
		tags.append("%d %s" % [int(ct.get("amount", 1)), String(ct.get("unit", "action")).replace("_", " ")])
	var rg: Dictionary = e.get("range", {}) if e.get("range") is Dictionary else {}
	if rg.has("feet"):
		tags.append("%d ft" % int(rg["feet"]))
	elif not String(rg.get("kind", "")).is_empty():
		tags.append(String(rg["kind"]))
	if bool(e.get("concentration", false)):
		tags.append("conc.")
	if bool(e.get("ritual", false)):
		tags.append("ritual")
	var tl := SheetStyle.label(" · ".join(tags), 11, SheetStyle.faint())
	r.add_child(tl)
	var cast := v.small("Cast", func() -> void: _cast(v, e), "Use a slot%s." % (" and start concentrating" if bool(e.get("concentration", false)) else "") if lvl > 0 else "Cast the cantrip.")
	cast.disabled = not v.editable
	r.add_child(cast)
	if v.can("spells"):
		r.add_child(v.small("×", func() -> void: _forget_spell(v, sid), "Remove from the list"))
	var desc := VBoxContainer.new()
	desc.visible = false
	desc.add_theme_constant_override("separation", 2)
	var school := String(e.get("school", "")).capitalize()
	var dur: Dictionary = e.get("duration", {}) if e.get("duration") is Dictionary else {}
	var dtext := String(dur.get("kind", "")).replace("_", " ")
	if dur.has("amount"):
		dtext = "%d %s" % [int(dur["amount"]), String(dur.get("unit", ""))]
	var comp: Dictionary = e.get("components", {}) if e.get("components") is Dictionary else {}
	var cbits: Array[String] = []
	for k: String in ["v", "s", "m"]:
		if bool(comp.get(k, false)):
			cbits.append(k.to_upper())
	var meta := "%s%s · %s · components %s" % [("Level %d " % lvl) if lvl > 0 else "Cantrip, ", school.to_lower() if lvl > 0 else school.to_lower(), dtext, ", ".join(cbits) if not cbits.is_empty() else "none"]
	var save: Dictionary = e.get("save", {}) if e.get("save") is Dictionary else {}
	if not save.is_empty():
		var casting: Array = v.d.get("spellcasting", [])
		var dc := SheetKit.breakdown_of((casting[0] as Dictionary).get("dc")).total() if not casting.is_empty() else 0
		meta += " · %s save DC %d" % [String(save.get("ability", "")).to_upper(), dc]
	desc.add_child(SheetStyle.label(meta, 11, SheetStyle.gold()))
	desc.add_child(SheetStyle.label(String(e.get("summary", "")), UiTokens.SIZE_SMALL, SheetStyle.INK_SOFT if not SheetStyle.high_contrast() else SheetStyle.text(), true))
	if not String(e.get("higher_levels", "")).is_empty():
		desc.add_child(SheetStyle.label("At higher levels: %s" % e["higher_levels"], UiTokens.SIZE_CAPTION, SheetStyle.muted(), true))
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 30)
	pad.add_child(desc)
	box.add_child(pad)
	name_b.pressed.connect(func() -> void: desc.visible = not desc.visible)
	return box


static func _cast(v: SheetView, e: Dictionary) -> void:
	var lvl := int(e.get("level", 0))
	if lvl > 0:
		var slots: Array = v.d.get("spell_slots", [])
		var used: Array = CharacterData.read(v.rec, "sheet/spellcasting/slots_used", [])
		var at := -1
		for i in range(lvl - 1, slots.size()):
			if int(slots[i]) - (int(used[i]) if i < used.size() else 0) > 0:
				at = i + 1
				break
		var pact: Dictionary = v.d.get("pact_slots", {})
		if at < 0 and int(pact.get("slots", 0)) - int(CharacterData.read(v.rec, "sheet/spellcasting/pact_slots_used", 0)) > 0 and int(pact.get("slot_level", 0)) >= lvl:
			if not v.cmd(CharacterModule.SLOT_USE, {"pact": true}).ok:
				return
		elif at < 0:
			Bus.toast("No slot of level %d or higher left. Rest to get them back." % lvl, Bus.WARNING)
			return
		elif not v.cmd(CharacterModule.SLOT_USE, {"level": at}).ok:
			return
	if bool(e.get("concentration", false)):
		v.send(CharacterModule.CONCENTRATION, {"spell": String(e.get("id", ""))})
	var casting: Array = v.d.get("spellcasting", [])
	if bool(e.get("attack", false)) or String(e.get("attack_type", "")) != "":
		if not casting.is_empty():
			v.link.act(RollHook.from_breakdown("attack", SheetKit.breakdown_of((casting[0] as Dictionary).get("attack")), v.id, "spell.attack"))
	else:
		Bus.toast("%s casts %s." % [v.hero_name(), e.get("name", "")], Bus.INFO)


static func _forget_spell(v: SheetView, sid: String) -> void:
	var sc: Dictionary = CharacterData.read(v.rec, "sheet/spellcasting", {})
	if (sc.get("prepared", []) as Array).has(sid):
		v.cmd(CharacterModule.SPELL_SET, {"spell": sid, "list": "prepared", "on": false})
	if (sc.get("known", []) as Array).has(sid):
		v.cmd(CharacterModule.SPELL_SET, {"spell": sid, "list": "known", "on": false})


static func _spell_adder(v: SheetView, col: Control, sc: Dictionary) -> void:
	var classes: Array[String] = []
	for cv: Variant in v.sheet().get("classes", []):
		classes.append(String((cv as Dictionary).get("id", "")))
	var max_level := 0
	var slots: Array = v.d.get("spell_slots", [])
	for i in range(slots.size()):
		if int(slots[i]) > 0:
			max_level = i + 1
	max_level = maxi(max_level, int((v.d.get("pact_slots", {}) as Dictionary).get("slot_level", 0)))
	var pick := OptionButton.new()
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.tooltip_text = "Spells of your class you can add, by level."
	pick.fit_to_longest_item = false
	pick.add_item("Add a spell from your class list…")
	var have: Array = (sc.get("prepared", []) as Array) + (sc.get("known", []) as Array)
	var all := RulesAdapter.entries("spell")
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return [int(a.get("level", 0)), String(a.get("name", ""))] < [int(b.get("level", 0)), String(b.get("name", ""))])
	for e: Dictionary in all:
		if int(e.get("level", 0)) > max_level or have.has(e["id"]):
			continue
		var fits := false
		for c: String in classes:
			fits = fits or (e.get("classes", []) as Array).has(c)
		if not fits and not v.link.is_dm():
			continue
		pick.add_item("%s (%s)" % [e.get("name", ""), "cantrip" if int(e.get("level", 0)) == 0 else "level %d" % int(e.get("level", 0))])
		pick.set_item_metadata(pick.item_count - 1, String(e["id"]))
		pick.set_item_tooltip(pick.item_count - 1, String(e.get("summary", "")))
	var r := v.row()
	r.add_child(pick)
	r.add_child(v.small("Prepare", func() -> void: _pick_spell(v, pick, "prepared"), "Add to today's prepared spells"))
	r.add_child(v.small("Learn", func() -> void: _pick_spell(v, pick, "known"), "Add to spells known (cantrips, known casters, a wizard's spellbook)"))
	col.add_child(r)


static func _pick_spell(v: SheetView, pick: OptionButton, list: String) -> void:
	if pick.selected > 0:
		v.cmd(CharacterModule.SPELL_SET, {"spell": String(pick.get_item_metadata(pick.selected)), "list": list, "on": true})


# ------------------------------------------------------------------------------------------------ Inventory

static func inventory(v: SheetView) -> Array[Control]:
	var coins := _coins(v)
	var carry := _carrying(v)
	var items := _items(v)
	var stash: SheetCard = _stash(v) if v.cols > 1 or not v.compact else null
	var out: Array[Control] = [coins, carry, items]
	if stash != null:
		out.append(stash)
	match v.cols:
		1:
			v.place([], [out])
		2:
			v.place([], [[items, {"ratio": 1.5}], [coins, carry] + ([stash] if stash != null else [])])
		_:
			v.place([], [[items, {"ratio": 2.0}], [coins, carry] + ([stash] if stash != null else [])])
	return out


static func _coins(v: SheetView) -> SheetCard:
	var c := v.card("Coins", CharacterData.purse_text(CharacterData.read(v.rec, "sheet/currency", {})), "currency", "sheet/currency")
	var purse: Dictionary = CharacterData.read(v.rec, "sheet/currency", {})
	var r := v.row(UiTokens.SPACE_2)
	var colors := {"pp": Color("d7dce6"), "gp": Color("e3b85c"), "ep": Color("b9c4a8"), "sp": Color("c0c4cc"), "cp": Color("c98a5a")}
	for denom: String in ["pp", "gp", "ep", "sp", "cp"]:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 0)
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var coin := SheetStyle.label("●", 14, colors[denom])
		coin.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(coin)
		var val := SheetValue.new(str(int(purse.get(denom, 0))), true, UiTokens.SIZE_LARGE, true)
		val.display.alignment = HORIZONTAL_ALIGNMENT_CENTER
		val.dm = v.link.is_dm()
		val.range_hint(0, 9999999, "Coins can't go below zero.")
		val.set_editable(v.can("currency"), SheetCore.lock_reason(v.link, v.rec, "currency"))
		var dn := denom
		val.committed.connect(func(n: Variant) -> void:
			var delta := int(n) - int(purse.get(dn, 0))
			if delta != 0:
				v.cmd(CharacterModule.COINS, {"delta": {dn: delta}}))
		box.add_child(val)
		v.track("coin:" + denom, str(int(purse.get(denom, 0))), val.display)
		var cap := SheetStyle.label(denom, 11, SheetStyle.faint())
		cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(cap)
		r.add_child(box)
	c.body.add_child(r)
	if v.can("currency"):
		var ctrl := v.row(UiTokens.SPACE_1)
		var amt := LineEdit.new()
		amt.tooltip_text = "How many coins: a number, or a sum like =12+5."
		amt.text = "1"
		amt.custom_minimum_size = Vector2(56, 28)
		amt.alignment = HORIZONTAL_ALIGNMENT_CENTER
		amt.select_all_on_focus = true
		ctrl.add_child(amt)
		var den := OptionButton.new()
		den.tooltip_text = "Which coin: gp, sp, cp, pp or ep."
		for dn: String in ["gp", "sp", "cp", "pp", "ep"]:
			den.add_item(dn)
		ctrl.add_child(den)
		var n_of := func() -> int:
			var p: Variant = SheetValue._parse(amt.text)
			return int(p) if p != null else 0
		ctrl.add_child(v.small("Add", func() -> void: v.cmd(CharacterModule.COINS, {"delta": {den.get_item_text(den.selected): int(n_of.call())}}), "Add these coins to the purse (Spend takes them away)."))
		ctrl.add_child(v.small("Spend", func() -> void: v.cmd(CharacterModule.COINS, {"delta": {den.get_item_text(den.selected): -int(n_of.call())}}), "Pays with change: a gold piece breaks into silver when needed."))
		ctrl.add_child(v.small("To stash", func() -> void: v.cmd(CharacterModule.STASH_PUT, {"coins": {den.get_item_text(den.selected): int(n_of.call())}}), "Put these coins in the party stash"))
		c.body.add_child(ctrl)
	return c


static func _carrying(v: SheetView) -> SheetCard:
	var carry: Dictionary = v.d.get("carrying", {})
	var w := float(carry.get("weight", 0))
	var cap := float(carry.get("capacity", 0))
	var c := v.card("Carrying", "%s of %d lb" % [str(snappedf(w, 0.1)), int(cap)])
	var ratio := w / maxf(1.0, cap)
	var bar := SheetHpBar.new(8.0)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.body.add_child(bar)
	bar.set_hp(int(ratio * 1000.0), 1000, 0)
	bar.tooltip_text = "%s lb carried of %d lb (Strength × 15)." % [str(snappedf(w, 0.1)), int(cap)]
	var txt := String(carry.get("text", ""))
	c.body.add_child(SheetStyle.label(txt if not txt.is_empty() else "Unencumbered.", UiTokens.SIZE_CAPTION, SheetStyle.muted(), true))
	# attunement: three slots with the items' names
	var attuned: Array[String] = []
	for iv: Variant in CharacterData.read(v.rec, "sheet/inventory", []):
		if bool((iv as Dictionary).get("attuned", false)):
			attuned.append(CharacterOps.item_label(iv as Dictionary))
	var max_att := int(CharacterModule.policy(v.link.state()).get("max_attuned", 3))
	var ar := v.row(UiTokens.SPACE_2)
	ar.add_child(v.caption("Attunement"))
	ar.add_child(v.pips(max_att, attuned.size(), SheetStyle.p()["player"], Callable(), "%d of %d attunement slots in use." % [attuned.size(), max_att]))
	c.body.add_child(ar)
	for i in range(max_att):
		var l := SheetStyle.label(("◆ " + attuned[i]) if i < attuned.size() else "◇ empty slot", UiTokens.SIZE_SMALL, SheetStyle.p()["player"] if i < attuned.size() else SheetStyle.faint())
		c.body.add_child(l)
	return c


static func _items(v: SheetView) -> SheetCard:
	var inv: Array = CharacterData.read(v.rec, "sheet/inventory", [])
	var total_w := 0.0
	for iv: Variant in inv:
		total_w += float(RulesAdapter.entry("item", String((iv as Dictionary).get("item", ""))).get("weight", 0)) * int((iv as Dictionary).get("qty", 1))
	var c := v.card("Items", "%d entries · %s lb" % [inv.size(), str(snappedf(total_w, 0.1))], "inventory", "sheet/inventory")
	var containers: Array[Dictionary] = []
	for iv: Variant in inv:
		if CharacterOps.is_container(iv as Dictionary):
			containers.append(iv)
	var groups: Array[Array] = [["Equipped", func(x: Variant) -> bool: return bool((x as Dictionary).get("equipped", false)) and String((x as Dictionary).get("container", "")).is_empty()],
		["Carried", func(x: Variant) -> bool: return not bool((x as Dictionary).get("equipped", false)) and String((x as Dictionary).get("container", "")).is_empty()]]
	for g: Array in groups:
		var pred: Callable = g[1]
		var shown: Array = inv.filter(pred)
		if shown.is_empty():
			continue
		c.body.add_child(v.caption(String(g[0])))
		for iv: Variant in shown:
			c.body.add_child(_item_row(v, iv as Dictionary, containers, 0))
			if CharacterOps.is_container(iv as Dictionary):
				_contents_of(v, c.body, inv, String((iv as Dictionary)["uid"]), containers, 1)
	if inv.is_empty():
		c.body.add_child(SheetStyle.label("Nothing yet. Add items below, or take something from the party stash.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	if v.can("inventory"):
		_item_adder(v, c.body)
	return c


static func _contents_of(v: SheetView, col: Control, inv: Array, holder: String, containers: Array[Dictionary], depth: int) -> void:
	for iv: Variant in inv:
		if String((iv as Dictionary).get("container", "")) == holder:
			col.add_child(_item_row(v, iv as Dictionary, containers, depth))
			if CharacterOps.is_container(iv as Dictionary) and depth < 4:
				_contents_of(v, col, inv, String((iv as Dictionary)["uid"]), containers, depth + 1)


static func _item_row(v: SheetView, inst: Dictionary, containers: Array[Dictionary], depth: int) -> Control:
	var uid := String(inst.get("uid", ""))
	var e := RulesAdapter.entry("item", String(inst.get("item", "")))
	var r := v.row(UiTokens.SPACE_1)
	if depth > 0:
		var pad := Control.new()
		pad.custom_minimum_size.x = 14 * depth
		r.add_child(pad)
		r.add_child(SheetStyle.label("└", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	var qty := int(inst.get("qty", 1))
	var may := v.can("inventory")
	var name_l := SheetStyle.label(CharacterOps.item_label(inst), UiTokens.SIZE_SMALL, SheetStyle.text())
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tip := String(e.get("summary", ""))
	var props: Array = e.get("properties", []) if e.get("properties") is Array else []
	if not props.is_empty():
		tip += ("\n" if not tip.is_empty() else "") + ", ".join(PackedStringArray(props.map(func(x: Variant) -> String: return String(x).replace("_", " "))))
	name_l.tooltip_text = tip
	name_l.mouse_filter = Control.MOUSE_FILTER_STOP
	name_l.clip_text = true
	name_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	r.add_child(name_l)
	if bool(inst.get("attuned", false)):
		r.add_child(SheetStyle.label("◆", UiTokens.SIZE_CAPTION, SheetStyle.p()["player"]))
	var qv := SheetValue.new("×%d" % qty if qty > 1 or may else "", true, UiTokens.SIZE_CAPTION)
	qv.custom_minimum_size.x = 40
	qv.range_hint(0, 9999)
	qv.dm = v.link.is_dm()
	qv.set_editable(may)
	qv.committed.connect(func(n: Variant) -> void:
		if int(n) <= 0:
			v.cmd(CharacterModule.ITEM_REMOVE, {"uid": uid})
		else:
			v.cmd(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"qty": int(n)}}))
	r.add_child(qv)
	var w := float(e.get("weight", 0))
	var wl := SheetStyle.label("%s lb" % str(snappedf(w * qty, 0.1)) if w > 0 else "", 11, SheetStyle.faint())
	wl.custom_minimum_size.x = 48
	wl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	r.add_child(wl)
	var kind := String(e.get("kind", ""))
	if kind in ["weapon", "armor"] or bool(inst.get("equipped", false)) or e.has("attunement"):
		var on := bool(inst.get("equipped", false))
		var eq := v.small("Equipped" if on else "Equip", func() -> void: _item_flag(v, uid, "equipped", not on), "Equipped armour and weapons drive AC and attacks." + ("\nClick to unequip." if on else ""), SheetStyle.p()["success"] if on else Color.TRANSPARENT)
		eq.custom_minimum_size.x = 78
		eq.disabled = not may
		eq.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		r.add_child(eq)
	else:
		var slot := Control.new()
		slot.custom_minimum_size.x = 78
		r.add_child(slot)
	if bool(e.get("attunement", false)) or bool(inst.get("attuned", false)) or inst.has("effects"):
		var att_on := bool(inst.get("attuned", false))
		var att := v.small("Attuned" if att_on else "Attune", func() -> void: _item_flag(v, uid, "attuned", not att_on), "Attunement: three items at most.", SheetStyle.p()["player"] if att_on else Color.TRANSPARENT)
		att.custom_minimum_size.x = 68
		att.disabled = not may
		att.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
		r.add_child(att)
	else:
		var slot2 := Control.new()
		slot2.custom_minimum_size.x = 68
		r.add_child(slot2)
	if not may:
		return r
	var menu := MenuButton.new()
	menu.text = "⋯"
	menu.tooltip_text = "Move, give, stash or remove"
	menu.flat = true
	var pm := menu.get_popup()
	var actions: Array[Callable] = []
	if not String(inst.get("container", "")).is_empty():
		pm.add_item("Take out of the container")
		actions.append(func() -> void: v.cmd(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"container": ""}}))
	for c: Dictionary in containers:
		if String(c["uid"]) != uid and String(c["uid"]) != String(inst.get("container", "")):
			pm.add_item("Put in %s" % CharacterOps.item_label(c))
			var target := String(c["uid"])
			actions.append(func() -> void: v.cmd(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"container": target}}))
	if props.has("versatile"):
		pm.add_item("Hold in one hand" if bool(inst.get("two_handed", false)) else "Hold in two hands")
		actions.append(func() -> void: v.cmd(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {"two_handed": not bool(inst.get("two_handed", false))}}))
	if SheetCore.can(v.link, &"character.give"):
		for other: Dictionary in CharacterModule.characters(v.link.state()):
			if String(other["id"]) == v.id:
				continue
			pm.add_item("Give to %s" % CharacterOps.name_of(other))
			var to := String(other["id"])
			actions.append(func() -> void: v.cmd(&"character.give", {"to": to, "uid": uid, "qty": 1}))
	pm.add_item("Put in the party stash")
	actions.append(func() -> void: v.cmd(CharacterModule.STASH_PUT, {"uid": uid}))
	if qty > 1:
		pm.add_item("Remove one")
		actions.append(func() -> void: v.cmd(CharacterModule.ITEM_REMOVE, {"uid": uid, "qty": 1}))
	pm.add_item("Remove" if qty <= 1 else "Remove all")
	actions.append(func() -> void: v.cmd(CharacterModule.ITEM_REMOVE, {"uid": uid}))
	pm.id_pressed.connect(func(i: int) -> void:
		if i >= 0 and i < actions.size():
			actions[i].call())
	r.add_child(menu)
	return r


static func _item_flag(v: SheetView, uid: String, flag: String, on: bool) -> void:
	v.cmd(CharacterModule.ITEM_UPDATE, {"uid": uid, "changes": {flag: on}})


static func _item_adder(v: SheetView, col: Control) -> void:
	var add := v.row(UiTokens.SPACE_1)
	var search := LineEdit.new()
	search.tooltip_text = "Type part of an item's name to find it in the rules."
	search.placeholder_text = "Find an item (rope, potion, longsword…)"
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.add_child(search)
	var pick := OptionButton.new()
	pick.custom_minimum_size.x = 170
	pick.tooltip_text = "The items that match what you typed."
	pick.fit_to_longest_item = false
	pick.clip_text = true
	add.add_child(pick)
	var qty := LineEdit.new()
	qty.tooltip_text = "How many to add."
	qty.text = "1"
	qty.custom_minimum_size.x = 44
	qty.alignment = HORIZONTAL_ALIGNMENT_CENTER
	add.add_child(qty)
	var buy := CheckBox.new()
	buy.text = "Pay"
	buy.tooltip_text = "Pay the item's price from your coins (with change)."
	add.add_child(buy)
	var fill := func(q: String) -> void:
		pick.clear()
		var n := 0
		for e: Dictionary in RulesAdapter.entries("item"):
			if n >= 60:
				break
			if q.is_empty() or String(e.get("name", "")).to_lower().contains(q.to_lower()):
				pick.add_item(String(e.get("name", e["id"])))
				pick.set_item_metadata(pick.item_count - 1, String(e["id"]))
				n += 1
	fill.call("")
	search.text_changed.connect(func(t: String) -> void: fill.call(t))
	add.add_child(v.small("Add", func() -> void:
		if pick.item_count == 0:
			return
		var item_id := String(pick.get_item_metadata(pick.selected))
		var q: Variant = SheetValue._parse(qty.text)
		var n := maxi(1, int(q) if q != null else 1)
		var payload := {"item": item_id, "qty": n}
		if buy.button_pressed:
			var cost: Dictionary = RulesAdapter.entry("item", item_id).get("cost", {})
			if not cost.is_empty():
				payload["price"] = {String(cost.get("unit", "gp")): int(cost.get("amount", 0)) * n}
		v.cmd(CharacterModule.ITEM_ADD, payload), "Add the chosen item to the pack (tick Buy to pay for it from the purse)."))
	col.add_child(add)


static func _stash(v: SheetView) -> SheetCard:
	var stash: Dictionary = CharacterData.read(v.link.state(), "heroes/stash", {})
	var items: Array = stash.get("items", [])
	var c := v.card("Party stash", "shared · %s" % CharacterData.purse_text(stash.get("currency", {})))
	if items.is_empty():
		c.body.add_child(SheetStyle.label("Empty. An item's ⋯ menu puts it here for everyone.", UiTokens.SIZE_CAPTION, SheetStyle.faint(), true))
	for iv: Variant in items:
		var inst: Dictionary = iv
		var uid := String(inst.get("uid", ""))
		var r := v.row()
		var l := SheetStyle.label("%s%s" % [CharacterOps.item_label(inst), (" ×%d" % int(inst.get("qty", 1))) if int(inst.get("qty", 1)) > 1 else ""], UiTokens.SIZE_SMALL)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(l)
		if v.editable:
			r.add_child(v.small("Take one", func() -> void: v.cmd(CharacterModule.STASH_TAKE, {"uid": uid, "qty": 1})))
			r.add_child(v.small("Take all", func() -> void: v.cmd(CharacterModule.STASH_TAKE, {"uid": uid})))
		c.body.add_child(r)
	return c


# ------------------------------------------------------------------------------------------------ Features

static func features(v: SheetView) -> Array[Control]:
	var sh := v.sheet()
	var ccol := v.card("Class features", "", "class", "sheet/classes")
	for cv: Variant in sh.get("classes", []):
		var cd: Dictionary = cv
		var lvl := int(cd.get("level", 1))
		var sources: Array = [RulesAdapter.entry("class", String(cd.get("id", "")))]
		if cd.has("subclass"):
			sources.append(RulesAdapter.entry("subclass", String(cd["subclass"])))
		for src: Variant in sources:
			var sd: Dictionary = src
			if sd.is_empty():
				continue
			ccol.body.add_child(v.caption("%s" % sd.get("name", "")))
			var latest := {}
			for fv: Variant in sd.get("features", []):
				var f: Dictionary = fv
				if int(f.get("level", 99)) <= lvl and not String(f.get("id", "")) in ["ability_score_improvement", "subclass_feature"]:
					latest[String(f.get("id", ""))] = f  # a later row of the same feature replaces the earlier one
			for f: Variant in latest.values():
				ccol.body.add_child(_feature(v, String((f as Dictionary).get("name", "")), String((f as Dictionary).get("summary", "")), "level %d" % int((f as Dictionary).get("level", 1))))
	if (sh.get("classes", []) as Array).is_empty():
		ccol.body.add_child(SheetStyle.label("Choose a class to see its features.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	var rcol := v.card("Race traits", "", "identity", "sheet/species")
	var race := RulesAdapter.entry("race", String(sh.get("species", "")))
	var sub := RulesAdapter.entry("subrace", String(sh.get("subspecies", "")))
	for src: Dictionary in [race, sub]:
		for tv: Variant in src.get("traits", []):
			var t: Dictionary = tv
			rcol.body.add_child(_feature(v, String(t.get("name", "")), String(t.get("summary", "")), String(src.get("name", ""))))
	if race.is_empty():
		rcol.body.add_child(SheetStyle.label(String(CharacterData.read(v.rec, "meta/hints/species", "Choose a race to see its traits.")), UiTokens.SIZE_CAPTION, SheetStyle.faint(), true))
	var bcol := v.card("Background & feats", "", "identity", "sheet/background")
	var bg := RulesAdapter.entry("background", String(sh.get("background", "")))
	if bg.is_empty():
		bcol.body.add_child(SheetStyle.label("No background yet.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	else:
		var bf: Dictionary = bg.get("feature", {})
		bcol.body.add_child(_feature(v, String(bf.get("name", bg.get("name", ""))), String(bf.get("summary", "")), String(bg.get("name", ""))))
	for fv: Variant in sh.get("feats", []):
		var fe := RulesAdapter.entry("feat", String(fv))
		bcol.body.add_child(_feature(v, String(fe.get("name", fv)), String(fe.get("summary", "")), "feat"))
	var pcol := _proficiencies(v, race)
	match v.cols:
		1:
			v.place([], [[ccol, rcol, bcol, pcol]])
		_:
			v.place([], [[ccol, {"ratio": 1.3}], [rcol, bcol, pcol]] if v.cols == 2 else [[ccol, {"ratio": 1.4}], [rcol, bcol], [pcol]])
	return [ccol, rcol, bcol, pcol]


static func _feature(_v: SheetView, title: String, summary: String, tag: String) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	var head := HBoxContainer.new()
	var t := SheetStyle.label(title, UiTokens.SIZE_SMALL, SheetStyle.text())
	t.add_theme_font_override("font", UiTokens.heading_font())
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	head.add_child(SheetStyle.label(tag, 11, SheetStyle.faint()))
	box.add_child(head)
	box.add_child(SheetStyle.label(summary, UiTokens.SIZE_CAPTION, SheetStyle.INK_SOFT if not SheetStyle.high_contrast() else SheetStyle.muted(), true))
	return box


## Armour, weapons, tools and languages: from the class and race, plus the sheet's own list (editable).
static func _proficiencies(v: SheetView, race: Dictionary) -> SheetCard:
	var c := v.card("Proficiencies & languages", "", "proficiencies", "sheet/proficiencies")
	var sh := v.sheet()
	var profs: Dictionary = sh.get("proficiencies", {})
	var first: Dictionary = {}
	if not (sh.get("classes", []) as Array).is_empty():
		first = (sh["classes"] as Array)[0]
	var cls := RulesAdapter.entry("class", String(first.get("id", "")))
	var lines := [
		["Armor", "armor", cls.get("armor_proficiencies", [])],
		["Weapons", "weapons", cls.get("weapon_proficiencies", [])],
		["Tools", "tools", cls.get("tool_proficiencies", [])],
		["Languages", "languages", race.get("languages", [])],
	]
	var may := v.can("proficiencies")
	for ln: Variant in lines:
		var pair: Array = ln
		var key := String(pair[1])
		var fixed: Array = pair[2] if pair[2] is Array else []
		var own: Array = profs.get(key, []) if profs.get(key) is Array else []
		var r := v.row(UiTokens.SPACE_2)
		var k := SheetStyle.label(String(pair[0]), UiTokens.SIZE_SMALL, SheetStyle.muted())
		k.custom_minimum_size.x = 80
		r.add_child(k)
		var flow := HFlowContainer.new()
		flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		flow.add_theme_constant_override("h_separation", 4)
		flow.add_theme_constant_override("v_separation", 4)
		var seen: Array[String] = []
		for x: Variant in fixed:
			var s := String(x).replace("_", " ")
			if not seen.has(s):
				seen.append(s)
				flow.add_child(SheetStyle.label(s, UiTokens.SIZE_CAPTION, SheetStyle.text()))
		for x: Variant in own:
			var s2 := String(x).replace("_", " ")
			if seen.has(s2):
				continue
			seen.append(s2)
			var raw := String(x)
			if may:
				var b := v.small("%s ×" % s2, func() -> void:
					var list: Array = (CharacterData.read(v.rec, "sheet/proficiencies/" + key, []) as Array).duplicate()
					list.erase(raw)
					v.edit({"sheet/proficiencies/" + key: list}, "removed %s" % s2), "Remove")
				b.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
				b.custom_minimum_size.y = 22
				flow.add_child(b)
			else:
				flow.add_child(SheetStyle.label(s2, UiTokens.SIZE_CAPTION, SheetStyle.text()))
		if seen.is_empty():
			flow.add_child(SheetStyle.label("—", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
		if may:
			var add := LineEdit.new()
			add.tooltip_text = "Type a proficiency or language, then Enter."
			add.placeholder_text = "+ add"
			add.custom_minimum_size = Vector2(70, 22)
			add.add_theme_font_size_override("font_size", UiTokens.SIZE_CAPTION)
			add.text_submitted.connect(func(t: String) -> void:
				var val := t.strip_edges().to_lower().replace(" ", "_")
				if val.is_empty():
					return
				var list: Array = (CharacterData.read(v.rec, "sheet/proficiencies/" + key, []) as Array).duplicate()
				if not list.has(val):
					list.append(val)
					v.edit({"sheet/proficiencies/" + key: list}, "added %s" % t.strip_edges()))
			flow.add_child(add)
		r.add_child(flow)
		c.body.add_child(r)
	return c


# ------------------------------------------------------------------------------------------------ Notes

static func notes(v: SheetView) -> Array[Control]:
	var details := v.card("Details", "", "identity", "sheet/details")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 2)
	details.body.add_child(grid)
	grid.add_child(SheetStyle.label("Name", UiTokens.SIZE_SMALL, SheetStyle.muted()))
	var nm := v.field("sheet/name", false, UiTokens.SIZE_SMALL, "identity")
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(nm)
	for fv: Variant in SheetKit.layout().get("detail_fields", []):
		var f: Dictionary = fv
		grid.add_child(SheetStyle.label(String(f["label"]), UiTokens.SIZE_SMALL, SheetStyle.muted()))
		var fe := v.field(String(f["path"]), false, UiTokens.SIZE_SMALL, "bio")
		fe.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(fe)
	var bio: Array[Control] = []
	for fv: Variant in SheetKit.layout().get("bio_fields", []):
		var f: Dictionary = fv
		var c := v.card(String(f["label"]), "", "bio", String(f["path"]))
		c.body.add_child(_text_editor(v, String(f["path"]), int(f.get("lines", 3))))
		bio.append(c)
	var mine := v.link.is_dm() or String(CharacterData.read(v.rec, "meta/owner", "")) == v.link.actor
	var privc: SheetCard = null
	var share := bool(CharacterData.read(v.rec, "meta/notes/share_with_dm", false))
	if mine and not (v.link.is_dm() and not share and not String(CharacterData.read(v.rec, "meta/owner", "")).is_empty()):
		privc = v.card("Private notes", "only you" + (" and the DM" if share else ""), "notes")
		privc.body.add_child(_text_editor(v, "meta/notes/private", 6))
		var sh := CheckBox.new()
		sh.tooltip_text = "On: the DM can read your private notes. Off: only you can."
		sh.text = "Let the DM read these"
		sh.button_pressed = share
		sh.toggled.connect(func(on: bool) -> void: v.edit({"meta/notes/share_with_dm": on}, "note sharing"))
		privc.body.add_child(sh)
	elif v.link.is_dm():
		privc = v.card("Private notes")
		privc.body.add_child(SheetStyle.label("The player keeps these private. They can choose to share them with you.", UiTokens.SIZE_CAPTION, SheetStyle.faint(), true))
	var dmc: SheetCard = null
	if v.link.is_dm():
		dmc = v.card("DM notes on this character", "never sent to players")
		dmc.body.add_child(_text_editor(v, "meta/dm_notes", 4))
	var party := v.card("Party notes", "the whole table reads and edits these")
	party.body.add_child(_text_editor(v, "heroes/party_notes", 6, func(t: String) -> void: v.link.edit(CharacterModule.PARTY_NOTES, {"text": t})))
	var hist := _history(v)
	var copy: SheetCard = copy_card(v) if v.editable else null
	var left: Array = [details]
	left.append_array(bio)
	var right: Array = []
	for x: Variant in [copy, privc, dmc, party, hist]:
		if x != null:
			right.append(x)
	var all: Array[Control] = []
	for x: Variant in left + right:
		all.append(x as Control)
	match v.cols:
		1:
			v.place([], [all])
		2:
			v.place([], [left, right])
		_:
			var mid: Array = bio.slice(3)
			var first: Array = [details]
			first.append_array(bio.slice(0, 3))
			v.place([], [first, mid, right])
	return all


## "A copy on this PC": when this hero was last kept here, Keep a copy now, Restore my hero (Phase 14).
static func copy_card(v: SheetView) -> SheetCard:
	var c := v.card("A copy on this PC", "saves are never lost")
	var latest := HeroCopy.latest(v.id)
	var line := "No copy on this PC yet. At a table it's kept after every change."
	if not latest.is_empty():
		line = "Copy %d kept %s. A new one is kept after every change at the table, and 20 older ones stay." % [int(latest["version"]), SheetCore.when_text(int(latest["updated"]))]
	var l := SheetStyle.label(line, UiTokens.SIZE_CAPTION, SheetStyle.muted(), true)
	c.body.add_child(l)
	var r := v.row(UiTokens.SPACE_2)
	r.add_child(v.small("Keep a copy", func() -> void: keep_copy(v), "Save %s's sheet and your notes on this PC now." % v.hero_name(), UiTokens.GOLD))
	var rb := v.small("Restore my hero…", func() -> void: restore_dialog(v), "Put this PC's copy back at the table: you see every difference first.")
	rb.disabled = latest.is_empty()
	r.add_child(rb)
	c.body.add_child(r)
	return c


static func keep_copy(v: SheetView) -> void:
	var r := HeroCopy.keep(v.link.record(v.id))
	if r.ok:
		Bus.toast("Kept a copy of %s on this PC (copy %d)." % [v.hero_name(), int((r.value as Dictionary).get("version", 0))], Bus.SUCCESS)
		v.refresh()
	else:
		Bus.toast(r.message, Bus.WARNING)


## Shows what the copy would change, then restores it.
static func restore_dialog(v: SheetView) -> Modal:
	var latest := HeroCopy.latest(v.id)
	var m := Modal.new()
	m.set_title("Restore %s?" % v.hero_name())
	if latest.is_empty():
		m.set_message("There's no copy of this hero on this PC yet.")
		m.add_button("Close", false)
		m.open()
		return m
	var diffs := HeroCopy.differences(latest["record"] as Dictionary, v.link.record(v.id))
	m.set_message(("Copy %d, kept %s. " % [int(latest["version"]), SheetCore.when_text(int(latest["updated"]))]) +
		("It matches the table." if diffs.is_empty() else "%d difference%s (the copy's value → the table's now):" % [diffs.size(), "" if diffs.size() == 1 else "s"]))
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 2)
	for i in range(mini(diffs.size(), 12)):
		var dd: Dictionary = diffs[i]
		var txt := "%s: %s → %s" % [String(dd["path"]).replace("/", " › "), _short(dd["local"]), _short(dd["host"])]
		list.add_child(SheetStyle.label(txt, UiTokens.SIZE_CAPTION, SheetStyle.muted(), true))
	if diffs.size() > 12:
		list.add_child(SheetStyle.label("…and %d more." % (diffs.size() - 12), UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	if not v.link.is_dm():
		list.add_child(SheetStyle.label("XP, level grants and the DM's overrides stay as the DM set them.", UiTokens.SIZE_CAPTION, SheetStyle.faint(), true))
	m.body.add_child(list)
	m.add_button("Cancel", false)
	var go := m.add_button("Restore", true, &"PrimaryButton")
	go.disabled = diffs.is_empty()
	m.closed.connect(func(ok: bool) -> void:
		if not ok:
			return
		var r := HeroCopy.restore(v.link, v.id)
		if not r.ok:
			Bus.toast(r.message, Bus.WARNING)
			return
		var refused: Array = (r.value as Dictionary).get("refused", [])
		Bus.toast("Restored %s from this PC's copy.%s" % [v.hero_name(), (" The DM must restore: %s." % ", ".join(PackedStringArray(refused))) if not refused.is_empty() else ""], Bus.SUCCESS, "Undo", v.link.undo))
	m.open()
	return m


static func _short(x: Variant) -> String:
	if x == null:
		return "—"
	var s := JSON.stringify(x) if (x is Dictionary or x is Array) else str(x)
	return s if s.length() <= 40 else s.left(38) + "…"


static func _text_editor(v: SheetView, path: String, lines: int, on_save: Callable = Callable()) -> TextEdit:
	var te := TextEdit.new()
	te.tooltip_text = "Click to write. It saves when you click away, and Undo takes it back."
	var party := path.begins_with("heroes/")
	te.text = String(CharacterData.read(v.link.state(), path, "") if party else CharacterData.read(v.rec, path, ""))
	te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	te.custom_minimum_size.y = 20 + lines * 20
	te.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	te.add_theme_stylebox_override("normal", SheetStyle.well(UiTokens.RADIUS_M, UiTokens.SPACE_2, UiTokens.SPACE_1))
	te.placeholder_text = "Write here. It saves when you click away."
	var group := String(CharacterData.group_of(path).get("id", "")) if not party else ""
	te.editable = party or v.can(group)
	te.focus_exited.connect(func() -> void:
		var old := String(CharacterData.read(v.link.state(), path, "") if party else CharacterData.read(v.rec, path, ""))
		if te.text == old:
			return
		if on_save.is_valid():
			on_save.call(te.text)
		else:
			v.edit({path: te.text}, "notes"))
	return te


static func _history(v: SheetView) -> SheetCard:
	var c := v.card("History", "every change: who, what, before → after")
	var head := v.row()
	head.add_child(SheetStyle.label("Undo takes back the latest change (the DM can undo anyone's).", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	head.add_child(v.small("Undo last", v.link.undo, "Take back the last change made on this sheet."))
	c.body.add_child(head)
	var audit: Array = CharacterData.read(v.rec, "meta/audit", [])
	var shown := 0
	for i in range(audit.size() - 1, -1, -1):
		if shown >= 30:
			break
		shown += 1
		var a: Dictionary = audit[i]
		var r := v.row(UiTokens.SPACE_2)
		var who := SheetStyle.label("%s" % String(a.get("actor", "")), 11, SheetStyle.p()["dm"] if String(a.get("role", "")) == "dm" else SheetStyle.p()["player"])
		who.custom_minimum_size.x = 64
		who.clip_text = true
		r.add_child(who)
		var what := SheetStyle.label(String(a.get("what", "")), UiTokens.SIZE_CAPTION, SheetStyle.text(), true)
		what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tips: Array[String] = []
		for cv: Variant in a.get("changes", []):
			var ch: Dictionary = cv
			tips.append("%s: %s" % [ch.get("p", ""), ("%+d" % int(ch["add"])) if ch.has("add") else "%s → %s" % [str(ch.get("from")), str(ch.get("to"))]])
		what.tooltip_text = "\n".join(tips)
		what.mouse_filter = Control.MOUSE_FILTER_STOP
		r.add_child(what)
		r.add_child(SheetStyle.label(SheetCore.when_text(int(a.get("at", 0))), 11, SheetStyle.faint()))
		c.body.add_child(r)
	if audit.is_empty():
		c.body.add_child(SheetStyle.label("No changes yet.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	return c


# ------------------------------------------------------------------------------------------------ XP & Level

static func xp(v: SheetView) -> Array[Control]:
	var prog := SheetCore.progress(v.link, v.rec)
	var milestone := String(prog["levelling"]) == "milestone"
	var main := v.card("Experience", "2014 table" if not milestone else "milestone levelling", "class", "sheet/xp")
	var big := XpBar.new(false)
	big.custom_minimum_size.y = 44
	big.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.body.add_child(big)
	big.set_track(prog, false)
	var r := v.row(UiTokens.SPACE_4)
	r.add_child(_figure(v, SheetCore.grouped(int(prog["xp"])), "XP now", "xp_now"))
	if not milestone and not bool(prog["max"]):
		r.add_child(_figure(v, SheetCore.grouped(int(prog["next"])), "for level %d" % (int(prog["level"]) + 1)))
		r.add_child(_figure(v, SheetCore.grouped(int(prog["to_next"])) if not bool(prog["ready"]) else "Ready!", "to go" if not bool(prog["ready"]) else "level up"))
	r.add_child(_figure(v, str(int(prog["level"])), "level"))
	main.body.add_child(r)
	var expl := ""
	if milestone:
		expl = "This table levels up by milestones: the DM decides when the party reaches a new level. XP awards are still kept below."
		if int(prog["grants"]) > 0:
			expl = "The DM granted a level: open the level-up to choose hit points and new features."
	elif bool(prog["ready"]):
		expl = "%s has enough XP for level %d. Level up to choose hit points and see what's new." % [v.hero_name(), int(prog["level"]) + 1]
	else:
		expl = "XP comes from the DM's awards. Level %d needs %s XP." % [int(prog["level"]) + 1, SheetCore.grouped(int(prog["next"]))]
	main.body.add_child(SheetStyle.label(expl, UiTokens.SIZE_CAPTION, SheetStyle.muted(), true))
	var acts := v.row(UiTokens.SPACE_2)
	if v.editable and (bool(prog["ready"]) or v.link.is_dm()):
		var lv := Button.new()
		lv.text = "Level up to %d" % (int(prog["level"]) + 1)
		lv.theme_type_variation = &"PrimaryButton" if bool(prog["ready"]) else &""
		lv.disabled = bool(prog["max"])
		lv.tooltip_text = "Hit points by the table's rule, new features and slots, subclass and ability improvements."
		lv.pressed.connect(func() -> void: v.level_up_requested.emit(v.id))
		acts.add_child(lv)
	if v.link.is_dm():
		acts.add_child(v.small("Award XP…", func() -> void:
			var dlg := XpAwardDialog.new()
			var only: Array[String] = [v.id]
			dlg.setup(v.link, only)
			dlg.open(), "Give XP to %s (or the whole party), with a reason." % v.hero_name(), SheetStyle.gold()))
		if milestone:
			acts.add_child(v.small("Grant a level", func() -> void:
				var ids: Array[String] = [v.id]
				SheetCore.grant_level(v.link, ids), "Milestone: let %s level up once." % v.hero_name()))
		if v.dm_mode:
			var set_xp := SheetValue.new(str(int(prog["xp"])), true, UiTokens.SIZE_SMALL, true)
			set_xp.dm = true
			set_xp.range_hint(0, 355000)
			set_xp.set_editable(true)
			set_xp.display.tooltip_text = "Set XP directly (a correction, kept in the history). Awards are better: they keep a reason."
			set_xp.committed.connect(func(n: Variant) -> void: v.edit({"sheet/xp": int(n)}, "set XP to %d" % int(n)))
			acts.add_child(SheetStyle.label("Set XP", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
			acts.add_child(set_xp)
	if acts.get_child_count() > 0:
		main.body.add_child(acts)
	else:
		acts.free()  # nothing to show (a player not yet ready): never added, so free it here
	var log := _award_log(v)
	var table := _xp_table(v, prog)
	var rules := _level_rules(v)
	var classes := _class_levels(v)
	match v.cols:
		1:
			v.place([], [[main, log, classes, rules, table]])
		2:
			v.place([], [[main, log], [classes, rules, table]])
		_:
			v.place([], [[main, log, {"ratio": 1.5}], [classes, rules], [table]])
	return [main, log, classes, rules, table]


static func _figure(v: SheetView, big: String, small_text: String, key: String = "") -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", -2)
	var n := SheetStyle.number_label(big, 26, SheetStyle.text())
	box.add_child(n)
	box.add_child(SheetStyle.label(small_text, 11, SheetStyle.faint()))
	if not key.is_empty():
		v.track(key, big, n)
	return box


## Who gave what, when and why (newest first), with the running total.
static func _award_log(v: SheetView) -> SheetCard:
	var entries := SheetCore.xp_log(v.rec)
	var c := v.card("Awards", "%d award%s" % [entries.size(), "" if entries.size() == 1 else "s"])
	if entries.is_empty():
		c.body.add_child(SheetStyle.label("No XP awarded yet. The DM awards it from here or from the party screen.", UiTokens.SIZE_CAPTION, SheetStyle.faint(), true))
		return c
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 3)
	for h: String in ["XP", "Why", "From", "When"]:
		grid.add_child(v.caption(h))
	var total := int(v.sheet().get("xp", 0))
	var shown := 0
	for e: Dictionary in entries:
		if shown >= 40:
			break
		shown += 1
		var amt := int(e["amount"])
		var a := SheetStyle.number_label(("+%s" % SheetCore.grouped(amt)) if amt >= 0 else SheetCore.grouped(amt), UiTokens.SIZE_SMALL, SheetStyle.gold_bright() if amt >= 0 else SheetStyle.p()["danger"])
		a.tooltip_text = "%s XP after this award." % SheetCore.grouped(total)
		a.mouse_filter = Control.MOUSE_FILTER_STOP
		total -= amt
		grid.add_child(a)
		var why := SheetStyle.label(String(e["reason"]) if not String(e["reason"]).is_empty() else "—", UiTokens.SIZE_SMALL, SheetStyle.text(), true)
		why.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		why.custom_minimum_size.x = 120
		grid.add_child(why)
		grid.add_child(SheetStyle.label(SheetCore.actor_label(v.link, String(e["by"])), UiTokens.SIZE_CAPTION, SheetStyle.muted()))
		grid.add_child(SheetStyle.label(SheetCore.when_text(int(e["at"])), UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	c.body.add_child(grid)
	return c


## The 2014 XP table, with this hero's place on it.
static func _xp_table(v: SheetView, prog: Dictionary) -> SheetCard:
	var c := v.card("XP table", "2014 · prof. bonus")
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 1)
	var lvl := int(prog["level"])
	for i in range(1, 21):
		var here := i == lvl
		var next := i == lvl + 1
		var col := SheetStyle.gold_bright() if here else (SheetStyle.text() if next else SheetStyle.faint())
		grid.add_child(SheetStyle.label(("▸ %d" if here else "%d") % i, UiTokens.SIZE_CAPTION, col))
		grid.add_child(SheetStyle.label(SheetCore.grouped(CharacterData.xp_for_level(i)), UiTokens.SIZE_CAPTION, col))
		grid.add_child(SheetStyle.label("+%d" % RulesMath.proficiency_for_level(i), UiTokens.SIZE_CAPTION, col))
	c.body.add_child(grid)
	return c


## The table's levelling rules (the DM sets them; players see them).
static func _level_rules(v: SheetView) -> SheetCard:
	var c := v.card("Levelling at this table")
	var dm := v.link.is_dm()
	var mode := SheetCore.levelling(v.link)
	var hp := SheetCore.level_up_hp(v.link)
	var r1 := v.row(UiTokens.SPACE_2)
	r1.add_child(SheetStyle.label("Levels by", UiTokens.SIZE_SMALL, SheetStyle.muted()))
	if dm:
		var seg := OptionButton.new()
		seg.tooltip_text = "How heroes level at this table: by the XP you award (2014 table) or when you grant a milestone."
		seg.add_item("Experience points")
		seg.add_item("Milestones (the DM says when)")
		seg.select(1 if mode == "milestone" else 0)
		seg.item_selected.connect(func(i: int) -> void: SheetCore.set_levelling(v.link, "milestone" if i == 1 else "xp"))
		r1.add_child(seg)
	else:
		r1.add_child(SheetStyle.label("milestones" if mode == "milestone" else "experience points", UiTokens.SIZE_SMALL, SheetStyle.text()))
	c.body.add_child(r1)
	var r2 := v.row(UiTokens.SPACE_2)
	r2.add_child(SheetStyle.label("Hit points", UiTokens.SIZE_SMALL, SheetStyle.muted()))
	var names := {"average": "the average", "roll": "a roll of the hit die", "player_choice": "the player's choice"}
	if dm:
		var hp_pick := OptionButton.new()
		hp_pick.tooltip_text = "Hit points on level up: the player chooses, always the average, or always a roll."
		for k: String in ["player_choice", "average", "roll"]:
			var nm := String(names[k])
			hp_pick.add_item(nm.left(1).to_upper() + nm.substr(1))
			hp_pick.set_item_metadata(hp_pick.item_count - 1, k)
			if k == hp:
				hp_pick.select(hp_pick.item_count - 1)
		hp_pick.item_selected.connect(func(i: int) -> void: SheetCore.set_level_up_hp(v.link, String(hp_pick.get_item_metadata(i))))
		r2.add_child(hp_pick)
	else:
		var shown := String(names.get(hp, hp))
		r2.add_child(SheetStyle.label(shown.left(1).to_upper() + shown.substr(1), UiTokens.SIZE_SMALL, SheetStyle.text()))
	c.body.add_child(r2)
	return c


static func _class_levels(v: SheetView) -> SheetCard:
	var c := v.card("Classes", "", "class", "sheet/classes")
	var dice := CharacterData.hit_dice(v.sheet(), RulesAdapter.class_defs(v.sheet()))
	var classes: Array = v.sheet().get("classes", [])
	for i in range(classes.size()):
		var cd: Dictionary = classes[i]
		var cid := String(cd.get("id", ""))
		var def := RulesAdapter.entry("class", cid)
		var r := v.row(UiTokens.SPACE_2)
		var nm := SheetStyle.label(RulesAdapter.name_of("class", cid), UiTokens.SIZE_BODY, SheetStyle.text())
		nm.add_theme_font_override("font", UiTokens.heading_font())
		r.add_child(nm)
		if v.link.is_dm() and v.dm_mode:
			var lv := SheetValue.new(str(int(cd.get("level", 1))), true, UiTokens.SIZE_BODY, true)
			lv.dm = true
			lv.range_hint(1, 20, "Class levels run from 1 to 20.")
			lv.set_editable(true)
			lv.display.tooltip_text = "The DM's catch-up: set the class level directly (no level-up choices)."
			var idx := i
			lv.committed.connect(func(n: Variant) -> void:
				var all: Array = (v.sheet().get("classes", []) as Array).duplicate(true)
				if idx < all.size():
					(all[idx] as Dictionary)["level"] = int(n)
					v.edit({"sheet/classes": all}, "set class level"))
			r.add_child(lv)
		else:
			r.add_child(SheetStyle.label(str(int(cd.get("level", 1))), UiTokens.SIZE_BODY, SheetStyle.gold_bright()))
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(sp)
		r.add_child(SheetStyle.label("hit die d%d" % int(def.get("hit_die", 8)), UiTokens.SIZE_CAPTION, SheetStyle.faint()))
		c.body.add_child(r)
		if cd.has("subclass"):
			c.body.add_child(SheetStyle.label(RulesAdapter.name_of("subclass", String(cd["subclass"])), UiTokens.SIZE_CAPTION, SheetStyle.muted()))
	if classes.is_empty():
		c.body.add_child(SheetStyle.label("No class yet.", UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	var dice_text: Array[String] = []
	for k: Variant in dice:
		dice_text.append("%dd%d" % [int((dice[k] as Dictionary)["total"]), int(k)])
	if not dice_text.is_empty():
		c.body.add_child(SheetStyle.label("Hit dice: %s." % " + ".join(dice_text), UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	c.body.add_child(SheetStyle.label("Proficiency bonus +%d at character level %d." % [RulesMath.proficiency_for_level(maxi(1, CharacterData.total_level(v.sheet()))), CharacterData.total_level(v.sheet())], UiTokens.SIZE_CAPTION, SheetStyle.faint()))
	return c
