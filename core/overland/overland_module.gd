class_name OverlandModule
extends RefCounted
## The overland map at the table: where the party stands, its travel pace, pings and notes on the map, and
## which of the DM's hidden places and story routes have been revealed. Same shape as CounterModule:
## commands are checked by the host, events change "overland" in the state, reducers are pure.
##
## State, under ROOT:
##   "parties":  {party id: {"x_m", "z_m", "place", "pace"}}     world metres (x east, z south), as WorldData
##   "markers":  {marker id: {"id", "x_m", "z_m", "kind", "note", "owner", "shared", "at_ms"}}
##   "revealed": {"place": {id: true}, "route": {id: true}}      ids and a flag only, never a secret's contents
##   "players_move": bool                                        may players move the party themselves?
##   "encounter_on": int                                         a day's encounter check hits on d20 >= this (0 = none)
##   "known_done": bool                                          the party's known places were revealed once
## A party may also carry "trail" ([[x_m, z_m], ...] where it has travelled), "rations" (person-days of food,
## -1 = not counted) and "size" (travellers).
##
## Travel (TRAVEL) follows a path the screen worked out (along a road, OverlandPaths): days at the pace and hours
## a day, the calendar moves on by the time taken, one secret encounter check a day (the DM's eyes only) can halt
## the march where it happens, food is eaten per day, and marching past 8 hours a day calls for Con saves.
##
## Players see (project / project_event): the parties (a place id only when it is public or revealed),
## their own markers and the ones the DM shared, and the revealed ids. Hidden places and routes live in the
## DM's campaign file, which players never have; so that a revealed one can be drawn on their screens, the
## DM's app hands the host the drawable part (position and name, or the route's points) through
## set_reveal_table(), and the projection adds it for revealed ids only. The table state never holds it.

const ROOT := "overland"

const MOVE := &"overland.party.move"            # DM, or players when the DM allows it
const PACE := &"overland.party.pace"            # same as MOVE
const MARKER_SET := &"overland.marker.set"      # anyone seated (spectators watch)
const MARKER_CLEAR := &"overland.marker.clear"  # the marker's owner or the DM
const REVEAL := &"overland.reveal"              # DM only
const RULES := &"overland.rules.set"            # DM only: {"players_move"?: bool, "encounter_on"?: int}
const TRAVEL := &"overland.party.travel"        # same as MOVE: {"path": [[x_m, z_m], ...], "to"?, "route"?, "pace"?, "hours"?}
const SUPPLIES := &"overland.party.supplies"    # same as MOVE: {"rations"?: int (-1 = don't count), "size"?: int}
const REVEAL_KNOWN := &"overland.reveal.known"  # DM only: {"place": [ids], "route": [ids]} (OverlandSecrets)

const MOVED := &"overland.party.moved"
const PACE_CHANGED := &"overland.party.pace_changed"
const MARKER_PLACED := &"overland.marker.placed"
const MARKER_REMOVED := &"overland.marker.removed"
const REVEALED := &"overland.secret.revealed"
const RULES_CHANGED := &"overland.rules.changed"
const TRAVELLED := &"overland.party.travelled"
const SUPPLIES_SET := &"overland.party.supplies_set"
const KNOWN_REVEALED := &"overland.secret.known_revealed"
const AMBIENT: Array[StringName] = [MARKER_PLACED, MARKER_REMOVED]

const PARTY := "party"
const START_PLACE := "meadowbrook"
const START_OFFSET_M := Vector2(40.0, 300.0)  # in the village clearing, by its south edge
const MARKER_KINDS: Array[String] = ["ping", "note"]
const SECRET_KINDS: Array[String] = ["place", "route"]
const MAX_NOTE := 200
const MAX_ID := 64
const MAX_MARKERS_EACH := 24
const DEFAULT_ENCOUNTER_ON := 18     # d20 18-20: about one day in seven
const DAY_HOURS := 8                 # a day's march; more is a forced march (Con save DC 10 + 1 per extra hour)
const MAX_HOURS := 16
const MAX_RATIONS := 99999
const MAX_SIZE := 50
const MAX_KNOWN := 2000
## When in the day an encounter check's hit happens: how much of that day's march is done by then and how many
## hours after setting out it is.
const ENCOUNTER_TIMES := {"morning": [0.35, 0.4], "afternoon": [0.75, 0.8], "evening": [1.0, 1.15], "night": [1.0, 1.75]}
const ENCOUNTER_ORDER: Array[String] = ["morning", "afternoon", "evening", "night"]

## Host side only (see the class comment): {"place": {id: {"x_m", "z_m", "name"}}, "route": {id: {"points":
## [[x_m, z_m], ...]}}}. Plain data, so nothing outlives the app.
static var reveal_table: Dictionary = {}


static func register(reg: ActionRegistry) -> void:
	reg.command(MOVE, _handle_move)
	reg.command(PACE, _handle_pace)
	reg.command(MARKER_SET, _handle_marker_set)
	reg.command(MARKER_CLEAR, _handle_marker_clear)
	reg.command(REVEAL, _handle_reveal)
	reg.command(RULES, _handle_rules)
	reg.command(TRAVEL, _handle_travel)
	reg.command(SUPPLIES, _handle_supplies)
	reg.command(REVEAL_KNOWN, _handle_reveal_known)
	reg.event(MOVED, _reduce_moved, _invert_moved, _describe_moved)
	reg.event(PACE_CHANGED, _reduce_pace, _invert_pace, _describe_pace)
	reg.event(MARKER_PLACED, _reduce_marker_placed, _invert_marker_placed, _describe_marker)
	reg.event(MARKER_REMOVED, _reduce_marker_removed, _invert_marker_removed, _describe_marker)
	reg.event(REVEALED, _reduce_revealed, _invert_revealed, _describe_revealed)
	reg.event(RULES_CHANGED, _reduce_rules, _invert_rules, _describe_rules)
	reg.event(TRAVELLED, _reduce_travelled, _invert_travelled, _describe_travelled)
	reg.event(SUPPLIES_SET, _reduce_supplies, _invert_supplies, _describe_supplies)
	reg.event(KNOWN_REVEALED, _reduce_known, _invert_known, _describe_known)
	# pings are table chatter: Undo steps over them to the last real change
	reg.ambient(AMBIENT)


static func initial(state: Dictionary) -> void:
	state[ROOT] = fresh()


## A new table's overland data: the party just outside the starting village, at a normal pace.
static func fresh() -> Dictionary:
	var start := OverlandPlaces.place(START_PLACE)
	var x := float(start.get("x_m", OverlandPlaces.width_m() * 0.18)) + START_OFFSET_M.x
	var z := float(start.get("z_m", OverlandPlaces.depth_m() * 0.43)) + START_OFFSET_M.y
	return {
		"parties": {PARTY: {"x_m": x, "z_m": z, "place": "", "pace": OverlandPlaces.DEFAULT_PACE}},
		"markers": {},
		"revealed": {"place": {}, "route": {}},
		"players_move": false,
		"encounter_on": DEFAULT_ENCOUNTER_ON,
	}


## The host's drawable parts of the DM's hidden places and routes (see the class comment).
static func set_reveal_table(table: Dictionary) -> void:
	reveal_table = table.duplicate(true)


# ------------------------------------------------------------------------------------------------ reading

static func root(state: Dictionary) -> Dictionary:
	var raw: Variant = state.get(ROOT, {})
	return raw if raw is Dictionary else {}


static func parties(state: Dictionary) -> Dictionary:
	var raw: Variant = root(state).get("parties", {})
	return raw if raw is Dictionary else {}


static func party(state: Dictionary, id: String = PARTY) -> Dictionary:
	var raw: Variant = parties(state).get(id, {})
	return raw if raw is Dictionary else {}


static func markers(state: Dictionary) -> Dictionary:
	var raw: Variant = root(state).get("markers", {})
	return raw if raw is Dictionary else {}


static func players_move(state: Dictionary) -> bool:
	return bool(root(state).get("players_move", false))


## Revealed ids of a kind ("place" or "route"). For players the values carry the drawable part, if any.
static func revealed(state: Dictionary, kind: String) -> Dictionary:
	var all: Variant = root(state).get("revealed", {})
	if not (all is Dictionary):
		return {}
	var raw: Variant = (all as Dictionary).get(kind, {})
	return raw if raw is Dictionary else {}


static func is_revealed(state: Dictionary, kind: String, id: String) -> bool:
	return revealed(state, kind).has(id)


## A place id the players may know: one on their map, or a hidden one the DM revealed.
static func shareable_place(state: Dictionary, id: String) -> bool:
	return id.is_empty() or OverlandPlaces.is_public(id) or is_revealed(state, "place", id)


static func encounter_on(state: Dictionary) -> int:
	return clampi(int(root(state).get("encounter_on", DEFAULT_ENCOUNTER_ON)), 0, 20)


static func known_done(state: Dictionary) -> bool:
	return bool(root(state).get("known_done", false))


## A party's path so far (where it has travelled), as points in metres.
static func trail(state: Dictionary, id: String = PARTY) -> PackedVector2Array:
	return OverlandPaths.from_array(party(state, id).get("trail", []))


static func may_move(state: Dictionary, ctx: CommandContext) -> bool:
	return ctx.is_dm() or (ctx.role == CommandContext.PLAYER and players_move(state))


# ------------------------------------------------------------------------------------------------ commands

static func _handle_move(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not may_move(state, ctx):
		return Result.fail(&"dm_only", "Only the DM moves the party on the overland map. Ask the DM to let players travel.")
	var id := String(cmd.payload.get("party", PARTY))
	if not _valid_id(id):
		return Result.fail(&"bad_party", "That party name can't be used. Use letters, numbers, - and _.")
	var current := party(state, id)
	var created := current.is_empty()
	if created and not ctx.is_dm():
		return Result.fail(&"no_party", "There's no party called %s on the map." % id)
	var target := _target(state, cmd.payload, ctx)
	if not target.ok:
		return target
	var to: Dictionary = target.value
	var pace := String(cmd.payload.get("pace", current.get("pace", OverlandPlaces.DEFAULT_PACE)))
	if not OverlandPlaces.is_pace(pace):
		return Result.fail(&"bad_pace", "Pick a travel pace: slow, normal or fast.")
	var x := float(to["x_m"])
	var z := float(to["z_m"])
	var fx := float(current.get("x_m", x))
	var fz := float(current.get("z_m", z))
	var metres := Vector2(x - fx, z - fz).length()
	if not created and metres < 0.5:
		return Result.fail(&"no_change", "The party is already there.")
	var payload := {
		"party": id, "x_m": x, "z_m": z, "place": String(to["place"]),
		"from_x": fx, "from_z": fz, "from_place": String(current.get("place", "")),
		"metres": snappedf(metres, 0.01), "pace": pace,
		"days": snappedf(OverlandPlaces.travel_days(metres, pace), 0.001),
	}
	if created:
		payload["created"] = true
	return Result.success([{"type": MOVED, "payload": payload}])


## Where a move goes: {"x_m", "z_m", "place"} from a place id, coordinates, or both (a hidden place the DM's
## screen knows the position of).
static func _target(state: Dictionary, p: Dictionary, ctx: CommandContext) -> Result:
	var place_id := String(p.get("place", ""))
	var has_xy := p.has("x_m") and p.has("z_m")
	var x := NAN
	var z := NAN
	if has_xy:
		var nx: Variant = p["x_m"]
		var nz: Variant = p["z_m"]
		if not ((nx is float or nx is int) and (nz is float or nz is int)):
			return Result.fail(&"bad_position", "That spot isn't a position on the map.")
		x = float(nx)
		z = float(nz)
	if not place_id.is_empty():
		if place_id.length() > MAX_ID:
			return Result.fail(&"unknown_place", "There's no place by that name on the map.")
		var known := OverlandPlaces.place(place_id)
		if not known.is_empty():
			if not has_xy:
				x = float(known["x_m"])
				z = float(known["z_m"])
		elif not has_xy:
			return Result.fail(&"unknown_place", "There's no place by that name on the map.")
		elif not ctx.is_dm() and not is_revealed(state, "place", place_id):
			return Result.fail(&"unknown_place", "There's no place by that name on the map.")
	elif not has_xy:
		return Result.fail(&"no_target", "Pick a place or a spot on the map for the party to travel to.")
	if not OverlandPlaces.inside(x, z):
		return Result.fail(&"off_map", "That spot is off the edge of the map.")
	return Result.success({"x_m": x, "z_m": z, "place": place_id})


static func _handle_pace(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not may_move(state, ctx):
		return Result.fail(&"dm_only", "Only the DM sets the party's pace. Ask the DM to let players travel.")
	var id := String(cmd.payload.get("party", PARTY))
	var current := party(state, id)
	if current.is_empty():
		return Result.fail(&"no_party", "There's no party called %s on the map." % id)
	var pace := String(cmd.payload.get("pace", ""))
	if not OverlandPlaces.is_pace(pace):
		return Result.fail(&"bad_pace", "Pick a travel pace: slow, normal or fast.")
	var before := String(current.get("pace", OverlandPlaces.DEFAULT_PACE))
	if pace == before:
		return Result.fail(&"no_change", "The party already travels at a %s pace." % pace)
	return Result.success([{"type": PACE_CHANGED, "payload": {"party": id, "pace": pace, "from": before}}])


static func _handle_marker_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can watch the map but not mark it.")
	var id := String(cmd.payload.get("id", cmd.id))
	if not _valid_id(id):
		return Result.fail(&"bad_marker", "That marker can't be saved. Try placing it again.")
	var before: Dictionary = markers(state).get(id, {})
	if not before.is_empty() and String(before.get("owner", "")) != ctx.actor and not ctx.is_dm():
		return Result.fail(&"not_yours", "That marker belongs to someone else.")
	var nx: Variant = cmd.payload.get("x_m", before.get("x_m"))
	var nz: Variant = cmd.payload.get("z_m", before.get("z_m"))
	if not ((nx is float or nx is int) and (nz is float or nz is int)) or not OverlandPlaces.inside(float(nx), float(nz)):
		return Result.fail(&"off_map", "Put the marker somewhere on the map.")
	var kind := String(cmd.payload.get("kind", before.get("kind", "ping")))
	if not MARKER_KINDS.has(kind):
		return Result.fail(&"bad_marker", "A marker is a ping or a note.")
	var note := String(cmd.payload.get("note", before.get("note", ""))).strip_edges()
	if note.length() > MAX_NOTE:
		return Result.fail(&"too_long", "Keep the note under %d characters." % MAX_NOTE)
	var shared := bool(cmd.payload.get("shared", before.get("shared", ctx.is_dm() and kind == "ping")))
	if shared and not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can share a marker with everyone.")
	if before.is_empty():
		var mine := 0
		for m: Variant in markers(state).values():
			if m is Dictionary and String((m as Dictionary).get("owner", "")) == ctx.actor:
				mine += 1
		if mine >= MAX_MARKERS_EACH:
			return Result.fail(&"too_many", "You have %d markers already. Clear one first." % MAX_MARKERS_EACH)
	var owner := String(before.get("owner", ctx.actor))
	var marker := {"id": id, "x_m": float(nx), "z_m": float(nz), "kind": kind, "note": note, "owner": owner, "shared": shared, "at_ms": ctx.now_ms}
	return Result.success([{"type": MARKER_PLACED, "payload": {"marker": marker, "before": before.duplicate(true)}}])


static func _handle_marker_clear(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var id := String(cmd.payload.get("id", ""))
	var before: Dictionary = markers(state).get(id, {})
	if before.is_empty():
		return Result.fail(&"no_marker", "That marker is already gone.")
	if String(before.get("owner", "")) != ctx.actor and not ctx.is_dm():
		return Result.fail(&"not_yours", "That marker belongs to someone else.")
	return Result.success([{"type": MARKER_REMOVED, "payload": {"marker": before.duplicate(true)}}])


static func _handle_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can reveal places and routes.")
	var kind := String(cmd.payload.get("kind", "place"))
	if not SECRET_KINDS.has(kind):
		return Result.fail(&"bad_kind", "Reveal a place or a route.")
	var id := String(cmd.payload.get("id", ""))
	if id.is_empty() or id.length() > MAX_ID:
		return Result.fail(&"bad_id", "Pick the place or route to reveal.")
	var show := bool(cmd.payload.get("revealed", true))
	if show == is_revealed(state, kind, id):
		return Result.fail(&"no_change", "The players can already see that." if show else "That is already hidden from the players.")
	return Result.success([{"type": REVEALED, "payload": {"kind": kind, "id": id, "revealed": show}}])


static func _handle_rules(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM sets the travel rules.")
	var was := {"players_move": players_move(state), "encounter_on": encounter_on(state)}
	var now := was.duplicate()
	if cmd.payload.has("players_move"):
		now["players_move"] = bool(cmd.payload["players_move"])
	if cmd.payload.has("encounter_on"):
		var v: Variant = cmd.payload["encounter_on"]
		if not (v is int or v is float) or int(v) < 0 or int(v) > 20:
			return Result.fail(&"bad_rule", "Encounter checks hit on a d20 roll from 1 to 20, or 0 for none.")
		now["encounter_on"] = int(v)
	if now == was:
		return Result.fail(&"no_change", "That's already the rule.")
	return Result.success([{"type": RULES_CHANGED, "payload": {"players_move": now["players_move"], "encounter_on": now["encounter_on"], "was": was}}])


## Travel along a path ([[x_m, z_m], ...] from the party's spot; the screen follows the roads). The host rolls a
## secret encounter check for each day on the road (d20 >= encounter_on), and a hit halts the march where and
## when it happens. The calendar moves on by the time taken; food is eaten per day; a march past 8 hours a day
## asks for Con saves (DC 10 + 1 per extra hour, each day).
static func _handle_travel(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not may_move(state, ctx):
		return Result.fail(&"dm_only", "Only the DM moves the party on the overland map. Ask the DM to let players travel.")
	var id := String(cmd.payload.get("party", PARTY))
	var current := party(state, id)
	if current.is_empty():
		return Result.fail(&"no_party", "There's no party called %s on the map." % id)
	var path := OverlandPaths.from_array(cmd.payload.get("path", []))
	if path.is_empty() or path.size() > OverlandPaths.MAX_POINTS:
		return Result.fail(&"bad_path", "Draw the way on the map first (up to %d points)." % OverlandPaths.MAX_POINTS)
	for p: Vector2 in path:
		if not OverlandPlaces.inside(p.x, p.y):
			return Result.fail(&"off_map", "That way leaves the map.")
	var start := Vector2(float(current.get("x_m", path[0].x)), float(current.get("z_m", path[0].y)))
	if path[0].distance_to(start) > OverlandPaths.MIN_STEP_M:
		path.insert(0, start)
	else:
		path[0] = start
	path = OverlandPaths.clean(path)
	var total := OverlandPaths.length(path)
	if path.size() < 2 or total < 0.5:
		return Result.fail(&"no_change", "The party is already there.")
	var pace := String(cmd.payload.get("pace", current.get("pace", OverlandPlaces.DEFAULT_PACE)))
	if not OverlandPlaces.is_pace(pace):
		return Result.fail(&"bad_pace", "Pick a travel pace: slow, normal or fast.")
	var hv: Variant = cmd.payload.get("hours", DAY_HOURS)
	if not (hv is int or hv is float) or int(hv) < 1 or int(hv) > MAX_HOURS:
		return Result.fail(&"bad_hours", "A day's march is 1 to %d hours." % MAX_HOURS)
	var hours := int(hv)
	var to := String(cmd.payload.get("to", ""))
	var route := String(cmd.payload.get("route", ""))
	if to.length() > MAX_ID or route.length() > MAX_ID:
		return Result.fail(&"unknown_place", "There's no place by that name on the map.")
	if not ctx.is_dm():
		if not shareable_place(state, to):
			return Result.fail(&"unknown_place", "There's no place by that name on the map.")
		if not route.is_empty() and not is_revealed(state, "route", route):
			route = ""
	var day_m := OverlandPlaces.miles_per_day(pace) * OverlandPlaces.METRES_PER_MILE * float(hours) / float(DAY_HOURS)
	var plan_days := total / maxf(day_m, 1.0)
	var days_out := ceili(plan_days - 0.0001)
	# one secret check per day on the road
	var check_on := encounter_on(state)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(cmd.id + "|" + String(cmd.type))
	var checks: Array = []
	var stop := {}
	if check_on > 0:
		for d: int in range(1, days_out + 1):
			var roll := rng.randi_range(1, 20)
			var c := {"day": d, "roll": roll, "hit": roll >= check_on}
			if roll >= check_on:
				var when: String = ENCOUNTER_ORDER[rng.randi_range(0, ENCOUNTER_ORDER.size() - 1)]
				c["time"] = when
				checks.append(c)
				stop = {"day": d, "time": when}
				break
			checks.append(c)
	# how far and how long
	var travelled := total
	var march_days := plan_days  # days of marching done (fractions of a day's march)
	var hours_after := 0.0       # hours after setting out on the last day
	var last_day := days_out
	if stop.is_empty():
		hours_after = (plan_days - float(days_out - 1)) * float(hours)
	else:
		last_day = int(stop["day"])
		var timing: Array = ENCOUNTER_TIMES[String(stop["time"])]
		var part := minf(float(timing[0]), plan_days - float(last_day - 1))
		march_days = float(last_day - 1) + part
		travelled = minf(total, march_days * day_m)
		hours_after = maxf(part, float(timing[1])) * float(hours)
	var walked := OverlandPaths.cut(path, travelled)
	var end := walked[walked.size() - 1]
	var arrived := travelled >= total - 0.01
	var calendar_on := state.has(CalendarModule.ROOT)
	var day_min := CalendarMath.minutes_per_day(CalendarModule.definition(state)) if calendar_on else 24 * 60
	var elapsed := (last_day - 1) * day_min + roundi(hours_after * 60.0)
	# food: each traveller eats one ration a day on the road
	var size := clampi(int(current.get("size", 0)), 0, MAX_SIZE)
	var rations := int(current.get("rations", -1))
	var eaten := 0
	var short := 0
	if rations >= 0 and size > 0:
		var need := size * last_day
		eaten = mini(need, rations)
		short = need - eaten
	# forced march: a save per hour past 8, every day the march went past 8 hours
	var dcs: Array = []
	for h: int in range(DAY_HOURS + 1, hours + 1):
		dcs.append(10 + h - DAY_HOURS)
	var forced_days := 0
	if not dcs.is_empty():
		forced_days = last_day - 1
		var last_hours := (march_days - float(last_day - 1)) * float(hours)
		if last_hours > float(DAY_HOURS) + 0.01:
			forced_days += 1
	var old_trail: Array = current.get("trail", []) if current.get("trail") is Array else []
	var payload := {
		"party": id, "x_m": snappedf(end.x, 0.01), "z_m": snappedf(end.y, 0.01),
		"place": to if arrived else "", "to": to, "route": route,
		"from_x": start.x, "from_z": start.y, "from_place": String(current.get("place", "")),
		"pace": pace, "from_pace": String(current.get("pace", OverlandPlaces.DEFAULT_PACE)), "hours": hours,
		"path": OverlandPaths.to_array(walked), "trail_from": old_trail.size(),
		"metres": snappedf(travelled, 0.01), "days": snappedf(march_days, 0.001),
		"planned_metres": snappedf(total, 0.01), "planned_days": snappedf(plan_days, 0.001),
		"arrived": arrived, "elapsed_min": elapsed, "days_on_road": last_day,
		"size": size, "rations_before": rations, "rations": rations - eaten if rations >= 0 else -1, "eaten": eaten, "short": short,
		"forced": {"dcs": dcs, "days": forced_days},
		"encounter_on": check_on, "checks": checks, "stop": stop,
	}
	var specs: Array = [{"type": TRAVELLED, "payload": payload}]
	if calendar_on and elapsed > 0:
		specs.append({"type": CalendarModule.ADVANCED, "payload": {"by": elapsed, "why": "Overland travel", "from": CalendarModule.now(state)}})
	return Result.success(specs)


## The party's food and head count: {"rations"?: person-days (-1 stops counting), "size"?: travellers}.
static func _handle_supplies(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not may_move(state, ctx):
		return Result.fail(&"dm_only", "Only the DM keeps the party's supplies. Ask the DM to let players travel.")
	var id := String(cmd.payload.get("party", PARTY))
	var current := party(state, id)
	if current.is_empty():
		return Result.fail(&"no_party", "There's no party called %s on the map." % id)
	var was := {"rations": int(current.get("rations", -1)), "size": int(current.get("size", 0))}
	var now := was.duplicate()
	if cmd.payload.has("rations"):
		var r: Variant = cmd.payload["rations"]
		if not (r is int or r is float) or int(r) < -1 or int(r) > MAX_RATIONS:
			return Result.fail(&"bad_rations", "Rations are a count of days of food, 0 to %d (or -1 to stop counting)." % MAX_RATIONS)
		now["rations"] = int(r)
	if cmd.payload.has("size"):
		var n: Variant = cmd.payload["size"]
		if not (n is int or n is float) or int(n) < 0 or int(n) > MAX_SIZE:
			return Result.fail(&"bad_size", "A party is 0 to %d travellers." % MAX_SIZE)
		now["size"] = int(n)
	if now == was:
		return Result.fail(&"no_change", "The supplies are already like that.")
	return Result.success([{"type": SUPPLIES_SET, "payload": {"party": id, "rations": now["rations"], "size": now["size"], "was": was}}])


## The places and routes the party already knows (from the DM's file), revealed together; once per table.
static func _handle_reveal_known(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can reveal places and routes.")
	var fresh_ids := {}
	for kind: String in SECRET_KINDS:
		var raw: Variant = cmd.payload.get(kind, [])
		if not (raw is Array) or (raw as Array).size() > MAX_KNOWN:
			return Result.fail(&"bad_id", "That list of known places can't be used.")
		var ids: Array = []
		for v: Variant in (raw as Array):
			var sid := String(v) if v is String else ""
			if sid.is_empty() or sid.length() > MAX_ID:
				return Result.fail(&"bad_id", "That list of known places can't be used.")
			if not is_revealed(state, kind, sid) and not ids.has(sid):
				ids.append(sid)
		fresh_ids[kind] = ids
	if (fresh_ids["place"] as Array).is_empty() and (fresh_ids["route"] as Array).is_empty() and known_done(state):
		return Result.fail(&"no_change", "The players can already see everything the party knows.")
	return Result.success([{"type": KNOWN_REVEALED, "payload": {"place": fresh_ids["place"], "route": fresh_ids["route"], "hide": false, "was_done": known_done(state)}}])


static func _valid_id(id: String) -> bool:
	if id.is_empty() or id.length() > MAX_ID:
		return false
	for c: String in id:
		if not (c.is_valid_identifier() or c.is_valid_int() or c == "-" or c == "_"):
			return false
	return true


# ------------------------------------------------------------------------------------------------ events

static func _ov(state: Dictionary) -> Dictionary:
	var ov: Dictionary = state.get_or_add(ROOT, {})
	for key: String in ["parties", "markers"]:
		if not (ov.get(key) is Dictionary):
			ov[key] = {}
	if not (ov.get("revealed") is Dictionary):
		ov["revealed"] = {}
	var rev: Dictionary = ov["revealed"]
	for kind: String in SECRET_KINDS:
		if not (rev.get(kind) is Dictionary):
			rev[kind] = {}
	return ov


static func _reduce_moved(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var all: Dictionary = _ov(state)["parties"]
	var id := String(e.payload.get("party", PARTY))
	if bool(e.payload.get("remove", false)):
		all.erase(id)
		return PackedStringArray([ROOT + "/parties"])
	var p: Dictionary = all.get_or_add(id, {"pace": OverlandPlaces.DEFAULT_PACE})
	p["x_m"] = float(e.payload.get("x_m", 0.0))
	p["z_m"] = float(e.payload.get("z_m", 0.0))
	p["place"] = String(e.payload.get("place", ""))
	if e.payload.has("pace"):
		p["pace"] = String(e.payload["pace"])
	return PackedStringArray([ROOT + "/parties/" + id])


static func _invert_moved(e: GameEvent) -> Array:
	var p := e.payload
	if bool(p.get("created", false)):
		return [{"type": MOVED, "payload": {"party": p.get("party", PARTY), "remove": true, "x_m": p.get("x_m"), "z_m": p.get("z_m"), "place": p.get("place", ""), "pace": p.get("pace", OverlandPlaces.DEFAULT_PACE)}}]
	if bool(p.get("remove", false)):
		return [{"type": MOVED, "payload": {"party": p.get("party", PARTY), "created": true, "x_m": p.get("x_m"), "z_m": p.get("z_m"), "place": p.get("place", ""), "pace": p.get("pace", OverlandPlaces.DEFAULT_PACE), "metres": 0.0, "days": 0.0}}]
	return [{"type": MOVED, "payload": {
		"party": p.get("party", PARTY), "x_m": p.get("from_x"), "z_m": p.get("from_z"), "place": p.get("from_place", ""),
		"from_x": p.get("x_m"), "from_z": p.get("z_m"), "from_place": p.get("place", ""),
		"metres": p.get("metres", 0.0), "days": p.get("days", 0.0), "pace": p.get("pace", OverlandPlaces.DEFAULT_PACE),
	}}]


static func _describe_moved(e: GameEvent) -> String:
	var p := e.payload
	var who := _party_name(String(p.get("party", PARTY)))
	if bool(p.get("remove", false)):
		return "Took %s off the map" % who
	var place_id := String(p.get("place", ""))
	var where := String(OverlandPlaces.place(place_id).get("name", "")) if OverlandPlaces.is_public(place_id) else ""
	var to := (" to " + where) if not where.is_empty() else ""
	if bool(p.get("created", false)):
		return "Put %s on the map%s" % [who, to]
	var metres := float(p.get("metres", 0.0))
	return "Moved %s%s (%s)" % [who, to, OverlandPlaces.describe_trip(metres, String(p.get("pace", OverlandPlaces.DEFAULT_PACE)))]


static func _party_name(id: String) -> String:
	return "the party" if id == PARTY else id


static func _reduce_pace(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var all: Dictionary = _ov(state)["parties"]
	var id := String(e.payload.get("party", PARTY))
	if all.get(id) is Dictionary:
		(all[id] as Dictionary)["pace"] = String(e.payload.get("pace", OverlandPlaces.DEFAULT_PACE))
	return PackedStringArray([ROOT + "/parties/" + id])


static func _invert_pace(e: GameEvent) -> Array:
	return [{"type": PACE_CHANGED, "payload": {"party": e.payload.get("party", PARTY), "pace": e.payload.get("from", OverlandPlaces.DEFAULT_PACE), "from": e.payload.get("pace", OverlandPlaces.DEFAULT_PACE)}}]


static func _describe_pace(e: GameEvent) -> String:
	return "Set %s's pace to %s" % [_party_name(String(e.payload.get("party", PARTY))), String(e.payload.get("pace", ""))]


static func _reduce_marker_placed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var all: Dictionary = _ov(state)["markers"]
	var m: Dictionary = e.payload.get("marker", {})
	var id := String(m.get("id", ""))
	if id.is_empty():
		return PackedStringArray()
	all[id] = m.duplicate(true)
	return PackedStringArray([ROOT + "/markers/" + id])


static func _invert_marker_placed(e: GameEvent) -> Array:
	var before: Dictionary = e.payload.get("before", {})
	if before.is_empty():
		return [{"type": MARKER_REMOVED, "payload": {"marker": e.payload.get("marker", {})}}]
	return [{"type": MARKER_PLACED, "payload": {"marker": before, "before": e.payload.get("marker", {})}}]


static func _reduce_marker_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var all: Dictionary = _ov(state)["markers"]
	var id := String((e.payload.get("marker", {}) as Dictionary).get("id", ""))
	all.erase(id)
	return PackedStringArray([ROOT + "/markers/" + id])


static func _invert_marker_removed(e: GameEvent) -> Array:
	return [{"type": MARKER_PLACED, "payload": {"marker": e.payload.get("marker", {}), "before": {}}}]


static func _describe_marker(e: GameEvent) -> String:
	var m: Dictionary = e.payload.get("marker", {})
	var what := "a note" if String(m.get("kind", "")) == "note" else "a ping"
	return ("Cleared %s on the map" if e.type == MARKER_REMOVED else "Marked %s on the map") % what


static func _reduce_revealed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var kind := String(e.payload.get("kind", "place"))
	if not SECRET_KINDS.has(kind):
		return PackedStringArray()
	var ids: Dictionary = (_ov(state)["revealed"] as Dictionary)[kind]
	var id := String(e.payload.get("id", ""))
	if bool(e.payload.get("revealed", true)):
		ids[id] = true
	else:
		ids.erase(id)
	return PackedStringArray([ROOT + "/revealed/" + kind])


static func _invert_revealed(e: GameEvent) -> Array:
	return [{"type": REVEALED, "payload": {"kind": e.payload.get("kind", "place"), "id": e.payload.get("id", ""), "revealed": not bool(e.payload.get("revealed", true))}}]


static func _describe_revealed(e: GameEvent) -> String:
	var kind := String(e.payload.get("kind", "place"))
	return ("Revealed a hidden %s to the players" if bool(e.payload.get("revealed", true)) else "Hid a %s from the players again") % kind


static func _reduce_rules(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var ov := _ov(state)
	ov["players_move"] = bool(e.payload.get("players_move", false))
	if e.payload.has("encounter_on"):
		ov["encounter_on"] = clampi(int(e.payload["encounter_on"]), 0, 20)
	return PackedStringArray([ROOT + "/players_move", ROOT + "/encounter_on"])


static func _invert_rules(e: GameEvent) -> Array:
	var was: Variant = e.payload.get("was")
	if not (was is Dictionary):  # older events carried the one flag
		return [{"type": RULES_CHANGED, "payload": {"players_move": not bool(e.payload.get("players_move", false))}}]
	var w: Dictionary = was
	var now := {"players_move": bool(e.payload.get("players_move", false)), "encounter_on": int(e.payload.get("encounter_on", DEFAULT_ENCOUNTER_ON))}
	return [{"type": RULES_CHANGED, "payload": {"players_move": bool(w.get("players_move", false)), "encounter_on": int(w.get("encounter_on", DEFAULT_ENCOUNTER_ON)), "was": now}}]


static func _describe_rules(e: GameEvent) -> String:
	var was: Variant = e.payload.get("was")
	if was is Dictionary and bool((was as Dictionary).get("players_move", false)) == bool(e.payload.get("players_move", false)):
		var on := int(e.payload.get("encounter_on", 0))
		return "Turned road encounter checks off" if on <= 0 else "Set road encounter checks to %d+ on a d20" % on
	return "Let players move the party" if bool(e.payload.get("players_move", false)) else "Only the DM moves the party now"


static func _reduce_travelled(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var all: Dictionary = _ov(state)["parties"]
	var id := String(e.payload.get("party", PARTY))
	var p: Dictionary = all.get_or_add(id, {"pace": OverlandPlaces.DEFAULT_PACE})
	p["x_m"] = float(e.payload.get("x_m", 0.0))
	p["z_m"] = float(e.payload.get("z_m", 0.0))
	p["place"] = String(e.payload.get("place", ""))
	p["pace"] = String(e.payload.get("pace", p.get("pace", OverlandPlaces.DEFAULT_PACE)))
	var t: Array = (p.get("trail", []) as Array).duplicate() if p.get("trail") is Array else []
	t.resize(mini(t.size(), maxi(0, int(e.payload.get("trail_from", t.size())))))
	var add: Variant = e.payload.get("path", [])
	if add is Array:
		for q: Variant in (add as Array):
			if q is Array and not (not t.is_empty() and t.back() == q):
				t.append((q as Array).duplicate())
	p["trail"] = t
	if e.payload.has("rations"):
		p["rations"] = int(e.payload["rations"])
	if e.payload.has("size"):
		p["size"] = int(e.payload["size"])
	return PackedStringArray([ROOT + "/parties/" + id])


## Back to where the march began: the spot, the trail, the food and the pace.
static func _invert_travelled(e: GameEvent) -> Array:
	var p := e.payload
	return [{"type": TRAVELLED, "payload": {
		"party": p.get("party", PARTY), "x_m": p.get("from_x"), "z_m": p.get("from_z"), "place": p.get("from_place", ""),
		"pace": p.get("from_pace", p.get("pace", OverlandPlaces.DEFAULT_PACE)), "trail_from": p.get("trail_from", 0), "path": [],
		"rations": p.get("rations_before", -1), "size": p.get("size", 0), "undo": true,
		"from_x": p.get("x_m"), "from_z": p.get("z_m"), "from_place": p.get("place", ""), "metres": p.get("metres", 0.0), "days": p.get("days", 0.0),
	}}]


static func _describe_travelled(e: GameEvent) -> String:
	var p := e.payload
	var who := _party_name(String(p.get("party", PARTY)))
	if bool(p.get("undo", false)):
		return "Took %s back to where the march began" % who
	var place_id := String(p.get("to", ""))
	var where := String(OverlandPlaces.place(place_id).get("name", "")) if OverlandPlaces.is_public(place_id) else ""
	var trip := OverlandPlaces.describe(OverlandPlaces.miles(float(p.get("metres", 0.0))), float(p.get("days", 0.0)))
	if not bool(p.get("arrived", true)):
		return "%s marched %s and halted" % [_cap(who), trip]
	return "%s travelled%s (%s)" % [_cap(who), (" to " + where) if not where.is_empty() else "", trip]


static func _cap(t: String) -> String:
	return t.left(1).to_upper() + t.substr(1)


static func _reduce_supplies(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var all: Dictionary = _ov(state)["parties"]
	var id := String(e.payload.get("party", PARTY))
	if all.get(id) is Dictionary:
		(all[id] as Dictionary)["rations"] = int(e.payload.get("rations", -1))
		(all[id] as Dictionary)["size"] = int(e.payload.get("size", 0))
	return PackedStringArray([ROOT + "/parties/" + id])


static func _invert_supplies(e: GameEvent) -> Array:
	var was: Dictionary = e.payload.get("was", {}) if e.payload.get("was") is Dictionary else {}
	return [{"type": SUPPLIES_SET, "payload": {"party": e.payload.get("party", PARTY), "rations": was.get("rations", -1), "size": was.get("size", 0),
		"was": {"rations": e.payload.get("rations", -1), "size": e.payload.get("size", 0)}}}]


static func _describe_supplies(e: GameEvent) -> String:
	var r := int(e.payload.get("rations", -1))
	var food := "stopped counting food" if r < 0 else "%d %s of food" % [r, "ration" if r == 1 else "rations"]
	return "Supplies: %s, %d travellers" % [food, int(e.payload.get("size", 0))]


static func _reduce_known(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var ov := _ov(state)
	var hide := bool(e.payload.get("hide", false))
	for kind: String in SECRET_KINDS:
		var ids: Dictionary = (ov["revealed"] as Dictionary)[kind]
		var list: Variant = e.payload.get(kind, [])
		if not (list is Array):
			continue
		for v: Variant in (list as Array):
			if hide:
				ids.erase(String(v))
			else:
				ids[String(v)] = true
	ov["known_done"] = bool(e.payload.get("was_done", false)) if hide else true
	return PackedStringArray([ROOT + "/revealed/place", ROOT + "/revealed/route", ROOT + "/known_done"])


static func _invert_known(e: GameEvent) -> Array:
	var p := e.payload.duplicate(true)
	p["hide"] = not bool(e.payload.get("hide", false))
	if not bool(p["hide"]):
		p["was_done"] = false
	return [{"type": KNOWN_REVEALED, "payload": p}]


static func _describe_known(e: GameEvent) -> String:
	if bool(e.payload.get("hide", false)):
		return "Hid the places the party knew again"
	var n := (e.payload.get("place", []) as Array).size() + (e.payload.get("route", []) as Array).size()
	return "Showed the players the %d places and roads the party already knows" % n


# ------------------------------------------------------------------------------------------------ who sees what

## The overland data as `viewer` may see it (core/net/visibility.gd calls this for every non-DM).
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var ov := root(state)
	if Vis.is_dm(viewer):
		return ov.duplicate(true)
	var me := String(viewer.get("id", ""))
	var shown_parties := {}
	for id: String in parties(state):
		var raw: Variant = parties(state)[id]
		if not (raw is Dictionary):
			continue
		var p: Dictionary = (raw as Dictionary).duplicate(true)
		if not shareable_place(state, String(p.get("place", ""))):
			p["place"] = ""
		shown_parties[id] = p
	var shown_markers := {}
	for id: String in markers(state):
		var m: Variant = markers(state)[id]
		if m is Dictionary and _marker_visible(m as Dictionary, me):
			shown_markers[id] = (m as Dictionary).duplicate(true)
	var shown_revealed := {}
	for kind: String in SECRET_KINDS:
		var ids := {}
		for id: String in revealed(state, kind):
			ids[id] = _drawable(kind, id)
		shown_revealed[kind] = ids
	return {"parties": shown_parties, "markers": shown_markers, "revealed": shown_revealed, "players_move": players_move(state)}


## One event for a non-DM viewer: the event (cleaned), {} for a placeholder, or null for a placeholder and a
## fresh projected snapshot (reveals: the snapshot carries what to draw).
static func project_event(e: Dictionary, viewer: Dictionary, state: Dictionary) -> Variant:
	if Vis.is_dm(viewer):
		return e
	var type := StringName(String(e.get("type", "")))
	var raw: Variant = e.get("payload", {})
	var payload: Dictionary = raw if raw is Dictionary else {}
	var me := String(viewer.get("id", ""))
	match type:
		MOVED:
			var out := e.duplicate(true)
			var p: Dictionary = out["payload"]
			for key: String in ["place", "from_place"]:
				if not shareable_place(state, String(p.get(key, ""))):
					p[key] = ""
			return out
		TRAVELLED:
			var out := e.duplicate(true)
			var p: Dictionary = out["payload"]
			for key: String in ["place", "from_place", "to"]:
				if not shareable_place(state, String(p.get(key, ""))):
					p[key] = ""
			if not String(p.get("route", "")).is_empty() and not is_revealed(state, "route", String(p["route"])):
				p["route"] = ""
			for key: String in ["checks", "stop", "encounter_on"]:
				p.erase(key)  # the DM's secret rolls
			return out
		PACE_CHANGED, SUPPLIES_SET:
			return e.duplicate(true)
		RULES_CHANGED:
			var was: Variant = payload.get("was")
			if was is Dictionary and bool((was as Dictionary).get("players_move", false)) == bool(payload.get("players_move", false)):
				return {}  # only the DM's encounter checks changed
			var out := e.duplicate(true)
			var p: Dictionary = out["payload"]
			p.erase("encounter_on")
			p.erase("was")
			return out
		KNOWN_REVEALED:
			return null
		MARKER_PLACED, MARKER_REMOVED:
			var now: Dictionary = payload.get("marker", {})
			var before: Dictionary = payload.get("before", {})
			var sees_now := _marker_visible(now, me)
			var saw_before := not before.is_empty() and _marker_visible(before, me)
			if before.is_empty() or sees_now == saw_before:
				if not sees_now:
					return {}
				var out := e.duplicate(true)
				(out["payload"] as Dictionary)["before"] = {} if not saw_before else before.duplicate(true)
				return out
			return null  # it appeared or vanished for this viewer: resync
		REVEALED:
			return null
	return {}


static func _marker_visible(m: Dictionary, viewer_id: String) -> bool:
	return bool(m.get("shared", false)) or (not viewer_id.is_empty() and String(m.get("owner", "")) == viewer_id)


## What a player's screen needs to draw a revealed place or route (from the host's reveal_table), or true when
## the host doesn't know it.
static func _drawable(kind: String, id: String) -> Variant:
	var t: Variant = reveal_table.get(kind, {})
	if t is Dictionary and (t as Dictionary).has(id):
		return ((t as Dictionary)[id] as Dictionary).duplicate(true)
	return true
