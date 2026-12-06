class_name CombatCover
extends RefCounted
## Cover from walls (Phase 8), by the DMG's grid rule: from the corner of the attacker's space that sees the
## most, draw a line to each corner of the target's space; every line a wall blocks counts. None blocked: no
## cover. One or two: half cover (+2 AC and Dex saves). Three: three-quarters (+5). All four: total cover
## (it can't be targeted directly). Walls that block sight block lines; open doors and windows don't.
## Scenery (D2-SYS-54): a tall prop (one that blocks sight) counts as walls; a low solid one (a crate, a table, a
## barricade: blocks movement, not sight) gives half cover when the lines pass over it, or the level its "cover"
## field names ("half", "three_quarters": tipped furniture, an arrow slit). Pure: deterministic from the map's
## walls, props and the two tokens.

const LEVELS := {"none": 0, "half": 2, "three_quarters": 5, "total": 99}
const LABELS := {"none": "no cover", "half": "half cover", "three_quarters": "three-quarters cover", "total": "total cover"}
const EPS := 0.02


## {"level": none | half | three_quarters | total, "bonus": AC bonus, "blocked": lines blocked (0-4), "why"}
static func between(state: Dictionary, attacker: Dictionary, target: Dictionary) -> Dictionary:
	var none := {"level": "none", "bonus": 0, "blocked": 0, "why": ""}
	var ra := CombatState.token_ref(attacker)
	var rt := CombatState.token_ref(target)
	if ra.is_empty() or rt.is_empty() or String(ra.get("map", "")) != String(rt.get("map", "")):
		return none
	var ta := CombatState.token_of(state, attacker)
	var tt := CombatState.token_of(state, target)
	if ta.is_empty() or tt.is_empty():
		return none
	var map := TableData.map_of(state, String(ra["map"]))
	var walls := _blocking(map)
	var low := _low(map)
	if walls.is_empty() and low.is_empty():
		return none
	var from := _corners(ta)
	var to := _corners(tt)
	# The attacker picks the corner that leaves the least cover (DMG).
	var best := {}
	for c: Vector2 in from:
		var blocked := 0
		var over := {}
		for d: Vector2 in to:
			if _blocked(c, d, walls):
				blocked += 1
			elif over.is_empty():
				over = _over(c, d, low)
		var here := level_for(blocked)
		if not over.is_empty() and int(LEVELS[String(over["level"])]) > int(here["bonus"]):
			here = {"level": String(over["level"]), "bonus": int(LEVELS[String(over["level"])]), "blocked": blocked,
				"why": "%s: %s is in the way" % [sentence(String(LABELS[String(over["level"])])), over["name"]]}
		if best.is_empty() or int(here["bonus"]) < int(best["bonus"]):
			best = here
	return best


static func level_for(blocked: int) -> Dictionary:
	var level := "none"
	if blocked >= 4:
		level = "total"
	elif blocked == 3:
		level = "three_quarters"
	elif blocked >= 1:
		level = "half"
	return {"level": level, "bonus": int(LEVELS[level]), "blocked": blocked,
		"why": "" if level == "none" else "%s: walls block %d of 4 lines" % [sentence(String(LABELS[level])), blocked]}


## "half cover" -> "Half cover".
static func sentence(text: String) -> String:
	return text.left(1).to_upper() + text.substr(1)


## The corners of a token's space (its footprint, centred on its position), pulled in a hair so lines that
## only graze a wall's end don't count.
static func _corners(tok: Dictionary) -> Array[Vector2]:
	var p := TableData.token_pos(tok)
	var half := TableData.footprint(String(tok.get("size", "medium"))) / 2.0 - EPS
	return [p + Vector2(-half, -half), p + Vector2(half, -half), p + Vector2(half, half), p + Vector2(-half, half)]


static func _blocking(map: Dictionary) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for w: Variant in TableData.items(map, "walls").values():
		var wd: Dictionary = w
		if not bool(wd.get("sight", true)):
			continue
		var door: Variant = wd.get("door")
		if door is Dictionary and bool((door as Dictionary).get("open", false)):
			continue
		var a: Array = wd.get("a", [])
		var b: Array = wd.get("b", [])
		if a.size() < 2 or b.size() < 2:
			continue
		out.append(PackedVector2Array([Vector2(float(a[0]), float(a[1])), Vector2(float(b[0]), float(b[1]))]))
	# Tall scenery (a pillar, a wardrobe) blocks lines like a wall.
	var segs := PropModule.segments(map, VisionQuery.SIGHT)
	for i in range(0, segs.size() - 1, 2):
		out.append(PackedVector2Array([segs[i], segs[i + 1]]))
	return out


## Low solid scenery: [{"edges": [PackedVector2Array], "level", "name"}] for props that block movement but not
## sight (tall ones are walls, above), or that name their own "cover".
static func _low(map: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var props := TableData.items(map, PropModule.COLL)
	var ids := props.keys()
	ids.sort()
	for id: Variant in ids:
		var pr: Dictionary = props[id]
		var named := String(pr.get("cover", ""))
		if bool(pr.get("blocks_sight", false)) or not (named in ["half", "three_quarters"] or bool(pr.get("blocks_move", false))):
			continue
		var level := named if named in ["half", "three_quarters"] else "half"
		var c := PropModule.corners(pr)
		var edges: Array[PackedVector2Array] = []
		for i in 4:
			edges.append(PackedVector2Array([c[i], c[(i + 1) % 4]]))
		var label := String(pr.get("label", ""))
		out.append({"edges": edges, "level": level, "name": ("the " + label.to_lower()) if not label.is_empty() else "scenery"})
	return out


## The highest low cover a line passes over ({} when none).
static func _over(from: Vector2, to: Vector2, low: Array[Dictionary]) -> Dictionary:
	var top := {}
	for o: Dictionary in low:
		var edges: Array[PackedVector2Array] = o["edges"]
		if _blocked(from, to, edges) and (top.is_empty() or int(LEVELS[String(o["level"])]) > int(LEVELS[String(top["level"])])):
			top = o
	return top


static func _blocked(from: Vector2, to: Vector2, walls: Array[PackedVector2Array]) -> bool:
	for w: PackedVector2Array in walls:
		if Geometry2D.segment_intersects_segment(from, to, w[0], w[1]) != null:
			return true
	return false
