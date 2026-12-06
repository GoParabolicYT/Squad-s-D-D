class_name TableInteriors
extends RefCounted
## The table's side of the interiors stream (docs/INTERIORS.md): loading the DM's interiors pack, the
## portals near a hero ("Go through"), what a token can pick up, drag, throw or help with (PropHandling),
## and walking routes round walls and furniture (NavGrid). Pure helpers over the state, so the table screen,
## any other screen built around the table, and the tests share one set of rules for what to offer.


## The DM's interiors pack folder on this PC ("" when there is none): the user-data copy first, then the
## development copy (InteriorPack.campaign_dir).
static func default_pack_dir() -> String:
	if not InteriorPack.has_campaign_pack():
		return ""
	return InteriorPack.campaign_dir()


## Loads every interior in `dir` as table commands through `send` (func(type, payload) -> Result, e.g.
## TableLink.request). Maps already on the table are skipped by the pack. `only` limits it to those interior
## ids (the "Places by day" dialog); empty loads them all. Value: {"sent", "refused", "maps"}.
static func load_pack(state: Dictionary, send: Callable, dir: String = "", only: Array = []) -> Result:
	var where := dir if not dir.is_empty() else default_pack_dir()
	if where.is_empty():
		return Result.fail(&"no_pack", "There's no interiors pack on this PC. Choose its folder (the one with index.json).")
	var r := InteriorPack.load_dir(where, only, TableData.maps(state))
	if not r.ok:
		return r
	var sent := 0
	var refused: Array[String] = []
	for c: Dictionary in r.value["commands"]:
		var done: Variant = send.call(StringName(c["type"]), c["payload"])
		if done is Result and not (done as Result).ok and (done as Result).code != &"no_change":
			refused.append("%s: %s" % [String(c["type"]), (done as Result).message])
		else:
			sent += 1
	return Result.success({"sent": sent, "refused": refused, "maps": r.value.get("maps", [])})


# ------------------------------------------------------------------------------------------------ portals

## The hero (seat id) a viewer plays, from their lobby view ("" for the DM, a spectator, or no lobby).
static func my_hero(lobby_view: Dictionary, is_dm: bool) -> String:
	if is_dm:
		return ""
	var you: Variant = lobby_view.get("you", {})
	return String((you as Dictionary).get("seat", "")) if you is Dictionary else ""


## Where a portal's end on `map_id` is (cells), from a portals_in() entry.
static func end_at(portal: Dictionary) -> Vector2:
	var end: Dictionary = portal.get(String(portal.get("side", "a")), {})
	return TableModule.point(end.get("at"))


## How far a token reaches to use a portal (squares, along the grid): about a square and a half, more for
## big creatures. The same rule as InteriorModule's "Walk up to the door first".
static func portal_reach(tok: Dictionary) -> float:
	return InteriorModule.REACH + float(TableData.footprint(String(tok.get("size", "medium"))) - 1) * 0.5


## The portals on this map that `tok` stands close enough to go through (nearest first).
static func portals_near(state: Dictionary, map_id: String, tok: Dictionary, is_dm: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if tok.is_empty():
		return out
	var at := TableData.token_pos(tok)
	var reach := portal_reach(tok)
	for p in InteriorModule.portals_in(state, map_id, is_dm):
		var d := end_at(p) - at
		if maxf(absf(d.x), absf(d.y)) <= reach + 0.01:
			p["distance"] = d.length()
			out.append(p)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["distance"]) < float(b["distance"]))
	return out


## The portal whose marker is under a board point (cells), "" when none.
static func portal_at(state: Dictionary, map_id: String, p: Vector2, is_dm: bool) -> String:
	var best := ""
	var best_d := 0.6
	for portal in InteriorModule.portals_in(state, map_id, is_dm):
		var d := end_at(portal).distance_to(p)
		if d < best_d:
			best_d = d
			best = String(portal.get("id", ""))
	return best


## A portal's name for buttons ("Go down the cellar stairs"): its own name, else its kind.
static func portal_label(portal: Dictionary) -> String:
	var nm := String(portal.get("name", ""))
	if not nm.is_empty():
		return nm
	var kind := String(portal.get("kind", "door"))
	return {"door": "the door", "stairs": "the stairs", "ladder": "the ladder", "trapdoor": "the trapdoor",
		"cave": "the cave mouth", "gate": "the gate"}.get(kind, "the way through")


## Where a portal leads, for its button ("to The Old Mill, cellar").
static func portal_destination(state: Dictionary, portal: Dictionary) -> String:
	var other := "b" if String(portal.get("side", "a")) == "a" else "a"
	var end: Dictionary = portal.get(other, {})
	var space := String(end.get("space", ""))
	if space == InteriorModule.OVERLAND or space.is_empty():
		return "outside"
	return InteriorModule.space_name(state, space)


## Sends the heroes through. `heroes` are hero (seat) ids; tokens without a hero can't use portals.
static func go_through(send: Callable, portal_id: String, heroes: Array) -> Result:
	if heroes.is_empty():
		return Result.fail(&"no_heroes", "Pick who goes through (a hero's mini).")
	var r: Variant = send.call(InteriorModule.USE, {"portal": portal_id, "heroes": heroes})
	return r if r is Result else Result.success()


# ------------------------------------------------------------------------------------------------ props

## What `tok` can do with the scenery right now: {"held": the prop it carries or {}, "reach": [prop records
## within reach, nearest first], "helping": "map/prop" it stands ready to help with or ""}.
static func handling(state: Dictionary, map: Dictionary, tok: Dictionary) -> Dictionary:
	var key := PropHandling.holder_key(tok)
	var held := PropHandling.held_by(state, key)
	var helping := String((InteriorModule.root(state).get("helping", {}) as Dictionary).get(key, ""))
	var near: Array[Dictionary] = []
	var props := TableData.items(map, PropModule.COLL)
	var ids := props.keys()
	ids.sort()
	for id: Variant in ids:
		var p: Dictionary = props[id]
		if PropHandling.can_reach(tok, p):
			var rec := p.duplicate()
			rec["gap"] = PropHandling.gap(p, TableData.token_pos(tok))
			near.append(rec)
	near.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["gap"]) < float(b["gap"]))
	return {"held": held, "reach": near, "helping": helping}


## A prop's name for buttons.
static func prop_label(rec: Dictionary) -> String:
	var nm := String(rec.get("label", ""))
	if nm.is_empty():
		nm = String(PropBuilder.def(String(rec.get("def", ""))).get("label", String(rec.get("def", "the prop"))))
	return nm.to_lower() if not nm.is_empty() else "the prop"


## The carried prop's record from a held entry (its shape varies; the prop record sits under "prop").
static func held_prop(held: Dictionary) -> Dictionary:
	if held.get("prop") is Dictionary:
		return held["prop"]
	return held


# ------------------------------------------------------------------------------------------------ walking

## A walking route for `tok` through the waypoints `wps` (cells): NavGrid finds each leg round walls,
## closed doors (opening unlocked ones on the way), solid props and other creatures, priced like
## TableMovement.plan. Value: {"waypoints": Array[Vector2] (every square), "doors": door ids to open first,
## "reached": bool}. Fails when there's no grid route (hex or gridless maps, or no way at all), so the
## caller can fall back to the straight line.
static func route(map: Dictionary, tok: Dictionary, wps: Array[Vector2], actor: String, is_dm: bool) -> Result:
	if wps.is_empty():
		return Result.fail(&"no_goal", "Pick where to go.")
	var out: Array[Vector2] = []
	var doors := PackedStringArray()
	var walker := tok.duplicate(true)
	var m := map
	var reached := true
	for goal in wps:
		var r := NavGrid.find(m, walker, goal, {"open_doors": true, "actor": actor, "dm": is_dm, "closest": true})
		if not r.ok:
			return r
		var leg: Dictionary = r.value
		for w: Vector2 in leg["waypoints"]:
			out.append(w)
		for d: String in leg.get("doors", PackedStringArray()):
			if not doors.has(d):
				doors.append(d)
				m = with_door_open(m, d)
		var end: Vector2 = leg["end"]
		walker["x"] = end.x
		walker["y"] = end.y
		reached = reached and bool(leg.get("reached", true))
	return Result.success({"waypoints": out, "doors": doors, "reached": reached})


## A copy of the map with one door standing open (to price a route that opens it on the way).
static func with_door_open(map: Dictionary, door_id: String) -> Dictionary:
	var w := TableData.item(map, "walls", door_id)
	if w.is_empty():
		return map
	var m := map.duplicate(true)
	var walls: Dictionary = TableData.items(m, "walls")
	var door: Dictionary = (w.get("door", {}) as Dictionary).duplicate() if w.get("door") is Dictionary else {}
	door["open"] = true
	(walls[door_id] as Dictionary)["door"] = door
	return m
