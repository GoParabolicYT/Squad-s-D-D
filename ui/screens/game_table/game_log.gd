class_name GameLog
extends PanelContainer
## The table's game log (owner request): one history of what everyone is doing and what's happening around
## them, in the top-right corner of the live table, for every seat.
##
## Built from what this PC already receives, so it's as accurate as the table and never says more than the
## hero would know:
##   - the events this seat's copy of the state applies (`add_events`, from StateStore.events_applied): the
##     host's order (seq), already through the spoiler firewall (a hidden event arrives as "net.hidden" and
##     is skipped). Each module's describer writes the sentence (ActionRegistry.describe);
##   - the battle's own log lines (combat.log.added, the same lines the battle panel shows; the DM also sees
##     their DM-only notes as the detail);
##   - chat lines and chat rolls (who said or rolled what, with the dice breakdown as the detail);
##   - the rolls from sheets and turns (`add_rolls`, the turn view's "rolls": the DM's PC rolls them).
## One log: the dice tray's live cards show a roll as it lands; this is the history.
##
## Each line: the time, an icon for its kind, who did it in their seat colour, and a short sentence; click a
## line with a detail (a roll's or damage breakdown) to open it. Filters: All, Rolls, Combat, Chat, Story,
## Party. Folded, the header counts what arrived since.

signal unread_changed(count: int)

const FILTERS: Array[String] = ["all", "rolls", "combat", "chat", "story", "party"]
const FILTER_NAMES := {"all": "All", "rolls": "Rolls", "combat": "Combat", "chat": "Chat", "story": "Story", "party": "Party"}
const FILTER_TIPS := {
	"all": "Everything that happens at the table.",
	"rolls": "Every roll: from sheets, turns, the fight and the chat.",
	"combat": "The fight, line by line: attacks, damage, saves, turns.",
	"chat": "What people said (whispers only reach who they were for).",
	"story": "The world: quests, handouts, the weather, travel and time.",
	"party": "The heroes and the table: characters, tokens on the map, who came and went.",
}
const ICONS := {"rolls": "🎲", "combat": "⚔", "chat": "💬", "story": "📜", "party": "⚑"}
const MAX_LINES := 400
## Event types that are table chatter, not news: never logged. net.root carries a catch-up of the shared state
## (camera, notes, calendar...): the change it brings is the news, not the catch-up itself.
const SKIP_TYPES: Array[StringName] = [&"net.hidden", &"net.root", &"chat.log.trimmed", &"chat.reaction.toggled", &"chat.message.removed", &"combat.state.changed", &"combat.log.removed"]
## Event type prefixes for each category ("party" is everything else).
const STORY_PREFIXES: Array[String] = ["story.", "quest", "journal", "handout", "calendar", "lore", "clock", "powers.", "overland.", "world.", "npc", "faction", "time.", "weather"]

## Every line shown, oldest first: {"key", "seq", "at", "cat", "actor", "name", "color", "text", "detail"}.
var lines: Array[Dictionary] = []
var filter := "all"
var collapsed := false
var unread := 0
var registry: ActionRegistry
var is_dm := false
var header: Button
var filter_buttons: Dictionary[String, Button] = {}
var list: VBoxContainer
var scroll: ScrollContainer

var _body: VBoxContainer
var _people: Dictionary = {}  # actor -> {"name", "color"}
var _seen: Dictionary = {}    # line keys already logged (event ids, roll ids)


func _init() -> void:
	name = "GameLog"
	theme_type_variation = &"HudTray"
	mouse_filter = Control.MOUSE_FILTER_PASS
	custom_minimum_size.x = 360
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	add_child(col)
	header = Screen.button("", &"FlatButton", toggle)
	header.name = "Header"
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.tooltip_text = "What everyone at the table is doing. Click to fold or open."
	col.add_child(header)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	col.add_child(_body)
	var filters := HFlowContainer.new()
	filters.name = "Filters"
	filters.add_theme_constant_override(&"h_separation", 2)
	_body.add_child(filters)
	var group := ButtonGroup.new()
	for f: String in FILTERS:
		var b := Screen.button(String(FILTER_NAMES[f]), &"FlatButton", set_filter.bind(f))
		b.name = "Filter_" + f
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = f == filter
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override(&"font_size", UiTokens.SIZE_SMALL)
		b.tooltip_text = String(FILTER_TIPS[f])
		filters.add_child(b)
		filter_buttons[f] = b
	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 240
	_body.add_child(scroll)
	list = VBoxContainer.new()
	list.name = "Lines"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override(&"separation", 2)
	scroll.add_child(list)
	_title()


## Where sentences come from (the table's registry), and whether this PC is the DM's (DM notes as details).
func bind(reg: ActionRegistry, dm: bool) -> void:
	registry = reg
	is_dm = dm


## Names and seat colours, from the lobby view's "people".
func set_people(people: Array) -> void:
	for p: Variant in people:
		if p is Dictionary:
			var d := p as Dictionary
			_people[String(d.get("actor", ""))] = {"name": String(d.get("name", "")), "color": String(d.get("color", ""))}


# ------------------------------------------------------------------------------------------------ feeding

## Events this seat applied, in the host's order.
func add_events(events: Array[GameEvent]) -> void:
	for e: GameEvent in events:
		add_event(e)


func add_event(e: GameEvent) -> void:
	if e == null or SKIP_TYPES.has(e.type) or String(e.type).contains("typing"):
		return
	var key := "e:" + (e.id if not e.id.is_empty() else str(e.seq))
	if _seen.has(key):
		return
	var cat := category(e)
	var text := sentence(registry, e)
	var detail := ""
	var actor := e.actor
	if e.type == &"combat.log.added":
		var entry: Dictionary = e.payload.get("entry", {})
		if bool(entry.get("secret", false)) and not is_dm:
			return  # a hidden step (the firewall should have held it back already)
		text = String(entry.get("text", text))
		detail = String(entry.get("dm", "")) if is_dm else ""
		if String(entry.get("kind", "")) in ["roll", "attack", "save", "check", "initiative"]:
			cat = "combat"
	elif e.type == &"chat.message.posted":
		var m: Dictionary = e.payload.get("message", {})
		actor = String(m.get("from", actor))
		var kind := String(m.get("kind", "say"))
		var said := String(m.get("text", ""))
		match kind:
			"roll":
				var roll: Dictionary = m.get("roll", {})
				cat = "rolls"
				text = "rolled %s: %d" % [String(roll.get("expr", "dice")), int(roll.get("total", 0))]
				detail = String(roll.get("detail", ""))
			"emote":
				text = said
			"whisper":
				text = "whispered: \"%s\"" % said
			"broadcast":
				text = "announced: \"%s\"" % said
			"ooc":
				text = "(out of character) \"%s\"" % said
			_:
				text = "said: \"%s\"" % said
	if e.undoes != "":
		text = "took back: " + text
	_add({"key": key, "seq": e.seq, "at": e.at_ms, "cat": cat, "actor": actor, "text": text, "detail": detail})


## The turn view's rolls (from sheets and turns): {"id", "actor", "name", "label", "hidden", "at", "result"}.
func add_rolls(rolls: Array) -> void:
	for r: Variant in rolls:
		if not (r is Dictionary):
			continue
		var d := r as Dictionary
		var key := "r:" + String(d.get("id", ""))
		if _seen.has(key):
			continue
		var res: Dictionary = d.get("result", {})
		var label := String(d.get("label", ""))
		var text := "rolled %s: %d" % [label if not label.is_empty() else String(res.get("notation", "dice")), int(res.get("total", 0))]
		if bool(res.get("crit", false)):
			text += " (critical!)"
		elif bool(res.get("fumble", false)):
			text += " (natural 1)"
		if bool(d.get("hidden", false)):
			text += " (hidden)"
		var who := String(d.get("actor", ""))
		if not _people.has(who) and not String(d.get("name", "")).is_empty():
			_people[who] = {"name": String(d.get("name", "")), "color": ""}
		_add({"key": key, "seq": -1, "at": int(d.get("at", 0)), "cat": "rolls", "actor": who, "text": text, "detail": String(res.get("breakdown", ""))})


## A line from anywhere else (a notice, a test).
func add_line(cat: String, actor: String, text: String, detail: String = "", at_ms: int = 0, key: String = "") -> void:
	_add({"key": key if not key.is_empty() else "l:%d" % lines.size(), "seq": -1, "at": at_ms, "cat": cat, "actor": actor, "text": text, "detail": detail})


func _add(line: Dictionary) -> void:
	_seen[String(line["key"])] = true
	if String(line["text"]).strip_edges().is_empty():
		return
	var who: Dictionary = _people.get(String(line["actor"]), {})
	line["name"] = String(who.get("name", "")) if not who.is_empty() else ("DM" if String(line["actor"]) == "dm" else "")
	line["color"] = String(who.get("color", ""))
	lines.append(line)
	while lines.size() > MAX_LINES:
		lines.pop_front()
		if list.get_child_count() > 0:
			var old := list.get_child(0)
			list.remove_child(old)
			old.queue_free()
	var row := _row(line)
	list.add_child(row)
	row.visible = _passes(line)
	if collapsed or not is_visible_in_tree():
		unread += 1
		unread_changed.emit(unread)
		_title()
	elif row.visible:
		_scroll_down.call_deferred()


# ------------------------------------------------------------------------------------------------ sentences

## The readable sentence for an event: its module's describer, else a plain reading of its type (never the
## raw id).
static func sentence(reg: ActionRegistry, e: GameEvent) -> String:
	var said := reg.describe(e) if reg != null else ""
	if said.is_empty() or said == String(e.type):
		return plain(e.type)
	return said


## "token.hp.changed" -> "Token hp changed" (only for types nobody described).
static func plain(type: StringName) -> String:
	var words := String(type).replace("_", " ").replace(".", " ").strip_edges()
	return words.capitalize() if not words.is_empty() else "Something happened"


## "rolls", "combat", "chat", "story" or "party".
static func category(e: GameEvent) -> String:
	var t := String(e.type)
	if t.begins_with("combat."):
		return "combat"
	if t.begins_with("chat."):
		var m: Dictionary = e.payload.get("message", {})
		return "rolls" if String(m.get("kind", "")) == "roll" else "chat"
	if t.contains("roll") or t.begins_with("dice."):
		return "rolls"
	for p: String in STORY_PREFIXES:
		if t.begins_with(p):
			return "story"
	return "party"


# ------------------------------------------------------------------------------------------------ showing

func set_filter(f: String) -> void:
	filter = f if FILTERS.has(f) else "all"
	if filter_buttons.has(filter):
		filter_buttons[filter].set_pressed_no_signal(true)
	for i in range(list.get_child_count()):
		(list.get_child(i) as Control).visible = _passes(lines[i]) if i < lines.size() else false
	_scroll_down.call_deferred()


## The lines the current filter shows (tests).
func shown() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l in lines:
		if _passes(l):
			out.append(l)
	return out


func toggle() -> void:
	set_collapsed(not collapsed)


func set_collapsed(on: bool) -> void:
	collapsed = on
	_body.visible = not on
	if not on:
		unread = 0
		unread_changed.emit(0)
		_scroll_down.call_deferred()
	_title()


func _passes(line: Dictionary) -> bool:
	return filter == "all" or String(line["cat"]) == filter


func _title() -> void:
	header.text = ("▸ " if collapsed else "▾ ") + "Game log" + (" · %d new" % unread if unread > 0 else "")
	header.add_theme_color_override(&"font_color", UiTokens.GOLD if unread > 0 else UiTokens.TEXT)


func _row(line: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 0)
	var text := RichTextLabel.new()
	text.bbcode_enabled = true
	text.fit_content = true
	text.scroll_active = false
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_font_size_override(&"normal_font_size", UiTokens.SIZE_SMALL)
	text.add_theme_font_size_override(&"bold_font_size", UiTokens.SIZE_SMALL)
	var who := String(line.get("name", ""))
	var tint := String(line.get("color", ""))
	var name_bb := ""
	if not who.is_empty():
		name_bb = "[b][color=%s]%s[/color][/b] " % [tint if Color.html_is_valid(tint) else UiTokens.GOLD.to_html(false), _esc(who)]
	var stamp := _clock(int(line.get("at", 0)))
	text.text = "[color=#%s]%s[/color] %s %s%s" % [UiTokens.TEXT_MUTED.to_html(false), stamp, String(ICONS.get(String(line["cat"]), "•")), name_bb, _esc(String(line["text"]))]
	box.add_child(text)
	var detail_text := String(line.get("detail", ""))
	if not detail_text.is_empty():
		var detail := Screen.label(detail_text, &"Caption")
		detail.name = "Detail"
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_color_override(&"font_color", UiTokens.TEXT_MUTED)
		detail.visible = false
		box.add_child(detail)
		text.tooltip_text = "Click for the details."
		text.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		text.gui_input.connect(func(ev: InputEvent) -> void:
			var click := ev as InputEventMouseButton
			if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
				detail.visible = not detail.visible)
	return box


func _scroll_down() -> void:
	if scroll != null and is_inside_tree():
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)


## Local time of a host clock reading (ms since the epoch), "21:07". "" when unknown.
static func _clock(at_ms: int) -> String:
	if at_ms <= 0:
		return "     "
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var t := Time.get_datetime_dict_from_unix_time(int(at_ms / 1000.0) + bias)
	return "%02d:%02d" % [int(t["hour"]), int(t["minute"])]


## Text typed by people shows as text, never as BBCode.
static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")
