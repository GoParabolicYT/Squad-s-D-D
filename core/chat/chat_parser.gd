class_name ChatParser
extends RefCounted
## Turns what someone typed in the chat box into a chat command payload (ChatModule.POST), on their own PC,
## so typos are caught before anything is sent:
##
##   ChatParser.parse("/w Brisk meet me outside", people, "p_avander")
##     -> Ok({"kind": "whisper", "text": "meet me outside", "to": ["p_brisk"]})
##
## `people` is who is at the table: [{"actor", "name"}] (the lobby view's people). Names match whole and
## case-insensitively, the longest first ("/w Fahlawn'mi Greythorn hi"); a unique start of a name works
## too ("/w fah hi"). The DM is always reachable as "DM". "/help" gives {"kind": "help", "text": ...},
## which the chat box shows locally without sending anything.

const DM_ACTOR := "dm"


## `default_kind` is what plain text is ("say" in character, or "ooc" when the box is set to OOC).
static func parse(typed: String, people: Array = [], me: String = "", default_kind: String = "say", is_dm: bool = false) -> Result:
	var data := ChatModule.data()
	var text := typed.strip_edges()
	if text.is_empty():
		return _fail(&"empty", "empty")
	if not text.begins_with("/"):
		return Result.success({"kind": default_kind, "text": text})
	var name := text.substr(1).get_slice(" ", 0).to_lower()
	var rest := text.substr(1 + name.length()).strip_edges()
	var command := _command(name, data)
	if command.is_empty():
		return _fail(&"unknown_command", "unknown_command", {"name": name})
	var kind := String(command.get("kind", ""))
	var values := {"name": name, "usage": String(command.get("usage", ""))}
	if bool(command.get("dm_only", false)) and not is_dm:
		return _fail(&"dm_only", "dm_only")
	match kind:
		"help":
			return Result.success({"kind": "help", "text": help_text()})
		"roll":
			if rest.is_empty():
				return _fail(&"needs_dice", "needs_dice", values)
			return Result.success({"kind": "roll", "expr": rest, "hidden": bool(command.get("hidden", false))})
		"whisper":
			if bool(command.get("to_dm", false)):
				if rest.is_empty():
					return _fail(&"needs_text", "needs_text", values)
				return Result.success({"kind": "whisper", "text": rest, "to": [DM_ACTOR]})
			return _whisper(rest, people, me, values)
	if rest.is_empty():
		return _fail(&"needs_text", "needs_text", values)
	return Result.success({"kind": kind, "text": rest})


## Every command, one per line: "/r 1d20+5 — Roll dice for everyone to see."
static func help_text() -> String:
	var lines := PackedStringArray()
	for c: Variant in ChatModule.data().get("commands", []):
		var cmd: Dictionary = c
		lines.append("%s  —  %s" % [cmd.get("usage", ""), cmd.get("help", "")])
	return "\n".join(lines)


## The person `text` starts with: {"actor", "name", "rest"}, or {} when no name fits.
static func match_person(text: String, people: Array) -> Dictionary:
	var lower := text.to_lower()
	var best := {}
	for p: Variant in people:
		if not (p is Dictionary):
			continue
		var n := String((p as Dictionary).get("name", ""))
		var ln := n.to_lower()
		if ln.is_empty() or not lower.begins_with(ln):
			continue
		if lower.length() > ln.length() and lower[ln.length()] != " ":
			continue
		if best.is_empty() or ln.length() > String(best["name"]).length():
			best = {"actor": String((p as Dictionary).get("actor", "")), "name": n, "rest": text.substr(ln.length()).strip_edges()}
	if not best.is_empty():
		return best
	# A unique start of one name: "/w fah hello".
	var first := lower.get_slice(" ", 0)
	var found: Array[Dictionary] = []
	for p: Variant in people:
		if p is Dictionary and String((p as Dictionary).get("name", "")).to_lower().begins_with(first) and not first.is_empty():
			found.append(p as Dictionary)
	if found.size() == 1:
		return {"actor": String(found[0].get("actor", "")), "name": String(found[0].get("name", "")), "rest": text.substr(first.length()).strip_edges()}
	return {}


static func _whisper(rest: String, people: Array, me: String, values: Dictionary) -> Result:
	if rest.is_empty():
		return _fail(&"needs_text", "needs_text", values)
	var everyone: Array = people.duplicate()
	var has_dm := false
	for p: Variant in people:
		if p is Dictionary and String((p as Dictionary).get("actor", "")) == DM_ACTOR:
			has_dm = true
	if not has_dm:
		everyone.append({"actor": DM_ACTOR, "name": "DM"})
	var who := match_person(rest, everyone)
	if who.is_empty():
		var names := PackedStringArray()
		for p: Variant in everyone:
			if p is Dictionary and String((p as Dictionary).get("actor", "")) != me:
				names.append(String((p as Dictionary).get("name", "")))
		return _fail(&"no_such_person", "no_such_person", {"name": rest.get_slice(" ", 0), "names": ", ".join(names)})
	if String(who["actor"]) == me:
		return _fail(&"whisper_self", "whisper_self")
	if String(who["rest"]).is_empty():
		return _fail(&"needs_text", "needs_text", values)
	return Result.success({"kind": "whisper", "text": String(who["rest"]), "to": [String(who["actor"])]})


static func _command(name: String, data: Dictionary) -> Dictionary:
	for c: Variant in data.get("commands", []):
		var cmd: Dictionary = c
		if (cmd.get("names", []) as Array).has(name):
			return cmd
	return {}


static func _fail(code: StringName, key: String, values: Dictionary = {}) -> Result:
	return Result.fail(code, ChatModule.say(key, values))
