class_name WallModule
extends RefCounted
## Walls, doors, lights and difficult terrain as gameplay data (Phase 7.4). Registered by TableModule.
##
## A wall: {id, a: [x, y], b: [x, y] (cells), kind, move, sight, light (does it block each?),
##          door: {open, locked} (doors and secret doors), blocks_from: "left"|"right" (one-way),
##          revealed_to: [actor, ...] (secret doors the DM has revealed to those players)}
## Kinds and what they block by default (each flag can be overridden per wall):
##   wall (all) · window (movement only) · door (all while closed) · secret (a door that looks like a
##   wall to players until revealed) · one_way (sight and light from one side) · invisible (movement only)
##   · curtain (sight and light only)
## A light: {id, x, y, bright, dim (ft), color, enabled, darkness (magical darkness of radius dim)}
## Terrain: {id, poly: [[x, y], ...], cost (2 = difficult terrain), label, kind ("" or "tall_grass": drawn as
##   swaying grass), obscure ("" | "light" | "heavy"), heavy_for (sizes heavily obscured in it, e.g. tiny, small),
##   hides ("heavy": only heavily obscured creatures go unseen, the rules as written; "all": any creature in it
##   is unseen by players until spotted or next to them, the DM's ambush ruling)}

const CREATE := &"table.wall.create"
const UPDATE := &"table.wall.update"
const DELETE := &"table.wall.delete"
const DOOR_TOGGLE := &"table.door.toggle"
const DOOR_LOCK := &"table.door.lock"
const DOOR_REQUEST := &"table.door.request"
const SECRET_REVEAL := &"table.secret.reveal"
const LIGHT_CREATE := &"table.light.create"
const LIGHT_UPDATE := &"table.light.update"
const LIGHT_DELETE := &"table.light.delete"
const TERRAIN_CREATE := &"table.terrain.create"
const TERRAIN_DELETE := &"table.terrain.delete"

const KINDS := {
	"wall": {"move": true, "sight": true, "light": true},
	"window": {"move": true, "sight": false, "light": false},
	"door": {"move": true, "sight": true, "light": true},
	"secret": {"move": true, "sight": true, "light": true},
	"one_way": {"move": true, "sight": true, "light": true},
	"invisible": {"move": true, "sight": false, "light": false},
	"curtain": {"move": false, "sight": true, "light": true},
}


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(UPDATE, _handle_update)
	reg.command(DELETE, _handle_delete)
	reg.command(DOOR_TOGGLE, _handle_door_toggle)
	reg.command(DOOR_LOCK, _handle_door_lock)
	reg.command(DOOR_REQUEST, _handle_door_request)
	reg.command(SECRET_REVEAL, _handle_secret_reveal)
	reg.command(LIGHT_CREATE, _handle_light_create)
	reg.command(LIGHT_UPDATE, _handle_light_update)
	reg.command(LIGHT_DELETE, _handle_simple_delete.bind("lights"))
	reg.command(TERRAIN_CREATE, _handle_terrain_create)
	reg.command(TERRAIN_DELETE, _handle_simple_delete.bind("terrain"))


static func is_door(w: Dictionary) -> bool:
	return w.get("door") is Dictionary


## Does `actor` know this is a door? (Everyone but players who haven't found a secret door.)
static func known_door(w: Dictionary, actor: String, is_dm: bool) -> bool:
	if not is_door(w):
		return false
	if String(w.get("kind", "")) != "secret" or is_dm:
		return true
	return actor in (w.get("revealed_to", []) as Array) or "*" in (w.get("revealed_to", []) as Array)


## How a wall looks to a player: an unfound secret door is sent as a plain wall (the spoiler firewall
## sends this projection, so the door data never reaches them).
static func projected_for(w: Dictionary, actor: String) -> Dictionary:
	if String(w.get("kind", "")) != "secret" or known_door(w, actor, false):
		return w
	return {"id": w["id"], "a": w["a"], "b": w["b"], "kind": "wall", "move": true, "sight": true, "light": true}


static func sanitize(raw: Dictionary, id: String, map: Dictionary) -> Result:
	var a := TableModule.point(raw.get("a"))
	var b := TableModule.point(raw.get("b"))
	if not TableModule.on_map(map, a, 1.0) or not TableModule.on_map(map, b, 1.0):
		return Result.fail(&"off_map", "Walls have to be on the map.")
	if a.distance_to(b) < 0.05:
		return Result.fail(&"too_short", "That wall is too short. Drag a little further.")
	var kind := String(raw.get("kind", "wall"))
	if not KINDS.has(kind):
		return Result.fail(&"bad_kind", "Walls can be: %s." % ", ".join(PackedStringArray(KINDS.keys())))
	var flags: Dictionary = KINDS[kind]
	var w := {"id": id, "a": [snappedf(a.x, 0.0001), snappedf(a.y, 0.0001)], "b": [snappedf(b.x, 0.0001), snappedf(b.y, 0.0001)], "kind": kind}
	for f: String in ["move", "sight", "light"]:
		w[f] = bool(raw.get(f, flags[f]))
	if kind == "door" or kind == "secret":
		var d: Dictionary = raw.get("door", {}) if raw.get("door") is Dictionary else {}
		w["door"] = {"open": bool(d.get("open", false)), "locked": bool(d.get("locked", false))}
	if kind == "secret":
		var rev: Array = []
		if raw.get("revealed_to") is Array:
			for r: Variant in raw["revealed_to"]:
				rev.append(TableModule.text(r, 64))
		w["revealed_to"] = rev
	if kind == "one_way":
		w["blocks_from"] = "right" if String(raw.get("blocks_from", "left")) == "right" else "left"
	if raw.has("height"):
		w["height"] = TableModule.number(raw.get("height"), 10.0, 0.5, 200.0)
	return Result.success(w)


# ------------------------------------------------------------------------------------------------ walls

## payload {map, walls: [{a, b, kind, ...}, ...]} (or a single {a, b, kind} as "wall").
static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"wall.create")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var raws: Array = cmd.payload.get("walls", [cmd.payload.get("wall", {})]) if cmd.payload.get("walls", []) is Array else []
	if raws.is_empty() or raws.size() > TableData.limit("walls_per_command", 256):
		return Result.fail(&"bad_walls", "Draw between 1 and %d walls at a time." % TableData.limit("walls_per_command", 256))
	var taken := TableData.items(m, "walls").duplicate()
	var specs: Array = []
	for i in raws.size():
		var raw: Dictionary = raws[i] if raws[i] is Dictionary else {}
		var id := TableModule.new_id("walls", cmd, i, raw.get("id"), taken)
		var clean := sanitize(raw, id, m)
		if not clean.ok:
			return clean
		taken[id] = true
		specs.append(TableModule.added(String(m["id"]), "walls", clean.value))
	return Result.success(specs)


static func _handle_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"wall.update")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "walls", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var w: Dictionary = it.value
	var patch: Dictionary = cmd.payload.get("patch", {}) if cmd.payload.get("patch") is Dictionary else {}
	var merged := w.duplicate(true)
	if patch.has("kind") and String(patch["kind"]) != String(w.get("kind", "")):
		for f: String in ["move", "sight", "light", "door", "revealed_to", "blocks_from"]:
			merged.erase(f)
	merged.merge(patch, true)
	var clean := sanitize(merged, String(w["id"]), m)
	if not clean.ok:
		return clean
	var after := {}
	var cw: Dictionary = clean.value
	for k: String in cw:
		after[k] = cw[k]
	for k: String in w:
		if not cw.has(k):
			after[k] = null
	var spec := TableModule.changed(String(m["id"]), "walls", w, after)
	if spec.is_empty():
		return Result.fail(&"no_change", "Nothing about the wall would change.")
	return Result.success(_with_growth(state, m, [spec]))


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"wall.delete")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var ids: Array = cmd.payload.get("ids", [cmd.payload.get("id", "")]) if cmd.payload.get("ids", []) is Array else []
	var specs: Array = []
	for id: Variant in ids:
		var it := TableModule.item_or_fail(m, "walls", String(id))
		if not it.ok:
			return it
		specs.append(TableModule.removed(String(m["id"]), "walls", it.value))
	if specs.is_empty():
		return Result.fail(&"nothing", "Pick the walls to remove.")
	return Result.success(_with_growth(state, m, specs))


# ------------------------------------------------------------------------------------------------ doors

static func _door(state: Dictionary, cmd: Command) -> Result:
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "walls", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	if not is_door(it.value):
		return Result.fail(&"not_a_door", "That's a wall, not a door.")
	return Result.success([m, it.value])


static func _handle_door_toggle(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var got := _door(state, cmd)
	if not got.ok:
		return got
	var m: Dictionary = got.value[0]
	var w: Dictionary = got.value[1]
	if not known_door(w, ctx.actor, ctx.is_dm()):
		return Result.fail(&"not_a_door", "That's a wall, not a door.")
	var ok := TablePermissions.check(state, ctx, &"door.toggle", w)
	if not ok.ok:
		return ok
	var door: Dictionary = (w["door"] as Dictionary).duplicate()
	if bool(door.get("locked", false)) and not ctx.is_dm():
		return Result.fail(&"locked", "It's locked. Use \"Ask to open\" and the DM will decide.")
	var want := bool(cmd.payload.get("open", not bool(door.get("open", false))))
	if want == bool(door.get("open", false)):
		return Result.fail(&"no_change", "The door is already %s." % ("open" if want else "closed"))
	door["open"] = want
	return Result.success(_with_growth(state, m, [TableModule.changed(String(m["id"]), "walls", w, {"door": door})]))


static func _handle_door_lock(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"door.lock")
	if not ok.ok:
		return ok
	var got := _door(state, cmd)
	if not got.ok:
		return got
	var m: Dictionary = got.value[0]
	var w: Dictionary = got.value[1]
	var door: Dictionary = (w["door"] as Dictionary).duplicate()
	var want := bool(cmd.payload.get("locked", not bool(door.get("locked", false))))
	if want == bool(door.get("locked", false)):
		return Result.fail(&"no_change", "The door is already %s." % ("locked" if want else "unlocked"))
	door["locked"] = want
	if want:
		door["open"] = false
	return Result.success(_with_growth(state, m, [TableModule.changed(String(m["id"]), "walls", w, {"door": door})]))


## A player asks to open a locked door; the DM answers with table.request.answer.
static func _handle_door_request(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var got := _door(state, cmd)
	if not got.ok:
		return got
	var m: Dictionary = got.value[0]
	var w: Dictionary = got.value[1]
	if not known_door(w, ctx.actor, ctx.is_dm()):
		return Result.fail(&"not_a_door", "That's a wall, not a door.")
	var ok := TablePermissions.check(state, ctx, &"door.request", w)
	if not ok.ok:
		return ok
	var reqs: Dictionary = TableData.root(state).get("requests", {})
	for rid: String in reqs:
		var r: Dictionary = reqs[rid]
		if String(r.get("kind", "")) == "door" and String(r.get("wall", "")) == String(w["id"]):
			return Result.fail(&"already_asked", "Someone already asked the DM to open that door.")
	var req := {"id": TableModule.new_id("req_", cmd, 0, null, reqs), "kind": "door", "map": String(m["id"]), "wall": String(w["id"]), "by": ctx.actor, "at_ms": ctx.now_ms}
	return Result.success([{"type": TableModule.REQUEST_ADDED, "payload": {"request": req}}])


## The DM said yes to a door request: unlock it and open it.
static func approved_door(state: Dictionary, req: Dictionary) -> Result:
	var m := TableData.map_of(state, String(req.get("map", "")))
	var w := TableData.item(m, "walls", String(req.get("wall", "")))
	if w.is_empty() or not is_door(w):
		return Result.fail(&"gone", "That door isn't there any more.")
	var spec := TableModule.changed(String(m["id"]), "walls", w, {"door": {"open": true, "locked": false}})
	return Result.success(_with_growth(state, m, [spec] if not spec.is_empty() else []))


## The DM reveals a secret door to players: payload {map, id, actors: [...]} ("*" = everyone).
static func _handle_secret_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"secret.reveal")
	if not ok.ok:
		return ok
	var got := _door(state, cmd)
	if not got.ok:
		return got
	var m: Dictionary = got.value[0]
	var w: Dictionary = got.value[1]
	if String(w.get("kind", "")) != "secret":
		return Result.fail(&"not_secret", "That door isn't secret.")
	var rev: Array = (w.get("revealed_to", []) as Array).duplicate()
	var who: Array = cmd.payload.get("actors", ["*"]) if cmd.payload.get("actors", ["*"]) is Array else ["*"]
	for a: Variant in who:
		var s := TableModule.text(a, 64)
		if not s.is_empty() and not (s in rev):
			rev.append(s)
	rev.sort()
	var spec := TableModule.changed(String(m["id"]), "walls", w, {"revealed_to": rev})
	if spec.is_empty():
		return Result.fail(&"no_change", "They already know about that door.")
	return Result.success([spec])


# ------------------------------------------------------------------------------------------------ lights, terrain

static func _sanitize_light(raw: Dictionary, id: String, map: Dictionary) -> Result:
	var p := TableModule.point(raw.get("at", [raw.get("x"), raw.get("y")]))
	if not TableModule.on_map(map, p, 1.0):
		return Result.fail(&"off_map", "Put the light on the map.")
	var preset := TableData.light_preset(String(raw.get("preset", "")))
	var dim := TableModule.number(raw.get("dim", preset.get("dim", 40)), 40.0, 0.0, 1000.0)
	if dim <= 0.0:
		return Result.fail(&"bad_light", "A light needs a range of at least 1 ft.")
	return Result.success({"id": id, "x": p.x, "y": p.y, "dim": dim,
		"bright": minf(TableModule.number(raw.get("bright", preset.get("bright", dim * 0.5)), dim * 0.5, 0.0, 1000.0), dim),
		"color": TableModule.text(raw.get("color", preset.get("color", "")), 16, String(TableData.vision_rules().get("default_light_color", "ffb46b"))),
		"enabled": bool(raw.get("enabled", true)), "darkness": bool(raw.get("darkness", false)), "label": TableModule.text(raw.get("label"), 64),
		"height": TableModule.number(raw.get("height"), 6.0, 0.0, 200.0)})


static func _handle_light_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"light.create")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var raw: Dictionary = cmd.payload.get("light", {}) if cmd.payload.get("light") is Dictionary else {}
	var clean := _sanitize_light(raw, TableModule.new_id("lights", cmd, 0, raw.get("id"), TableData.items(m, "lights")), m)
	if not clean.ok:
		return clean
	return Result.success(_with_growth(state, m, [TableModule.added(String(m["id"]), "lights", clean.value)]))


static func _handle_light_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"light.update")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, "lights", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var merged := (it.value as Dictionary).duplicate(true)
	merged.merge(cmd.payload.get("patch", {}) if cmd.payload.get("patch") is Dictionary else {}, true)
	var clean := _sanitize_light(merged, String(merged["id"]), m)
	if not clean.ok:
		return clean
	var spec := TableModule.changed(String(m["id"]), "lights", it.value, clean.value)
	if spec.is_empty():
		return Result.fail(&"no_change", "Nothing about the light would change.")
	return Result.success(_with_growth(state, m, [spec]))


static func _handle_terrain_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"terrain.create")
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var poly: Array = []
	var raw: Variant = cmd.payload.get("poly", [])
	if raw is Array:
		for v: Variant in raw:
			var p := TableModule.point(v)
			if not TableModule.on_map(m, p, 1.0):
				return Result.fail(&"off_map", "Keep the area on the map.")
			poly.append([p.x, p.y])
	if poly.size() < 3:
		return Result.fail(&"bad_area", "Outline the difficult terrain with at least 3 points.")
	var kind := TableModule.text(cmd.payload.get("kind"), 32)
	var preset: Dictionary = TERRAIN_KINDS.get(kind, {})
	var item := {"id": TableModule.new_id("terrain", cmd, 0, cmd.payload.get("id"), TableData.items(m, "terrain")), "poly": poly,
		"cost": TableModule.number(cmd.payload.get("cost"), float(preset.get("cost", 2.0)), 1.0, 10.0),
		"label": TableModule.text(cmd.payload.get("label"), 64, String(preset.get("label", "Difficult terrain")))}
	if not kind.is_empty():
		item["kind"] = kind
	# the interiors pack's spelling: "obscured" (light | heavy) and "obscured_small" (how Small and Tiny
	# creatures are obscured in it); kept as given, and read into obscure / heavy_for
	var obscure := String(cmd.payload.get("obscure", cmd.payload.get("obscured", preset.get("obscure", ""))))
	for k: String in ["obscured", "obscured_small"]:
		if String(cmd.payload.get(k, "")) in ["light", "heavy"]:
			item[k] = String(cmd.payload[k])
	if obscure in ["light", "heavy"]:
		item["obscure"] = obscure
		var heavy: Array = []
		var raw_heavy: Variant = cmd.payload.get("heavy_for", preset.get("heavy_for", []))
		if cmd.payload.has("obscured_small") and not cmd.payload.has("heavy_for"):
			raw_heavy = ["tiny", "small"] if String(cmd.payload["obscured_small"]) == "heavy" else []
		if raw_heavy is Array:
			for sz: Variant in raw_heavy:
				if TableData.sizes().has(String(sz)) and not heavy.has(String(sz)):
					heavy.append(String(sz))
		item["heavy_for"] = heavy
		var hides := String(cmd.payload.get("hides", preset.get("hides", "heavy")))
		item["hides"] = hides if hides in ["heavy", "all"] else "heavy"
	return Result.success([TableModule.added(String(m["id"]), "terrain", item)])


## Terrain presets: what a "kind" brings unless the command says otherwise.
const TERRAIN_KINDS := {
	"tall_grass": {"label": "Tall grass", "cost": 2.0, "obscure": "light", "heavy_for": ["tiny", "small"], "hides": "all"},
	"undergrowth": {"label": "Undergrowth", "cost": 2.0, "obscure": "light", "heavy_for": ["tiny"], "hides": "heavy"},
	"fog": {"label": "Fog", "cost": 1.0, "obscure": "heavy", "heavy_for": [], "hides": "heavy"},
	# ground and water kinds (EnvGround draws them on outdoor maps): water is swum (each foot costs 2), mud,
	# ditches and rubble are difficult, paths and roads cost nothing extra
	"river": {"label": "River", "cost": 2.0},
	"stream": {"label": "Stream", "cost": 2.0},
	"pond": {"label": "Pond", "cost": 2.0},
	"mud": {"label": "Mud", "cost": 2.0},
	"ditch": {"label": "Ditch", "cost": 2.0},
	"rubble": {"label": "Rubble", "cost": 2.0},
	"path": {"label": "Path", "cost": 1.0},
	"road": {"label": "Road", "cost": 1.0},
}


static func _handle_simple_delete(state: Dictionary, cmd: Command, ctx: CommandContext, coll: String) -> Result:
	var ok := TablePermissions.check(state, ctx, StringName(coll + ".delete"))
	if not ok.ok:
		return ok
	var found := TableModule.map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, coll, String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	return Result.success(_with_growth(state, m, [TableModule.removed(String(m["id"]), coll, it.value)]))


## Adds what players newly see once these wall/light changes apply (a door swinging open reveals a room).
static func _with_growth(state: Dictionary, m: Dictionary, specs: Array) -> Array:
	var copy := m.duplicate(true)
	for s: Dictionary in specs:
		var p: Dictionary = s["payload"]
		var coll := String(p.get("coll", ""))
		var items: Dictionary = copy.get_or_add(coll, {})
		var type := StringName(s["type"])
		if type == TableModule.ITEM_ADDED:
			items[String((p["item"] as Dictionary)["id"])] = p["item"]
		elif type == TableModule.ITEM_REMOVED:
			items.erase(String((p["item"] as Dictionary)["id"]))
		elif type == TableModule.ITEM_CHANGED and items.has(String(p["id"])):
			TableModule._patch(items[String(p["id"])], p["after"])
	var out := specs.duplicate()
	out.append_array(TableModule.explored_growth(state, copy))
	return out
