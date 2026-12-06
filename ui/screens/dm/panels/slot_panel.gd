class_name SlotPanel
extends DmPanel
## A reserved place in the command center for another phase's panel (intent queue, initiative, roll log).
## It says what will appear here, so a layout can already include it; the real panel replaces it when its
## phase registers (DmPanelRegistry.register with the same id).

var _what: String


func _init(slot_title: String = "Slot", what: String = "") -> void:
	super()
	title = slot_title
	_what = what


func build() -> void:
	var box := PanelContainer.new()
	box.theme_type_variation = &"Sunken"
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(box)
	var c := DmUi.column(UiTokens.SPACE_2)
	c.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(c)
	var t := DmUi.label(title, &"H3")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.add_child(t)
	var w := DmUi.label(_what, &"Muted", true)
	w.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.add_child(w)
	var hint := DmUi.label("This slot is ready: it fills in when that part of Lantern arrives.", &"Caption", true)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.add_child(hint)
