class_name IconPainter
extends RefCounted
## Paints the theme's small icons (toggle switches, check boxes, slider grabbers, the drop-down arrow) in
## code from signed-distance shapes, so they are anti-aliased and stay sharp at 200 % interface size: each
## is drawn at 2x and shown at 1x through a size override. No image files to keep in sync with the palette.

const SS := 2  # supersampling: pixels drawn per pixel shown


## A pill-shaped switch with a round knob: gold when on.
static func toggle(on: bool, disabled: bool, p: Dictionary[String, Color]) -> ImageTexture:
	var w := 46
	var h := 26
	var track := Color(p["gold"], 0.92) if on else p["surface_sunken"]
	var edge := p["gold_bright"] if on else p["border_strong"]
	var knob := p["on_accent"].lerp(Color("2b2013"), 0.3) if on else p["text_muted"]
	if disabled:
		track = Color(track, track.a * 0.4)
		edge = Color(edge, edge.a * 0.4)
		knob = Color(knob, 0.45)
	var r := h * 0.5
	var knob_x := w - r if on else r
	return _paint(w, h, func(x: float, y: float) -> Color:
		var d_track := _sd_capsule(x, y, r, r, w - r, r, r - 1.0)
		var c := _over(Color.TRANSPARENT, track, _cover(d_track))
		c = _over(c, edge, _cover(absf(d_track) - 0.6))
		var d_knob := Vector2(x - knob_x, y - r).length() - (r - 4.5)
		c = _over(c, Color(0, 0, 0, 0.35), _cover(d_knob - 1.2) * 0.6)  # soft shadow under the knob
		return _over(c, knob, _cover(d_knob)))


## A rounded check box; ticked shows a gold box with a dark tick.
static func check(ticked: bool, disabled: bool, p: Dictionary[String, Color]) -> ImageTexture:
	var s := 22
	var fill := p["gold"] if ticked else p["surface_sunken"]
	var edge := p["gold_bright"] if ticked else p["border_strong"]
	var mark := p["on_accent"]
	if disabled:
		fill = Color(fill, 0.4)
		edge = Color(edge, 0.4)
	return _paint(s, s, func(x: float, y: float) -> Color:
		var d := _sd_round_box(x - s * 0.5, y - s * 0.5, s * 0.5 - 1.5, s * 0.5 - 1.5, 4.0)
		var c := _over(Color.TRANSPARENT, fill, _cover(d))
		c = _over(c, edge, _cover(absf(d) - 0.7))
		if ticked:
			var t := minf(_sd_segment(x, y, 6.0, 11.5, 9.5, 15.0), _sd_segment(x, y, 9.5, 15.0, 16.0, 7.0)) - 1.4
			c = _over(c, mark, _cover(t))
		return c)


## A gilt diamond for slider grabbers, with a dark jewel in the middle.
static func grabber(highlight: bool, p: Dictionary[String, Color]) -> ImageTexture:
	var s := 22
	var gold := p["gold_bright"] if highlight else p["gold"]
	return _paint(s, s, func(x: float, y: float) -> Color:
		var cx := x - s * 0.5
		var cy := y - s * 0.5
		var d := (absf(cx) + absf(cy)) * 0.7071 - 6.5
		var c := _over(Color.TRANSPARENT, Color(0, 0, 0, 0.45), _cover(d - 1.5) * 0.7)
		c = _over(c, gold, _cover(d))
		var jewel := (absf(cx) + absf(cy)) * 0.7071 - 2.6
		return _over(c, p["leather"], _cover(jewel)))


## A small downward chevron for drop-downs.
static func chevron(p: Dictionary[String, Color]) -> ImageTexture:
	var w := 14
	var h := 10
	var col := p["gold"]
	return _paint(w, h, func(x: float, y: float) -> Color:
		var d := minf(_sd_segment(x, y, 2.5, 3.0, 7.0, 7.0), _sd_segment(x, y, 7.0, 7.0, 11.5, 3.0)) - 1.1
		return _over(Color.TRANSPARENT, col, _cover(d)))


# ------------------------------------------------------------------------------------------------ shapes

static func _paint(w: int, h: int, shader: Callable) -> ImageTexture:
	var img := Image.create_empty(w * SS, h * SS, false, Image.FORMAT_RGBA8)
	for py in range(h * SS):
		for px in range(w * SS):
			var c: Color = shader.call((px + 0.5) / SS, (py + 0.5) / SS)
			img.set_pixel(px, py, c)
	var tex := ImageTexture.create_from_image(img)
	tex.set_size_override(Vector2i(w, h))
	return tex


## Coverage of a pixel by a shape at signed distance `d` (negative inside), anti-aliased over one pixel.
static func _cover(d: float) -> float:
	return clampf(0.5 - d * SS * 0.5, 0.0, 1.0)


static func _over(under: Color, top: Color, amount: float) -> Color:
	var a := top.a * amount
	var out_a := a + under.a * (1.0 - a)
	if out_a <= 0.0001:
		return Color(0, 0, 0, 0)
	var rgb := (Color(top.r, top.g, top.b) * a + Color(under.r, under.g, under.b) * under.a * (1.0 - a)) / out_a
	return Color(rgb.r, rgb.g, rgb.b, out_a)


static func _sd_segment(x: float, y: float, ax: float, ay: float, bx: float, by: float) -> float:
	var pa := Vector2(x - ax, y - ay)
	var ba := Vector2(bx - ax, by - ay)
	var t := clampf(pa.dot(ba) / ba.dot(ba), 0.0, 1.0)
	return (pa - ba * t).length()


static func _sd_capsule(x: float, y: float, ax: float, ay: float, bx: float, by: float, r: float) -> float:
	return _sd_segment(x, y, ax, ay, bx, by) - r


static func _sd_round_box(x: float, y: float, hx: float, hy: float, r: float) -> float:
	var q := Vector2(absf(x) - hx + r, absf(y) - hy + r)
	return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - r
