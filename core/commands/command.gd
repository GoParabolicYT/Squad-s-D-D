class_name Command
extends RefCounted
## A request to change the game: "add 5 to the counter", later "move token A to C4" or "I climb the wall".
##
## Only the host runs commands, and it may refuse them. Commands aren't history: the events they produce are
## (docs/adr/0002-event-sourced-state.md). Types are namespaced: `feature.noun.verb`.

const MAX_TYPE_LENGTH := 64

var id: String = ""
var type: StringName = &""
var actor: String = ""   # the host overwrites this with the connection's identity (ADR 0005)
var at_ms: int = 0       # when the sender made it, by the sender's clock: informational only
var payload: Dictionary = {}


static func create(command_type: StringName, data: Dictionary = {}, by: String = "") -> Command:
	var c := Command.new()
	c.id = Ids.make("cmd_")
	c.type = command_type
	c.actor = by
	c.at_ms = int(Time.get_unix_time_from_system() * 1000.0)
	c.payload = data
	return c


func to_dict() -> Dictionary:
	return {"id": id, "type": String(type), "actor": actor, "at_ms": at_ms, "payload": payload}


## Rebuilds a command from network data, refusing anything malformed with a plain-English reason.
static func from_dict(d: Dictionary) -> Result:
	var cid := str(d.get("id", ""))
	var ctype := str(d.get("type", ""))
	var data: Variant = d.get("payload", {})
	if not Ids.is_valid(cid, "cmd_"):
		return Result.fail(&"bad_command", "A request arrived without a valid id, so it was ignored.")
	if ctype.is_empty() or ctype.length() > MAX_TYPE_LENGTH:
		return Result.fail(&"bad_command", "A request arrived without a valid type, so it was ignored.")
	if not (data is Dictionary):
		return Result.fail(&"bad_command", "A request arrived with unreadable details, so it was ignored.")
	var c := Command.new()
	c.id = cid
	c.type = StringName(ctype)
	c.actor = str(d.get("actor", ""))
	var at: Variant = d.get("at_ms", 0)
	c.at_ms = int(at) if at is int or at is float else 0  # whatever a client sends, never a script error
	c.payload = data
	return Result.success(c)
