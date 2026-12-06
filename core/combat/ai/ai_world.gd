class_name AiWorld
extends RefCounted
## The battle as the monster AI sees it (core/combat/ai): every combatant on the fight's map as a "unit" with
## the numbers planning needs (position, footprint, side, HP, AC, conditions, reach, saves...), read ONCE so a
## group turn of six monsters doesn't re-derive the heroes' sheets six times. Positions can be moved in this
## copy (a group plan moves each monster before planning the next), never in the real state.
##
## A unit: {id, name, c (combatant), kind, side ("party" | "foe"), hidden, tok (token copy or {}), on_map, pos
##   (Vector2 centre, cells), fp (footprint), rank (size rank), cur, max, frac, temp, defeated, dying, conds
##   (PackedStringArray), effects, ac, reach (ft), speed, reaction, incap, ctype, subtype, species, caster,
##   martial, dealt, d (a PC's derived sheet or {})}
##
## Pure: no nodes, no clock; the same state gives the same world on every PC.

var state: Dictionary
var focus_id := ""
var map_id := ""
var map: Dictionary = {}
var grid: Dictionary = {}
var units: Dictionary = {}
var ids: Array[String] = []
var sight := PackedVector2Array()
var helpless_ids := PackedStringArray()
var unseen_ids := PackedStringArray()
## The party member who acted last (the "noise" undead and beasts follow), "" when none yet.
var loud_id := ""
## attacker id -> the last combatant it attacked.
var last_target: Dictionary = {}
## combatant id -> its log lines (lower-case dm text), to count spells already cast this fight.
var lines_by: Dictionary = {}
var ft := 5.0
var rule := TableGrid.RULE_5E
var square := true
const GRID_CACHE_MAX := 12

## Walking grids kept between plans: "map|footprint|map signature" -> AiGrid.
static var _grid_cache: Dictionary = {}

var _grids: Dictionary = {}
var _sig := -1


func _init(s: Dictionary, focus: String) -> void:
	state = s
	focus_id = focus
	helpless_ids = AiProfiles.words("helpless_conditions")
	unseen_ids = AiProfiles.words("unseen_conditions")
	var me := CombatState.combatant(s, focus)
	map_id = String(CombatState.token_ref(me).get("map", ""))
	if map_id.is_empty():
		# no token: use the map most of the fight stands on (or none: a theatre-of-mind fight)
		var votes := {}
		for c: Variant in CombatState.combatants(s).values():
			var m := String(CombatState.token_ref(c as Dictionary).get("map", ""))
			if not m.is_empty():
				votes[m] = int(votes.get(m, 0)) + 1
		var best := 0
		var keys: Array = votes.keys()
		keys.sort()
		for m: Variant in keys:
			if int(votes[m]) > best:
				best = int(votes[m])
				map_id = String(m)
	if not map_id.is_empty():
		map = TableData.map_of(s, map_id)
		grid = map.get("grid", {})
		ft = TableGrid.feet_per_cell(grid)
		rule = TableGrid.diagonal_rule(grid)
		square = TableGrid.type_of(grid) == TableGrid.SQUARE
		if not map.is_empty():
			sight = VisionQuery.segments(map, VisionQuery.SIGHT, Vector2.ZERO)
	var all: Array = CombatState.combatants(s).keys()
	all.sort()
	for idv: Variant in all:
		var c := CombatState.combatant(s, String(idv))
		if c.is_empty() or bool(c.get("lair", false)):
			continue
		units[String(idv)] = _unit(c)
		ids.append(String(idv))
	_read_log()


func has_map() -> bool:
	return not map.is_empty() and TableGrid.type_of(grid) == TableGrid.SQUARE


func unit(id: String) -> Dictionary:
	var u: Variant = units.get(id, {})
	return u if u is Dictionary else {}


func _unit(c: Dictionary) -> Dictionary:
	var id := String(c["id"])
	var pc := CombatState.home(state, c) == CombatState.HOME_CHARACTER
	var d := CombatState.derived(state, c) if pc else {}
	var h := CombatState.hp(state, c, d)
	var u := {"id": id, "name": String(c.get("name", "")), "c": c, "kind": String(c.get("kind", "npc")), "d": d,
		"side": "party" if (String(c.get("kind", "")) == "pc" or bool(c.get("ally", false))) else "foe",
		"hidden": bool(c.get("hidden", false)), "cur": int(h["cur"]), "max": int(h["max"]), "temp": int(h["temp"])}
	u["frac"] = clampf(float(h["cur"]) / float(h["max"]), 0.0, 1.0) if int(h["max"]) > 0 else 1.0
	u["defeated"] = CombatState.is_defeated(state, c)
	# (CombatState.is_dying would derive the sheet again)
	var dying := false
	if pc and int(h["cur"]) <= 0:
		var rec0 := CombatState.character_of(state, c)
		dying = not bool(CharacterData.read(rec0, "sheet/flags/dead", false)) and not bool(CharacterData.read(rec0, "sheet/flags/stable", false))
	u["dying"] = dying
	var conds := PackedStringArray()
	for cd: Variant in CombatState.conditions(state, c):
		conds.append(String((cd as Dictionary).get("id", "")))
	u["conds"] = conds
	u["effects"] = CombatState.effects(state, c, d)
	u["ac"] = CombatState.ac(state, c, d)
	u["incap"] = Conditions.incapacitated(u["effects"])
	# a surprised creature has no reaction until its first turn has passed (CombatModule clears "surprised")
	u["reaction"] = int((c.get("economy", {}) as Dictionary).get("reaction", 1)) > 0 and not bool(c.get("surprised", false))
	var st := AiProfiles.stat_for(c) if not pc else {}
	u["stat"] = st
	u["speed"] = CombatState.speed(state, c, d) if pc else (int(c.get("speed", 0)) if int(c.get("speed", 0)) > 0 else MonsterStats.walk_speed(st))
	if not pc:
		# a flier (a specter walks 0 ft. and flies 50) moves by flight; its token still stands on the ground
		var sp: Dictionary = st.get("speed", {}) if st.get("speed") is Dictionary else {}
		u["speed"] = maxi(int(u["speed"]), int(sp.get("fly", 0)))
	u["reach"] = _reach(c, d, st, pc)
	u["ctype"] = String(st.get("creature_type", "humanoid" if pc else "")).to_lower()
	u["subtype"] = String(st.get("subtype", "")).to_lower()
	var species := ""
	var classes: Array = []
	if pc:
		var rec := CombatState.character_of(state, c)
		for key: String in ["sheet/species", "sheet/subspecies", "sheet/subrace", "sheet/lineage", "sheet/race"]:
			var v: Variant = CharacterData.read(rec, key)
			if v is String and not String(v).is_empty():
				species += " " + String(v)
		var cl: Variant = CharacterData.read(rec, "sheet/classes", [])
		classes = cl if cl is Array else []
	u["species"] = species.strip_edges().to_lower()
	var caster := false
	var martial := false
	for k: Variant in classes:
		var cid := String((k as Dictionary).get("id", "")) if k is Dictionary else String(k)
		if cid in AiProfiles.words("caster_classes"):
			caster = true
		if cid in AiProfiles.words("martial_classes"):
			martial = true
	if not pc:
		for t: Variant in st.get("traits", []):
			if String((t as Dictionary).get("name", "")).to_lower().begins_with("spellcasting"):
				caster = true
	u["caster"] = caster
	u["martial"] = martial
	u["dealt"] = int((c.get("stats", {}) as Dictionary).get("dealt", 0))
	# the token on this map
	var tok := CombatState.token_of(state, c)
	var on_map := not tok.is_empty() and String(CombatState.token_ref(c).get("map", "")) == map_id and not map_id.is_empty()
	u["tok"] = tok
	u["on_map"] = on_map
	u["token_hidden"] = bool(tok.get("hidden", false))
	u["pos"] = TableData.token_pos(tok) if on_map else Vector2.ZERO
	u["fp"] = TableData.footprint(String(tok.get("size", CombatState.size_of(state, c)))) if on_map else 1
	u["rank"] = maxi(NavGrid.SIZE_ORDER.find(CombatState.size_of(state, c)), 0)
	return u


func _reach(c: Dictionary, d: Dictionary, st: Dictionary, pc: bool) -> int:
	var best := 5
	if pc:
		for a: Variant in d.get("attacks", []):
			var ad: Dictionary = a
			if (ad.get("properties", []) as Array).has("ammunition"):
				continue
			best = maxi(best, int(ad.get("reach", 5)))
		return best
	for a: Dictionary in MonsterStats.all_actions(st):
		var atk: Dictionary = a.get("attack", {}) if a.get("attack") is Dictionary else {}
		if atk.is_empty() or not String(atk.get("kind", "melee")).begins_with("melee"):
			continue
		best = maxi(best, int(atk.get("reach", 5)))
	return mini(best, 30)


func _read_log() -> void:
	var lines := CombatState.log_entries(state)
	for e: Variant in lines:
		var ed: Dictionary = e
		var actor := String(ed.get("actor", ""))
		if actor.is_empty():
			continue
		var kind := String(ed.get("kind", ""))
		if kind == "attack" and not String(ed.get("target", "")).is_empty():
			last_target[actor] = String(ed["target"])
		if kind in ["attack", "save"]:
			var u := unit(actor)
			if not u.is_empty() and String(u["side"]) == "party":
				loud_id = actor
			if not lines_by.has(actor):
				lines_by[actor] = PackedStringArray()
			var arr: PackedStringArray = lines_by[actor]
			arr.append(String(ed.get("dm", ed.get("text", ""))).to_lower())
			lines_by[actor] = arr


## How many of this combatant's log lines name `what` (a spell it already cast, say).
func times_used(id: String, what: String) -> int:
	var n := 0
	var needle := what.to_lower()
	for l: String in (lines_by.get(id, PackedStringArray()) as PackedStringArray):
		if l.contains(needle):
			n += 1
	return n


# ------------------------------------------------------------------------------------------------ who is who

func hostile(a: Dictionary, b: Dictionary) -> bool:
	return String(a.get("side", "")) != String(b.get("side", ""))


## Can still fight (not dead, not dropped, not dying).
func standing(u: Dictionary) -> bool:
	if bool(u.get("defeated", false)) or bool(u.get("dying", false)):
		return false
	return int(u.get("cur", 1)) > 0 or int(u.get("max", 0)) <= 0


func has_cond(u: Dictionary, cid: String) -> bool:
	return (u.get("conds", PackedStringArray()) as PackedStringArray).has(cid)


func is_helpless(u: Dictionary) -> bool:
	for cid: String in helpless_ids:
		if has_cond(u, cid):
			return true
	return bool(u.get("incap", false))


## Does `me` know where `t` is? Hidden combatants and tokens, and invisible or hidden creatures, are only
## perceived when right next to it (it hears them).
func perceives(me: Dictionary, t: Dictionary) -> bool:
	var unseen := bool(t.get("hidden", false)) or bool(t.get("token_hidden", false))
	for cid: String in unseen_ids:
		if has_cond(t, cid):
			unseen = true
	if not unseen:
		return true
	if bool(me.get("on_map", false)) and bool(t.get("on_map", false)):
		return gap(me["pos"], int(me["fp"]), t["pos"], int(t["fp"])) <= 5.01
	return false


## Enemies of `me` that are still standing and that it perceives, sorted by id.
func enemies_of(me: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in ids:
		var u := unit(id)
		if u.is_empty() or id == String(me["id"]) or not hostile(me, u) or not standing(u):
			continue
		if not perceives(me, u):
			continue
		out.append(u)
	return out


## Allies of `me` still standing (not `me`), sorted by id.
func allies_of(me: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in ids:
		var u := unit(id)
		if u.is_empty() or id == String(me["id"]) or hostile(me, u) or not standing(u):
			continue
		out.append(u)
	return out


# ------------------------------------------------------------------------------------------------ geometry

## The centres of the squares a footprint covers, centred on `pos`.
static func cells_of(pos: Vector2, fp: int) -> Array[Vector2]:
	var f := maxi(fp, 1)
	var tl := Vector2(floorf(pos.x - f / 2.0 + 0.01), floorf(pos.y - f / 2.0 + 0.01))
	var out: Array[Vector2] = []
	for i in f:
		for j in f:
			out.append(tl + Vector2(i + 0.5, j + 0.5))
	return out


## Feet between the nearest squares of two creatures (adjacent = 5), by the map's diagonal rule; the same
## answer as TableGrid.distance_ft between the nearest squares, without the loops.
func gap(pa: Vector2, fa: int, pb: Vector2, fb: int) -> float:
	if square:
		var ax := floori(pa.x - fa / 2.0 + 0.01)
		var ay := floori(pa.y - fa / 2.0 + 0.01)
		var bx := floori(pb.x - fb / 2.0 + 0.01)
		var by := floori(pb.y - fb / 2.0 + 0.01)
		var dx := maxi(0, maxi(bx - (ax + fa - 1), ax - (bx + fb - 1)))
		var dy := maxi(0, maxi(by - (ay + fa - 1), ay - (by + fb - 1)))
		match rule:
			TableGrid.RULE_ALTERNATE:
				var diag := mini(dx, dy)
				return float(maxi(dx, dy) + diag / 2) * ft
			TableGrid.RULE_EUCLIDEAN:
				return roundf(Vector2(dx, dy).length()) * ft
		return float(maxi(dx, dy)) * ft
	var best := INF
	for ca: Vector2 in cells_of(pa, fa):
		for cb: Vector2 in cells_of(pb, fb):
			best = minf(best, TableGrid.distance_ft(grid, ca, cb))
	return best


func gap_units(a: Dictionary, b: Dictionary, pos_a: Variant = null) -> float:
	if not bool(a.get("on_map", false)) or not bool(b.get("on_map", false)):
		return INF
	var pa: Vector2 = pos_a if pos_a is Vector2 else a["pos"]
	return gap(pa, int(a["fp"]), b["pos"], int(b["fp"]))


## A clear line of sight between two points (walls and closed doors block it).
func los(a: Vector2, b: Vector2) -> bool:
	return not VisibilityPolygon.blocked(a, b, sight)


## Cover a target at `pt` (footprint `ft`) has from an attacker at `pa` (footprint `fa`), by the DMG's corner
## rule (CombatCover's, from any position): {"level", "bonus", ...}.
func cover(pa: Vector2, fa: int, pt: Vector2, ft: int) -> Dictionary:
	if sight.is_empty():
		return CombatCover.level_for(0)
	var from := _corners(pa, fa)
	var to := _corners(pt, ft)
	var best := 5
	for c: Vector2 in from:
		var blocked := 0
		for d: Vector2 in to:
			if VisibilityPolygon.blocked(c, d, sight):
				blocked += 1
		best = mini(best, blocked)
	return CombatCover.level_for(best)


static func _corners(p: Vector2, fp: int) -> Array[Vector2]:
	var half := float(maxi(fp, 1)) / 2.0 - CombatCover.EPS
	return [p + Vector2(-half, -half), p + Vector2(half, -half), p + Vector2(half, half), p + Vector2(-half, half)]


## Is `p` inside terrain the DM labelled as somewhere to hide (tall grass, brush, fog...)?
func hiding_spot(p: Vector2) -> bool:
	var words := AiProfiles.words("hide_terrain_words")
	var regions := TableData.items(map, "terrain")
	var keys: Array = regions.keys()
	keys.sort()
	for k: Variant in keys:
		var r: Dictionary = regions[k]
		var label := String(r.get("label", "")).to_lower()
		var match_word := false
		for w: String in words:
			if label.contains(w):
				match_word = true
				break
		if not match_word:
			continue
		var poly := PackedVector2Array()
		for v: Variant in r.get("poly", []):
			poly.append(TableData.vec(v))
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, poly):
			return true
	return false


## Points the DM marked as a way out (markers labelled "Exit", "Escape tunnel"...): [{"id", "pos", "label"}].
func exits(extra_word: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var words := AiProfiles.words("exit_words")
	if not extra_word.is_empty():
		words.append(extra_word.to_lower())
	var markers := TableData.items(map, "markers")
	var keys: Array = markers.keys()
	keys.sort()
	for k: Variant in keys:
		var m: Dictionary = markers[k]
		var label := String(m.get("label", "")).to_lower()
		for w: String in words:
			if label.contains(w):
				out.append({"id": String(k), "pos": Vector2(float(m.get("x", 0.0)), float(m.get("y", 0.0))), "label": String(m.get("label", ""))})
				break
	return out


## The walking grid for creatures of this unit's size. Kept between plans while the map's walls, doors,
## props, terrain and size stay the same (one fight's turns reuse every step already checked); a change to
## any of them makes a new one.
func grid_for(u: Dictionary) -> AiGrid:
	var f := int(u.get("fp", 1))
	if not _grids.has(f):
		var key := "%s|%d|%d" % [map_id, f, map_signature()]
		if not _grid_cache.has(key):
			if _grid_cache.size() >= GRID_CACHE_MAX:
				_grid_cache.clear()
			_grid_cache[key] = AiGrid.new(map, nav_token(u))
		_grids[f] = _grid_cache[key]
	return _grids[f]


## A hash of everything about the map that decides where a creature can walk (not its creatures).
func map_signature() -> int:
	if _sig == -1:
		_sig = [map.get("grid", {}), TableGrid.bounds(map), TableData.items(map, "walls"), TableData.items(map, "props"),
			TableData.items(map, "terrain")].hash()
	return _sig


## The other creatures' squares as `u` meets them: enemies block (unless two sizes apart), allies and the
## fallen can be crossed but not stopped on. Square (Vector2i) -> AiGrid.ALLY | PASS | ENEMY.
func occupancy(u: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for id: String in ids:
		var o := unit(id)
		if id == String(u["id"]) or not bool(o.get("on_map", false)):
			continue
		var kind := AiGrid.ALLY
		if standing(o) and hostile(u, o):
			kind = AiGrid.PASS if absi(int(o["rank"]) - int(u["rank"])) >= 2 else AiGrid.ENEMY
		var n := int(o["fp"])
		var c: Vector2 = o["pos"]
		var tl := Vector2i(floori(c.x - float(n) * 0.5 + 1e-6), floori(c.y - float(n) * 0.5 + 1e-6))
		for j in n:
			for i in n:
				var sq := tl + Vector2i(i, j)
				var have := String(out.get(sq, ""))
				if have != AiGrid.ENEMY and (kind == AiGrid.ENEMY or have.is_empty() or (kind == AiGrid.PASS and have == AiGrid.ALLY)):
					out[sq] = kind
	return out


## The token record NavGrid plans with, at the unit's (possibly simulated) position.
func nav_token(u: Dictionary) -> Dictionary:
	var t: Dictionary = (u.get("tok", {}) as Dictionary).duplicate()
	var p: Vector2 = u["pos"]
	t["x"] = p.x
	t["y"] = p.y
	return t


## Moves a unit in this copy, for planning the next monster of a group (the walking grid ignores creatures
## and takes them from occupancy(), so the map itself is never copied or changed).
func move_unit(id: String, to: Vector2) -> void:
	var u := unit(id)
	if u.is_empty() or not bool(u.get("on_map", false)):
		return
	u["pos"] = to
