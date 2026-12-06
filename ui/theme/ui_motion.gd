class_name UiMotion
extends RefCounted
## Small motions the menus share: rows fading in one after another, a panel settling into place, and a
## call-to-action that breathes while it's ready. Alpha, scale and modulate only, so containers keep
## their layout. Reduced motion turns them all off.

const BREATH_META := &"_ui_breath"


## Fades `items` in one after another.
static func stagger(items: Array, delay: float = 0.05, step: float = 0.045, seconds: float = 0.3) -> void:
	if UiTokens.reduce_motion():
		return
	var at := delay
	for item: Variant in items:
		var c := item as Control
		if c == null or not c.visible:
			continue
		c.modulate.a = 0.0
		var tw := c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_interval(at)
		tw.tween_property(c, "modulate:a", 1.0, seconds)
		at += step


## A panel settles in: from a little small and transparent to its place.
static func settle(panel: Control, seconds: float = 0.45) -> void:
	if UiTokens.reduce_motion():
		return
	panel.pivot_offset = panel.size * 0.5
	panel.scale = Vector2.ONE * 0.965
	panel.modulate.a = 0.0
	var tw := panel.create_tween().set_parallel().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(panel, "scale", Vector2.ONE, seconds)
	tw.tween_property(panel, "modulate:a", 1.0, seconds * 0.7)


## A slow golden breath on a button that's ready to press; `on` false stops it.
static func breathe(c: CanvasItem, on: bool) -> void:
	if c.has_meta(BREATH_META):
		var old := c.get_meta(BREATH_META) as Tween
		if old != null and old.is_valid():
			old.kill()
		c.remove_meta(BREATH_META)
		c.modulate = Color.WHITE
	if not on or UiTokens.reduce_motion() or not c.is_inside_tree():
		return
	var tw := c.create_tween().set_loops().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(c, "modulate", Color(1.14, 1.08, 0.96), 1.1)
	tw.tween_property(c, "modulate", Color.WHITE, 1.1)
	c.set_meta(BREATH_META, tw)
