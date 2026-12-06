class_name TokenModule
extends RefCounted
## Tokens on the battle map (Phase 7.6 and 7.8): creating, changing, moving (with the DM-approves-moves
## option), moving between maps, and resetting movement for a new turn. Registered by TableModule.
##
## A token: {id, name, owner (actor id, "" = the DM's), hero (the lobby seat / hero id it stands for, "" for
##           none; who may move it then comes from the lobby, see TablePermissions), model (party roster id or
##           res:// path), anim_set,
##           size (tiny..gargantuan), x, y (centre, cells), elevation (ft), facing (degrees, 0 = +x, 90 = +y),
##           conditions [..], hp {cur, max, temp}, hp_visible (dm|owner|party|all), light {bright, dim, color,
##           enabled} (ft), vision {darkvision, blindsight, tremorsense, truesight, range, sight} (ft),
##           speed (ft), moved_ft, hidden (DM only), color (player ring, hex),
##           pose (the idle it stands in: "" = idle, "sleep", "sit_idle", "crouch", "throne"...; idle when the clip
##           is missing), variant (a look on a shared base model: a name from game/table/data/token_variants.json,
##           or {tint, hair, hand}; missing data shows the plain model)}

const CREATE := &"table.token.create"
const UPDATE := &"table.token.update"
const DELETE := &"table.token.delete"
const MOVE := &"table.token.move"
const TRANSFER := &"table.token.transfer"
const RESET_MOVES := &"table.token.reset_moves"
const MOVED := &"table.token.moved"

const DM_FIELDS := ["name", "owner", "hero", "model", "anim_set", "size", "elevation", "facing", "conditions", "hp", "hp_visible",
	"light", "vision", "speed", "moved_ft", "hidden", "color", "flying", "pose", "variant", "spotted", "model_key"]
const OWNER_FIELDS := ["facing", "elevation", "light", "flying"]
const HP_VISIBILITY := ["dm", "owner", "party", "all"]


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(UPDATE, _handle_update)
	reg.command(DELETE, _handle_delete)
	reg.command(MOVE, _handle_move)
	reg.command(TRANSFER, _handle_transfer)
	reg.command(RESET_MOVES, _handle_reset_moves)
	reg.event(MOVED, _reduce_moved, _invert_moved, _describe_moved, _guard_moved)


## A clean token from untrusted input (everything checked and given a sensible default).
static func sanitize(raw: Dictionary, id: String, map: Dictionary) -> Dictionary:
	var defaults: Dictionary = TableData.defaults().get("token_defaults", {})
	var size := String(raw.get("size", defaults.get("size", "medium")))
	if not TableData.sizes().has(size):
		size = "medium"
	var p := TableModule.point(raw.get("at", [raw.get("x"), raw.get("y")]))
	var grid: Dictionary = map.get("grid", {})
	if is_finite(p.x):
		p = TableGrid.snap(grid, p, TableData.footprint(size))
	var conditions: Array = []
	if raw.get("conditions") is Array:
		for c: Variant in raw["conditions"]:
			var s := TableModule.text(c, 32)
			if not s.is_empty() and not (s in conditions):
				conditions.append(s)
	var hp := {}
	if raw.get("hp") is Dictionary:
		var h: Dictionary = raw["hp"]
		hp = {"cur": int(TableModule.number(h.get("cur"), 0, -9999, 99999)), "max": int(TableModule.number(h.get("max"), 0, 0, 99999)), "temp": int(TableModule.number(h.get("temp"), 0, 0, 99999))}
	var vis := String(raw.get("hp_visible", defaults.get("hp_visible", "owner")))
	return {"id": id, "name": TableModule.text(raw.get("name"), TableData.limit("name", 64), "Token"),
		"owner": TableModule.text(raw.get("owner"), 64), "hero": TableModule.text(raw.get("hero"), 64),
		"model": TableModule.text(raw.get("model"), 256),
		"model_key": TableModule.text(raw.get("model_key"), 64),
		"anim_set": TableModule.text(raw.get("anim_set"), 32, "base_m"), "size": size, "x": p.x, "y": p.y,
		"elevation": TableModule.number(raw.get("elevation"), 0.0, -1000.0, 10000.0),
		"facing": TableModule.number(raw.get("facing"), 90.0, -360.0, 360.0), "conditions": conditions, "hp": hp,
		"hp_visible": vis if vis in HP_VISIBILITY else "owner", "light": _light(raw.get("light")), "vision": _vision(raw.get("vision")),
		"speed": TableModule.number(raw.get("speed"), float(defaults.get("speed", 30)), 0.0, 1000.0), "moved_ft": 0.0,
		"hidden": bool(raw.get("hidden", false)), "flying": bool(raw.get("flying", false)), "color": TableModule.text(raw.get("color"), 16, "e3ac5c"),
		"pose": TableModule.text(raw.get("pose"), 32), "variant": variant(raw.get("variant")), "spotted": bool(raw.get("spotted", false))}


## A token's variant, cleaned: a name (String, up to 64 characters) or {tint, hair (hex colours), hand (a
## prop kind)}; "" when there's none.
static func variant(v: Variant) -> Variant:
	if v is Dictionary:
		var d: Dictionary = v
		var out := {}
		for k: String in ["tint", "hair"]:
			var c := TableModule.text(d.get(k), 16)
			if not c.is_empty() and Color.html_is_valid(c):
				out[k] = c
		var hand := TableModule.text(d.get("hand"), 48)
		if not hand.is_empty():
			out["hand"] = hand
		if out.is_empty():
			return ""
		return out
	return TableModule.text(v, 64)


## The hero (lobby seat id) a token stands for: its "hero" field, else its model when that is a plain party
## roster id (party seats use the roster id as the seat id); "" for monsters, props and imported models.
static func hero_of(tok: Dictionary) -> String:
	var hero := String(tok.get("hero", ""))
	if not hero.is_empty():
		return hero
	var model := String(tok.get("model", ""))
	if model.is_empty() or model.contains("/") or model.contains(":") or model.contains("."):
		return ""
	return model


static func _light(v: Variant) -> Dictionary:
	if v is String and not TableData.light_preset(String(v)).is_empty():
		var preset := TableData.light_preset(String(v))
		preset["enabled"] = true
		return preset
	if not (v is Dictionary):
		return {}
	var d: Dictionary = v
	var dim := TableModule.number(d.get("dim"), 0.0, 0.0, 1000.0)
	if dim <= 0.0:
		return {}
	return {"bright": minf(TableModule.number(d.get("bright"), 0.0, 0.0, 1000.0), dim), "dim": dim,
		"color": TableModule.text(d.get("color"), 16, String(TableData.vision_rules().get("default_light_color", "ffb46b"))), "enabled": bool(d.get("enabled", true))}


static func _vision(v: Variant) -> Dictionary:
	var d: Dictionary = v if v is Dictionary else {}
	var out := {"sight": bool(d.get("sight", true))}
	for k: String in ["darkvision", "blindsight", "tremorsense", "truesight", "range"]:
		var f := TableModule.number(d.get(k), 0.0, 0.0, 10000.0)
		if f > 0.0:
			out[k] = f
	return out


# ------------------------------------------------------------------------------------------------ commands

static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"token.create")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var raw: Dictionary = cmd.payload.get("token", {}) if cmd.payload.get("token", {}) is Dictionary else {}
	var id := TableModule.new_id("tokens", cmd, 0, raw.get("id"), TableData.items(m, "tokens"))
	var tok := sanitize(raw, id, m)
	if not TableModule.on_map(m, TableData.token_pos(tok)):
		return Result.fail(&"off_map", "Place the token on the map.")
	var specs: Array = [TableModule.added(String(m["id"]), "tokens", tok)]
	if not String(tok["owner"]).is_empty():
		var after := m.duplicate(true)
		(after["tokens"] as Dictionary)[id] = tok
		specs.append_array(TableModule.explored_growth(state, after))
	return Result.success(specs)


static func _handle_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "tokens", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var tok: Dictionary = it.value
	var patch: Dictionary = cmd.payload.get("patch", {}) if cmd.payload.get("patch", {}) is Dictionary else {}
	var allowed: Array = DM_FIELDS if ctx.is_dm() else OWNER_FIELDS
	for k: String in patch:
		if not (k in DM_FIELDS):
			return Result.fail(&"bad_field", "Tokens don't have a \"%s\"." % k)
		if not (k in allowed):
			return Result.fail(&"dm_only", "Only the DM can change a token's %s." % k.replace("_", " "))
	var ok := TablePermissions.check(state, ctx, &"token.update_own" if not ctx.is_dm() else &"token.update", tok)
	if not ok.ok:
		return ok
	var merged := tok.duplicate(true)
	merged.merge(patch, true)
	merged["at"] = [merged.get("x"), merged.get("y")]
	var clean := sanitize(merged, String(tok["id"]), m)
	clean["moved_ft"] = TableModule.number(merged.get("moved_ft"), 0.0, 0.0, 10000.0)
	var after := {}
	for k: String in patch:
		after[k] = clean.get(k)
	if patch.has("size"):  # a bigger token re-centres on the grid
		after["x"] = clean["x"]
		after["y"] = clean["y"]
	var spec := TableModule.changed(String(m["id"]), "tokens", tok, after)
	if spec.is_empty():
		return Result.fail(&"no_change", "Nothing about the token would change.")
	var specs: Array = [spec]
	if patch.has("vision") or patch.has("light") or patch.has("owner"):
		specs.append_array(TableModule.explored_growth(state, with_token(m, String(tok["id"]), (spec["payload"] as Dictionary)["after"])))
	return Result.success(specs)


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"token.delete")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "tokens", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	return Result.success([TableModule.removed(String(m["id"]), "tokens", it.value)])


## Moves a token through waypoints: payload {map, id, path: [[x, y], ...], elevation?}.
static func _handle_move(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "tokens", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var tok: Dictionary = it.value
	var ok := TablePermissions.check(state, ctx, &"token.move", tok)
	if not ok.ok:
		return ok
	var waypoints := _waypoints(cmd.payload.get("path", []))
	if not waypoints.ok:
		return waypoints
	var elev := TableModule.number(cmd.payload.get("elevation"), NAN, -1000.0, 10000.0) if cmd.payload.has("elevation") else NAN
	var planned := TableMovement.plan(m, tok, waypoints.value, elev)
	if not planned.ok:
		return planned
	var plan: Dictionary = planned.value
	var path: Array = plan["path"]
	if path.is_empty() and (not is_finite(elev) or is_equal_approx(elev, float(tok.get("elevation", 0.0)))):
		return Result.fail(&"no_change", "The token is already there.")
	var cost := float(plan["cost_ft"])
	var left := CombatState.token_movement_left(state, String(m["id"]), String(tok["id"]))  # in a fight, on its turn: the battle's budget (Dash too); -1 otherwise
	if left < 0.0:
		left = TableMovement.remaining_ft(tok)
	if not ctx.is_dm() and bool(TableData.setting(state, "enforce_movement", false)) and cost > left + 1e-6:
		return Result.fail(&"too_far", "That's %d ft, and %s has %d ft of movement left this turn." % [roundi(cost), String(tok.get("name", "the token")), maxi(roundi(left), 0)])
	if not ctx.is_dm() and bool(TableData.setting(state, "dm_approves_moves", false)):
		var reqs: Dictionary = TableData.root(state).get("requests", {})
		var req := {"id": TableModule.new_id("req_", cmd, 0, null, reqs), "kind": "move", "map": String(m["id"]), "token": String(tok["id"]),
			"by": ctx.actor, "waypoints": _arrs(waypoints.value), "elevation": elev if is_finite(elev) else null, "cost_ft": cost,
			"path": _arrs(path), "at_ms": ctx.now_ms}
		return Result.success([{"type": TableModule.REQUEST_ADDED, "payload": {"request": req}}])
	return Result.success(move_specs(state, m, tok, plan, elev))


## The events for a planned move: the move itself, then whatever the party sees from the new spot.
static func move_specs(state: Dictionary, m: Dictionary, tok: Dictionary, plan: Dictionary, elev: float) -> Array:
	var path: Array = plan["path"]
	var end: Vector2 = plan["end"]
	var start := TableData.token_pos(tok)
	var facing := float(tok.get("facing", 90.0))
	if not path.is_empty():
		var before_last: Vector2 = path[path.size() - 2] if path.size() >= 2 else start
		var last: Vector2 = path.back()
		if last.distance_to(before_last) > 1e-4:
			facing = snappedf(rad_to_deg((last - before_last).angle()), 0.01)
	var from := {"x": start.x, "y": start.y, "elevation": float(tok.get("elevation", 0.0)), "moved_ft": float(tok.get("moved_ft", 0.0)), "facing": float(tok.get("facing", 90.0))}
	var to := {"x": end.x, "y": end.y, "elevation": elev if is_finite(elev) else float(tok.get("elevation", 0.0)),
		"moved_ft": snappedf(float(tok.get("moved_ft", 0.0)) + float(plan["cost_ft"]), 0.01), "facing": facing}
	var specs: Array = [{"type": MOVED, "payload": {"map": String(m["id"]), "id": String(tok["id"]), "from": from, "to": to,
		"path": _arrs(path), "cost_ft": float(plan["cost_ft"])}}]
	specs.append_array(TableModule.explored_growth(state, with_token(m, String(tok["id"]), to)))
	return specs


## `m` as it reads once token `id` has `patch` applied, for looking ahead (explored_growth). Copies only
## the token list and that token, not the whole map: a story map's hundreds of props stay shared.
static func with_token(m: Dictionary, id: String, patch: Dictionary) -> Dictionary:
	var copy := m.duplicate()
	var toks := (m.get("tokens", {}) as Dictionary).duplicate()
	var t := (toks.get(id, {}) as Dictionary).duplicate(true)
	TableModule._patch(t, patch)
	toks[id] = t
	copy["tokens"] = toks
	return copy


## The DM approved a requested move: plan it again from where the token is now, then move it.
static func approved_move(state: Dictionary, req: Dictionary) -> Result:
	var m := TableData.map_of(state, String(req.get("map", "")))
	var tok := TableData.item(m, "tokens", String(req.get("token", "")))
	if tok.is_empty():
		return Result.fail(&"gone", "That token isn't on the map any more.")
	var wps := _waypoints(req.get("waypoints", []))
	if not wps.ok:
		return wps
	var elev := float(req["elevation"]) if req.get("elevation") is float or req.get("elevation") is int else NAN
	var planned := TableMovement.plan(m, tok, wps.value, elev)
	if not planned.ok:
		return Result.fail(planned.code, "The move can't happen any more: %s" % planned.message)
	return Result.success(move_specs(state, m, tok, planned.value, elev))


## Moves a token to another map (a split party): payload {map, id, to_map, at: [x, y]}.
static func _handle_transfer(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"token.transfer")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "tokens", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var dest := TableData.map_of(state, String(cmd.payload.get("to_map", "")))
	if dest.is_empty() or String(dest["id"]) == String(m["id"]):
		return Result.fail(&"no_map", "Pick a different map to send the token to.")
	var tok: Dictionary = (it.value as Dictionary).duplicate(true)
	var p := TableModule.point(cmd.payload.get("at"))
	if not TableModule.on_map(dest, p):
		var b := TableGrid.bounds(dest)
		p = b.position + b.size * 0.5
	var snapped := TableGrid.snap(dest.get("grid", {}), p, TableData.footprint(String(tok.get("size", "medium"))))
	tok["x"] = snapped.x
	tok["y"] = snapped.y
	if TableData.items(dest, "tokens").has(String(tok["id"])):
		return Result.fail(&"exists", "A token with that id is already on the other map.")
	return Result.success([TableModule.removed(String(m["id"]), "tokens", it.value), TableModule.added(String(dest["id"]), "tokens", tok)])


## A new turn: everyone's movement used goes back to 0 (Phase 8 calls this at the start of each turn).
static func _handle_reset_moves(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"token.reset_moves")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var specs: Array = []
	var toks := TableData.items(m, "tokens")
	var ids := toks.keys()
	ids.sort()
	var only := String(cmd.payload.get("id", ""))
	for id: Variant in ids:
		if not only.is_empty() and String(id) != only:
			continue
		var spec := TableModule.changed(String(m["id"]), "tokens", toks[id], {"moved_ft": 0.0})
		if not spec.is_empty():
			specs.append(spec)
	if specs.is_empty():
		return Result.fail(&"no_change", "Nobody has moved yet this turn.")
	return Result.success(specs)


static func _waypoints(raw: Variant) -> Result:
	var out: Array[Vector2] = []
	if not (raw is Array) or (raw as Array).is_empty():
		return Result.fail(&"no_path", "Drag the token to where it should go.")
	if (raw as Array).size() > TableData.limit("path_points", 256):
		return Result.fail(&"path_too_long", "That path has too many stops. Try fewer waypoints.")
	for v: Variant in raw:
		var p := TableModule.point(v)
		if not is_finite(p.x):
			return Result.fail(&"bad_position", "That spot isn't on the map.")
		out.append(p)
	return Result.success(out)


static func _arrs(points: Array) -> Array:
	var out: Array = []
	for p: Vector2 in points:
		out.append([snappedf(p.x, 0.0001), snappedf(p.y, 0.0001)])
	return out


# ------------------------------------------------------------------------------------------------ events

static func _reduce_moved(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var map_id := String(e.payload.get("map", ""))
	var tok := TableData.item(TableModule._map_mut(state, map_id), "tokens", String(e.payload.get("id", "")))
	if tok.is_empty():
		return PackedStringArray()
	TableModule._patch(tok, e.payload.get("to", {}))
	return PackedStringArray(["table/maps/%s/tokens" % map_id])


static func _invert_moved(e: GameEvent) -> Array:
	var p := e.payload.duplicate(true)
	p["from"] = e.payload.get("to")
	p["to"] = e.payload.get("from")
	var back: Array = []
	var path: Array = e.payload.get("path", [])
	for i in range(path.size() - 2, -1, -1):
		back.append(path[i])
	var from: Dictionary = e.payload.get("from", {})
	back.append([from.get("x", 0.0), from.get("y", 0.0)])
	p["path"] = back
	return [{"type": MOVED, "payload": p}]


static func _guard_moved(state: Dictionary, e: GameEvent) -> Result:
	var tok := TableData.token(state, String(e.payload.get("map", "")), String(e.payload.get("id", "")))
	return Result.success() if not tok.is_empty() else Result.fail(&"gone", "that token has been removed since.")


static func _describe_moved(e: GameEvent) -> String:
	var ft := roundi(float(e.payload.get("cost_ft", 0.0)))
	return "Moved a token %d ft" % ft if ft > 0 else "Moved a token"
