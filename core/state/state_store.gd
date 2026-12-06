class_name StateStore
extends RefCounted
## The campaign state and the one loop that changes it: Command -> validate -> Event(s) -> reducer -> state.
##
## On the host (authoritative), dispatch() runs commands. On a client, apply_events() applies what the host
## sent; clients never run handlers. Both keep the same transaction index, so undo labels and permissions
## agree everywhere. State is a JSON-shaped Dictionary. Reducers report the paths they touched
## ("demo/counter"), which become fine-grained change signals for the UI.
##
## Undo and redo are built-in commands (core.undo / core.redo) that append compensating events:
## - the DM undoes the latest action at the table, whoever made it;
## - a player undoes their own latest action, until the DM acts after it.

signal events_applied(applied: Array[GameEvent])
signal changed(path: String)
signal history_changed

const UNDO := &"core.undo"
const REDO := &"core.redo"
## How far Undo reaches: the newest 25 actions at the table, and Redo brings back at most 25 (the owner's
## rule, 2026-12-06). Older actions stay in the history and the journal; the time machine goes back further.
const UNDO_DEPTH := 25
## The newest events kept in memory (the journal on disk keeps every one): enough for a whole session's recap,
## and a bound, so a long table (or a soak with bots) doesn't grow without end.
const HISTORY_KEEP := 5000
## ...and on a player's PC (ClientSession sets history_keep): its screens look back 80 events at most, Undo works
## from TX_KEEP transactions, and each event costs about 6-7 KB in memory (QA's soak), so a full 5000 would be
## about 30 MB that a friend's weaker PC doesn't need.
const PLAYER_HISTORY_KEEP := 1000
## "Do" transactions kept for Undo and Redo (they reach UNDO_DEPTH); older ones are forgotten here.
const TX_KEEP := 200
const MAX_EVENTS_PER_COMMAND := 256

var state: Dictionary = {}
var registry: ActionRegistry
var last_seq := 0
var history: Array[GameEvent] = []  # in memory for now; Phase 2 keeps it in the journal on disk
var history_keep := HISTORY_KEEP  # how many of the newest events this store keeps (HISTORY_KEEP, PLAYER_HISTORY_KEEP)
## Optional write-ahead sink, run before anything changes: func(events: Array[GameEvent]) -> Result.
## If it fails, the command is refused and the state is untouched (Phase 2.3 plugs the journal in here).
var journal: Callable = Callable()
## Debug guard: refuse (and report) handlers that change the state instead of returning events. It deep-copies
## and compares the whole state on every command (tens of ms on a big table), so it's opt-in: the test runner
## switches it on for every store (strict_default), and so does running with --strict-store.
var strict := strict_default
static var strict_default := "--strict-store" in OS.get_cmdline_user_args() or "--strict-store" in OS.get_cmdline_args()

var _txs: Dictionary = {}           # tx id -> {"tx", "actor", "role", "events": Array, "undone": bool, "seq"}
var _tx_order: Array[String] = []   # "do" transactions, oldest first (undo/redo transactions aren't listed)
var _redo: Dictionary = {}          # actor -> Array of undone tx ids, most recent last


func _init(reg: ActionRegistry, initial_state: Dictionary = {}) -> void:
	registry = reg
	state = initial_state.duplicate(true)


# ------------------------------------------------------------------------------------------------ host

## Runs a command (host only). Result.value = the Array[GameEvent] it produced, already applied.
func dispatch(cmd: Command, ctx: CommandContext) -> Result:
	var planned: Result
	match cmd.type:
		UNDO:
			planned = _plan_undo(ctx)
		REDO:
			planned = _plan_redo(ctx)
		_:
			planned = _plan_command(cmd, ctx)
	if not planned.ok:
		return planned
	var plan: Dictionary = planned.value
	var specs: Array = plan["specs"]
	if specs.size() > MAX_EVENTS_PER_COMMAND:
		return Result.fail(&"too_many_events", "That would change too many things at once (%d). Try a smaller step." % specs.size())
	var made: Array[GameEvent] = []
	for spec: Variant in specs:
		var e := _event_from_spec(spec, cmd, ctx, last_seq + made.size() + 1)
		if e == null:
			return Result.fail(&"bad_handler", "Lantern got confused handling \"%s\" and didn't apply it. Please report this." % cmd.type)
		e.undoes = String(plan.get("undoes", ""))
		e.redoes = String(plan.get("redoes", ""))
		made.append(e)
	if made.is_empty():
		return Result.success(made)
	if plan.has("undoes") or plan.has("redoes"):
		var allowed := _check_guards(made)
		if not allowed.ok:
			var verb := "undo" if plan.has("undoes") else "redo"
			return Result.fail(allowed.code, "Can't %s \"%s\": %s" % [verb, plan.get("label", "that"), allowed.message])
	if journal.is_valid():
		var saved: Result = journal.call(made)
		if saved == null or not saved.ok:
			return Result.fail(&"not_saved", "That wasn't applied because it couldn't be saved first: %s" % (saved.message if saved else "unknown problem"))
	_apply_all(made)
	return Result.success(made)


func _plan_command(cmd: Command, ctx: CommandContext) -> Result:
	if not registry.has_command(cmd.type):
		return Result.fail(&"unknown_command", "Lantern doesn't know how to do \"%s\" yet." % cmd.type)
	var before: Dictionary = state.duplicate(true) if strict else {}
	var r: Variant = registry.handler_for(cmd.type).call(state, cmd, ctx)
	if strict and not _same(state, before):
		state = before  # put the state back exactly as it was
		push_error("Handler for %s changed the state directly; handlers must only return events." % cmd.type)
		return Result.fail(&"handler_changed_state", "Lantern got confused handling \"%s\" and didn't apply it. Please report this." % cmd.type)
	if not (r is Result):
		return Result.fail(&"bad_handler", "Lantern got confused handling \"%s\" and didn't apply it. Please report this." % cmd.type)
	var res: Result = r
	if not res.ok:
		return res
	if not (res.value is Array):
		return Result.fail(&"bad_handler", "Lantern got confused handling \"%s\" and didn't apply it. Please report this." % cmd.type)
	return Result.success({"specs": res.value})


## Deep equality that also tells 3 from 3.0, so a handler can't sneak a change past the guard.
static func _same(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		return false
	match typeof(a):
		TYPE_DICTIONARY:
			var da: Dictionary = a
			var db: Dictionary = b
			if da.size() != db.size():
				return false
			for k: Variant in da:
				if not db.has(k) or not _same(da[k], db[k]):
					return false
			return true
		TYPE_ARRAY:
			var aa: Array = a
			var ab: Array = b
			if aa.size() != ab.size():
				return false
			for i in aa.size():
				if not _same(aa[i], ab[i]):
					return false
			return true
	return a == b


## Undo and redo replay events after others may have acted: try them on a copy, asking each guard first.
func _check_guards(evts: Array[GameEvent]) -> Result:
	var any_guard := false
	for e in evts:
		any_guard = any_guard or registry.guard_for(e.type).is_valid()
	if not any_guard:
		return Result.success()
	var sim: Dictionary = state.duplicate(true)
	for e in evts:
		var guard := registry.guard_for(e.type)
		if guard.is_valid():
			var verdict: Variant = guard.call(sim, e)
			if verdict is Result and not (verdict as Result).ok:
				return verdict
		registry.reducer_for(e.type).call(sim, e)
	return Result.success()


func _event_from_spec(spec: Variant, cmd: Command, ctx: CommandContext, seq: int) -> GameEvent:
	if not (spec is Dictionary):
		return null
	var s: Dictionary = spec
	var etype := StringName(String(s.get("type", "")))
	if not registry.has_event(etype) or not (s.get("payload", {}) is Dictionary):
		return null
	var e := GameEvent.new()
	e.id = Ids.make("evt_")
	e.seq = seq
	e.type = etype
	e.actor = ctx.actor
	e.role = ctx.role
	e.at_ms = ctx.now_ms
	e.tx = cmd.id
	# What clients will receive is JSON, so the host applies exactly the same (ints stay ints).
	e.payload = JsonUtil.round_trip(s.get("payload", {}))
	return e


# ------------------------------------------------------------------------------------------------ clients

## Applies events from the host (clients) or from the journal (replay). They must continue the sequence.
func apply_events(incoming: Array[GameEvent]) -> Result:
	var expect := last_seq + 1
	for e in incoming:
		if e.seq != expect:
			return Result.fail(&"out_of_sync", "Missed an update from the host (expected #%d, got #%d)." % [expect, e.seq])
		if not registry.has_event(e.type):
			return Result.fail(&"unknown_event", "The host sent an update this version of Lantern doesn't understand (%s)." % e.type)
		expect += 1
	_apply_all(incoming)
	return Result.success(incoming)


## Rebuilds everything from a list of events, starting from `initial_state`. Used for loading and rewind.
func replay(all_events: Array[GameEvent], initial_state: Dictionary = {}) -> Result:
	state = initial_state.duplicate(true)
	last_seq = 0
	history.clear()
	_txs.clear()
	_tx_order.clear()
	_redo.clear()
	return apply_events(all_events)


func _apply_all(evts: Array[GameEvent]) -> void:
	var touched := {}
	for e in evts:
		var reducer := registry.reducer_for(e.type)
		var paths: PackedStringArray = reducer.call(state, e)
		for p in paths:
			touched[p] = true
		last_seq = e.seq
		history.append(e)
		_index(e)
	if history.size() > history_keep + 500:  # trimmed in chunks: one slice per 500 events, not per event
		var kept: Array[GameEvent] = []
		kept.assign(history.slice(history.size() - history_keep))
		history = kept
	events_applied.emit(evts)
	for p: String in touched:
		changed.emit(p)
	history_changed.emit()


# ------------------------------------------------------------------------------------------------ undo / redo

func _index(e: GameEvent) -> void:
	if e.is_undo():
		var t: Dictionary = _txs.get(e.undoes, {})
		if not t.is_empty() and not bool(t["undone"]):
			t["undone"] = true
			var stack: Array = _redo.get_or_add(e.actor, [])
			stack.append(e.undoes)
			if stack.size() > UNDO_DEPTH:  # Redo reaches 25 steps forward, as Undo reaches 25 back
				stack.pop_front()
	elif e.is_redo():
		var t: Dictionary = _txs.get(e.redoes, {})
		if not t.is_empty() and bool(t["undone"]):
			t["undone"] = false
			var stack: Array = _redo.get_or_add(e.actor, [])
			stack.erase(e.redoes)
	elif registry.is_ambient(e.type) or e.type == ActionRegistry.HIDDEN_EVENT:
		return  # Phase 3: chatter (and hidden placeholders) are never what Undo or Redo acts on
	else:
		if not _txs.has(e.tx):
			_txs[e.tx] = {"tx": e.tx, "actor": e.actor, "role": e.role, "events": [], "undone": false, "seq": e.seq}
			_tx_order.append(e.tx)
			_redo[e.actor] = []  # a new action by this person clears what they could redo
			if _tx_order.size() > TX_KEEP + 50:
				_forget_old_txs()
		(_txs[e.tx]["events"] as Array).append(e)


## Drops the oldest transactions beyond TX_KEEP (far out of Undo's reach) and any Redo entries pointing at them.
func _forget_old_txs() -> void:
	var drop := _tx_order.size() - TX_KEEP
	for i in drop:
		_txs.erase(_tx_order[i])
	var kept: Array[String] = []
	kept.assign(_tx_order.slice(drop))
	_tx_order = kept
	for actor: Variant in _redo.keys():
		var stack: Array = _redo[actor]
		var live: Array = []
		for id: Variant in stack:
			if _txs.has(String(id)):
				live.append(id)
		_redo[actor] = live


## The transaction `actor` would undo next, or why they can't. Clients use it to label the Undo button.
## Only the newest UNDO_DEPTH actions at the table are in reach.
func undo_target(actor: String, role: StringName) -> Result:
	var oldest := maxi(_tx_order.size() - UNDO_DEPTH, 0)
	for i in range(_tx_order.size() - 1, oldest - 1, -1):
		var t: Dictionary = _txs[_tx_order[i]]
		if bool(t["undone"]):
			continue
		if role == CommandContext.DM:
			return Result.success(t)
		if String(t["actor"]) == actor:
			return Result.success(t)
		if StringName(t["role"]) == CommandContext.DM:
			return Result.fail(&"dm_acted", "The DM has acted since then, so only the DM can undo that now.")
	if oldest > 0:
		return Result.fail(&"undo_limit", "Undo goes back %d actions, and that's as far as it goes. (Older ones are still in the campaign's history: the time machine can go back further.)" % UNDO_DEPTH)
	return Result.fail(&"nothing_to_undo", "There's nothing to undo.")


func redo_target(actor: String) -> Result:
	var stack: Array = _redo.get(actor, [])
	if stack.is_empty():
		return Result.fail(&"nothing_to_redo", "There's nothing to redo.")
	var t: Dictionary = _txs.get(String(stack.back()), {})
	if t.is_empty() or not bool(t["undone"]):
		return Result.fail(&"nothing_to_redo", "There's nothing to redo.")
	return Result.success(t)


func _plan_undo(ctx: CommandContext) -> Result:
	var target := undo_target(ctx.actor, ctx.role)
	if not target.ok:
		return target
	var t: Dictionary = target.value
	var evts: Array = t["events"]
	var specs: Array = []
	for i in range(evts.size() - 1, -1, -1):
		var e: GameEvent = evts[i]
		var inverse := registry.inverse_for(e.type)
		if not inverse.is_valid():
			return Result.fail(&"cannot_undo", "\"%s\" can't be undone." % describe_tx(t))
		var undo_specs: Array = inverse.call(e)
		specs.append_array(undo_specs)
	return Result.success({"specs": specs, "undoes": t["tx"], "label": describe_tx(t)})


func _plan_redo(ctx: CommandContext) -> Result:
	var target := redo_target(ctx.actor)
	if not target.ok:
		return target
	var t: Dictionary = target.value
	var specs: Array = []
	for e: GameEvent in t["events"]:
		specs.append({"type": e.type, "payload": e.payload.duplicate(true)})
	return Result.success({"specs": specs, "redoes": t["tx"], "label": describe_tx(t)})


## "Added 5 to the counter": the description of a transaction's first event.
func describe_tx(t: Dictionary) -> String:
	var evts: Array = t.get("events", [])
	return registry.describe(evts[0] as GameEvent) if not evts.is_empty() else "that"


## Every "do" transaction, oldest first: {"tx", "actor", "role", "events", "undone", "seq"}.
func transactions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _tx_order:
		out.append(_txs[id])
	return out


# ------------------------------------------------------------------------------------------------ snapshots

## What a newly joined client needs. Phase 3 sends a per-player projection instead of everything.
func to_snapshot() -> Dictionary:
	var evts: Array = []
	for e in history:
		evts.append(e.to_dict())
	return {"state": state.duplicate(true), "last_seq": last_seq, "history": evts}


func load_snapshot(snap: Dictionary) -> Result:
	var raw: Variant = snap.get("state", {})
	if not (raw is Dictionary):
		return Result.fail(&"bad_snapshot", "The table's state couldn't be read.")
	var loaded: Array[GameEvent] = []
	for d: Variant in snap.get("history", []):
		var r := GameEvent.from_dict(d as Dictionary if d is Dictionary else {})
		if not r.ok:
			return r
		loaded.append(r.value)
	state = (raw as Dictionary).duplicate(true)
	last_seq = int(snap.get("last_seq", 0))
	history = loaded
	_txs.clear()
	_tx_order.clear()
	_redo.clear()
	for e in loaded:
		_index(e)
	history_changed.emit()
	for key: String in state:
		changed.emit(key)
	return Result.success()


# ------------------------------------------------------------------------------------------------ reading

## Does a change at `changed_path` affect what's shown from `watched`? ("demo" changes "demo/counter".)
static func touches(changed_path: String, watched: String) -> bool:
	return changed_path.is_empty() or changed_path == watched or watched.begins_with(changed_path + "/") or changed_path.begins_with(watched + "/")


func get_value(path: String, default: Variant = null) -> Variant:
	return read(state, path, default)


## state["a"]["b"] for path "a/b", or `default` when any step is missing.
static func read(from: Dictionary, path: String, default: Variant = null) -> Variant:
	var node: Variant = from
	for key in path.split("/", false):
		if not (node is Dictionary) or not (node as Dictionary).has(key):
			return default
		node = (node as Dictionary)[key]
	return node
