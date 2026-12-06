class_name XpBar
extends Control
## A hero's place on the 2014 XP track, drawn: "LEVEL 3" on the left, "2,350 / 2,700 XP" on the right, and a
## gilt bar between the level's threshold and the next, with quarter ticks. The fill eases to a new value and
## the number counts up when the DM awards XP; a full bar turns bright gold with "Level up!" when the hero
## may level. Under milestone levelling it reads "Milestone" (with "Level granted" when the DM has granted
## one). Reduced motion: values jump, nothing glints.
##
##   var bar := XpBar.new()
##   bar.set_track(SheetCore.progress(link, rec))     # animates from what it showed before

## Bar height and type sizes: the sheet's header uses the full size, party cards `compact`.
var compact := false
var show_text := true

var track: Dictionary = {}
## What's drawn right now (0..1), eased toward the track's ratio.
var shown := 0.0
var _shown_xp := 0
var _sheen := -1.0  # a glint sweeping along the fill after an award (0..1), -1 when idle
## "+450 XP" rising over the bar after an award (0..1), -1 when idle; `last_gain` is the amount.
var _gain_t := -1.0
var last_gain := 0
var _tween: Tween
var _last_level := 0
var _font: Font
var _num_font: Font


func _init(compact_size: bool = false) -> void:
	compact = compact_size
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = UiTokens.banner_font()
	_num_font = UiTokens.body_font()
	custom_minimum_size = Vector2(140, 30 if compact else 40)
	resized.connect(queue_redraw)


## Shows a track (SheetCore.progress / xp_track). The first one shows at once; later ones animate.
func set_track(t: Dictionary, animate: bool = true) -> void:
	var first := track.is_empty()
	var old_xp := int(track.get("xp", 0))
	track = t.duplicate()
	tooltip_text = _tip()
	var target := float(t.get("ratio", 0.0))
	if bool(t.get("ready", false)) and String(t.get("levelling", "xp")) != "milestone":
		target = 1.0
	if first or not animate or SheetFx.reduced() or not is_inside_tree():
		_stop()
		_last_level = int(t.get("level", 1))
		shown = target
		_shown_xp = int(t.get("xp", 0))
		_sheen = -1.0
		queue_redraw()
		return
	if is_equal_approx(target, shown) and old_xp == int(t.get("xp", 0)):
		queue_redraw()
		return
	_stop()
	var gained := int(t.get("xp", 0)) > old_xp
	# A level crossed backwards (XP taken away, or a level-up resetting the bar): start from the left.
	if int(t.get("level", 1)) != int(_last_level) and target < shown:
		shown = 0.0
	_last_level = int(t.get("level", 1))
	_tween = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "shown", target, 0.9)
	_tween.tween_method(_set_shown_xp, float(old_xp), float(int(t.get("xp", 0))), 0.9)
	if gained:
		_sheen = 0.0
		last_gain = int(t.get("xp", 0)) - old_xp
		_gain_t = 0.0
		_tween.tween_property(self, "_sheen", 1.0, 1.1).set_delay(0.25)
		_tween.tween_property(self, "_gain_t", 1.0, 2.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_tween.chain().tween_callback(func() -> void:
			_sheen = -1.0
			_gain_t = -1.0)
	_tween.set_parallel(false)
	_tween.tween_callback(queue_redraw)


## True while the fill is still easing (tests check reduced motion turns this off).
func animating() -> bool:
	return _tween != null and _tween.is_valid() and _tween.is_running()


func _stop() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


func _set_shown_xp(v: float) -> void:
	_shown_xp = int(round(v))
	queue_redraw()


func _process(_delta: float) -> void:
	if animating():
		queue_redraw()


func _tip() -> String:
	if track.is_empty():
		return ""
	var lvl := int(track.get("level", 1))
	if String(track.get("levelling", "xp")) == "milestone":
		var g := int(track.get("grants", 0))
		return "Milestone levelling: the DM decides when the party levels up.%s\nXP so far: %s." % [
			("\nThe DM has granted %d level%s: open the sheet to level up." % [g, "" if g == 1 else "s"]) if g > 0 else "",
			SheetCore.grouped(int(track.get("xp", 0)))]
	if bool(track.get("max", false)):
		return "Level 20: the top of the XP table (%s XP)." % SheetCore.grouped(int(track.get("xp", 0)))
	var lines := ["%s XP. Level %d starts at %s; level %d at %s." % [SheetCore.grouped(int(track.get("xp", 0))), lvl, SheetCore.grouped(int(track.get("floor", 0))), lvl + 1, SheetCore.grouped(int(track.get("next", 0)))]]
	if bool(track.get("ready", false)):
		lines.append("Enough for level %d: level up from the sheet." % (lvl + 1))
	else:
		lines.append("%s XP to go (%d%% of the way)." % [SheetCore.grouped(int(track.get("to_next", 0))), int(round(float(track.get("ratio", 0.0)) * 100.0))])
	lines.append("XP comes from the DM's awards (2014 table).")
	var last: Dictionary = track.get("last_award", {}) if track.get("last_award") is Dictionary else {}
	if not last.is_empty():
		lines.append("Latest award: " + SheetCore.award_line(last))
	return "\n".join(lines)


func _draw() -> void:
	if track.is_empty():
		return
	var hc := SheetStyle.high_contrast()
	var milestone := String(track.get("levelling", "xp")) == "milestone"
	var ready := bool(track.get("ready", false))
	var size_txt := UiTokens.SIZE_CAPTION - (1 if compact else 0)
	var bar_h := 7.0 if compact else 9.0
	var text_h := 0.0
	if show_text:
		text_h = float(size_txt) + 6.0
		var lvl := int(track.get("level", 1))
		var left := "LEVEL %d" % lvl
		var gold := SheetStyle.gold()
		draw_string(_font, Vector2(0, size_txt), left, HORIZONTAL_ALIGNMENT_LEFT, -1, size_txt, gold)
		var right := ""
		if milestone:
			var g := int(track.get("grants", 0))
			right = "Milestone · level granted" if g > 0 else "Milestone"
		elif bool(track.get("max", false)):
			right = "%s XP · max level" % SheetCore.grouped(_shown_xp)
		elif ready:
			right = "%s XP · level %d reached" % [SheetCore.grouped(_shown_xp), int(track.get("reaches", lvl + 1))]
		else:
			right = "%s / %s XP" % [SheetCore.grouped(_shown_xp), SheetCore.grouped(int(track.get("next", 0)))]
		var col := SheetStyle.gold_bright() if ready else SheetStyle.muted()
		draw_string(_num_font, Vector2(0, size_txt), right, HORIZONTAL_ALIGNMENT_RIGHT, size.x, size_txt, col)
	var r := Rect2(0, text_h + (size.y - text_h - bar_h) * 0.5 if size.y > text_h + bar_h else text_h, size.x, bar_h)
	var radius := bar_h * 0.5
	# The track: a recessed groove with a brass lip.
	var groove := StyleBoxFlat.new()
	groove.bg_color = Color(SheetStyle.VELLUM_SUNKEN, 0.95) if not hc else Color("050507")
	groove.border_color = Color(SheetStyle.BRASS_DIM, 0.8) if not hc else Color("8c829f")
	groove.set_border_width_all(1)
	groove.set_corner_radius_all(int(radius))
	groove.anti_aliasing = true
	draw_style_box(groove, r)
	if milestone:
		# Milestone: no XP fill, a row of small diamonds; bright when a level is granted.
		var g := int(track.get("grants", 0))
		var n := 9
		for i in range(n):
			var x := r.position.x + (i + 0.5) * r.size.x / n
			Ornaments.diamond(self, Vector2(x, r.get_center().y), bar_h * 0.32, Color(SheetStyle.XP_READY, 0.9) if g > 0 else Color(SheetStyle.BRASS, 0.45))
		return
	var fill_w := clampf(shown, 0.0, 1.0) * (r.size.x - 2.0)
	if fill_w > 0.5:
		var fr := Rect2(r.position + Vector2(1, 1), Vector2(maxf(fill_w, bar_h - 2.0), r.size.y - 2.0))
		var fill := StyleBoxFlat.new()
		var base := SheetStyle.XP_READY if ready else SheetStyle.XP_FILL
		if hc:
			base = UiTokens.palette(true)["accent"]
		fill.bg_color = base
		fill.set_corner_radius_all(int(radius) - 1)
		fill.anti_aliasing = true
		if ready and not hc:
			fill.shadow_color = Color(SheetStyle.XP_READY, 0.45)
			fill.shadow_size = 6
		draw_style_box(fill, fr)
		# A highlight along the top of the fill: gilt catching the light.
		if not hc and fr.size.x > 6.0:
			draw_line(fr.position + Vector2(radius, 1.2), fr.position + Vector2(fr.size.x - radius, 1.2), Color(1, 0.95, 0.8, 0.45), 1.0, true)
		# The glint after an award.
		if _sheen >= 0.0 and _sheen <= 1.0:
			var x := fr.position.x + fr.size.x * _sheen
			for k in range(6):
				var w := 14.0 - k * 2.0
				draw_rect(Rect2(x - w * 0.5, fr.position.y, w, fr.size.y), Color(1, 0.97, 0.85, 0.07 + k * 0.03))
	# The award, rising and fading over the bar's middle.
	if _gain_t >= 0.0 and _gain_t < 1.0 and last_gain != 0:
		var gtxt := "%s%s XP" % ["+" if last_gain > 0 else "", SheetCore.grouped(last_gain)]
		var gs := UiTokens.SIZE_SMALL if compact else UiTokens.SIZE_BODY
		var gw := _num_font.get_string_size(gtxt, HORIZONTAL_ALIGNMENT_LEFT, -1, gs).x
		var gy := r.position.y - 2.0 - 10.0 * _gain_t
		var ga := clampf(1.0 - _gain_t * _gain_t, 0.0, 1.0)
		draw_string(_num_font, Vector2(size.x * 0.5 - gw * 0.5 + 1, gy + 1), gtxt, HORIZONTAL_ALIGNMENT_LEFT, -1, gs, Color(0, 0, 0, 0.6 * ga))
		draw_string(_num_font, Vector2(size.x * 0.5 - gw * 0.5, gy), gtxt, HORIZONTAL_ALIGNMENT_LEFT, -1, gs, Color(SheetStyle.gold_bright(), ga))
	# Quarter ticks, so "almost there" reads at a glance.
	for q: float in [0.25, 0.5, 0.75]:
		var tx := r.position.x + r.size.x * q
		draw_line(Vector2(tx, r.position.y + 2), Vector2(tx, r.end.y - 2), Color(0, 0, 0, 0.35), 1.0)
