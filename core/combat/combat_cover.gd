class_name CombatCover
extends RefCounted
## Cover from walls (Phase 8), by the DMG's grid rule: from the corner of the attacker's space that sees the
## most, draw a line to each corner of the target's space; every line a wall blocks counts. None blocked: no
## cover. One or two: half cover (+2 AC and Dex saves). Three: three-quarters (+5). All four: total cover
## (it can't be targeted directly). Walls that block sight block lines; open doors and windows don't.
## Pure: deterministic from the map's walls and the two tokens.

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
	if walls.is_empty():
		return none
	var from := _corners(ta)
	var to := _corners(tt)
	var best := 5
	for c: Vector2 in from:
		var blocked := 0
		for d: Vector2 in to:
			if _blocked(c, d, walls):
				blocked += 1
		best = mini(best, blocked)
	return level_for(best)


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
	return out


static func _blocked(from: Vector2, to: Vector2, walls: Array[PackedVector2Array]) -> bool:
	for w: PackedVector2Array in walls:
		if Geometry2D.segment_intersects_segment(from, to, w[0], w[1]) != null:
			return true
	return false
