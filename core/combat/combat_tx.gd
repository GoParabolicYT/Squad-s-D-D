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

## Roots deep-copied whole. The table root is copied lazily, map by map (PERF-014: the DM's pack holds dozens of
## maps, and copying them all cost ~50 ms per combat command).
const SIM_ROOTS: Array[String] = ["combat", "heroes"]
const TABLE := "table"
## Table events that change one map, and the payload field naming it. Any other table event copies the whole
## table root first (rare in a fight: nothing combat does today).
const MAP_EVENTS := {&"table.item.added": "map", &"table.item.removed": "map", &"table.item.changed": "map",
	&"table.explored.added": "map", &"table.explored.removed": "map", &"table.explored.grew": "map",
	&"table.token.moved": "map", &"table.map.changed": "id"}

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
var _state: Dictionary
## Map ids whose copy in `sim` is this transaction's own (deep-copied); true once the whole table root is.
var _own_maps := {}
var _own_table := false


func _init(registry: ActionRegistry, state: Dictionary, command: Command, context: CommandContext) -> void:
	reg = registry
	cmd = command
	ctx = context
	_state = state
	# Only the roots combat's events touch are copied; the rest is shared read-only.
	sim = state.duplicate(false)
	for k: String in SIM_ROOTS:
		if state.get(k) is Dictionary:
			sim[k] = (state[k] as Dictionary).duplicate(true)
	# The table root and its maps dictionary shallowly; the maps the fight stands on deeply, now (the others
	# only if an event is about to change them).
	if state.get(TABLE) is Dictionary:
		var t: Dictionary = (state[TABLE] as Dictionary).duplicate(false)
		if t.get("maps") is Dictionary:
			t["maps"] = (t["maps"] as Dictionary).duplicate(false)
		sim[TABLE] = t
		for m: String in _fight_maps(state):
			own_map(m)


## The maps the battle's combatants have tokens on.
static func _fight_maps(state: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var cr: Variant = state.get("combat")
	var all: Variant = (cr as Dictionary).get("combatants") if cr is Dictionary else null
	if not (all is Dictionary):
		return out
	for v: Variant in (all as Dictionary).values():
		var ref: Variant = (v as Dictionary).get("token") if v is Dictionary else null
		var m := String((ref as Dictionary).get("map", "")) if ref is Dictionary else ""
		if not m.is_empty() and not out.has(m):
			out.append(m)
	return out


## Makes the map `map_id` in `sim` this transaction's own copy, so a reducer may change it in place.
func own_map(map_id: String) -> void:
	if _own_table or _own_maps.has(map_id):
		return
	_own_maps[map_id] = true
	var t: Variant = sim.get(TABLE)
	var maps: Variant = (t as Dictionary).get("maps") if t is Dictionary else null
	if maps is Dictionary and (maps as Dictionary).get(map_id) is Dictionary:
		(maps as Dictionary)[map_id] = ((maps as Dictionary)[map_id] as Dictionary).duplicate(true)


## Makes the whole table root in `sim` this transaction's own copy, keeping the maps already changed. (Only map
## events run before this, and they change nothing but their own map.)
func own_table() -> void:
	if _own_table:
		return
	_own_table = true
	if not (_state.get(TABLE) is Dictionary):
		return
	var t: Dictionary = (_state[TABLE] as Dictionary).duplicate(true)
	var mine: Variant = (sim.get(TABLE, {}) as Dictionary).get("maps")
	if t.get("maps") is Dictionary and mine is Dictionary:
		for m: Variant in _own_maps:
			if (mine as Dictionary).has(m):
				(t["maps"] as Dictionary)[m] = (mine as Dictionary)[m]
	sim[TABLE] = t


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
	if String(type).begins_with("table."):
		# Reducers change the table in place: the part this one changes must be the copy's own first.
		var field := String(MAP_EVENTS.get(type, ""))
		var mid := String(e.payload.get(field, "")) if not field.is_empty() else ""
		if mid.is_empty():
			own_table()
		else:
			own_map(mid)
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
