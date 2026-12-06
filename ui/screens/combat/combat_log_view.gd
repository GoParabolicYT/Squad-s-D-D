class_name CombatLogView
extends VBoxContainer
## The combat log (Phase 8): one readable line per step, newest at the bottom ("Goblin 2 hits Brisky with
## Scimitar: 17 vs AC 15, 5 slashing."). The DM sees the hidden numbers and the hidden steps; players see what
## the table saw. The DM's ⟲ on a line rewinds the fight to just before it, after a confirm that lists every
## step it takes back (plain store undos, so Redo brings them back).

signal rewound(count: int)

var link: CombatLink
var list: VBoxContainer
var scroller: ScrollContainer
var _count := -1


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
	for e: Variant in entries:
		var ed: Dictionary = e
		var rnd := int(ed.get("round", 0))
		if rnd != last_round and rnd > 0:
			last_round = rnd
			list.add_child(CombatUi.label("— Round %d —" % rnd, &"Caption"))
		list.add_child(_line(ed, dm))
	if entries.is_empty():
		list.add_child(CombatUi.label("Every step of the fight is written here.", &"Muted", true))
	if entries.size() != _count:
		_count = entries.size()
		_scroll_down.call_deferred()


func _scroll_down() -> void:
	if is_inside_tree():
		scroller.scroll_vertical = int(scroller.get_v_scroll_bar().max_value)


func _line(e: Dictionary, dm: bool) -> Control:
	var r := CombatUi.row(UiTokens.SPACE_1)
	var text := String(e.get("dm", "")) if dm and not String(e.get("dm", "")).is_empty() else String(e.get("text", ""))
	if dm and bool(e.get("secret", false)):
		text = "🔒 " + text
	var l := CombatUi.label(text, &"", true)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	if dm and bool(e.get("secret", false)):
		l.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
		l.tooltip_text = "Hidden from players"
		l.mouse_filter = Control.MOUSE_FILTER_PASS
	match String(e.get("kind", "")):
		"turn":
			l.add_theme_color_override("font_color", UiTokens.ACCENT)
		"start", "end":
			l.add_theme_color_override("font_color", UiTokens.GOLD_BRIGHT)
	r.add_child(l)
	if link.can_rewind() and not String(e.get("tx", "")).is_empty():
		var b := CombatUi.button("⟲", &"FlatButton", _ask_rewind.bind(String(e["tx"])), "Rewind the fight to just before this step")
		b.custom_minimum_size = Vector2(32, 28)
		b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		r.add_child(b)
	return r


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
