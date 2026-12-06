class_name StoreService
extends Node
## Autoload `Store`: the table as this screen sees it. The UI reads state and sends requests here and
## never touches the network, so a screen works the same for the DM, a player, and in tests.
##
## Behind it is a ClientSession (a seat at the table) that the Net service connects.

signal table_opened
signal table_closed
signal changed(path: String)
signal history_changed
signal refused(message: String)

var registry: ActionRegistry = Modules.registry()
var seat: ClientSession


func is_open() -> bool:
	return seat != null and seat.is_joined()


## Shows the table from `at`'s seat. `table_opened` fires once the host has welcomed it.
func open(at: ClientSession) -> void:
	close()
	seat = at
	seat.store.changed.connect(_on_changed)
	seat.store.history_changed.connect(_on_history_changed)
	seat.refused.connect(_on_refused)
	seat.joined.connect(_on_joined)
	seat.left.connect(close)
	if seat.is_joined():
		table_opened.emit()


func close() -> void:
	if seat == null:
		return
	seat.store.changed.disconnect(_on_changed)
	seat.store.history_changed.disconnect(_on_history_changed)
	seat.refused.disconnect(_on_refused)
	seat.joined.disconnect(_on_joined)
	seat.left.disconnect(close)
	seat = null
	table_closed.emit()


func value(path: String, default: Variant = null) -> Variant:
	return seat.store.get_value(path, default) if seat != null else default


## Asks the host to do something. A refusal arrives later through `refused` (and a toast).
func request(type: StringName, payload: Dictionary = {}) -> Result:
	if seat == null:
		return Result.fail(&"no_table", "Open a table first.")
	return seat.request(type, payload)


func undo() -> Result:
	return seat.undo() if seat != null else Result.fail(&"no_table", "Open a table first.")


func redo() -> Result:
	return seat.redo() if seat != null else Result.fail(&"no_table", "Open a table first.")


func describe(e: GameEvent) -> String:
	return registry.describe(e)


func _on_joined(_actor: String, _role: StringName) -> void:
	table_opened.emit()


func _on_changed(path: String) -> void:
	changed.emit(path)


func _on_history_changed() -> void:
	history_changed.emit()


func _on_refused(_type: StringName, _code: StringName, message: String) -> void:
	refused.emit(message)
