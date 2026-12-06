class_name MyStatsPanel
extends PanelContainer
## "My stats & inventory" (Phase 5.2): a side panel a player can open any time, also while the DM is
## setting the scene, with the compact sheet (every tab). Anchor it to the right edge of the table view;
## Close (or Esc) hides it. The table's newer side panel is SheetPanel (ui/widgets/sheet_panel.gd).

signal closed

var link: SheetLink
var id := ""
var view: SheetView


func setup(l: SheetLink, character_id: String) -> void:
	link = l
	id = character_id


func _ready() -> void:
	var sb := ThemeFactory.box(Color(SheetStyle.VELLUM, 0.98), Color(SheetStyle.BRASS, 0.7), UiTokens.RADIUS_M, 1, 0, 0)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 18
	add_theme_stylebox_override("panel", sb)
	custom_minimum_size.x = 600
	clip_contents = true
	add_child(SheetBackdrop.new())
	var margin := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_3)
	add_child(margin)
	var col := SheetKit.vbox(UiTokens.SPACE_2)
	margin.add_child(col)
	var head := SheetKit.hbox()
	var title := SheetStyle.banner("MY STATS & INVENTORY", UiTokens.SIZE_SMALL)
	head.add_child(title)
	head.add_child(SheetKit.spacer())
	var close_button := Button.new()
	close_button.text = "Close"
	close_button.tooltip_text = "Esc"
	SheetStyle.quiet_button(close_button)
	close_button.pressed.connect(close)
	head.add_child(close_button)
	col.add_child(head)
	view = SheetView.new()
	view.setup(link, id, true)
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(view)


func close() -> void:
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
