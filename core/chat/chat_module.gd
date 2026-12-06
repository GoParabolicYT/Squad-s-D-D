class_name ChatModule
extends RefCounted
## Table chat (MASTER_PLAN 3.10): in character, out of character, actions (/me), whispers, the DM's
## broadcasts, dice rolls (/r 1d20+5) and emoji reactions. It works in every phase of the table, including
## while the DM sets the scene, so players can always talk.
##
##   Modules.registry():      ChatModule.register(reg)            # or register(reg, DiceRoller.roll)
##   Modules.initial_state(): ChatModule.initial(state)
##   A chat box:              ChatParser.parse(typed, lobby people, my actor) -> payload; client.request(POST, payload)
##
## state["chat"] = {"log": [message, ...]} (the newest MAX_LOG), where a message is
##   {"id", "at_ms", "from", "role", "kind": say|ooc|emote|whisper|broadcast|roll, "text",
##    "to": [actors] (whispers), "roll": {"expr", "total", "detail"} (rolls), "reactions": {emoji: [actors]},
##    "vis": a Vis rule (core/story/vis.gd): everyone, or players [from + to] for whispers and hidden rolls}
## Every event about a message carries the message's rule as payload "vis", so the spoiler firewall can
## hold a whisper back from everyone else; project() is the per-player view of the log.
##
## Dice: register(reg, roller) takes `roller(expr: String) -> Result` with value {"total": int, "detail":
## String, "rolls": Array}. core/dice provides the real one; until then default_roll() rolls with Crypto.

const POST := &"chat.message.post"
const REMOVE := &"chat.message.remove"
const REACT := &"chat.reaction.toggle"
const POSTED := &"chat.message.posted"
const REMOVED := &"chat.message.removed"
const REACTED := &"chat.reaction.toggled"
## Only on a player's PC: a post they may not read (a whisper to others) that trimmed the log (hidden_event).
const TRIMMED := &"chat.log.trimmed"

const ROOT := "chat"
const DATA_PATH := "res://core/chat/data/chat.json"
const KINDS: Array[String] = ["say", "ooc", "emote", "whisper", "broadcast", "roll"]
## Every chat event carries its message's rule as payload "vis", so the spoiler firewall may send the event
## itself to whoever the rule names (core/net/visibility.gd) instead of a whole fresh snapshot.
const EVENTS_CARRY_VIS := true
## How many messages the log keeps. A constant, not data: reducers never read files (ADR 0002), and every
## table must trim the same way or replays would differ.
const MAX_LOG := 300
## Chat is table chatter: Undo and Redo step over it (ActionRegistry.ambient), so Ctrl+Z after "move a token,
## then say something" undoes the move and the chat line stays. Delete a line with REMOVE instead.
const AMBIENT: Array[StringName] = [POSTED, REMOVED, REACTED, TRIMMED]
## Commands the host should let through in any phase and, for "ooc", from spectators (see the report).
const ALWAYS_ALLOWED: Array[StringName] = [POST, REMOVE, REACT]

static func register(reg: ActionRegistry, roller: Callable = Callable()) -> void:
	reg.command(POST, _handle_post.bind(roller if roller.is_valid() else default_roll))
	reg.command(REMOVE, _handle_remove)
	reg.command(REACT, _handle_react)
	reg.event(POSTED, _reduce_posted, _invert_posted, _describe)
	reg.event(REMOVED, _reduce_removed, _invert_removed, _describe)
	reg.event(REACTED, _reduce_reacted, _invert_reacted, _describe)
	reg.event(TRIMMED, _reduce_trimmed, Callable(), _describe)
	reg.ambient(AMBIENT)


static func initial(state: Dictionary) -> void:
	state["chat"] = {"log": []}


## The module's data file. Read each time (it's small): a static cache would outlive the tests and show up
## as leaks at exit (docs/adr/0006-no-self-type-checks.md).
static func data() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	return r.value if r.ok and r.value is Dictionary else {}


static func limit(key: String) -> int:
	return int((data().get("limits", {}) as Dictionary).get(key, 0))


## A plain-English line from chat.json's "text", with {placeholders} filled in.
static func say(key: String, values: Dictionary = {}) -> String:
	return String((data().get("text", {}) as Dictionary).get(key, key)).format(values)


static func log_of(state: Dictionary) -> Array:
	var raw: Variant = StateStore.read(state, ROOT + "/log", [])
	return raw if raw is Array else []


## The chat as `viewer` ({"id": actor, "role"}, as in Vis) may see it: whispers and hidden rolls only for
## the people in them (and the DM).
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var out: Array = []
	for m: Variant in log_of(state):
		if m is Dictionary and Vis.can_see((m as Dictionary).get("vis"), viewer, state):
			var line := (m as Dictionary).duplicate(true)
			# Like the firewall's copy of a chat event (Visibility drops "vis" from what it sends), so a
			# player's chat is the same whether it came as events or in a snapshot (the stress census).
			if not Vis.is_dm(viewer):
				line.erase("vis")
			out.append(line)
	return {"log": out}


## Who may see what: everyone, or the sender and the people addressed (the DM always sees everything).
static func rule_for(message: Dictionary) -> Dictionary:
	var kind := String(message.get("kind", ""))
	var hidden_roll := kind == "roll" and bool(message.get("hidden", false))
	if kind == "whisper" or hidden_roll:
		var who: Array = [String(message.get("from", ""))]
		for a: Variant in message.get("to", []):
			if not who.has(String(a)):
				who.append(String(a))
		return Vis.players(who)
	return Vis.everyone()


# ------------------------------------------------------------------------------------------------ showing

## One line for a chat box (RichTextLabel with BBCode). `names` maps actor -> display name.
static func line_bbcode(m: Dictionary, names: Dictionary = {}) -> String:
	var who := _esc(String(names.get(m.get("from", ""), m.get("from", "?"))))
	var text := _esc(String(m.get("text", "")))
	match String(m.get("kind", "")):
		"ooc":
			return "[color=#aca28c][OOC] [b]%s[/b]: %s[/color]" % [who, text]
		"emote":
			return "[i][color=#e3ac5c]%s %s[/color][/i]" % [who, text]
		"whisper":
			var to := PackedStringArray()
			for a: Variant in m.get("to", []):
				to.append(_esc(String(names.get(a, a))))
			return "[color=#92b6e6][b]%s[/b] → %s (whisper): %s[/color]" % [who, ", ".join(to), text]
		"broadcast":
			return "[color=#e8b64f][b]DM to everyone:[/b] %s[/color]" % text
		"roll":
			var roll: Dictionary = m.get("roll", {})
			return "[color=#86c48f][b]%s[/b] rolls %s: [b]%d[/b]  (%s)%s[/color]" % [who, _esc(String(roll.get("expr", ""))), int(roll.get("total", 0)), _esc(String(roll.get("detail", ""))), "  [i]only you and the DM[/i]" if bool(m.get("hidden", false)) else ""]
	return "[b]%s[/b]: %s" % [who, text]


## A payload value as text: strings as they are, anything else a client might send (null, numbers, lists)
## as "", so a malformed command is refused with a plain reason instead of a script error on the host.
static func text_of(v: Variant) -> String:
	return String(v) if v is String or v is StringName else ""


## Text someone typed can't smuggle formatting into the chat box.
static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


# ------------------------------------------------------------------------------------------------ commands

static func _handle_post(state: Dictionary, cmd: Command, ctx: CommandContext, roller: Callable) -> Result:
	var p := cmd.payload
	var kind := text_of(p.get("kind", "say"))  # stress campaign: whatever a client sends, never a script error
	if not KINDS.has(kind):
		return Result.fail(&"bad_kind", say("bad_kind"))
	if ctx.role == CommandContext.SPECTATOR and not (data().get("spectator_kinds", ["ooc"]) as Array).has(kind):
		return Result.fail(&"spectator", say("spectator"))
	if kind == "broadcast" and not ctx.is_dm():
		return Result.fail(&"dm_only", say("dm_only"))
	var message := {"id": cmd.id, "at_ms": ctx.now_ms, "from": ctx.actor, "role": String(ctx.role), "kind": kind, "reactions": {}}
	if kind == "roll":
		var expr := _clean(text_of(p.get("expr", ""))).left(80)
		if expr.is_empty():
			return Result.fail(&"bad_dice", say("bad_dice", {"expr": expr}))
		if not roller.is_valid():
			return Result.fail(&"no_roller", say("no_roller"))
		var rolled: Variant = roller.call(expr)
		if not (rolled is Result):
			return Result.fail(&"no_roller", say("no_roller"))
		var r: Result = rolled
		if not r.ok:
			return r
		var v: Dictionary = r.value
		message["roll"] = {"expr": expr, "total": int(v.get("total", 0)), "detail": String(v.get("detail", ""))}
		message["text"] = ""
		message["hidden"] = p.get("hidden", false) is bool and bool(p.get("hidden", false))
	else:
		var text := _clean(text_of(p.get("text", "")))
		if text.is_empty():
			return Result.fail(&"empty", say("empty"))
		if text.length() > limit("max_text"):
			return Result.fail(&"too_long", say("too_long", {"count": text.length(), "max": limit("max_text")}))
		message["text"] = text
	if kind == "whisper":
		var to: Array = []
		for a: Variant in (p.get("to", []) as Array if p.get("to") is Array else []):
			var actor := text_of(a).strip_edges().left(64)
			if not actor.is_empty() and actor != ctx.actor and not to.has(actor):
				to.append(actor)
		if to.is_empty():
			return Result.fail(&"no_one_to_whisper", say("no_one_to_whisper"))
		message["to"] = to.slice(0, limit("max_whisper_targets"))
	var entries := log_of(state)
	# A running number per message, so every PC can trim the log at the same line (below).
	var last: Variant = entries.back() if not entries.is_empty() else null
	message["n"] = int((last as Dictionary).get("n", entries.size() - 1)) + 1 if last is Dictionary else 0
	message["vis"] = rule_for(message)
	var payload := {"message": message, "vis": message["vis"]}
	# Where the log starts after this post, worked out here with every message in view: a player's PC
	# never sees the whispers it isn't in, so trimming by count there kept older lines than the DM's PC did
	# (the stress campaign's chat desyncs). The reducer trims to this mark on every PC alike.
	if entries.size() + 1 > MAX_LOG:
		var first: Variant = entries[entries.size() + 1 - MAX_LOG]
		if first is Dictionary:
			var fd: Dictionary = first
			payload["trim_to"] = {"n": int(fd["n"])} if fd.has("n") else {"id": String(fd.get("id", "")), "at_ms": int(fd.get("at_ms", 0))}
	return Result.success([{"type": POSTED, "payload": payload}])


static func _handle_remove(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var id := text_of(cmd.payload.get("id", ""))
	var at := _index_of(state, id)
	if at < 0:
		return Result.fail(&"no_message", say("no_message"))
	var m: Dictionary = log_of(state)[at]
	if not ctx.is_dm() and String(m.get("from", "")) != ctx.actor:
		return Result.fail(&"not_yours", say("not_yours"))
	return Result.success([{"type": REMOVED, "payload": {"id": id, "index": at, "message": m.duplicate(true), "vis": m.get("vis", Vis.everyone())}}])


static func _handle_react(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var id := text_of(cmd.payload.get("id", ""))
	var emoji := text_of(cmd.payload.get("emoji", ""))
	if not (data().get("reactions", []) as Array).has(emoji):
		return Result.fail(&"bad_reaction", say("bad_reaction"))
	var at := _index_of(state, id)
	if at < 0:
		return Result.fail(&"no_message", say("no_message"))
	var m: Dictionary = log_of(state)[at]
	if not Vis.can_see(m.get("vis"), {"id": ctx.actor, "role": String(ctx.role)}, state):
		return Result.fail(&"cant_see", say("cant_see"))
	var reacted: Array = (m.get("reactions", {}) as Dictionary).get(emoji, [])
	return Result.success([{"type": REACTED, "payload": {"id": id, "emoji": emoji, "actor": ctx.actor, "on": not reacted.has(ctx.actor), "vis": m.get("vis", Vis.everyone())}}])


# ------------------------------------------------------------------------------------------------ events

static func _reduce_posted(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var chat: Dictionary = state.get_or_add("chat", {"log": []})
	var entries: Array = chat.get_or_add("log", [])
	var m: Dictionary = (e.payload.get("message", {}) as Dictionary).duplicate(true)
	var index := int(e.payload.get("index", -1))
	if index >= 0 and index <= entries.size():
		entries.insert(index, m)
	else:
		entries.append(m)
	var trim: Variant = e.payload.get("trim_to")
	if trim is Dictionary:
		entries = _trimmed_to(entries, trim as Dictionary)
		chat["log"] = entries
	if entries.size() > MAX_LOG:
		chat["log"] = entries.slice(entries.size() - MAX_LOG)
	return PackedStringArray([ROOT])


## The log from the mark on: from the marked message when this PC has it, else from the first line no older
## than it (the mark may be a whisper this PC never saw).
static func _trimmed_to(entries: Array, mark: Dictionary) -> Array:
	if mark.has("n"):
		var keep: Array = []
		for m: Variant in entries:
			if m is Dictionary and int((m as Dictionary).get("n", -1)) >= int(mark["n"]):
				keep.append(m)
		return keep
	var id := String(mark.get("id", ""))
	for i in entries.size():
		if entries[i] is Dictionary and String((entries[i] as Dictionary).get("id", "")) == id:
			return entries.slice(i)
	var at := int(mark.get("at_ms", 0))
	for i in entries.size():
		if entries[i] is Dictionary and int((entries[i] as Dictionary).get("at_ms", 0)) >= at:
			return entries.slice(i)
	return []


## What the spoiler firewall sends a player for a post they may not read (core/net/visibility.gd): no line,
## only the trim that post made, else their log would keep a line the host's had already dropped (run 3's
## desyncs). {} when the post trimmed nothing: a plain placeholder does.
static func hidden_event(e: Dictionary) -> Dictionary:
	var p: Variant = e.get("payload", {})
	if not (p is Dictionary) or not ((p as Dictionary).get("trim_to") is Dictionary):
		return {}
	return {"type": String(TRIMMED), "payload": {"trim_to": ((p as Dictionary)["trim_to"] as Dictionary).duplicate()}}


static func _reduce_trimmed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var trim: Variant = e.payload.get("trim_to")
	if not (trim is Dictionary):
		return PackedStringArray()
	var chat: Dictionary = state.get_or_add("chat", {"log": []})
	chat["log"] = _trimmed_to(chat.get_or_add("log", []) as Array, trim as Dictionary)
	return PackedStringArray([ROOT])


static func _reduce_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var at := _index_of(state, String(e.payload.get("id", "")))
	if at >= 0:
		log_of(state).remove_at(at)
	return PackedStringArray([ROOT])


static func _reduce_reacted(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var at := _index_of(state, String(e.payload.get("id", "")))
	if at < 0:
		return PackedStringArray()
	var m: Dictionary = log_of(state)[at]
	var reactions: Dictionary = m.get_or_add("reactions", {})
	var emoji := String(e.payload.get("emoji", ""))
	var actor := String(e.payload.get("actor", ""))
	var who: Array = reactions.get_or_add(emoji, [])
	if bool(e.payload.get("on", true)):
		if not who.has(actor):
			who.append(actor)
	else:
		who.erase(actor)
		if who.is_empty():
			reactions.erase(emoji)
	return PackedStringArray([ROOT])


static func _invert_posted(e: GameEvent) -> Array:
	var m: Dictionary = e.payload.get("message", {})
	return [{"type": REMOVED, "payload": {"id": m.get("id", ""), "index": -1, "message": m.duplicate(true), "vis": e.payload.get("vis", Vis.everyone())}}]


static func _invert_removed(e: GameEvent) -> Array:
	return [{"type": POSTED, "payload": {"message": (e.payload.get("message", {}) as Dictionary).duplicate(true), "index": int(e.payload.get("index", -1)), "vis": e.payload.get("vis", Vis.everyone())}}]


static func _invert_reacted(e: GameEvent) -> Array:
	var p := e.payload.duplicate(true)
	p["on"] = not bool(e.payload.get("on", true))
	return [{"type": REACTED, "payload": p}]


static func _describe(e: GameEvent) -> String:
	match e.type:
		POSTED:
			var kind := String((e.payload.get("message", {}) as Dictionary).get("kind", "say"))
			return "Rolled dice in chat" if kind == "roll" else ("Whispered" if kind == "whisper" else "Sent a chat message")
		REMOVED:
			return "Deleted a chat message"
		TRIMMED:
			return "Older chat lines scrolled away"
	return "Reacted to a chat message" if bool(e.payload.get("on", true)) else "Took back a reaction"


# ------------------------------------------------------------------------------------------------ dice (until core/dice)

## Rolls "1d20+5", "2d6+1d4-1", "d20" with the operating system's cryptographic randomness.
## Value: {"total": int, "detail": "1d20 (14) + 5", "rolls": [14]}.
static func default_roll(expr: String) -> Result:
	var parsed := parse_dice(expr)
	if not parsed.ok:
		return parsed
	var crypto := Crypto.new()
	var total := 0
	var all_rolls: Array = []
	var parts := PackedStringArray()
	for term: Dictionary in parsed.value:
		var sgn: int = term["sign"]
		if int(term["sides"]) == 0:
			total += sgn * int(term["count"])
			parts.append(("- " if sgn < 0 else "+ ") + str(term["count"]))
			continue
		var rolls := PackedStringArray()
		for i in int(term["count"]):
			# Phase 6 (Phase 1 session): on the DM's PC with a table open, every die comes from the table's
			# one dice host (committed and receipted, like every other roll at the table).
			var r := TableDice.die(int(term["sides"])) if TableDice.active() else _fair(crypto, int(term["sides"]))
			all_rolls.append(r)
			rolls.append(str(r))
			total += sgn * r
		parts.append(("- " if sgn < 0 else "+ ") + "%dd%d (%s)" % [term["count"], term["sides"], ", ".join(rolls)])
	var detail := " ".join(parts).trim_prefix("+ ")
	return Result.success({"total": total, "detail": detail, "rolls": all_rolls})


## [{"sign": 1|-1, "count": n, "sides": s (0 for a plain number)}] for "2d6+1d4-1".
static func parse_dice(expr: String) -> Result:
	var clean := expr.to_lower().replace(" ", "")
	var bad := Result.fail(&"bad_dice", say("bad_dice", {"expr": expr.strip_edges()}))
	if RegEx.create_from_string("[0-9][ \\t]+[0-9]").search(expr) != null:
		return bad  # "1d20 5" is a typo, not a d205
	var re := RegEx.create_from_string("^([+-]?)(\\d*)d(\\d+)|^([+-]?)(\\d+)")
	var terms: Array[Dictionary] = []
	var at := 0
	var dice := 0
	while at < clean.length():
		var m := re.search(clean.substr(at))
		if m == null or m.get_string().is_empty():
			return bad
		if terms.size() > 0 and m.get_string(1).is_empty() and m.get_string(4).is_empty():
			return bad  # "1d20 5": terms must be joined by + or -
		var term := {}
		if not m.get_string(3).is_empty():
			var count := int(m.get_string(2)) if not m.get_string(2).is_empty() else 1
			var sides := int(m.get_string(3))
			if count < 1 or sides < 2 or sides > limit("max_sides"):
				return bad
			dice += count
			term = {"sign": -1 if m.get_string(1) == "-" else 1, "count": count, "sides": sides}
		else:
			var n := int(m.get_string(5))
			if n > limit("max_modifier"):
				return bad
			term = {"sign": -1 if m.get_string(4) == "-" else 1, "count": n, "sides": 0}
		terms.append(term)
		at += m.get_string().length()
	if terms.is_empty() or terms.size() > limit("max_terms"):
		return bad
	if dice > limit("max_dice"):
		return Result.fail(&"too_many_dice", say("too_many_dice", {"max": limit("max_dice")}))
	return Result.success(terms)


## 1..sides without modulo bias.
static func _fair(crypto: Crypto, sides: int) -> int:
	var cap := (4294967296 / sides) * sides
	while true:
		var r := crypto.generate_random_bytes(4).decode_u32(0)
		if r < cap:
			return r % sides + 1
	return 1


static func _index_of(state: Dictionary, id: String) -> int:
	var entries := log_of(state)
	for i in range(entries.size()):
		if entries[i] is Dictionary and String((entries[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


static func _clean(raw: String) -> String:
	var out := ""
	for ch: String in raw.strip_edges():
		var c := ch.unicode_at(0)
		if c >= 32 or c == 10:
			out += ch
	return out.strip_edges()
