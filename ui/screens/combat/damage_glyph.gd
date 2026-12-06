class_name DamageGlyph
extends Control
## A damage type's glyph for the battle log and the breakdowns: the same shapes as the floating numbers on
## the board (a flame for fire, a snowflake for cold, a bolt for lightning...), drawn in code so they stay sharp
## at any interface size. Each type has its own shape, so the colour is never the only cue (colour-blind safe).
##   var g := DamageGlyph.new("fire", 18)

## Colour per damage type, as the board's floating numbers use them: bright on the dark panels.
const COLOURS := {
	"acid": Color("d6f04a"), "bludgeoning": Color("eadfc8"), "cold": Color("a8eeff"), "fire": Color("ff8a2e"),
	"force": Color("b4a4ff"), "lightning": Color("6fb8ff"), "necrotic": Color("b58ad8"), "piercing": Color("f3f0e6"),
	"poison": Color("8fd447"), "psychic": Color("ff78d6"), "radiant": Color("ffd86b"), "slashing": Color("e2eaf4"),
	"thunder": Color("a9b6e0"), "heal": Color("6dffa0"), "temp": Color("a9c9ea"), "": Color("f4f1ea"),
}

var kind := ""


func _init(damage_type: String = "", px: int = 18) -> void:
	kind = damage_type.to_lower()
	custom_minimum_size = Vector2(px, px)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE


static func colour_of(damage_type: String) -> Color:
	return COLOURS.get(damage_type.to_lower(), COLOURS[""])


func _draw() -> void:
	var r := minf(size.x, size.y) * 0.5
	paint(self, kind, size * 0.5, r, colour_of(kind))


## Draws the glyph of `damage_type` in a disc of radius `r` centred on `c`.
static func paint(ci: CanvasItem, damage_type: String, c: Vector2, r: float, col: Color) -> void:
	ci.draw_circle(c, r, Color(0.05, 0.04, 0.06, 0.7), true, -1.0, true)
	var ring := col
	ring.a = 0.6
	ci.draw_arc(c, r - 0.75, 0.0, TAU, 32, ring, maxf(r * 0.1, 1.0), true)
	var u := r * 0.6
	var w := maxf(u * 0.24, 1.2)
	var dark := Color(0.05, 0.04, 0.06, 0.9)
	match damage_type:
		"fire":
			_poly(ci, c, u, [Vector2(0.05, -1.05), Vector2(0.38, -0.55), Vector2(0.66, -0.05), Vector2(0.66, 0.42), Vector2(0.42, 0.82),
				Vector2(0.0, 0.98), Vector2(-0.42, 0.82), Vector2(-0.66, 0.42), Vector2(-0.6, -0.02), Vector2(-0.36, 0.22),
				Vector2(-0.3, -0.3)], col)
		"cold":
			for i in 3:
				var d := Vector2.from_angle(PI * 0.5 + float(i) * PI / 3.0)
				ci.draw_line(c - d * u, c + d * u, col, w, true)
		"lightning":
			_poly(ci, c, u, [Vector2(0.32, -1.05), Vector2(-0.42, 0.1), Vector2(0.0, 0.1), Vector2(-0.3, 1.05), Vector2(0.5, -0.18),
				Vector2(0.06, -0.18), Vector2(0.44, -1.05)], col)
		"thunder":
			ci.draw_circle(c, u * 0.26, col, true, -1.0, true)
			ci.draw_arc(c, u * 0.62, 0.0, TAU, 28, col, w * 0.8, true)
			ci.draw_arc(c, u * 0.98, 0.0, TAU, 32, Color(col, 0.75), w * 0.7, true)
		"acid":
			var drop: Array[Vector2] = [Vector2(0.0, -1.05)]
			for i in 13:
				var ang := deg_to_rad(-35.0 + float(i) * (250.0 / 12.0))
				drop.append(Vector2(cos(ang), sin(ang)) * 0.6 + Vector2(0.0, 0.32))
			_poly(ci, c, u, drop, col)
		"poison":
			ci.draw_circle(c + Vector2(-0.36, 0.3) * u, u * 0.42, col, true, -1.0, true)
			ci.draw_circle(c + Vector2(0.4, 0.36) * u, u * 0.34, col, true, -1.0, true)
			ci.draw_circle(c + Vector2(0.06, -0.4) * u, u * 0.36, col, true, -1.0, true)
		"necrotic":
			ci.draw_circle(c + Vector2(0.0, -0.18) * u, u * 0.72, col, true, -1.0, true)
			_poly(ci, c, u, [Vector2(-0.4, 0.2), Vector2(0.4, 0.2), Vector2(0.36, 0.92), Vector2(-0.36, 0.92)], col)
			ci.draw_circle(c + Vector2(-0.28, -0.14) * u, u * 0.2, dark, true, -1.0, true)
			ci.draw_circle(c + Vector2(0.28, -0.14) * u, u * 0.2, dark, true, -1.0, true)
		"radiant":
			ci.draw_circle(c, u * 0.4, col, true, -1.0, true)
			for i in 8:
				var d := Vector2.from_angle(float(i) * TAU / 8.0)
				ci.draw_line(c + d * u * 0.6, c + d * u * 1.0, col, w * 0.85, true)
		"psychic":
			var pts := PackedVector2Array()
			for i in 32:
				var th := float(i) / 31.0 * 3.3 * PI
				var rr := 0.1 + 0.85 * float(i) / 31.0
				pts.append(c + Vector2(cos(th), sin(th)) * rr * u)
			ci.draw_polyline(pts, col, w * 0.85, true)
		"force":
			var hex := PackedVector2Array()
			for i in 7:
				hex.append(c + Vector2.from_angle(float(i) * TAU / 6.0 + PI / 6.0) * u * 0.88)
			ci.draw_polyline(hex, col, w * 0.9, true)
			ci.draw_circle(c, u * 0.3, col, true, -1.0, true)
		"slashing":
			for off: float in [-0.36, 0.0, 0.36]:
				var o := Vector2(off, off) * 0.75
				var a0 := Vector2(-0.72, 0.62) + o
				var a1 := Vector2(0.62, -0.72) + o
				var mid := (a0 + a1) * 0.5
				var n := Vector2(0.7071, 0.7071) * 0.12
				_poly(ci, c, u, [a0, mid + n, a1, mid - n], col)
		"piercing":
			_poly(ci, c, u, [Vector2(0.0, -1.05), Vector2(0.42, -0.3), Vector2(0.0, -0.44), Vector2(-0.42, -0.3)], col)
			ci.draw_line(c + Vector2(0.0, -0.4) * u, c + Vector2(0.0, 0.95) * u, col, w * 0.8, true)
		"bludgeoning":
			var star := PackedVector2Array()
			for i in 16:
				var rr := 1.0 if i % 2 == 0 else 0.48
				star.append(c + Vector2.from_angle(float(i) * TAU / 16.0 - PI * 0.5) * u * rr)
			ci.draw_colored_polygon(star, col)
		"heal":
			ci.draw_line(c + Vector2(0.0, -0.85) * u, c + Vector2(0.0, 0.85) * u, col, u * 0.42, true)
			ci.draw_line(c + Vector2(-0.85, 0.0) * u, c + Vector2(0.85, 0.0) * u, col, u * 0.42, true)
		"temp":
			_poly(ci, c, u, [Vector2(0.0, -0.98), Vector2(0.78, -0.66), Vector2(0.7, 0.18), Vector2(0.0, 0.98), Vector2(-0.7, 0.18),
				Vector2(-0.78, -0.66)], col)
		_:
			_poly(ci, c, u, [Vector2(0.0, -0.8), Vector2(0.8, 0.0), Vector2(0.0, 0.8), Vector2(-0.8, 0.0)], col)


static func _poly(ci: CanvasItem, c: Vector2, u: float, pts: Array, col: Color) -> void:
	var out := PackedVector2Array()
	for v: Variant in pts:
		out.append(c + (v as Vector2) * u)
	ci.draw_colored_polygon(out, col)
