class_name MyStatsPanel
extends PanelContainer
## "My stats & inventory" (Phase 5.2): a side panel a player can open any time, also while the DM is
## setting the scene, with the compact sheet (Main, Inventory, Spells). Anchor it to the right edge of the
## table view; Close (or Esc) hides it.

signal closed

var link: SheetLink
var id := ""
var view: SheetView


func setup(l: SheetLink, character_id: String) -> void:
	link = l
	id = character_id


func _ready() -> void:
	theme_type_variation = &"HudTray"
	add_theme_stylebox_override("panel", ThemeFactory.box(Color(UiTokens.SURFACE, 0.97), UiTokens.BORDER_STRONG, UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_3))
	custom_minimum_size.x = 600
	var col := SheetKit.vbox(UiTokens.SPACE_2)
	add_child(col)
	var head := SheetKit.hbox()
	head.add_child(SheetKit.label("MY STATS & INVENTORY", &"Banner"))
	head.add_child(SheetKit.spacer())
	head.add_child(SheetKit.small_button("Close", close, "Esc"))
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
