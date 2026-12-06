class_name TableMovement
extends RefCounted
## Movement on the battle map (Phase 7.8): the path a token takes through its waypoints, what it costs in
## feet (the map's diagonal rule, difficult terrain, climbing or flying up), and whether a wall is in the way.
##
## Pure: the move command, the drag preview and the tests all call the same `plan()`, so what a player sees
## while dragging is exactly what the host will accept.


## Plans a move of token `tok` through `waypoints` (cells). Result.value =
##   {"path": Array[Vector2] every square entered, "cost_ft": float, "end": Vector2, "waypoints": Array[Vector2]}
## or a plain-English refusal with details {"at": index of the step that failed}.
static func plan(map: Dictionary, tok: Dictionary, waypoints: Array[Vector2], to_elevation: float = NAN) -> Result:
	var grid: Dictionary = map.get("grid", {})
	var fp := TableData.footprint(String(tok.get("size", "medium")))
	var bounds := TableGrid.bounds(map)
	var walls := VisionQuery.segments(map, VisionQuery.MOVE, Vector2.ZERO)
	var ft := TableGrid.feet_per_cell(grid)
	var rule := TableGrid.diagonal_rule(grid)
	var kind := TableGrid.type_of(grid)
	var cur := TableGrid.snap(grid, TableData.token_pos(tok), fp) if kind != TableGrid.GRIDLESS else TableData.token_pos(tok)
	var path: Array[Vector2] = []
	var snapped: Array[Vector2] = []
	var cost := 0.0
	var diagonals := 0
	var half := float(fp) * 0.5 if kind == TableGrid.SQUARE else 0.0
	for wp in waypoints:
		if not (is_finite(wp.x) and is_finite(wp.y)):
			return Result.fail(&"bad_position", "That spot isn't on the map.")
		var target := TableGrid.snap(grid, wp, fp)
		if target.x - half < bounds.position.x - 1e-4 or target.y - half < bounds.position.y - 1e-4 or target.x + half > bounds.end.x + 1e-4 or target.y + half > bounds.end.y + 1e-4:
			return Result.fail(&"off_map", "That's off the edge of the map.", {"at": path.size()})
		snapped.append(target)
		for step in TableGrid.steps(grid, cur, target, fp):
			if VisibilityPolygon.blocked(cur, step, walls):
				return Result.fail(&"wall_in_way", "A wall or closed door is in the way. Open the door first, or go around.", {"at": path.size(), "stop": TableData.arr(cur)})
			var step_ft := ft
			if kind == TableGrid.GRIDLESS:
				step_ft = cur.distance_to(step) * ft
			elif kind == TableGrid.SQUARE and not is_equal_approx(cur.x, step.x) and not is_equal_approx(cur.y, step.y):
				diagonals += 1
				match rule:
					TableGrid.RULE_ALTERNATE:
						step_ft = ft * (2.0 if diagonals % 2 == 0 else 1.0)
					TableGrid.RULE_EUCLIDEAN:
						step_ft = ft * sqrt(2.0)
			cost += step_ft * terrain_multiplier(map, cur, step)
			path.append(step)
			cur = step
	if is_finite(to_elevation):
		cost += absf(to_elevation - float(tok.get("elevation", 0.0)))
	return Result.success({"path": path, "cost_ft": snappedf(cost, 0.01), "end": cur, "waypoints": snapped})


## How much a step costs relative to normal ground: 2 in difficult terrain (PHB p.190), more if the DM says.
static func terrain_multiplier(map: Dictionary, from: Vector2, to: Vector2) -> float:
	var regions := TableData.items(map, "terrain")
	if regions.is_empty():
		return 1.0
	var best := 1.0
	var probe := to if TableGrid.type_of(map.get("grid", {})) != TableGrid.GRIDLESS else from.lerp(to, 0.5)
	for id: String in regions:
		var r: Dictionary = regions[id]
		var poly := PackedVector2Array()
		for v: Variant in r.get("poly", []):
			poly.append(TableData.vec(v))
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(probe, poly):
			best = maxf(best, float(r.get("cost", 2.0)))
	return best


## Feet still available this turn (speed minus feet already moved).
static func remaining_ft(tok: Dictionary) -> float:
	return float(tok.get("speed", 30)) - float(tok.get("moved_ft", 0.0))
