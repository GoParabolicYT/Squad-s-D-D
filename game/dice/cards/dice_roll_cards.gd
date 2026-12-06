class_name DiceRollCards
extends Control
## Live roll cards at the table: a compact card for every roll anyone makes, so each seat sees what the others
## are doing as it lands. "Rook · Dex save · 7 · failed", with the roll's icon and the roller's lobby colour
## as an accent stripe.
## - A natural 20 gets a gold border and a sparkle; a natural 1 cracks, dark red. A success glows soft gold, a
##   failure is muted ember. Damage is tinted by its type, with CRIT or MAX badges. The DM's secret rolls carry
##   a SECRET badge on the DM's screen; everyone else sees "<name> rolls behind the screen", no numbers.
## - Each kind moves its own way, briefly (400 ms at most) and not at all with Reduce motion: an attack slashes
##   in from the side, a save pulses its shield, initiative drops in and flips its hourglass, a death save
##   beats twice, a check rises, damage shakes.
## - The DM's group calls (and calls to several people) are one card with a mini card per person that fills in
##   as each one rolls, "Waiting for: Aria, Bram", and the group's verdict once the call closes.
## - Cards fade after about 8 s (hover holds one, a click dismisses it); at most 6 at once, newest on top, and
##   "+N more" when rolls come faster than that.
## It reads only what this seat hears (DiceTableFeed and the seat's turn view), so it never shows more than
## the spoiler firewall lets through. Tweens only, shared styleboxes, nothing allocated per frame.
##
##   var cards := DiceRollCards.attach(hud)                     # follows /root/Net
##   cards.place(CORNER_TOP_LEFT, Vector2(452, 96))             # where the column sits (this is the default)
##   cards.show_entry(entry)                                    # or feed it by hand (a DiceTableFeed entry)

signal card_shown(key: String)
## A roll this seat may see just landed on a card (a group's rolls too, one by one): for effects elsewhere,
## e.g. the 3D outcome over the roller's token. outcome: nat20 | nat1 | success | fail | neutral; origin:
## dm_asked | combat | other. entry has at least roller_id, name, label, total.
signal roll_shown(entry: Dictionary, outcome: StringName, origin: String)

const MAX_VISIBLE := 6
const LIFETIME := 8.0
const CARD_WIDTH := 340.0
const ICON_PX := 30.0
const POLL_SECONDS := 0.5
const EMBER := Color("c0644f")
const EMBER_DEEP := Color("5a211b")
const BLOOD := Color("230d0e")
const BLOOD_EDGE := Color("a33f30")

## Every roll this seat hears about. Set viewer, is_dm, names and colors by hand when feeding it yourself.
var feed := DiceTableFeed.new()
## Seconds a card stays.
var lifetime := LIFETIME
## For tests and previews: {"reduce_motion": bool, "reduce_flashes": bool}. Otherwise the Settings autoload.
var comfort_overrides: Dictionary = {}
var column: BoxContainer
var more_label: Label

var _external := false               # the cards live in a column the screen made (use_column)
var _corner: Corner = CORNER_TOP_LEFT
var _margin := Vector2(452.0, 96.0)
var _net: Node = null
var _seat: ClientSession = null
var _primed := false
var _timer: Timer
var _cards: Array[Dictionary] = []   # newest first
var _by_key: Dictionary = {}         # roll key -> card
var _groups: Dictionary = {}         # call id -> its group card
var _groups_done: Dictionary = {}    # call id -> true (closed, or dismissed)
var _beats: Dictionary = {}          # feed key of a call roll -> whether it beat the DC (when this seat may know)
var _overflow := 0
var _hand_keys := 0
var _styles: Dictionary = {}         # tone -> StyleBoxFlat, shared by every card of that tone
var _heading: Font
var _body: Font
var _bold: Font
var _banner: Font


## Adds the cards to `parent` and follows `net` (the Net autoload when null and there is one). A plain
## Control: the cards cover it (full rect; only the cards take the mouse) in a column at a corner (place()).
## A BoxContainer made for them (GameTableScreen.roll_cards_slot): the cards go straight into it, centred.
static func attach(parent: Control, net: Node = null) -> DiceRollCards:
	var cards := DiceRollCards.new()
	parent.add_child(cards)
	if parent is BoxContainer:
		cards.use_column(parent as BoxContainer)
	else:
		cards.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var n := net if net != null else _autoload_net()
	if n != null:
		cards.bind_net(n)
	return cards


func _init() -> void:
	name = "DiceRollCards"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_heading = UiTokens.heading_font()
	_body = UiTokens.body_font()
	var bold := UiTokens.body_font() as SystemFont
	bold.font_weight = 650
	_bold = bold
	_banner = UiTokens.banner_font()
	var own := VBoxContainer.new()
	column = own
	column.name = "Column"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", UiTokens.SPACE_2 - 2)
	add_child(column)
	more_label = _label("", _body, UiTokens.SIZE_CAPTION, UiTokens.TEXT_MUTED)
	more_label.name = "More"
	more_label.visible = false
	more_label.mouse_filter = Control.MOUSE_FILTER_PASS
	more_label.tooltip_text = "More rolls came in than fit here. Every roll is in the game log."
	more_label.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.7))
	more_label.add_theme_constant_override(&"shadow_offset_y", 1)
	column.add_child(more_label)
	_timer = Timer.new()
	_timer.wait_time = POLL_SECONDS
	_timer.autostart = true
	_timer.timeout.connect(poll)
	add_child(_timer)
	feed.rolled.connect(show_entry)
	_place()


## Where the column of cards sits: a corner and the gap from it (px). Default: top left, (452, 96), clear of
## the table's left column and top bar. (Not used with use_column.)
func place(at: Corner, margin: Vector2 = Vector2(UiTokens.SPACE_4, UiTokens.SPACE_4)) -> void:
	_corner = at
	_margin = margin
	_place()


## Puts the cards in a column the screen made for them (newest first, each centred) instead of this
## control's own. This control then hides itself and only keeps the cards' timers and tweens.
func use_column(box: BoxContainer) -> void:
	if box == column or box == null:
		return
	_external = true
	visible = false  # takes no room in the box
	more_label.get_parent().remove_child(more_label)
	box.add_child(more_label)
	more_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	more_label.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	if column != null and column.get_parent() == self:
		column.queue_free()
	column = box


# ------------------------------------------------------------------------------------------------ the table

## Follows the Net autoload: the feed's rolls, and the seat's turn view for group calls.
func bind_net(net: Node) -> void:
	_net = net
	_bind_seat(_seat_of(net))  # first, so a group card exists before the feed's rolls for it arrive
	feed.bind_net(net)


## Re-binds when the table opens, closes or reconnects (every POLL_SECONDS while bound).
func poll() -> void:
	if _net == null:
		return
	_bind_seat(_seat_of(_net))
	feed.poll()


func _enter_tree() -> void:
	if _net != null:
		poll()


func _exit_tree() -> void:
	_unbind_seat()
	feed.unbind(true)


func _notification(what: int) -> void:
	# Cards living in someone else's column go with this control (their tweens call back into it).
	if what == NOTIFICATION_PREDELETE and _external:
		for card: Dictionary in _cards:
			var slot: Variant = card.get("slot")
			if is_instance_valid(slot) and slot is Node:  # validity first: `is` on a freed instance logs an error
				(slot as Node).queue_free()
		if is_instance_valid(more_label):
			more_label.queue_free()


func _bind_seat(s: ClientSession) -> void:
	if s == _seat:
		return
	var had := _seat != null
	_unbind_seat()
	_seat = s
	_primed = false
	if had and s == null:
		clear()  # the table closed
	if s != null:
		s.turns_changed.connect(take_view)
		if not s.turns.is_empty():
			take_view(s.turns)


func _unbind_seat() -> void:
	if _seat != null and is_instance_valid(_seat) and _seat.turns_changed.is_connected(take_view):
		_seat.turns_changed.disconnect(take_view)
	_seat = null


static func _seat_of(net: Node) -> ClientSession:
	if net == null or not is_instance_valid(net):
		return null
	var s: Variant = net.get("seat")
	return s as ClientSession if s is ClientSession else null


static func _autoload_net() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(^"Net")


## A turn view (ClientSession.turns_changed): remembers who beat the DC on calls (the single cards' outcome)
## and shows group calls, and calls to several people, as one card that fills in as each person rolls. The
## first view only primes: calls already closed aren't thrown at a late joiner.
func take_view(view: Dictionary) -> void:
	var first := not _primed
	_primed = true
	if _beats.size() > 600:
		_beats.clear()
	for c: Variant in view.get("calls", []):
		if not c is Dictionary:
			continue
		var call: Dictionary = c
		var id := str(call.get("id", ""))
		for t: Dictionary in _targets_of(call):
			if t.get("beats_dc") is bool:
				_beats["call:%s:%s" % [id, str(t.get("actor", ""))]] = bool(t["beats_dc"])
		if not is_group_call(call) or _groups_done.has(id):
			continue
		if first and str(call.get("status", "")) != "open" and not _groups.has(id):
			_groups_done[id] = true
			continue
		show_call(call)


## Whether a call shows as one group card: a group check, or a call to several people.
static func is_group_call(call: Dictionary) -> bool:
	return bool(call.get("group", false)) or _targets_of(call).size() > 1


static func _targets_of(call: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = call.get("targets", [])
	if raw is Array:
		for t: Variant in raw:
			if t is Dictionary:
				out.append(t)
	return out


# ------------------------------------------------------------------------------------------------ showing

## Shows one roll (a DiceTableFeed entry). The same key twice shows once; a call's roll that a group card
## already shows doesn't get a card of its own.
func show_entry(entry: Dictionary) -> void:
	var key := str(entry.get("key", ""))
	if key.is_empty():
		_hand_keys += 1
		key = "hand:%d" % _hand_keys
	if _by_key.has(key):
		return
	if key.begins_with("call:"):
		var id := key.get_slice(":", 1)
		if _groups.has(id) or _groups_done.has(id):
			return
	var card := _make_card(entry, key)
	_push(card)
	if str(card["tone"]) != "hidden":
		roll_shown.emit(entry, vfx_outcome(str(card["tone"])), str(card["origin"]))


## Shows or updates a call as a group card (a call dict from the turn view: id, label, status, group, dc,
## secret, targets [{actor, name, result?, beats_dc?}], group_success).
func show_call(call: Dictionary) -> void:
	var id := str(call.get("id", ""))
	if id.is_empty() or (_groups_done.has(id) and not _groups.has(id)):
		return
	var card: Dictionary = _groups.get(id, {})
	if card.is_empty():
		card = _make_group(call)
		_groups[id] = card
		_push(card)
	_update_group(card, call)


## Removes every card at once.
func clear() -> void:
	for card: Dictionary in _cards.duplicate():
		_drop_now(card)
	_cards.clear()
	_by_key.clear()
	_groups.clear()
	_overflow = 0
	_update_more()


# ------------------------------------------------------------------------------------------------ reading (tests, tools)

## Each card's text, top (newest) first: "Rook · Dex save · 7 · failed", "DM rolls behind the screen".
func texts() -> PackedStringArray:
	var out := PackedStringArray()
	for card: Dictionary in _cards:
		out.append(str(card["text"]))
	return out


func visible_count() -> int:
	return _cards.size()


## "+3 more" while rolls overflow, else "".
func more_text() -> String:
	return more_label.text if more_label.visible else ""


## A card's facts, top first: key, text, tone (plain, success, failure, nat20, nat1, hidden, group,
## damage:<type>), kind, icon (its DiceRollIcons kind), badges, waiting.
func card_info(index: int) -> Dictionary:
	if index < 0 or index >= _cards.size():
		return {}
	var c: Dictionary = _cards[index]
	return {"key": c["key"], "text": c["text"], "tone": c["tone"], "kind": c["kind"], "icon": c["icon_kind"],
		"badges": c["badges"], "waiting": str(c.get("waiting_text", "")), "origin": str(c.get("origin", "dm_asked" if bool(c["group"]) else "other"))}


## The outcome in the 3D effects' words (VfxPlayer.play_roll_outcome): nat20, nat1, success, fail, neutral.
static func vfx_outcome(tone: String) -> StringName:
	match tone:
		"nat20":
			return &"nat20"
		"nat1":
			return &"nat1"
		"success":
			return &"success"
		"failure":
			return &"fail"
	return &"neutral"


## The card's panel, top first (for tests that read every label on it).
func card_node(index: int) -> Control:
	if index < 0 or index >= _cards.size():
		return null
	return _cards[index]["body"]


## A group card's "Waiting for: ..." line ("" when nobody is left, or no such card).
func group_waiting(call_id: String) -> String:
	var card: Dictionary = _groups.get(call_id, {})
	return str(card.get("waiting_text", ""))


# ------------------------------------------------------------------------------------------------ comfort

func reduce_motion() -> bool:
	if comfort_overrides.has("reduce_motion"):
		return bool(comfort_overrides["reduce_motion"])
	if is_inside_tree() and get_node_or_null(^"/root/Settings") != null:
		return UiTokens.reduce_motion()
	return false


func reduce_flashes() -> bool:
	if comfort_overrides.has("reduce_flashes"):
		return bool(comfort_overrides["reduce_flashes"])
	var s := get_node_or_null(^"/root/Settings") if is_inside_tree() else null
	return s != null and s.has_method(&"get_value") and bool(s.call(&"get_value", "access/reduce_flashes"))


# ------------------------------------------------------------------------------------------------ outcome rules

## The word after the total: hit / miss for attacks, saved / failed for saves, success / failed otherwise
## (success / failure for death saves); "" without an outcome (no DC, or the DC is hidden from this seat).
static func outcome_word(kind: String, outcome: String) -> String:
	match outcome:
		"success":
			match kind:
				"attack":
					return "hit"
				"save":
					return "saved"
			return "success"
		"failure":
			match kind:
				"attack":
					return "miss"
				"death_save":
					return "failure"
			return "failed"
	return ""


## Who set a roll off: "dm_asked" (the DM's call for a roll), "combat" (the fight: the table's own dice, an
## attack, damage or initiative), or "other" (a player's own roll, chat). The card shows the first two as a
## small tag.
static func roll_origin(entry: Dictionary, kind: String = "") -> String:
	var source := str(entry.get("source", ""))
	if source == "call":
		return "dm_asked"
	var k := kind if not kind.is_empty() else DiceRollIcons.roll_kind(entry)
	if source == "host" or k in ["attack", "damage", "initiative"]:
		return "combat"
	return "other"


## Where a roll came from, for the card's tooltip (a DiceTableFeed entry's source).
static func source_note(source: String) -> String:
	match source:
		"call":
			return "The DM asked for this roll."
		"host":
			return "Rolled by the table, for the fight."
		"turn":
			return "Part of an approved turn."
		"opposed":
			return "The DM's side of a contest."
		"chat":
			return "Rolled in chat."
	return ""


## The natural d20 of a roll: the result's, else the one kept d20 among its faces, else 0.
static func natural_of(entry: Dictionary) -> int:
	var result: Dictionary = entry.get("result", {}) if entry.get("result") is Dictionary else {}
	if int(result.get("natural", 0)) > 0:
		return int(result["natural"])
	var d20s := 0
	var value := 0
	var faces: Variant = entry.get("faces", [])
	if faces is Array:
		for f: Variant in faces:
			if f is Dictionary and int((f as Dictionary).get("sides", 0)) == 20 and bool((f as Dictionary).get("kept", true)):
				d20s += 1
				value = int((f as Dictionary).get("value", 0))
	return value if d20s == 1 else 0


## Whether every kept die rolled its highest face (a max damage roll).
static func is_max_roll(entry: Dictionary) -> bool:
	var any := false
	var faces: Variant = entry.get("faces", [])
	if not faces is Array:
		return false
	for f: Variant in faces:
		if not f is Dictionary:
			continue
		var face: Dictionary = f
		var sides := int(face.get("sides", 0))
		if not bool(face.get("kept", true)) or sides < 2:
			continue
		if int(face.get("value", 0)) != sides:
			return false
		any = true
	return any


func _outcome_of(entry: Dictionary, key: String) -> String:
	var result: Dictionary = entry.get("result", {}) if entry.get("result") is Dictionary else {}
	var o := str(result.get("outcome", ""))
	if o.is_empty():
		o = str(entry.get("outcome", ""))
	if o.is_empty() and _beats.has(key):
		o = "success" if bool(_beats[key]) else "failure"
	return o


func _color_of(entry: Dictionary) -> Color:
	var c: Variant = entry.get("color")
	if c is Color:
		return c
	var who := str(entry.get("roller_id", ""))
	var known: Variant = feed.colors.get(who)
	if known is Color:
		return known
	if who.is_empty():
		return UiTokens.GOLD
	if who == DiceTableFeed.DM_ACTOR or feed.is_dm_actor(who):
		return UiTokens.DM
	var n := DiceSet.PLAYER_DEFAULTS.size()
	return Color.from_hsv(float(absi(hash(who)) % n) / float(n), 0.45, 0.95)


# ------------------------------------------------------------------------------------------------ building

func _make_card(entry: Dictionary, key: String) -> Dictionary:
	var seen := not entry.has("visible") or bool(entry["visible"])
	var kind := DiceRollIcons.roll_kind(entry)
	var icon_kind := DiceRollIcons.kind_for(entry)
	var who := str(entry.get("name", "")).strip_edges()
	if who.is_empty():
		who = "Someone"
	var label := DiceRollIcons.label_of(entry).strip_edges()
	if label.is_empty():
		label = "Roll"
	var accent := _color_of(entry)
	var card := _shell(key, accent)
	card["kind"] = kind
	card["icon_kind"] = icon_kind
	var origin := roll_origin(entry, kind if seen else "")
	card["origin"] = origin
	var body: PanelContainer = card["body"]
	var row: HBoxContainer = card["row"]
	var icon := DiceRollIcons.make(icon_kind, ICON_PX) as DiceRollIcons
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	card["icon"] = icon

	if not seen:
		card["tone"] = "hidden"
		icon.color = UiTokens.TEXT_MUTED
		var line := _label("%s rolls behind the screen" % who, _body, UiTokens.SIZE_SMALL, UiTokens.TEXT_MUTED)
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(line)
		if origin != "other":
			card["tag"] = _origin_tag(origin)
			row.add_child(card["tag"] as Control)
		body.tooltip_text = "Behind the DM's screen: only the DM sees this roll."
		body.add_theme_stylebox_override(&"panel", _style("hidden"))
		card["text"] = line.text
		return card

	var total := int(entry.get("total", 0))
	var outcome := _outcome_of(entry, key)
	var natural := natural_of(entry)
	var nat20 := kind != "damage" and (bool(entry.get("crit", false)) or natural == 20)
	var nat1 := kind != "damage" and not nat20 and (bool(entry.get("fumble", false)) or natural == 1)
	var dtype := DiceRollIcons.damage_type_of(entry) if kind == "damage" else ""
	var word := dtype if kind == "damage" else outcome_word(kind, outcome)
	var badges := PackedStringArray()
	if nat20:
		badges.append("NAT 20" if natural == 20 or natural == 0 else "CRIT")
	elif nat1:
		badges.append("NAT 1")
	if kind == "damage":
		if bool(DiceRollIcons.request_of(entry).get("critical", false)):
			badges.append("CRIT")
		if is_max_roll(entry):
			badges.append("MAX")
	if bool(entry.get("secret", false)) or bool(entry.get("hidden", false)):
		badges.append("SECRET")
	var tone := "plain"
	if nat20:
		tone = "nat20"
	elif nat1:
		tone = "nat1"
	elif kind == "damage":
		tone = "damage:" + (dtype if not dtype.is_empty() else "none")
	elif outcome == "success":
		tone = "success"
	elif outcome == "failure":
		tone = "failure"
	card["tone"] = tone
	card["badges"] = badges
	body.add_theme_stylebox_override(&"panel", _style(tone))
	icon.color = _icon_color(tone, dtype)

	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override(&"separation", 0)
	row.add_child(col)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_theme_constant_override(&"separation", UiTokens.SPACE_1 + 2)
	col.add_child(top)
	var name_label := _label(who, _bold, UiTokens.SIZE_SMALL, accent.lerp(UiTokens.TEXT, 0.45))
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(name_label)
	if origin != "other":
		card["tag"] = _origin_tag(origin)
		top.add_child(card["tag"] as Control)
	for b: String in badges:
		top.add_child(_badge(b))
	var bottom := HBoxContainer.new()
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_theme_constant_override(&"separation", UiTokens.SPACE_1 + 2)
	col.add_child(bottom)
	var what := _label(label, _body, UiTokens.SIZE_CAPTION, UiTokens.TEXT_MUTED)
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	what.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	bottom.add_child(what)
	if not word.is_empty():
		bottom.add_child(_label(word, _bold, UiTokens.SIZE_CAPTION, _word_color(tone, outcome, dtype)))
	var num := _label(str(total), _heading, UiTokens.SIZE_H3 + 4, _total_color(tone, dtype))
	num.custom_minimum_size.x = 46.0
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	num.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	num.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.55))
	num.add_theme_constant_override(&"shadow_offset_y", 2)
	row.add_child(num)

	var tip := PackedStringArray()
	if not str(entry.get("breakdown", "")).is_empty():
		tip.append(str(entry["breakdown"]))
	var result: Dictionary = entry.get("result", {}) if entry.get("result") is Dictionary else {}
	if not str(result.get("advantage_note", "")).is_empty():
		tip.append(str(result["advantage_note"]))
	var came_from := source_note(str(entry.get("source", "")))
	if not came_from.is_empty():
		tip.append(came_from)
	body.tooltip_text = "\n".join(tip)
	var parts := PackedStringArray([who, label, str(total)])
	if not word.is_empty():
		parts.append(word)
	card["text"] = " · ".join(parts)
	return card


## The card's frame: a slot in the column (so the card itself can move freely), the panel, its row and the
## roller's accent stripe.
func _shell(key: String, accent: Color) -> Dictionary:
	var slot := Control.new()
	slot.name = "Card"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.custom_minimum_size = Vector2(CARD_WIDTH, 48.0)
	var body := PanelContainer.new()
	body.name = "Body"
	body.mouse_filter = Control.MOUSE_FILTER_STOP
	slot.add_child(body)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override(&"separation", UiTokens.SPACE_2 + 2)
	body.add_child(row)
	var pill := Panel.new()
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.custom_minimum_size = Vector2(4.0, 0.0)
	pill.add_theme_stylebox_override(&"panel", _pill(accent))
	row.add_child(pill)
	var card := {"key": key, "slot": slot, "body": body, "row": row, "icon": null, "text": "", "tone": "plain", "kind": "",
		"icon_kind": "", "badges": PackedStringArray(), "leaving": false, "group": false, "open": false, "call_id": "", "fade": null}
	body.mouse_entered.connect(_hold.bind(card, true))
	body.mouse_exited.connect(_hold.bind(card, false))
	body.gui_input.connect(_on_card_input.bind(card))
	return card


func _make_group(call: Dictionary) -> Dictionary:
	var id := str(call.get("id", ""))
	var card := _shell("group:" + id, UiTokens.GOLD)
	card["group"] = true
	card["call_id"] = id
	card["open"] = str(call.get("status", "open")) == "open"
	card["kind"] = "group"
	card["icon_kind"] = "group"
	card["tone"] = "group"
	card["minis"] = {}
	card["verdict"] = ""
	var body: PanelContainer = card["body"]
	body.add_theme_stylebox_override(&"panel", _style("group"))
	var row: HBoxContainer = card["row"]
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_1 + 2)
	row.add_child(col)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	col.add_child(head)
	var icon := DiceRollIcons.make("group", 26.0)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(icon)
	card["icon"] = icon
	var titles := VBoxContainer.new()
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_theme_constant_override(&"separation", -2)
	head.add_child(titles)
	var kicker := "GROUP ROLL" if bool(call.get("group", false)) else "THE DM ASKS"
	if int(call.get("dc", 0)) > 0:
		kicker += " · DC %d" % int(call["dc"])
	titles.add_child(_label(kicker, _banner, UiTokens.SIZE_CAPTION - 2, UiTokens.GOLD))
	var title := _label(str(call.get("label", "Roll")), _bold, UiTokens.SIZE_SMALL, UiTokens.TEXT)
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	titles.add_child(title)
	if bool(call.get("secret", false)):
		head.add_child(_badge("SECRET"))
		card["badges"] = PackedStringArray(["SECRET"])
	var status := _label("", _bold, UiTokens.SIZE_CAPTION, UiTokens.TEXT_MUTED)
	status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(status)
	card["status"] = status
	var grid := GridContainer.new()
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override(&"h_separation", UiTokens.SPACE_1 + 2)
	grid.add_theme_constant_override(&"v_separation", UiTokens.SPACE_1 + 2)
	col.add_child(grid)
	card["grid"] = grid
	var waiting := _label("", _body, UiTokens.SIZE_CAPTION, UiTokens.TEXT_MUTED)
	waiting.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	waiting.visible = false
	col.add_child(waiting)
	card["waiting"] = waiting
	return card


func _update_group(card: Dictionary, call: Dictionary) -> void:
	var minis: Dictionary = card["minis"]
	var grid: GridContainer = card["grid"]
	var targets := _targets_of(call)
	var label := str(call.get("label", "Roll"))
	var kind := DiceRollIcons.roll_kind({"label": label})
	grid.columns = clampi(targets.size(), 1, 4)
	var waiting := PackedStringArray()
	var parts := PackedStringArray()
	var rolled := 0
	var judged := 0
	var passed := 0
	for i in range(targets.size()):
		var t: Dictionary = targets[i]
		var actor := str(t.get("actor", ""))
		var who := str(t.get("name", "")).strip_edges()
		if who.is_empty():
			who = actor
		var mk := "%d:%s" % [i, actor]
		if not minis.has(mk):
			var made := _make_mini(who, _color_of({"roller_id": actor}))
			minis[mk] = made
			grid.add_child(made["panel"] as Control)
			_pop(made["panel"] as Control, 0.05 * float(i))
		var m: Dictionary = minis[mk]
		var res: Variant = t.get("result")
		if res is Dictionary:
			var r: Dictionary = res
			rolled += 1
			var beats: Variant = t.get("beats_dc")
			var outcome := str(r.get("outcome", ""))
			if beats is bool:
				judged += 1
				passed += 1 if bool(beats) else 0
				outcome = "success" if bool(beats) else "failure"
			if not bool(m["filled"]):
				var mini_tone := _fill_mini(m, r, outcome, kind)
				roll_shown.emit({"roller_id": actor, "name": who, "label": label, "total": int(r.get("total", 0)), "source": "call", "result": r},
					vfx_outcome(mini_tone), "dm_asked")
			var w := outcome_word(kind, outcome)
			parts.append("%s %d%s" % [who, int(r.get("total", 0)), (" " + w) if not w.is_empty() else ""])
		else:
			waiting.append(who)
			parts.append("%s waiting" % who)
	var open := str(call.get("status", "open")) == "open"
	var waiting_label: Label = card["waiting"]
	waiting_label.text = "" if waiting.is_empty() else ("Waiting for: " if open else "Didn't roll: ") + ", ".join(waiting)
	waiting_label.visible = not waiting_label.text.is_empty()
	card["waiting_text"] = waiting_label.text if open else ""
	var verdict := ""
	if call.get("group_success") is bool:
		verdict = "Group succeeds" if bool(call["group_success"]) else "Group fails"
	elif not open and bool(call.get("group", false)) and rolled > 0 and judged == rolled:
		verdict = "Group succeeds" if passed * 2 >= rolled else "Group fails"
	var status: Label = card["status"]
	status.text = verdict if not verdict.is_empty() else "%d/%d" % [rolled, targets.size()]
	if not verdict.is_empty() and str(card["verdict"]) != verdict:
		card["verdict"] = verdict
		var good := verdict == "Group succeeds"
		status.add_theme_color_override(&"font_color", UiTokens.GOLD_BRIGHT if good else EMBER.lightened(0.25))
		card["tone"] = "success" if good else "failure"
		(card["body"] as Control).add_theme_stylebox_override(&"panel", _style(str(card["tone"])))
		_pop(status, 0.0)
	var text_parts := PackedStringArray(["Group" if bool(call.get("group", false)) else "Call", label, ", ".join(parts)])
	if not verdict.is_empty():
		text_parts.append(verdict.to_lower())
	card["text"] = " · ".join(text_parts)
	if bool(card["open"]) and not open:
		card["open"] = false
		_groups_done[str(card["call_id"])] = true
		_start_fade(card)
	elif not open:
		_groups_done[str(card["call_id"])] = true


func _make_mini(who: String, accent: Color) -> Dictionary:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(66.0, 0.0)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override(&"panel", _style("mini_wait"))
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override(&"separation", -3)
	panel.add_child(v)
	var name_label := _label(who, _bold, UiTokens.SIZE_CAPTION - 1, accent.lerp(UiTokens.TEXT, 0.5))
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(name_label)
	var total := _label("…", _heading, UiTokens.SIZE_LARGE + 2, UiTokens.TEXT_FAINT)
	total.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(total)
	var word := _label("waiting", _body, UiTokens.SIZE_CAPTION - 2, UiTokens.TEXT_FAINT)
	word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(word)
	return {"panel": panel, "total": total, "word": word, "filled": false}


## Fills a mini card in; returns its tone (nat20, nat1, success, failure, done).
func _fill_mini(m: Dictionary, res: Dictionary, outcome: String, kind: String) -> String:
	m["filled"] = true
	var panel: PanelContainer = m["panel"]
	var total: Label = m["total"]
	var word: Label = m["word"]
	total.text = str(int(res.get("total", 0)))
	var natural := int(res.get("natural", 0))
	var nat20 := bool(res.get("crit", false)) or natural == 20
	var nat1 := not nat20 and (bool(res.get("fumble", false)) or natural == 1)
	var w := outcome_word(kind, outcome)
	if w.is_empty():
		w = "nat 20" if nat20 else ("nat 1" if nat1 else "rolled")
	word.text = w
	var tone := "mini_done"
	if nat20:
		tone = "mini_nat20"
	elif nat1:
		tone = "mini_nat1"
	elif outcome == "success":
		tone = "mini_success"
	elif outcome == "failure":
		tone = "mini_failure"
	panel.add_theme_stylebox_override(&"panel", _style(tone))
	var short := tone.trim_prefix("mini_")
	total.add_theme_color_override(&"font_color", _total_color(short, ""))
	word.add_theme_color_override(&"font_color", _word_color(short, outcome, ""))
	_pop(panel, 0.0)
	if not reduce_motion() and not reduce_flashes():
		panel.modulate = Color(1.5, 1.35, 1.1)
		panel.create_tween().tween_property(panel, "modulate", Color.WHITE, 0.35)
	return short


## The roll-type tag beside the name: DM ASKED in gold, COMBAT in ember.
func _origin_tag(origin: String) -> Label:
	var asked := origin == "dm_asked"
	var l := _label("DM ASKED" if asked else "COMBAT", _banner, UiTokens.SIZE_CAPTION - 3, UiTokens.GOLD if asked else EMBER.lightened(0.3))
	l.name = "Origin"
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


func _badge(text: String) -> Control:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var tone := "badge_gold"
	var c := UiTokens.GOLD_BRIGHT
	if text == "NAT 1":
		tone = "badge_red"
		c = UiTokens.DANGER.lightened(0.15)
	elif text == "SECRET":
		tone = "badge_muted"
		c = UiTokens.TEXT_MUTED
	p.add_theme_stylebox_override(&"panel", _style(tone))
	p.add_child(_label(text, _banner, UiTokens.SIZE_CAPTION - 3, c))
	return p


func _label(text: String, font: Font, px: int, c: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override(&"font", font)
	l.add_theme_font_size_override(&"font_size", px)
	l.add_theme_color_override(&"font_color", c)
	return l


func _icon_color(tone: String, dtype: String) -> Color:
	match tone:
		"nat20", "success":
			return UiTokens.GOLD_BRIGHT
		"nat1":
			return UiTokens.DANGER
		"failure":
			return EMBER.lightened(0.2)
	if tone.begins_with("damage:"):
		return _damage_color(dtype).lerp(UiTokens.TEXT, 0.15)
	return UiTokens.GOLD


func _total_color(tone: String, dtype: String) -> Color:
	match tone:
		"nat20", "success":
			return UiTokens.GOLD_BRIGHT
		"nat1":
			return UiTokens.DANGER
		"failure":
			return Color("dba596")
	if tone.begins_with("damage:"):
		return _damage_color(dtype).lerp(UiTokens.TEXT, 0.3)
	return UiTokens.TEXT


func _word_color(tone: String, outcome: String, dtype: String) -> Color:
	if tone.begins_with("damage:"):
		return _damage_color(dtype)
	if tone == "nat1" or outcome == "failure":
		return EMBER.lightened(0.25)
	if tone == "nat20" or outcome == "success":
		return UiTokens.GOLD_BRIGHT
	return UiTokens.TEXT_MUTED


static func _damage_color(dtype: String) -> Color:
	var c: Variant = DiceRollIcons.DAMAGE_COLORS.get(dtype)
	if c is Color:
		return c
	return UiTokens.WARNING


# ------------------------------------------------------------------------------------------------ styles (shared)

func _style(tone: String) -> StyleBoxFlat:
	var cached: Variant = _styles.get(tone)
	if cached is StyleBoxFlat:
		return cached
	var sb := StyleBoxFlat.new()
	sb.anti_aliasing = true
	sb.bg_color = Color(UiTokens.SURFACE, 0.95)
	sb.border_color = Color(UiTokens.BORDER_STRONG, 0.9)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(UiTokens.RADIUS_M)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 7.0
	sb.content_margin_bottom = 7.0
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0.0, 2.0)
	match tone:
		"success":
			sb.bg_color = Color(UiTokens.SURFACE.lerp(UiTokens.GOLD_DEEP, 0.16), 0.95)
			sb.border_color = Color(UiTokens.GOLD, 0.8)
			_glow(sb, Color(UiTokens.GOLD, 0.3), 10)
		"failure":
			sb.bg_color = Color(UiTokens.SURFACE.lerp(EMBER_DEEP, 0.42), 0.95)
			sb.border_color = Color(EMBER, 0.7)
		"nat20":
			sb.bg_color = Color(UiTokens.SURFACE_RAISED.lerp(UiTokens.GOLD_DEEP, 0.3), 0.97)
			sb.border_color = UiTokens.GOLD_BRIGHT
			sb.set_border_width_all(2)
			_glow(sb, Color(UiTokens.GOLD, 0.55), 16)
		"nat1":
			sb.bg_color = Color(BLOOD, 0.97)
			sb.border_color = BLOOD_EDGE
			sb.set_border_width_all(2)
			_glow(sb, Color(0.45, 0.04, 0.02, 0.6), 10)
		"hidden":
			sb.bg_color = Color(UiTokens.SURFACE_SUNKEN, 0.94)
			sb.border_color = Color(UiTokens.BORDER, 0.9)
		"group":
			sb.bg_color = Color(UiTokens.SURFACE_RAISED, 0.96)
			sb.border_color = Color(UiTokens.GOLD_DEEP, 0.95)
		"mini_wait":
			sb.bg_color = Color(UiTokens.SURFACE_SUNKEN, 0.9)
			sb.border_color = Color(UiTokens.BORDER, 0.9)
		"mini_done":
			sb.bg_color = UiTokens.SURFACE
			sb.border_color = UiTokens.BORDER_STRONG
		"mini_success":
			sb.bg_color = UiTokens.SURFACE.lerp(UiTokens.GOLD_DEEP, 0.25)
			sb.border_color = Color(UiTokens.GOLD, 0.85)
		"mini_failure":
			sb.bg_color = UiTokens.SURFACE.lerp(EMBER_DEEP, 0.5)
			sb.border_color = Color(EMBER, 0.75)
		"mini_nat20":
			sb.bg_color = UiTokens.SURFACE_RAISED.lerp(UiTokens.GOLD_DEEP, 0.4)
			sb.border_color = UiTokens.GOLD_BRIGHT
			sb.set_border_width_all(2)
		"mini_nat1":
			sb.bg_color = BLOOD
			sb.border_color = BLOOD_EDGE
			sb.set_border_width_all(2)
		"badge_gold":
			sb.bg_color = Color(UiTokens.GOLD, 0.18)
			sb.border_color = Color(UiTokens.GOLD_BRIGHT, 0.8)
		"badge_red":
			sb.bg_color = Color(UiTokens.DANGER, 0.2)
			sb.border_color = Color(UiTokens.DANGER, 0.85)
		"badge_muted":
			sb.bg_color = Color(UiTokens.TEXT_FAINT, 0.14)
			sb.border_color = Color(UiTokens.TEXT_FAINT, 0.6)
		_:
			if tone.begins_with("damage:"):
				var c := _damage_color(tone.trim_prefix("damage:"))
				sb.bg_color = Color(UiTokens.SURFACE.lerp(c, 0.18), 0.95)
				sb.border_color = Color(c, 0.75)
				_glow(sb, Color(c, 0.25), 8)
	if tone.begins_with("mini_") or tone.begins_with("badge_"):
		sb.set_corner_radius_all(UiTokens.RADIUS_S)
		sb.shadow_size = 0
		sb.content_margin_left = 6.0 if tone.begins_with("mini_") else 5.0
		sb.content_margin_right = sb.content_margin_left
		sb.content_margin_top = 4.0 if tone.begins_with("mini_") else 1.0
		sb.content_margin_bottom = sb.content_margin_top
	_styles[tone] = sb
	return sb


static func _glow(sb: StyleBoxFlat, c: Color, px: int) -> void:
	sb.shadow_color = c
	sb.shadow_size = px
	sb.shadow_offset = Vector2.ZERO


func _pill(c: Color) -> StyleBoxFlat:
	var key := "pill:" + c.to_html()
	var cached: Variant = _styles.get(key)
	if cached is StyleBoxFlat:
		return cached
	var sb := StyleBoxFlat.new()
	sb.bg_color = c
	sb.set_corner_radius_all(2)
	sb.anti_aliasing = true
	_styles[key] = sb
	return sb


# ------------------------------------------------------------------------------------------------ the column

func _place() -> void:
	if _external:
		return
	var right := _on_right()
	var bottom := _corner == CORNER_BOTTOM_LEFT or _corner == CORNER_BOTTOM_RIGHT
	var preset := Control.PRESET_TOP_LEFT
	if right and bottom:
		preset = Control.PRESET_BOTTOM_RIGHT
	elif right:
		preset = Control.PRESET_TOP_RIGHT
	elif bottom:
		preset = Control.PRESET_BOTTOM_LEFT
	column.set_anchors_preset(preset)
	column.offset_left = -_margin.x - CARD_WIDTH if right else _margin.x
	column.offset_right = -_margin.x if right else _margin.x + CARD_WIDTH
	column.offset_top = -_margin.y if bottom else _margin.y
	column.offset_bottom = column.offset_top
	column.grow_horizontal = Control.GROW_DIRECTION_BEGIN if right else Control.GROW_DIRECTION_END
	column.grow_vertical = Control.GROW_DIRECTION_BEGIN if bottom else Control.GROW_DIRECTION_END
	more_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT


func _on_right() -> bool:
	return _corner == CORNER_TOP_RIGHT or _corner == CORNER_BOTTOM_RIGHT


func _push(card: Dictionary) -> void:
	var slot: Control = card["slot"]
	var body: Control = card["body"]
	if _external:
		slot.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(slot)
	column.move_child(slot, 0)
	_cards.push_front(card)
	_by_key[str(card["key"])] = card
	_fit(card)
	body.minimum_size_changed.connect(_fit.bind(card))
	_intro(card)
	if not bool(card["open"]):
		_start_fade(card)
	_enforce_cap()
	card_shown.emit(str(card["key"]))


## Keeps the slot as tall as its card (the card isn't in a container, so it can slide and shake).
func _fit(card: Dictionary) -> void:
	if bool(card["leaving"]):
		return
	var slot: Control = card["slot"]
	var body: Control = card["body"]
	var h := body.get_combined_minimum_size().y
	slot.custom_minimum_size = Vector2(CARD_WIDTH, h)
	body.size = Vector2(CARD_WIDTH, h)
	body.pivot_offset = body.size * 0.5


func _enforce_cap() -> void:
	while _cards.size() > MAX_VISIBLE:
		var victim := _cards.size() - 1
		for i in range(_cards.size() - 1, -1, -1):
			if not bool(_cards[i]["open"]):
				victim = i
				break
		_overflow += 1
		var tw := create_tween()
		tw.tween_interval(lifetime)
		tw.tween_callback(_drop_overflow)
		_leave(_cards[victim], true)
	_update_more()


func _drop_overflow() -> void:
	_overflow = maxi(0, _overflow - 1)
	_update_more()


func _update_more() -> void:
	if not is_instance_valid(more_label) or not is_instance_valid(column):
		return
	more_label.visible = _overflow > 0
	more_label.text = "+%d more" % _overflow if _overflow > 0 else ""
	column.move_child(more_label, -1)


func _start_fade(card: Dictionary) -> void:
	var old: Variant = card.get("fade")
	if old is Tween and (old as Tween).is_valid():
		(old as Tween).kill()
	var slot: Control = card["slot"]
	var tw := slot.create_tween()
	tw.tween_interval(lifetime)
	tw.tween_callback(_leave.bind(card, false))
	card["fade"] = tw


func _hold(card: Dictionary, on: bool) -> void:
	var fade: Variant = card.get("fade")
	if fade is Tween and (fade as Tween).is_valid():
		if on:
			(fade as Tween).pause()
		else:
			(fade as Tween).play()


func _on_card_input(event: InputEvent, card: Dictionary) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		_leave(card, true)


## The card goes: fades and folds its slot away (at once with Reduce motion).
func _leave(card: Dictionary, quick: bool) -> void:
	if bool(card["leaving"]):
		return
	card["leaving"] = true
	var key := str(card["key"])
	_by_key.erase(key)
	for i in range(_cards.size()):
		if str(_cards[i]["key"]) == key:
			_cards.remove_at(i)
			break
	if bool(card["group"]):
		_groups.erase(str(card["call_id"]))
		_groups_done[str(card["call_id"])] = true
	var fade: Variant = card.get("fade")
	if fade is Tween and (fade as Tween).is_valid():
		(fade as Tween).kill()
	if reduce_motion() or not is_inside_tree():
		_drop_now(card)
		return
	var slot: Control = card["slot"]
	var body: Control = card["body"]
	slot.clip_contents = true
	var t := 0.16 if quick else 0.32
	var tw := slot.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(body, "modulate:a", 0.0, t)
	tw.tween_property(slot, "custom_minimum_size:y", 0.0, 0.22).set_delay(t * 0.6)
	tw.chain().tween_callback(slot.queue_free)


func _drop_now(card: Dictionary) -> void:
	card["leaving"] = true
	var v: Variant = card.get("slot")
	if not is_instance_valid(v):  # the column's owner may have freed it already
		return
	var slot := v as Control
	if slot.get_parent() != null:
		slot.get_parent().remove_child(slot)
	slot.queue_free()


# ------------------------------------------------------------------------------------------------ motion

func _intro(card: Dictionary) -> void:
	var body: Control = card["body"]
	var icon: Control = card["icon"]
	var kind := str(card["kind"])
	var tone := str(card["tone"])
	if tone == "nat20":
		_add_sparkle(card)
	elif tone == "nat1":
		_add_crack(card)
	if reduce_motion():
		return
	var tag: Variant = card.get("tag")
	if is_instance_valid(tag) and tag is Control:
		_pop(tag as Control, 0.14)  # the DM ASKED / COMBAT tag stamps in just after the card
	body.modulate.a = 0.0
	var tw := body.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(body, "modulate:a", 1.0, 0.3 if kind == "hidden" else 0.14)
	match kind:
		"attack":
			var side := 1.0 if _on_right() else -1.0
			body.position.x = 64.0 * side
			body.rotation = 0.05 * side
			tw.tween_property(body, "position:x", 0.0, 0.26).set_trans(Tween.TRANS_QUART)
			tw.tween_property(body, "rotation", 0.0, 0.32).set_trans(Tween.TRANS_BACK)
			_add_streak(card, -side)
		"save":
			body.scale = Vector2(0.92, 0.92)
			tw.tween_property(body, "scale", Vector2.ONE, 0.3).set_trans(Tween.TRANS_BACK)
			var pulse := icon.create_tween().set_trans(Tween.TRANS_SINE)
			pulse.tween_property(icon, "scale", Vector2(1.3, 1.3), 0.14)
			pulse.tween_property(icon, "scale", Vector2.ONE, 0.22)
		"initiative":
			body.position.y = -26.0
			tw.tween_property(body, "position:y", 0.0, 0.32).set_trans(Tween.TRANS_BACK)
			tw.tween_property(icon, "rotation", PI, 0.38).set_trans(Tween.TRANS_BACK)
		"death_save":
			var beat := body.create_tween().set_trans(Tween.TRANS_SINE)
			beat.tween_property(body, "scale", Vector2(1.06, 1.06), 0.08)
			beat.tween_property(body, "scale", Vector2.ONE, 0.1)
			beat.tween_property(body, "scale", Vector2(1.04, 1.04), 0.08)
			beat.tween_property(body, "scale", Vector2.ONE, 0.12)
		"damage":
			var shake := body.create_tween().set_trans(Tween.TRANS_SINE)
			for x: float in [9.0, -7.0, 5.0, -3.0, 0.0]:
				shake.tween_property(body, "position:x", x, 0.05)
		"hidden":
			icon.scale = Vector2(0.0, 1.0)
			tw.tween_property(icon, "scale", Vector2.ONE, 0.3).set_trans(Tween.TRANS_BACK)
		_:
			body.position.y = 16.0
			tw.tween_property(body, "position:y", 0.0, 0.26)


## A small pop as something lands (a mini card filling in, the group verdict).
func _pop(c: Control, delay: float) -> void:
	if reduce_motion():
		return
	var tw := c.create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if delay > 0.0:
		tw.tween_interval(delay)
	tw.tween_callback(_shrink_for_pop.bind(c))  # after its container has laid it out
	tw.tween_property(c, "scale", Vector2.ONE, 0.26)


func _shrink_for_pop(c: Control) -> void:
	c.pivot_offset = c.size * 0.5
	c.scale = Vector2(0.78, 0.78)


func _set_fx(v: float, fx: Control, st: Dictionary) -> void:
	st["t"] = v
	fx.queue_redraw()


func _overlay(card: Dictionary, fx_name: String) -> Control:
	var fx := Control.new()
	fx.name = fx_name
	fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	(card["body"] as Control).add_child(fx)
	return fx


## A natural 20: gold sparkles twinkle across the card, and a few stay.
func _add_sparkle(card: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(str(card["key"]))
	var pts := PackedVector2Array()
	for i in range(11):
		pts.append(Vector2(rng.randf_range(0.03, 0.97), rng.randf_range(0.05, 0.95)))
	var st := {"t": 1.0, "pts": pts, "soft": reduce_flashes()}
	var fx := _overlay(card, "Sparkle")
	fx.draw.connect(_draw_sparkle.bind(fx, st))
	if not reduce_motion():
		st["t"] = 0.0
		fx.create_tween().tween_method(_set_fx.bind(fx, st), 0.0, 1.0, 1.5)


func _draw_sparkle(fx: Control, st: Dictionary) -> void:
	var t: float = st["t"]
	var pts: PackedVector2Array = st["pts"]
	var soft: bool = st["soft"]
	var n := pts.size()
	for i in range(n):
		var a := 0.0
		if t < 1.0:
			var local := clampf((t - float(i) / float(n) * 0.55) / 0.45, 0.0, 1.0)
			a = sin(local * PI)
		if i % 4 == 0:
			a = maxf(a, 0.5 * clampf(t * 3.0, 0.0, 1.0))
		if soft:
			a *= 0.5
		if a < 0.02:
			continue
		var p := pts[i] * fx.size
		var r := (2.5 + 4.5 * a) * (1.0 if i % 2 == 0 else 0.7)
		var c := Color(UiTokens.GOLD_BRIGHT, a)
		fx.draw_line(p - Vector2(r, 0.0), p + Vector2(r, 0.0), c, 1.4, true)
		fx.draw_line(p - Vector2(0.0, r), p + Vector2(0.0, r), c, 1.4, true)
		fx.draw_circle(p, 0.6 + 1.2 * a, Color(1.0, 0.96, 0.84, a), true, -1.0, true)


## A natural 1: a crack runs down the card, just left of the total.
func _add_crack(card: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(str(card["key"]))
	var main := PackedVector2Array()
	var x := 0.875  # in the gap between the outcome word and a two-digit total, so no text is crossed
	for i in range(7):
		var jitter := rng.randf_range(-0.01, 0.01) if i > 0 and i < 6 else 0.0
		main.append(Vector2(x + jitter, float(i) / 6.0))
		x -= 0.003
	var b := main[5]
	# The branch splits off near the bottom and runs into the card's bottom margin, clear of the text.
	var branch := PackedVector2Array([b, b + Vector2(-0.03, 0.09), b + Vector2(-0.05, 0.15), b + Vector2(-0.09, 0.2)])
	var st := {"t": 1.0, "main": main, "branch": branch}
	var fx := _overlay(card, "Crack")
	fx.draw.connect(_draw_crack.bind(fx, st))
	if not reduce_motion():
		st["t"] = 0.0
		fx.create_tween().tween_method(_set_fx.bind(fx, st), 0.0, 1.0, 0.3)


func _draw_crack(fx: Control, st: Dictionary) -> void:
	var t: float = st["t"]
	var main: PackedVector2Array = st["main"]
	var branch: PackedVector2Array = st["branch"]
	_crack_line(fx, main, t)
	_crack_line(fx, branch, clampf((t - 0.4) / 0.6, 0.0, 1.0))


func _crack_line(fx: Control, pts: PackedVector2Array, t: float) -> void:
	var n := pts.size() - 1
	var shown := t * float(n)
	var sz := fx.size
	for i in range(n):
		if float(i) >= shown:
			break
		var a := Vector2(pts[i].x * sz.x, -7.0 + pts[i].y * (sz.y + 14.0))
		var b := Vector2(pts[i + 1].x * sz.x, -7.0 + pts[i + 1].y * (sz.y + 14.0))
		b = a.lerp(b, clampf(shown - float(i), 0.0, 1.0))
		fx.draw_line(a, b, Color(0.04, 0.0, 0.0, 0.8), 2.4, true)
		fx.draw_line(a + Vector2(1.0, 0.0), b + Vector2(1.0, 0.0), Color(UiTokens.DANGER, 0.55), 1.0, true)


## An attack: a bright slash sweeps across as the card cuts in.
func _add_streak(card: Dictionary, direction: float) -> void:
	var st := {"t": 0.0, "dir": direction, "soft": reduce_flashes()}
	var fx := _overlay(card, "Streak")
	fx.draw.connect(_draw_streak.bind(fx, st))
	var tw := fx.create_tween()
	tw.tween_method(_set_fx.bind(fx, st), 0.0, 1.0, 0.34)
	tw.tween_callback(fx.hide)


func _draw_streak(fx: Control, st: Dictionary) -> void:
	var t: float = st["t"]
	var a := sin(t * PI) * (0.4 if bool(st["soft"]) else 0.85)
	if a < 0.02:
		return
	var sz := fx.size
	var u := t if float(st["dir"]) > 0.0 else 1.0 - t
	var x := lerpf(-0.15, 1.15, u) * sz.x
	var top := Vector2(x + 18.0, -8.0)
	var bottom := Vector2(x - 18.0, sz.y + 8.0)
	fx.draw_line(bottom, top, Color(UiTokens.GOLD_BRIGHT, a * 0.25), 9.0, true)
	fx.draw_line(bottom, top, Color(1.0, 0.95, 0.8, a), 2.0, true)
