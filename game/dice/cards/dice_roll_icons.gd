class_name DiceRollIcons
extends Control
## Procedural line-art icons for rolls (the 2D dice cards): the kind of roll, the skill it tests, or the damage
## type it deals. Drawn with draw_* calls on a 24-unit grid in lantern gold: no image assets, no emoji. Each
## icon is one Control that redraws only when its size or colour changes, so a card full of them costs nothing
## per frame.
##
##   var icon := DiceRollIcons.make("perception", 32.0)     # any kind from all_kinds()
##   var kind := DiceRollIcons.kind_for(entry)               # a DiceTableFeed entry -> "fire", "stealth", "attack"...
##
## Roll kinds: attack (crossed swords), save (shield), initiative (hourglass), death_save (heartbeat line),
## check (d20), group (a fan of cards), hidden (the DM's folding screen), damage (a cracked heart, when the
## type is unknown). Each of the 18 skills and the 13 damage types has its own mark.

## The 18 skills of 5e and the ability each one uses.
const SKILL_ABILITY := {
	"acrobatics": "Dexterity", "animal_handling": "Wisdom", "arcana": "Intelligence", "athletics": "Strength",
	"deception": "Charisma", "history": "Intelligence", "insight": "Wisdom", "intimidation": "Charisma",
	"investigation": "Intelligence", "medicine": "Wisdom", "nature": "Intelligence", "perception": "Wisdom",
	"performance": "Charisma", "persuasion": "Charisma", "religion": "Intelligence", "sleight_of_hand": "Dexterity",
	"stealth": "Dexterity", "survival": "Wisdom",
}
## How a skill is written ("Sleight of Hand", not "Sleight Of Hand").
const SKILL_NAMES := {
	"acrobatics": "Acrobatics", "animal_handling": "Animal Handling", "arcana": "Arcana", "athletics": "Athletics",
	"deception": "Deception", "history": "History", "insight": "Insight", "intimidation": "Intimidation",
	"investigation": "Investigation", "medicine": "Medicine", "nature": "Nature", "perception": "Perception",
	"performance": "Performance", "persuasion": "Persuasion", "religion": "Religion", "sleight_of_hand": "Sleight of Hand",
	"stealth": "Stealth", "survival": "Survival",
}
const DAMAGE_TYPES: Array[String] = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder"]
const ROLL_KINDS: Array[String] = ["attack", "save", "initiative", "death_save", "check", "group", "hidden", "damage"]
## A tint per damage type, for the cards (the icons themselves stay gold).
const DAMAGE_COLORS := {
	"acid": Color("a3cf45"), "bludgeoning": Color("b3a28c"), "cold": Color("86cde8"), "fire": Color("ec7a3c"),
	"force": Color("c784e6"), "lightning": Color("8fb4ff"), "necrotic": Color("8f6aa8"), "piercing": Color("c2b8a3"),
	"poison": Color("6fc46a"), "psychic": Color("e584c1"), "radiant": Color("f3d48f"), "slashing": Color("d49a8f"),
	"thunder": Color("9a96e8"),
}

## What to draw: one of all_kinds() (anything else draws the d20).
var kind := "check":
	set(value):
		kind = value
		queue_redraw()
## The line colour.
var color := UiTokens.GOLD:
	set(value):
		color = value
		queue_redraw()
## The solid fill behind overlapping shapes (the fan of cards).
var fill := UiTokens.SURFACE

var _k := 1.0
var _o := Vector2.ZERO
var _w := 2.0


## A Control that draws the icon for `icon_kind`, `px` pixels square.
static func make(icon_kind: String, px: float) -> Control:
	var icon := DiceRollIcons.new()
	icon.kind = icon_kind
	icon.custom_minimum_size = Vector2(px, px)
	icon.size = Vector2(px, px)
	icon.pivot_offset = Vector2(px, px) * 0.5
	return icon


## Every kind make() knows: the roll kinds, then the skills, then the damage types.
static func all_kinds() -> PackedStringArray:
	var out := PackedStringArray()
	for k: String in ROLL_KINDS:
		out.append(k)
	for k: String in SKILL_ABILITY:
		out.append(k)
	for k: String in DAMAGE_TYPES:
		out.append(k)
	return out


## The icon for a roll entry (DiceTableFeed): a damage roll -> its damage type; a skill or check whose label
## names a skill -> that skill; otherwise the roll's kind (attack, save, initiative, death_save, check), or
## "hidden" when this seat may not see the dice.
static func kind_for(entry: Dictionary) -> String:
	var rk := roll_kind(entry)
	if rk == "damage":
		var dt := damage_type_of(entry)
		return dt if not dt.is_empty() else "damage"
	if rk == "check":
		var skill := skill_of(label_of(entry))
		if not skill.is_empty():
			return skill
	return rk


## What kind of roll an entry is: attack, save, initiative, death_save, check, damage, or hidden (not visible
## to this seat). Calls for rolls are rolled as checks, so the label decides ("Dex save" is a save).
static func roll_kind(entry: Dictionary) -> String:
	if entry.has("visible") and not bool(entry["visible"]):
		return "hidden"
	var req := request_of(entry)
	var source := str(req.get("source", entry.get("roll_kind", "")))
	var low := label_of(entry).to_lower()
	if source == "damage":
		return "damage"
	if low.contains("death") and (source == "save" or is_save_label(low)):
		return "death_save"
	if source == "initiative" or low.contains("initiative"):
		return "initiative"
	if source == "save" or is_save_label(low):
		return "save"
	if source == "attack" or low.contains("attack"):
		return "attack"
	return "check"


## Whether a label reads as a saving throw ("Dex save", "Save vs poison", "Wisdom saving throw").
static func is_save_label(label: String) -> bool:
	var low := label.to_lower().strip_edges()
	return low == "save" or low.contains("saving throw") or low.ends_with(" save") or low.begins_with("save ") or low.contains(" save ")


## The skill a label names ("perception", "sleight_of_hand"), or "".
static func skill_of(label: String) -> String:
	var low := label.to_lower().replace("_", " ")
	for skill: String in SKILL_ABILITY:
		if low.contains(skill.replace("_", " ")):
			return skill
	return ""


## The damage type of a damage roll: the request's, else the biggest share of its damage, else one the label
## names ("Fire Bolt"), else "".
static func damage_type_of(entry: Dictionary) -> String:
	var req := request_of(entry)
	var dt := str(req.get("damage_type", "")).to_lower()
	if DAMAGE_TYPES.has(dt):
		return dt
	var result: Dictionary = entry.get("result", {}) if entry.get("result") is Dictionary else {}
	var dmg: Dictionary = result.get("damage", {}) if result.get("damage") is Dictionary else {}
	var best := ""
	var most := -1
	for t: Variant in dmg:
		if DAMAGE_TYPES.has(str(t).to_lower()) and int(dmg[t]) > most:
			best = str(t).to_lower()
			most = int(dmg[t])
	if not best.is_empty():
		return best
	var low := label_of(entry).to_lower()
	for t: String in DAMAGE_TYPES:
		if low.contains(t):
			return t
	return ""


## The RollRequest dict inside an entry's result ({} when there is none).
static func request_of(entry: Dictionary) -> Dictionary:
	var result: Dictionary = entry.get("result", {}) if entry.get("result") is Dictionary else {}
	return result.get("request", {}) if result.get("request") is Dictionary else {}


## The entry's label, or its request's.
static func label_of(entry: Dictionary) -> String:
	var label := str(entry.get("label", ""))
	if label.is_empty():
		label = str(request_of(entry).get("label", ""))
	return label


# ------------------------------------------------------------------------------------------------ drawing

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(_on_resized)


func _on_resized() -> void:
	pivot_offset = size * 0.5
	queue_redraw()


func _draw() -> void:
	var s := minf(size.x, size.y)
	if s < 2.0:
		return
	_k = s / 24.0
	_o = (size - Vector2(s, s)) * 0.5
	_w = maxf(1.25, s / 13.0)
	match kind:
		"attack": _attack()
		"save": _shield()
		"initiative": _hourglass()
		"death_save": _heartbeat()
		"group": _fan()
		"hidden": _screen()
		"damage": _broken_heart()
		"acrobatics": _acrobatics()
		"animal_handling": _paw()
		"arcana": _star_sigil()
		"athletics": _fist()
		"deception": _mask()
		"history": _scroll()
		"insight": _spiral()
		"intimidation": _horned_helm()
		"investigation": _magnifier()
		"medicine": _flask()
		"nature": _leaf()
		"perception": _eye()
		"performance": _notes()
		"persuasion": _speech()
		"religion": _ankh()
		"sleight_of_hand": _coin()
		"stealth": _hood()
		"survival": _compass()
		"acid": _acid()
		"bludgeoning": _hammer()
		"cold": _snowflake()
		"fire": _flame()
		"force": _burst()
		"lightning": _bolt()
		"necrotic": _skull()
		"piercing": _arrow()
		"poison": _poison()
		"psychic": _swirl()
		"radiant": _sun()
		"slashing": _claws()
		"thunder": _rings()
		_: _d20()


# Grid helpers: (x, y) on the 24-unit grid -> pixels.

func _p(x: float, y: float) -> Vector2:
	return _o + Vector2(x, y) * _k


func _ln(x1: float, y1: float, x2: float, y2: float, wm: float = 1.0) -> void:
	draw_line(_p(x1, y1), _p(x2, y2), color, _w * wm, true)


func _pts(xy: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	var i := 0
	while i + 1 < xy.size():
		out.append(_p(float(xy[i]), float(xy[i + 1])))
		i += 2
	return out


## An open polyline through grid points [x1, y1, x2, y2, ...].
func _pl(xy: Array, wm: float = 1.0) -> void:
	draw_polyline(_pts(xy), color, _w * wm, true)


## A closed shape: a soft fill (alpha 0 = none) and its outline. smooth rounds the corners (Chaikin).
func _shape(xy: Array, alpha: float = 0.18, wm: float = 1.0, smooth: int = 0) -> void:
	var pts := _pts(xy)
	if smooth > 0:
		pts = _chaikin(pts, smooth)
	_closed(pts, alpha, wm)


func _closed(pts: PackedVector2Array, alpha: float = 0.18, wm: float = 1.0) -> void:
	if pts.size() < 3:
		return
	if alpha > 0.0:
		draw_colored_polygon(pts, Color(color, alpha))
	var ring := pts.duplicate()
	ring.append(pts[0])
	ring.append(pts[1])  # one segment past the start, so the join is as clean as the others
	draw_polyline(ring, color, _w * wm, true)


func _circ(cx: float, cy: float, r: float, wm: float = 1.0) -> void:
	draw_circle(_p(cx, cy), r * _k, color, false, _w * wm, true)


func _dot(cx: float, cy: float, r: float, alpha: float = 1.0) -> void:
	draw_circle(_p(cx, cy), r * _k, Color(color, color.a * alpha), true, -1.0, true)


func _arc(cx: float, cy: float, r: float, from_deg: float, to_deg: float, wm: float = 1.0) -> void:
	var steps := maxi(6, int(absf(to_deg - from_deg) / 9.0))
	draw_arc(_p(cx, cy), r * _k, deg_to_rad(from_deg), deg_to_rad(to_deg), steps, color, _w * wm, true)


## Points around an ellipse, in pixels.
func _ellipse(cx: float, cy: float, rx: float, ry: float, steps: int = 28) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(steps):
		var a := TAU * float(i) / float(steps)
		out.append(_p(cx + cos(a) * rx, cy + sin(a) * ry))
	return out


## A quadratic Bezier from a through control c to b, in pixels (without its last point).
func _bezier(a: Vector2, c: Vector2, b: Vector2, steps: int = 12) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(steps):
		var t := float(i) / float(steps)
		var g := a * (1.0 - t) * (1.0 - t) + c * 2.0 * (1.0 - t) * t + b * t * t
		out.append(_p(g.x, g.y))
	return out


## A drop: a circle (cx, cy, r) drawn up to a point at apex_y, in pixels.
func _drop(cx: float, cy: float, r: float, apex_y: float) -> PackedVector2Array:
	var half := rad_to_deg(acos(clampf(r / maxf(cy - apex_y, r + 0.01), -1.0, 1.0)))
	var out := PackedVector2Array([_p(cx, apex_y)])
	var from := -90.0 + half
	var to := 270.0 - half
	var steps := 20
	for i in range(steps + 1):
		var a := deg_to_rad(lerpf(from, to, float(i) / float(steps)))
		out.append(_p(cx + cos(a) * r, cy + sin(a) * r))
	return out


## A rectangle w x h centred on (cx, cy), turned by deg, in pixels.
func _rect_turned(cx: float, cy: float, w: float, h: float, deg: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var a := deg_to_rad(deg)
	for c: Vector2 in [Vector2(-w, -h), Vector2(w, -h), Vector2(w, h), Vector2(-w, h)]:
		var v := (c * 0.5).rotated(a)
		out.append(_p(cx + v.x, cy + v.y))
	return out


## An arrowhead at grid point tip, pointing along dir.
func _arrowhead(tip: Vector2, dir: Vector2, length: float, wm: float = 1.0) -> void:
	var back := -dir.normalized() * length
	for turn: float in [0.6, -0.6]:
		var e := tip + back.rotated(turn)
		_ln(tip.x, tip.y, e.x, e.y, wm)


## Rounds a closed polygon's corners (Chaikin's corner cutting).
static func _chaikin(pts: PackedVector2Array, rounds: int) -> PackedVector2Array:
	var cur := pts
	for r in range(rounds):
		var out := PackedVector2Array()
		var n := cur.size()
		for i in range(n):
			var a := cur[i]
			var b := cur[(i + 1) % n]
			out.append(a.lerp(b, 0.25))
			out.append(a.lerp(b, 0.75))
		cur = out
	return cur


# ------------------------------------------------------------------------------------------------ roll kinds

func _attack() -> void:
	# Two crossed swords: blades as slim points, cross-guards, grips and pommels.
	_shape([21.0, 3.0, 18.25, 4.05, 6.65, 15.65, 8.35, 17.35, 19.95, 5.75], 0.22, 0.65)
	_ln(4.8, 13.8, 10.2, 19.2)
	_ln(7.5, 16.5, 4.0, 20.0, 1.15)
	_dot(3.1, 20.9, 1.35)
	_shape([3.0, 3.0, 5.75, 4.05, 17.35, 15.65, 15.65, 17.35, 4.05, 5.75], 0.22, 0.65)
	_ln(13.8, 19.2, 19.2, 13.8)
	_ln(16.5, 16.5, 20.0, 20.0, 1.15)
	_dot(20.9, 20.9, 1.35)


func _shield() -> void:
	_shape([12.0, 2.5, 19.5, 5.0, 19.5, 11.0, 18.6, 14.8, 16.2, 18.2, 12.0, 21.5, 7.8, 18.2, 5.4, 14.8, 4.5, 11.0, 4.5, 5.0], 0.16)
	_ln(12.0, 6.0, 12.0, 18.0, 0.7)
	_ln(7.2, 10.2, 16.8, 10.2, 0.7)


func _hourglass() -> void:
	_ln(5.0, 3.0, 19.0, 3.0, 1.1)
	_ln(5.0, 21.0, 19.0, 21.0, 1.1)
	_pl([7.0, 3.0, 7.0, 6.5, 11.0, 12.0, 7.0, 17.5, 7.0, 21.0])
	_pl([17.0, 3.0, 17.0, 6.5, 13.0, 12.0, 17.0, 17.5, 17.0, 21.0])
	draw_colored_polygon(_pts([8.6, 19.6, 15.4, 19.6, 12.0, 15.8]), Color(color, 0.6))
	draw_colored_polygon(_pts([9.2, 7.6, 14.8, 7.6, 12.0, 10.8]), Color(color, 0.6))
	_ln(12.0, 11.5, 12.0, 16.0, 0.45)


func _heartbeat() -> void:
	var heart := _heart_pts(12.0, 10.0, 0.5)
	draw_colored_polygon(heart, Color(color, 0.12))
	_pl([2.0, 13.0, 7.0, 13.0, 8.8, 9.5, 11.2, 18.0, 13.8, 4.5, 16.2, 13.0, 22.0, 13.0], 1.1)


func _d20() -> void:
	_shape([12.0, 2.0, 20.7, 7.0, 20.7, 17.0, 12.0, 22.0, 3.3, 17.0, 3.3, 7.0], 0.12)
	_shape([12.0, 6.8, 17.3, 15.6, 6.7, 15.6], 0.0, 0.75)
	for e: Array in [[12.0, 2.0], [3.3, 7.0], [20.7, 7.0]]:
		_ln(12.0, 6.8, float(e[0]), float(e[1]), 0.6)
	for e: Array in [[3.3, 7.0], [3.3, 17.0], [12.0, 22.0]]:
		_ln(6.7, 15.6, float(e[0]), float(e[1]), 0.6)
	for e: Array in [[20.7, 7.0], [20.7, 17.0], [12.0, 22.0]]:
		_ln(17.3, 15.6, float(e[0]), float(e[1]), 0.6)


func _fan() -> void:
	# Three cards fanned out from the bottom: back ones first, each filled so the front one sits on top.
	for deg: float in [-16.0, 16.0, 0.0]:
		var pts := PackedVector2Array()
		var a := deg_to_rad(deg)
		for c: Vector2 in [Vector2(-4.6, -7.0), Vector2(4.6, -7.0), Vector2(4.6, 6.5), Vector2(-4.6, 6.5)]:
			var v := (c + Vector2(0.0, -8.5)).rotated(a) + Vector2(12.0, 20.0)
			pts.append(_p(v.x, v.y))
		draw_colored_polygon(pts, fill)
		draw_colored_polygon(pts, Color(color, 0.14))
		_closed(pts, 0.0, 0.85)
	_shape([12.0, 8.6, 13.6, 11.4, 12.0, 14.2, 10.4, 11.4], 0.9, 0.5)


func _screen() -> void:
	# The DM's folding screen: three panels, the middle one facing us.
	_shape([2.5, 7.0, 8.5, 4.5, 8.5, 18.0, 2.5, 20.0], 0.12, 0.9)
	_shape([15.5, 7.0, 21.5, 4.5, 21.5, 18.0, 15.5, 20.0], 0.12, 0.9)
	_shape([8.5, 4.5, 15.5, 7.0, 15.5, 20.0, 8.5, 18.0], 0.3, 0.9)
	_arc(12.0, 10.6, 2.4, 20.0, 160.0, 0.6)  # a closed eye: nothing to see here
	for x: float in [10.3, 12.0, 13.7]:
		_ln(x, 12.6, x - (12.0 - x) * 0.2, 13.8, 0.45)


func _broken_heart() -> void:
	_closed(_heart_pts(12.0, 10.3, 0.58), 0.2)
	_pl([12.0, 7.4, 10.6, 11.2, 13.2, 14.0, 11.4, 18.6], 0.8)


func _heart_pts(cx: float, cy: float, k: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(40):
		var t := TAU * float(i) / 40.0
		var x := 16.0 * pow(sin(t), 3.0)
		var y := 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
		out.append(_p(cx + x * k, cy - y * k))
	return out


# ------------------------------------------------------------------------------------------------ skills

func _acrobatics() -> void:
	# A tumble: a figure inside a looping arrow.
	_arc(12.0, 12.5, 8.0, 160.0, 380.0)
	var a := deg_to_rad(20.0)
	_arrowhead(Vector2(12.0 + cos(a) * 8.0, 12.5 + sin(a) * 8.0), Vector2(-sin(a), cos(a)), 2.8)
	_dot(12.0, 8.6, 1.7)
	_ln(12.0, 10.6, 12.0, 14.6, 0.9)
	_ln(9.2, 12.0, 14.8, 12.0, 0.8)
	_pl([9.6, 18.0, 12.0, 14.6, 14.4, 18.0], 0.8)


func _paw() -> void:
	_closed(_ellipse(12.0, 15.6, 4.6, 3.9), 0.25)
	for t: Array in [[6.4, 10.2, 1.9], [9.7, 6.4, 2.0], [14.3, 6.4, 2.0], [17.6, 10.2, 1.9]]:
		_dot(float(t[0]), float(t[1]), float(t[2]), 0.25)
		_circ(float(t[0]), float(t[1]), float(t[2]), 0.85)


func _star_sigil() -> void:
	_circ(12.0, 12.0, 9.6, 0.75)
	var star := PackedVector2Array()
	for i in range(6):
		var a := deg_to_rad(-90.0 + 144.0 * float(i))
		star.append(_p(12.0 + cos(a) * 8.2, 12.0 + sin(a) * 8.2))
	draw_polyline(star, color, _w, true)
	_dot(12.0, 12.0, 1.0)


func _fist() -> void:
	var tops := [[7.0, 9.0], [10.3, 8.4], [13.6, 8.4], [16.9, 9.0]]
	for t: Array in tops:
		_arc(float(t[0]), float(t[1]), 1.65, 180.0, 360.0)
	_pl([5.35, 9.0, 5.35, 15.0, 7.0, 18.0, 16.5, 18.0, 18.55, 15.2, 18.55, 9.0])
	_ln(8.65, 8.4, 8.65, 12.0, 0.7)
	_ln(11.95, 8.4, 11.95, 12.0, 0.7)
	_ln(15.25, 8.4, 15.25, 12.0, 0.7)
	_pl([5.35, 12.6, 11.5, 12.6, 13.2, 14.2], 0.9)
	_ln(7.6, 18.0, 7.6, 21.8)
	_ln(16.2, 18.0, 16.2, 21.8)


func _mask() -> void:
	_shape([2.5, 9.0, 6.5, 7.2, 12.0, 8.8, 17.5, 7.2, 21.5, 9.0, 20.6, 13.8, 16.6, 16.2, 12.0, 13.6, 7.4, 16.2, 3.4, 13.8], 0.2, 1.0, 1)
	for x: float in [7.9, 16.1]:
		var eye := _ellipse(x, 11.4, 2.3, 1.5, 20)
		draw_colored_polygon(eye, Color(0.0, 0.0, 0.0, 0.45))
		_closed(eye, 0.0, 0.7)
	_ln(2.6, 9.6, 0.9, 12.6, 0.7)
	_ln(21.4, 9.6, 23.1, 12.6, 0.7)


func _scroll() -> void:
	draw_colored_polygon(_pts([7.0, 6.0, 17.0, 6.0, 17.0, 18.0, 7.0, 18.0]), Color(color, 0.12))
	_ln(7.0, 6.0, 7.0, 18.0)
	_ln(17.0, 6.0, 17.0, 18.0)
	for y: float in [4.5, 19.5]:
		_ln(5.0, y - 1.5, 19.0, y - 1.5)
		_ln(5.0, y + 1.5, 19.0, y + 1.5)
		_arc(5.0, y, 1.5, 90.0, 270.0)
		_arc(19.0, y, 1.5, -90.0, 90.0)
	_ln(9.5, 9.0, 14.5, 9.0, 0.6)
	_ln(9.5, 11.8, 14.5, 11.8, 0.6)
	_ln(9.5, 14.6, 13.0, 14.6, 0.6)


func _spiral() -> void:
	var pts := PackedVector2Array()
	for i in range(65):
		var t := float(i) / 64.0
		var th := t * 3.4 * PI
		var r := 0.5 + 8.8 * t
		pts.append(_p(12.0 + cos(th) * r, 12.0 + sin(th) * r))
	draw_polyline(pts, color, _w, true)


func _horned_helm() -> void:
	_arc(12.0, 14.5, 6.5, 180.0, 360.0)
	_ln(5.5, 14.5, 18.5, 14.5)
	_shape([6.4, 11.25, 3.6, 9.4, 2.4, 4.6, 5.0, 7.6, 7.6, 9.7], 0.3, 0.85)
	_shape([17.6, 11.25, 20.4, 9.4, 21.6, 4.6, 19.0, 7.6, 16.4, 9.7], 0.3, 0.85)
	_ln(12.0, 14.5, 12.0, 19.5, 0.85)
	_pl([5.5, 14.5, 6.5, 19.5, 9.5, 20.5], 0.85)
	_pl([18.5, 14.5, 17.5, 19.5, 14.5, 20.5], 0.85)
	_ln(8.2, 16.6, 10.6, 16.6, 0.7)
	_ln(13.4, 16.6, 15.8, 16.6, 0.7)


func _magnifier() -> void:
	_dot(10.0, 10.0, 6.2, 0.12)
	_circ(10.0, 10.0, 6.2)
	_ln(14.5, 14.5, 20.8, 20.8, 1.6)
	_arc(10.0, 10.0, 3.8, 200.0, 255.0, 0.7)


func _flask() -> void:
	_dot(12.0, 15.0, 6.5, 0.14)
	_ln(10.0, 3.2, 10.0, 8.8)
	_ln(14.0, 3.2, 14.0, 8.8)
	_ln(9.0, 3.2, 15.0, 3.2)
	_arc(12.0, 15.0, 6.5, -72.0, 252.0)
	_ln(12.0, 12.4, 12.0, 17.6, 0.9)
	_ln(9.4, 15.0, 14.6, 15.0, 0.9)


func _leaf() -> void:
	var a := Vector2(5.0, 19.0)
	var b := Vector2(19.0, 5.0)
	var pts := _bezier(a, Vector2(5.5, 5.5), b)
	pts.append_array(_bezier(b, Vector2(18.5, 18.5), a))
	_closed(pts, 0.2)
	_ln(3.0, 21.0, 17.5, 6.5, 0.8)
	_ln(9.5, 14.5, 8.0, 10.8, 0.6)
	_ln(12.5, 11.5, 11.3, 7.9, 0.6)
	_ln(9.5, 14.5, 13.2, 16.0, 0.6)
	_ln(12.5, 11.5, 16.1, 12.7, 0.6)


func _eye() -> void:
	var pts := _bezier(Vector2(2.5, 12.0), Vector2(12.0, 3.5), Vector2(21.5, 12.0))
	pts.append_array(_bezier(Vector2(21.5, 12.0), Vector2(12.0, 20.5), Vector2(2.5, 12.0)))
	_closed(pts, 0.12)
	_circ(12.0, 12.0, 3.7)
	_dot(12.0, 12.0, 1.7)


func _notes() -> void:
	_dot(7.8, 18.0, 2.4)
	_dot(17.2, 16.0, 2.4)
	_ln(10.0, 17.6, 10.0, 5.5)
	_ln(19.4, 15.6, 19.4, 3.5)
	_ln(10.0, 5.5, 19.4, 3.5, 1.5)
	_ln(10.0, 8.8, 19.4, 6.8, 1.2)


func _speech() -> void:
	var pts := PackedVector2Array([_p(6.5, 4.0), _p(17.5, 4.0)])
	_arc_into(pts, 17.5, 7.5, 3.5, -90.0, 0.0)
	pts.append(_p(21.0, 12.5))
	_arc_into(pts, 17.5, 12.5, 3.5, 0.0, 90.0)
	pts.append_array(PackedVector2Array([_p(12.0, 16.0), _p(6.3, 20.5), _p(8.5, 16.0), _p(6.5, 16.0)]))
	_arc_into(pts, 6.5, 12.5, 3.5, 90.0, 180.0)
	pts.append(_p(3.0, 7.5))
	_arc_into(pts, 6.5, 7.5, 3.5, 180.0, 270.0)
	_closed(pts, 0.16)
	for x: float in [8.0, 12.0, 16.0]:
		_dot(x, 10.0, 1.15)


func _arc_into(pts: PackedVector2Array, cx: float, cy: float, r: float, from_deg: float, to_deg: float) -> void:
	for i in range(1, 6):
		var a := deg_to_rad(lerpf(from_deg, to_deg, float(i) / 5.0))
		pts.append(_p(cx + cos(a) * r, cy + sin(a) * r))


func _ankh() -> void:
	_closed(_ellipse(12.0, 6.6, 3.3, 4.1), 0.0, 1.05)
	_ln(5.2, 11.8, 18.8, 11.8, 1.1)
	_ln(12.0, 10.7, 12.0, 21.8, 1.1)


func _coin() -> void:
	_dot(14.5, 12.0, 6.4, 0.15)
	_circ(14.5, 12.0, 6.4)
	_circ(14.5, 12.0, 4.2, 0.55)
	_shape([14.5, 9.6, 16.1, 12.0, 14.5, 14.4, 12.9, 12.0], 0.5, 0.55)
	_ln(2.2, 8.6, 6.4, 8.6, 0.7)
	_ln(1.4, 12.0, 6.0, 12.0, 0.7)
	_ln(2.2, 15.4, 6.4, 15.4, 0.7)


func _hood() -> void:
	_shape([3.8, 21.5, 4.6, 14.5, 6.6, 8.4, 9.2, 4.8, 12.0, 3.4, 14.8, 4.8, 17.4, 8.4, 19.4, 14.5, 20.2, 21.5], 0.2, 1.0, 1)
	var face := _ellipse(12.0, 13.2, 4.1, 5.2)
	draw_colored_polygon(face, Color(0.0, 0.0, 0.0, 0.55))
	_closed(face, 0.0, 0.7)
	_ln(9.6, 12.6, 11.1, 13.0, 0.75)
	_ln(12.9, 13.0, 14.4, 12.6, 0.75)
	_pl([7.9, 18.6, 12.0, 21.3, 16.1, 18.6], 0.6)


func _compass() -> void:
	_circ(12.0, 12.0, 9.4)
	for deg: float in [0.0, 90.0, 180.0, 270.0]:
		var a := deg_to_rad(deg)
		_ln(12.0 + cos(a) * 9.4, 12.0 + sin(a) * 9.4, 12.0 + cos(a) * 7.8, 12.0 + sin(a) * 7.8, 0.7)
	_shape([12.0, 4.6, 14.1, 12.0, 9.9, 12.0], 0.85, 0.7)
	_shape([9.9, 12.0, 14.1, 12.0, 12.0, 19.4], 0.0, 0.7)
	_dot(12.0, 12.0, 1.0)


# ------------------------------------------------------------------------------------------------ damage types

func _acid() -> void:
	_closed(_drop(10.5, 15.0, 6.2, 2.6), 0.25)
	_arc(10.5, 15.0, 3.6, 115.0, 165.0, 0.7)
	_circ(18.6, 6.8, 1.9, 0.7)
	_circ(20.4, 11.6, 1.1, 0.6)
	_circ(17.2, 2.9, 0.9, 0.5)


func _hammer() -> void:
	_ln(5.0, 20.5, 14.0, 10.0, 1.3)
	_closed(_rect_turned(15.8, 8.0, 12.0, 5.4, 40.6), 0.3)
	_ln(4.0, 21.6, 6.2, 19.2, 1.9)


func _snowflake() -> void:
	for i in range(6):
		var a := deg_to_rad(-90.0 + 60.0 * float(i))
		var d := Vector2(cos(a), sin(a))
		var tip := Vector2(12.0, 12.0) + d * 10.0
		_ln(12.0, 12.0, tip.x, tip.y)
		var b := Vector2(12.0, 12.0) + d * 6.2
		for s: float in [-1.0, 1.0]:
			var e := b + d.rotated(s * 0.75) * 3.2
			_ln(b.x, b.y, e.x, e.y, 0.75)
	_dot(12.0, 12.0, 1.6)


func _flame() -> void:
	_shape([12.0, 2.4, 15.2, 6.8, 18.3, 10.9, 18.9, 15.4, 16.7, 19.7, 12.0, 21.8, 7.3, 19.7, 5.1, 15.4, 5.9, 11.3, 8.3, 13.6, 8.9, 8.6], 0.2, 1.0, 2)
	_shape([12.0, 11.0, 14.3, 14.6, 14.7, 17.3, 12.0, 19.7, 9.3, 17.3, 9.8, 14.4], 0.5, 0.7, 2)


func _burst() -> void:
	var pts := PackedVector2Array()
	for i in range(16):
		var a := deg_to_rad(-90.0 + 22.5 * float(i))
		var r := 10.2 if i % 2 == 0 else 4.4
		pts.append(_p(12.0 + cos(a) * r, 12.0 + sin(a) * r))
	_closed(pts, 0.2)
	_circ(12.0, 12.0, 1.8, 0.7)


func _bolt() -> void:
	_shape([14.2, 2.0, 5.2, 13.6, 11.4, 13.6, 9.6, 22.0, 18.8, 9.8, 12.6, 9.8], 0.35)


func _skull() -> void:
	_arc(12.0, 10.5, 7.6, 150.0, 390.0)
	_pl([5.42, 14.3, 7.2, 17.0, 8.6, 17.0, 8.6, 20.6, 15.4, 20.6, 15.4, 17.0, 16.8, 17.0, 18.58, 14.3])
	_dot(9.0, 12.0, 2.0)
	_dot(15.0, 12.0, 2.0)
	_shape([12.0, 14.0, 13.0, 16.2, 11.0, 16.2], 0.5, 0.55)
	for x: float in [10.7, 12.0, 13.3]:
		_ln(x, 17.6, x, 20.6, 0.55)


func _arrow() -> void:
	_ln(3.5, 20.5, 17.5, 6.5)
	_shape([21.2, 2.8, 15.2, 5.6, 18.4, 8.8], 0.6, 0.8)
	var back := Vector2(-1.0, 1.0).normalized()
	for p: Vector2 in [Vector2(6.2, 17.8), Vector2(8.2, 15.8)]:
		for side: Vector2 in [Vector2(1.0, 1.0).normalized(), Vector2(-1.0, -1.0).normalized()]:
			var e := p + back * 2.2 + side * 1.8
			_ln(p.x, p.y, e.x, e.y, 0.7)


func _poison() -> void:
	_closed(_drop(12.0, 14.2, 7.0, 2.0), 0.2)
	_dot(9.6, 13.6, 1.45)
	_dot(14.4, 13.6, 1.45)
	_shape([12.0, 15.2, 12.8, 16.8, 11.2, 16.8], 0.5, 0.5)
	_ln(9.4, 18.6, 14.6, 18.6, 0.7)
	for x: float in [10.9, 12.0, 13.1]:
		_ln(x, 17.8, x, 19.4, 0.5)


func _swirl() -> void:
	for arm in range(2):
		var pts := PackedVector2Array()
		var base := PI * float(arm)
		for i in range(41):
			var t := float(i) / 40.0
			var th := base + t * 1.7 * PI
			var r := 1.2 + 8.6 * t
			pts.append(_p(12.0 + cos(th) * r, 12.0 + sin(th) * r))
		draw_polyline(pts, color, _w, true)
	_dot(12.0, 12.0, 1.3)


func _sun() -> void:
	_dot(12.0, 12.0, 4.4, 0.25)
	_circ(12.0, 12.0, 4.4)
	for i in range(8):
		var a := deg_to_rad(45.0 * float(i))
		var r := 10.4 if i % 2 == 0 else 8.8
		_ln(12.0 + cos(a) * 6.6, 12.0 + sin(a) * 6.6, 12.0 + cos(a) * r, 12.0 + sin(a) * r)


func _claws() -> void:
	# Three curved slashes, thick in the middle and sharp at both ends.
	for i in range(3):
		var off := float(i - 1) * 4.6
		var s := Vector2(12.0 + off, 2.8)
		var c := Vector2(6.0 + off, 9.0)
		var e := Vector2(5.4 + off, 21.2)
		var prev := s
		for j in range(1, 13):
			var t := float(j) / 12.0
			var g := s * (1.0 - t) * (1.0 - t) + c * 2.0 * (1.0 - t) * t + e * t * t
			var mid := (float(j) - 0.5) / 12.0
			draw_line(_p(prev.x, prev.y), _p(g.x, g.y), color, _w * (0.3 + 1.15 * sin(PI * mid)), true)
			prev = g


func _rings() -> void:
	_dot(12.0, 12.0, 1.8)
	var wm := 1.0
	for r: float in [4.2, 7.2, 10.2]:
		_arc(12.0, 12.0, r, -48.0, 48.0, wm)
		_arc(12.0, 12.0, r, 132.0, 228.0, wm)
		wm -= 0.15
