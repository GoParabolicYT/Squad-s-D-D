class_name ActionRegistry
extends RefCounted
## What every command and event type means. Each feature module registers its own (see CounterModule):
##
##   command(type, handler)
##       handler(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result
##       Reads the state, never changes it. Result.value = Array of event specs:
##       [{"type": StringName, "payload": Dictionary}, ...]. Fail with a plain-English message to refuse.
##
##   event(type, reducer, inverse, describe, guard)
##       reducer(state: Dictionary, e: GameEvent) -> PackedStringArray of changed paths ("demo/counter").
##           Changes the state in place, deterministically: no clock, no dice, no files, no autoloads.
##       inverse(e: GameEvent) -> Array of event specs that undo e. Optional: without it e can't be undone.
##           Prefer relative changes (add -5) over absolute ones (set to 3) when others may act in between.
##       describe(e: GameEvent) -> String for history and undo labels ("Added 5 to the counter"). Optional.
##       guard(state: Dictionary, e: GameEvent) -> Result: may this event apply to this state? Optional.
##           Handlers validate their own events; guards protect undo and redo, which replay events later,
##           after others may have acted ("undo would push the counter past 999").

var _handlers: Dictionary[StringName, Callable] = {}
var _reducers: Dictionary[StringName, Callable] = {}
var _inverses: Dictionary[StringName, Callable] = {}
var _describers: Dictionary[StringName, Callable] = {}
var _guards: Dictionary[StringName, Callable] = {}
var _ambient: Dictionary[StringName, bool] = {}  # Phase 3: chatter that undo and redo step over


## Phase 3 spoiler firewall: every registry knows the placeholder a player is sent instead of an event
## they may not see (core/net/visibility.gd). It changes nothing; it only keeps the sequence numbers.
const HIDDEN_EVENT := &"net.hidden"
## ...and the fresh copy of one module's part of the table a player is sent instead of an event that module
## doesn't project itself (core/net/visibility.gd): it sets those roots, and Undo and Redo step over it.
const ROOT_EVENT := &"net.root"


func _init() -> void:
	_reducers[HIDDEN_EVENT] = _reduce_nothing
	_reducers[ROOT_EVENT] = _reduce_roots
	_describers[ROOT_EVENT] = _describe_roots
	_ambient[ROOT_EVENT] = true


func command(type: StringName, handler: Callable) -> ActionRegistry:
	assert(not _handlers.has(type), "command %s registered twice" % type)
	_handlers[type] = handler
	return self


func event(type: StringName, reducer: Callable, inverse: Callable = Callable(), describer: Callable = Callable(), guard: Callable = Callable()) -> ActionRegistry:
	assert(not _reducers.has(type), "event %s registered twice" % type)
	_reducers[type] = reducer
	if inverse.is_valid():
		_inverses[type] = inverse
	if describer.is_valid():
		_describers[type] = describer
	if guard.is_valid():
		_guards[type] = guard
	return self


## Phase 3: marks event types as table chatter (chat lines, typing): they're applied and kept like any
## event, but Undo and Redo step over them, so Ctrl+Z after "move a token, then say something" undoes the
## move. Opt-in, per event type.
func ambient(types: Array[StringName]) -> ActionRegistry:
	for t in types:
		_ambient[t] = true
	return self


func is_ambient(type: StringName) -> bool:
	return _ambient.has(type)


func has_command(type: StringName) -> bool:
	return _handlers.has(type)


func has_event(type: StringName) -> bool:
	return _reducers.has(type)


func handler_for(type: StringName) -> Callable:
	return _handlers.get(type, Callable())


func reducer_for(type: StringName) -> Callable:
	return _reducers.get(type, Callable())


func inverse_for(type: StringName) -> Callable:
	return _inverses.get(type, Callable())


func guard_for(type: StringName) -> Callable:
	return _guards.get(type, Callable())


func describe(e: GameEvent) -> String:
	var fn: Callable = _describers.get(e.type, Callable())
	return String(fn.call(e)) if fn.is_valid() else String(e.type)


func command_types() -> Array[StringName]:
	return _handlers.keys()


func event_types() -> Array[StringName]:
	return _reducers.keys()


static func _reduce_nothing(_state: Dictionary, _e: GameEvent) -> PackedStringArray:
	return PackedStringArray()


## What the table's log says for net.root: nothing about what changed, just that it's current.
static func _describe_roots(_e: GameEvent) -> String:
	return "The table caught up."


## net.root: payload {"roots": {"story/notes": {...}, ...}} replaces each of those parts of the state.
static func _reduce_roots(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var touched := PackedStringArray()
	var roots: Variant = e.payload.get("roots", {})
	if not (roots is Dictionary):
		return touched
	for path: Variant in roots:
		var value: Variant = (roots as Dictionary)[path]
		var parts := str(path).split("/", false)
		if parts.is_empty():
			continue
		var node := state
		for i in range(parts.size() - 1):
			var next: Variant = node.get(parts[i])
			if not (next is Dictionary):
				next = {}
				node[parts[i]] = next
			node = next
		node[parts[parts.size() - 1]] = (value as Dictionary).duplicate(true) if value is Dictionary else {}
		touched.append(str(path))
	return touched
