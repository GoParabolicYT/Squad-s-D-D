class_name CombatPlacement
extends RefCounted
## Where new monsters' tokens go on the map (D2-SYS-03): free squares around a spot the DM picked (or the
## board's selection, or the map's middle), a creature's whole footprint clear of every other token. Pure.
##
##   var specs := CombatPlacement.place(state, specs, map_id, Vector2(12.5, 8.5))
##   # each monster spec without a token gains "place": {map, at: [x, y], model, size}; CombatModule makes the
##   # token in the same step as the fight starts (one undo).

const MAX_RING := 40


## `specs` with "place" added to every monster (or NPC) that has no token or character. `near`: cells; INF
## means the middle of the map. `models`: func(monster_id) -> model path (MonsterModels.model_for by default).
static func place(state: Dictionary, specs: Array, map_id: String, near: Vector2 = Vector2.INF, models: Callable = Callable()) -> Array:
	var map := TableData.map_of(state, map_id)
	if map.is_empty():
		return specs
	var taken := occupied(map)
	var bounds := TableGrid.bounds(map)
	var start := near if is_finite(near.x) and is_finite(near.y) else bounds.get_center()
	var out: Array = []
	for s: Variant in specs:
		if not (s is Dictionary):
			out.append(s)
			continue
		var sd: Dictionary = (s as Dictionary).duplicate()
		var has_token := sd.get("token") is Dictionary and not (sd["token"] as Dictionary).is_empty()
		if has_token or not str(sd.get("character", "")).is_empty() or bool(sd.get("lair", false)):
			out.append(sd)
			continue
		var mid := str(sd.get("monster", ""))
		var size := str(MonsterStats.entry(mid).get("size", "medium")).to_lower() if not mid.is_empty() else "medium"
		if not TableData.sizes().has(size):
			size = "medium"
		var f := TableData.footprint(size)
		var at := free_spot(bounds, taken, start, f)
		if not is_finite(at.x):
			out.append(sd)  # the map is full: the monster joins without a token
			continue
		_take(taken, at, f)
		var model := ""
		if not mid.is_empty():
			model = str(models.call(mid)) if models.is_valid() else MonsterModels.model_for(mid)
		sd["place"] = {"map": map_id, "at": [at.x, at.y], "model": model, "size": size}
		out.append(sd)
	return out


## Squares covered by the map's tokens: {Vector2i: true}.
static func occupied(map: Dictionary) -> Dictionary:
	var out := {}
	var toks := TableData.items(map, "tokens")
	for tid: Variant in toks:
		var tok: Dictionary = toks[tid]
		_take(out, TableData.token_pos(tok), TableData.footprint(String(tok.get("size", "medium"))))
	return out


## The token position (cells) nearest `near` where a footprint-`f` creature fits on free squares inside
## `bounds`; Vector2.INF when there's no room.
static func free_spot(bounds: Rect2, taken: Dictionary, near: Vector2, f: int) -> Vector2:
	var c0 := Vector2i(floori(near.x - f / 2.0 + 0.5), floori(near.y - f / 2.0 + 0.5))
	for r in MAX_RING:
		var best := Vector2.INF
		var best_d := INF
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var tl := c0 + Vector2i(dx, dy)
				if not _fits(bounds, taken, tl, f):
					continue
				var at := Vector2(tl) + Vector2.ONE * (f / 2.0)
				var d := at.distance_squared_to(near)
				if d < best_d:
					best_d = d
					best = at
		if is_finite(best.x):
			return best
	return Vector2.INF


static func _fits(bounds: Rect2, taken: Dictionary, tl: Vector2i, f: int) -> bool:
	if tl.x < floori(bounds.position.x) or tl.y < floori(bounds.position.y):
		return false
	if tl.x + f > floori(bounds.end.x) or tl.y + f > floori(bounds.end.y):
		return false
	for y in f:
		for x in f:
			if taken.has(tl + Vector2i(x, y)):
				return false
	return true


## Marks the squares a footprint-`f` token at `p` (its centre, in cells) covers.
static func _take(taken: Dictionary, p: Vector2, f: int) -> void:
	var tl := Vector2i(roundi(p.x - f / 2.0), roundi(p.y - f / 2.0))
	for y in f:
		for x in f:
			taken[tl + Vector2i(x, y)] = true
