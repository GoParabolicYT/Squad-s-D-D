class_name StoryOutline
extends RefCounted
## Where the party is in the DM's story: the days and chapters the DM picks from when hosting.
##
## The outline is private campaign data (MASTER_PLAN §7): it's read from the DM's own files, never from
## the repo, and never sent to players (the chapter is a DM-only setup field). Lantern looks in:
##   1. <user folder>/campaign/story_outline.json (the DM's PC, put there by the DM's importer), then
##   2. res://campaign/story_outline.json (the git-ignored campaign/ folder on a development PC).
## Without one, the DM can still pick a day; chapters say "no outline yet".
##
## Format (schema 1):
##   {"schema": 1, "days": [{"day": 2, "title": "…", "chapters": [
##       {"id": "d2c1", "title": "…", "summary": "…", "prepared": "full" | "outline", "level": 3}]}]}
## "prepared": "full" marks chapters prepared in depth (scenes, areas, NPCs); the picker shows them first.

const SCHEMA := 1
const FILE := "campaign/story_outline.json"


static func path() -> String:
	var mine := AppPaths.root() + FILE
	if FileAccess.file_exists(mine):
		return mine
	var dev := "res://" + FILE
	return dev if FileAccess.file_exists(dev) else ""


static func has_outline() -> bool:
	return not path().is_empty()


## Every chapter in story order: [{"id", "day", "number", "title", "summary", "prepared", "level"}].
static func chapters() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var p := path()
	if p.is_empty():
		return out
	var r := JsonUtil.read_file(p)
	if not r.ok or not (r.value is Dictionary):
		return out
	for d: Variant in (r.value as Dictionary).get("days", []):
		if not (d is Dictionary):
			continue
		var day := int((d as Dictionary).get("day", 0))
		var n := 0
		for c: Variant in (d as Dictionary).get("chapters", []):
			if not (c is Dictionary):
				continue
			n += 1
			var ch := c as Dictionary
			out.append({"id": str(ch.get("id", "d%dc%d" % [day, n])), "day": day, "number": n, "title": str(ch.get("title", "")),
				"summary": str(ch.get("summary", "")), "prepared": str(ch.get("prepared", "outline")), "level": int(ch.get("level", 0))})
	return out


## How the picker names a chapter. Without `spoilers`, only "Day 2 · Chapter 1" (safe if a player hosts a
## test table on their own PC); with it, the DM's title too.
static func label(ch: Dictionary, spoilers: bool) -> String:
	var base := "Day %d · Chapter %d" % [int(ch.get("day", 0)), int(ch.get("number", 0))]
	if spoilers and not str(ch.get("title", "")).is_empty():
		base += ": " + str(ch["title"])
	if str(ch.get("prepared", "")) == "full":
		base += "  (prepared in depth)"
	return base


## The days in the outline, or 1-10 when there's none.
static func days() -> PackedInt32Array:
	var out := PackedInt32Array()
	for ch in chapters():
		if not out.has(int(ch["day"])):
			out.append(int(ch["day"]))
	if out.is_empty():
		for i in range(1, 11):
			out.append(i)
	return out
