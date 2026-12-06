class_name PropModule
extends RefCounted
## Scenery on a map (the DM's scene builder): crates, tables, pillars, trees, campfires… Each prop is an
## item in the map's "props" collection, so placing, turning, scaling, copying and deleting all go through
## the generic item events and undo like everything else.
##
## A prop record carries everything the rules need, so the core never reads the prop catalogue
## (game/table/data/props.json): its footprint in cells, whether it blocks movement and/or sight (its
## footprint's outline then counts as walls for VisionQuery and TableMovement), and an optional light.
##   {id, def, label, x, y (cells, centre), rot (degrees, clockwise seen from above), scale,
##    size [w, d] (cells at scale 1), blocks_move, blocks_sight, light {bright, dim, color} | {}, color, seed,
##    charred? (burnt by a fire), flammable? (overrides FireModule's guess)}

const CREATE := &"table.prop.create"
const UPDATE := &"table.prop.update"
const DELETE := &"table.prop.delete"
const COLL := "props"
const MAX_PER_CALL := 200


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(UPDATE, _handle_update)
	reg.command(DELETE, _handle_delete)


## A clean prop record, or a failure saying what's wrong.
static func sanitize(raw: Dictionary, id: String, map: Dictionary) -> Result:
	var p := TableModule.point(raw.get("at", [raw.get("x"), raw.get("y")]))
	if not TableModule.on_map(map, p, 0.5):
		return Result.fail(&"off_map", "Put the prop on the map.")
	var def := TableModule.text(raw.get("def"), 48)
	if def.is_empty() or not def.is_valid_ascii_identifier():
		return Result.fail(&"bad_prop", "That isn't a prop Lantern knows.")
	var size := TableModule.point(raw.get("size", [1, 1]))
	if not is_finite(size.x) or not is_finite(size.y):
		size = Vector2.ONE
	var out := {"id": id, "def": def, "label": TableModule.text(raw.get("label"), 64), "x": p.x, "y": p.y,
		"rot": fposmod(TableModule.number(raw.get("rot"), 0.0), 360.0),
		"scale": TableModule.number(raw.get("scale"), 1.0, 0.25, 4.0),
		"size": [clampf(size.x, 0.1, 20.0), clampf(size.y, 0.1, 20.0)],
		"blocks_move": bool(raw.get("blocks_move", false)), "blocks_sight": bool(raw.get("blocks_sight", false)),
		"color": TableModule.text(raw.get("color"), 16), "seed": int(TableModule.number(raw.get("seed"), 0.0, 0.0, 1.0e6)),
		"light": {}}
	# burnt by a fire (FireModule); "flammable" overrides the fire rules' guess from the prop's kind
	if bool(raw.get("charred", false)):
		out["charred"] = true
	if raw.get("flammable") is bool:
		out["flammable"] = raw["flammable"]
	var l: Variant = raw.get("light", {})
	if l is Dictionary and float((l as Dictionary).get("dim", 0)) > 0.0:
		var dim := TableModule.number((l as Dictionary).get("dim"), 0.0, 0.0, 500.0)
		out["light"] = {"dim": dim, "bright": minf(TableModule.number((l as Dictionary).get("bright"), dim * 0.5, 0.0, 500.0), dim),
			"color": TableModule.text((l as Dictionary).get("color"), 16, "ffb46b")}
	return Result.success(out)


## The four corners of a prop's footprint (cells), clockwise, grown by `grow` cells on every side.
static func corners(prop: Dictionary, grow: float = 0.0) -> PackedVector2Array:
	var c := Vector2(float(prop.get("x", 0.0)), float(prop.get("y", 0.0)))
	var s := TableData.vec(prop.get("size", [1, 1])) * float(prop.get("scale", 1.0)) * 0.5 + Vector2(grow, grow)
	var r := deg_to_rad(float(prop.get("rot", 0.0)))
	var out := PackedVector2Array()
	for k: Vector2 in [Vector2(-s.x, -s.y), Vector2(s.x, -s.y), Vector2(s.x, s.y), Vector2(-s.x, s.y)]:
		out.append(c + k.rotated(r))
	return out


## Footprint edges of the props that stop `sense` (VisionQuery.SIGHT / LIGHT / MOVE), as segment pairs.
static func segments(map: Dictionary, sense: String) -> PackedVector2Array:
	var out := PackedVector2Array()
	var props := TableData.items(map, COLL)
	var ids := props.keys()
	ids.sort()
	for id: Variant in ids:
		var p: Dictionary = props[id]
		var blocks := bool(p.get("blocks_move", false)) if sense == VisionQuery.MOVE else bool(p.get("blocks_sight", false))
		if not blocks:
			continue
		# for movement the outline is grown a hair, so a path from a square centre lying exactly on the edge
		# of an unsnapped prop still counts as crossing it
		var c := corners(p, 0.02 if sense == VisionQuery.MOVE else 0.0)
		for i in 4:
			out.append(c[i])
			out.append(c[(i + 1) % 4])
	return out


# ------------------------------------------------------------------------------------------------ handlers

static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"prop.create")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var raws: Array = cmd.payload.get("props", []) if cmd.payload.get("props") is Array else []
	if cmd.payload.get("prop") is Dictionary:
		raws = [cmd.payload["prop"]]
	if raws.is_empty() or raws.size() > MAX_PER_CALL:
		return Result.fail(&"bad_prop", "Place between 1 and %d props at a time." % MAX_PER_CALL)
	var taken := TableData.items(m, COLL).duplicate()
	var specs: Array = []
	for i in raws.size():
		if not (raws[i] is Dictionary):
			return Result.fail(&"bad_prop", "That isn't a prop Lantern knows.")
		var raw: Dictionary = raws[i]
		var id := TableModule.new_id(COLL, cmd, i, raw.get("id"), taken)
		var clean := sanitize(raw, id, m)
		if not clean.ok:
			return clean
		taken[id] = clean.value
		specs.append(TableModule.added(String(m["id"]), COLL, clean.value))
	return Result.success(WallModule._with_growth(state, m, specs))


static func _handle_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"prop.update")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, COLL, String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var merged := (it.value as Dictionary).duplicate(true)
	merged.merge(cmd.payload.get("patch", {}) if cmd.payload.get("patch") is Dictionary else {}, true)
	var clean := sanitize(merged, String(merged["id"]), m)
	if not clean.ok:
		return clean
	var spec := TableModule.changed(String(m["id"]), COLL, it.value, clean.value)
	if spec.is_empty():
		return Result.fail(&"no_change", "Nothing about the prop would change.")
	return Result.success(WallModule._with_growth(state, m, [spec]))


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"prop.delete")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var ids: Array = cmd.payload.get("ids", []) if cmd.payload.get("ids") is Array else [cmd.payload.get("id", "")]
	var specs: Array = []
	for id: Variant in ids:
		var it := TableModule.item_or_fail(m, COLL, String(id))
		if not it.ok:
			return it
		specs.append(TableModule.removed(String(m["id"]), COLL, it.value))
	return Result.success(WallModule._with_growth(state, m, specs))
