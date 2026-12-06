class_name OrnateDivider
extends Control
## A gilt rule that fades at both ends, with a gem in the middle: the dividers in menus and dialogs.

var color := UiTokens.GOLD
var gem := true


func _init(with_gem: bool = true, tint: Color = UiTokens.GOLD) -> void:
	gem = with_gem
	color = tint
	custom_minimum_size = Vector2(80, 14)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)


func _draw() -> void:
	var y := size.y * 0.5
	Ornaments.rule(self, Vector2(0, y), Vector2(size.x, y), Color(color, 0.8), gem)
