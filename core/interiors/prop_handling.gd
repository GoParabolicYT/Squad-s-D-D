class_name PropHandling
extends RefCounted
## Picking things up, carrying, dropping, throwing and dragging the scenery, by the 5e rules (PHB ch.7,
## "Lifting and Carrying"), alone or together:
## - carrying capacity is 15 x Strength pounds, and pushing, dragging or lifting is 30 x Strength; Tiny
##   creatures halve these, each size above Medium doubles them;
## - heroes who stand ready to help (the "help" command) add their capacity to the lifter's or dragger's;
## - within a quarter over the limit the answer is a Strength (Athletics) check, so the DM decides (the DM's
##   "force" lets it happen); further over, it simply doesn't move;
## - dragging something heavier than you can carry (but within your push/drag limit) moves it 5 ft at a time;
##   lighter things go up to 30 ft in one go;
## - a thrown object is an improvised weapon (1d4 + Strength modifier, 20/60 ft); how far it can go depends
##   on its weight and your Strength, and it stops at walls, tall scenery and the first creature in its way.
## The DM moves anything anywhere ("fling" for a throw with the same physics, the table's own prop tools for
## a plain move) and can set any prop's weight, or fix it in place.
##
## Weights come from core/interiors/data/prop_weights.json by prop kind (grown with the cube of the prop's
## scale), unless the DM set one for that prop. A prop being carried leaves its map (an ordinary item.removed,
## so sight and movement open up) and waits in state.interiors.held under its carrier; dropping or throwing it
## puts it back. Everything is an ordinary event, so all of it undoes.
##
## Who acts is always a token: payloads carry {map, token}. A hero's token carries for its hero (so the load
## follows them through doors and down stairs); other tokens carry under "token:<id>".

const LIFT := &"interiors.prop.lift"      # {map, token, prop, force?}
const DROP := &"interiors.prop.drop"      # {map, token, at?}
const THROW := &"interiors.prop.throw"    # {map, token, at}
const DRAG := &"interiors.prop.drag"      # {map, token, prop, to, force?}
const HELP := &"interiors.prop.help"      # {map, token, prop} or {map, token, clear: true}
const WEIGH := &"interiors.prop.weigh"    # DM: {map, prop, lb?, fixed?, clear?}
const FLING := &"interiors.prop.fling"    # DM: {map, prop, to}

const WEIGHT_CHANGED := &"interiors.weight.changed"
const THROWN := &"interiors.thrown"

const DATA_PATH := "res://core/interiors/data/prop_weights.json"
const SIZE_MULT := {"tiny": 0.5, "small": 1.0, "medium": 1.0, "large": 2.0, "huge": 4.0, "gargantuan": 8.0}
const CHECK_BAND := 1.25        # up to this much over the limit: a Strength (Athletics) check, the DM's call
const DRAG_FAR := 6.0           # squares a light load can be dragged in one go (30 ft)
const DRAG_HEAVY := 1.0         # squares a heavy load moves (5 ft)
const THROW_MAX_FT := 60.0      # an improvised weapon's long range
const THROW_NORMAL_FT := 20.0
const REACH := 0.5              # how far beyond a creature's own space it can reach (squares): adjacent
## Props that lie flat on the floor: others may come to rest on them.
const FLAT_DEFS: Array[String] = ["rug", "bloodstain", "scorch_mark", "magic_circle", "trapdoor", "tall_grass", "flowers"]

static var _weights: Dictionary = {}


static func register(reg: ActionRegistry) -> void:
	reg.command(LIFT, _handle_lift)
	reg.command(DROP, _handle_drop)
	reg.command(THROW, _handle_throw)
	reg.command(DRAG, _handle_drag)
	reg.command(HELP, _handle_help)
	reg.command(WEIGH, _handle_weigh)
	reg.command(FLING, _handle_fling)
	reg.event(WEIGHT_CHANGED, InteriorModule._reduce_entry.bind("weights", "key"), InteriorModule._invert_swap, _describe_weight)
	reg.event(THROWN, _reduce_thrown, InteriorModule._invert_swap, _describe_thrown)


# ------------------------------------------------------------------------------------------------ weights and strength

static func weights() -> Dictionary:
	if _weights.is_empty():
		var r := JsonUtil.read_file(DATA_PATH)
		_weights = r.value if r.ok and r.value is Dictionary else {"defs": {}, "per_cell_lb": 80}
	return _weights


## {lb, fixed} for a prop on `map_id`: the DM's own setting for it, else its kind's.
static func weight_of(state: Dictionary, map_id: String, prop: Dictionary) -> Dictionary:
	var own: Dictionary = (InteriorModule.root(state).get("weights", {}) as Dictionary).get(_key(map_id, String(prop.get("id", ""))), {})
	var scale := float(prop.get("scale", 1.0))
	var def: Dictionary = (weights().get("defs", {}) as Dictionary).get(String(prop.get("def", "")), {})
	var lb := 0.0
	if def.has("lb"):
		lb = float(def["lb"]) * scale * scale * scale
	else:
		var size := TableData.vec(prop.get("size", [1, 1]))
		lb = float(weights().get("per_cell_lb", 80)) * size.x * size.y * scale * scale
	var fixed := bool(def.get("fixed", false))
	if own.has("lb"):
		lb = float(own["lb"])
	if own.has("fixed"):
		fixed = bool(own["fixed"])
	return {"lb": snappedf(lb, 0.1), "fixed": fixed}


## A token's Strength score: its hero's sheet, else its own "str" field (the DM sets it for monsters), else 10.
static func strength(state: Dictionary, tok: Dictionary) -> int:
	var hero := TokenModule.hero_of(tok)
	if not hero.is_empty():
		var sheet := InteriorModule.hero_sheet(state, hero)
		var scores: Dictionary = sheet.get("abilities", {}) if sheet.get("abilities") is Dictionary else {}
		if scores.has("str"):
			return clampi(int(scores["str"]), 1, 30)
	if tok.get("str") is int or tok.get("str") is float:
		return clampi(int(tok["str"]), 1, 30)
	return 10


static func size_mult(tok: Dictionary) -> float:
	return float(SIZE_MULT.get(String(tok.get("size", "medium")), 1.0))


## {carry, push} in pounds for one creature.
static func capacity(state: Dictionary, tok: Dictionary) -> Dictionary:
	var s := float(strength(state, tok)) * size_mult(tok)
	return {"carry": 15.0 * s, "push": 30.0 * s}


## The key a token carries under: its hero, or "token:<id>".
static func holder_key(tok: Dictionary) -> String:
	var hero := TokenModule.hero_of(tok)
	return hero if not hero.is_empty() else "token:" + String(tok.get("id", ""))


static func held_by(state: Dictionary, key: String) -> Dictionary:
	return (InteriorModule.root(state).get("held", {}) as Dictionary).get(key, {})


## How far `tok` can throw something of `lb` pounds, in feet (0: it can't be thrown).
static func throw_range_ft(state: Dictionary, tok: Dictionary, lb: float) -> float:
	var s := float(strength(state, tok)) * size_mult(tok)
	return clampf(5.0 * floorf(s * 5.0 / maxf(lb, 0.5)), 0.0, THROW_MAX_FT)


## How far apart `p` is from a prop's footprint, in squares along the grid (0 when inside it).
static func gap(prop: Dictionary, p: Vector2) -> float:
	var c := Vector2(float(prop.get("x", 0.0)), float(prop.get("y", 0.0)))
	var half := TableData.vec(prop.get("size", [1, 1])) * float(prop.get("scale", 1.0)) * 0.5
	var local := (p - c).rotated(-deg_to_rad(float(prop.get("rot", 0.0))))
	return maxf(maxf(absf(local.x) - half.x, 0.0), maxf(absf(local.y) - half.y, 0.0))


static func can_reach(tok: Dictionary, prop: Dictionary) -> bool:
	var half := float(TableData.footprint(String(tok.get("size", "medium")))) * 0.5
	return gap(prop, TableData.token_pos(tok)) <= half + REACH + 0.01


# ------------------------------------------------------------------------------------------------ commands

static func _handle_lift(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var who := _actor_token(state, cmd, ctx)
	if not who.ok:
		return who
	var m: Dictionary = (who.value as Dictionary)["map"]
	var tok: Dictionary = (who.value as Dictionary)["token"]
	var key := holder_key(tok)
	if not held_by(state, key).is_empty():
		return Result.fail(&"hands_full", "%s is already carrying something. Put it down first." % _name(state, tok))
	var found := _prop_in_reach(state, m, cmd, tok)
	if not found.ok:
		return found
	var prop: Dictionary = found.value
	var mid := String(m["id"])
	var w := weight_of(state, mid, prop)
	var team := _team(state, m, prop, key)
	var cap := capacity(state, tok)
	var carry := float(cap["carry"])
	for h: Dictionary in team:
		carry += float((h["cap"] as Dictionary)["carry"])
	var verdict := _verdict(float(w["lb"]), carry, bool(cmd.payload.get("force", false)) and ctx.is_dm(), "lift", _label(prop))
	if not verdict.ok:
		return verdict
	var helpers: Array[String] = []
	for h: Dictionary in team:
		helpers.append(String(h["key"]))
	var copy := m.duplicate(true)
	(copy.get_or_add("props", {}) as Dictionary).erase(String(prop["id"]))
	var specs: Array = [TableModule.removed(mid, "props", prop)]
	specs.append({"type": InteriorModule.HELD_CHANGED, "payload": {"hero": key, "name": _name(state, tok), "how": "lift",
		"before": {}, "after": {"map": mid, "prop": prop, "lb": w["lb"], "with": helpers}}})
	specs.append_array(_stop_helping(state, mid, String(prop["id"])))
	if bool(prop.get("blocks_sight", false)):
		specs.append_array(TableModule.explored_growth(state, copy))
	return Result.success(specs)


static func _handle_drop(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var who := _actor_token(state, cmd, ctx)
	if not who.ok:
		return who
	var m: Dictionary = (who.value as Dictionary)["map"]
	var tok: Dictionary = (who.value as Dictionary)["token"]
	var key := holder_key(tok)
	var held := held_by(state, key)
	if held.is_empty():
		return Result.fail(&"empty_hands", "%s isn't carrying anything." % _name(state, tok))
	var here := TableData.token_pos(tok)
	var at := TableModule.point(cmd.payload.get("at"))
	var half := float(TableData.footprint(String(tok.get("size", "medium")))) * 0.5
	if not TableModule.on_map(m, at) or _cheb(at - here) > half + REACH + 0.51:
		at = here
	return _put_down(state, m, key, tok, held, at, "drop", {})


static func _handle_throw(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var who := _actor_token(state, cmd, ctx)
	if not who.ok:
		return who
	var m: Dictionary = (who.value as Dictionary)["map"]
	var tok: Dictionary = (who.value as Dictionary)["token"]
	var key := holder_key(tok)
	var held := held_by(state, key)
	if held.is_empty():
		return Result.fail(&"empty_hands", "Pick something up first.")
	var lb := float(held.get("lb", 0.0))
	if lb > float(capacity(state, tok)["carry"]):
		return Result.fail(&"too_heavy", "That took more than one pair of arms to lift, so it can't be thrown. Put it down or drag it.")
	var range_ft := throw_range_ft(state, tok, lb)
	if range_ft < 5.0:
		return Result.fail(&"too_heavy", "That's too heavy to throw. Put it down or drag it.")
	var aim := TableModule.point(cmd.payload.get("at"))
	if not TableModule.on_map(m, aim):
		return Result.fail(&"off_map", "Aim at a spot on the map.")
	var cells := range_ft / TableGrid.feet_per_cell(m.get("grid", {}))
	var flight := flight_path(m, TableData.token_pos(tok), aim, cells, String(tok.get("id", "")))
	var land: Vector2 = flight["land"]
	var info := _throw_info(state, m, tok, held, flight, aim, range_ft)
	return _put_down(state, m, key, tok, held, land, "throw", info)


static func _handle_drag(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var who := _actor_token(state, cmd, ctx)
	if not who.ok:
		return who
	var m: Dictionary = (who.value as Dictionary)["map"]
	var tok: Dictionary = (who.value as Dictionary)["token"]
	var found := _prop_in_reach(state, m, cmd, tok)
	if not found.ok:
		return found
	var prop: Dictionary = found.value
	var mid := String(m["id"])
	var to := TableModule.point(cmd.payload.get("to"))
	if not TableModule.on_map(m, to):
		return Result.fail(&"off_map", "Drag it somewhere on the map.")
	var w := weight_of(state, mid, prop)
	var lb := float(w["lb"])
	var key := holder_key(tok)
	var cap := capacity(state, tok)
	var carry := float(cap["carry"])
	var push := float(cap["push"])
	for h: Dictionary in _team(state, m, prop, key):
		carry += float((h["cap"] as Dictionary)["carry"])
		push += float((h["cap"] as Dictionary)["push"])
	var verdict := _verdict(lb, push, bool(cmd.payload.get("force", false)) and ctx.is_dm(), "drag", _label(prop))
	if not verdict.ok:
		return verdict
	var limit := DRAG_FAR if lb <= carry or ctx.is_dm() else DRAG_HEAVY
	var start := Vector2(float(prop["x"]), float(prop["y"]))
	var want := to - start
	if want.length() > limit:
		want = want.normalized() * limit
	var moved := slide(m, prop, want)
	if moved.length() < 0.05:
		return Result.fail(&"blocked", "It won't go that way: something's in the way.")
	var end := start + moved
	var after := {"x": snappedf(end.x, 0.01), "y": snappedf(end.y, 0.01)}
	var spec := TableModule.changed(mid, "props", prop, after)
	if spec.is_empty():
		return Result.fail(&"no_change", "It's already there.")
	var specs: Array = [spec]
	specs.append_array(_stop_helping(state, mid, String(prop["id"])))
	if bool(prop.get("blocks_sight", false)):
		var copy := m.duplicate(true)
		((copy["props"] as Dictionary)[String(prop["id"])] as Dictionary).merge(after, true)
		specs.append_array(TableModule.explored_growth(state, copy))
	return Result.success(specs)


static func _handle_help(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var who := _actor_token(state, cmd, ctx)
	if not who.ok:
		return who
	var m: Dictionary = (who.value as Dictionary)["map"]
	var tok: Dictionary = (who.value as Dictionary)["token"]
	var key := holder_key(tok)
	var before := String((InteriorModule.root(state).get("helping", {}) as Dictionary).get(key, ""))
	var after := ""
	if not bool(cmd.payload.get("clear", false)):
		if not held_by(state, key).is_empty():
			return Result.fail(&"hands_full", "Put down what you're carrying before you lend a hand.")
		var found := _prop_in_reach(state, m, cmd, tok)
		if not found.ok:
			return found
		after = _key(String(m["id"]), String((found.value as Dictionary)["id"]))
	if before == after:
		return Result.fail(&"no_change", "Already helping there." if not after.is_empty() else "Not helping with anything.")
	return Result.success([{"type": InteriorModule.HELPING_CHANGED, "payload": {"hero": key, "name": _name(state, tok),
		"before": before, "after": after}}])


static func _handle_weigh(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM sets how heavy things are.")
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "props", String(cmd.payload.get("prop", "")))
	if not it.ok:
		return it
	var k := _key(String(m["id"]), String((it.value as Dictionary)["id"]))
	var before: Dictionary = (InteriorModule.root(state).get("weights", {}) as Dictionary).get(k, {})
	var after: Dictionary = {}
	if not bool(cmd.payload.get("clear", false)):
		after = before.duplicate()
		if cmd.payload.has("lb"):
			after["lb"] = TableModule.number(cmd.payload["lb"], 0.0, 0.0, 100000.0)
		if cmd.payload.has("fixed"):
			after["fixed"] = bool(cmd.payload["fixed"])
		after["key"] = k
	if JsonUtil.stringify(before) == JsonUtil.stringify(after):
		return Result.fail(&"no_change", "It already weighs that.")
	return Result.success([{"type": WEIGHT_CHANGED, "payload": {"key": k, "label": _label(it.value), "before": before, "after": after}}])


## The DM throws (or shoves) any prop at a spot, with the same flight as a hero's throw: it stops at walls,
## tall scenery and the first creature in its way. No weight or range limits.
static func _handle_fling(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can fling the scenery around.")
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "props", String(cmd.payload.get("prop", "")))
	if not it.ok:
		return it
	var prop: Dictionary = it.value
	var to := TableModule.point(cmd.payload.get("to"))
	if not TableModule.on_map(m, to):
		return Result.fail(&"off_map", "Aim at a spot on the map.")
	var start := Vector2(float(prop["x"]), float(prop["y"]))
	var without := m.duplicate(true)
	(without["props"] as Dictionary).erase(String(prop["id"]))
	var flight := flight_path(without, start, to, 1.0e6, "")
	var land := _landing(without, prop, flight["land"])
	var mid := String(m["id"])
	var spec := TableModule.changed(mid, "props", prop, {"x": snappedf(land.x, 0.01), "y": snappedf(land.y, 0.01)})
	if spec.is_empty():
		return Result.fail(&"no_change", "It's already there.")
	var info := {"map": mid, "prop": String(prop["id"]), "label": _label(prop), "by": "", "by_name": "The DM",
		"from": TableData.arr(start), "to": TableData.arr(land), "aim": TableData.arr(to), "struck": String(flight["struck"]),
		"struck_name": _struck_name(m, String(flight["struck"])), "hint": "", "at_ms": ctx.now_ms}
	var specs: Array = [spec, _thrown_spec(state, info)]
	specs.append_array(_stop_helping(state, mid, String(prop["id"])))
	if bool(prop.get("blocks_sight", false)):
		var copy := m.duplicate(true)
		((copy["props"] as Dictionary)[String(prop["id"])] as Dictionary).merge({"x": land.x, "y": land.y}, true)
		specs.append_array(TableModule.explored_growth(state, copy))
	return Result.success(specs)


# ------------------------------------------------------------------------------------------------ physics

## Where something flying from `from` towards `aim` (at most `max_cells`) comes down: {land, struck, wall}.
## Closed doors, walls that stop movement and tall scenery stop it; so does the first visible creature whose
## space it passes through (never `skip`, the thrower).
static func flight_path(map: Dictionary, from: Vector2, aim: Vector2, max_cells: float, skip: String) -> Dictionary:
	var dir := aim - from
	var dist := dir.length()
	if dist < 0.001:
		return {"land": from, "struck": "", "wall": false}
	if dist > max_cells:
		aim = from + dir / dist * max_cells
		dist = max_cells
	var best_t := 1.0
	var wall := false
	var segs := _flight_walls(map, from)
	for i in range(0, segs.size() - 1, 2):
		var hit: Variant = Geometry2D.segment_intersects_segment(from, aim, segs[i], segs[i + 1])
		if hit is Vector2:
			var t := ((hit as Vector2) - from).length() / dist
			if t < best_t:
				best_t = t
				wall = true
	var struck := ""
	var toks := TableData.items(map, "tokens")
	var ids := toks.keys()
	ids.sort()
	for id: Variant in ids:
		var t2: Dictionary = toks[id]
		if String(id) == skip or bool(t2.get("hidden", false)) or _dead(t2):
			continue
		var c := TableData.token_pos(t2)
		var r := float(TableData.footprint(String(t2.get("size", "medium")))) * 0.4
		var near := Geometry2D.get_closest_point_to_segment(c, from, aim)
		if near.distance_to(c) > r:
			continue
		var along := (near - from).length() / dist
		var back := sqrt(maxf(r * r - near.distance_squared_to(c), 0.0)) / dist
		var t3 := maxf(along - back, 0.0)
		if t3 < best_t or (is_equal_approx(t3, best_t) and wall):
			best_t = t3
			struck = String(id)
			wall = false
	var land := from + (aim - from) * best_t
	if wall:
		land -= dir.normalized() * 0.35  # bounces back off the wall a little
	if not struck.is_empty():
		land = TableData.token_pos(toks[struck])  # falls at their feet
	if (land - from).dot(dir) < 0.0:
		land = from
	return {"land": land, "struck": struck, "wall": wall}


## How far a prop dragged by `want` (squares) really goes before it hits a wall, other solid scenery or a
## creature standing in its way (a creature it would end up on top of stops it short).
static func slide(map: Dictionary, prop: Dictionary, want: Vector2) -> Vector2:
	var span := want.length()
	if span < 0.001:
		return Vector2.ZERO
	var without := map.duplicate(true)
	(without["props"] as Dictionary).erase(String(prop["id"]))
	var start := Vector2(float(prop["x"]), float(prop["y"]))
	var segs := VisionQuery.segments(without, VisionQuery.MOVE, start)
	var t := 1.0
	var probes: Array[Vector2] = [start]
	for corner: Vector2 in PropModule.corners(prop, -0.05):
		probes.append(corner)
	for p: Vector2 in probes:
		for i in range(0, segs.size() - 1, 2):
			var hit: Variant = Geometry2D.segment_intersects_segment(p, p + want, segs[i], segs[i + 1])
			if hit is Vector2:
				var th := ((hit as Vector2) - p).length() / span
				if th > 0.001:
					t = minf(t, maxf(th - 0.05 / span, 0.0))
	# it must end on open floor (never on a creature or inside other scenery): back off a quarter square at a time
	var moved := want * t
	while moved.length() > 0.0:
		if rests_ok(without, prop, start + moved):
			return moved
		var shorter := moved.length() - 0.25
		moved = moved.normalized() * shorter if shorter > 0.0 else Vector2.ZERO
	return Vector2.ZERO


static func _flight_walls(map: Dictionary, from: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var walls := TableData.items(map, "walls")
	var ids := walls.keys()
	ids.sort()
	for id: Variant in ids:
		var w: Dictionary = walls[id]
		if VisionQuery.wall_blocks(w, VisionQuery.MOVE, from):
			out.append(TableData.vec(w.get("a")))
			out.append(TableData.vec(w.get("b")))
	out.append_array(PropModule.segments(map, VisionQuery.SIGHT))  # tall things; it sails over tables and crates
	return out


static func _covers_creature(map: Dictionary, prop: Dictionary) -> bool:
	if not bool(prop.get("blocks_move", false)):
		return false
	var toks := TableData.items(map, "tokens")
	for id: Variant in toks:
		var t: Dictionary = toks[id]
		if bool(t.get("hidden", false)) or _dead(t):
			continue
		var half := float(TableData.footprint(String(t.get("size", "medium")))) * 0.5
		if gap(prop, TableData.token_pos(t)) < half - 0.05:
			return true
	return false


## Where a dropped, thrown or flung prop comes to rest. The table's prop records have no height: the board
## stands every prop on the floor by its measured base. So, by the grounding rule (docs/data/grounding_rules.json),
## a prop may only settle on open floor. It never lands on top of someone, and never inside another prop's
## footprint (a bucket thrown onto a table falls off beside it). Flat things (a rug, a stain, a trapdoor) count
## as floor. It moves to the nearest open spot on the same side of any wall, within 3 squares.
static func _landing(map: Dictionary, prop: Dictionary, at: Vector2) -> Vector2:
	if rests_ok(map, prop, at):
		return at
	for ring in range(1, 13):
		var r := float(ring) * 0.25
		for k in 16:
			var p := at + Vector2(r, 0.0).rotated(TAU * float(k) / 16.0)
			if TableModule.on_map(map, p) and not _crosses_wall(map, at, p) and rests_ok(map, prop, p):
				return p
	return NavGrid.free_spot(map, {"id": "__prop", "size": "medium"}, at)


## Can `prop` rest at `p` on `map`: on open floor, not inside another prop and not on a creature?
static func rests_ok(map: Dictionary, prop: Dictionary, p: Vector2) -> bool:
	var ghost := prop.duplicate()
	ghost["x"] = p.x
	ghost["y"] = p.y
	if _covers_creature(map, ghost):
		return false
	var size := TableData.vec(prop.get("size", [1, 1])) * float(prop.get("scale", 1.0))
	var r := minf(size.x, size.y) * 0.45
	var props := TableData.items(map, "props")
	for id: Variant in props:
		var other: Dictionary = props[id]
		if String(id) == String(prop.get("id", "")) or String(other.get("def", "")) in FLAT_DEFS:
			continue
		if gap(other, p) < r:
			return false
	return true


static func _crosses_wall(map: Dictionary, a: Vector2, b: Vector2) -> bool:
	var walls := TableData.items(map, "walls")
	for id: Variant in walls:
		var w: Dictionary = walls[id]
		if VisionQuery.wall_blocks(w, VisionQuery.MOVE, a) and Geometry2D.segment_intersects_segment(a, b, TableData.vec(w.get("a")), TableData.vec(w.get("b"))) != null:
			return true
	return false


static func _dead(tok: Dictionary) -> bool:
	var hp: Variant = tok.get("hp", null)
	if hp is Dictionary and (hp as Dictionary).has("cur"):
		return int((hp as Dictionary)["cur"]) <= 0 and int((hp as Dictionary).get("max", 0)) > 0
	return false


# ------------------------------------------------------------------------------------------------ helpers

static func _actor_token(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can watch the table but not change it.")
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var tok := TableData.item(m, "tokens", String(cmd.payload.get("token", "")))
	if tok.is_empty():
		return Result.fail(&"no_token", "Pick who does it.")
	if not ctx.is_dm() and not TablePermissions.controls_token(tok, ctx.actor):
		return Result.fail(&"not_yours", "You can only act with your own hero.")
	return Result.success({"map": m, "token": tok})


static func _prop_in_reach(state: Dictionary, m: Dictionary, cmd: Command, tok: Dictionary) -> Result:
	var it := TableModule.item_or_fail(m, "props", String(cmd.payload.get("prop", "")))
	if not it.ok:
		return it
	var prop: Dictionary = it.value
	if bool(weight_of(state, String(m["id"]), prop)["fixed"]):
		return Result.fail(&"fixed", "The %s won't budge: it's part of the place." % _label(prop))
	if not can_reach(tok, prop):
		return Result.fail(&"too_far", "Step up next to the %s first." % _label(prop))
	return Result.success(prop)


## Everyone standing ready to help with `prop` (and still next to it), other than `except`:
## [{key, cap}] in key order.
static func _team(state: Dictionary, m: Dictionary, prop: Dictionary, except: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var want := _key(String(m["id"]), String(prop["id"]))
	var helping: Dictionary = InteriorModule.root(state).get("helping", {})
	var keys := helping.keys()
	keys.sort()
	var toks := TableData.items(m, "tokens")
	for k: Variant in keys:
		if String(helping[k]) != want or String(k) == except:
			continue
		for id: Variant in toks:
			var t: Dictionary = toks[id]
			if holder_key(t) == String(k) and can_reach(t, prop) and not _dead(t):
				out.append({"key": String(k), "cap": capacity(state, t)})
				break
	return out


## Ok, or a refusal that says whether a Strength (Athletics) check could do it.
static func _verdict(lb: float, limit: float, force: bool, verb: String, label: String) -> Result:
	if lb <= limit or force:
		return Result.success()
	if lb <= limit * CHECK_BAND:
		return Result.fail(&"needs_check", "The %s (about %d lb) is just past what you can %s (%d lb). Make a Strength (Athletics) check, or get someone to help: the DM decides." % [label, roundi(lb), verb, roundi(limit)],
			{"lb": lb, "limit": limit})
	return Result.fail(&"too_heavy", "The %s (about %d lb) is far too heavy to %s (%d lb). Get more help." % [label, roundi(lb), verb, roundi(limit)],
		{"lb": lb, "limit": limit})


## The events that put a carried prop back on the map at `at` (dropped or thrown).
static func _put_down(state: Dictionary, m: Dictionary, key: String, tok: Dictionary, held: Dictionary, at: Vector2, how: String, info: Dictionary) -> Result:
	var mid := String(m["id"])
	var prop: Dictionary = (held.get("prop", {}) as Dictionary).duplicate(true)
	var props := TableData.items(m, "props")
	if props.has(String(prop.get("id", ""))):
		prop["id"] = "%s_%s" % [String(prop.get("id", "prop")), key.replace(":", "_")]
	var land := _landing(m, prop, at)
	prop["x"] = snappedf(land.x, 0.01)
	prop["y"] = snappedf(land.y, 0.01)
	var specs: Array = [TableModule.added(mid, "props", prop)]
	specs.append({"type": InteriorModule.HELD_CHANGED, "payload": {"hero": key, "name": _name(state, tok), "how": how,
		"before": held, "after": {}, "map": mid, "struck_name": String(info.get("struck_name", ""))}})
	if not info.is_empty():
		info["to"] = [prop["x"], prop["y"]]
		info["prop"] = String(prop["id"])
		specs.append(_thrown_spec(state, info))
	if bool(prop.get("blocks_sight", false)):
		var copy := m.duplicate(true)
		(copy.get_or_add("props", {}) as Dictionary)[String(prop["id"])] = prop
		specs.append_array(TableModule.explored_growth(state, copy))
	return Result.success(specs)


static func _throw_info(state: Dictionary, m: Dictionary, tok: Dictionary, held: Dictionary, flight: Dictionary, aim: Vector2, range_ft: float) -> Dictionary:
	var from := TableData.token_pos(tok)
	var land: Vector2 = flight["land"]
	var ft := snappedf(from.distance_to(land) * TableGrid.feet_per_cell(m.get("grid", {})), 0.5)
	var struck := String(flight["struck"])
	var mod := floori((strength(state, tok) - 10) / 2.0)
	var hint := ""
	if not struck.is_empty():
		hint = "Improvised weapon attack against %s: d20 %+d (add your proficiency bonus only if the DM allows), 1d4 %+d bludgeoning on a hit" % [_struck_name(m, struck), mod, mod]
		if ft > THROW_NORMAL_FT:
			hint += "; past %d ft, roll with disadvantage" % int(THROW_NORMAL_FT)
		if float(held.get("lb", 0.0)) >= 40.0:
			hint += "; something this heavy may hurt more (the DM's call)"
		hint += "."
	return {"map": String(m["id"]), "prop": String((held.get("prop", {}) as Dictionary).get("id", "")), "label": _label(held.get("prop", {})),
		"by": String(tok.get("id", "")), "by_name": _name(state, tok), "from": TableData.arr(from), "to": TableData.arr(land),
		"aim": TableData.arr(aim), "ft": ft, "range_ft": range_ft, "struck": struck, "struck_name": _struck_name(m, struck), "hint": hint}


static func _thrown_spec(state: Dictionary, info: Dictionary) -> Dictionary:
	return {"type": THROWN, "payload": {"before": InteriorModule.root(state).get("last_throw", {}), "after": info}}


static func _stop_helping(state: Dictionary, map_id: String, prop_id: String) -> Array:
	var specs: Array = []
	var want := _key(map_id, prop_id)
	var helping: Dictionary = InteriorModule.root(state).get("helping", {})
	var keys := helping.keys()
	keys.sort()
	for k: Variant in keys:
		if String(helping[k]) == want:
			specs.append({"type": InteriorModule.HELPING_CHANGED, "payload": {"hero": String(k), "before": want, "after": ""}})
	return specs


static func _key(map_id: String, prop_id: String) -> String:
	return map_id + "/" + prop_id


static func _cheb(v: Vector2) -> float:
	return maxf(absf(v.x), absf(v.y))


static func _label(prop: Variant) -> String:
	if not (prop is Dictionary):
		return "thing"
	var p: Dictionary = prop
	var label := String(p.get("label", ""))
	return label if not label.is_empty() else String(p.get("def", "thing")).replace("_", " ")


static func _name(state: Dictionary, tok: Dictionary) -> String:
	var hero := TokenModule.hero_of(tok)
	if not hero.is_empty():
		return InteriorModule.hero_name(state, hero)
	return String(tok.get("name", "Someone"))


static func _struck_name(m: Dictionary, id: String) -> String:
	if id.is_empty():
		return ""
	return String(TableData.item(m, "tokens", id).get("name", "someone"))


# ------------------------------------------------------------------------------------------------ events

static func _reduce_thrown(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var after: Variant = e.payload.get("after", {})
	InteriorModule._root_mut(state)["last_throw"] = (after as Dictionary).duplicate(true) if after is Dictionary else {}
	return PackedStringArray([InteriorModule.ROOT + "/last_throw"])


static func describe_held(e: GameEvent) -> String:
	var who := String(e.payload.get("name", "Someone"))
	var before: Dictionary = e.payload.get("before", {})
	var after: Dictionary = e.payload.get("after", {})
	match String(e.payload.get("how", "")):
		"lift":
			var helpers: Array = after.get("with", [])
			return "%s picked up the %s%s" % [who, _label(after.get("prop", {})), " with help" if not helpers.is_empty() else ""]
		"throw":
			var struck := String(e.payload.get("struck_name", ""))
			return "%s threw the %s%s" % [who, _label(before.get("prop", {})), (" at " + struck) if not struck.is_empty() else ""]
	return "%s put down the %s" % [who, _label(before.get("prop", {}))]


static func describe_helping(e: GameEvent) -> String:
	var who := String(e.payload.get("name", "Someone"))
	if String(e.payload.get("after", "")).is_empty():
		return "%s stopped helping" % who
	return "%s got ready to help lift or drag" % who


static func _describe_weight(e: GameEvent) -> String:
	var after: Dictionary = e.payload.get("after", {})
	if after.is_empty():
		return "Reset how heavy the %s is" % String(e.payload.get("label", "thing"))
	if bool(after.get("fixed", false)):
		return "Fixed the %s in place" % String(e.payload.get("label", "thing"))
	return "Set how heavy the %s is" % String(e.payload.get("label", "thing"))


static func _describe_thrown(e: GameEvent) -> String:
	var after: Dictionary = e.payload.get("after", {})
	if after.is_empty():
		return "Took back a throw"
	var struck := String(after.get("struck_name", ""))
	return "%s sent the %s flying%s" % [String(after.get("by_name", "Someone")), String(after.get("label", "thing")), (" into " + struck) if not struck.is_empty() else ""]
