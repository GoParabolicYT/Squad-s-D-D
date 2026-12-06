class_name AiGrid
extends RefCounted
## Walking distances for the monster AI, fast enough to plan a group of six in a few milliseconds each.
## It walks by NavGrid's own rules (its Planner decides which steps are open: walls, closed doors, solid props,
## no corner cutting, the map edge, a big creature's whole base; and what each step costs: the diagonal rule
## and difficult terrain), but caches every answer about the map, which doesn't change during a plan, so the
## flood for the next monster of a group costs only the search itself. Creatures are given per flood.
##
## The squares a path enters are exactly the waypoints TableMovement.plan (the host) takes.
## Pure and deterministic, like NavGrid.

const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
const ALLY := "ally"
const PASS := "pass"
const ENEMY := "enemy"

var planner: NavGrid.Planner
var fp := 1
var lo := Vector2i.ZERO
var hi := Vector2i.ZERO
var width := 1
var height := 1
var _edge := PackedByteArray()     # (index * 8 + dir): 0 unknown, 1 open, 2 blocked
var _stand := PackedByteArray()    # 0 unknown, 1 yes, 2 no
var _terrain := PackedFloat32Array()


func _init(map: Dictionary, tok: Dictionary) -> void:
	planner = NavGrid.Planner.new(map, tok, {"dm": true, "ignore_creatures": true, "open_doors": false})
	fp = planner.fp
	lo = planner.lo
	hi = planner.hi
	width = maxi(hi.x - lo.x + 1, 1)
	height = maxi(hi.y - lo.y + 1, 1)
	var n := width * height
	_edge.resize(n * 8)
	_stand.resize(n)
	_terrain.resize(n)
	_terrain.fill(-1.0)


func index(a: Vector2i) -> int:
	return (a.y - lo.y) * width + (a.x - lo.x)


func in_bounds(a: Vector2i) -> bool:
	return a.x >= lo.x and a.y >= lo.y and a.x <= hi.x and a.y <= hi.y


func centre(a: Vector2i) -> Vector2:
	return planner.centre(a)


func anchor_of(p: Vector2) -> Vector2i:
	return planner.anchor_of(p)


func can_stand(a: Vector2i) -> bool:
	if not in_bounds(a):
		return false
	var i := index(a)
	if _stand[i] == 0:
		_stand[i] = 1 if planner.can_stand(a) else 2
	return _stand[i] == 1


## Is the step from `a` in direction `d` open (walls, doors, props, corners; creatures aside)?
func open_step(a: Vector2i, d: int) -> bool:
	var k := index(a) * 8 + d
	var v := _edge[k]
	if v == 0:
		var b := a + DIRS[d]
		var ok := in_bounds(b) and can_stand(b) and planner.step_ok(a, b, PackedStringArray())
		_edge[k] = 1 if ok else 2
		return ok
	return v == 1


func terrain(a: Vector2i) -> float:
	var i := index(a)
	if _terrain[i] < 0.0:
		var c := centre(a)
		_terrain[i] = TableMovement.terrain_multiplier(planner.map, c, c)
	return _terrain[i]


## The worst creature on the squares a base at `a` covers ("" when empty).
func occupant(a: Vector2i, occ: Dictionary) -> String:
	if occ.is_empty():
		return ""
	if fp == 1:
		return String(occ.get(a, ""))
	var worst := ""
	var tl := a - Vector2i(fp >> 1, fp >> 1)
	for j in fp:
		for i in fp:
			var k := String(occ.get(tl + Vector2i(i, j), ""))
			if k == ENEMY:
				return ENEMY
			if k == PASS or (k == ALLY and worst.is_empty()):
				worst = k
	return worst


## Per anchor index, the worst creature a base there would stand on: 0 none, 1 ally, 2 one it may pass, 3 enemy.
func occupancy_codes(occ: Dictionary) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(width * height)
	out.fill(0)
	var r := fp >> 1
	for sv: Variant in occ:
		var sq: Vector2i = sv
		var kind := String(occ[sv])
		var code := 3 if kind == ENEMY else (2 if kind == PASS else 1)
		# every anchor whose base covers this square: tl = a - r .. tl + fp - 1 holds it
		for ay in range(sq.y + r - fp + 1, sq.y + r + 1):
			for ax in range(sq.x + r - fp + 1, sq.x + r + 1):
				var a := Vector2i(ax, ay)
				if in_bounds(a):
					var i := index(a)
					if out[i] < code:
						out[i] = code
	return out


## Every square a creature starting at `start` can end its move on within `budget` feet, with the way there.
## `occ`: square (Vector2i) -> ALLY | PASS | ENEMY for the other creatures (see AiWorld.occupancy).
## Value: {"cells": {centre (Vector2): feet}, "best", "came", "s0"}; use path() for the waypoints.
##
## Dijkstra over (square, diagonal parity) states with a bucket queue: every step costs at least one square's
## feet, twice a bucket's width, so states in one bucket never improve each other and the order is exact.
func flood(start: Vector2, budget: float, occ: Dictionary) -> Dictionary:
	var s0a := anchor_of(start)
	var cells: Dictionary = {}
	var n := width * height
	var best := PackedInt32Array()
	var came := PackedInt32Array()
	if not in_bounds(s0a):
		return {"cells": cells, "best": best, "came": came, "s0": -1}
	best.resize(n)
	best.fill(-1)
	came.resize(n * 2)
	came.fill(-1)
	var g := PackedFloat32Array()
	g.resize(n * 2)
	g.fill(INF)
	var closed := PackedByteArray()
	closed.resize(n * 2)
	closed.fill(0)
	var oc := occupancy_codes(occ)
	var alt := planner.rule == TableGrid.RULE_ALTERNATE
	var euclid := planner.rule == TableGrid.RULE_EUCLIDEAN
	var ft := planner.ft
	var diag := ft * sqrt(2.0)
	var off := planner.off
	var unit := maxf(ft * 0.5, 0.01)
	var nb := int(maxf(budget, 0.0) / unit) + 2
	var head := PackedInt32Array()
	head.resize(nb)
	head.fill(-1)
	var ek := PackedInt32Array()   # queue entries: state key
	var en := PackedInt32Array()   # queue entries: next entry in the same bucket
	var s0 := index(s0a) * 2
	g[s0] = 0.0
	ek.append(s0)
	en.append(-1)
	head[0] = 0
	for bucket in nb:
		while head[bucket] != -1:
			var e := head[bucket]
			head[bucket] = en[e]
			var k := ek[e]
			if closed[k] == 1:
				continue
			closed[k] = 1
			var gk := g[k]
			var ai := k >> 1
			var ax := lo.x + ai % width
			var ay := lo.y + ai / width
			var parity := k & 1
			if k == s0 or oc[ai] == 0:
				var c := Vector2(float(ax) + off, float(ay) + off)
				if not cells.has(c) or gk < float(cells[c]):
					cells[c] = gk
					best[ai] = k
			var ebase := ai * 8
			for d in 8:
				var ev := _edge[ebase + d]
				if ev == 0:
					ev = 1 if open_step(Vector2i(ax, ay), d) else 2
				if ev != 1:
					continue
				var dv: Vector2i = DIRS[d]
				var bi := ai + dv.y * width + dv.x
				if oc[bi] == 3:
					continue
				var step := ft
				var np := parity
				if d >= 4:
					if alt:
						step = ft * (2.0 if parity == 1 else 1.0)
						np = 1 - parity
					elif euclid:
						step = diag
				var tm := _terrain[bi]
				if tm < 0.0:
					tm = terrain(Vector2i(ax + dv.x, ay + dv.y))
				var ng := gk + step * tm
				if ng > budget + 1e-4:
					continue
				var nk := bi * 2 + np
				if closed[nk] == 1 or ng >= g[nk] - 1e-4:
					continue
				g[nk] = ng
				came[nk] = k
				var bb := mini(int(ng / unit + 1e-4), nb - 1)
				ek.append(nk)
				en.append(head[bb])
				head[bb] = ek.size() - 1
	return {"cells": cells, "best": best, "came": came, "s0": s0}


## The squares entered on the way to `goal` (a centre in fl["cells"]), start excluded; [] when not reached.
func path(fl: Dictionary, goal: Vector2) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var a := anchor_of(goal)
	if not in_bounds(a):
		return out
	var best: PackedInt32Array = fl.get("best", PackedInt32Array())
	var ai := index(a)
	if ai < 0 or ai >= best.size() or best[ai] < 0:
		return out
	var came: PackedInt32Array = fl["came"]
	var s0 := int(fl["s0"])
	var off := planner.off
	var k := best[ai]
	var guard := 0
	while k != s0 and k >= 0 and guard < 4096:
		var i := k >> 1
		out.append(Vector2(float(lo.x + i % width) + off, float(lo.y + i / width) + off))
		k = came[k]
		guard += 1
	out.reverse()
	return out
