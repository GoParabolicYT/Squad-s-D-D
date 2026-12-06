class_name SheetHpBar
extends Control
## Hit points as a bar: current HP (green, amber under half, red under a quarter), temporary HP as a blue
## segment after it, and the HP just lost as a pale "ghost" that drains away a moment later. Damage flashes
## the bar red; healing sweeps a shimmer along it. The first value shows at once; later ones ease. Reduced
## motion: no ghost, no flash, no shimmer, the bar jumps.
##
##   var bar := SheetHpBar.new()
##   bar.set_hp(18, 24, 5)

var current := 0
var maximum := 1
var temp := 0
## What's drawn (fractions of the bar's scale), eased toward the values.
var shown := 0.0
var ghost := 0.0
var flash := 0.0
var shimmer := -1.0
var _has_value := false
var _tween: Tween
var thickness := 10.0


func _init(bar_height: float = 10.0) -> void:
	thickness = bar_height
	custom_minimum_size = Vector2(60, bar_height)
	mouse_filter = Control.MOUSE_FILTER_PASS
	resized.connect(queue_redraw)


## The bar's scale: the maximum, or more when temporary HP would run off the end.
func _scale() -> float:
	return float(maxi(1, maxi(maximum, current + temp)))


func set_hp(cur: int, mx: int, tmp: int = 0) -> void:
	var before := current
	var first := not _has_value
	current = maxi(0, cur)
	maximum = maxi(1, mx)
	temp = maxi(0, tmp)
	_has_value = true
	var target := float(current) / _scale()
	if first or SheetFx.reduced() or not is_inside_tree():
		_stop()
		shown = target
		ghost = target
		flash = 0.0
		shimmer = -1.0
		queue_redraw()
		return
	_stop()
	_tween = create_tween().set_parallel()
	if current < before:
		# Damage: the bar drops at once, the lost part lingers pale and drains, and the bar flashes red.
		ghost = maxf(ghost, shown)
		shown = target
		flash = 1.0
		_tween.tween_property(self, "flash", 0.0, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_tween.tween_property(self, "ghost", target, 0.55).set_delay(0.35).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	elif current > before:
		# Healing: the bar grows, and a shimmer runs along it.
		ghost = target
		shimmer = 0.0
		_tween.tween_property(self, "shown", target, 0.5).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_tween.tween_property(self, "shimmer", 1.15, 0.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_tween.chain().tween_callback(func() -> void: shimmer = -1.0)
	else:
		_tween.tween_property(self, "shown", target, 0.3).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		ghost = target


## True while anything is still moving (tests check reduced motion turns this off).
func animating() -> bool:
	return _tween != null and _tween.is_valid() and _tween.is_running()


func _stop() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


func _process(_delta: float) -> void:
	if animating():
		queue_redraw()


func _draw() -> void:
	var hc := SheetStyle.high_contrast()
	var r := Rect2(Vector2(0, (size.y - thickness) * 0.5), Vector2(size.x, thickness))
	var radius := int(thickness * 0.5)
	var groove := StyleBoxFlat.new()
	groove.bg_color = Color(SheetStyle.VELLUM_SUNKEN, 0.95) if not hc else Color("050507")
	groove.border_color = Color(SheetStyle.BRASS_DIM, 0.8) if not hc else Color("8c829f")
	groove.set_border_width_all(1)
	groove.set_corner_radius_all(radius)
	groove.anti_aliasing = true
	draw_style_box(groove, r)
	var inner := r.grow(-1.0)
	var ratio := float(current) / float(maximum)
	var col := SheetStyle.hp_color(ratio)
	# The ghost: HP just lost, pale, draining toward the bar.
	if ghost > shown + 0.002:
		_seg(Rect2(inner.position, Vector2(inner.size.x * ghost, inner.size.y)), Color(1.0, 0.86, 0.78, 0.55), radius - 1)
	if shown > 0.0:
		var fr := Rect2(inner.position, Vector2(maxf(inner.size.x * shown, thickness - 2.0), inner.size.y))
		_seg(fr, col, radius - 1)
		if not hc and fr.size.x > 6.0:
			draw_line(fr.position + Vector2(radius, 1.2), Vector2(fr.end.x - radius, fr.position.y + 1.2), Color(1, 1, 1, 0.28), 1.0, true)
		if shimmer >= 0.0:
			var x := fr.position.x + fr.size.x * shimmer
			for k in range(7):
				var w := 22.0 - k * 3.0
				var band := Rect2(x - w * 0.5, fr.position.y, w, fr.size.y).intersection(fr)
				if band.size.x > 0.0:
					draw_rect(band, Color(1, 1, 0.92, 0.06 + k * 0.035))
	# Temporary HP: a blue segment after current HP.
	if temp > 0:
		var x0 := inner.position.x + inner.size.x * (float(current) / _scale())
		var w := inner.size.x * (float(temp) / _scale())
		_seg(Rect2(x0, inner.position.y, w, inner.size.y), SheetStyle.HP_TEMP if not hc else UiTokens.palette(true)["info"], radius - 1)
	if flash > 0.0:
		var f := StyleBoxFlat.new()
		f.bg_color = Color(1.0, 0.25, 0.15, 0.45 * flash)
		f.set_corner_radius_all(radius)
		f.shadow_color = Color(1.0, 0.2, 0.1, 0.35 * flash)
		f.shadow_size = int(8 * flash)
		f.anti_aliasing = true
		draw_style_box(f, r)


func _seg(rect: Rect2, color: Color, radius: int) -> void:
	if rect.size.x <= 0.0:
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(maxi(0, mini(radius, int(rect.size.x * 0.5))))
	sb.anti_aliasing = true
	draw_style_box(sb, rect)
