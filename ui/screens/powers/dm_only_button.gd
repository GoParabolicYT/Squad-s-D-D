class_name DmOnlyButton
extends Button
## A button only the DM sees: it follows the table view's link (TableLink.is_dm), so it appears when the DM's
## table binds and hides for players. Hiding it also closes its drawer.

var view: Node3D = null
var drawer: Control = null


func _process(_delta: float) -> void:
	var l: Variant = view.get("link") if view != null and is_instance_valid(view) else null
	var dm := l is TableLink and (l as TableLink).is_dm
	if visible != dm:
		visible = dm
		if not dm:
			set_pressed_no_signal(false)
			if drawer != null:
				drawer.visible = false
