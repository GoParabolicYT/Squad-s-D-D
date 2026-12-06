class_name PlaceholderScreen
extends Screen
## A screen that arrives in a later phase. It says what it will do and when, instead of a dead button.
## params: {"title", "phase", "text"}; the app registers each placeholder with its own (Router defaults).


func on_enter() -> void:
	var column := layout_with_bar(String(params.get("title", "Coming soon")), "Main menu")
	var center := CenterContainer.new()
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(center)
	var box := card()
	panel_of(box).custom_minimum_size.x = 560
	center.add_child(panel_of(box))
	box.add_child(label(String(params.get("title", "Coming soon")), &"H2"))
	box.add_child(label("Arrives in %s." % String(params.get("phase", "a later phase")), &"Muted"))
	box.add_child(label(String(params.get("text", "")), &"", true))
	var back := button("Back to the main menu", &"PrimaryButton", Bus.back)
	back.size_flags_horizontal = Control.SIZE_SHRINK_END
	box.add_child(back)
