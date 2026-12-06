class_name CounterModule
extends RefCounted
## The Phase 1 demo: one shared number that runs the whole Command -> Event -> Reducer -> UI loop, with
## undo and redo, over the networked path. Every later feature module (tokens, initiative, HP) has this
## shape: register commands and events, keep handlers read-only, keep reducers pure.

const ADD := &"demo.counter.add"
const SET := &"demo.counter.set"          # DM only
const CHANGED := &"demo.counter.changed"
const PATH := "demo/counter"
const LOWEST := -999
const HIGHEST := 999


static func register(reg: ActionRegistry) -> void:
	reg.command(ADD, _handle_add)
	reg.command(SET, _handle_set)
	reg.event(CHANGED, _reduce, _invert, _describe, _guard)


static func initial(state: Dictionary) -> void:
	var demo: Dictionary = state.get_or_add("demo", {})
	demo["counter"] = 0


static func value(state: Dictionary) -> int:
	return int(StateStore.read(state, PATH, 0))


# ------------------------------------------------------------------------------------------------ commands

static func _handle_add(state: Dictionary, cmd: Command, _ctx: CommandContext) -> Result:
	var amount := _whole_number(cmd.payload.get("amount"))
	if not amount.ok:
		return amount
	var by: int = amount.value
	if by == 0:
		return Result.fail(&"no_change", "Adding 0 wouldn't change anything.")
	var allowed := _in_range(value(state) + by)
	if not allowed.ok:
		return allowed
	return Result.success([{"type": CHANGED, "payload": {"by": by}}])


static func _handle_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can set the counter directly. You can still add to it.")
	var wanted := _whole_number(cmd.payload.get("value"))
	if not wanted.ok:
		return wanted
	var target: int = wanted.value
	var allowed := _in_range(target)
	if not allowed.ok:
		return allowed
	var current := value(state)
	if target == current:
		return Result.fail(&"no_change", "The counter is already %d." % current)
	# Stored as a relative change, so undoing it later still works if someone else has added since.
	return Result.success([{"type": CHANGED, "payload": {"by": target - current, "set_to": target}}])


static func _whole_number(raw: Variant) -> Result:
	if raw is int:
		return Result.success(raw)
	if raw is float:
		var f: float = raw
		if is_finite(f) and f == floorf(f) and absf(f) < 1e9:
			return Result.success(int(f))
	return Result.fail(&"not_a_number", "Enter a whole number, like 5 or -3.")


static func _in_range(n: int) -> Result:
	if n > HIGHEST:
		return Result.fail(&"too_high", "The counter can't go above %d." % HIGHEST)
	if n < LOWEST:
		return Result.fail(&"too_low", "The counter can't go below %d." % LOWEST)
	return Result.success(n)


# ------------------------------------------------------------------------------------------------ events

static func _reduce(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var demo: Dictionary = state.get_or_add("demo", {})
	demo["counter"] = int(demo.get("counter", 0)) + int(e.payload.get("by", 0))
	return PackedStringArray([PATH])


static func _invert(e: GameEvent) -> Array:
	return [{"type": CHANGED, "payload": {"by": -int(e.payload.get("by", 0))}}]


static func _guard(state: Dictionary, e: GameEvent) -> Result:
	return _in_range(value(state) + int(e.payload.get("by", 0)))


static func _describe(e: GameEvent) -> String:
	if e.payload.has("set_to"):
		return "Set the counter to %d" % int(e.payload["set_to"])
	var by := int(e.payload.get("by", 0))
	return ("Added %d to the counter" % by) if by >= 0 else ("Took %d off the counter" % -by)
