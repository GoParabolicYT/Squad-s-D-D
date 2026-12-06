class_name EncounterPresets
extends RefCounted
## Pre-made enemy groups for the DM's powers (EnemySpawner places them). The story's own encounters (the days
## and chapters, the bestiary's creatures with the right counts, abilities and tactics) live with the
## campaign, never in the public repo: <user>/campaign/encounters/*.json on the DM's PC, else
## res://campaign/encounters/ on a development PC. Without either, the DM still has every compendium monster.
##
## A file: {"schema": 1, "presets": [preset...]}. A preset:
##   {"id", "day", "chapter", "label", "summary", "tactics", "difficulty", "groups": [group...],
##    "extras": [{"label", "tip", "groups": [group...]}...]}   (waves, leaders, variants the DM adds later)
## Groups as EnemySpawner reads them.

const DIR := "campaign/encounters/"
const SCHEMA := 1


## Where the presets come from on this PC ("" when there are none).
static func dir() -> String:
	var mine := AppPaths.root() + DIR
	if DirAccess.dir_exists_absolute(mine) and not _files(mine).is_empty():
		return mine
	var dev := "res://" + DIR
	return dev if DirAccess.dir_exists_absolute(dev) and not _files(dev).is_empty() else ""


static func _files(d: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(d):
		if f.ends_with(".json"):
			out.append(d.path_join(f))
	out.sort()
	return out


## Every preset, in story order (day, then chapter, then the file's order).
static func presets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var d := dir()
	if d.is_empty():
		return out
	var order := 0
	for f in _files(d):
		var r := JsonUtil.read_file(f)
		if not r.ok or not r.value is Dictionary:
			push_warning("Encounter presets: %s didn't load." % f)
			continue
		for p: Variant in (r.value as Dictionary).get("presets", []):
			if p is Dictionary and not String((p as Dictionary).get("id", "")).is_empty():
				var e := (p as Dictionary).duplicate(true)
				e["_order"] = order
				order += 1
				out.append(e)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("day", 0)) != int(b.get("day", 0)):
			return int(a.get("day", 0)) < int(b.get("day", 0))
		return int(a["_order"]) < int(b["_order"]))
	return out


static func find(id: String) -> Dictionary:
	for p in presets():
		if String(p["id"]) == id:
			return p
	return {}


## How many creatures a list of groups places, and their total XP (by the stat blocks the packs have).
static func tally(groups: Array) -> Dictionary:
	var n := 0
	var xp := 0
	for g: Variant in groups:
		if g is Dictionary:
			var c := int((g as Dictionary).get("count", 1))
			n += c
			xp += c * MonsterStats.xp(EnemySpawner.stat_of(g as Dictionary))
	return {"count": n, "xp": xp}
