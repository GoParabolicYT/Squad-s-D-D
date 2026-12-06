class_name AppBus
extends Node
## Autoload `Bus`: app-wide requests between parts of the UI that shouldn't know about each other.
## A screen asks for a toast or another screen here; the app shell does it.

signal toast_requested(text: String, kind: StringName, action_label: String, action: Callable)
signal screen_requested(screen: StringName, params: Dictionary)
signal back_requested
signal diagnostics_toggled

const INFO := &"info"
const SUCCESS := &"success"
const WARNING := &"warning"
const ERROR := &"error"


## A short message in the corner. With an action ("Undo"), the toast shows a button for it.
func toast(text: String, kind: StringName = INFO, action_label: String = "", action: Callable = Callable()) -> void:
	toast_requested.emit(text, kind, action_label, action)


func go(screen: StringName, params: Dictionary = {}) -> void:
	screen_requested.emit(screen, params)


func back() -> void:
	back_requested.emit()
