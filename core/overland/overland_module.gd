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
const RULES := &"overland.rules.set"            # DM only: {"players_move": bool}

const MOVED := &"overland.party.moved"
const PACE_CHANGED := &"overland.party.pace_changed"
const MARKER_PLACED := &"overland.marker.placed"
const MARKER_REMOVED := &"overland.marker.removed"
const REVEALED := &"overland.secret.revealed"
const RULES_CHANGED := &"overland.rules.changed"
const AMBIENT: Array[StringName] = [MARKER_PLACED, MARKER_REMOVED]

const PARTY := "party"
const START_PLACE := "meadowbrook"
const START_OFFSET_M := Vector2(40.0, 300.0)  # in the village clearing, by its south edge
const MARKER_KINDS: Array[String] = ["ping", "note"]
const SECRET_KINDS: Array[String] = ["place", "route"]
const MAX_NOTE := 200
const MAX_ID := 64
const MAX_MARKERS_EACH := 24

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
	reg.event(MOVED, _reduce_moved, _invert_moved, _describe_moved)
	reg.event(PACE_CHANGED, _reduce_pace, _invert_pace, _describe_pace)
	reg.event(MARKER_PLACED, _reduce_marker_placed, _invert_marker_placed, _describe_marker)
	reg.event(MARKER_REMOVED, _reduce_marker_removed, _invert_marker_removed, _describe_marker)
	reg.event(REVEALED, _reduce_revealed, _invert_revealed, _describe_revealed)
	reg.event(RULES_CHANGED, _reduce_rules, _invert_rules, _describe_rules)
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
		return Result.fail(&"dm_only", "Only the DM decides who may move the party.")
	var allow := bool(cmd.payload.get("players_move", false))
	if allow == players_move(state):
		return Result.fail(&"no_change", "That's already the rule.")
	return Result.success([{"type": RULES_CHANGED, "payload": {"players_move": allow}}])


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
	_ov(state)["players_move"] = bool(e.payload.get("players_move", false))
	return PackedStringArray([ROOT + "/players_move"])


static func _invert_rules(e: GameEvent) -> Array:
	return [{"type": RULES_CHANGED, "payload": {"players_move": not bool(e.payload.get("players_move", false))}}]


static func _describe_rules(e: GameEvent) -> String:
	return "Let players move the party" if bool(e.payload.get("players_move", false)) else "Only the DM moves the party now"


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
		PACE_CHANGED, RULES_CHANGED:
			return e.duplicate(true)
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
