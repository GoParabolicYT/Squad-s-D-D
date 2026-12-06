class_name DiceRequestCard
extends PanelContainer
## The card a player sees when the DM asks them to roll: "The DM asks for a Wisdom (Perception) check", with
## the roll's icon, the DC when the DM shows it, the DM's reasons for advantage or disadvantage as chips (the
## player can't change those), "Group roll: everyone" for group checks, and a big Roll button. It slides in
## with a soft gold flash (no motion with Reduce motion, no flash with Fewer bright flashes).
##
##   var card := DiceRequestCard.for_call(call)          # a call from the turn view (TurnDesk.calls_for)
##   card.roll_pressed.connect(func(id: String) -> void: ...)
##
## attach_requests() gives the self-managing version for the table: a stack that shows a card for each open
## call in Net.seat.turns that asks this seat and has no result yet, sends "call_roll" when Roll is pressed,
## and removes the card once the result arrives or the call closes.
##
##   DiceRequestCard.attach_requests(hud)                # follows /root/Net
##
## (The stack is a DiceRequestCard in stack mode, so this file never type-checks its own class: ADR 0006.)

signal roll_pressed(call_id: String)

const WIDTH := 440.0
const ICON_PX := 52.0
const POLL_SECONDS := 0.5
## How long Roll waits for the table to answer before it can be pressed again.
const ROLL_TIMEOUT := 8.0
const ABILITY_ABBR := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}
const ABILITIES: Array[String] = ["Strength", "Dexterity", "Constitution", "Intelligence", "Wisdom", "Charisma"]

var call_id := ""
var call_info: Dictionary = {}
## For tests and previews: {"reduce_motion": bool, "reduce_flashes": bool}. Otherwise the Settings autoload.
var comfort_overrides: Dictionary = {}
var title_label: Label
var detail_label: Label
var chip_box: HFlowContainer
var roll_button: Button
var problem_label: Label
var icon: Control

## Stack mode (attach_requests): whose calls to show (the seat's actor; set it by hand when feeding views).
var viewer := ""
var _list: VBoxContainer = null
var _cards: Dictionary = {}       # call id -> {"slot": Control, "card": PanelContainer}
var _net: Node = null
var _seat: ClientSession = null
var _style: StyleBoxFlat
var _wait: Tween = null


## A request card for one call (a dict from the turn view: id, label, dice, dc, dc_hidden, group, bonus,
## advantage [reasons], disadvantage [reasons], targets).
static func for_call(call: Dictionary) -> DiceRequestCard:
	var card := DiceRequestCard.new()
	card._build(call)
	return card


## A stack over `parent` (top centre) that shows a request card for every open call asking this seat, and
## follows `net` (the Net autoload when null and there is one). Returns the stack.
static func attach_requests(parent: Control, net: Node = null) -> Control:
	var stack := DiceRequestCard.new()
	stack._make_stack()
	parent.add_child(stack)
	stack.set_anchors_preset(Control.PRESET_CENTER_TOP)
	stack.offset_left = -WIDTH * 0.5
	stack.offset_right = WIDTH * 0.5
	stack.offset_top = 96.0
	stack.offset_bottom = 96.0
	stack.grow_horizontal = Control.GROW_DIRECTION_BOTH
	var n := net if net != null else _autoload_net()
	if n != null:
		stack.bind_net(n)
	return stack


# ------------------------------------------------------------------------------------------------ wording

## "The DM asks for a Wisdom (Perception) check", "... a Dexterity saving throw", "The DM asks you to roll
## initiative".
static func headline(call: Dictionary) -> String:
	var label := str(call.get("label", "")).strip_edges()
	if label.to_lower().contains("initiative"):
		return "The DM asks you to roll initiative"
	return "The DM asks for %s" % describe(label)


## A call's label in full, with its article: "Perception" -> "a Wisdom (Perception) check", "Dex save" -> "a
## Dexterity saving throw", "Strength" -> "a Strength check", "Luck" -> "a Luck roll".
static func describe(label: String) -> String:
	var clean := label.strip_edges()
	var low := clean.to_lower()
	if low.is_empty():
		return "a roll"
	if low.contains("death") and (DiceRollIcons.is_save_label(low) or low.contains("save")):
		return "a death saving throw"
	var ability := ability_in(low)
	if DiceRollIcons.is_save_label(low):
		if not ability.is_empty():
			return _a("%s saving throw" % ability)
		return _a(clean)
	var skill := DiceRollIcons.skill_of(low)
	if not skill.is_empty():
		return _a("%s (%s) check" % [str(DiceRollIcons.SKILL_ABILITY[skill]), str(DiceRollIcons.SKILL_NAMES[skill])])
	if not ability.is_empty():
		return _a("%s check" % ability)
	if low.contains("attack"):
		return _a(low if low.ends_with("roll") else low + " roll")
	if low.ends_with("check") or low.ends_with("roll") or low.ends_with("throw"):
		return _a(clean)
	return _a("%s roll" % clean)


## The ability a label names ("Dexterity" for "Dex save" or "Dexterity check"), or "".
static func ability_in(label: String) -> String:
	var low := label.to_lower()
	for a: String in ABILITIES:
		if low.contains(a.to_lower()):
			return a
	var re := RegEx.create_from_string("\\b(str|dex|con|int|wis|cha)\\b")
	var m := re.search(low)
	return str(ABILITY_ABBR[m.get_string(1)]) if m != null else ""


## The line under the headline: "Roll 1d20 + your Perception bonus", "Roll 2d20 (keep the higher) + ...".
static func detail(call: Dictionary) -> String:
	var label := str(call.get("label", "")).strip_edges()
	var dice := str(call.get("dice", "1d20"))
	var adv := _reasons(call, "advantage")
	var dis := _reasons(call, "disadvantage")
	if dice == "1d20" and not adv.is_empty() and dis.is_empty():
		dice = "2d20 (keep the higher)"
	elif dice == "1d20" and adv.is_empty() and not dis.is_empty():
		dice = "2d20 (keep the lower)"
	var low := label.to_lower()
	var skill := DiceRollIcons.skill_of(low)
	var ability := ability_in(low)
	var bonus := "your bonus"
	if low.contains("initiative"):
		bonus = "your initiative bonus"
	elif DiceRollIcons.is_save_label(low) and not low.contains("death"):
		bonus = "your %s save bonus" % ability if not ability.is_empty() else "your save bonus"
	elif not skill.is_empty():
		bonus = "your %s bonus" % str(DiceRollIcons.SKILL_NAMES[skill])
	elif not ability.is_empty():
		bonus = "your %s bonus" % ability
	if low.contains("death"):
		return "Roll %s. 10 or higher is a success." % dice
	return "Roll %s + %s" % [dice, bonus]


## The chips under the headline: [{"kind": "dc" | "adv" | "dis" | "group" | "info", "text"}].
static func chips_for(call: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var dc := int(call.get("dc", 0))
	if dc > 0 and not bool(call.get("dc_hidden", false)):
		out.append({"kind": "dc", "text": "DC %d" % dc})
	var adv := _reasons(call, "advantage")
	var dis := _reasons(call, "disadvantage")
	for r: String in adv:
		out.append({"kind": "adv", "text": "Advantage: %s" % r})
	for r: String in dis:
		out.append({"kind": "dis", "text": "Disadvantage: %s" % r})
	if not adv.is_empty() and not dis.is_empty():
		out.append({"kind": "info", "text": "They cancel out: one d20"})
	if bool(call.get("group", false)):
		out.append({"kind": "group", "text": "Group roll: everyone"})
	var bonus := int(call.get("bonus", 0))
	if bonus != 0:
		out.append({"kind": "info", "text": "DM's bonus %s" % (("+%d" % bonus) if bonus > 0 else str(bonus))})
	return out


static func _reasons(call: Dictionary, key: String) -> PackedStringArray:
	var out := PackedStringArray()
	var raw: Variant = call.get(key, [])
	if raw is Array:
		for r: Variant in raw:
			if not str(r).strip_edges().is_empty():
				out.append(str(r).strip_edges())
	return out


static func _a(text: String) -> String:
	var first := text.left(1).to_lower()
	return ("an " if first in ["a", "e", "i", "o", "u"] else "a ") + text


# ------------------------------------------------------------------------------------------------ one card

## The chips' texts (tests).
func chip_texts() -> PackedStringArray:
	var out := PackedStringArray()
	if chip_box == null:
		return out
	for chip: Node in chip_box.get_children():
		if chip.has_meta(&"text"):
			out.append(str(chip.get_meta(&"text")))
	return out


## As if Roll were clicked.
func press_roll() -> void:
	if roll_button == null or roll_button.disabled:
		return
	set_rolling(true)
	roll_pressed.emit(call_id)


## Roll pressed and sent: the button waits ("Rolling…") until the result arrives, or ROLL_TIMEOUT passes.
func set_rolling(on: bool) -> void:
	if roll_button == null:
		return
	roll_button.disabled = on
	roll_button.text = "Rolling…" if on else "Roll"
	if _wait != null and _wait.is_valid():
		_wait.kill()
	_wait = null
	if on:
		problem_label.visible = false
		_wait = create_tween()
		_wait.tween_interval(ROLL_TIMEOUT)
		_wait.tween_callback(set_rolling.bind(false))


## Something went wrong sending the roll: says so under the button and lets the player try again.
func show_problem(message: String) -> void:
	set_rolling(false)
	if problem_label != null:
		problem_label.text = message
		problem_label.visible = not message.is_empty()


## The intro: a slide down and a soft gold flash (the stack plays it; call it yourself for a lone card).
func play_intro() -> void:
	if _reduce_motion():
		return
	position.y -= 26.0
	modulate.a = 0.0
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(self, "position:y", position.y + 26.0, 0.34)
	tw.tween_property(self, "modulate:a", 1.0, 0.2).set_trans(Tween.TRANS_CUBIC)
	if icon != null:
		icon.rotation = -0.5
		icon.scale = Vector2(0.6, 0.6)
		tw.tween_property(icon, "rotation", 0.0, 0.4)
		tw.tween_property(icon, "scale", Vector2.ONE, 0.4)
	if _reduce_flashes():
		return
	self_modulate = Color(1.4, 1.28, 1.05)
	tw.tween_property(self, "self_modulate", Color.WHITE, 0.7).set_trans(Tween.TRANS_CUBIC).set_delay(0.08)
	_style.shadow_size = 28
	_style.shadow_color = Color(UiTokens.GOLD, 0.6)
	tw.tween_property(_style, "shadow_size", 12, 0.9).set_trans(Tween.TRANS_CUBIC).set_delay(0.1)
	tw.tween_property(_style, "shadow_color", Color(UiTokens.GOLD, 0.28), 0.9).set_trans(Tween.TRANS_CUBIC).set_delay(0.1)


func _build(call: Dictionary) -> void:
	call_id = str(call.get("id", ""))
	call_info = call.duplicate(true)
	name = "Request_" + call_id.validate_node_name()
	custom_minimum_size.x = WIDTH
	mouse_filter = Control.MOUSE_FILTER_STOP
	var heading := UiTokens.heading_font()
	var body_font := UiTokens.body_font()
	_style = StyleBoxFlat.new()
	_style.bg_color = Color(UiTokens.SURFACE_RAISED, 0.97)
	_style.border_color = Color(UiTokens.GOLD, 0.85)
	_style.set_border_width_all(1)
	_style.border_width_top = 2
	_style.set_corner_radius_all(UiTokens.RADIUS_L)
	_style.content_margin_left = 18.0
	_style.content_margin_right = 18.0
	_style.content_margin_top = 16.0
	_style.content_margin_bottom = 16.0
	_style.shadow_color = Color(UiTokens.GOLD, 0.28)
	_style.shadow_size = 12
	_style.anti_aliasing = true
	add_theme_stylebox_override(&"panel", _style)

	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override(&"separation", UiTokens.SPACE_4)
	col.add_child(head)
	var label := str(call.get("label", ""))
	icon = DiceRollIcons.make(DiceRollIcons.kind_for({"label": label, "result": {"request": {"source": "check"}}}), ICON_PX)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(icon)
	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.add_theme_constant_override(&"separation", 2)
	head.add_child(texts)
	var kicker := _label("ROLL REQUESTED", UiTokens.banner_font(), UiTokens.SIZE_CAPTION - 2, UiTokens.GOLD)
	texts.add_child(kicker)
	title_label = _label(headline(call), heading, UiTokens.SIZE_LARGE + 1, UiTokens.TEXT)
	title_label.name = "Headline"
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.custom_minimum_size.x = WIDTH - ICON_PX - 36.0 - UiTokens.SPACE_4
	texts.add_child(title_label)
	detail_label = _label(detail(call), body_font, UiTokens.SIZE_SMALL, UiTokens.TEXT_MUTED)
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	texts.add_child(detail_label)

	chip_box = HFlowContainer.new()
	chip_box.name = "Chips"
	chip_box.add_theme_constant_override(&"h_separation", UiTokens.SPACE_1 + 2)
	chip_box.add_theme_constant_override(&"v_separation", UiTokens.SPACE_1 + 2)
	col.add_child(chip_box)
	for chip: Dictionary in chips_for(call):
		chip_box.add_child(_chip(str(chip["kind"]), str(chip["text"]), body_font))
	chip_box.visible = chip_box.get_child_count() > 0

	roll_button = Button.new()
	roll_button.name = "Roll"
	roll_button.text = "Roll"
	roll_button.custom_minimum_size = Vector2(0.0, 56.0)
	roll_button.tooltip_text = "Rolled on the DM's table with your sheet's bonus. The dice are sealed before you press, and your press adds its own randomness."
	roll_button.add_theme_font_override(&"font", heading)
	roll_button.add_theme_font_size_override(&"font_size", UiTokens.SIZE_H3)
	for key: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		roll_button.add_theme_color_override(key, UiTokens.ON_ACCENT)
	roll_button.add_theme_color_override(&"font_disabled_color", Color(UiTokens.ON_ACCENT, 0.65))
	roll_button.add_theme_stylebox_override(&"normal", _button_box(UiTokens.ACCENT, UiTokens.GOLD_BRIGHT, 0.35, 10))
	roll_button.add_theme_stylebox_override(&"hover", _button_box(UiTokens.ACCENT_HOVER, UiTokens.GOLD_BRIGHT, 0.5, 16))
	roll_button.add_theme_stylebox_override(&"pressed", _button_box(UiTokens.ACCENT_PRESSED, UiTokens.GOLD, 0.2, 6))
	roll_button.add_theme_stylebox_override(&"hover_pressed", _button_box(UiTokens.ACCENT_PRESSED, UiTokens.GOLD, 0.2, 6))
	roll_button.add_theme_stylebox_override(&"disabled", _button_box(UiTokens.GOLD_DEEP, UiTokens.GOLD_DEEP, 0.0, 0))
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = UiTokens.FOCUS
	focus.set_border_width_all(2)
	focus.set_corner_radius_all(UiTokens.RADIUS_M + 2)
	focus.set_expand_margin_all(3.0)
	roll_button.add_theme_stylebox_override(&"focus", focus)
	var die := DiceRollIcons.make("check", 30.0) as DiceRollIcons
	die.color = UiTokens.ON_ACCENT
	die.fill = UiTokens.ACCENT
	die.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	die.offset_left = 18.0
	die.offset_right = 48.0
	die.offset_top = -15.0
	die.offset_bottom = 15.0
	roll_button.add_child(die)
	roll_button.pressed.connect(press_roll)
	col.add_child(roll_button)

	problem_label = _label("", body_font, UiTokens.SIZE_SMALL, UiTokens.WARNING)
	problem_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	problem_label.visible = false
	col.add_child(problem_label)


func _label(text: String, font: Font, px: int, c: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override(&"font", font)
	l.add_theme_font_size_override(&"font_size", px)
	l.add_theme_color_override(&"font_color", c)
	return l


func _chip(kind: String, text: String, font: Font) -> Control:
	var tint := UiTokens.TEXT_FAINT
	match kind:
		"dc":
			tint = UiTokens.GOLD_BRIGHT
		"adv":
			tint = UiTokens.SUCCESS
		"dis":
			tint = UiTokens.DANGER
		"group":
			tint = UiTokens.PLAYER
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(tint, 0.14)
	sb.border_color = Color(tint, 0.7)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(UiTokens.RADIUS_L)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 3.0
	sb.content_margin_bottom = 3.0
	sb.anti_aliasing = true
	var chip := PanelContainer.new()
	chip.add_theme_stylebox_override(&"panel", sb)
	chip.set_meta(&"text", text)
	chip.set_meta(&"kind", kind)
	var l := _label(text, font, UiTokens.SIZE_CAPTION, tint.lerp(UiTokens.TEXT, 0.25))
	chip.add_child(l)
	if kind == "adv" or kind == "dis":
		chip.tooltip_text = "The DM set this. It changes how many d20s you roll; you can't change it."
	return chip


static func _button_box(bg: Color, border: Color, glow: float, glow_px: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(UiTokens.RADIUS_M)
	sb.content_margin_left = 56.0
	sb.content_margin_right = 56.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	sb.anti_aliasing = true
	if glow > 0.0:
		sb.shadow_color = Color(UiTokens.ACCENT, glow)
		sb.shadow_size = glow_px
	return sb


func _reduce_motion() -> bool:
	if comfort_overrides.has("reduce_motion"):
		return bool(comfort_overrides["reduce_motion"])
	if is_inside_tree() and get_node_or_null(^"/root/Settings") != null:
		return UiTokens.reduce_motion()
	return false


func _reduce_flashes() -> bool:
	if comfort_overrides.has("reduce_flashes"):
		return bool(comfort_overrides["reduce_flashes"])
	var s := get_node_or_null(^"/root/Settings") if is_inside_tree() else null
	return s != null and s.has_method(&"get_value") and bool(s.call(&"get_value", "access/reduce_flashes"))


# ------------------------------------------------------------------------------------------------ stack mode

func _make_stack() -> void:
	name = "DiceRequests"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	custom_minimum_size.x = WIDTH
	_list = VBoxContainer.new()
	_list.name = "List"
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	add_child(_list)
	var timer := Timer.new()
	timer.wait_time = POLL_SECONDS
	timer.autostart = true
	timer.timeout.connect(poll)
	add_child(timer)


## Follows the Net autoload's seat (its turn view and actor).
func bind_net(net: Node) -> void:
	_net = net
	poll()


func poll() -> void:
	if _list == null or _net == null or not is_instance_valid(_net):
		return
	var v: Variant = _net.get("seat")
	var s: ClientSession = v as ClientSession if v is ClientSession else null
	if s == _seat:
		return
	var had := _seat != null
	_unbind_seat()
	_seat = s
	if had and s == null:
		take_view({})  # the table closed: nothing is asked any more
	if s != null:
		viewer = s.actor
		s.turns_changed.connect(_on_turns)
		if not s.turns.is_empty():
			take_view(s.turns)


func _enter_tree() -> void:
	if _list != null and _net != null:
		poll()


func _exit_tree() -> void:
	_unbind_seat()


func _unbind_seat() -> void:
	if _seat != null and is_instance_valid(_seat) and _seat.turns_changed.is_connected(_on_turns):
		_seat.turns_changed.disconnect(_on_turns)
	_seat = null


func _on_turns(view: Dictionary) -> void:
	if _seat != null and not _seat.actor.is_empty():
		viewer = _seat.actor
	take_view(view)


## A turn view: a card for each open call that asks `viewer` and has no result from them yet; cards for
## anything else go.
func take_view(view: Dictionary) -> void:
	if _list == null:
		return
	var want: Dictionary = {}
	for c: Variant in view.get("calls", []):
		if not c is Dictionary:
			continue
		var call: Dictionary = c
		if str(call.get("status", "")) == "open" and asks(call, viewer):
			want[str(call.get("id", ""))] = call
	for id: Variant in _cards.keys():
		if not want.has(id):
			_remove(str(id))
	for id: Variant in want:
		if not _cards.has(id):
			_add(want[id])


## Whether a call still waits for `actor`'s roll.
static func asks(call: Dictionary, actor: String) -> bool:
	if actor.is_empty():
		return false
	var targets: Variant = call.get("targets", [])
	if not targets is Array:
		return false
	for tv: Variant in targets:
		if tv is Dictionary and str((tv as Dictionary).get("actor", "")) == actor and not (tv as Dictionary).get("result") is Dictionary:
			return true
	return false


func card_count() -> int:
	return _cards.size()


## The card for a call (null when there's none).
func card_for(id: String) -> Control:
	var e: Dictionary = _cards.get(id, {})
	return e.get("card") as Control if not e.is_empty() else null


## As if the card's Roll were clicked.
func press(id: String) -> void:
	var card := card_for(id)
	if card != null:
		card.call(&"press_roll")


func _add(call: Dictionary) -> void:
	var id := str(call.get("id", ""))
	var card: PanelContainer = for_call(call)
	card.set(&"comfort_overrides", comfort_overrides)
	var slot := Control.new()
	slot.name = "Slot_" + id.validate_node_name()
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(card)
	_list.add_child(slot)
	_cards[id] = {"slot": slot, "card": card}
	_fit_slot(slot, card)
	card.minimum_size_changed.connect(_fit_slot.bind(slot, card))
	card.connect(&"roll_pressed", _on_card_roll)
	card.call(&"play_intro")


func _fit_slot(slot: Control, card: Control) -> void:
	if slot.has_meta(&"leaving"):
		return
	var m := card.get_combined_minimum_size()
	slot.custom_minimum_size = Vector2(WIDTH, m.y)
	card.size = Vector2(WIDTH, m.y)


func _remove(id: String) -> void:
	var e: Dictionary = _cards.get(id, {})
	_cards.erase(id)
	if e.is_empty():
		return
	var slot: Control = e["slot"]
	var card: Control = e["card"]
	slot.set_meta(&"leaving", true)
	if _reduce_motion() or not is_inside_tree():
		_list.remove_child(slot)
		slot.queue_free()
		return
	slot.clip_contents = true
	var tw := slot.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(card, "modulate:a", 0.0, 0.25)
	tw.tween_property(card, "position:y", card.position.y - 14.0, 0.25)
	tw.tween_property(slot, "custom_minimum_size:y", 0.0, 0.25).set_delay(0.15)
	tw.chain().tween_callback(slot.queue_free)


func _on_card_roll(id: String) -> void:
	roll_pressed.emit(id)
	if _seat == null or not is_instance_valid(_seat):
		return
	var r := _seat.turn_request("call_roll", {"id": id, "seed": Crypto.new().generate_random_bytes(8).hex_encode()})
	if not r.ok:
		var card := card_for(id)
		if card != null:
			card.call(&"show_problem", r.message)


static func _autoload_net() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(^"Net")
