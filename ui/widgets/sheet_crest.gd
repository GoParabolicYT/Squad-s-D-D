class_name SheetCrest
extends Control
## A hero's portrait in a brass frame: the party's painted portrait (by lobby seat), a rendered portrait
## (user://portraits), or a painted crest in the hero's colour with their initial over a faint d20. Optional
## ring: the HP fraction as an arc around the frame (party cards), and a level badge in the corner.

var hero_color := UiTokens.GOLD
var initial := "?"
var texture: Texture2D = null
var level := 0
var hp_ratio := -1.0
var round_frame := false
var _font: Font


func _init(px: int = 88, round_shape: bool = false) -> void:
	custom_minimum_size = Vector2(px, px)
	round_frame = round_shape
	mouse_filter = Control.MOUSE_FILTER_PASS
	_font = UiTokens.heading_font()
	resized.connect(queue_redraw)


## Reads the record: seat portrait, rendered portrait, or crest.
func set_record(rec: Dictionary, show_level: bool = true) -> void:
	hero_color = SheetCore.hero_color(rec)
	var n := String(CharacterData.read(rec, "sheet/name", "")).strip_edges()
	initial = n.left(1).to_upper() if not n.is_empty() else "?"
	level = CharacterData.total_level(rec.get("sheet", {})) if show_level else 0
	texture = _portrait_of(rec)
	queue_redraw()


static func _portrait_of(rec: Dictionary) -> Texture2D:
	var seat := String(CharacterData.read(rec, "meta/seat", CharacterData.read(rec, "meta/appearance/model", "")))
	if not seat.is_empty():
		var path := SheetCore.PORTRAITS + seat + ".webp"
		if ResourceLoader.exists(path):
			return load(path) as Texture2D
	var file := String(CharacterData.read(rec, "meta/appearance/portrait", ""))
	if file.begins_with("user://") and FileAccess.file_exists(file):
		var img := Image.load_from_file(file)
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


func _draw() -> void:
	var hc := SheetStyle.high_contrast()
	var s := minf(size.x, size.y)
	var r := Rect2((size - Vector2(s, s)) * 0.5, Vector2(s, s))
	var c := r.get_center()
	var brass := SheetStyle.BRASS if not hc else Color.WHITE
	if round_frame:
		draw_circle(c, s * 0.5, Color(0, 0, 0, 0.35))
		draw_circle(c, s * 0.5 - 1.0, brass.darkened(0.35))
		draw_circle(c, s * 0.5 - 3.0, Color(UiTokens.LEATHER, 1.0))
		_inner_round(c, s * 0.5 - 5.0)
		draw_arc(c, s * 0.5 - 2.0, 0.0, TAU, 96, brass, 1.6, true)
		if hp_ratio >= 0.0:
			draw_arc(c, s * 0.5 + 3.0, 0.0, TAU, 96, Color(0, 0, 0, 0.45), 4.0, true)
			var col := SheetStyle.hp_color(hp_ratio)
			draw_arc(c, s * 0.5 + 3.0, -PI / 2.0, -PI / 2.0 + TAU * clampf(hp_ratio, 0.0, 1.0), 96, col, 3.0, true)
	else:
		var frame := StyleBoxFlat.new()
		frame.bg_color = UiTokens.LEATHER
		frame.border_color = brass
		frame.set_border_width_all(2)
		frame.set_corner_radius_all(int(s * 0.1))
		frame.shadow_color = Color(0, 0, 0, 0.45)
		frame.shadow_size = 8
		frame.shadow_offset = Vector2(0, 3)
		frame.anti_aliasing = true
		draw_style_box(frame, r)
		var inner := r.grow(-4.0)
		if texture != null:
			var ts := texture.get_size()
			# Faces sit high in a portrait: take a square from near the top.
			var side := minf(ts.x, ts.y)
			var src := Rect2((ts.x - side) * 0.5, minf(ts.y - side, ts.y * 0.06), side, side)
			draw_texture_rect_region(texture, inner, src)
			# A soft dark edge so the painting sits inside the frame.
			for k in range(4):
				draw_rect(inner.grow(-k), Color(0, 0, 0, 0.18 - k * 0.04), false, 1.0)
		else:
			_crest(inner)
		draw_rect(inner.grow(1.0), Color(brass, 0.45), false, 1.0, true)
		if not hc:
			for corner: Vector2 in [r.position, Vector2(r.end.x, r.position.y), Vector2(r.position.x, r.end.y), r.end]:
				var inward := (c - corner).normalized() * 6.0
				SheetStyle.rivet(self, corner + inward, 2.4)
	if level > 0:
		var badge_r := maxf(10.0, s * 0.15)
		var at := r.end - Vector2(badge_r * 0.75, badge_r * 0.75)
		draw_circle(at, badge_r + 1.5, Color(0, 0, 0, 0.5))
		draw_circle(at, badge_r, UiTokens.LEATHER_RAISED if not hc else Color.BLACK)
		draw_arc(at, badge_r, 0.0, TAU, 48, brass, 1.5, true)
		var fs := int(badge_r * 1.05)
		var txt := str(level)
		var w := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(_font, at + Vector2(-w * 0.5, fs * 0.36), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SheetStyle.gold_bright())


func _inner_round(c: Vector2, radius: float) -> void:
	draw_circle(c, radius, hero_color.darkened(0.55))
	draw_circle(c - Vector2(0, radius * 0.25), radius * 0.75, Color(hero_color.darkened(0.35), 0.5))
	Ornaments.d20(self, c, radius * 0.78, Color(hero_color.lightened(0.2), 0.22), 1.0)
	var fs := int(radius * 1.05)
	var w := _font.get_string_size(initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(_font, c + Vector2(-w * 0.5, fs * 0.36), initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, hero_color.lightened(0.45))


func _crest(rect: Rect2) -> void:
	var c := rect.get_center()
	# A soft field of the hero's colour, lit from above.
	var steps := 10
	for i in range(steps):
		var t := float(i) / steps
		draw_rect(Rect2(rect.position.x, rect.position.y + rect.size.y * t, rect.size.x, rect.size.y / steps + 1.0), hero_color.darkened(0.42 + t * 0.3))
	Ornaments.rune_circle(self, c, rect.size.x * 0.44, Color(hero_color.lightened(0.3), 0.22))
	Ornaments.d20(self, c, rect.size.x * 0.33, Color(hero_color.lightened(0.35), 0.35), 1.2)
	var fs := int(rect.size.y * 0.46)
	var w := _font.get_string_size(initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(_font, c + Vector2(-w * 0.5 + 1.0, fs * 0.36 + 1.5), initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0, 0, 0, 0.5))
	draw_string(_font, c + Vector2(-w * 0.5, fs * 0.36), initial, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, hero_color.lightened(0.55))
