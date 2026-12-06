class_name FireModule
extends RefCounted
## Fire on the battle map (D2-SYS-43): props and squares set alight, fire spreading to what's next to it
## each round (the DM presses Spread, so they confirm every step), burnt props left charred, and putting it
## out. Fires are items in the map's "fires" collection, so they're saved with the map, reach every screen
## through the host, and undo like everything else. Each fire is also a light source for vision (bright 10 ft,
## dim 20 ft; more for big fires). The board draws them with the effects library (VfxPlayer.fire_at).
##
## A fire: {id, prop (the burning prop's id, "" for a burning square), x, y (cells, centre), size_ft (the
## flames' radius), label, rounds (how many spreads it has burned through), burst (an explosive went up)}
##
## Which props burn comes from core/table/data/fire_rules.json (keywords in the prop's kind), so the core
## still never reads the prop catalogue. The DM can set anything alight; flammability decides the spread.
##
##   table.fire.ignite      {map, prop? | at?: [x, y], size_ft?}       DM
##   table.fire.spread      {map}                                      DM: one round of spreading and burning out
##   table.fire.extinguish  {map, id? | at?: [x, y] | all?: true}      DM, or a player putting it out by hand

const IGNITE := &"table.fire.ignite"
const SPREAD := &"table.fire.spread"
const EXTINGUISH := &"table.fire.extinguish"
const COLL := "fires"
const RULES := "res://core/table/data/fire_rules.json"

static var _rules: Dictionary = {}


static func register(reg: ActionRegistry) -> void:
	reg.command(IGNITE, _handle_ignite)
	reg.command(SPREAD, _handle_spread)
	reg.command(EXTINGUISH, _handle_extinguish)


static func rules() -> Dictionary:
	if _rules.is_empty():
		var r := JsonUtil.read_file(RULES)
		_rules = r.value if r.ok and r.value is Dictionary else {}
	return _rules


## The fires burning on a map: id -> fire record.
static func burning(state: Dictionary, map_id: String) -> Dictionary:
	return TableData.items(TableData.map_of(state, map_id), COLL)


## Does this prop catch fire? Its kind (def) or label holds a flammable word and no fireproof one, and it
## isn't charred already. A prop's own "flammable" field, when set, wins.
static func flammable(prop: Dictionary) -> bool:
	if bool(prop.get("charred", false)):
		return false
	if prop.has("flammable"):
		return bool(prop["flammable"])
	var name := (String(prop.get("def", "")) + " " + String(prop.get("label", ""))).to_lower()
	for w: Variant in rules().get("not_flammable", []):
		if name.contains(String(w)):
			return false
	for w: Variant in rules().get("flammable", []):
		if name.contains(String(w)):
			return true
	return false


static func explosive(prop: Dictionary) -> bool:
	var name := (String(prop.get("def", "")) + " " + String(prop.get("label", ""))).to_lower()
	for w: Variant in rules().get("explosive", []):
		if name.contains(String(w)):
			return true
	return false


## The flames' radius (ft) for a burning prop: about half its longest side.
static func prop_size_ft(prop: Dictionary) -> float:
	var s := TableData.vec(prop.get("size", [1, 1])) * float(prop.get("scale", 1.0))
	return clampf(maxf(s.x, s.y) * 2.5, 1.0, 15.0)


## The prop under a board point (inside its footprint, else the nearest centre within half a square), "".
static func prop_at(map: Dictionary, p: Vector2) -> String:
	var props := TableData.items(map, PropModule.COLL)
	var best := ""
	var best_d := 0.5
	var ids := props.keys()
	ids.sort()
	for id: Variant in ids:
		var pr: Dictionary = props[id]
		if Geometry2D.is_point_in_polygon(p, PropModule.corners(pr)):
			return String(id)
		var d := p.distance_to(Vector2(float(pr.get("x", 0.0)), float(pr.get("y", 0.0))))
		if d < best_d:
			best_d = d
			best = String(id)
	return best


## The fire at a board point (within its flames, or half a square of its centre), "".
static func fire_at(state: Dictionary, map_id: String, p: Vector2) -> String:
	var m := TableData.map_of(state, map_id)
	var best := ""
	var best_d := INF
	for id: Variant in burning(state, map_id):
		var f: Dictionary = burning(state, map_id)[id]
		var d := p.distance_to(Vector2(float(f.get("x", 0.0)), float(f.get("y", 0.0))))
		var reach := maxf(VisionQuery.cells(m, float(f.get("size_ft", 2.5))), 0.5)
		if d <= reach and d < best_d:
			best_d = d
			best = String(id)
	return best


## The props that would catch at the next Spread: unburnt flammable props within `spread_cells` (edge to
## edge) of a burning prop or square. [{id, label}], sorted by id.
static func spread_preview(state: Dictionary, map_id: String) -> Array[Dictionary]:
	var m := TableData.map_of(state, map_id)
	var fires := burning(state, map_id)
	var lit: Dictionary = {}
	for id: Variant in fires:
		var pid := String((fires[id] as Dictionary).get("prop", ""))
		if not pid.is_empty():
			lit[pid] = true
	var reach := float(rules().get("spread_cells", 1.0))
	var out: Array[Dictionary] = []
	var props := TableData.items(m, PropModule.COLL)
	var ids := props.keys()
	ids.sort()
	for id: Variant in ids:
		var pr: Dictionary = props[id]
		if lit.has(String(id)) or not flammable(pr):
			continue
		for fid: Variant in fires:
			var f: Dictionary = fires[fid]
			var src: Dictionary = props.get(String(f.get("prop", "")), {})
			var gap := _gap(pr, src, Vector2(float(f.get("x", 0.0)), float(f.get("y", 0.0))))
			if gap <= reach + 0.01:
				out.append({"id": String(id), "label": _label(pr)})
				break
	return out


## The tokens standing in or right next to the flames (for the DM's fire damage): token ids, sorted.
static func in_fire(state: Dictionary, map_id: String) -> Array[String]:
	var m := TableData.map_of(state, map_id)
	var out: Array[String] = []
	var toks := TableData.items(m, "tokens")
	for tid: Variant in toks:
		var t: Dictionary = toks[tid]
		var tp := TableData.token_pos(t)
		var half := float(TableData.footprint(String(t.get("size", "medium")))) * 0.5
		for fid: Variant in burning(state, map_id):
			var f: Dictionary = burning(state, map_id)[fid]
			var r := maxf(VisionQuery.cells(m, float(f.get("size_ft", 2.5))), 0.5)
			if tp.distance_to(Vector2(float(f.get("x", 0.0)), float(f.get("y", 0.0)))) <= r + half:
				out.append(String(tid))
				break
	out.sort()
	return out


## A fire's light for vision: bright 10 ft and dim 20 ft, growing with big fires.
static func light_of(fire: Dictionary) -> Dictionary:
	var s := float(fire.get("size_ft", 2.5))
	return {"bright": maxf(10.0, s * 2.0), "dim": maxf(20.0, s * 4.0), "color": String(rules().get("light_color", "ff9a4a"))}


# ------------------------------------------------------------------------------------------------ handlers

static func _handle_ignite(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Ask the DM to set it alight.")
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var fires := TableData.items(m, COLL)
	var item := {}
	var pid := String(cmd.payload.get("prop", ""))
	if not pid.is_empty():
		var it := TableModule.item_or_fail(m, PropModule.COLL, pid)
		if not it.ok:
			return it
		var pr: Dictionary = it.value
		for fid: Variant in fires:
			if String((fires[fid] as Dictionary).get("prop", "")) == pid:
				return Result.fail(&"no_change", "The %s is already burning." % _label(pr))
		item = {"prop": pid, "x": float(pr.get("x", 0.0)), "y": float(pr.get("y", 0.0)), "label": _label(pr),
			"size_ft": TableModule.number(cmd.payload.get("size_ft"), prop_size_ft(pr), 0.5, 60.0), "burst": explosive(pr)}
	else:
		var p := TableModule.point(cmd.payload.get("at"))
		if not TableModule.on_map(m, p, 0.0):
			return Result.fail(&"off_map", "Pick a spot on the map to set alight.")
		item = {"prop": "", "x": p.x, "y": p.y, "label": "fire",
			"size_ft": TableModule.number(cmd.payload.get("size_ft"), float(rules().get("square_size_ft", 4.0)), 0.5, 60.0), "burst": false}
	item["id"] = TableModule.new_id("fire_", cmd, 0, null, fires)
	item["rounds"] = 0
	return Result.success([TableModule.added(String(m["id"]), COLL, item)])


static func _handle_spread(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM moves the fire on.")
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var mid := String(m["id"])
	var fires := TableData.items(m, COLL)
	if fires.is_empty():
		return Result.fail(&"no_change", "Nothing is burning.")
	var specs: Array = []
	var catch := spread_preview(state, mid)
	var burn_rounds := int(rules().get("burn_rounds", 4))
	var props := TableData.items(m, PropModule.COLL)
	var ids := fires.keys()
	ids.sort()
	for fid: Variant in ids:
		var f: Dictionary = fires[fid]
		var rounds := int(f.get("rounds", 0)) + 1
		var pid := String(f.get("prop", ""))
		if rounds >= burn_rounds:
			specs.append(TableModule.removed(mid, COLL, f))
			if props.has(pid):
				specs.append(TableModule.changed(mid, PropModule.COLL, props[pid], {"charred": true}))
		else:
			specs.append(TableModule.changed(mid, COLL, f, {"rounds": rounds}))
	var n := 0
	for c: Dictionary in catch:
		var pr: Dictionary = props[c["id"]]
		var item := {"id": TableModule.new_id("fire_", cmd, n + 1, null, fires), "prop": String(c["id"]),
			"x": float(pr.get("x", 0.0)), "y": float(pr.get("y", 0.0)), "label": _label(pr), "size_ft": prop_size_ft(pr),
			"burst": explosive(pr), "rounds": 0}
		n += 1
		specs.append(TableModule.added(mid, COLL, item))
	specs = specs.filter(func(s: Dictionary) -> bool: return not s.is_empty())
	return Result.success(specs)


static func _handle_extinguish(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var mid := String(m["id"])
	var fires := TableData.items(m, COLL)
	var which: Array[String] = []
	if bool(cmd.payload.get("all", false)):
		if not ctx.is_dm():
			return Result.fail(&"dm_only", "Only the DM can put every fire out at once.")
		for fid: Variant in fires:
			which.append(String(fid))
	else:
		var fid := String(cmd.payload.get("id", ""))
		if fid.is_empty() and cmd.payload.has("at"):
			fid = fire_at(state, mid, TableModule.point(cmd.payload.get("at")))
		if not fires.has(fid):
			return Result.fail(&"not_found", "There's no fire there.")
		which.append(fid)
	if which.is_empty():
		return Result.fail(&"no_change", "Nothing is burning.")
	which.sort()
	var props := TableData.items(m, PropModule.COLL)
	var specs: Array = []
	for fid in which:
		var f: Dictionary = fires[fid]
		specs.append(TableModule.removed(mid, COLL, f))
		var pid := String(f.get("prop", ""))
		# a prop that has burned for a round or more stays charred
		if props.has(pid) and int(f.get("rounds", 0)) >= 1:
			var ch := TableModule.changed(mid, PropModule.COLL, props[pid], {"charred": true})
			if not ch.is_empty():
				specs.append(ch)
	return Result.success(specs)


# ------------------------------------------------------------------------------------------------ helpers

static func _label(prop: Dictionary) -> String:
	var l := String(prop.get("label", ""))
	return (l if not l.is_empty() else String(prop.get("def", "prop")).replace("_", " ")).to_lower()


## Edge-to-edge distance (cells, roughly) between a prop and a fire (its prop's footprint, or its point).
static func _gap(prop: Dictionary, src_prop: Dictionary, src_at: Vector2) -> float:
	var a := Vector2(float(prop.get("x", 0.0)), float(prop.get("y", 0.0)))
	var ha := TableData.vec(prop.get("size", [1, 1])) * float(prop.get("scale", 1.0)) * 0.5
	var b := src_at
	var hb := Vector2.ZERO
	if not src_prop.is_empty():
		b = Vector2(float(src_prop.get("x", 0.0)), float(src_prop.get("y", 0.0)))
		hb = TableData.vec(src_prop.get("size", [1, 1])) * float(src_prop.get("scale", 1.0)) * 0.5
	else:
		hb = Vector2(0.5, 0.5)
	# rotations ignored: the larger half-extent stands for both axes, a fair guess for "next to it"
	var ra := maxf(ha.x, ha.y)
	var rb := maxf(hb.x, hb.y)
	var d := (a - b).abs()
	return maxf(maxf(d.x, d.y) - ra - rb, 0.0)
