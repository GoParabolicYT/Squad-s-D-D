class_name OverlandSecrets
extends RefCounted
## The host's side of the DM's hidden world file (campaign/iknoxia_secrets.json, found by CampaignFiles: the
## DM pack in user data first, then a development copy). It never goes to players: from it the host takes
##  - what players may draw once something is revealed (OverlandModule's reveal table), and
##  - which places and routes the party already knows (`"known_to_party": true`), revealed to players once, as
##    an undoable DM action, the first time the table is hosted (reveal_known_once).
## Only ids, positions, points, names and the known flag are read. Nothing from the file is printed or logged.
## (world/scripts/world_secrets.gd reads the same file for the 3D world; route stops by site id need it.)

const FILE := "iknoxia_secrets.json"
const POINT_KEYS := ["points", "points_px", "path", "polyline", "waypoints", "coords", "line"]
const STOP_KEYS := ["place_ids", "stops", "via"]
const MAX_KNOWN := 2000


## The parsed file, or {} when there is none (a player's PC never has one) or it isn't a JSON object.
static func read() -> Dictionary:
	var file := CampaignFiles.find(FILE)
	if file.is_empty():
		return {}
	var r := JsonUtil.read_file(file)
	return r.value as Dictionary if r.ok and r.value is Dictionary else {}


static func is_known(d: Dictionary) -> bool:
	var v: Variant = d.get("known_to_party", false)
	if v is bool:
		return v
	if v is String:
		return String(v).to_lower() in ["true", "yes", "1"]
	if v is int or v is float:
		return float(v) != 0.0
	return false


## The ids the party already knows: {"place": [ids], "route": [ids]}.
static func known(doc: Dictionary) -> Dictionary:
	var out := {"place": [], "route": []}
	for pair: Array in [["places", "place"], ["routes", "route"]]:
		var list: Variant = doc.get(String(pair[0]), [])
		if not (list is Array):
			continue
		for e: Variant in (list as Array):
			if e is Dictionary and is_known(e as Dictionary):
				var id := String((e as Dictionary).get("id", ""))
				if not id.is_empty() and (out[pair[1]] as Array).size() < MAX_KNOWN:
					(out[pair[1]] as Array).append(id)
	return out


## What players may draw of each hidden place and route once revealed: {"place": {id: {"x_m", "z_m", "name"}},
## "route": {id: {"points": [[x_m, z_m], ...]}}} (positions in the file are reference-map pixels).
static func reveal_table(doc: Dictionary) -> Dictionary:
	var per := OverlandPlaces.m_per_px()
	var px := {}
	var places_out := {}
	for e: Variant in _list(doc, "places"):
		var d: Dictionary = e
		var p: Variant = _point(d.get("pos"))
		var id := String(d.get("id", ""))
		if p == null or id.is_empty():
			continue
		var at: Vector2 = p
		px[id] = at
		places_out[id] = {"x_m": at.x * per, "z_m": at.y * per, "name": String(d.get("name", ""))}
	var routes_out := {}
	for e: Variant in _list(doc, "routes"):
		var d: Dictionary = e
		var id := String(d.get("id", ""))
		var pts := _route_px(d, px)
		if id.is_empty() or pts.size() < 2:
			continue
		var out: Array = []
		for q: Vector2 in pts:
			out.append([q.x * per, q.y * per])
		routes_out[id] = {"points": out}
	return {"place": places_out, "route": routes_out}


## The host's first look at the file when a table is hosted: hands OverlandModule the reveal table and, the
## first time only (state "overland/known_done"), reveals what the party already knows, as the DM. Returns the
## dispatch's result, or success(null) when there was nothing to do.
static func host_setup(store: StateStore, doc: Dictionary = {}, actor: String = "dm") -> Result:
	var file := doc if not doc.is_empty() else read()
	if file.is_empty():
		return Result.success(null)
	var table := reveal_table(file)
	var merged := OverlandModule.reveal_table.duplicate(true)
	for kind: String in OverlandModule.SECRET_KINDS:
		var mine: Dictionary = merged.get_or_add(kind, {})
		mine.merge(table.get(kind, {}) as Dictionary, false)
	OverlandModule.set_reveal_table(merged)
	return reveal_known_once(store, file, actor)


## Reveals the file's known places and routes to players once per table (an ordinary, undoable DM action).
static func reveal_known_once(store: StateStore, doc: Dictionary, actor: String = "dm") -> Result:
	if store == null or not store.registry.has_command(OverlandModule.REVEAL_KNOWN) or OverlandModule.known_done(store.state):
		return Result.success(null)
	var ids := known(doc)
	if (ids["place"] as Array).is_empty() and (ids["route"] as Array).is_empty():
		return Result.success(null)
	var ctx := CommandContext.new(actor, CommandContext.DM, int(Time.get_unix_time_from_system() * 1000.0))
	var r := store.dispatch(Command.create(OverlandModule.REVEAL_KNOWN, ids, actor), ctx)
	return r if r.ok or r.code != &"no_change" else Result.success(null)


static func _list(doc: Dictionary, key: String) -> Array:
	var out: Array = []
	var raw: Variant = doc.get(key, [])
	if raw is Array:
		for e: Variant in (raw as Array):
			if e is Dictionary:
				out.append(e)
	return out


static func _route_px(d: Dictionary, places_px: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for key: String in POINT_KEYS:
		var v: Variant = d.get(key)
		if not (v is Array):
			continue
		var arr: Array = v
		if arr.size() >= 4 and (arr[0] is float or arr[0] is int) and arr.size() % 2 == 0:
			for i: int in range(0, arr.size(), 2):
				if (arr[i] is float or arr[i] is int) and (arr[i + 1] is float or arr[i + 1] is int):
					out.append(Vector2(float(arr[i]), float(arr[i + 1])))
		else:
			for item: Variant in arr:
				var p: Variant = _stop(item, places_px)
				if p != null:
					var q: Vector2 = p
					out.append(q)
		if out.size() >= 2:
			return out
		out.clear()
	var stops: Array = []
	for key: String in STOP_KEYS:
		if d.get(key) is Array:
			stops = d[key]
			break
	if stops.is_empty() and d.has("from") and d.has("to"):
		stops = [d["from"], d["to"]]
	for s: Variant in stops:
		var p: Variant = _stop(s, places_px)
		if p != null:
			var q: Vector2 = p
			out.append(q)
	return out


static func _stop(item: Variant, places_px: Dictionary) -> Variant:
	if item is String:
		if places_px.has(String(item)):
			return places_px[String(item)]
		var pub := OverlandPlaces.place(String(item))
		if not pub.is_empty():
			return Vector2(float(pub["x_m"]), float(pub["z_m"])) / OverlandPlaces.m_per_px()
		return null
	return _point(item)


static func _point(v: Variant) -> Variant:
	if v is Array and (v as Array).size() >= 2:
		var a: Array = v
		if (a[0] is float or a[0] is int) and (a[1] is float or a[1] is int):
			return Vector2(float(a[0]), float(a[1]))
	if v is Dictionary:
		var d: Dictionary = v
		if d.has("x") and d.has("y"):
			return Vector2(float(d["x"]), float(d["y"]))
	return null
