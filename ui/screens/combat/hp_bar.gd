class_name HpBar
extends Control
## A thin hit-point bar for the initiative order: the fill in the HP colour (green, amber below half, red at
## 0), temporary HP as a pale blue cap after it. It animates from what the viewer last saw: a hit drops the
## fill at once and drains a red "just lost" trail after it; healing grows the fill. Shown only where the
## viewer may see the numbers (the firewall: a monster with hidden HP gets no bar).
##   var bar := HpBar.new()
##   bar.show_hp({"cur": 9, "max": 22, "temp": 0}, 0.8)   # last seen at 80 %

const HEIGHT := 6
const LOSS := Color("e2735f")
const GAIN := Color("86c48f")
const TEMP := Color("a9c9ea")

var fill := 1.0  # the HP shown, 0..1
var trail := 1.0  # the trail behind it (the loss draining away, or the gain about to fill)
var temp := 0.0
var colour := UiTokens.SUCCESS
var _target := 1.0
var _boxes := {}


func _init() -> void:
	custom_minimum_size = Vector2(0, HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## `hp`: {cur, max, temp}. `before`: the fraction the viewer saw last (negative: none, so no animation).
func show_hp(hp: Dictionary, before: float) -> void:
	var mx := maxi(1, int(hp.get("max", 1)))
	_target = clampf(float(int(hp.get("cur", 0))) / float(mx), 0.0, 1.0)
	temp = clampf(float(int(hp.get("temp", 0))) / float(mx), 0.0, 1.0)
	colour = CombatUi.hp_color(hp)
	if before < 0.0 or is_equal_approx(before, _target) or UiTokens.reduce_motion():
		fill = _target
		trail = _target
	elif _target < before:
		fill = _target
		trail = before
	else:
		fill = before
		trail = _target
	queue_redraw()


## The fraction it ends at (for the next refresh's `before`).
func target() -> float:
	return _target


func _ready() -> void:
	if is_equal_approx(fill, trail):
		return
	var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if trail > fill:
		if fill < _target:  # healing: the fill grows into the trail
			tw.tween_method(_set_fill, fill, _target, 0.45)
		else:  # a hit: the trail drains after a beat
			tw.tween_interval(0.25)
			tw.tween_method(_set_trail, trail, _target, 0.6)


func _set_fill(v: float) -> void:
	fill = v
	queue_redraw()


func _set_trail(v: float) -> void:
	trail = v
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := minf(size.y, float(HEIGHT))
	var y := (size.y - h) * 0.5
	draw_style_box(_box(UiTokens.SURFACE_SUNKEN.darkened(0.2)), Rect2(0, y, w, h))
	if trail > fill:
		var c := GAIN if fill < _target else LOSS
		draw_style_box(_box(Color(c, 0.7)), Rect2(0, y, w * trail, h))
	if fill > 0.0:
		draw_style_box(_box(colour), Rect2(0, y, maxf(w * fill, h), h))
	if temp > 0.0:
		var x := w * maxf(fill, trail)
		draw_style_box(_box(TEMP), Rect2(minf(x, w - 2.0), y, maxf(minf(w * temp, w - x), 2.0), h))


func _box(c: Color) -> StyleBoxFlat:
	var key := c.to_html()
	if not _boxes.has(key):
		var sb := StyleBoxFlat.new()
		sb.bg_color = c
		sb.set_corner_radius_all(3)
		_boxes[key] = sb
	return _boxes[key] as StyleBoxFlat
