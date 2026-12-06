class_name CombatLogView
extends VBoxContainer
## The combat log (Phase 8): one readable line per step, newest at the bottom ("Goblin 2 hits Brisky with
## Scimitar: 17 vs AC 15, 5 slashing."). The DM sees the hidden numbers and the hidden steps; players see what
## the table saw. The DM's ⟲ on a line rewinds the fight to just before it, after a confirm that lists every
## step it takes back (plain store undos, so Redo brings them back).

signal rewound(count: int)

const MAX_LINES := 150  # the newest lines; older ones stay in the fight's history

var link: CombatLink
var list: VBoxContainer
var scroller: ScrollContainer
var _count := -1
var _open := {}  # log line ids whose breakdown is open


func _init(combat_link: CombatLink) -> void:
	link = combat_link
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(CombatUi.label("Combat log", &"H3"))
	list = CombatUi.column(UiTokens.SPACE_1)
	scroller = CombatUi.scroll(list)
	scroller.custom_minimum_size.y = 120
	add_child(scroller)


func refresh() -> void:
	var entries := CombatState.log_entries(link.state())
	CombatUi.clear(list)
	var dm := link.is_dm()
	var last_round := -1
	var first := maxi(0, entries.size() - MAX_LINES)
	if first > 0:
		list.add_child(CombatUi.label("%d earlier steps are in the fight's history (rewind or the saved log)." % first, &"Caption", true))
	for i in range(first, entries.size()):
		var ed: Dictionary = entries[i]
		var rnd := int(ed.get("round", 0))
		if rnd != last_round and rnd > 0:
			last_round = rnd
			list.add_child(_round_divider(rnd))
		list.add_child(_line(ed, dm, _count >= 0 and i >= _count))
	if entries.is_empty():
		list.add_child(CombatUi.label("Every step of the fight is written here.", &"Muted", true))
	if entries.size() != _count:
		_count = entries.size()
		_scroll_down.call_deferred()


func _scroll_down() -> void:
	if is_inside_tree():
		scroller.scroll_vertical = int(scroller.get_v_scroll_bar().max_value)


func _round_divider(rnd: int) -> Control:
	var r := CombatUi.row(UiTokens.SPACE_2)
	r.add_child(_rule())
	var l := CombatUi.label("Round %d" % rnd, &"Caption")
	l.add_theme_color_override("font_color", UiTokens.GOLD)
	r.add_child(l)
	r.add_child(_rule())
	return r


func _rule() -> HSeparator:
	var h := HSeparator.new()
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return h


## One log line: an outcome badge (HIT, MISS, CRIT...), the sentence, damage chips (glyph and colour per type),
## and the breakdown behind it: on hover, and under the ▸ to keep it open. The DM sees the full numbers.
func _line(e: Dictionary, dm: bool, fresh: bool) -> Control:
	var box := CombatUi.column(2)
	var r := CombatUi.row(UiTokens.SPACE_2)
	box.add_child(r)
	var fx: Dictionary = e.get("fx", {}) if e.get("fx") is Dictionary else {}
	var kind := String(e.get("kind", ""))
	var badge := CombatUi.outcome_badge(String(fx.get("kind", "")) if kind in ["attack", "save", "feature", "heal", "condition", "reveal", "damage"] else "")
	if badge != null:
		r.add_child(badge)
		if fresh:
			_pop(badge, String(fx.get("kind", "")) == "crit")
	var text := String(e.get("dm", "")) if dm and not String(e.get("dm", "")).is_empty() else String(e.get("text", ""))
	var secret := dm and bool(e.get("secret", false))
	if secret:
		text = "🔒 " + text
	var l := CombatUi.label(text, &"", true)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	if secret:
		l.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
	match kind:
		"turn":
			l.add_theme_color_override("font_color", UiTokens.ACCENT)
		"start", "end":
			l.add_theme_color_override("font_color", UiTokens.GOLD_BRIGHT)
		"objective", "morale", "legendary_open", "truce", "phase":
			l.add_theme_color_override("font_color", UiTokens.WARNING)  # the DM's cues: a call to make now
	var lines := _detail_of(e, dm)
	var tip := "\n".join(lines)
	if secret:
		tip = "Hidden from players." + ("\n\n" + tip if not tip.is_empty() else "")
	l.tooltip_text = tip
	r.add_child(l)
	var holder: MarginContainer = null
	if not lines.is_empty():
		var id := String(e.get("id", ""))
		holder = MarginContainer.new()
		holder.add_theme_constant_override("margin_left", 60 if badge != null else 12)
		holder.visible = _open.has(id)
		var card := PanelContainer.new()
		card.theme_type_variation = &"Chip"
		var col := CombatUi.column(1)
		for d: String in lines:
			var dl := CombatUi.label(d, &"Caption", true)
			dl.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
			col.add_child(dl)
		card.add_child(col)
		holder.add_child(card)
		var t := CombatUi.button("▾" if holder.visible else "▸", &"FlatButton", Callable(), "Show how this was worked out")
		t.custom_minimum_size = Vector2(32, 28)
		t.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		t.pressed.connect(_toggle.bind(id, holder, t))
		r.add_child(t)
	if link.can_rewind() and not String(e.get("tx", "")).is_empty():
		var b := CombatUi.button("⟲", &"FlatButton", _ask_rewind.bind(String(e["tx"])), "Rewind the fight to just before this step")
		b.custom_minimum_size = Vector2(32, 28)
		b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		r.add_child(b)
	var parts: Variant = fx.get("parts")
	if parts is Array and not (parts as Array).is_empty():
		var chips := HFlowContainer.new()
		chips.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
		chips.mouse_filter = Control.MOUSE_FILTER_PASS
		for pv: Variant in parts:
			if pv is Dictionary:
				chips.add_child(CombatUi.damage_chip(pv))
		var indent := MarginContainer.new()
		indent.add_theme_constant_override("margin_left", 60 if badge != null else 0)
		indent.add_child(chips)
		box.add_child(indent)
	if holder != null:
		box.add_child(holder)
	return box


## The breakdown lines a viewer may see: the DM's full copy, or the public one.
static func _detail_of(e: Dictionary, dm: bool) -> Array[String]:
	var out: Array[String] = []
	var raw: Variant = e.get("dm_detail") if dm and e.get("dm_detail") is Array else e.get("detail")
	if raw is Array:
		for v: Variant in raw:
			if not str(v).is_empty():
				out.append(str(v))
	return out


func _toggle(id: String, holder: Control, button: Button) -> void:
	holder.visible = not holder.visible
	if holder.visible:
		_open[id] = true
	else:
		_open.erase(id)
	button.text = "▾" if holder.visible else "▸"


## A new line's badge pops in; a critical hit flares gold.
func _pop(badge: Control, crit: bool) -> void:
	if UiTokens.reduce_motion():
		return
	badge.pivot_offset = Vector2(26, 11)
	badge.scale = Vector2(1.35, 1.35) if crit else Vector2(1.15, 1.15)
	if crit:
		badge.modulate = Color(1.6, 1.4, 0.9)
	var tw := badge.create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(badge, "scale", Vector2.ONE, 0.35 if crit else 0.22)
	tw.tween_property(badge, "modulate", Color.WHITE, 0.5)


func _ask_rewind(tx: String) -> void:
	var p := CombatRewind.plan(link.store, tx)
	if not p.ok:
		link.refused.emit(p.message)
		return
	var plan: Dictionary = p.value
	var d := Confirm.ask("Rewind the fight?", CombatRewind.message(plan), "Rewind %d step%s" % [int(plan["count"]), "" if int(plan["count"]) == 1 else "s"], true)
	d.confirmed.connect(_rewind.bind(plan))


func _rewind(plan: Dictionary) -> void:
	var r := CombatRewind.run(plan, link.undo)
	if not r.ok:
		link.refused.emit(r.message)
		return
	rewound.emit(int(r.value))
