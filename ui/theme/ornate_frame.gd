class_name OrnateFrame
extends Control
## Gilt filigree over a panel: a thin inner rule and a bracket with a gem in each corner, plus an
## optional d20 crest on the top edge. Add it as the last child of a PanelContainer (usually the
## "Ornate" variation); it draws over the whole panel, not just its padding, and never takes the mouse.

var color := UiTokens.GOLD
var crest := false
var inset := 7.0


func _init(with_crest: bool = false, tint: Color = UiTokens.GOLD) -> void:
	crest = with_crest
	color = tint
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_FILL
	size_flags_vertical = Control.SIZE_FILL


func _ready() -> void:
	var parent := get_parent() as Control
	if parent != null:
		parent.resized.connect(queue_redraw)
	resized.connect(queue_redraw)


func _draw() -> void:
	var parent := get_parent() as Control
	var r := Rect2(-position, parent.size) if parent != null else Rect2(Vector2.ZERO, size)
	var inner := r.grow(-inset)
	draw_rect(inner, Color(color, 0.22), false, 1.0, true)
	var length := clampf(minf(inner.size.x, inner.size.y) * 0.12, 14.0, 34.0)
	Ornaments.corner(self, inner.position, Vector2(1, 1), length, Color(color, 0.9))
	Ornaments.corner(self, Vector2(inner.end.x, inner.position.y), Vector2(-1, 1), length, Color(color, 0.9))
	Ornaments.corner(self, Vector2(inner.position.x, inner.end.y), Vector2(1, -1), length, Color(color, 0.9))
	Ornaments.corner(self, inner.end, Vector2(-1, -1), length, Color(color, 0.9))
	if crest:
		var top := Vector2(r.position.x + r.size.x * 0.5, r.position.y)
		Ornaments.rule(self, top + Vector2(-70, 0), top + Vector2(70, 0), Color(color, 0.85), false)
		Ornaments.d20(self, top, 15.0, color, 1.4, UiTokens.LEATHER)
