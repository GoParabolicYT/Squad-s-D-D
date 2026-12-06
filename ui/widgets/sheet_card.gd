class_name SheetCard
extends PanelContainer
## One section of a sheet: a vellum card with a brass hairline and rivets, a gold small-caps title with a
## fading rule, an optional hint or controls on the right of the title, and `body` to fill.
##
##   var card := SheetCard.new("Abilities", "click a modifier to roll")
##   card.body.add_child(...)
##   card.head.add_child(SheetKit.lock_badge(why))     # badges and buttons go after the title

var title := ""
var head: HBoxContainer
var body: VBoxContainer
var _rule_from := 0.0


func _init(title_text: String = "", hint: String = "", pad: int = UiTokens.SPACE_4) -> void:
	title = title_text
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_stylebox_override("panel", SheetStyle.card(pad))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_2)
	add_child(col)
	head = HBoxContainer.new()
	head.add_theme_constant_override("separation", UiTokens.SPACE_2)
	col.add_child(head)
	if not title_text.is_empty():
		var t := SheetStyle.banner(title_text)
		t.name = "Title"
		head.add_child(t)
		var fill := Control.new()
		fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fill.name = "Rule"
		fill.resized.connect(queue_redraw)
		head.add_child(fill)
		if not hint.is_empty():
			var h := SheetStyle.label(hint, UiTokens.SIZE_CAPTION, SheetStyle.faint())
			h.name = "Hint"
			head.add_child(h)
	else:
		head.visible = false
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", UiTokens.SPACE_2)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(body)
	resized.connect(queue_redraw)


func _draw() -> void:
	# The title's rule: a brass line that fades out toward the right.
	var rule := head.get_node_or_null(^"Rule") as Control
	if rule != null and head.visible and rule.size.x > 12.0:
		var col := head.get_parent() as Control
		var y := col.position.y + head.position.y + head.size.y * 0.5 + 0.5
		var x0 := col.position.x + head.position.x + rule.position.x + 4.0
		var x1 := x0 + rule.size.x - 8.0
		var steps := 16
		for i in range(steps):
			var a := 0.55 * (1.0 - float(i) / steps)
			draw_line(Vector2(lerpf(x0, x1, float(i) / steps), y), Vector2(lerpf(x0, x1, float(i + 1) / steps), y), Color(SheetStyle.BRASS, a), 1.0, true)
	# Rivets in the corners.
	var inset := 6.0
	for at: Vector2 in [Vector2(inset, inset), Vector2(size.x - inset, inset), Vector2(inset, size.y - inset), Vector2(size.x - inset, size.y - inset)]:
		SheetStyle.rivet(self, at, 2.0)
