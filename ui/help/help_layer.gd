class_name HelpLayer
extends CanvasLayer
## Help everywhere (being built): F1 and the "?" button open the Help bar, F2 the action tree, and the coach's
## hints show at the bottom. The app adds one of these over every screen.

const LAYER := 90


func _init() -> void:
	layer = LAYER
	name = "Help"


func _enter_tree() -> void:
	add_to_group(Actions.HELP_GROUP)


## Calls `method` on the help layer that's in the tree, if there is one.
static func call_on_layer(method: StringName, args: Array = []) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var layer := tree.get_first_node_in_group(Actions.HELP_GROUP)
	if layer != null and layer.has_method(method):
		layer.callv(method, args)


func open_help(_query: String = "") -> void:
	pass
