class_name HeroCard
extends Button
## One hero in the lobby's character select: a tall, square-cornered portrait card in the style of the
## party's "faces" render. A gilt double frame with corner brackets, the hero's portrait (or a painted crest
## for heroes without one), a parchment name plate, and a strip underneath saying who plays them.
##
## It's a Button, so UiFeedback gives it the lift, squash, flash and sounds every button has. The DM can
## drop a person (a CastChip, or another card's player) on it, and drag its player to another card.

## The DM dropped someone on this card. `from_hero` is the card they were dragged from ("" for a chip).
signal cast_dropped(actor: String, from_hero: String)

const PORTRAITS := "res://ui/theme/hero_portraits/"
const DRAG_KEY := "lantern_cast"
## Height of everything under the portrait: the plate's lower part and the player strip.
const BELOW := 74.0
const PLATE_H := 62.0
const PLATE_OVERLAP := 24.0
const INSET := 6.0

enum State { FREE, YOURS, TAKEN, AWAY, STAND_IN }

var hero_id := ""
var hero_name := ""
var subtitle := ""
var tint := UiTokens.GOLD
## Who plays them, in words ("Played by Kim", "Free", "The DM plays them tonight").
var holder_text := ""
## The person holding this hero (public actor id), for the DM's drag.
var holder_actor := ""
var state := State.FREE
## Little marks in the top corner: "ready", "hand", "wants".
var marks: PackedStringArray = []
## The DM may drop people here and drag them away.
var castable := false

var _portrait: Texture2D
var _drop_hover := false
var _shine := 0.0:
	set(v):
		_shine = v
		queue_redraw()


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	theme_type_variation = &"HeroCard"
	for s: StringName in [&"normal", &"hover", &"pressed", &"disabled", &"focus", &"hover_pressed"]:
		add_theme_stylebox_override(s, StyleBoxEmpty.new())
	mouse_entered.connect(_set_shine.bind(true))
	mouse_exited.connect(func() -> void:
		_drop_hover = false
		_set_shine(false))
	focus_entered.connect(_set_shine.bind(true))
	focus_exited.connect(_set_shine.bind(false))


## Fills the card from the lobby view. `info` keys: id, name, subtitle, color, holder_text, holder_actor,
## state (State), marks, castable, tooltip.
func show_hero(info: Dictionary) -> void:
	var id := String(info.get("id", ""))
	if id != hero_id:
		hero_id = id
		name = "Hero_" + id
		var path := PORTRAITS + id + ".webp"
		_portrait = load(path) as Texture2D if ResourceLoader.exists(path) else null
	hero_name = String(info.get("name", id))
	subtitle = String(info.get("subtitle", ""))
	tint = info.get("color", UiTokens.GOLD) as Color
	holder_text = String(info.get("holder_text", ""))
	holder_actor = String(info.get("holder_actor", ""))
	state = int(info.get("state", State.FREE)) as State
	marks = info.get("marks", PackedStringArray()) as PackedStringArray
	castable = bool(info.get("castable", false))
	tooltip_text = String(info.get("tooltip", ""))
	# Screen readers and tests read the words, even though the card draws them itself.
	text = ""
	set_meta(&"words", "%s, %s. %s" % [hero_name, subtitle, holder_text])
	queue_redraw()


## The card's size for a width: a 3:4 portrait and the plate and strip under it.
static func height_for(width: float) -> float:
	return roundf((width - INSET * 2.0) * 4.0 / 3.0 + INSET + BELOW)


func _set_shine(on: bool) -> void:
	if UiTokens.reduce_motion():
		_shine = 1.0 if on else 0.0
		return
	UiTokens.tween(self).tween_property(self, "_shine", 1.0 if on else 0.0, UiTokens.DUR)


# ------------------------------------------------------------------------------------------------ drawing

## Fonts come from the theme (get_theme_font), never UiTokens.*_font(): those make a new font each call,
## which is freed when _draw returns, before the frame is drawn, and the text shows as solid blocks.
func _draw() -> void:
	# Not laid out yet (HeroSelect sizes the cards a frame later): nothing sensible to draw.
	if size.x < 80.0 or size.y < BELOW + 60.0:
		return
	var r := Rect2(Vector2.ZERO, size)
	var lit := maxf(_shine, 1.0 if _drop_hover else 0.0)
	var yours := state == State.YOURS
	var dim := disabled or state == State.TAKEN or state == State.AWAY
	# A soft drop shadow, then a gold glow that grows when the card is pointed at, yours, or a drop target.
	draw_rect(Rect2(r.position + Vector2(0, 5), r.size), Color(0, 0, 0, 0.38))
	var glow := maxf(lit, 0.55 if yours else 0.0)
	if glow > 0.0:
		for i in range(1, 8):
			draw_rect(r.grow(i * 1.6), Color(UiTokens.GOLD_BRIGHT, 0.11 * glow * (1.0 - i / 8.0)), false, 1.6)
	draw_rect(r, UiTokens.LEATHER)
	# The portrait, 3:4, inside the inner frame.
	var pr := Rect2(INSET, INSET, size.x - INSET * 2.0, size.y - INSET - BELOW)
	if _portrait != null:
		var tex_size := _portrait.get_size()
		var src := _cover(tex_size, pr.size)
		var shade := Color(0.55, 0.55, 0.6) if dim else Color.WHITE
		draw_texture_rect_region(_portrait, pr, src, shade)
	else:
		_crest(pr, dim)
	# The hero's colour across the top, and the portrait fading into the leather at the bottom.
	draw_rect(Rect2(pr.position, Vector2(pr.size.x, 4.0)), tint)
	var fade_top := pr.end.y - 70.0
	draw_polygon(PackedVector2Array([Vector2(pr.position.x, fade_top), Vector2(pr.end.x, fade_top), pr.end, Vector2(pr.position.x, pr.end.y)]),
		PackedColorArray([Color(UiTokens.LEATHER, 0.0), Color(UiTokens.LEATHER, 0.0), Color(UiTokens.LEATHER, 0.92), Color(UiTokens.LEATHER, 0.92)]))
	draw_rect(pr, Color(UiTokens.GOLD_DEEP, 0.9), false, 1.0)
	# The square-cornered double frame and its brackets.
	var frame_color := UiTokens.GOLD_BRIGHT if yours or lit > 0.5 else UiTokens.GOLD_DEEP.lerp(UiTokens.GOLD, lit)
	draw_rect(r.grow(-1.0), frame_color, false, 2.0)
	draw_rect(r.grow(-4.0), Color(frame_color, 0.45), false, 1.0)
	var arm := clampf(size.x * 0.09, 10.0, 22.0)
	var bracket := UiTokens.GOLD_BRIGHT if yours or lit > 0.5 else UiTokens.GOLD
	for c: Array in [[Vector2(INSET + 3, INSET + 3), Vector2(1, 1)], [Vector2(size.x - INSET - 3, INSET + 3), Vector2(-1, 1)],
			[Vector2(INSET + 3, pr.end.y - 3), Vector2(1, -1)], [Vector2(size.x - INSET - 3, pr.end.y - 3), Vector2(-1, -1)]]:
		Ornaments.corner(self, c[0] as Vector2, c[1] as Vector2, arm, Color(bracket, 0.9))
	_plate(pr)
	_strip(pr)
	if yours:
		_ribbon("YOUR HERO", pr)
	_marks(pr)
	if _drop_hover:
		draw_rect(r.grow(-8.0), Color(UiTokens.GOLD_BRIGHT, 0.10))
		draw_rect(r.grow(-8.0), UiTokens.GOLD_BRIGHT, false, 2.0)


## A painted crest for a hero with no portrait: their colour, a rune circle and a d20 behind their initial.
func _crest(pr: Rect2, dim: bool) -> void:
	var base := tint.darkened(0.78)
	draw_rect(pr, base)
	var center := pr.get_center() - Vector2(0, pr.size.y * 0.06)
	for i in range(10, 0, -1):
		draw_circle(center, pr.size.x * 0.07 * i, Color(tint, 0.022), true, -1.0, true)
	var ring := pr.size.x * 0.36
	Ornaments.rune_circle(self, center, ring, Color(tint.lightened(0.2), 0.35 if not dim else 0.2))
	Ornaments.d20(self, center, ring * 0.58, Color(tint.lightened(0.35), 0.5 if not dim else 0.3), 1.6, Color(base, 0.6))
	var font := get_theme_font(&"font", &"Display")
	var letter := hero_name.left(1).to_upper() if not hero_name.is_empty() else "?"
	var fs := maxi(12, int(ring * 0.95))
	var w := font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var ascent := font.get_ascent(fs)
	var at := Vector2(center.x - w * 0.5, center.y + ascent * 0.36)
	draw_string(font, at + Vector2(0, 3), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0, 0, 0, 0.5))
	draw_string(font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tint.lightened(0.45) if not dim else tint.lightened(0.1))


## The parchment name plate, overlapping the bottom of the portrait (as in the party's faces render).
func _plate(pr: Rect2) -> void:
	var plate := Rect2(INSET + 8.0, pr.end.y - PLATE_OVERLAP, size.x - (INSET + 8.0) * 2.0, PLATE_H)
	draw_rect(Rect2(plate.position + Vector2(0, 3), plate.size), Color(0, 0, 0, 0.45))
	draw_rect(plate, UiTokens.PARCHMENT)
	draw_rect(plate, UiTokens.GOLD_DEEP, false, 1.5)
	draw_rect(plate.grow(-3.0), Color(UiTokens.GOLD_DEEP, 0.5), false, 1.0)
	var title_font := get_theme_font(&"font", &"H3")
	var title_size := _fit(title_font, hero_name, plate.size.x - 16.0, UiTokens.SIZE_H3, 14)
	var tw := title_font.get_string_size(hero_name, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
	draw_string(title_font, Vector2(plate.get_center().x - tw * 0.5, plate.position.y + 8.0 + title_font.get_ascent(title_size)),
		hero_name, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size, UiTokens.INK)
	var mid_y := plate.position.y + 14.0 + title_font.get_height(title_size)
	draw_line(Vector2(plate.position.x + 22.0, mid_y), Vector2(plate.end.x - 22.0, mid_y), Color(UiTokens.GOLD_DEEP, 0.7), 1.0, true)
	var body := get_theme_font(&"font", &"Label")
	var sub_size := _fit(body, subtitle, plate.size.x - 14.0, UiTokens.SIZE_SMALL, 11)
	var sw := body.get_string_size(subtitle, HORIZONTAL_ALIGNMENT_LEFT, -1, sub_size).x
	draw_string(body, Vector2(plate.get_center().x - sw * 0.5, mid_y + 5.0 + body.get_ascent(sub_size)),
		subtitle, HORIZONTAL_ALIGNMENT_LEFT, -1, sub_size, Color(UiTokens.INK, 0.78))


## Under the plate: a dot in the player's colour and who plays the hero.
func _strip(_pr: Rect2) -> void:
	var y := size.y - 14.0
	var body := get_theme_font(&"font", &"Label")
	var color := UiTokens.TEXT_MUTED
	match state:
		State.YOURS:
			color = UiTokens.GOLD_BRIGHT
		State.TAKEN:
			color = tint.lightened(0.15)
		State.AWAY:
			color = UiTokens.WARNING
		State.STAND_IN:
			color = UiTokens.DM.lightened(0.25)
		State.FREE:
			color = UiTokens.TEXT_FAINT
	var line := holder_text + ("  ▾" if castable else "")
	var fs := _fit(body, line, size.x - 34.0, UiTokens.SIZE_SMALL, 11)
	var w := body.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 14.0
	var x := (size.x - w) * 0.5
	if state != State.FREE:
		draw_circle(Vector2(x + 4.0, y - body.get_ascent(fs) * 0.35), 4.0, color, true, -1.0, true)
	else:
		draw_arc(Vector2(x + 4.0, y - body.get_ascent(fs) * 0.35), 4.0, 0.0, TAU, 16, color, 1.2, true)
	draw_string(body, Vector2(x + 14.0, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)


## A gold ribbon across the top of the portrait.
func _ribbon(words: String, pr: Rect2) -> void:
	var font := get_theme_font(&"font", &"Banner")
	var fs := UiTokens.SIZE_CAPTION
	var w := font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 28.0
	var box := Rect2(pr.get_center().x - w * 0.5, pr.position.y + 12.0, w, fs + 12.0)
	# Notched tails behind each end, a little lower, as on a banner.
	var tail := 12.0
	for side: float in [-1.0, 1.0]:
		var x0 := box.position.x if side < 0.0 else box.end.x
		var top := box.position.y + 5.0
		var bottom := box.end.y + 5.0
		draw_colored_polygon(PackedVector2Array([Vector2(x0, top), Vector2(x0 + side * tail, top),
			Vector2(x0 + side * tail * 0.5, (top + bottom) * 0.5), Vector2(x0 + side * tail, bottom), Vector2(x0, bottom)]), UiTokens.GOLD_DEEP)
	draw_rect(Rect2(box.position + Vector2(0, 2), box.size), Color(0, 0, 0, 0.35))
	draw_rect(box, UiTokens.GOLD_BRIGHT)
	draw_rect(box, UiTokens.GOLD_DEEP, false, 1.0)
	draw_string(font, Vector2(box.position.x + 14.0, box.position.y + 6.0 + font.get_ascent(fs)), words, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UiTokens.INK)


## Small round marks in the portrait's top-right corner: ready, a raised hand, a request.
func _marks(pr: Rect2) -> void:
	var x := pr.end.x - 16.0
	var body := get_theme_font(&"font", &"Label")
	for m in marks:
		var glyph := ""
		var color := UiTokens.TEXT
		match m:
			"ready":
				glyph = "✓"
				color = UiTokens.SUCCESS
			"hand":
				glyph = "✋"
				color = UiTokens.WARNING
			"wants":
				glyph = "?"
				color = UiTokens.INFO
			_:
				continue
		var at := Vector2(x, pr.position.y + 22.0)
		draw_circle(at, 12.0, Color(UiTokens.LEATHER, 0.92), true, -1.0, true)
		draw_arc(at, 12.0, 0.0, TAU, 24, color, 1.5, true)
		var fs := UiTokens.SIZE_SMALL
		var gw := body.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(body, at + Vector2(-gw * 0.5, body.get_ascent(fs) * 0.36), glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)
		x -= 30.0


static func _fit(font: Font, words: String, width: float, wanted: int, smallest: int) -> int:
	var fs := wanted
	while fs > smallest and font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width:
		fs -= 1
	return fs


## The part of a picture that fills `target` without stretching, centred and a little towards the top
## (faces sit high in a portrait).
static func _cover(tex_size: Vector2, target: Vector2) -> Rect2:
	var scale := maxf(target.x / tex_size.x, target.y / tex_size.y)
	var used := target / scale
	var pos := (tex_size - used) * Vector2(0.5, 0.3)
	return Rect2(pos, used)


# ------------------------------------------------------------------------------------------------ casting

func _get_drag_data(_at: Vector2) -> Variant:
	if not castable or holder_actor.is_empty():
		return null
	set_drag_preview(CastChip.preview(holder_text.trim_prefix("Played by "), tint))
	UiFeedback.play(&"ui.drag")
	return {DRAG_KEY: true, "actor": holder_actor, "from": hero_id}


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	var ok := castable and data is Dictionary and (data as Dictionary).has(DRAG_KEY) and String((data as Dictionary).get("from", "")) != hero_id
	if ok != _drop_hover:
		_drop_hover = ok
		queue_redraw()
	return ok


func _drop_data(_at: Vector2, data: Variant) -> void:
	_drop_hover = false
	queue_redraw()
	var d := data as Dictionary
	UiFeedback.play(&"ui.drop")
	UiFeedback.flash(self, 0.5)
	cast_dropped.emit(String(d.get("actor", "")), String(d.get("from", "")))


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and _drop_hover:
		_drop_hover = false
		queue_redraw()
