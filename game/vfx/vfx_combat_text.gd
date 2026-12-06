class_name VfxCombatText
extends CanvasLayer
## Floating combat text over the tokens: damage numbers in the damage type's colour beside its glyph (each
## type has its own shape, so colour is never the only cue), bigger and punched on a crit; "MISS" as a soft
## fade; heals in green, rising; RESISTED / IMMUNE / VULNERABLE tags; temporary hit points absorbed on a
## line of their own; condition names as they land ("Paralyzed"); "SAVED" when a save shrugs a spell off.
##
## Drawn in 2D over the board (crisp under upscaling and TAA, always facing the camera), anchored above the
## token's head and following it. Popups of one token stack upward, newest nearest the head; popups of
## neighbouring tokens are pushed apart, so several hits landing at once never overlap. Short-lived
## (1.0-1.8 s). Sized from the view's height (readable at 1366x768 and up) and the interface size the player
## chose. Reduce motion: no rise, pop or punch, only a fade. `plain` (effects off): the same quiet look.
##
## VfxPlayer owns one (`numbers`) and feeds it from CombatPresenter.combat_fx; it can be used on its own:
##   var t := VfxCombatText.new(); add_child(t); t.camera_source = func() -> Camera3D: return cam
##   t.damage(token_node, 12, "fire", {"crit": true, "resisted": false, "absorbed": 3})
##   t.heal(token_node, 8); t.miss(token_node); t.condition(token_node, "paralyzed"); t.saved(token_node)
##   t.tag(token_node, "CONCENTRATION LOST", Color("ff74d4"))
## Targets are Node3D (followed) or Vector3 (fixed). `delay` (seconds) holds a popup until the effect lands.

const BASE_H := 768.0             # sizes below are pixels at this view height
const SIZES := {"damage": 30.0, "crit": 44.0, "heal": 30.0, "miss": 24.0, "cond": 22.0, "tag": 14.0, "temp": 19.0, "word": 22.0}
const LIFE := {"damage": 1.35, "crit": 1.75, "heal": 1.55, "miss": 1.0, "cond": 1.6, "word": 1.2}
const RISE := {"damage": 30.0, "crit": 22.0, "heal": 58.0, "miss": 12.0, "cond": 22.0, "word": 14.0}
const MAX_POPUPS := 48
## Text colours per damage type: bright enough over any board, and paired with a glyph shape.
const COLOURS := {
	"acid": Color("d6f04a"), "bludgeoning": Color("eadfc8"), "cold": Color("a8eeff"), "fire": Color("ff8a2e"),
	"force": Color("b4a4ff"), "lightning": Color("6fb8ff"), "necrotic": Color("b58ad8"), "piercing": Color("f3f0e6"),
	"poison": Color("8fd447"), "psychic": Color("ff78d6"), "radiant": Color("ffd86b"), "slashing": Color("e2eaf4"),
	"thunder": Color("a9b6e0"), "heal": Color("6dffa0"), "temp": Color("a9c9ea"), "": Color("f4f1ea"),
}
const TAG_COLOURS := {"RESISTED": Color("9fb6cc"), "IMMUNE": Color("c4c4c4"), "VULNERABLE": Color("ff7a52"), "SAVED": Color("e9d7a2"),
	"CRITICAL": Color("ffe08a")}
const OUTLINE := Color(0.03, 0.025, 0.04, 0.92)
const DAMAGE_TYPES: Array[String] = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison",
	"psychic", "radiant", "slashing", "thunder"]

## func() -> Camera3D: the camera the board is seen through.
var camera_source: Callable = Callable()
## func(node: Node3D) -> float: how tall a token stands (metres), for the anchor above its head.
var height_source: Callable = Callable()
## Quiet look (no rise, pop or punch): VfxPlayer sets it when effects are off; reduce motion also does it.
var plain := false
## For tests and previews: {"reduce_motion": bool}. Otherwise Settings.
var comfort_overrides: Dictionary = {}
## Extra size multiplier (tests, previews).
var size_scale := 1.0

var _popups: Array[Dictionary] = []
var _seq := 0
var _canvas: Control
var _font_num: Font
var _font_tag: Font
var _font_word: Font


func _init() -> void:
	layer = 60
	name = "CombatText"


func _ready() -> void:
	_ensure_canvas()
	set_process(false)


func _ensure_canvas() -> void:
	if _canvas != null:
		return
	_canvas = Control.new()
	_canvas.name = "Numbers"
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.draw.connect(_draw_all)
	add_child(_canvas)
	var num := FontVariation.new()
	num.base_font = UiTokens.heading_font()
	num.opentype_features = {TextServerManager.get_primary_interface().name_to_tag("lnum"): 1}
	_font_num = num
	_font_tag = UiTokens.banner_font()
	_font_word = UiTokens.heading_font()


# ------------------------------------------------------------------------------------------------ API

## Damage: the number in the type's colour beside its glyph. opts: crit, resisted, immune, vulnerable (bool),
## absorbed (temp HP soaked, int), parts ([{amount, type, tag}] for several damage types at once).
func damage(target: Variant, amount: int, damage_type: String, opts: Dictionary = {}, delay: float = 0.0) -> void:
	var parts: Array = opts.get("parts", [])
	if parts.is_empty():
		var tg := ""
		if bool(opts.get("immune", false)):
			tg = "IMMUNE"
		elif bool(opts.get("resisted", false)):
			tg = "RESISTED"
		elif bool(opts.get("vulnerable", false)):
			tg = "VULNERABLE"
		parts = [{"amount": amount, "type": damage_type, "tag": tg}]
	var crit := bool(opts.get("crit", false))
	var first := true
	for part: Variant in parts:
		var pd: Dictionary = part
		var dtype := String(pd.get("type", damage_type)).to_lower()
		if not COLOURS.has(dtype):
			dtype = ""
		var tg := String(pd.get("tag", "")).to_upper()
		var n := int(pd.get("amount", 0))
		var tags: Array = []
		if crit and first:
			tags.append("CRITICAL")
		first = false
		if not tg.is_empty() and not (tg == "IMMUNE" and n <= 0):
			tags.append(tg)
		var text := str(n) if not (tg == "IMMUNE" and n <= 0) else "IMMUNE"
		_add(target, {"style": "crit" if crit else "damage", "text": text, "glyph": dtype if not dtype.is_empty() else "hit",
			"colour": COLOURS[dtype] if text != "IMMUNE" else TAG_COLOURS["IMMUNE"], "tags": tags, "big": tg == "VULNERABLE"}, delay)
	var soaked := int(opts.get("absorbed", 0))
	if soaked > 0:
		_add(target, {"style": "damage", "text": str(soaked), "glyph": "temp", "colour": COLOURS["temp"], "tags": ["TEMP HP"], "small": true}, delay)


func heal(target: Variant, amount: int, delay: float = 0.0) -> void:
	_add(target, {"style": "heal", "text": "+%d" % amount, "glyph": "heal", "colour": COLOURS["heal"], "tags": []}, delay)


## Temporary hit points gained (not absorbed): "+5" with the shield glyph.
func temp_gain(target: Variant, amount: int, delay: float = 0.0) -> void:
	_add(target, {"style": "heal", "text": "+%d" % amount, "glyph": "temp", "colour": COLOURS["temp"], "tags": ["TEMP HP"], "small": true}, delay)


func miss(target: Variant, delay: float = 0.0) -> void:
	_add(target, {"style": "miss", "text": "MISS", "glyph": "", "colour": Color("dcdad4"), "tags": []}, delay)


func saved(target: Variant, delay: float = 0.0) -> void:
	_add(target, {"style": "miss", "text": "SAVED", "glyph": "", "colour": TAG_COLOURS["SAVED"], "tags": []}, delay)


## A condition as it lands: "Paralyzed", in the colour of its look.
func condition(target: Variant, cond: String, delay: float = 0.0) -> void:
	if cond.is_empty():
		return
	var style := String(CONDITION_STYLES.get(cond.to_lower(), ""))
	_add(target, {"style": "cond", "text": cond.capitalize(), "glyph": "", "colour": COLOURS.get(style, Color("f0e2b8")), "tags": []}, delay)


## A short word in small capitals ("CONCENTRATION LOST", "DOWN").
func tag(target: Variant, text: String, colour: Color = Color("f0e2b8"), delay: float = 0.0) -> void:
	_add(target, {"style": "word", "text": text.to_upper(), "glyph": "", "colour": colour, "tags": []}, delay)


## A roll's outcome over the roller ("NATURAL 20", "SUCCESS"): `big` gets the crit's size and punch; `sub`
## is a small line under it ("PERCEPTION 17").
func banner(target: Variant, text: String, colour: Color, big: bool = false, sub: String = "", delay: float = 0.0) -> void:
	var tags: Array = [sub.to_upper()] if not sub.is_empty() else []
	_add(target, {"style": "crit" if big else "word", "text": text.to_upper(), "glyph": "", "colour": colour, "tags": tags,
		"font": "tag", "sub_colour": Color("e9dcc0")}, delay)


func clear() -> void:
	_popups.clear()
	if _canvas != null:
		_canvas.queue_redraw()
	set_process(false)


func active() -> int:
	return _popups.size()


## The popups as plain data (tests): [{style, text, tags, glyph, age}].
func snapshot() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Dictionary in _popups:
		out.append({"style": p["style"], "text": p["text"], "tags": p["tags"], "glyph": p["glyph"], "age": p["t"]})
	return out


## Where each visible popup is drawn this frame (tests check that nothing overlaps): [Rect2].
func rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for p: Dictionary in _popups:
		if bool(p.get("shown", false)):
			out.append(p["rect"])
	return out


const CONDITION_STYLES := {"blinded": "necrotic", "charmed": "psychic", "deafened": "thunder", "frightened": "psychic",
	"grappled": "bludgeoning", "incapacitated": "psychic", "invisible": "force", "paralyzed": "lightning", "petrified": "bludgeoning",
	"poisoned": "poison", "prone": "bludgeoning", "restrained": "force", "stunned": "thunder", "unconscious": "necrotic",
	"exhaustion": "necrotic", "drained": "necrotic", "burning": "fire", "frozen": "cold", "slowed": "cold", "hasted": "radiant",
	"blessed": "radiant", "cursed": "necrotic"}


# ------------------------------------------------------------------------------------------------ text from the battle log

## Damage parts in a battle-log line: "9 slashing and 3 fire (resisted)" -> [{amount, type, tag}].
static func parse_parts(text: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var re := RegEx.create_from_string("(\\d+) (acid|bludgeoning|cold|fire|force|lightning|necrotic|piercing|poison|psychic|radiant|slashing|thunder|damage)(?: \\((resisted|immune|vulnerable)\\))?")
	for m: RegExMatch in re.search_all(text):
		var t := m.get_string(2)
		out.append({"amount": int(m.get_string(1)), "type": "" if t == "damage" else t, "tag": m.get_string(3).to_upper()})
	return out


## One target's part of a save line ("Fireball: DC 15 Dexterity save. Goblin A 8: failure, 28 fire; Goblin B
## succeeds, 14 fire."): the `nth` segment that starts with `name` ("" when there is none).
static func save_segment(text: String, name: String, nth: int = 0) -> String:
	var i := text.find(" save. ")
	var body := text.substr(i + 7) if i >= 0 else text
	var seen := 0
	for seg: String in body.split("; "):
		if seg.begins_with(name + " ") or seg.begins_with(name + ":") or seg.begins_with(name + ","):
			if seen == nth:
				return seg
			seen += 1
	return ""


# ------------------------------------------------------------------------------------------------ popups

func _add(target: Variant, p: Dictionary, delay: float) -> void:
	_ensure_canvas()
	var anchor := Vector3.INF
	var node_id := 0
	if target is Node3D and is_instance_valid(target):
		node_id = (target as Node3D).get_instance_id()
		anchor = (target as Node3D).global_position if (target as Node3D).is_inside_tree() else Vector3.ZERO
	elif target is Vector3:
		anchor = target
	else:
		return
	var head := 1.7
	if node_id != 0 and height_source.is_valid():
		head = float(height_source.call(target))
	p["node"] = node_id
	p["anchor"] = anchor
	p["head"] = head + 0.3
	p["t"] = -maxf(delay, 0.0)
	p["life"] = float(LIFE.get(String(p["style"]), 1.3))
	p["seq"] = _seq
	p["push"] = 0.0
	p["seed"] = float(_seq % 7) * 0.9
	p["shown"] = false
	p["rect"] = Rect2()
	_seq += 1
	_popups.append(p)
	while _popups.size() > MAX_POPUPS:
		_popups.pop_front()
	set_process(true)


func _process(delta: float) -> void:
	advance(delta)


## Moves every popup on by `delta` seconds and lays them out (tests call it directly).
func advance(delta: float) -> void:
	var i := 0
	while i < _popups.size():
		var p := _popups[i]
		p["t"] = float(p["t"]) + delta
		if float(p["t"]) > float(p["life"]):
			_popups.remove_at(i)
			continue
		i += 1
	_layout(delta)
	if _canvas != null:
		_canvas.queue_redraw()
	if _popups.is_empty():
		set_process(false)


func _quiet() -> bool:
	if plain:
		return true
	if comfort_overrides.has("reduce_motion"):
		return bool(comfort_overrides["reduce_motion"])
	var s := get_node_or_null(^"/root/Settings") if is_inside_tree() else null
	return s != null and s.has_method(&"get_value") and bool(s.call(&"get_value", "access/reduce_motion"))


func _scale() -> float:
	var h := BASE_H
	if is_inside_tree():
		h = float(get_viewport().get_visible_rect().size.y)
	var user := 1.0
	var s := get_node_or_null(^"/root/Settings") if is_inside_tree() else null
	if s != null and s.has_method(&"get_value") and not bool(s.call(&"get_value", "display/ui_scale_auto")):
		user = clampf(float(s.call(&"get_value", "display/ui_scale")), 0.75, 2.0)
	return clampf(h / BASE_H, 0.85, 3.0) * user * size_scale


func _camera() -> Camera3D:
	if camera_source.is_valid():
		var c: Variant = camera_source.call()
		if c is Camera3D and is_instance_valid(c):
			return c
	return get_viewport().get_camera_3d() if is_inside_tree() else null


## Each popup's size, its spot above its token, then a push upward wherever it would overlap a newer one.
func _layout(delta: float) -> void:
	var cam := _camera()
	var k := _scale()
	var quiet := _quiet()
	var order: Array[Dictionary] = []
	for p: Dictionary in _popups:
		p["shown"] = false
		if float(p["t"]) < 0.0 or cam == null:
			continue
		var nid := int(p["node"])
		if nid != 0:
			var n := instance_from_id(nid) as Node3D
			if n != null and n.is_inside_tree():
				p["anchor"] = n.global_position
		var world: Vector3 = Vector3(p["anchor"]) + Vector3.UP * float(p["head"])
		if cam.is_position_behind(world):
			continue
		var base := cam.unproject_position(world)
		var size := _block_size(p, k)
		var rise := 0.0 if quiet else float(RISE.get(String(p["style"]), 20.0)) * k * _ease_out(float(p["t"]) / float(p["life"]))
		p["base"] = base
		p["size"] = size
		p["rise"] = rise
		p["shown"] = true
		order.append(p)
	# Newest first: it sits by the head; older ones (already rising) are pushed above anything they'd overlap.
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["seq"]) > int(b["seq"]))
	var placed: Array[Rect2] = []
	var gap := 3.0 * k
	for p: Dictionary in order:
		var size: Vector2 = p["size"]
		var base: Vector2 = p["base"]
		var r := Rect2(base.x - size.x * 0.5, base.y - size.y - float(p["rise"]), size.x, size.y)
		var push := 0.0
		for pass_i in 8:
			var moved := false
			for q: Rect2 in placed:
				var rr := Rect2(r.position - Vector2(0.0, push), r.size)
				if rr.grow(gap * 0.5).intersects(q.grow(gap * 0.5)):
					var np := r.position.y - (q.position.y - gap - r.size.y)
					if np > push + 0.01:
						push = np
						moved = true
			if not moved:
				break
		var cur := float(p["push"])
		var rate := 26.0 if push > cur else 7.0
		cur = lerpf(cur, push, 1.0 - exp(-rate * maxf(delta, 0.0))) if delta > 0.0 else push
		if push > cur and push - cur > size.y:   # never lag a whole line behind
			cur = push - size.y
		p["push"] = cur
		var final := Rect2(r.position - Vector2(0.0, cur), r.size)
		p["rect"] = final
		placed.append(Rect2(r.position - Vector2(0.0, push), r.size))


func _px(p: Dictionary, k: float) -> float:
	var s := float(SIZES.get(String(p["style"]), 24.0)) * k
	if bool(p.get("small", false)):
		s = float(SIZES["temp"]) * k
	if bool(p.get("big", false)):
		s *= 1.12
	return s


func _block_size(p: Dictionary, k: float) -> Vector2:
	var px := _px(p, k)
	var font := _font_for(p)
	var tw := font.get_string_size(String(p["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, int(px)).x
	var w := tw
	if not String(p["glyph"]).is_empty():
		w += px * 0.95 + px * 0.16
	var h := px * 1.05
	var tags: Array = p["tags"]
	if not tags.is_empty():
		var tpx := float(SIZES["tag"]) * k
		var tw2 := _font_tag.get_string_size("  ".join(PackedStringArray(tags)), HORIZONTAL_ALIGNMENT_LEFT, -1, int(tpx)).x
		w = maxf(w, tw2)
		h += tpx * 1.2
	return Vector2(w + px * 0.3, h)


func _font_for(p: Dictionary) -> Font:
	if String(p.get("font", "")) == "tag":
		return _font_tag
	match String(p["style"]):
		"miss", "word":
			return _font_tag
		"cond":
			return _font_word
	return _font_num


static func _ease_out(x: float) -> float:
	var c := clampf(x, 0.0, 1.0)
	return 1.0 - (1.0 - c) * (1.0 - c)


# ------------------------------------------------------------------------------------------------ drawing

func _draw_all() -> void:
	var k := _scale()
	var quiet := _quiet()
	var hc := false
	var s := get_node_or_null(^"/root/Settings") if is_inside_tree() else null
	if s != null and s.has_method(&"get_value"):
		hc = bool(s.call(&"get_value", "access/high_contrast"))
	for p: Dictionary in _popups:
		if bool(p.get("shown", false)):
			_draw_popup(p, k, quiet, hc)
	_canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_popup(p: Dictionary, k: float, quiet: bool, hc: bool) -> void:
	var t := float(p["t"])
	var life := float(p["life"])
	var style := String(p["style"])
	var fade_in := 0.14 if quiet or style == "miss" else 0.06
	var fade_out := 0.5 if style == "miss" else 0.35
	var a := clampf(t / fade_in, 0.0, 1.0) * clampf((life - t) / fade_out, 0.0, 1.0)
	if style == "miss":
		a *= 0.9
	var sc := 1.0
	var shake := Vector2.ZERO
	if not quiet:
		match style:
			"crit":
				sc = 1.0 + 0.7 * exp(-t * 11.0) * cos(t * 26.0)
				shake = Vector2(sin(t * 95.0 + float(p["seed"])) * 4.0 * k * exp(-t * 9.0), 0.0)
			"damage", "heal":
				sc = 1.0 + 0.38 * pow(1.0 - clampf(t / 0.16, 0.0, 1.0), 2.0)
			"cond", "word":
				sc = 1.0 + 0.15 * pow(1.0 - clampf(t / 0.2, 0.0, 1.0), 2.0)
	var r: Rect2 = p["rect"]
	var centre := r.get_center() + shake
	_canvas.draw_set_transform(centre, 0.0, Vector2(sc, sc))
	var px := _px(p, k)
	var font := _font_for(p)
	var text := String(p["text"])
	var col: Color = p["colour"]
	var tags: Array = p["tags"]
	var tpx := float(SIZES["tag"]) * k
	var main_h := px * 1.05
	var top := -r.size.y * 0.5
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px)).x
	var glyph := String(p["glyph"])
	var gw := px * 0.95 if not glyph.is_empty() else 0.0
	var gap := px * 0.16 if not glyph.is_empty() else 0.0
	var x0 := -(gw + gap + tw) * 0.5
	var outline := OUTLINE
	outline.a *= a
	var ow := maxi(int(px * (0.24 if hc else 0.17)), 3)
	# A crit's burst behind the number: the type's colour, flaring and gone in a quarter second.
	if style == "crit" and not quiet:
		var burst := col
		burst.a = 0.5 * exp(-t * 7.0) * a
		if burst.a > 0.01:
			_star(Vector2(x0 + gw + gap + tw * 0.5, top + main_h * 0.5), px * (0.9 + t * 2.2), px * (0.45 + t * 1.0), 10, burst)
	if not glyph.is_empty():
		_glyph(glyph, Vector2(x0 + gw * 0.5, top + main_h * 0.52), gw * 0.5, col, a, hc)
	var base_y := top + main_h * 0.5 + font.get_ascent(int(px)) * 0.5 - font.get_descent(int(px)) * 0.35
	var pos := Vector2(x0 + gw + gap, base_y)
	var shadow := Color(0, 0, 0, 0.45 * a)
	_canvas.draw_string_outline(font, pos + Vector2(1.5, 2.0) * k, text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px), ow + 2, shadow)
	_canvas.draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px), ow, outline)
	var fill := col
	fill.a = a
	_canvas.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px), fill)
	if not tags.is_empty():
		var line := "  ".join(PackedStringArray(tags))
		var lw := _font_tag.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, int(tpx)).x
		var lx := -lw * 0.5
		var ly := top + main_h + tpx * 0.95
		var tow := maxi(int(tpx * 0.3), 3)
		for tg: Variant in tags:
			var word := String(tg)
			var c: Color = TAG_COLOURS.get(word, p.get("sub_colour", col))
			c.a = a
			_canvas.draw_string_outline(_font_tag, Vector2(lx, ly), word, HORIZONTAL_ALIGNMENT_LEFT, -1, int(tpx), tow, outline)
			_canvas.draw_string(_font_tag, Vector2(lx, ly), word, HORIZONTAL_ALIGNMENT_LEFT, -1, int(tpx), c)
			lx += _font_tag.get_string_size(word + "  ", HORIZONTAL_ALIGNMENT_LEFT, -1, int(tpx)).x


func _star(c: Vector2, r_out: float, r_in: float, points: int, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in points * 2:
		var ang := float(i) * PI / float(points) - PI * 0.5
		var rr := r_out if i % 2 == 0 else r_in
		pts.append(c + Vector2(cos(ang), sin(ang)) * rr)
	_canvas.draw_colored_polygon(pts, col)


## A damage type's glyph on a dark disc: each type a different shape (flame, snowflake, bolt, rings, drop,
## bubbles, skull, sun, spiral, hexagon, slash, arrowhead, starburst; a cross for healing, a shield for temp HP).
func _glyph(kind: String, c: Vector2, r: float, col: Color, a: float, hc: bool) -> void:
	_canvas.draw_circle(c, r, Color(0.05, 0.04, 0.06, (0.85 if hc else 0.66) * a), true, -1.0, true)
	var ring := col
	ring.a = 0.55 * a
	_canvas.draw_arc(c, r - 0.75, 0.0, TAU, 40, ring, maxf(r * 0.09, 1.2), true)
	var fg := col
	fg.a = a
	var u := r * 0.6
	var w := maxf(u * 0.24, 1.6)
	match kind:
		"fire":
			_poly(c, u, [Vector2(0.05, -1.05), Vector2(0.38, -0.55), Vector2(0.66, -0.05), Vector2(0.66, 0.42), Vector2(0.42, 0.82),
				Vector2(0.0, 0.98), Vector2(-0.42, 0.82), Vector2(-0.66, 0.42), Vector2(-0.6, -0.02), Vector2(-0.36, 0.22),
				Vector2(-0.3, -0.3)], fg)
			var core := Color(0.05, 0.04, 0.06, 0.55 * a)
			_poly(c, u, [Vector2(0.02, 0.05), Vector2(0.28, 0.45), Vector2(0.18, 0.78), Vector2(-0.18, 0.78), Vector2(-0.26, 0.48)], core)
		"cold":
			for i in 3:
				var d := Vector2.from_angle(PI * 0.5 + float(i) * PI / 3.0)
				_canvas.draw_line(c - d * u, c + d * u, fg, w, true)
				for sgn: float in [-1.0, 1.0]:
					var m := c + d * u * 0.55 * sgn
					var d1 := d.rotated(0.8) * u * 0.32 * sgn
					var d2 := d.rotated(-0.8) * u * 0.32 * sgn
					_canvas.draw_line(m, m + d1, fg, w * 0.8, true)
					_canvas.draw_line(m, m + d2, fg, w * 0.8, true)
		"lightning":
			_poly(c, u, [Vector2(0.32, -1.05), Vector2(-0.42, 0.1), Vector2(0.0, 0.1), Vector2(-0.3, 1.05), Vector2(0.5, -0.18),
				Vector2(0.06, -0.18), Vector2(0.44, -1.05)], fg)
		"thunder":
			_canvas.draw_circle(c, u * 0.24, fg, true, -1.0, true)
			_canvas.draw_arc(c, u * 0.58, 0.0, TAU, 36, fg, w * 0.8, true)
			var faint := fg
			faint.a *= 0.75
			_canvas.draw_arc(c, u * 0.95, 0.0, TAU, 44, faint, w * 0.7, true)
		"acid":
			var drop: Array[Vector2] = [Vector2(0.0, -1.05)]
			for i in 15:
				var ang := deg_to_rad(-35.0 + float(i) * (250.0 / 14.0))
				drop.append(Vector2(cos(ang), sin(ang)) * 0.6 + Vector2(0.0, 0.32))
			_poly(c + Vector2(-u * 0.12, 0.0), u, drop, fg)
			_canvas.draw_circle(c + Vector2(u * 0.62, -u * 0.6), u * 0.2, fg, true, -1.0, true)
		"poison":
			_canvas.draw_circle(c + Vector2(-0.36, 0.3) * u, u * 0.42, fg, true, -1.0, true)
			_canvas.draw_circle(c + Vector2(0.4, 0.36) * u, u * 0.34, fg, true, -1.0, true)
			_canvas.draw_circle(c + Vector2(0.06, -0.4) * u, u * 0.36, fg, true, -1.0, true)
			var dark := Color(0.05, 0.04, 0.06, 0.6 * a)
			_canvas.draw_circle(c + Vector2(-0.5, 0.18) * u, u * 0.1, dark, true, -1.0, true)
			_canvas.draw_circle(c + Vector2(-0.06, -0.52) * u, u * 0.09, dark, true, -1.0, true)
		"necrotic":
			var dark := Color(0.05, 0.04, 0.06, a)
			_canvas.draw_circle(c + Vector2(0.0, -0.18) * u, u * 0.72, fg, true, -1.0, true)
			_poly(c, u, [Vector2(-0.4, 0.2), Vector2(0.4, 0.2), Vector2(0.36, 0.92), Vector2(-0.36, 0.92)], fg)
			_canvas.draw_circle(c + Vector2(-0.28, -0.14) * u, u * 0.2, dark, true, -1.0, true)
			_canvas.draw_circle(c + Vector2(0.28, -0.14) * u, u * 0.2, dark, true, -1.0, true)
			_poly(c, u, [Vector2(0.0, 0.14), Vector2(0.1, 0.34), Vector2(-0.1, 0.34)], dark)
			for x: float in [-0.18, 0.0, 0.18]:
				_canvas.draw_line(c + Vector2(x, 0.56) * u, c + Vector2(x, 0.92) * u, dark, maxf(u * 0.07, 1.0), true)
		"radiant":
			_canvas.draw_circle(c, u * 0.4, fg, true, -1.0, true)
			for i in 8:
				var d := Vector2.from_angle(float(i) * TAU / 8.0)
				_canvas.draw_line(c + d * u * 0.6, c + d * u * 1.0, fg, w * 0.85, true)
		"psychic":
			var pts := PackedVector2Array()
			for i in 48:
				var th := float(i) / 47.0 * 3.3 * PI
				var rr := 0.1 + 0.85 * float(i) / 47.0
				pts.append(c + Vector2(cos(th), sin(th)) * rr * u)
			_canvas.draw_polyline(pts, fg, w * 0.85, true)
		"force":
			var hex := PackedVector2Array()
			var inner: Array[Vector2] = []
			for i in 7:
				var d := Vector2.from_angle(float(i) * TAU / 6.0 + PI / 6.0)
				hex.append(c + d * u * 0.88)
				if i < 6:
					inner.append(d * 0.34)
			_canvas.draw_polyline(hex, fg, w * 0.9, true)
			_poly(c, u, inner, fg)
		"slashing":
			for off: float in [-0.36, 0.0, 0.36]:
				var o := Vector2(off, off) * 0.75
				var a0 := Vector2(-0.72, 0.62) + o
				var a1 := Vector2(0.62, -0.72) + o
				var mid := (a0 + a1) * 0.5
				var n := Vector2(0.7071, 0.7071) * 0.11
				_poly(c, u, [a0, mid + n, a1, mid - n], fg)
		"piercing":
			_poly(c, u, [Vector2(0.0, -1.05), Vector2(0.42, -0.3), Vector2(0.0, -0.44), Vector2(-0.42, -0.3)], fg)
			_canvas.draw_line(c + Vector2(0.0, -0.4) * u, c + Vector2(0.0, 0.95) * u, fg, w * 0.8, true)
			_canvas.draw_line(c + Vector2(0.0, 0.62) * u, c + Vector2(-0.3, 0.98) * u, fg, w * 0.6, true)
			_canvas.draw_line(c + Vector2(0.0, 0.62) * u, c + Vector2(0.3, 0.98) * u, fg, w * 0.6, true)
		"bludgeoning":
			_star(c, u * 1.0, u * 0.48, 8, fg)
		"heal":
			_canvas.draw_line(c + Vector2(0.0, -0.85) * u, c + Vector2(0.0, 0.85) * u, fg, u * 0.42, true)
			_canvas.draw_line(c + Vector2(-0.85, 0.0) * u, c + Vector2(0.85, 0.0) * u, fg, u * 0.42, true)
		"temp":
			_poly(c, u, [Vector2(0.0, -0.98), Vector2(0.78, -0.66), Vector2(0.7, 0.18), Vector2(0.0, 0.98), Vector2(-0.7, 0.18),
				Vector2(-0.78, -0.66)], fg)
		_:
			_poly(c, u, [Vector2(0.0, -0.8), Vector2(0.8, 0.0), Vector2(0.0, 0.8), Vector2(-0.8, 0.0)], fg)


func _poly(c: Vector2, u: float, pts: Array, col: Color) -> void:
	var out := PackedVector2Array()
	for v: Variant in pts:
		out.append(c + Vector2(v) * u)
	_canvas.draw_colored_polygon(out, col)
	var edge := out.duplicate()
	edge.append(out[0])
	_canvas.draw_polyline(edge, col, 1.0, true)
