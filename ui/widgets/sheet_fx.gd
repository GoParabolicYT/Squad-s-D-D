class_name SheetFx
extends RefCounted
## The sheets' subtle motion: a warm pulse on a value that just changed (on every screen showing it), cards
## rising into place when a tab opens, a gentle lift and glow under the mouse, and numbers that count to
## their new value. Every function returns the Tween it started, or null when "Reduce motion" is on (then
## the end state is set at once): tests check exactly that.

## Seconds a changed value glows.
const PULSE_TIME := 0.9
## How far a card rises as it appears, in pixels.
const RISE := 10.0


static func reduced() -> bool:
	return UiTokens.reduce_motion()


## A changed value glows warm gold and settles back. Uses self_modulate, so it never fights a container
## or another tween on modulate.
static func pulse(c: CanvasItem, strength: float = 0.55) -> Tween:
	if c == null or not is_instance_valid(c) or reduced() or not c.is_inside_tree():
		return null
	c.self_modulate = Color(1.0 + strength, 1.0 + strength * 0.75, 1.0 + strength * 0.15)
	var tw := c.create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "self_modulate", Color.WHITE, PULSE_TIME)
	return tw


## Cards fade in and rise a little, one after another (a tab opening). Each card starts moving only after
## its container has laid it out (the delay is at least a frame), and the container sorts again at the end,
## so a card never stays where a stale layout put it.
static func reveal(items: Array[Control], delay: float = 0.02, step: float = 0.05, seconds: float = 0.38) -> Tween:
	if reduced() or items.is_empty():
		for c: Control in items:
			if is_instance_valid(c):
				c.modulate.a = 1.0
		return null
	var first: Tween = null
	var at := maxf(delay, 0.02)
	for c: Control in items:
		if not is_instance_valid(c) or not c.is_inside_tree() or not c.visible:
			continue
		c.modulate.a = 0.0
		var tw := c.create_tween()
		tw.tween_interval(at)
		tw.tween_callback(_rise.bind(c, seconds))
		if first == null:
			first = tw
		at += step
	return first


static func _rise(c: Control, seconds: float) -> void:
	if not is_instance_valid(c) or not c.is_inside_tree():
		return
	var home := c.position
	c.position = home + Vector2(0, RISE)
	var tw := c.create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "modulate:a", 1.0, seconds)
	tw.tween_property(c, "position", home, seconds)
	tw.chain().tween_callback(func() -> void:
		var box := c.get_parent() as Container
		if box != null:
			box.queue_sort())


## A card answers the mouse: it lifts a hair and its edge catches the light (`hover` and `normal` are
## the card's two styleboxes). Wire it once; it follows the reduce-motion setting live.
static func hover_card(card: Control, normal: StyleBox, hover: StyleBox) -> void:
	card.mouse_filter = Control.MOUSE_FILTER_PASS
	card.add_theme_stylebox_override("panel", normal)
	card.mouse_entered.connect(func() -> void: _hover(card, hover, true))
	card.mouse_exited.connect(func() -> void:
		if not card.get_global_rect().has_point(card.get_global_mouse_position()):
			_hover(card, normal, false))


static func _hover(card: Control, box: StyleBox, inside: bool) -> void:
	if not is_instance_valid(card):
		return
	card.add_theme_stylebox_override("panel", box)
	if reduced():
		card.scale = Vector2.ONE
		return
	card.pivot_offset = card.size * 0.5
	var tw := card.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(card, "scale", Vector2.ONE * (1.012 if inside else 1.0), UiTokens.DUR)


## A number counts from `from` to `to` on a label (XP after an award). `format` gets the int.
static func count(label: Label, from: int, to: int, format: Callable = Callable(), seconds: float = 0.8) -> Tween:
	var fmt := format if format.is_valid() else func(n: int) -> String: return str(n)
	if reduced() or from == to or not label.is_inside_tree():
		label.text = String(fmt.call(to))
		return null
	label.text = String(fmt.call(from))
	var tw := label.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(v: float) -> void: label.text = String(fmt.call(int(round(v)))), float(from), float(to), seconds)
	return tw


## A soft endless glow on something waiting for you (the "Level up!" ribbon). Off with reduced motion.
static func breathe(c: CanvasItem) -> Tween:
	if reduced() or not c.is_inside_tree():
		return null
	var tw := c.create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(c, "self_modulate", Color(1.18, 1.1, 0.95), 1.2)
	tw.tween_property(c, "self_modulate", Color.WHITE, 1.2)
	return tw
