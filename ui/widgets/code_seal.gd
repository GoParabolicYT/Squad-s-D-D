class_name CodeSeal
extends Control
## The join code's seal, beside the code box: a small rune circle whose four quarters light up as each
## group of the code is typed. Complete and correct, it flares gold and turns faster; a typo turns it
## red with a shake. The Join screen calls `show_code` whenever the box changes.

enum Look { EMPTY, TYPING, VALID, INVALID }  # the same order as JoinScreen.State

var look := Look.EMPTY
var progress := 0.0  # 0..1, as drawn (eases toward the code's length)

var _target := 0.0
var _turn := 0.0
var _flare := 0.0
var _red := 0.0


func _init() -> void:
	name = "Seal"
	custom_minimum_size = Vector2(76, 76)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## `state` is a JoinScreen.State; `fraction` how much of the code is typed.
func show_code(state: int, fraction: float) -> void:
	var was := look
	look = state as Look
	_target = clampf(fraction, 0.0, 1.0)
	if look == Look.VALID and was != Look.VALID:
		_flare = 1.0
		UiFeedback.play_if_input(&"ui.success")
	elif look == Look.INVALID and was != Look.INVALID:
		UiFeedback.play_if_input(&"ui.error")
		UiFeedback.wobble(self)
	if UiTokens.reduce_motion():
		progress = _target
		_flare = 0.0
		_red = 1.0 if look == Look.INVALID else 0.0
	queue_redraw()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	progress = move_toward(progress, _target, delta * 2.5)
	_flare = maxf(0.0, _flare - delta * 1.1)
	_red = move_toward(_red, 1.0 if look == Look.INVALID else 0.0, delta * 3.0)
	if not UiTokens.reduce_motion():
		_turn += delta * (0.5 if look == Look.VALID else 0.1)
	queue_redraw()


func _draw() -> void:
	var c := size * 0.5
	var r := minf(size.x, size.y) * 0.5 - 5.0
	if r <= 4.0:
		return
	var lit := 1.0 if look == Look.VALID else progress * 0.6
	var tone := UiTokens.GOLD.lerp(UiTokens.DANGER, _red)
	draw_circle(c, r + 3.0, Color(UiTokens.LEATHER, 0.95), true, -1.0, true)
	draw_arc(c, r + 3.0, 0.0, TAU, 64, Color(tone, 0.5), 1.0, true)
	Ornaments.rune_circle(self, c, r * 0.86, Color(tone, 0.3 + 0.5 * lit), _turn)
	# Four quarters, one per group of the code.
	for q in range(4):
		var fill := clampf(progress * 4.0 - q, 0.0, 1.0)
		if fill <= 0.0:
			continue
		var start := -PI * 0.5 + q * TAU / 4.0 + 0.07
		var bright := UiTokens.GOLD_BRIGHT.lerp(UiTokens.DANGER, _red)
		draw_arc(c, r + 3.0, start, start + (TAU / 4.0 - 0.14) * fill, 24, bright, 3.0, true)
	# The heart: a keyhole until the code is whole, then a lit d20.
	if look == Look.VALID:
		draw_circle(c, r * 0.5, Color(UiTokens.GOLD, 0.12 + 0.25 * _flare), true, -1.0, true)
		Ornaments.d20(self, c, r * 0.36, UiTokens.GOLD_BRIGHT, 1.6, Color(UiTokens.GOLD, 0.25))
	else:
		var k := Color(tone, 0.45 + 0.3 * progress)
		draw_circle(c - Vector2(0, r * 0.12), r * 0.13, k, true, -1.0, true)
		draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.07, -r * 0.04), c + Vector2(r * 0.07, -r * 0.04), c + Vector2(r * 0.12, r * 0.28), c + Vector2(-r * 0.12, r * 0.28)]), k)
	if _flare > 0.0:
		var grow := 1.0 - _flare
		draw_arc(c, (r + 3.0) * (1.0 + grow * 0.7), 0.0, TAU, 64, Color(UiTokens.GOLD_BRIGHT, _flare * 0.8), 2.0 + 2.0 * _flare, true)
		draw_arc(c, (r + 3.0) * (1.0 + grow * 0.35), 0.0, TAU, 64, Color(UiTokens.GOLD, _flare * 0.5), 1.0, true)
