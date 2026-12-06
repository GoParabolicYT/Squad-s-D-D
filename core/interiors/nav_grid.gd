class_name NavGrid
extends RefCounted
## Walking paths on a square battle map: the "navmesh" of a 5 ft grid. A* over the squares a creature can
## stand on goes around walls, closed doors, solid props (crates, tables, pillars...), other creatures and
## the map edge, and prices every step exactly like TableMovement.plan (the map's diagonal rule and
## difficult terrain). The waypoints it returns are every square of the path, which plan() accepts as they
## are, so the route a player is shown is the route the host allows.
##
## Pure and deterministic (same map, same answer on every PC), like the rest of core/.
##
##   NavGrid.find(map, tok, goal, {"open_doors": true}) -> Result {"waypoints", "cost_ft", "end", "reached", "doors"}
##   NavGrid.reachable(map, tok, budget_ft)            -> {square centre (Vector2): feet} for a move-range overlay
##   NavGrid.free_spot(map, tok, near, taken)          -> where a creature arriving at `near` can stand
##
## Rules (PHB ch.9, "Movement" and "Moving Around Other Creatures"):
## - you may move through an ally's space but not end there; an enemy's space blocks you unless one of you is
##   two or more sizes bigger; hidden creatures are ignored unless the planner is the DM's ("dm": true), so a
##   path never gives a hidden monster away;
## - no squeezing diagonally past a wall corner, between two solid things, or diagonally through a doorway;
## - a closed door blocks, unless "open_doors" is on and the door isn't locked: the path then goes through it
##   and "doors" lists the ids to open first (opening a door is a free object interaction);
## - options: "max_ft" (go as far as this allows toward the goal), "closest" (default true: if the goal can't
##   be reached, stop at the reachable square nearest to it), "actor" (whose secret-door knowledge to use),
##   "ignore_creatures".

const MAX_EXPANSIONS := 200000
const SIZE_ORDER: Array[String] = ["tiny", "small", "medium", "large", "huge", "gargantuan"]
const _DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
const ALLY := "ally"
const PASS := "pass"     # an enemy two or more sizes away: you may move through, not stop
const ENEMY := "enemy"


## A path for token `tok` to `goal` (cells). See the class comment for `opts`.
static func find(map: Dictionary, tok: Dictionary, goal: Vector2, opts: Dictionary = {}) -> Result:
	if TableGrid.type_of(map.get("grid", {})) != TableGrid.SQUARE:
		return Result.fail(&"not_square", "Automatic paths work on square grids. Drag the token along the way you want instead.")
	if not (is_finite(goal.x) and is_finite(goal.y)):
		return Result.fail(&"bad_position", "That spot isn't on the map.")
	var p := Planner.new(map, tok, opts)
	var start := p.anchor_of(TableData.token_pos(tok))
	var target := p.anchor_of(goal)
	if not p.in_bounds(start):
		return Result.fail(&"off_map", "The token isn't on the map.")
	if start == target:
		return Result.success({"waypoints": [] as Array[Vector2], "cost_ft": 0.0, "end": p.centre(start), "reached": true, "doors": PackedStringArray()})
	var closest := bool(opts.get("closest", true))
	var target_ok := p.in_bounds(target) and p.can_stand(target) and p.creature_at(target).is_empty()
	if not target_ok and not closest:
		return Result.fail(&"blocked_goal", "Nobody can stand there: something solid or someone is already in that spot.")
	var max_ft := float(opts.get("max_ft", INF))
	var search := p.search(start, target, max_ft)
	if search.has("error"):
		return Result.fail(&"too_complex", String(search["error"]))
	var end_key := int(search["end"])
	if end_key < 0 or (not closest and not bool(search["reached"])):
		return Result.fail(&"no_path", "There's no way to walk there: walls, closed doors or furniture block every route. Open a door, or ask the DM.")
	var out := p.unwind(end_key, search)
	return Result.success(out)


## Every square `tok` can end its move on within `budget_ft` (the start included at 0 ft).
static func reachable(map: Dictionary, tok: Dictionary, budget_ft: float, opts: Dictionary = {}) -> Dictionary:
	var out: Dictionary = {}
	if TableGrid.type_of(map.get("grid", {})) != TableGrid.SQUARE:
		return out
	var p := Planner.new(map, tok, opts)
	var start := p.anchor_of(TableData.token_pos(tok))
	if not p.in_bounds(start):
		return out
	var search := p.search(start, Vector2i(-1000000, -1000000), budget_ft)
	var g: Dictionary = search.get("g", {})
	for k: Variant in g:
		var a := p.anchor_of_key(int(k))
		if a != start and not (p.can_stand(a) and p.creature_at(a).is_empty()):
			continue
		var c := p.centre(a)
		var cost := float(g[k])
		if not out.has(c) or cost < float(out[c]):
			out[c] = snappedf(cost, 0.01)
	return out


## Where a creature arriving at `near` can stand: the nearest walkable, empty square reachable from `near`
## without crossing a wall (so it never lands behind one), avoiding the squares in `taken` (centres already
## promised to others). Returns `near` snapped when nothing is free within 8 squares.
static func free_spot(map: Dictionary, tok: Dictionary, near: Vector2, taken: Array[Vector2] = []) -> Vector2:
	var p := Planner.new(map, tok, {"dm": true, "open_doors": false})
	var start := p.anchor_of(near)
	if not p.in_bounds(start):
		var b := TableGrid.bounds(map)
		start = p.anchor_of(b.get_center())
	var seen: Dictionary = {start: true}
	var queue: Array[Vector2i] = [start]
	var head := 0
	while head < queue.size():
		var a: Vector2i = queue[head]
		head += 1
		var c := p.centre(a)
		if p.can_stand(a) and p.creature_at(a).is_empty() and not _taken(c, taken, p.fp):
			return c
		if absi(a.x - start.x) > 8 or absi(a.y - start.y) > 8:
			continue
		for d in _DIRS:
			var b2 := a + d
			if seen.has(b2) or not p.in_bounds(b2):
				continue
			seen[b2] = true
			# spread out through anything but walls: a crowded doorway still finds the room behind it
			if not VisibilityPolygon.blocked(c, p.centre(b2), p.hard_walls):
				queue.append(b2)
	return p.centre(start)


static func _taken(c: Vector2, taken: Array[Vector2], fp: int) -> bool:
	for t in taken:
		if absf(t.x - c.x) < float(fp) - 1e-3 and absf(t.y - c.y) < float(fp) - 1e-3:
			return true
	return false


## The size rank of a token (tiny = 0 ... gargantuan = 5).
static func size_rank(tok: Dictionary) -> int:
	var i := SIZE_ORDER.find(String(tok.get("size", "medium")))
	return 2 if i < 0 else i


## Which side a token is on: "party" for anything a player owns or a hero, "dm" for the DM's creatures.
static func side_of(tok: Dictionary) -> String:
	if not String(tok.get("owner", "")).is_empty() or not TokenModule.hero_of(tok).is_empty():
		return "party"
	return "dm"


# ------------------------------------------------------------------------------------------------ the planner

class Planner:
	extends RefCounted
	var map: Dictionary
	var fp := 1
	var off := 0.5            # 0.5 when the centre sits in a square (odd footprints), 0 on a corner (even)
	var half := 0.5
	var ft := 5.0
	var rule := TableGrid.RULE_5E
	var lo := Vector2i.ZERO   # anchor range: centre = anchor + (off, off)
	var hi := Vector2i.ZERO
	var width := 1
	var hard := PackedVector2Array()        # always blocks a step: walls, closed doors that stay shut, props
	var hard_walls := PackedVector2Array()  # walls and doors only (no props): for spreading out on arrival
	var door_ids := PackedStringArray()     # closed doors a path may open, one id per segment pair below
	var door_segs := PackedVector2Array()
	var solid: Dictionary = {}              # Vector2i square -> true: inside a prop that blocks movement
	var creatures: Dictionary = {}          # Vector2i square -> ALLY | PASS | ENEMY
	var _stand: Dictionary = {}

	func _init(m: Dictionary, tok: Dictionary, opts: Dictionary) -> void:
		map = m
		var grid: Dictionary = m.get("grid", {})
		fp = TableData.footprint(String(tok.get("size", "medium")))
		off = 0.5 if fp % 2 == 1 else 0.0
		half = float(fp) * 0.5
		ft = TableGrid.feet_per_cell(grid)
		rule = TableGrid.diagonal_rule(grid)
		var b := TableGrid.bounds(m)
		lo = Vector2i(ceili(b.position.x + half - off - 1e-6), ceili(b.position.y + half - off - 1e-6))
		hi = Vector2i(floori(b.end.x - half - off + 1e-6), floori(b.end.y - half - off + 1e-6))
		width = maxi(hi.x - lo.x + 1, 1)
		_walls(bool(opts.get("open_doors", false)), String(opts.get("actor", "")), bool(opts.get("dm", false)))
		_solids()
		if not bool(opts.get("ignore_creatures", false)):
			_creatures(tok, bool(opts.get("dm", false)))

	func centre(a: Vector2i) -> Vector2:
		return Vector2(float(a.x) + off, float(a.y) + off)

	func anchor_of(p: Vector2) -> Vector2i:
		var c := TableGrid.snap({"type": TableGrid.SQUARE}, p, fp)
		return Vector2i(roundi(c.x - off), roundi(c.y - off))

	func in_bounds(a: Vector2i) -> bool:
		return a.x >= lo.x and a.y >= lo.y and a.x <= hi.x and a.y <= hi.y

	func key_of(a: Vector2i, parity: int) -> int:
		return ((a.y - lo.y) * width + (a.x - lo.x)) * 2 + parity

	func anchor_of_key(k: int) -> Vector2i:
		var idx := k >> 1
		return Vector2i(lo.x + idx % width, lo.y + floori(float(idx) / float(width)))

	## The squares a footprint at anchor `a` covers.
	func squares(a: Vector2i) -> Array[Vector2i]:
		var out: Array[Vector2i] = []
		var tl := a - Vector2i(fp >> 1, fp >> 1)
		for j in fp:
			for i in fp:
				out.append(tl + Vector2i(i, j))
		return out

	## Can a creature of this size stand with its centre at anchor `a` (ignoring other creatures)?
	func can_stand(a: Vector2i) -> bool:
		if _stand.has(a):
			return bool(_stand[a])
		var ok := in_bounds(a)
		if ok:
			for s in squares(a):
				if solid.has(s):
					ok = false
					break
		if ok and fp > 1:
			ok = not _crossed_inside(a)
		_stand[a] = ok
		return ok

	## The worst creature kind on the squares at anchor `a` ("" when empty).
	func creature_at(a: Vector2i) -> String:
		var worst := ""
		for s in squares(a):
			var k := String(creatures.get(s, ""))
			if _rank(k) > _rank(worst):
				worst = k
		return worst

	## Can a creature step from anchor `a` to the neighbouring anchor `b`? Doors crossed are added to `doors`.
	func step_ok(a: Vector2i, b: Vector2i, doors: PackedStringArray) -> bool:
		if not can_stand(b) or creature_at(b) == ENEMY:
			return false
		var ca := centre(a)
		var cb := centre(b)
		if VisibilityPolygon.blocked(ca, cb, hard):
			return false
		var d := b - a
		if d.x != 0 and d.y != 0:
			# no corner cutting: both straight legs must be clear of walls, doors and solid things
			for leg: Vector2i in [a + Vector2i(d.x, 0), a + Vector2i(0, d.y)]:
				if not can_stand(leg):
					return false
				var cl := centre(leg)
				if VisibilityPolygon.blocked(ca, cl, hard) or VisibilityPolygon.blocked(cl, cb, hard):
					return false
				if _crosses_door(ca, cl) or _crosses_door(cl, cb):
					return false
			if _crosses_door(ca, cb):
				return false
			return true
		var i := 0
		while i + 1 < door_segs.size():
			var seg := PackedVector2Array([door_segs[i], door_segs[i + 1]])
			if VisibilityPolygon.blocked(ca, cb, seg):
				var id := door_ids[i >> 1]
				if not id in doors:
					doors.append(id)
			i += 2
		return true

	## What a step costs in feet, and the new diagonal parity (for the alternate 5/10 rule).
	func step_cost(a: Vector2i, b: Vector2i, parity: int) -> Vector2:
		var d := b - a
		var step_ft := ft
		var np := parity
		if d.x != 0 and d.y != 0:
			match rule:
				TableGrid.RULE_ALTERNATE:
					step_ft = ft * (2.0 if parity == 1 else 1.0)
					np = 1 - parity
				TableGrid.RULE_EUCLIDEAN:
					step_ft = ft * sqrt(2.0)
		return Vector2(step_ft * TableMovement.terrain_multiplier(map, centre(a), centre(b)), float(np))

	func heuristic(a: Vector2i, t: Vector2i) -> float:
		var dx := absi(t.x - a.x)
		var dy := absi(t.y - a.y)
		if rule == TableGrid.RULE_EUCLIDEAN:
			return (float(maxi(dx, dy)) + (sqrt(2.0) - 1.0) * float(mini(dx, dy))) * ft
		return float(maxi(dx, dy)) * ft

	## A* from `start` toward `target` within `max_ft`. Returns {"end": key or -1, "g", "came", "via", "reached"}.
	## The end is the target when reached; otherwise the reachable stopping square nearest to the target.
	func search(start: Vector2i, target: Vector2i, max_ft: float) -> Dictionary:
		var g: Dictionary = {}
		var came: Dictionary = {}
		var via: Dictionary = {}
		var closed: Dictionary = {}
		var heap := MinHeap.new()
		var s0 := key_of(start, 0)
		g[s0] = 0.0
		heap.push(s0, heuristic(start, target), 0.0)
		var best := -1
		var best_d := INF
		var best_g := INF
		var expansions := 0
		var found := -1
		while not heap.is_empty():
			var k := heap.pop()
			if closed.has(k):
				continue
			closed[k] = true
			expansions += 1
			if expansions > MAX_EXPANSIONS:
				return {"error": "That trip is too long to plan in one go. Pick a nearer spot first."}
			var a := anchor_of_key(k)
			var gk := float(g[k])
			var standable := k == s0 or (can_stand(a) and creature_at(a).is_empty())
			if a == target and standable:
				found = k
				break
			if standable:
				var dist := centre(a).distance_to(centre(target))
				if dist < best_d - 1e-6 or (absf(dist - best_d) <= 1e-6 and gk < best_g):
					best = k
					best_d = dist
					best_g = gk
			var parity := k & 1
			for d in _DIRS:
				var b := a + d
				if not in_bounds(b):
					continue
				var doors := PackedStringArray()
				if not step_ok(a, b, doors):
					continue
				var cost := step_cost(a, b, parity)
				var nk := key_of(b, int(cost.y))
				var ng := gk + cost.x
				if ng > max_ft + 1e-6:
					continue
				if closed.has(nk) or ng >= float(g.get(nk, INF)) - 1e-9:
					continue
				g[nk] = ng
				came[nk] = k
				via[nk] = doors
				heap.push(nk, ng + heuristic(b, target), heuristic(b, target))
		var end := found
		if end < 0 and best != s0:
			end = best
		return {"end": end, "g": g, "came": came, "via": via, "reached": found >= 0, "start": s0}

	## Turns a search result into the waypoints TableMovement.plan takes.
	func unwind(end_key: int, search: Dictionary) -> Dictionary:
		var came: Dictionary = search["came"]
		var via: Dictionary = search["via"]
		var g: Dictionary = search["g"]
		var keys: Array[int] = []
		var k := end_key
		var s0 := int(search["start"])
		while k != s0:
			keys.append(k)
			k = int(came[k])
		keys.reverse()
		var waypoints: Array[Vector2] = []
		var doors := PackedStringArray()
		for kk in keys:
			waypoints.append(centre(anchor_of_key(kk)))
			for id: String in (via.get(kk, PackedStringArray()) as PackedStringArray):
				if not id in doors:
					doors.append(id)
		return {"waypoints": waypoints, "cost_ft": snappedf(float(g[end_key]), 0.01), "end": centre(anchor_of_key(end_key)),
			"reached": bool(search["reached"]), "doors": doors}

	func _crosses_door(a: Vector2, b: Vector2) -> bool:
		return not door_segs.is_empty() and VisibilityPolygon.blocked(a, b, door_segs)

	## For creatures bigger than a square: does a wall or solid outline run through the middle of the base?
	func _crossed_inside(a: Vector2i) -> bool:
		var c := centre(a)
		var r := Rect2(c - Vector2(half, half) + Vector2(0.05, 0.05), Vector2(float(fp) - 0.1, float(fp) - 0.1))
		var edges: Array[Vector2] = [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
		var i := 0
		while i + 1 < hard.size():
			var p := hard[i]
			var q := hard[i + 1]
			i += 2
			if r.has_point(p) or r.has_point(q):
				return true
			for e in 4:
				if Geometry2D.segment_intersects_segment(p, q, edges[e], edges[(e + 1) % 4]) != null:
					return true
		return false

	func _walls(open_doors: bool, actor: String, dm: bool) -> void:
		var walls := TableData.items(map, "walls")
		var ids := walls.keys()
		ids.sort()
		for id: Variant in ids:
			var w: Dictionary = walls[id]
			if not VisionQuery.wall_blocks(w, VisionQuery.MOVE, Vector2.ZERO):
				continue
			var a := TableData.vec(w.get("a"))
			var b := TableData.vec(w.get("b"))
			var door: Variant = w.get("door", null)
			var locked := door is Dictionary and bool((door as Dictionary).get("locked", false))
			var known := WallModule.known_door(w, actor, dm) if not actor.is_empty() else WallModule.is_door(w)
			if open_doors and known and not locked:
				door_ids.append(String(w.get("id", str(id))))
				door_segs.append(a)
				door_segs.append(b)
			else:
				hard.append(a)
				hard.append(b)
		hard_walls = hard.duplicate()
		hard.append_array(PropModule.segments(map, VisionQuery.MOVE))

	func _solids() -> void:
		var props := TableData.items(map, "props")
		var ids := props.keys()
		ids.sort()
		for id: Variant in ids:
			var p: Dictionary = props[id]
			if not bool(p.get("blocks_move", false)):
				continue
			var poly := PropModule.corners(p)
			var box := Rect2(poly[0], Vector2.ZERO)
			for v in poly:
				box = box.expand(v)
			for y in range(floori(box.position.y), ceili(box.end.y)):
				for x in range(floori(box.position.x), ceili(box.end.x)):
					if Geometry2D.is_point_in_polygon(Vector2(float(x) + 0.5, float(y) + 0.5), poly):
						solid[Vector2i(x, y)] = true

	func _creatures(mover: Dictionary, dm: bool) -> void:
		var me := String(mover.get("id", ""))
		var side := NavGrid.side_of(mover)
		var my_rank := NavGrid.size_rank(mover)
		var toks := TableData.items(map, "tokens")
		var ids := toks.keys()
		ids.sort()
		for id: Variant in ids:
			if String(id) == me:
				continue
			var t: Dictionary = toks[id]
			if bool(t.get("hidden", false)) and not dm:
				continue
			if "dead" in (t.get("conditions", []) as Array):
				continue
			var kind := ALLY
			if NavGrid.side_of(t) != side:
				kind = PASS if absi(NavGrid.size_rank(t) - my_rank) >= 2 else ENEMY
			var n := TableData.footprint(String(t.get("size", "medium")))
			var c := TableData.token_pos(t)
			var tl := Vector2i(floori(c.x - float(n) * 0.5 + 1e-6), floori(c.y - float(n) * 0.5 + 1e-6))
			for j in n:
				for i in n:
					var s := tl + Vector2i(i, j)
					if _rank(kind) > _rank(String(creatures.get(s, ""))):
						creatures[s] = kind

	func _rank(kind: String) -> int:
		match kind:
			ENEMY:
				return 3
			PASS:
				return 2
			ALLY:
				return 1
		return 0


## A small binary min-heap of int keys ordered by (f, h, key): deterministic tie-breaks on every PC.
class MinHeap:
	extends RefCounted
	var _k := PackedInt64Array()
	var _f := PackedFloat64Array()
	var _h := PackedFloat64Array()

	func is_empty() -> bool:
		return _k.is_empty()

	func push(key: int, f: float, h: float) -> void:
		_k.append(key)
		_f.append(f)
		_h.append(h)
		var i := _k.size() - 1
		while i > 0:
			var parent := (i - 1) >> 1
			if not _less(i, parent):
				break
			_swap(i, parent)
			i = parent

	func pop() -> int:
		var top := int(_k[0])
		var last := _k.size() - 1
		_swap(0, last)
		_k.resize(last)
		_f.resize(last)
		_h.resize(last)
		var i := 0
		while true:
			var l := i * 2 + 1
			var r := l + 1
			var m := i
			if l < last and _less(l, m):
				m = l
			if r < last and _less(r, m):
				m = r
			if m == i:
				break
			_swap(i, m)
			i = m
		return top

	func _less(a: int, b: int) -> bool:
		if absf(_f[a] - _f[b]) > 1e-9:
			return _f[a] < _f[b]
		if absf(_h[a] - _h[b]) > 1e-9:
			return _h[a] < _h[b]
		return _k[a] < _k[b]

	func _swap(a: int, b: int) -> void:
		var k := _k[a]
		_k[a] = _k[b]
		_k[b] = k
		var f := _f[a]
		_f[a] = _f[b]
		_f[b] = f
		var h := _h[a]
		_h[a] = _h[b]
		_h[b] = h
