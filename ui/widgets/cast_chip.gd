class_name CastChip
extends Button
## A person at the table as a small square-cornered chip in their colour, for the DM's casting tray under
## the hero cards. Drag it onto a hero to give them that hero; click it (or press Enter) for a menu of
## heroes instead, so casting works without a mouse too.

var actor := ""
var color := UiTokens.TEXT_MUTED


func _init(person: Dictionary, hero_name: String = "") -> void:
	actor = String(person.get("actor", ""))
	color = Color.html(String(person.get("color", "#a8b3c4")))
	name = "Cast_" + actor
	var who := String(person.get("name", "?"))
	text = who if hero_name.is_empty() else "%s  ·  %s" % [who, hero_name]
	theme_type_variation = &"CastChip"
	custom_minimum_size = Vector2(0, 34)
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_theme_font_size_override(&"font_size", UiTokens.SIZE_SMALL)
	var normal := ThemeFactory.box(UiTokens.LEATHER_RAISED, Color(color, 0.55), 0, 1, 12, 4)
	normal.content_margin_left = 22
	var hover := ThemeFactory.box(UiTokens.LEATHER_RAISED.lightened(0.06), UiTokens.GOLD, 0, 1, 12, 4)
	hover.content_margin_left = 22
	for s: StringName in [&"normal", &"disabled"]:
		add_theme_stylebox_override(s, normal)
	for s: StringName in [&"hover", &"pressed", &"hover_pressed", &"focus"]:
		add_theme_stylebox_override(s, hover)
	var role := String(person.get("role", "player"))
	tooltip_text = "Drag %s onto a hero, or click for a list." % who
	if role == "spectator":
		tooltip_text += " They're watching now; giving them a hero seats them as a player."


func _draw() -> void:
	# The person's colour as a bar down the left edge, with a grip.
	draw_rect(Rect2(0, 0, 6, size.y), color)
	for i in range(3):
		var y := size.y * 0.5 - 6.0 + i * 6.0
		draw_line(Vector2(11, y), Vector2(15, y), Color(UiTokens.TEXT_FAINT, 0.8), 1.0)


func _get_drag_data(_at: Vector2) -> Variant:
	set_drag_preview(preview(text.get_slice("  ·  ", 0), color))
	UiFeedback.play(&"ui.drag")
	return {HeroCard.DRAG_KEY: true, "actor": actor, "from": ""}


## What follows the mouse while someone is being dragged onto a hero.
static func preview(who: String, tint: Color) -> Control:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(&"panel", ThemeFactory.box(Color(UiTokens.LEATHER, 0.95), UiTokens.GOLD_BRIGHT, 0, 2, 14, 6))
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	var dot := ColorRect.new()
	dot.color = tint
	dot.custom_minimum_size = Vector2(10, 10)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(dot)
	var l := Label.new()
	l.text = who
	l.add_theme_color_override(&"font_color", UiTokens.GOLD_BRIGHT)
	row.add_child(l)
	panel.add_child(row)
	panel.modulate.a = 0.92
	return panel
