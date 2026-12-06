class_name JourneySteps
extends Control
## Joining, step by step, on a gilt road: reaching the DM's PC, waiting at the door, at the table. A
## lantern travels between the stops and the one it's at pulses; if joining fails, the road turns red
## where it stopped. The Join screen moves it along as Net reports each step.

const STOPS: Array[String] = ["Reaching the DM's PC", "At the door", "At the table"]
const MARGIN := 70.0
const ROAD_Y := 20.0

var step := -1
var failed := false

var _shown := 0.0  # the lantern's place, in stops
var _time := 0.0


func _init() -> void:
	name = "Journey"
	custom_minimum_size = Vector2(0, 66)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func reset() -> void:
	step = -1
	failed = false
	_shown = 0.0
	queue_redraw()


## Moves the lantern on to stop `i` (0..2).
func reach(i: int) -> void:
	step = clampi(i, 0, STOPS.size() - 1)
	failed = false
	if UiTokens.reduce_motion():
		_shown = float(step)
	queue_redraw()


func fail() -> void:
	failed = true
	queue_redraw()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_time += delta
	_shown = move_toward(_shown, float(maxi(step, 0)), delta * 1.4)
	queue_redraw()


func _stop_x(i: int) -> float:
	return MARGIN + (size.x - MARGIN * 2.0) * i / float(STOPS.size() - 1)


func _draw() -> void:
	if size.x < MARGIN * 3.0:
		return
	var font := get_theme_font(&"font", &"Label")
	var fs := UiTokens.SIZE_SMALL
	var x0 := _stop_x(0)
	var x_end := _stop_x(STOPS.size() - 1)
	var here := lerpf(x0, x_end, _shown / float(STOPS.size() - 1))
	var lit := UiTokens.DANGER if failed else UiTokens.GOLD
	draw_line(Vector2(x0, ROAD_Y), Vector2(x_end, ROAD_Y), Color(UiTokens.GOLD_DEEP, 0.6), 2.0, true)
	if step >= 0:
		draw_line(Vector2(x0, ROAD_Y), Vector2(here, ROAD_Y), lit, 2.5, true)
	for i in range(STOPS.size()):
		var at := Vector2(_stop_x(i), ROAD_Y)
		var reached := step >= i and _shown >= i - 0.05
		var current := i == step
		if current and not failed and not UiTokens.reduce_motion():
			var pulse := 0.5 + 0.5 * sin(_time * 4.0)
			draw_arc(at, 11.0 + pulse * 4.0, 0.0, TAU, 32, Color(UiTokens.GOLD_BRIGHT, 0.5 * (1.0 - pulse)), 1.5, true)
		draw_circle(at, 7.0, Color(UiTokens.LEATHER, 1.0), true, -1.0, true)
		draw_arc(at, 7.0, 0.0, TAU, 24, lit if reached else Color(UiTokens.GOLD_DEEP, 0.9), 1.5, true)
		if reached:
			draw_circle(at, 3.5, (UiTokens.DANGER if failed and current else UiTokens.GOLD_BRIGHT), true, -1.0, true)
		var words := STOPS[i]
		var w := font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var color := UiTokens.TEXT if reached else UiTokens.TEXT_FAINT
		draw_string(font, Vector2(at.x - w * 0.5, ROAD_Y + 34.0), words, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)
	if step >= 0:
		# The lantern on the road: a warm glow and a gem.
		var lamp := Vector2(here, ROAD_Y)
		for k in range(4):
			draw_circle(lamp, 14.0 - k * 3.0, Color(UiTokens.ACCENT, 0.06 + k * 0.05), true, -1.0, true)
		Ornaments.diamond(self, lamp, 5.0, UiTokens.DANGER if failed else UiTokens.GOLD_BRIGHT)
