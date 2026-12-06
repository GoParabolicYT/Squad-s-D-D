class_name HelpSpotlight
extends Control
## "Show me": a soft gold ring that breathes around a control for a few seconds, with a small label saying
## what it is. Never takes the mouse, so the control under it still works. Follows the control if it moves.
##
##   HelpSpotlight.ring(target, "Sheet", parent)   # parent: a full-window Control on a top layer

const SECONDS := 6.0
const PAD := 6.0

var target: Control
var caption := ""
var _t := 0.0
var _label: PanelContainer


func _init(on: Control = null, text: String = "") -> void:
	target = on
	caption = text
	name = "Spotlight"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## Rings `on` under `parent` (removing any earlier ring there). Returns the ring.
static func ring(on: Control, text: String, parent: Control) -> Control:
	for old: Node in parent.get_children():
		if String(old.name).begins_with("Spotlight"):
			old.queue_free()
	var s := HelpSpotlight.new(on, text)
	parent.add_child(s)
	return s


func _ready() -> void:
	if caption.is_empty():
		return
	_label = PanelContainer.new()
	_label.theme_type_variation = &"Toast"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = caption
	l.add_theme_color_override(&"font_color", UiTokens.GOLD_BRIGHT)
	_label.add_child(l)
	add_child(_label)


func _process(delta: float) -> void:
	_t += delta
	if _t > SECONDS or target == null or not is_instance_valid(target) or not target.is_visible_in_tree():
		queue_free()
		return
	if _label != null:
		var r := _rect()
		var below := Vector2(r.position.x, r.end.y + PAD)
		if below.y + _label.size.y > size.y:
			below.y = r.position.y - PAD - _label.size.y
		_label.position = Vector2(clampf(below.x, 8.0, maxf(8.0, size.x - _label.size.x - 8.0)), below.y)
		_label.modulate.a = _fade()
	queue_redraw()


func _rect() -> Rect2:
	var r := target.get_global_rect()
	return Rect2(r.position - Vector2(PAD, PAD), r.size + Vector2(PAD, PAD) * 2.0)


func _fade() -> float:
	return clampf(minf(_t / 0.25, (SECONDS - _t) / 0.8), 0.0, 1.0)


func _draw() -> void:
	if target == null or not is_instance_valid(target):
		return
	var r := _rect()
	var pulse := 0.5 + 0.5 * sin(_t * TAU / 1.4) if not UiTokens.reduce_motion() else 1.0
	var a := _fade()
	# A dim veil round the target, so the eye goes straight to it.
	var veil := Color(0, 0, 0, 0.28 * a)
	draw_rect(Rect2(0, 0, size.x, r.position.y), veil)
	draw_rect(Rect2(0, r.end.y, size.x, size.y - r.end.y), veil)
	draw_rect(Rect2(0, r.position.y, r.position.x, r.size.y), veil)
	draw_rect(Rect2(r.end.x, r.position.y, size.x - r.end.x, r.size.y), veil)
	for i in 3:
		var grow := float(i) * 3.0 + pulse * 3.0
		var c := Color(UiTokens.GOLD_BRIGHT, (0.9 - i * 0.28) * a)
		draw_rect(r.grow(grow), c, false, 2.0 if i == 0 else 1.0, true)
