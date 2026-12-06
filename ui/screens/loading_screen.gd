class_name LoadingScreen
extends Control
## Shown while the app starts: the wordmark, a progress bar and what's happening now. Never a blank
## window, so a slow first start still looks alive.

var bar: ProgressBar
var status: Label


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = UiTokens.NIGHT
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UiTokens.SPACE_4)
	column.custom_minimum_size.x = 420
	center.add_child(column)
	var mark := Label.new()
	mark.text = "LANTERN"
	mark.theme_type_variation = &"Display"
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(mark)
	bar = ProgressBar.new()
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.custom_minimum_size.y = 8
	column.add_child(bar)
	status = Label.new()
	status.theme_type_variation = &"Muted"
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(status)


func set_progress(fraction: float, what: String) -> void:
	bar.value = clampf(fraction, 0.0, 1.0)
	status.text = what
