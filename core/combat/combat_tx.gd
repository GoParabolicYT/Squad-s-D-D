class_name CombatTx
extends RefCounted
## One combat command's events, built step by step on a scratch copy of the state.
##
## A combat step often changes several homes at once: an attack writes the log, the monster's token HP and a
## PC's sheet. Each step is planned against a copy (`sim`) that already holds the steps before it, so the
## second hit of a multi-type attack sees the HP the first one left. The handler returns `specs`; the
## StateStore applies them for real (and undo reverses all of them together, as one transaction).
##
## Other modules' changes go through their own command handlers (`sub`), found in the registry, so their
## rules, checks and audit trails stay theirs: combat never writes a PC's HP itself.

const SIM_ROOTS: Array[String] = ["combat", "heroes", "table"]

var reg: ActionRegistry
var cmd: Command
var ctx: CommandContext
var sim: Dictionary
var specs: Array = []
## False when a spec replaces the whole battle (starting a fight): front-loaded log lines would land in the old one.
var front_ok := true
var _subs := 0
var _ids := 0
var _front := 0


func _init(registry: ActionRegistry, state: Dictionary, command: Command, context: CommandContext) -> void:
	reg = registry
	cmd = command
	ctx = context
	# Only the roots combat's events touch are deep-copied; the rest is shared read-only.
	sim = state.duplicate(false)
	for k: String in SIM_ROOTS:
		if state.get(k) is Dictionary:
			sim[k] = (state[k] as Dictionary).duplicate(true)


## A fresh id for something this command creates, derived from the command id (no clock, no dice).
func new_id(prefix: String) -> String:
	_ids += 1
	return "%s%s_%d" % [prefix, cmd.id.right(10).to_lower(), _ids]


## Adds an event spec and applies it to the scratch copy.
func add(spec: Dictionary) -> void:
	if spec.is_empty():
		return
	specs.append(spec)
	var type := StringName(String(spec.get("type", "")))
	var reducer := reg.reducer_for(type)
	if not reducer.is_valid():
		return
	var e := GameEvent.new()
	e.type = type
	e.actor = ctx.actor
	e.role = ctx.role
	e.at_ms = ctx.now_ms
	e.tx = cmd.id
	e.payload = JsonUtil.round_trip(spec.get("payload", {}))
	reducer.call(sim, e)


## Adds a spec at the front of the list (after earlier front specs): the log line goes first, so the undo label
## and the rewind dialog name the step by its log line. Only for specs whose reducer is independent of the rest.
func add_front(spec: Dictionary) -> void:
	add(spec)
	if not front_ok:
		return
	specs.pop_back()
	specs.insert(_front, spec)
	_front += 1


func add_all(list: Array) -> void:
	for s: Variant in list:
		if s is Dictionary:
			add(s)


## Runs another module's command handler on the scratch copy and adds its events. A refusal comes back as
## the Result (the caller decides whether that stops the whole step).
func sub(type: StringName, payload: Dictionary) -> Result:
	var handler := reg.handler_for(type)
	if not handler.is_valid():
		return Result.fail(&"not_available", "This table can't do \"%s\" (that part of Lantern isn't switched on)." % type)
	_subs += 1
	var c := Command.new()
	c.id = "%s_s%d" % [cmd.id, _subs]
	c.type = type
	c.actor = ctx.actor
	c.at_ms = cmd.at_ms
	c.payload = payload
	var r: Variant = handler.call(sim, c, ctx)
	if not (r is Result):
		return Result.fail(&"bad_handler", "Lantern got confused handling \"%s\"." % type)
	var res: Result = r
	if res.ok and res.value is Array:
		add_all(res.value)
	return res


func done() -> Result:
	return Result.success(specs)
