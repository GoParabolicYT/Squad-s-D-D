class_name VisionQuery
extends RefCounted
## Who can see what on a map (Phase 7.5), computed the same way on every PC: pure functions of the map.
##
## Gameplay visibility (5e "Vision and Light", PHB ch.8), separate from how Godot renders the lights:
## - walls block sight and light independently; open doors block nothing; one-way walls block from one side;
## - light: the map's ambient level, plus light sources (map lights and tokens carrying one) with bright and
##   dim radii, stopped by walls that block light; magical darkness puts out light and darkvision inside it;
## - senses per token (feet): darkvision, blindsight, tremorsense, truesight, and an optional sight range.
##
## `visible_ids()` is what the network's spoiler firewall uses: the token and wall/door ids a player can see
## right now. `seen_mask()` feeds the explored memory; `view_polygons()` feeds the fog of war on screen.

const SIGHT := "sight"
const LIGHT := "light"
const MOVE := "move"
const LEVEL_DARK := 0
const LEVEL_DIM := 1
const LEVEL_BRIGHT := 2


# ------------------------------------------------------------------------------------------------ walls

## Does this wall stop `sense` for someone standing at `viewer` (doors open or shut, one-way sides)?
static func wall_blocks(wall: Dictionary, sense: String, viewer: Vector2) -> bool:
	var door: Variant = wall.get("door", null)
	if door is Dictionary and bool((door as Dictionary).get("open", false)):
		return false
	if not bool(wall.get(sense, true)):
		return false
	var side := String(wall.get("blocks_from", ""))
	if sense != MOVE and not side.is_empty():
		var a := TableData.vec(wall.get("a"))
		var b := TableData.vec(wall.get("b"))
		var left := (b - a).cross(viewer - a) < 0.0  # y points down, so a negative cross is the left side
		if (side == "left") != left:
			return false
	return true


## The walls that stop `sense` for a viewer at `viewer`, as segment pairs.
static func segments(map: Dictionary, sense: String, viewer: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var walls := TableData.items(map, "walls")
	var ids := walls.keys()
	ids.sort()
	for id: Variant in ids:
		var w: Dictionary = walls[id]
		if wall_blocks(w, sense, viewer):
			out.append(TableData.vec(w.get("a")))
			out.append(TableData.vec(w.get("b")))
	out.append_array(PropModule.segments(map, sense))  # tall or solid scenery (its footprint's outline)
	return out


# ------------------------------------------------------------------------------------------------ light

static func ambient_level(map: Dictionary) -> int:
	var levels: Dictionary = TableData.vision_rules().get("ambient_levels", {"bright": 2, "dim": 1, "dark": 0})
	return int(levels.get(String(map.get("ambient", "bright")), LEVEL_BRIGHT))


static func cells(map: Dictionary, feet: float) -> float:
	return feet / TableGrid.feet_per_cell(map.get("grid", {}))


## Every light on the map: [{id, pos, bright, dim (cells), color, darkness}], sorted by id.
static func light_sources(map: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var lights := TableData.items(map, "lights")
	var ids := lights.keys()
	ids.sort()
	for id: Variant in ids:
		var l: Dictionary = lights[id]
		if not bool(l.get("enabled", true)):
			continue
		out.append({"id": String(id), "pos": Vector2(float(l.get("x", 0.0)), float(l.get("y", 0.0))),
			"bright": cells(map, float(l.get("bright", 0))), "dim": cells(map, float(l.get("dim", 0))),
			"color": String(l.get("color", "")), "darkness": bool(l.get("darkness", false))})
	var props := TableData.items(map, "props")
	var pids := props.keys()
	pids.sort()
	for id: Variant in pids:
		var pr: Dictionary = props[id]
		var pl: Variant = pr.get("light", null)
		if pl is Dictionary and float((pl as Dictionary).get("dim", 0)) > 0.0:
			var pd: Dictionary = pl
			out.append({"id": "prop:" + String(id), "pos": Vector2(float(pr.get("x", 0.0)), float(pr.get("y", 0.0))),
				"bright": cells(map, float(pd.get("bright", 0))), "dim": cells(map, float(pd.get("dim", 0))),
				"color": String(pd.get("color", "")), "darkness": false})
	var toks := TableData.items(map, "tokens")
	var tids := toks.keys()
	tids.sort()
	for id: Variant in tids:
		var t: Dictionary = toks[id]
		var tl: Variant = t.get("light", null)
		if tl is Dictionary and float((tl as Dictionary).get("dim", 0)) > 0.0 and bool((tl as Dictionary).get("enabled", true)):
			var td: Dictionary = tl
			out.append({"id": "token:" + String(id), "pos": TableData.token_pos(t), "bright": cells(map, float(td.get("bright", 0))),
				"dim": cells(map, float(td.get("dim", 0))), "color": String(td.get("color", "")), "darkness": false, "token": String(id)})
	return out


## Inside a magical darkness area? (It spreads around corners, so walls don't stop it.)
static func magical_darkness(map: Dictionary, p: Vector2, lights: Array[Dictionary]) -> bool:
	for l in lights:
		if bool(l["darkness"]) and p.distance_to(l["pos"]) <= float(l["dim"]):
			return true
	return false


## How lit a point is: LEVEL_DARK, LEVEL_DIM or LEVEL_BRIGHT.
static func illumination(map: Dictionary, p: Vector2, lights: Array[Dictionary] = []) -> int:
	if lights.is_empty():
		lights = light_sources(map)
	if magical_darkness(map, p, lights):
		return LEVEL_DARK
	var level := ambient_level(map)
	for l in lights:
		if level >= LEVEL_BRIGHT:
			break
		if bool(l["darkness"]):
			continue
		var lp: Vector2 = l["pos"]
		var d := lp.distance_to(p)
		if d > float(l["dim"]):
			continue
		if VisibilityPolygon.blocked(lp, p, segments(map, LIGHT, lp)):
			continue
		level = maxi(level, LEVEL_BRIGHT if d <= float(l["bright"]) else LEVEL_DIM)
	return level


# ------------------------------------------------------------------------------------------------ senses

## A token's senses in cells: {darkvision, blindsight, tremorsense, truesight, range (INF = unlimited), sees}.
static func senses(map: Dictionary, tok: Dictionary) -> Dictionary:
	var v: Dictionary = tok.get("vision", {}) if tok.get("vision", {}) is Dictionary else {}
	var rng := float(v.get("range", 0))
	return {"darkvision": cells(map, float(v.get("darkvision", 0))), "blindsight": cells(map, float(v.get("blindsight", 0))),
		"tremorsense": cells(map, float(v.get("tremorsense", 0))), "truesight": cells(map, float(v.get("truesight", 0))),
		"range": cells(map, rng) if rng > 0.0 else INF, "sees": bool(v.get("sight", true))}


## Can the token `viewer` see point `p` (with `elevation_ft` for tremorsense)? Exact: one line test per wall.
static func can_see(map: Dictionary, viewer: Dictionary, p: Vector2, lights: Array[Dictionary], elevation_ft: float = 0.0) -> bool:
	var o := TableData.token_pos(viewer)
	if VisibilityPolygon.blocked(o, p, segments(map, SIGHT, o)):
		return false
	var s := senses(map, viewer)
	var d := o.distance_to(p)
	if d <= float(s["blindsight"]) or d <= float(s["truesight"]):
		return true
	if d <= float(s["tremorsense"]) and elevation_ft <= 0.0:
		return true
	if not bool(s["sees"]) or d > float(s["range"]):
		return false
	if magical_darkness(map, p, lights):
		return false
	if illumination(map, p, lights) >= LEVEL_DIM:
		return true
	return d <= float(s["darkvision"])


## Points that stand for a token when testing whether it's seen: its centre and four points inside its base.
static func token_points(tok: Dictionary) -> Array[Vector2]:
	var c := TableData.token_pos(tok)
	var r := float(TableData.footprint(String(tok.get("size", "medium")))) * 0.5 * (1.0 - float(TableData.vision_rules().get("token_sample_inset", 0.3)))
	return [c, c + Vector2(r, 0), c + Vector2(-r, 0), c + Vector2(0, r), c + Vector2(0, -r)]


## The tokens whose eyes `actor` sees through on this map (sorted). The DM gets none: they see everything.
static func viewers(state: Dictionary, map: Dictionary, actor: String) -> Array[String]:
	if bool(TableData.setting(state, "shared_vision", false)):
		var out: Array[String] = []
		for p in TableData.players_on(map):
			out.append_array(TableData.owned_tokens(map, p))
		out.sort()
		return out
	return TableData.owned_tokens(map, actor)


## The spoiler firewall's question: which token ids and wall ids can `actor` see on `map_id` right now?
## The DM sees everything. A player sees their own tokens, plus any token or wall one of their viewers can
## see. Tokens the DM has hidden are never included for players.
static func visible_ids(state: Dictionary, map_id: String, actor: String, is_dm: bool = false) -> Dictionary:
	var map := TableData.map_of(state, map_id)
	var toks := TableData.items(map, "tokens")
	var walls := TableData.items(map, "walls")
	var tok_out: Array[String] = []
	var wall_out: Array[String] = []
	if is_dm:
		for id: String in toks:
			tok_out.append(id)
		for id: String in walls:
			wall_out.append(id)
		tok_out.sort()
		wall_out.sort()
		return {"tokens": tok_out, "walls": wall_out}
	var lights := light_sources(map)
	var eyes: Array[Dictionary] = []
	for vid in viewers(state, map, actor):
		eyes.append(toks[vid])
	var ids := toks.keys()
	ids.sort()
	for id: Variant in ids:
		var t: Dictionary = toks[id]
		if String(t.get("owner", "")) == actor:
			tok_out.append(String(id))
			continue
		if bool(t.get("hidden", false)):
			continue
		var seen := false
		for eye in eyes:
			for p in token_points(t):
				if can_see(map, eye, p, lights, float(t.get("elevation", 0))):
					seen = true
					break
			if seen:
				break
		if seen:
			tok_out.append(String(id))
	var wids := walls.keys()
	wids.sort()
	for id: Variant in wids:
		var w: Dictionary = walls[id]
		if _wall_seen(map, w, eyes, lights):
			wall_out.append(String(id))
	return {"tokens": tok_out, "walls": wall_out}


## A wall is seen when any viewer sees a point just in front of it (on the viewer's side).
static func _wall_seen(map: Dictionary, w: Dictionary, eyes: Array[Dictionary], lights: Array[Dictionary]) -> bool:
	var a := TableData.vec(w.get("a"))
	var b := TableData.vec(w.get("b"))
	var along := b - a
	if along.length() < 1e-6:
		return false
	var normal := along.orthogonal().normalized()
	for eye in eyes:
		var o := TableData.token_pos(eye)
		var side := normal if normal.dot(o - a) > 0.0 else -normal
		for f: float in [0.08, 0.5, 0.92]:
			if can_see(map, eye, a + along * f + side * 0.02, lights):
				return true
	return false


# ------------------------------------------------------------------------------------------------ areas

## Line-of-sight polygon for one token (limited by its sight range), inside the map.
static func los_polygon(map: Dictionary, tok: Dictionary) -> PackedVector2Array:
	var o := TableData.token_pos(tok)
	var s := senses(map, tok)
	var reach := maxf(float(s["range"]) if bool(s["sees"]) else 0.0, maxf(float(s["blindsight"]), float(s["truesight"])))
	return VisibilityPolygon.compute(o, segments(map, SIGHT, o), reach, TableGrid.bounds(map))


## Where a light's light reaches (its dim radius, stopped by walls that block light).
static func light_polygon(map: Dictionary, light: Dictionary) -> PackedVector2Array:
	var lp: Vector2 = light["pos"]
	return VisibilityPolygon.compute(lp, segments(map, LIGHT, lp), float(light["dim"]), TableGrid.bounds(map))


## The samples the given viewer tokens see right now (one byte per sample; see ExploredMemory).
static func seen_mask(map: Dictionary, eyes: Array[Dictionary], per_cell: int = 0) -> PackedByteArray:
	if per_cell <= 0:
		per_cell = ExploredMemory.spc()
	var bounds := TableGrid.bounds(map)
	var d := ExploredMemory.dims(bounds, per_cell)
	var seen := ExploredMemory.empty_mask(d)
	if eyes.is_empty():
		return seen
	var lights := light_sources(map)
	var lit := ExploredMemory.empty_mask(d)
	if ambient_level(map) >= LEVEL_DIM:
		lit.fill(1)
	else:
		for l in lights:
			if not bool(l["darkness"]):
				ExploredMemory.fill_polygon(lit, d, bounds, per_cell, light_polygon(map, l))
	var dark := ExploredMemory.empty_mask(d)
	for l in lights:
		if bool(l["darkness"]):
			ExploredMemory.fill_circle(dark, d, bounds, per_cell, l["pos"], float(l["dim"]))
	for eye in eyes:
		var s := senses(map, eye)
		var o := TableData.token_pos(eye)
		var los := ExploredMemory.empty_mask(d)
		ExploredMemory.fill_polygon(los, d, bounds, per_cell, los_polygon(map, eye))
		var by_light := lit.duplicate()
		ExploredMemory.fill_circle(by_light, d, bounds, per_cell, o, float(s["darkvision"]))
		var see := ExploredMemory.and_mask(los, by_light) if bool(s["sees"]) else ExploredMemory.empty_mask(d)
		for i in see.size():
			if dark[i] != 0:
				see[i] = 0
		var special := ExploredMemory.empty_mask(d)
		ExploredMemory.fill_circle(special, d, bounds, per_cell, o, maxf(float(s["blindsight"]), float(s["truesight"])))
		ExploredMemory.or_into(see, ExploredMemory.and_mask(special, los))
		ExploredMemory.or_into(seen, see)
	return seen


## Polygons of what the viewers can see, for drawing the fog of war (LOS cut down to lit areas and
## darkvision). Uses Godot's polygon clipper; gameplay decisions use the exact point tests above.
static func view_polygons(map: Dictionary, eyes: Array[Dictionary]) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if eyes.is_empty():
		return out
	var lights := light_sources(map)
	var lit_polys: Array[PackedVector2Array] = []
	var ambient := ambient_level(map)
	if ambient < LEVEL_DIM:
		for l in lights:
			if not bool(l["darkness"]):
				lit_polys.append(light_polygon(map, l))
	for eye in eyes:
		var los := los_polygon(map, eye)
		if los.size() < 3:
			continue
		var s := senses(map, eye)
		if ambient >= LEVEL_DIM:
			out.append(los)
			continue
		var pieces: Array[PackedVector2Array] = lit_polys.duplicate()
		if float(s["darkvision"]) > 0.0:
			pieces.append(VisibilityPolygon.circle(TableData.token_pos(eye), float(s["darkvision"])))
		var special := maxf(float(s["blindsight"]), float(s["truesight"]))
		if special > 0.0:
			pieces.append(VisibilityPolygon.circle(TableData.token_pos(eye), special))
		for piece in pieces:
			for clipped: PackedVector2Array in Geometry2D.intersect_polygons(los, piece):
				if clipped.size() >= 3:
					out.append(clipped)
	return out


## Lit areas as polygons with their light, for drawing light pools: [{poly, bright, dim, pos, color}].
static func light_areas(map: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l in light_sources(map):
		if bool(l["darkness"]):
			continue
		var d := l.duplicate()
		d["poly"] = light_polygon(map, l)
		out.append(d)
	return out
