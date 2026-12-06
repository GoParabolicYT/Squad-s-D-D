class_name PlayerJournalScreen
extends Screen
## A player's journal (Phases 9.3 to 9.7, 9.13): the lore they've learned, their quests, their handouts, the
## world as they know it (the date, revealed factions, clocks and links) and the session recaps.
##
## Everything here comes through the spoiler firewall (StoryModules.project for this player), so a page,
## section, quest, objective, handout, track or link the DM hasn't revealed to them is simply not in the
## data. params: "link" (a StoryLink with a player viewer; without one, the open table's seat) and
## "preview": true when the DM is looking through a player's eyes ("View as" in the command center).

var link: StoryLink
var tabs: TabContainer

var _index := CodexIndex.new()
var _search: LineEdit
var _list: VBoxContainer
var _page: VBoxContainer
var _selected := ""
var _quests: VBoxContainer
var _gallery: HandoutGallery
var _world: VBoxContainer
var _sessions: VBoxContainer
var _feedback_kind: OptionButton
var _feedback_text: LineEdit
var _dirty := false
var _shops: ShopView


## The open table's seat as a StoryLink for this player ({} viewer rules from the story roster).
static func link_for_seat() -> StoryLink:
	var seat: ClientSession = Store.seat
	if seat == null:
		return null
	var who := {"id": seat.actor, "role": "dm"} if seat.is_dm() else StoryModules.viewer_for(seat.store.state, seat.actor)
	var l := StoryLink.new(seat.store, Store.request, who)
	l.lobby_send = seat.lobby_request
	l.set_lobby(seat.lobby)
	return l


func on_enter() -> void:
	var given: Variant = params.get("link")
	link = given as StoryLink if given is StoryLink else link_for_seat()
	var who := _who()
	var column := layout_with_bar("Journal" + ((": " + who) if not who.is_empty() else ""), "Back")
	if bool(params.get("preview", false)):
		var chip := DmUi.chip("Preview: exactly what %s sees" % (who if not who.is_empty() else "this player"), UiTokens.INFO,
			"The DM's view of a player's journal, through the spoiler firewall. Nothing here can be changed.")
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bar_row.add_child(chip)
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "bottom"]:
		body.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4)
	body.add_theme_constant_override("margin_top", UiTokens.SPACE_2)
	column.add_child(body)
	if link == null:
		body.add_child(DmUi.empty("Join a table to keep a journal: the lore, quests and handouts the DM shares with you appear here."))
		return
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(tabs)
	_build_lore()
	_build_quests()
	_build_handouts()
	_build_world()
	_build_sessions()
	_build_shops()
	link.changed.connect(_on_changed)
	refresh()


func _who() -> String:
	if link == null:
		return ""
	var s := link.state()
	var id := String(link.viewer.get("id", ""))
	var r := SessionModule.roster_entry(s, id)
	return String(r.get("character", r.get("name", "")))


func _on_changed(path: String) -> void:
	if path.begins_with(CodexModule.ROOT) or path == "story":
		_index.build(CodexModule.pages(link.state()))
	if _dirty:
		return
	_dirty = true
	_refresh_soon.call_deferred()


func _refresh_soon() -> void:
	_dirty = false
	if is_inside_tree():
		refresh()


func refresh() -> void:
	var s := link.state()
	if _index.size() == 0:
		_index.build(CodexModule.pages(s))
	_fill_lore(s)
	_fill_quests(s)
	_gallery.show_state(s)
	_fill_world(s)
	_fill_sessions(s)
	var counts := [CodexModule.pages(s).size(), _open_quests(s), HandoutModule.all(s).size()]
	tabs.set_tab_title(0, "Lore (%d)" % counts[0])
	tabs.set_tab_title(1, "Quests (%d)" % counts[1])
	tabs.set_tab_title(2, "Handouts (%d)" % counts[2])
	if _shops != null:
		_shops.refresh()
		var open := ShopView.open_count(s)
		var at := tabs.get_tab_idx_from_control(_shops)
		tabs.set_tab_title(at, "Shops (%d)" % open)
		tabs.set_tab_hidden(at, open == 0 and not link.is_dm())


# ------------------------------------------------------------------------------------------------ shops

## The shops the DM has opened to this player (buy and sell for their character).
func _build_shops() -> void:
	_shops = ShopView.new(link)
	_shops.name = "Shops"
	tabs.add_child(_shops)


# ------------------------------------------------------------------------------------------------ lore

func _build_lore() -> void:
	var lore := DmUi.column(UiTokens.SPACE_2)
	lore.name = "Lore"
	tabs.add_child(lore)
	_search = LineEdit.new()
	_search.placeholder_text = "Search what you know..."
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String) -> void: _fill_list())
	lore.add_child(_search)
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 230
	lore.add_child(split)
	_list = DmUi.column(2)
	var sc := DmUi.scroll(_list)
	sc.custom_minimum_size.x = 260
	sc.size_flags_horizontal = Control.SIZE_FILL  # the page takes the rest
	split.add_child(sc)
	_page = DmUi.column(UiTokens.SPACE_3)
	split.add_child(DmUi.scroll(_page))


func _fill_lore(s: Dictionary) -> void:
	if not CodexModule.pages(s).has(_selected):
		var first := _index.search("", 1)
		_selected = String(first[0]["id"]) if not first.is_empty() else ""
	_fill_list()
	_fill_page()


func _fill_list() -> void:
	DmUi.clear(_list)
	var hits := _index.search(_search.text, 200)
	var category := ""
	hits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if not _search.text.strip_edges().is_empty():
			return float(a["score"]) > float(b["score"])
		var ca := CodexTemplates.category_of(String(a["template"]))
		var cb := CodexTemplates.category_of(String(b["template"]))
		return ca < cb if ca != cb else String(a["title"]).naturalnocasecmp_to(String(b["title"])) < 0)
	for h: Dictionary in hits:
		var cat := CodexTemplates.category_of(String(h["template"]))
		if _search.text.strip_edges().is_empty() and cat != category:
			category = cat
			_list.add_child(DmUi.header(cat))
		var b := DmUi.flat(String(h["title"]), _open.bind(String(h["id"])))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if String(h["id"]) == _selected:
			b.add_theme_color_override("font_color", UiTokens.ACCENT)
		_list.add_child(b)
	if hits.is_empty():
		_list.add_child(DmUi.empty("Nothing found." if not _search.text.is_empty() else "You haven't learned any lore yet. What the DM reveals appears here."))


func _open(id: String) -> void:
	_selected = id
	_fill_list()
	_fill_page()


func _fill_page() -> void:
	DmUi.clear(_page)
	var s := link.state()
	var p := CodexModule.page(s, _selected)
	if p.is_empty():
		return
	var title := DmUi.label(String(p.get("title", "")), &"H2")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_page.add_child(title)
	var meta := DmUi.row(6)
	_page.add_child(meta)
	meta.add_child(DmUi.chip(CodexTemplates.name_of(String(p.get("template", ""))), UiTokens.ACCENT))
	for tag: Variant in p.get("tags", []):
		meta.add_child(DmUi.chip("#" + String(tag), UiTokens.TEXT_FAINT))
	var aka: Array = p.get("aka", [])
	if not aka.is_empty():
		_page.add_child(DmUi.small("Also known as: " + ", ".join(PackedStringArray(aka)), UiTokens.SIZE_SMALL, &"Muted"))
	var sections: Dictionary = p.get("sections", {})
	var pages := CodexModule.pages(s)
	var template := String(p.get("template", ""))
	var shown := 0
	for sid: Variant in p.get("order", []):
		var sec: Dictionary = sections.get(sid, {})
		if sec.is_empty():
			continue
		var box := DmUi.item_box()
		var c := DmUi.column(UiTokens.SPACE_2)
		box.add_child(c)
		var st := DmUi.label(String(sec.get("title", sid)), &"")
		st.add_theme_font_override("font", UiTokens.heading_font())
		c.add_child(st)
		var fields: Dictionary = sec.get("fields", {})
		for f: Variant in CodexTemplates.fields_of(template, String(sid)):
			var fd: Dictionary = f
			var key := String(fd.get("key", ""))
			var shown_field := CodexPanel.field_control(String(fd.get("label", key)), String(fd.get("type", "text")), fields.get(key), pages)
			if shown_field != null:
				c.add_child(shown_field)
		var body := String(sec.get("body", ""))
		if not body.is_empty():
			c.add_child(StoryText.rich(body, pages, _open_title))
		if c.get_child_count() > 1:
			_page.add_child(box)
			shown += 1
		else:
			box.queue_free()
	if shown == 0:
		_page.add_child(DmUi.small("You know of this, but nothing more yet.", UiTokens.SIZE_SMALL, &"Muted"))


func _open_title(title_text: String) -> void:
	var id := CodexModule.find_by_title(link.state(), title_text)
	if not id.is_empty():
		_open(id)


# ------------------------------------------------------------------------------------------------ quests

func _build_quests() -> void:
	_quests = DmUi.column(UiTokens.SPACE_3)
	var sc := DmUi.scroll(_quests)
	sc.name = "Quests"
	tabs.add_child(sc)


func _open_quests(s: Dictionary) -> int:
	var n := 0
	for q: Variant in QuestModule.all(s).values():
		if String((q as Dictionary).get("status", "active")) == "active":
			n += 1
	return n


func _fill_quests(s: Dictionary) -> void:
	DmUi.clear(_quests)
	var quests := QuestModule.sorted(QuestModule.all(s))
	for q: Variant in quests:
		var qd: Dictionary = q
		var box := DmUi.item_box()
		var c := DmUi.column(4)
		box.add_child(c)
		var head := DmUi.row(6)
		c.add_child(head)
		var t := DmUi.label(String(qd.get("title", "")), &"H3")
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		head.add_child(t)
		var status := String(qd.get("status", "active"))
		if String(qd.get("scope", "")) == "personal":
			head.add_child(DmUi.chip("Personal", UiTokens.INFO, "Only you have this quest."))
		if status != "active":
			head.add_child(DmUi.chip(status.capitalize(), UiTokens.SUCCESS if status == "done" else UiTokens.DANGER))
		if not String(qd.get("summary", "")).is_empty():
			c.add_child(DmUi.label(String(qd["summary"]), &"Muted", true))
		for o: Variant in qd.get("objectives", []):
			var od: Dictionary = o
			var state_name := String(od.get("state", "open"))
			var mark := "✓" if state_name == "done" else ("✗" if state_name == "failed" else "○")
			var ol := DmUi.label("%s   %s" % [mark, od.get("text", "")], &"", true)
			if state_name == "done":
				ol.add_theme_color_override("font_color", UiTokens.SUCCESS.darkened(0.1))
			elif state_name == "failed":
				ol.add_theme_color_override("font_color", UiTokens.DANGER)
			c.add_child(ol)
		if not String(qd.get("rewards", "")).is_empty():
			c.add_child(DmUi.small("Reward: " + String(qd["rewards"]), UiTokens.SIZE_CAPTION, &"Caption"))
		_quests.add_child(box)
	if quests.is_empty():
		_quests.add_child(DmUi.empty("No quests yet. When the party takes on a task, it appears here."))


# ------------------------------------------------------------------------------------------------ handouts

func _build_handouts() -> void:
	_gallery = HandoutGallery.new()
	_gallery.name = "Handouts"
	tabs.add_child(_gallery)


# ------------------------------------------------------------------------------------------------ the world

func _build_world() -> void:
	_world = DmUi.column(UiTokens.SPACE_3)
	var sc := DmUi.scroll(_world)
	sc.name = "The world"
	tabs.add_child(sc)


func _fill_world(s: Dictionary) -> void:
	DmUi.clear(_world)
	var def := CalendarModule.definition(s)
	var now := CalendarModule.now(s)
	var date := DmUi.label(CalendarMath.format(def, now), &"H3")
	_world.add_child(date)
	var sky := HFlowContainer.new()
	sky.add_theme_constant_override("h_separation", 6)
	_world.add_child(sky)
	for m: Variant in CalendarMath.moons_on(def, now):
		sky.add_child(DmUi.chip("%s: %s" % [(m as Dictionary)["name"], (m as Dictionary)["phase_name"]]))
	var coming: Array = CalendarMath.upcoming(def, CalendarModule.events(s), now, 6)
	if not coming.is_empty():
		_world.add_child(DmUi.header("Coming up"))
		for e: Variant in coming:
			var ed: Dictionary = e
			_world.add_child(DmUi.small("%s  ·  %s" % [CalendarMath.short_date(def, int(ed["at"])), ed.get("title", "")], UiTokens.SIZE_SMALL))
	var tracks := TrackMath.ranked(TrackModule.all(s))
	tracks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 0)) < int(b.get("order", 0)))
	if not tracks.is_empty():
		_world.add_child(DmUi.header("What you know of the powers"))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override("v_separation", 6)
	_world.add_child(grid)
	for t: Variant in tracks:
		var td: Dictionary = t
		var n := DmUi.small(String(td.get("name", "")), UiTokens.SIZE_SMALL)
		n.custom_minimum_size.x = 200
		grid.add_child(n)
		var display := String(td.get("display", "label"))
		if td.has("bar"):
			var bar := TrackBar.new()
			bar.fraction = float(td["bar"])
			bar.vague = display == "bar"
			bar.custom_minimum_size.x = 280
			bar.size_flags_horizontal = Control.SIZE_FILL
			bar.tooltip_text = "A rough idea, not the exact number." if bar.vague else ""
			grid.add_child(bar)
		else:
			grid.add_child(Control.new())
		var value := ""
		match display:
			"exact":
				var label_text := String(td.get("label", ""))
				var numbers := "%d/%d" % [int(td.get("value", 0)), int(td.get("max", 0))]
				value = numbers if label_text.is_empty() or label_text == str(int(td.get("value", 0))) else "%s (%s)" % [label_text, numbers]
			"label":
				value = String(td.get("label", ""))
			_:
				value = "roughly"
		grid.add_child(DmUi.small(value, UiTokens.SIZE_SMALL, &"Muted"))
	var links := TrackModule.relations(s)
	if not links.is_empty():
		_world.add_child(DmUi.header("Who stands with whom"))
		for id: String in links:
			var l: Dictionary = links[id]
			var kind := String(l.get("kind", ""))
			var verb := {"ally": "are allies of", "rival": "are rivals of", "cooperation": "work with"}.get(kind, "are linked to") as String
			var line := DmUi.small("%s %s %s" % [l.get("a_name", ""), verb, l.get("b_name", "")], UiTokens.SIZE_SMALL)
			line.add_theme_color_override("font_color", DmUi.KIND_COLORS.get(kind, UiTokens.TEXT))
			_world.add_child(line)
	if tracks.is_empty() and links.is_empty():
		_world.add_child(DmUi.empty("As you learn how the factions stand, it shows here."))


# ------------------------------------------------------------------------------------------------ sessions

func _build_sessions() -> void:
	var col := DmUi.column(UiTokens.SPACE_3)
	col.name = "Sessions"
	tabs.add_child(col)
	var fb := DmUi.row(6)
	col.add_child(fb)
	fb.add_child(DmUi.small("Stars & wishes:", UiTokens.SIZE_SMALL, &"Muted"))
	_feedback_kind = OptionButton.new()
	_feedback_kind.add_item("★ I loved...")
	_feedback_kind.add_item("✧ I wish...")
	_feedback_kind.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	fb.add_child(_feedback_kind)
	_feedback_text = LineEdit.new()
	_feedback_text.placeholder_text = "Only the DM reads it"
	_feedback_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feedback_text.max_length = 500
	_feedback_text.text_submitted.connect(func(_t: String) -> void: _send_feedback())
	fb.add_child(_feedback_text)
	fb.add_child(DmUi.button("Send", _send_feedback))
	_sessions = DmUi.column(UiTokens.SPACE_3)
	col.add_child(DmUi.scroll(_sessions))


func _send_feedback() -> void:
	var t := _feedback_text.text.strip_edges()
	if t.is_empty():
		return
	var r := link.request(SessionModule.FEEDBACK, {"kind": "star" if _feedback_kind.selected == 0 else "wish", "text": t})
	if r.ok:
		_feedback_text.text = ""
		DmUi.toast(self, "Thanks: the DM will see it.")
	else:
		DmUi.toast(self, r.message, &"warning")


func _fill_sessions(s: Dictionary) -> void:
	DmUi.clear(_sessions)
	var all: Dictionary = SessionModule.data(s).get("sessions", {})
	var numbers: Array = all.keys().map(func(k: Variant) -> int: return int(k))
	numbers.sort()
	numbers.reverse()
	var any := false
	for n: Variant in numbers:
		var rec: Dictionary = all[str(n)]
		if not rec.has("previously") and not rec.has("recap"):
			continue
		any = true
		var box := DmUi.item_box()
		var c := DmUi.column(4)
		box.add_child(c)
		c.add_child(DmUi.label("Session %d%s" % [int(n), (": " + String(rec["title"])) if not String(rec.get("title", "")).is_empty() else ""], &"H3"))
		if rec.has("previously"):
			c.add_child(DmUi.header("Previously on..."))
			c.add_child(DmUi.label(String(rec["previously"]), &"", true))
		if rec.has("recap"):
			c.add_child(DmUi.header("Recap"))
			c.add_child(DmUi.label(String(rec["recap"]), &"", true))
			if int(rec.get("xp", 0)) > 0:
				c.add_child(DmUi.small("%d XP" % int(rec["xp"]), UiTokens.SIZE_SMALL, &"Muted"))
		_sessions.add_child(box)
	if not any:
		_sessions.add_child(DmUi.empty("The DM's recaps and \"Previously on...\" appear here once they share them."))
