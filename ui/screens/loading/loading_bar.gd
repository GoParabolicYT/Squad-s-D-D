class_name LoadingBar
extends Control
## The slim gilt progress bar of the travelling loading screen (SceneLoadingScreen). Known progress fills it
## with a soft glowing head; unknown progress (`indeterminate`) sends a shimmer along the track instead.
## `still` (reduced motion) drops the shimmer and the sheen: unknown progress is then a calm, half-lit
## track. The screen sets `value` and `phase` every frame; this only draws.

const HEIGHT := 6.0

var value := 0.0          ## 0 to 1
var indeterminate := true
var phase := 0.0          ## 0 to 1: where the shimmer is
var still := false
var high_contrast := false

var _track := StyleBoxFlat.new()
var _fill := StyleBoxFlat.new()


func _init() -> void:
	custom_minimum_size = Vector2(120.0, HEIGHT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for sb: StyleBoxFlat in [_track, _fill]:
		sb.set_corner_radius_all(int(HEIGHT))
		sb.anti_aliasing = true
	_track.set_border_width_all(1)
	resized.connect(queue_redraw)


func _draw() -> void:
	var w := size.x
	var h := minf(size.y, HEIGHT)
	if w <= 2.0:
		return
	var r := Rect2(0.0, (size.y - h) * 0.5, w, h)
	_track.bg_color = Color(0.0, 0.0, 0.0, 0.55 if high_contrast else 0.42)
	_track.border_color = Color(UiTokens.GOLD_DEEP, 0.95 if high_contrast else 0.7)
	draw_style_box(_track, r)
	var gold := UiTokens.GOLD_BRIGHT if high_contrast else UiTokens.GOLD
	if indeterminate:
		if still:
			_fill.bg_color = Color(gold, 0.32)
			draw_style_box(_fill, r.grow(-1.0))
			return
		var band := w * 0.3
		var x := lerpf(-band, w, phase)
		_soft_band(Rect2(x, r.position.y + 1.0, band, h - 2.0), Color(gold, 0.95), r)
		return
	var fw := clampf(value, 0.0, 1.0) * w
	if fw < 1.0:
		return
	var fill_rect := Rect2(r.position, Vector2(maxf(fw, h), h))
	_fill.bg_color = gold
	draw_style_box(_fill, fill_rect)
	# A darker start and a bright, glowing head, so the fill reads as lantern light moving along.
	_soft_band(Rect2(r.position.x, r.position.y, fill_rect.size.x * 0.6, h), Color(UiTokens.GOLD_DEEP, 0.55), r, true)
	var head := Vector2(fill_rect.end.x - h * 0.5, r.get_center().y)
	draw_circle(head, h * 1.6, Color(UiTokens.GOLD_BRIGHT, 0.10), true, -1.0, true)
	draw_circle(head, h * 0.9, Color(UiTokens.GOLD_BRIGHT, 0.35), true, -1.0, true)
	if not still:
		var sheen := fill_rect.size.x * 0.25
		_soft_band(Rect2(lerpf(-sheen, fill_rect.size.x, phase), r.position.y + 1.0, sheen, h - 2.0), Color(1.0, 0.97, 0.88, 0.35), fill_rect)


## A horizontal band that fades in and out at its ends (or, with `fade_out_only`, fades from `color` to
## nothing), cut to `inside` so it never leaves the track.
func _soft_band(band: Rect2, color: Color, inside: Rect2, fade_out_only: bool = false) -> void:
	var a := maxf(band.position.x, inside.position.x + 1.0)
	var b := minf(band.end.x, inside.end.x - 1.0)
	if b - a < 1.0:
		return
	var y0 := band.position.y
	var y1 := band.end.y
	var mid := band.position.x + band.size.x * 0.5
	var clear := Color(color, 0.0)
	if fade_out_only:
		_quad(a, b, y0, y1, color.lerp(clear, inverse_lerp(band.position.x, band.end.x, a)), color.lerp(clear, inverse_lerp(band.position.x, band.end.x, b)))
		return
	# Left half rises, right half falls; each half is cut to [a, b].
	var la := a
	var lb := minf(b, mid)
	if lb - la > 0.5:
		_quad(la, lb, y0, y1, clear.lerp(color, inverse_lerp(band.position.x, mid, la)), clear.lerp(color, inverse_lerp(band.position.x, mid, lb)))
	var ra := maxf(a, mid)
	var rb := b
	if rb - ra > 0.5:
		_quad(ra, rb, y0, y1, color.lerp(clear, inverse_lerp(mid, band.end.x, ra)), color.lerp(clear, inverse_lerp(mid, band.end.x, rb)))


func _quad(x0: float, x1: float, y0: float, y1: float, left: Color, right: Color) -> void:
	draw_polygon(PackedVector2Array([Vector2(x0, y0), Vector2(x1, y0), Vector2(x1, y1), Vector2(x0, y1)]),
		PackedColorArray([left, right, right, left]))
