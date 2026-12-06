class_name GameEvent
extends RefCounted
## A fact that happened: "5 was added to the counter". Once accepted it is permanent history. Undo adds a
## new compensating event instead of deleting this one (docs/adr/0002-event-sourced-state.md).
## Types are namespaced and past tense: `feature.noun.past_tense`.

var id: String = ""
var seq: int = 0              # position in history: 1, 2, 3... (assigned by the host)
var type: StringName = &""
var actor: String = ""
var role: StringName = &""    # the role the actor acted in (dm / player)
var at_ms: int = 0            # host clock
var tx: String = ""           # the transaction: the id of the command that caused it
var undoes: String = ""       # set on undo events: the transaction they reverse
var redoes: String = ""       # set on redo events: the transaction they re-apply
var payload: Dictionary = {}


func to_dict() -> Dictionary:
	var d := {"id": id, "seq": seq, "type": String(type), "actor": actor, "role": String(role), "at_ms": at_ms, "tx": tx, "payload": payload}
	if not undoes.is_empty():
		d["undoes"] = undoes
	if not redoes.is_empty():
		d["redoes"] = redoes
	return d


static func from_dict(d: Dictionary) -> Result:
	var data: Variant = d.get("payload", {})
	var etype := String(d.get("type", ""))
	if etype.is_empty() or not (data is Dictionary) or int(d.get("seq", 0)) <= 0:
		return Result.fail(&"bad_event", "An update from the host couldn't be read.")
	var e := GameEvent.new()
	e.id = String(d.get("id", ""))
	e.seq = int(d.get("seq", 0))
	e.type = StringName(etype)
	e.actor = String(d.get("actor", ""))
	e.role = StringName(String(d.get("role", "")))
	e.at_ms = int(d.get("at_ms", 0))
	e.tx = String(d.get("tx", ""))
	e.undoes = String(d.get("undoes", ""))
	e.redoes = String(d.get("redoes", ""))
	e.payload = data
	return Result.success(e)


func is_undo() -> bool:
	return not undoes.is_empty()


func is_redo() -> bool:
	return not redoes.is_empty()
