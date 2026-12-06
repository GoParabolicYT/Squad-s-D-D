class_name InteriorPack
extends RefCounted
## A campaign's interiors in one go: an index.json beside its "<interior>__<floor>.scene.json" files (for
## example the DM's campaign/interiors folder). Loading it gives ordinary commands, so everything is
## checked, synced and undoable like the DM building it by hand:
## - each floor becomes a table map (TableSceneIO, map id = the file name without ".scene.json"), built
##   without switching anyone's screen to it;
## - each map is marked as an interior (interiors.space.set) with its building's name and kind;
## - each door, stair, ladder, trapdoor and cave mouth becomes a portal (interiors.portal.set).
## Maps already on the table are not built again (their portals are still set), so loading twice is safe.
##
## index.json: {"interiors": [{"id", "name", "kind", "place_id", "ambience"?, "music"?,
##   "maps": [{"floor", "file", "ambience"?, "music"?, "emitters"?: [{"at", "sound", "radius", "label"}]}],
##   "portals": [{"id", "kind", "name"?, "note"?, "from": {"map", "at"}, "to": {"map" | "overland", "at", "place_id"},
##   "locked", "hidden"}]}]}
## A portal listed in both directions (cellar steps down, and back up) becomes two one-way portals, each
## arriving where the other leaves. A portal's "to" may be another place's map (the tavern's front door onto
## the village street map): list that link once, on either place; it works both ways.

const INDEX := "index.json"
const SCENE_SUFFIX := ".scene.json"
const CAMPAIGN_REL := "interiors/" + INDEX


## The DM's interiors folder on this PC: the DM pack's copy in the user folder first, then the development
## copy (CampaignFiles). The installer never ships campaign/, so players' PCs have neither.
static func campaign_dir() -> String:
	return CampaignFiles.path(CAMPAIGN_REL).get_base_dir()


## Is there an interiors pack on this PC?
static func has_campaign_pack() -> bool:
	return CampaignFiles.exists(CAMPAIGN_REL)


## Reads `dir`/index.json. Value: {"index", "commands", "maps": [map ids], "interiors": [ids], "notes": [..]}.
## `only` limits it to some interior ids; `existing` is the table's maps (TableData.maps(state)).
static func load_dir(dir: String, only: Array = [], existing: Dictionary = {}) -> Result:
	var r := JsonUtil.read_file(dir.path_join(INDEX))
	if not r.ok or not (r.value is Dictionary):
		return Result.fail(&"unreadable", "Lantern couldn't read the interiors list (%s)." % INDEX)
	return commands_for(r.value, dir, only, existing)


static func commands_for(index: Dictionary, dir: String, only: Array = [], existing: Dictionary = {}) -> Result:
	var out: Array[Dictionary] = []
	var maps: Array[String] = []
	var ids: Array[String] = []
	var notes: Array[String] = []
	var interiors: Array = index.get("interiors", []) if index.get("interiors") is Array else []
	for v: Variant in interiors:
		if not (v is Dictionary):
			continue
		var it: Dictionary = v
		var iid := String(it.get("id", ""))
		if iid.is_empty() or (not only.is_empty() and not iid in only):
			continue
		ids.append(iid)
		var floors: Array = it.get("maps", []) if it.get("maps") is Array else []
		for f: Variant in floors:
			if not (f is Dictionary):
				continue
			var file := String((f as Dictionary).get("file", ""))
			var mid := map_id_for(file)
			if mid.is_empty():
				notes.append("%s: a floor has no scene file" % iid)
				continue
			maps.append(mid)
			if not existing.has(mid):
				var loaded := TableSceneIO.load_file(dir.path_join(file), mid)
				if not loaded.ok:
					return Result.fail(loaded.code, "%s (%s)" % [loaded.message, file])
				for c: Dictionary in loaded.value["commands"]:
					if StringName(c["type"]) == TableModule.MAP_CREATE:
						(c["payload"] as Dictionary)["activate"] = false  # build it quietly; the portals bring people in
					out.append(c)
			var shown := _shown(it)
			var tags: Array = [String(it.get("kind", "interior")), iid]
			var more: Array = shown.get("art_tags", []) if shown.get("art_tags") is Array else []
			for t: Variant in more:
				if not String(t) in tags:
					tags.append(String(t))
			out.append({"type": InteriorModule.SPACE_SET, "payload": {"map": mid, "name": _floor_name(it, f as Dictionary),
				"kind": String(it.get("kind", "interior")), "place": String(it.get("place_id", "")),
				"subtitle": String(shown.get("subtitle", it.get("subtitle", ""))), "art_tags": tags,
				"tips": shown.get("tips", []) if shown.get("tips") is Array else [],
				"ambience": String((f as Dictionary).get("ambience", it.get("ambience", ""))),
				"music": String((f as Dictionary).get("music", it.get("music", ""))),
				"emitters": (f as Dictionary).get("emitters", []) if (f as Dictionary).get("emitters") is Array else []}})
	# Portals: every portal of the places loaded now. A door into another place's map (the tavern's front door
	# onto the village street) leads "outside" while that map isn't on the table, and another place's portal
	# that links into the maps loaded now is set again, so loading the village after the tavern joins them up.
	var here := {}
	for m: Variant in existing:
		here[String(m)] = true
	var fresh := {}
	for m in maps:
		here[m] = true
		fresh[m] = true
	for v: Variant in interiors:
		if not (v is Dictionary):
			continue
		var it2: Dictionary = v
		var loading := String(it2.get("id", "")) in ids
		var ports: Array = it2.get("portals", []) if it2.get("portals") is Array else []
		for p: Variant in ports:
			if not (p is Dictionary):
				continue
			if not loading:
				var a := _end_map(p, "from")
				var b := _end_map(p, "to")
				if not (fresh.has(a) or fresh.has(b)) or not (_on_table(a, here) and _on_table(b, here)):
					continue
			out.append({"type": InteriorModule.PORTAL_SET, "payload": {"portal": portal_for(String(it2["id"]), p, ports, here)}})
	return Result.success({"index": index, "commands": out, "maps": maps, "interiors": ids, "notes": notes})


static func _end_map(p: Dictionary, side: String) -> String:
	var e: Variant = p.get(side, {})
	return String((e as Dictionary).get("map", InteriorModule.OVERLAND)) if e is Dictionary else InteriorModule.OVERLAND


static func _on_table(map_id: String, here: Dictionary) -> bool:
	return map_id == InteriorModule.OVERLAND or here.has(map_id)


## "old_mill__cellar.scene.json" -> "old_mill__cellar".
static func map_id_for(file: String) -> String:
	var base := file.get_file()
	if base.ends_with(SCENE_SUFFIX):
		base = base.trim_suffix(SCENE_SUFFIX)
	else:
		base = base.get_basename()
	return base.left(48)


## One index portal as an interiors.portal.set portal. With `here` (the maps on the table once the pack is
## in), an end on a map that isn't there becomes "outside" at that end's place on the world map.
static func portal_for(interior_id: String, p: Dictionary, all: Array, here: Dictionary = {}) -> Dictionary:
	var from: Dictionary = p.get("from", {}) if p.get("from") is Dictionary else {}
	var to: Dictionary = p.get("to", {}) if p.get("to") is Dictionary else {}
	var a := _side(from, here)
	var b := _side(to, here)
	var label := String(p.get("name", ""))
	if label.is_empty():
		label = "the " + String(p.get("id", "door")).replace("_", " ")
	return {"id": (interior_id + "__" + String(p.get("id", "portal"))).left(48), "name": label.left(64),
		"kind": _kind(String(p.get("kind", "door"))), "a": a, "b": b, "locked": bool(p.get("locked", false)),
		"hidden": bool(p.get("hidden", false)), "one_way": _has_reverse(p, all)}


static func _side(end: Dictionary, here: Dictionary) -> Dictionary:
	var space := String(end.get("map", InteriorModule.OVERLAND))
	var place := String(end.get("place_id", ""))
	if not here.is_empty() and not _on_table(space, here):
		return {"space": InteriorModule.OVERLAND, "at": [], "place": place}
	return {"space": space, "at": end.get("at", []) if end.get("at") is Array else [], "place": place}


static func _has_reverse(p: Dictionary, all: Array) -> bool:
	var from := String((p.get("from", {}) as Dictionary).get("map", "")) if p.get("from") is Dictionary else ""
	var to := String((p.get("to", {}) as Dictionary).get("map", "")) if p.get("to") is Dictionary else ""
	if from == to or to == InteriorModule.OVERLAND or from == InteriorModule.OVERLAND:
		return false
	for q: Variant in all:
		if not (q is Dictionary) or q == p:
			continue
		var qf := String(((q as Dictionary).get("from", {}) as Dictionary).get("map", ""))
		var qt := String(((q as Dictionary).get("to", {}) as Dictionary).get("map", ""))
		if qf == to and qt == from:
			return true
	return false


static func _kind(k: String) -> String:
	match k:
		"stair", "stairs_up", "stairs_down", "spiral_stairs":
			return "stairs"
		"hatch":
			return "trapdoor"
		"cave", "tunnel", "crevice":
			return "cave_mouth"
	return k if k in InteriorModule.PORTAL_KINDS else "door"


## The player-safe part of an index entry ("loading": {title, subtitle, art_tags, tips}): the rest of the
## entry (its name, notes, encounters) is for the DM's eyes, and table state reaches every player.
static func _shown(it: Dictionary) -> Dictionary:
	return it.get("loading", {}) if it.get("loading") is Dictionary else {}


static func _floor_name(it: Dictionary, f: Dictionary) -> String:
	var nm := String(_shown(it).get("title", it.get("name", "Inside")))
	var level := String(f.get("floor", ""))
	if level.is_empty() or level == "ground" or (it.get("maps", []) as Array).size() <= 1:
		return nm
	return "%s: %s" % [nm, String(f.get("label", level.capitalize()))]
