class_name MenuItemButton
extends Button
## A quiet menu entry (main menu, pause menu): parchment text that turns gold on hover or focus, while a
## gilt rule sweeps in underneath and a small gem slides in on the left. Optional caption on the right
## (a shortcut such as "Esc").

var caption := ""
var _glint := 0.0  # 0 = resting, 1 = fully lit
var _tween: Tween


func _init(text_value: String = "", caption_value: String = "") -> void:
	text = text_value
	caption = caption_value
	theme_type_variation = &"MenuItem"
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	custom_minimum_size.y = UiTokens.TARGET_MIN
	focus_mode = Control.FOCUS_ALL
	mouse_entered.connect(_light.bind(true))
	mouse_exited.connect(_light.bind(false))
	focus_entered.connect(_light.bind(true))
	focus_exited.connect(_light.bind(false))


func _light(on: bool) -> void:
	if disabled:
		return
	var lit := on or has_focus() or is_hovered()
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var t := UiTokens.dur(0.28 if lit else 0.18)
	if t <= 0.0:
		_set_glint(1.0 if lit else 0.0)
		return
	_tween = UiTokens.tween(self)
	_tween.tween_method(_set_glint, _glint, 1.0 if lit else 0.0, t)


func _set_glint(v: float) -> void:
	_glint = v
	queue_redraw()


func _draw() -> void:
	var gold := UiTokens.GOLD
	var y := size.y - 6.0
	var left := 22.0
	var width := (size.x - left - 8.0) * _glint
	if width > 1.0:
		var steps := 16
		for i in range(steps):
			var t0 := float(i) / steps
			var t1 := float(i + 1) / steps
			draw_line(Vector2(left + width * t0, y), Vector2(left + width * t1, y), Color(gold, 0.85 * (1.0 - t0 * 0.85) * _glint), 1.2, true)
	if _glint > 0.01:
		var at := Vector2(8.0 + 4.0 * _glint, size.y * 0.5)
		Ornaments.diamond(self, at, 4.0 * _glint, Color(UiTokens.GOLD_BRIGHT, _glint))
	if not caption.is_empty():
		var font := get_theme_font(&"font", &"Label")
		var fs := UiTokens.SIZE_CAPTION
		var w := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, Vector2(size.x - w - 10.0, size.y * 0.5 + fs * 0.35), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(UiTokens.TEXT_FAINT, 0.9))
