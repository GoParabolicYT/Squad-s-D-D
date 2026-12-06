class_name Ornaments
extends RefCounted
## Drawing helpers for the UI's tabletop ornaments: gilt diamonds, the d20 crest, rune circles and
## corner brackets. Call them from a Control's _draw(). Everything is vector, so it stays crisp at any
## interface size, and nothing needs an image file.


## A filled diamond (a gem or a rivet).
static func diamond(c: CanvasItem, at: Vector2, radius: float, color: Color) -> void:
	c.draw_colored_polygon(PackedVector2Array([at + Vector2(0, -radius), at + Vector2(radius, 0), at + Vector2(0, radius), at + Vector2(-radius, 0)]), color)


## A d20 seen face-on: a hexagon with the front triangle and the edges between them.
static func d20(c: CanvasItem, at: Vector2, radius: float, color: Color, width: float = 1.5, fill: Color = Color.TRANSPARENT) -> void:
	var hex := PackedVector2Array()
	for i in range(6):
		var a := -PI / 2.0 + i * TAU / 6.0
		hex.append(at + Vector2(cos(a), sin(a)) * radius)
	if fill.a > 0.0:
		c.draw_colored_polygon(hex, fill)
	var tri := PackedVector2Array()
	for i in range(3):
		var a := -PI / 2.0 + i * TAU / 3.0
		tri.append(at + Vector2(cos(a), sin(a)) * radius * 0.56)
	var closed := hex.duplicate()
	closed.append(hex[0])
	c.draw_polyline(closed, color, width, true)
	var tri_closed := tri.duplicate()
	tri_closed.append(tri[0])
	c.draw_polyline(tri_closed, color, width, true)
	# Each triangle corner meets three hexagon corners; each triangle edge, the hexagon corner across it.
	for i in range(3):
		var t := tri[i]
		c.draw_line(t, hex[(i * 2) % 6], color, width, true)
		c.draw_line(t, hex[(i * 2 + 1) % 6], color, width * 0.8, true)
		c.draw_line(t, hex[(i * 2 + 5) % 6], color, width * 0.8, true)


## Concentric rings with tick marks and small rune strokes: an arcane circle. `turn` rotates it.
static func rune_circle(c: CanvasItem, at: Vector2, radius: float, color: Color, turn: float = 0.0) -> void:
	c.draw_arc(at, radius, 0.0, TAU, 128, color, 1.4, true)
	c.draw_arc(at, radius * 0.92, 0.0, TAU, 128, Color(color, color.a * 0.7), 1.0, true)
	c.draw_arc(at, radius * 0.62, 0.0, TAU, 96, Color(color, color.a * 0.8), 1.0, true)
	# Ticks between the outer rings.
	for i in range(72):
		var a := turn + i * TAU / 72.0
		var long := i % 6 == 0
		var r0 := radius * (0.92 if long else 0.945)
		c.draw_line(at + Vector2(cos(a), sin(a)) * r0, at + Vector2(cos(a), sin(a)) * radius * 0.995, color, 1.0, true)
	# Rune strokes: a little angular glyph in each of twelve cells, made from three strokes.
	for i in range(12):
		var a := turn * -0.6 + (i + 0.5) * TAU / 12.0
		var center := at + Vector2(cos(a), sin(a)) * radius * 0.77
		var up := Vector2(cos(a), sin(a))
		var side := Vector2(-up.y, up.x)
		var s := radius * 0.05
		var shape := i % 4
		var pts: PackedVector2Array
		match shape:
			0:
				pts = PackedVector2Array([center - up * s + side * s * 0.6, center + up * s, center - up * s - side * s * 0.6])
			1:
				pts = PackedVector2Array([center - up * s, center + up * s, center + up * s * 0.2 + side * s * 0.7])
			2:
				pts = PackedVector2Array([center - side * s * 0.7 - up * s, center + side * s * 0.7, center - side * s * 0.7 + up * s])
			_:
				pts = PackedVector2Array([center - up * s - side * s * 0.5, center + up * s - side * s * 0.5, center + up * s * 0.1 + side * s * 0.6])
		c.draw_polyline(pts, color, 1.2, true)
	# A seven-pointed star joining the inner ring.
	var star := PackedVector2Array()
	for i in range(8):
		var a := turn * 0.5 + (i * 3 % 7) * TAU / 7.0 - PI / 2.0
		star.append(at + Vector2(cos(a), sin(a)) * radius * 0.62)
	c.draw_polyline(star, Color(color, color.a * 0.55), 1.0, true)


## A corner bracket with a gem: `dir` points from the corner into the panel (for example (1, 1) for top-left).
static func corner(c: CanvasItem, at: Vector2, dir: Vector2, length: float, color: Color, width: float = 1.6) -> void:
	c.draw_polyline(PackedVector2Array([at + Vector2(dir.x * length, 0), at, at + Vector2(0, dir.y * length)]), color, width, true)
	var inner := at + dir * 5.0
	c.draw_polyline(PackedVector2Array([inner + Vector2(dir.x * length * 0.55, 0), inner, inner + Vector2(0, dir.y * length * 0.55)]), Color(color, color.a * 0.6), 1.0, true)
	# A small curl off each arm.
	c.draw_arc(at + Vector2(dir.x * (length + 3.0), dir.y * 3.0), 3.0, 0.0, TAU, 12, Color(color, color.a * 0.8), 1.0, true)
	c.draw_arc(at + Vector2(dir.x * 3.0, dir.y * (length + 3.0)), 3.0, 0.0, TAU, 12, Color(color, color.a * 0.8), 1.0, true)
	diamond(c, at + dir * 2.0, 3.2, color)


## A horizontal rule that fades at both ends, with a gem in the middle.
static func rule(c: CanvasItem, from: Vector2, to: Vector2, color: Color, gem: bool = true) -> void:
	var mid := (from + to) * 0.5
	var gap := 12.0 if gem else 0.0
	var steps := 24
	for side: int in [-1, 1]:
		var end := from if side < 0 else to
		var start := mid + (end - mid).normalized() * gap
		for i in range(steps):
			var t0 := float(i) / steps
			var t1 := float(i + 1) / steps
			var a := color.a * (1.0 - t0) * (1.0 - t0 * 0.3)
			c.draw_line(start.lerp(end, t0), start.lerp(end, t1), Color(color, a), 1.2, true)
	if gem:
		diamond(c, mid, 4.5, color)
		diamond(c, mid + Vector2(-9, 0), 1.8, Color(color, color.a * 0.7))
		diamond(c, mid + Vector2(9, 0), 1.8, Color(color, color.a * 0.7))
