class_name TrackBar
extends Control
## A Track as a bar: the fill, faint tier bands behind it (so "Very High" has a visible place), and a tick at
## the last session's value when there's one. Hover explains the number (golden rule: every number explains
## itself).

var fraction := 0.0
var bands: Array = []           # tier starts as fractions 0..1
var before := -1.0              # the value at the last session, as a fraction (-1: none)
var color := UiTokens.ACCENT
var vague := false              # a player's vague bar: no bands, no ticks


func _init() -> void:
	custom_minimum_size = Vector2(80, 12)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_PASS


## Fills it from a track Dictionary (TrackModule); `since` is the value it had at the last session, or null.
func show_track(track: Dictionary, since: Variant = null) -> void:
	fraction = TrackMath.fraction(track)
	bands = []
	var r := TrackMath.range_of(track)
	for t: Variant in TrackMath.sorted_tiers(track.get("tiers", [])):
		var at := int((t as Dictionary)["at"])
		if r.y > r.x and at > r.x:
			bands.append(float(at - r.x) / float(r.y - r.x))
	before = TrackMath.fraction(track, since) if since != null else -1.0
	queue_redraw()


func _draw() -> void:
	var h := minf(size.y, 12.0)
	var y := (size.y - h) * 0.5
	var rect := Rect2(0, y, size.x, h)
	draw_style_box(ThemeFactory.box(UiTokens.SURFACE_SUNKEN, UiTokens.BORDER, 99, 1, 0, 0), rect)
	if not vague:
		for i in bands.size():
			var x := size.x * float(bands[i])
			draw_line(Vector2(x, y + 2), Vector2(x, y + h - 2), Color(UiTokens.BORDER_STRONG, 0.9), 1.0)
	if fraction > 0.0:
		var w := maxf(h, size.x * fraction)
		draw_style_box(ThemeFactory.box(color, Color.TRANSPARENT, 99, 0, 0, 0), Rect2(0, y, w, h))
	if before >= 0.0 and not vague and not is_equal_approx(before, fraction):
		var bx := size.x * before
		draw_line(Vector2(bx, y - 3), Vector2(bx, y + h + 3), UiTokens.TEXT, 2.0)
