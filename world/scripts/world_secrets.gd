class_name WorldSecrets
extends RefCounted
## The DM's hidden world data (campaign/iknoxia_secrets.json, git-ignored): hidden places and story routes.
## Only schema-level keys are read: ids, positions or points, and the visibility flags (plus a place's name,
## which becomes a DM-only pin label). Nothing from the file is ever printed or logged.
##
## Visibility, the same for places and routes: an entry is hidden until it is revealed. Revealed means any
## of `"revealed": true`, `"hidden": false`, or a `visibility` / `vis` / `status` of "revealed", "public",
## "players", "all", "everyone", "known" or "discovered" (a `vis` may also be {"rule": ...}). Anything else,
## or no flag at all, is hidden. The DM view shows everything; a player view shows revealed entries only.
##
## Route points are reference-map pixels (1536 x 1024, y down), like place positions: `points` (or
## `points_px`, `path`, `polyline`, `waypoints`, `coords`, `line`) as [[x, y], ...], [{"x", "y"}, ...] or a flat
## [x, y, x, y, ...]; or stops by id (`place_ids`, `stops`, `via`, or `from` / `to`) that resolve to hidden
## places, public places or sites.

const FILE := "campaign/iknoxia_secrets.json"
const PATH := "res://" + FILE  ## the project's copy (a development checkout); see path()
const NO_FILE := "-"  ## read(NO_FILE) reads nothing: a player's screen never looks for the DM's file
const POINT_KEYS := ["points", "points_px", "path", "polyline", "waypoints", "coords", "line"]
const STOP_KEYS := ["place_ids", "stops", "via"]
const REVEALED_WORDS := ["revealed", "public", "players", "all", "everyone", "known", "discovered"]


## Where the DM's file is: in the user data folder first (exported builds carry no campaign/ folder), then
## the project's own copy; "" when there is none. Same rule as StoryOutline.path().
static func path() -> String:
	return campaign_path(FILE)


## A file under campaign/ by the same rule (user data first, then the project), or "".
static func campaign_path(rel: String) -> String:
	return CampaignFiles.find(rel.trim_prefix("campaign/"))


## The parsed file (`from`, or path() when empty), or {} when it is missing or malformed (quietly: a player's
## machine never has it).
static func read(from: String = "") -> Dictionary:
	if from == NO_FILE:
		return {}
	var file := from if not from.is_empty() else path()
	if file.is_empty() or not FileAccess.file_exists(file):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file)) != OK:
		return {}
	var doc: Variant = json.data
	return doc as Dictionary if doc is Dictionary else {}


static func is_revealed(d: Dictionary) -> bool:
	if d.has("revealed"):
		return _truthy(d["revealed"])
	if d.has("hidden"):
		return not _truthy(d["hidden"])
	for key: String in ["visibility", "vis", "status"]:
		if not d.has(key):
			continue
		var v: Variant = d[key]
		if v is Dictionary:
			v = (v as Dictionary).get("rule", "")
		if v is String and String(v).to_lower() in REVEALED_WORDS:
			return true
		return false
	return false


static func _truthy(v: Variant) -> bool:
	if v is bool:
		return v
	if v is String:
		return String(v).to_lower() in ["true", "yes", "1"]
	if v is int or v is float:
		return float(v) != 0.0
	return false


## Hidden places with a position: [{"id", "pos" (Vector2, px), "name", "revealed"}]. With `dm` false, only
## revealed ones.
static func places(doc: Dictionary, dm: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in doc.get("places", []):
		if not e is Dictionary:
			continue
		var d: Dictionary = e
		var p: Variant = _point(d.get("pos"))
		if p == null:
			continue
		var rev := is_revealed(d)
		if not dm and not rev:
			continue
		out.append({"id": String(d.get("id", "")), "pos": p, "name": String(d.get("name", "")), "revealed": rev})
	return out


## Routes with at least two points: [{"id", "px" (PackedVector2Array), "revealed"}]. With `dm` false, only
## revealed ones. `data` resolves stops given as public place or site ids.
static func routes(doc: Dictionary, data: WorldData, dm: bool) -> Array[Dictionary]:
	var lookup := {}
	for e: Variant in doc.get("places", []):
		if e is Dictionary:
			var p: Variant = _point((e as Dictionary).get("pos"))
			if p != null:
				lookup[String((e as Dictionary).get("id", ""))] = p
	var out: Array[Dictionary] = []
	for e: Variant in doc.get("routes", []):
		if not e is Dictionary:
			continue
		var d: Dictionary = e
		var rev := is_revealed(d)
		if not dm and not rev:
			continue
		var px := route_points(d, lookup, data)
		if px.size() >= 2:
			out.append({"id": String(d.get("id", "")), "px": px, "revealed": rev})
	return out


## The points of one route (pixels), from explicit points or from stops by id.
static func route_points(d: Dictionary, lookup: Dictionary, data: WorldData) -> PackedVector2Array:
	var out := PackedVector2Array()
	for key: String in POINT_KEYS:
		var v: Variant = d.get(key)
		if not v is Array:
			continue
		var arr: Array = v
		if arr.size() >= 4 and (arr[0] is float or arr[0] is int) and arr.size() % 2 == 0:
			for i: int in range(0, arr.size(), 2):
				if (arr[i] is float or arr[i] is int) and (arr[i + 1] is float or arr[i + 1] is int):
					out.append(Vector2(float(arr[i]), float(arr[i + 1])))
		else:
			for item: Variant in arr:
				var p: Variant = _resolve(item, lookup, data)
				if p != null:
					var q: Vector2 = p
					out.append(q)
		if out.size() >= 2:
			return out
		out.clear()
	var stops: Array = []
	for key: String in STOP_KEYS:
		var v: Variant = d.get(key)
		if v is Array:
			stops = v
			break
	if stops.is_empty() and d.has("from") and d.has("to"):
		stops = [d["from"], d["to"]]
	for s: Variant in stops:
		var p: Variant = _resolve(s, lookup, data)
		if p != null:
			var q: Vector2 = p
			out.append(q)
	return out


static func _resolve(item: Variant, lookup: Dictionary, data: WorldData) -> Variant:
	if item is String:
		var id := String(item)
		if lookup.has(id):
			return lookup[id]
		if data:
			var s := data.site(id)
			if not s.is_empty():
				return Vector2(float(s["x"]), float(s["z"])) / data.m_per_px
			var pl := data.place(id)
			if not pl.is_empty():
				return _point(pl.get("pos"))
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
		if d.has("pos"):
			return _point(d["pos"])
	if v is Vector2:
		return v
	return null


## Routes in world metres for the 3D world: [{"xs", "zs" (PackedFloat64Array), "revealed"}].
static func routes_in_metres(list: Array[Dictionary], data: WorldData) -> Array:
	var out: Array = []
	for r in list:
		var xs := PackedFloat64Array()
		var zs := PackedFloat64Array()
		for p: Vector2 in (r["px"] as PackedVector2Array):
			xs.append(float(p.x) * data.m_per_px)
			zs.append(float(p.y) * data.m_per_px)
		out.append({"xs": xs, "zs": zs, "revealed": bool(r["revealed"])})
	return out


# ------------------------------------------------------------------------------------------------ reveals at the table

## The DM's file with the table's reveals applied: entries whose id is in `revealed` ({"place": {id: ...},
## "route": {id: ...}}, as OverlandModule keeps them) count as revealed. Returns a copy.
static func with_reveals(doc: Dictionary, revealed: Dictionary) -> Dictionary:
	var out := doc.duplicate(true)
	for pair: Array in [["places", "place"], ["routes", "route"]]:
		var ids: Variant = revealed.get(String(pair[1]), {})
		if not (ids is Dictionary) or not (out.get(String(pair[0])) is Array):
			continue
		for e: Variant in (out[String(pair[0])] as Array):
			if e is Dictionary and (ids as Dictionary).has(String((e as Dictionary).get("id", ""))):
				(e as Dictionary)["revealed"] = true
	return out


## A secrets document a player's screen can draw, made from the drawable parts the host sent for revealed
## ids (OverlandModule's projection): places {"x_m", "z_m", "name"}, routes {"points": [[x_m, z_m], ...]}.
## Entries the host sent no position for are skipped.
static func from_reveals(revealed: Dictionary, data: WorldData) -> Dictionary:
	var places_out: Array = []
	var routes_out: Array = []
	var pl: Variant = revealed.get("place", {})
	if pl is Dictionary:
		for id: String in (pl as Dictionary):
			var d: Variant = (pl as Dictionary)[id]
			if d is Dictionary and (d as Dictionary).has("x_m") and (d as Dictionary).has("z_m"):
				var dd: Dictionary = d
				var entry := {"id": id, "name": String(dd.get("name", "")), "pos": [float(dd["x_m"]) / data.m_per_px, float(dd["z_m"]) / data.m_per_px], "revealed": true}
				if dd.get("site") is Dictionary:
					entry["site"] = (dd["site"] as Dictionary).duplicate(true)
				places_out.append(entry)
	var rt: Variant = revealed.get("route", {})
	if rt is Dictionary:
		for id: String in (rt as Dictionary):
			var d: Variant = (rt as Dictionary)[id]
			if not (d is Dictionary) or not ((d as Dictionary).get("points") is Array):
				continue
			var pts: Array = []
			for p: Variant in ((d as Dictionary)["points"] as Array):
				if p is Array and (p as Array).size() >= 2:
					pts.append([float((p as Array)[0]) / data.m_per_px, float((p as Array)[1]) / data.m_per_px])
			if pts.size() >= 2:
				routes_out.append({"id": id, "points": pts, "revealed": true})
	return {"places": places_out, "routes": routes_out}


## What the host may send players for each hidden place and route once it is revealed (OverlandModule's
## reveal table): {"place": {id: {"x_m", "z_m", "name", "site"?}}, "route": {id: {"points": [[x_m, z_m], ...]}}}
## ("site": the place's 3D site from campaign/iknoxia_props.json, WorldSites.campaign_specs). Built on the
## DM's machine from the campaign files; nothing is logged.
static func reveal_table(doc: Dictionary, data: WorldData) -> Dictionary:
	var places_out := {}
	var specs := WorldSites.campaign_specs(data)
	for d in places(doc, true):
		var p: Vector2 = d["pos"]
		var entry := {"x_m": float(p.x) * data.m_per_px, "z_m": float(p.y) * data.m_per_px, "name": String(d["name"])}
		if specs.has(String(d["id"])):
			entry["site"] = specs[String(d["id"])]
		places_out[String(d["id"])] = entry
	var routes_out := {}
	for r in routes(doc, data, true):
		var pts: Array = []
		for p: Vector2 in (r["px"] as PackedVector2Array):
			pts.append([float(p.x) * data.m_per_px, float(p.y) * data.m_per_px])
		routes_out[String(r["id"])] = {"points": pts}
	return {"place": places_out, "route": routes_out}
