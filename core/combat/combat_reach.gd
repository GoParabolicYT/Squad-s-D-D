class_name CombatReach
extends RefCounted
## Reach on the map during a fight (Phase 8): how far a creature reaches with its melee attacks, and which
## enemies get an opportunity attack when a token's move takes it out of their reach. Pure readers: the DM is
## told, and decides (a creature that took the Disengage action provokes nothing; the DM just ignores it).
##
##   var oas := CombatReach.for_move_event(store.state, moved_event.payload)
##   # [{"attacker", "target", "text"}]


## A combatant's melee reach in feet: its longest melee attack (a monster's "reach 10 ft.", a PC's reach
## weapon), 5 ft. at least.
static func reach_ft(state: Dictionary, c: Dictionary) -> int:
	var best := 5
	for a: Dictionary in CombatRunner.actions_for(state, c):
		var atk: Dictionary = a.get("attack", {})
		if atk.is_empty() or not String(atk.get("kind", "melee")).begins_with("melee"):
			continue
		best = maxi(best, int(atk.get("reach", 5)))
	return best


## How far apart two combatants are in feet, between their nearest squares (adjacent = 5 ft., by the map's
## grid rule), with the first at `pos_a` (its token's spot when null). INF when they aren't on the same map.
static func gap_ft(state: Dictionary, a: Dictionary, b: Dictionary, pos_a: Variant = null) -> float:
	var ra := CombatState.token_ref(a)
	var rb := CombatState.token_ref(b)
	if ra.is_empty() or rb.is_empty() or String(ra.get("map", "")) != String(rb.get("map", "")):
		return INF
	var ta := CombatState.token_of(state, a)
	var tb := CombatState.token_of(state, b)
	if ta.is_empty() or tb.is_empty():
		return INF
	var map := TableData.map_of(state, String(ra["map"]))
	var grid: Dictionary = map.get("grid", {})
	var pa := TableData.token_pos(ta)
	if pos_a is Vector2:
		pa = pos_a
	# Bigger creatures fill more squares: measure between the nearest squares of each.
	var best := INF
	for ca: Vector2 in _cells(pa, TableData.footprint(String(ta.get("size", "medium")))):
		for cb: Vector2 in _cells(TableData.token_pos(tb), TableData.footprint(String(tb.get("size", "medium")))):
			best = minf(best, TableGrid.distance_ft(grid, ca, cb))
	return best


## The centres of the squares a token of `footprint` squares a side covers, centred on `pos`.
static func _cells(pos: Vector2, footprint: int) -> Array[Vector2]:
	var f := maxi(footprint, 1)
	var tl := Vector2(floorf(pos.x - f / 2.0 + 0.01), floorf(pos.y - f / 2.0 + 0.01))
	var out: Array[Vector2] = []
	for i in f:
		for j in f:
			out.append(tl + Vector2(i + 0.5, j + 0.5))
	return out


static func _hostile(a: Dictionary, b: Dictionary) -> bool:
	var a_party := String(a.get("kind", "")) == "pc" or bool(a.get("ally", false))
	var b_party := String(b.get("kind", "")) == "pc" or bool(b.get("ally", false))
	return a_party != b_party


## Who may make an opportunity attack against `mover_id` moving along `path` (cell positions, from the
## start to the end): enemies on the same map whose reach the move leaves, who can act (not incapacitated,
## not defeated) and still have their reaction. [{"attacker", "target", "text"}]
static func opportunity_attacks(state: Dictionary, mover_id: String, path: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var mover := CombatState.combatant(state, mover_id)
	if mover.is_empty() or path.size() < 2 or not CombatState.is_active(state):
		return out
	if CombatState.has_state(mover, "disengaged"):
		return out  # Disengage (D2-SYS-52): no opportunity attacks, the heroes' reaction prompts included
	for c: Dictionary in CombatState.in_order(state):
		if String(c["id"]) == mover_id or not _hostile(mover, c) or CombatState.is_defeated(state, c) or CombatState.is_dying(state, c):
			continue
		if int((c.get("economy", {}) as Dictionary).get("reaction", 1)) <= 0:
			continue
		if Conditions.incapacitated(CombatState.effects(state, c)):
			continue
		var reach := float(reach_ft(state, c)) + 0.01
		for i in range(path.size() - 1):
			var here := gap_ft(state, mover, c, path[i])
			var there := gap_ft(state, mover, c, path[i + 1])
			if here <= reach and there > reach:
				out.append({"attacker": String(c["id"]), "target": mover_id,
					"text": "%s leaves %s's reach: %s may make an opportunity attack (its reaction)." % [mover.get("name", ""), c.get("name", ""), c.get("name", "")]})
				break
	return out


## The same, for a table.token.moved event's payload {map, id, from: {x, y}, path: [[x, y]...], to: {x, y}}.
static func for_move_event(state: Dictionary, payload: Dictionary) -> Array[Dictionary]:
	var mover := CombatState.by_token(state, str(payload.get("map", "")), str(payload.get("id", "")))
	if mover.is_empty():
		return [] as Array[Dictionary]
	var from: Dictionary = payload.get("from", {}) if payload.get("from") is Dictionary else {}
	var to: Dictionary = payload.get("to", {}) if payload.get("to") is Dictionary else {}
	var path: Array = [Vector2(float(from.get("x", 0.0)), float(from.get("y", 0.0)))]
	for p: Variant in payload.get("path", []):
		if p is Array and (p as Array).size() >= 2:
			path.append(Vector2(float((p as Array)[0]), float((p as Array)[1])))
	var end := Vector2(float(to.get("x", 0.0)), float(to.get("y", 0.0)))
	if (path.back() as Vector2).distance_to(end) > 1e-4:
		path.append(end)
	return opportunity_attacks(state, String(mover["id"]), path)
